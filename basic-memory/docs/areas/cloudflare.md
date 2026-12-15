---
title: cloudflare
type: area_reference
permalink: home-ops/docs/areas/cloudflare
area: cloudflare
status: current
confidence: high
verified_at: '2026-12-04'
summary: 'Cloudflare is the DNS provider only for the public domain: DNS zone (every
  record DNS-only; the towonel `edge` CNAME, CAA letsencrypt.org, mail-stack DNS),
  DNSSEC, Universal SSL off, and notification policies (HTTP DDoS, abuse report),
  managed by OpenTofu in `provision/cloudflare/`. State lives client-side encrypted
  in the OVH S3 state bucket (key `cloudflare/terraform.tfstate`). Secrets flow through 1Password via `op
  run`. Operational entry points are `just cloudflare init|plan|apply|unlock`. The
  tunnel, WAF and proxy-only settings were removed on 2026-12-10.'
verified_against:
- provision/cloudflare/main.tf
- provision/cloudflare/variables.tf
- provision/cloudflare/terraform.tfvars
- provision/cloudflare/dns_records.tf
- provision/cloudflare/zone_settings.tf
- provision/cloudflare/notification.tf
- provision/cloudflare/.terraform.lock.hcl
- provision/cloudflare/mod.just
- provision/cloudflare/CLAUDE.md
- provision/CLAUDE.md
- .claude/skills/cloudflare-terraform/SKILL.md
drift_risk: Renovate bumps the Cloudflare provider (the inline `renovate:disablePlugin`
  annotation has no effect) — major bumps (4.x -> 5.x already happened) tend to break
  schemas; a major needs a careful manual plan. Removing
  a `cloudflare_zone_setting` from Terraform only drops it from state; the zone keeps
  the last value (harmless while nothing is proxied).
tags:
- area-reference
- cloudflare
- provision
- terraform
---

# cloudflare — current state

## Metadata (observation-form, schema validation)

- [area] cloudflare
- [status] current
- [confidence] high
- [verified_at] 2026-12-01

## Summary

All Cloudflare-side resources for the public domain are declared as Terraform under `provision/cloudflare/`. The configuration covers one zone (the Terraform variable `CF_DOMAIN_NAME`), one Cloudflared tunnel (`CF_TUNNEL_NAME`), mail-stack DNS (MX/SPF/DKIM/DMARC/SMTP2GO), Cloudflare-managed transforms, WAF rules (GitHub-CIDR allowlist on the Flux webhook; the former non-Hungary country block moved on-prem to Envoy on 2026-11-14), zone hardening (SSL strict, TLS 1.2 floor, TLS 1.3 + 0-RTT, HTTP/3, DNSSEC, Bot Management), and Pushover-email-gateway notification policies.

The engine is OpenTofu; state is held in the OVH S3 state bucket (key `cloudflare/terraform.tfstate`, S3 lockfile), state and plan encrypted client-side with `enforced = true` ([[AD-027-opentofu-encrypted-state]]). All Cloudflare credentials, the Pushover gateway email, the state bucket credential and the passphrase come in as environment variables, injected from 1Password (state items in the Private vault) through `op run --no-masking --env-file=./.env -- tofu ...`. The four operational entry points are `just cloudflare init|plan|apply|unlock`.

A single Kubernetes consumer of the tunnel lives at `kubernetes/apps/networking/cloudflare-tunnel/`; it does not provision Cloudflare resources, it only runs the `cloudflared` daemon and consumes the tunnel credentials from 1Password via ExternalSecret. Tunnel creation/ID/secret remain Terraform-owned here.

## Components

- [component] OpenTofu S3 backend + encryption — OVH state bucket, key `cloudflare/terraform.tfstate`, `use_lockfile`, pbkdf2 + aes_gcm enforced for state and plan, `required_version = "~> 1.10"` (provision/cloudflare/main.tf:1-41)
- [component] Cloudflare provider — `cloudflare/cloudflare` from registry.opentofu.org, pinned exactly; Renovate looks it up in the OpenTofu registry (.renovate/overrides.json5) and CI checks the lock hashes against the signed SHA256SUMS (provision/cloudflare/main.tf:34-40)
- [component] Other providers — none; the unused github, external, random, http and null providers were dropped at the OpenTofu cut-over (73cd0bc66)
- [component] Cloudflare zone — `cloudflare_zone.domain` with `type = "full"`, name from the `CF_DOMAIN_NAME` variable (value supplied via TF_VAR from 1Password, so the repo cannot confirm it equals the cluster `${PUBLIC_DOMAIN}`), account from `CF_ACCOUNT_ID` (provision/cloudflare/main.tf:51-57)
- [component] Cloudflared tunnel — `cloudflare_zero_trust_tunnel_cloudflared.home-ops-tunnel` with name `CF_TUNNEL_NAME` and secret `CF_TUNNEL_SECRET`, post-create `null_resource` writes `tunnel_name`/`tunnel_id`/`tunnel_secret` back into 1Password item `cloudflare` in vault `HomeOps` (provision/cloudflare/tunnel.tf:1-16)
- [component] Tunnel DNS CNAME — `external.${PUBLIC_DOMAIN}` → `<tunnel-id>.cfargotunnel.com` proxied (provision/cloudflare/tunnel.tf:18-26)
- [component] Mail DNS records — MX (3 Zoho hosts with priorities 10/20/50), SPF, DKIM (zmail+zcal selectors), DMARC (p=reject, strict aspf/adkim) (provision/cloudflare/dns_records.tf, provision/cloudflare/terraform.tfvars)
- [component] SMTP2GO mail subdomain — `msg` DKIM/return/tracking CNAMEs + `_dmarc.msg` policy (provision/cloudflare/dns_records.tf:118-157)
- [component] Zone WAF ruleset — `cloudflare_ruleset.zone_waf_rules` (NOT `flux_webhook_waf`) holds ONE active rule; the second entry below is kept as history (provision/cloudflare/firewall_rules.tf):
  1. GitHub-CIDR allowlist on `flux-webhook`: `cloudflare_list.github_hooks_cidr_list` is populated from `https://api.github.com/meta` `hooks` ranges via a `for_each` `cloudflare_list_item`, and everything not in the list is blocked on that host (:1-15, :41-46).
  2. ~~Non-Hungary country block~~ — removed 2026-11-14 (a5fb33272); country gating is on-prem in Envoy `envoy-external-edge` (see "Country gating moved on-prem" below).
- [component] Zone settings — SSL strict, TLS 1.2 floor, TLS 1.3 + 0-RTT, HTTP/3, IPv6, WebSockets, opportunistic onion, DNSSEC active, security level high, browser/cache TTL = 0, Polish/Rocket Loader off, Brotli on, Bot Management with `fight_mode` + JS challenge, global cache-bypass ruleset (provision/cloudflare/zone_settings.tf)
- [component] Managed transforms — `add_visitor_location_headers` managed request header (provision/cloudflare/managed_transforms.tf:4-15)
- [component] Notification policies — Tunnel Health, Tunnel Update, HTTP DDoS (`dos_attack_l7`), Trust-and-Safety abuse report; all email-mechanism, delivered to the `PUSHOVER_CLOUDFLARE_EMAIL` gateway (provision/cloudflare/notification.tf)
- [component] Just recipes — `just cloudflare init|plan|apply|unlock` all wrap `op run --no-masking --env-file=./.env -- terraform ...` (provision/cloudflare/mod.just)
- [component] GitHub IP source — `data "http" "github_ip_ranges"` fetches `https://api.github.com/meta` once per plan; used by `firewall_rules.tf` (WAF list) (provision/cloudflare/main.tf:59-64)

- [component] `delete_stale_tunnels.sh` — operational helper in the area directory that keeps only the newest ACTIVE Cloudflared tunnel and deletes the rest (provision/cloudflare/delete_stale_tunnels.sh)
- [component] Zone settings scale — `zone_settings.tf` declares **27** `cloudflare_zone_setting` resources. Beyond the hardening set already named above it also pins `always_use_https`, `opportunistic_encryption`, `automatic_https_rewrites`, `browser_check`, `challenge_ttl`, `privacy_pass`, `always_online`, `development_mode`, `pseudo_ipv4`, `ip_geolocation`, `max_upload`, `email_obfuscation`, `server_side_exclude`, `hotlink_protection`

## Claims (verified against repo)

- [claim] "State lives client-side encrypted in the OVH S3 state bucket, key `cloudflare/terraform.tfstate`; an unencrypted write is refused" (evidence: repo + live, ref: provision/cloudflare/main.tf:5-32, verified: 2026-12-15)
- [claim] "The inline `# renovate:disablePlugin` directive does not stop Renovate: it bumped the provider 5.29.0 -> 5.30.0 in 4eb7ca327" (evidence: git history, verified: 2026-12-15)
- [claim] "Cloudflare provider authentication uses Global API Key (`var.CF_GLOBAL_APIKEY`) + account email (`var.CF_USERNAME`), not an API Token" (evidence: repo, ref: provision/cloudflare/main.tf:46-49 + variables.tf:70-79, verified: 2026-12-04)
- [claim] "The Cloudflared tunnel resource writes its `tunnel_id`/`tunnel_name`/`tunnel_secret` back into 1Password item `cloudflare` (vault `HomeOps`) via a local-exec `op item edit` after creation — the kubernetes-side ExternalSecret reads `account_id`, `tunnel_id` and `tunnel_secret` from that item (not `tunnel_name`; `account_id` is not written by Terraform)" (evidence: repo, ref: provision/cloudflare/tunnel.tf:9-16 + kubernetes/apps/networking/cloudflare-tunnel/app/externalsecret.yaml, verified: 2026-11-14)
- [claim] "Flux webhook is protected at the edge by a zone-level WAF ruleset that blocks everything not in `github_hooks_cidr_list` on `flux-webhook.${PUBLIC_DOMAIN}`, and on-prem by the `flux-system/github-webhook` SecurityPolicy plus the Flux Receiver HMAC" (evidence: repo, ref: provision/cloudflare/firewall_rules.tf, verified: 2026-12-04)
- [claim] "DMARC policy is `p=reject` with strict aspf+adkim and 100% application; aggregate + forensic reports go to a Mailhardener mailbox (`mailto:35be510b@in.mailhardener.com`)" (evidence: repo, ref: provision/cloudflare/dns_records.tf:108-115 + terraform.tfvars:16-20, verified: 2026-11-14)
- [claim] "Zone settings enforce strict SSL, TLS 1.2 floor, TLS 1.3 + 0-RTT, HTTP/3, IPv6, DNSSEC active, security level high, Bot Management `fight_mode` with JS challenge, and a zone-wide cache-bypass ruleset for any `*.${PUBLIC_DOMAIN}` request" (evidence: repo, ref: provision/cloudflare/zone_settings.tf:2-203, verified: 2026-11-14)
- [claim] "Notification policies route Tunnel Health, Tunnel Update, HTTP DDoS, and Abuse Report events to the Pushover email gateway via `PUSHOVER_CLOUDFLARE_EMAIL`" (evidence: repo, ref: provision/cloudflare/notification.tf:6-70, verified: 2026-11-24)
- [claim] "The zone publishes no CAA record and Terraform manages no CT alerting; the caa-ct-monitoring roadmap item was abandoned and its resources removed" (evidence: live DoH type=CAA empty, AD=true + `just cloudflare plan` no changes, ref: commit 0749b38e5, verified: 2026-12-01)
- [claim] "GitHub hook IP ranges are pulled live from `https://api.github.com/meta` on every plan; the WAF ruleset list depends on that single `data \"http\" \"github_ip_ranges\"` source" (evidence: repo, ref: provision/cloudflare/main.tf:59-64 + firewall_rules.tf:1-15, verified: 2026-12-04)
- [claim] "All four Just recipes (`init`, `plan`, `apply`, `unlock`) wrap a single Terraform subcommand inside `op run --no-masking --env-file=./.env -- terraform ...` — there is no raw-terraform path documented" (evidence: repo, ref: provision/cloudflare/mod.just:1-34, verified: 2026-11-14)
- [claim] "The Kubernetes cloudflare-tunnel workload (kubernetes/apps/networking/cloudflare-tunnel/) consumes tunnel credentials only — it does not create or mutate Cloudflare resources; the source of truth for tunnel name/ID/secret remains this Terraform stack" (evidence: repo, ref: kubernetes/apps/networking/cloudflare-tunnel/app/externalsecret.yaml + provision/cloudflare/tunnel.tf, verified: 2026-11-14)

- [claim] "The zone WAF holds only the flux-webhook GitHub-CIDR rule; the non-Hungary block was removed on 2026-11-14 and country gating lives in Envoy (`envoy-external-edge`)." (evidence: repo, ref: provision/cloudflare/firewall_rules.tf, verified: 2026-11-14)

## Drift Risk

- [drift] Cloudflare provider version is pinned with a Renovate disable annotation (`main.tf:18-22`, `.terraform.lock.hcl` constraint `5.29.0`) — major-version bumps must be done manually.
- [drift] The tunnel `null_resource` block writes secrets back to 1Password via `op item edit` as a one-shot `local-exec` after create. Terraform does not track the 1Password side — if the 1Password item is renamed, deleted, or its fields differ, the Kubernetes consumers silently break. There is no automated reconciliation.
- [drift] Mail-stack DNS uses Zoho as the primary mailbox provider plus SMTP2GO for the `.msg` subdomain. Provider switches require coordinated edits to MX/SPF/DKIM/DMARC.
- [drift] The Terraform provider authenticates with Cloudflare's **Global API Key** (`CF_GLOBAL_APIKEY`) rather than a scoped API Token. Wider blast radius if compromised — flagged as a hardening follow-up rather than current blocker.

## Open Questions / Gaps

- [gap] Claims are repo evidence. The live state was last confirmed on 2026-12-01, when `just cloudflare plan` reported "No changes. Your infrastructure matches the configuration." Re-run it from a credentialed shell to re-validate.
- [gap] The relationship between this stack and the in-cluster cloudflare-tunnel deployment was traced only at the contract level (1Password item shape). Detailed cluster wiring is documented in the networking area-reference.
- [gap] No formal disaster-recovery runbook for a lost state or passphrase; the 2026-12-15 cut-over showed a full rebuild by `import` blocks works (22 resources, plan "No changes").

## Relations

- relates_to [[networking]]
- relates_to [[ovh-storage]]
- part_of [[home-ops-platform]]
- supersedes [[cloudflare-readme]]

## History

- 2026-08-03 — full re-verification against the HCL source (`area-reference-staleness-audit`).
- 2026-11-14 — full re-verification against the HCL source and the live plan (no changes); fixed the
  provider pin (5.29.0) and the tunnel ExternalSecret field list.
- 2026-11-14 — the MTA-STS / TLS-RPT stack (Worker, KV, its DNS records, bypass Access app and WAF
  exception) was removed in PR #4776; the touched claims were re-checked. Detail lives in git history.
- 2026-12-01 — the caa-ct-monitoring roadmap item was abandoned: the CAA records and `cloudflare_ct_alerting`
  (added in c0b47a64d, already gone from state) were removed from the code in 0749b38e5; plan clean.
- 2026-12-04 — Cloudflare Access retired ([[cloudflare-access-decommission]]): access.tf and the CF_ACCESS_* variables
- 2026-12-15 — engine and state moved to OpenTofu with encrypted OVH S3 state ([[tofu-encrypted-state-migration]], 73cd0bc66); state/provider claims updated.
  removed, 19 resources destroyed, the hand-made WARP enrollment app deleted via API so the last group could go; plan clean.

## Cloudflare Access retired (2026-12-04)

- [fact] No Zero Trust Access object remains in the account: apps, policies, groups, identity providers and service tokens all list empty (API, 2026-12-04), and `just cloudflare plan` reports no changes.
- [fact] Pocket ID is the only identity gate on every public host except the two exemptions: idm (the IdP itself) and flux-webhook (GitHub-CIDR WAF rule + route SecurityPolicy + Flux receiver HMAC). The rest use gateway-oidc (dash, echo, fenykepek) or native OIDC with local-auth paths denied at the route (docs, recipes, fin, books, share; guard rule R8). See [[iam]].
- [rule] Do not reintroduce Cloudflare Access. A new public host needs a Pocket ID client or a justified exemption in `provision/pocket-id/clients.yaml`.

## Country gating moved on-prem (2026-11-14)

- [fact] The WAF country rule (former rule 2 of `zone_waf_rules`, "block non-HU except `country_block_exceptions`") was **removed** on 2026-11-14 (a5fb33272) along with its locals. The ruleset now holds only the flux-webhook GitHub-CIDR rule.
- [fact] Country gating is enforced only in Envoy: SecurityPolicy `envoy-external-edge` (HU-only, MaxMind GeoLite2-Country), with flux-webhook limited to GitHub hooks ranges by `flux-system/github-webhook`. See [[networking]] and [[onprem-geoip-country-filter]].
- [rule] Do not reintroduce a Cloudflare-side country rule. Access from abroad is granted in Envoy only.
- [observation] e2e test pattern from the parallel run (now historical): temporarily add the `echo` host to the country exception list and `public_bypass_apps`, probe from abroad (check-host.net for IPv4, the Globalping API for IPv6 and custom headers), revert, then confirm with `terraform plan` that nothing has drifted.

## Update — 2026-12-06: Cloudflare is DNS-only, the tunnel and WAF are legacy

- [fact] Public ingress no longer runs through Cloudflare. Every `envoy-external` hostname is a DNS-only CNAME that ExternalDNS writes to `edge.${PUBLIC_DOMAIN}` (Gateway annotation `external-dns.kubernetes.io/target`, kubernetes/apps/networking/envoy-gateway/config/gateway-external.yaml:21).
- [component] towonel edge record: `cloudflare_dns_record.towonel_edge`, name `edge`, CNAME to `local.towonel_edge` (`edge-eu.towonel.dev`), `proxied = false`, TTL 60. Regional failover means changing that local alone (provision/cloudflare/dns_records.tf:5, 59-66).
- [fact] The edge only reads the SNI and forwards raw TLS to the in-cluster towonel agent. Cloudflare neither proxies nor inspects cluster traffic, so it now owns the zone, DNS (the edge record, the mail stack, the personal site) and zone settings. See [[networking]] and [[cloudflare-tunnel-to-towonel]].
- [drift] `tunnel.tf` (tunnel, 1Password write-back, the proxied `external` CNAME), `delete_stale_tunnels.sh`, the Tunnel Health and Tunnel Update notification policies and `kubernetes/apps/networking/cloudflare-tunnel/` are still declared but carry no public traffic. They go in Phase 5b of [[cloudflare-tunnel-to-towonel]]. Until then the Components and Claims sections above describe declared state, not the serving path.
- [drift] The zone WAF rule for `flux-webhook` (GitHub CIDR list, firewall_rules.tf:32) only acts on proxied traffic. With flux-webhook DNS-only to the edge, the rule no longer sees requests. The live controls are the `flux-system/github-webhook` SecurityPolicy (GitHub hooks CIDRs) and the Flux Receiver HMAC token. The WAF ruleset is retired together with the tunnel.
- [fact] The README and root CLAUDE.md describe Cloudflare as DNS-only and the tunnel and WAF as legacy until decommission (commits bd83954b8, f21d9c66f).

## Update — 2026-12-10: tunnel, WAF and proxy-only settings decommissioned

- [decision] [[cloudflare-tunnel-to-towonel]] Phase 5a/5b/6 done early (owner, 2026-12-10). Supersedes every tunnel, WAF, managed-transform, bot-management, cache-bypass and proxy zone-setting component, claim and drift line above.
- [fact] Removed from provision/cloudflare: tunnel.tf (tunnel, 1Password write-back null_resource, proxied `external` CNAME, output), firewall_rules.tf (GitHub hooks list + zone WAF ruleset), managed_transforms.tf, delete_stale_tunnels.sh, CF_TUNNEL_* variables and .env lines, the Tunnel Health / Tunnel Update notification policies, the http + null providers and the github_ip_ranges data source. zone_settings.tf now holds only DNSSEC and `cloudflare_universal_ssl_setting` (enabled false).
- [fact] Universal SSL off removes Cloudflare's injected CAA issuers; the apex CAA set becomes `issue` + `issuewild letsencrypt.org` only. No accounturi pin: idm is an ExternalDNS CNAME, so it cannot carry CAA (D6 gap accepted).
- [fact] flux-webhook source filtering is on-prem only: `flux-system/github-webhook` SecurityPolicy (GitHub hooks CIDRs) + Flux Receiver HMAC.
- [fact] 1Password item `cloudflare` (HomeOps) lost tunnel_name/tunnel_id/tunnel_secret on 2026-12-10; remaining fields: username, credential, apitoken_1, domain_name, account_id.
- [open] `just cloudflare apply` not run yet (Terraform Cloud unreachable from the workstation on 2026-12-10); until then the live zone still has the tunnel, the WAF ruleset and Universal SSL on.
- [observation] [verify-status] verified_at deliberately NOT bumped until the apply lands and a second plan is empty.
