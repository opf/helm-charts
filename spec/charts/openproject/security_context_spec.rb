# frozen_string_literal: true
require 'spec_helper'

describe 'security context' do
  let(:template) { HelmTemplate.new(HelmTemplate.with_defaults({})) }

  let(:pod_spec_paths) do
    {
      'Pod' => %w[spec],
      'Deployment' => %w[spec template spec],
      'StatefulSet' => %w[spec template spec],
      'DaemonSet' => %w[spec template spec],
      'ReplicaSet' => %w[spec template spec],
      'Job' => %w[spec template spec],
      'CronJob' => %w[spec jobTemplate spec template spec]
    }
  end

  let(:allowed_seccomp_types) { %w[RuntimeDefault Localhost] }
  let(:allowed_selinux_types) { [nil, '', 'container_t', 'container_init_t', 'container_kvm_t', 'container_engine_t'] }
  let(:restricted_volume_types) do
    %w[
      configMap
      csi
      downwardAPI
      emptyDir
      ephemeral
      persistentVolumeClaim
      projected
      secret
    ]
  end

  def rendered_pod_specs
    pod_spec_paths.flat_map do |kind, path|
      template.resources_by_kind(kind).filter_map do |resource_name, resource|
        pod_spec = resource.dig(*path)
        [resource_name, pod_spec] if pod_spec
      end
    end
  end

  def containers_for(pod_spec)
    pod_spec.fetch('containers', []) + pod_spec.fetch('initContainers', [])
  end

  def effective_security_context(pod_spec, container)
    pod_spec.fetch('securityContext', {}).merge(container.fetch('securityContext', {}))
  end

  # Shared across every rendered set of pod specs we check (the chart's own defaults, and any
  # additional bundled-feature contexts below) so the restricted-profile assertions live in one
  # place instead of being copy-pasted per context.
  shared_examples 'a Pod Security Standards "restricted"-compatible workload' do
    it 'renders pod specs and containers to check' do
      expect(rendered_pod_specs).not_to be_empty

      rendered_pod_specs.each do |resource_name, pod_spec|
        expect(containers_for(pod_spec)).not_to be_empty, "expected #{resource_name} to render at least one container"
      end
    end

    it 'sets the restricted security context on every container', :aggregate_failures do
      rendered_pod_specs.each do |resource_name, pod_spec|
        containers_for(pod_spec).each do |container|
          security_context = effective_security_context(pod_spec, container)
          container_name = "#{resource_name}/#{container['name']}"

          expect(security_context['allowPrivilegeEscalation']).to be(false), container_name
          expect(security_context['runAsNonRoot']).to be(true), container_name
          expect(security_context['runAsUser']).not_to be_nil, container_name
          expect(security_context['runAsUser']).not_to eq(0), container_name
          expect(allowed_seccomp_types).to include(security_context.dig('seccompProfile', 'type')), container_name
          expect(security_context.dig('capabilities', 'drop')).to include('ALL'), container_name
          expect(Array(security_context.dig('capabilities', 'add'))).to all(eq('NET_BIND_SERVICE')), container_name
        end
      end
    end

    it 'does not render baseline-prohibited pod and container settings', :aggregate_failures do
      rendered_pod_specs.each do |resource_name, pod_spec|
        expect(pod_spec['hostNetwork']).not_to be(true), resource_name
        expect(pod_spec['hostPID']).not_to be(true), resource_name
        expect(pod_spec['hostIPC']).not_to be(true), resource_name
        expect(allowed_selinux_types).to include(pod_spec.dig('securityContext', 'seLinuxOptions', 'type')), resource_name
        expect(pod_spec.dig('securityContext', 'seLinuxOptions', 'user')).to be_nil, resource_name
        expect(pod_spec.dig('securityContext', 'seLinuxOptions', 'role')).to be_nil, resource_name

        containers_for(pod_spec).each do |container|
          container_name = "#{resource_name}/#{container['name']}"

          expect(container.dig('securityContext', 'privileged')).not_to be(true), container_name
          expect(container.dig('securityContext', 'procMount')).to satisfy { |value| value.nil? || value == 'Default' }, container_name
          expect(allowed_selinux_types).to include(container.dig('securityContext', 'seLinuxOptions', 'type')), container_name
          expect(container.dig('securityContext', 'seLinuxOptions', 'user')).to be_nil, container_name
          expect(container.dig('securityContext', 'seLinuxOptions', 'role')).to be_nil, container_name

          container.fetch('ports', []).each do |port|
            expect(port['hostPort']).to satisfy { |value| value.nil? || value.zero? }, container_name
          end
        end
      end
    end

    it 'uses only restricted volume types', :aggregate_failures do
      rendered_pod_specs.each do |resource_name, pod_spec|
        pod_spec.fetch('volumes', []).each do |volume|
          volume_types = volume.reject { |key, value| key == 'name' || value.nil? }.keys

          expect(volume_types).not_to include('hostPath'), "#{resource_name}/#{volume['name']}"
          expect(volume_types).not_to be_empty, "#{resource_name}/#{volume['name']}"
          expect(volume_types - restricted_volume_types).to be_empty, "#{resource_name}/#{volume['name']}"
        end
      end
    end
  end

  include_examples 'a Pod Security Standards "restricted"-compatible workload'

  context 'with the bundled rustfs bucket-init job' do
    let(:template) do
      HelmTemplate.new(
        HelmTemplate.with_defaults(
          <<~YAML
            rustfs:
              bundled: true
              ingress:
                host: s3.example.com
          YAML
        )
      )
    end

    # Scoped to Jobs only: the bundled rustfs subchart also renders its own Helm test-hook Pod
    # (a "helm test" connectivity check, not part of the real deployment), which isn't covered by
    # this chart's security contexts and would otherwise be swept in and fail here.
    let(:pod_spec_paths) { { 'Job' => %w[spec template spec] } }

    it 'renders the rustfs bucket-init job' do
      expect(template.dig('Job/optest-openproject-rustfs-init-bucket')).not_to be_nil
    end

    include_examples 'a Pod Security Standards "restricted"-compatible workload'
  end

  context 'with backups and replication enabled' do
    let(:template) do
      HelmTemplate.new(
        HelmTemplate.with_defaults(
          <<~YAML
            backup:
              enabled: true
              s3:
                endpoint: backup-s3:9000
                bucket: backup
                auth: { accessKeyId: access, secretAccessKey: secret }
              replica:
                enabled: true
                s3:
                  endpoint: replica-s3:9000
                  bucket: replica
                  auth: { accessKeyId: access, secretAccessKey: secret }
          YAML
        )
      )
    end

    it 'renders the backup CronJobs and the cache bind Jobs', :aggregate_failures do
      expect(template.keys).to include(
        'CronJob/optest-openproject-backup',
        'CronJob/optest-openproject-backup-replica',
        'CronJob/optest-openproject-backup-verification',
        'Job/optest-openproject-backup-cache-bind-1',
        'Job/optest-openproject-backup-replica-cache-bind-1',
        'Job/optest-openproject-backup-verification-cache-bind-1'
      )
    end

    include_examples 'a Pod Security Standards "restricted"-compatible workload'
  end
end
