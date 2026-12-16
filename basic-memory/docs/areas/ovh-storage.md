---
title: ovh-storage
type: area_reference
permalink: home-ops/docs/areas/ovh-storage
area: ovh-storage
status: current
confidence: high
verified_at: '2026-08-03'
summary: Terraform in `provision/ovh/` provisions a set of OVH Cloud Project Object
  Storage buckets and one dedicated cloud-project user (`objectstore_operator` role)
  with an S3 credential and an inline bucket-scoped S3 policy. Buckets live in region
  `DE` and share the endpoint `s3.de.io.cloud.ovh.net`. OpenTofu state is client-side
  encrypted in the OVH S3 state bucket (key `ovh/terraform.tfstate`). The `just ovh apply` recipe also pushes freshly issued S3 credentials
  and metadata back into the `HomeOps/ovh` 1Password item via `op item edit` — that
  item is the single source from which the in-cluster VolSync/Kopia and resticprofile
  consumers read.
verified_against:
- provision/ovh/main.tf
- provision/ovh/variables.tf
- provision/ovh/terraform.tfvars
- provision/ovh/buckets.tf
- provision/ovh/user.tf
- provision/ovh/mod.just
- provision/ovh/CLAUDE.md
- provision/CLAUDE.md
drift_risk: The Terraform-managed bucket name list (`S3_BUCKET_NAMES`) and the inline
  S3 policy ARNs are the cluster backup contract — renaming or removing a bucket silently
  breaks live VolSync/Kopia and resticprofile consumers whose ExternalSecret + repository
  URLs reference those names. Credentials are issued at apply time and only persist
  in 1Password via the `just ovh apply` post-step; running `terraform apply` outside
  the just recipe skips that sync. The OVH provider uses long-lived application/consumer
  keys, not a token — rotation has wide blast radius. The S3 policy is intentionally
  full-access (`s3:*`) on each bucket, with separation only at the bucket boundary.
tags:
- area-reference
- ovh-storage
- provision
- terraform
- backup
---

# ovh-storage — current state

## Metadata (observation-form, schema validation)

- [area] ovh-storage
- [status] current
- [confidence] high
- [verified_at] 2026-08-03

## Summary

`provision/ovh/` is the Terraform source of truth for the OVH Cloud Project Object Storage assets that back the cluster's two backup planes. It declares:

- a set of buckets generated from the `S3_BUCKET_NAMES` variable (comma-and-space-separated list), all in OVH region `DE`, exposed via the endpoint `s3.de.io.cloud.ovh.net`
- one dedicated OVH Cloud Project user (`objectstore_operator` role, description from `OVH_S3_USER`)
- an S3 credential bound to that user
- an inline S3 policy granting `s3:*` on each bucket (and its objects), scoping the credential to exactly the bucket set

The engine is OpenTofu; state lives in the OVH S3 state bucket (key `ovh/terraform.tfstate`, S3 lockfile), state and plan encrypted with `enforced = true` ([[AD-027-opentofu-encrypted-state]]). All OVH credentials, the bucket list, the state bucket credential and the passphrase come in as env vars rendered from 1Password (state items in the Private vault) through `op run --no-masking --env-file=./.env -- tofu ...`.

The `just ovh apply` recipe is the single supported apply path: after `terraform apply` it reads six outputs (`s3_user_id`, `s3_username`, `s3_user_description`, `s3_access_key`, `s3_secret_key`, `s3_endpoint`) as JSON and pushes them back into the 1Password item `HomeOps/ovh` via `op item edit`. That item is the contract surface for the in-cluster consumers — VolSync/Kopia (`kubernetes/components/volsync/` + `kubernetes/apps/volsync-system/`) and the file-level resticprofile workload (`kubernetes/apps/selfhosted/resticprofile/`) — which fetch the values via External Secrets.

## Components

- [component] OpenTofu S3 backend + encryption — OVH state bucket, key `ovh/terraform.tfstate`, `use_lockfile`, pbkdf2 + aes_gcm enforced for state and plan, `required_version = "~> 1.10"` (provision/ovh/main.tf)
- [component] OVH provider — `ovh/ovh` pinned (provision/ovh/main.tf:12-16)
- [component] null provider — `hashicorp/null` (provision/ovh/main.tf:18-21)
- [component] OVH provider auth — `endpoint` from `OVH_ENDPOINT` (default `ovh-eu` per terraform.tfvars), plus the long-lived `application_key` / `application_secret` / `consumer_key` triple (provision/ovh/main.tf:25-30 + terraform.tfvars:1)
- [component] Buckets — `ovh_cloud_storage_object_bucket.backup` (API v2; replaced the deprecated `ovh_cloud_project_storage` at the 2026-12-16 import) `for_each` over `local.bucket_names` (parsed from comma-and-space-separated `S3_BUCKET_NAMES`), region pinned to `DE`, `versioning = { status = "DISABLED" }` written out (provision/ovh/buckets.tf). The consumer key needs `/publicCloud/project/*` for the v2 calls.
- [component] Endpoint output — `s3_endpoint` = `s3.de.io.cloud.ovh.net` (derived from `local.region`) (provision/ovh/buckets.tf:13-15)
- [component] Object-store user — `ovh_cloud_project_user.object_store_user` with role `objectstore_operator` and `description` from `OVH_S3_USER` (provision/ovh/user.tf:1-5)
- [component] Public Cloud project ID — `var.OVH_CLOUD_SERVICE_NAME` (provision/ovh/variables.tf:24-27) is the `service_name` on EVERY managed resource: the buckets (buckets.tf:8), the object-store user (user.tf:2) and the S3 policy (user.tf:13). Required TF_VAR from `.env`; without it nothing in this area resolves.
- [component] S3 credential — `ovh_cloud_project_user_s3_credential.object_store_user` issued for the user (provision/ovh/user.tf:7-10)
- [component] S3 policy — `ovh_cloud_project_user_s3_policy.object_store_user`, single statement `FullAccess`, `Effect=Allow`, `Action=["s3:*"]`, `Resource=[arn:aws:s3:::<bucket>, arn:aws:s3:::<bucket>/*]` for each bucket in `local.bucket_names` (provision/ovh/user.tf:12-29)
- [component] Outputs — `s3_user_id`, `s3_username` (sensitive), `s3_user_description`, `s3_access_key` (sensitive), `s3_secret_key` (sensitive), `s3_endpoint` (provision/ovh/buckets.tf:13-15 + user.tf:31-54)
- [component] Just recipes — `init`, `plan`, `apply` (with 1P sync), `unlock` — all wrap `op run --no-masking --env-file=./.env -- tofu ...` (provision/ovh/mod.just)
- [component] Post-apply 1Password sync — `just ovh apply` reads `terraform output -json` and runs a single `op item edit ovh --vault HomeOps` updating six fields (`ovh_s3_user_id`, `ovh_s3_username`, `ovh_s3_user_description`, `ovh_s3_access_key`, `ovh_s3_secret_key`, `ovh_s3_endpoint`) (provision/ovh/mod.just:26-50)

## Claims (verified against repo)

- [claim] "State lives client-side encrypted in the OVH S3 state bucket, key `ovh/terraform.tfstate`; the object holds only `encrypted_data`" (evidence: repo + live S3 read, ref: provision/ovh/main.tf, verified: 2026-12-16)
- [claim] "OVH provider `ovh/ovh` is pinned (no Renovate disable annotation observed)" (evidence: repo, ref: provision/ovh/main.tf:12-16, verified: 2026-06-20)
- [claim] "OVH provider authenticates with the long-lived application_key + application_secret + consumer_key triple plus an endpoint (`ovh-eu` per the in-repo tfvars) — no API token model" (evidence: repo, ref: provision/ovh/main.tf:25-30 + terraform.tfvars:1, verified: 2026-06-20)
- [claim] "All buckets are created in region `DE` and the derived public endpoint is `s3.de.io.cloud.ovh.net`" (evidence: repo, ref: provision/ovh/buckets.tf:1-15, verified: 2026-06-20)
- [claim] "Bucket set is driven by `var.S3_BUCKET_NAMES` — a comma-and-space-separated string parsed into a set; adding or removing a bucket requires editing that var and re-applying, not editing buckets.tf" (evidence: repo, ref: provision/ovh/variables.tf:29-32 + buckets.tf:1-11, verified: 2026-06-20)
- [claim] "Exactly one OVH Cloud Project user is created (`role_names = ["objectstore_operator"]`), with a single S3 credential and a single S3 policy attached" (evidence: repo, ref: provision/ovh/user.tf:1-29, verified: 2026-06-20)
- [claim] "The S3 policy is a single Allow statement `s3:*` scoped to the same bucket set as `local.bucket_names` — both the bucket ARN and the object ARN are granted" (evidence: repo, ref: provision/ovh/user.tf:12-29, verified: 2026-06-20)
- [claim] "`just ovh apply` does two things in sequence: (1) `terraform apply` via `op run`, (2) a single `op item edit ovh --vault HomeOps` that writes six fields (`ovh_s3_user_id`, `ovh_s3_username`, `ovh_s3_user_description`, `ovh_s3_access_key`, `ovh_s3_secret_key`, `ovh_s3_endpoint`) using outputs parsed from a single `terraform output -json` call" (evidence: repo, ref: provision/ovh/mod.just:26-50, verified: 2026-06-20)
- [claim] "The post-apply 1Password sync uses `jq -er` so a missing or null output aborts the recipe rather than silently writing empty fields" (evidence: repo, ref: provision/ovh/mod.just:33-43, verified: 2026-06-20)
- [claim] "The 1Password `HomeOps/ovh` item is the contract surface for the in-cluster consumers — VolSync/Kopia and resticprofile both read `ovh_s3_*` from this item via External Secrets; Terraform itself never reaches the cluster" (evidence: repo, ref: provision/ovh/CLAUDE.md:7-14,20, verified: 2026-08-03)
- [claim] "Four operational entry points exist: `just ovh init|plan|apply|unlock`; `unlock` wraps `terraform force-unlock` for state recovery" (evidence: repo, ref: provision/ovh/mod.just:16-55, verified: 2026-06-20)

## Drift Risk

- [drift] The bucket name set (`S3_BUCKET_NAMES`) and the policy ARNs are the cluster backup contract. Renaming or removing a bucket silently breaks live VolSync/Kopia ReplicationSources and the resticprofile repo whose URLs and ExternalSecret keys reference those names. There is no automated rename or migration helper.
- [drift] The post-apply 1Password sync is a Just-recipe-side concern, not a Terraform output sink — running `terraform apply` outside `just ovh apply` skips the sync and leaves the in-cluster consumers stale with the old credentials. Worse, on credential rotation the old credential is revoked at OVH side, so the cluster breaks until 1Password is re-synced. The recipe-only contract is documented in `provision/ovh/CLAUDE.md` but not enforced.
- [drift] The OVH provider uses long-lived `application_key` / `application_secret` / `consumer_key` credentials. There is no equivalent of the Cloudflare API Token model — rotation has wide blast radius.
- [drift] The S3 policy grants full S3 access (`s3:*`) on each bucket. Separation between backup planes (VolSync/Kopia vs resticprofile) relies on bucket boundaries only — a compromised credential can read or destroy snapshots in any bucket in the set, including its own.
- [drift] No bucket-level versioning, object-lock, or lifecycle rules are declared in Terraform; if any are set on the OVH side via Console or CLI they will not be tracked here. Renovate or upstream provider bumps that add new fields could silently propose drift.

## Open Questions / Gaps

- [gap] Live state last validated 2026-12-16: after the import `just ovh plan` reported "No changes".
- [gap] The actual bucket name list is supplied through `TF_VAR_S3_BUCKET_NAMES` (1Password-backed `.env`) and is not visible in the repo. Cross-checking that the in-cluster ReplicationSources, repository templates, and resticprofile config all reference exactly the same bucket names is left to a downstream contract review under volsync-backup and resticprofile-backup.
- [gap] No formal disaster-recovery runbook for a lost state or passphrase; the 2026-12-16 cut-over showed a rebuild by `import` blocks works (2 buckets, user, credential, policy).
- [gap] No backup of the 1Password `HomeOps/ovh` item itself is captured here — if that item is lost, the only way to restore the in-cluster credentials is to re-run `just ovh apply` (which rotates the S3 credential) and re-sync.

## Relations

- relates_to [[volsync-backup]]
- relates_to [[resticprofile-backup]]
- relates_to [[external-secrets]]
- part_of [[home-ops-platform]]
- relates_to [[AD-027-opentofu-encrypted-state]]

## Update 2026-08-03 — staleness re-verification

Full re-verification against the HCL source as part of the `area-reference-staleness-audit`
roadmap item. Previous `verified_at` was 2026-06-20. Verdict: MINOR-DRIFT — the cleanest note in
the audit so far. Every `verified_against` path still existed, the whole summary was accurate, and
13 of 14 claims re-verified true with zero wrong statements.

- [correction] One evidence citation pointed at a blank line (`provision/ovh/CLAUDE.md:15-15`). The
  supporting content is at :14 (downstream consumer chain) and :20 (the recipe-only credential-sync
  contract). Citation fixed to `:7-14,20`.
- [addition] `OVH_CLOUD_SERVICE_NAME` was never named in the note even though it is the
  `service_name` on every single managed resource. Added as a component.
- [observation] The concrete bucket list stays unverifiable by design: it arrives via
  `TF_VAR_S3_BUCKET_NAMES` from the 1Password-backed `.env`, which this audit does not read. The
  note already flagged that as a gap and the flag is still correct.

## Update 2026-12-16 — OpenTofu cut-over and key rotation

- [observation] The backup user's S3 credential was rotated after HCSEC-2026-64 (the old one sat in the HCP state); all 25 ExternalSecrets reading `HomeOps/ovh` were re-synced and VolSync and resticprofile verified before the old key was deleted ([[hcp-terraform-incident-response]] step 2).
- [observation] The stack moved to OpenTofu with encrypted S3 state ([[tofu-encrypted-state-migration]], e047e91cf); state rebuilt by import, buckets now `ovh_cloud_storage_object_bucket`; `just ovh apply` rewrote identical values into `HomeOps/ovh`.
