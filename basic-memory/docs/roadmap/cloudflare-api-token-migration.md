---
title: cloudflare-api-token-migration
type: roadmap
permalink: home-ops/docs/roadmap/cloudflare-api-token-migration
topic: Cloudflare Terraform provider auth hardening — Global API Key → scoped API
  Token
status: proposed
priority: medium
scope: Migrate provision/cloudflare Terraform provider authentication from the user
  Global API Key (var.CF_GLOBAL_APIKEY + var.CF_USERNAME) to a dedicated, user-owned,
  scoped API Token whose permissions cover exactly the managed surface (zone DNS/DNSSEC/settings/WAF/cache
  rules/bot management/managed transforms, account filter lists, tunnel, Access apps/policies/groups/IdP/service
  token, notifications), stored outside the cluster-reachable HomeOps vault, then
  roll the Global API Key.
rationale: A scoped token limits the provider credential to exactly the resources
  this repo manages, so the blast radius of that credential shrinks from the whole
  Cloudflare user (every account, zone, Worker, Registrar, billing) to the home-ops
  surface. The gain is only real if the old Global API Key is rolled afterwards and
  the new token is not parked in a vault the cluster can read.
options:
- Single dedicated user-owned token for Terraform only — RECOMMENDED
- Account-owned token — rejected for now (Super Bot Fight Mode is not supported by
  account-owned tokens, so cloudflare_bot_management would fail)
- Reuse the existing apitoken_1 — rejected (shared with in-cluster cert-manager and
  ExternalDNS; would widen an in-cluster credential to Access/Tunnel/WAF edit)
- Split per-product tokens — rejected (aliased provider blocks and per-resource provider=
  for little gain on a single-zone stack)
related_areas:
- cloudflare
- external-secrets
---

# Cloudflare Terraform provider auth hardening — Global API Key → scoped API Token

## Metadata (observation-form, schema validation)

- [topic] Cloudflare Terraform provider auth hardening — Global API Key → scoped API Token
- [status] proposed
- [priority] medium
- [researched_at] 2026-11-25
- [effort] M (~3–4h hands-on, plus a confidence window before the Global Key roll)

## What we gain

- The Terraform credential can touch only the home-ops zone and the account features this stack manages — no other zone, Workers, Registrar, billing, members or API-key management.
- The token is independently rotatable/revocable and can carry an expiry, without disturbing anything else.
- After the Global API Key is rolled, the most powerful Cloudflare credential no longer sits in a file-driven `op run` flow at all.

## What we lose / accept

- One more secret to rotate (token expiry), and a permission list that must grow when a new resource type is added to the stack (a missing permission shows up as a 403 on plan or apply).
- Write permissions are only proven by a real apply (see Risks R1).

## Current state (verified 2026-11-25)

- [fact] Provider auth: `provision/cloudflare/main.tf:46-49` → `email = var.CF_USERNAME`, `api_key = var.CF_GLOBAL_APIKEY`. Provider `cloudflare/cloudflare` **5.29.0** (main.tf:19-22, Renovate-disabled pin).
- [fact] Vars: `provision/cloudflare/variables.tf:91-94` (`CF_USERNAME`, used only by the provider block) and `:96-100` (`CF_GLOBAL_APIKEY`, already `sensitive = true` since fbe7690dc).
- [fact] `.env` sources `TF_VAR_CF_GLOBAL_APIKEY`, `TF_VAR_CF_USERNAME` and `TF_VAR_CF_ACCOUNT_ID` from the **`Private`** 1Password vault (`op://Private/Cloudflare/…`); everything else comes from `HomeOps`.
- [fact] The in-cluster ClusterSecretStore `onepassword-connect` reads vault **`HomeOps`** (`kubernetes/apps/external-secrets/onepassword-connect/app/clustersecretstore.yaml:11-12`). Anything put in `HomeOps` is reachable by the cluster's 1Password Connect token.
- [fact] The existing scoped token `op://HomeOps/cloudflare/apitoken_1` is shared by three consumers: cert-manager DNS-01 (`kubernetes/apps/cert-manager/cert-manager/issuers/externalsecret.yaml:17`), ExternalDNS (`kubernetes/apps/networking/external-dns/app/externalsecret.yaml:18`) and `provision/cloudflare/delete_stale_tunnels.sh:23`. It is not a candidate for Terraform.
- [fact] Terraform Cloud holds state only (`cloud {}` block, main.tf:5-10). The `op run` → `TF_VAR_*` flow working at all means the workspace runs in **local** execution mode (remote runs ignore local env), so no TFC workspace variable needs changing. Confirm once in the TFC UI (Settings → General → Execution Mode).
- [fact] No GitHub workflow uses Cloudflare credentials (`update-cloudflare-networks.yaml` calls the unauthenticated `/client/v4/ips`).

## Required permission set (from the actual resource inventory)

Resource inventory of `provision/cloudflare/*.tf` at HEAD: 27 `cloudflare_zone_setting`, 12 `cloudflare_dns_record`, 6 Access apps, 5 Access policies, 4 `cloudflare_notification_policy`, 2 rulesets, 2 Access groups, 1 each of zone, zone_dnssec, list, list_item, managed_transforms, bot_management, tunnel, Access IdP, Access service token; plus 2 `null_resource` (1Password write-back, unaffected).

Permission names are the dashboard names (the API reference says "Write" for "Edit"). Source: each endpoint's "Accepted Permissions" in the Cloudflare API reference + https://developers.cloudflare.com/fundamentals/api/reference/permissions/.

| Resource | Permission | Scope | Confidence |
|---|---|---|---|
| `cloudflare_zone` (refresh) | Zone: Read | Zone (the home-ops zone only) | verified — GET /zones/{id} accepts any zone permission |
| `cloudflare_zone` (update — only if an attribute drifts) | Zone: Edit | Zone | verified; **left out by default** (least privilege) — add only if a plan wants to change the zone object |
| `cloudflare_zone_setting` ×27 | Zone Settings: Edit | Zone | verified |
| `cloudflare_dns_record` | DNS: Edit | Zone | verified |
| `cloudflare_zone_dnssec` | DNS: Edit | Zone | verified |
| `cloudflare_ruleset` `http_request_firewall_custom` | Zone WAF: Edit | Zone | catalogue-level, phase not documented explicitly |
| `cloudflare_ruleset` `http_request_cache_settings` | Cache Rules: Edit | Zone | verified (cache-rules API doc; it also lists Account Rulesets/Account Filter Lists — add Account Rulesets: Edit only if the plan 403s) |
| `cloudflare_list` + `cloudflare_list_item` | Account Filter Lists: Edit | Account | verified on list create, item assumed same |
| `cloudflare_managed_transforms` | Transform Rules: Edit (any of Managed headers / Zone Transform Rules / Config Settings / Zone WAF works) | Zone | verified |
| `cloudflare_bot_management` (Free plan → Super Bot Fight Mode) | Bot Management: Edit | Zone | verified |
| `cloudflare_zero_trust_tunnel_cloudflared` | Cloudflare Tunnel: Edit | Account | verified |
| `cloudflare_zero_trust_access_policy` (reusable) | Access: Apps and Policies: Edit | Account | verified |
| `cloudflare_zero_trust_access_application` (all six use `zone_id`) | Access: Apps and Policies: Edit | **Zone** (and Account) | UNVERIFIED — the endpoint is `/{accounts_or_zones}/{id}/access/apps` and a zone-scoped variant exists; grant both |
| `cloudflare_zero_trust_access_group`, `…_identity_provider` | Access: Organizations, Identity Providers, and Groups: Edit | Account | verified |
| `cloudflare_zero_trust_access_service_token` | Access: Service Tokens: Edit | Account | verified |
| `cloudflare_notification_policy` ×4 | Notifications: Edit | Account | verified |

Token resource scoping: **Zone resources → Include → Specific zone → the home-ops zone**; **Account resources → Include → the home-ops account**. Not "All zones", not "All accounts".

## Decisions

- **D1 — user-owned vs account-owned token → user-owned.** Cloudflare's account-owned token compatibility table marks Super Bot Fight Mode as unsupported (https://developers.cloudflare.com/fundamentals/api/get-started/account-owned-tokens/), and `cloudflare_bot_management` with `fight_mode` on the Free plan is exactly that. Revisit if bot management leaves the stack or the table changes.
- **D2 — storage → `Private` vault, not `HomeOps`.** The Global Key lives in `Private` today, out of reach of the cluster's 1Password Connect. Putting a token with Access/Tunnel/WAF edit rights into `HomeOps` (as the earlier plan proposed) would make it readable by any compromise of the in-cluster Connect server — a regression against today. Suggested: `op://Private/Cloudflare/terraform_api_token`.
- **D3 — dedicated token, no reuse of `apitoken_1`.** Keeps the in-cluster DNS token narrow.
- **D4 — optional hardening: expiry yes, IP filter no.** A 12-month expiry with a calendar/Pushover reminder is cheap. Client IP filtering is skipped: the home WAN IP is not guaranteed static and Terraform also runs from the laptop on other networks, so it would cause lockouts more than it stops anything.
- **D5 — sequencing vs [[cloudflare-access-decommission]] and [[cloudflare-tunnel-to-towonel]].** Both shrink the permission set (all Access permissions; Tunnel, Filter Lists, WAF). Do this migration **now** rather than wait: narrowing a token later is a one-minute dashboard edit, while the Global Key exposure lasts until this lands. Add a "remove the now-unused token permissions" step to each of those items when they run.

## Plan

### Phase 0 — Preconditions
1. Clean `just cloudflare plan` on `main` with the current Global Key ("No changes").
2. Confirm TFC execution mode is Local.
3. Check nothing outside this repo uses the Global Key (other personal scripts, password-manager integrations, old tooling) — needed before the roll in Phase 4.

### Phase 1 — Create and store the token
1. Dashboard → My Profile → API Tokens → Create Custom Token, name `home-ops-terraform`, permissions per the table above, resources scoped to the specific zone + account, expiry per D4.
2. Store it in `op://Private/Cloudflare/terraform_api_token` (D2). Smoke-test outside Terraform: `GET /client/v4/user/tokens/verify` → `active`.

### Phase 2 — Swap the provider auth
1. `main.tf:46-49` → `provider "cloudflare" { api_token = var.CF_API_TOKEN }`.
2. `variables.tf`: add `CF_API_TOKEN` (`type = string`, `sensitive = true`); remove `CF_USERNAME` and `CF_GLOBAL_APIKEY`.
3. `.env`: replace the two lines with `export TF_VAR_CF_API_TOKEN=op://Private/Cloudflare/terraform_api_token`. Keep `TF_VAR_CF_ACCOUNT_ID`.
4. Make sure the shell has no `CLOUDFLARE_API_KEY` / `CLOUDFLARE_EMAIL` / `CLOUDFLARE_API_TOKEN` exported: provider v5 does **not** reject mixed credentials — each one falls back to its own env var, and cloudflare-go sends every header it has (`Authorization: Bearer` plus `X-Auth-Key`/`X-Auth-Email`), so a stray env var could silently keep the Global Key in play.
5. `just cloudflare plan` → must be "No changes". A 403 names the missing permission: add it to the token, re-plan. This step proves every **read** permission.

### Phase 3 — Prove write permissions (confidence window)
- A plan cannot prove Edit rights (R1). Keep the Global Key unrolled until each permission group has seen at least one real apply, or exercise them deliberately with a low-risk change set in one apply, reverted in the next: a TXT record (DNS), a harmless zone setting already at its value toggled and back (Zone Settings), a notification policy description (Notifications), an Access app `session_duration` (Access apps, zone + account), the WAF rule description (Zone WAF). Groups whose resources are effectively static (Tunnel, Service Tokens, IdP, Bot Management, DNSSEC) may be accepted on the table's evidence.

### Phase 4 — Retire the Global Key
1. Remove `global_apikey` / username fields from `op://Private/Cloudflare` once nothing reads them.
2. Dashboard → My Profile → API Tokens → API Keys → Global API Key → **Change** (roll). Only now does the old value stop being a whole-account credential that has passed through this workflow. (That the old value is invalidated on change is the expected behaviour but not stated explicitly in the docs — verify with one curl using the old value.)

### Phase 5 — Docs
- BM `docs/areas/cloudflare`: replace the Global-Key claim and drift entry; add the token name, vault path and permission list.
- `provision/cloudflare/CLAUDE.md`: one line — a new Cloudflare resource type needs its permission added to the `home-ops-terraform` token.
- Add the token-narrowing step to [[cloudflare-access-decommission]] and [[cloudflare-tunnel-to-towonel]] Phase 5b.
- Commit: `🔒 security(cloudflare): scoped api token for tf provider`.

## Risks

| # | Risk | Likelihood / impact | Mitigation |
|---|---|---|---|
| R1 | Missing **Edit** permission fails mid-apply → partially applied change | medium / medium | Plan only proves reads; a no-op apply proves nothing. Phase 3 confidence window; Global Key kept until then. Terraform state stays consistent (failed resources are simply not updated), re-apply after fixing the token. |
| R2 | Token stored in `HomeOps` → readable by in-cluster 1Password Connect | was in the earlier plan / high | D2: `Private` vault. |
| R3 | False hardening: Global Key never rolled | high if skipped / high | Phase 4 is part of done, not optional. |
| R4 | Stray `CLOUDFLARE_API_KEY`/`EMAIL` env vars mix auth modes silently | low / medium | Phase 2 step 4. |
| R5 | Zone-scoped Access apps need the zone-level Access permission (unverified) | medium / low | Grant both scopes; the read-plan catches a gap. |
| R6 | Token expiry lapses → plan/apply 401 | certain eventually / low | Reminder; no runtime impact (cluster never uses this token). |
| R7 | Global Key used by something outside this repo breaks on roll | unknown / medium | Phase 0 step 3. |
| — | Lock-out / state damage | none | Auth-only change; rollback = git revert of main.tf/variables.tf/.env while the Global Key still exists. No cluster impact at any phase. |

## Rollback

Until Phase 4: revert `main.tf`, `variables.tf`, `.env` to the Global Key lines; state untouched. After Phase 4 the old key is gone by design — rollback means fixing the token's permissions, or (emergency) using the rolled new Global Key from the dashboard.

## Verification

- `just cloudflare plan` → "No changes" with only `TF_VAR_CF_API_TOKEN` set.
- Phase 3 apply succeeds for each exercised permission group.
- `curl` with the old Global Key after the roll → 403/invalid.
- Out-of-scope check: the token lists another zone? `GET /zones` with the token returns only the home-ops zone.

## Related

- relates_to [[cloudflare]]
- relates_to [[cloudflare-tls-and-tfvar-hygiene]]
- relates_to [[cloudflare-access-decommission]]
- relates_to [[cloudflare-tunnel-to-towonel]]

## History

- 2026-11-25 — full re-assessment: corrected provider version (5.29.0) and line refs; full resource→permission matrix (added list, bot management, managed transforms, cache rules, Access groups/IdP, ct_alerting, zone-scoped Access apps); storage moved from `HomeOps` to `Private` (cluster-reachable vault); user-owned token decision; mixed-credential gotcha; Global Key roll as required final step; sequencing with Access decommission and towonel.

## Update — 2026-12-10: tunnel decommission shrinks the permission set

- [fact] [[cloudflare-tunnel-to-towonel]] removed the tunnel, the GitHub hooks filter list, the zone WAF ruleset, bot management, the cache-bypass ruleset and managed transforms from Terraform. Cloudflare Tunnel, Account Filter Lists, Zone WAF, Bot Management, Cache Rules and Transform Rules permissions are no longer needed; D1's Super Bot Fight Mode argument for a user-owned token no longer applies. Universal SSL (`cloudflare_universal_ssl_setting`) is new and needs an SSL and Certificates edit permission.
- [fact] `delete_stale_tunnels.sh` and the update-cloudflare-networks workflow are gone, so `apitoken_1` has two consumers left (cert-manager DNS-01, ExternalDNS).
