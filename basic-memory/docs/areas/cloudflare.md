---
title: cloudflare
type: area_reference
permalink: home-ops/docs/areas/cloudflare
area: cloudflare
status: current
confidence: high
verified_at: '2026-12-16'
summary: 'Cloudflare is the DNS provider only for the public domain: DNS zone (every
  record DNS-only; the towonel `edge` CNAME, CAA letsencrypt.org, mail-stack DNS,
  the personal site), DNSSEC, Universal SSL off, and notification policies (HTTP DDoS,
  abuse report), managed by OpenTofu in `provision/cloudflare/`. The provider authenticates
  with the scoped user token `home-ops-tofu` from the Private vault. State lives client-side
  encrypted in the OVH S3 state bucket (key `cloudflare/terraform.tfstate`). Operational
  entry points are `just cloudflare init|plan|apply|unlock`.'
verified_against:
- provision/cloudflare/main.tf
- provision/cloudflare/variables.tf
- provision/cloudflare/.env
- provision/cloudflare/terraform.tfvars
- provision/cloudflare/dns_records.tf
- provision/cloudflare/zone_settings.tf
- provision/cloudflare/notification.tf
- provision/cloudflare/mod.just
- provision/cloudflare/CLAUDE.md
- kubernetes/apps/networking/external-dns/app/externalsecret.yaml
- kubernetes/apps/cert-manager/cert-manager/issuers/externalsecret.yaml
drift_risk: Renovate bumps the Cloudflare provider (the inline `renovate:disablePlugin`
  annotation has no effect) — a major bump needs a careful manual plan. A new resource
  type needs its permission added to the home-ops-tofu token first (403 otherwise).
tags:
- area-reference
- cloudflare
- provision
- opentofu
---

# cloudflare — current state

## Metadata (observation-form, schema validation)

- [area] cloudflare
- [status] current
- [confidence] high
- [verified_at] 2026-12-16

## Summary

Cloudflare is DNS-only for the public domain. `provision/cloudflare/` declares one zone (the variable `CF_DOMAIN_NAME`), 14 DNS records (personal site, CAA, the towonel `edge` CNAME, `www`, the Zoho mail stack and the SMTP2GO `msg` subdomain), DNSSEC, Universal SSL off, and two notification policies delivered to the Pushover email gateway. Nothing is proxied: public traffic reaches the cluster through the towonel TLS-passthrough edge, so Cloudflare neither proxies nor inspects it. The hostnames of cluster apps are ExternalDNS-owned records outside this stack.

The engine is OpenTofu with an S3 backend on the OVH state bucket, state and plan encrypted client-side and `enforced` ([[AD-027-opentofu-encrypted-state]]). The provider authenticates with the scoped user token `home-ops-tofu` ([[cloudflare-api-token-migration]]). Every credential is injected from 1Password through `op run --no-masking --env-file=./.env -- tofu ...`, wrapped by `just cloudflare init|plan|apply|unlock`.

## Components

- [component] OpenTofu S3 backend + encryption — OVH state bucket, key `cloudflare/terraform.tfstate`, `use_lockfile`, pbkdf2 + aes_gcm enforced for state and plan, `required_version = "~> 1.10"` (provision/cloudflare/main.tf:1-32)
- [component] Cloudflare provider — `cloudflare/cloudflare` 5.30.0 from registry.opentofu.org, pinned exactly; lock hashes checked in CI against the signed SHA256SUMS (provision/cloudflare/main.tf:34-41, provision/verify-lock-checksums.sh). No other provider.
- [component] Provider auth — `api_token = var.CF_API_TOKEN` (provision/cloudflare/main.tf:43-45), `TF_VAR_CF_API_TOKEN=op://Private/Cloudflare/terraform_api_token` (provision/cloudflare/.env). Token `home-ops-tofu`, user-owned, no expiry, no IP filter: Zone Read, DNS Write, SSL and Certificates Write on the home-ops zone; Notifications Write on the home-ops account.
- [component] Zone — `cloudflare_zone.domain`, `type = "full"`, name `CF_DOMAIN_NAME` (HomeOps), account `CF_ACCOUNT_ID` (Private) (provision/cloudflare/main.tf:47-53)
- [component] Personal site — apex A + AAAA to statichost.eu, `www` CNAME to the apex (provision/cloudflare/dns_records.tf:11-27, 68-75)
- [component] CAA — apex `0 issue` and `0 issuewild` `letsencrypt.org` only (provision/cloudflare/dns_records.tf:32-54)
- [component] towonel edge — `cloudflare_dns_record.towonel_edge`, `edge.<domain>` CNAME to `local.towonel_edge` (`edge-eu.towonel.dev`), DNS-only, TTL 60; regional failover changes the local alone (provision/cloudflare/dns_records.tf:4-5, 59-66). ExternalDNS points every public hostname at it.
- [component] Mail DNS — MX (Zoho `mx`/`mx2`/`mx3.zoho.eu`, priorities 10/20/50), SPF `include:zohomail.eu ~all`, DKIM `zmail` + `zcal`, DMARC `p=reject; sp=reject; adkim=s; aspf=s; pct=100` (provision/cloudflare/dns_records.tf:80-129, terraform.tfvars)
- [component] SMTP2GO `msg` subdomain — `_dmarc.msg` (`aspf=r`) plus return, DKIM and tracking CNAMEs (provision/cloudflare/dns_records.tf:134-170)
- [component] DNSSEC — `cloudflare_zone_dnssec`, `status = "active"` (provision/cloudflare/zone_settings.tf:4-7)
- [component] Universal SSL off — `cloudflare_universal_ssl_setting`, `enabled = false`: nothing is proxied, and it keeps Cloudflare's CAA issuers out of the zone (provision/cloudflare/zone_settings.tf:9-13)
- [component] Notification policies — HTTP DDoS (`dos_attack_l7`) and abuse report (`abuse_report_alert`), email mechanism to `PUSHOVER_CLOUDFLARE_EMAIL` (provision/cloudflare/notification.tf:6-34)
- [component] Just recipes — `just cloudflare init|plan|apply|unlock`, each one `op run ... -- tofu` subcommand (provision/cloudflare/mod.just)

## Credentials

| Credential | 1Password | Consumers | Scope (API read-back 2026-12-16) |
|---|---|---|---|
| `home-ops-tofu` token | `Private/Cloudflare/terraform_api_token` | OpenTofu (`just cloudflare`) | home-ops zone: Zone Read, DNS Write, SSL and Certificates Write; home-ops account: Notifications Write |
| `home-ops-cert-manager` token | `HomeOps/cloudflare/cert_manager_api_token` (cluster-readable) | cert-manager DNS-01 (`cert-manager-issuer` ExternalSecret → `cert-manager-issuer-secret`) | home-ops zone: Zone Read, DNS Write |
| `home-ops-external-dns` token | `HomeOps/cloudflare/external_dns_api_token` (cluster-readable) | ExternalDNS (`external-dns` ExternalSecret → `external-dns-secret`) | home-ops zone: Zone Read, DNS Write |
| Global API Key + username | `Private/Cloudflare/global_apikey`, `username` | none; kept for emergencies and token management (rolled 2026-12-16) | whole user |

## Claims (verified against repo and live)

- [claim] "`just cloudflare plan` reports no changes with only the `home-ops-tofu` token as Cloudflare credential, and every edit permission was exercised live" (evidence: live, ref: 1b0c1d358 + [[cloudflare-api-token-migration]], verified: 2026-12-16)
- [claim] "cert-manager and ExternalDNS each use a dedicated token limited to the home-ops zone; the shared all-zones `apitoken_1` is deleted" (evidence: live — certificate `horvathzoltan-me` rev 47 issued through DNS-01 with the new token, ExternalDNS syncs clean, token list shows three tokens, ref: feccda472, verified: 2026-12-16)
- [claim] "State lives client-side encrypted in the OVH S3 state bucket, key `cloudflare/terraform.tfstate`; an unencrypted write is refused" (evidence: repo + live, ref: provision/cloudflare/main.tf:5-32, verified: 2026-12-15)
- [claim] "Every record is DNS-only; nothing proxy-only (WAF, bot management, cache rules, transforms, proxy zone settings, tunnel, Access) is managed" (evidence: repo, ref: provision/cloudflare/*.tf, verified: 2026-12-16)
- [claim] "The inline `# renovate:disablePlugin` directive does not stop Renovate: it bumped the provider 5.29.0 -> 5.30.0 in 4eb7ca327" (evidence: git history, verified: 2026-12-15)
- [claim] "The apex CAA set is `issue` + `issuewild` `letsencrypt.org` only" (evidence: live DoH via cloudflare-dns.com and dns.google, verified: 2026-12-15)
- [claim] "DMARC is `p=reject` with strict alignment; aggregate and forensic reports go to a Mailhardener mailbox" (evidence: repo, ref: provision/cloudflare/dns_records.tf:122-129 + terraform.tfvars, verified: 2026-12-16)

## Rules

- [rule] Do not proxy a record: the towonel edge is TLS passthrough, and a proxied record breaks it and the PROXY v2 client IP.
- [rule] Do not reintroduce Cloudflare Access ([[cloudflare-access-decommission]]); Pocket ID is the only identity gate. A new public host needs a Pocket ID client or a justified exemption in `provision/pocket-id/clients.yaml`. See [[iam]].
- [rule] Do not reintroduce a Cloudflare-side country rule; country gating is on-prem in Envoy (`envoy-external-edge`). See [[networking]].
- [rule] Never turn Universal SSL on, not even to test a permission: it re-injects Cloudflare's CAA issuers.
- [rule] A new Cloudflare resource type needs its permission group added to `home-ops-tofu` before the apply (provision/cloudflare/CLAUDE.md).

## Drift Risk

- [drift] Renovate bumps the provider despite the `renovate:disablePlugin` annotation; major bumps break schemas and need a manual plan.
- [drift] Removing a zone setting from the code only drops it from state; the zone keeps the last value (the old proxy-only settings stay set, harmless while nothing is proxied).
- [drift] Mail DNS spans Zoho (primary) and SMTP2GO (`msg`); a provider switch needs coordinated MX/SPF/DKIM/DMARC edits.

## Open Questions / Gaps

- [gap] No disaster-recovery runbook for a lost state or passphrase; the 2026-12-15 cut-over showed a full rebuild by `import` blocks works (22 resources, plan "No changes").
- [gap] The roll invalidating the old Global API Key was not measured: the owner stored the new value in the same field before the old one could be tested.

## Relations

- relates_to [[networking]]
- relates_to [[ovh-storage]]
- relates_to [[iam]]
- relates_to [[AD-027-opentofu-encrypted-state]]
- relates_to [[cloudflare-api-token-migration]]
- relates_to [[cloudflare-tunnel-to-towonel]]
- relates_to [[cloudflare-access-decommission]]
- part_of [[home-ops-platform]]
- supersedes [[cloudflare-readme]]

## History

- 2026-08-03 — full re-verification against the HCL source.
- 2026-11-14 — MTA-STS / TLS-RPT stack removed (PR #4776); country gating moved from the zone WAF to Envoy (a5fb33272).
- 2026-12-01 — caa-ct-monitoring abandoned; its CAA records and `cloudflare_ct_alerting` removed (0749b38e5).
- 2026-12-04 — Cloudflare Access retired ([[cloudflare-access-decommission]]): 19 resources destroyed.
- 2026-12-10 — tunnel, zone WAF + GitHub hooks list, managed transforms, bot management, cache-bypass ruleset, proxy zone settings, the tunnel notification policies and `delete_stale_tunnels.sh` removed (66e144401, [[cloudflare-tunnel-to-towonel]]); Universal SSL off, CAA Let's Encrypt only.
- 2026-12-15 — engine and state moved to OpenTofu with encrypted OVH S3 state (73cd0bc66, [[tofu-encrypted-state-migration]]).
- 2026-12-16 — provider auth moved from the Global API Key to the scoped `home-ops-tofu` token (1b0c1d358); Global Key rolled; credential table added; cert-manager and ExternalDNS moved from the shared `apitoken_1` (all zones, all accounts, stale Cloudflare Tunnel Write) to one dedicated zone-scoped token each (feccda472), `apitoken_1` token and 1Password field deleted; body rewritten to the current stack (the tunnel/WAF/Access-era components and claims dropped, they live in git history).
