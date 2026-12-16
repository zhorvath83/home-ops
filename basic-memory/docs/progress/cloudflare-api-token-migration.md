---
title: cloudflare-api-token-migration
type: roadmap
permalink: docs/progress/cloudflare-api-token-migration
topic: Cloudflare provider auth hardening — Global API Key → scoped API Token
status: done
priority: medium
scope: Migrate provision/cloudflare provider authentication from the user Global API
  Key (var.CF_GLOBAL_APIKEY + var.CF_USERNAME) to a dedicated, user-owned, scoped
  API Token covering exactly the managed surface (zone read, DNS records + DNSSEC,
  Universal SSL, account notification policies), stored in the Private vault outside
  the cluster-reachable HomeOps vault, then roll the Global API Key.
rationale: A scoped token limits the provider credential to exactly the resources
  this repo manages, so the blast radius of the credential used by the workflow shrinks
  from the whole Cloudflare user (every account, zone, Worker, Registrar, billing)
  to the home-ops zone and its notifications.
options:
- Single dedicated user-owned token for OpenTofu only — CHOSEN (owner 2026-12-16)
- Account-owned token — viable since bot management left the stack, not chosen (owner
  2026-12-16; single-user account, little gain)
- Reuse the existing apitoken_1 — rejected (cluster-readable HomeOps credential of
  cert-manager and ExternalDNS; would widen it to Notifications and SSL edit)
- Split per-product tokens — rejected (aliased providers for no gain on a 19-resource
  stack)
related_areas:
- cloudflare
- external-secrets
---

> Originally at `docs/roadmap/cloudflare-api-token-migration`. Moved to `docs/progress/` upon completion per the project's "Fully implemented roadmap items → progress/" convention.

# Cloudflare provider auth hardening — Global API Key → scoped API Token

## Metadata (observation-form, schema validation)

- [topic] Cloudflare provider auth hardening — Global API Key → scoped API Token
- [status] done (2026-12-16): token created, provider swapped (1b0c1d358), every edit permission proven live, Global API Key rolled by the owner.
- [priority] medium
- [researched_at] 2026-11-25
- [reassessed_at] 2026-12-16
- [completed_at] 2026-12-16

## Outcome

- [fact] The provider authenticates with the user-owned token `home-ops-tofu` (id `c135fb2e4063651de8d209869b83c39d`), stored in `op://Private/Cloudflare/terraform_api_token`. `provision/cloudflare/main.tf` sets only `api_token = var.CF_API_TOKEN`; `CF_USERNAME` and `CF_GLOBAL_APIKEY` are gone from `variables.tf` and `.env` (1b0c1d358).
- [fact] Token policies (API read-back): zone policy on the home-ops zone only — Zone Read, DNS Write, SSL and Certificates Write; account policy on the home-ops account only — Notifications Write. `GET /zones` with the token lists exactly one zone. No client IP filter, no expiry (`expires_on: null`).
- [fact] The Global API Key was rolled in the dashboard by the owner (2026-12-16). The new value is kept in `op://Private/Cloudflare/global_apikey` (with `username`) for emergencies and token management; no `.env`, recipe or script references it. The old value was overwritten before it could be tested, so its invalidation is taken from the owner's roll, not measured.
- [fact] Nothing outside this repo used the Global Key (owner, 2026-12-16).

## Decisions

- **D1 — user-owned token (owner 2026-12-16).** The original reason (Super Bot Fight Mode unsupported by account-owned tokens) disappeared with bot management. An account-owned token is viable but gains little on a single-user account.
- **D2 — storage → `Private` vault, not `HomeOps`.** No cluster consumer, so no reason to be readable by the in-cluster 1Password Connect (same reasoning as [[AD-027-opentofu-encrypted-state]]).
- **D3 — dedicated token, no reuse of `apitoken_1`.** Keeps the cluster-readable DNS token narrow.
- **D4 — no expiry, no IP filter (owner 2026-12-16).** The 12-month expiry the plan proposed was removed at the owner's request: no reminder to maintain, no plan/apply outage on lapse. No client IP filter: the WAN IP is not guaranteed static and tofu also runs off-LAN.
- **D5 — keep the rolled Global Key in `Private` (owner 2026-12-16).** The plan proposed deleting the `global_apikey` / `username` fields. Kept instead: managing the token itself (permissions, expiry) needs it, since the scoped token has no API Tokens permission, and it is outside every workflow.

## Required permission set (resource inventory at HEAD, 2026-12-16)

Inventory of `provision/cloudflare/*.tf`: 1 `cloudflare_zone`, 14 `cloudflare_dns_record`, 1 `cloudflare_zone_dnssec`, 1 `cloudflare_universal_ssl_setting`, 2 `cloudflare_notification_policy`.

| Resource | API permission group (dashboard: Write = Edit) | Group id | Scope |
|---|---|---|---|
| `cloudflare_zone` (refresh) | Zone Read | `c8fed203ed3043cba015a93ad1616f1f` | zone |
| `cloudflare_dns_record`, `cloudflare_zone_dnssec` | DNS Write | `4755a26eedb94da69e1066d98aa820be` | zone |
| `cloudflare_universal_ssl_setting` | SSL and Certificates Write | `c03055bc037c4ea9afb9a9f104b7b721` | zone |
| `cloudflare_notification_policy` | Notifications Write | `c3c847c5802d4ce3ba00e3e97b3c8555` | account |

- [rule] A new Cloudflare resource type needs its permission group added to `home-ops-tofu` before the apply (`provision/cloudflare/CLAUDE.md`). Zone Write is left out on purpose: add it only if a plan wants to change the zone object.
- [fact] Group ids come from `GET /user/tokens/permission_groups` (2026-12-16). The dashboard's token screen was redesigned and the owner could not find the groups there, so the token was created through `POST /user/tokens`.

## Execution log (2026-12-16)

1. Phase 0: `just cloudflare plan` with the Global Key → "No changes". No `CLOUDFLARE_*` / `CF_*` variable in the shell; the Global Key appeared only in `main.tf`, `variables.tf`, `.env`.
2. Phase 1: token created by API with the Global Key (precondition checks: no token of that name, no existing 1Password field). The value went straight into the 1Password field without being printed; read back from 1Password, `/user/tokens/verify` → `active`.
3. Phase 2: provider swap, `just cloudflare plan` → "No changes" with the token only (proves every read permission). Committed as 1b0c1d358.
4. Phase 3, edit permissions, all with the token:
   - DNS Write + Notifications Write: one apply adding a temporary TXT record `tofu-perm-test` and changing the `http_ddos_attack` description (1 added, 1 changed), reverted by the next apply (1 changed, 1 destroyed). Neither change was committed.
   - SSL and Certificates Write: same-value `PATCH /zones/{id}/ssl/universal/settings` `{"enabled":false}` after reading `false` → `success: true`. Universal SSL was never turned on (that would re-inject Cloudflare's CAA issuers).
   - DNSSEC: same-value `PATCH /zones/{id}/dnssec` `{"status":"active"}` after reading `active` → `success: true`.
5. Expiry removed (D4): `PUT /user/tokens/{id}` with the Global Key. Omitting `expires_on` keeps the old expiry; it must be sent as `null`. Read-back: `expires_on: null`, policies unchanged. A final `just cloudflare plan` → "No changes".
6. Phase 4: Global Key rolled by the owner; new value stored in the same field (D5).

## Gotchas

- [gotcha] Provider v5 does not reject mixed credentials: each credential falls back to its own env var (`CLOUDFLARE_API_KEY`, `CLOUDFLARE_EMAIL`, `CLOUDFLARE_API_TOKEN`) and cloudflare-go sends every header it has, so a stray env var can silently bring the Global Key back into play.
- [gotcha] `op` cannot reach the 1Password desktop app from inside the Bash sandbox, and `tofu validate` cannot start the provider plugin there: `just cloudflare ...` and raw tofu runs need the sandbox disabled.
- [gotcha] Token update (`PUT /user/tokens/{id}`) needs the full body (name, status, policies); an omitted `expires_on` is kept, not cleared.

## Risks (residual)

| # | Risk | Likelihood / impact | Mitigation |
|---|---|---|---|
| R1 | A new resource type is applied without its permission → 403 mid-apply | medium / low | CLAUDE.md rule; the plan's refresh usually shows the 403 first; state stays consistent. |
| R2 | The token leaks; with no expiry it stays valid until revoked | low / medium | Scope limited to one zone's DNS/SSL and account notifications; revoke and recreate in minutes with the Global Key. |
| R3 | The Global Key in `Private` leaks | low / high | Outside every workflow; only the 1Password account protects it. |

## Follow-up — dedicated cluster DNS tokens (2026-12-16)

- [fact] The shared `apitoken_1` (cert-manager + ExternalDNS, HomeOps vault) turned out to cover **all zones** (Zone Read, DNS Write) and **all accounts** (Cloudflare Tunnel Write, a leftover of the deleted `delete_stale_tunnels.sh`).
- [decision] (owner) One dedicated token per consumer, then drop `apitoken_1`. D3 above is superseded: `apitoken_1` no longer exists.
- [fact] Created by API (Global Key): `home-ops-cert-manager` → `HomeOps/cloudflare/cert_manager_api_token`, `home-ops-external-dns` → `HomeOps/cloudflare/external_dns_api_token`; both Zone Read + DNS Write on the home-ops zone only, no expiry. Each one created and deleted a TXT record through the API before the cut-over.
- [fact] feccda472: the two ExternalSecret templates read the new fields; Secret names and the `api-token` key are unchanged, so the ClusterIssuer and the ExternalDNS HelmRelease were untouched. After the push both ExternalSecrets synced, Reloader restarted ExternalDNS (clean sync), and a manually triggered renewal of `networking/horvathzoltan-me` issued rev 47 (order valid, challenge TXT cleaned up) with the new cert-manager token.
- [fact] Token `last_used_on`: `apitoken_1` last at 20:50:39Z, before the ExternalDNS restart; the new tokens took over. Then the `apitoken_1` token and its 1Password field were deleted. Remaining tokens: `home-ops-tofu`, `home-ops-cert-manager`, `home-ops-external-dns`.
- [observation] DNS-01 propagation takes up to ~1h on this zone (SOA minimum 1800 s negative caching on the 1.1.1.1 DoH resolvers cert-manager checks against); rev 46 took the same with the old token, so it is not token-related.

## Related

- relates_to [[cloudflare]]
- relates_to [[AD-027-opentofu-encrypted-state]]
- relates_to [[hcp-terraform-incident-response]]
- relates_to [[tofu-encrypted-state-migration]]
- relates_to [[cloudflare-tls-and-tfvar-hygiene]]
- relates_to [[cloudflare-access-decommission]]
- relates_to [[cloudflare-tunnel-to-towonel]]

## History

- 2026-11-25 — full assessment over the then-current stack (tunnel, Access, WAF, bot management, cache rules, transforms, filter list): user-owned token because of Super Bot Fight Mode, storage in `Private`, mixed-credential gotcha, Global Key roll as the final step.
- 2026-12-10 — [[cloudflare-tunnel-to-towonel]] removed the tunnel, filter list, WAF, bot management, cache and transform resources; Universal SSL added.
- 2026-12-16 — re-assessed after the OpenTofu/encrypted-state migration and the HCP incident (permission set cut to four groups), then executed the same day; expiry dropped and the rolled Global Key kept on the owner's decision.
