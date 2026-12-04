# Topology

Use this reference to rebuild the current networking platform picture before editing.

## Main Responsibilities

`kubernetes/apps/networking/` owns:

- ingress and edge routing through Envoy Gateway
- external exposure through Cloudflare Tunnel
- DNS synchronization through ExternalDNS
- LAN split DNS through `k8s-gateway`

L2 announcement and LoadBalancer IP allocation live in `kubernetes/apps/kube-system/cilium/` (Cilium LB-IPAM, `CiliumLoadBalancerIPPool/default`, `CiliumL2AnnouncementPolicy`). The networking subtree consumes those VIPs but does not own them.

## Structural Patterns

Do not assume one app equals one Flux Kustomization here.

Common live patterns:

- `envoy-gateway/` split across certificate, controller, and config Kustomizations
- config manifests may live outside `app/` (e.g. `envoy-gateway/config/`)
- explicit `CiliumNetworkPolicy` or `SecurityPolicy` files may be part of the deployment shape

## Shared Exposure Chain

- `envoy-external` is the shared external Gateway for Cloudflare-published traffic; ClusterIP-only Service inside the cluster
- `envoy-internal` is the shared LAN Gateway, exposed on a Cilium L2-announced VIP (pinned via `lbipam.cilium.io/ips`)
- Cloudflare Tunnel forwards the public domain and wildcard traffic to `envoy-external.networking.svc.cluster.local`
- `k8s-gateway` resolves `PublicDomain` hostnames for LAN clients by watching HTTPRoutes attached to `envoy-internal`
- ExternalDNS watches Gateway and HTTPRoute resources and manages public DNS records for the external path

## Cluster-Wide Network Policy Baseline

`kubernetes/apps/kube-system/cilium/netpols/` contains the opinionated cluster-wide baseline:

- `allow-cluster-egress` — in-cluster egress only (cluster endpoints + kube-apiserver) for every pod without the opt-out label `egress.home.arpa/custom-egress`; public internet is not in the baseline
- `allow-dns-egress` — UDP/TCP 53 to kube-dns with L7 DNS proxy (`rules.dns.matchPattern: "*"`)
- `allow-world-egress` — public-internet egress opt-in (`egress.home.arpa/allow-world`), LAN carved out
- `allow-gateways-egress` — egress to the Envoy proxies for custom-egress pods that call cluster services by public hostname (`egress.home.arpa/allow-gateways`)
- `ingress-from-gateway-external` / `ingress-from-gateway-internal` / `ingress-from-prometheus` — label-gated ingress grants (`ingress.home.arpa/allow-*`)
- `ingress-none` — near-deny ingress (kube-apiserver only) for consumer-less workers (`ingress.home.arpa/none`)

Per-app hardening is layered on top of this baseline. SecurityPolicy with `clientCIDRs` or `clientIPGeoLocations` also filters public traffic: on `envoy-external` the client IP comes from the edge-appended `X-Forwarded-For` (`ClientTrafficPolicy` `numTrustedHops: 1`, cloudflared-only ingress as the trust anchor), as the HU-only `envoy-external-edge` gate does. Identity on public hosts is Pocket ID only (gateway-oidc or native OIDC); Cloudflare Access is retired. For deeper analysis before adding new per-app CNP / SecurityPolicy resources, use the `security-review` skill.

If a change alters public hostnames, listener behavior, the tunnel target, or the LAN VIP allocation, reason about the entire chain rather than one resource in isolation.
