---
title: AD-027-opentofu-encrypted-state
type: decision
permalink: docs/decisions/AD-027-opentofu-encrypted-state
decision_id: AD-027
topic: IaC engine and state after HCP Terraform - OpenTofu with enforced client-side
  encryption on a dedicated OVH bucket
status: active
decided_at: '2026-12-14'
decision: The provider stacks (cloudflare, ovh, pocket-id) run on OpenTofu with an
  S3 backend on a dedicated OVH Object Storage bucket, state and plan encrypted client-side
  (pbkdf2 + aes_gcm, enforced), rebuilt by import; the passphrase and the state credential
  live in the 1Password Private vault.
rationale: HCSEC-2026-64 disclosed every state stored in HCP Terraform; client-side
  encryption removes the backend as a disclosure path, and after it the residual risk
  sits in 1Password and the workstation, which a secret-free state would not reduce.
tradeoffs: The encryption block is repeated in each root module; losing the passphrase
  means a full re-import; provider lookups and lock hashes move to the OpenTofu registry,
  checked against the providers' signed SHA256SUMS; no rollback path to HCP.
related_areas:
- cloudflare
- ovh-storage
- iam
verified_against:
- provision/cloudflare/main.tf
- provision/cloudflare/.env
- .renovate/overrides.json5
- provision/verify-lock-checksums.sh
- .github/workflows/provider-checksums.yaml
---

# AD-027 — OpenTofu with enforced client-side state encryption

## Metadata (observation-form, schema validation)

- [decision_id] AD-027
- [status] active
- [decided_at] 2026-12-14
- [topic] IaC engine and state after HCP Terraform

## Context

- [observation] HCSEC-2026-64 (2026-12-10) disclosed the states stored in HCP Terraform; ours held the OVH S3 credential, Pocket ID client secrets and Cloudflare identifiers ([[hcp-terraform-incident-response]]).
- [observation] The three stacks were on Terraform with the HCP `cloud {}` block, so state lived with the vendor that leaked it, in plaintext.
- [observation] Options weighed: Terraform + self-hosted S3 without encryption; OpenTofu + self-hosted S3 with client-side encryption; a fully secret-free state; bucket on the NAS, Cloudflare R2, or a new OVH bucket.

## Decision

- [decision] Engine: OpenTofu (`required_version = "~> 1.10"`, mise `aqua:opentofu/opentofu`), run on the workstation through the existing `just <stack>` recipes and `op run --env-file`.
- [decision] Backend: S3 on a new, dedicated OVH Object Storage bucket, one key per stack, `use_lockfile = true`, versioning with a 90-day noncurrent-version expiry, a dedicated least-privilege object-store user created outside every stack.
- [decision] Encryption: pbkdf2 + aes_gcm, `enforced = true` on both state and plan, so an unencrypted write is refused. The passphrase comes from an early-evaluated variable; it is never in a file.
- [decision] Secrets: the passphrase (`tofu-state-passphrase`) and the state credential (`ovh-tofu-state`) live in the 1Password Private vault, not in HomeOps, which the in-cluster 1Password Connect can read. Bucket name and account identifiers stay out of git.
- [decision] Migration: state is rebuilt by `import` blocks, independent of HCP; forward-only, no rollback to HCP.
- [decision] Secret-light where it is free (imported Pocket ID secrets and the OVH user password stay null); a fully secret-free state is not pursued.
- [decision] Supply chain: Renovate looks up providers of cut-over stacks in the OpenTofu registry (`.renovate/overrides.json5`); `provision/verify-lock-checksums.sh` checks every lock hash against the provider's signed SHA256SUMS, in CI on every lock file change.

## Rationale

- [observation] With ciphertext state, a backend compromise discloses nothing; the key is separated from the data it protects.
- [observation] A secret-free state would not reduce the dominant remaining exposure (1Password and the workstation) and would require custom OVH credential minting.
- [observation] OVH is already the backup provider and region; a dedicated bucket and user keep state apart from the backup buckets and their credential.
- [observation] Import-based rebuild does not depend on HCP's availability, which was down when the decision was made.

## Tradeoffs

- [observation] The ~15-line encryption block is repeated in every root module: root modules cannot share it, and `TF_ENCRYPTION` would take `enforced` out of reviewed code.
- [observation] Losing the passphrase means a full re-import; it is backed up only with the 1Password account.
- [observation] The OVH S3 credential secret is always in (encrypted) state, because the provider reads it back on refresh.
- [observation] Lock hashes come from the OpenTofu registry; the checksum workflow verifies them against the provider's own signed release files, so the registry is not trusted alone.

## Revisit when

- [revisit_when] State or passphrase would move into the cluster or CI (tofu-controller, GitHub Actions): re-evaluate secret-free state, because the key would sit next to the data.

## Related

- implements [[tofu-encrypted-state-migration]]
- closes_options_of [[hcp-terraform-incident-response]]
- relates_to [[AD-026-renovate-automerge-policy]]
- relates_to [[cloudflare-api-token-migration]]
