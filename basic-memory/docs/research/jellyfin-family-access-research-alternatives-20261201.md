---
title: jellyfin-family-access-research-alternatives-20261201
type: research-note
permalink: docs/research/jellyfin-family-access-research-alternatives-20261201
---

# Raw evidence — Identity-aware alternatives (auth proxies, LDAP, Access, mTLS, invite tools, token-gate design)

- [type] research-note
- [captured_at] 2026-12-01
- [source] Verbatim final report of a web-research subagent (WebSearch/WebFetch, primary sources). Model output; items marked UNVERIFIED were not confirmed by the researcher. Verbatim; do not edit the report body.
- [evidence_for] [[jellyfin-family-access]]

---

## Jellyfin 12.4 behind an identity check, with native Tizen and iPad clients: research report (2026-12-01)

### The SSO plugin in your plan has been archived
The original `9p4/jellyfin-plugin-sso` was archived by its owner on 2026-05-12 ("tired of working on this"). See https://github.com/9p4/jellyfin-plugin-sso and https://github.com/orgs/jellyfin/discussions/16470 (comments from 2026-07-14 and 2026-08-11). After that the forks split up. Buco7854 is maintained on a best-effort basis. Flowfin was called dead on 2026-10-02. **K0lin/jellyfin-plugin-sso** is the one the community is gathering around (discussion #16470, 2026-10-18):
- About 208 stars.
- Last commit 2026-09-28, a dependency bump to Jellyfin 12.1.
- Plugin 5.1+ requires Jellyfin 12. Its README says it "only works on the Web UI or clients supporting Quick Connect" (https://github.com/K0lin/jellyfin-plugin-sso).

Jellyfin still has no native OIDC. PR #14729 is blocked on an ASP.NET Core Identity migration (discussion #16470, 2026-05-24). The Authelia Jellyfin guide was updated 2026-09-25 but still pins the archived plugin v4.0.0.3 on Jellyfin 10.10.7 (https://www.authelia.com/integration/openid-connect/clients/jellyfin/). **Your plan still works, but its core component is a single-maintainer fork.** Pin the version and watch it.

Two Jellyfin 12.0 changes matter here (https://gist.github.com/nielsvanvelzen/ea047d9028f676185832e51ffaf12a6f, last active 2026-09-28; https://www.helpnetsecurity.com/2026/09/08/jellyfin-12-0-security-fixes/):
- `X-Emby-Token`, `X-MediaBrowser-Token`, `X-Emby-Authorization` and the `api_key` query parameter were removed.
- Only `Authorization: MediaBrowser Token="…"` and the `ApiKey` query parameter remain.

That simplifies a token gate at the proxy (section 1).

### 1. Auth proxies that understand Jellyfin tokens / Envoy extAuth calling Jellyfin
- **No existing project found** that only lets valid Jellyfin sessions through the proxy. Several searches turned up only generic token plugins such as `loafoe/caddy-token`, which validates its own keys, not Jellyfin's.
- **Pomerium's official guide** (Jellyfin 10.10.7, page dated ©2026) says TV, mobile and Chromecast apps "never perform a browser SSO redirect". It recommends a VPN or a separate public route that "is not identity-protected" (https://www.pomerium.com/docs/guides/jellyfin).
- The **Authelia forward-auth** discussion reports that mobile apps break (https://github.com/authelia/authelia/discussions/8611).
- **Authentik's Jellyfin integration** documents LDAP only and says nothing about native apps (https://integrations.goauthentik.io/media/jellyfin/).
- **Building it yourself with Envoy extAuth is feasible** (details in section 6). It works because the native apps already send a standard header that can be checked, and nothing on the client has to change.

### 2. LDAP plugin route
- Pocket ID is an LDAP **client** that syncs users and groups from LLDAP or AD. It is **not an LDAP server**, so Jellyfin cannot bind against it (https://pocket-id-website.pages.dev/docs/configuration/ldap).
- You would need LLDAP or Authentik's LDAP outpost. The TV and iPad would still type a password into Jellyfin.
- **There is no security gain over local passwords.** It only centralises accounts, adds a component, and puts the password back on the internet-facing login.
- Fragility: users report a Jellyfin update switched the plugin's legacy-auth setting off by default, which broke LDAP and reset its config (discussion #16470, 2026-10-17 and 2026-10-19).
- Not recommended.

### 3. Tunnels with identity
- **Cloudflare Access:**
  - Native clients cannot handle the browser login.
  - Service tokens need the `CF-Access-Client-Id` / `CF-Access-Client-Secret` headers.
  - In March 2025 a Jellyfin moderator said there are "no plans to support custom headers for authorization" in native clients (https://forum.jellyfin.org/t-httpheader?pid=41366).
  - I found no evidence that Streamyfin, Swiftfin or jellyfin-tizen can set custom headers. Infuse users are still asking for it (https://community.firecore.com/t/support-for-custom-headers-to-connect-to-media-server/58481).
  - Cloudflare also says video over Tunnel on Free, Pro and Business plans falls under its video-delivery restrictions (https://developers.cloudflare.com/fundamentals/reference/policies-compliances/delivering-videos-with-cloudflare/).
- **Tailscale Funnel:** public traffic with no visitor identity, "non-configurable bandwidth limits", ports 443, 8443 and 10000 only (https://tailscale.com/kb/1223/funnel, validated 2026-01-20). It gives nothing over your current ingress.

### 4. mTLS / client certificates
Every relevant client has closed the request:
- Swiftfin #736 (2023, closed): https://github.com/jellyfin/Swiftfin/issues/736
- jellyfin-ios #531 (2024-09, not planned): https://github.com/jellyfin/jellyfin-ios/issues/531
- Streamyfin #354 (2025-01, not planned): https://github.com/streamyfin/streamyfin/issues/354
- androidtv #4690 (2025-05, moved to a meta discussion): https://github.com/jellyfin/jellyfin-androidtv/issues/4690

I found nothing for Tizen. **Not viable.**

### 5. Invite and onboarding tools
- **jfa-go** (1.2k stars): invite links limited by time or use count, account expiry (disable or delete), password reset. No OIDC. It states support for Jellyfin 10.11.0 and does not mention 12 (https://github.com/hrfee/jfa-go).
- **Wizarr** (3.3k stars): invites, "time-limited membership", "plug-and-play SSO support*" (https://github.com/wizarrrr/wizarr).
- For 2–3 family members these are lifecycle convenience. They add no protection against access, and they put another public endpoint (the signup page) on the internet. **Low value; skip.**

### Also found: an in-Jellyfin security plugin
**ZL154/JellyfinSecurity** (346 stars, last commit 2026-09-25, v2.7.0) has builds for 10.11 and 12.x (https://github.com/ZL154/JellyfinSecurity). Features:
- TOTP and passkey 2FA, plus OIDC.
- Brute-force IP bans and new-location alerts.
- App passwords for native clients.
- Approval of TV devices from a trusted device.

Caveats from its own README: the device-ID bypass is spoofable (client-chosen ID), and it is off by default. Misconfiguring it can lock you out. Its test counts are inconsistent. It could serve as a second SSO/OIDC provider or as brute-force hardening. It is young, with one author.

### 6. Gateway lets through only requests with a valid Jellyfin token (assessment)
**Design:**
- Use an Envoy Gateway SecurityPolicy with HTTP extAuth on the main HTTPRoute rules. A small authorizer forwards `Authorization` (or the `ApiKey` query value) to Jellyfin `GET /Users/Me` and allows on 200.
- Put the pre-auth endpoints on separate route rules without the policy:
  - `/web/*` static files
  - `/System/Info/Public`
  - `/Branding/*`
  - `/QuickConnect/Initiate|Connect|Enabled`
  - the SSO plugin's `/sso/*` callback paths
  - optionally `/Users/AuthenticateByName` (block it if password login is off)

**Pitfalls:**
- **Query-string tokens.** Streams, HLS playlists and segments, downloads and the `/socket` WebSocket often carry `ApiKey=` in the URL, not a header. The authorizer must accept both. Envoy also has to pass the query string to extAuth.
- **Images** may be fetched without a token, because Jellyfin long had unauthenticated image endpoints (https://github.com/jellyfin/jellyfin/issues/5415; I have not checked its current status). Either allow `/Items/*/Images/*` through, which leaks only artwork, or accept broken posters on some clients.
- **No built-in cache in Envoy Gateway extAuth.** Every HLS segment, every few seconds, becomes a Jellyfin call. That is fine for 3 users, but a short-TTL cache in the authorizer is better.
- **Cast/Chromecast** receivers fetch by URL with `ApiKey`, so it works if query tokens are accepted. DLNA is LAN-only and unaffected.
- **Maturity:** this is your own code with no community reference. It needs tests per client (Tizen, Swiftfin/Streamyfin, Infuse) and re-testing after every Jellyfin update.

**What it buys:** the whole unauthenticated API attack surface (path traversal, setup-wizard and parental-control bugs like those fixed in 12.0) shrinks to the login, Quick Connect and static endpoints. That is real defence in depth on top of the SSO + Quick Connect plan, with no change on the clients.

### Option table
| Pattern | Tizen TV | iPad | Mobile data | What it protects | Maturity | Effort |
|---|---|---|---|---|---|---|
| SSO plugin (K0lin) + Quick Connect, password login off | Yes (Quick Connect) | Yes (web SSO or Quick Connect) | Yes | Credentials: no password, passkey via Pocket ID | Medium: archived upstream, single-maintainer fork | Low |
| + Envoy extAuth token gate (section 6) | Yes, if `ApiKey` query accepted | Yes | Yes | Unauthenticated API surface cut to the login endpoints | DIY, no prior art | Medium |
| JellyfinSecurity plugin (2FA, OIDC, bans) | Partial (device approval / app passwords) | Yes | Yes | Brute force, 2FA | Young, active | Low–Medium |
| LDAP plugin + LLDAP | Yes (password) | Yes (password) | Yes | Account centralisation only | Mature, but brittle on upgrades | Medium |
| Gateway OIDC / Pomerium / Authelia forward-auth | No | Web only | Yes | Full identity, web only | Mature | — (ruled out) |
| Cloudflare Access (+ service token) | No (no custom headers) | No | Yes | Full identity | Mature, but no client support; video ToS risk | — |
| Tailscale Funnel | Yes | Yes | Yes | Nothing (public) | Mature | Low, no value |
| mTLS | No | No | — | Device identity | No client support | — |
| Wizarr / jfa-go | n/a | n/a | n/a | Account lifecycle | Mature | Low, little value |

### Recommendation ranking
1. **Keep the current plan.** Use **K0lin/jellyfin-plugin-sso** (5.1+ for Jellyfin 12), pinned and watched, with Quick Connect and password login disabled. Accept that it is a single-maintainer fork and keep JellyfinSecurity in mind as a fallback OIDC provider.
2. **Add the Envoy extAuth token gate** as defence in depth once ranking 1 is stable. It is the only option I found that puts a check in front of Jellyfin and keeps native clients working. Prototype it in passive mode first by logging denials per client, especially for `ApiKey` query params, images and `/socket`.
3. **Keep the GeoIP, CrowdSec and rate limiting on the login and Quick Connect paths.** Quick Connect `Initiate` is unauthenticated by design, so it is the endpoint those controls most need to cover.
4. Skip LDAP, Cloudflare Access, Funnel, mTLS and the invite tools for this setup.

Uncertainties: I did not verify against the 12.x source which endpoints are anonymous, or whether Tizen and Swiftfin send `ApiKey` or the header on stream URLs. Both need hands-on testing before the gate is enforced.
