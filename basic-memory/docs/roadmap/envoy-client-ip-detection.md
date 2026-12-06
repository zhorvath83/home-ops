---
title: envoy-client-ip-detection
type: roadmap
permalink: docs/roadmap/envoy-client-ip-detection
topic: Replace the envoy-external client-IP workaround with a first-class mechanism
  and fix the same XFF trust flaw on envoy-internal
status: proposed
priority: medium
---

# Envoy client-IP detection — replace the workaround

## Metadata (observation-form, schema validation)

- [topic] Replace the envoy-external client-IP workaround with a first-class mechanism and fix the same XFF trust flaw on envoy-internal
- [status] proposed — workaround live since 2026-12-06 (deb23aa45)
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

## Relations

- relates_to [[cloudflare-tunnel-to-towonel]]
- relates_to [[networking]]
- relates_to [[onprem-geoip-country-filter]]
- relates_to [[client-ip-trust-topology]]
