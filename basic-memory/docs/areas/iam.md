---
title: iam
type: area_reference
permalink: home-ops/docs/areas/iam
area: iam
status: current
confidence: high
verified_at: '2026-08-03'
summary: Pocket ID is the cluster OIDC Identity Provider; its clients and groups are
  Terraform-managed in provision/pocket-id, and workloads that do not speak OIDC are
  gated by the shared gateway-oidc Envoy-native OIDC component. Since 2026-12-04 Pocket
  ID is the only identity gate on public hosts (Cloudflare Access retired).
verified_against:
- kubernetes/apps/security/pocket-id/app/helmrelease.yaml
- kubernetes/apps/security/pocket-id/app/httproute.yaml
- kubernetes/components/gateway-oidc/securitypolicy.yaml
- kubernetes/components/gateway-oidc/externalsecret.yaml
- provision/pocket-id/clients.yaml
- provision/pocket-id/clients.tf
- provision/pocket-id/locals.tf
- kubernetes/apps/observability/grafana/instance/grafana.yaml
- kubernetes/apps/selfhosted/pingvin-share-x/app/config/config.yaml
- kubernetes/apps/networking/envoy-gateway/config/validatingadmissionpolicy.yaml
- kubernetes/apps/networking/envoy-gateway/config/gateway-policies.yaml
- kubernetes/apps/crowdsec/crowdsec-web-ui/
- kubernetes/apps/security/pocket-id/app/backendtlspolicy.yaml
- kubernetes/apps/security/pocket-id/app/certificate.yaml
- provision/pocket-id/mod.just
- provision/pocket-id/groups.tf
---

# Identity & Access Management (IAM)

## 1. Components

### Pocket ID — the IdP

- **Role**: sole source of truth for users and groups; the single OIDC provider for every workload.
- **Placement**: `kubernetes/apps/security/pocket-id/`, namespace `security`, exposed at `idm.${PUBLIC_DOMAIN}` on both `envoy-external` and `envoy-internal`.
- **Authentication**: passkey-only. There is no password credential.
- **Serving**: the pod terminates TLS itself on port 1411 (`TLS_CERT`/`TLS_KEY` are file paths to a cert-manager `Certificate`), and a `BackendTLSPolicy` makes envoy speak HTTPS upstream with `hostname: idm.${PUBLIC_DOMAIN}`.
- **Metrics**: OTel Prometheus exporter on `:9464`, scraped through a `ServiceMonitor`.
- **State**: SQLite on the `pocket-id` PVC, backed up by the shared `components/volsync` plane. The GeoLite2 mmdb lives on an `emptyDir` so it stays out of the backup.

### gateway-oidc — the OIDC gate

- **Role**: reusable Kustomize component (`kubernetes/components/gateway-oidc/`) that attaches an Envoy-native OIDC `SecurityPolicy` to an app's `HTTPRoute`, for apps that cannot speak OIDC themselves.
- **Consumers** set `APP` (+ optional `APP_SUBDOMAIN`, `HTTPROUTE_NAME`) through Flux `postBuild.substitute`.
- **Flow**: Envoy redirects to the IdP, exchanges the authorization code, sets the id-token/access-token cookies, then forwards the authenticated request to the backend.
- **Cookies**: `${APP}-id-token` / `${APP}-access-token`, `sameSite: Strict` (safe because `idm.*` and `app.*` share the registrable domain), tokens encrypted by default.
- **No authorization block**: group access is decided at the IdP, not in the policy.
- **Session**: `defaultRefreshTokenTTL: 12h`. Pocket ID refresh tokens are opaque and rotate on every refresh, so the 12h refresh cookie is renewed each time — a 12h inactivity cap, not an absolute session limit (the EG default was 7 days).

## 2. Trust chain

`User -> Envoy Gateway -> SecurityPolicy (OIDC) -> App`

- [observation] [security] **Hostname admission guard**: a `ValidatingAdmissionPolicy` (native CEL) in `envoy-gateway/config/validatingadmissionpolicy.yaml` gates HTTPRoute hostname claims — only the `security` namespace may claim `idm.${PUBLIC_DOMAIN}`, and non-security namespaces may not claim a wildcard covering it. This closes the route-collision / WebAuthn-origin-binding hijack path on the IdP plane. See [[networking]].
- [observation] [security] **Header stripping**: the Envoy Gateway `ClientTrafficPolicy` removes `Remote-User`, `Remote-Email`, `Remote-Groups`, `Remote-Name`, `Remote-Sub` from inbound requests, so identity headers cannot be supplied by a client. Defense in depth; never narrow it.
- [observation] [security] **PKCE is always on**. Envoy Gateway sends `code_challenge`/S256 on every gated flow and the behaviour is not configurable in the `SecurityPolicy`. Every client therefore carries `pkce_enabled = true` unless the app provably cannot send a challenge, because Pocket ID only *verifies* a challenge for clients that require it.
- [observation] [security] **Admin API is not publicly reachable**: the `pocket-id-external` HTTPRoute returns 403 for any request carrying an `X-API-KEY` header, and also for `/setup`, `/signup`, `/api/signup`, `/st/`, `/healthz`, and `/internal/`. The `envoy-internal` route carries no such filters, so administration and provisioning run from the LAN.

## 3. OIDC endpoint convention

- [observation] [convention] Pocket ID serves **one issuer for every client**: `https://idm.${PUBLIC_DOMAIN}`. Native clients resolve the rest through `/.well-known/openid-configuration`, while the `gateway-oidc` component pins its endpoints (see §8). There are no per-client issuer URLs.
- [observation] [endpoint] authorize `/authorize` · token `/api/oidc/token` · userinfo `/api/oidc/userinfo` · end-session `/api/oidc/end-session` · JWKS `/.well-known/jwks.json`.
- [observation] [scopes] `openid`, `profile`, `email`, `groups`, `offline_access`. The `groups` claim carries the group **name** verbatim — no realm or domain suffix — so role mappings match on the bare name.
- [observation] [consequence] Every endpoint is the public issuer, per AD-023. The OIDC backchannel is therefore ordinary gateway traffic (client pod -> envoy VIP -> pocket-id). Baseline-egress clients need nothing; a client carrying `egress.home.arpa/custom-egress` MUST also carry `egress.home.arpa/allow-gateways` or its token exchange is dropped by its own CNP posture. Current carriers: grafana, pingvin-share-x, calibre-web-automated. **The new native client `crowdsec-web-ui` carries NEITHER label** (kubernetes/apps/crowdsec/crowdsec-web-ui/app/helmrelease.yaml has no `egress.home.arpa` labels), so whether its token-exchange hairpin survives its CNP posture is an open cluster-runtime question.
- [observation] [dns] The hairpin resolves through the coredns split-horizon zone: `${PUBLIC_DOMAIN}` forwards to `${K8S_GATEWAY_IP}` (k8s-gateway), so pods reach the envoy-internal VIP without the node-resolver -> router hop.

## 4. Provisioning model

- [observation] [terraform] Clients and groups are declared in `provision/pocket-id/clients.yaml` and applied with `just pocket-id apply`. Engine OpenTofu (since 2026-12-16, [[AD-027-opentofu-encrypted-state]]); provider `trozz/pocketid` 2.5.0; state in the OVH S3 state bucket, key `pocket-id/terraform.tfstate`, client-side encrypted (state and plan enforced), bucket credential and passphrase in the 1Password Private vault.
- [observation] [terraform] Plans and applies run from the LAN only: the admin API is reachable only through `envoy-internal`, because the public route answers 403 to any request with `X-API-KEY`.
- [observation] [terraform] `locals.tf` derives the callback URL per client (`/oauth2/callback` for gateway-gated apps, an app-specific path for native ones) and reads `PUBLIC_DOMAIN` from `kubernetes/components/common/vars/cluster-settings.yaml`, so the domain is not duplicated.
- [observation] [terraform] `client_id` is set explicitly to the app name and is not secret, which is why manifests can carry it as a literal (`client-id: ${APP}`).
- [observation] [scope] **Users are not Terraform-managed.** Accounts, passkey enrolment, and group membership are administered in the Pocket ID admin UI. Terraform owns groups and clients only.

### Group-restriction guard (security control)

- [observation] [security] Pocket ID itself is **not** permissive: `IsUserGroupAllowedToAuthorize` returns true immediately when `IsGroupRestricted` is false, and otherwise requires membership — a client marked restricted with an empty group list denies everyone.
- [observation] [security] The gap is in the **Terraform provider**, which does not expose `isGroupRestricted` and instead derives it as "the `allowed_user_groups` list is non-empty". An empty list therefore reaches the API as *not restricted*, admitting every account.
- [observation] [remediation] Three layers guard this: a `lifecycle.precondition` in `clients.tf` blocks an empty group list at apply time; `lint.sh` mirrors the check; and `just pocket-id audit` queries the running IdP for any client whose restriction is off, which is what catches a client created in the admin UI behind Terraform's back.
- [observation] [limitation] The provider also omits `skipConsent` from its request body, so enabling "skip consent" in the admin UI is silently reverted the next time Terraform updates that client — invisibly, since the field is absent from the schema and never appears in a plan.

## 5. Secret delivery

- [observation] [secret] Client secrets live in the 1Password item `HomeOps/pocket-id-clients`, one `<app>_client_secret` field per client. `just pocket-id apply` writes them from Terraform outputs; raw `terraform apply` skips that sync and leaves consumers stale.
- [observation] [secret] A Pocket ID client secret is returned by the API **only at creation**. The 27 clients imported at the OpenTofu cut-over have a null secret in state, so 1Password `pocket-id-clients` is their only copy; a client created later by `apply`/`rotate` also has its secret in the encrypted state. Losing the 1Password copy means minting a new secret (`just pocket-id rotate <app>`, or the admin API `POST /api/oidc/clients/{id}/secrets`).
- [observation] [secret] `HomeOps/pocket-id` holds the IdP's own `ENCRYPTION_KEY` and the `POCKET_ID_PROVISIONING_API_KEY` used by Terraform.
- [observation] [secret] Consumers pull their secret through an `ExternalSecret` backed by the `onepassword-connect` ClusterSecretStore. The `gateway-oidc` component ships the template for gated apps; native apps carry their own.

## 6. Group taxonomy

Derived from `provision/pocket-id/clients.yaml` (2026-12-04). Every client is group-restricted; a group grants exactly the clients listed.

| Group | Grants |
|---|---|
| `media_users` | bazarr, sonarr, radarr, prowlarr, qbittorrent, subsyncarr, maintainerr, seerr (gateway-gated) and crosswatch (native) |
| `infra_admins` | hubble-ui, echo-server, homepage, backrest, paperless-gpt, kopia, victoria-logs (gateway-gated); grafana (Admin role), crowdsec-web-ui, actual, wallos, open-webui (native) |
| `home-gallery_users` | home-gallery |
| `calibre-web-automated_users` / `_admins` | calibre-web-automated |
| `pingvin-share-x_admins` | pingvin-share-x |
| `paperless_admins` / `_users` / `_coparents` | paperless |
| `mealie_admins` / `_users` | mealie |
| `sure_admins` / `_users` | sure |

## 7. Client inventory

Derived from `provision/pocket-id/clients.yaml` (2026-12-04): 16 gateway-gated + 11 native clients. Public = the host is on `envoy-external`; everything else is LAN-only (`envoy-internal`).

**Gateway-gated** (`components/gateway-oidc`, callback `/oauth2/callback`): bazarr (subs), sonarr (shows), radarr (movies), prowlarr (indexers), qbittorrent (bt), subsyncarr (subsync), maintainerr, seerr (reqs), hubble-ui (hubble), echo-server (echo, public), homepage (dash, public), backrest (backup), home-gallery (fenykepek, public), paperless-gpt, kopia (pvbackup), victoria-logs (logs).

**Native OIDC** — public ones carry `framework` + `local_auth_deny` (guard rule R8, see Update 2026-12-04):

| Client | Host | Public | Framework | Notes |
|---|---|---|---|---|
| paperless | docs | yes | django | `is_public: true` (Swift Paperless, `x-paperless://` callback; accepted risk 2026-12-04); regular login disabled, password/token/headless/schema paths denied |
| mealie | recipes | yes | fastapi | password login hidden in the UI only — `/api/auth/token`, register, forgot/reset, reverse-proxy and API docs denied at the route |
| sure | fin | yes | rails | local login/passkey off by env; signup, password reset, `POST /sessions`, `/api`, `/mcp` (LAN-only), OAuth surface denied by RegularExpression (format suffix) |
| pingvin-share-x | share | yes | express | `oauth.disablePassword`; signIn/signUp/resetPassword denied case-insensitively; `pkce_enabled: false` |
| calibre-web-automated | books | yes | flask | standard login disabled in its DB; POST /login, register, OPDS, Kobo, KOSync, remote login denied; `pkce_enabled: false` (flask-dance sends no challenge) |
| grafana | mon | yes | go | `role_attribute_path` maps `infra_admins` → Admin, strict; login form hidden; Basic auth, `POST /login`, signup, invite-complete, password reset and `/metrics` denied at the route; public dashboards and snapshots off (2026-12-06) |
| crowdsec-web-ui | crowdsec | no | — | `pkce_enabled: false`; password login pinned off by `CONFIG_AUTH_PASSWORD_LOGIN_ENABLED: "false"` (2026-12-06) |
| actual | pfm | no | — | |
| wallos | subscriptions | no | — | `pkce_enabled: false`, empty callback path |
| open-webui | chat | no | — | |
| crosswatch | crosswatch | no | — | OIDC configured in its UI; the local login stays as recovery (LAN-only) |

## 8. Operational notes

- [observation] [onboarding] Adding a gated app is two edits plus an apply: a `clients.yaml` entry (`gate: envoy`, subdomain, groups) with `just pocket-id apply`, and the `gateway-oidc` component plus `APP`/`APP_SUBDOMAIN` in the app's `ks.yaml`. `just pocket-id lint` fails if either half is missing or the subdomains disagree.
- [observation] [debt] Calibre-Web Automated's OIDC settings are entered in its admin UI, so its client secret lives in the app database rather than arriving through External Secrets. VolSync backs it up, but it is not reproducible from git — the one workload outside the uniform secret-delivery model.
- [observation] [resolved] **SecurityPolicy discovery-fetch fragility — closed 2026-10-31 by pinning endpoints.** Envoy Gateway only fetches the discovery document when `authorizationEndpoint` or `tokenEndpoint` is missing, and never retries a failed fetch. `components/gateway-oidc/securitypolicy.yaml` now pins `authorizationEndpoint`, `tokenEndpoint` and `endSessionEndpoint` (commit 278d6c06a), so policy translation no longer depends on the IdP being reachable. A boot-time IdP outage now only fails individual logins until Pocket ID is up; it can no longer leave the policies `Invalid`. Trade-off: if a Pocket ID upgrade moves these paths, gated logins break with no `EnvoyGatewayPolicyNotAccepted` signal. Re-check the paths against `/.well-known/openid-configuration` on a Pocket ID major upgrade.
- [observation] [limitation] There is no auth-audit tooling for the IdP. Pocket ID runs with `LOG_JSON=true`, so a VictoriaLogs-backed audit trail is buildable, but none exists today.
- [observation] [ratelimit] The `envoy` BackendTrafficPolicy carries Local per-client rate limits tiered by exact `:authority`: 600/min default, books 1200/min, fenykepek 3000/min, each with IPv4 and IPv6 `Distinct` selectors, plus a 30000/min per-route bucket (kubernetes/apps/networking/envoy-gateway/config/gateway-policies.yaml). Volumetric backstop only; behavioural abuse is CrowdSec's job. Cloudflare provides no identity layer in front any more.

## Relations

- decided_in [[AD-023-cnp-threat-model-audit]]
- relates_to [[networking]]
- relates_to [[external-secrets]]
- relates_to [[observability]]

## Update 2026-08-03 — staleness re-verification

Full re-verification against the live repo as part of the `area-reference-staleness-audit`
roadmap item. Previous `verified_at` was 2026-07-26 (one week old). Verdict: MINOR-DRIFT —
34 claims re-verified true, the summary and the whole trust chain held, every `verified_against`
path still existed. What drifted was the client inventory and one number.

- [correction] **The rate limit was wrong in a way that inverted its meaning.** The note said
  600 req/min, "effectively global because one Envoy pod serves each gateway". It is now
  **3000 req/min PER CLIENT** — `sourceCIDR` selectors with `type: Distinct` on both `0.0.0.0/0`
  and `::/0`. The manifest comment records why: a single gallery visitor exhausted the old shared
  600/min and 429-ed everyone else on that route. Both address families are listed so IPv6 clients
  are not silently unlimited. "Effectively global" is exactly what it is no longer.
- [correction] `media_users` grants NINE gateway-gated clients, not eight — `suggestarr` was added,
  and it lives in the `media` namespace, so "the eight gateway-gated downloads apps" was doubly
  wrong. Note that suggestarr is a **declared-but-undeployed** client: Terraform creates it while
  the app is commented out of `kubernetes/apps/media/kustomization.yaml`.
- [correction] A 4th native OIDC client exists: `crowdsec-web-ui` (`infra_admins`, PKCE OFF,
  callback `/api/auth/oidc/callback`). It also joins `infra_admins`, which the group taxonomy did
  not list.
- [correction] The custom-egress/allow-gateways carrier list was incomplete: `calibre-web-automated`
  carries both too. More interesting — **`crowdsec-web-ui` carries NEITHER label**, so whether its
  token-exchange hairpin survives its own CNP posture is an open question that only cluster
  observation can settle. Recorded rather than guessed.
- [observation] A `idm.${PUBLIC_DOMAIN}` coredns override forwards that name straight to the
  envoy-internal ClusterIP instead of the K8S_GATEWAY_IP VIP — a refinement of the split-horizon
  claim that does not contradict it.
- [observation] The passkey-only, token-encryption and SecurityPolicy-fragility claims remain
  UNVERIFIABLE from the repo (IdP runtime / envoy-gateway controller behavior). Left as-is rather
  than promoted to verified.

## Update 2026-08-15 — homepage joins as the 5th native OIDC client

Homepage 2.0 shipped a built-in auth gate, so the dashboard moved from having no identity gate at the origin to being a native OIDC client. Recorded from a live measurement of the deployed change, not from the plan.

- [observation] [client] **homepage** — 5th native OIDC client (`gate: native`, subdomain `dash`, callback `/api/auth/callback/homepage-oidc`, group `infra_admins`), declared in provision/pocket-id/clients.yaml with its app at kubernetes/apps/selfhosted/homepage/. Total client count is now 16 (11 gateway-gated + 5 native).
- [observation] [security] **PKCE is ON for homepage** — no `pkce_enabled` override. Verified twice: upstream source (`src/pages/api/auth/[...nextauth].js` sets `checks: ["pkce", "state", "nonce"]`) and the live authorize redirect, which carries `code_challenge` plus `code_challenge_method=S256`. It is the second native client to keep PKCE on, after grafana; pingvin-share-x, calibre-web-automated and crowdsec-web-ui remain off.
- [observation] [security] **Homepage applies no claim-based authorization of its own.** Upstream documents it explicitly: it grants access to any identity the configured provider authorizes. Unlike grafana (`role_attribute_path`) or crowdsec-web-ui (`CONFIG_AUTH_OIDC_ADMIN_GROUPS_0` plus `UNMATCHED_ROLE: deny`), the Pocket ID client's `allowed_user_groups` is the ONLY access control. Weakening that group restriction is a full dashboard exposure with no second line of defense inside the app.
- [observation] [secret] homepage needs TWO secrets, not one: `HOMEPAGE_OIDC_CLIENT_SECRET` from the usual `HomeOps/pocket-id-clients` field `homepage_client_secret`, plus `HOMEPAGE_AUTH_SECRET` (min. 32 chars, NextAuth cookie signing) which is app-owned and lives in `HomeOps/homepage` as `auth_secret`. A native OIDC client is not automatically a single-secret consumer.
- [observation] [egress] The token-exchange hairpin was **measured working** for a client carrying `egress.home.arpa/allow-world: "true"` (baseline egress plus world): the pod resolved the discovery document and produced a complete authorize redirect to the public issuer. This confirms the AD-023 claim that baseline-egress clients need no extra label, for the allow-world case. It says nothing about crowdsec-web-ui's no-label posture — that question stays open.
- [observation] [taxonomy] `infra_admins` now grants: hubble-ui, echo-server, crowdsec-web-ui, homepage, and Grafana's Admin role.
- [observation] [gotcha] **`sync-secrets` closes stdin for every `op item` call** (fixed 2026-11-16, [[pocket-id-sync-secrets-stdin]]). `op item edit`/`create` read a non-TTY stdin as a JSON item template, so before the fix `echo yes | just pocket-id apply` applied Terraform but failed the 1Password sync with `invalid JSON provided`. The recipe now also fails unless every client in Terraform state has its `<app>_client_secret` field, and `apply`/`rotate` print the recovery command (`just pocket-id sync-secrets`) on a failed sync. The secret survives in Terraform state, so a failed sync never needs a rotation. The item is created only on a confirmed absence: the old `get || create` minted a duplicate item on a transient `op` error. `sync-secrets` never prunes fields of removed clients.
- [correction] The provisioning-model section says provider `trozz/pocketid` 2.1.0; `provision/pocket-id/main.tf:15` pins **2.3.0**. Noticed incidentally while applying the homepage client (a stale local plugin cache surfaced the version), not as part of a full re-verification.

Note: `verified_at` is deliberately NOT bumped. Only the claims touched above were re-verified; the rest of this note still dates from the 2026-08-03 audit.


## Update 2026-08-15 — pocket-id transactional email

Pocket ID now sends outbound transactional email through the shared SMTP2GO relay, closing the
"silent IdP" gap. Recorded from the committed config plus a human-verified live delivery test,
not from an independent AI cluster observation.

- [observation] [feature] **Transactional email is ON.** The IdP emits login-from-new-device
  notifications, admin-initiated one-time login codes, API-key-expiry warnings, and
  signup/email-change verification mail via mail-eu.smtp2go.com:465 (implicit TLS,
  SMTP_TLS=tls). Credentials come from the shared HomeOps/smtp2go 1Password item through the
  pocket-id ExternalSecret (dataFrom extract with the smtp2go_ prefix rewrite, same shape as
  pingvin-share-x); no SMTP credential is committed to git.
- [observation] [decision] **UI_CONFIG_DISABLED=true** — the Pocket ID docs are explicit that
  SMTP_* and EMAIL_* env vars are effective ONLY with this flag (the admin UI is the default
  source), so the GitOps/env path necessarily takes the global override. Every override-able
  var is pinned in the helmrelease env for determinism (no silent reset on rollout): APP_NAME=IdM,
  SESSION_DURATION=60, HOME_PAGE_URL=/settings/account, REQUIRE_USER_EMAIL=true,
  EMAILS_VERIFIED=false, ALLOW_OWN_ACCOUNT_EDIT=true, ALLOW_USER_SIGNUPS=disabled (agrees with
  the pocket-id-external HTTPRoute /signup + /api/signup 403), DISABLE_ANIMATIONS=false,
  ACCENT_COLOR=default, LDAP_ENABLED=false (LDAP unused), the four EMAIL_* flags ON,
  EMAIL_ONE_TIME_ACCESS_AS_UNAUTHENTICATED_ENABLED=false (passkey-only posture preserved),
  WebAuthn defaults (required / synced / any), and CIMD_URL_ALLOWLIST=[] (metadata-document
  clients disabled). 21 dead-config vars excluded (SIGNUP_DEFAULT_* with signup off, 18 LDAP_*
  maps with LDAP off, SMTP_PASSWORD_FILE).
- [observation] [security] **Passkey-only posture unchanged.** The email-code login bypass
  (EMAIL_ONE_TIME_ACCESS_AS_UNAUTHENTICATED_ENABLED) is explicitly OFF; email adds notification
  + verification + admin recovery, it does NOT add a mailbox-access auth path.
- [observation] [debt-closed] The CNP SMTP2GO egress rule (012239c16), committed ahead with no
  in-pod consumer, now has one — this roadmap closes that dangling allow.
- [observation] [verify] Delivery was human-verified live (test mail arrived, DMARC-aligned on
  .msg; just pocket-id audit unchanged; no SMTP errors in VictoriaLogs). The AI did not
  independently re-run the cluster checks.
- [observation] [verify-status] verified_at is deliberately NOT bumped — only the email-related
  claims above are freshly verified; the rest of this note still dates from the 2026-08-03 audit
  (per the area-reference-staleness-audit convention, same as the homepage update above).
- relates_to [[pocket-id-email-sending]] (progress)


## Update 2026-10-31 — gateway-oidc endpoints pinned after a boot-time outage

- [observation] [incident] The node was powered off for about 8 days and came back at 2026-10-31T10:50Z. During controller startup the envoy-gateway controller (v1.9.1) got `503` on `https://idm.${PUBLIC_DOMAIN}/.well-known/openid-configuration`, and all 14 `*-oidc` SecurityPolicies stayed `Accepted=False/Invalid` while the IdP was already healthy. `EnvoyGatewayPolicyNotAccepted` fired for each of them. Measured live: the status message on the policies and a 200 from the issuer afterwards.
- [observation] [decision] A Flux `dependsOn` envoy-gateway -> pocket-id was rejected. It only orders the apply, not pod startup after a reboot, and it would be circular, because the issuer URL is served through Envoy itself (the pocket-id HTTPRoutes attach to envoy-external and envoy-internal).
- [observation] [fix] The endpoints are pinned in the component (commit 278d6c06a, pushed with 91104b717). Live verification: all 16 SecurityPolicies `Accepted=True`, `envoy_securitypolicy_info` was `accepted="True"` for all 16, the alerts resolved, and `https://shows.${PUBLIC_DOMAIN}/` returns 302 to `/authorize`.
- [observation] [verify-status] `verified_at` is deliberately NOT bumped. Only the gateway-oidc claims touched above were re-verified.

## Update — 2026-11-16: home-gallery gate, public clients, password-path blocks

- [observation] [client] **home-gallery** — new gateway-oidc client (`gate: envoy`, subdomain `fenykepek`, group `home-gallery_users`). The route keeps only `fenykepek`: the gateway-oidc `redirectURL` is single-host, so a second hostname on one gated route would loop the login. `photos` was dropped. Client count is now 26.
- [observation] [terraform] The registry gained optional `is_public` (default false) and `extra_callback_urls` (default []); `clients.tf` concatenates the callbacks and a new precondition rejects a public client with PKCE off.
- [observation] [client] **paperless** is now a **public** client with the extra callback `x-paperless://oidc-callback`. Swift Paperless (Paperless-ngx >= 3.0) reuses the server's client_id, redeems the code at Pocket ID with PKCE and no secret, then trades the id_token at `/api/auth/headless/app/v1/auth/provider/token` for a Paperless API token.
- [observation] [security] Pocket ID v2.19.2 (fosite) defines no per-client token-endpoint auth method, so a public client is accepted without verifying any secret the caller still sends. The paperless server's web flow therefore keeps working while it sends the old secret. Inferred from source; confirm with a live web login.
- [observation] [security] **paperless route blocks** (both gateways, `HTTPRouteFilter/paperless-deny-403`): any `Authorization: Basic` header, `/api/token`, `/accounts/password`, `/accounts/signup`, and the headless `{browser,app}/v1/auth/{login,signup,password,code}` endpoints. Reason: `PAPERLESS_DISABLE_REGULAR_LOGIN` only hides the form, while the REST API evaluated Basic credentials, `/api/token/` issued tokens for passwords, and password reset and signup were reachable (measured 2026-11-16 with dummy credentials).
- [observation] [security] **calibre-web-automated route blocks** (`HTTPRouteFilter/calibre-web-automated-deny-403`): `/opds` (HTTP Basic against local passwords) and `/kobo`, `/kobo_auth` (URL-token auth). Neither is used. The form login was already off ("Standard login is disabled.").
- [observation] [operations] The provisioning API key had expired (admin API 401 "You are not signed in"; `EMAIL_API_KEY_EXPIRATION_ENABLED` is on). It was renewed 2026-11-16. Inside `just pocket-id apply`, `sync-secrets` failed twice right after a successful apply but succeeded when run on its own (likely the 1Password CLI session in the chained call). Always confirm the `Synced N client secrets` line after an apply.

## Update — 2026-11-17: route auth coverage guard + LAN password audit

- [observation] [security] **Coverage is now enforced, not convention.** Every hostname published under `kubernetes/` must be a `clients` subdomain or an `exempt` key in `provision/pocket-id/clients.yaml`. Layer 1 `provision/pocket-id/lint.sh` (offline: pre-commit hook `pocket-id-route-guard`, `just pocket-id lint`, CI) checks ownership, gateway-oidc wiring (incl. exactly one route and one hostname per gate-envoy host), no double gate on native clients, exemption gateway scope and stale entries. Layer 2 `lint-rendered.sh` (CI, `.github/workflows/route-auth-guard.yaml`) checks a `flate build all` render: per-subdomain route-count parity with layer 1 and a StrategicMerge OIDC SecurityPolicy targeting each gate-envoy route on the right redirect host. Rules R1–R7: `provision/pocket-id/CLAUDE.md`. Fixture tests: `provision/pocket-id/tests/run.sh`.
- [observation] [registry] `exempt` entries (reason, control, gateways mandatory): idm (the IdP), flux-webhook (GitHub CIDR SecurityPolicy + Receiver HMAC), `*` (http redirect, redirect_only), **jellyfin** (TV/mobile clients cannot do a browser OIDC redirect; own login, envoy-internal only).
- [observation] [client] **crosswatch** — native OIDC client (`gate: native`, subdomain crosswatch, callback `/api/app-auth/oidc/callback`, `media_users`; PKCE S256 always on upstream). OIDC settings live in the CrossWatch UI (secret in the app DB, like calibre); the local login cannot be disabled and stays as the recovery path, LAN-only. Declared in the registry 2026-11-17; **not yet applied** — the provisioning API key answered 401 "You are not signed in" on `just pocket-id plan`.
- [observation] [exposure] `llm.${PUBLIC_DOMAIN}` (llama-cpp) no longer has a route; all consumers use the in-cluster Service.
- [observation] [security] **actual**: `ACTUAL_ALLOWED_LOGIN_METHODS=openid`. Before it, a body `loginMethod=password` was honoured because a password auth row is left from bootstrap (live: `invalid-password`); now the server falls back to OpenID.
- [observation] [security] **grafana**: `HTTPRouteFilter/grafana-deny-403` answers 403 for any `Authorization: Basic` and for `POST /login`; the provisioning admin is in-cluster only (the operator uses the Service). OIDC login unaffected.
- [observation] [audit] LAN password audit: wallos, open-webui, crowdsec-web-ui and sure have no password path (details and evidence in [[route-auth-coverage-guard]]).
- [observation] [verify-status] verified_at deliberately NOT bumped; only the claims above were verified 2026-11-17.

- [observation] [client] crosswatch client applied 2026-11-17 after the provisioning key renewal (27 clients, all group-restricted); its UI-side OIDC configuration is the owner's step.

- [gotcha] crosswatch OIDC: set the app's "Trusted reverse proxies" to the pod CIDR `10.244.0.0/24`, otherwise it ignores X-Forwarded-Proto and sends an http:// redirect_uri that Pocket ID rejects ("redirect_uri ... is not registered for this client").

## Update — 2026-11-23: homepage moved from native OIDC to gateway-oidc

- [observation] [client] **homepage** is now a gateway-oidc client (`gate: envoy`, subdomain `dash`, `infra_admins`), no longer native. The client was updated in place (callback `/oauth2/callback`), so the client secret did not change; `components/gateway-oidc` reads the same `homepage_client_secret` field.
- [observation] [security] App auth is off (`HOMEPAGE_AUTH_ENABLED=false`); `HOMEPAGE_AUTH_SECRET` and the `HOMEPAGE_OIDC_*` env are gone. Envoy answers every unauthenticated path, including `/api/healthcheck`, `/api/auth/*`, `/api/mcp` and `/api/config/custom.css`, with 302 to `idm/authorize` (PKCE S256), measured live 2026-11-23. A CVE-2025-29927 `x-middleware-subrequest` probe got 403.
- [observation] [security] With app auth off, the pod trusts whatever reaches it. Measured in the Cilium agent: the homepage endpoint admits ingress only from the envoy-external and envoy-internal identities and `reserved:host` (kubelet probes). Keep the `ingress.home.arpa/allow-gateway-*` labels as the ONLY ingress labels on this pod.
- [observation] [taxonomy] `infra_admins` still grants homepage; the Pocket ID group restriction remains the only access control (Homepage has none of its own).
- [observation] [verify-status] verified_at deliberately NOT bumped; only the homepage claims were verified 2026-11-23.
- relates_to [[homepage-gateway-oidc]]

## Update — 2026-11-23: identity-plane event alerting

Pocket ID v2.19.3 audits no admin action, exposes no security metric and sends no admin notification, so the JSON request log in VictoriaLogs is the only signal. `vmalert-logs` (observability) evaluates these rules (`kubernetes/apps/observability/vmalert-logs/app/rules/pocket-id.yaml`):

| Alert | Severity | Trigger |
|---|---|---|
| `PocketIDAdminChange` | warning | any successful write from a private IP that is not a sign-in/session flow and not owned by the rules below (fail-closed: a new admin route alerts by default) |
| `PocketIDAdminChangeExternal` | critical | same, from a non-private or missing client IP |
| `PocketIDPasskeyChanged` | critical | `POST /api/webauthn/register/finish`, `DELETE /api/webauthn/credentials/:id`, `DELETE /api/users/:id/webauthn-credentials/:credentialId` |
| `PocketIDLoginCodeUsed` | critical | one-time login code issued by an admin or redeemed |
| `PocketIDDeviceLoginApproved` | warning | `POST /api/device-login/verification/decision` succeeded — a "sign in with another device" request was decided (approve and deny are indistinguishable in the request log) |
| `PocketIDFailedRequests` | warning | ≥5 4xx write answers per IP in 10m |
| `PocketIDRateLimited` | warning | any 429 |
| `PocketIDLogsSilent` | critical | no Pocket ID log line in 15m (blackbox `idm_probe` hits it every minute) |

- [fact] Every `just pocket-id apply` produces `PocketIDAdminChange` warnings by design (D2: the alert doubles as a change log; suppressing the operator IP would hide a compromised LAN device).
- [security] The stream filter keys on Kubernetes metadata (namespace + container + pod label), not the app-emitted `app` field, so another pod cannot forge Pocket ID lines.
- [maintenance] On a Pocket ID upgrade, re-check the write-route list against the release (`.POST/.PUT/.DELETE/.PATCH` registrations); a new sign-in-flow route will surface as a `PocketIDAdminChange` false positive and belongs in the rule's exclusion list.
- [config] `EMAIL_LOGIN_NOTIFICATION_MODE: browserRecognition` replaces the legacy `EMAIL_LOGIN_NOTIFICATION_ENABLED` (removed in v3, where it would silently fall back to disabled).
- [follow-up] When Pocket ID ships the extended audit events (actor identity, admin events), re-evaluate an audit-API poller. Detail: [[security-event-alerting]].

## Update — 2026-11-25: device-login false positive + PocketIDDeviceLoginApproved

- [fact] Pocket ID v2.19.3 "sign in with another device" uses four write routes: `POST /api/device-login/requests` and `/requests/:id/exchange` (new device), `/verification` and `/verification/decision` (approving, already signed-in device, after `/api/webauthn/reauthenticate`).
- [incident] 2026-11-25 the operator's own device login fired `PocketIDAdminChangeExternal` (critical, decision from a mobile-network IP) and `PocketIDAdminChange` (exchange from the LAN) — the fail-closed rule worked as designed; the routes were simply missing from the sign-in exclusion list.
- [fix] The four device-login routes are in both admin rules' exclusion lists; the decision route is owned by the new `PocketIDDeviceLoginApproved` (warning, `stats by (ip)`), because an approval grants another device a session without its own passkey (device-code phishing).
- [verified] Queries run against VictoriaLogs over the incident window: old admin exprs returned the 4 device-login routes, new ones are empty, `PocketIDDeviceLoginApproved` returns the approving IP.
- [observation] [verify-status] verified_at deliberately NOT bumped; only the alerting claims were verified 2026-11-25.

## Update — 2026-12-04: Cloudflare Access retired, R8 framework-aware, 12h sessions

- [decision] Cloudflare Access is gone ([[cloudflare-access-decommission]]). Public hosts: gateway-oidc (dash, echo, fenykepek), native OIDC with route denies (docs, recipes, fin, share, books), exempt idm and flux-webhook. §1, §6, §7 and §8 were re-derived from the repo on this date; `verified_at` is not bumped because the other sections were not re-read.
- [decision] Guard rule R8: a public `gate: native` client declares `framework` (rails, express, django, fastapi, flask) and `local_auth_deny` (`{path, method}` for method-only denies). The lint probes every spelling the framework routes to each path — trailing slash, `.json` for rails, case variants for express — against the route deny matches with Envoy Gateway semantics (Exact = equality, PathPrefix segment-wise, RegularExpression full match). See provision/pocket-id/CLAUDE.md.
- [evidence] Why: a live probe (2026-12-04) reached Sure through `POST /registration.json`, `/sessions.json`, `/sessions/`, `/register.json` and `/mcp.json` past the plain PathPrefix/Exact denies (Rails `(.:format)`), and Pingvin through `/api/auth/SIGNIN` (Express is case-insensitive). Envoy Gateway 1.10 ranks RegularExpression above every PathPrefix (internal/gatewayapi/sort.go), so regex denies are the fix.
- [fact] Sure signups are closed in the database: an empty authenticated `POST /registration.json` was redirected with "Signups are currently closed." (2026-12-04), so the bypass was not exploitable. `ONBOARDING_STATE=closed` is only the default; the DB value wins.
- [correction] The 2026-11-17 entry saying sure has no password path was wrong: `/registration` creates a local account and opens a session independently of `AUTH_LOCAL_LOGIN_ENABLED`.
- [correction] The 2026-11-16 calibre deny list (`/opds`, `/kobo`, `/kobo_auth`) is extended: `POST /login`, `/register`, `/kosync`, `/remote/login`, `/verify`, `/ajax/verify_token`.
- [fact] Unauthenticated API docs are denied at the route: paperless `/api/schema` (OpenAPI + Swagger, measured 200 before), mealie `/docs`, `/openapi.json`, `/redoc`. The paperless Basic-auth deny held against lowercase and TAB variants; VT/FF and duplicate `Authorization` headers are rejected with 400 before the app.
- [risk] Accepted: paperless is a public client with the `x-paperless://` custom-scheme callback, so a malicious app claiming that scheme on a device with a live Pocket ID session could complete its own PKCE flow.
- [gap] paperless `ALLAUTH_TRUSTED_PROXY_COUNT=1` collapses the external allauth rate-limit/audit key onto the tunnel peer (2 XFF entries externally, 1 on the LAN); a fix needs a live XFF measurement from both paths.

## Update — 2026-12-06: grafana public, R8 framework go, crowdsec-web-ui password login pinned

- [decision] grafana is published on envoy-external next to envoy-internal (owner request; overrides the earlier "LAN-only permanently" route comment). The gate stays native: Grafana generic_oauth against Pocket ID, `infra_admins` → Admin, everyone else role None (`role_attribute_strict`). Details: [[cloudflare-tunnel-to-towonel]] (Update 2026-12-06).
- [security] The provisioning admin is a local password account used by grafana-operator through the Service. `HTTPRouteFilter/grafana-deny-403` therefore answers 403 for any `Authorization: Basic` header (any case), `POST /login/?`, `/api/user/(signup|invite/complete|password/(send-reset-email|reset))(/.*)?` and `/metrics` (unauthenticated). grafana.ini: `public_dashboards.enabled` and `snapshots.enabled` false (both serve data without a login), `security.cookie_secure` true.
- [decision] Guard rule R8 accepts `framework: go` (commit 54c7e1a0a): probes are the path and its trailing slash. Evidence: Grafana pkg/web/tree.go trims the trailing slash and matches case-sensitively. grafana's `local_auth_deny` in clients.yaml: `{path: /login, method: POST}`, /api/user/signup, /api/user/invite/complete, /api/user/password/send-reset-email, /api/user/password/reset.
- [decision] crowdsec-web-ui stays LAN-only. It can delete decisions and allowlists, and it has a broad local-auth surface (setup, password + TOTP, passkeys, user management; Hono, which R8 does not model).
- [security] crowdsec-web-ui password login is pinned off in config: `CONFIG_AUTH_PASSWORD_LOGIN_ENABLED: "false"` (363a9335c). Before that only the UI toggle in the app database disabled it. The app keeps password login only as a lockout fallback when OIDC is off and no admin passkey exists (server/app-auth.ts isPasswordLoginConfigFallbackActive).
- [verified] 2026-12-06, live. grafana from outside: /login 200; /login/generic_oauth 302 to idm with PKCE S256; deny paths and Basic auth 403; `/LOGIN` reaches Grafana as handler=notfound and redirects to /login, so there is no auth path. crowdsec-web-ui on the LAN: /api/auth/status passwordLoginDisabled true; POST /api/auth/login 403 "Password login is disabled"; OIDC login 302.
- [observation] [verify-status] verified_at deliberately NOT bumped; only the claims above were verified 2026-12-06.

## Update — 2026-12-06: grafana client subdomain grafana → mon

- [decision] The grafana client's `subdomain` is `mon` (commit b306302b7). The map key `grafana` (client_id, 1Password field, ExternalSecret property) is unchanged, so no secret was rotated.
- [fact] `just pocket-id apply` updated the client in place: callback_urls and logout_callback_urls moved from grafana.* to mon.*; 26 client secrets re-synced to HomeOps/pocket-id-clients.
- [observation] The Pocket ID Terraform API key had expired (401 "You are not signed in" on every read) and was regenerated by the owner before the apply.
- [observation] `terraform apply` asks for approval on stdin; a `!`-prefixed Claude Code command has no stdin and fails with "error asking for approval: EOF".

## Update — 2026-12-13: R8 framework aspnet, media exemption

- [decision] Guard rule R8 accepts `framework: aspnet` (789a96896): ASP.NET Core routes case-insensitively, so the probes are the path, upper case, lower case and swapped case, each with and without a trailing slash; templated paths are listed with a fixed sample id. 58/58 fixture tests.
- [change] The jellyfin exemption key is `media` (host rename, d444ec59b). Planned: replace it with a confidential `gate: native` client `jellyfin` (group `jellyfin_users`), blocked on HCP Terraform ([[jellyfin-family-access]]).

## Update — 2026-12-16: OpenTofu cut-over and client secret rotation

- [change] After the HCP Terraform incident ([[hcp-terraform-incident-response]]), every confidential client got a new secret through the admin API on 2026-12-16. All old secrets were deleted, including the unused secret of the public client paperless. Each confidential client now holds exactly one secret.
- [change] The stack moved off HCP Terraform to OpenTofu with encrypted S3 state ([[tofu-encrypted-state-migration]]). 27 clients and 13 groups were imported. The first apply sent one no-op update per client (`client_id` set to the existing key). After the apply, `plan` shows "No changes", `audit` reports all 27 clients group-restricted, and every client secret still authenticates at the token endpoint.
- [observation] [supply-chain] registry.opentofu.org has no GPG key for `trozz/pocketid`, so `tofu init` installs it with "Signature validation was skipped". `provision/verify-lock-checksums.sh` (CI) checks the lock hashes against the release's SHA256SUMS. The signature check uses the author key from registry.terraform.io.
- [observation] [verify-status] verified_at deliberately NOT bumped; only §4, §5 and the claims above were verified 2026-12-16.

## Update — 2026-12-17: jellyfin native client live

- [change] The `media` exemption is gone: confidential `gate: native` client `jellyfin` (6fd7d91be) for the be-nj/jellyfin-sso plugin v1.12.26. Subdomain `media`, callback `/sso/oidc/callback/pocket-id` (the plugin's provider id is set to `pocket-id` instead of its default random GUID; it accepts `[A-Za-z0-9._~-]{1,64}`), PKCE on, `framework: aspnet` with the D6 `local_auth_deny` set. Groups `jellyfin_admins` (mapped to Jellyfin administrator) and `jellyfin_users` (six libraries by id, no download/deletion/subtitle/Live TV); both mappings are limited to provider `pocket-id`, and *Refuse logins that match no mapping* is on. Apply: 3 added; `audit` 28/28 group-restricted ([[jellyfin-family-access]]).
- [change] Secret delivery: `pocket-id-clients/jellyfin_client_secret` → ExternalSecret `jellyfin` → env `JELLYFIN_SSO_SECRET` (d09daba66); the plugin reads `env:JELLYFIN_SSO_SECRET` (ClientType Confidential, set through `/sso/admin/config`), so the secret never lands in its config file.
- [fact] One auth provider per Jellyfin user: be-nj switches a linked account to `SsoAuthenticationProvider` at every login, ending its Jellyfin password; an account in `SyncExcludedUserIds` keeps `DefaultAuthenticationProvider` and then cannot finish browser SSO (401 on `POST /Users/AuthenticateByName`, which checks the one-time secret as a password). The admin `zhorvath83` is linked by hand and SSO-only; there is no break-glass password account (owner decision 2026-12-16).
- [fact] Pocket ID's `sub` is the user id (the plugin's NameTaken log printed the same value). Group membership of `jellyfin_*` is managed in the Pocket ID UI, not Terraform; a user outside both groups is refused by Pocket ID itself (`access_denied`) before the plugin.
- [fact] Remote sign-in is Quick Connect only: browser SSO ends in `POST /Users/AuthenticateByName`, which the public route denies. Family approval page: `https://media.${PUBLIC_DOMAIN}/sso/oidc/start/qc` (plugin *Type the Quick Connect code in* on, so a link cannot carry somebody else's code).
- [observation] [verify-status] verified_at deliberately NOT bumped; only §7 (jellyfin) and the claims above were verified 2026-12-16/17.
