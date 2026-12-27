---
title: network-policy-label-vocabulary
type: roadmap
permalink: docs/roadmap/network-policy-label-vocabulary
topic: Self-describing, grant-only network policy label vocabulary with default-deny
  in both directions
status: dropped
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
- [status] dropped 2026-12-23 — superseded by [[network-policy-label-model]]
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

- [decision] D1 2026-12-18 (owner) Chart podLabels wherever the chart allows them; a namespace-scoped grant inside the CCNP only for the rest, each listed with a reason. Precedent: external-secrets, tuppr, grafana-operator and external-dns already carry their labels via chart podLabels.
- [decision] D2 2026-12-18 (owner) A new ingress.home.arpa/from-apiserver label plus its CCNP, on the apiserver-served workloads only - no universal baseline. Live inventory 2026-12-18: Fail-policy webhooks cert-manager-webhook, cnpg, external-secrets-webhook, tuppr, k8tz (mutates every pod and cronjob, so losing it blocks all pod creation); Ignore-policy webhooks kube-prometheus-stack-operator, envoy-gateway; aggregated APIs metrics-server, prometheus-adapter. A new webhook without the label breaks silently; the Phase 1 capture and HubblePolicyDeny are the detectors.
- [observation] 2026-12-18 The four ingress.home.arpa/none users (resticprofile, envoy-gateway geoip, crowdsec-blocklist-import, pod-garbage-collector) serve no webhook; under the new vocabulary they carry no ingress label. Keep ingress-none on them until their namespace's ingress wave, or they turn unenforced in between.
- [decision] D3 2026-12-18 (owner) No host grant. Live evidence 2026-12-18: jellyfin is ingress-enforced (gateway labels) yet its httpGet liveness on :8096 passes (Ready, 0 restarts); allow-localhost is unset in cilium-config (Cilium 1.20.5), so local host-to-pod traffic passes regardless of policy. Wave 0 confirms it live.
- [observation] 2026-12-18 Consequence of D3: on the single node every hostNetwork pod shares the host identity, so its traffic to pods also bypasses ingress default-deny. Accepted - a hostNetwork pod is the node; AC3 covers non-host-network endpoints only.
- [decision] D4 2026-12-18 (owner) One default-deny CCNP whose namespace list grows wave by wave, collapsing to a cluster-wide selector after the last wave. Per-namespace policies and a namespace-label selector were rejected: more files, and the label would be a deny label in a grant-only vocabulary. Live 2026-12-18: Cilium 1.20.5 with enable-non-default-deny-policies true.
- [decision] D5 2026-12-18 (owner) to-cluster stays one coarse grant in this item. After Phase 4 the target-side ingress default-deny bounds it towards pods; it still reaches the host and the kube-apiserver, where only authentication protects. Phase 1 records per workload whether only the apiserver is used, so a later to-apiserver split stays cheap.
- [decision] D6 2026-12-18 (owner) Wave 0 is ai + system-upgrade. ai (llama-cpp, open-webui) exercises host probes, gateway-internal ingress, Prometheus scrape, a named east-west consumer (open-webui -> llama-cpp :8080) and a nightly VolSync mover, and its failure stops nothing else. system-upgrade adds the first live test of from-apiserver (D2): the tuppr webhook is Fail-policy but only admits tuppr's own KubernetesUpgrade/TalosUpgrade resources.

## Phases

### Phase 0 - ADR and decisions
1. Settle D1-D5 with the owner.
2. Draft AD-023 rev3 (vocabulary, both baselines flipped); keep rev2 history in the note.
- [progress] 2026-12-18 Step 1 done: D1-D6 decided with the owner (see Open decisions). Step 2 open.

### Phase 1 - Evidence (Hubble)
1. just k8s hubble-status; then several just k8s hubble-live-capture windows, including the nightly schedule (VolSync movers and Kopia maintenance, SkipMe.db 01:00, Renovate-driven rollouts) - the relay buffer holds only seconds of cluster-wide flows.
2. Per workload, record: in-cluster egress used (to-cluster needed or not) and the ingress sources and ports (just k8s hubble-analyze <label> FORWARDED ingress|egress).
3. Expected ingress for crown jewels (verify, do not assume): source-controller :9090 from kustomize/helm-controller; webhooks from kube-apiserver; metrics-server :10250 from kube-apiserver; healthz/metrics from kubelet and Prometheus.
4. Write the per-workload label table into this note, including per workload whether its in-cluster egress is apiserver-only (D5).
5. Confirm the break-glass prerequisites: no admission webhook matches cilium.io resources, and workstation kubectl reaches the kube-apiserver independently of the CCNPs.

### Phase 2 - Additive vocabulary (no behaviour change)
1. Add the new CCNPs beside the old ones, selecting the new labels. Policies are additive, so nothing narrows.
2. Add the new labels to every workload beside the old ones; to-cluster on every workload without custom-egress today; podLabels or namespace grants per D1.
3. Validate: pre-commit (flate, route guard), server dry-run; Hubble shows no new drops.
- [observation] 2026-12-21 [[exposed-app-egress-containment]]: pocket-id, mealie, wallos and echo-server carry custom-egress now, so they get no to-cluster here; every gateway-external pod is already outside the in-cluster baseline.

### Phase 3 - Egress flip
1. Point the in-cluster egress CCNP at to-cluster presence (plus the D1 namespace grants) instead of custom-egress absence.
2. Verify with a Hubble capture and the HubblePolicyDeny alert; rollback is reverting the selector.
3. If the flip stalls Flux itself, the revert cannot reconcile: use the Break-glass procedure.

### Phase 4 - Ingress flip, in namespace waves
1. Wave 0 - canary (D6): ai + system-upgrade. The first live test of D3 (host probes), of from-apiserver (D2) and of the wave mechanism, in namespaces whose failure stops nothing else. Hold Renovate Talos/Kubernetes upgrade PRs for the duration, and hold the wave over at least one nightly window before Wave 1.
2. On the canary, rehearse the Break-glass procedure once on purpose, so it is proven before a platform namespace depends on it.
3. Wave order after the canary: flux-system, cert-manager, kube-system, observability, database, then the remaining app namespaces.
4. Per wave: add the namespace to the default-deny CCNP, grants from Phase 1 in place, then verify before the next wave.
5. Per-wave checks: flux get kustomizations -A reconciles; cert-manager issues; Prometheus targets Up; webhooks admit; a probe from a media pod to source-controller :9090 and prometheus :9090 is DROPPED.

### Break-glass (Phase 3 and 4)

- [rule] A GitOps revert is not enough when the flip breaks Flux (kustomize/helm-controller to source-controller :9090), coredns or admission webhooks: nothing reconciles the revert. This is the documented out-of-band recovery.
- [rule] Recovery is additive: a temporary allow-all CCNP for the affected namespace. Cilium allow rules are a union, so it restores traffic whichever policy caused the enforcement. Valid while the vocabulary stays allow-only (no ingressDeny/egressDeny).

1. Apply from the workstation, with the affected namespace(s) in the list:

```yaml
apiVersion: cilium.io/v2
kind: CiliumClusterwideNetworkPolicy
metadata:
  name: break-glass-allow-all
spec:
  endpointSelector:
    matchExpressions:
      - key: k8s:io.kubernetes.pod.namespace
        operator: In
        values: [flux-system]
  ingress:
    - fromEntities: [all]
  egress:
    - toEntities: [all]
```

2. Verify recovery: flux get kustomizations -A reconciles, coredns answers, webhooks admit.
3. Revert the wave or flip commit in git and push; let Flux reconcile it.
4. Delete break-glass-allow-all and verify again.

- [risk] Flux does not own break-glass-allow-all, so prune never removes it, and HubblePolicyDeny stays silent for that namespace while it exists. Step 4 is mandatory; delete it the same day.

### Phase 5 - Cleanup and docs
1. Remove the old labels, the old CCNPs, custom-egress, ingress-none and the stray ingress.home.arpa/prometheus.
2. Update kubernetes/apps/security/CLAUDE.md, .claude/skills/networking-platform/references/topology.md, BM docs/areas/networking and docs/areas/k8s-workloads, and the HubblePolicyDeny runbook where it names labels.
3. Mark AD-023 rev3 active.

## Acceptance criteria

- [criterion] AC1 grep for allow-world, allow-gateways, allow-gateway-, allow-prometheus, custom-egress, ingress.home.arpa/none, ingress.home.arpa/prometheus under kubernetes/ returns nothing; every label matches (egress|ingress).home.arpa/(to|from)-*.
- [criterion] AC2 No endpoint reaches in-cluster peers without to-cluster or a documented D1 namespace grant (Hubble probe from a label-free test pod is DROPPED).
- [criterion] AC3 cilium-dbg endpoint list shows ingress enforced on every non-host-network endpoint. hostNetwork pods share the host identity and are out of scope (D3).
- [criterion] AC4 A day-long post-flip window has no HubblePolicyDeny alert for legitimate traffic; VolSync nightly backups and Kopia maintenance succeed.
- [criterion] AC5 Flux reconciles, cert-manager issues, Prometheus targets are Up, admission webhooks work.
- [criterion] AC6 AD-023 rev3 recorded; the docs above updated.

## Risks and rollback

- [risk] An incomplete Phase 1 inventory drops legitimate traffic at a flip (Flux stalls, scrape targets Down, a nightly mover cannot reach its peer). Mitigation: evidence first, one wave at a time, a capture running, HubblePolicyDeny as the detector.
- [risk] Hubble's in-memory buffer is seconds wide cluster-wide; nightly flows are only seen by a capture running at that time.
- [risk] The socketLB startup transient (~25 s "no route to host" to a ClusterIP on a strict-egress pod restart) is benign; do not read it as a policy error (cnp-per-app-audit).
- [rollback] Every flip is one selector or one namespace-list change in a CCNP; revert and reconcile. Phase 2 is additive and needs no rollback.
- [rollback] A flip that stalls Flux, coredns or admission cannot reconcile its own revert: Break-glass applies an additive allow-all CCNP first, then the revert. Rehearsed on the canary wave.
- [risk] Single-node cluster: a wrong kube-system or flux-system wave stops the whole cluster, not one replica. The canary wave goes first for this reason.

## Related

- supersedes default-deny-ingress-baseline (folded in; owner decision 2026-12-18)
- relates_to [[AD-023-cnp-threat-model-audit]]
- relates_to [[AD-025-app-template-chart-generated-cnps]]
- relates_to [[egress-fqdn-allowlisting]]
- relates_to [[networking]]
- relates_to [[k8s-workloads]]
- relates_to [[jellyfin-family-access]]

## Dropped 2026-12-23

- [decision] 2026-12-23 (owner) Dropped after an independent audit of the CNP model; superseded by [[network-policy-label-model]], which folds in the reusable parts of this item.
- superseded_by [[network-policy-label-model]]
