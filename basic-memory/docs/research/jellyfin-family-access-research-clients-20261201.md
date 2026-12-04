---
title: jellyfin-family-access-research-clients-20261201
type: research-note
permalink: docs/research/jellyfin-family-access-research-clients-20261201
---

# Raw evidence — Client compatibility (Samsung Tizen, iPad apps) and Quick Connect mechanics

- [type] research-note
- [captured_at] 2026-12-01
- [source] Verbatim final report of a web-research subagent (WebSearch/WebFetch, primary sources). Model output; items marked UNVERIFIED were not confirmed by the researcher. Verbatim; do not edit the report body.
- [evidence_for] [[jellyfin-family-access]]

---

## Jellyfin 12.4 public exposure: client compatibility report (researched 2026-12-01)

**Bottom line:** Quick Connect is a workable login path for everything except Infuse. Two things can break the plan:
1. **The Samsung store app (1.1.0, January 2026) is stale against 12.x.** With legacy auth off (the 12.x default), remote control and fullscreen photos fail. The only workaround is turning `EnableLegacyAuthorization` back on.
2. **The original 9p4 SSO plugin is archived and does not target 12.x.** You need the K0lin fork, v5.1.x.

Server version context: 12.4 is a bug-fix release from about 2026-10-26 ([releasebot](https://releasebot.io/updates/jellyfin/jellyfin-server)). The 12.x line dropped the "10." prefix: 12.0 is what would have been 10.12 ([jellyfin.org 12.0 post, 2026-09-07](https://jellyfin.org/posts/jellyfin-release-12.0/)).

### Compatibility table

| Device / app | Quick Connect | SSO (Pocket ID passkey) | Jellyfin 12.x | Install | Notes |
|---|---|---|---|---|---|
| Samsung Tizen, official app 1.1.0 | Yes. Bundled jellyfin-web 10.10/10.11 login code calls `POST /QuickConnect/Initiate`. Tizen is not in the official docs' client list (inferred from code). | No. UNVERIFIED in practice; there is no supported path. | **Partial.** Sign-in and playback work. Remote control and photos are broken unless legacy auth is on. | Store: only 2021+/Tizen 6+ models, and not all of them. Otherwise sideload. | Hungary availability UNVERIFIED. Many EU users report it missing. |
| Jellyfin for iOS (Jellyfin Mobile 1.8.0) | Yes (docs) | Web view. SSO button crash reported. Passkeys for a third-party site are blocked in WKWebView (inferred). | Yes. 1.8.0.5 fixed 12.0 issues. | App Store HU, free | Open bug: iOS 27 keyboard freeze, Quick Connect works around it |
| Swiftfin 1.7.1 | Yes (docs) | No (native login only) | Yes. Built against the 12.0 SDK. | App Store HU, free | Actively maintained |
| Streamyfin 0.55.2 | Yes | Coming: "Log in with SSO / Passkey" via the in-app browser plus Quick Connect. **Merged 2026-11-30, not released yet.** | Yes. 12.0 download bug fixed. | App Store HU, free | Most SSO-friendly once released |
| Infuse 8.5.11 | **No** | No | Yes. 8.5.6 fixed a 12.1 login crash. | App Store HU (subscription for Pro) | Needs a password, which conflicts with "password login off" |

### 1. Samsung Tizen

- **Store launch.** Maintainer anthonylavado, 2026-02-01: "It's not all models that are eligible yet, just some" ([#222](https://github.com/jellyfin/jellyfin-tizen/issues/222)). On 2025-11-22 he wrote: "Samsung closed publishing to 2020 and older model TVs as of March 2025, so anything older than 2021 and below Tizen 6.0 would need to use a side loaded build." Store appId is 3202007021208.
- **Country gaps.** Users report it missing in the UK and EU (2026-07-23), Sweden on a 2021 model (2026-08-21), Germany (2026-10-12), Czech Republic (2026-11-14) ([#420](https://github.com/jellyfin/jellyfin-tizen/issues/420)), Switzerland and the US on 2022 models ([#411](https://github.com/jellyfin/jellyfin-tizen/issues/411)), Canada ([#421](https://github.com/jellyfin/jellyfin-tizen/issues/421)) and India ([#427](https://github.com/jellyfin/jellyfin-tizen/issues/427)). Samsung support's reply (2026-12-01): "We are unable to provide information on why the app is currently unavailable for your TV model." **Hungary: UNVERIFIED.** Search the TV's store on the actual set.
- **Sideloading.** The README covers Developer Mode plus Tizen Studio ([repo](https://github.com/jellyfin/jellyfin-tizen)). Community routes: [jeppevinkel/jellyfin-tizen-builds](https://github.com/jeppevinkel/jellyfin-tizen-builds), jellyfin2samsung, Apps2Samsung and TizenBrew (#411, #420, #390). Developer Mode does not open on some 2021 AU7000 sets (#420).
- **Latest version.** The store build is 1.1.0 from January 2026 ([#440](https://github.com/jellyfin/jellyfin-tizen/issues/440), 2026-11-21). The repo publishes no GitHub releases.
- **12.x breakage** ([#441](https://github.com/jellyfin/jellyfin-tizen/issues/441), 2026-11-22, tested on a 12.4.0 server with the store 1.1.0 app on a Tizen 9 TV):
  - The bundled web opens its WebSocket with legacy `api_key`, so the server logs `"Token is required" ... /socket`.
  - Remote control dies; playback still works.
  - Same root cause: fullscreen photos fail ([#432](https://github.com/jellyfin/jellyfin-tizen/issues/432), 12.0, S90D).
  - TV clients at 10.8.z or older cannot sign in at all ([#412](https://github.com/jellyfin/jellyfin-tizen/issues/412) comment).
  - Workaround: `EnableLegacyAuthorization=true`. A fix PR ([#446](https://github.com/jellyfin/jellyfin-tizen/pull/446), built on jellyfin-web 12.4) has been open since 2026-11-29. A store update needs Samsung re-verification (#222).
- **SSO on the TV.** No source documents it. Expect it not to work: the TV has no platform passkey authenticator. Use Quick Connect.
- **HTTPS / reverse proxy:**
  - TLS failures in the tracker are only on Tizen 2.3/2.4 (2015–16 sets): [#119](https://github.com/jellyfin/jellyfin-tizen/issues/119) "Unacceptable TLS certificate", [#161](https://github.com/jellyfin/jellyfin-tizen/issues/161) "SSL handshake failed". No such reports for Tizen 6+.
  - Let's Encrypt now issues from the "Gen Y" hierarchy. The default chain is `EE ← YR2 ← Root YR ← ISRG Root X1`, 4 certificates deep ([LE](https://letsencrypt.org/2025/11/24/gen-y-hierarchy.html); [forum](https://community.letsencrypt.org/t/generation-y-rollout-any-acme-profile-or-any-preferred-chain-combination-still-offering-the-shorter-x1-anchored-chain/247841), 2026-06). It still anchors on X1, so it should be fine on 2021+ TVs (UNVERIFIED on a real TV).
  - **A server Base URL (e.g. `/jellyfin`) broke the Tizen app's connection** ([#390](https://github.com/jellyfin/jellyfin-tizen/issues/390), 2026-02-07). Serve Jellyfin at the root of its hostname.
  - Remote playback failing behind a proxy: [#401](https://github.com/jellyfin/jellyfin-tizen/issues/401), open.
- **Codecs that force transcoding:**
  - AV1 transcodes to HEVC ([#393](https://github.com/jellyfin/jellyfin-tizen/issues/393)).
  - Dolby Vision with HDR10 fallback sometimes ends up as SDR ([#394](https://github.com/jellyfin/jellyfin-tizen/issues/394)).
  - Opus/ogg direct-play profiles are wrong ([PR #431](https://github.com/jellyfin/jellyfin-tizen/pull/431)).
  - Audio downmixed to AAC 2.0 was fixed by setting eARC to auto (#393).
  - Playback hangs on Tizen 9 ([#424](https://github.com/jellyfin/jellyfin-tizen/issues/424)).
  - 12.0 notes "anamorphic video direct play on Tizen."
  - Samsung DTS support history: UNVERIFIED.

### 2. iPad clients

- **Hungarian App Store.** Checked with the iTunes lookup API (`country=hu`, 2026-12-01). All four apps are listed:

  | App | Version | Released | Minimum iOS |
  |---|---|---|---|
  | Jellyfin Mobile | 1.8.0 | 2026-08-15 | 12.4 |
  | Swiftfin | 1.7.1 | 2026-11-16 | 18.6 |
  | Streamyfin | 0.55.2 | 2026-10-09 | 16.4 |
  | Infuse | 8.5.11 | 2026-11-23 | 18.0 |

- **Quick Connect.** Docs list iOS and Swiftfin as able to log in with Quick Connect *and* authorize other devices ([docs](https://jellyfin.org/docs/general/server/quick-connect)).
- **Jellyfin for iOS:**
  - A web wrapper that loads the server's web UI ([README](https://github.com/jellyfin/jellyfin-ios)).
  - v1.8.0.5 (2026-08-14) includes "Fix download support for Jellyfin v12" ([release](https://github.com/jellyfin/jellyfin-ios/releases/tag/v1.8.0.5)).
  - An SSO login button crashes the app, and the maintainer said "Jellyfin in general provides no official support for this" ([#783](https://github.com/jellyfin/jellyfin-ios/issues/783), 2026-01).
  - Passkeys: WKWebView only allows WebAuthn when the relying-party ID is one of the app's associated domains. Third-party sites need ASWebAuthenticationSession or SFSafariViewController ([Apple forum](https://developer.apple.com/forums/thread/726943); [passkeys.dev](https://passkeys.dev/docs/reference/ios)). So a Pocket ID passkey inside this app is expected to fail (inferred, UNVERIFIED).
  - Open bug: iOS 27 keyboard freeze on 12.4 ("I can sign in using Quick Connect") ([#861](https://github.com/jellyfin/jellyfin-ios/issues/861), 2026-11-18).
- **Swiftfin:**
  - Quick Connect "switching apps" bug fixed via the SDK ([#2191](https://github.com/jellyfin/Swiftfin/issues/2191)).
  - On 12.x a maintainer said "there are just features built for 12.0" ([#2260](https://github.com/jellyfin/Swiftfin/issues/2260), 2026-08-30).
  - No SSO or OIDC issues or features found.
- **Streamyfin:**
  - The SSO/passkey feature is [PR #2565](https://github.com/streamyfin/streamyfin/pull/2565), merged into `develop` on 2026-11-30. It opens the server's Quick Connect page in the in-app browser with the code filled in. The user signs in (SSO or passkey) and taps Authorize; on iOS "the browser closes by itself."
  - The PR describes the K0lin plugin as "the most used / future proof." It is not in 0.55.2.
  - 0.55.0 added Quick Connect sign-in for Seerr and custom auth headers for reverse proxies ([release](https://github.com/streamyfin/streamyfin/releases/tag/v0.55.0)).
- **Infuse:**
  - No Quick Connect. The request thread has run since 2024-05-13, latest post 2026-09-05, with no Firecore reply ([forum](https://community.firecore.com/t/add-jellyfin-quickconnect-login-feature/49024)).
  - 8.5.6 fixed a Jellyfin 12.1 login crash ([forum](https://community.firecore.com/t/login-crash-when-forcing-low-quality-remotely-jellyfin-12-1/60791), 2026-09-30).

### 3. Quick Connect mechanics (server source, [QuickConnectManager.cs](https://github.com/jellyfin/jellyfin/blob/master/Emby.Server.Implementations/QuickConnect/QuickConnectManager.cs) and [QuickConnectController.cs](https://github.com/jellyfin/jellyfin/blob/master/Jellyfin.Api/Controllers/QuickConnectController.cs), master)

- **The code** is 6 decimal digits (`CodeLength = 6`) from a CSPRNG. That is about 900k values, roughly 20 bits.
- **The polling secret** is 32 random bytes, hex-encoded.
- **Expiry:** pending requests expire after 10 minutes. Once authorized, expiry is reset to +1 minute.
- **Initiating** (`POST /QuickConnect/Initiate`) needs no login, only client and device headers.
- **Authorizing** (`POST /QuickConnect/Authorize`, marked `[Authorize]`) requires an already-logged-in session. A non-admin can only authorize as themselves; an admin can pass `userId` to authorize as any user.
- **No password check.** Authorization calls `AuthenticateDirect` without checking a password. So SSO-only users can authorize from a web session started through SSO; the 9p4 README even says SSO works "only on the Web UI or clients supporting Quick Connect" ([README](https://github.com/9p4/jellyfin-plugin-sso)).
- **No rate limiting or lockout** exists in this code path.
- **Server setting:** "Enable Quick Connect on this server" (Dashboard > General). It is on by default.
- **Security record:** no Quick Connect advisory among the [GHSAs](https://github.com/jellyfin/jellyfin/security/advisories), as of 2026-12-01.
- **Main abuse risk:** social engineering. If someone gets a family member to authorize their code, they get a session.
- **12.0 change:** `GET /QuickConnect/Initiate` was removed, and clients "need to switch to POST" (12.0 post). Changes in 10.9 and 10.10: UNVERIFIED.

### 4. 12.x changes that break clients

- **Legacy auth:** "Deprecated authorization mechanisms are now disabled by default", including on existing servers.
- **Removed paths and fields:** `/emby/` and `/mediabrowser/` are gone, `EasyPassword` is gone, `UserDto.HasPassword` is obsolete, and "Very old third-party clients will stop working" (12.0 post; [HelpNetSecurity](https://www.helpnetsecurity.com/2026/09/08/jellyfin-12-0-security-fixes-arrive-alongside-the-removal-of-legacy-client-logins/), 2026-09-08).
- **What still works:** the `Authorization: MediaBrowser …` header and the `ApiKey` query parameter.
- **What is not accepted:** `api_key`, `X-Emby-Token`, `X-MediaBrowser-Token` and `X-Emby-Authorization` ([nielsvanvelzen gist](https://gist.github.com/nielsvanvelzen/ea047d9028f676185832e51ffaf12a6f), updated 2026-09-28).
- **Full removal is planned.** Maintainer, 2026-01-06: "With 10.12 we'll make the opt-in an opt-out and in 10.13 we'll remove it entirely" ([#15962](https://github.com/jellyfin/jellyfin/issues/15962)). So `EnableLegacyAuthorization` is a temporary escape hatch.
- **SSO plugin:**
  - 9p4 is archived ("tired of working on this"; last release v4.0.0.4, which targets 10.11).
  - [K0lin fork v5.1.0](https://github.com/K0lin/jellyfin-plugin-sso/releases/tag/v5.1.0) (2026-09-09) requires 12.0 or newer and fixes account linking under the modern auth header.
  - It also closes a hole: "Jellyfin accepts the empty password on the ordinary login form for any account that has no stored password". It now seals SSO accounts with a random 64-byte password.

### Risks and open questions

1. **Tizen trade-off.** Either keep legacy auth off and accept broken remote control and photos, or turn legacy auth on (a weaker auth surface, tokens in query strings). The fix depends on PR #446 plus Samsung re-verification; the timeline is unknown.
2. **Tizen store availability in Hungary** and on your specific TV model and year is UNVERIFIED. Have a sideload fallback ready. Some TVs block Developer Mode.
3. **Avoid a Base URL;** keep Jellyfin at the root of its hostname for Tizen.
4. **Infuse cannot work without a password.** Steer iPad users to Swiftfin or Streamyfin.
5. **Passkey SSO inside the Jellyfin iOS web view** is expected to fail (inferred). Users should use Quick Connect, or Streamyfin once the PR #2565 release ships.
6. **"Password login disabled entirely" has no native server switch** (none found). It relies on K0lin's random-password sealing. Verify that no SSO-linked account is left with an empty password.
7. **No rate limiting** on Quick Connect or on login. Consider rate limits at Envoy on `/QuickConnect/*` and `/Users/AuthenticateByName`.
8. **Audit any other third-party clients** (Seerr, Yatse and the like) against the legacy-auth removal.
9. **Let's Encrypt Gen Y 4-certificate chain** has not been tested on a Tizen 6/7 set (UNVERIFIED).
