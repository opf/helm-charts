# Helm chart for OpenProject

This is the chart for OpenProject itself. It bootstraps an OpenProject instance, optionally with a PostgreSQL database and Memcached.

## Prerequisites

- Kubernetes 1.16+
- Helm 3.0.0+
- PV provisioner support in the underlying infrastructure


## Helm chart Provenance and Integrity

We sign our chart using the [Helm Provenance and Integrity](https://helm.sh/docs/topics/provenance/) functionality. You can find the used public key here

- https://github.com/opf/helm-charts/blob/main/signing.key
- https://keys.openpgp.org/vks/v1/by-fingerprint/CB1CA0488A75B7471EA1B087CF56DD6A0AE260E5

We recommend using the [Helm GnuPG plugin](https://github.com/technosophos/helm-gpg). With it you can manually verify the signature like this:

```bash
helm repo add openproject https://charts.openproject.org
helm fetch --prov openproject/openproject
helm gpg verify openproject-*.tgz
```

## Installation

### Demo video

Below is a demo video on how to install OpenProject using the helm chart, including configuration for Let's Encrypt TLS certificate with cert-manager and ingress-nginx:

[![Helm Chart Demo Video](https://github.com/opf/helm-charts/assets/6114/84fed1bd-85b0-43a2-a943-c3db4dc44b80)](https://openproject-docs.s3.eu-central-1.amazonaws.com/videos/openproject-installation-kubernetes-helm-charts.mp4)

Accompanying README instructions for the demo video: [opf/helm-charts/demo](https://github.com/opf/helm-charts/tree/main/demo)

### Quick start

**Upgrading a release that uses bundled Bitnami PostgreSQL requires a dump and restore before running the upgrade command below.** The new StatefulSet uses a separate PVC. For GitOps deployments, configure `postgresql.auth.existingSecret` before syncing. See the [migration and rollback guide](https://github.com/opf/helm-charts/blob/main/charts/openproject/POSTGRESQL.md).

Add the OpenProject Helm repository:

```shell
helm repo add openproject https://charts.openproject.org
helm repo update
```

Install the OpenProject chart in a dedicated `openproject` namespace:

```shell
helm upgrade --create-namespace --namespace openproject --install openproject openproject/openproject
```

The namespace is optional, but we highly recommend it as it does make it easier to manage the resources created for OpenProject.

## Bundled Memcached

The chart runs one Memcached instance using the Docker Official Image `memcached:1.6.45-alpine`.
It runs as UID/GID 11211 with a read-only root filesystem. UDP is disabled, and the Service is internal.
No custom image is built or published.

The [official image](https://github.com/docker-library/official-images/blob/master/library/memcached)
tracks upstream releases and base-image updates. The chart pins a version; review image updates regularly.

### Upgrading from Bitnami

A normal Helm upgrade replaces the old cache with a new Deployment and internal Service.
The chart updates the application's cache address automatically. Cache contents are discarded; no dump or PVC migration is needed.
Database records and attachments remain in their existing storage. Expect a cold cache and a brief cache interruption during the upgrade.
The new Deployment uses `Recreate` so updates do not send requests to two independent caches.

Review your values and remove obsolete Bitnami options. Do not use `--reuse-values` for this transition.

| Previous setting | New setting or action |
| --- | --- |
| `memcached.bundled`, `memcached.connection.*` | Retained. External cache connections are unchanged. |
| `memcached.image.*` | Set `registry`, `repository`, `tag`, and optional `sha256` (without the prefix). Use the official image. |
| `memcached.resources`, `resourcesPreset` | Retained; leave container memory headroom above `memcached.memoryLimit` for connections and server overhead. |
| `memcached.arguments`, `extraFlags` | Set `memcached.memoryLimit` and `extraArgs`; review native Memcached flags. |
| `memcached.nodeSelector`, `affinity`, `tolerations`, `topologySpreadConstraints` | Retained. |
| `memcached.livenessProbe`, `readinessProbe` | `memcached.probes.liveness`, `probes.readiness`, merged with global probe settings. |
| `memcached.auth`, `architecture`, `replicaCount`, `persistence`, `metrics`, `volumePermissions`, `global` | Removed. Use an external cache for authentication or a separately managed topology. |

An enabled legacy `memcached.auth.enabled` is rejected instead of silently removing SASL authentication.
For an external cache, set `memcached.bundled: false` and provide `memcached.connection.host` and `port`.
Use application configuration for any external cache credentials.

If you manage NetworkPolicies separately, allow application pods to reach the new Service on TCP 11211.
The chart's NetworkPolicies include this rule. The new resource name ends in `-cache`; update external monitoring that references old names.
Keep the previous chart package and values if rollback is needed. Reinstalling them starts another empty cache; there is no cache data to recover.

## Configuration

Configuration of the chart takes place through defined values, and a catch-all entry `environment` to provide all possible variables through ENV that OpenProject supports. To get more information about the possible values, please see [our guide on environment variables](https://www.openproject.org/docs/installation-and-operations/configuration/environment/).



### Available OpenProject specific helm values

We try to map the most common options to chart values directly for ease of use. The most common ones are listed here, feel free to extend available values [through a pull request](https://github.com/opf/helm-charts/).



#### OpenProject image and version

By default, the helm chart will target the latest stable major release. You can define a custom [supported docker tag](https://hub.docker.com/r/openproject/community/) using `image.tag`. Override container registry and repository using `image.registry` and `image.repository`, respectively.

Please make sure to use the `-slim` variant of OpenProject, as the all-in-one container is adding unnecessary services and will not work as expected with default options such as operating as a non-root user.

#### SECRET_KEY_BASE

The `SECRET_KEY_BASE` in rails applications is used to sign or encrypt data such as cookies, sessions or tokens.
The chart automatically generates a value for this if you don't provide one.
You can provide one via an existing secret, however.

```
openproject:
  secretKeyBase:
    existingSecret: my-secret-key-base-secret
    secretKey: secret-key-base
```

Helm-charts version 13.5.4 and higher of the helm chart will automatically create a kubernetes secret using a random string.
If you have not passed a `environment.SECRET_KEY_BASE` value previously, we recommend updating to the newest helm version to have it auto-generate.

If you have an existing strong secret, you are safe already and nothing needs to be done.
You can optionally place it as the existingSecret as shown in the Helm chart documentation to use the conventional secret to pass it into the specs.

#### HTTPS mode

Regardless of the TLS mode of ingress, OpenProject needs to be told whether it's expected to run and return HTTPS responses (or generate correct links in mails, background jobs, etc.).
This will likely be true, even if OpenProject is not responsible for terminating TLS connections inside the deployment. It will cause OpenProject to output secure cookies, as well as other protection measures.


> [!CAUTION]
> If you're not terminating https anywhere in your stack, then set `openproject.https=false`. This is not recommended for production systems


#### Seed locale


By default, demo data and global names for types, statuses, etc. will be in English. If you wish to set a custom locale, set `openproject.seed_locale=XX`, where XX can be a two-character ISO code. For currently supported values, see the `OPENPROJECT_AVAILABLE__LANGUAGES` default value in the [environment guide](https://www.openproject.org/docs/installation-and-operations/configuration/environment/).



#### Admin user

By default, OpenProject generates an admin user with password `admin` which is required to change after first interactive login.
If you're operating an automated deployment with fresh databases for testing, this default approach might not be desirable.

You can customize the password as well as name, email, and whether a password change is enforced on first login with these variables:

```ruby
openproject.admin_user.password="my-secure-password"
openproject.admin_user.password_reset="false"
openproject.admin_user.name="Firstname Lastname"
openproject.admin_user.mail="admin@example.com"
```

### Caching assets

The web pods serve the frontend assets (JavaScript, CSS, fonts and images under `<railsRelativeUrlRoot>/assets`).
Since OpenProject 18.0, the image contains precompressed `.br` and `.gz` files for them.
The responses also allow shared caches to keep the assets for one year (`s-maxage=31536000`).

In larger installations, you can put a CDN or a caching proxy in front of the assets, so that the web pods don't need to serve them again for each browser. There are two options:

- **CDN as asset host:** Create a CDN distribution that uses your OpenProject hostname as its origin. Then set `environment.OPENPROJECT_RAILS__ASSET__HOST` to the CDN URL. OpenProject then loads all files under `/assets/` from the CDN.
- **Caching proxy in front of the Ingress:** Cache only the requests under `<railsRelativeUrlRoot>/assets/`. Respect the `Vary: Accept-Encoding` header, so that each client gets only an encoding that it accepts.

Most asset files have a content hash in their name, so their URL changes with each release. Some files don't, for example `frontend/openapi-explorer.js`.
Purge the cached `/assets/` path after each upgrade, or cache only the files with a content hash in their name.

### TMP volume mounts

OpenProject needs some tmp volumes to be mounted in `/app/tmp`  and `/tmp`, if `containerSecurityContext.readOnlyRootFilesystem` is set to true.
This is due to the application server storing a non-configurable PID file and some temporary caches or files being put there.

This setting is true by default (to be precise, it follows its configured value or falls back to `containerSecurityContext.readOnlyRootFilesystem`).

To explicitly disable this, use `openproject.useTmpVolumes=false`. This will fail if `readOnlyRootFilesystem` is `true`.

These volumes do not contain any critical information and can be excluded from backups using the labels/annotations values.

### Kubernetes Pod Security Standards

With the default values, the rendered chart is compatible with the Kubernetes Pod Security Standards `restricted` profile. This includes the OpenProject web, worker, cron, seeder, hocuspocus, and Helm test pods, including their init containers.

Pod Security Admission enforcement is configured by the cluster operator on the namespace, not by the chart. For example:

```yaml
pod-security.kubernetes.io/enforce: restricted
pod-security.kubernetes.io/enforce-version: latest
```

The backup jobs (`backup.enabled`) are restricted-compatible too, except when attachments are stored in S3 and the
bucket is not provided to them as a volume: they then need a privileged container, and the installation fails in
namespaces enforcing `baseline` or `restricted`. See [Backups of S3 attachments](#backups-of-s3-attachments).

The bundled PostgreSQL StatefulSet and Memcached Deployment also render with restricted-compatible security contexts. PostgreSQL runs as UID/GID 999 and uses Kubernetes volume ownership; it has no root permissions init container. The bundled RustFS Deployment (see `rustfs.bundled`) uses this chart's own restricted-compatible security context too.

### ReadWriteMany volumes

By default and when using filesystem-based attachments, OpenProject requires the Kubernetes cluster to support `ReadWriteMany` (rwx) volumes. This is due to the fact that multiple container instances need access to write to the attachment storage.

To avoid using ReadWriteMany, you will need to configure an S3 compatible object storage instead which is shown in the [advanced configuration guide](https://www.openproject.org/docs/installation-and-operations/configuration/#attachments-storage).

```
persistence:
  enabled: false

s3:
  enabled: true
  accessKeyId:
  # host:
  # port:
```



### Updating the configuration

The OpenProject configuration can be changed through environment variables.
You can use `helm upgrade` to set individual values.

For instance:

```shell
helm upgrade --reuse-values --namespace openproject my-openproject --set environment.OPENPROJECT_IMPRESSUM__LINK=https://www.openproject.org/legal/imprint/ --set environment.OPENPROJECT_APP__TITLE='My OpenProject'
```

Find out more about the [configuration through environment variables](https://www.openproject.org/docs/installation-and-operations/configuration/environment/) section.



## Backups

With `backup.enabled=true` the chart takes encrypted, deduplicated [kopia](https://kopia.io) snapshots
of the database and all attachments into an S3 bucket, and can replicate them to a second bucket
(`backup.replica`). See the `backup` section in [values.yaml](./values.yaml) for all options.
The buckets must exist already; the chart does not create them.

Each snapshot contains:

```
openproject.sql   database dump (plain SQL)
files/            attachments stored on the assets volume
uploads/          attachments stored in S3 (instead of files/)
```

Either contains `attachment/` (attachments) and `custom_style/` (logos, icons and fonts). `files/` is the attachments
directory on the assets volume. `uploads/` is the `uploads/` prefix of the S3 bucket, where OpenProject stores them. Set `backup.s3Attachments.path` to back up a different prefix, or `""` for the
whole bucket, e.g. if several OpenProject instances share it, each under its own prefix.

The database dump is taken with `pg_dump` from the `backup.dbDump.image` (`postgres`) image, whose major version
should match the database server's. With the bundled PostgreSQL this happens automatically. **With an external
database, set `backup.dbDump.image.tag` to the server's major version** (e.g. `16-alpine` for PostgreSQL 16, and
update it when upgrading the server); the installation fails if it is not set.

**Keep the kopia password safe** — without it the backups cannot be restored. Unless you set
`backup.kopiaPassword` or `backup.existingSecret`, it is generated and stored in the secret
`backup-kopia-password-auto-generated`:

```shell
kubectl -n <namespace> get secret backup-kopia-password-auto-generated -o jsonpath='{.data.kopiaPassword}' | base64 -d
```

### Backups of S3 attachments

If attachments are stored in S3 (`s3.enabled=true` or `rustfs.bundled=true`), the backup has to read the bucket as
a file system. There are two ways to provide it:

1. **As a volume, via an S3 CSI driver (recommended).** The driver mounts the bucket on the nodes, so the backup pods
   need no privileges. **This is required for backups of S3 attachments to work in namespaces enforcing the
   `baseline` or `restricted` [Pod Security Standard](#kubernetes-pod-security-standards).**
2. **Via FUSE in the backup container** (the default if no volume is configured). The backup then mounts the bucket
   itself with rclone, which requires a privileged container. Pod Security Admission rejects those in namespaces
   enforcing `baseline` or `restricted`, so the chart refuses to install in that case. On OpenShift, a service
   account with the `privileged` SCC can be used for this instead, see [below](#openshift-fuse-with-a-privileged-service-account).

#### Installing an S3 CSI driver

Any CSI driver that provides the bucket as a `PersistentVolumeClaim` works, e.g. [Mountpoint for Amazon S3](https://github.com/awslabs/mountpoint-s3-csi-driver)
on EKS. The following example uses [k8s-csi-s3](https://github.com/yandex-cloud/k8s-csi-s3), which works with any
S3-compatible storage. Installing a CSI driver needs cluster admin permissions. Its node plugin runs privileged, but
in its own namespace (here `kube-system`), not in OpenProject's.

1. Install the driver. Only the driver is needed, not its storage class or secret, as the existing bucket is bound
   statically below:

   ```shell
   helm upgrade --install csi-s3 csi-s3 --repo https://yandex-cloud.github.io/k8s-csi-s3/charts \
     --namespace kube-system --set secret.create=false --set storageClass.create=false
   ```

2. Create a secret with credentials for the attachments bucket, a `PersistentVolume` for the bucket and a
   `PersistentVolumeClaim` bound to it in OpenProject's namespace. Credentials with read-only access to the bucket
   are sufficient.

   ```yaml
   apiVersion: v1
   kind: Secret
   metadata:
     name: openproject-attachments-s3
     namespace: openproject
   stringData:
     accessKeyID: <access key>
     secretAccessKey: <secret key>
     endpoint: https://s3.example.com   # S3 endpoint, as reachable from the cluster nodes' driver pods
     # region: eu-central-1
   ---
   apiVersion: v1
   kind: PersistentVolume
   metadata:
     name: openproject-attachments
   spec:
     capacity:
       storage: 1Ti          # not enforced, but required
     accessModes: [ReadWriteMany]
     claimRef:
       namespace: openproject
       name: openproject-attachments
     csi:
       driver: ru.yandex.s3.csi
       volumeHandle: <bucket>   # the OpenProject attachments bucket (s3.bucketName)
       nodePublishSecretRef: { name: openproject-attachments-s3, namespace: openproject }
       nodeStageSecretRef: { name: openproject-attachments-s3, namespace: openproject }
       volumeAttributes:
         mounter: geesefs
         options: --memory-limit 1000 --dir-mode 0777 --file-mode 0666
   ---
   apiVersion: v1
   kind: PersistentVolumeClaim
   metadata:
     name: openproject-attachments
     namespace: openproject
   spec:
     storageClassName: ""
     volumeName: openproject-attachments
     accessModes: [ReadWriteMany]
     resources:
       requests:
         storage: 1Ti
   ```

   By default, k8s-csi-s3 runs geesefs on the nodes via systemd. On nodes without systemd (e.g. kind or k3d), add
   `--no-systemd` to the `options`.

3. Point the backup at the claim:

   ```yaml
   backup:
     s3Attachments:
       existingClaim: openproject-attachments
       # The directory within the volume to back up. The default is right if the volume is the root of the
       # bucket; use "" if it is the "uploads" prefix (volumeHandle: <bucket>/uploads) or to back up the whole bucket.
       # path: uploads
   ```

The backup mounts the claim read-only. It only creates the `uploads` directory (`backup.s3Attachments.path`) if it does
not exist yet.

#### OpenShift: FUSE with a privileged service account

OpenShift admits pods based on Security Context Constraints (SCCs) of their service account. Instead of a CSI driver,
you can let only the backup pods run privileged by giving them their own service account with the `privileged` SCC:

```shell
oc -n <namespace> create serviceaccount openproject-backup
oc -n <namespace> adm policy add-scc-to-user privileged -z openproject-backup
```

```yaml
backup:
  serviceAccountName: openproject-backup
```

All other OpenProject pods keep using their own service account and SCC. If the namespace additionally has a
`pod-security.kubernetes.io/enforce` label of `baseline` or `restricted`, Pod Security Admission still rejects the
privileged backup pods and the chart refuses to install; use a CSI driver in that case.

### Accessing backups

[`bin/backup`](./bin/backup) helps you work with the backups from your machine. It reads the repository
connection and password from the cluster, so you only need `kubectl` access to the namespace and a local
[kopia installation](https://kopia.io/docs/installation/) (plus FUSE for mounting):

```shell
bin/backup -n <namespace> list                       # list snapshots
bin/backup -n <namespace> mount                      # browse all snapshots by date in a shell
bin/backup -n <namespace> mount <snapshot-id>        # browse one snapshot
bin/backup -n <namespace> restore latest ./restore   # restore a snapshot to a local directory
bin/backup -n <namespace> create-snapshot            # run a backup now (also: sync-replica, verify)
bin/backup -n <namespace> ui                         # kopia web UI, see below
```

`bin/backup ui` needs neither a local kopia nor network access to the bucket: it starts the
kopia web UI in a temporary pod in the namespace (connected read-only, using the same secrets as the
backup jobs), forwards it to `http://localhost:51515` and prints the login. There you can browse all
snapshots and download individual files. Pressing Ctrl-C deletes the pod again.

Add `--replica` to use the replica repository, `-r <release>` if the release is not called `openproject`, and
`--port <port>` to change the local port of the web UI. If the S3 endpoint is a service inside the cluster
(`<service>.<namespace>.svc…`, or just `<service>` in the release's namespace), the helper forwards it to a local
port automatically; use `--endpoint <host:port>` to connect to the S3 storage some other way. The repositories are
connected read-only, so the helper cannot modify the backups.

To restore the database, import `openproject.sql`, e.g. `psql "$DATABASE_URL" < openproject.sql`, and copy
`files/` back to the assets volume, or the contents of `uploads/` back to the backed up prefix of the S3 bucket
(`uploads/` by default). Use a current `psql` of the same major version, ideally from the image the backup
uses (`backup.dbDump.image`): older patch releases fail on the `\restrict` lines current `pg_dump` versions write.

## Uninstalling the Chart

To uninstall the release with the name my-openproject do the following:

```shell
helm uninstall --namespace openproject my-openproject
```



> **Note**: This will not remove the persistent volumes created while installing.
> The easiest way to ensure all PVCs are deleted as well is to delete the openproject namespace
> (`kubectl delete namespace openproject`). If you installed OpenProject into the default
> namespace, you can delete the volumes manually one by one.



## Troubleshooting

### Web deployment stuck in `CrashLoopBackoff`

Describing the pod may yield an error like the following:

```
65s)  kubelet            Error: failed to start container "openproject": Error response from daemon: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: error setting cgroup config for procHooks process: failed to write "400000": write /sys/fs/cgroup/cpu,cpuacct/kubepods/burstable/pod990fa25e-dbf0-4fb7-9b31-9d7106473813/openproject/cpu.cfs_quota_us: invalid argument: unknown
```

This can happen when using **minikube**. By default, it initialises the cluster with 2 CPUs only.

Either increase the cluster's resources to have at least 4 CPUs or install the OpenProject helm chart with a reduced CPU limit by adding the following option to the install command:

```shell
--set resources.limits.cpu=2
```

## Development

Please refer to [DEVELOPMENT.md](./DEVELOPMENT.md) for local development.

## TLS

Create a TLS certificate, e.g. using [mkcert](https://github.com/FiloSottile/mkcert).

```
mkcert helm-example.openproject-dev.com
```

Create the tls secret in kubernetes.

```
kubectl -n openproject create secret tls openproject-tls \
  --key="helm-example.openproject-dev.com-key.pem" \
  --cert="helm-example.openproject-dev.com.pem"
```

Set the tls secret value during installation or an upgrade by adding the following.

```
--set ingress.tls.enabled=true --set tls.secretName=openproject-tls
```

### Root CA

If you want to add your own root CA for outgoing TLS connection, do the following.

1. Put the certificate into a config map.

```
kubectl -n openproject-dev create configmap ca-pemstore --from-file=/path/to/rootCA.pem
```

To make OpenProject use this CA for outgoing TLS connection, set the following options.

```
  --set egress.tls.rootCA.configMap=ca-pemstore \
  --set egress.tls.rootCA.fileName=rootCA.pem
```

### Distrust a root CA

If a root CA in the image must not be trusted before a fixed image is available, replace the trust store with your own CA bundle.
The example below removes the roots of the compromised eMudhra intermediates (see https://emudhra.we-have-a-problem.com/).

1. Create a CA bundle without these roots. If you use your own root CA, append it to the bundle.

```
docker run --rm --user root --entrypoint sh openproject/openproject:17-slim -c \
  'sed -i -E "s@^(mozilla/(Comodo_AAA_Services_root|emSign_ECC_Root_CA_-_G3)\.crt)\$@!\1@" /etc/ca-certificates.conf \
   && update-ca-certificates >/dev/null 2>&1 \
   && cat /etc/ssl/certs/ca-certificates.crt' > ca-certificates.crt
```

2. Put the bundle into a config map.

```
kubectl -n openproject create configmap ca-bundle --from-file=ca-certificates.crt
```

3. Set the following values.

```yaml
egress:
  tls:
    rootCA:
      configMap: ca-bundle
      fileName: ca-certificates.crt
      replaceSystemStore: true
```

`egress.tls.rootCA` mounts the bundle into all pods and sets `SSL_CERT_FILE`.
Without `replaceSystemStore`, the pods also trust all roots of the image, because OpenSSL loads them from the hashed certificate directory.
`replaceSystemStore: true` disables this directory with `SSL_CERT_DIR`, so the pods trust only the roots in the bundle.
Do not set it if the config map contains only your own root CA, because the pods then cannot connect to public TLS services.

The bundle does not get updates. Remove these values when a fixed image is available.

## Secrets

There are various sensitive credentials used by the chart.
While they can be provided directly in the values (e.g. `--set postgresql.auth.password`),
it is recommended to store them in secrets instead.

You can create a new secret like this:

```
kubectl -n openproject create secret generic <name>
```

You can then edit the secret to add the credentials via the following.

```
kubectl -n openproject edit secret <name>
```

The newly created secret will look something like this:

```
apiVersion: v1
kind: Secret
metadata:
  creationTimestamp: "2024-01-10T09:36:09Z"
  name: <name>
  namespace: openproject
  resourceVersion: "1074377"
  uid: ff6538cd-f8cb-418f-8cee-bd1e20d96d24
type: Opaque
```

To add the actual content, you can simply add `stringData:` to the end of it and save it.
Alternatively you can create the secret in one line as well via the `--from-literal` option.

**Secret keys**

The keys which are looked up inside the secret data can be changed from their defaults in the values as well. This is the same in all cases where next to `existingSecret` you can also set `secretKeys`.

In the following sections we give examples for what this may look like using the default keys for the credentials used by OpenProject.

### PostgreSQL

**For GitOps, provision a Secret with the two keys below and set `postgresql.auth.existingSecret` before the first sync.**
Argo CD renders the chart offline and can generate different passwords on each sync. PostgreSQL keeps the passwords stored in its database.

The chart bundles PostgreSQL 18 with pgvector. For an existing Bitnami installation, pin the old chart and suspend automatic sync and pruning before the upgrade. Offline rendering cannot detect the old StatefulSet. Restore into a separate PVC and set `postgresql.persistence.existingClaim` before resuming sync. See the [PostgreSQL migration and rollback guide](https://github.com/opf/helm-charts/blob/main/charts/openproject/POSTGRESQL.md).

```yaml
stringData:
  postgres-password: postgresPassword
  password: userPassword
```

Here an example how to do the same using the `--from-literal` option.
We won't give these examples for the other sections below but it works just the same.

```bash
kubectl -n openproject create secret generic db-credentials \
  --from-literal=postgres-password=postgresPassword \
  --from-literal=password=userPassword
```

If you have an existing secret where the keys are not `postgres-password` and `password`, you can customize the used keys as mentioned above.

For instance:

```bash
helm upgrade --create-namespace --namespace openproject --install openproject \
  --set postgresql.auth.existingSecret=mysecret \
  --set postgresql.auth.secretKeys.adminPasswordKey=adminpw \
  --set postgresql.auth.secretKeys.userPasswordKey=userpw
```

This can also be customized for the the credentials in the following sections in the same fashion.
You can look up the respective options in the [`values.yaml`](./values.yaml) file.

#### Default passwords

If you provide neither an existing secret nor passwords directly in the `values.yaml` file,
a direct Helm install generates a Secret once and retains it across upgrades and uninstall.

This secret will contain both the user and admin passwords.
You can print the base64 encoded passwords as follows.

```
kubectl get secret -n <namespace> openproject-database-auto-generated -o yaml
```

### OIDC (OpenID Connect)

```yaml
stringData:
  clientId: 7c6cc104-1d07-4a9f-b3fb-017da8577cec
  clientSecret: Sf78Q~H14O7F2_EOS4NsLoxu-ayOm42i~MljMb44
```



**Sealed secrets**

```bash
kubectl create secret generic openproject-oidc-secret-sealed --from-literal=OPENPROJECT_OPENID__CONNECT_PROVIDERHERE_IDENTIFIER=xxxxx --from-literal=OPENPROJECT_OPENID__CONNECT_PROVIDERHERE_SECRET=xxxxx --dry-run=client -o yaml | kubeseal ...
```

Set `openproject.oidc.extraOidcSealedSecret="openproject-oidc-secret-sealed"` in your values.

### S3

When using `s3.auth.existingSecret`, the secret is mounted via `envFrom`, so the keys must be the exact OpenProject environment variable names:

```yaml
stringData:
  OPENPROJECT_FOG_CREDENTIALS_AWS__ACCESS__KEY__ID: AKIAXDF2JNZRBFQIRTKA
  OPENPROJECT_FOG_CREDENTIALS_AWS__SECRET__ACCESS__KEY: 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
```

#### Using IAM Roles for Service Accounts (IRSA) on EKS

Instead of static access credentials, you can authenticate with S3 using the IAM role attached to the Pod.
This is the recommended approach on AWS EKS via [IRSA](https://docs.aws.amazon.com/eks/latest/userguide/iam-roles-for-service-accounts.html).

Set `s3.useIamProfile: true` to enable this mode. The chart will then omit the
`OPENPROJECT_FOG_CREDENTIALS_AWS__ACCESS__KEY__ID` and `OPENPROJECT_FOG_CREDENTIALS_AWS__SECRET__ACCESS__KEY`
environment variables entirely, so OpenProject's Fog library falls back to the AWS credential chain
(instance profile / IRSA token).

```yaml
s3:
  enabled: true
  useIamProfile: true
  region: eu-central-1
  bucketName: my-openproject-bucket

serviceAccount:
  annotations:
    eks.amazonaws.com/role-arn: arn:aws:iam::123456789012:role/my-openproject-s3-role
```

#### Bundled RustFS (quick-start S3 storage)

If you don't have an S3-compatible object store handy, the chart can deploy a minimal
[RustFS](https://rustfs.com) instance for you and wire it up for attachment storage automatically:

```yaml
rustfs:
  bundled: true
  ingress:
    host: s3.openproject.example.com
```

It runs RustFS in standalone (single-node) mode. **This is meant to get you
started quickly and is not a production-grade setup** — it has no redundancy or backups of its own.
For a real production RustFS deployment (clustering, HA, proper storage sizing, etc.), install the
[official RustFS Helm chart](https://charts.rustfs.com) separately and point `s3.*` at it directly
instead of using `rustfs.bundled`. Or use an external S3 service.

**`rustfs.ingress.host` must resolve to the same thing from both the end user's browser and from
inside the cluster.**

TLS is on by default (`rustfs.ingress.tls.enabled: true`), and requires you to set
`rustfs.ingress.tls.secretName` to a Secret containing your certificate, unless you want to use http.

If that certificate is self-signed, remember that the OpenProject **backend** connects to
`rustfs.ingress.host` too, not just the browser. Use the chart's [Root CA](#root-ca) option
(`egress.tls.rootCA`) for this.

Access credentials are randomly generated on first install and kept across upgrades (in a Secret
named `rustfs-credentials-auto-generated`, under the keys `RUSTFS_ACCESS_KEY` /
`RUSTFS_SECRET_KEY` — RustFS's own native env var names). The bucket named by `rustfs.bucketName`
(default `openproject`) is created automatically via a post-install/upgrade hook job. To use your
own credentials, set `rustfs.secret.existingSecret` to a Secret you control containing those same
two keys.

##### RustFS web console

The bundled RustFS instance also ships a web console under `/rustfs/console/` (e.g.
`https://s3.openproject.example.com/rustfs/console/`), if enabled (default false).

```yaml
rustfs:
  bundled: true
  ingress:
    host: s3.openproject.example.com
    consoleEnabled: true
```

To log in, use the same access key / secret key as the S3 credentials described above. By default
these are randomly generated; retrieve them with:

```bash
kubectl get secret -n <namespace> rustfs-credentials-auto-generated -o jsonpath='{.data.RUSTFS_ACCESS_KEY}' | base64 -d; echo
kubectl get secret -n <namespace> rustfs-credentials-auto-generated -o jsonpath='{.data.RUSTFS_SECRET_KEY}' | base64 -d; echo
```

If you configured `rustfs.secret.existingSecret` yourself instead, read the credentials from that
Secret's same two keys.

### Incoming E-Mails cron job (IMAP)

```yaml
stringData:
  imapUsername: inbox@mailprovider.com
  imapPassword: t*$SFdD*RfahVTnoDr&Caw96FJuU
```

## OpenShift

For OpenProject to work in OpenShift without further adjustments,
you need to use the following pod and container security context.

```
podSecurityContext:
  supplementalGroups: [1000]
  fsGroup: null

containerSecurityContext:
  runAsUser: null
  runAsGroup: null
```

By default OpenProject requests `fsGroup: 1000` in the pod security context, and also `1000` for both `runAsUser` and `runAsGroup` in the container security context.
You have to allow this using a custom SCC (Security Context Constraint) in the cluster. In this case you do not have to adjust the security contexts.
But the easiest way is the use of the security contexts as shown above.

Due to the default restrictions in OpenShift there may also be issues running
PostgreSQL and memcached. Again, you may have to create an SCC to fix this
or adjust the security contexts for these workloads.

Assuming no further options for both, simply disabling the security context values to use the default works as well.

```
postgresql:
  containerSecurityContext:
    enabled: false
  podSecurityContext:
    enabled: false

memcached:
  containerSecurityContext:
    enabled: false
  podSecurityContext:
    enabled: false
```

Backups (`backup.enabled`) of attachments stored in S3 either need an S3 CSI driver or a service account with the
`privileged` SCC for the backup pods, see [Backups of S3 attachments](#backups-of-s3-attachments).

If Openshift routes with TLS termination `edge` are to be used, TLS of the ingress must be deactivated.

```
ingress:
  host: openproject.example.com
  annotations:
    # generate openshift route
    route.openshift.io/termination: "edge"
  # openshift router offers TLS on edge
  tls:
    enabled: false
```
