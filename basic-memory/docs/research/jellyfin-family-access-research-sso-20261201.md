---
title: jellyfin-family-access-research-sso-20261201
type: research-note
permalink: docs/research/jellyfin-family-access-research-sso-20261201
---

# Raw evidence — SSO plugin landscape, password-login enforcement, Pocket ID fit

- [type] research-note
- [captured_at] 2026-12-01
- [source] Verbatim final report of a web-research subagent (WebSearch/WebFetch, primary sources). Model output; items marked UNVERIFIED were not confirmed by the researcher. Verbatim; do not edit the report body.
- [evidence_for] [[jellyfin-family-access]]

---

# Report: Jellyfin 12.4, SSO plugin, Quick Connect, and turning off password login (researched 2026-12-01)

Method: I read GitHub repos, manifests, release notes, the GitHub API and Pocket ID docs. Dates are GitHub publish timestamps. Nothing in the repo was modified.

## 1. The SSO plugin and its forks, and Jellyfin 12 support

**9p4/jellyfin-plugin-sso (the original) is archived and dead.**
- Archived 2026-05-12. The owner is "tired of working on this after all the years" (https://github.com/9p4/jellyfin-plugin-sso).
- Last release v4.0.0.4 (2026-03-20), targetAbi 10.11.0.0. That release was a "critical security fix for SAML" plus "invalidate state immediately after auth" (#343).
- There is no Jellyfin 12 build. **Do not use it on 12.x.**

**Jellyfin 12 broke all existing plugins.** The 12.0 release notes (https://github.com/jellyfin/jellyfin/releases/tag/v12.0, 2026-09-08) say:
- "The server now targets .NET 10. Plugins have to be retargeted and rebuilt."
- "`IAuthenticationProvider.HasPassword` has been removed"
- "Legacy authorization is now disabled by default". K0lin's notes say this broke the SSO account-linking flow, which returned 401 until fixed in v5.1.0.

12.1–12.4 changed no ABI. 12.4 (2026-10-26) only updates .NET to 10.0.14.

Forks that target Jellyfin 12 (all use targetAbi 12.0.0.0, which is a minimum, so 12.0–12.4 are covered):

| Plugin | Latest | Activity (as of 2026-12-01) | Notes |
|---|---|---|---|
| **K0lin/jellyfin-plugin-sso** | v5.1.1, 2026-09-09 | 208★. Last human merge 2026-09-14, after that only Renovate. About 20 open issues/PRs since late Sept with no maintainer replies | Widely seen as the "active fork", but it appears stalled. README: ">= 5.1 requires Jellyfin >= 12.0". Lists Pocket ID as a tested provider |
| **MaxRink/jellyfin-plugin-sso** | v6.4.0.0, 2026-11-24 | 32★, 2 open issues. Very active | Merges fixes from K0lin, AlexBocken, derSoerrn95, vanutp and others. "e2e login test against Jellyfin 12.4 passed". MaxRink also wrote the rejected core OIDC PR (see Q2) |
| **be-nj/jellyfin-sso** | v1.12.26, 2026-11-26 | 6★. Very active, one author | A rewrite, not a fork. OIDC only, PKCE public client. Self-declared "204 of 246 commits" written by AI, "no person outside has read it". Tests weekly against every 12.x |
| Buco7854/jellyfin-plugin-sso | v5.0.0.3, 2026-10-07 | 65★ | Jellyfin 12 since v5.0.0.0 (2026-09-08) |
| danbro96 / voc0der / AlexBocken / teekennedy (zytoc, kernicek) / omeliorator | various | small or personal | Not recommended for production |

**Caveat on plugin IDs.** K0lin uses the same GUID as 9p4; be-nj uses a different one. Running two SSO plugins side by side can break sign-in (UNVERIFIED beyond search snippets). The be-nj README says Jellyfin 12 still loads 9p4's 4.0.0.4 and that its accounts accept an empty password (search snippet only; the doc page itself is UNVERIFIED).

## 2. Native OIDC in Jellyfin core

**There is none in 12.0–12.4.**
- The 12.x release notes mention no OIDC or SSO.
- Core PR jellyfin/jellyfin#17271 "Add native OpenID Connect authentication" (MaxRink) was **closed unmerged on 2026-10-02**. Maintainer crobibero: "we are not ready for OIDC as we have much work to do on the auth system before we can look into OIDC."
- Follow-up design discussion: jellyfin-meta#157. Feature request: https://github.com/orgs/jellyfin/discussions/16470.
- No timeline exists, so SSO stays plugin-only.

## 3. Can password login be disabled?

**Jellyfin core has no global or per-user "disable password" switch.**
- Each user has an authentication provider, and `/Users/AuthenticateByName` calls that provider.
- The only native controls are disabling the user, or assigning a provider that rejects passwords.
- `UserDto.HasPassword` is now obsolete (12.0 notes).

**The 9p4 code is weak here.** New users get `user.AuthenticationProviderId = GetType().FullName` (the controller type, not a real provider) and a random 64-byte password hash (SSOController.cs ~L902–904).
- Buco7854 v4.0.0.6 (2026-06-10): "a timing quirk was the only thing preventing a passwordless account in the database."
- K0lin v5.1.0 (2026-09-09): "Jellyfin accepts the **empty password** on the ordinary login form for any account that has no stored password, so accounts created or linked through SSO were reachable with just the username." It fixed this by sealing such accounts with a CSPRNG password at provisioning, at login and at startup.

**How each Jellyfin 12 fork enforces it on the server** (this is real enforcement, not just hiding the login form):
- **MaxRink 6.1.0.0+, "SSO-Only Login" (`enforceSsoOnly`)**: linked accounts "are moved to an authentication provider that rejects every password". There is an exemption list (`ssoOnlyExemptUsernames`), and accounts with no SSO link keep their password. v6.3.0.0 also seals passwordless linked accounts.
- **be-nj**: "An SSO user can no longer sign in with a Jellyfin password — unless you exclude that account from the sync". It also says "Keep one local administrator with a password".
- **K0lin 5.1.x**: seals accounts with an unguessable random password. That makes password login practically unusable, but I found no switch that rejects password login outright.

**The login form itself stays visible.** It is a jellyfin-web page and can only be hidden with CSS or branding. Hiding it is cosmetic; real enforcement comes from the provider swap.

**One local admin with a password always remains as break-glass.** "No password login at all" therefore really means none for the family accounts.

## 4. SSO plus Quick Connect

**Quick Connect is the supported path for native apps in every fork.**
- Basic flow (K0lin, MaxRink): the TV shows a code, the user signs in to web via SSO, then approves the code in Quick Connect settings.
- MaxRink: `/sso/OID/start/<provider>?qc=CODE` carries the code through the login and lands on the confirmation page. "A Quick Connect code still takes priority" over returnUrl.
- be-nj: `https://<jf>/sso/oidc/start/qc?code=<code>`. It shows the code again before approving, against link phishing. Revoking a link also cancels Quick Connect approvals not yet clicked.

**Client support, as listed in the be-nj README** (✔ means tested by hand):
- Samsung (Tizen) and Swiftfin are listed under Quick Connect, but not hand-tested ("read from the clients' own sources").
- Jellyfin for Android shows the SSO button inside the app.
- MaxRink: native Android and Expo-based iOS apps work in-app since 5.0.0.0.

**Known issues:**
- 12.0 removed `GET /QuickConnect/Initiate`. Old client builds that use GET may fail; I could not verify which current Tizen or Swiftfin builds are affected (UNVERIFIED).
- K0lin #79 (open): Android callback hangs on "Logging in…".
- Quick Connect must be enabled on the server (Dashboard → General).

## 5. Pocket ID and Jellyfin

**Pocket ID's own guide is outdated.** https://pocket-id.org/docs/client-examples/jellyfin was "Written for Jellyfin v10.11.2 and SSO-Auth-Plugin v4.0.0.2", targets the archived plugin, and does not mention PKCE. It does say:
- Redirect URI `https://jellyfin.example.com/sso/OID/redirect/<PROVIDER>`, where the name must match the plugin's provider name.
- Groups `jellyfin_admins` and `jellyfin_users`, restricted on the client's Access tab.
- Role Claim `groups`, extra scope `groups`, Admin Roles `jellyfin_admins`.
- Login must start at `/sso/OID/start/<PROVIDER>`.
- "this integration will only work in a browser". Apps only support Quick Connect.

**K0lin providers.md (Pocket ID section)**:
- Same callback.
- "(optional) Enable PKCE if Jellyfin is an https endpoint".
- `RoleClaim: groups`, `AdminRoles`, `Roles`, and `AvatarUrlFormat: @{picture}`.
- Per-folder access via `EnableFolderRoles` and `FolderRoleMapping`.

**Fit with Pocket ID's bare group names**: these work directly as role strings. be-nj does not document Pocket ID (only Authentik, Keycloak and Authelia); it should work as generic OIDC with PKCE (UNVERIFIED). I found no Pocket ID-specific incompatibility.

## 6. Security track record

**No CVEs and no GitHub Security Advisories** for 9p4, K0lin, MaxRink, be-nj or Buco7854 (GitHub API checked 2026-12-01).

Notable flaws, all fixed in forks and not in 9p4:
- **Empty or absent password on SSO accounts**: see Q3.
- **SAML bypass**: critical, fixed in 9p4 4.0.0.4.
- **State reuse**: fixed in 4.0.0.4.
- **Login CSRF from a missing browser binding**: MaxRink 6.4.0.0 added a per-flow `__Host-` cookie. be-nj has the same binding.
- **Unauthenticated `?isLinking=true` linking**: removed in MaxRink 6.0 and Buco 4.0.0.7.
- **Users matched by username, not `sub`**: 9p4/K0lin README: "Logging in with an SSO account that has the same username as an existing Jellyfin account will override the permissions". This is an account-takeover path if the IdP lets users change their username. MaxRink keys links on `sub` and offers `disableUsernameAccountAdoption`. be-nj matches only on `(provider, sub)`.
- **Validation-weakening options**: `disableHttps`, `doNotValidateEndpoints` and `doNotValidateIssuerName` exist and should stay off.

be-nj publishes AI-generated security reviews and an OIDC conformance run (docs/reviews/), not independent audits.

**Recommended secure setup:**
- Use MaxRink ≥6.4 (or be-nj) with `sub`-keyed links and username adoption disabled.
- Turn on enforceSsoOnly.
- Use authorization with `groups` and restrict the Pocket ID client to the allowed groups.
- Use PKCE.
- Keep one exempt local admin with a strong password.
- Leave validation-weakening options off.

## 7. Behind a reverse proxy

- 9p4, K0lin and MaxRink have per-provider `schemeOverride` and a port override (9p4 PR #246). These fix redirect URIs built as `http://` behind TLS termination.
- be-nj honours `X-Forwarded-Proto/Host/Prefix` with no extra configuration. It says you must set Jellyfin **Networking → Known proxies**, otherwise its per-IP rate limit becomes one bucket shared by everyone.
- Jellyfin's own Known Proxies setting also governs client IPs for the lockout and LAN/WAN rules. Envoy must send X-Forwarded-For and X-Forwarded-Proto.

## Risks and open questions

- The fragmented forks are the main risk. K0lin has stalled, MaxRink is active but young (32★), and be-nj is single-author and largely AI-written.
- No fork has had an independent security audit.
- Plugins can break on Jellyfin releases. Pin the image tag and back up the config before upgrading.
- Tizen and Swiftfin Quick Connect on 12.4 are not hand-verified (UNVERIFIED).
- Revocation only takes effect at the next SSO login. Existing Jellyfin sessions and API keys survive, per be-nj security.md.
- Pocket ID's docs target the archived plugin.
- I could not confirm whether Pocket ID lets users edit their own username. It matters if username matching stays on.

## Bottom line

**Achievable today, with caveats.** Jellyfin 12.4 has no native OIDC, and the 9p4 plugin cannot be used on it. A maintained Jellyfin 12 fork does the job:
- **MaxRink v6.4.0.0** is my recommendation. It is e2e-tested on 12.4, keys on `sub`, has SSO-only enforcement and carries the Quick Connect code through the login.
- **be-nj** is the alternative: PKCE-first, but AI-authored.

Either gives Pocket ID login, Quick Connect for the iPad and Tizen TV, and real server-side rejection of password login for the family accounts. The one exception is a deliberately exempt local admin password, which you should keep. The login form stays visible but useless.

Sources: github.com/9p4/jellyfin-plugin-sso · github.com/K0lin/jellyfin-plugin-sso (README, providers.md, releases v5.1.0 2026-09-09) · github.com/MaxRink/jellyfin-plugin-sso (releases 6.1.0.0 2026-09-11, 6.3.0.0 and 6.4.0.0 2026-11-24) · github.com/be-nj/jellyfin-sso (README, docs/security.md, docs/requirements.md) · github.com/Buco7854/jellyfin-plugin-sso (v4.0.0.6, v4.0.0.7) · github.com/jellyfin/jellyfin/releases/tag/v12.0 · github.com/jellyfin/jellyfin/pull/17271 · pocket-id.org/docs/client-examples/jellyfin
