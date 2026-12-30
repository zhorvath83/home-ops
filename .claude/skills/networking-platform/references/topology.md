# Topology

Use this reference to rebuild the current networking platform picture before editing.

## Main Responsibilities

`kubernetes/apps/networking/` owns:

- ingress and edge routing through Envoy Gateway
- external exposure through the towonel agent (managed TLS-passthrough edge)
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

- `envoy-external` is the shared external Gateway for edge-published traffic; ClusterIP-only Service inside the cluster
- `envoy-internal` is the shared LAN Gateway, exposed on a Cilium L2-announced VIP (pinned via `lbipam.cilium.io/ips`)
- `towonel-agent` forwards `*.${PUBLIC_DOMAIN}` from the towonel edge (raw TLS, SNI only) to `envoy-external.networking.svc.cluster.local:443` with PROXY protocol v2
- `k8s-gateway` resolves `PublicDomain` hostnames for LAN clients by watching HTTPRoutes attached to `envoy-internal`
- ExternalDNS publishes every `envoy-external` route hostname as a DNS-only CNAME to `edge.${PUBLIC_DOMAIN}`, which Terraform points at the regional towonel edge

## Cluster-Wide Network Policy Baseline

`kubernetes/apps/kube-system/cilium/netpols/` holds the cluster-wide policies of the AD-029 label model. Every label is a grant, so a pod's labels state its whole network right; the label legend is BM `docs/areas/networking`.

- `dns-egress` — every pod: UDP/TCP 53 to kube-dns through the L7 DNS proxy (`rules.dns.matchPattern: "*"`), which feeds the `toFQDNs` rules
- `ingress-default-deny` — ingress is enforced in every namespace except kube-system, flux-system and networking; there a pod gets only the ingress its labels grant
- Ingress grants (`ingress.home.arpa/<name>: "true"`): `from-gateway-external`, `from-gateway-internal`, `from-prometheus`
- Egress grants (`egress.home.arpa/<name>`): `to-internet` (`open` = the public internet with the LAN carved out, `listed` = the pod's own CNP holds the list), `to-gateways` (Envoy :10443, the OIDC hairpin by public hostname), `to-cluster` (every pod, the node and the apiserver; prometheus only). `to-lan: listed` and `from-lan: listed` have no CCNP: they mark a LAN list in the pod's own CNP
- Node grants, one per node service and port-pinned: `to-apiserver` (6443), `to-kubelet` (10250), `to-talos-api` (50000), `to-node-dns` (53, coredns upstream), `to-hubble` (4244, hubble-relay). netpol-guard N1 rejects a CNP egress rule to a node entity, and I1 keeps `to-cluster`, `to-kubelet` and `to-talos-api` off internet-exposed pods and the Gateway proxies
- Envoy proxy egress: route backends through the second spec of `from-gateway-external`/`-internal` (a backend without its gateway label answers 503), the OIDC hairpin through `to-gateways`, and xDS, CrowdSec ext_authz and the flux webhook receiver through the proxy's own CNP
- Exceptions: `flux-system-egress` (namespace-wide; Flux pods cannot carry labels), `unlabelable-to-apiserver` (one spec per unlabelable pod, with its reason)
- Host-to-pod traffic (kubelet probes, webhooks, the apiserver service proxy) needs no rule: the node is Cilium identity 1 and `AllowLocalhost` is `always`

### Service labels (AD-029)

An in-cluster edge is declared once, on the callee side, by a `to-<app>` CCNP in the callee's app directory (`app/ciliumclusterwidenetworkpolicy.yaml`). It has two specs: consumers labelled `egress.home.arpa/to-<app>: "true"` may egress to the callee on its consumer API ports, and the callee, labelled `ingress.home.arpa/from-consumers: "true"`, admits exactly those consumers on those ports.

- `<app>` is the callee's `app.kubernetes.io/name` (or `cnpg.io/cluster` / `app.kubernetes.io/instance` where the chart owns the name); the callee selector names its namespace.
- Calling an app that has one: add its `to-<app>` label to the consumer pod; write no per-app rule on either side. Calling an app that has none: add the CCNP, the callee label and the consumer label in one commit, then drop the now-redundant explicit rules in a follow-up commit.
- `tools/netpol-guard/lint-rendered.sh` enforces it in CI: S1 every `to-<x>` label has a CCNP `to-<x>`; S2 every callee carries `from-consumers`; S5 the name matches the callee; S3/S4 warn on an unused CCNP or callee label.
- Kept as explicit per-app rules on purpose: operator → operand (CNPG → postgres, dragonfly operator :9999), crowdsec agent/appsec → lapi, flux notification-controller → alertmanager, crowdsec-web-ui → lapi/agent/appsec :6060.
- Inventory: `grep -rl 'from-consumers' kubernetes --include='ciliumclusterwidenetworkpolicy.yaml'`.

Per-app hardening is layered on top of this baseline. SecurityPolicy with `clientCIDRs` or `clientIPGeoLocations` also filters public traffic: on `envoy-external` the client IP is the PROXY v2 source address (`clientIPDetection.directSourceIP`, towonel-agent-only ingress as the trust anchor; see the networking `CLAUDE.md` client-IP guardrail), as the HU-only `envoy-external-edge` gate does. Identity on public hosts is Pocket ID only (gateway-oidc or native OIDC); Cloudflare Access is retired. For deeper analysis before adding new per-app CNP / SecurityPolicy resources, use the `security-review` skill.

If a change alters public hostnames, listener behavior, the edge target, or the LAN VIP allocation, reason about the entire chain rather than one resource in isolation.
