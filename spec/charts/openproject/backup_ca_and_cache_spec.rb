# frozen_string_literal: true
require 'spec_helper'

describe 'backup custom CA and cache volumes' do
  let(:template) { HelmTemplate.new(values) }
  let(:backup_values) do
    {
      'backup' => {
        'enabled' => true,
        's3' => {
          'endpoint' => 'backup-s3:9000',
          'bucket' => 'backup',
          'auth' => { 'accessKeyId' => 'access', 'secretAccessKey' => 'secret' }
        },
        'replica' => {
          'enabled' => true,
          's3' => {
            'endpoint' => 'replica-s3:9000',
            'bucket' => 'replica',
            'auth' => { 'accessKeyId' => 'access', 'secretAccessKey' => 'secret' }
          }
        }
      }
    }
  end
  let(:values) { backup_values }

  cronjobs = %w[backup backup-replica backup-verification]

  def pod_spec(cronjob)
    template.spec("CronJob/optest-openproject-#{cronjob}").dig('jobTemplate', 'spec', 'template', 'spec')
  end

  def bind_pod_spec
    template.spec('Job/optest-openproject-backup-cache-bind-1').dig('template', 'spec')
  end

  def all_containers(cronjob)
    pod_spec(cronjob).values_at('initContainers', 'containers').compact.flatten
  end

  describe 'egress.tls.rootCA' do
    context 'when not configured' do
      it 'mounts no custom CA', :aggregate_failures do
        cronjobs.each do |cronjob|
          expect(pod_spec(cronjob)['volumes'].map { |v| v['name'] }).not_to include('ca-pemstore')
          all_containers(cronjob).each do |container|
            expect(Array(container['env']).map { |e| e['name'] }).not_to include('SSL_CERT_FILE')
          end
        end
      end
    end

    context 'when configured' do
      let(:values) do
        backup_values.merge(
          'egress' => { 'tls' => { 'rootCA' => { 'configMap' => 'ca-pemstore', 'fileName' => 'rootCA.pem' } } }
        )
      end

      it 'mounts the CA into all containers of all backup jobs and sets SSL_CERT_FILE', :aggregate_failures do
        cronjobs.each do |cronjob|
          expect(pod_spec(cronjob)['volumes']).to include(
            'name' => 'ca-pemstore', 'configMap' => { 'name' => 'ca-pemstore' }
          ), cronjob
          all_containers(cronjob).each do |container|
            expect(container['volumeMounts']).to include(
              'name' => 'ca-pemstore', 'mountPath' => '/etc/ssl/certs/custom-ca.pem',
              'subPath' => 'rootCA.pem', 'readOnly' => true
            ), "#{cronjob}/#{container['name']}"
            expect(container['env']).to include(
              'name' => 'SSL_CERT_FILE', 'value' => '/etc/ssl/certs/custom-ca.pem'
            ), "#{cronjob}/#{container['name']}"
            expect(container['env'].map { |e| e['name'] }).not_to include('SSL_CERT_DIR')
          end
        end
      end

      context 'with replaceSystemStore' do
        let(:values) do
          backup_values.merge(
            'egress' => { 'tls' => { 'rootCA' => {
              'configMap' => 'ca-pemstore', 'fileName' => 'rootCA.pem', 'replaceSystemStore' => true
            } } }
          )
        end

        it 'also disables the system store', :aggregate_failures do
          cronjobs.each do |cronjob|
            all_containers(cronjob).each do |container|
              expect(container['env']).to include('name' => 'SSL_CERT_DIR', 'value' => '/nonexistent'),
                                          "#{cronjob}/#{container['name']}"
            end
          end
        end
      end
    end
  end

  describe 'kopia cache' do
    def cache_volume(cronjob)
      pod_spec(cronjob)['volumes'].find { |v| v['name'] == 'backup-cache' }
    end

    it 'gives each backup job its own cache PVC', :aggregate_failures do
      cronjobs.each do |cronjob|
        claim = "optest-openproject-#{cronjob}-cache"
        expect(cache_volume(cronjob)).to eq('name' => 'backup-cache', 'persistentVolumeClaim' => { 'claimName' => claim })
        expect(template.dig("PersistentVolumeClaim/#{claim}", 'spec', 'resources', 'requests', 'storage')).to eq('10Gi')
      end
    end

    context 'without replication' do
      let(:values) { backup_values.merge('backup' => backup_values['backup'].merge('replica' => { 'enabled' => false })) }

      it 'renders no replica cache PVC' do
        expect(template.keys).not_to include('PersistentVolumeClaim/optest-openproject-backup-replica-cache')
        expect(template.keys).to include('PersistentVolumeClaim/optest-openproject-backup-cache',
                                         'PersistentVolumeClaim/optest-openproject-backup-verification-cache')
      end

      it 'binds only the rendered cache PVCs' do
        claims = bind_pod_spec['volumes'].filter_map { |v| v.dig('persistentVolumeClaim', 'claimName') }
        expect(claims).to contain_exactly('optest-openproject-backup-cache',
                                          'optest-openproject-backup-verification-cache',
                                          'optest-openproject')
      end
    end

    # With a WaitForFirstConsumer StorageClass the cache PVCs stay Pending until a pod mounts
    # them, which would make `helm upgrade --wait` time out until the CronJobs first run.
    describe 'bind job' do
      def bind_claims
        bind_pod_spec['volumes'].to_h { |v| [v.dig('persistentVolumeClaim', 'claimName'), v.dig('persistentVolumeClaim', 'readOnly')] }
      end

      it 'is a regular Job (not a hook), so it runs before Helm waits for the PVCs', :aggregate_failures do
        expect(template['Job/optest-openproject-backup-cache-bind-1']['metadata'].fetch('annotations', {}))
          .not_to have_key('helm.sh/hook')
      end

      it 'mounts all cache PVCs and, to provision them next to it, the assets PVC read-only' do
        expect(bind_claims).to eq(
          'optest-openproject-backup-cache' => nil,
          'optest-openproject-backup-verification-cache' => nil,
          'optest-openproject-backup-replica-cache' => nil,
          'optest-openproject' => true
        )
        mounts = bind_pod_spec['containers'].first['volumeMounts'].map { |m| m['name'] }
        expect(mounts).to match_array(bind_pod_spec['volumes'].map { |v| v['name'] })
      end

      context 'with attachments in S3 mounted via FUSE' do
        let(:values) do
          backup_values.merge('s3' => { 'enabled' => true, 'bucketName' => 'op',
                                        'auth' => { 'accessKeyId' => 'a', 'secretAccessKey' => 'b' } })
        end

        it 'mounts only the cache PVCs' do
          expect(bind_claims.keys).to contain_exactly('optest-openproject-backup-cache',
                                                      'optest-openproject-backup-verification-cache',
                                                      'optest-openproject-backup-replica-cache')
        end
      end

      context 'with attachments in S3 provided as a volume' do
        let(:values) do
          backup_values.merge('s3' => { 'enabled' => true, 'bucketName' => 'op',
                                        'auth' => { 'accessKeyId' => 'a', 'secretAccessKey' => 'b' } })
                       .deep_merge('backup' => { 's3Attachments' => { 'existingClaim' => 'op-bucket' } })
        end

        it 'mounts that volume read-only' do
          expect(bind_claims).to include('op-bucket' => true)
          expect(bind_claims.keys).not_to include('optest-openproject')
        end
      end
    end

    context 'when the cache is not persistent' do
      let(:values) do
        backup_values.merge('backup' => backup_values['backup'].merge('cache' => { 'persistent' => false }))
      end

      it 'uses an emptyDir and renders no cache PVCs', :aggregate_failures do
        cronjobs.each do |cronjob|
          expect(cache_volume(cronjob)).to eq('name' => 'backup-cache', 'emptyDir' => {})
        end
        expect(template.keys.grep(/PersistentVolumeClaim\/.*cache/)).to be_empty
        expect(template.keys.grep(/backup-cache-bind/)).to be_empty
      end
    end
  end
end
