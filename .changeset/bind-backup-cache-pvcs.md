---
"openproject": patch
---

Fix `helm upgrade --wait` (and Terraform's `helm_release`) timing out after enabling backups with a `WaitForFirstConsumer` StorageClass: a short-lived Job now mounts the kopia cache PVCs right away so they become Bound instead of staying Pending until the backup CronJobs first run.

Document the `persistence.existingClaim` option in `values.yaml`.
