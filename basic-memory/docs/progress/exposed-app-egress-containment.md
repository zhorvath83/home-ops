---
title: exposed-app-egress-containment
type: roadmap
permalink: docs/progress/exposed-app-egress-containment
topic: Remove the in-cluster egress baseline from the gateway-exposed apps that still
  carry it
status: done
priority: high
scope: Put egress.home.arpa/custom-egress on pocket-id, mealie, echo-server and wallos
  so a compromised internet-reachable pod no longer reaches every pod, the node and
  the kube-apiserver; grant back only the named peers each one uses (the OIDC hairpin
  via allow-gateways). Also drop the stale allow-gateway-external grant on wallos
  and actual, and add a three-layer drift guard (static pre-commit, rendered CI, runtime
  alert) so the invariant cannot regress.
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

> Originally at `docs/roadmap/exposed-app-egress-containment`. Moved to `docs/progress/` upon completion per the project's "Fully implemented roadmap items → progress/" convention.

# Exposed-app egress containment

## Metadata (observation-form, schema validation)

- [topic] Remove the in-cluster egress baseline from the gateway-exposed apps that still carry it
- [status] done - Phases 1-4 delivered and live 2026-12-21 (direct to main); AC4 waived by the owner
- [priority] high
- [created] 2026-12-20 - out of the independent network-policy review of 2026-12-18
- [effort] M - the flip is one session (five app commits plus a docs commit); the drift guard is one or two more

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
- [problem] actual has the same stale grant: `ingress.home.arpa/allow-gateway-external` at kubernetes/apps/selfhosted/actual/app/helmrelease.yaml:20, but its only route has been envoy-internal since 47bb69321 (2026-08-05). Found 2026-12-20 by the static guard prototype (Phase 4). actual already carries custom-egress, so only the label goes.
- [resolves] The "adjacent finding" in `egress-fqdn-allowlisting` (dropped, superseded by [[network-policy-label-model]]; note deleted 2026-12-30, kept in git history) (mealie and wallos OIDC discovery without allow-gateways): today their server-side discovery to idm reaches envoy through the cluster baseline (split DNS -> envoy-internal VIP, translated to the envoy pod). After custom-egress they need `allow-gateways`, exactly as actual and paperless carry it (kubernetes/apps/security/CLAUDE.md, trust chain section).

## Target state

| App | Labels after | Egress grants after |
|---|---|---|
| echo-server | + custom-egress | DNS only |
| pocket-id | + custom-egress | DNS + chart CNP (MaxMind, SMTP2GO); no in-cluster peer |
| mealie | + custom-egress, + allow-gateways | DNS + world (recipe scraping, Mistral) + envoy :10443 hairpin |
| wallos | + custom-egress, + allow-gateways, - allow-gateway-external | DNS + world + envoy :10443 hairpin |
| actual | - allow-gateway-external | unchanged (already custom-egress + allow-gateways) |

- [rule] No new label, no new CCNP, no AD-023 revision: every grant above exists today.
- [rule] mealie and wallos keep `allow-world`: mealie scrapes user-supplied URLs, wallos' providers are UI-owned. Narrowing world egress stays with `egress-fqdn-allowlisting`.
- [rule] Ingress is unchanged except the wallos and actual label removals.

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
5. actual - remove allow-gateway-external.
6. Update each pod's AD-023 vocabulary comment so it states the new grants.

### Phase 3 - Docs
1. BM docs/areas/networking and docs/areas/k8s-workloads: record that every allow-gateway-external pod is on custom-egress.
2. `network-policy-label-vocabulary` (dropped, superseded by [[network-policy-label-model]]) Phase 2 table: these four get no `to-cluster`.
3. `egress-fqdn-allowlisting`: mark its adjacent finding resolved.

### Phase 4 - Drift guard

Two invariants, checked in three layers:

- [rule] I1 - a pod labelled `ingress.home.arpa/allow-gateway-external` also carries `egress.home.arpa/custom-egress`.
- [rule] I2 - a pod labelled `ingress.home.arpa/allow-gateway-external` is the backend of an envoy-external HTTPRoute (catches the wallos/actual drift).
- [rule] Exemptions live in a list with `reason` and `control`; a known gap is `temporary: true` with a `tracking` permalink - the provision/pocket-id/clients.yaml `exempt` pattern. Empty after Phase 2.

| Layer | When | Covers | Cannot see |
|---|---|---|---|
| L1 static (pre-commit) | every commit touching `^kubernetes/.*\.ya?ml$` | app-template HelmReleases: `defaultPodOptions.labels` + `controllers.*.pod.labels`; routes in `values.route` and in sibling HTTPRoute files of the app directory | non-HelmRelease carriers (the Grafana CR), non-app-template chart podLabels, labels lost in a chart upgrade |
| L2 rendered (GitHub Actions) | PR and push to main on `kubernetes/**` | the full render: HTTPRoute -> Service selector -> pod template labels, every chart | out-of-band objects |
| L3 runtime (PrometheusRule) | continuous | live pods: operator-generated pods, manual applies, a forgotten break-glass | - |

1. L1: bash + yq + jq script with fixture tests, a pre-commit hook beside `pocket-id-route-guard`. Offline and deterministic.
2. L2: reuse the Route Auth Guard rendered job's `flate build all` (widen `--only-kinds` with Service, Deployment, StatefulSet, DaemonSet, CronJob, Job) or a sibling workflow. On Renovate PRs it gates the merge; on direct pushes to main it is post-hoc, which is why L1 exists.
3. L3: add the two labels to kube-state-metrics `metricLabelsAllowlist` for pods (not set today, kube-prometheus-stack/app/helmrelease.yaml:210), then an alert on `kube_pod_labels` with the external label and no custom-egress, with a promtool test.
4. Enable L1 after Phase 2, or earlier with the four apps as temporary exemptions.

- [decision] RESOLVED 2026-12-21 (owner) - tools/netpol-guard/; L2 in a sibling workflow.
- [observation] 2026-12-20 measurements, flate 0.8.2 on the workstation, outside the sandbox. Full `flate build all` limited to workload kinds: 5.3 s cold, 1-3 s warm, but 19-27 OCI charts failed on every run. With a dead proxy and a warm `--cache-dir`, nothing rendered: flate resolves chart tags against the registry on every run, and the cache does not replace that. `--base HEAD` (changed-only): about 12 s, also network-bound. ghcr.io refused 3 of 8 direct connections from the workstation (curl, same window). A rendered pre-commit would fail or silently skip for network reasons, so the rendered check stays in CI.
- [observation] 2026-12-20 static prototype (yq + jq over every HelmRelease): 0.13 s. I1 flagged exactly pocket-id, mealie, echo-server and wallos. I2 flagged wallos and actual (real), plus sure and pocket-id (false positives: their route lives in a sibling httproute.yaml, which the script must read).

## Execution

### Session 2026-12-20/21 - Phases 1-3

- [decision] 2026-12-20 (owner): all four phases in scope; live Hubble capture with owner-driven traffic; direct to main, one commit per app, each push approved separately and verified live before the next.
- [evidence] Phase 1, 420 s cluster-wide capture 2026-12-20 with mealie and wallos restarted cold and the owner exercising OIDC logins, a pocket-id login and test email, a mealie URL import and AI parse, a wallos subscription add (the Fixer rate refresh not exercised). Initiated in-cluster egress: mealie and wallos -> kube-dns :53 and envoy-internal :10443 only; pocket-id -> kube-dns only (plus mail-eu.smtp2go.com :465 via the chart CNP); echo-server none. No unexpected peer.
- [observation] mealie's URL import and AI parse produced no world flow inside the window (likely outside it). Not a flip risk: allow-world is unchanged.
- [change] Phase 2 commits, in order: 774b2f87a echo-server, 54913cdf2 pocket-id, 3497da555 mealie (+ allow-gateways), 30e5dfd18 wallos (+ allow-gateways, - allow-gateway-external), de4180381 actual (- allow-gateway-external). Each AD-023 vocabulary comment states the new grants.
- [verified] AC1 2026-12-21: show-cnp-matrix lists 11 gateway-external pods, 0 with e:cluster.
- [verified] AC2 2026-12-21: from mealie (python) and wallos (php), TCP to prometheus-operated :9090 and kubernetes.default :443 times out; Hubble shows `Policy denied` DROPPED to prometheus-kube-prometheus-stack-0:9090 and 192.168.1.11:6443. pocket-id and echo-server: matrix + zero drops.
- [verified] AC5 2026-12-21: wallos and actual show i:gateway-internal only.
- [verified] pocket-id after the flip: discovery, jwks and /login answer 200 from outside, echo's gateway-oidc redirect lands on idm/authorize, and the owner's passkey login from outside works. Test email not re-run (SMTP2GO is a chart-CNP FQDN rule, untouched by the flip).
- [verified] OIDC discovery from the mealie and wallos pods through the envoy hairpin answers after the flip.
- [open] AC3: owner's OIDC login on mealie and wallos after the flip, a mealie URL import and AI parse, a wallos subscription add.
- [open] AC4: no legitimate HubblePolicyDeny for the four apps by 2026-12-22. The deliberate negative probes (9 SYN each from mealie and wallos, 2026-12-21 ~10:30Z) may have fired one.
- [docs] Phase 3: [[networking]] and [[k8s-workloads]] updates 2026-12-21; `network-policy-label-vocabulary` Phase 2 note; `egress-fqdn-allowlisting` adjacent finding marked resolved.
- [followup] fin-mcp: a CrowdSec self-ban on 2026-12-21 (see the [[networking]] update) came from the workstation MCP gateway reaching sure's LAN-only /mcp over the public edge. Owner decision: LAN-only host `fin-mcp.${PUBLIC_DOMAIN}` on envoy-internal only, sure's MCP + OAuth surface moved there, the client URL changed in its source. Separate change after this item.
- [resolved] 2026-12-21 fin-mcp delivered (b2731d503): route sure-mcp on envoy-internal, only /mcp; client URL switched in ~/.code-executor/mcp.json (machine-local entry); verified 401 without bearer, no public record; see the [[networking]] update.


### Session 2026-12-21 - Phase 4 drift guard

- [decision] 2026-12-21 (owner): scripts live in `tools/netpol-guard/` (bash + yq + jq, the pocket-id guard pattern); L2 runs in a sibling workflow `Netpol Guard`, not inside Route Auth Guard.
- [change] 557b34c3c: `tools/netpol-guard/lint.sh` (L1, pre-commit hook `netpol-guard`), `lint-rendered.sh` (L2), `exemptions.yaml` (empty), `tests/run.sh` + `tests/fixtures/base` (29 cases, hook `netpol-guard-tests`), `.github/workflows/netpol-guard.yaml`.
- [change] 01091e3e5: kube-state-metrics `metricLabelsAllowlist` pods=[allow-gateway-external, custom-egress]; PrometheusRule `exposed-pod-egress` with ExposedPodClusterEgress (critical, for 5m) and ExposedPodLabelsAbsent (warning, for 15m, the blind-guard check); promtool test beside it.
- [fact] yq's recursive descent inside an object constructor drops sibling keys and emits empty rows for non-matching documents; the guard walks HelmRelease values in jq and filters `select(.file != null)`, as the pocket-id guard does.
- [verified] AC6 2026-12-21: L1 passes the tree (10 exposed pods, 0.5 s); fixtures fail on allow-gateway-external without custom-egress (default and controller labels) and on the label without an envoy-external route (values.route and sibling HTTPRoute).
- [verified] AC7 2026-12-21: L2 passes a full local render (flate, 189 objects, 10 exposed pods); fails on the real render with mealie's custom-egress removed, and in fixtures on a raw Deployment and a CronJob carrier.
- [verified] AC8 2026-12-21: promtool positive, negative and `for` boundary cases for both alerts pass.
- [verified] L3 live 2026-12-21: kube_pod_labels lists 11 exposed pods (the 10 above plus the operator-generated grafana pod), all with custom-egress; no ExposedPod* alert. Netpol Guard, Route Auth Guard, Flate and Workflow Lint green on 01091e3e5.
- [verified] AC3 2026-12-21 (owner): mealie and wallos OIDC login after the flip, a mealie URL import and AI parse, a wallos subscription add all work; pocket-id passkey login verified earlier the same day.
- [waived] AC4 2026-12-21 (owner): the 24h HubblePolicyDeny window was not awaited. Residual risk: a rare in-cluster peer of the four apps not seen in the capture would surface as a HubblePolicyDeny page; rollback is a git revert of the app commit.
- [closed] 2026-12-21: moved from docs/roadmap/ to docs/progress/.

## Acceptance criteria

- [criterion] AC1 `just k8s show-cnp-matrix` shows no `e:cluster` on any pod that has `i:gateway-external`.
- [criterion] AC2 Negative check from mealie (the image has python): a TCP connect to prometheus-operated :9090 and to the kube-apiserver is DROPPED (Hubble verdict). For pocket-id, which is distroless, AC1 plus the Hubble verdicts are the check.
- [criterion] AC3 Functional: OIDC login works on mealie and wallos after a fresh pod restart; a pocket-id login plus a test email succeeds; a mealie URL import and an AI parse succeed; echo answers through the gateway.
- [criterion] AC4 A day after the last flip, there is no HubblePolicyDeny alert for these four apps caused by legitimate traffic.
- [criterion] AC5 wallos and actual show `i:gateway-internal` only.
- [criterion] AC6 The L1 hook passes on the tree with an empty exemption list, and fails on a fixture that adds allow-gateway-external without custom-egress, and on one that keeps the label without an envoy-external route.
- [criterion] AC7 The L2 CI job fails on the same two cases expressed through a non-app-template carrier (a chart podLabels value or a raw manifest).
- [criterion] AC8 promtool test for the runtime rule: fires on a kube_pod_labels series with the external label and no custom-egress; silent otherwise.

## Risks and rollback

- [risk] An unseen in-cluster peer gets dropped, typically a UI-configured notification target that points inside the cluster. Detection: Phase 1 exercise, then HubblePolicyDeny.
- [risk] Startup transient: a strict-egress pod sees about 25 s of "no route to host" to a ClusterIP after a restart (socketLB, see cnp-per-app-audit). If mealie or wallos runs OIDC discovery once at boot and caches the failure, the first login after a restart breaks. AC3 tests a cold start for this reason.
- [risk] pocket-id is a single point for every login. Mitigation: canary first, then verify right after reconcile.
- [rollback] `git revert` of the app's commit. None of these apps is on the Flux, coredns or admission path, so a revert always reconciles; no break-glass needed.

## Out of scope - follow-ups

- [followup] wallos runs as root (runAsUser 0), with capabilities not dropped and a writable rootfs (helmrelease.yaml:21-79). A separate hardening item.
- [followup] Narrowing world egress for mealie and wallos stays in `egress-fqdn-allowlisting` (mealie: documented exception; wallos: deferred).

## Related

- relates_to [[network-policy-label-model]] - independent of it; delivered the high-value slice of the dropped `network-policy-label-vocabulary` Phase 3 without waiting for the rename
- relates_to [[AD-023-cnp-threat-model-audit]]
- relates_to [[networking]]
- relates_to [[iam]]
- relates_to [[k8s-workloads]]
