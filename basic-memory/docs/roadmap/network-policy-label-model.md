---
title: network-policy-label-model
type: roadmap
permalink: docs/roadmap/network-policy-label-model
topic: Label-readable Cilium network policy model - grant-only labels, service labels
  for in-cluster peers, default-deny where it is proportionate
status: in-progress
priority: high
scope: Make a pod's labels state what it may reach and who may reach it. Quick wins
  first (comment hygiene, a read-only policy matrix, three targeted closures), then
  service labels (to-<svc>) that declare each in-cluster edge once on the callee side,
  a grant-only to-*/from-* vocabulary, an egress flip cluster-wide and ingress default-deny
  in the app namespaces only. Platform namespaces stay outside namespace-wide ingress
  default-deny.
rationale: Independent audit 2026-12-21. The model is strong on security (fleet-wide
  world default-deny, contained public edge, deny-flow alerting) but hard to read
  - a pod's effective policy is the union of four sources, two baselines are invisible,
  allow-* labels silently close ingress, and every in-cluster edge is written twice.
  Residual risk is lateral reach from hostile-input internal apps (qbittorrent, *arr)
  to ingress-open recon targets (prometheus, hubble-relay, flux source-controller).
related_areas:
- networking
- k8s-workloads
options:
- A - keep the AD-023 vocabulary, add docs and a matrix only (rejected - labels keep
  lying by omission)
- B - full grant-only vocabulary with cluster-wide ingress default-deny incl. platform
  namespaces (rejected - outage and webhook-fragility cost exceeds the recon-only
  risk it closes)
- C - grant-only vocabulary + service labels + egress flip cluster-wide + ingress
  default-deny in app namespaces + targeted platform closures (chosen)
---

# network-policy-label-model

Supersedes `network-policy-label-vocabulary` (note deleted 2026-12-27, kept in git history) and [[egress-fqdn-allowlisting]] (both dropped 2026-12-23). Their reusable parts - the to-*/from-* vocabulary, the evidence method, the break-glass procedure, the canary wave, the FQDN classification axis and Wave 1 - are folded in below.

## Metadata (observation-form, schema validation)

- [topic] Label-readable Cilium network policy model
- [status] in-progress - Phase 1 started 2026-12-27 (direct to main, one commit per change, as exposed-app-egress-containment)
- [priority] high
- [created] 2026-12-23
- [effort] L - Phase 1 is one session; the service-label phase is one commit per service
- [decision] 2026-12-23 (owner) Drop the two earlier roadmap items and run this one; include audit items R1 (comment hygiene), R2 (policy matrix) and R3 (targeted closures)

## Audit baseline (2026-12-21, code + live cilium-dbg endpoint list)

- [strength] allow-dns-egress selects every pod, so world egress is default-deny fleet-wide; DNS goes through the L7 proxy.
- [strength] envoy-external accepts only towonel-agent (PROXY v2 trust anchor); exposed apps carry custom-egress, guarded by tools/netpol-guard (I1/I2) and ExposedPodClusterEgress.
- [strength] Policy-denied flows are exported to VictoriaLogs; HubblePolicyDeny and HubbleDNSExfilSuspected alert on them.
- [problem] M1 - a pod's effective policy is the union of four carriers: label CCNPs, the namespace clause of allow-world-egress (flux-system, cert-manager), standalone CNP files, and app-template networkpolicies blocks (AD-025).
- [problem] M2 - hidden semantics: no egress label = full in-cluster egress; no ingress label = ingress open; any allow-* ingress label also denies everyone else (crowdsec-agent CNP header records being bitten); custom-egress is a negative label; allow-gateways (egress) vs allow-gateway-internal (ingress) differ by one word.
- [problem] M3 - every in-cluster edge of a custom-egress caller is written twice (caller egress + callee ingress, often in two carriers); a missing half is a silent drop caught only at runtime.
- [problem] M4 - stale and jargon comments: the envoy-external/-internal CNPs claim the baseline covers the public internet (false since the world flip) and the comment is indented inside toPorts; tuppr and victoria-logs comments name labels that do not exist (ingress.home.arpa/prometheus, {gateways,prometheus}); V3 flip, V5e, D3, D10, Phase 2, rev4 are unreadable without BM; several headers exceed the 1-3 line comment policy (allow-cluster-egress 17, allow-dns-egress 14, blackbox 7, tuppr 6).
- [problem] M5 - hardcoded 192.168.1.1 / 192.168.1.10 in the kube-prometheus-stack and blackbox CNPs while victoria-logs uses ${ROUTER_IP} and NAS_IP exists; both io.kubernetes.pod.namespace and k8s:io.kubernetes.pod.namespace are used; probe handling follows three different beliefs across files.
- [risk] S1 - 26 endpoints are ingress-unenforced (cert-manager x3, cnpg and dragonfly operators, flux x5, coredns, hubble-relay, k8tz, metrics-server, snapshot-controller, intel-gpu plugin, reloader, isponsorblocktv, envoy-gateway controller, k8s-gateway, kube-state-metrics, prometheus, prometheus-adapter, prometheus-operator, sure-worker, volsync). Every pod without custom-egress reaches them, including qbittorrent and the *arr stack, which parse hostile input. Mostly recon (prometheus :9090 metrics, hubble-relay flows, source-controller artifacts); node and apiserver endpoints are authenticated.
- [risk] S2 - some FQDN grants are any-bucket destinations (storage.googleapis.com for grafana, *.s3.de.io.cloud.ovh.net): exfil-capable. Accepted and documented; FQDN policy is a commodity-C2 control, not an exfil control.
- [out-of-scope] S3 - node ports on the LAN are not covered by any CNP; the right tool is the Talos ingress firewall, a separate item.

## Target model

Every label is a grant; no label, no access (inside the default-deny scope). DNS stays universal. One key per destination class; where a class can be open or narrowed, the value says which.

| Layer | Label | Grants | Enforced by |
|---|---|---|---|
| generic egress | egress.home.arpa/to-internet: open | public internet, RFC1918 + CGNAT excluded | Cilium (the CCNP selects the value open) |
| generic egress | egress.home.arpa/to-internet: listed | only the app's own FQDN or CIDR+port list | the app's CNP; netpol-guard checks label <-> list |
| generic egress | egress.home.arpa/to-lan: listed | only the LAN addresses in the app's own CNP | the app's CNP; netpol-guard checks label <-> list |
| generic egress | egress.home.arpa/to-gateways | envoy-internal/-external :10443 (OIDC hairpin) | Cilium |
| generic egress | egress.home.arpa/to-apiserver | kube-apiserver (incl. Talos apid on the single node) | Cilium |
| generic egress | egress.home.arpa/to-cluster | any in-cluster endpoint, host, kube-apiserver - coarse, rare | Cilium |
| generic ingress | ingress.home.arpa/from-gateway-internal | envoy-internal | Cilium |
| generic ingress | ingress.home.arpa/from-gateway-external | envoy-external | Cilium |
| generic ingress | ingress.home.arpa/from-prometheus | Prometheus scrape | Cilium |
| generic ingress | ingress.home.arpa/from-lan: listed | only the LAN sources in the app's own CNP (LB fromCIDR, router syslog) | the app's CNP; netpol-guard checks label <-> list |
| service egress | egress.home.arpa/to-<app> | the callee's consumer API ports | Cilium (to-<app> CCNP, consumer spec) |
| service ingress | ingress.home.arpa/from-consumers | holders of to-<own app name> may reach this pod | Cilium (to-<app> CCNP, callee spec requires this label) |

- [rule] Service label: one CCNP named to-<app> in the callee's app directory with two specs. Spec 1 selects the consumers by egress.home.arpa/to-<app> and grants egress to the callee's ports. Spec 2 selects the callee by app.kubernetes.io/name=<app> AND ingress.home.arpa/from-consumers and grants ingress from the label. Without from-consumers the edge does not work, so neither side's labels can lie. <app> is the callee's app.kubernetes.io/name; a grep for to-<app> lists the consumers. Precedent for CCNP specs and for CCNPs under a targetNamespace Kustomization: cilium/netpols.
- [rule] Used for every in-cluster consumer edge, also with a single consumer - the labels must not stay silent exactly where they are least expected.
- [rule] One service label = the callee's consumer API ports only; admin and metrics ports are not included.
- [rule] Exceptions stay explicit in the callee's policy with a one-line reason: (a) plumbing inside one product - operator to instance (cnpg -> postgres, dragonfly-operator -> dragonfly), crowdsec agent/appsec -> lapi; (b) callers whose chart cannot carry pod labels (flux notification-controller -> alertmanager, envoy -> crowdsec-bouncer); (c) a consumer needing a non-API port (crowdsec-web-ui -> :6060). All three live in platform namespaces.
- [rule] listed values: the list itself stays app-own content (AD-025 carrier rules unchanged); the label states that it exists. A listed label without a list fails closed (no access); a list without the label is a hidden grant and fails netpol-guard on the rendered output (lint-rendered.sh path).
- [rule] to-apiserver replaces the explicit toEntities kube-apiserver rules in app CNPs (homepage, external-dns, silence-operator, grafana-operator, tuppr, ESO controller and cert-controller).
- [rule] A shared external destination used by several pods may take a generic egress label of its own (to-s3 for the backup plane), following the same CCNP pattern. A dedicated LAN label (to-nas) only when a third NAS consumer appears; until then to-lan: listed covers prometheus and blackbox.
- [rule] Removed at the end: custom-egress, ingress.home.arpa/none, every allow-* name (allow-world becomes to-internet: open).

### Global facts the labels do not show (documented once, in the label legend)

- [fact] DNS to kube-dns is granted to every pod.
- [fact] Reply traffic of an allowed connection passes (conntrack).
- [fact] Host-to-pod traffic passes regardless of policy (kubelet probes, port-forward; allow-localhost unset on Cilium 1.20.5), and hostNetwork pods are outside pod policy - to be confirmed on the Wave 0 canary.
- [fact] to-cluster is wider than its name: it includes the node and the kube-apiserver.
- [fact] In platform namespaces (D2) a missing ingress label means open, and any ingress label or rule closes the rest; there the labels tell the truth for egress only.

### Service-label inventory (first estimate - Phase 2 confirms)

| Service | Consumers |
|---|---|
| postgres | sure, postgres-backup |
| dragonfly | paperless, sure |
| llama-cpp | open-webui, paperless-gpt, sure |
| paperless | paperless-gpt |
| radarr, sonarr | arr-search, bazarr, prowlarr, seerr, recyclarr, maintainerr |
| prowlarr, qbittorrent | radarr, sonarr |
| jellyfin | maintainerr, seerr, crosswatch |
| alertmanager | grafana, silence-operator, vmalert-logs (+ flux exception) |
| victoria-logs | grafana, vmalert-logs, crowdsec, victoria-logs-collector |
| prometheus | grafana, prometheus-adapter |
| prometheus-pushgateway | crowdsec-blocklist-import |
| crowdsec-lapi | crowdsec-bouncer, crowdsec-web-ui, crowdsec-blocklist-import |
| crowdsec-appsec | crowdsec-bouncer |
| onepassword-connect | external-secrets |
| grafana | grafana-operator |

## Scope of ingress default-deny

- [decision] D1 2026-12-23 (owner confirmed 2026-12-27) Namespace-wide ingress default-deny covers the app namespaces only: ai, security, selfhosted, media, downloads. There a missing ingress label means closed, so the labels tell the whole truth.
- [decision] D2 2026-12-23 (owner confirmed 2026-12-27) Platform namespaces (kube-system, flux-system, cert-manager, networking, observability, database, external-secrets, crowdsec, volsync-system, system-upgrade) stay permanently outside namespace-wide default-deny, consistent with AD-023 class-P. Workloads there keep their existing closures and get targeted ones where the value is real (R3). Documented rule: in a platform namespace a missing ingress label means open.
- [rationale] Platform pods are vendored controllers, operators and admission webhooks. Closing them needs a from-apiserver grant per webhook, every chart upgrade that adds a webhook breaks silently, and a wrong kube-system or flux-system wave stops the single node and cannot reconcile its own revert. What it would protect is mostly recon and authenticated endpoints, which R3 closes at a fraction of the cost.
- [trigger] Revisit D2 when any of these holds: a second node or a second human admin; a platform component gets a public route; a workload that runs untrusted code arrives in a platform namespace; a recon-grade endpoint is found open beyond the R3 set.
- [decision] D3 2026-12-27 (corrected; owner confirmed 2026-12-27) The egress flip is cluster-wide. A namespace clause granting to-cluster applies only to the vendored platform pods that run on the in-cluster baseline today and cannot carry pod labels, each listed by name with a reason. Every labelable pod - platform ones included - gets explicit labels. A blanket namespace grant would widen the pods already contained today (external-dns, onepassword-connect, ESO, grafana, towonel-agent, silence-operator and the other custom-egress pods) - a security regression.
- [consequence] No from-apiserver label is needed: the app namespaces host no admission webhook or aggregated API (tuppr and the ESO webhook keep their explicit kube-apiserver ingress).

## Phases

### Phase 0 - ADR

1. Write AD-029 refining AD-023: grant-only to-*/from-* vocabulary, service labels, egress flip, default-deny scope D1-D3.
2. AD-029 reverses one AD-023 rev2 rejection on purpose: source-side east-west egress via per-relation capability labels. The service label is per service, not per pair, and it carries the target-side ingress half with it, so target-side containment is kept; the gain is a single declaration per edge and labels that read as the truth. The exposed-app containment (custom-egress on exposed apps) already moved part of the fleet to source-side control.
3. AD-023 stays the threat model; AD-025 (carrier) unchanged.

### Phase 1 - Quick wins (R1, R2, R3)

R1 - comment hygiene, no behaviour change:
1. envoy-external/-internal CNPs: drop the stale "outbound HTTPS to the public internet" claim and the comment indented inside toPorts.
2. tuppr and victoria-logs: fix the non-existent label names; replace V3/V5e/D3/D10/Phase 2/rev4 jargon with plain words across CNP comments.
3. Trim headers to the 1-3 line policy (allow-cluster-egress, allow-dns-egress, blackbox, tuppr, victoria-logs, crowdsec).
4. kube-prometheus-stack and blackbox CNPs: 192.168.1.1 -> ${ROUTER_IP}, 192.168.1.10 -> ${NAS_IP} (cluster-settings substitution already reaches every child Kustomization).
5. One namespace key form (k8s:io.kubernetes.pod.namespace) in envoy and towonel-agent CNPs.
6. Validate: flux-local render diff shows comment and substitution changes only.

R2 - read-only policy matrix:
1. ALREADY EXISTS (found 2026-12-27, missed by the audit): just k8s show-cnp-matrix (kubernetes/mod.just, commit 409242998) evaluates every live CNP/CCNP selector against every pod - one column per CCNP and direction, e:open / i:open for unenforced directions, the app CNPs per pod. New-vocabulary CCNPs appear as new columns automatically. No new recipe; the ACs below use show-cnp-matrix.
2. Role: the verifier that labels and live state agree (used by AC4-AC7), not the daily view - the labels are the daily view.
3. Runs outside the sandbox (cluster access), read-only.

R3 - targeted closures:
1. qbittorrent: no in-cluster egress (it is a callee only). Confirm with just k8s hubble-analyze k8s:app.kubernetes.io/name=qbittorrent FORWARDED egress over a capture window, then add custom-egress beside allow-world.
2. Targeted ingress CNPs, consumers from evidence (Phase 2 method), port-precise:
   - prometheus :9090 - candidates grafana, prometheus-adapter; keep config-reloader and probe paths working.
   - hubble-relay :4245 - candidates hubble-ui; verify that the just k8s hubble-* port-forward path still works (host identity).
   - flux source-controller :9090 - DROPPED from R3 (owner, 2026-12-27): it serves only the public GitHub repo and public charts, so closing it buys almost nothing, while a wrong rule stops Flux from fetching artifacts, its own revert included. Leaving it open keeps the git-revert rollback valid for every R3 closure.
4. Verify: from a downloads pod, prometheus :9090, hubble-relay :4245 and source-controller :9090 are DROPPED; flux get kustomizations -A reconciles; Grafana dashboards load; HPA metrics via prometheus-adapter answer.

### Phase 2 - Evidence

1. just k8s hubble-status; several just k8s hubble-live-capture windows including the nightly window (VolSync movers, Kopia maintenance, 01:00 jobs, Renovate-driven rollouts) - the relay buffer holds only seconds cluster-wide.
2. Per workload: in-cluster peers and ports (just k8s hubble-analyze <label> FORWARDED egress|ingress) - fills the service-label inventory and tells which pods truly need to-cluster.
3. For external destinations use the FQDN cache: cilium-dbg fqdn cache list -o json joined with cilium-dbg endpoint list on endpoint-id; take snapshots over several days and exercise the outbound features, otherwise only the idle path is covered.
4. Confirm the break-glass prerequisites: no admission webhook matches cilium.io resources; workstation kubectl reaches the apiserver independently of the CCNPs.

### Phase 3 - Service labels (one commit per service, additive)

1. Add the to-<app> CCNP in the callee's app directory, the to-<app> label on its consumers and ingress.home.arpa/from-consumers on the callee, all in the same commit.
2. Verify with the matrix and a capture (no new drops), then remove the now-redundant explicit rules on both sides in a follow-up commit.
3. Extend tools/netpol-guard: every to-<app> label used on a pod has a CCNP of that name (error); the callee of every to-<app> CCNP carries from-consumers (error); a to-<app> CCNP no pod uses, or from-consumers on a pod no to-<app> CCNP selects (warning).
4. Order: services whose consumers are custom-egress first (postgres, dragonfly, llama-cpp, paperless, alertmanager, victoria-logs, onepassword-connect, grafana), the downloads/media mesh after.

### Phase 4 - Generic vocabulary, additive

1. Add the to-*/from-* CCNPs beside the old ones; add the new labels beside the old ones. Policies are additive, nothing narrows.
2. to-cluster only where Phase 2 shows a need beyond the pod's service labels and to-apiserver; the namespace clause only for the listed unlabelable vendored pods (D3).
4. to-internet: open on today's allow-world pods; to-internet: listed, to-lan: listed and from-lan: listed on every pod whose own policy holds such a list (towonel-agent, onepassword-connect, grafana, the FQDN apps; prometheus and blackbox for LAN; victoria-logs and envoy-internal for LAN sources); add the rendered netpol-guard check that label and list agree.
3. Chart podLabels wherever the chart allows them; a namespace clause only for the rest, each listed with a reason.

### Phase 5 - Egress flip

1. Point the in-cluster egress CCNP at to-cluster presence plus the platform namespace clause, instead of custom-egress absence.
2. Verify with a capture, the matrix and HubblePolicyDeny; rollback is reverting the selector.
3. If the flip stalls Flux itself, the revert cannot reconcile: break-glass.

### Phase 6 - Ingress default-deny in the app namespaces

1. One default-deny CCNP whose namespace list grows wave by wave (D1 namespaces only).
2. Wave 0 canary: ai - host probes, gateway-internal ingress, Prometheus scrape, a service label (open-webui -> llama-cpp), a nightly VolSync mover; its failure stops nothing else. Hold it over one nightly window; rehearse break-glass once here.
3. Then security, selfhosted, media, downloads; verify each before the next.
4. Probes: live evidence 2026-12-18 (jellyfin ingress-enforced, httpGet liveness passes; allow-localhost unset on Cilium 1.20.5) says host-to-pod traffic passes regardless of policy. Wave 0 confirms it; then the explicit host/kube-apiserver probe rules in app CNPs are removed as dead weight.

### Phase 7 - Cleanup and docs

1. Remove the old labels and CCNPs, custom-egress, ingress-none, the stray ingress.home.arpa/prometheus mentions.
2. Move the exposed-app guard to the new names: tools/netpol-guard I1/I2, the ExposedPodClusterEgress / ExposedPodLabelsAbsent rules and their tests, the kube-state-metrics metricLabelsAllowlist.
3. Update kubernetes/apps/security/CLAUDE.md, .claude/skills/networking-platform/references/topology.md, BM docs/areas/networking and docs/areas/k8s-workloads, the HubblePolicyDeny runbook. Add a one-table label legend in docs/areas/networking.
4. Mark AD-029 active.

### Phase 8 - FQDN narrowing for credential holders (optional, low priority)

- [method] Classify by who owns the destination list: image/git-owned -> convert; UI-owned (indexers, subtitle providers, notification agents, recipe URLs) -> keep open, converting installs a silent-breakage trap; DNS-blind (raw IPs, resolver bypassing the L7 proxy) -> structurally impossible.
- [scope] Convert only: the backup plane (kopia UI, KopiaMaintenance, ReplicationSource/Destination movers via moverPodLabels) with a shared to-s3 label; alertmanager (api.pushover.net, hc-ping.com); recyclarr (github.com, raw.githubusercontent.com; radarr/sonarr via service labels); crosswatch (only the providers actually enabled).
- [decision-open] to-s3 names the OVH endpoint in git while 1Password owns it for the movers; backrest already names it. A region change then breaks backups until the CCNP follows - write the coupling into the file comment.
- [exception] Stay open, one-line reason next to the label: qbittorrent (DNS-blind peers), isponsorblocktv (DoH sidecar), prowlarr (UI-owned indexer concentrator - keeping it open is what lets sonarr/radarr reach trackers only through it), jellyfin (UI-owned plugins), mealie (scraping arbitrary URLs is the feature), speedtest-exporter (dynamic server pool), bazarr and wallos (UI-owned).
- [rule] Per-app work unit: the label change and its CNP in one commit; rollback is reverting that commit.

## Execution

### Session 2026-12-27 - Phase 1

- [finding] R2 already exists as just k8s show-cnp-matrix; the audit missed it. Phase 1 is R1 + R3.
- [check] cluster-settings substitution reaches the kube-prometheus-stack and blackbox Kustomizations (both already use ${PUBLIC_DOMAIN}); ${NAS_IP} is in use elsewhere.
- [done] R1 - 9403c705c: 14 policy files; headers cut to <=3 lines of why, planning jargon (V3, V5e, rev4, D3, D10, Phase 2) and stale label names removed, the false envoy "internet egress" comment dropped, router/NAS literals -> ${ROUTER_IP}/${NAS_IP}, namespace key -> k8s: form everywhere. flate diff vs HEAD (strict substitutions): only the key-form change in envoy-external, envoy-internal, towonel-agent; IP substitutions render identical.
- [evidence] R3 capture 2026-12-27 19:47-20:02 (just k8s hubble-live-capture 900), no DROPPED at any target: qbittorrent egress = DNS + world only (config: AutoRun empty, no proxy, RSS/mail off; init fetches ipfilter from GitHub, poststart calls 127.0.0.1). prometheus :9090 <- prometheus-adapter + kube-apiserver identity (probes, apiserver proxy); config adds grafana datasource and crowdsec-web-ui /federate. hubble-relay <- kube-apiserver identity on :4222 (gRPC health) only; hubble-ui calls :4245; the hubble CLI port-forward lands on the pod loopback and never shows in Hubble. source-controller <- kustomize-/helm-controller :9090, kube-apiserver :9440, prometheus :8080.
- [decision] 2026-12-27 (owner) source-controller dropped from R3 (public content only; a wrong rule blocks Flux's own revert). Owner confirmed homepage has no Prometheus widget.
- [decision] 2026-12-27 (owner) Targeted closures on platform workloads (prometheus, hubble-relay) are in scope per D2; D2 excludes only namespace-wide default-deny.
- [done] R3 - f6e56b0c5 qbittorrent custom-egress (beside allow-world); aeb534632 prometheus ingress (grafana, prometheus-adapter, crowdsec-web-ui on :9090, kube-apiserver/host on :9090); b223fe4d6 hubble-relay CNP in cilium/app (hubble-ui :4245, kube-apiserver/host :4222). Pushed, reconciled.
- [verified] 2026-12-27 live: CNPs Valid; sonarr -> prometheus :9090 and -> hubble-relay timeout (dropped); qbittorrent -> sonarr and -> prometheus timeout; sonarr -> qbittorrent 200; qbittorrent -> github 200; grafana -> prometheus ready; crowdsec-web-ui /federate 200; external.metrics APIService Passed, 11/11 HPA ValidMetricFound; 58 up / 0 down; just k8s hubble-status Ok; hubble-ui backend logs clean; 60 s capture no DROPPED at prometheus/hubble-relay; show-cnp-matrix: qbittorrent e:cluster empty.
- [verified] R1 live 2026-12-27: all 14 touched Kustomizations at a038b817, CNPs Valid with k8s: keys and substituted IPs; every touched scrape up=1, all blackbox probes 1.
- [status] Phase 1 complete (R1 + R3; R2 pre-existing). Next: Phase 0 AD-029, then Phase 2 evidence.
- [note] Hubble-UI path to relay is rule-matched on k8s-app=hubble-ui; confirm once by opening the UI.

### Session 2026-12-27 - Phase 0

- [done] AD-029 written (docs/decisions/AD-029-network-policy-label-model), status proposed until Phase 7 marks it active; refines AD-023, reverses its rev2 per-relation-label rejection on purpose.
- [decision] 2026-12-27 (owner) D1-D3 confirmed; AD-029 stays proposed until Phase 7.
- [status] Phases 0 and 1 complete. Next: Phase 2 evidence (incl. a nightly window).

## Break-glass (Phases 1 R3, 5, 6)

- [rule] A GitOps revert is not enough when a change breaks Flux (kustomize/helm-controller -> source-controller :9090), coredns or admission: nothing reconciles the revert.
- [rule] Recovery is additive: a temporary allow-all CCNP for the affected namespace; Cilium allow rules are a union, valid while the model stays allow-only (no ingressDeny/egressDeny).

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
3. Revert the change in git, push, let Flux reconcile.
4. Delete break-glass-allow-all the same day and verify again - Flux does not own it, prune never removes it, and HubblePolicyDeny is silent for that namespace while it exists.

## Acceptance criteria

- [criterion] AC1 (R1) No CNP/CCNP comment claims baseline world egress or names a non-existent label; no 192.168.1.x literal in a policy; one namespace key form; policy comments within the 1-3 line policy.
- [criterion] AC2 (R2) met by the existing just k8s show-cnp-matrix; no new recipe.
- [criterion] AC3 (R3) From a downloads pod, prometheus :9090 and hubble-relay :4245 are DROPPED; qbittorrent in-cluster egress is DROPPED; Flux reconciles, Grafana and prometheus-adapter work. (source-controller dropped from R3 on 2026-12-27.)
- [criterion] AC4 Every in-cluster consumer edge is a to-<app> service label with from-consumers on the callee, or a listed exception with a one-line reason; the extended netpol-guard passes.
- [criterion] AC5 No pod reaches in-cluster peers without to-cluster, a service label, to-apiserver for the apiserver, or a listed namespace-clause entry (probe from a label-free test pod in an app namespace is DROPPED).
- [criterion] AC6 The matrix shows ingress enforced on every non-hostNetwork endpoint in ai, security, selfhosted, media, downloads.
- [criterion] AC7 A day-long post-flip window has no HubblePolicyDeny for legitimate traffic; VolSync nightly backups and Kopia maintenance succeed.
- [criterion] AC8 grep under kubernetes/ finds none of custom-egress, allow-world, allow-gateways, allow-gateway-, allow-prometheus, ingress.home.arpa/none, ingress.home.arpa/prometheus; no app CNP carries toEntities kube-apiserver.
- [criterion] AC9 netpol-guard passes the listed check: every pod with an own FQDN/CIDR internet list carries to-internet: listed, every own LAN egress list to-lan: listed, every own LAN source list from-lan: listed, and the reverse.
- [criterion] AC10 No custom-egress pod of today gains in-cluster reach through the egress flip (matrix before/after diff).
- [criterion] AC11 AD-029 recorded and active; the docs in Phase 7 updated, including the label legend and the global facts.

## Risks and rollback

- [risk] Incomplete evidence drops legitimate traffic at a flip; mitigation: evidence first, one wave at a time, a capture running, HubblePolicyDeny as detector.
- [risk] A mistyped service label, or a callee without from-consumers, grants nothing - fail-closed, a broken edge; the netpol-guard extension catches it statically.
- [risk] A service label is a capability: anyone who can create a pod in any namespace with that label gets the edge. Same trust as writing a CNP in a single-admin GitOps repo; a running pod cannot relabel itself.
- [risk] Single node: a wrong flux-system, kube-system or coredns change stops the cluster; R3 on source-controller and the egress flip use break-glass and an attended window.
- [risk] Half-migrated state: between Phase 3 and Phase 7 two vocabularies coexist, which reads worse than either end state. Mitigation: once Phase 3 starts, keep Phases 4-7 within a bounded window (target: weeks, not months), and record the current phase in docs/areas/networking.
- [risk] Charts without pod-label support (crowdsec-bouncer and others) cannot carry the new labels; each becomes a named exception, which Phase 2 inventories before Phase 4.
- [risk] The socketLB startup transient (~25 s no route to host to a ClusterIP after a strict-egress pod restart) is benign, not a policy error.
- [rollback] Every additive step needs none; every flip is one selector or one namespace-list change, reverted and reconciled, with break-glass first if the flip broke reconciliation.

## Proportionality and stop points

- [assessment] 2026-12-27 Security value is front-loaded: Phase 1 (R3) closes the main residual risk, the lateral reach from hostile-input apps to recon targets, for about one session. Phases 3-7 are an investment in readability and maintainability with a modest further security gain (contained in-cluster egress, closed app namespaces); they are justified by the owner's stated goal, not by risk alone.
- [stop-point] After Phase 1: the security residual is closed; the model stays AD-023 as is. A valid end state.
- [stop-point] After Phase 3 + Phase 7 limited to the service labels: every in-cluster edge is declared once and visible on both sides; the generic allow-* vocabulary stays. A valid end state if the rename is not worth it.
- [stop-point] After Phase 7: the full target model. Phase 8 is independent and optional.
- [not-a-stop-point] Between Phase 4 and Phase 7 (two vocabularies, partial flips).

## Relations

- supersedes [[egress-fqdn-allowlisting]]
- refines [[AD-023-cnp-threat-model-audit]]
- implements [[AD-029-network-policy-label-model]]
- relates_to [[AD-025-app-template-chart-generated-cnps]]
- relates_to [[exposed-app-egress-containment]]
- relates_to [[jellyfin-family-access]]
- relates_to [[networking]]
- relates_to [[k8s-workloads]]
