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
| victoria-logs | grafana, vmalert-logs, victoria-logs-collector (crowdsec dropped 2026-12-28: file acquisition since 64f3881aa) |
| prometheus | grafana, prometheus-adapter, crowdsec-web-ui |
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

## Checkpoint

- **Phase**: 7 (of Phases 0-8) - done, live 2026-12-29 18:26; AD-029 active. Phase 8 is independent and optional.
- **State**: repo and cluster on the AD-029 model end to end: grant-only labels, ingress default-deny in 12 namespaces, port-pinned node labels (to-apiserver 6443, to-kubelet, to-talos-api, to-node-dns, to-hubble), netpol-guard I1/I2/S1-S5/G0-G3/N1.
- **Commits**: 4a 7df494b09; 4b 98e502dd9, f5ccb6548, 037af5f22, a13d9899d; 4d 2c894e887; 4c 70dea0354; 4e 0067197e8, 8ed1c7b06, bfe8ad073, ab6517e2b, c8fb9f7a4; alert fixes 6eaff0cd3, 99e1a1be3; Phase 5 prep 5f06cbb72; flip a736f5430; Phase 6 c5ba6cbda, 075233614, df4e1ab03, 1ec80d3a3, 26e14d8a2, 247fb191e, 5def36f59; Phase 7 dd751de80, b933f3a68, 1a1bb2630, 755e57135, 13f7c5d47, 4033e1a25, 65c437a6f, 85f041730 - all pushed to main; docs: 3f60870a4, c663c1a4a, 6f339cefd, ff7f1d2fd, d63bb25d4, b59e089dd, d3484a3fc, cf93bfc74, fd21f8dc2, ac9264ff4, 3de6f59bf, 3e7c90199, 763cba988, 47b8300ba, 6844018f5 + the Phase 7e live docs commit
- **Tests**: green - netpol-guard tests 72/72, L1 + L2 + N1 on the full render, promtool suite; captures p7a, p7c, p7d, p7e clean beyond the known classes; matrix 66/66 default-deny; Alertmanager: only Watchdog
- **Next-Claude**: on the owner's go: move this note to docs/progress/network-policy-label-model (project convention for finished roadmap items; a rename, so ask), delete tmp/netpol-phase4 and tmp/netpol-phase5 (ask). The tuppr upgrade Jobs' to-talos-api path is first exercised by the next TalosUpgrade - watch it.
- **Next-Human**: go for moving the roadmap note to docs/progress and the tmp cleanup
- **Open questions**: subsyncarr arr calls stay denied; calibre-web-automated GitHub version check stays denied; hubble-live-capture stream drop and truncated JSON lines; Renovate PRs failed on the codeberg.org outage not re-run; stale crowdsec machine entries
- **Maestro**: n/a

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

### Session 2026-12-27 - Phase 2 (in progress)

- [verified] 2026-12-27 (owner) Hubble UI works end to end, so the hubble-ui -> relay :4245 rule holds; the R3 note is closed.
- [verified] Break-glass prerequisite 1: no validating or mutating webhook matches cilium.io resources (webhooks cover cert-manager, cnpg, external-secrets, monitoring.coreos.com, tuppr, pods/binding, pods+cronjobs via k8tz).
- [verified] Break-glass prerequisite 2: enable-host-firewall false, so workstation kubectl -> apiserver (hostNetwork static pod) is outside every CNP/CCNP.
- [finding] k8tz mutates every pod and cronjob with failurePolicy Fail; it runs in kube-system (D2, never under default-deny), so the D1 wave cannot block pod admission through it.
- [evidence] FQDN snapshot 1 (2026-12-27 22:59, cilium-dbg fqdn cache list joined with endpoint list, cluster.local excluded): crowdsec api.crowdsec.net; bazarr api.opensubtitles.com, feliratok.eu; prowlarr and qbittorrent the tracker hosts; seerr api.themoviedb.org; onepassword-connect *.1password.com; flux-operator ghcr.io; notification-controller api.github.com; source-controller github.com, codeberg.org, ghcr.io, quay.io, mirror.gcr.io, gsoci.azurecr.io; isponsorblocktv www.youtube.com; envoy the IdP host; external-dns api.cloudflare.com; towonel-agent *.towonel.dev; alertmanager hc-ping.com; blackbox the edge, IdP and nas.lan; speedtest-exporter Ookla servers; homepage api.openweathermap.org. One snapshot shows the idle path only; repeat over several days.
- [method] Capture rate is about 42 MB/min cluster-wide; the nightly windows are 23:55-01:15 (recyclarr 00:00, postgres-backup 00:17, paperless export and Kopia maintenance 00:30, VolSync hourly, resticprofile 01:00) and 03:55-04:15 (crowdsec-blocklist-import 04:00). Raw files go to the gitignored repo tmp/netpol-phase2/.
- [evidence] Nightly capture 2026-12-27 23:55-00:45 (the stream ended with a port-forward EOF at 00:45, relay not restarted) and 2026-12-28 03:55-04:15 (complete), 1.17 M flows. DROPPED: only the known classes (towonel-agent iroh UDP 51822 to pod/CGNAT IPs, IPv6 RS/MLD multicast, world ICMP errors into qbittorrent); no nightly job hit a deny.
- [evidence] In-cluster edges seen at night match the service-label inventory: bazarr, prowlarr, recyclarr, seerr -> radarr/sonarr; radarr, sonarr -> prowlarr, qbittorrent; seerr, maintainerr -> jellyfin; paperless-gpt -> paperless; paperless, sure -> dragonfly; sure, postgres-backup -> postgresql; external-secrets -> onepassword-connect; grafana-operator -> grafana; prometheus-adapter -> prometheus; victoria-logs-collector, vmalert-logs -> victoria-logs; crowdsec-bouncer -> lapi :8080 + appsec :7422; crowdsec-blocklist-import -> lapi, pushgateway; crowdsec-web-ui -> lapi; hubble-ui -> hubble-relay.
- [finding] Beyond the inventory: crosswatch and blackbox -> envoy :10443 (to-gateways hairpin, generic label); every other in-cluster edge is platform plumbing (flux controllers -> source-/notification-controller, envoy -> gateway-helm xDS / route backends / crowdsec-bouncer, towonel-agent -> envoy) or prometheus scrapes. No app-namespace pod called the kube-apiserver at night.
- [evidence] Nightly external DNS adds to snapshot 1: VolSync movers s3.de.io.cloud.ovh.net; blocklist-import the feed hosts (spamhaus, dshield, binarydefense, emergingthreats, raw.githubusercontent.com, danger.rulez.sk); radarr/sonarr/prowlarr *.servarr.com, services.sonarr.tv, thexem.info; recyclarr github.com; wallos api.github.com; flux-operator pkg-containers.githubusercontent.com.
- [finding] VolSync movers and Kopia maintenance take moverPodLabels (components/volsync, kopiamaintenance.yaml), so they are labelable - no D3 namespace clause needed for them.
- [gap] Not yet observed: resticprofile 01:00 (lost to the EOF), Kopia maintenance, arr-search (Saturday 01:03), and daytime interactive edges (grafana -> prometheus/alertmanager/victoria-logs, open-webui/paperless-gpt/sure -> llama-cpp, homepage -> kube-apiserver, crowdsec-web-ui :6060, silence-operator -> alertmanager).
- [method] The hubble -P port-forward drops at random (00:45 after 50 min, 07:15 after 2 min; relay logs clean, no restart) and the recipe then sleeps out the window with no data. Evidence runs use tmp/netpol-phase2/capture.sh: the same recipe in 120 s segments, drops logged. Follow-up: teach hubble-live-capture to reconnect or exit early on a dropped stream.
- [evidence] Daytime capture 2026-12-28 07:18-07:43 (13 segments, no drop) while the owner exercised grafana (incl. logs), open-webui, paperless upload, sure, homepage, seerr, bazarr, prowlarr, crowdsec-web-ui, jellyfin; Kopia maintenance ran at 07:30 (its CronJob has no timeZone, so 00:30/06:30/12:30/18:30 UTC). DROPPED: only the known classes.
- [evidence] Daytime-only in-cluster edges: open-webui -> llama-cpp :8080; grafana -> prometheus :9090 and victoria-logs :9428; homepage -> kube-apiserver :6443 (to-apiserver); to-gateways hairpin (envoy :10443, OIDC) from open-webui, crowdsec-web-ui, grafana, paperless, sure (plus crosswatch, blackbox at night); envoy -> the route backends.
- [evidence] Event-driven edges not caught in any window, confirmed from config instead: paperless-gpt and sure -> llama-cpp :8080 (OPENAI base URL); grafana, silence-operator, vmalert-logs -> alertmanager :9093 (datasource, alertmanagerAddress, notifier url; the alertmanager CNP already lists them plus flux-system); crowdsec-web-ui -> lapi/agent/appsec :6060 (crowdsec CNPs).
- [evidence] Daytime external DNS adds: seerr gravatar.com, api.radarr.video, *.algolia.net; grafana secure.gravatar.com; sure api.github.com; the OIDC apps resolve the IdP host (hairpin); Kopia maintenance s3.de.io.cloud.ovh.net.
- [finding] The service-label inventory holds as estimated: no edge outside it except to-gateways hairpins, to-apiserver (homepage) and platform plumbing. Pods needing to-cluster beyond service labels + to-apiserver + to-gateways: none seen in an app namespace.
- [decision] 2026-12-28 (owner) Any non-destructive action may be run for the evidence; the nightly jobs were triggered by hand instead of waiting for their schedule.
- [evidence] arr-search triggered by hand (job from the CronJob, 4 search commands queued) under a 10 min capture: arr-search -> radarr :7878 and sonarr :8989 only; the searches fanned out radarr/sonarr -> prowlarr, qbittorrent; no new drop.
- [evidence] postgres-backup, paperless-backup, recyclarr, crowdsec-blocklist-import triggered by hand plus one resticprofile backups.backup (no forget/prune) under a 20 min capture (one segment dropped at 08:10, after the jobs had finished): postgres-backup -> postgresql :5432; recyclarr -> radarr, sonarr, github.com; blocklist-import -> lapi :8080, pushgateway :9091 and the feed hosts; resticprofile -> s3.de.io.cloud.ovh.net, hc-ping.com; paperless-backup made no network call (export to the NAS mount). No drop. The manual jobs were deleted afterwards.
- [status] Phase 2 evidence complete for capture: nightly, daytime, every scheduled job and the interactive features. Still running: FQDN snapshots 12:00 and 23:30 daily to 2027-01-01 (background, session-bound), for the listed-value classification in Phase 4.

### Session 2026-12-28 - Phase 3

- [done] postgres service label, commit 3280ec9dd (pushed): to-postgres CCNP in database/postgres/app (first CCNP in an app directory; specs is a top-level field, not under spec), to-postgres on sure server+worker and postgres-backup (defaultPodOptions.labels), from-consumers via Cluster inheritedMetadata - CNPG relabels the running pod in place, no restart.
- [refinement] <app> in to-<app> is the app's directory and Flux Kustomization name; the callee spec selects by app.kubernetes.io/name where it equals <app>, otherwise by the operator's stable label (cnpg.io/cluster: postgres, as CNPG sets app.kubernetes.io/name=postgresql). The CCNP header names the reason.
- [method] flate-test and netpol-guard do not validate CRD schemas; kubectl apply --dry-run=server on each new or edited CNP/CCNP caught the misplaced specs field. Part of the per-service validation from now on.
- [evidence] show-cnp-matrix: e:to-postgres on sure/server and sure/worker, i:to-postgres on postgresql. cilium-dbg policy selectors: the to-postgres fromEndpoints selector matches the sure-server, sure-worker and postgres-backup identities. Capture during a manual postgres-backup run: egress allowed by to-postgres, ingress allowed by to-postgres and postgres; drops only the known noise (towonel UDP 51822, IPv6 RS/MLD). Manual job deleted.
- [done] Explicit rules removed, commit 98d67a097 (pushed): the postgres CNP keeps only the CNPG operator rule (exception a), the sure networkpolicies block keeps dragonfly and llama-cpp.
- [evidence] sure restarted (rollout restart) under a capture: fresh sure-server and sure-worker connections to 5432 FORWARDED, egress allowed by to-postgres only, ingress allowed by to-postgres only; no DB errors in either log; drops only the known noise. The to-postgres label path alone carries every postgres consumer edge.
- [done] netpol-guard service-label checks, commit 006506748 (pushed, CI Netpol Guard green on both jobs): lint-rendered.sh, rendered layer. S1 error - a pod label egress.home.arpa/to-<x> without a CCNP named to-<x>; S2 error - a service CCNP (a spec whose endpointSelector requires from-consumers) whose callee selector matches no rendered pod, matches a pod without from-consumers, or uses matchExpressions; S5 error - the CCNP is not named to-<callee>, the callee name taken from cnpg.io/cluster or app.kubernetes.io/name in the callee selector (owner request 2026-12-28: name the thing, never a role like to-db); S3 warning - a service CCNP no pod uses; S4 warning - from-consumers on a pod no service CCNP selects. CNPG instance pods are modelled from the Cluster (cnpg.io/cluster + inheritedMetadata.labels); L2.1 sanity fails a render with no CCNP. The CI render adds CiliumClusterwideNetworkPolicy and Cluster to --only-kinds. Fixtures use real names (to-postgres with a CNPG Cluster, to-llama-cpp with a Deployment); 13 new cases, 42/42 pass, each seen failing first; negative check on the live render (from-consumers removed from the postgres Cluster) fails S2.
- [done] Guard models Dragonfly pods, commit df3777029: from the Dragonfly CR with the operator's labels (app=<CR name>, app.kubernetes.io/name=dragonfly, app.kubernetes.io/part-of=dragonfly) plus spec.podMetadata.labels and the deprecated spec.labels; CI render adds the Dragonfly kind; 44/44 tests.
- [done] dragonfly service label, commit 0b792e2f6 (pushed, CI green: Netpol Guard both jobs, Flate, Workflow Lint, Route Auth Guard): to-dragonfly CCNP on 6379 in database/dragonfly/app, from-consumers via the CR's spec.podMetadata.labels (the operator recreates dragonfly-0, OnDelete, cache dropped), to-dragonfly on the paperless main pod and sure server+worker (the paperless backup CronJob makes no network calls).
- [evidence] show-cnp-matrix: e:to-dragonfly on paperless, sure/server, sure/worker; i:to-dragonfly on dragonfly. cilium-dbg policy selectors: the to-dragonfly fromEndpoints selector matches exactly the paperless, sure-server and sure-worker identities.
- [done] Explicit dragonfly rules removed, commit 1f7991db8 (pushed): dragonfly CNP keeps only the operator 9999 rule, paperless networkpolicies keep only the paperless-gpt ingress, sure keeps only llama-cpp.
- [method] The app CNP generated by an app-template HelmRelease changes only after the owning Flux Kustomization reconciles (it applies the HelmRelease object); flux reconcile hr alone re-runs the old values.
- [evidence] dragonfly-0 deleted under a capture (the operator recreated it as master in ~17 s): fresh paperless and sure-worker connections to 6379 FORWARDED with egress and ingress allowed by to-dragonfly only; sure-server reconnects on demand only, so a TCP PING from its pod (ruby TCPSocket) reached dragonfly (-NOAUTH reply) on the label path alone; drops only the known noise. Consumer logs: No route to host during the ~17 s with no Service endpoint, then celery and sidekiq reconnected by themselves.
- [done] llama-cpp service label, commit 41e4ee6f8 (pushed): to-llama-cpp CCNP on 8080 in ai/llama-cpp/app, from-consumers in llama-cpp defaultPodOptions.labels, to-llama-cpp on open-webui (chart podLabels), paperless-gpt and sure server+worker. Guard on the render: 3 service CCNPs clean.
- [evidence] show-cnp-matrix: e:to-llama-cpp on open-webui, paperless-gpt, sure/server, sure/worker; i:to-llama-cpp on llama-cpp. cilium-dbg policy selectors: the to-llama-cpp fromEndpoints selector matches exactly those four identities.
- [done] Explicit llama-cpp rules removed, commit f69ee97fa (pushed, CI green): llama-cpp networkpolicies keep only the HuggingFace egress, paperless-gpt drops the llama-cpp egress, sure's networkpolicies block is gone (the generated sure CNP no longer exists; every sure in-cluster edge is a service label).
- [evidence] GET /health on llama-cpp:8080 from open-webui, paperless-gpt, sure-server and sure-worker under a capture: all {"status":"ok"}, each new connection allowed by to-llama-cpp only on both egress and ingress; Prometheus scrape still via ingress-from-prometheus; drops only the known noise. No llama-cpp restart needed - every HTTP request is a new connection.
- [incident] 2026-12-28 ~10:30 codeberg.org (towonel-agent chart OCI registry) returned 502/503 and timeouts: Flate on 41e4ee6f8 and several Renovate PR runs (Flate, Netpol Guard, Route Auth Guard) failed resolving networking/towonel-agent. External outage, unrelated to the change; f69ee97fa passed once the registry answered. Every full-render CI job depends on codeberg.org availability.
- [done] paperless service label, commit f3bd6b025 (pushed): to-paperless CCNP on 8000 in selfhosted/paperless/app; both specs require app.kubernetes.io/controller: paperless because the paperless-backup CronJob pod shares app.kubernetes.io/name=paperless (negative check on the live render: without the controller label the guard fails S2 on the backup CronJob). from-consumers on the main paperless pod, to-paperless on paperless-gpt.
- [evidence] show-cnp-matrix: e:to-paperless on paperless-gpt, i:to-paperless on paperless; the to-paperless fromEndpoints selector matches exactly the paperless-gpt identity.
- [done] Explicit paperless rules removed, commit 83e34a3b2 (pushed): paperless's networkpolicies block is gone (the generated paperless CNP no longer exists), paperless-gpt keeps only the Mistral and tiktoken FQDNs. Probe under a capture: the paperless-gpt connection to paperless:8000 allowed by to-paperless only on both sides; drops only the known noise.
- [finding] Pre-existing, unrelated to the label work: paperless answers every paperless-gpt API call with HTTP 400 (DisallowedHost 'paperless.selfhosted.svc.cluster.local:8000'), so paperless-gpt auto-tagging and auto-OCR have been failing every 15 min. Root cause: paperless-ngx 3.5.0 changed _get_allowed_hosts() - with PAPERLESS_URL set and no PAPERLESS_ALLOWED_HOSTS, ALLOWED_HOSTS is only the PAPERLESS_URL host + localhost (3.4.2 defaulted to "*" and appended the URL host). Broken since the Renovate bump c7db2efcd (3.4.2 -> 3.5.1, 2026-11-19); VictoriaLogs (14d retention) shows 1350 hits since its retention edge, and that Service name is the only rejected host.
- [finding] Pre-existing: paperless-gpt PAPERLESS_PUBLIC_URL pointed at documents.<domain>, a host with no route or Pocket ID client (paperless is docs.<domain>). paperless-gpt v0.31.0 uses it only for /api/paperless-url, from which its web UI builds links to paperless documents - those links were dead.
- [done] Both fixes pushed: 7c01ed84e (paperless PAPERLESS_ALLOWED_HOSTS = the in-cluster Service name; the PAPERLESS_URL host is still appended by paperless itself) and b87daef81 (paperless-gpt PAPERLESS_PUBLIC_URL = https://docs.<domain>); no ExternalSecret key overrides either. Live after rollout: wget from paperless-gpt to the paperless API answers 302 (login redirect) instead of 400, /api/paperless-url returns the docs host, no DisallowedHost in the paperless log, paperless-gpt log clean since paperless became Ready (the only errors were "no route to host" during the paperless restart). CI green on b87daef81 (Flate, Netpol Guard, Route Auth Guard).
- [constraint] S1 covers every egress.home.arpa/to-* key, so the Phase 4 generic CCNPs must be named exactly after their label (to-internet, to-lan, to-gateways, to-apiserver, to-cluster).
- [note] The rendered guard runs in CI only (a full flate render takes ~40 s, too slow for pre-commit); pre-commit runs its fixture tests.
- [finding] silence-operator chart 0.22.0 has no podLabels value, and its pod has never carried custom-egress (git history), so it rides allow-cluster-egress; its CNP header claimed the opposite. Owner decision 2026-12-28: a HelmRelease postRenderer sets its pod labels (precedent crowdsec-bouncer, smartctl-exporter), so it stays labelable and Phase 4 can contain it (custom-egress + to-apiserver) instead of a D3 namespace clause. flate applies postRenderers, so the guard sees the label.
- [done] Guard models Alertmanager pods, commit 56a189113 (pushed): from the prometheus-operator Alertmanager CR with the operator's labels (alertmanager, app.kubernetes.io/name=alertmanager, app.kubernetes.io/instance, managed-by) plus spec.podMetadata.labels; CI render adds the Alertmanager kind; 2 new cases, seen failing first, 46/46.
- [done] alertmanager service label, commit 2a793f575 (pushed, CI green: Flate, Netpol Guard, Route Auth Guard, Workflow Lint): to-alertmanager CCNP on 9093 in observability/kube-prometheus-stack/app (callee selector app.kubernetes.io/name=alertmanager + instance=kube-prometheus-stack), from-consumers via alertmanagerSpec.podMetadata.labels, to-alertmanager on grafana (Grafana CR pod template), vmalert-logs (server.podLabels) and silence-operator (postRenderer).
- [evidence] show-cnp-matrix: e:to-alertmanager on grafana, silence-operator, victoria-metrics-alert; i:to-alertmanager on alertmanager. cilium-dbg policy selectors: the to-alertmanager fromEndpoints selector matches exactly the silence-operator (8753), vmalert-logs (60675) and grafana (61210) identities. Capture: /-/healthy from grafana and vmalert-logs and a silence-operator restart (Silence sync) allowed by to-alertmanager plus the old explicit rules on both sides; drops only the known noise.
- [method] Hubble names the allowing policy only on the SYN; a capture segment that loses the SYN (lost events) shows only ACKs with no allowed_by. Repeat the probe rather than accept it.
- [done] Explicit alertmanager rules removed, commit ddd1aa20e (pushed, CI green): the alertmanager CNP keeps only flux notification-controller (exception b); grafana, vmalert-logs and silence-operator drop their 9093 egress; the silence-operator header now states the baseline truthfully. Probe under a capture: each consumer's new 9093 connection allowed by to-alertmanager only on both egress and ingress; the remaining 9093 SYNs are kubelet probes from the host (allow-localhost-ingress); drops only the known noise; no alertmanager errors in the grafana or vmalert-logs logs. notification-controller sends only error events and was not triggered; its rule is unchanged.
- [finding] crowdsec is no longer a victoria-logs consumer: the official chart migration (64f3881aa, 2026-07-30) replaced the LogsQL tail (source: victorialogs) with file acquisition, and the new chart's pods carry k8s-app=crowdsec, not app.kubernetes.io/name=crowdsec, so the crowdsec rule in the victoria-logs CNP had matched no pod since then. The inventory row is corrected.
- [decision] 2026-12-28 (owner) S5 accepts app.kubernetes.io/instance as the callee name too, so the policy is to-victoria-logs (the chart's app.kubernetes.io/name is victoria-logs-single; nameOverride would change the immutable StatefulSet selector). A role name matching none of cnpg.io/cluster, app.kubernetes.io/name, app.kubernetes.io/instance still fails.
- [done] S5 instance name, commit 66a0c4bba (pushed): 1 new case seen failing first, 47/47.
- [done] victoria-logs service label, commit 2da67cca7 (pushed, CI green): to-victoria-logs CCNP on 9428 in observability/victoria-logs/app (callee selector name=victoria-logs-single + instance=victoria-logs), from-consumers via server.podLabels, to-victoria-logs on grafana, vmalert-logs (server.podLabels) and victoria-logs-collector (podLabels). The router syslog (5140/UDP, LAN source) is not part of the service label.
- [evidence] cilium-dbg policy selectors (JSON output): the to-victoria-logs fromEndpoints selector matches exactly the collector (1033), grafana (4153) and vmalert-logs (48915) identities. Capture: /health from grafana and vmalert-logs and a collector restart (fresh remoteWrite connections) allowed by to-victoria-logs plus the old explicit rules on both sides; drops only the known noise; ingestion continued (3948 records in 2 min).
- [method] Read cilium-dbg policy selectors with -o json; grep -A on the table output bleeds into the next selector's identities.
- [done] Explicit victoria-logs rules removed, commit e559615cc (pushed, CI green): the victoria-logs CNP keeps only kubelet probes and the router syslog, grafana and vmalert-logs drop their 9428 egress (vmalert-logs now has no own egress rule; enforcement stays through custom-egress and the to-* consumer specs), the dead crowdsec rule is gone. Probe under a capture: every consumer's new 9428 connection allowed by to-victoria-logs only on both sides; Prometheus scrape via ingress-from-prometheus; drops only the known noise; ingestion continued after a collector restart (1839 records in 1 min).
- [decision] 2026-12-28 (owner) app.kubernetes.io/name is mandatory on every workload pod: it is the identity Cilium policies select on, the to-<app> CCNP is named after it and S5 enforces the name. Where a chart omits it, add it via the chart's pod-labels value or a postRenderers patch; never override a value the chart already sets (immutable selector). Recorded in kubernetes/CLAUDE.md, commit 9faf91f62 (pushed). Preferred over widening S5 to the plain app label, which would not cover crowdsec (k8s-app + type).
- [finding] Live pods without app.kubernetes.io/name on 2026-12-28: crowdsec agent/appsec/lapi (k8s-app=crowdsec + type), flux helm-/kustomize-/notification-/source-controller (app only; FluxInstance kustomize patches may add it, which could also turn the notification-controller -> alertmanager exception b into a service label), intel-gpu-resource-driver kubelet plugin (app only), Kopia maintenance Jobs (job-name only). onepassword-connect is fixed in b3d2cf8e6.
- [done] onepassword-connect service label, commit b3d2cf8e6 (pushed, CI green on 9faf91f62): to-onepassword-connect CCNP on 8080 in external-secrets/onepassword-connect/app, connect.podLabels adds app.kubernetes.io/name: onepassword-connect and from-consumers (the Deployment selector stays app=onepassword-connect), to-onepassword-connect on the ESO controller only (top-level podLabels; the webhook and cert-controller do not call Connect).
- [evidence] cilium-dbg policy selectors: the to-onepassword-connect fromEndpoints selector matches exactly the ESO controller identity (5570). Capture: a forced ExternalSecret sync (observability/alertmanager, SecretSynced) opened 8080 allowed by to-onepassword-connect plus the old explicit rules on both sides; ClusterSecretStore Ready; drops only the known noise.
- [done] Explicit onepassword-connect rules removed, commit 66387c2d5 (pushed): the Connect CNP keeps only the 1Password cloud egress, the ESO CNP keeps only kube-apiserver egress. Capture: a forced sync allowed by to-onepassword-connect only on both sides (SecretSynced, store Ready); negative probe from alertmanager (baseline egress, allowed by allow-cluster-egress) to Connect 8080 DROPPED at Connect ingress (POLICY_DENIED) - ingress stays enforced through the callee spec and ingress-from-prometheus without an own ingress rule. The 18 intentional drops may raise one HubblePolicyDeny alert.
- [finding] 2026-12-28 HubblePolicyDeny fired 11:59 UTC on the 18 drops alertmanager -> onepassword-connect :8080 at 11:57 (the intentional negative probe) and resolved by itself by 12:05 (5 min increase window). The same day Prometheus logged two ~6 s egress drop bursts at rollouts (11:29 to the old grafana pod IP :3000, 11:50 to 10.244.0.6 :8080 around the onepassword-connect/ESO rollout): scrapes of a just-deleted pod IP before target discovery refreshed; benign rollout noise, no alert.
- [done] Guard models Grafana pods, commit 151228a35 (pushed): from the grafana.integreatly.org Grafana CR - spec.deployment.spec.template.metadata.labels plus the operator's app=<CR name> (live pod check: the operator adds only that label); CI render adds the Grafana kind; 2 new cases seen failing first, 49/49. Modelled pods join S1-S5 only; I1/I2 still read rendered workloads.
- [done] grafana service label, commit 43a8845dd (pushed, CI green): to-grafana CCNP on 3000 in observability/grafana/instance (callee selector app.kubernetes.io/name=grafana), from-consumers in the Grafana CR pod template, to-grafana on grafana-operator (podLabels). Live render guard clean (8 service CCNPs); negative check (from-consumers removed) fails S2 on Grafana observability/grafana.
- [method] The sandboxed and unsandboxed Bash calls have different TMPDIRs, so a render written outside the sandbox must be read outside it too (a sandboxed read picked up an old partial render).
- [evidence] show-cnp-matrix: e:to-grafana on grafana-operator, i:to-grafana on grafana. cilium-dbg policy selectors: the to-grafana fromEndpoints selector matches exactly the grafana-operator identity (57309). Capture after the rollout: operator provisioning SYNs to 3000 allowed by to-grafana plus the old explicit rules on both sides; drops only the known noise.
- [done] Explicit grafana rules removed, commit 5a60a1c16 (pushed, CI green: Netpol Guard, Flate, Route Auth Guard): the grafana CNP has no ingress section left (ingress stays enforced through the gateway, prometheus and to-grafana CCNPs), the grafana-operator CNP keeps kube-apiserver and the dashboard download hosts; its header now names the to-grafana label. grafana-operator restarted under a capture: 145 new 3000 connections allowed by to-grafana only on both egress and ingress; host SYNs are kubelet probes; drops only the known noise; no operator log errors; every GrafanaDashboard DashboardSynchronized=True, folders consistent.
- [status] The custom-egress-consumer services are done (postgres, dragonfly, llama-cpp, paperless, alertmanager, victoria-logs, onepassword-connect, grafana).
- [done] Guard models Prometheus pods, commit afea22846 (pushed): from the monitoring.coreos.com Prometheus CR with the operator's labels (prometheus, app.kubernetes.io/name=prometheus, app.kubernetes.io/instance, managed-by, operator.prometheus.io/name - matched against the live pod) plus spec.podMetadata.labels; CI render adds the Prometheus kind; 2 new cases (the no-label case seen failing first), 51/51.
- [done] prometheus service label, commit c83d103fa (pushed, CI green): to-prometheus CCNP on 9090, a second document in observability/kube-prometheus-stack/app/ciliumclusterwidenetworkpolicy.yaml beside to-alertmanager (callee selector name=prometheus + instance=kube-prometheus-stack), from-consumers via prometheusSpec.podMetadata.labels, to-prometheus on grafana (Grafana CR pod template), prometheus-adapter (chart podLabels) and crowdsec-web-ui (defaultPodOptions.labels). Live render guard clean (9 service CCNPs); negative check (from-consumers removed) fails S2 on the Prometheus CR.
- [evidence] cilium-dbg policy selectors: the to-prometheus fromEndpoints selector matches exactly grafana (15025), crowdsec-web-ui (2218) and prometheus-adapter (9348). Capture: grafana /-/ready, a crowdsec-web-ui federate call (node fetch of its CONFIG_INSTANCES_0_METRICS_0_URL, 200, 750 lines; the image has no wget/curl) and the adapter's own queries allowed by to-prometheus plus the old explicit rules on both sides; drops only the known noise.
- [done] Explicit prometheus rules removed, commit 0de7ce6b4 (pushed, CI green): the prometheus CNP keeps only kubelet probes/apiserver proxy ingress and the LAN scrape egress, the grafana CNP keeps only its internet FQDNs; both headers now name where the grants come from. Probe under a capture: all three consumers' new 9090 connections allowed by to-prometheus only on both sides, no drop at prometheus. BPF policy map of the prometheus endpoint: ingress to 9090 admits only host, kube-apiserver and the three consumer identities, so the R3 closure holds without the explicit rule. external.metrics APIService Available, 11/11 HPA ValidMetricFound, adapter log clean.
- [done] prometheus-pushgateway service label, commit 6149843d8 (pushed, CI green): to-prometheus-pushgateway CCNP on 9091 in observability/prometheus-pushgateway/app (callee selector app.kubernetes.io/name=prometheus-pushgateway; no operator CR, so no guard change), from-consumers via the chart's podLabels, to-prometheus-pushgateway on crowdsec-blocklist-import via defaultPodOptions.labels. Live render guard clean (10 service CCNPs); negative check (from-consumers removed) fails S2 on Deployment observability/prometheus-pushgateway.
- [evidence] The pushgateway restart on the label change emptied its in-memory metrics. A manual blocklist job from the CronJob under a capture: the 9091 push allowed by to-prometheus-pushgateway plus the old explicit rules on both sides ("Metrics pushed to Pushgateway"); drops only the known noise.
- [done] Explicit pushgateway rules removed, commit 5baf2da81 (pushed): the pushgateway CNP held only the blocklist-import ingress, so the file and its kustomization entry are gone (Flux pruned it); blocklist-import drops its 9091 egress rule and keeps LAPI 8080 + the feed FQDNs. BPF policy map of the pushgateway endpoint: ingress admits only host, prometheus (any port, scrape) and blocklist-import on 9091. A second manual blocklist job: the push allowed by to-prometheus-pushgateway only on both sides, no drop involving either pod beyond IPv6 multicast; Prometheus sees the fresh push_time_seconds, pushgateway target up=1, no CrowdSec* alert. Both manual jobs deleted.
- [incident] Flate on 5baf2da81 failed once on a ghcr.io 429 (rate limit) fetching the cloudnative-pg chart, unrelated to the change; the rerun of the failed job passed.
- [done] crowdsec app.kubernetes.io/name backfill, commit f365de908 (pushed, CI green): crowdsec-lapi, crowdsec-agent, crowdsec-appsec through lapi/agent/appsec.podLabels. Chart 0.24.3 renders a component's podLabels only when the global podLabels is empty (if/else-if in every pod template), so allow-prometheus moved from the global key into each component. Workload selectors (k8s-app + type) unchanged; the register Jobs that also read the global key are not rendered here.
- [evidence] The relabel rolled lapi, appsec and the agent DaemonSet with no restarts; the new agent and appsec pods registered under their new pod names (chart behaviour) and heartbeat; the bouncer logged two "no route to host" errors during the ~seconds the LAPI Service had no endpoint, then pulled again. Stale machine entries of the old pods remain in cscli machines list (pre-existing pattern, an older one dates from 2026-11).
- [done] crowdsec service labels, commit c984ce3fa (pushed, CI green): to-crowdsec-lapi on 8080 and to-crowdsec-appsec on 7422, two documents in crowdsec/crowdsec/app/ciliumclusterwidenetworkpolicy.yaml (callee selectors app.kubernetes.io/name), from-consumers via lapi/appsec.podLabels; crowdsec-bouncer carries both labels through its existing Deployment postRenderer (the envoy-proxy-bouncer chart has no podLabels, but its pod is an ordinary Deployment in crowdsec, so exception b does not apply); crowdsec-web-ui and crowdsec-blocklist-import carry to-crowdsec-lapi. Live render guard clean (12 service CCNPs); negative checks fail S2 on each callee.
- [method] Check the flate exit code before trusting a clean guard run: one render failed on a transient blob timeout for the silence-operator chart and the guard still passed on the partial output (the missing pod only removed a consumer). Rerun until rc=0.
- [evidence] cilium-dbg policy selectors: to-crowdsec-lapi matches the bouncer (16315) and web-ui (29389) identities (blocklist-import only while a job pod exists), to-crowdsec-appsec only the bouncer. Capture: web-ui and a manual blocklist job allowed by to-crowdsec-lapi plus the old rules; the bouncer holds long-lived connections, so it was restarted (RollingUpdate with surge, no gap) under the capture with LAN gateway requests: its new 8080 and 7422 connections allowed by the labels plus the old rules.
- [done] Explicit crowdsec rules removed, commit 41b0c0702 (pushed, CI green): the lapi CNP keeps only the web-ui 6060 metrics page (exception c) and the k8s-app=crowdsec agent/appsec plumbing on 8080 (exception a), the appsec CNP keeps only the web-ui 6060 rule, both with a header saying so; blocklist-import drops its LAPI egress rule. Label-only check under a capture: bouncer restart + three LAN gateway requests (200), web-ui /health and 6060 fetches (200), a manual blocklist job (found existing decisions, pushed metrics): every 8080/7422 consumer connection allowed by its to-crowdsec-* label only, web-ui 6060 by the explicit rule; drops only IPv6 multicast. BPF ingress maps: lapi admits on 8080 only the bouncer, web-ui, blocklist-import and k8s-app=crowdsec identities (plus host and prometheus), appsec on 7422 only the bouncer. The maps also hold stale identities of the pre-relabel label sets with no live endpoint, each through an intended rule; Cilium identity GC drops them. Agent/appsec heartbeats and the envoy bouncer pull stayed current. All four manual blocklist jobs deleted.
- [status] Every non-mesh service in the inventory is done.
- [done] radarr service label, commit ac3001583 (pushed, CI green): to-radarr CCNP on 7878 in downloads/radarr/app, from-consumers in radarr defaultPodOptions.labels, to-radarr on arr-search (new defaultPodOptions.labels block), bazarr, prowlarr, seerr, recyclarr and maintainerr. Live render guard clean (13 service CCNPs).
- [evidence] cilium-dbg policy selectors: the to-radarr fromEndpoints selector matches exactly the four live consumer identities (prowlarr, seerr, bazarr, maintainerr; arr-search and recyclarr are CronJobs with no live pod). Capture: /ping from each live consumer allowed by to-radarr plus the old explicit rule on both sides; drops only the known noise.
- [done] Explicit radarr rules removed, commit 10d5e7edd (pushed, CI green): radarr's networkpolicies block is gone (the generated radarr CNP no longer exists). Label-only capture: every consumer /ping and a manual recyclarr job (Succeeded, changes: none) allowed by to-radarr only on both sides; a negative probe from subsyncarr (baseline egress, not a consumer) DROPPED at radarr ingress (POLICY_DENIED).
- [done] sonarr service label, commit f2bc79b3c, and removal, commit cefb92a5b (both pushed, CI green): to-sonarr CCNP on 8989, same consumer set as radarr; selector matches exactly the four live consumers; label-only capture with consumer probes, a manual recyclarr job and the subsyncarr negative probe (DROPPED at sonarr ingress) - same result as radarr.
- [done] prowlarr service label, commit 159e21c78, and removal, commit 283d4c600 (both pushed, CI green): to-prowlarr CCNP on 9696, to-prowlarr on radarr and sonarr; selector matches exactly those two identities; label-only capture: both consumers allowed by to-prowlarr only, subsyncarr negative probe DROPPED at prowlarr ingress.
- [done] qbittorrent service label, commit f3741f7a0, and removal, commit 1bdcc5c64 (both pushed, CI green): to-qbittorrent CCNP on 8080 (WebUI API), to-qbittorrent on radarr and sonarr; /api/v2/app/version from both answered v5.3.1, allowed by to-qbittorrent only after the removal. Negative check from the BPF policy map instead of a probe: qbittorrent ingress on 8080 admits only the radarr and sonarr identities (plus host and the gateway entry). qbittorrent keeps custom-egress, so it still has no in-cluster egress.
- [done] jellyfin service label, commit d320ec446, and removal, commit 7602f3043 (both pushed, CI green): to-jellyfin CCNP on 8096 in media/jellyfin/app, to-jellyfin on seerr, maintainerr (downloads) and crosswatch (media); selector matches exactly those three identities; /health from each answered Healthy, allowed by to-jellyfin only after the removal; BPF policy map: 8096 admits only the three consumers (plus host and the gateway entry). The label commit restarted jellyfin once.
- [finding] 2026-12-28 HubblePolicyDeny fired on the subsyncarr negative probes (critical, subsyncarr -> prowlarr ingress, 18 drops at 15:30) and resolved by itself within the 5 min window; owner asked about it. Later negative checks used the BPF policy map (cilium-dbg bpf policy get <endpoint>) instead of a live probe - same proof, no alert.
- [finding] After the mesh the downloads namespace has no own CNP left and media keeps only calibre-web-automated; every in-cluster consumer edge in the app namespaces is a service label.
- [method] The commit hook needs the unsandboxed shell: pre-commit stashes into ~/.cache/pre-commit (EPERM in the sandbox) and flate-test fails on the sandbox's Go TLS verifier (x509 OSStatus -26276).
- [status] Phase 3 complete: every service in the inventory carries a to-<app> label (17 CCNPs) and the explicit rules they covered are gone; the remaining explicit in-cluster rules are the listed exceptions (a)-(c).

### Session 2026-12-29 - Phase 3 docs, Phase 4a

- [decision] 2026-12-29 (owner) Short Phase 7 docs pass for the service-label pattern now, then Phase 4; full Phase 7 cleanup stays last.
- [decision] 2026-12-29 (owner) Generic CCNPs are named after the label that selects them (to-internet, to-gateways, to-apiserver, to-cluster, from-gateway-internal, from-gateway-external, from-prometheus), the same reading as the to-<app> service labels; netpol-guard S1 then holds unchanged for them, only the value listed needs an exemption (4c).
- [decision] 2026-12-29 (owner) 4a pushed on its own (zero effect); 4b-4d as one push so each pod rolls once in Phase 4.
- [done] Roadmap Phase 3 log committed (3f60870a4). Docs: service-label section in .claude/skills/networking-platform/references/topology.md and a consumer rule in k8s-workloads app-scaffolding.md (c663c1a4a); BM docs/areas/networking and k8s-workloads Update 2026-12-29 with the 17-CCNP legend (6f339cefd).
- [done] Phase 4a (7df494b09): seven generic CCNPs beside the AD-023 ones. to-internet also carries the flux-system/cert-manager namespace spec, so Phase 7 can simply delete allow-world-egress. to-cluster is label-selected only; Phase 5 adds the D3 namespace clause.
- [verified] Live 2026-12-29: cilium-netpols applied 7df494b0, all seven CCNPs VALID, zero pods carry any of the seven labels.
- [finding] Every pod is egress-enforced already (allow-dns-egress selects all), so a new egress grant only widens. An ingress grant does not: a from-* label on a pod without an ingress policy today would switch ingress enforcement on - 4b adds from-* only beside an existing allow-* label.
- [method] Inside the Bash sandbox flate test fails on Go TLS (OSStatus -26276), pre-commit cannot rewrite .claude/skills files, and git commit signing cannot reach the 1Password agent socket; these three ran with the sandbox disabled.

### Session 2026-12-29 - Phase 4b-4d

- [decision] 2026-12-29 (owner) 4b-4d go, one push.
- [done] 4b (98e502dd9, f5ccb6548, 037af5f22, a13d9899d): the AD-029 twin beside every allow-world, allow-gateways, allow-gateway-internal/-external and allow-prometheus line (97 lines, 50 files, including the VolSync mover and KopiaMaintenance labels). from-* only beside an existing allow-*, so no pod gained ingress enforcement.
- [done] 4d (2c894e887): to-apiserver on homepage, external-dns, silence-operator (postRenderers patch), grafana-operator, tuppr, ESO controller and cert-controller. The ESO webhook and the probe-only kube-apiserver ingress rules (prometheus, vmalert-logs, victoria-logs, hubble-relay) need none.
- [done] 4c (70dea0354): listed labels from the rendered guard's own findings (24 errors before, 0 after). netpol-guard: G1 to-internet open|listed, G2 to-lan listed, G3 from-lan listed, each both ways (list without label = hidden grant; listed without list = lying label); G0 a list-holding CNP must select a rendered pod; RFC1918 and CGNAT count as LAN. Envoy proxy pods modelled from Gateway -> GatewayClass -> EnvoyProxy. CI render adds CiliumNetworkPolicy, Gateway, GatewayClass, EnvoyProxy.
- [finding] crowdsec lapi/agent/appsec run on the in-cluster baseline (no custom-egress) yet their shared CNP holds an FQDN list (api.crowdsec.net etc.), so all three carry to-internet: listed. Prometheus has no internet grant; only its LAN list (router, NAS).
- [finding] The guard caught a misplaced label before push: an anchor-based insert put to-lan on Alertmanager (first to-internet: open in the kube-prometheus-stack values) instead of Prometheus; G2 flagged both sides.
- [verified] Live 2026-12-29 07:05-07:15: all Kustomizations at 70dea035, all HelmReleases Ready, label parity as in the Checkpoint. The not-Running pods were hourly VolSync movers in their jitter init container. Remaining old-label-only pods are Succeeded Job pods from before the change.
- [evidence] Rollout capture 06:02-06:07Z (stream dropped after ~5 min): DROPPED only IPv6 RS/MLD, towonel-agent iroh UDP 51822, and 30 prometheus-adapter -> 10.244.0.14:9090 in one second - the old prometheus pod IP (identity world) right after the StatefulSet pod restarted at 06:05:18Z on 10.244.0.134; FORWARDED to the new IP from 06:06Z. Transient, not a policy gap.

### Session 2026-12-29 - Phase 4e

- [method] Edge inventory: FORWARDED in-cluster egress of every baseline pod across all Phase 2 captures and today's, minus DNS and world, compared with the post-change render (pod-template labels per workload, Prometheus/Alertmanager podMetadata, EnvoyProxy pod.labels, CNPG inheritedMetadata).
- [decision] Owner: platform plumbing gets precise rules - to-apiserver plus an explicit caller-side egress rule in the pod's own CNP (the egress half of the callee's existing ingress rule), not to-cluster.
- [decision] Owner: flux-system keeps a namespace grant (D3; a wrong per-controller grant would stop Flux reverting itself), in one CCNP named for its scope: flux-system-egress (internet + toEndpoints {} + cluster + kube-apiserver). Naming principle: a namespace grant is named after the namespace, never after a label it does not select.
- [decision] Owner: cert-manager needs no namespace grant - the chart takes podLabels and only the controller talks to the internet (ACME, DNS01), so the controller alone gets to-internet: open; webhook, cainjector, startupapicheck get to-apiserver only. The 4a to-internet namespace spec was dropped; to-internet is label-only now.
- [decision] Owner: subsyncarr -> radarr/sonarr/prowlarr stays denied (pre-existing, never allowed before Phase 3).
- [done] to-apiserver via chart values: cert-manager (podLabels, cainjector/webhook/startupapicheck.podLabels), k8tz (labels), reloader (reloader.deployment.labels), snapshot-controller (controller.podLabels), metrics-server, coredns, volsync, cloudnative-pg, dragonfly-operator, prometheus-adapter, victoria-logs collector (podLabels), cilium hubble.relay/ui.podLabels, envoy-gateway (deployment.pod.labels, certgen.job.pod.labels), k8s-gateway (customLabels), kps prometheusOperator/kube-state-metrics podLabels, pod-garbage-collector (defaultPodOptions.labels), postgres Cluster inheritedMetadata, intel-gpu driver via postRenderer (no chart value).
- [finding] The kps admission-create/-patch hook Jobs take pod labels only from commonLabels (would relabel the whole release), so they are a D3 entry: CCNP unlabelable-to-apiserver selects them by component/instance.
- [done] to-cluster on prometheus (prometheusSpec.podMetadata) and both EnvoyProxy pod.labels; to-gateways on open-webui, crosswatch, crowdsec-web-ui (+ app-template networkpolicies egress :6060 to k8s-app=crowdsec).
- [done] New egress-only CNPs: coredns -> k8s-gateway :1053 udp/tcp, cloudnative-pg -> postgres :8000/:5432, dragonfly-operator -> dragonfly :9999, hubble-ui -> hubble-relay :4245; crowdsec CNP gained agent/appsec -> lapi :8080. Egress-only CNPs do not switch ingress enforcement on.
- [verify] Live after c8fb9f7a4: all Kustomizations on the revision, HRs Ready, CCNP/CNP VALID, labels present on the running pods, 90 s capture with only known drop classes.

### Session 2026-12-29 - Alerts after the 4e rollout

- [incident] EnvoyExtAuthzErrors (critical, firing 06:42-06:43Z) on envoy-internal-5765ccf659-dxzgj: 15 requests to fin-mcp (sure-mcp route, client 192.168.1.1) got 503 UAEX ext_authz_error at 06:38. First ext_authz error in 7 days.
- [root-cause] The 4e to-apiserver label restarted coredns (1 replica, chart default maxUnavailable 1): the old pod was killed at 06:37:56 before the new one was ready (started 06:37:59, unhealthy at first). crowdsec-bouncer logged 15 "failed to evaluate request" at 06:38:00 - it could not reach crowdsec-appsec by name, and the chain is fail-closed. Not a policy drop: hubble_drop_total showed no POLICY_DENIED besides towonel in that window.
- [fix] 6eaff0cd3 - coredns rollingUpdate maxUnavailable 0, maxSurge 1 (no hostPort, no anti-affinity, so the surge pod fits the single node). Live: strategy applied without a pod restart.
- [incident] HubblePolicyDeny (critical) at 06:07 and 06:40: prometheus-adapter -> the old Prometheus pod IP (10.244.0.14, then 10.244.0.134) after the Prometheus StatefulSet pod restarted; the dead IP is world identity and the adapter has no world egress. Self-healing.
- [root-cause] The generic vacated-IP exclusion relies on kube_pod_info losing the old uid, but the outgoing kube-state-metrics pod kept exporting the old Prometheus uid until 06:42:15 (the new ksm exported the new uid from 06:39:30), so the old IP still looked live.
- [fix] 99e1a1be3 - exclusion: prometheus-adapter egress to a Prometheus pod IP of the last 15m that is not the IP of the newest uid (topk by pod of kube_pod_created). promtool cases 36 (muted while the old ksm still exports the old uid) and 37 (a deny to the current Prometheus IP still pages - the Phase 5 regression signal). Red then green; suite 20/20.
- [finding] calibre-web-automated -> 20.250.119.72 (06:06-06:10, part of the 06:07 page): its init fetches the latest version from GitHub; the FQDN allowlist holds only smtp2go, so every restart draws one denied burst. Owner: leave it.
- [finding] KubeHpaMaxedOut fires permanently on the max=1 HPAs and is silenced until 2126; the ksm pod change only re-pended it.
- [lesson] A label rollout on single-replica plumbing (coredns, ksm, Prometheus) is a service restart: check its rollout strategy and the alert rules that read its metrics before the push.

### Session 2026-12-29 - Phase 5 preparation

- [decision] 2026-12-29 (owner) Run the Phase 5 preparation today (capture + edge-vs-grant check); the flip itself is a separate go.
- [finding] tuppr upgrade Job pods (Talos and Kubernetes) carry no custom-egress and reach Talos apid :50000 and the kube-apiserver only through allow-cluster-egress; not hostNetwork, never in a capture (last upgrade 2026-12-10). After the flip the next upgrade - Renovate auto-merges Talos/K8s patch bumps unattended (AD-026) - would have stalled.
- [done] 5f06cbb72 (pushed): tuppr controller.jobPodLabels egress.home.arpa/to-apiserver (chart 0.5.16 renders --job-pod-labels; hook Job pods do not get it, none configured). Live: tuppr and tuppr-upgrades Kustomizations on 5f06cbb7, controller restarted clean with the flag, TalosUpgrade and KubernetesUpgrade Ready. The Job label itself shows only at the next upgrade.
- [evidence] Capture 2026-12-29 10:22-10:42 (tmp/netpol-phase5, 10 x 120 s segments, no stream drop, 992 MB). DROPPED: only towonel-agent iroh UDP 51822 and IPv6 RS/MLD multicast.
- [method] Policy attribution check (tmp/netpol-phase5/orphan.jq, edgecov.jq): Hubble lists every allowing policy on an attributed flow (sets like allow-cluster-egress+to-cluster, +to-apiserver, +flux-system-egress seen), so a flow allowed by allow-cluster-egress alone is an edge the flip breaks. Long-lived connections carry no attribution (SYN before the capture), so those edges are checked against the live pod labels instead.
- [verified] No baseline in-cluster egress flow was allowed by allow-cluster-egress alone. 104 in-cluster edges (DNS excluded): 32 attributed to an AD-029 grant, the other 72 covered by the source pod's live labels (to-apiserver, to-cluster, to-gateways, to-<app>, flux-system-egress, the crowdsec agent/appsec -> lapi rule). coredns -> Talos host DNS (169.254.116.108:53, host+kube-apiserver identity) is attributed to to-apiserver.
- [verified] Historic edge union (tmp/netpol-phase4/edges.tsv: Phase 2 nightly, daytime, every hand-triggered job, Phase 4) against the live labels and the rendered CronJob labels: every edge covered except pre-relabel crowdsec identities (now to-crowdsec-*), capture/label name mismatches (postgres-backup -> postgresql = to-postgres, collector -> victoria-logs-single = to-victoria-logs) and the intended denials (subsyncarr -> radarr/sonarr/prowlarr, the alertmanager -> onepassword-connect negative probe).
- [verified] Hook and operator-created pods: envoy-gateway certgen and cert-manager startupapicheck carry to-apiserver, kps admission Jobs are covered by unlabelable-to-apiserver, CNPG via inheritedMetadata, flux via flux-system-egress; VolSync movers and Kopia maintenance carry to-internet: open and need no in-cluster egress (Phase 2: S3 only).
- [finding] Grant-less baseline pods that lose in-cluster egress at the flip, by design: dragonfly, prometheus-pushgateway, smartctl-exporter, subsyncarr, isponsorblocktv, speedtest-exporter, kopia, alertmanager, paperless-backup, VolSync movers, Kopia maintenance.
- [finding] Removing allow-cluster-egress restarts no pod (a CCNP delete only recomputes policy maps). allow-cluster-egress is named only in comments (silence-operator CNP, crowdsec-blocklist-import values) and topology.md; no guard, rule or test reads it.
- [status] Phase 5 preparation complete, no gap found. The flip waits for the owner's go.

### Session 2026-12-29 - Phase 5 egress flip

- [decision] 2026-12-29 (owner) Egress flip go.
- [done] a736f5430 (pushed): allow-cluster-egress.yaml and its kustomization entry removed (Flux pruned the CCNP, cilium-netpols prune: true); the silence-operator CNP header and the crowdsec-blocklist-import values comment no longer name it. topology.md still describes it - Phase 7.
- [method] Break-glass for this flip = the old CCNP without Flux labels (tmp/netpol-phase5/break-glass-allow-cluster-egress.yaml, server dry-run passed): applied by hand it is outside the Flux inventory, so prune never removes it. Not needed.
- [verified] Live 2026-12-29 10:55:40 (cilium-netpols on a736f543, CCNP gone, no pod restart): source fetch and cluster-apps reconcile after the flip succeeded; no Kustomization or HelmRelease not-ready; radarr -> prowlarr /ping OK (DNS + to-prowlarr); metrics.k8s.io and external.metrics APIServices Available, 11/11 HPA ValidMetricFound; ClusterSecretStore Valid; 3/3 Certificates Ready.
- [verified] AC5 by BPF map instead of a probe (no alert): the subsyncarr endpoint egress map holds only coredns :53 TCP/UDP.
- [evidence] Capture 10:55-11:10 (8 segments, no stream drop): DROPPED only towonel-agent iroh UDP 51822, IPv6 RS/MLD multicast and world ICMP into qbittorrent (ingress); zero egress POLICY_DENIED from any other pod. hubble_drop_total POLICY_DENIED over 20 min: the same two classes only. Alertmanager: only Watchdog.
- [open] AC7 needs a day-long post-flip window incl. the nightly jobs (VolSync movers, Kopia maintenance, postgres-backup, recyclarr, arr-search, blocklist-import) without HubblePolicyDeny for legitimate traffic; tuppr upgrade Job labels show only at the next upgrade.
- [status] Phase 5 done pending AC7. Next: Phase 6 (ingress default-deny, Wave 0 canary ai) after AC7 and the owner's go.

### Session 2026-12-29 - AC7 compressed, Phase 6 Wave 0

- [decision] 2026-12-29 (owner) No waiting for the night: AC7 by hand-triggered jobs, then Wave 0 (ai) today with a compressed canary hold. tmp/netpol-phase2 deleted (owner); the FQDN snapshot task (PID 13525) was no longer running, last snapshot 2026-12-28 12:00.
- [evidence] AC7 (compressed): all 22 ReplicationSources synced after the flip (10:00Z cycle), all Successful. Hand-triggered postgres-backup, paperless-backup, recyclarr (changes: none), arr-search and Kopia maintenance (MAINTENANCE_STATUS SUCCESS) all succeeded under a 25 min capture (11:35-12:00, 13 segments): each job's egress allowed only by its AD-029 grants (to-postgres, to-radarr, to-sonarr, to-internet); no drop beyond the known classes; Alertmanager only Watchdog. Manual jobs deleted. Not covered: crowdsec-blocklist-import and resticprofile (custom-egress, unaffected by the flip), the tuppr upgrade Jobs (next upgrade).
- [status] AC7 met (compressed; a later nightly HubblePolicyDeny would still be the detector).
- [finding] Both ai pods were already ingress-enforced before Wave 0 (open-webui by from-gateway-internal, llama-cpp by from-prometheus and the to-llama-cpp callee spec), so Wave 0 closes only label-less pods there (the VolSync mover, future pods).
- [done] c5ba6cbda (pushed): CCNP ingress-default-deny in kube-system/cilium/netpols, namespace list [ai], ingress: [{}]. Server dry-run, render rc=0, rendered guard clean before the push.
- [verified] Live 12:26 (cilium-netpols on c5ba6cbd, CCNP Valid, ai pods not restarted): llama-cpp up=1; open-webui -> llama-cpp /health ok; show-cnp-matrix shows the new column as i:default-deny (the recipe strips ingress-), set on both ai pods, i:open empty (AC6 for ai). open-webui ingress BPF map = host + envoy-internal only.
- [evidence] Capture 12:25-12:41 (8 segments) with the owner's OIDC login and prompt: envoy-internal -> open-webui allowed by from-gateway-internal (58 SYN), prometheus -> llama-cpp by from-prometheus, open-webui -> llama-cpp by to-llama-cpp; no drop beyond the known classes.
- [verified] Global fact confirmed under default-deny: host -> pod traffic (kubelet probes, 118 SYN) passes with no allowing policy (allow-localhost unset). Phase 6 item 4 holds: the explicit host/kube-apiserver probe rules in app CNPs are dead weight, to be removed in Phase 7.
- [verified] Break-glass rehearsed on ai: break-glass-allow-all (tmp/netpol-phase5/break-glass-allow-all.yaml) applied Valid, the open-webui ingress map gained ANY (2 -> 5 entries), deleted, map back to 2 entries, CCNP gone.
- [verified] The 13:00 open-webui VolSync mover ran under default-deny: 12:02:22Z Successful (2m22s).
- [status] Wave 0 done. Next: Wave 1 (security) after the owner's go, then selfhosted, media, downloads.

### Session 2026-12-29 - Phase 6 Waves 1-4

- [done] 075233614 (pushed) Wave 1: security joins ingress-default-deny. Inventory before: in the D1 namespaces only media/isponsorblocktv and selfhosted/sure-worker were i:open; both open no port and have no probe; pocket-id peers in a 15 min capture = envoy-external, envoy-internal, prometheus, host only.
- [verified] Wave 1 live 14:06 (pocket-id not restarted): up=1, 22/22 SecurityPolicies Accepted, external IdP discovery 200. Capture 14:05-14:20 (8 segments) with the owner's Grafana logins from LAN and WAN: /authorize, webauthn login start/finish, interactions/complete, POST /api/oidc/token and /api/oidc/userinfo all 200; pocket-id peers unchanged; no drop beyond the known classes. pocket-id ingress BPF map = host, envoy-external, envoy-internal, prometheus identities.
- [done] df4e1ab03 (pushed) Wave 2: selfhosted.
- [decision] 2026-12-29 (owner) An outage is acceptable - media and downloads together in one commit instead of two waves.
- [done] 1ec80d3a3 (pushed) Waves 3-4: media, downloads. CCNP Valid, list [ai, downloads, media, security, selfhosted]; no pod restarted (selfhosted 12, media 4, downloads 8 Running).
- [verified] AC6: show-cnp-matrix - all 27 endpoints in the five namespaces i:default-deny, none i:open. radarr -> prowlarr /ping and -> qbittorrent API ok, seerr -> jellyfin /health Healthy. All 24 HTTPRoutes answer from outside (200/302/307); the one 404 is sure-mcp on / (route matches only /mcp; /mcp reaches the backend: 401 + WWW-Authenticate Bearer).
- [evidence] Capture 14:31-14:46 (8 segments; one truncated JSON line, parsed with fromjson?): every ingress SYN into the five namespaces allowed by a grant (to-jellyfin, to-qbittorrent, to-llama-cpp, to-sonarr, to-radarr, to-prowlarr, from-gateway-internal, from-prometheus) or host bypass (kubelet probes); no drop beyond the known classes.
- [verified] Manual snapshot of all 22 ReplicationSources (just volsync snapshot, owner: no waiting for the schedule) under the full default-deny: 22/22 Successful by 14:51. Mover pods' egress allowed by to-internet (+ allow-world-egress); no drop in the mover capture.
- [status] Phase 6 complete (D1 list final). Next: Phase 7 cleanup.

### Session 2026-12-29 - Phase 6 Waves 5-6 (platform namespaces)

- [decision] 2026-12-29 (owner) D2 revised: low-risk platform namespaces get ingress-default-deny as well; kube-system, flux-system, networking stay outside (AD-029 D2 revision). This also settles the crowdsec-blocklist-import question: default-deny closes it, no own closure needed.
- [evidence] Inventory (matrix + w1/w2/movers captures + up{} jobs): crowdsec, external-secrets, system-upgrade, database already ingress-enforced except pods called only by the host identity (webhooks; on the single node the kube-apiserver is reserved:host). Open but scraped: kube-state-metrics, prometheus-operator, cert-manager controller/cainjector/webhook, volsync controller (scrapes ride keep-alive connections, so the capture shows no SYN; up{} proves them). node-exporter is hostNetwork, outside policy.
- [done] 26e14d8a2 (pushed) Wave 5: crowdsec, database, external-secrets, system-upgrade; header comment updated to the revised D2.
- [done] 247fb191e (pushed) from-prometheus podLabels on kube-state-metrics, prometheus-operator, cert-manager controller/cainjector/webhook (not startupapicheck), volsync controller; all six pods rolled with the label before the next step.
- [done] 5def36f59 (pushed) Wave 6: observability, cert-manager, volsync-system. CCNP Valid with 12 namespaces.
- [verified] Live 15:19-15:21: 0 down scrape targets; APIServices all Available; 11/11 HPA ValidMetricFound; cert-manager and ESO webhooks pass (server dry-run of a Certificate and an ExternalSecret); ClusterIssuer Ready; 87/87 ExternalSecrets Ready; CNPG cluster healthy; matrix 66/66 endpoints in the 12 namespaces i:default-deny, none i:open; Alertmanager only Watchdog.
- [evidence] Capture 15:19-15:29 (5 segments): no drop beyond the known classes.
- [status] Phase 6 complete with the revised D2. Next: Phase 7.

### Session 2026-12-29 - Phase 7 steps a, b

- [check] 7a pre-check: every running pod with an allow-* label carries its AD-029 twin (to-internet, to-gateways, from-gateway-*, from-prometheus) - zero pods with old-only. The allow-world-egress namespace exception (flux-system, cert-manager) had no twin: flux-system is covered by flux-system-egress; cert-manager cainjector/webhook talk only to the kube-apiserver across all of today's captures; the controller carries to-internet open.
- [done] dd751de80 (pushed) 7a: deleted allow-world-egress, allow-gateways-egress, ingress-from-gateway-external/-internal, ingress-from-prometheus; CNP header comments in crowdsec, external-secrets, onepassword-connect name from-prometheus. The "AD-023 vocabulary" comments in HelmReleases are rewritten in 7c with the labels they describe.
- [verified] 7a live 15:37: CCNPs pruned; all Kustomizations/HelmReleases Ready (a transient DependencyNotReady on democratic-csi during the reconcile wave cleared in seconds); 0 down scrape targets; radarr world egress and -> prowlarr ok; mealie OIDC hairpin 200; all HTTPRoutes answer (000 = the wildcard https-redirect, 404 = github-webhook and sure-mcp, path-matched); Alertmanager only Watchdog; capture 15:36-15:46 no drop beyond the known classes.
- [finding] Since the flip no policy reads custom-egress (allow-cluster-egress was its only reader); the only blanket in-cluster egress grant is to-cluster (today: envoy-external, envoy-internal, prometheus).
- [done] b933f3a68 (pushed) 7b: the exposed-pod invariant becomes "from-gateway-external never with to-cluster". netpol-guard I1/I2 (L1 + L2) key on from-gateway-external, I1 flags to-cluster; fixtures migrated (+ a to-cluster CCNP so S1 holds), cases inverted, 66/66 pass; L1 on the repo and L2 on a full render (unsandboxed, CI args) green: 10 exposed pods, 17 service label CCNPs, 24 listed grants. ExposedPodClusterEgress / ExposedPodLabelsAbsent rewritten; promtool tests rewritten (fires, for-boundary, no to-cluster, not exposed, both value boundaries), seen failing against the old rule, then green; full suite 0 failures. ksm metricLabelsAllowlist = from-gateway-external, to-cluster.
- [verified] 7b live 15:50: ksm args carry the new pair; 11 exposed kube_pod_labels series; to-cluster series only envoy x2 + prometheus; ExposedPodClusterEgress matches 0; both rules health ok / inactive; Alertmanager only Watchdog.

### Session 2026-12-29 - Phase 7 step c

- [check] Rollout strategies before the fleet restart (4e lesson): towonel-agent, external-secrets-webhook RollingUpdate (25% of 1 replica rounds to surge-first), crowdsec-appsec maxUnavailable 0, coredns not touched (and maxUnavailable 0 since 6eaff0cd3); crowdsec-lapi and pocket-id Recreate, alertmanager / victoria-logs single StatefulSets - a seconds-long outage accepted by the owner.
- [done] 1a1bb2630 (pushed): 133 AD-023 label lines out of 54 manifests (custom-egress, allow-world, allow-gateways, allow-gateway-external/-internal, allow-prometheus, ingress.home.arpa/none); ingress-none CCNP deleted; allow-dns-egress renamed dns-egress (header no longer mentions custom-egress). Full render before/after: pod labels differ only by the removed keys, 270 -> 269 objects (dns-egress in, allow-dns-egress and ingress-none out); L1 + L2 guard green. pod-garbage-collector and geoipupdate (CronJobs, no listener, outside the default-deny namespaces) are ingress-open now, as AD-029 intends.
- [done] 755e57135 (pushed): 65 comment edits in 52 files - comments naming the removed labels/CCNPs rewritten in AD-029 terms or dropped where they only narrated labels; destination lists and the qbittorrent/jellyfin security reasons kept; plain AD-023 threat-model references stay. Comment-only (0 non-comment lines in the diff).
- [finding] CNPG adds inheritedMetadata labels to the running pod but does not remove dropped ones: postgres-1 kept allow-prometheus. Restarted with the Cluster restartedAt annotation (owner: restarts allowed any time); healthy in 20 s, label gone, sure-server/-worker and docs/fin routes fine.
- [verified] Live 16:04-16:11: no running pod carries an AD-023 label; CCNPs are AD-029 names only (dns-egress Valid); show-cnp-matrix has no AD-023 column, 66/66 endpoints in the 12 namespaces i:default-deny; all Kustomizations/HelmReleases Ready; 11/11 HPA, 87/87 ExternalSecrets; routes 200/302/307 (000 wildcard https-redirect, 404 github-webhook/sure-mcp); only down target ai/llama-cpp - the owner's a6b52af9a model swap, download init running, no drops.
- [evidence] Capture 15:56-16:11 (8 segments): drops beyond the known classes only 14:58-15:00 UTC to vacated pod IPs during the rollout (sonarr RST to the old qbittorrent IP, llama-cpp FIN to the old open-webui IP, prometheus SYN to the old alertmanager IP); none after 15:00 UTC, none during the postgres restart.
- [incident] Two rollout alerts, both self-resolving: HubblePolicyDeny calibre-web-automated -> GitHub 140.82.121.5 (the known restart version check, owner: leave it); VMAlertLogsRuleErrors RecyclarrSyncError - the old vmalert-logs pod failed one evaluation while victoria-logs-server restarted; the new pod evaluates all 13 rules health=ok, the alert ages out of its 15m increase window.
- [status] 7c done. Next: 7d (dead probe rules in app CNPs), 7e (docs).

### Session 2026-12-29 - Phase 7 steps d, e

- [done] 7d 13f7c5d47 (pushed, live 16:20:57): the node IP is Cilium identity 1 (reserved:host + reserved:kube-apiserver) and AllowLocalhost is always; captures showed cert-manager-webhook and prometheus-adapter served from identity 1 with no allowing policy. Dropped the probe rules of envoy-external/-internal, hubble-relay, prometheus, victoria-logs, tuppr (webhook + probes), host/remote-node in envoy-internal's cluster rule, and the ingress-only vmalert-logs and external-secrets-webhook CNPs.
- [verified] 7d live: tuppr TalosUpgrade/KubernetesUpgrade and an ExternalSecret pass a server dry-run (failurePolicy=Fail webhooks), the apiserver service proxy to Prometheus and vmalert-logs works, every touched pod ready with 0 restarts, 0 down targets, only Watchdog; capture p7d (16:20-16:30) has no drop beyond the known classes and every host ingress to the touched pods FORWARDED with no allowing policy.
- [finding] AC8 second half (no app CNP with toEntities kube-apiserver) failed on 7 CNPs (ESO x2, external-dns, grafana-operator, silence-operator, tuppr, homepage), each 6443-pinned. All 7 pods already carried to-apiserver, which had no port pin, so the rules were redundant and to-apiserver gave 29 pods every node port (kubelet, Talos apid). Aggregating all 90 capture segments: the to-apiserver pods use only 6443 on the node, except coredns :53, hubble-relay :4244, metrics-server :10250; tuppr upgrade Jobs need 50000 (no upgrade ran, from the chart config).
- [decision] (owner) Split the node identity into per-service labels instead of per-app rules, guard included: AD-029 decision "granted per service".
- [done] 4033e1a25 (pushed 16:46:19, not yet live): CCNPs to-kubelet 10250, to-talos-api 50000, to-node-dns UDP/TCP 53, to-hubble 4244 (toEntities host), labels on metrics-server, tuppr controller + jobPodLabels, coredns, hubble-relay; netpol-guard I1 also rejects to-kubelet/to-talos-api on exposed pods (3 cases seen failing against the old guard, 69/69).
- [done] 65c437a6f (LOCAL, push after step 1 is verified live): to-apiserver and unlabelable-to-apiserver pinned to TCP 6443; the 7 redundant app rules dropped (both ESO CNPs deleted); netpol-guard N1 rejects CNP egress to host/kube-apiserver/remote-node/cluster/all (2 cases seen failing, 72/72). Full render: only CNPs differ, L1 + L2 green; N1 flags exactly the 7 on the step-1 render.
- [done] 85f041730 (LOCAL): topology.md, app-scaffolding.md, security/CLAUDE.md in AD-029 terms; show-cnp-matrix shortname drops the dead allow-/ingress-from- prefixes. Repo grep for the AD-023 label and CCNP names outside basic-memory/ and tmp/: none (AC8 first half).
- [done] BM: docs/areas/networking label legend (one table, global facts, HubblePolicyDeny triage) + component lines; k8s-workloads drift line + update; observability speedtest line + update; AD-029 decision on the node split. There is no separate HubblePolicyDeny runbook note; the triage line in the legend serves.
- [incident] About 16:40 the node lost its nvme1 (/var XFS shut down; containerd, etcd, kubelet down) - a hardware event, owner investigating read-only. Unrelated to the policy work: 7d was live and green 16:20-16:30, 4033e1a25 never reached the cluster. Owner: leave 4033e1a25 up, Flux applies it on recovery.

### Session 2026-12-29 - Phase 7 step e live

- [verified] Node back 18:20 (Flux at 4033e1a2, every Kustomization/HelmRelease Ready, all pods Running). Step 1 live: the 4 CCNPs Valid, the labels on coredns/hubble-relay/metrics-server/tuppr, kubectl top and the metrics APIService work, a public name resolves, hubble-relay 1/1 nodes. The Cilium realized policy of each endpoint showed 53 <- to-node-dns, 4244 <- to-hubble, 10250 <- to-kubelet, 50000 <- to-talos-api, next to the 0/ANY entry of the unpinned to-apiserver.
- [done] 65c437a6f, 85f041730, 6844018f5 pushed 18:25 (owner go).
- [verified] Step 2 live by 18:26: to-apiserver and unlabelable-to-apiserver allow only 6443; no CNP egress names a node entity; the realized policy of external-dns, homepage, external-secrets and grafana-operator holds identity 1 only on 6443/TCP <- to-apiserver, the four exceptions keep their own port; tuppr TalosUpgrade/KubernetesUpgrade and an ExternalSecret pass a server dry-run; ExternalSecrets 87/87, HPA 11/11, every APIService Available, 0 down targets, no policy drop beyond the towonel class, only Watchdog. Capture p7e (18:25-18:35): no drop beyond the known classes; pod -> node flows only 6443, 53, 4244, 10250 and prometheus's to-cluster scrape ports, all FORWARDED.
- [observation] One kubectl call timed out against the apiserver at 18:25:59, right after the node recovery; every later call was fine. The apiserver is hostNetwork, outside pod policy.
- [observation] Route checks from the owner's Mac showed transient 000s: the Mac is on a mobile network (tailnet resolver), k8s-gateway answered every query; a retry gave every host its usual code.
- [done] AD-029 -> active (AC11). AC8 holds in full: no AD-023 label or CCNP name in the repo outside basic-memory/ and tmp/, and no app CNP with a kube-apiserver (or any node) entity.
- [status] Phase 7 done. Left: move this roadmap to docs/progress (asks first), tmp cleanup (asks first); Phase 8 is independent and optional.

### Session 2026-12-29 - Acceptance review

- [done] 15cbb31ad: six comments still named the removed in-cluster baseline (envoy-external/-internal and prometheus CNPs, cloudnative-pg, dragonfly-operator, dragonfly); they now name the granting label. Comment-only.
- [verified] AC1: no policy file holds a 192.168.1.x literal (the rendered IPs come from ${ROUTER_IP}/${NAS_IP}); one namespace key form (57 x k8s:io.kubernetes.pod.namespace in the render); no policy comment block longer than 3 lines; no comment claims a baseline or names a removed label.
- [status] AC1 met (above), AC2 met (show-cnp-matrix, Phase 1), AC3 met (Phase 1 R3 live), AC4 and AC9 met (netpol-guard S1-S5 and G0-G3 green on the full render), AC5 met (Phase 5, BPF map), AC6 met (Phase 6, 66/66 default-deny), AC7 met (compressed, Phase 5), AC8 met (Phase 7e), AC10 met (Phase 5 attribution check before the flip), AC11 met (AD-029 active, legend written).
- [open] Phase 8 (FQDN narrowing for credential holders) is optional and not started. Small items: confirm the hubble-ui -> hubble-relay path once in the UI (Phase 1 note); the tuppr upgrade Jobs' to-talos-api path is first used by the next TalosUpgrade.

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
