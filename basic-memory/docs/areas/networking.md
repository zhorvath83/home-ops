---
title: networking
type: area_reference
permalink: home-ops/docs/areas/networking
area: networking
status: current
confidence: high
verified_at: '2026-12-06'
summary: Gateway API with Envoy Gateway v1.10.0 provides cluster ingress, split across
  envoy-external (public; ClusterIP, reached only through the towonel agent with PROXY
  v2 since 2026-12-06) and envoy-internal (LAN; Cilium L2 LoadBalancer VIP, externalTrafficPolicy
  Local, RFC1918-only). Single HTTPS listener per Gateway named https, SNI-restricted
  to the single-label wildcard of PUBLIC_DOMAIN. Both ClientTrafficPolicies use directSourceIP
  and drop client-sent XFF and X-Real-IP early. No HTTP/3 on either gateway. HU-only
  geo gate plus CrowdSec extAuth on external, RFC1918 plus CrowdSec on internal. Split
  DNS by k8s-gateway (LAN) and ExternalDNS (DNS-only CNAMEs to the edge record). The
  Cloudflare tunnel was decommissioned on 2026-12-10.
verified_against:
- kubernetes/apps/networking/envoy-gateway/config/gateway-internal.yaml
- kubernetes/apps/networking/envoy-gateway/config/gateway-external.yaml
- kubernetes/apps/networking/envoy-gateway/config/gateway-policies.yaml
- kubernetes/apps/networking/envoy-gateway/config/envoy.yaml
- kubernetes/apps/networking/envoy-gateway/config/validatingadmissionpolicy.yaml
- kubernetes/apps/networking/envoy-gateway/config/ciliumnetworkpolicy-external.yaml
- kubernetes/apps/networking/envoy-gateway/config/ciliumnetworkpolicy-internal.yaml
- kubernetes/apps/networking/envoy-gateway/ks.yaml
- kubernetes/apps/networking/towonel-agent/app/helmrelease.yaml
- kubernetes/apps/networking/towonel-agent/app/ocirepository.yaml
- kubernetes/apps/networking/towonel-agent/app/ciliumnetworkpolicy.yaml
- kubernetes/apps/networking/towonel-agent/app/prometheusrule.yaml
- kubernetes/apps/networking/external-dns/app/helmrelease.yaml
- kubernetes/apps/networking/k8s-gateway/app/helmrelease.yaml
- kubernetes/apps/kube-system/cilium/config/pool.yaml
- kubernetes/apps/kube-system/cilium/netpols/
- kubernetes/apps/crowdsec/crowdsec-bouncer/app/helmrelease.yaml
- kubernetes/apps/networking/CLAUDE.md
- kubernetes/components/common/vars/cluster-settings.yaml
drift_risk: Client IP depends on EG 1.10 behaviour (xForwardedFor trusts client XFF;
  no clientIPDetection drops the geoip filter) - run the regression checklist in envoy-client-ip-detection
  on every EG or Envoy upgrade. The PROXY v2 trust anchor is CiliumNetworkPolicy/envoy-external;
  never widen it. No HTTP/3 with proxyProtocol (xDS NACK). HSTS includeSubDomains
  2y is one-way. Single-label listener wildcard. Envoy image tag hardcoded in EnvoyProxy.
  Single replicas on the public path.
---

# networking — current state

## Metadata (observation-form, schema validation)

- [area] networking
- [status] current
- [confidence] high
- [verified_at] 2026-12-06

## Summary

Gateway API with Envoy Gateway v1.10.0 (Envoy v1.40.2) provides cluster ingress, split across two shared entrypoints:
`envoy-external` for public traffic (ClusterIP-only Service, reached only through the towonel agent with PROXY v2) and
`envoy-internal` for LAN traffic (Cilium L2-announced LoadBalancer VIP, `externalTrafficPolicy: Local`, RFC1918-restricted).
Public path since 2026-12-06: client → towonel managed edge (TLS passthrough, reads only SNI) → `towonel-agent` pod
(outbound session, forwards `*.${PUBLIC_DOMAIN}` to envoy-external:443 with PROXY v2) → envoy-external. Certificates and
plaintext never leave the cluster. The former Cloudflare Tunnel was decommissioned on 2026-12-10 (repo) and 2026-12-14
(Cloudflare side, out-of-band API); there is no Cloudflare rollback path ([[cloudflare-tunnel-to-towonel]]).
Each Gateway exposes a single HTTP/80 listener (Same-namespace routes only, serving the shared https-redirect) and a
single HTTPS/443 listener named `https` (All-namespace routes, SNI-restricted to `*.${PUBLIC_DOMAIN}`). Routes outside
the wildcard pattern (apex, multi-label, unrelated domain) are rejected with `NoMatchingParent`; the apex stays at an
external provider and never reaches the cluster. Neither gateway serves HTTP/3: the edge forwards TCP only, and a
cached alt-svc would send phones QUIC on cellular.
Client IP on both gateways is the TCP source via `clientIPDetection.directSourceIP` (envoy-external: the PROXY v2
address; envoy-internal: the LB Local source); client-sent `X-Forwarded-For` / `X-Real-IP` are removed early, so Envoy
appends only the real address ([[envoy-client-ip-detection]]). Gateway-level SecurityPolicies: `envoy-external-edge`
(HU-only geo authorization + CrowdSec extAuth) and `envoy-internal-rfc1918` (RFC1918 authorization + CrowdSec extAuth).
Baseline security response headers are set natively in both ClientTrafficPolicies (`headers.lateResponseHeaders`).
The shared `envoy` BTP carries host-tiered per-client rate limits and no `responseOverride` (Envoy use-after-free,
see Updates 2026-11-14/15). Split DNS: `k8s-gateway` answers LAN clients with the internal VIP; ExternalDNS publishes
every envoy-external route as a DNS-only CNAME to `edge.${PUBLIC_DOMAIN}` in Cloudflare.
Cluster-wide substitution variables (`${PUBLIC_DOMAIN}`, `${ENVOY_INTERNAL_IP}`, `${K8S_GATEWAY_IP}`, `${POD_CIDR}`, etc.)
come from the `cluster-settings` ConfigMap (`kubernetes/components/common/vars/cluster-settings.yaml`) via Flux
`postBuild.substituteFrom`.

## Components

- [component] Envoy Gateway controller v1.10.0 — GatewayClasses `envoy-external` and `envoy-internal` (envoy-gateway/app/)
- [component] EnvoyProxy/envoy-external — ClusterIP Service (80/443 TCP), replicas=1, envoy v1.40.2 (image hardcoded in the spec), MaxMind GeoLite2-Country from the read-only PVC `geoip`, `filterOrder` geoip + rbac before ext_authz, JSON access log to stdout incl. `downstream_remote_address`, `downstream_direct_remote_address`, `x-forwarded-for`, `geo_country` (envoy.yaml first doc)
- [component] EnvoyProxy/envoy-internal — LoadBalancer Service (80/443 TCP only) with externalTrafficPolicy: Local, replicas=1, envoy v1.40.2, JSON access log to stdout (envoy.yaml second doc)
- [component] Gateway/envoy-external — HTTP/80 (Same-ns, redirect only) + HTTPS/443 `https` with hostname filter `*.${PUBLIC_DOMAIN}`; ExternalDNS target annotation `edge.${PUBLIC_DOMAIN}` (gateway-external.yaml)
- [component] Gateway/envoy-internal — same listener layout, LAN VIP pinned to ${ENVOY_INTERNAL_IP} via `lbipam.cilium.io/ips` (gateway-internal.yaml)
- [component] towonel-agent — app-template, replicas=1, image codeberg.org/towonel/towonel-agent 1.16.0 (digest-pinned), chart from an OCIRepository with cosign `verify` (`towonel-cosign-pub`); one service `*.${PUBLIC_DOMAIN}` → envoy-external.networking.svc.cluster.local:443, `proxy_protocol: v2`; invite token from ExternalSecret (1Password `towonel`); custom-egress CNP without allow-world: envoy-external 10080/10443, toFQDNs towonel.dev + *.towonel.dev on TCP 443/80 and UDP 7842, public IPv4 (LAN excepted) on UDP 51822 only (2026-12-10); alerts TowonelAgentEdgeLinkDown / StreamsNearCap / ReconnectStorm / EdgePathNotDirect, promtool-tested (towonel-agent/app/); pod hardening from the chart 1.16.0 defaults (uid 10001, runAsNonRoot, read-only root fs, drop ALL, seccomp RuntimeDefault, automountServiceAccountToken false, no RBAC while directConnect is off); end-to-end check through the edge by the blackbox Probe `towonel-edge` (idm SNI + Host against edge-eu.towonel.dev, observability/blackbox-exporter/app/probes.yaml)
- [component] BackendTrafficPolicy/envoy — compression, retry on reset, circuitBreaker (2048 connections/pending/parallel, 128 retries), tcpKeepalive, Local `rateLimit` per client by exact `:authority` (fenykepek 3000/min, books 1200/min, default 600/min; IPv4 and IPv6 Distinct sourceCIDR each) plus a 30000/min per-route bucket, `timeout.http.requestTimeout: 30m`; one BTP per Gateway, so everything lands here (gateway-policies.yaml:1-112)
- [component] ClientTrafficPolicy/envoy-external — `proxyProtocol: {}` (required), `clientIPDetection.directSourceIP`, earlyRequestHeaders remove Remote-* identity headers, X-Forwarded-For, X-Real-IP and `x-eg-internal-geoip-*`; lateResponseHeaders, stripTrailingHostDot, HTTP/2 hardening, TLS 1.3, 10s header/handshake timeouts, no HTTP/3 (gateway-policies.yaml:117-200)
- [component] ClientTrafficPolicy/envoy-internal — `clientIPDetection.directSourceIP`, connectionLimit 1024, earlyRequestHeaders remove Remote-*, X-Forwarded-For, X-Real-IP; same headers/timeouts/TLS 1.3; no HTTP/3 since 2026-12-06 (D9) (gateway-policies.yaml:201-272)
- [component] EnvoyPatchPolicy/envoy-external and /envoy-internal — zstd compressor fine-tuning on networking/<gateway>/https only (gateway-policies.yaml:273-331)
- [component] SecurityPolicy/envoy-internal-rfc1918 — `authorization` defaultAction Deny + clientCIDRs 10/8, 172.16/12, 192.168/16, and CrowdSec `extAuth` (failOpen false, statusOnError 503) (gateway-policies.yaml:332-371)
- [component] SecurityPolicy/envoy-external-edge — `authorization` defaultAction Deny + rule `allow-hu` (clientIPGeoLocations country HU; needs a clientIPDetection mode or EG drops the geoip filter) and the CrowdSec `extAuth` (failOpen false, statusOnError 503). Route-level exception: flux-system/github-webhook (GitHub hooks CIDRs) (gateway-policies.yaml:372-401)
- [component] HTTPRoute/https-redirect — shared HTTP→HTTPS 301, attached to both Gateways at sectionName=http (gateway-policies.yaml:402+)
- [component] ValidatingAdmissionPolicy (native CEL) — idm.${PUBLIC_DOMAIN} reserved for the security namespace, no wildcard route hostnames, routes outside security may only attach to the two known gateways, and a route-level SecurityPolicy must set `mergeType: StrategicMerge` (validatingadmissionpolicy.yaml)
- [component] geoipupdate — Flux stage `envoy-gateway-geoip` (envoy-gateway-config depends on it); daily update into PVC `geoip` (64Mi); ExternalSecret from 1Password `maxmind` (envoy-gateway/geoip/)
- [component] CiliumNetworkPolicy/envoy-external — ingress only from the towonel-agent pod (10080/10443 TCP, the PROXY v2 trust anchor), Prometheus 19001; kubelet probes need no rule (host identity) (ciliumnetworkpolicy-external.yaml)
- [component] CiliumNetworkPolicy/envoy-internal — data ports 10080/10443 TCP from RFC1918 fromCIDR + the cluster entity; Prometheus 19001 (ciliumnetworkpolicy-internal.yaml)
- [component] CiliumNetworkPolicy/envoy-gateway — controller ingress: xDS 18000 TCP from both proxies; Prometheus 19001 through the from-prometheus pod label; the topology-injector webhook 9443 and the probes come from the host identity (envoy-gateway/app/ciliumnetworkpolicy.yaml)
- [component] CiliumNetworkPolicy/k8s-gateway — split DNS on the container port 1053 UDP/TCP (behind the VIP's 53) from ${LAN_SUBNET} (the router; tailnet clients arrive SNATed to its LAN address) and from coredns (the public-domain forward); the pod carries from-lan: listed (k8s-gateway/app/ciliumnetworkpolicy.yaml)
- [component] external-dns v0.24.0 — Cloudflare provider, source `gateway-httproute` with `--gateway-name=envoy-external`, policy sync, domainFilter ${PUBLIC_DOMAIN}, TXT prefix `k8s.`; records are DNS-only (external-dns/app/helmrelease.yaml)
- [component] k8s-gateway 1.7.0 — LAN split-DNS for ${PUBLIC_DOMAIN}, watches HTTPRoutes of GatewayClass envoy-internal, VIP ${K8S_GATEWAY_IP} (k8s-gateway/app/helmrelease.yaml)
- [component] echo-server — OIDC-gated test target (gateway-oidc) used by the edge and auth checks (echo-server/app/)
- [component] CiliumLoadBalancerIPPool/default (${LB_IP_POOL_START}–${LB_IP_POOL_STOP}) + CiliumL2AnnouncementPolicy (kube-system/cilium/config/)
- [component] CiliumClusterwideNetworkPolicy baseline (AD-029) - the cluster-wide policies in kube-system/cilium/netpols/: dns-egress, ingress-default-deny, the from-gateway-external/-internal and from-prometheus ingress grants, the to-internet/to-s3/to-gateways/to-cluster egress grants, the port-pinned node grants to-apiserver/to-kubelet/to-talos-api/to-node-dns/to-hubble, and the exceptions flux-system-egress and unlabelable-to-apiserver; per-app CNPs hold only app-unique lists. Legend: section "Label legend (AD-029)".

## Label legend (AD-029)

Every label is a grant: inside the default-deny scope a pod's labels are its whole network right. Repo state 2026-12-29 ([[AD-029-network-policy-label-model]]); Update sections before this date use the AD-023 names in the last column.

| Label (`ingress.home.arpa/` or `egress.home.arpa/`) | Grants | Replaces (AD-023) |
|---|---|---|
| (none) | DNS through `dns-egress` (every pod), replies to allowed flows, host-to-pod traffic | allow-dns-egress |
| from-gateway-external | envoy-external to the pod | allow-gateway-external |
| from-gateway-internal | envoy-internal to the pod | allow-gateway-internal |
| from-prometheus | the Prometheus scrape | allow-prometheus |
| from-consumers | the `to-<app>` consumers on the callee's API ports (callee side of a service label) | per-app CNP rules |
| from-lan: listed | marker: the pod's own CNP holds a LAN source list | - |
| to-<app> | egress to that app's API ports (service label, legend in Update 2026-12-29 Phase 3) | per-app CNP rules |
| to-internet: open | the public internet, LAN carved out | allow-world |
| to-internet: listed | marker: the pod's own CNP holds an FQDN/public-CIDR list | custom-egress + list |
| to-s3 | the OVH Object Storage endpoint on TCP 443 (kopia and restic repositories) | allow-world on the backup plane |
| to-lan: listed | marker: the pod's own CNP holds a LAN destination list | - |
| to-gateways | Envoy :10443, the OIDC hairpin by public hostname | allow-gateways |
| to-cluster | every pod, the node (all ports) and the apiserver; prometheus only | the allow-cluster-egress baseline |
| to-apiserver | node TCP 6443 | per-app kube-apiserver rules |
| to-kubelet | node TCP 10250 (metrics-server) | to-apiserver (all node ports) |
| to-talos-api | node TCP 50000 (tuppr controller and upgrade Jobs) | tuppr CNP |
| to-node-dns | node UDP/TCP 53 (coredns upstream) | to-apiserver (all node ports) |
| to-hubble | node TCP 4244 (hubble-relay) | to-apiserver (all node ports) |

- [fact] Ingress default-deny (CCNP ingress-default-deny) covers every namespace except kube-system and flux-system (Exists + NotIn on the namespace label, since 2026-12-30; networking joined the same evening), so a new namespace starts closed. Those two stay outside: a break there blocks the recovery path (the reconcile of the revert, coredns); there a pod's ingress is open unless a CNP selects it.
- [fact] Egress is enforced for every non-hostNetwork pod (dns-egress selects all), so a pod reaches nothing beyond DNS that a label or its own CNP does not grant.
- [fact] Host-to-pod traffic (kubelet probes, webhook calls, the apiserver service proxy) passes without a rule: the node is Cilium identity 1 (reserved:host + reserved:kube-apiserver) and AllowLocalhost is always.
- [fact] The Envoy proxies egress through three carriers and hold no to-cluster (since 2026-12-30): the second spec of from-gateway-external/-internal to every pod carrying the label (any port), to-gateways for the OIDC token hairpin, and the proxy's own CNP for xDS 18000, CrowdSec ext_authz 8080 and, on envoy-external, notification-controller 9292. A route backend without its gateway label answers 503.
- [exception] flux-system-egress (namespace-wide, Flux pods cannot carry labels) and unlabelable-to-apiserver (one spec per pod that cannot carry a label, with its reason); explicit per-app rules listed in Update 2026-12-29 Phase 3.
- [rule] Node access comes only from the node labels: netpol-guard N1 rejects a CiliumNetworkPolicy egress rule to host, kube-apiserver, remote-node, cluster or all. I1 keeps to-cluster, to-kubelet and to-talos-api off internet-exposed pods and the Gateway proxies; I2/I3 back every from-gateway-external/-internal label (operator-made pods included) with a route of that gateway; I4 requires every pod behind a gateway route backend to carry that gateway's label; S1-S5 and G0-G3 as described in tools/netpol-guard.
- [method] HubblePolicyDeny triage: under grant-only labels a legitimate drop is a missing grant. An egress drop means the source lacks a label (or its CNP a list entry), an ingress drop that the destination lacks one; `just k8s show-cnp-matrix <app>` shows the pod's grants. Fix it with the label, never with a broad rule; the flow log query in the alert description shows the ports.

## Claims (verified against repo)
- [claim] "Public ingress is towonel: the agent forwards `*.${PUBLIC_DOMAIN}` to envoy-external:443 with proxy_protocol v2, and CiliumNetworkPolicy/envoy-external admits data ports only from the towonel-agent pod" (evidence: repo + live, ref: towonel-agent/app/helmrelease.yaml:16-19, ciliumnetworkpolicy-external.yaml; live Hubble DROP for a non-agent pod, verified: 2026-12-06)
- [claim] "Both ClientTrafficPolicies use clientIPDetection.directSourceIP and remove client-sent X-Forwarded-For / X-Real-IP early; envoy-external requires proxyProtocol" (evidence: repo + live config dump use_remote_address true, no original_ip_detection extension, ref: gateway-policies.yaml:126-146, 210-227, verified: 2026-12-06)
- [claim] "Forged X-Forwarded-For / X-Real-IP / x-home-ops-client-ip from abroad get 403, HU gets 200, a CrowdSec ban holds with forged headers, and envoy-internal logs the real LAN client despite a forged XFF" (evidence: live Globalping DE + home + LAN tests, ref: [[envoy-client-ip-detection]], verified: 2026-12-06)
- [claim] "Neither gateway serves HTTP/3; envoy-internal's Service exposes 80/443 TCP only" (evidence: live svc, ref: gateway-policies.yaml, verified: 2026-12-06)
- [claim] "envoy-external Service is ClusterIP; envoy-internal is LoadBalancer with externalTrafficPolicy Local pinned to ${ENVOY_INTERNAL_IP}" (evidence: repo + live, ref: envoy.yaml:64-65, 148-150; gateway-internal.yaml, verified: 2026-12-06)
- [claim] "Gateway/envoy-external carries external-dns target edge.${PUBLIC_DOMAIN}; ExternalDNS syncs gateway-httproute sources of envoy-external only" (evidence: repo, ref: gateway-external.yaml, external-dns/app/helmrelease.yaml:24-32, verified: 2026-12-06)
- [claim] "Each Gateway has an HTTP/80 Same-namespace listener for the shared redirect and one HTTPS/443 listener `https` filtered to `*.${PUBLIC_DOMAIN}`" (evidence: repo, ref: gateway-external.yaml, gateway-internal.yaml, verified: 2026-12-06)
- [claim] "envoy-external-edge allows only clientIPGeoLocations HU (defaultAction Deny) and carries the CrowdSec extAuth; envoy-internal-rfc1918 allows the three RFC1918 ranges and carries the same extAuth" (evidence: repo + live Accepted, ref: gateway-policies.yaml:332-401, verified: 2026-12-06)
- [claim] "The envoy BTP rate-limits per client by :authority (fenykepek 3000, books 1200, default 600 per minute, v4+v6) with a 30000/min per-route bucket" (evidence: repo, ref: gateway-policies.yaml:26-97, verified: 2026-12-06; live 429 on P6, 2026-12-06)
- [claim] "The towonel-agent chart is cosign-verified (OCIRepository verify) and the image is digest-pinned" (evidence: repo + live SourceVerified=True, ref: towonel-agent/app/ocirepository.yaml:16-19, helmrelease.yaml:36-37, verified: 2026-12-06)
- [claim] "The ValidatingAdmissionPolicy reserves idm for the security namespace, forbids wildcard route hostnames, limits route attachment to the two gateways, and rejects a route-level SecurityPolicy without mergeType StrategicMerge" (evidence: repo, ref: validatingadmissionpolicy.yaml:36-49, 85-90, since 3f0b1f884, verified: 2026-12-06)
- [claim] "k8s-gateway watches HTTPRoutes of GatewayClass envoy-internal on VIP ${K8S_GATEWAY_IP}" (evidence: repo, ref: k8s-gateway/app/helmrelease.yaml:13, 26-27, 32, verified: 2026-12-06)
- [claim] "LAN VIPs come from CiliumLoadBalancerIPPool/default ${LB_IP_POOL_START}–${LB_IP_POOL_STOP}" (evidence: repo, ref: kube-system/cilium/config/pool.yaml:10-11, verified: 2026-12-06)
- [claim] "No cloudflare-tunnel workload exists: neither the app tree nor any reference to it under kubernetes/" (evidence: repo grep, ref: kubernetes/apps/networking/kustomization.yaml, verified: 2026-12-15, repo only)
- [claim] "envoy-gateway is split into Kustomizations certificate, app, geoip, config" (evidence: repo, ref: envoy-gateway/{certificate,app,geoip,config}/, verified: 2026-12-06)

## Drift Risk

- [drift] HSTS includeSubDomains with a 2-year max-age is a one-way commitment for every subdomain of ${PUBLIC_DOMAIN}; preload deliberately omitted. (ref: gateway-policies.yaml lateResponseHeaders)
- [drift] Listener hostname filter `*.${PUBLIC_DOMAIN}` is single-label: a multi-label or apex route fails NoMatchingParent; the earlier listener split (6e890d8f7) was reverted because every route pins `sectionName: https`. (ref: gateway-external.yaml, gateway-internal.yaml)
- [drift] Client IP rests on EG 1.10 behaviour: any `xForwardedFor` trusts the rightmost client XFF entry, and no `clientIPDetection` drops the geoip filter (all 403). Run the upgrade regression checklist in [[envoy-client-ip-detection]] on every EG/Envoy upgrade. (ref: gateway-policies.yaml)
- [drift] The PROXY v2 trust anchor is CiliumNetworkPolicy/envoy-external: any peer reaching 10080/10443 can claim any client IP. Never widen its ingress. (ref: ciliumnetworkpolicy-external.yaml)
- [drift] Never enable HTTP/3 on envoy-external while proxyProtocol is on: the listener filter is TCP-only and EG NACKs the whole xDS update. (ref: gateway-policies.yaml:115)
- [drift] EnvoyPatchPolicy exists only for zstd tuning missing from the native API; drop both when EnvoyProxy/BTP expose `choose_first` and `remove_accept_encoding_header`. (ref: gateway-policies.yaml:273-331)
- [drift] The envoy image tag (v1.40.2) is hardcoded in both EnvoyProxy specs, not chart-managed. (ref: envoy.yaml)
- [drift] Single replicas everywhere on the public path (towonel-agent, envoy-external, CrowdSec bouncer with failOpen false): each is a SPOF for public ingress, covered by alerts rather than redundancy.

## Open Questions / Gaps

- [gap] Router-side requirements (conditional forward ${PUBLIC_DOMAIN} → ${K8S_GATEWAY_IP}, DNS rebind allowance) live in the private OpenWRT repo, not in manifests (see LAN Split-DNS section).
- [gap] Unrouted requests are not rate limited; the geo gate and CrowdSec are the controls there (Update 2026-11-23).
- [gap] `xds_nack_total` exists only after the first NACK, so EnvoyGatewayXDSRejected cannot be smoke-tested without a deliberate rejection (Update 2026-08-15).
- [gap] `geo_country` in the access log is set only on local replies; proxied requests log null because the router strips the internal header.
- [gap] No tested exit path if the managed towonel service fails: a regional failover is a DNS change of the `edge` record, the full-outage fallback (self-hosted towonel-node) is unplanned.
- [gap] Cross-tenant hostname precedence on the managed hub (wildcard vs exact claim) is undocumented; with the unpinned apex CAA `issue` this leaves a squat-and-issue path for CNAME'd hosts: a foreign exact claim would route that SNI to a foreign agent, where TLS-ALPN-01/HTTP-01 pass.
- [gap] The invite token is the tenant's root identity (it signs the tenant's config entries) and never expires; no rotation or revocation procedure is written down.

## Relations

- depends_on [[cilium-lb-ipam]]
- depends_on [[cloudflare]]
- relates_to [[external-secrets]]
- relates_to [[cloudflare-tunnel-to-towonel]]
- relates_to [[envoy-client-ip-detection]]
- part_of [[home-ops-platform]]
- supersedes [[networking-readme]]

## LAN Split-DNS & Edge Bypass (operational, router side)

The LAN path to public hostnames depends on router-side configuration that lives outside the cluster (managed in the private OpenWRT provisioning repo). Durable requirements:

- [claim] "The router DNS must conditionally forward ${PUBLIC_DOMAIN} to the k8s-gateway VIP ${K8S_GATEWAY_IP}, so LAN clients resolve the internal Envoy VIP instead of hairpinning through the public edge" (evidence: behavior, ref: migrated from kubernetes/apps/networking/README.md, verified: 2026-06-20)
- [claim] "The router must allow DNS rebinding for ${PUBLIC_DOMAIN}; otherwise RFC1918 answers (e.g. ${ENVOY_INTERNAL_IP}) returned by k8s-gateway may be dropped or rewritten" (evidence: behavior, ref: migrated from networking/README.md, verified: 2026-06-20)
- [claim] "An app is reachable directly from the LAN only if its HTTPRoute attaches to envoy-internal; dual attachment is the default, while envoy-external-only routes (e.g. flux-webhook) are intentionally internet-only" (evidence: repo, ref: networking route model, verified: 2026-06-20)

Edge bypass checklist — the public/internal separation can be silently defeated at the router/edge. When auditing exposure, check for:

- [drift] port forwards or DMZ rules pointing at the Envoy VIPs or the node IP
- [drift] UPnP / NAT-PMP opening inbound ports automatically
- [drift] router DNS rebinding protection blocking ${PUBLIC_DOMAIN} from resolving to the internal VIP

(Migrated 2026-06-20 from kubernetes/apps/networking/README.md, which hardcoded the public domain and LAN IPs in violation of the repo non-negotiables; replaced here with cluster-settings variables.)


## Update — 2026-07-11: AD-023 V5 CNP changes (coredns CNP removed; per-app narrow-world CNPs)

- [observation] **coredns per-app CNP REMOVED** (V5k, @6b621c68b + a one-time manual `kubectl delete` — the coredns ks is `prune: false`). Its only rule was `toEntities: world :53`, which was never the enforcement point: Talos `hostDNS.forwardKubeDNSToHost: true` makes coredns forward `.` to the host DNS on the node (→ `kube-apiserver` identity on the single node, already covered by the allow-cluster-egress baseline), and the rev4 split-horizon `${PUBLIC_DOMAIN}`→`${K8S_GATEWAY_IP}` forward is socket-LB DNAT'd to the in-cluster k8s-gateway pod:1053 (covered by baseline `toEndpoints`). Verified live: internal/external/split-horizon DNS resolve with zero coredns DROPPED.
- [observation] **external-dns per-app CNP added** (V5h, @df71cdef5): dropped `egress.home.arpa/allow-world` → `egress.home.arpa/custom-egress` + `ingress.home.arpa/prometheus`; the per-app CNP is the sole egress source — `toFQDNs api.cloudflare.com:443` (DNS record sync) + `toEntities kube-apiserver:6443` (watches Ingress/HTTPRoute/Gateway sources). (`kubernetes/apps/networking/external-dns/app/ciliumnetworkpolicy.yaml`)
- [observation] Other AD-023 V5 narrow-world per-app CNPs landed cluster-wide (not all under networking): tuppr (factory.talos.dev + apiserver/Talos-apid), victoria-logs server (DNS-only sink + closed ingress), grafana, paperless-gpt, plex-trakt-sync, calibre-web-automated. The `ingress.home.arpa/gateways` label gained users (e.g. victoria-logs server); the (m) split into `gateways-external`/`gateways-internal` **has since LANDED** (see the 2026-08-03 update) — two CCNPs now, `ingress-from-gateway-external` and `ingress-from-gateway-internal`, each with its own label.
- [observation] DNS-exfil detection (V5l): the Cilium Hubble `dns` metric gained `labelsContext=source_*` and a `HubbleDNSExfilSuspected` PrometheusRule was added — details in [[observability]].

See [[cnp-per-app-audit]] (progress) Sessions 16–21 for the execution log.
## Update — 2026-07-26: EG one-per-target policy exclusivity — BTP and EEP merges

- [observation] **EG exclusivity rule (load-bearing)**: one BackendTrafficPolicy and one EnvoyExtensionPolicy may attach per Gateway target. A second is rejected as `Conflicted` (neither attaches — the failure is silent at the route level, no traffic error). This was the root cause of two pre-existing silent failures, both fixed today by merging features into the already-Accepted gateway-scoped policies instead of adding siblings.
- [observation] **BackendTrafficPolicy merged**: the standalone `rate-limit` BTP and the standalone `oidc-error-page` BTP were both `Conflicted` on both gateways (the `envoy` BTP owned the targets). Merged `rateLimit` (Local 600/min) and `responseOverride` (source:Local 401 → friendly Hungarian access-denied page; an inline JS recovers `error_description` from the callback URL — EG can't surface it server-side, and the gateway sets no CSP so the script runs) into the `envoy` BTP in gateway-policies.yaml. Dropped both standalone BTP docs. The `envoy` BTP is now `Accepted=True` on both gateways.
- [observation] **EnvoyExtensionPolicy merged**: the standalone `envoy-external` EEP (bot user-agent block via the `envoy-external-extensions` ConfigMap, `envoy_on_request`) was `Conflicted` on `envoy-external` since 2026-06-14 (the `security-response-headers` EEP owned both gateways). Merged the ConfigMap `valueRef` into the `security-response-headers` EEP `lua` list as a second entry; `envoy_on_request` runs the block, `envoy_on_response` runs the security headers. The block now applies to both gateways — no-op on `envoy-internal` (LAN-only, RFC1918-gated, no real client sends these UAs). Dropped the standalone `envoy-external` EEP.
- [observation] **Correction to the 2026-07-20 drift_risk**: the `rate-limit-external BackendTrafficPolicy still disabled (commented out) — CRD regression #8798` note is superseded. The rate-limit is no longer a standalone BTP and no longer commented out — it lives in the `envoy` BTP and is `Accepted=True` at EG v1.8.3 (the uint32/int32 regression does not block Local rateLimit acceptance on this version). Re-evaluate only if a future EG upgrade regresses.
- [guardrail] **Durable rule recorded in `kubernetes/apps/networking/CLAUDE.md` (Envoy Gateway Conventions)**: one BTP and one EEP per Gateway target — extend the existing `envoy` BTP / `security-response-headers` EEP, don't create a sibling; after any gateway-policy change, verify the live policy is `Accepted=True`, not `Conflicted`.
- [gap] **Automated guard still missing**: a ValidatingAdmissionPolicy (native CEL, like the existing `envoy-gateway/config/validatingadmissionpolicy.yaml` for hostname claims) that rejects create/update of a BTP or EEP targeting a Gateway that already has one attached would prevent this class of silent failure before it reaches the cluster. Tracked as a follow-up — not yet implemented.

See commits `4b4c36e66` (BTP merge) and `7e1e76000` (EEP merge) on main.

## Update — 2026-07-28: SecurityPolicy parent-child merging + CrowdSec ext_authz on both gateways

Companion to the 2026-07-26 exclusivity note. That one covers **same-level** conflicts (two
BTPs/EEPs on one target → `Conflicted`, neither attaches). This is the **parent-child** case,
which fails differently and more quietly: the child wins and the parent silently stops
applying.

- [observation] **EG parent-child rule (load-bearing)**: a route-level SecurityPolicy without
  `mergeType` does not combine with the Gateway-level one — it *replaces* it for that route.
  CRD, verbatim: *"MergeType determines how this configuration is merged with existing
  SecurityPolicy configurations targeting a parent resource. … If unset, no merging occurs,
  and only the most specific configuration takes effect."* The parent then reports
  `Overridden=True` listing the routes. Unlike `Conflicted`, the child keeps working, so the
  loss is invisible from the app side.
- [observation] **Pre-existing silent gap, found by attaching CrowdSec**: every
  `components/gateway-oidc` consumer set no `mergeType`, so
  `SecurityPolicy/envoy-internal-rfc1918` had **never applied to any OIDC-gated route** —
  downloads/{bazarr,maintainerr,prowlarr,qbittorrent,radarr,seerr,sonarr,subsyncarr},
  kube-system/hubble-ui, networking/echo-server. Not exploitable in practice (envoy-internal
  is only reachable on the LAN VIP, and `CiliumNetworkPolicy/envoy-internal` enforces RFC1918
  independently at L3), but the policy did not do what its name implies.
- [observation] **Correction to the Claim** *"envoy-internal is protected by
  SecurityPolicy/envoy-internal-rfc1918 with defaultAction=Deny and clientCIDRs allowlist of
  all three RFC1918 ranges"* (verified 2026-06-14): true for the Gateway, but until
  2026-07-28 it excluded the ten OIDC-gated routes above. Now accurate for all routes.
- [observation] **Fix**: `mergeType: StrategicMerge` added to
  `kubernetes/components/gateway-oidc/securitypolicy.yaml` — one line in the shared component,
  closing the RFC1918 gap and extending the CrowdSec gate to those routes at once. Verified
  live: the condition flipped `Overridden=True` → `Merged=True` for all ten, and the OIDC flow
  still redirects to `idm.${PUBLIC_DOMAIN}/authorize` with a PKCE `code_challenge`.
- [observation] **`bodyToExtAuth` is unusable on these gateways.** CRD, verbatim: *"Envoy will
  return HTTP 413 and will not initiate the authorization process when buffer reaches the
  number set in this field. Note that this setting will have precedence over failOpen mode."*
  There is no partial-message option in the EG API, so the cap is a hard ceiling on every
  request body. Measured live with `maxRequestBytes: 65536`: a 1KB POST to grafana returned
  401, a 133KB POST returned **413**. That silently capped every upload path on
  envoy-internal (pingvin-share, paperless, calibre, grafana dashboard import) for the ~20
  minutes it was live. Removed from both policies; the WAF keeps URL/query/path/header
  coverage.
- [component] **SecurityPolicy/envoy-internal-rfc1918 now carries two features**: the existing
  `authorization` (defaultAction Deny + RFC1918 allowlist) **and** `extAuth` (CrowdSec gRPC
  bouncer, `failOpen: false`, `statusOnError: 503`, no `bodyToExtAuth`). Merged into one
  object on purpose — a second Gateway-level SecurityPolicy on the same target would lose the
  same-level contest and sit inert. (gateway-policies.yaml)
- [component] **SecurityPolicy/envoy-external-crowdsec** — new, standalone, correct here
  because envoy-external carries no other Gateway-level SecurityPolicy to merge into. Same
  extAuth shape. Covers the Pocket ID login page, which has no route-level gate by nature.
  (gateway-policies.yaml)
- [observation] The bouncer Service lives in the `crowdsec` namespace; the cross-namespace
  `backendRefs` is permitted by a `ReferenceGrant` in `crowdsec` (`from: SecurityPolicy in
  networking`), created by the bouncer chart.
- [observation] **Fail-closed SPOF, accepted**: single bouncer replica, `failOpen: false`, so
  its outage 5xx-es every route on both gateways. `statusOnError: 503` keeps that
  distinguishable from a real 403 ban. The `CrowdSecBouncerDown` PrometheusRule (critical,
  2m) is the compensating control; rollback is deleting the `extAuth` block from the affected
  policy.
- [observation] Live after both stages: `bouncer_requests_total{action="allow"}` 3835 with
  **zero bans**, `bouncer_waf_errors_total` 0, `bouncer_decision_cache_size{origin="CAPI"}`
  ~15000. Client IP comes from `trustedIPHeader: X-Envoy-External-Address`, i.e. the value the
  existing ClientTrafficPolicies already resolve (CF-Connecting-IP externally, TCP source on
  the LAN gateway) — no XFF walking, no proxy CIDR list to maintain.
  **Superseded 2026-11-14 (1093fb057):** the bouncer now walks XFF with `trustedProxies: [${POD_CIDR}]`
  (see the 2026-11-14 update below); the header-based approach skipped all public traffic (resolved to the cloudflared pod IP, which exemptIPs skips).
- [guardrail] Recorded in `kubernetes/apps/networking/CLAUDE.md`: a route-level SecurityPolicy
  needs `mergeType` or it silently drops the Gateway-level policy for that route; and
  `bodyToExtAuth` 413s any body over the cap.
- [gap] The 2026-07-26 follow-up still stands and now covers a third case: a
  ValidatingAdmissionPolicy could also reject a route-level SecurityPolicy that lacks
  `mergeType` while a Gateway-level policy exists on its parent. Not implemented.

See commits `50814b79b` (stage 1), `6d2c00f98` (413 fix), `ee0990fd3` (mergeType + stage 2)
on main, and [[envoy-crowdsec-bouncer]] (progress) Session 3 for the execution log.

## Update — 2026-07-28: gateway rate limit was one shared bucket per route

Found while investigating 429s on the photo gallery; unrelated to CrowdSec except that the
CrowdSec rollout is what makes the blunt limit less load-bearing.

- [observation] The `envoy` BTP's Local rate limit rule carried no `clientSelectors`, and the
  CRD's `shared` field defaults to false — *"If set to true, the rule is treated as a common
  bucket and is shared across all policy targets (xRoutes)"*. So it was **one 600/min bucket
  per route, shared by every client of that route**, not a per-client limit. One active
  visitor could 429 everyone else on the same route.
- [evidence] Live VictoriaLogs over 14 days: **2260 of 4740 requests to
  `photos.${PUBLIC_DOMAIN}` returned 429** (48%), every one of them an
  `image-preview-{320,480,640}.jpg` thumbnail.
- [evidence] Measured per-minute peaks: photos **1600 from a single client**, idm 914 (split
  across its two routes, hence no 429), books 576, recipes 479. So 600 was marginal for
  several routes, not just photos — books sat at 96% of the limit.
- [observation] The heaviest client is **IPv6** (`2a00:1110:…`). Relevant because a
  `sourceCIDR: 0.0.0.0/0` selector matches no IPv6 client, and a non-matching rule means no
  limit at all — an IPv4-only fix would have silently exempted exactly the client that
  triggered the investigation.
- [decision] Two `Distinct` source-CIDR rules (`0.0.0.0/0` and `::/0`) at 3000/min: per-client
  buckets, ~2x the observed legitimate peak, still bounding one abuser to 50 req/s. Rules are
  mutually exclusive by address family; the CRD resolves multi-rule matches by strictest
  limit, so the pair is safe.
- [observation] The role of this limit has shrunk: behavioural abuse detection is now
  CrowdSec's (`http-probing`, `http-crawl-non_statics`, plus the CAPI blocklist), with
  Cloudflare WAF in front of the public path. It only has to be a volumetric backstop.
- [gap] **home-gallery barely caches**: 2431 × 200 against 46 × 304 over the same window, and
  a single browser re-fetched 1600 thumbnails in one minute. Raising the limit hides this;
  the root cause is response caching on the app side (`Cache-Control` on `/files/**`
  previews, which are content-addressed and therefore immutable). Not a gateway-policy
  question — tracked as a follow-up, not implemented.

See commit `fc222f988` on main.
## Update — 2026-07-28: CrowdSec/envoy down alerts fixed (absent + count)

The `CrowdSecBouncerDown` rule referenced above as the fail-closed SPOF's
compensating control was itself broken: `up{...} == 0` only fires when a
scrape ran and failed, but scale-to-0 / crashloop / a readiness-split pod
drops the target from the scrape pool and the `up` series vanishes, so the
alert never fired for the common outage shapes. Verified live 2026-07-28:
with the bouncer deployment scaled to 0, `up{job="crowdsec-bouncer"} == 0`
returned an empty vector while `absent(up{job="crowdsec-bouncer"})` returned
1. Fix: `up{...} == 0 or absent(up{...})` on both `CrowdSecBouncerDown`
(`for: 2m`) and `CrowdSecLAPIDown` (`for: 5m`). End-to-end test the same
day: scaled both crowdsec deployments to 0, `CrowdSecBouncerDown` went
pending→firing via the absent branch and reached Alertmanager
`state=active` → Pushover (severity=critical route, `group_wait: 1m`);
`CrowdSecLAPIDown` fired likewise. Restored, both cleared (`send_resolved`).

- [component] **EnvoyProxyDown** PrometheusRule (new, `networking` ns,
  `envoy-gateway/config/prometheusrule.yaml`): the envoy proxies are the
  data plane — envoy-external (public) and envoy-internal (LAN), one replica
  each, sharing one PodMonitor job `networking/envoy-proxy`. Either down
  kills its path; both down kills all ingress (same blast-radius class as the
  bouncer SPOF). The single-target `up == 0 or absent()` shape would miss
  one proxy vanishing (absent needs every series gone), so the expr is
  `count(up{job="networking/envoy-proxy",namespace="networking"} == 1) < 2`,
  covering one-down, both-down, scrape failure, and all-vanished; `for: 2m`
  skips a rolling-update blip on the single replica. The envoy-gateway
  controller (control plane, job `envoy-gateway`) is a separate
  ServiceMonitor and is not covered by this alert.
- [observation] CNP isolation for the crowdsec namespace verified live
  (Hubble, 2026-07-28): engine ingress only from bouncer/web-ui/prometheus +
  kubelet health-probe (Cilium `enableEndpointHealthChecking` bypasses
  policy, which is why the CNP need not list probes); bouncer ingress only
  from the two envoy proxies + prometheus + kubelet; egress is in-cluster
  (victoria-logs:9428 via the `allow-cluster-egress` CCNP baseline) plus
  `crowdsec.net:443` (hub/CAPI/mmdb via the per-app CNP) — no world egress.
- [observation] Commits on main: `be6982769` (crowdsec alert absent fix),
  `572d4787f` (EnvoyProxyDown rule). See [[envoy-crowdsec-bouncer]]
  (progress) Session 4 for the alert test log and self-ban cleanup.

## Update 2026-08-03 — staleness re-verification

Full re-verification against the live repo as part of the `area-reference-staleness-audit`
roadmap item. Previous `verified_at` was 2026-07-28 (six days old); the body Metadata block still
said 2026-07-11. Verdict: MINOR-DRIFT — 26 claims held and all 16 `verified_against` paths still
existed, but the drift that DID exist was in the security model, so it matters more than the count.

- [correction] **The Cilium baseline is 8 CCNPs, not 6, and the label dictionary is 7, not 5.**
  `ingress-from-gateways` SPLIT into `ingress-from-gateway-external` and
  `ingress-from-gateway-internal`, each with its own label — the note recorded that split as "still
  pending" in its 2026-07-11 update. A new `allow-gateways-egress` CCNP also appeared, granting
  `custom-egress` pods access to cluster services through their PUBLIC hostnames (the OIDC
  token-exchange hairpin). Anyone labelling a new pod from this note would have used the retired
  `ingress.home.arpa/gateways` label and got no policy at all.
- [correction] `allow-world-egress` gained a SECOND spec granting world egress namespace-wide to
  `flux-system` and `cert-manager` via matchExpressions, because their vendored controller pods are
  not naturally labelable. That is a real widening of the world-egress surface beyond the
  label-gated model the note described, and it was undocumented.
- [correction] The internal ClientTrafficPolicy TLS floor is **1.2, not 1.3**. The manifest comment
  records why: the `SecurityPolicy.oidc` token-exchange hairpin lands on this listener and Envoy's
  upstream TLS client caps at 1.2 (EG sets no `tls_params` on the cluster). A deliberate, documented
  concession — but the note asserted the stricter value, which would make a reviewer "fix" it.
- [correction] envoy image is `v1.39.0`, not `v1.38.2` (three places in the note).
- [correction] `${TIMEZONE}` was listed as a cluster-settings substitution variable. It does not
  exist — k8tz owns timezone. Same defect as in the flux-gitops note; both are now fixed.
- [correction] Three Components bullets had gone stale against their own later Update sections: the
  `envoy` BTP also carries rateLimit + responseOverride + a 30m request timeout, the
  `security-response-headers` EEP has a second lua entry (the bot-user-agent block), and
  `SecurityPolicy/envoy-internal-rfc1918` also carries the CrowdSec `extAuth` gate. The Update
  sections were right; the Components list they superseded was not updated. **That is a structural
  lesson: appending a dated Update without reconciling the Components/Claims sections leaves two
  contradictory answers in one note.**
- [addition] Not covered anywhere: the `headers.earlyRequestHeaders.remove` spoofing guard in both
  ClientTrafficPolicies (strips `Remote-User`/`-Email`/`-Groups`/`-Name`/`-Sub` before route
  matching and auth), the BTP 30m request timeout, and the envoy-gateway Grafana dashboard/folder.


## Update — 2026-08-06: EnvoyProxyDown could not detect total ingress loss (found by a unit test)

Corrects the `[component] EnvoyProxyDown` entry in the "Update — 2026-07-28: CrowdSec/envoy down
alerts fixed (absent + count)" section above. That entry recorded the expression
`count(up{job="networking/envoy-proxy",namespace="networking"} == 1) < 2` as "covering one-down,
both-down, scrape failure, and all-vanished". **The both-down and all-vanished half of that claim was
false**, and the expression has since changed.

- [correction] `count()` over an empty instant vector returns an EMPTY result, not 0. When BOTH proxies
  are down (or every `up` series has vanished — scale-to-0, crashloop, PodMonitor removed), `up == 1`
  selects nothing, so `count(...)` is empty and `< 2` has nothing to compare. The alert therefore fired
  **only when exactly one proxy was up**, and stayed silent in the two worst states: both proxies dead
  (all ingress gone) and all targets vanished. A `critical` alert guarding the entire data plane could
  not detect total ingress loss.
- [fix] Commit `eb60131ad` (branch `test/prometheusrule-unit-test-coverage`):
  `expr: (count(up{job="networking/envoy-proxy", namespace="networking"} == 1) or vector(0)) < 2`.
  `or vector(0)` gives the empty case a 0 to compare, so both-down and all-vanished now fire.
  `vector(0)` carries no labels, which is safe here because this alert's annotations are static.
- [observation] The still-valid part of the original rationale is UNCHANGED and remains the reason for
  the counting shape: envoy-external (Cloudflare Tunnel public) and envoy-internal (LAN) are two
  single-replica proxies sharing ONE PodMonitor job `networking/envoy-proxy`, so a single-target
  `up == 0 or absent()` shape would miss one proxy vanishing — `absent()` only fires once EVERY series
  is gone. Counting `up == 1` against the expected 2 is still correct; it just needed the empty-vector
  guard. `for: 2m` still skips a rolling-update blip.
- [evidence] Found by a promtool unit test, NOT by an incident. Every conventional signal was green:
  `promtool check rules` passed, the rule group loaded, `prometheus_rule_evaluation_failures_total`
  was 0. The alert had simply never fired for those states, so nothing ever exercised them.
- [observation] The same false claim had been recorded in TWO places — this area note and the rule's own
  code comment — each reinforcing the other. Two mutually-confirming sources, both wrong. This is the
  strongest evidence produced by the `prometheusrule-unit-test-coverage` work: manifest review,
  `yamllint`, `kustomize build`, `pre-commit` and `promtool check rules` all pass over a rule that
  cannot do what its documentation says.
- [observation] All four states are now pinned by
  `kubernetes/apps/networking/envoy-gateway/config/prometheusrule_test.yaml` (2-up no-fire, one-down
  fire, both-down fire, all-vanished fire). Reverting the expression makes exactly the both-down and
  all-vanished cases fail — mutation-verified in both directions.

- relates_to [[prometheusrule-unit-test-coverage]]

## Update — 2026-08-15: EG v1.9.0 — Lua removed, provider-independent client IP

- [observation] **Lua is gone from the gateway path.** EG v1.9.0 disables Lua EnvoyExtensionPolicies by default (`extensionApis.enableLua`, with `disableLua` deprecated). Rather than opting back in, both Lua consumers were retired: the bot user-agent blocklist was dropped outright (self-declared UAs are trivially spoofed; CrowdSec's `http-bad-user-agent` scenario covers the impolite crawlers behaviourally), and the security response headers moved to the native `ClientTrafficPolicy.headers.lateResponseHeaders`. `EnvoyExtensionPolicy/security-response-headers`, the `envoy-external-extensions` ConfigMap, `config/resources/block-user-agents.lua` and the scheduled `update-ai-bots` workflow + script are all removed.
- [observation] **`lateResponseHeaders` was available since v1.8.3**, not new in v1.9.0 — the inline Lua had simply outlived the workaround it was written as (its own manifest comment said "v1.8.1 has no native gateway-level response-header injection"). `set` for HSTS + nosniff, `addIfAbsent` for Referrer-Policy, which maps 1:1 onto what the Lua did.
- [observation] **Client IP detection is no longer Cloudflare-specific.** `clientIPDetection.customHeader: CF-Connecting-IP` was replaced by `xForwardedFor.trustedCIDRs: [${POD_CIDR}]`. EG maps this to Envoy's `original_ip_detection.xff` extension with `xff_trusted_cidrs`: the direct peer must be inside a trusted CIDR, then XFF is walked right-to-left and the first untrusted address wins. The trust anchor is now the network position enforced by `CiliumNetworkPolicy/envoy-external` (only the cloudflared pod may reach 10443), so replacing the edge provider is a CIDR change, not a header-name change.
- [evidence] Envoy does **not** append XFF when an original-IP-detection extension is configured (`internal/xds/translator/listener.go`: `originalIPDetectionExtensions != nil → useRemoteAddress = false`). The single-entry `x-forwarded-for` seen in the envoy-external access log therefore comes from Cloudflare, which is what makes the right-to-left walk resolve to the real client. The `xff` extension does its own append unless `disableXForwardedForAppend` is set — deliberately left unset so backends still receive the client IP.
- [decision] **`directSourceIP` (new in v1.9.0) is NOT the provider-independent answer** despite how the release notes read. It is consumed only by `internal/xds/translator/geoip.go` and SecurityPolicy `clientIPGeoLocations` — it is not a general client-IP mode, and on envoy-external the TCP peer is the cloudflared pod anyway.
- [observation] **envoy-internal moved to a TLS 1.3 floor.** v1.9.0 fixed backend/upstream TLS being capped at 1.2 by default, which was the sole reason for the documented 1.2 concession (the OIDC token-exchange hairpin onto this listener).
- [observation] **Pre-request timeouts bounded**: `timeout.http.requestHeadersReceivedTimeout: 10s` and `timeout.tcp.tlsHandshakeTimeout: 10s` on both gateways. `requestReceivedTimeout: 30m` is the whole-request ceiling and left 30 minutes of slowloris headroom in the header phase. `connectionInspectionTimeout` was left at its 15s default.
- [observation] **`headers.host.stripTrailingHostDot: true`** on both gateways — a trailing-dot Host would otherwise miss hostname-scoped route matching and the `httproute-reserved-hostnames` admission guard.
- [observation] **New alert `EnvoyGatewayXDSRejected`** on `xds_nack_total` (new metric in v1.9.0, labels `nodeID` + `typeURL`, un-prefixed like the other EG control-plane metrics). A rejected config push is otherwise invisible: the proxy keeps serving its last known good config and only fails at the next restart. `increase(...[15m]) > 0` with `for: 5m` so a healed NACK stops alerting instead of latching. Lives in a second PrometheusRule document (`envoy-gateway`) beside the data-plane `envoy-proxy` one; the promtool harness merges `.spec.groups` across documents.
- [correction] **CRDs are NOT applied by hand.** `kubernetes/flux/cluster/ks.yaml` already injects `install.crds: CreateReplace` + `upgrade.crds: CreateReplace` into every HelmRelease, and `helm-controller` is a managedFields owner of `gateways.gateway.networking.k8s.io`. The Gateway API bundle therefore moves v1.5.1 → v1.6.1 with the chart upgrade on its own. `kubernetes/bootstrap/helmfile.d/00-crds.yaml` stays as the bootstrap-ordering path only.
- [observation] **The gateway-helm `safe-upgrades` ValidatingAdmissionPolicy needs no action**, contrary to how the v1.9.0 breaking-changes note reads. Its chart template carries a `lookup` guard that renders it only when the object is absent or already owned by this Helm release; the cluster object is the bootstrap-era one (v1.5.0-dev, Flux labels, no Helm ownership metadata), so it is skipped — identical guard in 1.8.3 and 1.9.0. Its CEL also admits `v1.6.1`.
- [verified] **The XFF switch resolves correctly (2026-08-15, live traffic).** envoy-external access log: `downstream_direct_remote_address: 10.244.0.227` (the cloudflared pod), `downstream_remote_address: [2a00:1110:103:e0ea:...]` (a real public IPv6 client), `x-forwarded-for: <client>,10.244.0.227`. The right-to-left walk skips the trusted pod address and picks the client, and it works for IPv6 clients too. Cloudflare does forward XFF, as the `useRemoteAddress = false` deduction predicted. The two access-log address fields stay in place as the standing read-back for this.
- [gap] **Ordering race with a 1h retry.** `stripTrailingHostDot`, `requestHeadersReceivedTimeout` and `tlsHandshakeTimeout` only exist in the v1.9.0 CRDs. `envoy-gateway-config` `dependsOn: envoy-gateway` (HelmRelease health check), so the normal path is safe, but if the config Kustomization wins a race against the HelmRelease upgrade it fails validation and Flux retries at `interval` — 1h here, no `retryInterval` set. `just k8s sync-ks envoy-gateway-config networking` clears it immediately.

## Update — 2026-08-15: v1.9.0 rollout — one failure, and what verified

- [incident] **`deployment.envoyGateway.strategy: {type: Recreate}` broke the upgrade and must not be retried.** Three Helm attempts failed and Flux rolled back: `Deployment.apps "envoy-gateway" is invalid: spec.strategy.rollingUpdate: Forbidden: may not be specified when strategy \`type\` is 'Recreate'`. Server-side apply merges `type: Recreate` onto a live Deployment whose `spec.strategy.rollingUpdate` was defaulted in by the API server; the merged object is invalid. Clearing the stale field needs an out-of-band `kubectl patch`, which is not worth it for a controller requesting 5m CPU / 192Mi. Reverted in #4178; the reason is recorded in `app/helmrelease.yaml` so it is not attempted again. **General rule: switching an existing Deployment from RollingUpdate to Recreate is not a safe GitOps-only change.**
- [observation] **A failed HelmRelease rollback does NOT revert CRDs.** Helm applies the chart's CRDs ahead of the templates, so the Gateway API bundle went v1.5.1 → v1.6.1 and stayed there while the release itself rolled back to 1.8.3. The cluster briefly ran v1.6.1 CRDs under a v1.8.3 controller with no ill effect (v1.6 still serves v1alpha2, and there are no TCP/UDPRoutes here).
- [observation] **The blast radius of the failed upgrade was zero.** The controller pod never restarted, the envoy proxies were untouched, and `envoy-gateway-config` stayed blocked on its `dependsOn`, so no half-applied ClientTrafficPolicy ever reached the cluster. The dependency chain did its job.
- [verified] **TLS 1.3 floor on envoy-internal**: `openssl s_client -tls1_2` against the LAN VIP is refused with `tlsv1 alert protocol version` (alert 70); `-tls1_3` completes with TLS_AES_256_GCM_SHA384.
- [verified] **The OIDC token-exchange hairpin survives the 1.3 floor**: a real login completed at 16:00:58Z (`302 oauth.logged_in`, 104ms) — after the 15:59:09Z controller restart — followed by `200 via_upstream` on both `echo.` and `dash.` So Envoy's upstream TLS client does negotiate 1.3 at v1.9.0, which is what made the 1.2 concession removable.
- [verified] **`lateResponseHeaders` also applies to filter-generated local replies.** The one behavioural difference flagged when trading the Lua filter for native headers was that Lua ran on every response while route-level response headers might miss local replies. Measured: the oauth2 filter's 302 redirect carries all three headers. No regression.
- [gap] **`xds_nack_total` is not empirically confirmed.** The counter is exported only after its first increment, so the series does not exist on a healthy cluster and `EnvoyGatewayXDSRejected` cannot be smoke-tested without deliberately pushing a rejected config. The name is taken from source (`internal/xds/cache/metrics.go`: `metrics.NewCounter("xds_nack_total", ...)`) and the un-prefixed convention is confirmed by its siblings (`xds_snapshot_update_total` scrapes exactly as declared in that same file), but a typo here would leave the alert silently dead. Re-check the next time a NACK is provoked.

- [verified] **The internal gateway's client IP is also correct on real LAN traffic (2026-08-15).** envoy-internal served 1557 requests from `192.168.1.100` and 233 from `192.168.1.110`, with `downstream_remote_address` equal to `downstream_direct_remote_address` on every line — which is what `numTrustedHops: 0` must produce, and what the earlier external-only XFF check did not cover. Traffic sample across both gateways: no 5xx at all, no request tripped the new 10s header/handshake timeouts, no `ext_authz_denied`, and `xds_nack_total` still has no series (no config was ever rejected). The only non-`-` response flag was 2× `DC` on the internal gateway, both `response_code: 0` / `duration_ms: 0` / `bytes_sent: 0` `downstream_remote_disconnect` — a client closing a connection before any HTTP request completed, out of ~1870 requests. Benign.
- [observation] **`ssl_connection_error: 2` on envoy-internal is self-inflicted**, from the `openssl -tls1_2` probes used to prove the TLS 1.3 floor. No organic client failed a handshake, so no LAN device was locked out by the raised floor.

- [drift] 2026-10-13 — plex and plex-trakt-sync were removed from the cluster (commit 573c7eeb5: app trees, ks entries, PLEX_IP var, Plex Renovate rules, the plex-trakt-sync HubblePolicyDeny tier; PVCs pruned, orphaned Helm releases uninstalled). The plex LoadBalancer (192.168.1.20) and its fromCIDR CNP no longer exist; the IP is free in the LB pool.

## Update — 2026-11-14: on-prem HU-only geo gate on envoy-external

Executed from [[onprem-geoip-country-filter]] (roadmap), phases 0–5, directly on main.

- [decision] **The 2026-08-15 client-IP decision is superseded**: ClientTrafficPolicy/envoy-external uses `numTrustedHops: 1` instead of `trustedCIDRs: [${POD_CIDR}]`, because `authorization.clientIPGeoLocations` rejects trustedCIDRs (envoyproxy/gateway#9935). Trade-off: Envoy no longer checks the direct peer CIDR; CiliumNetworkPolicy/envoy-external remains the real trust anchor. Revert to trustedCIDRs once #9935 ships. Verified live: a client-sent `X-Forwarded-For: 1.2.3.4` through Cloudflare still resolves to the real client; GitHub webhooks resolve to GitHub IPs.
- [component] **SecurityPolicy/envoy-external-edge** (renamed from `envoy-external-crowdsec`) — Gateway-level, carries `authorization` (defaultAction Deny, rule `allow-hu`: clientIPGeoLocations country HU) + the unchanged CrowdSec `extAuth`. No private-CIDR allow (a request without XFF resolves to the cloudflared pod IP).
- [component] **SecurityPolicy/github-webhook** (flux-system, route-level, StrategicMerge) — replaces the geo rule for the flux-webhook route with rule `allow-github-hooks` (clientCIDRs = api.github.com/meta `hooks`), defaultAction Deny; CrowdSec extAuth inherited. Refreshed daily by `.github/workflows/update-github-hooks-networks.yaml` + `.github/scripts/update_github_hooks_networks.py` (opens a PR on change; copy of the update-cloudflare-networks pattern).
- [component] **EnvoyProxy/envoy-external** — `geoIP.provider` MaxMind countryDbSource `/geoip/GeoLite2-Country.mmdb`, PVC `geoip` mounted read-only, `filterOrder` puts geoip + rbac before ext_authz (live chain: header_mutation > geoip > rbac > ext_authz > oauth2). Access log gains `geo_country` (`%REQ(X-EG-INTERNAL-GEOIP-COUNTRY)%`): empty on requests forwarded upstream (the router strips it), filled whenever Envoy answers itself (RBAC 403, oauth2 redirect); verified by the 2026-11-14 e2e test (CH/MD/IR/US/VN denials logged with their country).
- [component] **geoipupdate** — new Flux stage `envoy-gateway-geoip` (wait: true; envoy-gateway-config dependsOn it): app-template Deployment `ghcr.io/maxmind/geoipupdate` v8.0.0, GeoLite2-Country, a shell loop around `geoipupdate` (daily; since the 2026-11-14 review a failed update is logged and the pod stays Ready instead of exiting), PVC `geoip` 64Mi local-hostpath (not in VolSync), ExternalSecret `geoipupdate` from 1Password item `maxmind`, custom-egress FQDN rule to MaxMind + its R2 bucket, readiness = mmdb present. Restart verified: hash match, no re-download.
- [observation] Envoy stats (Prometheus names): `envoy_http_rbac_allowed|denied{envoy_http_conn_manager_prefix="https-10443"|"http-10080"}`, `envoy_http_geoip_total`, `envoy_http_maxmind_country_db_total|hit`, `envoy_maxmind_country_db__geoip_GeoLite2_Country_mmdb_db_build_epoch|db_reload_success|db_reload_error`. No per-country or per-route split.
- [component] Alerts (PrometheusRule envoy-proxy, promtool-tested): `GeoIPDatabaseStale` (>7d since the review, for 1h; the only update-failure signal), `GeoIPReloadFailed`, `GeoGateFalsePositive` (any RBAC denial on envoy-external in 15m — parallel-run tripwire; remove or retune at the Cloudflare exit).
- [component] Dashboard **Envoy external — geo gate** (folder Networking) — first in-repo dashboard JSON: `config/dashboards/envoy-external-geo-gate.json` via configMapGenerator (substitute: disabled so `${datasource}` survives Flux) + GrafanaDashboard `configMapRef`.
- [observation] vmui drill-down: `kubernetes.pod_name:envoy-external* response_code_details:rbac_access_denied* | stats by (geo_country) count()` and `... | stats by (":authority") count()`.
- [fact] The Cloudflare WAF country rule stays in front (parallel run).

- [fixed] **CrowdSec on envoy-external (2026-11-14, 1093fb057):** the bouncer's `trustedIPHeader: X-Envoy-External-Address` resolved every public request to the cloudflared pod IP, which `exemptIPs: 10.0.0.0/8` skips, so no decision or AppSec check ever applied to public traffic (proven by a self-ban test; likely since the CrowdSec rollout). The bouncer now walks XFF with `trustedProxies: [${POD_CIDR}]`. This supersedes the X-Envoy-External-Address decision recorded in the 2026-07-28 CrowdSec section. Regression test: a short `cscli decisions add --ip <own public IP>` must yield 403 `ext_authz_denied` through Cloudflare.
- [verified] mmdb hot reload works across pods on the shared PVC (db_reload_success 0 → 1 after a same-content rename).
- [finding] **Envoy use-after-free with a 403 responseOverride (2026-11-14):** with BTP `responseOverride` (source Local, 403), every RBAC deny logged a corrupted `response_code_details`: the first 8 bytes were a heap pointer in place of `rbac_acc`. Reproduced on envoy-external and envoy-internal (no geo involved); ext_authz denials stayed clean (static string). Before the override (19:44Z) and after the revert (f3f1f4989) the value is clean. No crash was observed, but it is a memory-safety bug reachable by any denied client. Do not re-add it until fixed upstream (EG 1.10.0 / Envoy 1.40.2). Not yet reported upstream.
- [decision] **Cloudflare country rule removed (2026-11-14, a5fb33272):** envoy-external-edge is now the only country gate; GeoGateFalsePositive was deleted (61639a775). Foreign scanners now reach Envoy and get 403 `rbac_access_denied` (verified on idm and books); (until 2026-12-04) hosts behind Cloudflare Access stopped at the Access login first — Access is retired, see [[cloudflare-access-decommission]].
- [component] **GeoGateInactive** (critical, 2026-11-15, d8e765d17): fires when envoy-external backends receive traffic that mostly never passed RBAC (allowed < 0.5 × forwarded over 10m, for 5m). It covers a detached/Overridden edge policy that the Accepted-only `envoy_securitypolicy_info` cannot see.

## Update — 2026-11-15: CrowdSec skips Envoy local denies

- [component] CrowdSec s02-enrich whitelist `home-ops/envoy-local-deny` (kubernetes/apps/crowdsec/crowdsec/app/helmrelease.yaml, `config.parsers.s02-enrich`) drops envoy access-log events whose response_code_details is an RBAC policy deny (`contains "_denied_matched_policy["`) or `route_not_found`, on both gateways. Upstream responses, ext_authz denies, rate limits and AppSec blocks still feed the scenarios, so a local ban (and CrowdSecBanActive) now means an allowed source reached an application.
- [fact] Rationale: a ban for a geo-denied source is never consulted — on envoy-external geoip + RBAC run before ext_authz, and the Envoy bouncer is the only decision consumer. Fixture suite: tools/crowdsec-whitelist/ (`testWhitelist.sh candidate|live`). Detail and verification: [[crowdsec-envoy-local-deny-whitelist]].

## Update — 2026-11-15: no responseOverride at all

- [component] BTP/envoy carries no responseOverride any more: the 401 OIDC-failure page was removed (64beaed28) because it hit the same Envoy use-after-free as the reverted 403 page (envoyproxy/envoy#46600; EG always sets preserve_response_code_details). OIDC failures now return Envoy's plain "OAuth flow failed." 401. The networking guide forbids responseOverride until an Envoy release fixes the path. Detail: [[crowdsec-envoy-local-deny-whitelist]].

## Update — 2026-11-17: route auth coverage guard
- [observation] [guardrail] Route hostnames are now gated at commit time: each must be owned in `provision/pocket-id/clients.yaml` (client or `exempt` with reason, control, gateways). Layer 2 in CI checks the flate render: each gate-envoy route carries a StrategicMerge OIDC SecurityPolicy with the right redirect host. The ValidatingAdmissionPolicy is unchanged (it checks hostname claims and gateways, not auth). Rules: `provision/pocket-id/CLAUDE.md`; record: [[route-auth-coverage-guard]].
- [observation] [route-filter] One more route-level deny filter follows the paperless pattern: `grafana-deny-403` (Basic + POST /login). The `llm` route was removed.

## Update — 2026-11-17: geo-gate dashboard per-request log row

- [fact] `envoy-external-geo-gate.json` has a `vl` (VictoriaLogs) datasource variable and a "Denied requests (log)" row: Geo-denied requests (newest 500), Top geo-denied sources (top 20 by IP), CrowdSec-denied requests. Implemented by [[grafana-victorialogs-datasource]].
- [logsql] Geo denials: `kubernetes.pod_name:envoy-external* response_code_details:~"denied_matched_policy" | fields _time, downstream_remote_address, geo_country, ":authority", method, x-envoy-origin-path, user-agent, response_code_details | sort by (_time desc) | limit 500`
- [logsql] Top sources (strip port): `... | extract "<ip>:<_>" from downstream_remote_address | stats by (ip, geo_country) count() hits | sort by (hits desc) | limit 20`
- [logsql] CrowdSec bouncer denials: `kubernetes.pod_name:envoy-external* response_code_details:ext_authz_denied` (8 rows in 7 days, 2026-11-17).
- [anomaly] 7-day 403 breakdown (2026-11-17): 629 `rbac_access_denied_matched_policy[DENY]`, but 14 more lines whose `response_code_details` begins with garbage bytes then `ess_denied_matched_policy[DENY]` — the prefix is overwritten in the access log. A prefix filter `rbac_access_denied*` misses them, hence the regex. Root cause not investigated (Envoy access-log formatter suspected) — follow-up.

## Update — 2026-11-18: geo denials by host

- [fact] The geo-gate dashboard log row has a "Geo denials by host" table (id 18) and a Host column on "Top geo-denied sources"; host is `:authority` lowercased with the port stripped (`copy ":authority" as host | replace_regexp (":[0-9]+$", "") at host | format "<lc:host>" as host`). Commit da812d569.
- [observation] 7d window to 2026-11-17: 598 of 646 geo denials hit `idm.`; every non-idm denial predates 2026-11-15 10:26 UTC, and part of those are test traffic (TEST-NET 203.0.113.x, spoofed 127.0.0.1 / 8.8.8.8).
- [explanation] (Until 2026-12-04) Cloudflare Access (wildcard `*.` app) stops unauthenticated scanners before the tunnel, so only the bypass hosts (www, share, idm, books) and flux-webhook (GitHub CIDRs) can reach the envoy-external geo gate; idm, an OIDC endpoint, is the scanners' target. Expect the host spread to widen once [[cloudflare-access-decommission]] lands.
- [fact] Since 2026-12-04 [[cloudflare-access-decommission]] has landed: every public host reaches the envoy-external geo gate and CrowdSec directly, with no edge identity filter in front. The 403 host spread in the geo-gate dashboard is expected to widen from idm/books to all ten hosts.

## Update — 2026-11-23: host-based rate limit tiers

- [decision] Per-client Local limits are tiered by exact `:authority` in BackendTrafficPolicy/envoy: default 600/min, books 1200/min, fenykepek 3000/min, each v4+v6 Distinct. Values come from 14 days of envoy access logs: highest legitimate peak outside books (1030, a CWA browse: 720 /static + 238 /cover) and the gallery was 472/min (recipes). Commit 864b167f7, progress [[rate-limit-tiers]].
- [decision] Exact match fails safe: a Host with a port, different case or an unknown name falls into the stricter default tier, never into a higher one.
- [evidence] EG v1.10 ignores `shared: true` on Local rules (source: internal/xds/translator/local_ratelimit.go never reads Rule.Shared; only the Global translator does). The no-selector rule becomes each route's own `token_bucket`, so the 30000/min bucket is per route. A gateway-wide bucket would need the Global rate limit (Redis + ratelimit service); rejected as not worth the attack surface and self-DoS risk on a home cluster behind Cloudflare.
- [evidence] Route-level BTP with `mergeType: StrategicMerge` (pocket-id-external) appends its per-client rules to the gateway's and replaces the no-selector bucket (config dump: idm carries 300+300 and all six tier descriptors, bucket 1200). A route policy can therefore only tighten a per-client limit, never raise it.
- [evidence] Filter order: local_ratelimit runs after RBAC/ext_authz and after the OIDC filter. A geo-denied (403) or unauthenticated (302 to the IdP) request consumes no tokens: 700 requests to an OIDC-gated host gave 700×302 and no 429. The limit therefore protects authenticated sessions and non-OIDC surfaces (idm, native-OIDC apps), not the login redirect.
- [verified] Config dump on both gateways (2026-11-23): every routed host carries the six tier descriptors and a 30000 bucket; external idm adds 300/min and bucket 1200. 700 requests to internal idm /.well-known/openid-configuration from the LAN: 662×200, 38×429; Envoy stat http_local_rate_limit.rate_limited = 38; EnvoyRateLimited fired.
- [component] Alert EnvoyRateLimited (warning, prometheusrule.yaml): sum by (pod) increase(envoy_http_local_rate_limit_rate_limited[15m]) > 0. The counter is per gateway pod, not per route; the host and client come from VictoriaLogs `response_code_details:local_rate_limited`.
- [gap] Unrouted requests (no matching route) are not rate limited at all; CrowdSec http-probing and the geo gate remain the control there.

## Update — 2026-12-06: grafana on envoy-external, geo gate tested from abroad

- [decision] HTTPRoute observability/grafana attaches to envoy-external and envoy-internal (commit c94fb8ff8). Public hosts on envoy-external are now eleven, grafana included. crowdsec-web-ui, crosswatch and hubble-ui remain LAN-only. Owner request; see [[cloudflare-tunnel-to-towonel]] (Update 2026-12-06) and [[iam]] (Update 2026-12-06).
- [component] The grafana pod carries `ingress.home.arpa/allow-gateway-external` (CCNP ingress-from-gateway-external). The route has no route-level SecurityPolicy or BTP, so the envoy-external-edge geo gate + CrowdSec extAuth and the default 600/min rate limit tier apply unchanged.
- [route-filter] `grafana-deny-403` now also matches `POST /login/?` (RegularExpression), the signup/invite/password-reset API paths and `/metrics`, in addition to any Basic auth header. Prometheus still scrapes the Service.
- [verified] Live, 2026-12-06: the route is Accepted on both gateways; envoy-external-edge is Accepted+Merged (allow-hu, default Deny). From the home WAN IP via the towonel edge, Grafana logged the real client IP (PROXY v2 chain).
- [verified] check-host.net HTTP check against grafana /login from 12 nodes. Ten foreign nodes (NL x2, IT, AT, PT, UA x2, IR, AZ, BR) plus SG got 403 `rbac_access_denied_matched_policy[DENY]`, with the matching `geo_country` in the access log. RO timed out on its side. The HU node (45.9.168.235) passed the geo gate and got 403 `ext_authz_denied`: its 45.9.168.0/24 hosting range is on the CrowdSec blocklist-import ban list. A HU hosting-range probe is therefore no positive control; use a residential or mobile HU client.

## Update — 2026-12-06: area refresh after the towonel cutover

- [observation] Head sections (frontmatter, Summary, Components, Claims, Drift Risk, Gaps, Relations) rewritten to the post-cutover state: towonel public path, directSourceIP on both gateways, no HTTP/3 anywhere, envoy v1.40.2 / EG v1.10.0, ExternalDNS target edge.${PUBLIC_DOMAIN}, cloudflare-tunnel at 0 replicas, the extended ValidatingAdmissionPolicy (gateway attachment + mergeType, 3f0b1f884). Dated updates above are history and keep their original wording.
- [resolved] The 2026-07-28 gap "a VAP could reject a route-level SecurityPolicy without mergeType" is closed by 3f0b1f884.
- [observation] Live on 2026-12-06: all networking deployments Ready at 1/1 except cloudflare-tunnel (0); envoy-internal Service exposes 80/443 TCP only; both Gateways Programmed.

## Update — 2026-12-08: geo-gate dashboard review

- [fact] Full review of `envoy-external-geo-gate.json` (commit c0e55b6b6): all 17 Prometheus targets and 4 LogsQL tables returned live data; no broken panel.
- [fact] New "Geo denials by country" table (id 19, `... | stats by (geo_country) count() hits`) replaces the vmui drill-down hint; 7d top on 2026-12-08: HK 2669, US 1605, FR 1169.
- [fact] New "Rate-limited requests per 15m" panel (id 20) from `envoy_http_local_rate_limit_rate_limited`; the metric has no host label, so the per-host view stays in LogsQL (`response_code_details:local_rate_limited`).
- [fact] Every log table hides `detected_level`: the VictoriaLogs plugin derives it from a `level` field the Envoy access log lacks, so it was always `unknown`.
- [observation] `envoy_http_rbac_denied` also counts the flux-webhook route rule (GitHub ranges); panel descriptions say so.
- [resolved] The 2026-11-17 corrupted `response_code_details` prefix is gone: the 7d breakdown to 2026-12-08 shows only clean `rbac_access_denied_matched_policy[DENY]` (10014). It was the responseOverride use-after-free; the regex filter stays harmless.
- [observation] All 47 `ext_authz_denied` (CrowdSec) in the same 7d came from HU clients (mealie, homepage, grafana, idm, echo) — investigated separately.

## Update — 2026-12-10: Cloudflare tunnel decommissioned

- [decision] [[cloudflare-tunnel-to-towonel]] closed early by the owner (D5 rollback window waived); there is no Cloudflare rollback path any more.
- [fact] Removed from the repo (owner push pending): kubernetes/apps/networking/cloudflare-tunnel/ (HelmRelease, ExternalSecret, CiliumCIDRGroup `cloudflare`, ks.yaml) and its networking kustomization entry; the update-cloudflare-networks workflow and script. Supersedes the cloudflare-tunnel component, claim and drift lines above (replicas 0, "stays until Phase 5b").
- [fact] The only public ingress is towonel-agent → envoy-external (PROXY v2); the 1Password `tunnel_*` fields are gone, so ExternalSecret networking/cloudflare-tunnel errors until Flux prunes it after the push.
- [fact] Skill and guide docs (networking CLAUDE.md, networking-platform topology/change-patterns/validation) describe the towonel chain only; the stale topology line about `numTrustedHops: 1` / cloudflared trust anchor was rewritten to directSourceIP + towonel-agent-only CNP.
- [observation] [verify-status] verified_at deliberately NOT bumped; only the tunnel claims were re-checked (repo, 2026-12-10).

## Update — 2026-12-10: towonel-agent egress narrowed

- [claim] "towonel-agent has no allow-world label; its CNP is its whole egress besides DNS: hub and relays by FQDN (*.towonel.dev, TCP 443/80, UDP 7842) and the edges' iroh port (UDP 51822) on public IPv4" (evidence: repo + live Hubble capture, all public flows FORWARDED, no public drops, ref: towonel-agent/app/ciliumnetworkpolicy.yaml, ca1b97bc0, verified: 2026-12-10)
- [fact] The hub hands out edge iroh endpoints as IP literals (no DNS lookup), so the edge rule can pin only the port, not the destination.
- [fact] The agent continuously probes the edges' private candidate addresses (10.42.x, 10.244.x on UDP 51822, ~150k drops/day). Expected iroh behaviour, harmless and policy-dropped; 10.244.x overlaps our POD_CIDR and can collide with a short-lived local pod's IP. Excluded from HubblePolicyDeny and the Hubble flow export (see [[observability]]).
- [drift] If towonel moves the edge iroh port off 51822, sessions fall back to the slower relay path. TowonelAgentEdgePathNotDirect (warning, 30m) catches it via the selected QUIC path's relay flag; towonel_agent_edge_path alone is only emitted on a path change (685faef6c).
- [gap] The CNP stays hand-written: the towonel chart 1.16.0 depends on bjw-s common 5.1.0, below the 5.3.0 needed for chart-generated CNPs — [[towonel-agent-chart-cnp]].

## Update — 2026-12-13: media host access log without query, jellyfin stream timeout

- [change] Both EnvoyProxies (`envoy-gateway/config/envoy.yaml`, 76351c522) now carry two access-log settings entries split by one CEL expression on the host: `media.${PUBLIC_DOMAIN}` (also with a port suffix) logs `x-envoy-origin-path` as `%REQ_WITHOUT_QUERY(X-ENVOY-ORIGINAL-PATH?:PATH)%`; every other host keeps the full path. The JSON map is a YAML anchor per document; field names are unchanged, so CrowdSec and the vmalert-logs rules read both. Reason: Jellyfin clients put `ApiKey` tokens in the query ([[jellyfin-family-access]] D9). EG ANDs several `matches` expressions in one entry, hence one expression per entry.
- [fact] The gateway-level BTP `envoy` `requestTimeout: 30m` cut a LAN direct-play stream at 1800 s (`UT` / `response_timeout`). Route-level BTP `jellyfin` (media namespace, StrategicMerge, `timeout.http.requestTimeout: 4h`, cbf645c1f) lifts it for the jellyfin route only; config_dump: jellyfin route 14400s, the other 29 routes 1800s.
- [change] Jellyfin hostname is `media.${PUBLIC_DOMAIN}` (was `jellyfin.`), d444ec59b; still envoy-internal only.

## Update — 2026-12-17: media public on envoy-external

- [change] HTTPRoute `jellyfin-external` (media namespace; app-template route `external`, 552eb89fc, narrowed b69a9ee1a) attaches `media.${PUBLIC_DOMAIN}` to envoy-external `https`; the internal route keeps the name `jellyfin` through `forceRename` (a second app-template route otherwise suffixes both names, e.g. `jellyfin-app`). Deny rules → HTTPRouteFilter `jellyfin-deny-403` (direct 403): `(?i)` regexes for the password, reset and account paths, `/sso/(admin|link|oidc/backchannel-logout)`, `/Startup`, `/System/Logs`, `/Library/VirtualFolders`, `/Plugins`, `/Packages`, `/Repositories`, `/Auth/Keys`, `/metrics`; POST only for `/UserImage` and `/System/Configuration`. Pod label `ingress.home.arpa/allow-gateway-external`.
- [change] Route-level BTP `jellyfin-external` (StrategicMerge): `requestTimeout: 4h`, local rate limit on the `path` client selector `(?i)/(sso|quickconnect)/.*` (`:path` includes the query) — 60/min per client (IPv4 and IPv6 `Distinct`) and 180/min shared; the gateway's other rules stay merged in.
- [fact] Verified from the public path (curl `--resolve` to the towonel edge): 33/33 deny probes in every case and trailing-slash spelling, plus `%41`-encoded and doubled-slash forms, answer 403 `direct_response` with no upstream; Envoy normalizes before routing, so no percent-encoding fallback rule is needed. A burst on `/QuickConnect/Enabled` gets 429 `local_rate_limited` while other paths stay 200. The local token bucket refills in full at each 60 s boundary, so a burst across it passes up to twice the limit.
- [fact] flate renders app-template HTTPRoutes as `gateway.networking.k8s.io/v1alpha2` offline (no cluster API capabilities); the live objects are `v1` — set the apiVersion before a server dry-run.
- [fact] The home router intercepts DNS on port 53 (UDP and TCP), also towards 1.1.1.1 and the Cloudflare authoritative servers; check public records over DoH (`cloudflare-dns.com/dns-query`, `dns.google/resolve`).
- [finding] CrowdSec's local-deny whitelist covers only RBAC denies and `route_not_found`; a route filter's `direct_response` 403 counts for `crowdsecurity/http-probing`. A Moonfin client was banned for 4h right after signing in over mobile data (alert 1843): its startup mixes companion-plugin 404s (`/Moonfin/*`) with edge 403s. Fix: `/ClientLog` and `GET /System/Configuration` left open (b69a9ee1a); residual: `/Moonfin/*` 404s and `/Plugins/...` 403s still count. Probe a public host's denies paced ~11 s apart.
- [observation] [verify-status] verified_at deliberately NOT bumped; only the claims above were verified 2026-12-16/17.

## Update — 2026-12-17: remote access through a private tailnet (AD-028)

- [change] The OpenWrt router is a Tailscale subnet router (`tag:router`) advertising 192.168.1.11/32 (tcp 6443, 50000), `ENVOY_INTERNAL_IP`/32 (tcp 443) and `K8S_GATEWAY_IP`/32 (udp/tcp 53); fw4 zone `tailscale` (input/forward REJECT) forwards only those. Policy file and split DNS (`PUBLIC_DOMAIN` → k8s-gateway) are OpenTofu in `provision/tailscale/`. Decision: [[AD-028-tailscale-remote-access]].
- [fact] Sources reaching the cluster over the tailnet are SNATed to the router's LAN IP, so envoy-internal's RFC1918-only CNP needs no change; Envoy and the access log see 192.168.1.1 for them.
- [fact] Verified 2026-12-17 from a mobile hotspot: direct tailnet path; kubectl and talosctl (by IP) work; `mon.${PUBLIC_DOMAIN}` resolves to envoy-internal and answers 302; kubelet 10250, envoy-internal 80 and the router's tailnet IP are blocked.

## Update — 2026-12-21: exposed-app egress containment

- [change] Every pod labelled `ingress.home.arpa/allow-gateway-external` now carries `egress.home.arpa/custom-egress`, so none is on the `allow-cluster-egress` baseline: echo-server (774b2f87a), pocket-id (54913cdf2), mealie (3497da555, + allow-gateways), wallos (30e5dfd18, + allow-gateways). Live show-cnp-matrix 2026-12-21: 11 gateway-external pods, 0 with `e:cluster`. Item: [[exposed-app-egress-containment]].
- [change] Stale `allow-gateway-external` removed from wallos (30e5dfd18) and actual (de4180381); both routes are envoy-internal only, matrix shows `i:gateway-internal` only.
- [fact] Negative probe from mealie and wallos 2026-12-21: TCP to prometheus-operated :9090 and the kube-apiserver (192.168.1.11:6443) is DROPPED (Hubble `Policy denied`); OIDC discovery to idm through the envoy :10443 hairpin still answers.
- [finding] 2026-12-21 self-ban: the workstation MCP gateway's `sure` server (Bun/1.4.4) POSTed `fin.${PUBLIC_DOMAIN}/mcp` over mobile data; the external route's `direct_response` 403 (6 in 20 ms) tripped `LePresidente/http-generic-403-bf`, then the bouncer's 403s on dash tripped `crowdsecurity/http-probing` (8h). Same class as the Moonfin finding above. Fix chosen (owner): a LAN-only `fin-mcp.${PUBLIC_DOMAIN}` host on envoy-internal only, so an off-LAN client fails DNS instead of reaching the edge.
- [observation] [verify-status] verified_at deliberately NOT bumped; only the claims above were verified 2026-12-21.

## Update — 2026-12-21: exposed-app egress drift guard

- [component] `tools/netpol-guard/` guards two invariants for every pod labelled `ingress.home.arpa/allow-gateway-external: "true"`: **I1** it also carries `egress.home.arpa/custom-egress` (off the `allow-cluster-egress` baseline); **I2** an envoy-external route reaches it.
- [rule] L1 `lint.sh` (pre-commit `netpol-guard`, offline): app-template HelmReleases, labels = `defaultPodOptions.labels` merged with `controllers.<c>.pod.labels`; I2 at app-directory level (any `parentRefs` list in the HR values, or a sibling HTTPRoute file, naming envoy-external). Blind to non-HelmRelease carriers and other charts' podLabels.
- [rule] L2 `lint-rendered.sh` (workflow `Netpol Guard`, flate render of HTTPRoute, Service and workload kinds): any chart or raw manifest; I2 means a Service in the pod's namespace whose selector matches the pod template is a backendRef of an envoy-external HTTPRoute. Sanity: an empty render, no envoy-external backend, or no exposed pod fails.
- [rule] L3 PrometheusRule `exposed-pod-egress` on kube_pod_labels (kube-state-metrics `metricLabelsAllowlist`): ExposedPodClusterEgress pages on a live violation (operator-generated pods such as grafana, manual applies); ExposedPodLabelsAbsent warns if the allowlist stops exporting the label.
- [rule] Exemptions: `tools/netpol-guard/exemptions.yaml`, keyed `<namespace>/<release>`, each with `rules` (I1/I2), `reason`, `control`; a known gap adds `temporary: true` + `tracking`. L1 fails on a stale or malformed entry. Empty since 2026-12-21.
- [observation] [verify-status] verified_at deliberately NOT bumped; only the claims above were verified 2026-12-21.

## Update — 2026-12-21: sure MCP on the LAN-only fin-mcp host

- [change] b2731d503: HTTPRoute `sure-mcp` (selfhosted, `app/httproute.yaml`) publishes `fin-mcp.${PUBLIC_DOMAIN}` on envoy-internal only and routes only `/mcp([./].*)?` to sure:3000; every other path is `route_not_found` (404, CrowdSec-whitelisted). `exempt.fin-mcp` in provision/pocket-id/clients.yaml (gateways: envoy-internal).
- [fact] The public `fin` route keeps its 403 deny on the MCP and OAuth paths; it protects the static-bearer endpoint and no longer draws client traffic.
- [fact] The workstation MCP gateway's `sure` entry is machine-local (not in the template baseline `personal/mcp_ce_Personal.json`), so its URL lives only in `~/.code-executor/mcp.json`; changed to `https://fin-mcp.${PUBLIC_DOMAIN}/mcp` 2026-12-21, gateway restarted (11/11 downstreams, 35 sure tools).
- [finding] The gateway (Bun) resolved `fin` through public DNS even with Tailscale on (six more bans 10:18-10:27Z while on the tailnet; tailnet sources would appear as 192.168.1.1). Split DNS therefore does not protect it; only a name that has no public record does.
- [verified] 2026-12-21: fin-mcp resolves to the envoy-internal VIP on the LAN/tailnet path and has no public A record (DoH); POST /mcp without bearer 401, GET / 404. CrowdSec ban on the owner IP removed after the fix.
- [observation] [verify-status] verified_at deliberately NOT bumped; only the claims above were verified 2026-12-21.

## Update — 2026-12-29: service labels (AD-029 Phase 3)

- [component] Seventeen `to-<app>` service-label CCNPs, each in its callee's app directory (`app/ciliumclusterwidenetworkpolicy.yaml`). Spec 1: pods labelled `egress.home.arpa/to-<app>: "true"` egress to the callee on its consumer ports. Spec 2: the callee, labelled `ingress.home.arpa/from-consumers: "true"`, admits exactly those pods on those ports. One declaration per in-cluster edge; the explicit rules they replaced were removed on both sides (roadmap [[network-policy-label-model]], Session 2026-12-28).
- [rule] `<app>` is the callee's `app.kubernetes.io/name` (or `cnpg.io/cluster` / `app.kubernetes.io/instance` where the chart owns the name); `app.kubernetes.io/name` is mandatory on every pod (kubernetes/CLAUDE.md).
- [component] `tools/netpol-guard/lint-rendered.sh` S1-S5 in CI: S1 label without CCNP (error), S2 callee without from-consumers (error), S5 name does not match the callee (error), S3/S4 unused CCNP or callee label (warning).

Service-label legend (repo, 2026-12-29):

| CCNP / label | Callee (namespace) | Port | Consumers |
|---|---|---|---|
| to-postgres | postgres (database) | 5432 | postgres backup, sure |
| to-dragonfly | dragonfly (database) | 6379 | paperless, sure |
| to-llama-cpp | llama-cpp (ai) | 8080 | open-webui, paperless-gpt, sure |
| to-paperless | paperless (selfhosted) | 8000 | paperless-gpt |
| to-alertmanager | alertmanager (observability) | 9093 | grafana, silence-operator, vmalert-logs |
| to-prometheus | prometheus (observability) | 9090 | grafana, prometheus-adapter, crowdsec-web-ui |
| to-prometheus-pushgateway | pushgateway (observability) | 9091 | crowdsec-blocklist-import |
| to-grafana | grafana (observability) | 3000 | grafana-operator |
| to-victoria-logs | victoria-logs (observability) | 9428 | grafana, victoria-logs collector, vmalert-logs |
| to-onepassword-connect | onepassword-connect (external-secrets) | 8080 | external-secrets |
| to-crowdsec-lapi | crowdsec-lapi (crowdsec) | 8080 | crowdsec-bouncer, crowdsec-blocklist-import, crowdsec-web-ui |
| to-crowdsec-appsec | crowdsec-appsec (crowdsec) | 7422 | crowdsec-bouncer |
| to-radarr | radarr (downloads) | 7878 | arr-search, bazarr, maintainerr, prowlarr, recyclarr, seerr |
| to-sonarr | sonarr (downloads) | 8989 | arr-search, bazarr, maintainerr, prowlarr, recyclarr, seerr |
| to-prowlarr | prowlarr (downloads) | 9696 | radarr, sonarr |
| to-qbittorrent | qbittorrent (downloads) | 8080 | radarr, sonarr |
| to-jellyfin | jellyfin (media) | 8096 | maintainerr, seerr, crosswatch |

- [exception] Kept as explicit per-app rules: CNPG operator -> postgres, dragonfly operator 9999, crowdsec agent/appsec -> lapi; flux notification-controller -> alertmanager; crowdsec-web-ui -> lapi/agent/appsec 6060.
- [observation] The downloads namespace has no own CNP left; media keeps only calibre-web-automated. The AD-023 generic labels (allow-*, custom-egress, ingress-none) are unchanged until Phases 4-7.
- [observation] [verify-status] verified_at deliberately NOT bumped; only the claims above were verified 2026-12-29 (repo grep + Session 2026-12-28 live captures).

## Update - 2026-12-29: AD-029 complete in the repo (Phases 6-7)

- [change] Ingress default-deny covers twelve namespaces (D2 revised); the AD-023 labels and CCNPs are gone (allow-dns-egress renamed dns-egress); the explicit host/kube-apiserver probe rules were dropped (host-to-pod needs none).
- [change] The node identity was split by service: to-apiserver is pinned to 6443, and to-kubelet, to-talos-api, to-node-dns and to-hubble each grant one node port. Before this, to-apiserver opened every node port to 29 pods; every capture since Phase 5 showed only 6443 in use apart from these four.
- [observation] [verify-status] The label legend above is repo state and live since 2026-12-29 18:26 (node-label split verified through the Cilium realized policy and capture p7e; roadmap Session "Phase 7 step e live"). verified_at not bumped: only the network-policy claims were verified.

## Update - 2026-12-30: ingress default-deny fails closed

- [change] ingress-default-deny selects every pod whose namespace is not kube-system, flux-system or networking (matchExpressions Exists AND NotIn) instead of listing the twelve closed namespaces, so a new namespace starts closed ([[netpol-residual-hardening]] Phase 1, commit d7bf7814d).
- [fact] A NotIn selector alone also matches identities without a namespace label; Exists keeps reserved:health and reserved:host out. Live evidence: dns-egress (endpointSelector {}) already selects reserved:health, whose endpoint is egress-enforced.
- [observation] [verify-status] Verified live 2026-12-30: cilium-dbg endpoint list identical to the pre-deploy baseline (84 endpoints) and a probe pod in default got ingress enforcement. verified_at not bumped: only this claim was verified.

## Update - 2026-12-30: gateway labels guarded both ways

- [change] alertmanager no longer carries ingress.home.arpa/from-gateway-internal (its envoy-internal route was removed earlier); live: the Cilium BPF policy of the alertmanager endpoint allows grafana, silence-operator and notification-controller on 9093 and prometheus on any port, and has no entry for envoy-internal ([[netpol-residual-hardening]] Phase 2, commit d84c2e042).
- [change] netpol-guard lint-rendered: I1/I2 cover the modelled operator pods too, I3 mirrors I2 for envoy-internal, I4 checks route backend to label; the grafana-operator Service (<cr>-service, app=<cr>) is modelled from the Grafana CR; flux-system/webhook-receiver is exempt from I4 (flux-operator owns the Service and pods).
- [observation] [verify-status] Verified live 2026-12-30 (BPF policy, Hubble) and in CI (Netpol Guard green on d84c2e042). verified_at not bumped: only these claims were verified.

## Update - 2026-12-30: gateway proxies get explicit egress

- [change] from-gateway-external/-internal are two-spec CCNPs: spec 2 lets the owning proxy reach every pod carrying the label, with no port list. Both proxies carry egress.home.arpa/to-gateways for the OIDC token hairpin. Their CNPs add xDS 18000 (control-plane=envoy-gateway), CrowdSec ext_authz 8080 and, on envoy-external, notification-controller 9292. to-cluster is still on both proxies until [[netpol-residual-hardening]] Phase 3b (commit e29ef34fa).
- [fact] Hubble egress_allowed_by names one policy per policy-map key. When two policies allow the same identity on any port (to-cluster beside a label grant), only one is named, so a coarse grant hides the narrower one in the verdicts. Prove a narrowing by replaying the verdicts against the endpoint's realized policy (cilium-dbg endpoint get, policy selectors) with the coarse selectors removed.
- [observation] [verify-status] Verified live 2026-12-30 (realized endpoint policy, selector cache, Hubble capture). verified_at not bumped: only these claims were verified.

## Update - 2026-12-30: gateway proxies leave to-cluster

- [change] Both EnvoyProxy pod labels drop egress.home.arpa/to-cluster; the proxies reach only their route backends (from-gateway-* spec 2), the idm hairpin (to-gateways), DNS and the plumbing in their own CNP. netpol-guard I1 covers the Gateway proxies ([[netpol-residual-hardening]] Phase 3b, commit 0f7670be8).
- [fact] A proxy that calls its own Service (envoy-internal resolving idm.*) is translated by socket-LB to its own pod IP: the call stays in the pod network namespace and Hubble shows only a SOCK trace event, no policy verdict.
- [observation] [verify-status] Verified live 2026-12-30 (realized endpoint policy, BPF policy map, Hubble capture, route requests on both gateways, a LAN OIDC login). verified_at not bumped: only these claims were verified.

## Update - 2026-12-30: networking joins ingress default-deny

- [change] The envoy-gateway controller and k8s-gateway got explicit ingress grants (CNPs envoy-gateway and k8s-gateway, from-prometheus on the controller, from-lan: listed on k8s-gateway; commit 4ba935301), then networking left the ingress-default-deny exclusion (commit b6bf5b83d), so a new pod there starts closed. Only kube-system and flux-system stay outside ([[platform-namespace-ingress]]).
- [fact] Live capture 2026-12-30 (just k8s hubble-live-capture 3600 from 19:53Z, across both rollouts; analyzed 19:53-20:09Z): ingress to the controller was only both proxies on 18000, prometheus on 19001 and the host (probes 8081, webhook 9443); to k8s-gateway only the router address on 1053 UDP/TCP (LAN conditional forward and tailnet clients, SNATed) and coredns on 1053 UDP; geoipupdate had no ingress and has no port.
- [fact] Each CNP enforced its pod on its own from commit 4ba935301, so dropping the namespace exclusion changed enforcement only for geoipupdate. Two commits were used instead of one because the CCNP (cilium-netpols) and the grants (envoy-gateway, k8s-gateway Kustomizations) apply in no guaranteed order.
- [observation] [verify-status] Verified live 2026-12-30 20:06-20:09Z: cilium-dbg endpoint list shows ingress and egress enforcement on all eight networking endpoints; both CNPs and the CCNP Valid; both proxies xDS-connected (envoy_control_plane_connected_state 1) after the controller restart; every networking scrape up; tailnet DNS over UDP and TCP answers; a pod lookup of a public hostname was forwarded by coredns with ingress_allowed_by k8s-gateway; a route answers through envoy-internal; no policy-denied flow into or out of networking besides the known towonel-agent UDP candidate probes. verified_at not bumped: only these claims were verified.

## Update - 2027-01-02: to-s3 grant and listed credential holders

- [change] New generic CCNP to-s3 (kube-system/cilium/netpols/to-s3.yaml, commit 4d6e7ea09): pods labelled egress.home.arpa/to-s3: "true" reach s3.de.io.cloud.ovh.net and *.s3.de.io.cloud.ovh.net on TCP 443. Carriers: every VolSync mover (components/volsync RS/RD moverPodLabels and the just volsync restore RD, cb97e40c5), backrest and resticprofile (bcdd0ae8f); the kopia UI and KopiaMaintenance follow ([[fqdn-narrowing-credential-holders]]).
- [fact] The endpoint is derived in git: local.region in provision/ovh/buckets.tf feeds the tofu output that just ovh apply copies into 1Password; to-s3.yaml and buckets.tf point at each other.
- [change] alertmanager (b66cc44aa) and the cert-manager controller (cc924f7f4) moved from to-internet: open to listed; each pod that stays open carries a one-line reason above the label (c694e4568).
- [observation] [verify-status] Verified live 2027-01-02: to-s3 and both new CNP lists Valid; alertmanager probes reach api.pushover.net and hc-ping.com but not example.org. verified_at not bumped: only these claims were verified.
