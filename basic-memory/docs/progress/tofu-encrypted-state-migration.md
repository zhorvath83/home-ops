---
title: tofu-encrypted-state-migration
type: roadmap
permalink: docs/progress/tofu-encrypted-state-migration
topic: Encrypted, self-hosted IaC state after HCP Terraform - OpenTofu client-side
  encryption as the primary control, secret-light state where it comes for free, rebuilt
  by import
status: done
priority: high
created: 2026-12-13
scope: Move the three provider stacks (cloudflare, ovh, pocket-id) off HCP Terraform
  onto an OpenTofu S3 backend on a new, dedicated OVH bucket with enforced client-side
  state+plan encryption, rebuilding state by import so the migration does not depend
  on HCP coming back. A fully enforced secret-free state is explicitly out of scope.
rationale: HCP Terraform (HCSEC-2026-64) disclosed every state stored there. Client-side
  encryption removes the backend as a disclosure path. Once the state is ciphertext,
  the residual risk sits in 1Password and the workstation, which a secret-free state
  would not reduce. Narrowed by the owner 2026-12-13, decisions closed 2026-12-14.
options:
- 'Engine: OpenTofu ~> 1.10 with client-side state+plan encryption - CHOSEN, pending
  the Phase 0 spike; Terraform + S3 without encryption is the fallback only if the
  spike fails'
- 'State bucket: new dedicated OVH Object Storage bucket + dedicated least-privilege
  user, versioning - CHOSEN (owner 2026-12-14); NAS-hosted S3 and Cloudflare R2 rejected'
- 'Execution: just recipes on the workstation - KEEP; tofu-controller in Flux deferred
  (separate decision, see revisit_when)'
related_areas:
- cloudflare
- ovh-storage
- iam
- external-secrets
updated: 2026-12-14
---

> Originally at `docs/roadmap/tofu-encrypted-state-migration`. Moved to `docs/progress/` upon completion per the project's "Fully implemented roadmap items → progress/" convention.

# Encrypted IaC state after HCP Terraform - encryption first, secret-light, rebuilt by import

## Metadata (observation-form, schema validation)

- [topic] Encrypted, self-hosted IaC state, rebuilt by import, independent of HCP's return
- [status] done (2026-12-16): all phases complete; HCP org, workspaces and token gone; step 13 verified on Renovate PR #4945.
- [priority] high
- [created] 2026-12-13
- [relates_to] [[hcp-terraform-incident-response]]
- [relates_to] [[cloudflare-api-token-migration]]
- [blocked_by] [[hcp-terraform-incident-response]] (containment: rotations, tunnel and orphan cleanup live there)

## Ownership

- [scope] This note owns everything after containment: engine, backend, encryption, state rebuild, tooling, provider supply chain, HCP teardown.
- [scope] [[hcp-terraform-incident-response]] owns the trigger, the exposure inventory and the short-term containment.
- [scope] Scoped Cloudflare credentials are owned by [[cloudflare-api-token-migration]], not by this note. Its permission list predates the 66e144401 decommission (tunnel, Access, WAF, cache rules, bot management, managed transforms are gone) and must be narrowed when it is picked up.

## Decision record

- [decision] (2026-12-13) Client-side state encryption is the primary control; a fully enforced secret-free state is dropped as overkill.
- [decision] (2026-12-13) Existing secrets may stay in the encrypted state (OVH S3 credential, newly created Pocket ID client secrets); no custom OVH API minting, no hard check-state gate.
- [decision] (2026-12-13) Migration path is import-based; pulling the old state from HCP is an optional shortcut only.
- [decision] (2026-12-14) State bucket: a new, dedicated OVH Object Storage bucket, `<state-bucket>` (`tofu-state` was refused with 409: the S3 namespace is shared across OVH customers).
- [decision] (2026-12-14) The encryption passphrase and the state bucket credential live in the 1Password Private vault, not in HomeOps: HomeOps is readable by the in-cluster 1Password Connect, and neither item has a cluster consumer.
- [decision] (2026-12-14) No Object Lock and no S3 versioning on the backup buckets: Kopia/restic keep their own snapshot history, so the backup buckets stay as they are and this note does not touch them.
- [decision] (2026-12-14) No rollback path to HCP; the migration is forward-only.
- [reason] After encryption, the dominant exposure is 1Password and the workstation. A secret-free state does not reduce either.
- [revisit_when] State or passphrase would move into the cluster or CI (tofu-controller, GitHub Actions): then re-evaluate secret-free state, because the key would sit next to the data.

## Control set

1. **Enforced client-side encryption**: OpenTofu `encryption` block, pbkdf2 + aes_gcm, `state` and `plan` both `enforced = true`, so an unencrypted write is refused.
2. **Passphrase separated from the secrets it protects**: its own item in the 1Password Private vault, injected through the existing `op run --env-file` pattern. One passphrase for all three stacks. Losing it means a full re-import, so it is backed up with the 1Password account.
3. **Secret-light where it is free**: imported Pocket ID clients keep `client_secret` null in state; the OVH user password stays null after import. The OVH S3 credential secret is always in state (see Evidence). Not enforced for newly created clients.
4. **Rotation runbook** on the existing recipes (`just pocket-id rotate`, the out-of-band OVH credential rotation from the incident note), so a leaked secret is replaced in minutes.
5. **Optional inventory**: a non-failing `just <stack> state-inventory` listing sensitive attributes in state, for awareness only.

## State bucket design

- [design] Dedicated OVH bucket for IaC state only, one object key per stack (`cloudflare/terraform.tfstate`, `ovh/...`, `pocket-id/...`); never a VolSync/restic backup bucket.
- [design] Created by hand outside every stack (no bootstrap loop); the ovh stack keeps managing only the backup buckets (`S3_BUCKET_NAMES`).
- [design] Dedicated OVH object-store user (created by hand, not in the ovh stack) with an S3 policy on this bucket only: `s3:ListBucket` on the bucket, `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on `bucket/*`. The backup user's policy does not reach it, and it does not reach the backup buckets.
- [design] Versioning on, lifecycle rule expiring noncurrent versions after 90 days. No Object Lock (the `.tflock` churn would accumulate retained versions).
- [design] Same OVH project and region (DE) as the backups.
- [design] Not committed: bucket name and the state user's keys. 1Password Private vault item `ovh-tofu-state` (category API Credential) holds the bucket name, region, endpoint, user ID and the state user's access/secret key; the Private vault item `tofu-state-passphrase` holds the passphrase. The endpoint (`s3.de.io.cloud.ovh.net`) is already public in `provision/ovh/buckets.tf` and may be committed.

## Backend and encryption shape (per stack, draft for the spike)

```hcl
variable "TOFU_STATE_BUCKET" {
  type = string
}

variable "TOFU_STATE_PASSPHRASE" {
  type      = string
  sensitive = true
}

terraform {
  required_version = "~> 1.10"

  backend "s3" {
    bucket                      = var.TOFU_STATE_BUCKET
    key                         = "<stack>/terraform.tfstate"
    region                      = "de"
    endpoints                   = { s3 = "https://s3.de.io.cloud.ovh.net" }
    use_path_style              = true
    use_lockfile                = true
    skip_credentials_validation = true
    skip_region_validation      = true
  }

  encryption {
    key_provider "pbkdf2" "state" {
      passphrase = var.TOFU_STATE_PASSPHRASE
    }
    method "aes_gcm" "state" {
      keys = key_provider.pbkdf2.state
    }
    state {
      method   = method.aes_gcm.state
      enforced = true
    }
    plan {
      method   = method.aes_gcm.state
      enforced = true
    }
  }
}
```

- [design] Backend credentials come only from `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` in each stack's `.env` (op:// references to `ovh-tofu-state`), never from a variable: the OpenTofu docs advise against secrets in backend variables. No stack uses the AWS provider, so these variables reach only the backend.
- [design] `TF_VAR_TOFU_STATE_BUCKET` and `TF_VAR_TOFU_STATE_PASSPHRASE` are added to each `.env` as op:// references; both are early-evaluated (backend and key provider).
- [tradeoff] The encryption block is repeated in three root modules (~15 lines each). Root modules cannot share a block, and `TF_ENCRYPTION` would move the `enforced` flag out of the reviewed code, so the repetition is kept on purpose.
- [design] (2026-12-14, spike step 4) Only two skip flags are needed: without `skip_credentials_validation` init fails calling STS (`sts.de.amazonaws.com`: no such host), without `skip_region_validation` init fails with "Invalid region value". `skip_requesting_account_id`, `skip_metadata_api_check` and `skip_s3_checksum` were dropped: init, a state-writing apply and a plan all pass without them.

## Evidence

### Verified 2026-12-13

- [fact] OpenTofu 1.13.11 is the latest stable. State+plan encryption since 1.7; early-evaluated variables in backend and encryption since 1.8; native S3 lockfile since 1.10.
- [fact] Every provider at the pinned version is on registry.opentofu.org: ovh 2.26.0, trozz/pocketid 2.5.0, cloudflare 5.30.0.
- [fact] Committed lock hashes match the OpenTofu registry artifacts (darwin_arm64, linux_amd64) for ovh, pocketid, cloudflare. hashicorp/* providers resolve to opentofu forks with different hashes; they are removed anyway (step 11).
- [fact] No version-sensitive language features in provision/*.tf (moved, removed, import, check, ephemeral, provider functions).
- [fact] tflint 0.66 accepts `encryption {}` and `backend "s3"`.
- [fact] Renovate supports the OpenTofu registry through a packageRules `registryUrls` override and computes lock hashes via the OpenTofu API.
- [fact] mise package `aqua:opentofu/opentofu` exists and verifies the cosign signature.
- [fact] OVH Object Storage supports If-None-Match conditional writes (needed by use_lockfile) and versioning.
- [fact] Import IDs: cloudflare_zone `<zone_id>`, cloudflare_dns_record `<zone_id>/<record_id>`, cloudflare_notification_policy `<account_id>/<policy_id>`, cloudflare_zone_dnssec and cloudflare_universal_ssl_setting `<zone_id>`, ovh_cloud_project_storage `<service>/<region>/<name>`, ovh_cloud_project_user_s3_policy `<service>/<user_id>`, pocketid_group passthrough `id` (UUID).

### Verified 2026-12-14 (provider source at the pinned tags)

- [fact] pocketid 2.5.0: the client's internal `id` IS the `client_id` (`OIDCClientCreateRequest.ClientID` is sent as `json:"id"`, internal/client/models.go:79). Our `client_id` is the map key in clients.yaml, so the import ID of `pocketid_client.this["<app>"]` is the app name, and a secret regeneration never changes it.
- [fact] pocketid 2.5.0: Read never touches `client_secret` (client_resource.go:572); the attribute is Optional+Computed with UseStateForUnknown, and Update rotates only when the config sets a different value (client_resource.go:786). After import the secret stays null, and a secret regenerated in the UI is never seen by the provider.
- [fact] Pocket ID 2.19.3 runs in the cluster; from 2.14 a client can hold several secrets (`POST /api/oidc/clients/{id}/secrets`, `DELETE .../secrets/{secretId}`, `GET .../secrets` lists them without values). A new secret does not revoke the old one by itself.
- [fact] ovh 2.26.0: `ovh_cloud_project_user_s3_credential` import ID is `<service>/<user_id>/<access_key>`; its Read POSTs `/cloud/project/{s}/user/{u}/s3Credentials/{access}/secret` on every refresh, so the secret key is in state after import and `just ovh apply`'s output sync keeps working.
- [fact] ovh 2.26.0: `ovh_cloud_project_user` import ID is `<service>/<user_id>`; Read does not set `password` (stays null) nor `role_names`, so the first plan after import shows an in-place `role_names` update. `description` is ForceNew but is read back, so it does not force a replacement.
- [fact] `just pocket-id sync-secrets` reads every client's secret with `jq -er` and aborts on null; it also refuses when no secret exists. After an import every client's secret is null, so the recipe (and therefore `just pocket-id apply`) fails until it is changed (step 8).
- [fact] Unused providers: cloudflare declares integrations/github, hashicorp/external and hashicorp/random with no reference; its lock also carries hashicorp/http and hashicorp/null. ovh declares hashicorp/null with no reference. pocket-id is clean.
- [fact] The root `.tflint.hcl` is NOT applied by the pre-commit hook: `tflint --recursive` from the repo root looks for a config in each module directory and falls back to defaults. When forced with `--config`, it fails: plugins `cloudflare` and `ovh` declare no `source` and do not exist. The hook hides this, because `tflint --init` output goes to /dev/null. The default preset does not include `terraform_unused_required_providers`, which is why the unused providers were never flagged.
- [fact] `required_version = "~> 1.0"` in all three stacks. The features used need: encryption 1.7, early-evaluated variables 1.8, S3 use_lockfile 1.10.

### Open

- [fact] (2026-12-15) Phase 0 executed: init, round-trip, lockfile and all three import plans passed; cloudflare is cut over.
- [fact] (2026-12-14) The existing OVH consumer key (1Password Private/OVHcloud, used by the ovh stack) is validated, never expires, and grants GET/PUT/PATCH/POST/DELETE on `/cloud/project/*`.
- [fact] (2026-12-14) OVH consumer key access rules match paths without the API version: `/publicCloud/project/*` grants v2 `/v2/publicCloud/project/...`, while a rule written `/v2/...` is accepted and grants nothing.
- [design] Account identifiers stay out of git: the state bucket name, the object-store user ID, the OVH application ID and the consumer key credential IDs live in 1Password (Private `ovh-tofu-state`, Private `OVHcloud`). This note uses labels: `<state-bucket>`, `<state-user-id>`, the `terraform` application, and `old-key` (created 2026-04-19, v1 rules only), `v2-test-key` (`/v2/...` rule form, granted nothing), `current-key` (v1 + `/publicCloud/project/*`, the only key left), `temp-key` (1-hour credential-revoke key).
- [fact] (2026-12-14) OVH API v1 (`/cloud.json`): `POST /cloud/project/{s}/region/{r}/storage` (model `cloud.StorageContainerCreation`) takes `versioning`, `lifecycle` (rules with `noncurrentVersionExpiration.noncurrentDays`) and `encryption` in one call; `PUT .../storage/{name}/lifecycle` exists separately. Users: `POST /cloud/project/{s}/user`, `POST .../user/{id}/s3Credentials`, `POST .../user/{id}/policy`.
- [gap] Whether the S3 side honours the lifecycle rule is only provable by reading it back (Phase 0 step 3).

## Plan

### Phase 0 - spike (blocking; read-only towards every managed resource)

All spike runs use `mise exec aqua:opentofu/opentofu@1.13.11 -- tofu` without touching `.mise.toml`, on scratch copies under `$TMPDIR`, never in the repo tree.

1. [done] (2026-12-14) Static check on scratch copies (`/tmp/claude/spike`, repo layout mirrored), tofu 1.13.11 installed by mise (aqua cosign/slsa verification on): `init -backend=false`, `providers lock` (darwin_arm64, linux_amd64), `validate` rc=0 on all three stacks. Results:
   - Lock files: only the used provider remains per stack, and every hash (h1 + zh) regenerated from registry.opentofu.org is identical to the committed lock: cloudflare 17/17, ovh 26/26, pocketid 21/21. The cut-over keeps the same artifacts.
   - Signatures: ovh and cloudflare install "signed"; trozz/pocketid installs with "Signature validation was skipped" because the OpenTofu registry holds no GPG key for it. Today's artifacts are identical to the ones Terraform verified, but future pocketid upgrades are not signature-checked by tofu (step 15).
   - Deprecation: `ovh_cloud_project_storage` is deprecated in ovh 2.26.0 ("Use ovh_cloud_storage_object_bucket instead"); already true under Terraform. Owner decision 2026-12-14: import the backup buckets straight into `ovh_cloud_storage_object_bucket` during the rebuild (step 7).
   - Cloudflare: 3 "Relative DNS record name" warnings (e.g. `towonel_edge` name "edge"); the import plan (step 5) shows whether they cause a diff.
   - fmt: cloudflare `dns_records.tf`, `main.tf`, `variables.tf`, `zone_settings.tf` fail `fmt -check`; pre-existing (`terraform fmt -check` fails on the repo files too); no fmt hook exists in pre-commit. ovh and pocket-id pass. Owner decision 2026-12-14: fix it in a separate `🎨 style(cloudflare)` commit before the cloudflare cut-over.
1b. [done] Prerequisite for the new bucket type: a new OVH consumer key. `ovh_cloud_storage_object_bucket` calls the Public Cloud API v2 (`/v2/publicCloud/project/{s}/storage/object/bucket`, resource_cloud_storage_object_bucket.go:506), and the current key is granted only `/cloud/project/*` on v1: `GET /v2/publicCloud/project/{s}/storage/object/bucket` answers 403 "This call has not been granted" (measured 2026-12-14). Request a key with the v1 rules kept (`ovh_cloud_project_user*` stay on v1) plus GET/POST/PUT/DELETE on the v2 project path, validate it in the browser (owner), store it in Private/OVHcloud, prove the v2 call returns 200, then revoke the old key.
   - (2026-12-14) Requested: same application, rules GET/POST/PUT/PATCH/DELETE `/cloud/project/*` + GET/POST/PUT/DELETE `/v2/publicCloud/project/*`; state pendingValidation. The pending consumer key sits in the Private/OVHcloud field `terraform-consumer-key-pending`; after validation it replaces `terraform-consumer-key` (the field `.env` references), the pending field is removed, and the owner revokes the old key in the OVH web console (the new key gets no `/me` rights on purpose).
   - (2026-12-14) Validated by the owner: new credentialId `v2-test-key` (the `terraform` application, unlimited, rules as requested) answers 200 on v1 `GET /cloud/project/{s}/user` but still 403 "This call has not been granted" on `GET /v2/publicCloud/project/{s}/storage/object/bucket`, `/v2/publicCloud/project/{s}` and `/v2/publicCloud/project`. So the rule form `/v2/publicCloud/project/*` does not grant v2 calls; neither the OVH docs (first-steps, apiv2 guide), the go-ovh README nor the provider docs state the correct v2 rule form. Old key: credentialId `old-key` (created 2026-04-19). Nothing swapped yet: `terraform-consumer-key` still holds the old key, the new one sits in `terraform-consumer-key-pending`.
    - (2026-12-14) Root cause: consumer key rule paths carry no API version. A rule written `/v2/...` is accepted at creation and grants nothing; `/publicCloud/project/*` grants `/v2/publicCloud/project/...` (stated in ovh/terraform-provider-ovh issue #1419, reproduced here). New key credentialId `current-key` (the `terraform` application, unlimited), rules GET/POST/PUT/DELETE on `/cloud/project/*` and `/publicCloud/project/*`: v1 user list 200, v2 bucket list 200. PATCH dropped on purpose: in provider 2.26.0 only resource_cloud_managed_database_analytics.go calls PATCH, and the ovh stack's resources call only `/cloud/project/` and `/v2/publicCloud/project/`. Swapped: `terraform-consumer-key` holds the new key, the pending field is removed; read through provision/ovh/.env it identifies as `current-key` and the v2 call answers 200. Revoked (2026-12-14) with a temporary key (credentialId `temp-key`, 1-hour validity, rules only GET `/me/api/credential`, GET/DELETE `/me/api/credential/*`): the script checked the credential set first ([`old-key`, `v2-test-key`, `current-key`, `temp-key`]), deleted `old-key` and `v2-test-key` (HTTP 200 each), confirmed [`current-key`, `temp-key`], then the temp key deleted itself (afterwards: 403 "This credential does not exist"); its 1Password field was removed. The `terraform` application now has exactly one consumer key, `current-key`, which still answers 200 on v2.
   - New type facts (ovh 2.26.0 source + docs/guides/public_cloud_resources_migration.md): import ID `<service_name>/<bucket_id>`, bucket_id = name on a single-region deployment, `<REGION>_<name>` on a multi-region one; `region` upper case; `encryption = { algorithm }` ("AES256"/"PLAINTEXT") and `versioning = { status = "ENABLED" }` are optional, non-computed attributes; an absent `object_lock` counts as DISABLED and a status change replaces the bucket. Read through the v2 API (2026-12-14): bucket ids have the `DE_<name>` form, so the import ID is `<service_name>/DE_<name>`; both backup buckets report no `encryption` block, `versioning.status = DISABLED`, `objectLock.status = DISABLED`, targetSpec equal to currentState. The config therefore sets no `encryption` and no `object_lock`; whether `versioning` must be written as `{ status = "DISABLED" }` or omitted is decided by the step 5 import plan (no bucket change allowed).
2. [done] (2026-12-14) Encryption round-trip on a local backend (tofu 1.13.11, the encryption block above, a random throwaway passphrase, one `terraform_data` carrying a marker string):
   - (a) state top-level keys are `encrypted_data, encryption_version, lineage, meta, serial`; the marker occurs 0 times. `meta` holds only the public pbkdf2 parameters (salt, 600000 iterations, sha512, key_length 32).
   - (b) `tofu plan -out` writes a file that is not a readable zip; the marker occurs 0 times.
   - (c) a different passphrase fails: "decryption failed for all attempted decryption failed for state", rc=1.
   - (d) a `TF_ENCRYPTION` override to `method.unencrypted` fails: "Unencrypted method is forbidden ... since the enforced flag is set", rc=1, and the state stays ciphertext.
3. [done] (2026-12-14) Bucket settings verified through the OVH API: versioning enabled, SSE AES256, lifecycle rule `expire-noncurrent-90d` (noncurrent versions after 90 days, incomplete multipart uploads after 7 days). The S3-side `get-bucket-*` calls are not possible with the state user by design (its policy grants no bucket-config action, AccessDenied observed), so the OVH API read-back is the evidence.
4. [done] Backend round-trip on that bucket under the key `spike/terraform.tfstate` with the shape above: (a) init + apply a `terraform_data`; (b) the downloaded object is ciphertext; (c) lock test: while an apply holds the lock (`local-exec sleep 60`), a second plan fails with "Error acquiring the state lock", and the `.tflock` object disappears afterwards; (d) remove skip_* flags one by one and keep only the ones OVH needs; (e) delete the spike key and all its versions.
   - (2026-12-14) Results (tofu 1.13.11): (a) init + apply pass; (b) the object holds only `encrypted_data`, `encryption_version` v0, `lineage`, `meta` (key `key_provider.pbkdf2.state`), `serial`, no plaintext; (c) while an apply held the lock, `spike/terraform.tfstate.tflock` existed and a second plan failed with "Error acquiring the state lock" (S3 PutObject 412, conditional write refused, Lock Info shows the holder); after the apply the `.tflock` object was gone; (d) see the skip flag design line; (e) deviation: the state user cannot list or delete object versions (`?versions` answers AccessDenied, the `TofuState` policy grants no version action, which is the desired least privilege: the tofu credential cannot purge state history). The current spike object was deleted (204, bucket KeyCount 0); its noncurrent versions (ciphertext of one `terraform_data`) expire through the 90-day lifecycle rule.
5. [done] Read-only import plan per stack on a local encrypted backend (no apply), with `imports.tf` (shape: step 7):
   - ovh: imports only + one in-place `role_names` update.
   - pocket-id: imports only + creates for clients not yet in the IdP; `client_secret` null on every imported client.
   - cloudflare: imports only + the Universal SSL change if it is still pending.
   - (2026-12-14) ovh [done]: `Plan: 5 to import, 0 to add, 1 to change, 0 to destroy`, the change is the expected `role_names` on the user. Two config facts found: the buckets need `versioning = { status = "DISABLED" }` written out (without it the plan removes the attribute, an in-place update on both buckets); the access key used in the credential import ID must be a non-sensitive variable ("The import id cannot be sensitive"). The imported credential's `secret_access_key` is populated (32 chars) and equals the 1Password `ovh` item value, so the post-apply sync rewrites identical values. The saved plan file is ciphertext.
   - (2026-12-14) cloudflare [done]: `Plan: 22 to import, 0 to add, 0 to change, 0 to destroy` (zone, DNSSEC, Universal SSL, 17 DNS records, 2 notification policies). The Universal SSL change is no longer pending. The import blocks came from one read-only script: zone by name, records matched by type + FQDN (CAA by tag, SPF by `v=spf1`, MX by host from tfvars), policies by name; every address matched exactly one live record. The zone's other 22 records are ExternalDNS-owned (CNAMEs + `k8s.cname-*` TXT ownership records) and stay unmanaged.
   - (2026-12-14) pocket-id [done]: run off-LAN through the public route, which the owner opened for this on purpose (commit 16b710478, `TEMPORARY` X-API-KEY deny lift in the pocket-id HTTPRoute). Live state equals clients.yaml: 27 clients, 13 groups, nothing missing on either side, so no creates. `Plan: 40 to import, 0 to add, 27 to change, 0 to destroy`. The 27 changes are the same on every client: `client_id` null -> the key (import leaves it unset; same value, in place, no replace), plus the computed `launch_url`, `has_logo`, `has_dark_logo` going to known-after-apply; no change to callbacks, groups, PKCE or names. The apply therefore sends one update per client with unchanged content. `client_secret` is null on all 27 imported clients, so the `client_secrets` output has 0 non-null values of 26 confidential clients: step 8 (`sync-secrets` skips null) is required before the pocket-id cut-over.
6. [done] (2026-12-14) Created through the OVH API with the existing consumer key (one-shot script, secrets only via `op run`, none printed): bucket `<state-bucket>` in DE; object-store user <state-user-id> (description `tofu-state`, role `objectstore_operator`, status ok, password discarded); S3 policy `TofuState` = ListBucket/GetObject/PutObject/DeleteObject on this bucket only; S3 credential stored in Private `ovh-tofu-state` (moved from HomeOps the same day: HomeOps is readable by the in-cluster 1Password Connect) (fields bucket, region, endpoint, user_id, access_key, secret_key); 48-character passphrase generated into Private `tofu-state-passphrase`. Read-back: the new credential lists the empty bucket (KeyCount 0) and is refused GetBucketVersioning.

### Phase 1 - containment

- [pointer] Owned by [[hcp-terraform-incident-response]] (rotations, tunnel deletion, orphan cleanup of 66e144401). Phase 2 starts after it, because the OVH import adopts the credential that containment creates.

### Phase 2 - cut-over, one stack per commit (done: cloudflare 2026-12-15, ovh and pocket-id 2026-12-16)

- [decision] (2026-12-15, owner) Cloudflare went first: its containment was already complete and it needs only the Cloudflare API, while ovh waits for the rotated S3 credential and pocket-id for the LAN.

7. [done] `imports.tf` per stack, never committed (`provision/*/imports.tf` in .gitignore), deleted after the apply: (2026-12-15: cloudflare done and deleted; 2026-12-16: ovh done and deleted, the import IDs fed through a second `op run --env-file` so the committed .env never carries them; pocket-id regenerated from the live IdP over the LAN (27 clients, 13 groups, 40 blocks, nothing missing on either side), done and deleted)
   - ovh: built only from variables, no API call. `import { for_each = local.bucket_names ... id = "${var.OVH_CLOUD_SERVICE_NAME}/${local.region}_${each.key}" }` into `ovh_cloud_storage_object_bucket` (buckets.tf switches type: `region` instead of `region_name`, plus `versioning = { status = "DISABLED" }`); user `<service>/<user_id>`, credential `<service>/<user_id>/<access_key>` and policy `<service>/<user_id>`, with the user ID and the access key from the 1Password `ovh` item (fields `ovh_s3_user_id`, `ovh_s3_access_key`) as TF_VAR in the one-off run.
   - pocket-id: clients `import { for_each = <existing client keys> ... id = each.key }`; the existing key set and the group UUIDs come from one read-only API call (`GET /api/oidc/clients`, `GET /api/user-groups`) over the LAN route already used by the `audit` recipe.
   - cloudflare: zone, DNSSEC and Universal SSL by zone ID; the 13 DNS records matched by type+name from `GET /zones/{id}/dns_records`; the 2 notification policies by name from `GET /accounts/{id}/alerting/v3/policies`.
8. [done] Before the pocket-id cut-over: change `sync-secrets` so it syncs only non-null secrets, treats "nothing to sync" as success, and keeps the post-condition that every client in state has a label in `pocket-id-clients`. TDD in `provision/pocket-id/tests`.
   - (2026-12-15) 0dc496ee7: the sync moved to provision/pocket-id/sync-secrets.sh (stdin = client_secrets JSON), skips null secrets, logs "Nothing to sync" as success, keeps the label post-condition over every client in state and still fails on an empty state. tests/sync-secrets-test.sh (stubbed op/just, 8 cases, seen red first) runs in the new pre-commit hook pocket-id-sync-secrets-tests.
9. [done] Per stack, one commit: replace `cloud {}` with the backend+encryption shape; `required_version = "~> 1.10"`; drop the unused providers and regenerate the lock file (step 1 output); switch `tf :=` to `tofu` in its mod.just (+ doc strings); add the new `.env` lines. Then `tofu init -reconfigure` (the local `.terraform/` still points at HCP; no state migration), `just <stack> plan`, `just <stack> apply`, delete `imports.tf`, `just <stack> plan` = "No changes". (2026-12-16: ovh done in b1c476730: `Plan: 5 to import, 0 to add, 1 to change` (the expected `role_names`), apply OK, imports.tf deleted, `just ovh plan` = "No changes", `just ovh apply` rewrote identical values into HomeOps/ovh (access key `...9039`, secret length 32); the S3 object holds only `encrypted_data`/`encryption_version`/`lineage`/`meta`/`serial`. Lock file from the OpenTofu registry, checksums verified.) (2026-12-16: pocket-id done in 79a823020: `Plan: 40 to import, 0 to add, 27 to change, 0 to destroy`, the same as the spike (`client_id` null to the key, computed logo/launch fields only); apply OK; sync-secrets logged "Nothing to sync" with every 1Password field present; imports.tf deleted; `just pocket-id plan` = "No changes"; `just pocket-id audit` = 27 group-restricted; S3 object `pocket-id/terraform.tfstate` holds only `encrypted_data`/`encryption_version` v0/`lineage`/`meta`/`serial`. Token-endpoint re-probe after the apply: all 26 rotated secrets still valid, one secret per client.)
   - (2026-12-15) cloudflare [done] 73cd0bc66: backend + encryption, `~> 1.10`, github/external/random dropped, lock from the OpenTofu registry (same hashes), `tf := ... tofu`, four .env lines, `provision/*/imports.tf` gitignored, `aqua:opentofu/opentofu` 1.13.11 added to mise beside terraform (step 12 removes terraform later). Apply: 22 imported, 0 changed; imports.tf deleted; plan "No changes". The bucket object `cloudflare/terraform.tfstate` holds only ciphertext. provision/cloudflare/CLAUDE.md updated for the engine and state location.
   - (2026-12-15) ovh: the unused `hashicorp/null` provider was removed ahead of the cut-over (5ea194687; lock block dropped, `terraform init -lockfile=readonly` + validate pass), so the tflint rule could land.
10. [done] OVH: the credential to import is the one containment created; afterwards `just ovh apply` rewrites the same values into the 1Password `ovh` item (no-op for ESO). (2026-12-16: unblocked - the rotation is done; the credential to import is `...9039`, the only one left on the user; its access key is in HomeOps/ovh.) (2026-12-16: imported `...9039`; HomeOps/ovh unchanged in value.)
11. [done] Cloudflare: after the apply, run the DoH CAA check from [[cloudflare-tunnel-to-towonel]]. (2026-12-15: cloudflare-dns.com and dns.google both return only `0 issue "letsencrypt.org"` and `0 issuewild "letsencrypt.org"`.)
11b. [done] After the pocket-id cut-over: restore the X-API-KEY 403 on the public pocket-id HTTPRoute (revert the `TEMPORARY` lift of 16b710478), then prove it: off-LAN `GET /api/oidc/clients` with the key answers 403 again. (2026-12-15: the lift was already reverted by the owner in 96a8187ef; the off-LAN 403 proof is still owed, because the public path was down. The pocket-id cut-over itself needs the LAN or another temporary lift.) (2026-12-16: proven through the public towonel edge, which works again: a request to `/api/oidc/clients` with an `X-API-KEY` header (dummy value; the deny matches the header, not its value) answers 403 from the gateway; without the header it answers 401 from Pocket ID; from the LAN via envoy-internal the same header request reaches Pocket ID (401). The pocket-id cut-over needs no further lift: it runs from the LAN.)

### Phase 3 - tooling and docs

12. [done] `.mise.toml`/`mise.lock`: replace `aqua:hashicorp/terraform` with `aqua:opentofu/opentofu` = "1.13.11" (after the last stack is cut over). (2026-12-15: `aqua:opentofu/opentofu` 1.13.11 added beside terraform in 73cd0bc66; terraform is removed after the last stack.) (2026-12-16: terraform removed from .mise.toml and mise.lock in 42024223b; no recipe, script or workflow calls it.)
13. [done] Renovate: a packageRules entry setting `registryUrls: ["https://registry.opentofu.org"]` for the terraform-provider datasource; check the next provider PR regenerates the lock hashes from the OpenTofu registry. Remove the meaningless `# renovate:disablePlugin` comment in provision/cloudflare/main.tf only if Renovate confirms it has no effect. (2026-12-15: packageRule in `.renovate/overrides.json5`, scoped by `matchFileNames` to the stacks already on OpenTofu (cloudflare; ovh added 2026-12-16 in b1c476730); widen it at each cut-over and drop the scope after the last. Validator passes; the OpenTofu registry lists cloudflare 5.30.0. Still owed: the next cloudflare provider PR regenerates the lock from registry.opentofu.org. The `renovate:disablePlugin` comment has no effect (Renovate bumped 5.29.0 -> 5.30.0 in 4eb7ca327, and it is no Renovate syntax) but is kept because provision/cloudflare/CLAUDE.md requires it; removal is the owner's call.) (2026-12-16: rule widened to `provision/**` in 79a823020, covering all three stacks.) (2026-12-16: verified on PR #4945 (ovh 2.26.0 -> 2.27.0, rebased onto 3cd2db65a). Renovate kept the `registry.opentofu.org/ovh/ovh` lock address and wrote 13 h1 + 13 zh hashes. The CI Provider Checksums check passed, and a local run verified 13 zh hashes against the signed SHA256SUMS. A scratch-copy `tofu init -lockfile=readonly` installed 2.27.0 "signed", and `plan` showed "No changes". The `# renovate:disablePlugin` comment in provision/cloudflare/main.tf stays: provision/cloudflare/CLAUDE.md requires it.)
14. [done] tflint: remove the non-existent `cloudflare` and `ovh` plugin blocks from `.tflint.hcl`; make the hook apply it (`tflint --recursive --config "$(pwd)/.tflint.hcl"`) and stop discarding `--init` output; enable `terraform_unused_required_providers`; re-enable `terraform_required_version`. Pass: the hook fails on a scratch stack with an unused provider. (2026-12-15, c18a277cf: plugin blocks replaced by the bundled `terraform` plugin with the recommended preset; the repo passes; a scratch stack with an unused provider exits 2; one without required_version is flagged.)
15. [done] Supply chain: keep the regenerated lock hashes committed; while HCSEC-2026-64 is open, verify the provider checksums on every upgrade PR against registry.opentofu.org. (2026-12-15: `provision/verify-lock-checksums.sh` checks every `zh:` lock hash against the provider's SHA256SUMS, signature-checked with gpgv against the registry's signing keys; 10 stubbed tests (`provision/tests/verify-lock-checksums-test.sh`, pre-commit hook `provider-checksums-tests`); CI `.github/workflows/provider-checksums.yaml` runs it on every lock file change. All three current locks verify: cloudflare 9, ovh 13, pocketid 12 hashes. The zh set includes the signed `manifest.json` entry, identical across goreleaser providers.) (2026-12-16: the pocket-id lock moved to the registry.opentofu.org address, and that registry has no GPG key for trozz/pocketid, so the verifier failed. Fix 9ef52b238: when the lock's registry has no signing key, the verifier takes the author key from registry.terraform.io and logs a Note. Both registries serve the same GitHub SHA256SUMS and .sig. If neither registry has a key, the run fails with "No signing keys". 3 new tests, 13 in total. All three locks verify: cloudflare 9, ovh 13, pocketid 12.)
16. [done] Write an ADR (engine, backend, encryption, passphrase location) closing the options of [[hcp-terraform-incident-response]]. Update provision/*/CLAUDE.md, the cloudflare-terraform skill, the root CLAUDE.md technology stack line, and the cloudflare, ovh-storage and iam area notes. (2026-12-15: ADR [[AD-027-opentofu-encrypted-state]] written; root CLAUDE.md stack line, provision/CLAUDE.md (checksum verifier) and the cloudflare area note updated; the cloudflare-terraform skill had no HCP reference. 2026-12-16: provision/ovh/CLAUDE.md and the ovh-storage note updated. pocket-id CLAUDE.md and the root CLAUDE.md stack line updated in 79a823020; iam note §4/§5 rewritten with an Update 2026-12-16 section.)
- [done] (was 13) `"tofu *"` in `excludedCommands` of .claude/settings.json — commit 6b5bc5d01.

### Phase 4 - HCP teardown (HCP reachable again since 2026-12-15; run after the last stack is cut over)

17. [done] Read the final HCSEC-2026-64 bulletin; record whether org zhorvath83 is named, in [[hcp-terraform-incident-response]]. (2026-12-15: read; the bulletin names no organization; whether a direct HashiCorp notice reached the owner's mailbox is open in [[hcp-terraform-incident-response]] step 4.) (2026-12-16: the owner received no direct HashiCorp notice, so the org is taken as not in the notified subset.)
18. [done] Do not download the old state: everything in it is rotated or rebuilt. Delete the workspaces `cloudflare`, `ovh`, `pocket-id` (this deletes their state versions), then delete the organization `zhorvath83`. (2026-12-16: the owner deleted the three workspaces and the organization `zhorvath83` in the HCP UI, without downloading any state.)
19. [done] Revoke every user API token (User settings -> Tokens) and any org/team token; run `terraform logout` or delete `~/.terraform.d/credentials.tfrc.json`, and remove `~/.terraform.d/` once terraform is gone from mise. (2026-12-16: the local user token answers 401 on `GET /api/v2/account/details`, `/organizations/zhorvath83` and `/organizations`. It is invalid, and no organization is visible through it. `~/.terraform.d` is removed. No `~/.terraformrc` or `~/.tofurc` exists.)
20. [done] Decide whether to delete the HashiCorp account itself (no remaining use). (2026-12-16, owner: the HashiCorp account is kept; it holds no organization, workspace or valid token.)
21. [n/a] If HCP never comes back: record the org and token as an accepted residual (everything they could reach is already rotated) and close the item. (2026-12-16: HCP came back and the org was deleted, so no residual is recorded.)

## Acceptance criteria

1. Every stack plans "No changes" on the new backend. (2026-12-16: met, all three.)
2. The state objects in the bucket are ciphertext, and an unencrypted write is refused. (2026-12-16: met. All three objects hold only `encrypted_data`/`encryption_version`/`lineage`/`meta`/`serial` (steps 9, 15). The refusal follows from `enforced = true` and was proven in spike step 2.)
3. A second concurrent plan fails on the lockfile. (met: spike step 4c, S3 PutObject 412 on the `.tflock`.)
4. The passphrase lives in its own item in the 1Password Private vault. (met: Private `tofu-state-passphrase`, step 6.)
5. `just pocket-id apply` succeeds after the import and `pocket-id-clients` has a field for every client. (2026-12-16: met.)
6. `.tflint.hcl` is applied by the pre-commit hook, and an unused provider fails it. (met: step 14, c18a277cf.)
7. Neither the repo nor the lock files reference registry.terraform.io-only providers, and mise no longer installs terraform. (2026-12-16: met. All three locks use registry.opentofu.org addresses, and terraform is gone from mise. The verifier fetches only signing keys from registry.terraform.io.)
8. The HCP org is deleted and the token revoked once HCP is reachable (or the residual is recorded). (2026-12-16: met, steps 18 and 19.)
