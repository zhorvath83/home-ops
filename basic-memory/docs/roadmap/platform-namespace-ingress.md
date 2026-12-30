---
title: platform-namespace-ingress
type: roadmap
permalink: docs/roadmap/platform-namespace-ingress
topic: Ingress enforcement in the platform namespaces that ingress-default-deny leaves
  out (networking, flux-system, kube-system)
status: proposed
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

# platform-namespace-ingress

Opened 2026-12-30 on the owner's question after [[netpol-residual-hardening]] closed: why ingress-default-deny leaves networking (and flux-system, kube-system) outside, and whether they can be tightened. Builds on [[AD-029-network-policy-label-model]]; the label legend is in [[networking]].

## Metadata (observation-form, schema validation)

- [topic] Ingress enforcement in the platform namespaces that ingress-default-deny leaves out
- [status] proposed (2026-12-30)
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

## Phase 2 - flux-system (only with option B)

- [step] Capture the Flux ingress over a full cycle (a push through the webhook, a HelmRelease upgrade, an alert). Expected: source-controller artifacts from the kustomize- and helm-controller, notification-controller events from every controller and the github-webhook from envoy-external 9292, metrics from prometheus, and flux-operator's own ports.
- [step] One CNP in flux-system keyed on the Flux app labels, as flux-operator owns the pods and they cannot carry the AD-029 labels; the NotIn list per D2.
- [criterion] A push reconciles end to end (webhook, source, kustomization, HelmRelease), alerts reach Alertmanager, metrics are scraped; no HubblePolicyDeny in flux-system for 24h.
- [rollback] Break-glass by hand: kubectl delete the CNP, since a miss can stop the very reconcile that would revert it.

## Open decisions

- [decision-open] D1 Scope: option A (networking) or B (networking and flux-system).
- [decision-open] D2 With B: once every Flux pod has its ingress CNP, also drop flux-system from the NotIn list (a new flux-operator pod starts closed) or keep the exclusion as the recovery guarantee.
- [decision-open] D3 kube-system stays outside (recommended 2026-12-30): coredns must accept 53 from every pod, metrics-server and k8tz are called by the node, the control plane and Cilium are hostNetwork, hubble-relay and hubble-ui are already enforced. What would remain (coredns 9153, the reloader and snapshot-controller metrics) is reachable only from prometheus, Flux and the node, while a coredns mistake takes cluster DNS and Flux down.

## Rules

- [rule] Evidence before each grant: a capture over the pod's whole cycle, as in the AD-029 phases.
- [rule] When a namespace leaves the exclusion, AD-029 D2 gets a dated revision line, not a rewrite.
- [rule] No public addresses or hostnames in the manifests; cluster-settings variables only.

## Relations

- builds_on [[AD-029-network-policy-label-model]]
- follows [[netpol-residual-hardening]]
- relates_to [[networking]]
- relates_to [[flux-gitops]]
