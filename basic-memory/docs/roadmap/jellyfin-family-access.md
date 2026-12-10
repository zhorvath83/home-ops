---
title: jellyfin-family-access
type: roadmap
permalink: docs/roadmap/jellyfin-family-access
topic: Expose Jellyfin to 2-3 family members over the public envoy-external path with
  Pocket ID SSO (Jellyfin SSO plugin) and Quick Connect, password login disabled for
  family accounts
status: planned
priority: medium
scope: 'Attach a separate, external-only jellyfin HTTPRoute to envoy-external (towonel
  path), install a maintained Jellyfin 12 SSO plugin fork against Pocket ID with server-side
  SSO-only enforcement, native clients via Quick Connect, case-insensitive external
  path denies (password login denied at the edge), stricter login rate limits, Jellyfin-side
  hardening (KnownProxies, least-privilege family accounts) and CrowdSec detection.
  Optional later phase: an Envoy extAuth Jellyfin-token gate.'
rationale: Family members (Hungary, iPad + Samsung Tizen TV, also on mobile data)
  need remote access. A VPN is out (no Tizen client, owner declined); a source-IP
  allowlist is out (mobile CGNAT); a gateway OIDC redirect is out (native clients
  cannot follow it); plain Jellyfin password auth on the internet is unacceptable
  to the owner. SSO plugin + Quick Connect keeps every native client working while
  the only interactive credential is the Pocket ID passkey.
options:
- envoy-external after the towonel cutover, SSO plugin + Quick Connect, SSO-only —
  CHOSEN (2026-12-02)
- Dedicated envoy-direct gateway + router port-forward now (rejected 2026-12-02 —
  extra gateway; the towonel path gives TLS passthrough without exposing the home
  IP)
- Cloudflare Tunnel (rejected — Cloudflare self-serve terms forbid serving video via
  the CDN without paid services; Cloudflare Access breaks native clients)
- WireGuard site-to-site / travel router at the relatives (declined by owner — no
  VPN)
- Pocket ID login that allowlists the household IP (rejected — mobile data / CGNAT)
- Plex with plex.tv auth (weaker fit — Plex itself public, needs the iGPU back, remote
  play licensing)
related_areas:
- networking
- iam
- k8s-workloads
- observability
---

# Jellyfin family access — public envoy-external + Pocket ID SSO + Quick Connect

## Metadata (observation-form, schema validation)

- [topic] Expose Jellyfin to 2-3 family members via envoy-external with Pocket ID SSO and Quick Connect
- [status] planned — Phase 0 done (towonel cutover live since 2026-12-06, [[cloudflare-tunnel-to-towonel]] closed 2026-12-10); D1 + D3 decided 2026-12-11; next: Phase 1, starting with the lint prerequisite
- [priority] medium
- [researched_at] 2026-12-01
- [decided_at] 2026-12-02
- [reviewed_at] 2026-12-10 — plan checked against the repo; D4 decided, D6 + D7 added, Phases 1-4 corrected
- [effort] M
- [depends_on] [[cloudflare-tunnel-to-towonel]]
- [relates_to] [[jellyfin]]
- [relates_to] [[networking]]
- [relates_to] [[iam]]
- [relates_to] [[security-event-alerting]]
- [relates_to] [[rate-limit-tiers]]

## Requirements (from the owner, 2026-12-01)

- [requirement] 2-3 users, all in Hungary (the HU-only geo gate stays as is)
- [requirement] Devices: iPad and Samsung (Tizen) smart TV; iPad also on mobile data
- [requirement] No VPN, no client-side software beyond the media apps
- [requirement] Jellyfin password auth must not be the internet-facing credential
- [requirement] Use the existing envoy-external gateway, no new Gateway (2026-12-02)
- [requirement] Execute only after the towonel cutover (2026-12-02)
- [fact] Upstream capacity 300 Mbps; 2-3 concurrent 1080p streams need roughly 10-60 Mbps

## What we gain

- Family access from home and mobile without VPN, on every device class they own.
- The only interactive credential is the Pocket ID passkey (phishing-resistant); family accounts have no usable Jellyfin password (server-side rejection, not a hidden form).
- Password login is also denied at the edge on the public route (D6), so a plugin regression in the SSO-only enforcement does not reopen it from the internet.
- Group-restricted access at Pocket ID, same model as every other app; revocation through Pocket ID + Jellyfin device revoke.
- Riding the towonel path: TLS passthrough (no third party decrypts streams), no home-IP A record, no Cloudflare video-terms risk.

## What we lose / accept

- Jellyfin's pre-auth surface becomes internet-reachable (HU source IPs): stream/image/socket/system-info endpoints cannot be blocked because clients need them. Maintainers decline to close item-ID streaming (jellyfin#5415 split into #13982-#13992).
- Dependency on a young community SSO plugin (be-nj/jellyfin-sso, D1): single author, largely AI-authored, no independent audit, GPLv3. Pin the version, verify provenance, watch releases.
- Samsung store app 1.1.0 is stale vs 12.x: with legacy auth off (12.x default) remote control and fullscreen photos break; sign-in and playback work. Accepted by the owner (2026-12-01) until the store app updates; legacy auth stays OFF.
- Infuse cannot be used (no Quick Connect, password only).
- Video traffic on the managed towonel edge (alpha, donation-funded, shared): no published bandwidth limit, fair use applies; accepted for occasional family use (D2). The community guidelines also forbid distributing infringing content.
- Quick Connect has no server-side rate limit; social engineering (relative approves an attacker's code) is the residual Quick Connect risk.
- The break-glass admin password works on the LAN only (D6); there is no remote admin login.

## Current state (2026-12-10)

- [fact] Jellyfin 12.4 (`kubernetes/apps/media/jellyfin/app/helmrelease.yaml:44`); one HTTPRoute on envoy-internal only (`:101`), hostname `jellyfin.${PUBLIC_DOMAIN}` (`:99`), `JELLYFIN_PublishedServerUrl` on the same name (`:48`); no OIDC gate.
- [fact] Pod labels (`helmrelease.yaml:18-19`): `ingress.home.arpa/allow-gateway-internal` and `egress.home.arpa/allow-world`. There is no `ingress.home.arpa/allow-gateway-external`, which `ingress-from-gateway-external` (`kubernetes/apps/kube-system/cilium/netpols/ingress-from-gateway-external.yaml`) selects on: traffic from envoy-external is dropped until the label is added.
- [fact] No `egress.home.arpa/custom-egress`, so the pod sits on the `allow-cluster-egress` baseline and already reaches the envoy pods in-cluster (the idm hairpin); `allow-gateways-egress` is only for custom-egress pods.
- [fact] The `allow-world-egress` CCNP excludes 10/8, 172.16/12, 192.168/16, 100.64/10 (`kubernetes/apps/kube-system/cilium/netpols/allow-world-egress.yaml:20`) — limits SSRF reach into the LAN.
- [fact] `provision/pocket-id/clients.yaml:305-309` holds jellyfin as an `exempt` entry (reason: TV/mobile clients cannot follow a browser OIDC redirect; control: Jellyfin's own login; gateways: envoy-internal). The existing `media_users` group grants the *arr apps and is not for family members.
- [fact] `provision/pocket-id/lint.sh` R8: a `gate: native` client on envoy-external must declare `local_auth_deny` and a `framework`, and every spelling the framework routes is probed against header-free, backend-less deny rules on that route. The framework list (`lint.sh:65`) is rails, express, django, fastapi, flask, go — no ASP.NET Core, whose routing is case-insensitive (Gateway API `PathPrefix` is case-sensitive).
- [fact] envoy-external (`kubernetes/apps/networking/envoy-gateway/config/gateway-policies.yaml`): PROXY v2 required, client IP = PROXY source, client-sent XFF/X-Real-IP stripped and replaced by the single PROXY address; SecurityPolicy `envoy-external-edge` = HU geo + CrowdSec extAuth, fail-closed.
- [fact] Gateway-wide BackendTrafficPolicy `envoy` (both gateways): per-client default tier 600/min, per-route bucket 30000/min, `requestTimeout: 30m`; ClientTrafficPolicy `requestReceivedTimeout: 30m`.
- [fact] A route-level BackendTrafficPolicy without `mergeType: StrategicMerge` replaces the gateway one (circuit breaker, compression, retry, timeouts lost). The VAP `securitypolicy-route-strategic-merge` enforces this only for SecurityPolicy, not for BTP. Precedent: `kubernetes/apps/security/pocket-id/app/backendtrafficpolicy.yaml` (StrategicMerge + a shared no-selector bucket).
- [fact] Precedent for path denies: `HTTPRouteFilter` `pocket-id-deny-403` (directResponse 403) on the separate `pocket-id-external` route in `kubernetes/apps/security/pocket-id/app/httproute.yaml`.
- [fact] CrowdSec acquisition reads only the `envoy-external-*` and `envoy-internal-*` pods (`kubernetes/apps/crowdsec/crowdsec/app/helmrelease.yaml:153-161`).

## Plan

### Phase 0 — Preconditions (blocking) — DONE 2026-12-10
- [x] [[cloudflare-tunnel-to-towonel]] done: envoy-external reached via towonel passthrough with PROXY v2 since 2026-12-06, real client IP verified (cutover tests P2, P4, P12), Cloudflare Access retired 2026-12-04, item closed 2026-12-10. Residual: the Cloudflare-side Terraform cleanup is blocked by the HCP incident ([[hcp-terraform-incident-response]]); it does not block this item (the new host is a DNS-only CNAME to `edge`, created by ExternalDNS).
- [x] D2 resolved 2026-12-02 (accepted, occasional light use).
- [ ] Re-check at execution time: SSO plugin fork status (D1), Tizen store app version (fix PR jellyfin-tizen#446), CVE-2026-119549 fix status, latest Jellyfin 12.x.
- [ ] Confirm on the relatives' TV that the Jellyfin app is in the Samsung store (2021+/Tizen 6+ only, gaps reported in several EU countries; Hungary unverified). Fallback: sideload (Developer Mode; some sets refuse it).

### Phase 1 — Lint prerequisite, Pocket ID client, SSO plugin (LAN-only first)
- Entry: D1 (be-nj) and D3 (ESO → env var) decided 2026-12-11.
- Lint first: add an `aspnet` framework to `provision/pocket-id/lint.sh` R8 whose probes include case variants of every `local_auth_deny` path (lower, upper, mixed per segment), so a case-sensitive `PathPrefix` deny fails the lint. Test it against a deliberately case-sensitive rule before using it.
- Hostname rename (D5): route `hostnames` and `JELLYFIN_PublishedServerUrl` (`helmrelease.yaml:48`) to `media.${PUBLIC_DOMAIN}`, homepage link follows; the pocket-id `exempt` key moves from `jellyfin` to `media` in the same commit (R2 resolves ownership by subdomain). Done before any client or callback is configured, so no family device is set up on the old name.
- `provision/pocket-id/clients.yaml`: replace the `media` exempt entry with a confidential `gate: native` client `jellyfin` (subdomain `media`, callback `/sso/oidc/callback/<providerId>` — the id is printed on the plugin's provider card), PKCE on, `framework: aspnet`, `local_auth_deny` per Phase 3 (D6), new group `jellyfin_users` (+ admins) — not `media_users` (D7), gateways envoy-external + envoy-internal; `just pocket-id apply`, `just pocket-id lint`.
- Secret (D3): new `kubernetes/apps/media/jellyfin/app/externalsecret.yaml` → Secret `jellyfin-secret` with `JELLYFIN_SSO_SECRET` from `pocket-id-clients` / `jellyfin_client_secret` (pingvin-share-x pattern); the container reads it via `envFrom`. `ks.yaml` already depends on onepassword-connect; reloader restarts the pod on rotation.
- Install be-nj/jellyfin-sso (D1) from its catalog manifest (manual UI step, like Introskipper); pin the version (plugin auto-update off) and verify the release ZIP's build provenance (`gh attestation verify`). Restart.
- Plugin settings: one provider, issuer pinned to the Pocket ID issuer, client ID `jellyfin`, groups claim `groups`, confidential client via the admin API (`"ClientType": 1`, `"ConfidentialSecretRef": "env:JELLYFIN_SSO_SECRET"`; the secret has no UI field and never reaches the plugin config file); *Create an account at first login* on and *Refuse logins that match no mapping* on (Pocket ID already restricts the client to the group); group mapping `jellyfin_users` → the family libraries without download/deletion/subtitle/Live TV rights; self-service linking off; public address `https://media.${PUBLIC_DOMAIN}`. Run *Check saved settings* (discovery, keys, secret reference) before enabling. The temporary API key is deleted afterwards.
- Password login: be-nj refuses Jellyfin passwords for SSO accounts unless excluded from sync; one local admin stays unlinked with a strong password, remote access disabled (break-glass, LAN only). Existing accounts with the same name are refused until linked by the admin.
- Plugin backchannel to `idm` (hairpin via the envoy VIP): allowed by the `allow-cluster-egress` baseline, no extra label; verify only.
- Test on LAN: web SSO, Quick Connect from Swiftfin and the Tizen app (`/sso/oidc/start/<providerId>/qc` on a phone), password login refused for a family account (server-side: `POST /Users/AuthenticateByName` must fail), empty-password login refused, a Pocket ID user outside `jellyfin_users` refused. In the envoy access log, confirm that the SSO and Quick Connect logins never call `/Users/AuthenticateByName` (precondition of D6).
- Measure on LAN (the gateway-wide BTP applies to envoy-internal too): a direct-play stream longer than 30 minutes against `requestTimeout: 30m`, and the peak request rate of browsing + HLS against the 600/min default tier. The results size the Phase 3 BTP.

### Phase 2 — Jellyfin hardening
- Networking: Known Proxies = envoy pod CIDR only; LAN networks set explicitly; no Base URL (Tizen breaks with one, jellyfin-tizen#390).
- Admin accounts: "Allow remote connections" off. Explicit `LoginAttemptsBeforeLockout` (3-5).
- Family accounts: non-admin; no upload, subtitle management, content deletion, LiveTV management (closes the post-auth RCE/SSRF classes of 2023-2026); hidden from the login screen; per-user remote bitrate limit.
- Quick Connect enabled. `EnableLegacyAuthorization` stays false.
- Verify that the IP in "Authentication request ... denied (IP: ...)" log lines is the public client IP.

### Phase 3 — External-only route on envoy-external + path denies
- D4: a second app-template route (e.g. `external`) with the same hostname, parentRefs envoy-external `https` only; the existing route stays on envoy-internal, so LAN administration is untouched. Precedent: `pocket-id-external`.
- Pod label `ingress.home.arpa/allow-gateway-external: "true"`; update the AD-023 comment (`helmrelease.yaml:16`).
- No route-level SecurityPolicy (no OIDC gate; the gateway-level geo + CrowdSec policy applies unchanged).
- Path denies on the external route only, via an `HTTPRouteFilter` `jellyfin-deny-403` (directResponse 403), header-free and backend-less as R8 requires. Every match is `RegularExpression` with `(?i)` and anchored (ASP.NET routes case-insensitively); `PathPrefix` is not used for denies. Paths:
  - Password login (D6, also in `local_auth_deny`): `POST /Users/AuthenticateByName`, `/Users/{id}/Authenticate` (legacy pw-in-query), `/Users/ForgotPassword*`. Kept open: `/QuickConnect/*`, `/Users/AuthenticateWithQuickConnect`, and of the plugin only `/sso/oidc/start*`, `/sso/oidc/callback/*`, `/sso/oidc/qc/*`, `/sso/oidc/logout*`, `/sso/login-button.js`, `/sso/icon/*`.
  - Plugin admin and linking (be-nj, D1): `/sso/admin*` (elevated, LAN-only administration), `/sso/link*` (self-service linking is off), `/sso/oidc/backchannel-logout*` (not used).
  - Setup and admin: `/Startup`, `/metrics`, `/System/Logs*`, `/ClientLog`, `/Library/VirtualFolders*`, `/Plugins*`, `/Packages*`, `/Repositories*`, `/System/Configuration*`, `/Auth/Keys*`, `/Users/New`, `/Users/Public`.
  - `POST /UserImage` (CVE-2026-119549 upload half).
- Rate limit: a route-level BackendTrafficPolicy on the external route with `mergeType: StrategicMerge` (mandatory — no VAP guards it for BTP). A per-client tier for the media host if the Phase 1 measurement exceeds 600/min; stricter per-client limits on `/QuickConnect/*` and `/sso/*` (`:path` header selector, check EG support) plus a shared bucket on them, so rotating source IPs buys no extra attempts. Keep the no-selector route bucket large enough for streaming. Same BTP raises `requestTimeout` if the Phase 1 long-stream test was cut.
- websocket `/socket` and transcoding start work through envoy-external.
- Mask `ApiKey` query values in envoy access logs (12.x accepts only `Authorization: MediaBrowser Token=` and `ApiKey`).
- Verify policies `Accepted=True`, no `Conflicted` / `Overridden`; `just pocket-id lint` green (R8 with `aspnet`).

### Note — certificate issuance on the public path
- The media hostname is a CNAME'd ExternalDNS host. CAA Phase 1 of [[cloudflare-tunnel-to-towonel]] is applied (2026-12-05, issuer allow-list Let's Encrypt). D6 there is decided (B): CNAME'd hosts inherit the unpinned apex `issue`. Phase 5a pinning waits on the Universal SSL switch-off, blocked by the HCP incident. No Jellyfin-specific CAA record and no CT alerting (owner: no routine notifications).

### Phase 4 — Detection
- CrowdSec: add an acquisition entry for the jellyfin pod (`namespace: media`, `podName: jellyfin-*`, `program: jellyfin`) next to the envoy ones, and the `LePresidente/jellyfin` collection (parser `jellyfin-logs`, scenarios `jellyfin-bf`, `jellyfin-bf_user-enum`, `crowdsecurity/jellyfin-whitelist`). Check that the parser matches after `crowdsecurity/cri-logs`. It does not see failed SSO / Quick Connect attempts; denied paths surface in the envoy logs already acquired.
- Alerts via [[security-event-alerting]]: lockouts, admin login from non-LAN IP, new device.

### Phase 5 — Optional, later: Jellyfin-token extAuth gate
- Envoy extAuth authorizer validating `Authorization: MediaBrowser Token=` / `ApiKey` against Jellyfin `GET /Users/Me`; unauthenticated rules only for login, Quick Connect, `/sso/*`, `/web/*`, `/System/Info/Public`, `/Branding/*`, possibly images.
- No prior art; own code. Pitfalls: query-string tokens on streams/HLS/socket, images fetched without token, no extAuth cache in EG (short-TTL cache in the authorizer), and only one extAuth per policy (the gateway-level CrowdSec extAuth must keep working). Start in log-only mode per client.

## Client matrix (researched 2026-12-01)

| Device / app | Quick Connect | SSO | Jellyfin 12.x | Notes |
|---|---|---|---|---|
| Samsung Tizen app 1.1.0 (store) | yes | no | partial | remote control + fullscreen photos broken with legacy auth off (jellyfin-tizen#441, #432); fix PR #446 open |
| Swiftfin 1.7.1 (iPad) | yes | no | yes | recommended iPad client |
| Streamyfin 0.55.2 | yes | SSO/passkey via in-app browser merged 2026-11-30 (PR #2565), unreleased | yes | candidate once released |
| Jellyfin for iOS 1.8.0 | yes | web view; passkeys in WKWebView fail for third-party RP (inferred) | yes | use Quick Connect |
| Infuse 8.5.11 | no | no | yes | not usable |

## Decisions

- [decision] D0 Ingress: envoy-external after the towonel cutover, no new gateway (owner, 2026-12-02).
- [decision] D0b Tizen limitation accepted; legacy auth stays off (owner, 2026-12-01).
- [decision] D1 Plugin: be-nj/jellyfin-sso (owner, 2026-12-11). State re-checked 2026-12-11: be-nj v1.12.26 (2026-11-26, weekly releases, last push 2026-12-07, 7 stars); MaxRink v6.4.0.0 (2026-11-24, 32 stars, 2 open issues); K0lin still stalled at v5.1.1. Why be-nj: narrow OIDC-only surface (`/sso/oidc/*`, admin under `/sso/admin` behind elevation), the client secret is only ever read from an env var or file and never stored in the plugin config, built-in login rate limiter (60/min default), published threat model and hostile-provider e2e tests, SSO accounts refused for password login, existing names refused until linked, release provenance attestations. MaxRink would have needed external denies on its `/sso/OID/Add|Del|Get`, `Unregister`, `Link` and SAML endpoints. Accepted risk: bus factor 1, AI-authored, young project. Revisit if releases stop or a security issue goes unanswered.
- [decision] D2 Video over the managed towonel edge: ACCEPTED (owner, 2026-12-02) — family traffic is occasional and light, not "heavy or sustained" in the sense of the towonel community guidelines (which ask heavy users to self-host an edge and may rate-limit persistent over-use). No self-hosted edge for this item. Revisit only if the edge rate-limits us or the usage pattern changes; supporting the operator via Open Collective `ow-ops` is the courtesy for the shared capacity.
- [decision] D3 Client secret: 1Password `pocket-id-clients` / `jellyfin_client_secret` → ExternalSecret → env var `JELLYFIN_SSO_SECRET` on the jellyfin container, referenced by the plugin as `env:JELLYFIN_SSO_SECRET` (owner, 2026-12-11). Same pattern as pingvin-share-x, mealie, sure. Rejected: manual UI entry (be-nj has no secret field; with another plugin it would land in the plugin XML on the VolSync-backed config PVC, i.e. in the S3 backups) and an ESO-rendered plugin XML (Jellyfin rewrites plugin config on save).
- [decision] D4 Path denies on a separate external-only route (owner, 2026-12-10). Shared rules would also deny the admin APIs on the LAN, where administration runs; R8 checks the denies per route; same pattern as `pocket-id-external`.
- [decision] D5 Hostname: rename `jellyfin.${PUBLIC_DOMAIN}` to the generic `media.${PUBLIC_DOMAIN}` on both gateways; the old name is dropped, not kept as an alias (owner, 2026-12-06). Reason: function-named like the other hosts (`books`, `docs`, `share`), not tied to the software, not a `jellyfin.*` CT-log target.
- [decision] D6 Password login denied at the edge on the external route (owner, 2026-12-10): `/Users/AuthenticateByName`, `/Users/{id}/Authenticate`, `/Users/ForgotPassword*` answer 403 from envoy-external instead of only being rate-limited. No remote client needs them (Quick Connect and SSO use their own endpoints); defense-in-depth against an SSO-only enforcement regression in the plugin. Break-glass admin stays LAN-only.
- [decision] D7 Family access group: new `jellyfin_users`, not the existing `media_users`, which grants the *arr apps (owner, 2026-12-10).

## Research findings (2026-12-01, verified items marked)

### SSO plugin landscape
- [fact] 9p4/jellyfin-plugin-sso archived 2026-05-12 (verified via GitHub API); last release v4.0.0.4 targets 10.11; not loadable on 12.x.
- [fact] Jellyfin 12.0: .NET 10, plugins must be rebuilt; `IAuthenticationProvider.HasPassword` removed; legacy authorization disabled by default; `GET /QuickConnect/Initiate` and `/emby`, `/mediabrowser` prefixes removed.
- [fact] Jellyfin 12.x accepts an empty password on the normal login form for accounts with no stored password; SSO-created accounts were reachable with the username alone until forks sealed them (K0lin v5.1.0, MaxRink 6.3.0.0).
- [fact] No native OIDC in core: jellyfin#17271 closed unmerged 2026-10-02 ("we are not ready for OIDC").
- [fact] Upstream README warning: SSO login with a username matching an existing account overrides its permissions — use sub-keyed linking.
- [fact] Pocket ID's Jellyfin guide targets the archived plugin v4.0.0.2 on Jellyfin 10.11.2 (redirect `/sso/OID/redirect/<PROVIDER>`, role claim `groups`).

### Quick Connect (server source, master)
- [fact] 6-digit CSPRNG code, 10-minute expiry; `POST /QuickConnect/Initiate` anonymous; `/QuickConnect/Authorize` requires a logged-in session, no password check (works for SSO-only users); no rate limit; no advisories.

### Jellyfin security
- [fact] Advisory history 2021-2026: mostly post-auth (FFmpeg argument injection 2023/2025/2026, path traversal, SVG/M3U SSRF); pre-auth cases from anonymous endpoints (Remote Image SSRF 2021, Branding DoS, XFF spoofing CVE-2025-32012, wizard GHSA-6828 before setup). 2026 had four advisory batches incl. CVE-2026-35031 (CVSS 9.9, public PoC).
- [fact] CVE-2026-119549 (VulnCheck, published 2026-10-30, verified via cveawg.mitre.org): Jellyfin through 12.4, SSRF via gzip-compressed SVG in a data URI; upload via authenticated `POST /UserImage`, rendering via unauthenticated `GET /UserImage`. No fixed release known on 2026-12-01.
- [fact] Security fixes only for the latest stable; reports to security@jellyfin.org.
- [fact] Known Proxies: Jellyfin discards forwarded headers from non-proxies; since 10.10.7 XFF is untrusted when the list is empty.
- [fact] CrowdSec hub has no Jellyfin-specific AppSec virtual patches.

### Cloudflare
- [fact] Service-Specific Terms (Application Services, updated 2026-09-28): non-Enterprise customers must use paid services to serve video via the CDN; proxied Tunnel hostnames go through the CDN (inference).

### Rejected identity-aware alternatives
- [fact] mTLS: Swiftfin #736, jellyfin-ios #531, Streamyfin #354 closed/not planned; nothing for Tizen.
- [fact] Custom headers (Cloudflare Access service tokens): Jellyfin moderator 2025-03 "no plans"; no evidence for Tizen/Swiftfin.
- [fact] Pomerium's Jellyfin guide: native apps "never perform a browser SSO redirect"; recommends VPN or an unprotected public route.
- [fact] Pocket ID is an LDAP client, not an LDAP server; the LDAP plugin route keeps passwords on the public login.

## Evidence

Verbatim research reports (2026-12-01), the basis of the findings above:

- [evidence] [[jellyfin-family-access-research-sso-20261201]] — SSO plugin forks, password-login enforcement, Pocket ID fit
- [evidence] [[jellyfin-family-access-research-clients-20261201]] — Samsung Tizen / iPad clients, Quick Connect mechanics
- [evidence] [[jellyfin-family-access-research-security-20261201]] — CVE history, unauthenticated endpoints, hardening checklist, CrowdSec, Cloudflare terms
- [evidence] [[jellyfin-family-access-research-alternatives-20261201]] — rejected identity-aware patterns, token-gate design

## Sources

- https://github.com/9p4/jellyfin-plugin-sso
- https://github.com/MaxRink/jellyfin-plugin-sso (releases 6.1.0.0, 6.3.0.0, 6.4.0.0)
- https://github.com/K0lin/jellyfin-plugin-sso (README, providers.md, v5.1.0)
- https://github.com/be-nj/jellyfin-sso
- https://github.com/jellyfin/jellyfin/releases/tag/v12.0
- https://github.com/jellyfin/jellyfin/pull/17271
- https://github.com/orgs/jellyfin/discussions/16470
- https://gist.github.com/nielsvanvelzen/ea047d9028f676185832e51ffaf12a6f
- https://github.com/jellyfin/jellyfin/security/advisories
- https://github.com/jellyfin/jellyfin/issues/5415
- https://app.opencve.io/cve/CVE-2026-119549
- https://jellyfin.org/docs/general/post-install/networking/reverse-proxy/
- https://jellyfin.org/docs/general/server/quick-connect
- https://jellyfin.org/docs/general/post-install/networking/advanced/fail2ban/
- https://github.com/jellyfin/jellyfin-tizen (issues #222, #390, #420, #432, #441, PR #446)
- https://github.com/jellyfin/Swiftfin
- https://github.com/streamyfin/streamyfin/pull/2565
- https://community.firecore.com/t/add-jellyfin-quickconnect-login-feature/49024
- https://pocket-id.org/docs/client-examples/jellyfin
- https://www.cloudflare.com/service-specific-terms-application-services/
- https://www.pomerium.com/docs/guides/jellyfin
