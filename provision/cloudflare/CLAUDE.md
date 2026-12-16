# Cloudflare Terraform Guide

This guide applies to `provision/cloudflare/`. It captures durable guardrails for the Cloudflare Terraform area; for current-state detail (zone, towonel edge record, CAA, mail-stack DNS, DNSSEC, notifications, claims, drift risk) read the Basic Memory area-reference `docs/areas/cloudflare` via the `basic-memory` MCP.

## Scope

Terraform files here are the source of truth for Cloudflare resources. The engine is OpenTofu; state lives in the OVH S3 state bucket (key `cloudflare/terraform.tfstate`), client-side encrypted (state and plan, `enforced`), with the bucket credential and passphrase in the 1Password Private vault. File splits (`dns_records.tf`, `zone_settings.tf`, `notification.tf`) reflect the current organization and should stay stable unless there is a clear reason to reshape them.

## Operating Rules

- Prefer `just cloudflare init|plan|apply` over raw tofu commands; use `just cloudflare unlock <id>` for state-lock recovery.
- Preserve the existing `op run --no-masking --env-file=./.env -- tofu ...` pattern that the recipes wrap unless the entire credential flow is intentionally changing.
- The provider authenticates with the scoped user token `home-ops-tofu` (`op://Private/Cloudflare/terraform_api_token`), never the Global API Key. A new Cloudflare resource type needs its permission added to that token first, or plan/apply fails with 403.
- `.env`, `.terraform/`, `.terraform.lock.hcl`, and state files are operational artifacts — do not refactor them as source configuration.
- Keep existing inline Renovate directives intact, including the provider-specific `# renovate:disablePlugin terraform cloudflare/cloudflare` annotation in `main.tf`.
- Every record is DNS-only: public traffic goes through the towonel TLS-passthrough edge, so a proxied record breaks passthrough and the PROXY v2 client IP. Universal SSL is off and nothing proxy-only (WAF, bot management, cache rules, transforms, proxy zone settings) is managed here; do not reintroduce them.
- Cloudflare Access is retired (2026-12-04): Pocket ID is the only identity gate on every public host. Do not reintroduce Access apps; a new public host needs a Pocket ID client or exemption (`provision/pocket-id/clients.yaml`).

## Validation

- Prefer formatting, initialization, or planning within `provision/cloudflare/` when the environment is available.
- If a change affects credentials, provider auth, or remote state behavior, verify the surrounding workflow before changing command structure.
- Use repo-local skills for detailed procedures:
  - Cloudflare Terraform workflows: `.claude/skills/cloudflare-terraform/`
  - shared recipe-runner conventions: `.claude/skills/just/`
  - public exposure, edge target or CAA changes: `.claude/skills/security-review/`
