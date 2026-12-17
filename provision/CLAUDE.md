# Provisioning Agent Guide

This guide applies to everything under `provision/`. It is the routing layer for the imperative, provider-facing side of the repo; for current-state detail per area read the matching Basic Memory area-reference via the `basic-memory` MCP.

## Structure

- `provision/cloudflare/` — Terraform-managed Cloudflare resources. See `docs/areas/cloudflare` in BM.
- `provision/ovh/` — Terraform-managed OVH Cloud Project Storage (S3 backup buckets and the dedicated S3 user) used by the cluster backup planes. See `docs/areas/ovh-storage` in BM.
- `provision/pocket-id/` — Terraform-managed Pocket ID identity objects (OIDC clients, groups) for the cluster IdP. See `docs/areas/iam` in BM.
- `provision/tailscale/` — OpenTofu-managed private tailnet (policy file, split DNS) for remote cluster access through the OpenWrt router as subnet router.
- `provision/openmediavault/` — `mod.just` recipes for the bare-metal OMV host
- `provision/openwrt/` — `mod.just` recipes for the bare-metal OpenWRT router: backup, sysupgrade, and `plan`/`apply` of the declared uci settings in `uci/*.uci.j2` (`uci batch` lines rendered with the cluster-settings values, e.g. `VICTORIA_LOGS_SYSLOG_IP`) and of the whole files in `files/` (mirroring their router path, e.g. `files/etc/rc.local`)

## Subtree Guides

- Cloudflare Terraform: [cloudflare/CLAUDE.md](cloudflare/CLAUDE.md)
- OVH Terraform: [ovh/CLAUDE.md](ovh/CLAUDE.md)
- Pocket ID Terraform: [pocket-id/CLAUDE.md](pocket-id/CLAUDE.md)
- Tailscale OpenTofu: [tailscale/CLAUDE.md](tailscale/CLAUDE.md)

## Traversal Rule

For any work under `provision/`, apply guides in this order:

1. [../CLAUDE.md](../CLAUDE.md)
2. [CLAUDE.md](CLAUDE.md)
3. the nearest subtree `CLAUDE.md`

## Operating Rules

- Treat this directory as the imperative and provider-facing side of the repo.
- Keep operational commands aligned with the root `.justfile` and the relevant `mod.just` (`provision/cloudflare/mod.just`, `provision/ovh/mod.just`, `provision/pocket-id/mod.just`, `provision/tailscale/mod.just`, `provision/openmediavault/mod.just`) instead of inventing ad-hoc command flows.
- Prefer editing source configuration over generated state or local cache directories.
- If a Just recipe already exists, use that workflow as the canonical entry point.

## Validation

- For provisioning changes, run the smallest relevant Just-backed validation step available for the touched area (e.g. `just cloudflare plan`, `just ovh plan`, `just pocket-id lint`).
- After a provider bump, `provision/verify-lock-checksums.sh provision/*/.terraform.lock.hcl` checks every lock hash against the provider's signed SHA256SUMS; CI runs it on every lock file change.
- If a change touches credentials or secret sourcing, inspect the existing `op run`, `.env`, or 1Password lookup flow before changing command structure.
- Use repo-local skills for detailed procedures:
  - Cloudflare Terraform: `.claude/skills/cloudflare-terraform/`
  - shared recipe-runner conventions: `.claude/skills/just/`
