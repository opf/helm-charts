---
"openproject": patch
---

Allow customizing the path inside the S3 attachments bucket to be backed up.
Set it to `""` to back up the whole bucket, e.g. when several OpenProject instances
share it under different prefixes.

Snapshots taken from now on have `openproject.sql` and `files/` or `uploads/` at the root instead of `attachment/` and `custom_style/`.
