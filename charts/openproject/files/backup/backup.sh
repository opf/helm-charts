#!/bin/bash
# Snapshots /mnt/backup:
#   /mnt/backup/openproject.sql  the database dump written by dump-db.sh
#   /mnt/backup/files            attachments stored locally: the attachments storage directory
#                                on the assets PVC (e.g. with attachment/ and custom_style/)
#   /mnt/backup/uploads          attachments stored in S3: the OpenProject bucket, or the prefix
#                                of it given in ATTACHMENTS_PATH ("uploads" by default)
# Both are mounts: of the assets PVC, of the bucket provided as a volume, or of the bucket
# mounted here via rclone/fuse.
# It's below /mnt as AppArmor's fusermount3 profile (e.g. on Ubuntu nodes) only allows FUSE
# mounts in a few places like /mnt.
set -e
set -o pipefail
set -u

: "$BACKUP_ENDPOINT"
: "$BACKUP_BUCKET"
: "$BACKUP_ACCESS_KEY_ID"
: "$BACKUP_SECRET_ACCESS_KEY"
: "$KOPIA_CACHE_DIRECTORY"
: "$KOPIA_PASSWORD"

BACKUP_MONITOR_HEARTBEAT_URL="${BACKUP_MONITOR_HEARTBEAT_URL:-}"
BACKUP_REGION="${BACKUP_REGION:-}"
# "s3": mount the OpenProject S3 bucket via rclone/fuse then snapshot it
# "local": snapshot the assets PVC directly
ATTACHMENTS_STORAGE="${ATTACHMENTS_STORAGE:-local}"
# The prefix of the OpenProject S3 bucket to back up ("" for the whole bucket).
ATTACHMENTS_PATH="${ATTACHMENTS_PATH:-}"

BACKUP_ENDPOINT_HOST="$(echo "$BACKUP_ENDPOINT" | sed -E 's/^https?:\/\///')"
REPO_OPTS="--endpoint $BACKUP_ENDPOINT_HOST --bucket $BACKUP_BUCKET --access-key $BACKUP_ACCESS_KEY_ID --secret-access-key $BACKUP_SECRET_ACCESS_KEY"
if [ -n "$BACKUP_REGION" ]; then
  REPO_OPTS="$REPO_OPTS --region $BACKUP_REGION"
fi
# An endpoint given with an explicit http:// prefix is accessed without TLS.
if echo "$BACKUP_ENDPOINT" | grep -q '^http://'; then
  REPO_OPTS="$REPO_OPTS --disable-tls"
fi

set +e
kopia repository connect s3 $REPO_OPTS &> /tmp/kopia.output
connect_exit_code=$?
set -e

if [ "$connect_exit_code" -ne 0 ]; then
  if grep -q "repository not initialized" /tmp/kopia.output; then
    # The bucket itself must already exist; it is not created by the chart.
    echo "Initializing kopia repository"
    kopia repository create s3 $REPO_OPTS
  else
    echo "Failed to connect to kopia repo"
    cat /tmp/kopia.output
    exit 1
  fi
fi

if [ "$ATTACHMENTS_STORAGE" = "s3" ]; then
  : "$OPENPROJECT_FOG_CREDENTIALS_AWS__ACCESS__KEY__ID"
  : "$OPENPROJECT_FOG_CREDENTIALS_AWS__SECRET__ACCESS__KEY"
  : "$OPENPROJECT_FOG_CREDENTIALS_REGION"
  : "$OPENPROJECT_FOG_DIRECTORY"

  # Like OpenProject (fog), use the endpoint (s3.endpoint) or else host and port (s3.host, s3.port).
  # Without either, the bucket is on AWS S3 and rclone derives the endpoint from the region.
  s3_endpoint="${OPENPROJECT_FOG_CREDENTIALS_ENDPOINT:-}"
  s3_host="${OPENPROJECT_FOG_CREDENTIALS_HOST:-}"
  s3_port="${OPENPROJECT_FOG_CREDENTIALS_PORT:-}"
  if [ -z "$s3_endpoint" ] && [ -n "$s3_host" ]; then
    s3_endpoint="https://$s3_host${s3_port:+:$s3_port}"
  fi

  rclone_opts=(
    env_auth false
    access_key_id "$OPENPROJECT_FOG_CREDENTIALS_AWS__ACCESS__KEY__ID"
    secret_access_key "$OPENPROJECT_FOG_CREDENTIALS_AWS__SECRET__ACCESS__KEY"
    region "$OPENPROJECT_FOG_CREDENTIALS_REGION"
    location_constraint "$OPENPROJECT_FOG_CREDENTIALS_REGION"
    acl private
  )
  if [ -n "$s3_endpoint" ]; then
    rclone_opts+=(provider Other endpoint "$s3_endpoint")
  else
    rclone_opts+=(provider AWS)
  fi

  rclone config create remote-files s3 "${rclone_opts[@]}"

  # Run in the background rather than with --daemon, which discards the mount's errors, so
  # they end up in the container log. The mount goes away together with the container.
  mkdir -p /mnt/backup/uploads
  rclone mount --read-only "remote-files:/$OPENPROJECT_FOG_DIRECTORY${ATTACHMENTS_PATH:+/$ATTACHMENTS_PATH}" /mnt/backup/uploads &
  mount_pid=$!

  for _ in $(seq 1 30); do
    mountpoint -q /mnt/backup/uploads && break
    kill -0 "$mount_pid" 2> /dev/null || break
    sleep 1
  done
  if ! mountpoint -q /mnt/backup/uploads; then
    echo "Failed to mount the attachments bucket."
    exit 1
  fi
fi

kopia cache set \
  --cache-directory "$KOPIA_CACHE_DIRECTORY" \
  --metadata-cache-size-mb=250 \
  --content-cache-size-limit-mb=250

kopia policy set --global \
  --keep-annual 0 \
  --keep-hourly 0 \
  --keep-monthly 6 \
  --keep-weekly 24 \
  --keep-daily 168 \
  --keep-latest 42 \
  --compression zstd-fastest

# A fixed source, independent of the user the container runs as (root with FUSE, else the
# OpenProject user) and of where the files are mounted, so all snapshots form one history
# whichever way attachments are mounted.
kopia snapshot create /mnt/backup --override-source "openproject@backup-cronjob:/backup"

echo "[$(date)] Full backup complete"

/scripts/heartbeat.sh "$BACKUP_MONITOR_HEARTBEAT_URL"
