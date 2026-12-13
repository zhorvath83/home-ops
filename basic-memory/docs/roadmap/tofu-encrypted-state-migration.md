---
title: tofu-encrypted-state-migration
type: roadmap
permalink: docs/roadmap/tofu-encrypted-state-migration
topic: Encrypted, self-hosted IaC state after HCP Terraform - OpenTofu client-side
  encryption as the primary control, secret-light state where it comes for free, rebuilt
  by import
status: proposed
priority: high
created: 2026-12-13
scope: Move the three provider stacks (cloudflare, ovh, pocket-id) off HCP Terraform
  onto an OpenTofu S3 backend we control with enforced client-side state+plan encryption,
  rebuilding state by import so the migration does not depend on HCP coming back.
  Pair it with backup-bucket hardening and rotation runbooks. A fully enforced secret-free
  state is explicitly out of scope.
rationale: HCP Terraform (HCSEC-2026-64) disclosed every state stored there. Client-side
  encryption removes the backend as a disclosure path. Once the state is ciphertext,
  the residual risk sits in 1Password and the workstation, which a secret-free state
  would not reduce; its cost (custom OVH API recipes, Pocket ID secret minting, a
  hard gate) is out of proportion. Narrowed by the owner 2026-12-13.
options:
- 'Engine: (A) OpenTofu >= 1.11 - client-side state+plan encryption - RECOMMENDED,
  pending the compatibility spike; (B) Terraform + S3 without encryption - fallback
  only if the spike fails'
- 'State bucket: (A) OVH Object Storage, dedicated bucket + dedicated least-privilege
  user, versioning; (B) self-hosted S3 on the NAS (MinIO/Garage), as buroa/k8s-gitops
  and joryirving/home-ops do - state never leaves the LAN, NAS availability and offsite
  backup become our job; (C) Cloudflare R2 - no versioning or Object Lock, not recommended'
- 'Execution: just recipes on the workstation (current) - KEEP; tofu-controller in
  Flux - deferred, separate decision (cluster would auto-apply IdP and backup-bucket
  changes, recovery would depend on the cluster, and the encryption key would have
  to live in-cluster)'
related_areas:
- cloudflare
- ovh-storage
- iam
- external-secrets
- volsync-backup
---

# Encrypted IaC state after HCP Terraform - encryption first, secret-light, rebuilt by import

## Metadata (observation-form, schema validation)

- [topic] Encrypted, self-hosted IaC state, rebuilt by import, independent of HCP's return
- [status] proposed
- [priority] high
- [created] 2026-12-13
- [relates_to] [[hcp-terraform-incident-response]]
- [relates_to] [[cloudflare-api-token-migration]]
- [blocked_by] [[hcp-terraform-incident-response]] (containment: rotations, tunnel and orphan cleanup live there)

## Ownership

- [scope] This note owns everything after containment: engine, backend, encryption, state rebuild, tooling, backup-bucket hardening, scoped credentials, provider supply chain, HCP teardown.
- [scope] [[hcp-terraform-incident-response]] owns the trigger, the exposure inventory and the short-term containment.

## Decision record (owner, 2026-12-13)

- [decision] Client-side state encryption is the primary control; a fully enforced secret-free state is dropped as overkill.
- [decision] Existing secrets may stay in the encrypted state (OVH S3 credential, new Pocket ID clients); no custom OVH API minting, no hard check-state gate.
- [decision] Migration path is import-based; pulling the old state from HCP is an optional shortcut only.
- [reason] After encryption, the dominant exposure is 1Password and the workstation. A secret-free state does not reduce either; it only covers a passphrase leak without a 1Password leak, or a stray plaintext copy.
- [revisit_when] State or passphrase would move into the cluster or CI (tofu-controller, GitHub Actions): then re-evaluate secret-free state, because the key would sit next to the data.

## Control set

1. **Enforced client-side encryption**: OpenTofu `encryption` block, pbkdf2 + aes_gcm, `state` and `plan` both `enforced = true` so an unencrypted write is refused.
2. **Passphrase separated from the secrets it protects**: its own 1Password item, preferably in a vault other than HomeOps, injected through the existing `op run --env-file` pattern. Losing it means a full re-import, so it is backed up with the vault.
3. **Secret-light where it is free**: importing existing Pocket ID clients leaves `client_secret` null in state (provider Read never fills it, `client_resource.go:572`; Update keeps state unless config sets a value). Not enforced for new clients.
4. **Backup bucket hardening** instead of moving the S3 key out of Terraform: versioning and/or Object Lock on the VolSync/restic buckets protects against a leaked key from any source (state, cluster, 1Password).
5. **Scoped credentials**: fold in [[cloudflare-api-token-migration]].
6. **Rotation runbook** on the existing recipes (`just pocket-id rotate`, `just ovh apply` after a credential taint), so any leaked secret is replaced in minutes.
7. **Optional inventory**: a non-failing `just <stack> state-inventory` listing sensitive attributes in state, for awareness only.

## State bucket design

- [design] Dedicated bucket for IaC state only, one object key per stack (`cloudflare/`, `ovh/`, `pocket-id/`); never a VolSync/restic backup bucket.
- [reason] Least privilege: the backup user has `s3:*` on the backup buckets, the state user gets access to the state bucket only, so neither credential reaches the other's data.
- [reason] No bootstrap loop: the bucket is created by hand outside every stack; the ovh stack keeps managing only the backup buckets (`S3_BUCKET_NAMES`) and does not hold its own state's home.
- [reason] Separate lifecycle: state wants versioning plus noncurrent-version expiry and constant small writes (lockfile); backups want Object Lock and long retention.
- [design] Versioning on, lifecycle rule expiring noncurrent versions after a fixed window. No Object Lock on the state bucket: the `.tflock` churn would accumulate retained versions; Object Lock belongs to the backup buckets (control 4).
- [design] Bucket name, endpoint and the state user's keys are not committed: like `S3_BUCKET_NAMES` today, they come from 1Password through `.env` and `op run` (OpenTofu early-evaluated variables in the backend block, or `-backend-config`).
- [design] Same OVH project and region as the backups is acceptable; on option B the bucket lives on the NAS and needs its own offsite copy (ciphertext only).

## Evidence (verified 2026-12-13)

- [fact] OpenTofu 1.13.11 is the latest stable. State+plan encryption since 1.7; external key provider since 1.10; native S3 lockfile since 1.10.
- [fact] Every provider at the pinned version is on registry.opentofu.org: ovh 2.26.0, trozz/pocketid 2.5.0, cloudflare 5.30.0, integrations/github 6.13.0, hashicorp null/external/random.
- [fact] Committed lock hashes match the OpenTofu registry artifacts (darwin_arm64, linux_amd64) for ovh, pocketid, cloudflare and github. The hashicorp/* providers resolve to opentofu/terraform-provider-* forks with different hashes, so the lock files need regenerating.
- [fact] hashicorp/null (ovh), external and random (cloudflare) are declared but never referenced; hashicorp/http exists only in the cloudflare lock. These are cleanup candidates.
- [fact] No version-sensitive language features in provision/*.tf (moved, removed, import, check, ephemeral, provider functions).
- [fact] tflint 0.66 accepts `encryption {}` and `backend "s3"` (core rules, rc=0, scratch copy of the ovh stack).
- [fact] Renovate supports the OpenTofu registry through a packageRules `registryUrls: ["https://registry.opentofu.org"]` override and computes lock hashes via the OpenTofu API (lib/modules/manager/terraform/lockfile/hash.ts:175).
- [fact] mise package `aqua:opentofu/opentofu` exists and verifies the cosign signature.
- [fact] OpenTofu docs promise reading "Terraform 1.x state files" but do not cover state written by a newer Terraform (ours is 1.17.3). The import path avoids this question.
- [fact] OVH Object Storage supports If-None-Match conditional writes (needed by use_lockfile), versioning and Object Lock. R2 supports conditional writes, but not versioning or Object Lock.
- [fact] Import IDs: cloudflare_zone `<zone_id>`, cloudflare_dns_record `<zone_id>/<record_id>`, cloudflare_notification_policy `<account_id>/<policy_id>`, cloudflare_zone_dnssec and cloudflare_universal_ssl_setting `<zone_id>`, ovh_cloud_project_storage `<service>/<region>/<name>`, ovh_cloud_project_user_s3_policy `<service>/<user_id>`, pocketid_client and pocketid_group passthrough `id`.
- [fact] Community practice (10-repo sample): no repo uses HCP. The most-cited repos (onedr0p, bjw-s) use no Terraform at all. Those that do (buroa, joryirving) run OpenTofu with self-hosted S3 and use_lockfile under tofu-controller, without state encryption; their state stays on the LAN.
- [gap] The tofu binary has not been executed yet (permission pending), so there is no init, validate or live plan evidence.

## Plan

### Phase 0 - spike (blocking)

1. [todo] Install tofu via mise (cosign-verified). Run `tofu init`, `validate` and `fmt -check` on scratch copies of all three stacks without a backend; regenerate the lock files.
2. [todo] Run a local encryption round-trip: the state file is ciphertext, and `enforced` refuses a plaintext write.
3. [todo] Run a read-only import plan per stack (`import {}` blocks plus `op run` credentials, no apply). Target: only import actions and 0 changes for ovh and pocket-id (proves the pocket-id null-secret behaviour); for cloudflare, only the intended Universal SSL change.
4. [todo] Decide the state bucket location (option A or B) and whether to use Object Lock.

### Phase 1 - containment

5. [todo] Done in [[hcp-terraform-incident-response]] (rotations, tunnel deletion, orphan cleanup of 66e144401). Phase 2 starts after it.
6. [todo] (merged into 5)

### Phase 2 - backend + import

7. [todo] Create the dedicated state bucket by hand per "State bucket design" (versioning + noncurrent expiry, dedicated user with a policy on this bucket only). Store the bucket coordinates + user keys and the encryption passphrase as separate 1Password items.
8. [todo] Per stack: replace `cloud {}` with `backend "s3"` (`use_lockfile = true`, skip_* flags per the OVH guide or the NAS endpoint) plus the `encryption` block. A read-only API query collects the IDs and generates `imports.tf`. Then `tofu plan`, `tofu apply`, and delete `imports.tf`.
9. [todo] Import the OVH user and S3 credential only after the Phase 1 rotation, so that state tracks the new credential (or let `tofu apply` create a fresh one and sync it to 1Password through the existing recipe).
10. [todo] Cloudflare: the import-time apply also lands the pending tunnel decommission (Universal SSL off); afterwards run the DoH CAA check from [[cloudflare-tunnel-to-towonel]].
10b. [todo] When HCP returns: delete the org and workspaces and revoke the user token.

### Phase 3 - tooling and docs

11. [todo] Switch `tf :=` from `terraform` to `tofu` in provision/{cloudflare,ovh,pocket-id}/mod.just (one line each, plus doc strings). Add the passphrase line to each `.env`. Switch `.mise.toml`/`mise.lock` from `aqua:hashicorp/terraform` to `aqua:opentofu/opentofu`.
12. [todo] Renovate: add a packageRules entry that sets the OpenTofu registryUrls for the terraform-provider and terraform-module datasources.
13. [todo] Owner action: add `"tofu *"` to `excludedCommands` in `.claude/settings.json` (a protected file).
14. [todo] Drop the unused providers (null, external, random, http). Keep the regenerated .terraform.lock.hcl hashes committed and verify provider checksums on upgrades while HCSEC-2026-64 is open (supply chain, moved from the incident note).
15. [todo] Backup bucket hardening (control 4) as its own change in the ovh stack.
16. [todo] Write an ADR for engine, backend and encryption, closing options A/B/C of [[hcp-terraform-incident-response]]. Update provision/*/CLAUDE.md, the cloudflare-terraform skill, and the cloudflare, ovh-storage and iam area notes.

## Acceptance criteria

1. Every stack plans "No changes" on the new backend.
2. The state objects in the bucket are ciphertext, and an unencrypted write is refused.
3. A second concurrent plan fails on the lockfile.
4. The passphrase lives in its own 1Password item, outside the HomeOps vault or with documented access separation.
5. The pre-incident secrets are rotated, and backups and all OIDC logins are green.
6. No orphan from 66e144401 is left in the Cloudflare account.
7. Versioning (and Object Lock, if chosen) is active on the backup buckets.
8. The HCP org is deleted and the token revoked once HCP is reachable.
