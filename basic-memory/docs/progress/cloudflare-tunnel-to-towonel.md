---
title: cloudflare-tunnel-to-towonel
type: roadmap
permalink: home-ops/docs/progress/cloudflare-tunnel-to-towonel
topic: Public ingress migration — Cloudflare Tunnel (proxied) to managed towonel (TLS
  passthrough)
status: done in the repo (committed 2026-12-10); Cloudflare apply blocked by the HCP
  Terraform incident — see hcp-terraform-incident-response
priority: medium
scope: 'Replace the cloudflared tunnel + proxied Cloudflare records as the public
  ingress path with the managed towonel edge (edge-eu.towonel.dev) in TLS passthrough,
  so TLS terminates only on envoy-external. Cloudflare stays the DNS provider (zone,
  mail records, ExternalDNS, cert-manager DNS-01). Covers: towonel agent workload,
  envoy-external client-IP model (PROXY v2), pilot gateway, DNS cutover, monitoring,
  rollback, and the Cloudflare tunnel/WAF decommission (Access was retired separately
  on 2026-12-04).'
rationale: Cloudflare currently terminates and can read every public request (documents,
  photos, IdP traffic). Passthrough keeps keys and plaintext in the cluster; geo filtering
  (sole country gate since 2026-11-15), rate limiting, CrowdSec WAF and OIDC gating
  already run on-prem in Envoy, so the Cloudflare edge layer is largely redundant.
  Lock-in is low (one agent + DNS), so the alpha-stage managed service is an acceptable,
  reversible bet if a tested rollback is in place.
options:
- Managed towonel, direct one-PR cutover of envoy-external after a no-risk smoke test
  — CHOSEN (D1, 2026-11-15)
- Managed towonel, staged via a separate pilot gateway (rejected: extra gateway and
    policy copies for a short pilot)
- Self-hosted towonel hub+edge on a VPS (removes the operator dependency; adds a VPS
  to run, patch and secure)
- Stay on Cloudflare Tunnel
related_areas:
- networking
- cloudflare
- iam
- external-secrets
- observability
completed: '2026-12-10'
moved_from: docs/roadmap/cloudflare-tunnel-to-towonel
---

# Public ingress migration — Cloudflare Tunnel to managed towonel

## Metadata (observation-form, schema validation)

- [topic] Public ingress migration — Cloudflare Tunnel (proxied) to managed towonel (TLS passthrough)
- [status] done in the repo, Cloudflare side BLOCKED (2026-12-10) — owner closed the item early (D5 rollback window waived). Committed to main 2026-12-10: Kubernetes removal (cloudflare-tunnel app), GitHub workflow, Renovate rules, Terraform decommission (tunnel, WAF, proxy-only settings, Universal SSL off), docs and README; 1Password tunnel_* fields deleted. NOT done: the Terraform apply — HCP Terraform is suspended after a security incident (2026-12-09), so the tunnel, the proxied `external` record, the WAF ruleset and Universal SSL are still live in Cloudflare. Next: out-of-band tunnel deletion and state recovery per [[hcp-terraform-incident-response]], then plan/apply until "No changes" and the DoH CAA check. History: in progress — CUTOVER LIVE since 2026-12-06 (envoy-external on towonel, client-IP redesigned after the P3 incident, see the 2026-12-06 update; all Phase 4 tests done 2026-12-06 (P8 skipped by owner); D5 rollback window until 2027-01-03). Earlier: Phase 0 todo done 2026-12-05 (`*.${PUBLIC_DOMAIN}` claimed, invite expiry never, 1Password item `towonel`); Phase 1 applied 2026-12-05 (re-issuance check open)
- [priority] medium
- [researched_at] 2026-11-14
- [reviewed_at] 2026-12-04

## What we gain

- End-to-end TLS: the edge reads only SNI and forwards raw TLS; certificates and plaintext stay on envoy-external. Cloudflare no longer decrypts Paperless, photos, Pocket ID or any other public traffic.
- No Cloudflare proxy limits (Free plan request-body cap of 100 MB, proxy read timeout) — relevant to Paperless/photo uploads and long streams.
- Raw TCP/UDP exposure becomes possible later (per-port, globally unique ports on the shared edge) without WARP.
- Provider-independent client IP via PROXY protocol v2 instead of an XFF hop from cloudflared.
- Smaller Cloudflare surface (tunnel, the GitHub WAF list, 1Password write-back null_resource, the update-cloudflare-networks workflow).

## What we lose / accept

- No edge WAF, bot management, DDoS absorption or edge rate limiting. On-prem replacements already exist: HU-only geo authorization (SecurityPolicy/envoy-external-edge — the only country gate since the Cloudflare rule was removed 2026-11-15), CrowdSec extAuth + AppSec WAF, local rate limit (BTP/envoy: 3000/min per client v4+v6, 30000/min shared). Volumetric DDoS is not absorbed by anyone; the shared edge will rate-limit or cut a tenant under attack.
- No public HTTP/3 (the edge listens on TCP 443 only).
- Port 80 on the managed edge is undocumented: http:// first visits may fail. HSTS (2y, includeSubDomains) covers returning browsers.
- Managed service is an invite-only alpha: "best-effort, no uptime guarantee", donation-funded, single maintainer, no ToS/Privacy Policy yet, one documented edge (EU). The operator sees metadata (SNI, client IPs, byte counts).
- Per-agent concurrency ceiling: 256 active streams (one stream per client TCP connection) — see Research.

## Research findings

### Architecture (towonel.dev docs, read 2026-11-14)
- [fact] One persistent QUIC (iroh) tunnel; the edge accepts TLS on :443, peeks SNI, forwards over a QUIC stream to the agent; the agent dials origin host:port. The edge reverse-dials the agent; behind NAT the hub-advertised iroh relay is the default path ("the agent dials out"). Source: /docs/self-hosted/architecture/, /docs/agent/kubernetes/
- [fact] Tenant config entries are ML-DSA-65 signed ("the hub operator cannot forge entries"); agent auth is an invite token (tt_inv_2_…) → hub-signed short-lived EdgeCreds.
- [fact] Passthrough is the default and, per /docs/agent/tls-modes/, "The only mode"; the README still documents a terminate mode (edge issues on-demand LE certs via TLS-ALPN-01). Docs/README inconsistent.
- [fact] In passthrough the agent prepends PROXY v2 by default (per-service "proxy_protocol": "v2"|"none"); "The origin must accept it or the connection will fail."
- [fact] Managed DNS model: CNAME each hostname (wildcard allowed in the example) to edge-eu.towonel.dev. No hostname-ownership verification is documented; cross-tenant hostname conflict rules are undocumented.
- [fact] Self-hosted edge defaults: MAX_CONNECTIONS_PER_TENANT=1000, MAX_INFLIGHT_CONNECTIONS=50000, drain 25s; managed values unpublished.

### Agent chart — towonel-agent 1.13.7 (pulled from oci://codeberg.org/towonel/charts/towonel-agent, 2026-11-15)
- [fact] bjw-s common 5.1.0, kubeVersion >=1.31. Values: agent.services / tcpServices / udpServices, agent.inviteTokenSecret.{name,key=TOWONEL_INVITE_TOKEN}, relayUrl, extraLocalAddrs, disableUdpGso, hostNetwork, directConnect (NodePort, off), mesh (off; switches to StatefulSet), controllers.main.replicas 2 (RollingUpdate), probes /healthz on :9090, requests 50m/128Mi, limit 256Mi, hardened securityContext (uid 10001, RO rootfs, drop ALL), serviceMonitor.main.enabled false, monitoring.prometheusRule / dashboards (grafanaOperator option) false.
- [fact] Default image is git.ow-ops.eu/towonel/towonel-agent pinned by digest sha256:da4b62651a7804d3116a2d5ee9a0a1414e8e3eb6a84de90db602f1679f81b654; codeberg.org/towonel/towonel-agent:1.13.7 serves the SAME index digest; both registries allow anonymous pulls (verified 2026-11-15).
- [fact] Shipped alerts: TowonelAgentEdgeLinkDown (towonel_agent_edge_session_state == 0 for 5m, critical), TowonelAgentStreamsNearCap (towonel_agent_streams_active > 200 for 15m — "near the 256 cap — the stream-driven path that OOMKilled it before"), TowonelAgentReconnectStorm, TowonelAgentStalled (a replica gets no streams while others do).
- [fact] Metrics: towonel_agent_{info, edge_path, edge_session_state, edge_session_reconnects_total, streams_active, streams_accepted_total, streams_completed_total, stream_errors_total, bytes_total}. edge_path shows relay vs direct.
- [resolved] Multi-replica: the 1.13.7 chart is built for 2 replicas (TowonelAgentStalled compares replicas). The "run at most one agent per tenant" sentence on /docs/agent/tcp-udp/ is about separate agent deployments with different env (the env reconciles the hub). Still confirm in Phase 0.

### Project maturity (corrected 2026-11-15)
- [correction] The Codeberg repo is a stale mirror for code/releases: HEAD 2026-09-16, last release object v1.6.1 (2026-09-10). Development continues elsewhere (docs point at git.ow-ops.eu, blocked to automated fetches by Anubis): the registries carry chart/image 1.7.1 … 1.13.7, and the 1.13.7 image was built 2026-11-13. The "65 days without a release" reading of 2026-11-14 was wrong.
- [fact] MIT, Rust, single visible maintainer, release commits up to 1.6.1 shipped with CI e2e failing; CI status of 1.7+ is not visible. No SECURITY.md/SBOM/audit; images, binaries and charts cosign-signed. No published hub/edge/agent version-compatibility policy.

### Envoy Gateway client-IP chain (EG 1.10.0 live CRDs + gateway main geoip.go, 2026-11-15)
- [fact] ClientTrafficPolicy.proxyProtocol: "the Proxy Protocol header will be interpreted and the Client Address will be added into the X-Forwarded-For header"; `optional: true` admits connections without a header. `enableProxyProtocol` is the legacy boolean.
- [fact] EG geoip.go: when clientIPDetection.xForwardedFor.numTrustedHops is set, the geoip filter gets xff_config with that hop count; with DirectSourceIP or nothing set, Envoy uses the downstream connection source address. clientIPGeoLocations: client IP is "inferred from the X-Forwarded-For header, a custom header, or the direct downstream connection source address".
- [inference] PROXY + numTrustedHops 0 → Envoy appends the PROXY client address as the rightmost XFF entry and geo/RBAC/rate-limit read it; a client-sent XFF stays to the left and is ignored. Must be proven live (post-cutover test P3; abort criterion).
- [fact] envoyproxy/gateway#9935 (geo + trustedCIDRs) still open — numTrustedHops remains the only geo-compatible XFF mode.

## Current state (repo + cluster, 2026-11-15)

- [state] cloudflared: kubernetes/apps/networking/cloudflare-tunnel/app/helmrelease.yaml — app-template, 1 replica, ingress `*.${PUBLIC_DOMAIN}` → https://envoy-external.networking.svc.cluster.local (originServerName external.${PUBLIC_DOMAIN}); CNP egress to CiliumCIDRGroup cloudflare (kept current by .github/workflows/update-cloudflare-networks.yaml).
- [state] envoy-external: EnvoyProxy ClusterIP Service (envoy.yaml:65-66); CNP ingress on 10080/10443 only from the cloudflare-tunnel pod (ciliumnetworkpolicy-external.yaml). Nothing else in the repo targets envoy-external.networking.svc directly.
- [state] ClientTrafficPolicy/envoy-external: `xForwardedFor.numTrustedHops: 1`, no HTTP/3 (gateway-policies.yaml:86-101; live: 1 / none). envoy-internal: numTrustedHops 0 + http3 (live).
- [state] SecurityPolicy/envoy-external-edge: Deny by default, allow clientIPGeoLocations HU, extAuth crowdsec-bouncer (failOpen false) — the only country gate. Route-level SecurityPolicy flux-system/github-webhook replaces geo with GitHub hooks clientCIDRs (mergeType StrategicMerge).
- [state] EnvoyProxy/envoy-external carries the geoIP provider (MaxMind GeoLite2-Country from PVC `geoip`) and filterOrder geoip + rbac before ext_authz.
- [state] BTP/envoy (targetSelectors kind Gateway) — live Accepted on both gateways; local rate limit enabled.
- [state] CrowdSec bouncer walks XFF with trustedProxies [${POD_CIDR}] (1093fb057).
- [state] CCNP ingress-from-gateway-external admits only pods with owning-gateway-name In [envoy-external] into backends labelled ingress.home.arpa/allow-gateway-external.
- [state] ExternalDNS: `--cloudflare-proxied`, `--gateway-name=envoy-external`, policy sync, txtPrefix k8s.; records CNAME → external.${PUBLIC_DOMAIN} (Gateway annotation).
- [state] Terraform: tunnel.tf (tunnel + external CNAME proxied), firewall_rules.tf (since a5fb33272 only the GitHub-CIDR rule on flux-webhook; the country rule is gone), zone_settings.tf; no CAA records. Apex A/AAAA at the external web host, unproxied. access.tf is gone since 2026-12-04 ([[cloudflare-access-decommission]]).
- [state] GeoGateFalsePositive parallel-run alert removed (61639a775).
- [state] cert-manager ClusterIssuer: ACME DNS-01 via Cloudflare (issuers/clusterissuer.yaml:15-16).
- [state] Public routes on envoy-external (11 consumers; repo grep 2026-12-05 — corrected from 14: crowdsec-web-ui, crosswatch and hubble-ui are LAN-only; grafana added 2026-12-06): flux-webhook, sure, pingvin-share-x, homepage, paperless, pocket-id (idm), mealie, home-gallery, echo-server, calibre-web-automated, grafana.
- [state] Renovate (since 1b5edf29b, 2026-12-03): patch + digest updates auto-merge for every package, minor auto-merges except the platform list in .renovate/autoMerge.json5 (`/cloudflared/` is on it), major stays manual; merges run only 23:00-07:00 Europe/Budapest, 3-day delay (minimumReleaseAge where the registry has timestamps, the release-age-gate PR-age status elsewhere).

## Design decisions

- [decision] **Client IP on envoy-external after the switch: `proxyProtocol: {}` (header required) + `numTrustedHops: 0`.** Keeping numTrustedHops 1 would trust the rightmost client-supplied XFF entry and defeat geo, rate limit, CrowdSec and the GitHub clientCIDRs rule. The two models cannot share one Gateway, so the switch is atomic in the cutover PR (D1).
- [decision] Agent: chart 1.16.x (1.13.x when decided; both registries carry chart + image 1.16.0 on 2026-12-02 — Codeberg still mirrors releases, the docs only name git.ow-ops.eu) from oci://codeberg.org/towonel/charts/towonel-agent; image repository overridden to codeberg.org/towonel/towonel-agent (same digest as git.ow-ops.eu, one registry for chart + image, no Anubis risk); pinned by tag + digest; Renovate updates reviewed manually against the release notes. Under the 2026-12-03 automerge policy this needs an explicit `automerge: false` rule for `/towonel/` in .renovate/autoMerge.json5 (otherwise its patch and minor bumps auto-merge); add it in the PR that introduces the agent.
- [decision] Agent sizing: replicas 1 (owner decision 2026-12-06, 0a60124d5: one replica of everything cluster-wide; the RollingUpdate surge keeps continuity; ceiling = 256 concurrent client connections, watched by TowonelAgentStreamsNearCap; TowonelAgentStalled dropped as it compares replicas) — originally replicas 2; memory limit 512Mi (chart 256Mi has an OOM history), requests 50m/128Mi. Relay path first (directConnect off) — D2.
- [decision] One agent service: hostname `*.${PUBLIC_DOMAIN}` → origin envoy-external.networking.svc.cluster.local:443, proxy_protocol v2. Before the cutover only a smoke-test entry exists (Phase 3). No TCP/UDP services.

## Plan

### Phase 0 — Clarify with the operator (blocking)
Ask on console/Discord; record the answers here.
1. Hostname ownership: how does the managed hub stop another tenant from claiming `*.${PUBLIC_DOMAIN}` or a single host? Exact-vs-wildcard precedence across tenants?
2. Wildcard SNI routing on managed for one service `*.${PUBLIC_DOMAIN}`?
3. Two agent replicas per tenant OK?
4. Egress: hub hostname/port, relay URL/ports, edge iroh UDP port, IPv6 need.
5. Limits: per-tenant connections, bandwidth fair-use figure, TCP idle timeout (WebSocket/SSE), port 80 handling.
6. Version policy agent ↔ managed hub (how far may the agent lag/lead?); is Codeberg the supported registry?
7. Is terminate mode ever enabled for tenant hostnames on the managed edge?
8. Release notes / changelog location for 1.7+ (Codeberg stops at 1.6.1).
Exit: answers recorded; #1, #2, #7 acceptable. Status 2026-12-02 (docs + OpenAPI review, see the 2026-12-02 update): #2, #3, #7 answered; #1, #4, #5 partly; #6, #8 open; new #9 (failover regions). Until Phase 5a pins issuance, a missing ownership check (#1) stays a stop criterion.

CT monitoring (dropped 2026-12-01) stays dropped: it alerts on every routine shortlived renewal, and the owner wants no false or routine notifications (2026-12-02). CAA is reinstated 2026-12-02 as Phase 1 (issuer allow-list) and Phase 5a (pinning); CAA is preventive and sends nothing.

### Phase 1 — CAA issuer allow-list (independent of the cutover; reinstated 2026-12-02)
1. Restore the two apex records removed in 0749b38e5 to `provision/cloudflare/dns_records.tf`: `caa_issue_le` (`issue letsencrypt.org`) and `caa_issuewild_le` (`issuewild letsencrypt.org`). No `validationmethods` at the apex — statichost renews apex/www without dns-01.
2. While Universal SSL is on, Cloudflare injects hidden `issue`/`issuewild` records for its own CAs as soon as any CAA exists (live 2026-11-24: letsencrypt.org, pki.goog, ssl.com, comodoca.com, digicert.com). Effective allow-list ≈ 5 CAs instead of ~100; account/method pinning would be void now, hence Phase 5a.
3. Notifications: none added. A wrong record only shows as a failed renewal, caught by the existing CertManagerRenewalLate / CertManagerCertificateExpired / BlackboxTLSCertExpiringSoon alerts, which fire only on a real problem.
4. Verify (DoH only — the LAN router intercepts port 53): `type=CAA` at the apex shows our 2 records + the injected set; forced re-issuance (cert-manager `Issuing=True ManuallyTriggered`) of the gateway wildcard certificate and `security/pocket-id-tls` succeeds with no CAA error; a second `just cloudflare plan` is empty.
5. Rollback: remove the two resources and apply (TTL auto → minutes).
Exit: AC6 met.
Status 2026-12-05: applied (6547358b2). DoH shows `issue` + `issuewild letsencrypt.org` plus the injected set (comodoca.com, digicert.com, pki.goog, ssl.com); second plan "No changes". SMTP2GO `link.msg` is unaffected: its CNAME target `track.smtp2go.net` publishes its own `issue "letsencrypt.org"`. OPEN: forced re-issuance of the gateway wildcard and `security/pocket-id-tls` (needs the cluster, LAN).

### Phase 2 — Agent workload (no traffic)
1. 1Password item `towonel` (vault HomeOps), field TOWONEL_INVITE_TOKEN; ExternalSecret → Secret `towonel-agent-secret` (template copies the field).
2. New app kubernetes/apps/networking/towonel-agent/: ks.yaml (dependsOn onepassword-connect; healthChecks HR), ocirepository.yaml (codeberg chart, tag 1.16.x — re-read the values diff vs 1.13.7 first: stream cap, memory limit, alerts), externalsecret.yaml, helmrelease.yaml:
   - agent.inviteTokenSecret.name towonel-agent-secret; agent.services: [] at first; logLevel info.
   - image.repository codeberg.org/towonel/towonel-agent, tag + digest pinned.
   - D8: OCIRepository `verify: {provider: cosign, secretRef: {name: towonel-cosign-pub}}`; the Secret comes from a kustomize `secretGenerator` over a readable `cosign.pub` file (public key, `disableNameSuffixHash: true`, no ExternalSecret). First `verify:` among the repo's 104 OCIRepositories — a deliberate exception for the single public entry point.
   - replicas 2; memory limit 512Mi; reloader annotation (secret.reloader.stakater.com/reload).
   - serviceMonitor.main.enabled true; monitoring.prometheusRule.enabled true (labels as other rules, severity routing to Pushover); monitoring.dashboards.grafanaOperator.enabled true (folder Networking, matchLabels of the grafana instance).
3. NetworkPolicy (AD-023 vocabulary): labels `egress.home.arpa/allow-world: "true"` (public IPv4 egress; endpoints unknown, iroh learns IPs from the hub so FQDN rules do not fit) + `ingress.home.arpa/allow-prometheus: "true"`; a dedicated CNP egress rule to envoy pods (owning-gateway-name envoy-external) on 10443. DNS via the baseline CCNP.
4. Capture and tighten: `just k8s hubble-live-capture 120`, `just k8s hubble-analyze k8s:app.kubernetes.io/name=towonel-agent DROPPED egress`; check IPv6 attempts (allow-world-egress is IPv4-only).
Status 2026-12-06: manifests committed (c025e6bab), not yet live. Chart 1.16.0 values are identical to 1.13.7 except the image digest; chart sha256:08885a6c… and image sha256:66b82df2… cosign-verified against towonel.dev/cosign.pub (sha256 e55c6684…, committed as app/cosign.pub). Deviations from the plan above: (a) the chart PrometheusRule and GrafanaDashboard stay disabled — the four rules are repo-owned in app/prometheusrule.yaml with promtool tests (repo bar), the dashboard is a folderRef GrafanaDashboard over the chart-rendered ConfigMap; (b) ks.yaml follows the networking siblings (wait false, no healthChecks); (c) `.renovate/autoMerge.json5` also adds Codeberg to the PR-age release gate (no registry timestamps). Live 2026-12-06 (pushed 958737e8d): the owner sees the tunnel healthy in the towonel console, so the agent starts and holds its edge session with `services: []` — the open risk below is resolved. Still open (need the cluster, LAN): pod Ready, edge_path, zero Hubble drops, OCIRepository verified-signature message, the wrong-key test. Console API access was tried and dropped (2026-12-06): `/api/v1/*` is the API root (the spec paths are relative to it), but two keys were rejected with 401 on `GET /api/v1/auth/me`; the keys carry no scope (full account incl. 2FA disable and key creation), so status checks stay manual in the console. Former open risk: the agent has never been run with `services: []` — if it refuses to start without a service, add the tw-smoke entry early (Phase 3 step 1). Live checks need the cluster (LAN); off-LAN the towonel console / `GET /v1/invites/{id}/status` shows whether both replicas hold edge sessions.
Exit: both pods Ready, towonel_agent_edge_session_state == 1, edge_path recorded, zero Hubble drops; OCIRepository Ready with a verified-signature message (if source-controller cannot reach the Sigstore endpoints it needs, fix the egress here, not later); a one-off test with a wrong key leaves the OCIRepository not Ready and the HelmRelease on its old revision, and the failure shows up on the Flux alert path.

### Phase 2b — Client-IP and trusted-proxy re-audit (owner request 2026-12-04; before the cutover)
Goal: re-derive the real visitor IP and every trusted-proxy setting for the new chain (edge → agent → PROXY v2 → envoy-external), test each consumer, and re-implement where needed. Today's settings were built around the cloudflared XFF hop; none of them is assumed to carry over.

Target model:
- envoy-external: PROXY v2 required + `numTrustedHops: 0` → the detected client is the PROXY source address; Envoy appends it as the rightmost XFF entry towards the upstream; any client-sent XFF stays to its left and is never trusted.
- Trust anchor: CNP/envoy-external admits only the towonel-agent pods. Whoever reaches 10080/10443 can claim any client IP in a PROXY header, so this CNP is a security control, not hygiene.
- Downstream consumers: trust only `${POD_CIDR}` (the envoy pods) and walk XFF right to left. This CIDR form is model-independent — correct behind cloudflared today (it skips the appended cloudflared pod IP) and after the cutover — so such fixes can land before the window. Hop-count consumers are model-dependent: they change in the cutover PR.

Inventory (repo grep, 2026-12-04):

| # | Consumer | Today | After the cutover | Action |
|---|---|---|---|---|
| 1 | CTP/envoy-external | numTrustedHops 1 | PROXY {} + numTrustedHops 0 | cutover PR (decided) |
| 2 | Envoy geoip, RBAC, github-webhook clientCIDRs, BTP local rate limit | follow the CTP detection | correct once the CTP is | P3, P4, P6, webhook test |
| 3 | CNP/envoy-external | cloudflared pod only | towonel-agent pods only, 10080 + 10443 | cutover PR; test: non-agent pod → DROPPED |
| 4 | CrowdSec bouncer (ext_authz) | trustedProxies [POD_CIDR], right-to-left | rightmost entry = real client → no change | P5 + forged XFF carrying a banned IP |
| 5 | CrowdSec agent log parser (collection yanis-kouidri/envoy) | source field NOT verified: detected `downstream_remote_address` or the `x-forwarded-for` column? | RESOLVED 2026-12-05 (hub source parsers/s01-parse/yanis-kouidri/envoy-logs.yaml): our JSON log takes the JSON node → `remote_addr` = `downstream_remote_address` (the detected client); only the grok node (Envoy default text format, unused here) reads the leftmost XFF entry | none; P12 confirms the alert source |
| 6 | Envoy access log | detected + direct address + XFF | detected = client, direct = agent pod | P2 |
| 7 | paperless | TRUSTED_PROXIES POD_CIDR,LAN_SUBNET; ALLAUTH_TRUSTED_PROXY_COUNT 1 | count 1 becomes correct on the external path too (rightmost = client): the "collapses to the tunnel peer" comment is resolved by the cutover; LAN_SUBNET in the trusted list has no evident peer (envoy-internal peers are pods) | FINDING 2026-12-05 (paperless v3.5.1 source): PAPERLESS_TRUSTED_PROXIES has one consumer, the failed-login log line (`paperless/signals.py`, python-ipware 3.0.0 `IpWare(proxy_list=…)`). ipware matches proxy_list as POSITIONAL STRING PREFIXES against the rightmost XFF entries (`str(ip).startswith(…)`), not CIDRs: `10.244.0.0/16` matches no IP, so the log always says "Unable to determine IP address" (never a client-chosen IP). Regular login is disabled and denied at Envoy, so the line fires only on API basic-auth failures. allauth uses only the explicit count (rightmost entry). | pre-window: drop `${LAN_SUBNET}` (no peer, positional semantics make it meaningless) and add a one-line comment that the value is deliberately non-matching; cutover PR: rewrite the count comment |
| 8 | pocket-id | TRUST_PROXY literal "10.244.0.0/16" | semantics correct | CONFIRMED 2026-12-05 (v2.19.3 source): TRUST_PROXY parses bool or an IP/CIDR list into gin SetTrustedProxies (right-to-left walk). CLOUDFLARE_LOCATION_HEADERS is off (GeoLite), so losing CF-IPCountry changes nothing. | literal → `${POD_CIDR}` (pre-window); audit-log IP in P7 |
| 9 | pingvin-share-x | TRUST_PROXY "true" | under Express semantics `true` takes the LEFTMOST XFF entry — client-chosen, spoofable today and after | CONFIRMED 2026-12-05 (v2.2.0 and main, backend/src/main.ts:56): `app.set("trust proxy", TRUST_PROXY === "true")`, only a boolean, no count/CIDR form. req.ip = leftmost XFF entry, the key for ThrottlerGuard (global 100/min; share-password `POST /api/share/:id/token` 20 per 5 min; reverse-share token 20/min) and the OIDC sign-in log. Password login is off and denied at Envoy. Impact: a forged XFF bypasses the app throttles (the Envoy local rate limit of 3000/min per real client still applies). `false` is worse (every client shares the envoy pod bucket). | RESOLVED 2026-12-06 by the client-IP redesign (deb23aa45): envoy-external now overwrites X-Forwarded-For with the single PROXY v2 client address, so the leftmost entry pingvin trusts is the real client (verify in P12). Earlier: DECIDED 2026-12-05 (owner): accept (B) — the Envoy local rate limit (3000/min per real client) and CrowdSec stay the controls; no upstream change. Keep share passwords long. Revisit if the app gains a count/CIDR TRUST_PROXY. |
| 10 | echo-server | ECHO_TRUSTED_PROXIES POD_CIDR | correct | none (P2/P3 test tool) |
| 11 | No setting (public apps only) | — | — | AUDITED 2026-12-05 from source, no change needed: homepage, home-gallery (gate=envoy, no IP use), flux-webhook (Envoy clientCIDRs only). mealie v3.32.0: only the password-login log line reads the raw leftmost XFF; `/api/auth/token` password login is denied at Envoy (local_auth_deny) and lockout is per user → not used. calibre-web-automated v4.0.8: werkzeug ProxyFix x_for=1 (default TRUSTED_PROXY_COUNT) = rightmost entry; today it collapses to the cloudflared pod, after the cutover it is the real client; the IP-keyed limiters (/register, /kobo) are denied at Envoy → becomes correct by the cutover. sure 0.7.7: Rack 3.2.8 `request.ip` walks XFF right to left skipping private ranges → real client in both models (Rack::Attack logins/oauth/admin throttles). LAN-only, out of scope (no envoy-external parent): grafana, crowdsec-web-ui, crosswatch, hubble-ui. |

Steps:
1. Close the open rows (5, 7, 9, 11) and record each answer in the table.
2. Model-independent fixes (rows 5, 8, 9, 11 and the paperless LAN_SUBNET) as one PR before the window; verify on the current chain with echo-server and a forged XFF.
3. Model-dependent fixes join the cutover PR (rows 1, 3 and the paperless comment).
4. After the cutover: P12 (Phase 4) proves every row.
Exit: every row has a recorded decision; the pre-window PR is merged and verified.
Status 2026-12-05: every row decided. Pre-window change committed as 02c61fc3c (paperless LAN_SUBNET dropped + comment, pocket-id `${POD_CIDR}`); live check open (cluster off-LAN): both HelmReleases Ready, pocket-id login works.

### Phase 3 — Smoke test (no change to envoy-external policies)
Proves tunnel, SNI routing, certificate and agent → envoy-external networking before the window, without weakening any control.
1. Agent service entry: hostname `tw-smoke.${PUBLIC_DOMAIN}` (no HTTPRoute) → envoy-external:443 with `proxy_protocol: none`. Terraform: `tw-smoke` CNAME → edge-eu.towonel.dev, proxied false, ttl 60; in the same apply the new D7 target `edge` CNAME → edge-eu.towonel.dev, proxied false, ttl 60 (unused until the cutover flips the Gateway annotation; `external` keeps pointing at the Cloudflare tunnel).
2. Why it is safe: without PROXY and without XFF, Envoy sees the agent pod IP as the client; it has no country, so SecurityPolicy envoy-external-edge answers 403 before routing; nothing behind the gateway is reachable.
   **FINDING 2026-12-06 — this argument is wrong, and the step cannot work as written (decision pending):** (i) CNP/envoy-external admits only the cloudflared pod, and Phase 3 does not widen it, so the agent → envoy-external connection is DROPPED and S1/S2 fail; (ii) widening it before the cutover opens a geo/CrowdSec bypass: the client controls the XFF header. Through `tw-smoke` (SNI) an attacker sends `Host: <any public app>` + `X-Forwarded-For: <any HU IP>`; with `numTrustedHops: 1` envoy-external takes that rightmost, client-supplied entry as the client IP, so the HU geo gate, CrowdSec and the per-client rate limit all evaluate an attacker-chosen IP, and Envoy routes by :authority on the wildcard listener (SNI ≠ Host is not enforced). Pocket ID still gates every app, so it is a bypass of the edge layers, not of authentication. The networking guide also forbids widening this CNP. DECIDED 2026-12-06 (owner): A — see "Phase 3 as decided" below. Options were: (A, recommended) keep the CNP closed in Phase 3 — the smoke test proves DNS → edge → agent (agent log / Hubble DROPPED towards envoy-external :10443) and the certificate + PROXY chain are first proven at the cutover under the abort/rollback criteria; (B) a dedicated TLS test origin instead of envoy-external (extra machinery); (C) widen for a short window and accept the bypass.
   **Phase 3 as decided (A, 2026-12-06)** — CNP/envoy-external stays cloudflared-only until the cutover PR; the agent side already allows egress to envoy-external :10080/:10443 (Phase 2). Replacement checks for S1–S3: S1' off-LAN `dig tw-smoke.<domain>` resolves through the CNAME to edge-eu.towonel.dev; S2' off-LAN `openssl s_client -connect tw-smoke.<domain>:443 -servername tw-smoke.<domain>` reaches the edge and the connection is closed without a certificate (the origin is unreachable by design); S3' the agent log shows the stream for tw-smoke and a failed origin connect, and Hubble shows that flow DROPPED towards envoy-external :10443 (ingress policy) — together they prove DNS → edge → SNI routing → agent; towonel_agent_edge_session_state == 1, edge_path recorded. Our certificate and the PROXY v2 chain are first proven at the cutover (P1, P2, P12) under the existing abort/rollback criteria. The original S1–S3 below are superseded.
   Status 2026-12-06: Terraform `edge` + `tw-smoke` applied (65bba8fb9; second plan empty), agent entry pushed (1e8862027). S1' OK (DoH: both names → edge-eu.towonel.dev → 54.36.18.175). S2' OK: TCP connects to the edge, the handshake ends with a clean EOF and no certificate (errno 0); an unclaimed SNI on the same edge IP is reset immediately (errno 54, ECONNRESET), so the edge does treat tw-smoke differently — consistent with routing it to the agent. S3' (agent log + Hubble DROPPED) open, needs the cluster.
3. (superseded by A) Checks from off-LAN: S1 `openssl s_client -connect tw-smoke.<domain>:443 -servername tw-smoke.<domain>` → our wildcard cert; S2 `curl -sI https://tw-smoke.<domain>` → 403 from Envoy (access log: rbac_access_denied, downstream_remote_address = agent pod); S3 towonel_agent_edge_session_state == 1 on both replicas, edge_path recorded. Throughput cannot be measured here (403) — it is P9 after the cutover.
4. Prepare and review before the window: the cutover PR and the revert PR (D7 removes the cutover-time Terraform change). Off-LAN `dig edge.<domain>` resolves to the towonel edge. Measure the P9 baseline through Cloudflare.
5. D9 HTTP/3 drain, at least 24h before the window: Terraform `cloudflare_zone_setting.http3` → off (Cloudflare's alt-svc carries ma=86400), and a PR that drops `http3: {}` from CTP/envoy-internal. DONE early, 2026-12-04 (owner decision), commit 68666fe98: Cloudflare applied and verified (a public host answers with no `alt-svc`); envoy-internal change pushed (http3, the https-quic EnvoyPatchPolicy entry, the UDP 10443 CNP rules) — live check pending (cluster unreachable off-LAN): CTP and EnvoyPatchPolicy envoy-internal Accepted/Programmed with no error, the envoy-internal Service has no UDP 443 port, and a LAN `curl -sI` shows no `alt-svc`.
6. D11 TLS floor: read the zone's TLS-version share in the Cloudflare analytics (last 30 days) and record the envoy-external minVersion decision here.
7. D12 DNS leak check from the LAN: `dig A`, `dig AAAA` and `dig HTTPS` for two dual-routed hosts via the LAN resolver must not return the public CNAME chain (towards `edge` / edge-eu). Record the result; remediate only if it leaks.
Exit: S1'–S3' green (decision A); both PRs + both Terraform plans reviewed; baseline recorded; steps 5–7 done; Phase 2b exit met.

### Phase 4 — Cutover of envoy-external (maintenance window)
Pre-flight: Phase 3 exit met; cloudflared still running; announce the window; note current DNS state (`dig` of a few hosts).
1. Single PR:
   - ClientTrafficPolicy/envoy-external → proxyProtocol {} + numTrustedHops 0 (update the comment block at gateway-policies.yaml:86-89).
   - CNP/envoy-external ingress source → towonel-agent pod, ports 10080 + 10443 (D10: the agent may forward plain HTTP to :80).
   - CTP/envoy-external TLS minVersion per D11; rewrite the comments that name cloudflared as the only client.
   - Model-dependent client-IP fixes from Phase 2b (paperless hop-count comment).
   - Agent service → `*.${PUBLIC_DOMAIN}` → envoy-external:443 (proxy v2); remove the tw-smoke entry.
   - Gateway envoy-external: `external-dns.kubernetes.io/target` `external.${PUBLIC_DOMAIN}` → `edge.${PUBLIC_DOMAIN}` (D7). In the same edit drop `spec.infrastructure.annotations` (`external-dns.kubernetes.io/hostname: *hostname`) and the anchor: verified 2026-12-02 from the repo that nothing reads it — EG copies it onto the envoy-external Service, which is ClusterIP (envoy.yaml envoyService), ExternalDNS sources are only `ingress` + `gateway-httproute` (no `service` source), and k8s-gateway watches only HTTPRoute filtered to envoy-internal. It is a leftover of the template's Service-source pattern (present since 5cf08ffad, prefix migrated in 76bc51714).
   - ExternalDNS: drop `--cloudflare-proxied` (records become unproxied CNAMEs → edge.${PUBLIC_DOMAIN}).
   - cloudflare-tunnel HelmRelease replicas 0 (keep the app and secret).
2. No DNS change in the window (D7): `edge` already exists from Phase 3 and `external` stays on the Cloudflare tunnel for rollback. Delete the tw-smoke record afterwards — DONE 2026-12-06 (a0b591a87, applied, second plan empty).
3. Expected disruption: up to ~5 min (resolver caches of the proxied answers, 300s).
4. Post-cutover tests (off-LAN = mobile data; abroad = check-host.net for IPv4, Globalping for IPv6/custom headers):
   - P1 TLS: every host in the 10-route list presents our cert (`openssl s_client -servername <host>`).
   - P2 IP: echo shows the real client IP; Envoy access log downstream_remote_address = client, direct = agent pod.
   - P3 Spoof: `curl -H 'X-Forwarded-For: 1.2.3.4'` from HU → still real IP; from abroad with a forged HU XFF → still 403.
   - P4 Geo: non-HU → 403 rbac_access_denied with geo_country logged.
   - P5 CrowdSec: `cscli decisions add --ip <own public IP> --duration 5m` → 403 ext_authz_denied; delete afterwards.
   - P6 Rate limit: burst > 3000/min from one IP → 429.
   - P7 OIDC: gateway-oidc login via Pocket ID (echo); Pocket ID passkey login.
   - P8 Protocols: WebSocket, >100 MB upload, an idle connection held > 10 min.
   - P9 Performance: TTFB/throughput vs the Phase 3 baseline; record towonel_agent_edge_path.
   - P10 Plain HTTP (D10): off-LAN `curl -sI http://<host>` → 301 to https; agent log has no `failed to connect to origin …:80`. The outcome decides the Phase 6 http-listener item.
   - P11 HTTP/3 (D9): a phone that used a dual-routed host on home Wi-Fi switches to cellular and loads it immediately in Firefox and Safari — no hang; envoy-internal responses carry no `alt-svc`.
   - P12 Client-IP matrix (Phase 2b): from off-LAN, with and without a forged `X-Forwarded-For: 1.2.3.4, 10.244.0.5`, every consumer in the Phase 2b table records the real client IP (echo, Envoy access log, bouncer decision, CrowdSec alert source, paperless and pocket-id audit log, pingvin); a connection to envoy-external :10443 from a non-agent pod is DROPPED (Hubble).
   - Apps: GitHub webhook redelivery → 200 (clientCIDRs); Paperless + Mealie mobile apps; home-gallery browsing.
   Abort → immediate rollback if P1, P3, P4, P5 or the Envoy/bouncer rows of P12 fail; an application row of P12 failing is fixed forward.
Status 2026-12-06: the cutover change is committed on branch `feat/towonel-cutover` (690cfdd52, not pushed): everything in step 1 above; the `edge` record already exists (65bba8fb9). TLS minVersion stays 1.3 until D11 is decided. The networking guide's client-IP guardrail is rewritten in the same commit (PROXY v2 + numTrustedHops 0, towonel-agent-only trust anchor) and the D9c no-HTTP/3 guardrail added; the other tunnel mentions stay for the Phase 6 sweep. Owner decision 2026-12-06: no separate revert PR for now — rollback = `git revert` of the cutover commit (it restores numTrustedHops 1, the cloudflared CNP source, the proxied flag, the `external` target and cloudflared replicas 1); AC5 is adjusted accordingly.
Rollback (target < 15 min; revert PR prepared in Phase 3): 1) scale cloudflared to 1 and wait Ready; 2) revert the PR (CTP numTrustedHops 1 without proxyProtocol, CNP, proxied flag, Gateway target back to `external`) — ExternalDNS repoints every host to `external`, which still targets the tunnel; no Terraform step (D7). The GitHub WAF rule is still in place until Phase 5b, so the Cloudflare path returns as before (without Access, retired 2026-12-04) (country gating stays on-prem either way).

### Phase 5a — CAA pinning (after the D5 rollback window, with Universal SSL off)
1. Precondition: the D5 rollback window has passed. Universal SSL must stay on until then, because the rollback path serves the Cloudflare edge certificate.
2. Disable Universal SSL; confirm via DoH that the injected CAA set disappears. Confirm via DoH that `edge-eu.towonel.dev` still publishes no CAA (none on 2026-12-02) — a CAA set at a CNAME target overrides ours for every host aliased to it.
3. Pinned value (RFC 8657): `letsencrypt.org; accounturi=<ClusterIssuer letsencrypt-production status.acme.uri>; validationmethods=dns-01`; the account URI comes in as a Terraform variable via `op run`, not a literal.
   - apex `issuewild` → pinned (the wildcard is cert-manager's only).
   - per-name `issue` at `idm` → pinned (pocket-id-tls).
   - apex `issue` stays unpinned `letsencrypt.org` for statichost (apex, www).
4. D6 — coverage of CNAME'd hosts: every ExternalDNS host is a CNAME to `edge.${PUBLIC_DOMAIN}` (D7), and a CAA record cannot sit next to a CNAME. The CA follows the alias chain (edge → edge-eu.towonel.dev, no CAA), then climbs from the original name to the apex and lands on the unpinned apex `issue` — so a non-wildcard certificate for any such host obtained via TLS-ALPN-01 at the edge (the operator controls :443) would still be allowed. Decided 2026-12-02 (owner): (B) keep the CNAME to `edge-eu.towonel.dev` and accept the gap — only the apex wildcard and idm are pinned; CNAME'd hosts inherit the unpinned apex `issue` (Phase 1 still narrows them to Let's Encrypt). Rejected (A), an A record to the edge IPv4 carrying a pinned CAA: it hardcodes an operator IP that can change silently (tunnel outage) and blocks DNS-based regional failover (#9).
5. Annotate `clusterissuer.yaml`: the letsencrypt-production account key is CAA-pinned; losing or rotating it breaks issuance until the CAA URI is updated. That failure surfaces through the existing cert-manager alerts — no new alert.
6. Test once (manual, no alert): issuance with a different Let's Encrypt account is refused with a CAA error; production renewals keep working.
Exit: AC7 met.

### Phase 5b — Decommission (after the D5 rollback window)
- Kubernetes: delete kubernetes/apps/networking/cloudflare-tunnel/ (+ entry in kubernetes/apps/networking/kustomization.yaml), CiliumCIDRGroup cloudflare; update the comments in ciliumnetworkpolicy-external.yaml, gateway-policies.yaml and crowdsec-bouncer/app/helmrelease.yaml that name cloudflared/CF-Connecting-IP.
- GitHub: remove .github/workflows/update-cloudflare-networks.yaml + .github/scripts/update_cloudflare_networks.py.
- Renovate: drop the cloudflared changelog rule in .renovate/changeLogs.json5; optionally add a towonel changelog URL once Phase 0 #8 is known. Also drop `/cloudflared/` from the platform list in .renovate/autoMerge.json5.
- Terraform: remove tunnel.tf (including the `external` CNAME, the D7 rollback target), firewall_rules.tf (GitHub list + rule only act on proxied traffic; on-prem github-webhook SecurityPolicy covers it), delete_stale_tunnels.sh and the tunnel vars in variables.tf; review zone_settings.tf for proxy-only settings (security_level, browser_check, bot management, always_use_https, …) and keep zone-wide ones (DNSSEC).
- 1Password: remove the tunnel_* fields from the cloudflare item (the CF-Access fields belong to [[cloudflare-access-decommission]]).
- Cloudflare API token `home-ops-terraform` (see [[cloudflare-api-token-migration]]; skip if it has not landed): after the Terraform removals are applied, revoke from the token
  - Cloudflare Tunnel — Edit (Account): tunnel.tf gone
  - Account Filter Lists — Edit (Account): the GitHub hooks list gone
  - Zone WAF — Edit (Zone): `zone_waf_rules` gone
  - per the zone_settings.tf proxy-only review: Bot Management — Edit if `cloudflare_bot_management` goes, Cache Rules — Edit if the `http_request_cache_settings` ruleset goes, Transform Rules — Edit if `cloudflare_managed_transforms` goes (all three act on proxied traffic only)
  - keep: Zone — Read, Zone Settings — Edit (zone-wide settings stay), DNS — Edit (records, DNSSEC), Notifications — Edit (`dos_attack_l7`, `abuse_report`)
  - the two `tunnel_*` notification policies in notification.tf are not in the Terraform list above — remove them with tunnel.tf; Notifications — Edit still stays for the remaining policies
  Then `just cloudflare plan` → "No changes".
- Docs: CLAUDE.md (root), kubernetes/CLAUDE.md, kubernetes/apps/networking/CLAUDE.md, provision/cloudflare/CLAUDE.md, .claude/skills/networking-platform (SKILL.md, references/topology.md, validation.md, change-patterns.md), .claude/skills/cloudflare-terraform; README.md is human-owned — ask before touching it.
- BM: docs/areas/networking, cloudflare, iam updated; this note → status done, progress note created.

### Phase 6 — Cleanup sweep (closes the item, after Phase 5b)
Goal: no unused manifest, config or stale documentation detail left behind by the migration. Phase 5b removes the known inventory; this phase proves nothing was missed.
1. Repo sweep (excluding .git, basic-memory, .terraform): `grep -rIl -iE 'cloudflared|cloudflare-tunnel|cfargotunnel|CF-Connecting-IP|cloudflare tunnel|cloudflare access|external\.\$\{PUBLIC_DOMAIN\}|cf-access'`. Inventory on 2026-12-02 (22 files): .claude/skills/networking-platform (SKILL.md, references/change-patterns.md, topology.md, validation.md); .github/scripts/update_cloudflare_networks.py; .github/workflows/update-cloudflare-networks.yaml; .renovate/changeLogs.json5; CLAUDE.md; kubernetes/CLAUDE.md; kubernetes/apps/networking/CLAUDE.md; kubernetes/apps/crowdsec/crowdsec-bouncer/app/helmrelease.yaml; kubernetes/apps/networking/cloudflare-tunnel/ (ks.yaml, app/helmrelease.yaml, app/externalsecret.yaml); kubernetes/apps/networking/kustomization.yaml; envoy-gateway/config (ciliumnetworkpolicy-external.yaml, gateway-external.yaml, gateway-policies.yaml); provision/cloudflare (delete_stale_tunnels.sh, tunnel.tf, variables.tf); README.md. Every hit is removed, reworded to the towonel/PROXY v2 model, or justified as historical.
2. Manifest and config leftovers to check beyond the grep:
   - ExternalDNS: `--cloudflare-proxied` gone (Phase 4); `sources: [ingress, gateway-httproute]` — the repo has no Ingress object (2026-12-02), so drop `ingress` unless a consumer appears.
   - Gateway envoy-external: the dead `infrastructure.annotations` hostname is gone (Phase 4).
   - Comments that still describe the cloudflared trust anchor or numTrustedHops: 1 (gateway-policies.yaml, ciliumnetworkpolicy-external.yaml, crowdsec-bouncer).
   - networking CLAUDE.md guardrails written for the tunnel (`numTrustedHops: 1` / cloudflared-only ingress trust anchor, "Cloudflare Edge Conventions") rewritten for the agent → PROXY v2 chain.
   - .claude/skills/cloudflare-terraform and security-review references to the tunnel.
   - 1Password: `cloudflare` item fields no longer consumed (tunnel_*); the `towonel` item holds only consumed fields.
   - Terraform: `just cloudflare plan` → "No changes" after the removals; no orphan variables in variables.tf / .env.
   - Dead today, independent of the migration (repo audit of the ingress/DNS chain, 2026-12-02; cluster not checked):
     - envoy-external `http` listener (port 80), the `https-redirect` parentRef to envoy-external (gateway-policies.yaml, sectionName http) and port 10080 in CNP/envoy-external: cloudflared sends only `https://envoy-external…` and the CNP admits only cloudflared, so nothing reaches port 80; after the cutover this is NOT settled: the reference deployment (review 2026-12-04) shows the agent forwarding plain-HTTP streams to origin :80 regardless of the configured :443, while the operator described a 400 from our TLS listener — P10 decides (D10). Keep the envoy-internal redirect.
     - envoy.yaml: the two commented-out `# imageRepository:` lines (envoy-external and envoy-internal).
     - CNP/envoy-external ingress comment says "plus generic cluster pods", but the rule admits only cloudflared — rewritten with the Phase 4 CNP change.
   - ExternalDNS `logLevel: debug` → `info` (helmrelease.yaml; debug floods the log pipeline, nothing consumes it — owner decision 2026-12-02).
   - Consolidated checklist of every unused item found on 2026-12-02 (tick each off; the tunnel-bound ones are removed in Phase 5b and only verified here):
     - [x] Gateway envoy-external `spec.infrastructure.annotations` hostname + `&hostname` anchor (Phase 4 PR, de901bd29)
     - [x] ExternalDNS `ingress` source (no Ingress object in the repo) — 20b105edc
     - [x] ExternalDNS `--cloudflare-proxied` (Phase 4 PR, de901bd29)
     - [x] ExternalDNS `logLevel: debug` → `info` — 20b105edc
     - [x] envoy-external `http` listener, the `https-redirect` parentRef to envoy-external, CNP port 10080 — DROPPED 2026-12-06: P10 showed plain HTTP reaching :80 (301 from the redirect route), so they stay (D10)
     - [x] envoy.yaml: two commented-out `# imageRepository:` lines — 20b105edc
     - [x] CNP/envoy-external stale "plus generic cluster pods" comment (Phase 4 CNP change, de901bd29)
     - [x] ClientTrafficPolicy/envoy-external comments naming cloudflared (trust anchor, "cloudflared does not relay QUIC") — de901bd29, deb23aa45, 1b42dc28b
     - [x] kubernetes/apps/networking/cloudflare-tunnel/ (ks.yaml, app/: helmrelease, externalsecret, ciliumcidrgroup, kustomization) + its entry in kubernetes/apps/networking/kustomization.yaml (Phase 5b)
     - [x] .github/workflows/update-cloudflare-networks.yaml + .github/scripts/update_cloudflare_networks.py (Phase 5b)
     - [x] .renovate/changeLogs.json5 cloudflared rule + `/cloudflared/` in the .renovate/autoMerge.json5 platform list (Phase 5b)
     - [x] provision/cloudflare: tunnel.tf (incl. the `external` CNAME), firewall_rules.tf, delete_stale_tunnels.sh, tunnel variables in variables.tf + .env, the two `tunnel_*` notification policies, proxy-only zone settings (Phase 5b)
     - [x] 1Password `cloudflare` item: tunnel_* fields (Phase 5b)
     - [x] crowdsec-bouncer helmrelease comments naming cloudflared / CF-Connecting-IP (Phase 5b)
     - [x] networking CLAUDE.md guardrail: never enable http3 on envoy-external while proxyProtocol is on (D9c) — de901bd29
     - [x] Cloudflare zone settings http3 / 0rtt: proxy-only, removed with the Phase 5b zone_settings review
   - Audited clean on 2026-12-02: every Cloudflare Terraform variable, tfvars key, .env key and local is referenced; no manifest in kubernetes/apps/networking is missing from its kustomization.yaml; echo-server stays (Pocket ID client, P7 OIDC test).
3. Basic Memory (current-state notes only): docs/areas/networking, cloudflare, iam, k8s-workloads (exposure model) re-verified and `verified_at` bumped; open roadmaps that assume the tunnel ([[cloudflare-api-token-migration]], [[jellyfin-family-access]], egress-fqdn-allowlisting) updated or closed. Progress notes and ADRs are historical records: not rewritten — a superseded ADR gets a `superseded_by` relation instead.
4. README.md is human-owned (Hungarian): list the stale passages and ask before editing. DONE 2026-12-06 at the owner's request (bd83954b8): the ingress model, the components list and the Cloudflare section describe towonel + DNS-only Cloudflare; the tunnel and its firewall rules are named as being decommissioned. Phase 6 only re-checks that wording once Phase 5b lands.
Exit: the step 1 grep returns only justified historical hits; `just cloudflare plan` empty; flux-local / pre-commit green; BM area notes re-verified.

## Observability & operations
- Alerts: the four chart rules (EdgeLinkDown critical) routed through the existing Alertmanager → Pushover path; plus a towonel_agent_edge_path change notification if direct/relay flapping matters after D2.
- Dashboard: chart dashboard via GrafanaDashboard (folder Networking).
- External synthetic check (D3 — blackbox probe): split-horizon DNS sends in-cluster lookups of our hostnames to envoy-internal, so the probe targets the edge name instead: new blackbox module (e.g. `http_towonel_edge`) with `tls_config.server_name: idm.${PUBLIC_DOMAIN}`, a `Host: idm.${PUBLIC_DOMAIN}` header and `fail_if_not_ssl`; Probe CR (blackbox-exporter/app/probes.yaml pattern) with target `https://edge-eu.towonel.dev/.well-known/openid-configuration` (Pocket ID, public, not OIDC-gated, expects 200). The request hairpins home IP → edge → tunnel → envoy-external, so it exercises the whole public path and geo (home IP is HU). blackbox-exporter carries custom-egress: add an egress rule for public TCP 443. Alert: probe_success == 0 for 5m → Pushover. Known limit: it cannot alert when the home uplink itself is down (Pushover delivery leaves through the same uplink) — accepted.
- Runbook: DROPPED 2026-12-06 (owner) — not proportionate to the risk: single-operator homelab, a temporary public outage is acceptable and fails closed (no data loss, nothing opens up); the rollback steps live in Phase 4 and the failover touch points in the towonel-edge Probe comment and the D7 notes; it would go stale when the D5 window closes; detection is covered by TowonelAgentEdgeLinkDown and the towonel_edge_probe. The one real decision in a lasting outage (self-hosted edge vs re-enabling Cloudflare) is taken when it happens. Original item: "towonel edge down" → check EdgeLinkDown + operator status; > 30 min or unknown ETA → rollback (Phase 4 steps) while the rollback window is open; afterwards → self-host fallback or Cloudflare re-enable.
- Upgrades: read release notes (Phase 0 #8), bump chart + image digest together, watch reconnects for 24h. Before merging, verify the new image digest by hand: `cosign verify --key cosign.pub codeberg.org/towonel/towonel-agent@<digest>` (D8 — Flux verifies only the chart); on a key rotation, update cosign.pub in the same PR.

## Risks & mitigations
- Edge/rogue-issued cert for our hostnames (the edge operator controls :443, so TLS-ALPN-01 would pass) → Phase 1 narrows the CA set; Phase 5a pins issuance to our ACME account + dns-01 (D6 decides how CNAME'd hosts are covered). #7 is answered: passthrough is the only mode. CT monitoring stays dropped (no routine notifications).
- Another tenant claiming our hostnames on the shared edge → TLS errors (DoS) without a cert; with a cert see above. Phase 0 #1.
- Client-IP spoofing via XFF → PROXY required + numTrustedHops 0, tested (P3).
- Managed outage / shutdown / invite revoked → rollback path during the window, then self-host fallback (VPS: TCP 443, TCP 8443, UDP 51820, IPv6).
- Stream cap 256/agent and OOM history → 2 replicas, 512Mi, StreamsNearCap alert.
- Relay-path throughput (home-gallery media) → measure (P9); D2 directConnect if needed.
- Version skew agent ↔ managed hub → manual upgrades, Phase 0 #6.
- Volumetric DDoS → accepted homelab risk; emergency lever is re-proxying through Cloudflare.
- Cached HTTP/3 alt-svc (Cloudflare's, and envoy-internal's for the 13 dual-routed apps) makes browsers try QUIC against a TCP-only edge → stalls (D9, P11).
- Passthrough exposes envoy-external's TLS profile to real clients (minVersion 1.3 today vs Cloudflare's 1.2) → TLS-1.2-only clients fail (D11).
- A client-chosen IP reaching a consumer that reads the leftmost XFF entry (CrowdSec parser unverified, pingvin `TRUST_PROXY: true`) → Phase 2b, P12.
- A forged chart release → Flux cosign verification (D8).

## Decisions (2026-11-15)
- D1 Cutover shape: direct one-PR cutover of envoy-external, preceded by the Phase 3 smoke test (no pilot gateway).
- D2 Path: relay first (no inbound port); revisit directConnect + an OpenWrt UDP port-forward only if P9 shows the relay path is too slow. iroh hole punching may give a direct path anyway (towonel_agent_edge_path).
- D3 External check: in-cluster blackbox probe through the edge (see Observability).
- D4 CT monitoring: dropped 2026-12-01 (owner decision; it would alert on every routine shortlived renewal). CAA reinstated 2026-12-02 as Phase 1 + Phase 5a — preventive, no notifications (owner: alert only when something is wrong).
- D6 CAA coverage of CNAME'd hosts in Phase 5a: DECIDED 2026-12-02 — (B) keep the CNAME to the regional edge hostname and accept the gap (only the apex wildcard and idm pinned). (A), an A record to the edge IP with a pinned CAA, rejected: hardcoded operator IP, silent breakage on an IP change, blocks DNS failover.
- D7 Public target record renamed `external` → `edge`: DECIDED 2026-12-02 (owner). `edge.${PUBLIC_DOMAIN}` (Terraform, Phase 3) → regional towonel edge; `external` stays on the Cloudflare tunnel until Phase 5b. Cutover and rollback are the Gateway annotation alone, with no DNS write in the window; a regional failover (#9) is a one-record Terraform change on `edge`. Name is provider-neutral and matches towonel's own term.
- D5 Rollback window before Phase 5b: 4 weeks after the cutover — confirmed 2026-11-15 (originally gated the dropped Phase 5a).

## Decisions (2026-12-04, reference review — risk-weighted)
- D8 Cosign chart verification: ADOPT. Flux `OCIRepository.verify` with the towonel public key (towonel.dev/cosign.pub — identical to the reference repo's copy; chart and image 1.16.0 verified against it on 2026-12-04). Risk covered: a forged or tampered chart on the single public entry point of an alpha, single-maintainer project published to two registries. Failure is fail-safe (OCIRepository not Ready, HelmRelease stays on the old revision, no outage). Cost: one file plus a kustomization entry. The image is covered by the digest pin plus a manual `cosign verify` at each upgrade — admission-time image verification (a policy engine) is not worth adding for one workload.
- D9 HTTP/3: ADOPT. (a) Cloudflare zone `http3` off at least 24h before the window: every returning client has Cloudflare's h3 alt-svc cached (ma=86400), and the towonel edge has no UDP 443. (b) Drop `http3: {}` from envoy-internal: 13 apps are routed on both gateways, so a phone that picked up envoy-internal's alt-svc at home tries QUIC against the public edge on cellular — permanently, not just during the transition; today Cloudflare's own h3 hides it. The reference saw exactly this live (Firefox hangs). Cost: no QUIC on the LAN, no measurable loss. (c) Guardrail: no http3 on envoy-external while proxyProtocol is on — Envoy's proxy_protocol listener filter is TCP-only, and EG NACKs the whole xDS update, leaving the gateway on stale config (reference finding).
- D10 Port 80: ADOPT (keep, then decide). Keep the envoy-external http listener, its https-redirect parentRef and CNP port 10080 (now for the agent) through the cutover; P10 decides the Phase 6 removal. Cost zero; avoids broken first http:// visits if the managed edge forwards plain HTTP to :80 as the reference shows.
- D11 TLS floor on envoy-external: DECIDED 2026-12-06 — keep 1.3 (rationale recorded here only; manifests carry no migration history, b66bb5444). Cloudflare analytics 2026-11-05..12-05: 442 of 54,105 TLS requests (0.8%) on TLS 1.2; the 2026-12-03..06 breakdown shows NL/US/SG bots on idm (geo-dropped anyway) plus one HU curl. Original item: CHECK, default keep 1.3. 1.3 was chosen because only cloudflared connected; under passthrough real clients negotiate with it, while Cloudflare accepts 1.2 today. Keep 1.3 unless the Cloudflare analytics (Phase 3 step 5) show legitimate 1.2 traffic, otherwise set 1.2 (EG's default AEAD cipher set). Supporting evidence for 1.3: the same family devices already use envoy-internal at 1.3 on the LAN. Re-check for TVs in [[jellyfin-family-access]].
- D12 Split-horizon DNS leak: VERIFY ONLY (Phase 3 step 7). The reference's router forwarded AAAA/HTTPS queries for locally overridden names upstream, and the public CNAME pulled LAN clients out to the edge. Impact here would be performance only (hairpin via the edge; geo passes with the HU home IP), so no pre-emptive change; the A record stays rejected (D6).
- Rejected from the reference: `numTrustedHops: 1` next to PROXY (trusts a client-supplied XFF entry — our D-decision of numTrustedHops 0 stands); a separate envoy-towonel gateway and ExternalDNS instance (an artefact of their parallel migration; D1); an A record to the edge (D6); PDB, topology spread and two envoy replicas (single node; EG's rolling update surges the new pod before removing the old); their access-log format (ours already logs the detected and direct address plus XFF); their reloader `auto` annotation (ours is per-secret).

## Acceptance criteria
1. Every public hostname is served via towonel with our certificate (checked per host).
2. A forged X-Forwarded-For does not change the client IP seen by geo, CrowdSec and rate limiting.
3. Non-HU request → 403; GitHub webhook redelivery → 200.
4. Agent alerts + external uptime check live and tested.
5. Revert PR prepared and reviewed before the window; rollback (no Terraform step, D7) executable within 15 minutes.
6. Phase 1: DoH shows `issue`/`issuewild letsencrypt.org` at the apex; forced renewals of both cert-manager certificates succeed; second plan empty.
7. Phase 5a: issuance with a foreign Let's Encrypt account is refused with a CAA error; production renewals keep working; no new alert rule was needed.
8. Phase 2b / P12: every client-IP consumer in the inventory records the real client IP, a forged XFF changes none of them, and a non-agent pod cannot reach envoy-external.
9. D8: the towonel OCIRepository reports a verified signature; a wrong key blocks the upgrade without an outage.
10. D9 / P11: no QUIC stall on a home → cellular switch; envoy-internal sends no alt-svc.

## Review log
- 2026-11-15 review: (1) CAA pin void under Universal SSL → Phase 1 split into CT first, CAA in Phase 5a; (2) project activity corrected (registry 1.13.7 built 2026-11-13; Codeberg repo is a stale mirror); (3) chart 1.13.7 read: 256-stream cap, OOM history, shipped alerts/metrics, image registry choice; (4) pilot completed: CCNP ingress-from-gateway-external gap, EnvoyProxy geo copy, ExternalDNS gateway filter and record handover order, echo reused for OIDC; (5) cutover ordering, disruption window and rollback order made explicit; (6) decommission inventory from a repo grep; (7) client-IP chain grounded in EG geoip.go + live CRD docs; (8) decisions D1–D4 applied: pilot gateway replaced by a no-risk smoke test, tests moved after the cutover with abort criteria, edge-targeted blackbox probe, Cloudflare CT Monitoring; (9) aligned with the same-day removal of the Cloudflare country rule (a5fb33272) and the GeoGateFalsePositive alert (61639a775).
- 2026-12-01: CAA pinning and CT monitoring dropped (owner decision; the caa-ct-monitoring roadmap was abandoned too): Phase 1, Phase 5a, D4 and the CAA/CT acceptance criterion removed; phase numbers kept.
- 2026-12-02: full read of towonel.dev/docs (22 pages) and the console OpenAPI specs (user + operator, v1.16.0); Phase 0 answers recorded; CAA reinstated (Phase 1 allow-list, Phase 5a pinning, D6) without CT; chart target 1.16.x; managed tunnel created. Design of the CAA phases taken from the abandoned caa-ct-monitoring note (git f1064c0c6^). Later the same day: D6 decided (CNAME, accept the gap), failover analysis under #9, D7 (`external` → `edge`; `edge` created in Phase 3, cutover/rollback without a DNS write); the Gateway's `infrastructure.annotations` hostname found dead (no reader) and dropped in the cutover PR; Phase 6 cleanup sweep added (owner request).
- 2026-12-04: reference implementation review (github.com/jameswynn/home-ops-public, branch public — self-hosted hub on a VPS, chart 1.16.0, separate envoy-towonel gateway). Risk-weighted adoption D8–D12; Phase 2b (client-IP and trusted-proxy re-audit, owner request) added with a repo inventory of 11 consumers; P10–P12 and AC8–AC10 added; Phase 6 port-80 removal made conditional. Same day: D9 (a)+(b) executed ahead of the window (68666fe98).

## Effort
L — Phase 0 depends on the operator; Phases 2–3 ~1.5 days; Phase 4 ~2–3h window incl. tests; Phase 5b ~half day.

## Related

- relates_to [[networking]]
- relates_to [[cloudflare]]
- relates_to [[iam]]
- relates_to [[cloudflare-api-token-migration]]
- relates_to [[onprem-geoip-country-filter]]

## Update — 2026-11-15: CrowdSec local-deny whitelist and the cutover

- [fact] CrowdSec now ignores Envoy local denies (RBAC 403, route_not_found) by response_code_details only ([[crowdsec-envoy-local-deny-whitelist]]), independent of the client-IP model, so the PROXY v2 switch needs no CrowdSec change. Without Cloudflare the volume of geo-denied foreign scanning grows; those requests stay out of CrowdSec by design. A cutover misconfiguration that makes every request an RBAC 403 also leaves CrowdSec blind on envoy-external — detect it with the P-tests, not with CrowdSec.

## Update — 2026-12-02: docs + OpenAPI review, tunnel created, CAA reinstated

### Managed tunnel (created 2026-12-02 08:41 in the console)
- [fact] Region EU, failover regions CA + SG; DNS target `edge-eu.towonel.dev` (the console also shows an edge IPv4 as an alternative target — keep the CNAME; D6 decided against the IP on 2026-12-02). Docs list per-region targets: EU `edge-eu.towonel.dev`, CA `edge-na.towonel.dev`, SG `edge-apac.towonel.dev`.
- [done] 2026-12-05 (owner): wildcard claimed, invite expiry set to never, token + tenant/tunnel IDs in 1Password item `towonel` (vault HomeOps; fields TOWONEL_INVITE_TOKEN, TOWONEL_TENANT_ID, TOWONEL_TUNNEL_ID, hostname). Original todo: claim `*.${PUBLIC_DOMAIN}` on the invite (hostnames are first-come, see #1); make sure the invite token never expires (finite expiries are capped at 30 days → the tunnel would stop); store the token in 1Password (item `towonel`).
- [done] 2026-12-02: TOTP 2FA and a passkey enabled on the console account (it can add/remove hostnames and delete the tenant).

### Phase 0 answers from the docs (22 pages) and the OpenAPI specs (user + operator, v1.16.0)
- [answer] #1 Ownership: the hub rejects a hostname already claimed by another tenant (`409 "A hostname is already owned or reserved"` on POST /v1/invites, `409 "already claimed"` on POST /v1/invites/{id}/hostnames) — first come, first served. No DNS proof of ownership is documented, so a squatter could claim our names first (DoS, not a certificate). Wildcard vs exact precedence across tenants: still undocumented → ask.
- [answer] #2 Wildcard SNI: supported (managed docs `*.alice.example.eu CNAME edge-eu.towonel.dev`; chart example `hostname: "*.example.dev"`).
- [answer] #3 Two replicas: recommended ("run several for redundancy"; chart example replicas 2; each replica is its own edge session).
- [answer] #4 Egress: edge iroh QUIC UDP 51820, hub API 8443, relay URL handed out by the hub at bootstrap (self-hosted relay example: TCP 8443 + UDP 7842). Managed endpoints not listed → Phase 2 Hubble capture decides.
- [answer] #5 Limits: no managed numbers; community guidelines: "Please don't monopolise shared capacity … If you expect heavy or sustained traffic, consider self-hosting your own edge … Persistent over-use may be rate-limited." Self-hosted defaults: 1000 connections/tenant, 50 000 in-flight, UDP idle 60 s; TCP idle timeout undocumented. Port 80: the optional edge HTTP listener is "disabled unless set"; per the operator (Matrix, 2026-10-17) the edge is a dumb proxy and plain HTTP reaches the same origin port → our TLS listener answers 400; no edge redirect. HSTS covers returning browsers.
- [answer] #7 Terminate mode: "Passthrough … The only mode, and the default" (docs/agent/tls-modes) — resolved; the agent does not terminate either (operator, 2026-10-26).
- [open] #6 version policy: not documented.
- [answer] #8 Release notes (2026-12-06): upstream releases with full notes live on git.ow-ops.eu/towonel/towonel (Forgejo API reachable without Anubis, v1.16.0 present); the codeberg.org repo (not a mirror per its API, origin git.erwanleboucher.dev) stops at v1.6.1. Renovate now embeds them: .renovate/changeLogs.json5 hostRule git.ow-ops.eu → forgejo + sourceUrl for `/towonel/` (54e215e5e).
- [open] #9 (new) Failover regions: the invite can list failover regions the agent also dials; clients still resolve `edge-eu` → does failover change anything for clients without a DNS change? The operator calls it "only a failover", not multi-region. Analysis 2026-12-02 (docs + OpenAPI; not confirmed by the operator): `failover_regions` makes the agent keep live sessions to the CA and SG edges too, so those edges can already route our SNI; nothing in the docs moves clients there — `edge-eu` is a per-region name, no anycast/GeoDNS is documented. Working assumption: failover is a manual DNS switch of the single target record to `edge-na`/`edge-apac` (Terraform apply, minutes, no agent change). The HU geo gate and client IP still work via PROXY v2. Ask the operator whether `edge-eu` itself is repointed on an EU outage.

### Other facts relevant to the plan
- [fact] PROXY v2 is always prepended in passthrough; per-service `"proxy_protocol": "none"` exists (Phase 3 smoke test relies on it). The docs' Envoy Gateway example uses `proxyProtocol: { optional: true }`; we keep the stricter required `proxyProtocol: {}`.
- [fact] Invite API: `expires_in_secs` empty/0 = never, finite values capped at 30 days; revoking the invite removes the tenant; status pending/claimed/revoked. `GET /v1/invites/{id}/status` lists live edges per region (optional monitoring input; API key `twk_…` as Bearer).
- [fact] Console accounts support passkeys, TOTP, API keys, Codeberg OIDC (email taken from the Codeberg account).
- [fact] Agent: `TOWONEL_AGENT_TRUSTED_EDGES` pins an edge during an incident; health/metrics on :9090; `mesh.enabled` turns the Deployment into a StatefulSet with a PVC (only if the private network is used).
- [fact] Paid ports: raw TCP/UDP listen ports are pay-what-you-want (operator 2026-11-21: "raw TCP port forwarding will be paid, while HTTP(S) remains free — yep"); API: per-user `port_quota`, ports < 1024 operator-only. Not used by this plan.
- [fact] Private network (mesh): Tailscale-like overlay (100.64.0.0/10, `<device>.towonel.internal`), CLI documented for Linux; managed exit nodes off. Not part of this plan; a possible owner-only admin path later.
- [fact] Managed service opened for registration (operator announcement, late 2026-11); the community guidelines still say invite-only alpha, ToS/Privacy Policy "before public launch". Not allowed: infringing/pirated content, open proxies, etc. (French/EU law).
- [fact] Funding: Open Collective `ow-ops` (non-profit association, Europe) is the channel the operator names for towonel; Ko-fi/Liberapay are personal. The maintainer also works on Sable (a Matrix client) — bus-factor risk unchanged or slightly higher; the self-host fallback stays the mitigation.
- [fact] No Terraform/OpenTofu provider exists (registry search 2026-12-02). Recommendation: DNS stays in the Cloudflare Terraform (`edge` CNAME → edge-eu per D7; D6 keeps it a CNAME); the tunnel/invite is created once in the console and its token lives in 1Password. A generic REST provider is not worth it: the invite token is returned once (it would land in state) and the API is an unversioned alpha.
- [fact] Both registries (codeberg.org and git.ow-ops.eu) carry agent image + chart 1.16.0 (2026-12-02).
- [fact] `edge-eu.towonel.dev` and `towonel.dev` publish no CAA (DoH, 2026-12-02).

## Update — 2026-12-04: reference implementation review

- [source] github.com/jameswynn/home-ops-public, branch `public` (single squashed commit "Mirroring repository with clean history", 2026-12-04 — no history to learn from). Files: core/networking/towonel-agent/app/*, core/networking/envoy-gateway/proxy/{gateway-towonel,client-traffic-policy,envoy-proxy}.yaml, core/networking/external-dns/app/helmrelease-cloudflare-towonel.yaml, docker/vps/02-towonel/docker-compose.yaml.
- [fact] Their setup: self-hosted towonel-node 1.16.0 (hub + edge) on a VPS, not the managed edge; agent chart 1.16.0, replicas 2, ServiceMonitor + PrometheusRule + dashboards enabled; agent services `*.domain` and the apex as separate entries → envoy-towonel:443 with `proxy_protocol: "v2"` (a string enum: "none" | "v2").
- [fact] `*.domain` does not match the bare apex; without an apex entry the edge closes the connection with no certificate. Not relevant here (our apex lives at the external web host); needed only if a public route ever lands on the apex.
- [fact] Their comment: the agent forwards plain-HTTP streams to origin :80 regardless of the configured `origin: …:443`; without an http listener the agent logs `failed to connect to origin …:80`. Their edge runs with an HTTP listener enabled (`TOWONEL_EDGE_HTTP_LISTEN_ADDR`) → D10.
- [fact] Their comment: HTTP/3 next to `proxyProtocol` makes EG NACK the xDS update (no proxy_protocol listener filter for the QUIC listener), leaving the gateway on stale config; envoy-internal's h3 alt-svc made phones hang on cellular against the TCP-only edge (found 2026-11-03) → D9.
- [fact] Their comment: RouterOS static DNS entries match on name AND type, so AAAA and HTTPS/SVCB queries for locally overridden names go upstream, and a public CNAME then pulls the client out to the edge (measured ~45% of AAAA, 20/20 HTTPS queries) → they publish A records; for us → D12 (verify only).
- [fact] cosign: towonel.dev/cosign.pub is byte-identical to the key in their repo; `cosign verify --key` succeeds for codeberg.org/towonel/charts/towonel-agent:1.16.0 (manifest sha256:08885a6c…) and codeberg.org/towonel/towonel-agent:1.16.0 (sha256:66b82df2…), with tlog entries (2026-12-04).
- [fact] Self-host fallback reference (their compose): towonel-node with `TOWONEL_HUB_ENABLED`, `TOWONEL_EDGE_ENABLED`, `TOWONEL_EDGE_PROXY_PROTOCOL=true`, edge TLS 4443 and HTTP 4480 (behind the VPS's 443/80), hub API 8443, iroh UDP 51820, relay 3478/udp + 5349/tcp, `TOWONEL_INVITE_HASH_KEY` as the only secret, 512M memory limit. Starting point of the self-host runbook if the managed service goes away.
- [fact] Repo facts behind the decisions (2026-12-04): Cloudflare zone `http3` on and `0rtt` on, `min_tls_version` 1.2 (provision/cloudflare/zone_settings.tf); CTP/envoy-internal `http3: {}`; CTP/envoy-external TLS minVersion 1.3 with the comment "only cloudflared … reaches this listener"; 13 apps have routes on both gateways; envoy-external and envoy-internal run 1 replica each; no OCIRepository in the repo uses `verify:`; flux-system has no namespace CNP (cluster-wide CCNPs apply).

## Update — 2026-12-06: cutover executed off-LAN, P3 incident and client-IP redesign

- [event] 06:5x cutover pushed (de901bd29, 4af54a6e1); ExternalDNS flipped all 10 hosts to `edge` → edge-eu.towonel.dev within 151 s. P1 passed via the edge IP (our Let's Encrypt YE1 certificate on every host, apps 200/302).
- [incident] P3 FAILED: a Globalping probe in Germany got 403 without a header and 200 with `X-Forwarded-For: <own HU IP>` — the HU geo gate (and CrowdSec, rate limit) could be bypassed. Owner decision: no rollback, investigate live.
- [cause] EG v1.10.0 (internal/xds/translator/listener.go, geoip.go): any `clientIPDetection.xForwardedFor.numTrustedHops`, 0 included, installs Envoy's xff original-IP-detection extension and turns `use_remote_address` off; `xffNumTrustedHops()` maps both 1 and 0 to 0 extension hops (envoy#34241 compat), and 0 hops trusts the rightmost entry of the incoming, client-controlled XFF; the PROXY v2 address only counted without XFF. The Phase 2b "numTrustedHops 0 never trusts XFF" assumption was false. Peer repos reached the same conclusion (kondanta/homelab comment; chrede88, swibrow run no clientIPDetection) but none of them use geo authorization.
- [incident] Fix 1 (4b5db2dbf, no clientIPDetection): spoofing closed, but every client got the geo RBAC 403 (DE and 3 HU ISPs). Per Envoy source a no-XFF request should resolve to the same connection address in both modes; cause of the use_remote_address difference NOT verified (needs the access log). Owner accepted the temporary outage.
- [fix] Experiment (94aa4d7b1): `clientIPDetection.customHeader: x-home-ops-client-ip` with that header stripped by earlyRequestHeaders (early mutations run before IP detection, conn_manager_utility.cc:126) → geo works again: HU 5/6 probes 200 (the 6th, MAXKO AS211619, is a Croatian datacenter range per GeoLite), DE 403 plain / forged XFF / forged detection header.
- [incident] custom_header detection always skips the XFF append (custom_header.cc), and the CrowdSec bouncer v0.8.4 `ExtractRealIP` trusts XFF, then X-Real-IP, before the source address → CrowdSec bans were evadable with a forged XFF while the experiment ran.
- [fix] Final (deb23aa45): earlyRequestHeaders `set` x-home-ops-client-ip and X-Forwarded-For to `%DOWNSTREAM_REMOTE_ADDRESS_WITHOUT_PORT%` (the PROXY v2 source) and `remove` X-Real-IP; customHeader detection reads the stamped header. Detection, geo, rate limit, CrowdSec and every app get the real client in a single-entry XFF (also resolves the pingvin leftmost-XFF finding). Benign failure mode if the formatter were not evaluated: detection falls back to the connection address, the bouncer skips the unparsable XFF. External re-test after deb23aa45: DE 403 plain / forged XFF / forged detection header / forged X-Real-IP; HU 4/5 probes 200 (MAXKO 403) and own HU 200 via the edge IP.
- [state] envoy-external is live on towonel; cloudflared at 0 replicas; `external` still targets the tunnel (rollback = revert de901bd29 + the later CTP commits).
- [todo] At home (cluster): (1) access log — `downstream_remote_address` = client, `x-forwarded-for` = single real client, `geo_country` HU; explain the use_remote_address 403 (IPv4-mapped PROXY address or other); (2) P5 CrowdSec: `cscli decisions add --ip <own IP>` → 403 ext_authz_denied, and a forged XFF carrying a banned IP must still be blocked; (3) P12 matrix incl. paperless/pocket-id/sure audit IPs; (4) Hubble: non-agent pod → envoy-external :10443 DROPPED; (5) P6 rate limit, P7 OIDC, P8 protocols, P10 port 80, P11 HTTP/3; (6) GitHub webhook redelivery 200; (7) the Phase 1/2/2b/3 open live checks; (8) D11 TLS floor; (9) envoy-internal carries the same xForwardedFor flaw (numTrustedHops 0 → client-chosen IP for CrowdSec/rate limit on the LAN) — fix after (1) explains the use_remote_address behaviour.

- [done] 2026-12-06 D3 probe (fe46f3ee6): blackbox module `http_towonel_edge` (edge-eu.towonel.dev, SNI + Host idm, fail_if_not_ssl, 200 only, no redirects), Probe `towonel-edge` (job towonel_edge_probe, 60s) and a CNP toFQDNs rule to edge-eu.towonel.dev:443. Alerting reuses `BlackboxProbeFailed` (probe_success == 0 for 2m, critical → Pushover); no new rule. A probe-shaped request from outside returned 200 with a valid certificate. Open: `probe_success{job="towonel_edge_probe"} == 1` live (cluster). A regional failover must update the probe target and the CNP FQDN together with the `edge` record.

- [follow-up] 2026-12-06: the client-IP mechanism on envoy-external is a workaround (early-header stamp + customHeader); the long-term replacement and the envoy-internal fix are tracked in [[envoy-client-ip-detection]].

## Update — 2026-12-06: Grafana published on envoy-external

- [decision] Grafana is published on envoy-external next to envoy-internal (owner request 2026-12-06). This overrides the earlier "LAN-only permanently (D6 override)" route comment. CrowdSec web UI stays LAN-only: it can delete decisions and allowlists (it can switch off the protection plane), it has a broad local-auth surface (setup, password + TOTP, passkeys, user management) in Hono, which R8 does not model, and Grafana already shows the CrowdSec dashboards.
- [fact] Gate stays native (Grafana generic_oauth with Pocket ID, infra_admins → Admin, otherwise role None, role_attribute_strict). Behind it: HU-only geo gate + CrowdSec extAuth/AppSec on envoy-external-edge, default rate limit tier.
- [fact] Route deny filter (grafana-deny-403): any Basic auth header; POST `/login/?`; `/api/user/(signup|invite/complete|password/(send-reset-email|reset))(/.*)?`; `/metrics` (unauthenticated; the ServiceMonitor scrapes the Service). The provisioning admin is a local password account, so POST /login and Basic auth must never reach Grafana from outside.
- [fact] Route auth guard: clients.yaml grafana declares framework go + local_auth_deny; lint.sh R8 gained framework `go` (path + trailing slash: Grafana's router in pkg/web/tree.go trims the trailing slash and is case-sensitive), with fixture tests.
- [fact] Hardening in grafana.ini: public_dashboards.enabled false, snapshots.enabled false (both serve data without a login), security.cookie_secure true. Pod label ingress.home.arpa/allow-gateway-external added (CCNP ingress-from-gateway-external).
- [verified] 2026-12-06, live (a3e862037), from mobile data and from home via the edge (--resolve to edge-eu; Grafana logged the home public IP, so PROXY v2 works): GET /login 200; /login/generic_oauth 302 to idm (PKCE S256, Secure HttpOnly cookies); unauthenticated API 401; POST /login, /login/, //login, ?x=1 → 403 (route filter); POST /login%2F → 307 to /login/ → 403; POST /LOGIN, /Login → Grafana handler=notfound, 302 to /login (no auth path); Basic auth (any case) 403; signup, signup/step2, invite/complete, password reset 403; /metrics 403; /api/snapshots/x "Dashboard Snapshots are disabled"; route Accepted on both gateways; envoy-external-edge Accepted+Merged (allow-hu, default Deny), no route-level SecurityPolicy on grafana. No CrowdSec decision against the test IPs. Foreign-IP geo deny verified the same day with check-host.net (12 nodes): NL, IT, AT, PT, UA x2, IR, AZ, BR, SG → 403 rbac_access_denied_matched_policy[DENY] with the matching geo_country in the envoy-external access log (RO node timed out on its side). The HU node (45.9.168.235) passed geo and got 403 ext_authz_denied: its 45.9.168.0/24 hosting range is on the CrowdSec blocklist-import ban list — expected.
- [fact] CrowdSec web UI stays LAN-only; its password login is now pinned off in config (CONFIG_AUTH_PASSWORD_LOGIN_ENABLED "false", 363a9335c). It was already off through the UI setting in the database. Live: /api/auth/status passwordLoginDisabled true, POST /api/auth/login → 403 "Password login is disabled", OIDC login 302.

## Update — 2026-12-06 (afternoon): at-home live checks

- [verified] Agent: 1 pod, `towonel_agent_edge_session_state` 1 on three edges (EU + the CA/SG failover sessions), `edge_path` = direct on all three (iroh hole punching; relay unused → D2 settled, no port-forward), streams_active 0, one forward_error since start. OCIRepository towonel-agent `SourceVerified=True` (D8). `probe_success{job="towonel_edge_probe"}` 1 and min over 6h 1 (D3). No Towonel* alert fired.
- [verified] Todo (1) access log, 400 envoy-external lines: `downstream_direct_remote_address` = agent pod on every line, `x-forwarded-for` a single entry equal to the detected client on 398/400 (the 2 others: `path_normalization_failed` local replies, before the early header stamp). The PROXY source renders as plain IPv4, so the IPv4-mapped hypothesis for the Fix-1 geo 403 is falsified; the real cause stays open in [[envoy-client-ip-detection]]. Side note: `geo_country` is null on proxied requests (the internal header is gone at log time), set only on local replies — pre-existing, not a migration issue.
- [verified] P1: all 11 envoy-external hosts (live HTTPRoute list) present our Let's Encrypt certificate via 54.36.18.175 with the expected app status.
- [verified] P5: `cscli decisions add --ip <home IP> --duration 5m` → 403 `ext_authz_denied` plain AND with forged `X-Forwarded-For: 1.2.3.4` + `X-Real-IP: 1.2.3.4`; the log shows the real IP in a single-entry XFF; decision deleted → 302 again.
- [verified] P6: 800 requests to recipes (default tier 600/min) → 633×200, 167×429 `local_rate_limited` keyed on the real client IP. [observation] on OIDC-gated hosts (echo) 3300 requests in 4 s gave 3300×302 and no 429: the oauth2 filter answers the unauthenticated redirect before the local rate limit. Cheap local reply, no backend reached — recorded, no action.
- [verified] P10 / D10: plain `http://` via the edge → 301 to https from the envoy-external https-redirect route (log: direct_response, real client IP). The agent forwards plain HTTP to :80 → the http listener, the https-redirect parentRef and CNP port 10080 STAY; the Phase 6 removal item is dropped.
- [verified] P12 network row: a busybox pod in networking (no agent label) → envoy-external 10443 and 10080: Hubble `DROPPED … INGRESS POLICY_DENIED` (18 each); pod deleted. Bouncer row covered by P5; Envoy row by todo (1).
- [verified] D12: the LAN resolver returns only 192.168.1.18 for A/HTTPS of grafana and docs (no AAAA); the public CNAME chain does not leak.
- [verified] P11 (partial): envoy-internal responses carry no `alt-svc`. The phone home→cellular test is open (owner).
- [verified] Todo (6): GitHub webhook deliveries after the cutover → 200 via_upstream from GitHub source IPs.
- [verified] Grafana external (from the home IP via the edge): /metrics, /api/user/password/send-reset-email, POST /login and Basic auth → 403; GET /login → 200.
- [verified] Phase 1 / AC6: forced re-issuance (cmctl-equivalent Issuing condition) of horvathzoltan-me and pocket-id-tls succeeded under the CAA allow-list (rev 44→45, 29→30, notBefore 2026-12-06 13:25 UTC, issuer YE2); the edge serves the new certificate.
- [verified] P7 (part): Pocket ID passkey login via the public path works (owner, 2026-12-06). Note: the P6 burst raised EnvoyRateLimited once (expected, test-induced).
- [verified] Owner, 2026-12-06: P7 complete (gateway-oidc via echo + passkey), P11 OK (home Wi-Fi → cellular, no hang), Grafana from mobile data OK (OIDC login, foreign IP 403). P8 SKIPPED by owner decision (no test data for the >100 MB upload; WebSocket / long-idle untested).
- [verified] P12 app rows (app logs, last 3–24 h): pocket-id logs the real public client IPs (home + mobile); its only pod-IP sources are the in-cluster blackbox `idm` probe and envoy-external's own oauth2 token exchange (server-to-server, expected). sure-server (Rails "Started … for") logs real public IPs. mealie logs real public IPs on the external path and LAN client IPs via envoy-internal. paperless logs a client IP only on a failed login (none in 72 h; password login is denied at Envoy) — not observable, accepted. CrowdSec raised no scenario alert in 6 h (only the manual P5 decision), so the alert-source row rests on the parser source analysis (row 5) plus the access log's `downstream_remote_address` = real client.
- [state] Every Phase 4 test is done or explicitly skipped (P8). Remaining: [[envoy-client-ip-detection]] (envoy-internal XFF flaw, durable envoy-external mechanism), Phase 0 #6/#8/#9 operator questions, then after the D5 window (2027-01-03) Phase 5a, 5b and 6.
- [superseded] Owner-side list below closed by the entries above: P7 gateway-oidc login (echo), P8 (WebSocket, >100 MB upload, idle >10 min), P11 phone test, P12 app audit rows (paperless/pocket-id/sure), Grafana OIDC + foreign-IP 403 from mobile data; todo (9) envoy-internal XFF → [[envoy-client-ip-detection]]. Then the D5 window (4 weeks from 2026-12-06) gates Phase 5a/5b.

## Update — 2026-12-06: release notes review (v0.0.44 … v1.16.0, git.ow-ops.eu)

Source: all 70 releases via the git.ow-ops.eu Forgejo API (2026-12-06). Mapped against the open Phase 0 questions and plan assumptions.

- [answer] #8 Release notes: git.ow-ops.eu/towonel/towonel releases (git-cliff changelog per tag). v1.7.0 "Publish to git.ow-ops.eu alongside codeberg" is where the Codeberg release page stops; v1.11.0 switched the chart's default image repo to ow-ops, Codeberg stays a published registry (our pin).
- [partial] #1 Ownership/precedence: v0.1.15 "Harden wildcard hostname authorization", v0.1.29 "single-label wildcard authz, SNI/Host route-key guards", v1.0.0 "Allow tenants to delete hostnames they no longer own". So `*.${PUBLIC_DOMAIN}` covers exactly one label (a.b.domain is not ours by the wildcard). Cross-tenant exact-vs-wildcard precedence still undocumented → ask stays.
- [partial] #4 Egress: v1.12.0 adds a TLS 1.3-over-TCP tunnel transport the agent falls back to when QUIC cannot connect (edge "serves and advertises" the listener; port not stated). Our agent is on QUIC/direct today; the fallback only matters if UDP egress breaks — the agent's allow-world egress already covers TCP. No CNP change.
- [partial] #5 Limits: no managed figures. Relevant behaviour: v0.1.15 per-tenant max connections; v0.1.24 lowered the agent stream cap; v1.8.0 "Size stream cap for connections and fail fast on saturated agents"; v1.11.2 releases forwarding tasks when a saturated session closes. Port 80: v0.1.24 "Restore :80 listener for ACME HTTP-01 and plain-HTTP routing" — consistent with P10 (plain HTTP reaches our :80 → 301), D10 settled.
- [fact] Memory/OOM history: v1.13.6 "Use jemalloc in the node binary to return freed memory", v1.13.4 "Recover stalled sessions and expose QUIC stats", v1.13.7 QUIC stream coalescing fix — the OOM/stall fixes behind the 512Mi limit predate our 1.16.0; keep the limit, revisit with live memory data.
- [fact] IPv6: v1.12.0 "(edge) Take the PROXY v2 destination so v6 clients behind a v4 hop connect". edge-eu has AAAA (2001:41d0:305:2100::1:851e). Live 2026-12-06: v6 clients reach envoy-external with their real v6 address, single-entry stamped XFF and a resolved geo country (PL/GB/US → 403 rbac). The v6 rate-limit tiers are therefore live paths, not dead config.
- [fact] Phase 5a input: v0.1.24 says the edge answers ACME HTTP-01 on :80, so besides TLS-ALPN-01 the edge operator could also pass HTTP-01 for any CNAME'd host. The D6 gap is unchanged in kind (non-pinned hosts inherit the apex `issue letsencrypt.org`); pinning `validationmethods=dns-01` + accounturi on the apex wildcard and idm closes both methods there. v0.1.6 "Make letsencrypt accounturi public for transparency": the operator publishes its own LE account URI.
- [not relevant] v1.16.0 "(hub) Key client IP on the first untrusted X-Forwarded-For hop" — hub API rate limiting only, not the edge → agent → PROXY v2 path.
- [open] #6 version policy (no compatibility statement anywhere; v1.15.0 "push the signed edge set to agents" shows hub→agent protocol coupling — keep agent upgrades manual and prompt), #9 failover (v1.6.1 orders region candidates by the tenant's primary region; v0.1.28 removed default failover regions; nothing on repointing edge-eu for clients), #1 precedence.

- [decision] 2026-12-06 (owner): Phase 0 #1 (cross-tenant precedence), #6 (version policy) and #9 (failover repointing) are dropped — not asked, accepted as unknowns. Phase 0 is closed.
- [verified] 2026-12-06 D9 live: envoy-internal Service exposes only 80/TCP + 443/TCP (no UDP 443); CTP envoy-internal + envoy-external Accepted with no http3; EnvoyPatchPolicy envoy-internal/external Accepted + Programmed. Phase 2b live check covered by P12 (pocket-id real IPs). Phase 3 S3' superseded by the live cutover (agent → envoy-external traffic flowing).
- [decision] AC9 negative test (wrong cosign key blocks the upgrade without an outage) DROPPED by the owner 2026-12-06; the positive path is proven live (OCIRepository `SourceVerified=True`).

## Update — 2026-12-10: closed early (Phase 5a, 5b, 6)

- [decision] Owner, 2026-12-10: do not wait for the D5 rollback window (until 2027-01-03); finish and close the item now. Rollback to the Cloudflare tunnel is no longer possible after this.
- [decision] Phase 5a reduced (owner, 2026-12-10): `idm.${PUBLIC_DOMAIN}` is an ExternalDNS CNAME (idm → edge → edge-eu.towonel.dev, DoH 2026-12-10), and a CAA record cannot sit next to a CNAME, so the planned per-name idm pin is impossible under D6 (B). An apex `issuewild` pin adds almost nothing: a wildcard needs DNS-01, and whoever can write DNS can rewrite CAA too. Done instead: Universal SSL off (`cloudflare_universal_ssl_setting` enabled false in zone_settings.tf), which removes the injected comodoca/digicert/pki.goog/ssl.com issuers and leaves only `letsencrypt.org` (Phase 1 records). No accounturi pin; AC7 dropped. The D6 gap (edge operator could pass HTTP-01/TLS-ALPN-01 for a CNAME'd host under the unpinned apex `issue`) stays accepted. The clusterissuer.yaml annotation (step 5) is not needed without a pin.
- [done] Phase 5b in the repo (not committed, owner commits): deleted kubernetes/apps/networking/cloudflare-tunnel/ (ks, helmrelease, externalsecret, CiliumCIDRGroup cloudflare, kustomization) and its networking kustomization entry; .github/workflows/update-cloudflare-networks.yaml + .github/scripts/update_cloudflare_networks.py; the cloudflared changelog rule and the `/cloudflared/` auto-merge platform entry; provision/cloudflare tunnel.tf (tunnel, 1Password write-back null_resource, proxied `external` CNAME, output), firewall_rules.tf (GitHub hooks list + zone WAF ruleset), managed_transforms.tf, delete_stale_tunnels.sh, the CF_TUNNEL_* variables and .env lines, the two tunnel_* notification policies, the now unused http + null providers and the github_ip_ranges data source.
- [done] zone_settings.tf review: nothing is proxied any more (every record DNS-only), so every proxy-only setting left Terraform (ssl, always_use_https, min_tls_version, tls_1_3, 0rtt, http3, brotli, security_level, browser_check, challenge_ttl, privacy_pass, caching/optimization/content-protection settings, ipv6, websockets, max_upload, …) together with the bypass_cache ruleset and cloudflare_bot_management. Kept: DNSSEC. Note: removing a cloudflare_zone_setting from Terraform only drops it from state; the values stay on the zone, harmless without proxied records.
- [done] 1Password: tunnel_name, tunnel_id, tunnel_secret deleted from item `cloudflare` (vault HomeOps) on 2026-12-10. Until the Kubernetes removal is pushed, ExternalSecret networking/cloudflare-tunnel fails to sync (replicas 0, no traffic impact; owner accepted).
- [skipped] API token revocation: [[cloudflare-api-token-migration]] has not landed (the provider still uses the global API key), so there is no scoped token to trim.
- [done] Phase 6 sweep: grep (excluding .git, basic-memory, .terraform) now returns only justified hits — the "Cloudflare Access is retired" guardrails (provision/cloudflare/CLAUDE.md, security-review checklist) and README.md:141 (human-owned; still says the tunnel "is being decommissioned" — owner to reword). Docs updated: root CLAUDE.md (provision tree + area table), kubernetes/apps/networking/CLAUDE.md (tunnel line removed), provision/cloudflare/CLAUDE.md (file split, DNS-only guardrail replacing the null_resource rule), skills networking-platform (SKILL, topology incl. the stale numTrustedHops/cloudflared client-IP line, change-patterns, validation), cloudflare-terraform (SKILL, layout), security-review, sre, k8s-workloads, versions-renovate.
- [verified] terraform validate OK; pre-commit on the touched files OK; kustomize build kubernetes/apps/networking OK.
- [open] `just cloudflare plan` + `apply` (expected: destroy tunnel, external CNAME, null_resource, list + items, WAF ruleset, 2 tunnel notification policies, managed transforms, bot management, cache ruleset, proxy zone settings; create universal_ssl_setting). Blocked on 2026-12-10: TCP to app.terraform.io timed out from the workstation. After apply: second plan "No changes"; DoH `type=CAA` at the apex shows only the two letsencrypt.org records.
- [open] Owner push of the repo changes; then Flux prunes the cloudflare-tunnel Kustomization (ExternalSecret error clears).
- [left] Pre-existing, not touched: unused github / external / random providers in main.tf; terraform fmt drift in dns_records.tf.

- [blocked] 2026-12-10: the open decommission apply is blocked by the HCP Terraform security incident (service suspended); the tunnel secret in the cloudflare state is treated as disclosed — out-of-band tunnel deletion and the state recovery are tracked in [[hcp-terraform-incident-response]].

## Status — 2026-12-10 (end of day)

| Part | State |
|---|---|
| Cutover (envoy-external on towonel) | live since 2026-12-06 |
| Phase 5a (Universal SSL off, no pin) | in Terraform, not applied |
| Phase 5b Kubernetes (cloudflare-tunnel app removed) | committed; live after push + Flux prune |
| Phase 5b GitHub workflow + Renovate | committed |
| Phase 5b Terraform (tunnel, WAF, transforms, bot mgmt, cache rule, proxy settings) | committed, NOT applied — HCP Terraform suspended |
| Phase 5b 1Password tunnel_* fields | deleted |
| Phase 6 docs sweep + README | committed |
| Second plan "No changes", DoH CAA = letsencrypt.org only | open |

- [risk] Until the tunnel is gone, its secret (in the HCP-held state, treated as disclosed) can register a connector for the proxied `external` record. Out-of-band deletion is short-term item 1 of [[hcp-terraform-incident-response]].

- [done] 2026-12-14: the Cloudflare side was removed out-of-band through the API (no Terraform): tunnel, proxied `external` CNAME, WAF + cache rulesets, GitHub hooks list, the two tunnel notification policies; managed transform, Bot Fight Mode and Universal SSL off. DoH apex CAA shows only letsencrypt.org. No foreign tunnel connector since the cutover. Details: [[hcp-terraform-incident-response]], section "Result — 2026-12-14". Remaining: the encrypted state rebuild in [[tofu-encrypted-state-migration]], then plan "No changes".
