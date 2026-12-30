---
title: platform-namespace-ingress
type: roadmap
permalink: docs/progress/platform-namespace-ingress
topic: Ingress enforcement in the platform namespaces that ingress-default-deny leaves
  out (networking, flux-system, kube-system)
status: done
priority: low
scope: Give the ingress-open pods of networking (envoy-gateway, k8s-gateway, geoipupdate)
  explicit ingress grants and take networking out of the ingress-default-deny exclusion;
  optionally do the same for the flux-system controllers with one namespace CNP. kube-system
  stays outside unless D3 changes.
rationale: ingress-default-deny excludes flux-system, kube-system and networking so
  that a policy mistake cannot block the recovery path (AD-029 D2). Egress is default-deny
  fleet-wide and only prometheus holds to-cluster, so the open ingress there is reachable
  from few sources; enforcing it adds the second layer every app namespace already
  has, and a new pod in these namespaces starts closed.
options:
- A - networking only (recommended 2026-12-30 - a mistake costs app access or LAN
  DNS, not Flux or kubectl)
- B - networking and flux-system (flux-system through a namespace CNP keyed on the
  Flux app labels; a mistake on source-controller stops every reconcile, the revert
  included)
- C - all three (not recommended - see D3)
related_areas:
- networking
- flux-gitops
---

> Originally at `docs/roadmap/platform-namespace-ingress`. Moved to `docs/progress/` upon completion (2026-12-30) per the project's "Fully implemented roadmap items -> progress/" convention.

# platform-namespace-ingress

Opened 2026-12-30 on the owner's question after [[netpol-residual-hardening]] closed: why ingress-default-deny leaves networking (and flux-system, kube-system) outside, and whether they can be tightened. Builds on [[AD-029-network-policy-label-model]]; the label legend is in [[networking]].

## Metadata (observation-form, schema validation)

- [topic] Ingress enforcement in the platform namespaces that ingress-default-deny leaves out
- [status] done (2026-12-30, Phase 1 live and verified; D1 = option A, so Phase 2 is not done; the 24h HubblePolicyDeny watch dropped (D5); was: proposed 2026-12-30)
- [priority] low
- [created] 2026-12-30
- [effort] S for networking (a few grants and one selector change), M for flux-system

## Evidence (2026-12-30, repo + live)

- [fact] ingress-default-deny selects every namespace with Exists AND NotIn [flux-system, kube-system, networking]; its header and AD-029 D2 give the reason: a break there blocks the recovery path.
- [fact] Ingress-open pods (cilium-dbg endpoint list, policy-enabled egress only): networking envoy-gateway, k8s-gateway, geoipupdate; flux-system flux-operator and the source-, kustomize-, helm- and notification-controller; kube-system coredns, metrics-server, k8tz, reloader, snapshot-controller and the intel-gpu kubelet plugin.
- [fact] Already ingress-enforced through their own CNP or a label grant: networking echo-server, envoy-external, envoy-internal, external-dns, towonel-agent; kube-system hubble-relay, hubble-ui. hostNetwork pods (control plane, Cilium agent) are outside CNP enforcement altogether.
- [fact] Egress is default-deny fleet-wide, so the open ingress is reachable only from prometheus (the only live to-cluster carrier since [[netpol-residual-hardening]] Phase 3b), the Flux pods (flux-system-egress: toEndpoints {}, cluster, kube-apiserver), the node (always allowed) and explicit rules: both proxies to envoy-gateway 18000 (xDS), envoy-external to notification-controller 9292, every pod to coredns 53.

## Phase 1 - networking

- [step] Capture the ingress of envoy-gateway, k8s-gateway and geoipupdate over a day with just k8s hubble-live-capture, including a LAN and a tailnet DNS query and a proxy restart. Expected: envoy-gateway 18000 from both proxies plus the prometheus scrape (its webhook 9443 is called by the node); k8s-gateway DNS from LAN and tailnet clients plus the scrape; geoipupdate none.
- [step] One commit: grant what the capture shows with the AD-029 carriers (from-prometheus; a from-lan: listed source list in the k8s-gateway CNP; an ingress rule from the proxies in an envoy-gateway CNP) and drop networking from the NotIn list.
- [criterion] cilium-dbg endpoint list shows ingress enforcement on every networking pod; every route answers on both gateways; LAN and tailnet clients resolve the public hostnames through k8s-gateway; a restarted proxy gets its xDS config; no HubblePolicyDeny ingress in networking for 24h.
- [rollback] Re-add networking to the NotIn list. A miss costs app access or LAN DNS, not Flux (it pulls from GitHub; without the webhook it falls back to the GitRepository interval) or kubectl.
- [decision] 2026-12-30 (owner, D4) Two commits instead of one: the CCNP (cilium-netpols) and the grants (envoy-gateway, k8s-gateway Kustomizations) apply in no guaranteed order, and each grant CNP enforces its pod on its own, so the grants land first and the exclusion is dropped after a live check.
- [progress] Capture: just k8s hubble-live-capture 3600 from 19:53Z, spanning both rollouts. Before the change, ingress to envoy-gateway was both proxies on 18000, prometheus on 19001 and the host (probes 8081, webhook 9443); to k8s-gateway the router address on 1053 UDP/TCP (LAN conditional forward; a tailnet query from a hotspot arrived SNATed to the same address) and the kubelet probes; geoipupdate none. k8s-gateway has a metrics port but no ServiceMonitor, so it got no from-prometheus.
- [progress] 2026-12-30 commit 4ba935301 (pushed 20:00Z): CNP envoy-gateway (xDS 18000 from both proxies) and the from-prometheus label on the controller pod, in envoy-gateway/app; CNP k8s-gateway (${LAN_SUBNET} and coredns on 1053 UDP/TCP) and from-lan: listed, in k8s-gateway/app. Live: both CNPs Valid, envoy-gateway and k8s-gateway went from egress-only to both, the new controller got xDS from both proxies (envoy_control_plane_connected_state 1) and its scrape, tailnet DNS answered over UDP and TCP, no policy-denied flow into networking. netpol-guard: 25 listed grants; dropping the label from a render copy fails G3.
- [progress] 2026-12-30 commit b6bf5b83d (applied 20:06:16Z): networking leaves the NotIn list; the header names kube-system and flux-system only; the networking-platform skill topology reference follows. Live: the CCNP Valid, all eight networking endpoints enforce ingress and egress (geoipupdate was the only one to change), every networking scrape up, a route answers through envoy-internal, tailnet DNS answers over UDP and TCP, a pod lookup of a public hostname was forwarded by coredns to k8s-gateway with ingress_allowed_by k8s-gateway, no HubblePolicyDeny and no policy-denied drop into networking (Prometheus 30m, capture through 20:09Z) besides the known towonel-agent UDP candidate probes.
- [observation] One UDP query from the hotspot timed out right after the apply; the capture shows no drop and every query that reached the pod FORWARDED, so it was lost on the tailnet path; five retries answered.
- [progress] Routes after b6bf5b83d: envoy-internal idm /healthz 204 through the VIP; through the public edge (from a HU hotspot) echo answers 302 oauth.missing_credentials (geo HU, OIDC gate) and idm /.well-known/openid-configuration 200 via_upstream; idm /healthz is a 403 direct_response of the pocket-id-external route rule that blocks it, by design.
- [deviation] Against the plan: the capture ran 60 minutes, not a day (the Hubble ring buffer holds about 13 s and the flow metrics carry no pod context, so there is no history to read); no proxy was restarted - the controller restart of 4ba935301 made both proxies open new xDS connections to the new pod under enforcement, which is the same check from the other side.
- [progress] Close (2026-12-30 20:32Z, D5): Prometheus over the 25 minutes since the change shows no policy-denied drop into or out of networking other than the known towonel-agent UDP candidate probes, no HubblePolicyDeny series, and the capture through 20:32Z holds no other policy drop in networking.

## Phase 2 - flux-system (only with option B)

- [dropped] 2026-12-30 (owner, D1 = option A): not implemented; flux-system stays outside ingress-default-deny.

- [step] Capture the Flux ingress over a full cycle (a push through the webhook, a HelmRelease upgrade, an alert). Expected: source-controller artifacts from the kustomize- and helm-controller, notification-controller events from every controller and the github-webhook from envoy-external 9292, metrics from prometheus, and flux-operator's own ports.
- [step] One CNP in flux-system keyed on the Flux app labels, as flux-operator owns the pods and they cannot carry the AD-029 labels; the NotIn list per D2.
- [criterion] A push reconciles end to end (webhook, source, kustomization, HelmRelease), alerts reach Alertmanager, metrics are scraped; no HubblePolicyDeny in flux-system for 24h.
- [rollback] Break-glass by hand: kubectl delete the CNP, since a miss can stop the very reconcile that would revert it.

## Decisions

- [decision] D1 2026-12-30 (owner): option A - networking only; flux-system and kube-system stay outside ingress-default-deny.
- [decision] D2 moot with option A (was: With B: once every Flux pod has its ingress CNP, also drop flux-system from the NotIn list (a new flux-operator pod starts closed) or keep the exclusion as the recovery guarantee.)
- [decision] D3 2026-12-30 (owner, with D1): kube-system stays outside, as recommended. Reason: coredns must accept 53 from every pod, metrics-server and k8tz are called by the node, the control plane and Cilium are hostNetwork, hubble-relay and hubble-ui are already enforced. What would remain (coredns 9153, the reloader and snapshot-controller metrics) is reachable only from prometheus, Flux and the node, while a coredns mistake takes cluster DNS and Flux down.
- [decision] D5 2026-12-30 (owner) The 24h HubblePolicyDeny watch of the Phase 1 criterion is dropped, as in [[netpol-residual-hardening]]; the item closes on the live verification recorded above. HubblePolicyDeny remains the standing signal for a missed grant, and the Phase 1 rollback stays valid.

## Rules

- [rule] Evidence before each grant: a capture over the pod's whole cycle, as in the AD-029 phases.
- [rule] When a namespace leaves the exclusion, AD-029 D2 gets a dated revision line, not a rewrite.
- [rule] No public addresses or hostnames in the manifests; cluster-settings variables only.

## Relations

- builds_on [[AD-029-network-policy-label-model]]
- follows [[netpol-residual-hardening]]
- relates_to [[networking]]
- relates_to [[flux-gitops]]
