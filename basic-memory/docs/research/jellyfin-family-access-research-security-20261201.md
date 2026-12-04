---
title: jellyfin-family-access-research-security-20261201
type: research-note
permalink: docs/research/jellyfin-family-access-research-security-20261201
---

# Raw evidence — Jellyfin public-exposure security: CVE history, unauthenticated endpoints, hardening, CrowdSec, Cloudflare video terms

- [type] research-note
- [captured_at] 2026-12-01
- [source] Verbatim final report of a web-research subagent (WebSearch/WebFetch, primary sources). Model output; items marked UNVERIFIED were not confirmed by the researcher. Verbatim; do not edit the report body.
- [evidence_for] [[jellyfin-family-access]]

---

## Jellyfin 12.4 internet exposure: security research report (as of 2026-12-01)

Most version, severity and advisory facts below come from the GitHub API listing of `jellyfin/jellyfin` security advisories (`gh api repos/jellyfin/jellyfin/security-advisories`, pulled 2026-12-01; web view https://github.com/jellyfin/jellyfin/security/advisories). Forum, Reddit and other community claims are labelled as such.

### 1. Vulnerability history (2021–2026)

| Advisory / CVE | Published | Severity | Affected → fixed | Auth needed |
|---|---|---|---|---|
| GHSA-wg4c / CVE-2021-21402: unauthenticated arbitrary file access | 2021-03-21 | Moderate | ≤10.7.0 → 10.7.1 | **None** (path traversal; per NVD it affected Windows hosts) |
| GHSA-rgjw / CVE-2021-29490: unauthenticated GET through the Remote Image endpoints (SSRF) | 2021-05-05 | Moderate | <10.7.2 → 10.7.3 | **None** |
| GHSA-9p5f / CVE-2023-30626: directory traversal plus file write leading to RCE | 2023-04-23 | Critical | ≥10.8.0 → 10.8.10 | Authenticated |
| GHSA-866x / CVE-2023-49096: FFmpeg codec argument injection | 2023-12-06 | High | ≤10.8.12 → 10.8.13 | Authenticated |
| GHSA-rr9h / CVE-2023-48702: RCE through a custom FFmpeg binary | 2023-12-06 | Moderate | ≤10.8.12 → 10.8.13 | Admin |
| GHSA-vcmh / CVE-2024-43801: SVG upload lets a low-privileged user escalate to admin | 2024-09-02 | Moderate | ≥10.8.0 → 10.9.10 | Low-privileged user |
| GHSA-2c3c / CVE-2025-31499: FFmpeg argument injection (bypass of the 2023 fix) | 2025-04-13 | High | ≤10.10.6 → 10.10.7 | Low-privileged user ("needs valid item ID") |
| GHSA-qcmf / CVE-2025-32012: IP spoofing through X-Forwarded-For lets a remote client pass as LAN and restart the server (DoS) | 2025-04-13 | Moderate | 10.9.0–10.10.6 → 10.10.7 | **None**. The advisory also says spoofing bypasses remote-access restrictions |
| GHSA-rrr6: resource-exhaustion DoS through the Branding endpoint | 2026-03-29 | Low | ≤10.10.7 → 10.11.0 | **None** |
| GHSA-j2hf / CVE-2026-35031: subtitle upload path traversal plus .strm chain → RCE as root | 2026-04-14 | Critical, CVSS 9.9 | <10.11.7 → 10.11.7 | User with subtitle-management permission |
| GHSA-jh22 / CVE-2026-35033: stream-argument injection → SSRF and arbitrary file read | 2026-04-14 | High | <10.11.7 → 10.11.7 | The advisory contradicts itself: it says "potentially allows an unauthenticated remote arbitrary file read", and also that item GUIDs "require an authenticated user to abuse". `/Videos/{id}/stream` has no `[Authorize]` |
| GHSA-8fw7 / CVE-2026-35032: SSRF and file read through the LiveTV M3U tuner | 2026-04-14 | High | <10.11.7 → 10.11.7 | Authenticated |
| GHSA-v2jv / CVE-2026-35034: DoS through very large SyncPlay group names | 2026-04-14 | Moderate | <10.11.7 → 10.11.7 | Authenticated |
| GHSA-wwwm / CVE-2026-48793: FFmpeg injection through an unescaped subtitle path | 2026-06-10 | High | <10.11.10 → 10.11.10 (also fixed in 12.0-RC6) | Authenticated |
| CVE-2026-49247 (ClientLog path traversal), CVE-2026-49246 (MKV attachment name), CVE-2026-49220 (XSS in user management) | 2026-06-10 | Moderate / Low / Moderate | → 10.11.10 / 10.11.10 / 10.11.9 | Authenticated |
| GHSA-6828: virtual-folder path traversal allows deletion or moving of arbitrary directories | 2026-09-22 | Critical, CVSS 9.1 | <12.0 → 12.0 | **Pre-auth only while the startup wizard is incomplete** (`FirstTimeSetupOrElevated`). After setup it needs admin |
| GHSA-cf3c: SVG external references → SSRF and memory exhaustion | 2026-09-22 | High, CVSS 8.1 | <12.0 → 12.0 | Any user (POST `/UserImage`) |
| GHSA-4vx8 (session remote-control access control), GHSA-9x85 (playlist IDOR), GHSA-hw73 (HLS segment path traversal), GHSA-c39p (plugin path traversal) | 2026-09-22 | Moderate / Moderate / Moderate / Low | → 12.0 | Authenticated |

**Open in 12.4, the version you plan to run:** CVE-2026-119549, an SSRF through a gzip-compressed SVG inside a data URI. It bypasses the 12.0 SvgSecurityValidator fix. You upload with an authenticated POST `/UserImage`, and rendering is triggered by an **unauthenticated GET `/UserImage`**. NVD and OpenCVE list it as "through 12.4", CVSS 7.1, published 2026-10-30, with no fix named and no known exploitation (https://app.opencve.io/cve/CVE-2026-119549). I could not confirm a fixed release, so treat it as unpatched.

**Trend.** Most bugs are post-auth. They cluster in FFmpeg argument injection (2023, 2025, 2026 ×2), path traversal, and SVG/image SSRF. The same classes keep coming back as bypasses of earlier fixes. Truly pre-auth bugs are rarer, and they come from the design of anonymous endpoints: Remote Image, Branding, XFF trust, the stream endpoint, the wizard, and now `GET /UserImage`. 2026 was the busiest year by far, with four batches: March, April, June and September.

**Process.** Reports go by email to `security@jellyfin.org`. Only the latest stable release gets security patches. Bugs that need admin privileges count as low priority and are handled in public issues. AI-generated reports are not accepted, and there is no bounty (https://github.com/jellyfin/.github/blob/master/SECURITY.md, read 2026-12-01). Advisories are published together with or after the fixing release. For example, GHSA-wwwm was fixed in 12.0-RC6 on Aug 26 and published Jun 10 against 10.11.10. The 12.0 release notes do not name the GHSAs (Help Net Security, 2026-09-08). Typical patch time cannot be verified because report dates are private.

**12.x specifics** (https://github.com/jellyfin/jellyfin/releases):
- 12.0 (Sep 8) turns legacy authorization off by default, including on existing servers.
- It removes the `/emby/*` and `/mediabrowser/*` route prefixes and `GET /QuickConnect/Initiate`.
- It requires .NET 10, so third-party plugins built for 10.11 no longer load.
- It fixes a misconfiguration that let someone run the setup wizard a second time without signing in.
- 12.1 makes revoking a device log out its existing sessions.

### 2. Unauthenticated endpoints

Issue #5415, "Collection of potential security issues", was opened 2021-03-08 and closed 2025-04-23. It was split into #13982–#13992 and locked (https://github.com/jellyfin/jellyfin/issues/5415). Maintainers decline breaking fixes for client-compatibility reasons. joshuaboniface wrote that unauthenticated streaming by item ID (item IDs are path checksums) has "never actually been seen in the wild". The list of anonymous or weakly protected endpoints:
- Video, audio and HLS streams, subtitles and attachments, if you know the item ID.
- Image endpoints, which let anyone probe whether an image exists.
- The WebSocket.
- `/System/Info/Public`, which leaks server information.
- Branding and the splash screen.
- `GET /Users/{id}`, which exposes the user's configuration, auth provider, last login and failed-login counters (in 12.x it requires `IgnoreParentalControl`).
- `/Users/Public`.

#13982 (any authenticated user can read another user's data by ID) is still **open**.

The 12.x source (master `UserController.cs`, read 2026-12-01) has no `[Authorize]` on `/Users/Public`, `AuthenticateByName`, `AuthenticateWithQuickConnect`, `ForgotPassword`, `ForgotPassword/Pin`, or the **obsolete `POST /Users/{userId}/Authenticate?pw=`**. `/Users/Public` hides users who are hidden or disabled, and, when the request comes from a remote IP, users who lack remote access. The Startup controller is guarded by `FirstTimeSetupOrElevated`.

**Which endpoints clients need, and which you can block.** I found no authoritative community block list; the categories below are my synthesis from the source above.
- **Keep:** `/System/Info/Public`, `/Users/AuthenticateByName` (unless you go SSO-only), `/Users/AuthenticateWithQuickConnect`, `/QuickConnect/*`, `/socket`, `/Items/*/Images/*`, `/Videos/*`, `/Audio/*`, the stream and subtitle paths, `/Branding/*`, and `/web/` (needed for the SSO web flow).
- **Safe to block externally:** `/Startup/*`, `/Users/{id}/Authenticate` (the legacy `pw`-in-query path, which also leaks the password into logs), `/Users/ForgotPassword*`, `/metrics` (the docs say to keep it internal), `/System/Logs*`, `/ClientLog/*`, `/Users/Public` (native TVs fall back to manual or Quick Connect sign-in; this is my inference, so test it), `/Dlna`, and `/Plugins/*/Configuration`.
- **Admin paths:** blocking `/Library/VirtualFolders*`, `/Plugins*`, `/Packages*`, `/Repositories*`, `/System/Configuration*`, `/Users/New` and `/Auth/Keys` from the internet is possible, but it means administering only from the LAN.
- **Your choice:** blocking `POST /UserImage` from external clients would close the upload half of CVE-2026-119549.

### 3. Official hardening guidance

- **Exposure:** opening a port directly is "not recommended". Terminate TLS at a reverse proxy (https://jellyfin.org/docs/general/post-install/networking/).
- **Known Proxies:** "External access settings through a reverse proxy will only work if known proxies are set up correctly." Jellyfin "will discard all forwarded-for headers that do not originate from a known Proxy" (https://jellyfin.org/docs/general/post-install/networking/reverse-proxy/). Since 10.10.7, XFF is not trusted at all when the Trusted Proxies field is empty (GHSA-qcmf).
  - In the source, `ForwardLimit = null` when known proxies are set, so the client IP is taken as the rightmost untrusted entry. Envoy's appended XFF is therefore safe, provided Envoy itself sees the real client IP.
- **Per-user remote access:** "Allow remote connections to this server", plus the server's Remote IP filter, allow/block mode and LAN networks ("considered on local network when enforcing bandwidth and remote access restrictions") (jellyfin-web `en-us.json`). All of these depend on correct client-IP detection.
- **Lockout:** `LoginAttemptsBeforeLockout`. When reached, the account is set to `IsDisabled`. `-1` means no lockout, and `0` maps to 3 (master `UserManager.cs`). The per-role defaults are **UNVERIFIED**, so set the value explicitly.
- **IP banning:** Jellyfin has no built-in IP ban (fail2ban or CrowdSec is the documented route).
- **Logs:** the reverse-proxy docs warn that `api_key` appears in URLs and logs.
- **10.11/12.x changes:** the docs do not mention any change to these settings. The only relevant change is the XFF default from 10.10.7.

### 4. Brute-force detection

- **CrowdSec hub, `LePresidente/jellyfin` collection** (verified through the GitHub API, 2026-12-01). It contains:
  - The parser `LePresidente/jellyfin-logs`. Its grok matches `Authentication request for <user> has been denied (IP: <ip>)`, with or without quotes and with an optional timestamp. It was last fixed 2023-05 and gained syslog support 2023-07.
  - The whitelist `crowdsecurity/jellyfin-whitelist`, which suppresses 403 on POST `/Sessions/Playing/Progress` and 404 on image thumbnails from Roku and Swiftfin.
  - The scenario `jellyfin-bf`: capacity 5, leakspeed 20s, grouped by IP. The hub also has a `jellyfin-bf_user-enum` variant (distinct users, leakspeed 1m).
- **Works with 12.x:** the exact log string is still emitted by master `UserManager.cs`. I have not tested the console/stdout prefix format in Kubernetes, but the grok's timestamp is optional.
  - **Caveat:** failed SSO, OIDC or Quick Connect logins do not produce this line.
- **fail2ban:** official filter `^.*Authentication request for .* has been denied \(IP: "<ADDR>"\)\.`. It needs log level Info and correct Known Proxies (https://jellyfin.org/docs/general/post-install/networking/advanced/fail2ban/).
- **CrowdSec AppSec:** there are **no Jellyfin-specific virtual patches**. A code search of `crowdsecurity/hub` for "jellyfin" returned only the parser, scenario and whitelist, and the hub UI search found no rule. The generic CRS and vpatch rules may catch some traversal or injection payloads, but that is unverified.

### 5. Cloudflare terms on video (confirms your earlier decision)

- **Current terms:** the Service-Specific Terms (Application Services), last updated **2026-09-28**, say: "Unless you are an Enterprise customer, Cloudflare offers specific Paid Services… that you must use in order to serve video and other large files via the CDN… reserves the right to disable or limit your access… if you use or are suspected of using the CDN without such Paid Services to serve video" (https://www.cloudflare.com/service-specific-terms-application-services/). Tunnel is not named.
- **2023 rewrite:** the blog post of 2023-05-16 says the restriction "only applies to use of our CDN" (https://blog.cloudflare.com/updated-tos/).
- **Why Tunnel is covered:** a proxied Tunnel hostname is served through the CDN reverse proxy, so it falls under these terms. This is my inference.
- **Contrary claim (UNVERIFIED):** a Cloudflare community thread (#816217) reportedly has staff saying uncached Tunnel use is fine. It returned 403, so I could not read it.
- **Enforcement:** reports are anecdotal (throttling rather than suspension, per lumadock.com and instatunnel). I found no primary report of an account suspended specifically for Jellyfin over Tunnel.
- **Conclusion:** avoiding Tunnel for video stays the correct decision.

### 6. Community consensus (forums and blogs, 2024–2026)

- **The usual split:** a VPN or Tailscale for your own devices, and an HTTPS reverse proxy for family smart TVs, which cannot run a VPN client (Jellyfin forum thread on remote access with Caddy/DuckDNS vs Tailscale; natchecker.com; zimaspace.com, 2026). Never forward 8096 directly. I found no Reddit primary threads.
- **SSO plugin status (important):**
  - 9p4/jellyfin-plugin-sso was **archived on 2026-05-12** and, by its own README, is "100% alpha".
  - 10.11 builds do not load on 12.x.
  - Community forks exist: K0lin (called "most promising" in jellyfin/discussions #16470, last comment 2026-11-05), kernicek (supports 12.0, release candidate, has an "SSO-only login mode" that disables password login except for a break-glass admin), and Buco7854.
  - One fork warns that **accounts created by 9p4 can be signed into with an empty password** on 12.x.
  - Username-collision account takeover is a known risk of auto-provisioning.
  - Jellyfin itself has no native OIDC.
- **Compromises:** I found no reported compromise or campaign against exposed Jellyfin servers. CVE-2026-35031 has a public PoC (github.com/keraattin/CVE-2026-35031), but no in-the-wild exploitation is reported. Shodan indexes Jellyfin servers, and credential stuffing is generic (blog.zolty.systems, 2026-03-28).

### Prioritized hardening checklist

**P0: before exposure**
1. Run the latest 12.x and patch quickly. Only the latest stable release gets security fixes. Watch for a fix for CVE-2026-119549 (subscribe to the repository's GHSA feed).
2. Get the real client IP to Jellyfin:
   - Make Envoy see the true source. Use a Cilium LB service with `externalTrafficPolicy: Local` or DSR, and make sure the router does not SNAT.
   - Set Jellyfin **Known Proxies** to the Envoy pod CIDR only.
   - Set **LAN networks** explicitly.
   - Verify that the IP in the "denied" log lines is the public client IP.
   Without this, per-user remote access, lockout logs and CrowdSec are all blind.
3. Gateway path denies on the external listener: `/Startup`, `/Users/*/Authenticate` (legacy `pw`), `/Users/ForgotPassword*`, `/metrics`, `/System/Logs*`, `/ClientLog`, and the admin APIs (`/Library/VirtualFolders*`, `/Plugins*`, `/Packages*`, `/Repositories*`, `/System/Configuration*`, `/Auth/Keys*`, `/Users/New`). Optionally also `/Users/Public` and `POST /UserImage`. Test every client: TV, Android, iOS and web.
4. SSO:
   - Use a maintained 12.x fork, not 9p4.
   - Enable SSO-only login if available, keeping one LAN-only break-glass admin.
   - Turn off auto-provisioning or bind identities to `sub`.
   - Re-check any accounts created by 9p4 for empty passwords.
   - Keep Quick Connect enabled for TVs.
5. Account hygiene:
   - Admin accounts get "Allow remote connections" turned off.
   - Family accounts are non-admin, with no subtitle management or upload rights, no content deletion, and no LiveTV management (which closes the post-auth RCE classes).
   - Set `LoginAttemptsBeforeLockout` explicitly (3–5).
   - Hide users from the login screen.

**P1: detection**
6. Install the CrowdSec `LePresidente/jellyfin` collection on Jellyfin's stdout. Feed Envoy access logs through the HTTP scenarios, using the jellyfin-whitelist to cut false positives. Rate-limit `/Users/AuthenticateByName`, `/QuickConnect/*` and the SSO callback more tightly than the general limit.
7. Strip or censor `api_key` and `ApiKey` from Envoy access logs.
8. Alert on `UserLockedOut` events, on admin logins from non-LAN IPs, and on new devices.

**P2: blast radius**
9. Container hardening: non-root, read-only root filesystem except `/config` and cache, media mounted read-only, and an egress `CiliumNetworkPolicy` that denies RFC1918 and metadata addresses except what is needed. This limits SSRF (CVE-2026-119549 and the history of SVG and M3U SSRF bugs).
10. Keep the HU-only GeoIP allow, CrowdSec AppSec and the per-client rate limits.

### Residual risk

Pre-auth exposure cannot reach zero. Clients need anonymous stream, image, branding and system-info endpoints, and the maintainers will not fix the item-ID streaming design. The project averages several High or Critical advisories a year, mostly post-auth, so a single compromised or malicious family account (or a stolen token) is the main path to serious impact: file read, SSRF, and historically RCE. One known SSRF is open in 12.4. CrowdSec AppSec has no Jellyfin virtual patches, and the SSO layer is community-maintained, forked code. With the controls above, the realistic residual risk is moderate and mostly opportunistic: scanning, leaks of item metadata or IDs, DoS, and credential attacks. Tailscale for the owner's own devices plus restricted family accounts lowers it further.
