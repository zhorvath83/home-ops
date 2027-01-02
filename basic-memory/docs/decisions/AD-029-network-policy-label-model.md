---
title: AD-029-network-policy-label-model
type: decision
permalink: docs/decisions/AD-029-network-policy-label-model
decision_id: AD-029
topic: Network policy label model - grant-only to-*/from-* vocabulary, service labels,
  egress flip, ingress default-deny scope
status: active
decided_at: '2026-12-27'
decision: Every network policy label is a grant that reads as the truth on the pod
  - generic to-*/from-* labels with open/listed values, a to-<app> service label plus
  from-consumers on the callee for every in-cluster edge, in-cluster egress only for
  pods that carry to-cluster (or a listed vendored namespace), and namespace-wide
  ingress default-deny in the app namespaces only.
rationale: The AD-023 vocabulary is secure but unreadable - allow-* labels silently
  close ingress, the in-cluster baseline is invisible, every edge is written twice
  and four carriers hold the rules. The owner wants to read from a pod's labels what
  it may do; grant-only labels that name the destination make that possible, and the
  service label keeps target-side containment because the callee must opt in.
tradeoffs: More labels and one CCNP per service; a migration window with old and new
  labels side by side; reverses the AD-023 rev2 rejection of per-relation labels;
  platform namespaces keep open ingress by default.
related_areas:
- networking
- k8s-workloads
---

# AD-029 — Network policy label model: grant-only labels that read as the truth

## Metadata (observation-form, schema validation)

- [decision_id] AD-029
- [status] active - since 2026-12-29, when Phase 7 of [[network-policy-label-model]] landed live (was: proposed until then)
- [decided_at] 2026-12-27
- [topic] Network policy label vocabulary, service labels, egress flip and ingress default-deny scope

## Context

- [observation] AD-023 rev2 set the threat model (east-west lateral and internet exfil/C2) and a five-label vocabulary: custom-egress (opt-out), allow-world, allow-gateways, allow-gateway-internal/-external, allow-prometheus, none. It holds: world egress is default-deny fleet-wide, the public edge is contained, deny flows are alerted.
- [observation] Audit 2026-12-21: the labels do not tell the truth. allow-* ingress labels close ingress as a side effect; in-cluster egress is granted by the absence of a label; rules sit in four carriers (CCNPs, standalone CNPs, chart-generated CNPs, the namespace exception in allow-world); every in-cluster edge is declared on both sides.
- [observation] Phase 1 (2026-12-27) already closed the main residual risk - hostile-input qbittorrent reaching recon targets - with targeted closures (qbittorrent custom-egress, prometheus and hubble-relay ingress). What remains is readability and maintainability, the owner's stated goal.

## Decision

- [decision] Every label is a grant; no label, no access inside the default-deny scope. DNS stays universal. One key per destination class.
- [decision] Generic egress: egress.home.arpa/to-internet (open | listed), to-lan (listed), to-gateways, to-apiserver, to-cluster (coarse, rare). Generic ingress: ingress.home.arpa/from-gateway-internal, from-gateway-external, from-prometheus, from-lan (listed).
- [decision] Generic egress extended 2027-01-02 (owner): egress.home.arpa/to-s3 grants the OVH Object Storage endpoint on TCP 443 to the backup plane (VolSync movers, KopiaMaintenance, the kopia UI, backrest, resticprofile), so repository keys and backed-up data leave only toward the object store; the endpoint follows local.region in provision/ovh/buckets.tf ([[fqdn-narrowing-credential-holders]]).
- [decision] open is enforced by a CCNP; listed means the list lives in the app's own policy (AD-025 carrier) and netpol-guard checks label <-> list on the rendered output. A listed label without a list fails closed; a list without the label fails the guard.
- [decision] Service labels: for every in-cluster consumer edge, one CCNP named to-<app> in the callee's app directory. Spec 1 selects consumers by egress.home.arpa/to-<app> and grants the callee's consumer API ports; spec 2 selects the callee by app.kubernetes.io/name=<app> AND ingress.home.arpa/from-consumers and grants ingress from the label. Admin and metrics ports are not included.
- [decision] Exceptions stay explicit in the callee's policy with a one-line reason: plumbing inside one product, callers whose chart cannot carry labels, a consumer needing a non-API port.
- [decision] Egress flip: the in-cluster egress CCNP selects to-cluster presence (plus a named list of unlabelable vendored platform pods, each with a reason) instead of custom-egress absence. Every labelable pod, platform ones included, gets explicit labels.
- [decision] D1: namespace-wide ingress default-deny covers the app namespaces only (ai, security, selfhosted, media, downloads); there a missing ingress label means closed.
- [decision] D2: platform namespaces stay permanently outside namespace-wide default-deny; a missing ingress label there means open. Their existing closures stay and targeted closures are added where a recon-grade endpoint is open (prometheus and hubble-relay, 2026-12-27).
- [decision] D2 revised 2026-12-29 (owner): the low-risk platform namespaces join ingress-default-deny too - crowdsec, database, external-secrets, system-upgrade, observability, cert-manager, volsync-system. Only kube-system, flux-system and networking stay outside: a break there blocks the recovery path (no reconcile of the revert, coredns, the public edge and LAN DNS). On this single node the kube-apiserver is the host identity, so webhooks and APIService calls pass under default-deny.
- [decision] D2 revised 2026-12-30 (owner): ingress-default-deny selects every namespace except kube-system, flux-system and networking instead of listing the closed ones, so a new namespace starts closed; Exists next to NotIn keeps the label-less reserved identities out ([[netpol-residual-hardening]] Phase 1).
- [decision] D2 revised 2026-12-30 (owner, evening): networking joins ingress-default-deny, so only kube-system and flux-system stay outside. Its ingress-open pods hold explicit grants first: the envoy-gateway controller (a CNP for xDS 18000 from both proxies, from-prometheus) and k8s-gateway (a CNP with the LAN_SUBNET list and the coredns forward, from-lan: listed); geoipupdate has no port. A miss there costs app access or LAN DNS, not the reconcile of its revert ([[platform-namespace-ingress]]).
- [decision] 2026-12-29 (owner) The node identity is granted per service, not as a whole: to-apiserver is pinned to TCP 6443, and to-kubelet (10250), to-talos-api (50000), to-node-dns (53) and to-hubble (4244) are their own port-pinned labels. Node access comes only from these labels (netpol-guard N1: no CNP egress to host, kube-apiserver, remote-node, cluster or all), and to-kubelet / to-talos-api never sit on an internet-exposed pod (I1). Reason: the node IP is one Cilium identity carrying the kubelet and Talos apid too, so an unpinned to-apiserver gave 29 pods full node reach while they use only 6443.
- [decision] 2026-12-29 (owner) Naming follows the AD-029 convention everywhere: allow-dns-egress becomes dns-egress (a label-less fleet-wide grant named for what it grants, like flux-system-egress), renamed in Phase 7 with the other allow-* names.
- [decision] D3: no blanket namespace grant for in-cluster egress - it would widen the platform pods that are contained today.
- [decision] Removed at the end: custom-egress, ingress.home.arpa/none, every allow-* name (allow-world becomes to-internet: open).

## Rationale

- [observation] A grant-only vocabulary makes the pod's labels the complete statement of its network rights inside the default-deny scope; the residual global facts (DNS, conntrack replies, host-to-pod, to-cluster includes node and apiserver, platform ingress default-open) are documented once in a label legend.
- [observation] Reversal of AD-023 rev2 on purpose: rev2 rejected per-relation capability labels because target-side ingress covers every source at lower cost. The service label is per service, not per pair, and it carries the target-side half - the callee must carry from-consumers - so target-side containment is kept, while each edge is declared once and both sides read as the truth.
- [observation] Platform pods are vendored controllers, operators and webhooks: closing them needs per-webhook apiserver grants that break silently on chart upgrades, and a wrong kube-system or flux-system change stops the single node and cannot reconcile its own revert. Targeted closures buy the recon protection at a fraction of the cost.
- [observation] Security value is front-loaded in Phase 1; the rest is justified by maintainability, with a modest further gain (contained in-cluster egress, closed app namespaces).

## Tradeoffs

- [observation] More objects: one to-<app> CCNP per service and more labels per pod.
- [observation] A migration window (Phases 4-7) in which old and new labels coexist; it is not a valid stop point.
- [observation] In platform namespaces the labels tell the truth for egress only.
- [observation] The egress flip and any flux-system or coredns change need break-glass readiness; a wrong rule there blocks its own GitOps revert.

## Revisit when

- [revisit_when] A second node or a second human admin.
- [revisit_when] A platform component gets a public route, or a workload running untrusted code lands in a platform namespace.
- [revisit_when] A recon-grade endpoint is found open beyond the targeted set.
- [revisit_when] Cilium gains deny rules in this model (ingressDeny/egressDeny) - the additive break-glass stops working.

## Relations

- refines [[AD-023-cnp-threat-model-audit]]
- relates_to [[AD-025-app-template-chart-generated-cnps]]
- implemented_by [[network-policy-label-model]]
- relates_to [[exposed-app-egress-containment]]
- relates_to [[networking]]
- relates_to [[k8s-workloads]]
- relates_to [[fqdn-narrowing-credential-holders]]
