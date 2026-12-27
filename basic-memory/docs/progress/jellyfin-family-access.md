---
title: jellyfin-family-access
type: roadmap
permalink: docs/progress/jellyfin-family-access
topic: Expose Jellyfin to 2-3 family members over the public envoy-external path with
  Pocket ID SSO (Jellyfin SSO plugin) and Quick Connect, password login disabled for
  family accounts
status: done
priority: medium
scope: 'Attach a separate, external-only media HTTPRoute to envoy-external (towonel
  path), install the be-nj Jellyfin 12 SSO plugin against Pocket ID with server-side
  SSO-only enforcement, native clients via Quick Connect, case-insensitive external
  path denies verified live (password login denied at the edge), login rate limits
  sized for Quick Connect polling, query-free access logging for the media host, Jellyfin-side
  hardening (KnownProxies, least-privilege family accounts) and edge-log based detection.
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

> Originally at `docs/roadmap/jellyfin-family-access`. Moved to `docs/progress/` upon completion per the project's "Fully implemented roadmap items → progress/" convention.

# Jellyfin family access — public envoy-external + Pocket ID SSO + Quick Connect

## Metadata (observation-form, schema validation)

- [topic] Expose Jellyfin to 2-3 family members via envoy-external with Pocket ID SSO and Quick Connect
- [status] done (2026-12-17) — Phases 0-4 delivered and live: Pocket ID client + be-nj SSO (provider `pocket-id`), Quick Connect as the only remote sign-in, public `media` route on envoy-external with edge denies and login rate limits, edge-log alerting; mobile-data test clean. Closed by the owner with these left open: a live replay of `JellyfinRemoteSignIn` (`JellyfinEdgeDenyBypass` and `JellyfinLoginRateLimited` proven live), a remote transcoding session, the Tizen app and a family account's first login (skipped). Phase 5 (Jellyfin-token extAuth gate) stays optional and unplanned.
- [priority] medium
- [researched_at] 2026-12-01
- [decided_at] 2026-12-02
- [reviewed_at] 2026-12-13 — plan re-checked against the repo and rewritten; every open point resolved from the EG 1.10.0 / Envoy 1.40.2 / Jellyfin 12.4 sources ([[jellyfin-family-access-research-gateway-20261213]]): D8 rate-limit mechanism, D9 media-host access logging, D10 detection via edge logs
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

- Jellyfin's pre-auth surface becomes internet-reachable (HU source IPs): stream/image/socket/system-info endpoints cannot be blocked because clients need them. Maintainers decline to close item-ID streaming (jellyfin#5415 split into #13982-#13992). The external denies are a denylist, not an allowlist.
- Dependency on a young community SSO plugin (be-nj/jellyfin-sso, D1): single author, largely AI-authored, no independent audit, GPLv3. Pin the version, verify provenance, watch releases.
- Samsung store app 1.1.0 is stale vs 12.x: with legacy auth off (12.x default) remote control and fullscreen photos break; sign-in and playback work. Accepted by the owner (2026-12-01) until the store app updates; legacy auth stays OFF.
- Infuse cannot be used (no Quick Connect, password only).
- Video traffic on the managed towonel edge (alpha, donation-funded, shared): no published bandwidth limit, fair use applies; accepted for occasional family use (D2). The community guidelines also forbid distributing infringing content.
- Quick Connect has no server-side rate limit; social engineering (relative approves an attacker's code) is the residual Quick Connect risk.
- The break-glass admin password works on the LAN only (D6); there is no remote admin login.
- The media host loses query-string based CrowdSec log scenarios (D9); payload inspection stays with CrowdSec AppSec in the extAuth path.
- The gateway-level CrowdSec extAuth is fail-closed and runs on every request, HLS segments included: a CrowdSec LAPI outage stops remote streams (same as every external host today).
- The jellyfin Deployment carries `components/zeroscaler` (`ks.yaml`): when the NAS NFS probe fails it scales to 0 and remote clients get 503 — expected, not an edge fault.

## Current state (2026-12-13)

### Jellyfin workload
- [fact] Jellyfin 12.4 (`kubernetes/apps/media/jellyfin/app/helmrelease.yaml:44`); one HTTPRoute on envoy-internal only (`:101`), hostname `jellyfin.${PUBLIC_DOMAIN}` (`:99`), `JELLYFIN_PublishedServerUrl` on the same name (`:48`), homepage annotations on that route (`:93-97`); no OIDC gate.
- [fact] Pod labels (`helmrelease.yaml:19-20`, AD-023 comment `:16-17`): `ingress.home.arpa/allow-gateway-internal` and `egress.home.arpa/allow-world`. There is no `ingress.home.arpa/allow-gateway-external`, which `ingress-from-gateway-external` (`kubernetes/apps/kube-system/cilium/netpols/ingress-from-gateway-external.yaml`) selects on: traffic from envoy-external is dropped until the label is added.
- [fact] No `egress.home.arpa/custom-egress`, so the pod sits on the `allow-cluster-egress` baseline and already reaches the envoy pods in-cluster (the idm hairpin).
- [fact] The `allow-world-egress` CCNP excludes 10/8, 172.16/12, 192.168/16, 100.64/10 (`kubernetes/apps/kube-system/cilium/netpols/allow-world-egress.yaml:20`) — limits SSRF reach into the LAN.
- [fact] `ks.yaml` already depends on `onepassword-connect`; the controller carries `reloader.stakater.com/auto` (`helmrelease.yaml:39`).
- [fact] Jellyfin 12.4 `UserController` (class route `Users`, ASP.NET Core, case-insensitive routing): `POST AuthenticateByName`, `POST {userId}/Authenticate` (`[Obsolete]`, password in the `pw` query, still routed), `POST AuthenticateWithQuickConnect`, `POST ForgotPassword`, `POST ForgotPassword/Pin`, `POST New`, `GET Public`, `POST {userId}/Password` (`[Obsolete]`, still routed).

### Pocket ID registry and lint
- [fact] `provision/pocket-id/clients.yaml:305-309` holds jellyfin as an `exempt` entry (control: Jellyfin's own login, envoy-internal only). The existing `media_users` group grants the *arr apps and is not for family members.
- [fact] `just pocket-id apply` writes each confidential client secret to 1Password `pocket-id-clients` as `<app>_client_secret` (`provision/pocket-id/mod.just:65`); for the client key `jellyfin` that is `jellyfin_client_secret`.
- [fact] `provision/pocket-id/lint.sh` R8: a `gate: native` client on envoy-external must declare `local_auth_deny` and a `framework`; every probe spelling of every listed path must hit a header-free, backend-less `ExtensionRef` deny rule on that route. Probes are literal strings (`probes()`); `RegularExpression` rules are evaluated as a full match. The framework list (`lint.sh:65`) is rails, express, django, fastapi, flask, go — no ASP.NET Core.
- [fact] R8 is static: it proves that a deny rule matches, not that Envoy selects it. The selection is settled by Envoy Gateway's sort (below) and proven live in Phase 3.

### Envoy Gateway (v1.10.0, Envoy v1.40.2, Gateway API v1.6.1)
- [fact] Chart `gateway-helm` 1.10.0 (`kubernetes/apps/networking/envoy-gateway/app/ocirepository.yaml`); EG 1.10.0 ships Envoy v1.40.2 and Gateway API v1.6.1.
- [fact] Route precedence: Exact > RegularExpression > PathPrefix, then the longer match value; a `PathPrefix /` catch-all sorts last. A RegularExpression deny therefore wins over the catch-all. The opt-out `EnvoyProxy.spec.preserveRouteOrder` is not set anywhere in the repo.
- [fact] Path normalization: EG sets `normalize_path: true` (hardcoded) and by default `merge_slashes: true` and `escapedSlashesAction: UnescapeAndRedirect`; the repo overrides none of them. Envoy's normalizer (pinned googleurl) decodes percent-encoded unreserved characters, so `/Users/%41uthenticateByName` routes as `/Users/AuthenticateByName`; `//` is merged. Envoy does no case normalization — the `(?i)` denies carry that.
- [fact] Local rate-limit `clientSelectors` support `headers`, `methods`, `path` (Exact / PathPrefix / RegularExpression, `invert`), `sourceCIDR`, `queryParams`; the `path` selector matches `:path`, which includes the query string. A BTP `targetRefs` entry may also name a single HTTPRoute rule via `sectionName`.
- [fact] envoy-external (`kubernetes/apps/networking/envoy-gateway/config/gateway-policies.yaml`): PROXY v2 required, client IP = PROXY source, client-sent XFF/X-Real-IP stripped and replaced by the single PROXY address; SecurityPolicy `envoy-external-edge` = HU geo + CrowdSec extAuth (with AppSec), fail-closed.
- [fact] Gateway-wide BackendTrafficPolicy `envoy` (both gateways): per-client default tier 600/min, per-route bucket 30000/min, `requestTimeout: 30m`; ClientTrafficPolicy `requestReceivedTimeout: 30m`.
- [fact] A route-level BackendTrafficPolicy without `mergeType: StrategicMerge` replaces the gateway one (circuit breaker, compression, retry, timeouts lost). The VAP `securitypolicy-route-strategic-merge` enforces this only for SecurityPolicy, not for BTP. Precedent: `kubernetes/apps/security/pocket-id/app/backendtrafficpolicy.yaml` (StrategicMerge, per-client tiers for both address families, a shared no-selector bucket).
- [fact] Precedent for path denies: `HTTPRouteFilter` `pocket-id-deny-403` (directResponse 403) on the separate `pocket-id-external` route (`kubernetes/apps/security/pocket-id/app/httproute.yaml`), with the homepage annotations on that route and a plain `pocket-id-internal` route.
- [fact] The towonel agent serves `*.${PUBLIC_DOMAIN}` (`kubernetes/apps/networking/towonel-agent/app/helmrelease.yaml:17`): the `media` host needs no towonel change; ExternalDNS creates the DNS-only CNAME to `edge` once a route attaches to envoy-external.

### Access logging and detection
- [fact] Two EnvoyProxy resources (`kubernetes/apps/networking/envoy-gateway/config/envoy.yaml`: `envoy-external` `:4-6`, `envoy-internal` `:108-110`) each define one JSON access log whose `x-envoy-origin-path` field is `%REQ(X-ENVOY-ORIGINAL-PATH?:PATH)%` — the path with its query string (`:77`). Jellyfin `ApiKey` query tokens already land in the internal log today. The config Kustomization gets Flux substitution (`${PUBLIC_DOMAIN}` is used in `gateway-external.yaml`).
- [fact] `settings[].matches` takes CEL expressions; several entries are ANDed (the API comment claims OR), so one expression per settings entry. `request.host`, `request.url_path` (no query) and `request.path` (with query) are available.
- [fact] CrowdSec acquires only the `envoy-external-*` / `envoy-internal-*` pods (`kubernetes/apps/crowdsec/crowdsec/app/helmrelease.yaml:153-161`) with the `yanis-kouidri/envoy` collection plus `crowdsecurity/base-http-scenarios`, `http-dos`, `http-cve-probing`, `http-generic-bf`. Its parser takes `meta.http_path` from the JSON field `x-envoy-origin-path`, the verb from `method`, the status from `response_code`, the host from `:authority`.
- [fact] Log-based alerting runs on vmalert in vlogs mode over VictoriaLogs (`kubernetes/apps/observability/vmalert-logs/app/rules/`, precedent `pocket-id.yaml`: JSON fields are queryable by name, `_time:5m` window, Alertmanager routing) — the delivery of [[security-event-alerting]].

## Plan

### Phase 0 — Preconditions (blocking)
- [x] [[cloudflare-tunnel-to-towonel]] done: envoy-external reached via towonel passthrough with PROXY v2 since 2026-12-06, real client IP verified (cutover tests P2, P4, P12), Cloudflare Access retired 2026-12-04, item closed 2026-12-10. The Cloudflare-side Terraform cleanup is blocked by [[hcp-terraform-incident-response]] and does not block this item.
- [x] D2 resolved 2026-12-02 (accepted, occasional light use).
- [x] **First, before any repo change:** confirm on the relatives' TV that the Jellyfin app is in the Samsung store (2021+/Tizen 6+ only, gaps reported in several EU countries; Hungary unverified). Fallback: sideload (Developer Mode; some sets refuse it). If neither works, the item stops here and the owner decides whether to continue for the iPad alone. Confirmed working by the owner, 2026-12-13.
- [ ] Freshness pass at execution time, each with its fixed action:
  - Jellyfin: upgrade to the latest 12.x before Phase 3 (security fixes ship only for the latest stable); re-read `UserController` of that tag and add any new password / user-creation route to the D6 deny set.
  - CVE-2026-119549: if a fixed release exists it is part of that upgrade; the `POST /UserImage` deny stays either way.
  - be-nj: install the latest release (auto-update stays on, D1); apply the D1 revisit trigger (releases stopped or a security issue unanswered → stop and re-decide D1 before Phase 1).
  - Tizen store app: record the version; nothing else depends on it (D0b).

### Phase 1 — Lint prerequisite, Pocket ID client, SSO plugin (LAN-only)
- Lint: add an `aspnet` framework to `provision/pocket-id/lint.sh` R8. Probes per `local_auth_deny` path: as written, lower case, upper case, mixed case per segment, and with a trailing `/`. Prove it with a deliberately case-sensitive `PathPrefix` deny that must fail the lint before using it. Percent-encoded and double-slash spellings are not lint probes: Envoy normalizes them before routing (decoded unreserved characters, merged slashes), and Phase 3 proves that live.
- `local_auth_deny` entries are literal strings; templated paths are listed with a fixed sample id (`/Users/00000000000000000000000000000000/Authenticate`, `/Users/00000000000000000000000000000000/Password`) and denied by a regex segment `[^/]+`.
- Hostname rename (D5): route `hostnames` and `JELLYFIN_PublishedServerUrl` (`helmrelease.yaml:48`) to `media.${PUBLIC_DOMAIN}`, the homepage link follows; the pocket-id `exempt` key moves from `jellyfin` to `media` in the same commit (R2 resolves ownership by subdomain). Done before any client or callback is configured, so no family device is set up on the old name.
- `provision/pocket-id/clients.yaml`: replace the `media` exempt entry with a confidential `gate: native` client `jellyfin` (subdomain `media`, callback `/sso/oidc/callback/<providerId>` — the id is printed on the plugin's provider card), PKCE on, `framework: aspnet`, `local_auth_deny` = the D6 set (`POST /Users/AuthenticateByName`, the two sample-id paths, `/Users/Password`, `/Users/ForgotPassword`, `/Users/ForgotPassword/Pin`), new group `jellyfin_users` (+ admins) — not `media_users` (D7), gateways envoy-external + envoy-internal; `just pocket-id apply`, `just pocket-id lint`.
- Secret (D3): new `kubernetes/apps/media/jellyfin/app/externalsecret.yaml` → Secret `jellyfin-secret` with `JELLYFIN_SSO_SECRET` from `pocket-id-clients` / `jellyfin_client_secret` (pingvin-share-x pattern); the container reads it via `envFrom`; reloader restarts the pod on rotation.
- Install be-nj/jellyfin-sso (D1) from its catalog manifest; verify the release ZIP's build provenance (`gh attestation verify`) and its MD5 against the manifest. Plugin auto-update stays on (D1, owner 2026-12-13). Restart.
- Plugin settings: one provider, issuer pinned to the Pocket ID issuer, client ID `jellyfin`, groups claim `groups`, confidential client via the admin API (`"ClientType": 1`, `"ConfidentialSecretRef": "env:JELLYFIN_SSO_SECRET"`; the secret has no UI field and never reaches the plugin config file); *Create an account at first login* on and *Refuse logins that match no mapping* on; group mapping `jellyfin_users` → the family libraries without download/deletion/subtitle/Live TV rights; self-service linking off; public address `https://media.${PUBLIC_DOMAIN}`. Run *Check saved settings* (discovery, keys, secret reference) before enabling. Delete the temporary API key afterwards.
- Password login: be-nj refuses Jellyfin passwords for SSO accounts unless excluded from sync; one local admin stays unlinked with a strong password, remote access disabled (break-glass, LAN only). Existing accounts with the same name are refused until linked by the admin.
- Plugin backchannel to `idm` (hairpin via the envoy VIP): allowed by the `allow-cluster-egress` baseline; verify only.
- Test on LAN: web SSO; Quick Connect from Swiftfin and the Tizen app (`/sso/oidc/start/<providerId>/qc` on a phone); password login refused for a family account (`POST /Users/AuthenticateByName` must fail server-side); empty-password login refused; a Pocket ID user outside `jellyfin_users` refused. From the envoy access log, record every path the SSO and Quick Connect flows call: the Quick Connect flow must never call `/Users/AuthenticateByName` (precondition of D6); browser SSO does call it (D6 amendment) and is therefore LAN-only. The list is the allow-side reference for Phase 3.
- Measure on LAN (the gateway-wide BTP applies to envoy-internal too): a direct-play stream longer than 30 minutes against `requestTimeout: 30m`; the peak request rate of browsing + HLS against the 600/min default tier; the request rate on `/QuickConnect/*` and `/sso/*` of each client during one complete login (Quick Connect polling included), read from the envoy-internal access log. The results size the Phase 3 BTP (D8).

### Phase 2 — Jellyfin hardening (before any external exposure)
- LAN networks: `192.168.1.0/24` (LAN), `192.168.2.0/24` (IoT — the owner's TV connects from it) and `10.244.0.0/16` (pods: seerr, maintainerr, crosswatch and the gateway hairpin). Leaving the pod CIDR out would make in-cluster consumers remote and rejected while server-level remote access is off.
- Networking: Known Proxies = envoy pod CIDR only (also makes the be-nj login rate limiter key on the real client IP instead of the envoy pod); LAN networks set explicitly; no Base URL (Tizen breaks with one, jellyfin-tizen#390).
- Admin accounts: "Allow remote connections" off. Explicit `LoginAttemptsBeforeLockout` (3-5).
- Family accounts: non-admin; no upload, subtitle management, content deletion, LiveTV management (closes the post-auth RCE/SSRF classes of 2023-2026); hidden from the login screen; per-user remote bitrate limit.
- Quick Connect enabled. `EnableLegacyAuthorization` stays false.
- Verify that the IP in "Authentication request ... denied (IP: ...)" log lines is the client IP, not an envoy pod IP.

### Phase 3 — External-only route on envoy-external + path denies

Server-level `EnableRemoteAccess` is off today (LAN-only by design); it is switched on in the same step as the route, otherwise every internet client is rejected by Jellyfin itself.


Order inside the phase: access logging (D9) first, then the route and its policies in one commit, then the live verification. The pod label that opens envoy-external → jellyfin goes in the same commit as the route, never earlier.

- Access logging (D9), in `kubernetes/apps/networking/envoy-gateway/config/envoy.yaml`, on both EnvoyProxy resources (the media host is published on both gateways):
  - Split the single access-log setting into two entries with one CEL expression each: media host `request.host == 'media.${PUBLIC_DOMAIN}' || request.host.startsWith('media.${PUBLIC_DOMAIN}:')`, and its negation for every other host. The `startsWith` arm covers a Host header that carries a port.
  - The media entry writes `x-envoy-origin-path` as `%REQ_WITHOUT_QUERY(X-ENVOY-ORIGINAL-PATH?:PATH)%` (EG adds the formatter extension itself); every other field and the field names stay identical, so the CrowdSec parser and the vmalert rules read both entries unchanged. Within each EnvoyProxy document the shared JSON map is a YAML anchor, so the two entries cannot drift.
  - Verify: a request with `?ApiKey=x` to the media host logs the path without the query on both gateways; a request with a query to another host still logs the query; `cscli explain` on one line of each kind parses `http_path`.
- Route (D4): a second app-template route `external` with the same hostname, parentRefs envoy-external `https` only, no homepage annotations (the tile stays on the internal route). The existing route stays on envoy-internal, so LAN administration is untouched. Precedent: `pocket-id-external`.
- Pod label `ingress.home.arpa/allow-gateway-external: "true"`; update the AD-023 comment (`helmrelease.yaml:16-17`).
- No route-level SecurityPolicy (no OIDC gate; the gateway-level geo + CrowdSec policy applies unchanged).
- Path denies on the external route only, via an `HTTPRouteFilter` `jellyfin-deny-403` (directResponse 403), header-free and backend-less as R8 requires. Every match is an anchored `RegularExpression` with `(?i)` (ASP.NET routes case-insensitively; Envoy does not fold case) and an optional trailing `/?`; `PathPrefix` is not used for denies. Envoy Gateway sorts these regex rules ahead of the `PathPrefix /` catch-all.
  - Password and account (D6): `POST /Users/AuthenticateByName`, `/Users/[^/]+/Authenticate`, `/Users/([^/]+/)?Password`, `/Users/ForgotPassword(/Pin)?`.
  - Plugin admin and linking (D1): `/sso/admin.*` (LAN-only administration), `/sso/link.*` (self-service linking is off), `/sso/oidc/backchannel-logout.*` (not used).
  - Setup and admin: `/Startup.*`, `/metrics`, `/System/Logs.*`, `/ClientLog.*`, `/Library/VirtualFolders.*`, `/Plugins.*`, `/Packages.*`, `/Repositories.*`, `/System/Configuration.*`, `/Auth/Keys.*`, `/Users/New`, `/Users/Public`.
  - `POST /UserImage` (CVE-2026-119549 upload half).
  - Kept open: `/QuickConnect/*`, `/Users/AuthenticateWithQuickConnect`, `/System/Info/Public`, `/Branding/*`, and of the plugin only `/sso/oidc/start*`, `/sso/oidc/callback/*`, `/sso/oidc/qc/*`, `/sso/oidc/logout*`, `/sso/login-button.js`, `/sso/icon/*`.
- Rate limit (D8): one route-level BackendTrafficPolicy `jellyfin-external` on the external route, `mergeType: StrategicMerge` (mandatory, no VAP guards it for BTP). Rules, each tier for both address families as in the pocket-id precedent:
  - Login paths, per client: `path` selector `RegularExpression` `(?i)/(sso|quickconnect)/.*` (the trailing `.*` also absorbs the query string, which `:path` carries) plus `sourceCIDR` `Distinct`; limit = 3 × the per-client peak per minute measured in Phase 1.
  - Login paths, shared: the same `path` selector without `sourceCIDR`; limit = 3 × the per-client limit, so rotating source IPs buys no extra attempts while two relatives can log in at once.
  - Rest of the host: no extra per-client tier if the Phase 1 browsing + HLS peak stays under the gateway's 600/min default; otherwise a per-client tier at 2 × the measured peak. The no-selector route bucket (it replaces the gateway's under StrategicMerge) stays at the gateway's 30000/min.
  - `requestTimeout`: unchanged if the Phase 1 long stream survived 30 minutes; otherwise raised in this BTP to the longest expected direct-play session (4h).
- Verify (live, through envoy-external from an outside HU address; R8 alone proves only that a rule matches):
  - Policies `Accepted=True`, no `Conflicted` / `Overridden`; `just pocket-id lint` green (R8 with `aspnet`).
  - Every denied path answers 403 in its as-written, lower-case, upper-case, mixed-case and trailing-`/` spelling.
  - `/Users/%41uthenticateByName` and `//Users//AuthenticateByName` answer 403 (normalization before routing). If either reaches the backend, add one rule to `jellyfin-deny-403`: any path containing a percent-encoded unreserved character (`(?i).*%(3[0-9]|4[1-9a-f]|5[0-9a]|6[1-9a-f]|7[0-9a]|2d|2e|5f|7e).*`) — no Jellyfin client encodes those.
  - Every kept-open path from the Phase 1 flow list works: Quick Connect approval on a phone through SSO, Quick Connect from the iPad and the TV over mobile data, websocket `/socket`, transcoding start, a direct-play stream. Browser SSO from outside is expected to stop at a 403 on `POST /Users/AuthenticateByName` (D6 amendment).
  - A login burst above the per-client limit gets 429 on `/QuickConnect/*` while playback continues.

### Note — certificate issuance on the public path
- The media hostname is a CNAME'd ExternalDNS host. CAA Phase 1 of [[cloudflare-tunnel-to-towonel]] is applied (2026-12-05, issuer allow-list Let's Encrypt); CNAME'd hosts inherit the unpinned apex `issue` (D6 there). Phase 5a pinning waits on the Universal SSL switch-off, blocked by the HCP incident. No Jellyfin-specific CAA record and no CT alerting (owner: no routine notifications).

### Phase 4 — Detection (D10, edge-log based)
- No Jellyfin pod acquisition and no `LePresidente/jellyfin` collection: after D6 the Jellyfin password endpoints answer 403 at the edge, so Jellyfin's own failed-login lines come only from the LAN, and be-nj's login limiter answers 429 at an `/sso/*` path that the envoy log already records.
- CrowdSec: the existing envoy acquisition and `base-http-scenarios` already score denied-path probing (bursts of 403 per source IP) on the media host; payloads stay with AppSec in the extAuth path. Verify with `cscli explain` on a media-host 403 line that the parser fills `http_path`, `http_status` and `target_fqdn`.
- vmalert-logs: new `kubernetes/apps/observability/vmalert-logs/app/rules/jellyfin.yaml` on the envoy-external access log (pocket-id.yaml pattern: `_time:5m`, one group, `type: vlogs`), added to the app kustomization:
  - `JellyfinEdgeDenyBypass` (critical): `:authority` is the media host, `x-envoy-origin-path` matches a D6 / admin deny regex (method-qualified for `AuthenticateByName` and `UserImage`), and the request reached Jellyfin (`upstream_host` set; local replies — the deny's 403, 429, extAuth/RBAC 403, 404 — log none) — the edge deny regressed (route order, a new route, a filter change).
  - `JellyfinRemoteSignIn` (warning): `response_code` 2xx on `POST /Users/AuthenticateWithQuickConnect`, `POST /sso/oidc/qc/approve` or `POST /QuickConnect/Authorize` — a device signed in from the internet (a 200 on `/sso/oidc/callback/*` only renders the approval page, so it is not a sign-in). Device tokens persist, so this fires on new devices and re-logins, not on daily use.
  - `JellyfinLoginRateLimited` (warning): any 429 on the media host, per client IP — the BTP (any tier) or the be-nj limiter is throttling someone.
- Verify each alert once by replaying its trigger from an outside address (a denied path is triggered by temporarily pointing the rule at a kept-open path), then restore the rule.

### Phase 5 — Optional, later: Jellyfin-token extAuth gate
- Envoy extAuth authorizer validating `Authorization: MediaBrowser Token=` / `ApiKey` against Jellyfin `GET /Users/Me`; unauthenticated rules only for login, Quick Connect, `/sso/*`, `/web/*`, `/System/Info/Public`, `/Branding/*`, possibly images.
- No prior art; own code. Pitfalls: query-string tokens on streams/HLS/socket, images fetched without token, no extAuth cache in EG (short-TTL cache in the authorizer), and only one extAuth per policy (the gateway-level CrowdSec extAuth must keep working). Start in log-only mode per client.

## Implementation log

- [done] 2026-12-13 Phase 0: TV store check confirmed by the owner; Jellyfin 12.4 is the latest 12.x (no fixed release for CVE-2026-119549); be-nj v1.12.26 latest (weekly releases, last push 2026-12-07); HCP Terraform still down (status page "Major System Outage", app.terraform.io unreachable).
- [done] 2026-12-13 `789a96896` route guard R8 `aspnet` framework (upper/lower/swapped case, each with and without trailing slash); 58/58 fixture tests, lint green on the repo.
- [done] 2026-12-13 `d444ec59b` D5 rename: route + `JELLYFIN_PublishedServerUrl` to `media`, exempt key `media`; live, route serves `media.${PUBLIC_DOMAIN}`.
- [done] 2026-12-13 `76351c522` D9 brought forward from Phase 3 (it also stops the tokens already logged on envoy-internal): host-split access log on both EnvoyProxies, YAML merge key expands under kustomize; server dry-run OK. Live probe on envoy-internal: `/System/Info/Public?ApiKey=…` on media logged once, without the query; `/?d9probe=other` on books kept its query; both gateways `Programmed=True`.
- [done] 2026-12-13 Phase 2 via the Jellyfin API (temporary admin API key in 1Password `HomeOps/jellyfin`, field `api_key`): KnownProxies `10.244.0.0/16`, LocalNetworkSubnets LAN + IoT + pod CIDR, admin `zhorvath83` remote access off and lockout 5; Quick Connect was already on, legacy authorization already off. Verified after restart: a failed login is logged with the real client IP (`192.168.1.100`), not the envoy pod.
- [done] 2026-12-13 be-nj v1.12.26 installed from its catalog (repository added), status Active after restart; ZIP MD5 = manifest checksum, SLSA provenance verified (be-nj/jellyfin-sso release.yml @ refs/tags/v1.12.26). Not configured: waits for the Pocket ID client.
- [measured] 2026-12-13 request rate (envoy-internal log, 60 h): peak 119 req/min per client (web UI load), TV peak 17 req/min — under the 600/min default tier, so no extra media tier (D8). No Quick Connect login in the window; its polling rate is measured during the Phase 1 device tests.
- [done] 2026-12-16 freshness pass: Jellyfin 12.4 still latest (no fix for CVE-2026-119549); be-nj v1.12.26 still latest, last push 2026-12-15, one open issue (feature request), no advisory — D1 revisit trigger not met. Envoy Gateway was bumped to 1.10.1 by Renovate (1eebfc2f0): re-check the D8/D9 source facts against 1.10.1 before Phase 3.
- [done] 2026-12-16 plugin provider created with the fixed id `pocket-id` (be-nj accepts `[A-Za-z0-9._~-]{1,64}`; the default is a random GUID), so the callback is `/sso/oidc/callback/pocket-id` and the Quick Connect start `/sso/oidc/start/pocket-id/qc`.
- [done] 2026-12-16 `6fd7d91be` clients.yaml: `media` exemption replaced by confidential `gate: native` client `jellyfin` (PKCE on, framework aspnet, D6 `local_auth_deny`), groups `jellyfin_admins` + `jellyfin_users`. `just pocket-id apply`: 3 added, 0 changed, 0 destroyed; secret synced to `pocket-id-clients/jellyfin_client_secret` (32 chars); `audit` 28/28 group-restricted; re-plan "No changes". R8 stays inactive until the external route exists.
- [done] 2026-12-16 `d09daba66` ExternalSecret `jellyfin` → Secret `jellyfin-secret` (`JELLYFIN_SSO_SECRET`), `envFrom` on the app container; live: ES `SecretSynced`, pod rolled out with the envFrom.
- [done] 2026-12-16 be-nj config via the admin API: issuer `https://idm.${PUBLIC_DOMAIN}`, client `jellyfin`, `ClientType` Confidential with `env:JELLYFIN_SSO_SECRET` (no secret in the plugin config, read back), scopes `openid profile email groups`, signing algorithm RS256, back-channel logout off, public address `https://media.${PUBLIC_DOMAIN}`, *Refuse logins that match no mapping* on, self-service linking off. Mappings, both limited to provider `pocket-id`: `jellyfin_admins` → administrator, all libraries; `jellyfin_users` → the six libraries by explicit id (a future library is not shared automatically), download, deletion, subtitle, lyric, collection and Live TV rights off. *Check saved settings* all green (discovery, endpoints, 1 RS256 key, secret found); provider enabled; `GET /sso/oidc/start/pocket-id` answers 302 to `idm/authorize` with the registered redirect URI, `groups` scope and S256 PKCE.
- [done] 2026-12-16 Pocket ID membership (owner, UI; not Terraform-managed): `zhorvath83` in `jellyfin_admins`, `aliz` and `lilla` in `jellyfin_users`.
- [decision] 2026-12-16 (owner) The existing admin `zhorvath83` is SSO-only; there is no break-glass password account (supersedes the plan's "one local admin stays unlinked with a strong password"). Linked by hand (`POST /sso/admin/links`, provider `pocket-id`); the logged NameTaken refusal of the pre-link attempts printed the same sub, so Pocket ID's `sub` is the user id. First tried link + `SyncExcludedUserIds` to keep the password as break-glass: browser SSO then failed with 401, because a Jellyfin user has exactly one auth provider and an excluded account keeps `DefaultAuthenticationProvider`, which checks the plugin's one-time secret as a password (log: "SSO sync skipped ... excluded" then "Authentication request for zhorvath83 has been denied" on `POST /Users/AuthenticateByName`). Exclusion removed; at the next login the sync set `SsoAuthenticationProvider`, admin from `jellyfin_admins`, all libraries; `EnableRemoteAccess` stays false (the plugin never touches it). Verified: empty-password `AuthenticateByName` for `zhorvath83` answers 401. Accepted risk: with Pocket ID or the plugin down, admin access needs a manual repair (plugin config / user auth provider via kubectl); that procedure is not tested.
- [fact] be-nj creates new SSO users with Jellyfin's default policy (remote access on) and never touches the flag afterwards (`PermissionSync.cs`, `UserProvisioner.cs` at v1.12.26): right for the family accounts (remote is the point); the only admin (`zhorvath83`) is pre-existing with remote access already off, and the sync keeps that. If an admin is ever created through `jellyfin_admins` at first login, set its `EnableRemoteAccess` off by hand.
- [done] 2026-12-16 LAN browser SSO for `zhorvath83` works (owner). Paths seen on envoy-internal for the media host during setup and the SSO logins: `GET /System/Info/Public`, `/Branding/Configuration`, `/QuickConnect/Enabled`, `/sso/oidc/start/pocket-id` (302), `/sso/oidc/callback/pocket-id`, `/sso/icon/provider/pocket-id`, `POST /Users/AuthenticateByName` (also lower-case `authenticatebyname` from jellyfin-web), plus `POST /QuickConnect/Initiate` and `GET /QuickConnect/Connect`. Browser SSO needs `AuthenticateByName`, confirming the D6 amendment (LAN only). Then (owner, 22:42-22:49): Quick Connect for `zhorvath83` with jellyfin-web as the device (`POST /QuickConnect/Initiate`, `GET /QuickConnect/Connect` polling ~5-6/min) approved from a jellyfin-web session via `POST /QuickConnect/Authorize` — works, but not the family path. Refusal: `aliz`, temporarily outside both Jellyfin groups, was stopped by Pocket ID itself (`access_denied`, "You are not allowed to access this service."), before the plugin; the plugin's *Refuse logins that match no mapping* was not reached. Login-path peak per client: 16 req/min (several back-to-back attempts by one client; `/sso/admin` calls excluded). iPad (owner, `zhorvath83`, 23:04-23:07 local): Safari jellyfin-web, Swiftfin 3 and Moonfin 3.1.1 each completed Quick Connect (`POST /QuickConnect/Initiate`, `GET /QuickConnect/Connect` every 5 s, `POST /Users/AuthenticateWithQuickConnect` 200); the three codes were approved from the Mac's jellyfin-web session (`POST /QuickConnect/Authorize`). D8 input: Quick Connect polling is 12 req/min per waiting device (5 s interval, all three clients), plus 2-3 requests per login; two relatives behind one NAT logging in at once ~30/min. Approval path: see below.
- [decision] 2026-12-16 be-nj *Type the Quick Connect code in* (`TypeQuickConnectCode`) switched on: the approval page asks for the code and ignores one carried in the link, so a link sent by somebody else cannot approve their device with one click (the Quick Connect social-engineering residual risk above; be-nj `PluginConfiguration.cs`, `docs/clients.md`). Off, `/sso/oidc/start/.../qc` without `?code=` answers 400 "The link has no Quick Connect code" (observed). Family bookmark: `https://media.${PUBLIC_DOMAIN}/sso/oidc/start/qc` (single enabled provider, so it goes straight to `pocket-id`; survives a provider rename).
- [done] 2026-12-16 family approval path on the LAN (owner, `zhorvath83`): Moonfin on the iPad initiated, the iPhone's Safari ran `/sso/oidc/start/pocket-id/qc` → Pocket ID → `/sso/oidc/callback/pocket-id` → `POST /sso/oidc/qc/approve` 200, Moonfin's `POST /Users/AuthenticateWithQuickConnect` 200 two seconds later. No `/Users/AuthenticateByName` in the flow: the D6 precondition holds. Still to test: the Tizen app and a family account's first login (`lilla`: account creation, the six libraries, no admin).
- [decision] 2026-12-16 (owner) Phase 1 closes without the Tizen app test and without a family account's first login; both are accepted as untested.
- [done] 2026-12-16 EG 1.10.1 re-check (Renovate bump `1eebfc2f0`): the v1.10.0..v1.10.1 diff leaves `sort.go` unchanged; `route.go` only moves the attached-routes count, `listener.go` telemetry authority / ReferenceGrant, `backendtrafficpolicy.go` inherits `BackendConnection`; Envoy stays v1.40.2. The D8/D9 source facts hold.
- [done] 2026-12-16 `552eb89fc` Phase 3: app-template route `external` (HTTPRoute `jellyfin-external`, envoy-external `https`, no homepage annotations) with one deny rule of eight `(?i)` RegularExpression matches (D6 set incl. `/Users/(New|Public)`, `/sso/(admin|link|oidc/backchannel-logout).*`, the setup/admin set, `/metrics`) plus `POST (?i)/UserImage/?`, all to HTTPRouteFilter `jellyfin-deny-403`; pod label `ingress.home.arpa/allow-gateway-external` in the same commit. A second route makes app-template suffix route names (`jellyfin-app`), so `forceRename: jellyfin` keeps the internal route's name (the `jellyfin` BTP target). BTP `jellyfin-external` (StrategicMerge): `requestTimeout: 4h`, login paths `(?i)/(sso|quickconnect)/.*` 60/min per client (IPv4 + IPv6) and 180/min shared; no extra per-client tier (browsing peak 119/min < 600). Pre-push: `just pocket-id lint` green with R8 active, and a mutation (ForgotPassword deny removed) failed R8 on every aspnet spelling; server dry-run of both routes, filter and both BTPs. flate renders HTTPRoute as v1alpha2 offline (no cluster capabilities); live is v1.
- [done] 2026-12-16 live: both routes Accepted/ResolvedRefs, both BTPs Accepted+Merged; ExternalDNS TXT `k8s.cname-media` owned by `httproute/media/jellyfin-external`, `media` resolves via `edge` to the towonel EU edge. Jellyfin server-level `EnableRemoteAccess` switched on via `/System/Configuration/network` (KnownProxies and LAN subnets unchanged). Envoy config_dump: the eight deny regexes as `direct_response` 403 routes ahead of the `/` catch-all, catch-all timeout 14400s, local_ratelimit descriptors 60/60/180 on `:path` regex.
- [verified] 2026-12-16 from the public path (curl `--resolve` to the towonel edge; source = home public IP, HU): kept-open `/System/Info/Public`, `/Branding/Configuration`, `/QuickConnect/Enabled`, `/sso/login-button.js`, `/web/` 200, `/sso/oidc/start/qc` 302. Deny matrix, 33 probes paced 11 s apart (the CrowdSec whitelist skips only RBAC 403 and route_not_found; a filter's `direct_response` 403 counts for `http-probing`): every D6 path in written, lower, upper, swapped-case and trailing-`/` spellings, `/Users/%41uthenticateByName` and `//Users//AuthenticateByName` (normalized before routing, so the percent-encoding fallback rule is not needed), the plugin and admin set, `POST /UserImage` — 33/33 403 `direct_response`, no upstream; no CrowdSec decision or alert on the source. Rate limit: 130 requests to `/QuickConnect/Enabled` in 28 s → 83 × 200, 47 × 429 `local_rate_limited`; `/System/Info/Public` stayed 200. The bucket refills in full at each 60 s boundary, so a burst straddling it passes up to 2× the limit (a first 70-request burst saw no 429). `JellyfinLoginRateLimited` went firing at 00:07 (D10 live replay).
- [finding] 2026-12-17 first mobile-data test (owner, Moonfin, `zhorvath83`): Quick Connect sign-in worked, then (a) Jellyfin answered 403 "CustomAuthentication was forbidden" on `/Users/Me`, `/UserViews`, items — the admin's `EnableRemoteAccess` was off (Phase 2), which Quick Connect sign-in does not check but every later call does; (b) ten seconds later CrowdSec `crowdsecurity/http-probing` banned the mobile address for 4h (alert 1843, 13 events): Moonfin's startup mixes its companion-plugin calls (`/Moonfin/*` 404 via_upstream), edge 403s (`GET /System/Configuration/encoding`, `POST /ClientLog/Document`, `/Plugins/AchievementBadges/public-config`) and the forbidden 403s. Every later request answered `ext_authz_denied`. Ban removed by hand (`cscli decisions delete`).
- [decision] 2026-12-17 (owner) Remote access for every Jellyfin user, the admin included (supersedes Phase 2's "admin accounts: Allow remote connections off"): `zhorvath83` set to `EnableRemoteAccess: true` via `/Users/{id}/Policy`; SSO-created users get it by default. Accepted risk: a leaked admin device token works from the internet; the edge still denies password login and the admin write paths.
- [decision] 2026-12-17 (owner) Against client-triggered CrowdSec bans: narrow the edge denies rather than whitelist the media host. `b69a9ee1a`: `/ClientLog` removed from the deny set, `/System/Configuration` denied for POST only (GET of named configurations is open to any signed-in Jellyfin user and clients read `encoding`; the write stays denied now that the admin has remote access); `JellyfinEdgeDenyBypass` follows the narrowed set (expr checked against VictoriaLogs, rules reloaded with health ok). Verified through the edge: `GET /System/Configuration/encoding` 401 via_upstream, `POST /System/Configuration/encoding` 403 direct_response, `POST /ClientLog/Document` 401 via_upstream. Residual: Moonfin's own `/Moonfin/*` 404s and the `/Plugins/...` 403s still count for `http-probing`; revisit (media-host parser whitelist) if a family client gets banned again.
- [verified] 2026-12-17 mobile-data retest (owner, Moonfin on the iPad, `zhorvath83`, device token from the first test, so no new sign-in): 445 requests from one mobile address, 343 × 200, 37 + 15 × 206 on `GET /Videos/{id}/stream` (direct play, 13 sessions, `/Sessions/Playing` progress and stop 204), 30 × 404 on five distinct paths (`/Users/{id}/Images/Primary`, `/Moonfin/Games/Libraries`, `/Moonfin/WatchParty/Config`, `/Moonfin/PosterBadges/Items`, `/Moonfin/AnimeMarkers/Items`) — under the `http-probing` distinct-path capacity, no new CrowdSec alert. No ffmpeg started: remote transcoding not exercised.
- [done] 2026-12-17 temporary admin API key `claude-family-access` revoked in Jellyfin (`DELETE /Auth/Keys/{key}` 204; the key answers 401 afterwards; the two other API keys are not ours and stay) and the 1Password item `HomeOps/jellyfin` deleted as its note asked (no reference in the repo; recoverable from Recently Deleted for 30 days).
- [measured] 2026-12-13 long direct-play stream on envoy-internal (4.59 GB film, `static=true`, curl at 2100 KB/s): cut at 1803 s after 3.87 GB; envoy line `response_code 200`, `response_flags UT`, `response_code_details response_timeout`, `duration_ms 1800005` — the gateway BTP `requestTimeout: 30m`. It cuts LAN direct play today as well; the Phase 3 external BTP therefore raises `requestTimeout` to 4h. The same line logged the path without its query (D9 live).
- [done] 2026-12-13 route-level BTP `jellyfin` (StrategicMerge, `timeout.http.requestTimeout: 4h`) on the internal `jellyfin` HTTPRoute, commit `cbf645c1f`; live: BTP Accepted+Merged on envoy-internal, Envoy config_dump shows the jellyfin route at `14400s` and the other 29 routes unchanged at `1800s`. Phase 3 `jellyfin-external` repeats the same timeout on the public route.
- [finding] 2026-12-13 be-nj v1.12.26 source: browser SSO ends in `POST /Users/AuthenticateByName` with a single-use secret; owner decision: remote access is Quick Connect only, D6 unchanged (D6 amendment).
- [done] 2026-12-13 Phase 4 vmalert-logs rules `rules/jellyfin.yaml` (commit `7094746b1`): each expr run against VictoriaLogs with the gateway swapped to envoy-internal — the deny-bypass expr matched this session's LAN admin calls (`/Auth/Keys`, `/Repositories`, `/System/Configuration`, lower-case `/users/public`), the sign-in path regex matched three probe POSTs, IPv4 and IPv6 client addresses extracted; `vmalert -dryRun` in the running pod parses the file and rejects a broken template. Quiet until the external media route exists; the live replay from outside moves to Phase 3 verification. Live after push (`91de2a43d`): ConfigMap `vmalert-logs-rules` carries `jellyfin.yaml`, vmalert `/api/v1/rules` lists the three rules with health `ok`.
- [done] 2026-12-13 Phase 4 CrowdSec: `cscli explain --type envoy` on an envoy-external format media-host 403 line: `yanis-kouidri/envoy-logs` sets `http_path`, `http_status` 403, `target_fqdn` media host, `source_ip` from `downstream_remote_address`.

- [done] 2026-12-17 security review follow-up, `41b3e00ee`: the admin account has remote access since this morning, so the external route now also denies the Jellyfin 12.4 admin write surface (from the controllers at the v12.4 tag): `/Backup`, `/Environment`, `/ScheduledTasks`, `/System/(Restart|Shutdown)`, LiveTv tuner / listing / channel-mapping config (any method); POST `/Users/{id}/Policy`, POST `/Items/{id}` (metadata) and its `Refresh`, `ContentType`, `RemoteImages/Download`, `Images/*`, POST `/Items/RemoteSearch/*`, `/Library/Refresh`, `/Branding/Splashscreen`; DELETE `/Users/{id}`. Kept open on purpose: `DELETE /Items/{id}` (content deletion), `POST /Items/{id}/PlaybackInfo`, user data / playstate / favorites, `POST /Users/{id}` (own profile).
- [finding] 2026-12-17 CVE-2026-119549 upload half was still reachable from the internet through the legacy alias `POST /Users/{userId}/Images/{imageType}[/{index}]` (`ImageController`, `[Authorize]` only, `[Obsolete]`, same handler as `POST /UserImage`): any signed-in family token could upload around the `/UserImage` deny. Closed in `41b3e00ee`.
- [verified] 2026-12-17 through the towonel edge (`--resolve` to the DoH-resolved edge address; the LAN resolver answers the internal VIP even for `@1.1.1.1`), paced 11 s: the eight new spellings (incl. lower/upper case) 403 `Forbidden` from the edge; `POST /Items/{id}/PlaybackInfo` and `DELETE /Items/{id}` 401 and `GET /Users/{id}/Images/Primary` 400 from Jellyfin; no CrowdSec decision or alert. Server dry-run of both routes and `just pocket-id lint` green before the push.
- [done] 2026-12-17 `023f89b41`: `jellyfin-secret` also mounted read-only at `/run/secrets/sso` (0440, root:10001, readable by uid 10001, 32 bytes) so be-nj can use `file:/run/secrets/sso/JELLYFIN_SSO_SECRET` instead of the env var that every ffmpeg child inherits. Open: switch `ConfidentialSecretRef` via `/sso/admin/config` (needs an admin API key), then drop `envFrom` and update the ExternalSecret comment; extend `JellyfinEdgeDenyBypass` with the new deny set.
- [incident] 2026-12-17 08:25 during the verification the first probe run went to envoy-internal (LAN DNS interception) and an unauthenticated `POST /System/Restart` answered 204: Jellyfin restarted in-process (startup 2.7 s, pod not restarted, health 200). Cause: `SystemController.RestartApplication` is `LocalAccessOrRequiresElevation`, so any client in `LocalNetworkSubnets` (LAN, IoT `192.168.2.0/24`, pod CIDR) can restart Jellyfin without a token. The external route is unaffected (now 403 at the edge, and public clients are not local). Follow-up: decide whether to narrow `LocalNetworkSubnets` (IoT) or deny `/System/Restart` on the internal route too.

- [done] 2026-12-17 a5c3bee0a — reverted the TEMPORARY JellyfinEdgeDenyBypass replay (3fc1d2de9). It still matched the open /System/Info/Public, so a remote Moonfin start at ~13:40 fired a false critical alert.
- [done] 2026-12-17 be-nj ConfidentialSecretRef switched live via /sso/admin/config to file:/run/secrets/sso/JELLYFIN_SSO_SECRET (rest of the config unchanged, verified by diff). Provider check "Client secret: Found where the reference says it is" before and after the rollout.
- [done] 2026-12-17 c6a41b348 — dropped envFrom jellyfin-secret. Live: the pod env has no JELLYFIN_SSO_SECRET, and the file mount is present.
- [done] 2026-12-17 Jellyfin network config (PVC, not GitOps): removed 192.168.2.0/24 (IoT) from LocalNetworkSubnets. Now 192.168.1.0/24 + 10.244.0.0/16.
- [done] 2026-12-17 1ff984746 — envoy-internal route denies (?i)/System/Restart/? (jellyfin-deny-403). Live: GET via envoy-internal returns 403 with no upstream. Pod CIDR clients (maintainerr/seerr/crosswatch via the CNP) can still reach it directly.
- [done] 2026-12-17 fac2e0d4a — JellyfinEdgeDenyBypass covers the 41b3e00ee deny set. VictoriaLogs check: today's probes all match without upstream_host; 7d with upstream_host matches nothing.
- [finding] 2026-12-17 remote playback stalls ~10:12-10:19: Moonfin iOS direct-played a 30.6 Mbit/s 1080p remux (RemoteClientBitrateLimit 0). The client link dipped to 3.6 and ~22 Mbit/s and the client reset ranges (envoy DR/DC). There were no server-side errors, UF/UT, 429s, CrowdSec decisions or towonel errors, and upload is 310 Mbit/s. Fix candidate: a remote bitrate cap of ~15-20 Mbit/s (server-wide or per user) so QSV transcodes; optionally raise the envoy-external HTTP/2 stream window.

- [decision] 2026-12-17 (owner) No remote bitrate cap: remote clients keep direct play at the source bitrate; a stall on a slow client link is accepted.
- [verified] 2026-12-17 `JellyfinEdgeDenyBypass` live replay: the rule temporarily also matched the open `/System/Info/Public` (`3fc1d2de9`, `TEMPORARY`); one request through the public edge (200 via_upstream, 08:21:32) took the rule to firing at 08:22 (critical, summary "Jellyfin edge deny bypassed: GET /System/Info/Public"), and Alertmanager held it active on the `pushover` receiver. Reverted in `a5c3bee0a` (a parallel session committed the revert while it held staged work in the same checkout); live rules health ok without the match. A path-scoped Alertmanager silence covered the gap and was expired afterwards. Two of the three D10 alerts are now proven live; `JellyfinRemoteSignIn` waits for the next remote device sign-in.

- [incident] 2026-12-17 SSO login broke ("This provider is not configured correctly"): the be-nj log showed `Env var 'JELLYFIN_SSO_SECRET' not set`. The plugin config (`/config/plugins/configurations/Jellyfin.Plugin.Sso.xml`) had `ConfidentialSecretRef` back on `env:JELLYFIN_SSO_SECRET`, written at 14:02:19 by a config save (log: `LoginBranding: login buttons updated`, button text changed from "Sign in with OAuth" to "OAuth"), after the API switch to `file:` and after c6a41b348 dropped the env var. Likely cause (unproven): the plugin admin page, loaded before the switch, posted its stale secret reference on save. Fix (owner-approved, outside GitOps since the config lives on the PVC): sed of the one line to `file:/run/secrets/sso/JELLYFIN_SSO_SECRET`, `kubectl rollout restart`; the one-off backup `Jellyfin.Plugin.Sso.xml.bak-20261217` was deleted on 2026-12-18 after the fix was verified. Mac SSO login verified by the owner. Lesson: reload the plugin admin page before saving; a stale tab rewrites the secret reference.
- [finding] 2026-12-17 Mobile Safari on home Wi-Fi went through envoy-external (source = home WAN IP): the phone's ControlD DNS override bypassed the LAN resolver, so it hairpinned through the towonel edge. On the public route the login page spins forever: `GET /users/public` gets the D6 403, and jellyfin-web's `getPublicUsers().then(...).catch().then(loading.hide)` never hides the spinner (an argument-less `.catch()` passes the rejection on). Browser SSO from outside then stops at `POST /Users/AuthenticateByName` 403, as designed (D6 amendment).
- [decision] 2026-12-17 (owner) No `/web` deny on the external route and no `[]` answer for `/Users/Public`: neither adds security (static assets; browser SSO from outside is impossible anyway). Evidence kept for a later decision: the Quick Connect approval pages (`/sso/oidc/start/<id>/qc`, `/sso/oidc/qc/approve`) load no `/web/*`, Moonfin uses no `/web/*`, and jellyfin-tizen bundles jellyfin-web in the .wgt (gulpfile copies the web dist into `www/`).
- [finding] 2026-12-17 Hubble capture (10 min: SSO login, playback, metadata refresh, plugin catalog, Quick Connect): the pod's own egress was CoreDNS :53, envoy-internal :10443 (Pocket ID hairpin; `idm` resolves to the envoy-internal ClusterIP) and public :443 only: api.themoviedb.org, image.tmdb.org, www.omdbapi.com, m.media-amazon.com, repo.jellyfin.org, fra1/fra2.mirror.jellyfin.org, raw.githubusercontent.com, cdn.jsdelivr.net, intro-skipper.org. Config and plugin DLLs add webservice/assets.fanart.tv, database.skipme.deno.net, api.tvmaze.com, github.com and its release CDNs. No DROPPED flows.
- [done] 2026-12-18 e3628f791 `custom-egress` + `allow-gateways` added beside `allow-world` (AD-023 composition, same as `sure`): the pod lost the baseline in-cluster egress. Live: Pocket ID discovery 200, TMDB reachable; prometheus-operated :9090, hubble-relay and 192.168.1.1:80 time out, Hubble shows `Policy denied DROPPED`. Browser SSO login on the LAN verified by the owner after the change (2026-12-18). An FQDN allowlist was rejected as disproportionate (plugin auto-update churn); the host list above is the starting point if it is revisited. The label vocabulary that makes this combination read as a contradiction is addressed by [[network-policy-label-model]] (which superseded `network-policy-label-vocabulary`).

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
- [decision] D1 Plugin: be-nj/jellyfin-sso (owner, 2026-12-11). State re-checked 2026-12-11: be-nj v1.12.26 (2026-11-26, weekly releases, last push 2026-12-07, 7 stars); MaxRink v6.4.0.0 (2026-11-24, 32 stars, 2 open issues); K0lin still stalled at v5.1.1. Why be-nj: narrow OIDC-only surface (`/sso/oidc/*`, admin under `/sso/admin` behind elevation), the client secret is only ever read from an env var or file and never stored in the plugin config, built-in login rate limiter (60/min default), published threat model and hostile-provider e2e tests, SSO accounts refused for password login, existing names refused until linked, release provenance attestations. MaxRink would have needed external denies on its `/sso/OID/Add|Del|Get`, `Unregister`, `Link` and SAML endpoints. Accepted risk: bus factor 1, AI-authored, young project. Revisit if releases stop or a security issue goes unanswered. Plugin auto-update stays on (owner, 2026-12-13): weekly releases may carry security fixes, and a bad release's worst case — password login reopening — is held by the D6 edge denies and the D10 `JellyfinEdgeDenyBypass` alert independently of the plugin. Accepted: Jellyfin's updater checks only the manifest MD5, not the build provenance.
- [decision] D2 Video over the managed towonel edge: ACCEPTED (owner, 2026-12-02) — family traffic is occasional and light, not "heavy or sustained" in the sense of the towonel community guidelines. No self-hosted edge for this item. Revisit only if the edge rate-limits us or the usage pattern changes; supporting the operator via Open Collective `ow-ops` is the courtesy for the shared capacity.
- [decision] D3 Client secret: 1Password `pocket-id-clients` / `jellyfin_client_secret` → ExternalSecret → env var `JELLYFIN_SSO_SECRET` on the jellyfin container, referenced by the plugin as `env:JELLYFIN_SSO_SECRET` (owner, 2026-12-11). Same pattern as pingvin-share-x, mealie, sure. Rejected: manual UI entry (be-nj has no secret field; with another plugin it would land in the plugin XML on the VolSync-backed config PVC, i.e. in the S3 backups) and an ESO-rendered plugin XML (Jellyfin rewrites plugin config on save).
- [decision] D4 Path denies on a separate external-only route (owner, 2026-12-10). Shared rules would also deny the admin APIs on the LAN, where administration runs; R8 checks the denies per route; same pattern as `pocket-id-external`.
- [decision] D5 Hostname: rename `jellyfin.${PUBLIC_DOMAIN}` to the generic `media.${PUBLIC_DOMAIN}` on both gateways; the old name is dropped, not kept as an alias (owner, 2026-12-06). Reason: function-named like the other hosts (`books`, `docs`, `share`), not tied to the software, not a `jellyfin.*` CT-log target.
- [decision] D6 Password login denied at the edge on the external route (owner, 2026-12-10): `/Users/AuthenticateByName`, `/Users/{id}/Authenticate` (still routed in 12.4, `[Obsolete]`), `/Users/ForgotPassword` and `/Users/ForgotPassword/Pin` answer 403 from envoy-external instead of only being rate-limited. The owner extended the set on 2026-12-13 (review) with the password-change routes `/Users/Password` and `/Users/{id}/Password`: family accounts have no Jellyfin password, and a password set remotely would be the first step back to password login. No remote client needs them (Quick Connect and SSO use their own endpoints); defense-in-depth against an SSO-only enforcement regression in the plugin. Break-glass admin stays LAN-only. Amended 2026-12-13 (owner): be-nj v1.12.26 finishes a browser SSO login with `POST /Users/AuthenticateByName` carrying a single-use 90-second secret as the password (`SsoPages.CompleteWebLogin`, called from `GET /sso/oidc/callback/{id}`), so the edge deny makes browser SSO unavailable from the internet. Accepted: remote access is Quick Connect only (the TV and iPad apps; the code is approved on a phone through `/sso/oidc/start/{id}/qc` → `POST /sso/oidc/qc/approve`, which never calls `AuthenticateByName`); browser SSO works on the LAN. Rejected: opening `AuthenticateByName` on the external route (the edge cannot tell the SSO secret from a password).
- [decision] D7 Family access group: new `jellyfin_users`, not the existing `media_users`, which grants the *arr apps (owner, 2026-12-10). Amended 2026-12-16 (owner): a second group `jellyfin_admins` mapped to Jellyfin administrator (paperless/mealie pattern), limited to the `pocket-id` provider; `jellyfin_users` sees all six libraries (owner choice), listed by id.
- [decision] D8 Login rate limit via the BTP `path` client selector (owner, 2026-12-13, from the review): one route-level BTP with a regex `path` selector for `/sso/*` and `/QuickConnect/*`, per-client and shared, sized at 3 × the measured login-flow rate so Quick Connect polling never trips it. Rejected: separate BTPs per named route rule via `sectionName` (works in EG 1.10, but needs split route rules and more objects for the same effect); a `:path` header selector (the dedicated `path` selector is the supported form).
- [decision] D9 Media-host access log without query (owner, 2026-12-13, from the review): on both EnvoyProxy resources the media host logs `x-envoy-origin-path` without the query string through a host-matched second log entry; every other host keeps the full path. Reason: Jellyfin clients carry `ApiKey` tokens in the query (ASP.NET reads the key in any casing), and a gateway-wide strip would blind CrowdSec's query-based scenarios on every host, because its parser takes `http_path` from that field. Cost: query-based log scenarios no longer see the media host; AppSec still inspects the full request. Rejected: gateway-wide strip; regex redaction of one parameter (Envoy has no per-parameter redaction in the formatter); accepting tokens in the log.
- [decision] D10 Detection from the edge logs only (owner, 2026-12-13, from the review): CrowdSec envoy scenarios + three vmalert-logs rules on the envoy-external log; no Jellyfin log acquisition. Reason: after D6 the remote auth failures and throttling all surface as envoy status codes on known paths, while Jellyfin's own auth log sees only the LAN. Lockout and "admin login from outside" alerts are replaced by `JellyfinEdgeDenyBypass`, which fires on the precondition of either.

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
- [evidence] [[jellyfin-family-access-research-gateway-20261213]] — EG 1.10.0 / Envoy 1.40.2 route order, path normalization, rate-limit selectors, access-log matches; Jellyfin 12.4 user routes; CrowdSec envoy parser fields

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
- https://github.com/envoyproxy/gateway/tree/v1.10.0 (internal/gatewayapi/sort.go, internal/gatewayapi/listener.go, api/v1alpha1/ratelimit_types.go, internal/xds/translator/accesslog.go)
- https://github.com/envoyproxy/envoy/blob/v1.40.2/docs/root/configuration/advanced/substitution_formatter.rst
- https://github.com/jellyfin/jellyfin/blob/v12.4/Jellyfin.Api/Controllers/UserController.cs
- https://github.com/crowdsecurity/hub/blob/master/parsers/s01-parse/yanis-kouidri/envoy-logs.yaml
