---
title: cloudflare-api-token-migration
type: roadmap
permalink: home-ops/docs/roadmap/cloudflare-api-token-migration
topic: Cloudflare provider auth hardening — Global API Key → scoped API Token
status: proposed
priority: medium
scope: Migrate provision/cloudflare provider authentication from the user Global API
  Key (var.CF_GLOBAL_APIKEY + var.CF_USERNAME) to a dedicated, user-owned, scoped
  API Token whose permissions cover exactly the managed surface (zone read, DNS records
  + DNSSEC, Universal SSL, account notification policies), stored in the Private vault
  outside the cluster-reachable HomeOps vault, then roll the Global API Key.
rationale: A scoped token limits the provider credential to exactly the resources
  this repo manages, so the blast radius of that credential shrinks from the whole
  Cloudflare user (every account, zone, Worker, Registrar, billing) to the home-ops
  zone and its notifications. The gain is only real if the old Global API Key is rolled
  afterwards and the new token is not parked in a vault the cluster can read.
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

# Cloudflare provider auth hardening — Global API Key → scoped API Token

## Metadata (observation-form, schema validation)

- [topic] Cloudflare provider auth hardening — Global API Key → scoped API Token
- [status] proposed
- [priority] medium
- [researched_at] 2026-11-25
- [reassessed_at] 2026-12-16
- [effort] S (~1h hands-on, plus a short confidence window before the Global Key roll)

## What we gain

- The OpenTofu credential can touch only the home-ops zone's DNS, DNSSEC and Universal SSL, and the account's notification policies — no other zone, Workers, Registrar, billing, members or API-key management.
- The token is independently rotatable/revocable and carries an expiry, without disturbing anything else.
- After the Global API Key is rolled, the most powerful Cloudflare credential no longer sits in a file-driven `op run` flow at all.

## What we lose / accept

- One more secret to rotate (token expiry), and a permission list that must grow when a new resource type is added to the stack (a missing permission shows up as a 403 on plan or apply).
- Edit permissions are only proven by a real write (Risks R1, Phase 3).

## Current state (verified 2026-12-16)

- [fact] Engine and state: OpenTofu, S3 backend on the OVH state bucket with enforced client-side encryption ([[AD-027-opentofu-encrypted-state]]); runs on the workstation through `just cloudflare init|plan|apply|unlock` = `op run --no-masking --env-file=./.env -- tofu …` (`provision/cloudflare/mod.just`). No remote execution, no HCP: provider credentials reach tofu only as `TF_VAR_*` from `op run`, and they are never in state.
- [fact] Provider auth: `provision/cloudflare/main.tf:43-46` → `email = var.CF_USERNAME`, `api_key = var.CF_GLOBAL_APIKEY`. Provider `cloudflare/cloudflare` **5.30.0** from registry.opentofu.org.
- [fact] Vars: `provision/cloudflare/variables.tf:70-73` (`CF_USERNAME`, used only by the provider block) and `:75-79` (`CF_GLOBAL_APIKEY`, `sensitive = true`).
- [fact] `.env` sources `TF_VAR_CF_ACCOUNT_ID`, `TF_VAR_CF_USERNAME`, `TF_VAR_CF_GLOBAL_APIKEY` from `op://Private/Cloudflare/…`, the state credential and passphrase from Private (`ovh-tofu-state`, `tofu-state-passphrase`); only `CF_DOMAIN_NAME` and the Pushover address come from `HomeOps`.
- [fact] The in-cluster ClusterSecretStore `onepassword-connect` reads vault **`HomeOps`**; anything put there is reachable by the cluster's 1Password Connect token.
- [fact] The existing scoped token `op://HomeOps/cloudflare/apitoken_1` has two consumers: cert-manager DNS-01 (`kubernetes/apps/cert-manager/cert-manager/issuers/externalsecret.yaml:17`) and ExternalDNS (`kubernetes/apps/networking/external-dns/app/externalsecret.yaml:18`). `delete_stale_tunnels.sh` is gone.
- [fact] The 2026-12-14 incident sweep ([[hcp-terraform-incident-response]]) found exactly one API token on the account (the cert-manager/ExternalDNS one) and no Access, tunnel, Workers, Pages, R2, rulesets or certificates.
- [fact] The Global API Key was never in the HCP states (execution was local), but it was used via `op run` during the 2026-12-14 containment and has not been rolled.
- [fact] No GitHub workflow uses Cloudflare credentials.

## Required permission set (resource inventory at HEAD, 2026-12-16)

Inventory of `provision/cloudflare/*.tf`: 1 `cloudflare_zone`, 14 `cloudflare_dns_record`, 1 `cloudflare_zone_dnssec`, 1 `cloudflare_universal_ssl_setting`, 2 `cloudflare_notification_policy`. Nothing else: the tunnel, WAF, cache rules, bot management, managed transforms, filter lists, proxy zone settings (66e144401) and Access (Access decommission) are gone.

Permission names are the dashboard names (the API reference says "Write" for "Edit"). Source: each endpoint's "Accepted Permissions" in the Cloudflare API reference + https://developers.cloudflare.com/fundamentals/api/reference/permissions/.

| Resource | Permission | Scope | Confidence |
|---|---|---|---|
| `cloudflare_zone` (refresh) | Zone: Read | Zone (the home-ops zone only) | verified — GET /zones/{id} accepts any zone permission |
| `cloudflare_zone` (update — only if an attribute drifts) | Zone: Edit | Zone | **left out** (least privilege) — add only if a plan wants to change the zone object |
| `cloudflare_dns_record` ×14 | DNS: Edit | Zone | verified |
| `cloudflare_zone_dnssec` | DNS: Edit | Zone | verified |
| `cloudflare_universal_ssl_setting` | SSL and Certificates: Edit | Zone | catalogue-level — confirm on the endpoint's Accepted Permissions at token creation |
| `cloudflare_notification_policy` ×2 | Notifications: Edit | Account | verified |

Token resource scoping: **Zone resources → Include → Specific zone → the home-ops zone**; **Account resources → Include → the home-ops account**. Not "All zones", not "All accounts".

## Decisions

- **D1 — user-owned token (owner 2026-12-16).** The original reason (Super Bot Fight Mode unsupported by account-owned tokens) disappeared with bot management. An account-owned token is now viable but gains little on a single-user account; user-owned stays.
- **D2 — storage → `Private` vault, not `HomeOps`.** `op://Private/Cloudflare/terraform_api_token`, next to the Global Key it replaces and the tofu state items (same reasoning as [[AD-027-opentofu-encrypted-state]]): no cluster consumer, so no reason to be cluster-readable.
- **D3 — dedicated token, no reuse of `apitoken_1`.** Keeps the cluster-readable DNS token narrow.
- **D4 — expiry yes, IP filter no.** A 12-month expiry with a calendar/Pushover reminder. No client IP filter: the WAN IP is not guaranteed static and tofu also runs off-LAN.

## Plan

### Phase 0 — Preconditions
1. `just cloudflare plan` on `main` with the current Global Key → "No changes".
2. Check nothing outside this repo uses the Global Key (personal scripts, password-manager integrations, old tooling) — needed before the roll in Phase 4. The account holds no other token or integration (incident sweep), so this is about the workstation only.

### Phase 1 — Create and store the token
1. Dashboard → My Profile → API Tokens → Create Custom Token, name `home-ops-tofu`, permissions per the table above, resources scoped to the specific zone + account, expiry per D4.
2. Store it in `op://Private/Cloudflare/terraform_api_token` (D2). Smoke-test outside tofu: `GET /client/v4/user/tokens/verify` → `active`.

### Phase 2 — Swap the provider auth
1. `main.tf:43-46` → `provider "cloudflare" { api_token = var.CF_API_TOKEN }`.
2. `variables.tf`: add `CF_API_TOKEN` (`type = string`, `sensitive = true`); remove `CF_USERNAME` and `CF_GLOBAL_APIKEY`.
3. `.env`: replace the two lines with `export TF_VAR_CF_API_TOKEN=op://Private/Cloudflare/terraform_api_token`. Keep `TF_VAR_CF_ACCOUNT_ID` and the state lines.
4. Make sure the shell has no `CLOUDFLARE_API_KEY` / `CLOUDFLARE_EMAIL` / `CLOUDFLARE_API_TOKEN` exported: provider v5 does **not** reject mixed credentials — each one falls back to its own env var, and cloudflare-go sends every header it has (`Authorization: Bearer` plus `X-Auth-Key`/`X-Auth-Email`), so a stray env var could silently keep the Global Key in play.
5. `just cloudflare plan` → "No changes". A 403 names the missing permission: add it to the token, re-plan. This proves every **read** permission.

### Phase 3 — Prove edit permissions
A plan cannot prove Edit rights (R1). With four permission groups it is cheap to prove each one before the roll:
- **DNS: Edit** and **Notifications: Edit** — one apply adding a TXT record and changing a notification policy `description`, reverted in the next apply.
- **SSL and Certificates: Edit** — never toggle Universal SSL through tofu: turning it on re-injects Cloudflare's CAA issuers. Instead a same-value `PATCH /zones/{id}/ssl/universal/settings` (`{"enabled": false}`) with the token via curl → 200.
- **DNSSEC** (DNS: Edit, already proven by the TXT apply) — optionally a same-value `PATCH /zones/{id}/dnssec` (`{"status": "active"}`).
- If an endpoint refuses a same-value PATCH, accept that group on the table's evidence.

### Phase 4 — Retire the Global Key
1. Remove the `global_apikey` / `username` fields from `op://Private/Cloudflare` once nothing reads them.
2. Dashboard → My Profile → API Tokens → API Keys → Global API Key → **Change** (roll). Verify with one curl using the old value → invalid.

### Phase 5 — Docs
- BM `docs/areas/cloudflare`: replace the Global-Key claims with the token name, vault path and permission list; while there, rewrite the stale Summary/Components body (still describes the tunnel, WAF, Bot Management) and align `verified_at`.
- `provision/cloudflare/CLAUDE.md`: one line — a new Cloudflare resource type needs its permission added to the `home-ops-tofu` token.
- Commit: `🔒 security(cloudflare): scoped api token for tofu provider`.
- Move this note to `docs/progress/`.

## Risks

| # | Risk | Likelihood / impact | Mitigation |
|---|---|---|---|
| R1 | Missing **Edit** permission fails mid-apply → partially applied change | low / medium | Phase 3 proves every group before the roll; state stays consistent, re-apply after fixing the token. |
| R2 | Token stored in `HomeOps` → readable by in-cluster 1Password Connect | avoided / high | D2: `Private` vault. |
| R3 | False hardening: Global Key never rolled | high if skipped / high | Phase 4 is part of done. |
| R4 | Stray `CLOUDFLARE_*` env vars mix auth modes silently | low / medium | Phase 2 step 4. |
| R5 | Token expiry lapses → plan/apply 401 | certain eventually / low | Reminder; no runtime impact (the cluster never uses this token). |
| R6 | Global Key used by something outside this repo breaks on roll | low / medium | Phase 0 step 2. |
| R7 | Universal SSL toggled while proving permissions → Cloudflare CAA issuers re-injected | avoided / medium | Phase 3: same-value PATCH only. |
| — | Lock-out / state damage | none | Auth-only change; state encryption and backend untouched; rollback = git revert of main.tf/variables.tf/.env while the Global Key still exists. No cluster impact. |

## Rollback

Until Phase 4: revert `main.tf`, `variables.tf`, `.env` to the Global Key lines; state untouched. After Phase 4 the old key is gone by design — rollback means fixing the token's permissions, or (emergency) using the rolled Global Key from the dashboard.

## Verification

- `just cloudflare plan` → "No changes" with only `TF_VAR_CF_API_TOKEN` as Cloudflare credential.
- Phase 3 writes succeed for DNS, Notifications and SSL.
- `GET /zones` with the token returns only the home-ops zone.
- `curl` with the old Global Key after the roll → invalid.

## Related

- relates_to [[cloudflare]]
- relates_to [[AD-027-opentofu-encrypted-state]]
- relates_to [[hcp-terraform-incident-response]]
- relates_to [[tofu-encrypted-state-migration]]
- relates_to [[cloudflare-tls-and-tfvar-hygiene]]
- relates_to [[cloudflare-access-decommission]]
- relates_to [[cloudflare-tunnel-to-towonel]]

## History

- 2026-11-25 — full assessment: resource→permission matrix over the then-current stack (tunnel, Access, WAF, bot management, cache rules, transforms, filter list), storage in `Private`, user-owned token because of Super Bot Fight Mode, mixed-credential gotcha, Global Key roll as the final step, sequencing before the Access decommission and towonel.
- 2026-12-10 — [[cloudflare-tunnel-to-towonel]] removed the tunnel, filter list, WAF, bot management, cache and transform resources; Universal SSL added.
- 2026-12-16 — re-assessed after the OpenTofu/encrypted-state migration ([[AD-027-opentofu-encrypted-state]]) and the HCP incident: permission set cut to Zone Read, DNS Edit, SSL and Certificates Edit, Notifications Edit; HCP/TFC steps dropped; line refs and provider version updated; D1 kept user-owned by the owner although account-owned is now viable; sequencing decision dropped (both dependencies done); Phase 3 rewritten around same-value PATCHes so Universal SSL is never toggled; effort M → S.
