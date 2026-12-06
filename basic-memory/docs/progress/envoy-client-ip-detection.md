---
title: envoy-client-ip-detection
type: progress
permalink: docs/roadmap/envoy-client-ip-detection
topic: Replace the envoy-external client-IP workaround with a first-class mechanism
  and fix the same XFF trust flaw on envoy-internal
status: done
priority: medium
---

# Envoy client-IP detection — replace the workaround

## Metadata (observation-form, schema validation)

- [topic] Replace the envoy-external client-IP workaround with a first-class mechanism and fix the same XFF trust flaw on envoy-internal
- [status] done — candidate A (directSourceIP on both gateways) live and verified 2026-12-06 (deb793a60); all four acceptance criteria met (P5 re-run included)
- [priority] medium
- [created] 2026-12-06

## Why

- [fact] Envoy Gateway 1.10 cannot express "the client is the PROXY v2 source, never XFF" while keeping the geo gate working. Measured live on 2026-12-06 during the towonel cutover ([[cloudflare-tunnel-to-towonel]], 2026-12-06 update):
  - any `clientIPDetection.xForwardedFor` (numTrustedHops 0 included) installs Envoy's xff detection extension with use_remote_address off; EG maps 1 and 0 to 0 extension hops, and 0 hops trusts the rightmost entry of the incoming, client-controlled XFF → forged XFF bypassed the HU geo gate, CrowdSec and the rate limit;
  - no `clientIPDetection` (use_remote_address on) → every client got the geo RBAC 403; cause NOT verified (needs the access log);
- [state] Live workaround on envoy-external (deb23aa45): `earlyRequestHeaders.set` stamps `%DOWNSTREAM_REMOTE_ADDRESS_WITHOUT_PORT%` into `x-home-ops-client-ip` and `X-Forwarded-For` and removes `X-Real-IP`; `clientIPDetection.customHeader` reads `x-home-ops-client-ip`. Verified externally (DE 403 plain / forged XFF / forged header / forged X-Real-IP; HU 200).
- [risk] The workaround rests on implementation details, not on a documented contract: early header mutations running before IP detection (Envoy conn_manager_utility.cc), the substitution formatter being evaluated in early header mutations, the custom_header extension always skipping the XFF append, and EG passing `%` through its header-value regex. Any of them can change in an EG or Envoy upgrade and silently reopen spoofing or break geo.
- [risk] envoy-internal still runs `xForwardedFor.numTrustedHops: 0` → a LAN client can choose the IP CrowdSec and the rate limit see (lower impact: LAN only; the RFC1918 allowlist is unaffected only if it keys on the same detected address — verify).

## Plan

1. Evidence (at home, cluster): Envoy access log of envoy-external — `downstream_remote_address`, `downstream_direct_remote_address`, `x-forwarded-for`, `geo_country` — for a HU request under the workaround; then reproduce the no-clientIPDetection 403 briefly and record what the geoip filter saw (IPv4-mapped IPv6 PROXY address? other?).
2. Candidate A (preferred if step 1 explains the 403): `clientIPDetection.directSourceIP: {}` (EG 1.10, documented for L4-transparent topologies: geoip uses the downstream connection source = PROXY v2 address, use_remote_address on, Envoy appends the client to XFF). Drops the early-header stamp and the custom header.
3. Candidate B: keep the workaround but pin it with a regression test (below) and an upstream EG issue describing the PROXY-protocol + geo case, so a supported mode can replace it.
4. envoy-internal: apply the chosen mechanism (directSourceIP or the stamp) so LAN clients cannot pick their IP; re-check the RFC1918 SecurityPolicy and CrowdSec on the LAN path.
5. Regression test for every Envoy Gateway / Envoy upgrade (Renovate keeps EG minor manual): from abroad a forged `X-Forwarded-For` / `x-home-ops-client-ip` / `X-Real-IP` with a HU IP must get 403; HU must get 200; CrowdSec ban on own IP must hold with a forged XFF. Record where it runs (manual checklist vs automated probe).

## Acceptance criteria

1. envoy-external and envoy-internal use one documented mechanism; no early-header IP stamping unless candidate B is chosen deliberately.
2. Forged XFF / custom header / X-Real-IP never changes the IP seen by geo, RBAC, rate limit, CrowdSec or the apps (P3 + P12 of [[cloudflare-tunnel-to-towonel]]).
3. The upgrade regression test is written down and run once.
4. networking CLAUDE.md guardrail updated to the final mechanism.


## Update — 2026-12-06: cause found, candidate A prepared

- [cause] The Fix-1 geo 403 was a config rejection, not a wrong IP. EG v1.10.0 `validateAuthorizationGeoIP` (internal/gatewayapi/securitypolicy.go:3582) errors when `clientIPDetection` is nil ("authorization clientIPGeoLocations requires ClientTrafficPolicy.spec.clientIPDetection to be configured"); the listener gets no GeoIPProvider, `geoip.patchHCM` skips the filter, and the per-route RBAC (header matcher `x-eg-internal-geoip-country` exact HU, else DENY) denies everyone.
- [evidence] VictoriaLogs, envoy-external 05:55–05:56Z (Fix-1 live): every RBAC 403 has an empty `geo_country`, the owner's HU IP included; before (05:50Z) and after (06:03Z+) local replies carry DE/AT/HU. Prometheus `envoy_http_geoip_total{https-10443}` vanishes 05:57–06:04Z and returns reset (13 at 06:05Z) while `envoy_http_rbac_denied` keeps climbing — the geoip filter was absent.
- [fact] EG v1.10.0: `directSourceIP` is a valid single mode (modeCount 1). listener.go gives it `use_remote_address: true` and no original-IP-detection extension; geoip.go leaves both xff_config and custom_header_config unset, so Envoy 1.40.2 geoip_filter.cc falls back to `downstreamAddressProvider().remoteAddress()` = the PROXY v2 source. The CRD documents the field (kubectl explain).
- [fact] Live config dump before the change: HCM use_remote_address false + custom_header extension; geoip `custom_header_config: x-home-ops-client-ip`; RBAC per-route header matcher as above.
- [fact] envoy-internal LoadBalancer is `externalTrafficPolicy: Local` → TCP source = real LAN client.
- [state] Prepared (local, not pushed): both ClientTrafficPolicies `clientIPDetection.directSourceIP: {}`; earlyRequestHeaders `remove` X-Forwarded-For + X-Real-IP (Envoy appends only the real address → single-entry XFF); the `x-home-ops-client-ip` stamp and `%DOWNSTREAM_REMOTE_ADDRESS_WITHOUT_PORT%` set are gone. Server-side dry-run with field manager kustomize-controller: accepted, one mode each.
- [todo] After push: policies Accepted/no Overridden; config dump (use_remote_address true, no extension, geoip without ip source config); P3 from abroad (plain / forged XFF / forged X-Real-IP / forged x-home-ops-client-ip → 403), HU 200; P5 CrowdSec ban with forged XFF; access log single-entry XFF; LAN: forged XFF does not change the logged client on envoy-internal; GeoGateInactive quiet.


## Update — 2026-12-06: candidate A live and verified

- [verified] Pushed deb793a60 + b9bddbf09; envoy-gateway-config applied b9bddbf0. ClientTrafficPolicy envoy-external / envoy-internal and SecurityPolicy envoy-external-edge / envoy-internal-rfc1918 Accepted=True, no Overridden/Conflicted.
- [verified] envoy-external config dump: HCM use_remote_address true, no original_ip_detection_extensions, geoip filter present with no xff/custom-header config (falls back to the connection = PROXY v2 source), RBAC per-route geo matcher unchanged.
- [verified] HU from home via the edge (--resolve to edge-eu): plain, forged X-Forwarded-For / X-Real-IP / x-home-ops-client-ip → 200 each; access log downstream_remote_address = home IP, XFF a single entry = home IP on all four.
- [verified] Globalping DE (Hetzner): plain, forged X-Forwarded-For / X-Real-IP / x-home-ops-client-ip carrying the home HU IP → 403 each.
- [verified] envoy-internal from the LAN: plain, forged X-Forwarded-For / X-Real-IP 8.8.8.8 → 200; log client 192.168.1.100, XFF single entry = 192.168.1.100.
- [verified] envoy-external, 10 min of live traffic after the switch: only 200 via_upstream and geo RBAC 403s (country set), 23/23 XFF single-entry, no ext_authz errors; Alertmanager has only Watchdog and the unrelated recyclarr KubeJobFailed.
- [fact] CrowdSec: the bouncer walks XFF with trustedProxies [POD_CIDR]; it now receives the same single-entry real-client XFF the workaround produced (P5 passed on that input, 2026-12-06), so the ban path input is unchanged.
- [verified] P5 re-run after the switch (owner-approved): `cscli decisions add --ip <home IP> --duration 5m` → via the edge plain, forged X-Forwarded-For 1.2.3.4, forged X-Real-IP 1.2.3.4 → 403 `ext_authz_denied` each, log client = home IP with single-entry XFF; decision deleted → 200.
- [fact] Also repaired kubernetes/apps/networking/CLAUDE.md, which 4703d9e12 had mangled (split RFC1918 rule, orphan fragment), and rewrote the client-IP guardrail to the final mechanism (AC4). docs/areas/networking client-IP lines updated.

## Upgrade regression test (run on every Envoy Gateway / Envoy upgrade)

1. Policies Accepted, none Overridden/Conflicted.
2. Config dump of envoy-external https HCM: use_remote_address true, no original_ip_detection_extensions, geoip filter present.
3. From abroad (Globalping, e.g. DE): plain, forged X-Forwarded-For / X-Real-IP / x-home-ops-client-ip with a HU IP → 403 every time.
4. From HU via the edge: 200, access log XFF single entry = real client.
5. LAN on envoy-internal: forged X-Forwarded-For does not change the logged client.
6. CrowdSec: `cscli decisions add --ip <own IP> --duration 5m` → 403 ext_authz_denied, also with a forged XFF; delete the decision.
Manual checklist (no automated probe); last run 2026-12-06 (all six steps).

## Relations

- relates_to [[cloudflare-tunnel-to-towonel]]
- relates_to [[networking]]
- relates_to [[onprem-geoip-country-filter]]
- relates_to [[client-ip-trust-topology]]
