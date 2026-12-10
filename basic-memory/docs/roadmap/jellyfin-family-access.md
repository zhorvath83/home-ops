---
title: jellyfin-family-access
type: roadmap
permalink: docs/roadmap/jellyfin-family-access
topic: Expose Jellyfin to 2-3 family members over the public envoy-external path with
  Pocket ID SSO (Jellyfin SSO plugin) and Quick Connect, password login disabled for
  family accounts
status: planned
priority: medium
scope: 'Attach the jellyfin HTTPRoute to envoy-external (after the towonel cutover),
  install a maintained Jellyfin 12 SSO plugin fork against Pocket ID with server-side
  SSO-only enforcement, native clients via Quick Connect, external path denies, stricter
  login rate limits, Jellyfin-side hardening (KnownProxies, least-privilege family
  accounts) and CrowdSec detection. Optional later phase: an Envoy extAuth Jellyfin-token
  gate.'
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
- [status] planned — unblocked: [[cloudflare-tunnel-to-towonel]] closed 2026-12-10
- [priority] medium
- [researched_at] 2026-12-01
- [decided_at] 2026-12-02
- [effort] M
- [depends_on] [[cloudflare-tunnel-to-towonel]]
- [relates_to] [[jellyfin]]
- [relates_to] [[networking]]
- [relates_to] [[iam]]
- [relates_to] [[security-event-alerting]]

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
- Group-restricted access at Pocket ID, same model as every other app; revocation through Pocket ID + Jellyfin device revoke.
- Riding the towonel path: TLS passthrough (no third party decrypts streams), no home-IP A record, no Cloudflare video-terms risk.

## What we lose / accept

- Jellyfin's pre-auth surface becomes internet-reachable (HU source IPs): stream/image/socket/system-info endpoints cannot be blocked because clients need them. Maintainers decline to close item-ID streaming (jellyfin#5415 split into #13982-#13992).
- Dependency on a young community SSO plugin fork (no independent audit). Pin and watch.
- Samsung store app 1.1.0 is stale vs 12.x: with legacy auth off (12.x default) remote control and fullscreen photos break; sign-in and playback work. Accepted by the owner (2026-12-01) until the store app updates; legacy auth stays OFF.
- Infuse cannot be used (no Quick Connect, password only).
- Video traffic on the managed towonel edge (alpha, donation-funded, shared): no published bandwidth limit, fair use applies; accepted for occasional family use (D2). The community guidelines also forbid distributing infringing content.
- Quick Connect has no server-side rate limit; social engineering (relative approves an attacker's code) is the residual Quick Connect risk.

## Current state (2026-12-02)

- [fact] Jellyfin 12.4 (`kubernetes/apps/media/jellyfin/app/helmrelease.yaml:44`), HTTPRoute on envoy-internal only (`:100`), no OIDC gate.
- [fact] `provision/pocket-id/clients.yaml` holds jellyfin as an `exempt` entry (reason: TV/mobile clients cannot follow a browser OIDC redirect; control: Jellyfin's own login; gateways: envoy-internal).
- [fact] Pod carries `egress.home.arpa/allow-world: "true"`; the `allow-world-egress` CCNP excludes 10/8, 172.16/12, 192.168/16, 100.64/10 (`kubernetes/apps/kube-system/cilium/netpols/allow-world-egress.yaml:20`) — limits SSRF reach into the LAN.
- [fact] Precedent for path denies: `HTTPRouteFilter` `pocket-id-deny-403` (directResponse 403) in `kubernetes/apps/security/pocket-id/app/httproute.yaml`.

## Plan

### Phase 0 — Preconditions (blocking)
- [[cloudflare-tunnel-to-towonel]] done: envoy-external reached via towonel passthrough with PROXY v2, real client IP visible to envoy, Cloudflare Access gone from the path.
- D2 resolved 2026-12-02 (accepted, occasional light use).
- Re-check at execution time: SSO plugin fork status (D1), Tizen store app version (fix PR jellyfin-tizen#446), CVE-2026-119549 fix status, latest Jellyfin 12.x.
- Confirm on the relatives' TV that the Jellyfin app is in the Samsung store (2021+/Tizen 6+ only, gaps reported in several EU countries; Hungary unverified). Fallback: sideload (Developer Mode; some sets refuse it).

### Phase 1 — Pocket ID client + SSO plugin (LAN-only first)
- Hostname rename first (D5): route `hostnames` to `media.${PUBLIC_DOMAIN}`, homepage link follows; done before any client or callback is configured, so no family device is set up on the old name.
- `provision/pocket-id/clients.yaml`: replace the jellyfin `exempt` entry with a native-OIDC client (callback per the chosen plugin, e.g. `/sso/OID/redirect/<provider>`), PKCE on, groups e.g. `jellyfin_users` (+ admins), gateways envoy-external + envoy-internal; `just pocket-id apply`, `just pocket-id lint`.
- Install the plugin from its repository (manual UI step, like Introskipper). Settings: provider pinned to the Pocket ID issuer, role claim `groups`, links keyed on `sub`, username adoption disabled, SSO-only enforcement on, validation-weakening options (`disableHttps`, `doNotValidateEndpoints`, `doNotValidateIssuerName`) off.
- One local admin keeps a strong password, exempt from SSO-only, remote access disabled (break-glass, LAN only).
- Client secret: must not land in git. Decide the delivery (manual entry in the plugin UI vs ESO-rendered plugin XML) — D3.
- Verify the plugin backchannel to `idm` (hairpin via the envoy VIP) works under jellyfin's egress posture.
- Test on LAN: web SSO, Quick Connect from Swiftfin and the Tizen app, password login refused for a family account (server-side: `POST /Users/AuthenticateByName` must fail), empty-password login refused.

### Phase 2 — Jellyfin hardening
- Networking: Known Proxies = envoy pod CIDR only; LAN networks set explicitly; no Base URL (Tizen breaks with one, jellyfin-tizen#390).
- Admin accounts: "Allow remote connections" off. Explicit `LoginAttemptsBeforeLockout` (3-5).
- Family accounts: non-admin; no upload, subtitle management, content deletion, LiveTV management (closes the post-auth RCE/SSRF classes of 2023-2026); hidden from the login screen; per-user remote bitrate limit.
- Quick Connect enabled. `EnableLegacyAuthorization` stays false.
- Verify that the IP in "Authentication request ... denied (IP: ...)" log lines is the public client IP.

### Phase 3 — Route on envoy-external + path denies
- Add envoy-external to the jellyfin route parentRefs (keep envoy-internal).
- No route-level SecurityPolicy (no OIDC gate; the gateway-level geo + CrowdSec policy applies unchanged). Path denies via an `HTTPRouteFilter` directResponse 403, following the pocket-id pattern, on: `/Startup`, `/Users/{id}/Authenticate` (legacy pw-in-query), `/Users/ForgotPassword*`, `/metrics`, `/System/Logs*`, `/ClientLog`, admin APIs (`/Library/VirtualFolders*`, `/Plugins*`, `/Packages*`, `/Repositories*`, `/System/Configuration*`, `/Auth/Keys*`, `/Users/New`), `POST /UserImage` (CVE-2026-119549 upload half), `/Users/Public`. Administration then runs from the LAN only. Decide whether the deny rules are external-only (separate external route) or shared — D4.
- Rate limit: add jellyfin to the `envoy` BTP tiers if browsing/HLS exceeds the 600/min default; stricter limits on `/Users/AuthenticateByName`, `/QuickConnect/*`, `/sso/*` (a route-level BTP can only tighten).
- Check route timeouts for transcoding start and long streams; websocket `/socket` works through envoy-external.
- Mask `ApiKey` query values in envoy access logs (12.x accepts only `Authorization: MediaBrowser Token=` and `ApiKey`).
- Verify policies `Accepted=True`, no `Conflicted` / `Overridden`.

### Note — certificate issuance on the public path
- The jellyfin hostname is one of the ExternalDNS CNAMEs covered by the towonel CAA work ([[cloudflare-tunnel-to-towonel]] Phase 1 allow-list, Phase 5a pinning, D6 for CNAME'd hosts). No Jellyfin-specific CAA record and no CT alerting (owner: no routine notifications).

### Phase 4 — Detection
- CrowdSec `LePresidente/jellyfin` collection (parser `jellyfin-logs`, scenarios `jellyfin-bf`, `jellyfin-bf_user-enum`, `crowdsecurity/jellyfin-whitelist`) on Jellyfin stdout. It does not see failed SSO / Quick Connect attempts.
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
- [open] D1 Plugin fork: MaxRink/jellyfin-plugin-sso (recommended — v6.4.0.0 2026-11-24, e2e-tested on 12.4, sub-keyed links, `enforceSsoOnly`, Quick Connect code carried through `/sso/OID/start/<provider>?qc=CODE`) vs be-nj/jellyfin-sso (rewrite, PKCE-first, AI-authored, single author) vs K0lin (stalled: last release v5.1.1 2026-09-09, ~20 unanswered issues; only seals with random passwords, no outright reject switch). Re-evaluate at execution.
- [decision] D2 Video over the managed towonel edge: ACCEPTED (owner, 2026-12-02) — family traffic is occasional and light, not "heavy or sustained" in the sense of the towonel community guidelines (which ask heavy users to self-host an edge and may rate-limit persistent over-use). No self-hosted edge for this item. Revisit only if the edge rate-limits us or the usage pattern changes; supporting the operator via Open Collective `ow-ops` is the courtesy for the shared capacity.
- [open] D3 Plugin client-secret delivery (manual UI entry vs ESO-rendered config).
- [open] D4 Path denies on a separate external-only route vs shared rules.
- [decision] D5 Hostname: rename `jellyfin.${PUBLIC_DOMAIN}` to the generic `media.${PUBLIC_DOMAIN}` on both gateways; the old name is dropped, not kept as an alias (owner, 2026-12-06). Reason: function-named like the other hosts (`books`, `docs`, `share`), not tied to the software, not a `jellyfin.*` CT-log target.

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
