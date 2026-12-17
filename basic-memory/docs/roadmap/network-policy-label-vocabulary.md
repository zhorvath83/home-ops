---
title: network-policy-label-vocabulary
type: roadmap
permalink: docs/roadmap/network-policy-label-vocabulary
topic: Self-describing, grant-only network policy label vocabulary with default-deny
  in both directions
status: proposed
priority: high
scope: Replace the mixed opt-in/opt-out CNP label vocabulary of AD-023 with grant-only
  labels named after their direction and peer (to-*/from-*), flip egress so in-cluster
  reach must be requested, and make ingress default-deny cluster-wide.
rationale: A pod's labels should say what it may reach and who may reach it. Today
  custom-egress removes a grant while allow-* labels add one, and both baselines (in-cluster
  egress, unenforced ingress) are invisible, so label combinations read as contradictions
  and 43 app HelmReleases reach the whole cluster silently.
related_areas:
- networking
options:
- A - rename custom-egress only (rejected - keeps a negative label and the invisible
  baselines)
- B - grant-only to-*/from-* vocabulary, egress and ingress default-deny (chosen)
- C - one profile label per pod (rejected - meaning moves into the CCNPs, combinations
  multiply)
---

# Network policy label vocabulary - grant-only, default-deny both ways

## Metadata (observation-form, schema validation)

- [topic] Self-describing, grant-only network policy label vocabulary with default-deny in both directions
- [status] proposed
- [priority] high
- [created] 2026-12-18
- [effort] L - several sessions; the ingress flip runs in namespace waves
- [decision] 2026-12-18 (owner) Option B, egress and ingress both in scope; supersedes the default-deny-ingress-baseline roadmap item, whose evidence method and crown-jewel list are folded in below

## Why

- [problem] Mixed polarity: allow-world, allow-gateways, allow-gateway-*, allow-prometheus GRANT when present; custom-egress REMOVES the in-cluster egress grant when present. Its name states an old intent ("I bring my own CNP"), not its effect ("no in-cluster egress").
- [problem] Invisible egress baseline: allow-cluster-egress selects every pod WITHOUT custom-egress. 43 of 65 app HelmReleases (2026-12-18) reach every pod, the node and the apiserver without any label saying so.
- [problem] Invisible ingress baseline: a pod with no ingress label accepts everyone; adding any ingress label silently denies everyone else (AD-023 composition rule). 22 of 65 endpoints were ingress-unenforced at the last audit, including flux-system controllers, cert-manager, metrics-server, coredns, prometheus, hubble-relay.
- [problem] A negative ingress label (ingress.home.arpa/none) and a stray name (ingress.home.arpa/prometheus, tuppr CNP comment) exist beside the grants.
- [example] Jellyfin after e3628f791 carries custom-egress + allow-world + allow-gateways; correct (DNS + internet + envoy, no cluster) but reads as a contradiction.

## Target vocabulary

Every label is a grant. No label, no access. DNS stays a universal grant.

| Label | Grants | Replaces |
|---|---|---|
| egress.home.arpa/to-internet | public internet, RFC1918 + CGNAT excluded | egress.home.arpa/allow-world |
| egress.home.arpa/to-gateways | envoy-internal/-external :10443 (e.g. Pocket ID hairpin) | egress.home.arpa/allow-gateways |
| egress.home.arpa/to-cluster | any in-cluster endpoint, host, kube-apiserver | the implicit baseline (custom-egress absent) |
| ingress.home.arpa/from-gateway-internal | envoy-internal | ingress.home.arpa/allow-gateway-internal |
| ingress.home.arpa/from-gateway-external | envoy-external | ingress.home.arpa/allow-gateway-external |
| ingress.home.arpa/from-prometheus | Prometheus scrape | ingress.home.arpa/allow-prometheus |

- [rule] Named east-west consumers and narrow world (toFQDNs) stay in per-app CNPs (AD-025 chart-generated form), unchanged.
- [rule] Removed: egress.home.arpa/custom-egress, ingress.home.arpa/none, the allow-* names.
- [example] Jellyfin target: from-gateway-external + from-gateway-internal + to-internet + to-gateways.
- [example] Sonarr target: from-gateway-internal + to-cluster + to-internet (+ its named-consumer CNP).

## Open decisions

- [question] D1 Platform pods that upstream charts will not label (flux, cert-manager, kube-system, operators): namespace-scoped grants inside the CCNPs (the allow-world-egress CCNP already does this for flux-system and cert-manager) vs chart podLabels where the chart allows it. Recommendation: podLabels where available, namespace grant only for the rest, each listed in the CCNP with a reason.
- [question] D2 kube-apiserver ingress (admission webhooks, aggregated APIs): a universal from-apiserver baseline vs a from-apiserver label on the webhook pods only. Recommendation: label, since only a known handful serve webhooks; ingress-none today already grants exactly this.
- [question] D3 Host (kubelet probes) ingress: confirm Cilium still admits host-to-pod health checks under default-deny (allow-localhost behaviour on Cilium 1.19.x) before the ingress flip; if not, a universal fromEntities host grant.
- [question] D4 Ingress rollout shape: a default-deny CCNP whose namespace list grows wave by wave (recommended) vs per-namespace policies. A single cluster-wide flip is rejected.
- [question] D5 Does to-cluster stay one coarse grant? Recommendation: yes for this item; AD-023 rejected source-side east-west narrowing and the containment stays target-side.

## Phases

### Phase 0 - ADR and decisions
1. Settle D1-D5 with the owner.
2. Draft AD-023 rev3 (vocabulary, both baselines flipped); keep rev2 history in the note.

### Phase 1 - Evidence (Hubble)
1. just k8s hubble-status; then several just k8s hubble-live-capture windows, including the nightly schedule (VolSync movers and Kopia maintenance, SkipMe.db 01:00, Renovate-driven rollouts) - the relay buffer holds only seconds of cluster-wide flows.
2. Per workload, record: in-cluster egress used (to-cluster needed or not) and the ingress sources and ports (just k8s hubble-analyze <label> FORWARDED ingress|egress).
3. Expected ingress for crown jewels (verify, do not assume): source-controller :9090 from kustomize/helm-controller; webhooks from kube-apiserver; metrics-server :10250 from kube-apiserver; healthz/metrics from kubelet and Prometheus.
4. Write the per-workload label table into this note.

### Phase 2 - Additive vocabulary (no behaviour change)
1. Add the new CCNPs beside the old ones, selecting the new labels. Policies are additive, so nothing narrows.
2. Add the new labels to every workload beside the old ones; to-cluster on every workload without custom-egress today; podLabels or namespace grants per D1.
3. Validate: pre-commit (flate, route guard), server dry-run; Hubble shows no new drops.

### Phase 3 - Egress flip
1. Point the in-cluster egress CCNP at to-cluster presence (plus the D1 namespace grants) instead of custom-egress absence.
2. Verify with a Hubble capture and the HubblePolicyDeny alert; rollback is reverting the selector.

### Phase 4 - Ingress flip, in namespace waves
1. Wave order: flux-system, cert-manager, kube-system, observability, database, then the app namespaces.
2. Per wave: add the namespace to the default-deny CCNP, grants from Phase 1 in place, then verify before the next wave.
3. Per-wave checks: flux get kustomizations -A reconciles; cert-manager issues; Prometheus targets Up; webhooks admit; a probe from a media pod to source-controller :9090 and prometheus :9090 is DROPPED.

### Phase 5 - Cleanup and docs
1. Remove the old labels, the old CCNPs, custom-egress, ingress-none and the stray ingress.home.arpa/prometheus.
2. Update kubernetes/apps/security/CLAUDE.md, .claude/skills/networking-platform/references/topology.md, BM docs/areas/networking and docs/areas/k8s-workloads, and the HubblePolicyDeny runbook where it names labels.
3. Mark AD-023 rev3 active.

## Acceptance criteria

- [criterion] AC1 grep for allow-world, allow-gateways, allow-gateway-, allow-prometheus, custom-egress, ingress.home.arpa/none, ingress.home.arpa/prometheus under kubernetes/ returns nothing; every label matches (egress|ingress).home.arpa/(to|from)-*.
- [criterion] AC2 No endpoint reaches in-cluster peers without to-cluster or a documented D1 namespace grant (Hubble probe from a label-free test pod is DROPPED).
- [criterion] AC3 cilium-dbg endpoint list shows ingress enforced on every non-host-network endpoint.
- [criterion] AC4 A day-long post-flip window has no HubblePolicyDeny alert for legitimate traffic; VolSync nightly backups and Kopia maintenance succeed.
- [criterion] AC5 Flux reconciles, cert-manager issues, Prometheus targets are Up, admission webhooks work.
- [criterion] AC6 AD-023 rev3 recorded; the docs above updated.

## Risks and rollback

- [risk] An incomplete Phase 1 inventory drops legitimate traffic at a flip (Flux stalls, scrape targets Down, a nightly mover cannot reach its peer). Mitigation: evidence first, one wave at a time, a capture running, HubblePolicyDeny as the detector.
- [risk] Hubble's in-memory buffer is seconds wide cluster-wide; nightly flows are only seen by a capture running at that time.
- [risk] The socketLB startup transient (~25 s "no route to host" to a ClusterIP on a strict-egress pod restart) is benign; do not read it as a policy error (cnp-per-app-audit).
- [rollback] Every flip is one selector or one namespace-list change in a CCNP; revert and reconcile. Phase 2 is additive and needs no rollback.

## Related

- supersedes default-deny-ingress-baseline (folded in; owner decision 2026-12-18)
- relates_to [[AD-023-cnp-threat-model-audit]]
- relates_to [[AD-025-app-template-chart-generated-cnps]]
- relates_to [[egress-fqdn-allowlisting]]
- relates_to [[networking]]
- relates_to [[k8s-workloads]]
- relates_to [[jellyfin-family-access]]
