---
"openproject": patch
---

Fix `helm upgrade --wait` (and Terraform's `helm_release`) timing out after enabling backups with a `WaitForFirstConsumer` StorageClass: a short-lived Job per kopia cache PVC now mounts it right away so it becomes Bound instead of staying Pending until the backup CronJobs first run. Set `backup.cache.bindJob.annotations` to annotate these Jobs, e.g. as Argo CD hooks.

Document the `persistence.existingClaim` option in `values.yaml`.
