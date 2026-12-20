---
title: exposed-app-egress-containment
type: roadmap
permalink: docs/roadmap/exposed-app-egress-containment
topic: Remove the in-cluster egress baseline from the gateway-exposed apps that still
  carry it
status: proposed
priority: high
scope: Put egress.home.arpa/custom-egress on pocket-id, mealie, echo-server and wallos
  so a compromised internet-reachable pod no longer reaches every pod, the node and
  the kube-apiserver; grant back only the named peers each one uses (the OIDC hairpin
  via allow-gateways). Also drop wallos' stale allow-gateway-external grant.
rationale: These four are the only allow-gateway-external pods still on the allow-cluster-egress
  baseline (live show-cnp-matrix 2026-12-20, e:cluster set). The exposed tier is where
  an attacker lands first; closing its lateral path is the risk-proportionate slice
  of an in-cluster egress flip, at four apps instead of the whole fleet, with no Flux
  or webhook break-glass exposure.
related_areas:
- networking
- iam
- k8s-workloads
options:
- A - per-app custom-egress with the existing vocabulary, one commit per app (chosen)
- B - wait for the network-policy-label-vocabulary egress flip (rejected - blocks
  a small high-value change behind a large low-value one)
---

# Exposed-app egress containment

## Metadata (observation-form, schema validation)

- [topic] Remove the in-cluster egress baseline from the gateway-exposed apps that still carry it
- [status] proposed
- [priority] high
- [created] 2026-12-20 - out of the independent network-policy review of 2026-12-18
- [effort] S - one session, four app commits plus a docs commit

## Why

- [problem] `allow-cluster-egress` (kubernetes/apps/kube-system/cilium/netpols/allow-cluster-egress.yaml) grants `toEndpoints: [{}]` + `toEntities: cluster, kube-apiserver` to every pod WITHOUT `egress.home.arpa/custom-egress`. The `cluster` entity includes the node.
- [fact] 12 HelmReleases carry `ingress.home.arpa/allow-gateway-external`. Eight already opt out (sure, jellyfin, actual, paperless, homepage, pingvin-share-x, home-gallery, calibre-web-automated). Four do not: pocket-id, mealie, echo-server, wallos. Live show-cnp-matrix 2026-12-20 confirms `e:cluster` on all four.
- [problem] From any of the four, a code-execution or SSRF foothold reaches the pods whose ingress is still open (Prometheus :9090, source-controller, kube-state-metrics, metrics-server, the cnpg and dragonfly operators, k8tz, reloader), the node ports (kubelet :10250, node-exporter :9100) and the kube-apiserver. Target-side ingress enforcement covers the app pods, not these.
- [fact] The pre-auth exposure is not the same for all four, which sets the order and the weight:

| App | Public route | Pre-auth surface | Current egress | Weight |
|---|---|---|---|---|
| pocket-id | envoy-external, idm | The IdP itself, pre-auth by design | cluster + chart CNP (MaxMind, SMTP2GO FQDNs) | highest - pre-auth and next to every app's trust chain |
| mealie | envoy-external, recipes | Native OIDC; the FastAPI app is reachable before login (local-auth paths 403 at the route) | cluster + world | high - pre-auth app surface plus open world egress |
| echo-server | envoy-external, echo | None: gateway-oidc gate, infra_admins only (provision/pocket-id/clients.yaml) | cluster | low - post-auth only; canary |
| wallos | none - envoy-internal only since 6aaf7bab2 (2026-07-28) | LAN/Tailscale only | cluster + world | medium - not internet-reachable, but its label still claims it is |

- [problem] wallos keeps `ingress.home.arpa/allow-gateway-external` (kubernetes/apps/selfhosted/wallos/app/helmrelease.yaml:18) although commit 6aaf7bab2 removed its envoy-external parentRef. A stale grant: harmless today, wrong the day someone reads the labels as truth.
- [resolves] The "adjacent finding" in [[egress-fqdn-allowlisting]] (mealie and wallos OIDC discovery without allow-gateways): today their server-side discovery to idm reaches envoy through the cluster baseline (split DNS -> envoy-internal VIP, translated to the envoy pod). After custom-egress they need `allow-gateways`, exactly as actual and paperless carry it (kubernetes/apps/security/CLAUDE.md, trust chain section).

## Target state

| App | Labels after | Egress grants after |
|---|---|---|
| echo-server | + custom-egress | DNS only |
| pocket-id | + custom-egress | DNS + chart CNP (MaxMind, SMTP2GO); no in-cluster peer |
| mealie | + custom-egress, + allow-gateways | DNS + world (recipe scraping, Mistral) + envoy :10443 hairpin |
| wallos | + custom-egress, + allow-gateways, - allow-gateway-external | DNS + world + envoy :10443 hairpin |

- [rule] No new label, no new CCNP, no AD-023 revision: every grant above exists today.
- [rule] mealie and wallos keep `allow-world`: mealie scrapes user-supplied URLs, wallos' providers are UI-owned. Narrowing world egress stays with [[egress-fqdn-allowlisting]].
- [rule] Ingress is unchanged except the wallos label removal.

## Phases

### Phase 1 - Evidence
1. `just k8s hubble-live-capture <secs>` while exercising each app's outbound paths: OIDC login on mealie and wallos (after a pod restart, so discovery runs cold), a pocket-id login and a test email, a mealie URL import and an AI parse, a wallos subscription add (logo fetch, exchange rate), an echo request through the gateway.
2. Per app: `just k8s hubble-analyze k8s:app.kubernetes.io/name=<app> FORWARDED egress`. Expected in-cluster destinations: kube-dns, and envoy :10443 for mealie and wallos. Anything else gets a named grant or a reason before the flip.
3. [observation] 2026-12-20 idle 120 s capture: no egress flows for any of the four. An idle window, not proof.

### Phase 2 - Flip, one commit per app, lowest risk first
1. echo-server - canary: no peers, post-auth only, and its failure stops nothing.
2. pocket-id - highest value. Its only expected peers are already in the chart CNP. A failure breaks every login, so do it in a window where the LAN path to the admin UI is not needed, and verify immediately.
3. mealie - add custom-egress and allow-gateways together, in the same commit.
4. wallos - add custom-egress and allow-gateways, remove allow-gateway-external.
5. Update each pod's AD-023 vocabulary comment so it states the new grants.

### Phase 3 - Docs
1. BM docs/areas/networking and docs/areas/k8s-workloads: record that every allow-gateway-external pod is on custom-egress.
2. [[network-policy-label-vocabulary]] Phase 2 table: these four get no `to-cluster`.
3. [[egress-fqdn-allowlisting]]: mark its adjacent finding resolved.

## Acceptance criteria

- [criterion] AC1 `just k8s show-cnp-matrix` shows no `e:cluster` on any pod that has `i:gateway-external`.
- [criterion] AC2 Negative check from mealie (the image has python): a TCP connect to prometheus-operated :9090 and to the kube-apiserver is DROPPED (Hubble verdict). For pocket-id, which is distroless, AC1 plus the Hubble verdicts are the check.
- [criterion] AC3 Functional: OIDC login works on mealie and wallos after a fresh pod restart; a pocket-id login plus a test email succeeds; a mealie URL import and an AI parse succeed; echo answers through the gateway.
- [criterion] AC4 A day after the last flip, there is no HubblePolicyDeny alert for these four apps caused by legitimate traffic.
- [criterion] AC5 wallos shows `i:gateway-internal` only.

## Risks and rollback

- [risk] An unseen in-cluster peer gets dropped, typically a UI-configured notification target that points inside the cluster. Detection: Phase 1 exercise, then HubblePolicyDeny.
- [risk] Startup transient: a strict-egress pod sees about 25 s of "no route to host" to a ClusterIP after a restart (socketLB, see cnp-per-app-audit). If mealie or wallos runs OIDC discovery once at boot and caches the failure, the first login after a restart breaks. AC3 tests a cold start for this reason.
- [risk] pocket-id is a single point for every login. Mitigation: canary first, then verify right after reconcile.
- [rollback] `git revert` of the app's commit. None of these apps is on the Flux, coredns or admission path, so a revert always reconciles; no break-glass needed.

## Out of scope - follow-ups

- [followup] A drift guard: fail CI when a HelmRelease with an envoy-external parentRef or an allow-gateway-external label lacks custom-egress, so the next exposed app cannot regress silently. It needs its own decision: where it lives (beside the route auth guard or as a standalone pre-commit check).
- [followup] wallos runs as root (runAsUser 0), with capabilities not dropped and a writable rootfs (helmrelease.yaml:21-79). A separate hardening item.
- [followup] Narrowing world egress for mealie and wallos stays in [[egress-fqdn-allowlisting]] (mealie: documented exception; wallos: deferred).

## Related

- relates_to [[network-policy-label-vocabulary]] - independent of it; delivers the high-value slice of its Phase 3 without waiting for the rename
- relates_to [[egress-fqdn-allowlisting]]
- relates_to [[AD-023-cnp-threat-model-audit]]
- relates_to [[networking]]
- relates_to [[iam]]
- relates_to [[k8s-workloads]]
