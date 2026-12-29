---
title: netpol-residual-hardening
type: roadmap
permalink: docs/roadmap/netpol-residual-hardening
topic: Residual network policy hardening after AD-029 - gateway proxy egress, fail-closed
  ingress default-deny, truthful labels, internet egress of exposed apps
status: proposed
priority: medium
scope: Four findings of the 2026-12-29 CNP security review. Replace to-cluster on
  the two Envoy proxies with a gateway-egress CCNP that mirrors the from-gateway-*
  ingress grants; invert ingress-default-deny to every namespace except kube-system,
  flux-system and networking; remove the stale alertmanager from-gateway-internal
  label and guard against the class; decide the internet egress of sure-server.
rationale: AD-029 holds and its structure is sound, but the most exposed pod in the
  cluster (envoy-external parses internet HTTP) carries the widest in-cluster grant,
  and netpol-guard I1 never looks at it because it is not labelled from-gateway-external.
  The namespace allowlist of ingress-default-deny fails open for any new namespace.
  One label still lies, which is exactly what AD-029 set out to remove.
options:
- A - gateway-egress CCNP mirroring the ingress grants plus named platform extras
  (recommended)
- B - keep to-cluster on the proxies and accept the node and platform-namespace reach
  (rejected - contradicts I1 for the most exposed pod)
- C - per-route egress generated from the HTTPRoutes (rejected - machinery for no
  extra containment, the callee ingress labels already decide)
related_areas:
- networking
- k8s-workloads
- observability
---

# netpol-residual-hardening

Findings 1, 2, 5 and 6 of the CNP security review of 2026-12-29, run on the day [[network-policy-label-model]] closed and [[AD-029-network-policy-label-model]] became active. Finding 3 (shared Dragonfly) is [[dragonfly-tenant-isolation]]; finding 4 (router WAN address) was assessed in the same session: a to-internet pod reaches the router WAN address, uhttpd rfc1918_filter answers 403 and dropbear listens on the LAN address only; the rebinding controls are now declared in provision/openwrt/uci/dns-rebind.uci.j2.

## Metadata (observation-form, schema validation)

- [topic] Residual network policy hardening after AD-029
- [status] proposed (2026-12-29)
- [priority] medium
- [created] 2026-12-29
- [effort] M - Phases 1 and 2 are one commit each, Phase 3 needs an egress capture first, Phase 4 a full-cycle capture

## Review baseline (2026-12-29, repo + live)

- [strength] World egress is default-deny fleet-wide; to-cluster sits on three pods only (envoy-external, envoy-internal, prometheus); node grants are port-pinned; the PROXY v2 trust anchor, hubble-relay and the Prometheus API are closed; all 68 live CNP/CCNP objects are valid.
- [finding] F1 (medium) - envoy-external and envoy-internal carry egress.home.arpa/to-cluster (live pod labels). After an Envoy RCE the proxy reaches every node port (kubelet 10250, Talos apid 50000, etcd, controller-manager) and every ingress-open pod in kube-system, flux-system and networking (envoy-gateway xDS, source-controller artifacts, the notification-controller event endpoint, webhooks). The app namespaces add nothing because their ingress default-deny holds. These flows are allowed, so HubblePolicyDeny never fires.
- [finding] F1 guard gap - netpol-guard I1 checks only pods labelled from-gateway-external, so the proxies themselves are outside the rule that exists to contain internet-exposed pods.
- [finding] F2 (low-medium) - ingress-default-deny selects namespaces with an In list; default, kube-public, kube-node-lease and cilium-secrets are outside it today (no pods), and a new namespace starts ingress-open with no guard noticing.
- [finding] F5 (low) - internet-exposed pods with to-internet: open: jellyfin, mealie, sure-server. jellyfin and mealie are accepted exceptions in [[fqdn-narrowing-credential-holders]]; sure-server (financial data, app-native auth, no gateway OIDC) is in neither its scope nor its exception list.
- [finding] F6 (hygiene) - alertmanager carries ingress.home.arpa/from-gateway-internal although its envoy-internal route was removed; a live check of every from-gateway-* label against the route backends found this one stale grant. Its to-internet: open to api.pushover.net is already in the scope of [[fqdn-narrowing-credential-holders]].

## Phase 1 - fail-closed ingress default-deny (F2)

- [step] ingress-default-deny.yaml: endpointSelector matchExpressions key k8s:io.kubernetes.pod.namespace operator NotIn [kube-system, flux-system, networking]; header comment says new namespaces start closed.
- [step] Update the networking label legend fact and AD-029 D1/D2 wording (every namespace except the three recovery-path ones).
- [criterion] Live: the CCNP is valid, no new HubblePolicyDeny for 24h, and a throwaway pod in a namespace outside the old list gets its ingress dropped (Hubble shows POLICY_DENIED, ingress-default-deny).

## Phase 2 - truthful alertmanager labels and guard I3 (F6)

- [step] Drop ingress.home.arpa/from-gateway-internal from the alertmanager podMetadata in the kube-prometheus-stack HelmRelease.
- [step] netpol-guard lint-rendered.sh: new rule I3 - a pod labelled from-gateway-internal must be selected by a Service that backs an envoy-internal HTTPRoute (the I2 mirror), with a fixture test in tools/netpol-guard/tests.
- [criterion] lint-rendered passes; the I3 fixture fails on a stale label; live: alertmanager still reachable from grafana, silence-operator and flux notification-controller.

## Phase 3 - gateway-egress replaces to-cluster on the proxies (F1)

- [step] Evidence first: a Hubble capture of both proxies' FORWARDED egress (just k8s hubble-live-capture, then hubble-analyze per proxy) covering an OIDC login, a GitHub webhook delivery and a CrowdSec check.
- [step] New CCNP gateway-egress in kube-system/cilium/netpols, one spec per proxy, selected by app.kubernetes.io/name=envoy + gateway.envoyproxy.io/owning-gateway-name:
  - envoy-external: pods labelled ingress.home.arpa/from-gateway-external (any namespace); envoy-internal pods on 10443 (OIDC token endpoint hairpin by public hostname); envoy-gateway on 18000 (xDS); crowdsec-bouncer on 8080 (ext_authz); flux-system notification-controller on its webhook-receiver target port (github-webhook route).
  - envoy-internal: pods labelled ingress.home.arpa/from-gateway-internal; envoy-internal 10443 hairpin; envoy-gateway 18000; crowdsec-bouncer 8080.
- [step] Remove egress.home.arpa/to-cluster from both EnvoyProxy pod labels (envoy-gateway/config/envoy.yaml); update the header comments of ciliumnetworkpolicy-external/-internal.yaml.
- [step] netpol-guard: extend I1 to the Envoy proxy members (kind Gateway in lint-rendered) so to-cluster, to-kubelet and to-talos-api cannot return on them.
- [step] Legend: to-cluster is prometheus only; gateway-egress gets its own row.
- [criterion] Live after the switch: every route answers on both gateways (OIDC login, github-webhook, a CrowdSec ban test), zero HubblePolicyDeny egress from either proxy for 24h, and a probe from the envoy-external pod to the node on 10250 is dropped.
- [rollback] Re-add the to-cluster label to the EnvoyProxy pod labels; networking is outside ingress default-deny, so a miss shows as a 503 on one route plus an egress drop from the proxy and cannot block its own revert.

## Phase 4 - sure-server internet egress (F5)

- [step] Capture sure-server and sure-worker internet destinations over a full cycle (incl. the scheduled Sidekiq jobs) and classify them by the fqdn-narrowing method (image-owned -> listed, UI-owned -> stay open with a reason).
- [criterion] Either to-internet: listed with its FQDN list (G1 passes, no legitimate drop over a full cycle) or to-internet: open with a one-line reason next to the label.

## Open decisions

- [decision-open] D1 - gateway-egress grants any port on the labelled backends (recommended: the callee's ingress label and the route decide, a port list duplicates the HTTPRoutes) or route ports only.
- [decision-open] D2 - Phase 4 here or moved into [[fqdn-narrowing-credential-holders]] as one more scope line.

## Rules

- [rule] One phase per commit, each verified live before the next; Phase 3 needs break-glass readiness like any networking change.
- [rule] No public addresses or hostnames in the manifests; cluster-settings variables only.

## Relations

- builds_on [[AD-029-network-policy-label-model]]
- follows [[network-policy-label-model]]
- relates_to [[fqdn-narrowing-credential-holders]]
- relates_to [[dragonfly-tenant-isolation]]
- relates_to [[networking]]
