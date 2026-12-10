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

  def bind_pod_spec(cronjob)
    template.spec("Job/optest-openproject-#{cronjob}-cache-bind-1").dig('template', 'spec')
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

      it 'renders no replica cache bind Job' do
        expect(template.keys.grep(/cache-bind/)).to contain_exactly('Job/optest-openproject-backup-cache-bind-1',
                                                                   'Job/optest-openproject-backup-verification-cache-bind-1')
      end
    end

    describe 'bind jobs' do
      def bind_claims(cronjob)
        bind_pod_spec(cronjob)['volumes'].to_h { |v| [v.dig('persistentVolumeClaim', 'claimName'), v.dig('persistentVolumeClaim', 'readOnly')] }
      end

      it 'are regular Jobs (not hooks), so they run before Helm waits for the PVCs', :aggregate_failures do
        cronjobs.each do |cronjob|
          expect(template["Job/optest-openproject-#{cronjob}-cache-bind-1"]['metadata'].fetch('annotations', {}))
            .not_to have_key('helm.sh/hook')
        end
      end

      it 'mount the same volumes as their CronJob, the attachments read-only', :aggregate_failures do
        expect(bind_claims('backup')).to eq('optest-openproject-backup-cache' => nil, 'optest-openproject' => true)
        cronjobs.each do |cronjob|
          cronjob_claims = pod_spec(cronjob)['volumes'].filter_map { |v| v.dig('persistentVolumeClaim', 'claimName') }
          expect(bind_claims(cronjob).keys).to match_array(cronjob_claims)
          mounts = bind_pod_spec(cronjob)['containers'].first['volumeMounts'].map { |m| m['name'] }
          expect(mounts).to match_array(bind_pod_spec(cronjob)['volumes'].map { |v| v['name'] })
        end
      end

      context 'with annotations' do
        let(:values) do
          backup_values.deep_merge('commonAnnotations' => { 'common' => 'yes' },
                                   'backup' => { 'cache' => { 'bindJob' => { 'annotations' => {
                                     'argocd.argoproj.io/hook' => 'Sync'
                                   } } } })
        end

        it 'merges them with the common annotations', :aggregate_failures do
          cronjobs.each do |cronjob|
            expect(template["Job/optest-openproject-#{cronjob}-cache-bind-1"].dig('metadata', 'annotations'))
              .to eq('argocd.argoproj.io/hook' => 'Sync', 'common' => 'yes')
          end
        end
      end

      context 'with attachments in S3 mounted via FUSE' do
        let(:values) do
          backup_values.merge('s3' => { 'enabled' => true, 'bucketName' => 'op',
                                        'auth' => { 'accessKeyId' => 'a', 'secretAccessKey' => 'b' } })
        end

        it 'mount only the cache PVC' do
          expect(bind_claims('backup')).to eq('optest-openproject-backup-cache' => nil)
        end
      end

      context 'with attachments in S3 provided as a volume' do
        let(:values) do
          backup_values.merge('s3' => { 'enabled' => true, 'bucketName' => 'op',
                                        'auth' => { 'accessKeyId' => 'a', 'secretAccessKey' => 'b' } })
                       .deep_merge('backup' => { 's3Attachments' => { 'existingClaim' => 'op-bucket' } })
        end

        it 'mount that volume read-only' do
          expect(bind_claims('backup')).to eq('optest-openproject-backup-cache' => nil, 'op-bucket' => true)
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
        expect(template.keys.grep(/cache-bind/)).to be_empty
      end
    end
  end
end
