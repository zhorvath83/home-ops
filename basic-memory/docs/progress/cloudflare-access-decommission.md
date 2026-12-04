---
title: cloudflare-access-decommission
type: roadmap
permalink: home-ops/docs/progress/cloudflare-access-decommission
topic: Retire Cloudflare Access — Pocket ID (gateway-oidc or native OIDC) becomes
  the only identity gate on every public host
status: done — Access destroyed and fixes deployed 2026-12-04; closed by the owner
  with operational follow-ups open
priority: medium
scope: 'Remove all Cloudflare Access applications, policies, groups, the Google IdP
  and the mobile service token from provision/cloudflare/access.tf, plus the 1Password
  write-back. The Cloudflare Tunnel, WAF/firewall rules and DNS stay (their retirement
  belongs to cloudflare-tunnel-to-towonel). Gated on route-auth-coverage-guard: every
  public hostname must provably have a Pocket ID gate first.'
rationale: 'Since 2026-11-16 every public host has its own Pocket ID gate (gateway-oidc
  or native OIDC with local password paths blocked), so Access is a second login on
  top: Google sign-in before the Pocket ID passkey (fenykepek, dash, fin, echo), service-token
  headers for the Paperless/Mealie apps, and bypass entries that already rely on the
  app alone (books, share, idm). It keeps a second identity store (email lists in
  Terraform vars, a Google OAuth client) in sync by hand, and it hands Cloudflare
  the identity layer of traffic it already decrypts.'
options:
- Retire Access entirely after the guard proves coverage — RECOMMENDED
- Keep Access only on the most sensitive hosts (docs, fin, fenykepek) as a deliberate
  second factor
- Keep everything until the towonel cutover removes Access as a side effect
related_areas:
- cloudflare
- iam
- networking
---

> Originally at `docs/roadmap/cloudflare-access-decommission`. Moved to `docs/progress/` upon completion per the project's "Fully implemented roadmap items → progress/" convention.

# Cloudflare Access decommission

## Metadata (observation-form, schema validation)

- [topic] Retire Cloudflare Access — Pocket ID becomes the only identity gate on every public host
- [status] done — Access destroyed and fixes deployed 2026-12-04; closed by the owner with operational follow-ups open
- [closed_at] 2026-12-04
- [priority] medium
- [researched_at] 2026-11-16
- [effort] S–M

## What we gain

- One login per app: the Pocket ID passkey, with no Google sign-in in front of it.
- One identity source of truth. Today access is managed twice: Pocket ID groups (admin UI) and Access groups (email lists in `CF_ACCESS_UNRESTRICTED_USERS` / `CF_ACCESS_RESTRICTED_USERS`), and the two can drift.
- Mobile apps stop needing Cloudflare service-token headers: Swift Paperless and the Mealie app authenticate exactly as on the LAN.
- A smaller Cloudflare surface: Access apps, groups, policies, the Google OAuth client, the service token and its 1Password write-back `null_resource`.
- Prepares, and shrinks, Phase 5b of [[cloudflare-tunnel-to-towonel]].

## What we lose / accept

- **The deliberate two-system design goes away.** [[cloudflare-access-session-hardening]] (done) layered Pocket ID behind Access so that "sensitive apps require passing two independent identity systems". After this item, a phished or stolen Pocket ID session is enough on its own. Mitigations: passkey-only Pocket ID (phishing-resistant), per-app group ACLs, short Pocket ID sessions, CrowdSec and the HU-only geo gate. Decision D1 below.
- **Pre-auth app surfaces become internet-reachable** for HU source IPs: anything an app serves before login (paperless `/api/schema/` and `/api/remote_version/`, mealie `/api/app/about`, pingvin `/api/configs`, homepage `/api/healthcheck`, sure's `/sessions/new`, calibre `/static`). Behind Access only signed-in Google users saw these on the wildcard hosts. Per the 2026-11-16 audit they carry no secrets, but each app's unauthenticated code path now faces the internet.
- Cloudflare-side login telemetry (Access audit logs) disappears. Pocket ID's own audit log and login notifications remain.

## Current state (provision/cloudflare/access.tf, 2026-11-16)

| Access app | Domain | Policy | Effect today |
|---|---|---|---|
| `private_cloud` | `*.${domain}` | unrestricted users (Google), 24h | Google login before every host without its own app: dash, fin, echo, … |
| `paperless` | `docs` | service token (non_identity), then unrestricted users | mobile app via token headers, browser via Google |
| `mealie` | `recipes` | service token, then unrestricted users | same |
| `private_cloud_photos` | `fenykepek` | restricted users (Google) | Google, then the Pocket ID gate (since 2026-11-16) |
| `public_bypass` (for_each) | `www`, `share`, `idm`, `books` | bypass everyone | the app alone |
| `flux_webhook` | `flux-webhook` | bypass, GitHub hooks CIDRs | GitHub only; the route SecurityPolicy and the Flux HMAC also check |

Also: groups `UnrestrictedUsers` / `RestrictedUsers`, the Google IdP (`CF_ACCESS_GOOGLE_CL_ID/SECRET`), the `MobileAppsServiceToken` and its `op item edit cloudflare …` write-back.

- [fact] Every host reachable through envoy-external has a Pocket ID gate or is a justified exemption (route-auth-coverage-guard, live audit 2026-11-16): gateway-oidc (echo, fenykepek), native OIDC (docs, recipes, share, dash, fin, books — with paperless password paths and calibre OPDS/Kobo blocked at the route), the IdP itself (idm), and flux-webhook (CIDR + HMAC).
- [fact] `www` has a DNS-only (unproxied) record to the apex, so its Access bypass app has no effect on real traffic.

## Plan

### Phase 0 — Preconditions (blocking)
- route-auth-coverage-guard L1 is live and green. No public host may rely on Access as its only gate. Today this holds by audit; the guard makes it hold by construction.
- Paperless web login and Swift Paperless OIDC confirmed working against the public paperless client (2026-11-16 change).
- D1 decided.

### Phase 1 — Mobile apps first
- In Swift Paperless and the Mealie app, remove the Access service-token headers. They stay harmless while Access exists, and Phase 2 makes them unnecessary.

### Phase 2 — Terraform
- Remove from `access.tf`: all `cloudflare_zero_trust_access_application` resources, the access policies, groups, the Google IdP, the service token and the `null_resource` write-back. Remove the now-unused variables (`CF_ACCESS_*`) from `variables.tf`, `terraform.tfvars` and `.env`. Keep the GitHub-hooks `data.http` source if `firewall_rules.tf` still uses it.
- `just cloudflare plan`: expect only Access destroys. `just cloudflare apply`.
- 1Password: remove the `CF-Access-Client-Id/Secret` fields from the `cloudflare` item and the Google OAuth client credentials. Revoke the OAuth client in Google Cloud.
- Cloudflare API token `home-ops-terraform` (only if [[cloudflare-api-token-migration]] has landed; otherwise that migration simply omits these): after the apply, remove from the token
  - Access: Apps and Policies — Edit (both Account and Zone scope)
  - Access: Organizations, Identity Providers, and Groups — Edit (Account)
  - Access: Service Tokens — Edit (Account)
  Then `just cloudflare plan` → "No changes" proves nothing left needs them. If D1 keeps Access on some hosts, keep all three (only the service-token one goes if the service token is removed).

### Phase 3 — Verify (from outside the LAN, e.g. mobile data)
- Each public host answers with its own gate, not a Cloudflare Access page: gateway-oidc hosts 302 to `idm/authorize`, native apps show their SSO login, `books`/`share`/`idm` unchanged.
- `/opds`, `/kobo`, paperless Basic and `/api/token` POST still 403. A non-HU request is still 403 (geo gate). GitHub webhook redelivery still 200.

### Phase 4 — Docs
- `provision/cloudflare/CLAUDE.md`, `kubernetes/apps/networking/CLAUDE.md` (it mentions "Hosts behind the Cloudflare Access wildcard are still gated by Access first"), the cloudflare-terraform skill (user-applied), BM `docs/areas/cloudflare` and `iam`. Update [[cloudflare-tunnel-to-towonel]] Phase 5b to drop `access.tf` from its list.

## Pre-decommission audit (2026-12-03)

Live probes from a HU mobile network plus a source read of each pinned app version. The six wildcard hosts sit behind Access, so their origin behaviour was checked in source only.

- [fact] Public DNS publishes exactly the ten envoy-external hosts plus the tunnel CNAME; no internal host has a public record.
- [fact] idm, share and books answer directly (bypass); Pocket ID public denies (setup, signup, healthz, internal, X-API-KEY) all 403, unauthenticated email OTA disabled, signups disabled.
- [fact] Paperless 3.5.1: DISABLE_REGULAR_LOGIN is enforced in the allauth pre_authenticate hook, which /admin/login (secure_admin_login) and /api/auth/login both reach — no password path left.
- [fact] Calibre-Web-Automated 4.0.8 enforces config_disable_standard_login on POST /login; KOSync (503), remote login (403) and registration (404) are off in its DB.
- [fact] Pingvin 2.2.0 enforces oauth.disablePassword in the backend (live resetPassword 403).
- [risk] Sure 0.7.7 defaults onboarding_state to open; POST /registration creates a local account and opens a session regardless of AUTH_LOCAL_LOGIN_ENABLED. The /register PathPrefix did not cover /registration. Fixed: route deny + ONBOARDING_STATE=closed (bb0f4cd06).
- [risk] Mealie 3.32.0 ignores ALLOW_PASSWORD_LOGIN in POST /api/auth/token, so every local (auth_method MEALIE) account signs in with its password. Fixed: route deny (2199cc4c5). No Mealie mobile app is in use, so Phase 1's Mealie step falls away.
- [decision] Route auth guard rule R8 (8c740e2d7): every gate native client on envoy-external declares local_auth_deny, and each path must be denied on its public route. Calibre (ff1be3d66) and Pingvin (10b262f56) got route denies for their DB-toggled or backend-enforced paths.

### Pre-Phase-2 items (closed 2026-12-04)
- [x] Sure onboarding = closed in the DB (verified live, see Security review).
- Mealie local accounts (remove or convert the default admin), Mealie group/household private, Paperless share links, Pocket ID group membership vs the former Access email lists (home-gallery_users above all): still open, tracked under Manual follow-ups.
- [decision] Envoy OIDC session length: defaultRefreshTokenTTL 12h (c68657c90). Pocket ID 2.19 refresh tokens are opaque and rotate on every refresh (30-day server lifespan, also renewed), so this is a 12h inactivity cap, not an absolute session limit.
- [x] Outside-LAN deny check after the deploy (HU mobile network, slow pace): POST fin /registration and POST recipes /api/auth/token 403 in Phase 3 (see Execution); books /kosync/users/auth 403 re-checked after the 2026-12-04 push.

## Decisions

- [decision] **D1 — Second factor** (decided 2026-12-04): retire Access everywhere. The passkey-only Pocket ID is phishing-resistant; two logins per app were friction for little gain.
- [decision] **D2 — Order versus towonel** (decided 2026-12-04): Access goes first, independently of the towonel cutover.
- [decision] HSTS preload (decided 2026-12-04): not submitted. The apex (served outside Cloudflare) still sends `preload`, which keeps the domain eligible for a third-party submission; dropping the token there is the open, out-of-repo follow-up.

## Risks & mitigations

- **A host silently relied on Access** → Phase 0 makes the guard a precondition; Phase 3 tests every public host from outside.
- **A pre-auth app endpoint has an exploitable bug** → the same exposure the bypass hosts (books, share, idm) already have. Keep apps patched (Renovate), and keep CrowdSec AppSec and the geo gate in front.
- **Rollback**: `git revert` of the Terraform change + `just cloudflare apply` restores Access in minutes. Re-issued service-token values must then be re-entered in the mobile apps.

## Execution (2026-12-04)

- [fact] Phase 2 done: access.tf and the four CF_ACCESS_* variables removed (variables.tf, .env). The saved plan destroyed 19 resources in one apply. The UnrestrictedUsers group failed with `group_in_use`: a hand-made "Warp Login App" (WARP device enrollment, not in Terraform, policy MyDevices) still referenced it. WARP is not in use, so the app was deleted via API and a second apply removed the group. Committed in 02fd47ce8, so main matches the live state and a plan from main does not recreate Access. `just cloudflare plan` now reports no changes, and the account lists no Access app, policy, group, IdP or service token.
- [fact] Phase 3, from a HU mobile network right after the apply: docs, fin and books show their own SSO login; dash, echo and fenykepek 302 to idm/authorize; recipes, share and idm serve their app; flux-webhook 403 at the WAF. Route denies all 403: recipes /api/auth/token, /api/users/register, /api/users/forgot-password; fin /registration (GET+POST), POST /sessions, /password_reset, /api; docs POST /api/token/, Basic auth, headless login.
- [fact] Phase 1 falls away for Mealie (no mobile app in use). Swift Paperless still sends the dead service-token headers; harmless, remove when convenient.

### Acceptance status
- AC1 met (plan clean, apply done). AC2 met. AC4: path 403s met; GitHub webhook met (every push delivery after the change answered 200, 2026-12-04 20:12–20:38 UTC); geo 403 from abroad not re-checked (follow-up).
- AC3: Swift Paperless OIDC login not re-checked after the change (follow-up); Mealie app n/a.
- AC5 met: repo guides (root, provision/cloudflare, networking, selfhosted, pocket-id CLAUDE.md), README.md, the cloudflare-terraform, security-review, networking-platform and k8s-workloads skill references, BM cloudflare/networking/iam/k8s-workloads, and the towonel note (Phase 5b and every Access assumption trimmed) updated.
- AC6 n/a: the provider still uses the Global API Key; cloudflare-api-token-migration will simply omit the Access permissions.

### Manual follow-ups
- [x] 1Password: CF-Access-Client-Id/Secret and access_unrestricted_users/access_restricted_users dropped from the cloudflare item (done by the operator, 2026-12-04).
- [x] Google Cloud: the OAuth client behind HomeOps/google revoked and the item removed (done by the operator, 2026-12-04).
- [x] Sure onboarding = closed in the DB (verified live 2026-12-04, see Security review).
- [ ] At home: Mealie local accounts and private group/household, Paperless share links, Pocket ID group membership vs the former Access lists.
- [ ] Geo gate: a non-HU request answers 403 (AC4 remainder).
- [ ] Swift Paperless: OIDC login works without Access; remove the dead service-token headers (AC3).
- [ ] Paperless: measure XFF on the LAN and the external path, then fix `PAPERLESS_ALLAUTH_TRUSTED_PROXY_COUNT`.
- [decision] Closed by the owner on 2026-12-04 with the open items above: they are operational checks on the post-Access state, not decommission work.

## Security review (2026-12-04)

Two independent static reviews (public auth surface; docs vs repo) plus non-destructive live probes after the Access removal.

- [fact] No way found for an anonymous client to log in or reach data. Mealie, Paperless, Calibre, Pocket ID and gateway-oidc held; Envoy Gateway 1.10 normalizes paths by default (percent-encoding, dot segments, double slashes all 403 live).
- [risk] Fixed: Sure denies were bypassable through the Rails `(.:format)` suffix and trailing slash (live: `/registration.json`, `/sessions.json`, `/sessions/`, `/register.json`, `/mcp.json` reached the app). `/mcp` takes the static `MCP_API_TOKEN` with write tools — now LAN-only by decision. Denies rewritten as RegularExpression (EG ranks regex above PathPrefix), deployed in 326724aca; live after deploy `/registration.json` and `/mcp.json` 403. Sure signups verified closed in the DB.
- [risk] Fixed: Pingvin denies bypassable by case (Express); now a `(?i)` regex, deployed in 326724aca; live `/api/auth/SIGNIN` 403. The backend refused anyway.
- [decision] Guard R8 made framework-aware (`framework`, method-scoped entries, Envoy match semantics); it reproduces both bypasses on the old routes. Tests 52/52; shipped with the route fixes in 326724aca (the v1 guard cannot read regex denies, so the two land together).
- [fact] Unauthenticated API docs denied: paperless `/api/schema` (was 200, 342 KB), mealie `/docs`, `/openapi.json`, `/redoc` (326724aca; live docs `/api/schema/` and recipes `/openapi.json` 403). Paperless Basic-auth deny held (lowercase, TAB; VT/FF/duplicate headers 400 upstream).
- [decision] Accepted risk: paperless public client with the `x-paperless://` callback.
- [gap] Paperless allauth key collapses to the tunnel peer externally; needs a live XFF measurement.
- [fact] Deployed 2026-12-04: 326724aca (route denies + R8 v2), 02fd47ce8 (Access Terraform removal), a73755edc and 46fec00a8 (docs) pushed to main and reconciled by Flux. Live from a HU mobile network after the deploy: every bypass above answers 403, and normal paths still reach the apps (fin `/` 302, `/sessions/new` 200, share `/` 307, docs `/` 302, recipes `/` 200).
- [fact] Docs corrected: iam (inventory, R8, sessions, rate limits), k8s-workloads, networking, cloudflare BM notes; pocket-id, selfhosted, root CLAUDE.md; README; k8s-workloads and networking-platform skill references (publication default is now `envoy-internal`).

## Acceptance criteria

1. `just cloudflare plan` after the change shows no Access resources, and `apply` succeeded.
2. From outside the LAN every public host shows its Pocket ID gate (or the app's SSO login), with no Cloudflare Access interstitial.
3. Swift Paperless and the Mealie app work without service-token headers.
4. The Phase 3 negative checks (geo 403, path 403s, GitHub webhook 200) pass.
5. Docs and BM updated; towonel Phase 5b trimmed.
6. If the scoped Terraform token exists, its three Access permissions are revoked and a follow-up plan is clean.

## Related

- relates_to [[route-auth-coverage-guard]] (precondition)
- relates_to [[cloudflare-tunnel-to-towonel]]
- relates_to [[cloudflare-access-session-hardening]] (design this reverses)
- relates_to [[cloudflare-api-token-migration]] (token permissions to revoke)
- relates_to [[cloudflare]]
- relates_to [[iam]]
