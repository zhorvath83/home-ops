---
title: observability
type: area_reference
permalink: home-ops/docs/areas/observability
area: observability
status: current
confidence: high
verified_at: '2026-08-01'
summary: Observability for the cluster splits into NINE workloads under kubernetes/apps/observability/
  — kube-prometheus-stack (operator + Prometheus + Alertmanager + kube-state-metrics
  + node-exporter, minimal single-node configuration), an operator-managed grafana
  (grafana-operator + a Grafana CR, public on envoy-external and LAN on envoy-internal), a speedtest-exporter for
  WAN throughput metrics, victoria-logs (single-node server + per-node collector DaemonSet)
  for the logs plane, plus blackbox-exporter, smartctl-exporter, prometheus-adapter, prometheus-pushgateway and
  silence-operator. Three PrometheusRules and three ScrapeConfigs ARE centralized here now;
  platform subtrees (volsync-system, external-secrets, etc.) still publish their own too. Pushover
  alerting routes through the in-cluster Alertmanager (pushover default
  receiver); Flux reconciliation failures use a Flux type:alertmanager Provider
  into the same Alertmanager.
verified_against:
- kubernetes/apps/observability/kustomization.yaml
- kubernetes/apps/observability/namespace.yaml
- kubernetes/apps/observability/kube-prometheus-stack/ks.yaml
- kubernetes/apps/observability/kube-prometheus-stack/app/helmrelease.yaml
- kubernetes/apps/observability/kube-prometheus-stack/app/podmonitor.yaml
- kubernetes/apps/observability/grafana/ks.yaml
- kubernetes/apps/observability/grafana/operator/helmrelease.yaml
- kubernetes/apps/observability/grafana/instance/grafana.yaml
- kubernetes/apps/observability/grafana/instance/httproute.yaml
- kubernetes/apps/observability/grafana/instance/externalsecret.yaml
- kubernetes/apps/observability/blackbox-exporter/app/probes.yaml
- kubernetes/apps/observability/blackbox-exporter/app/helmrelease.yaml
- kubernetes/apps/observability/smartctl-exporter/app/prometheusrule.yaml
- kubernetes/apps/observability/prometheus-adapter/app/ocirepository.yaml
- kubernetes/apps/observability/silence-operator/app/ocirepository.yaml
- kubernetes/apps/observability/kube-prometheus-stack/app/alertmanagerconfig.yaml
- kubernetes/apps/observability/kube-prometheus-stack/app/ciliumnetworkpolicy.yaml
- kubernetes/apps/observability/kube-prometheus-stack/app/grafanadatasource.yaml
- kubernetes/apps/observability/kube-prometheus-stack/app/scrapeconfigs/
- kubernetes/apps/observability/kube-prometheus-stack/app/prometheusrules/
- kubernetes/apps/observability/speedtest-exporter/ks.yaml
- kubernetes/apps/observability/speedtest-exporter/app/helmrelease.yaml
- kubernetes/apps/observability/victoria-logs/app/helmrelease.yaml
- kubernetes/apps/observability/victoria-logs/app/ocirepository.yaml
- kubernetes/apps/observability/victoria-logs/collector/helmrelease.yaml
- kubernetes/apps/observability/victoria-logs/app/ciliumnetworkpolicy.yaml
- kubernetes/apps/observability/kube-prometheus-stack/app/prometheusrules/dns-exfil.yaml
- kubernetes/apps/kube-system/cilium/app/helmrelease.yaml
- kubernetes/CLAUDE.md ("Current Reality" section)
- kubernetes/apps/observability/prometheus-pushgateway/ks.yaml
- kubernetes/apps/observability/prometheus-pushgateway/app/helmrelease.yaml
drift_risk: The minified kube-prometheus-stack disables most default rules and exporters
  (tuned for one node) and ships Alertmanager enabled (pushover default receiver; Flux
  reconciliation failures route through the same Alertmanager via a Flux
  type:alertmanager Provider). Per-platform
  ServiceMonitors/PrometheusRules are scattered with no inventory. Prometheus (7d/4500MB)
  and victoria-logs (14d) retention are fixed sizes that need revisiting as volume
  grows; chart OCI tags are Renovate-tracked and a major bump can shift CRDs or values
  schema.
tags:
- area-reference
- observability
- platform
---

# observability — current state

## Metadata (observation-form, schema validation)

- [area] observability
- [status] current
- [confidence] high
- [verified_at] 2026-08-18

## Status

Promoted from draft to current on 2026-06-20 after a full manifest verification pass — every sub-Kustomization under `kubernetes/apps/observability/` was read end to end. The logs plane (`victoria-logs`) was added since the previous draft and is now captured, and the metrics/Grafana facts were re-verified with file+line evidence. Remaining gaps are live-state only (see Open Questions).

Re-verified 2026-07-05: the speedtest-exporter public route (speed.${PUBLIC_DOMAIN}) was removed — the HTTPRoute block and the ingress.home.arpa/gateways label were dropped from its HelmRelease, leaving the exporter scrape-only (Prometheus scrapes the in-cluster Service via ServiceMonitor). The ingress.home.arpa/prometheus and egress.home.arpa/allow-world (Ookla servers) labels remain. grafana and victoria-logs exposure is unchanged.


## Summary

The cluster's observability stack lives under `kubernetes/apps/observability/` as NINE sub-Kustomization entries (twelve Flux Kustomizations — grafana, victoria-logs and silence-operator each define two):

- `kube-prometheus-stack` — upstream chart `oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack`, a "minified" single-node homelab variant: most `defaultRules` and the kube-apiserver / kubelet / etcd / kube-controller-manager / scheduler / proxy / coredns exporters are disabled; only the `k8s`, `kubernetesApps`, `kubeStateMetrics`, `prometheusOperator`, and `prometheus` rule groups survive. `cleanPrometheusOperatorObjectNames: true`. Prometheus retention is now explicit: 7d / 18GB on a 20Gi `democratic-csi-local-hostpath` PVC (bumped 2026-08-18 from 7d/4500MB/5Gi; see Update). Alertmanager is enabled (see update section).
- `grafana` — **operator-managed** (grafana-operator, `operator/`+`instance/` split). Stateless `Grafana` CR (emptyDir DB, no PVC), telemetry off, hardened (read-only rootfs, drop ALL, RuntimeDefault). Datasources (`Prometheus` default, `Alertmanager`), dashboards, and folders are declarative CRs (`GrafanaDatasource`/`GrafanaDashboard`/`GrafanaFolder`) co-located with the owning app; the operator provisions them via the Grafana API using the `grafana-secret` admin creds. One plugin, `victoriametrics-logs-datasource`, preinstalled **async** from the Grafana CR (`plugins.preinstall`, version via the grafana ks `postBuild` var `VL_PLUGIN_VERSION`, Renovate-tracked); default preinstall apps blocked by `disable_plugins`. VictoriaLogs datasource (`uid: victorialogs`) lives in `victoria-logs/app/grafanadatasource.yaml` (D13 superseded 2026-11-17). **SSO via Pocket ID OIDC** (`auth.generic_oauth`), local login form hidden (`disable_login_form: true`). `root_url = https://mon.${PUBLIC_DOMAIN}`, internal gateway only. Depends on grafana-operator + kube-prometheus-stack + onepassword-connect.
- `speedtest-exporter` — bjw-s `app-template`, WAN throughput metrics on a 20m scrape interval, hardened (nonRoot 10001, read-only rootfs, drop ALL). No `dependsOn`.
- `victoria-logs` — the logs plane, added since the previous pass. A single-node server (`victoria-logs-single`, 10Gi PVC, 14d retention) plus a per-node collector DaemonSet (`victoria-logs-collector`) that remote-writes to `http://victoria-logs-server.observability.svc.cluster.local:9428`. The collector `dependsOn` the server.

The namespace is `observability` and pulls in the shared `common` component (which carries `alerts/alertmanager` → in-cluster Alertmanager for Flux reconciliation failures, plus `alerts/github` for commit-status). Prometheus-side alerting is on via Alertmanager (pushover default receiver; **Watchdog → a `heartbeat` webhook receiver acting as a dead-man's switch**, InfoInhibitor → `blackhole`); Flux reconciliation failures route through the same Alertmanager. Three PrometheusRules (oomkilled, hubble-policy-deny, dns-exfil) and three ScrapeConfigs (openwrt, nas-node, nas-smartctl) ARE committed under `observability/kube-prometheus-stack/app/`, alongside the flux-system PodMonitor and the per-workload ServiceMonitors/PodMonitors/Probe CRs — platform subtrees additionally publish their own. Exposure: `mon.${PUBLIC_DOMAIN}` on the **internal gateway ONLY** (decision D6 override: LAN-only permanently, never `envoy-external`); `logs.${PUBLIC_DOMAIN}` on the internal gateway only. The speedtest-exporter is scrape-only (no public route; Prometheus scrapes the in-cluster Service via ServiceMonitor).


## Components

- [component] kube-prometheus-stack — operator + Prometheus + kube-state-metrics + node-exporter; chart, minified homelab tuning, Prometheus 7d/18GB retention on 20Gi local-hostpath PVC (bumped 2026-08-18), Alertmanager enabled (internal-gateway route, 1Gi PVC, AlertmanagerConfig with pushover receiver) (kubernetes/apps/observability/kube-prometheus-stack/app/helmrelease.yaml)
- [component] grafana — **operator-managed** (grafana-operator chart in `grafana/operator/` + a `Grafana` CR in `grafana/instance/grafana.yaml`), admin/provisioning password from ExternalSecret grafana-secret, telemetry off, hardened, emptyDir (no PVC); datasources are **Prometheus (default) + Alertmanager — NO VictoriaLogs** (logs stay in the vmui); dashboards are declarative `GrafanaDashboard` CRs (the kiwigrid sidecars were removed with the 2026-07-10 operator migration, so there is no sidecar dashboard discovery); exposed `mon.${PUBLIC_DOMAIN}` on **envoy-internal only** (kubernetes/apps/observability/grafana/)
- [component] speedtest-exporter — bjw-s app-template, WAN throughput metrics, 20m scrape, scrape-only (no public route; Prometheus scrapes the in-cluster Service via ServiceMonitor), labels ingress.home.arpa/from-prometheus + egress.home.arpa/to-internet: open (kubernetes/apps/observability/speedtest-exporter/)
- [component] victoria-logs server — victoria-logs-single, 10Gi PVC, 14d retention, serviceMonitor on, exposed logs.${PUBLIC_DOMAIN} on the internal gateway only with a / → /select/vmui/ redirect (kubernetes/apps/observability/victoria-logs/app/)
- [component] victoria-logs collector — victoria-logs-collector DaemonSet, PodMonitor on, remote-writes to victoria-logs-server:9428, dependsOn the server (kubernetes/apps/observability/victoria-logs/collector/)
- [component] Namespace marker — namespace.yaml uses the `_` placeholder; real name comes from the Flux Kustomization spec.targetNamespace (kubernetes/apps/observability/namespace.yaml)
- [component] common component — pulled in via kustomization.yaml; carries cluster vars + repos + alerts/alertmanager (Flux type:alertmanager Provider → in-cluster Alertmanager) + alerts/github for this namespace
- [component] flux-system PodMonitor — the only monitor committed under observability/ itself (kubernetes/apps/observability/kube-prometheus-stack/app/podmonitor.yaml)
- [component] Distributed ServiceMonitors/PrometheusRules — enabled chart-side per owning platform (volsync, external-secrets, kopia, victoria-logs), discovered by the operator; no central rules directory here


## Claims (verified against repo)

- [claim] "The observability area deploys NINE sub-Kustomization entries (twelve Flux Kustomizations): kube-prometheus-stack; grafana (grafana-operator + grafana-instance, the instance dependsOn grafana-operator + kube-prometheus-stack + onepassword-connect); speedtest-exporter (no dependsOn); victoria-logs (server + collector DaemonSet, collector dependsOn server); blackbox-exporter, smartctl-exporter, prometheus-adapter, prometheus-pushgateway and silence-operator (all dependOn kube-prometheus-stack; silence-operator-silences dependsOn silence-operator)" (evidence: repo, ref: kubernetes/apps/observability/kustomization.yaml:9-18 + each ks.yaml, verified: 2026-08-06)
- [claim] "kube-prometheus-stack is a minified single-node variant — the kube-apiserver/kubelet/etcd/kube-controller-manager/scheduler/proxy/coreDns exporters are disabled and `cleanPrometheusOperatorObjectNames: true`. The enabled defaultRules set is WIDER than the original minified set: k8s, kubernetesApps, kubeStateMetrics, prometheusOperator, prometheus, plus general, node, nodeExporterAlerting, nodeExporterRecording, kubernetesResources, kubernetesStorage, k8sPodOwner and k8sContainerMemoryCache" (evidence: repo, ref: kube-prometheus-stack/app/helmrelease.yaml:19,23-54, verified: 2026-08-03)
- [claim] "Prometheus retention is explicit: 7d / 18GB on a 20Gi democratic-csi-local-hostpath PVC" (evidence: repo, ref: kube-prometheus-stack/app/helmrelease.yaml:543-560, verified: 2026-08-18)
- [claim] "Grafana has telemetry disabled (GF_ANALYTICS_* false), admin password from ExternalSecret-backed grafana-secret, read-only rootfs + drop ALL caps + RuntimeDefault, and serves a Prometheus (default) datasource plus an Alertmanager datasource — there is NO VictoriaLogs datasource; logs are read in the vmui" (evidence: repo, ref: grafana/instance/grafana.yaml + kube-prometheus-stack/app/grafanadatasource.yaml, verified: 2026-08-03) — **superseded 2026-11-17**: a VictoriaLogs datasource exists (see the 2026-11-17 plugin update below)
- [claim] "victoria-logs is the logs plane: a victoria-logs-single server (10Gi PVC, 14d retention) plus a victoria-logs-collector DaemonSet that remote-writes to victoria-logs-server:9428; the collector dependsOn the server" (evidence: repo, ref: victoria-logs/app/ + victoria-logs/collector/, verified: 2026-06-20)
- [claim] "Exposure: mon.${PUBLIC_DOMAIN} attaches to BOTH envoy-external and envoy-internal since 2026-12-06 (the D6 LAN-only override was reversed; see the 2026-12-06 update below); victoria-logs (logs.${PUBLIC_DOMAIN}) likewise envoy-internal only. The speedtest-exporter has no public route (scrape-only: Prometheus scrapes the in-cluster Service via ServiceMonitor)" (evidence: repo, ref: grafana/instance/httproute.yaml:3-4,16-20 + victoria-logs/app helmrelease.yaml route block + speedtest-exporter/app/helmrelease.yaml, verified: 2026-08-03)
- [claim] "The observability namespace pulls in the shared common component (alerts/alertmanager → Flux type:alertmanager Provider into the in-cluster Alertmanager, plus alerts/github for commit-status); Flux reconciliation failures and Prometheus-rule alerts both route through Alertmanager (pushover default receiver, severity=critical→pushover, InfoInhibitor→blackhole, and Watchdog→a heartbeat webhook receiver that is a real dead-man's switch)" (evidence: repo, ref: kubernetes/apps/observability/kustomization.yaml + kube-prometheus-stack/app/alertmanagerconfig.yaml:16-26,49-57 + components/common/alerts/alertmanager/, verified: 2026-08-03)
- [claim] "PrometheusRules and ScrapeConfigs ARE partly centralized here: `kube-prometheus-stack/app/prometheusrules/` holds oomkilled, hubble-policy-deny and dns-exfil, and `kube-prometheus-stack/app/scrapeconfigs/` holds openwrt, nas-node and nas-smartctl. The flux-system PodMonitor is no longer the only monitor in the subtree. Platform subtrees (volsync-system, external-secrets, …) still publish their own as well" (evidence: repo, ref: kube-prometheus-stack/app/prometheusrules/kustomization.yaml:5-8 + scrapeconfigs/kustomization.yaml:5-8 + app/kustomization.yaml:5-13, verified: 2026-08-03)


## Drift Risk

- [drift] The minified kube-prometheus-stack disables most default alerting rules and exporters — intentional for one node, but a blind spot if the cluster ever scales to multi-node or if a platform needs its own alerts.
- [drift] (Resolved 2026-07-05 by roadmap alertmanager-introduction) Alertmanager is now ENABLED — internal-gateway route alertmanager.${PUBLIC_DOMAIN}, 1Gi local-hostpath PVC, AlertmanagerConfig with pushover receiver, extended default rules (general/node/nodeExporterAlerting/nodeExporterRecording) + custom oom-alert PrometheusRule. Flux reconciliation alerts now route through the Flux type:alertmanager Provider (components/common/alerts/alertmanager) into the same Alertmanager. See the Update section below.
- [drift] Per-platform ServiceMonitors and PrometheusRules are scattered with no inventory — an app that omits its own ServiceMonitor is silently unmonitored.
- [drift] Prometheus (7d/18GB on 20Gi) and victoria-logs (14d on 10Gi) retention are fixed sizes tuned for current volume; revisit if metric/log volume grows or the local-hostpath PVC fills. The 2026-08-18 bump from 4500MB/5Gi to 18GB/20Gi required a PVC recreate (allowVolumeExpansion=false on local-hostpath; StatefulSet volumeClaimTemplates do not resize existing PVCs).
- [drift] Chart tags (kube-prometheus-stack, grafana, victoria-logs server/collector, speedtest-exporter image) are Renovate-tracked OCI refs — a major bump can change CRDs or values schema; review before merging.


## Open Questions / Gaps

- [gap] Live-state validation not performed (Prometheus actually scraping all targets, victoria-logs collector ingesting every namespace, Grafana dashboards rendering) — repo evidence only.
- [gap] Whether the cluster log pipeline indexes security-namespace audit logs (e.g. Pocket ID) into victoria-logs is unconfirmed — cross-reference docs/areas/iam.
- [gap] No .claude/skills/observability/ exists; procedural guidance lives only in this note + per-component manifest comments.


## Relations

- depends_on [[external-secrets]]
- relates_to [[k8s-workloads]]
- relates_to [[flux-gitops]]
- relates_to [[volsync-backup]]
- part_of [[home-ops-platform]]

## Update — 2026-07-05 (Alertmanager enablement + Flux alert unification)

Implemented via `docs/progress/alertmanager-introduction` (status: done). Re-verified against the cluster after each phase.

**Alertmanager now ENABLED** in kube-prometheus-stack:
- `alertmanager.enabled: true` with `route.main` on `envoy-internal` (networking/https), host `alertmanager.${PUBLIC_DOMAIN}` — LAN-only UI like grafana/logs.
- `alertmanagerSpec.alertmanagerConfiguration.name: alertmanager`, `externalUrl: https://alertmanager.${PUBLIC_DOMAIN}`, 1Gi `democratic-csi-local-hostpath` PVC.
- podMetadata labels: `ingress.home.arpa/allow-gateway-internal` + `ingress.home.arpa/allow-prometheus` (UI + scrape via cluster CCNPs — renamed from the pre-split `gateways`/`prometheus` labels when the gateways CCNP split per gateway) and `egress.home.arpa/allow-world` (api.pushover.net — observability is NOT free-world under AD-023 V3 baseline; without this label Pushover delivery silently fails).
- defaultRules widened: `general` (Watchdog + InfoInhibitor + TargetDown), `node`, `nodeExporterAlerting`, `nodeExporterRecording` flipped to true. `alertmanager` rule group left false (we ship our own AlertmanagerConfig).
- Custom `oom-alert` PrometheusRule (severity=critical) under `app/prometheusrules/`.

**Secret delivery**: `alertmanager` ExternalSecret → `alertmanager-secret` via the `onepassword-connect` ClusterSecretStore, extracting `PUSHOVER_ALERTMANAGER_TOKEN` + `PUSHOVER_USER_KEY` from the 1Password `pushover` item (token field created manually 2026-07-05 as a hard gate).

**AlertmanagerConfig** (`app/alertmanagerconfig.yaml`): default receiver pushover (rich HTML template, sendResolved, sound gamelan, ttl 86400s); **Watchdog routed to a `heartbeat` webhook receiver** (dead-man's switch — urlSecret `alertmanager-secret`/`watchdog_ping_url`, sendResolved:false, groupInterval 5m, repeatInterval 1m so the cadence is one ping per group_interval); InfoInhibitor routed to `blackhole`; severity=critical routed to pushover; inhibitRules (critical inhibits warning on same alertname+namespace).

**Networking (AD-023)**: a second CiliumNetworkPolicy document appended to `app/ciliumnetworkpolicy.yaml` — `alertmanager` ingress on :9093, now granting THREE sources: flux-system/notification-controller (the Flux→Alertmanager east-west path), observability/grafana (the Alertmanager datasource) and observability/silence-operator. The existing prometheus openwrt-scrape CNP is unchanged. No `metadata.namespace` (ks `targetNamespace: observability` places it).

**Flux alerting unified**: Flux reconciliation errors flow through a native Flux `Provider` `type: alertmanager` (`components/common/alerts/alertmanager/provider.yaml` → `http://alertmanager-operated.observability.svc.cluster.local:9093/api/v2/alerts/`) + `Alert` covering FluxInstance/GitRepository/HelmRelease/HelmRepository/Kustomization/OCIRepository, wired into `components/common/alerts/kustomization.yaml` alongside `github`. Fan-out: 12 namespaces carry the alertmanager Provider+Alert. The GitHub commit-status Provider/Alert (`components/common/alerts/github/`) is unchanged.

**Homepage**: Alertmanager added to the Homepage dashboard Observability group (`alertmanager.svg` icon, pod-selector status) via HTTPRoute annotations on `route.main`.

**Verified live**: ExternalSecret Ready, Alertmanager pod Running 2/2, PVC Bound, HTTPRoute present, CNP VALID, PrometheusRules present (oom-alert + general/node/node-exporter groups), Prometheus auto-wired to Alertmanager (operator-populated spec.alerting.alertmanagers), loaded config shows pushover receiver. End-to-end synthetic alert (amtool, severity=critical) delivered to Pushover. End-to-end Flux error (throwaway Kustomization, bad path → ArtifactFailed) flowed notification-controller → Alertmanager API (`FluxKustomizationArtifactfailed`, severity=error → default pushover receiver) → Pushover. Regression test after relay retirement confirmed Pushover still delivers solely via Alertmanager — no alerting gap.

**Open follow-ups** (not in this roadmap): all three are now DONE — the Grafana Alertmanager datasource landed (grafana is in the alertmanager CNP ingress allowlist), the dead-man's switch landed (Watchdog → `heartbeat` webhook receiver), and the wider default rule groups landed (kubernetesResources/kubernetesStorage/general/node/nodeExporter* are enabled).


## Update — 2026-07-10: Grafana migrated to grafana-operator (roadmap grafana-operator-migration, P0–P6)

- [observation] The standalone Grafana Helm chart (`grafana/app/`, deleted) was replaced by the **grafana-operator** pattern: `kubernetes/apps/observability/grafana/` now splits into `operator/` (HelmRelease, OCIRepository `grafana-operator` 5.24.0, CNP) and `instance/` (Grafana CR, datasource + folder CRs, HTTPRoute, ServiceMonitor, ExternalSecret, CNP). Two Flux Kustomizations: `grafana-operator` (wait) + `grafana-instance` (dependsOn grafana-operator, kube-prometheus-stack, onepassword-connect).
- [observation] 23 dashboards + 8 folders (one per owner namespace, D4) + 2 datasources are `Grafana*` CRs co-located with owning apps (D3). Chart-emitted dashboards (cilium ×2, external-secrets, tuppr, victoria-logs ×2) imported via `configMapRef`; the rest via **pinned URL imports** `url: .../api/dashboards/<id>/revisions/<rev>/download`, auto-updated by the home-operations `grafanaDashboards` Renovate preset (reviewed revision-bump PRs) — bjw-s-aligned; converted from `grafanaCom{id,revision}` on 2026-07-10.
- [observation] kiwigrid sidecars removed → no kube-apiserver egress. No plugins (D13) + `preinstall_disabled: "true"` → no grafana.com startup egress (was previously blocked by CNP → HubblePolicyDeny; now suppressed at source).
- [observation] New `blackbox-exporter` app (P4): Probe CRs for nas.lan ICMP + NFS tcp/2049; kps gained `probeSelectorNilUsesHelmValues: false`. BlackboxProbeFailed → Alertmanager → Pushover.
- [observation] SSO via Pocket ID OIDC — see [[iam]].
- [observation] Grafana DB is ephemeral (emptyDir, D2): the operator re-provisions all dashboards/datasources on each pod start. A pod restart (e.g. `grafana-secret` change → operator `checksum/secrets` pod recreation) briefly empties the UI until the operator re-syncs. No PVC/VolSync by design.

See [[grafana-operator-migration]] (progress) for the full execution log.


## Update — 2026-07-11: victoria-logs CNPs + DNS-exfil detection (AD-023 V5 e/l)

- [observation] **victoria-logs server** (AD-023 V5e, @d37f89f69): now carries `egress.home.arpa/custom-egress` (opt-out → DNS-only sink; the per-app CNP has NO egress section) + `ingress.home.arpa/allow-gateway-internal` + `ingress.home.arpa/allow-prometheus` (set via `server.podLabels`). New per-app CiliumNetworkPolicy (`victoria-logs/app/ciliumnetworkpolicy.yaml`): ingress default-deny, granting the app-unique kubelet health probes + collector remoteWrite on :9428 (`fromEntities: [kube-apiserver, host]` + `fromEndpoints: victoria-logs-collector`); the envoy-internal route + Prometheus scrape arrive via the gateways/prometheus CCNPs. Everything is served on the single port :9428. No grafana→victoria-logs datasource exists (logs stay in the vmui), so no grafana ingress rule.
- [observation] **victoria-logs collector** (V5e, @7bc05ca9a): carries `ingress.home.arpa/prometheus` (top-level `podLabels`) → ingress default-deny except the Prometheus podMonitor scrape (:9429). No per-app CNP (no health probes, no other ingress). Egress stays baseline (server:9428 + apiserver:6443 + DNS, all in-cluster).
- [observation] **DNS-exfil detection** (AD-023 V5l, @d9005e048): the Cilium Hubble `dns` metric gained `labelsContext=source_namespace,source_pod,source_workload` (`kubernetes/apps/kube-system/cilium/app/helmrelease.yaml` — required a manual `kubectl rollout restart ds/cilium` to take effect; the chart does not auto-roll on a hubble-metrics configmap change), so `hubble_dns_queries_total` is now attributable per source pod. New `HubbleDNSExfilSuspected` PrometheusRule (`kube-prometheus-stack/app/prometheusrules/dns-exfil.yaml`, severity warning): per-source-pod DNS query rate >30 q/s for 10m, coredns excluded. NXDOMAIN is NOT the primary signal — baseline NXDOMAIN fraction is ~35% (normal ndots search-domain misses). Starter threshold (~4× the cluster's ~7/s total), to be tightened to a per-pod baseline after a soak.
- [observation] The `prometheusrules/` subtree now holds three rule files: `oomkilled.yaml`, `hubble-policy-deny.yaml`, `dns-exfil.yaml`. `HubblePolicyDeny` is `> 0` with `for: 1m` since 2026-12-26 (6f42762c8): the rollout-transient tuning was reversed by the owner — egress to a pod IP vacated in the last 15m (onset-gated, KSM-guarded) and ICMP ingress to towonel-agent are muted; see [[hubble-policy-deny-noise-tuning]].

See [[cnp-per-app-audit]] (progress) Sessions 19–21 for the execution log.


## Update — 2026-07-11: prometheus-adapter (External Metrics API) + silence-operator (KubeHpaMaxedOut silencing)

Three observability components the Summary/Components above pre-date — all OCIRepository-backed HelmReleases with AD-023 CNPs, dependsOn kube-prometheus-stack:

- [observation] **blackbox-exporter** (`kubernetes/apps/observability/blackbox-exporter/`): THREE Probe CRs — `devices` (jobName devices_probe, module icmp, target nas.lan), `nfs` (jobName nfs_probe, module tcp_connect, target nas.lan:2049) and `idm` (jobName idm_probe, module http_2xx, target https://idm.${PUBLIC_DOMAIN}). prober url `prometheus-blackbox-exporter.observability.svc.cluster.local:9115` (fullnameOverride). Emits `probe_success{job=<jobName>}`. Its PrometheusRule also carries `BlackboxTLSCertExpiringSoon` (job idm_probe, cert expiry < 1d, warning) besides the generic `BlackboxProbeFailed`. Deployed as part of the grafana-operator-migration P4; jobName renamed 2026-07-11 to symmetric `<name>_probe` for the zeroscaler metric selector.
- [observation] **prometheus-adapter** (`kubernetes/apps/observability/prometheus-adapter/`): serves `external.metrics.k8s.io` (APIService v1beta1.external.metrics.k8s.io, Available=True). Chart `oci://ghcr.io/prometheus-community/charts/prometheus-adapter` 5.3.0. values: `rules.default: false` + one external rule mapping `probe_success` with `max_over_time(...[1m])` smoothing, `resources.namespaced: false`. Required so an HPA with `metrics[].type: External` can resolve (unblocks the zeroscaler scale-to-zero pattern — see [[nfs-dependency-zeroscaler]]). No cert-manager (chart default insecureSkipTLSVerify + self-signed cert). End-to-end verified: `kubectl get --raw /apis/external.metrics.k8s.io/v1beta1/.../probe_success?labelSelector=job%3Dnfs_probe` returns value 1; HPA paperless reports ScalingActive=True / ValidMetricFound.
- [observation] **silence-operator** (`kubernetes/apps/observability/silence-operator/`): giantswarm silence-operator (chart `oci://gsoci.azurecr.io/charts/giantswarm/silence-operator` 0.20.1) reconciles `Silence` CRs (CRD `observability.giantswarm.io/v1alpha2`; chart also installs the legacy v1alpha1 `monitoring.giantswarm.io` CRD) into Alertmanager API silences. Two Flux Kustomizations in one ks.yaml: `silence-operator` (app/, healthCheck on HR) + `silence-operator-silences` (silences/, dependsOn silence-operator). values: `alertmanagerAddress: http://alertmanager-operated.observability.svc.cluster.local:9093`, `networkPolicy.enabled: false`. AD-023 CNP restricts egress to kube-apiserver:6443 + alertmanager:9093, ingress prometheus:8080 (chart PodMonitor). silence-operator added to the alertmanager CNP ingress allowlist (functional — the alertmanager CNP is ingress default-deny).
- [observation] **KubeHpaMaxedOut silenced**: the zeroscaler HPAs (maxReplicas:1, minReplicas:0) are permanently "maxed out" while the NFS probe is healthy (desired=1=max); the kubernetes-apps rule guard `max != min` does not exclude them → 11 constant firing warnings. A global `Silence` CR `hpa-maxed-out` (`matchers: [{alertname: KubeHpaMaxedOut}]`) suppresses notifications (perpetual, ends 2126). The alerts stay visible in Alertmanager (state=suppressed); only the Pushover notification is suppressed. Reversible by deleting the Silence CR.
- [decision] Chose the silence-operator approach (bjw-s pattern) over disabling/modifying the default KubeHpaMaxedOut rule: keeps the alert visible in Prometheus, GitOps-managed + reversible (CR delete), reusable for future silences. Cost: a new lightweight operator + two CRDs. Scope caveat: the silence is global (not per-HPA) — acceptable today because no maxReplicas>1 HPA exists; revisit (add horizontalpodautoscaler/namespace matchers) if a real autoscaling HPA is added.

## Relations

- relates_to [[prometheus-adapter]]
- relates_to [[nfs-dependency-zeroscaler]]
- relates_to [[silence-operator]]

## Update — 2026-08-01: ScrapeConfig convention for external scrape targets

- [convention] External Prometheus scrape targets are `ScrapeConfig` CRs under `kubernetes/apps/observability/kube-prometheus-stack/app/scrapeconfigs/`, never inline HelmRelease `additionalScrapeConfigs`. Rationale: inline `additionalScrapeConfigs` is brittle on chart upgrades (Renovate-adjacent — a values-schema change can clobber the block); `ScrapeConfig` CRs are Renovate-neutral and consistent with the ServiceMonitor/PodMonitor/Probe primitives already in use.
- [convention] `scrapeConfigSelectorNilUsesHelmValues: false` on the prometheusSpec (`kube-prometheus-stack/app/helmrelease.yaml:501`) is what makes Prometheus discover `ScrapeConfig` CRs; all selectors (serviceMonitor/podMonitor/probe/rule/scrapeConfig) are `{}` match-all.
- [observation] Current external (non-cluster-service) scrape inventory: `ScrapeConfig/openwrt` (job=openwrt, `${ROUTER_IP}:9100`) and the blackbox-exporter `Probe` CRs `devices` (icmp, nas.lan) + `nfs` (tcp/2049, nas.lan). In-cluster targets (node-exporter, smartctl-exporter, kube-state-metrics, etc.) are scraped via ServiceMonitor/PodMonitor. `prometheus.spec.additionalScrapeConfigs` is empty; the openwrt job is live `up=1`.
- [observation] Execution record: [[prometheus-scrapeconfig-extraction]] (progress, done). The NAS exporters (`nas-smartctl` :9633, `nas-node` :9100) are split into [[nas-host-exporters]] (planned) — out of scope for the convention item.

## Update — 2026-08-01: NAS host exporters live (nas-smartctl, nas-node) + ATA alert group

Supersedes the "NAS exporters are planned / out of scope" line in the ScrapeConfig-convention update above.

- [observation] Two Debian-packaged exporters now run on the OMV NAS host: prometheus-smartctl-exporter 0.14.0-2~bpo13+1 (trixie-backports, :9633) and prometheus-node-exporter 1.9.0-1+b4 (:9100). Installed imperatively; NOT yet codified in Ansible (just omv install still points at a provision/openmediavault/playbooks/site.yml that does not exist).
- [observation] External scrape inventory is now ScrapeConfig/openwrt (${ROUTER_IP}:9100), ScrapeConfig/nas-smartctl (${NAS_IP}:9633), ScrapeConfig/nas-node (${NAS_IP}:9100), plus the blackbox Probe CRs devices (icmp nas.lan) and nfs (tcp/2049 nas.lan). Both NAS jobs relabel instance to nas and drop ^go_.*.
- [observation] The kube-prometheus-stack-prometheus CiliumNetworkPolicy carries a second LAN egress entry: 192.168.1.10/32 on ports 9633 + 9100, alongside the existing 192.168.1.1/32:9100 openwrt grant. AD-023 V3 dropped LAN from the baseline, so each external scrape needs its own grant.
- [observation] smartctl-exporter/app/prometheusrule.yaml now holds TWO groups: the original smartctl-exporter (8 NVMe alerts) and smartctl-exporter-ata (7 alerts scoped job="nas-smartctl"). The two NVMe temperature alerts carry job!="nas-smartctl" so identically named metrics from the two exporters cannot cross-fire. 15 rules total, promtool-tested via just k8s test-prom-rules.
- [observation] The ATA temperature thresholds are 50/55 C, not the NVMe 70/80 — the drive publishes op_limit_max=55, its measured lifetime max is 50, and the host smartd config already uses -W 0,50,55.
- [correction] smartctl_exporter v0.14.0 emits only temperature_type="current" for the NAS SATA disk, NOT one series per temperature JSON key as a source reading had suggested. The temperature_type="current" matcher is kept as a forward guard, not because sibling types exist today.
- [gap] No Grafana panel anywhere renders the ATA attributes (Reallocated_Sector_Ct, Current_Pending_Sector, Offline_Uncorrectable, UDMA_CRC_Error_Count, Helium_Condition) the new alerts are built on. Dashboard 22604 is NVMe/SSD-centric: its temperature, lifetime and health panels work for the NAS disk, its Media Errors, Critical Warnings, Total Data Written and Wear Leveling panels do not. Deferred rather than introducing a self-authored dashboard JSON convention — the repo has no precedent for one.

See [[nas-host-exporters]] (progress) for the execution log and live verification.

## Update 2026-08-03 — staleness re-verification (the audit closes on the note that opened it)

This note is where the `area-reference-staleness-audit` roadmap item came from: on 2026-08-01 it was
caught claiming FOUR workloads while `kustomization.yaml` listed EIGHT. Its `verified_at` was bumped
to 2026-08-01 and dated update sections were appended.

**The original defect was still there.** The frontmatter `summary` still said "splits into four
workloads" today, and `verified_against` still listed two files (`grafana/app/helmrelease.yaml`,
`grafana/app/externalsecret.yaml`) that were DELETED in the 2026-07-10 grafana-operator migration.
Verdict on arrival: MAJOR-DRIFT — 8 wrong, 3 obsolete, 3 incomplete.

- [finding] **`verified_at` is only as good as what was actually re-read.** The 2026-08-01 pass
  appended narrative and bumped the date without reconciling the frontmatter or the Claims section.
  So a fresh `verified_at` is NOT proof a note is correct — which undercuts the roadmap item's own
  premise that `verified_at` is the reliable staleness signal. It is a signal about EFFORT, not
  about CORRECTNESS.
- [correction] Eight workloads (eleven Flux Kustomizations — grafana, victoria-logs and
  silence-operator each define two). Missing everywhere in the note: blackbox-exporter,
  smartctl-exporter, prometheus-adapter, silence-operator.
- [correction] Grafana is **operator-managed** (grafana-operator + a `Grafana` CR), not a standalone
  chart. Its datasources are Prometheus + **Alertmanager** — there is NO VictoriaLogs datasource
  (logs stay in the vmui). The kiwigrid sidecars are gone, so "sidecar dashboard discovery" is wrong
  too; dashboards are declarative `GrafanaDashboard` CRs.
- [correction] **Grafana is `envoy-internal` ONLY**, not "both gateways" — decision D6 override,
  LAN-only permanently, rationale recorded as a comment in the HTTPRoute. The note asserted public
  exposure for the cluster's admin dashboard in three separate places.
- [correction] "PrometheusRules/ServiceMonitors are NOT centralized here" is no longer true: three
  PrometheusRules (oomkilled, hubble-policy-deny, dns-exfil) and three ScrapeConfigs (openwrt,
  nas-node, nas-smartctl) live under `kube-prometheus-stack/app/`.
- [correction] The enabled `defaultRules` set is WIDER than the "minified" description: general,
  node, nodeExporterAlerting, nodeExporterRecording, kubernetesResources, kubernetesStorage,
  k8sPodOwner and k8sContainerMemoryCache are on as well.
- [correction] Watchdog no longer goes to `blackhole` — it routes to a `heartbeat` webhook receiver,
  i.e. the dead-man's switch that the note listed as an open follow-up actually exists. All three of
  that section's "open follow-ups" are done.
- [correction] The alertmanager east-west CNP now admits THREE sources on :9093 (flux
  notification-controller, grafana, silence-operator), not one.
- [correction] Stale label names (`ingress.home.arpa/gateways`, `ingress.home.arpa/prometheus`) in
  the alertmanager and victoria-logs sections — both were renamed by the per-gateway CCNP split to
  `allow-gateway-internal` / `allow-prometheus` (see the networking area audit).
- [correction] prometheus-adapter chart is 5.3.0 (was recorded as 4.12.0); the silence-operator
  registry is `gsoci.azurecr.io` — the note had a typo (`gsci`), which would break a copy-paste.
- [correction] blackbox-exporter has THREE Probe CRs, not two — `idm` (http_2xx) was added — plus a
  `BlackboxTLSCertExpiringSoon` alert.


## Update — 2026-08-06: prometheus-pushgateway (push metrics for blocklist-import freshness)

The ninth observability workload (added in #4129, predates this update). The Summary, frontmatter and inventory [claim] above now reflect NINE; the Components list still predates this workload — this section records the app's specifics.

- [observation] **prometheus-pushgateway** (`kubernetes/apps/observability/prometheus-pushgateway/`): chart `oci://ghcr.io/prometheus-community/charts/prometheus-pushgateway` 3.7.0 from a per-app OCIRepository (app/ocirepository.yaml:13-14). dependsOn kube-prometheus-stack (the ServiceMonitor CRD lives there — ks.yaml:11-13).
- [observation] **StatefulSet + 1Gi PVC** (`democratic-csi-local-hostpath`) via `runAsStatefulSet: true` + `persistentVolume.enabled` (app/helmrelease.yaml:13-20). Rationale: without persistence a pod restart blanks the pushed `blocklist_import_source_status` series and false-fires `CrowdSecBlocklistImportMetricsAbsent` (comment at helmrelease.yaml:14-15).
- [observation] **ServiceMonitor** in the release namespace `observability` with `honorLabels: true` (app/helmrelease.yaml:45-53). The chart defaults `serviceMonitor.namespace` to `monitoring`, which does not exist here — a Helm upgrade would fail without the override. `honorLabels` preserves the pushed `job="crowdsec-blocklist-import"` label so the `CrowdSecBlocklistImport*` PrometheusRule selectors match; without it Prometheus overwrites `job` with the scrape target's and the alerts never fire.
- [observation] **Consumer**: the `crowdsec-blocklist-import` CronJob pushes per-source freshness metrics (`blocklist_import_source_status`) to `http://prometheus-pushgateway.observability.svc.cluster.local:9091` (kubernetes/apps/crowdsec/crowdsec-blocklist-import/app/helmrelease.yaml:89).
- [observation] **CNP** (app/ciliumnetworkpolicy.yaml): ingress default-deny with one allow — push from the crowdsec-namespace `crowdsec-blocklist-import` pod on :9091 (`fromEndpoints` matching `k8s:io.kubernetes.pod.namespace: crowdsec` + `app.kubernetes.io/name: crowdsec-blocklist-import`). The Prometheus scrape ingress is NOT this CNP — it comes from the clusterwide `ingress-from-prometheus` CCNP via the `ingress.home.arpa/allow-prometheus` pod label (helmrelease.yaml:24-25), so the push from crowdsec needs its own allow here.
- [observation] **Name-label caveat** (cross-reference the [[k8s-workloads]] CNP label-selector convention): this is a non-app-template chart, so the pod `app.kubernetes.io/name` label is the CHART name `prometheus-pushgateway`, not the release name — a release rename or `fullnameOverride` change does NOT move it. The app CNP endpointSelector (ciliumnetworkpolicy.yaml:14) matches `app.kubernetes.io/name: prometheus-pushgateway`, which equals both the chart name and (since the #4132 rename) the release name.


## Update — 2026-08-06: promtool unit tests are a repo-wide convention

- [observation] promtool unit tests are no longer smartctl-only. Every hand-written PrometheusRule is
  paired with a `<basename>_test.yaml` beside it (11 rule files, 35 alerts + 1 recording rule), run by
  `just k8s test-prom-rules`, which executes promtool in a temp dir and writes nothing under
  `kubernetes/`. The bar per alert and the reasoning behind it live in the ADR
  `docs/decisions/promtool-unit-test-bar`; the editor-facing convention is in `kubernetes/CLAUDE.md`.
  A `_test.yaml` is a test fixture and must never appear in a `kustomization.yaml`.

- relates_to [[prometheusrule-unit-test-coverage]]
## Update — 2026-08-18: Prometheus TSDB growth-trend fix (hubble metric drop + PVC recreate)

Resolved the `PrometheusTSDBGrowthTrend` alert (TSDB predicted to exceed 90% of retentionSize within 7d).

- [observation] **Root cause was high-cardinality orphan metrics, not storage.** Top series by cardinality: `hubble_port_distribution_total` (2793 series), `controller_runtime_reconcile_time_seconds_bucket` (779), the envoy-proxy job (10 820 samples) and the hubble job (3353). Total ~63 282 series across 54 scrape targets.
- [observation] **Usage audit**: only `hubble_port_distribution_total` was an orphan — not referenced by any Grafana dashboard or PrometheusRule (the `HubblePolicyDeny` alert uses `hubble_drop_total`, not this metric). The other high-cardinality metrics feed live dashboards/alerts and were kept.
- [change] **Dropped `hubble_port_distribution_total`** via a new `metricRelabelings` block on the hubble `serviceMonitor` in `kubernetes/apps/kube-system/cilium/app/helmrelease.yaml` (mirrors the existing cilium-agent/operator "drop unconsumed" pattern at lines 88-92 / 104-108). Verified live: the metric is absent from Prometheus after the cilium reconcile.
- [change] **Bumped retention 7d/4500MB/5Gi -> 7d/18GB/20Gi** in `kube-prometheus-stack/app/helmrelease.yaml:543-560` (90% of PVC, ~2Gi headroom).
- [finding] **The PVC could NOT be dynamically expanded**: `democratic-csi-local-hostpath` has `allowVolumeExpansion: false`, and StatefulSet `volumeClaimTemplates` do not resize existing PVCs (Kubernetes immutability). The first bump (commit 9bbd02d1e, 9GB/10Gi) left the live PVC at 5Gi while retentionSize became 9GB — a regression where size-based retention was effectively disabled (9GB > 5Gi PVC). Caught by live verify (verify-don't-trust), not by the manifest check.
- [change] **Recreated the PVC at 20Gi** (commit 73430fe77): scaled the `Prometheus` CR replicas 1->0 (operator-managed StatefulSet), deleted the 5Gi PVC, scaled back to 1 -> operator created a fresh 20Gi PVC. Data loss accepted (no VolSync ReplicationSource on the Prometheus PVC; ~7d metrics history gone, the TSDB repopulates). Verified live: PVC capacity 20Gi, pod 2/2 Running, the `--storage.tsdb.retention.size=18GB` arg present, Flux HR resumed (not left suspended).
- [note] local-hostpath is a directory bind-mount with no per-volume quota (capacity is metadata, not enforced), so the earlier 9GB/5Gi state would technically have functioned — but the recreate makes the live claim match the desired state and restores the size-retention safety net (18GB < 20Gi).
- [follow-up] The Prometheus PVC has no VolSync backup — acceptable for a 7d metrics store, but if long retention history becomes important, add a ReplicationSource.

## Update — 2026-11-14: PrometheusTSDBGrowthTrend restart false-positive fixed

- [finding] The alert fired repeatedly while the TSDB was flat (~1.92 GB of 17.4 GB threshold). Root cause: `max by (job) (predict_linear(...[3d], 7d))` regressed PER INSTANCE; every Prometheus pod restart opens a new `instance` series. A 15-min pod (10.244.0.56, 2026-11-12 22:53–23:07) persisted a block (+28 MB) and its 15-sample regression predicted ~35 GB; `max` selected exactly that garbage value, and it stayed in the [3d] window for 3 days. The old rule comment ("max by (job) scopes away a stale churned-pod-IP series") was wrong — max picks it.
- [change] Expr is now `predict_linear(max by (job) (prometheus_tsdb_storage_blocks_bytes)[3d:5m], 7d) > 0.9 * max by (job) (prometheus_tsdb_retention_limit_bytes)` — aggregate to the job first, regress the merged series via a subquery (commit 7bb5f8dd9, kube-prometheus-stack/app/prometheusrules/tsdb-growth.yaml).
- [rejected] Per-instance minimum-sample guard (blind ~1d after every restart, more complex); `min by (job)` (can mask real growth).
- [evidence] TDD: new promtool case (h) restart artifact failed against the old rule, passes on the new; case (i) real growth continuing across a restart still fires. Full suite 16/16 green. 7-day live backtest: old peak 35.3 GB, new peak 4.46 GB vs 17.4 GB threshold.
- [evidence] Live 2026-11-14: Flux applied 7bb5f8dd, rule health ok, state inactive, ALERTS empty.
- [note] PrometheusTSDBSpike left unchanged: delta() does not extrapolate a short series to the 1h window edges and a restart-persist step (~28 MB) is far below 100 MB.
- [gotcha] `just k8s test-prom-rules` fails inside the Claude Bash sandbox (mktemp lands in /var/folders: Operation not permitted); run it, and `git commit` (pre-commit hook), unsandboxed.

## Update — 2026-11-17: grafana route refuses local credentials
- [observation] [security] `kubernetes/apps/observability/grafana/instance/httproute.yaml` sends any `Authorization: Basic` request and `POST /login` to `HTTPRouteFilter/grafana-deny-403` (commit 4a9d88fe6). Before, HTTP Basic on the API evaluated the provisioning admin credential from the LAN. The grafana-operator uses the in-cluster Service, so dashboards/datasources keep syncing (verified); OIDC login (`/login/generic_oauth`) is unaffected. Context: [[route-auth-coverage-guard]].

## Update — 2026-11-17: VictoriaLogs datasource in Grafana (D13 superseded)

Implements [[grafana-victorialogs-datasource]]; supersedes D13 of [[grafana-operator-migration]].

- [decision] Plugin `victoriametrics-logs-datasource` is installed by Grafana's own **async** preinstall (`plugins.preinstall` in the Grafana CR), NOT by the operator's `GrafanaDatasource.spec.plugins`. Reason (source-verified, grafana v13.0.1 + grafana-operator v5.25.0): the operator only sets `GF_INSTALL_PLUGINS`; Grafana 12+ migrates that into `preinstall_sync`, whose failure halts startup (`installPlugins(..., failOnErr=true)`), and the `GF_INSTALL_PLUGINS_FORCE` path runs `grafana cli` under `set -e` in run.sh — both make grafana.com a hard startup dependency. Async failure only logs and leaves log panels empty.
- [fact] `preinstall_disabled: true` would suppress ALL preinstall (including a migrated `GF_INSTALL_PLUGINS`), so it is removed; the default apps (lokiexplore, pyroscope, exploretraces, metricsdrilldown, elasticsearch, plus advisor/pathfinder) are blocked via `disable_plugins`. `grafanaAdvisor=true` is live in 13.0.1, so the advisor entry is needed.
- [fact] Version pin: grafana ks `postBuild.substitute.VL_PLUGIN_VERSION` with a `# renovate: datasource=github-releases depName=VictoriaMetrics/victorialogs-datasource` annotation; `.renovate/overrides.json5` strips the tag `v` prefix (`extractVersion`). Automerge off.
- [fact] `public_key_retrieval_disabled: true` kept: the plugin's Grafana signature verified with the bundled key (no signature error, 2026-11-17).
- [fact] CNP grafana egress: grafana.com + storage.googleapis.com :443 and victoria-logs-single :9428; CNP victoria-logs ingress from grafana :9428. Hubble 2026-11-17 19:23–19:27: zero DROPPED for either side.
- [verified] 2026-11-17: plugin 0.34.0 installed in ~7 s after pod start; datasource health "Data source is working"; LogsQL through Grafana returns data.
- [guardrail] Grafana role mapping is infra_admins → Admin, everyone else → None. The datasource exposes ALL cluster logs to any Grafana user, so a future Viewer/Editor role would widen log access beyond the vmui ACL — do not add one without re-gating logs.
- [guardrail] VictoriaLogs has no auth; the grafana → :9428 allow is read+write in principle (/insert shares the port), same as crowdsec's allow.
- [checklist] Grafana major/minor bumps now need a log-panel smoke check (geo-gate "Denied requests (log)" row).
- [observation] After any Grafana pod restart the operator re-provisions datasources only at the next resync (≤10 min, default resyncPeriod): for that window Grafana has **no datasources at all** (measured 2026-11-17, 20:07 → 20:16). Pre-existing behaviour of the stateless instance, not caused by this change — follow-up candidate (shorter `resyncPeriod` on the datasource CRs).

## Update — 2026-11-18: node CPU temperature alerts

- [finding] node-exporter scraped the `coretemp` hwmon sensors (`node_hwmon_temp_celsius`, package + 8 cores on k8s-cp0) but no rule watched them; NVMe temperatures were already covered by `SmartctlTempHigh/Critical`. 14-day CPU peak: 74 C. Sensor thresholds: max 80 C, crit 100 C (Tjmax).
- [change] New `kube-prometheus-stack/app/prometheusrules/node-temperature.yaml` (+ `node-temperature_test.yaml`, listed in the subtree kustomization) — commits a1d45547d, 1378e0cdc:
  - `NodeCPUTemperatureHigh` (warning): hottest `coretemp` sensor `>=` its own `node_hwmon_temp_max_celsius` (matched `on (instance, chip, sensor)`), `for: 15m`.
  - `NodeCPUTemperatureCritical` (critical): hottest `coretemp` sensor `>= 90` (fixed, human decision), `for: 1m` — the sensor crit (100 C) is where the CPU already throttles, too late to page.
  - Both aggregate `max by (instance)`, so one alert per node, `$value` = hottest sensor.
- [evidence] Live 2026-11-18: promtool suite green; both rules loaded with health ok, state inactive; the High join was checked on live data with a lowered threshold (one series, 54 C).
- [observation] Node-level coverage after this change: Watchdog heartbeat (node down), NodeSystemSaturation, NodeCPUHighUsage, NodeMemoryHighUtilization, OOMKilled, NodeFilesystem*, Smartctl*, NodeDiskIOSaturation, TargetDown, and now CPU temperature. `kubelet`/`kubernetesSystem` default groups stay off (no KubeNodeNotReady/KubeNodePressure) — accepted on one node.
- [observation] Alertmanager routes every alert except Watchdog/InfoInhibitor to pushover (root receiver), so info-severity alerts (CPUThrottlingHigh, NodeCPUHighUsage) also notify; firing alerts repeat every 12h (`repeatInterval`).
- [gotcha] An alert latched by `keep_firing_for` keeps its OLD annotation text after a rule edit: during the latch the expr returns nothing, so annotations are not re-templated. Seen 2026-11-16..18 with CrowdSecDecisionBudgetNearCap still quoting the 75000 cap after it was raised to 150000; each 12h repeat looked like a new alert.

## Update — 2026-11-23: log-based alerting (vmalert-logs) + WAF hit alert

- [component] `vmalert-logs` (`kubernetes/apps/observability/vmalert-logs/`): chart `victoria-metrics-alert` 0.54.0 (OCIRepository, Renovate-tracked), vmalert v1.157.0 in vlogs mode. `-datasource.url=victoria-logs-server:9428`, `-notifier.url=alertmanager-operated:9093`, `-external.label=source=vmalert-logs`, `-configCheckInterval=1m`. No remote write/state restore (stateless).
- [fact] Rules live in `app/rules/pocket-id.yaml`, rendered into ConfigMap `vmalert-logs-rules` by kustomize (Flux substitution disabled); a bad reload keeps the previous rules.
- [convention] Every vlogs rule carries its own `_time` window wider than the 1m group interval (5m default). With an explicit `_time` vmalert sends only `time` (no start/end), so late-ingested lines are still seen by a later evaluation. Measured: collector ingestion lag exceeded 1 min on 2026-11-23 — a plain interval window drops events permanently.
- [convention] A no-`by` `stats count()` returns one zero row on no match, so a "silent stream" rule is `| stats count() as logs | filter logs:=0`; `stats by (...)` returns rows only for matching groups.
- [security] CNP: vmalert-logs is custom-egress (VictoriaLogs :9428 + Alertmanager :9093 only); victoria-logs and the alertmanager CNP gained an ingress rule for it (pod labels `app.kubernetes.io/name=victoria-metrics-alert`, `instance=vmalert-logs`).
- [alert] Self-monitoring PrometheusRule (`vmalert-logs/app/prometheusrule.yaml`, promtool-tested): `VMAlertLogsDown`, `VMAlertLogsRuleErrors`, `VMAlertLogsNotifierErrors` (critical), `VMAlertLogsConfigReloadFailed` (warning). vmalert cannot report its own blindness; these are the guard.
- [alert] `CrowdSecWAFRuleHit` (critical, `crowdsec/crowdsec/app/prometheusrule.yaml`): `increase(cs_appsec_rule_hits[15m])` OR a new-series branch (`unless … offset 15m`, gated by `up offset 15m` against Prometheus gaps), grouped by `rule_name, type`. Live-verified: a LAN `/.env` probe fired it via the new-series branch.
- [pitfall] A Prometheus counter series born with its first value has no prior sample, so `increase()` returns 0 on the first event. Event-counter alerts need a new-series branch (precedent: `CrowdSecWAFRuleHit`).
- Closes the "out of scope: vmalert" note of [[grafana-victorialogs-datasource]]. Detail: [[security-event-alerting]].

## Update — 2026-12-06: grafana published on envoy-external

- [decision] mon.${PUBLIC_DOMAIN} is public. The HTTPRoute attaches to `envoy-external` and `envoy-internal` (https), and the D6 "LAN-only permanently" override and its HTTPRoute comment are removed (commit c94fb8ff8). Context: [[cloudflare-tunnel-to-towonel]] (2026-12-06 update) and [[iam]] §7.
- [fact] The public path runs through the towonel edge to `envoy-external` and the `envoy-external-edge` SecurityPolicy (HU-only geo gate, CrowdSec bouncer + AppSec WAF, per-client rate limit). Identity is Grafana's native OIDC (Pocket ID, infra_admins → Admin, `role_attribute_strict`). There is no gateway-oidc gate, so it does not double-gate the login.
- [fact] Route deny list (`HTTPRouteFilter/grafana-deny-403`, kubernetes/apps/observability/grafana/instance/httproute.yaml): `Authorization: Basic` on any path; `POST /login/?`; `/api/user/(signup|invite/complete|password/(send-reset-email|reset))(/.*)?`; PathPrefix `/metrics` (the ServiceMonitor scrapes the Service). The regexes also match a trailing slash because Grafana's router trims it (pkg/web/tree.go). Pocket ID client `grafana` declares `framework: go` + `local_auth_deny`, and lint.sh R8 checks the deny filters against that framework's path spellings (commit 54c7e1a0a).
- [fact] Hardening in the Grafana CR (grafana.yaml): `public_dashboards.enabled: "false"`, `snapshots.enabled: "false"`, `security.cookie_secure: "true"`; pod label `ingress.home.arpa/allow-gateway-external: "true"`, so the CCNP admits envoy-external ingress.
- [verified] 2026-12-06 via the edge: `/login` 200; `/login/generic_oauth` 302 to idm (PKCE S256); unauthenticated API 401; POST `/login`, `/login/`, `//login`, `?x=1` all 403; Basic auth 403; signup/invite/reset 403; `/metrics` 403; snapshots disabled. Grafana logs the real client IP (PROXY v2). check-host.net: 11 foreign nodes got 403 `rbac_access_denied_matched_policy[DENY]` (geo gate).
- [guardrail] The provisioning admin is a local password account the operator uses through the in-cluster Service. It must never become reachable through the route, so keep the Basic/POST-login denies when touching the HTTPRoute. The 2026-11-17 guardrail still holds: no Viewer/Editor role without re-gating logs, which matters more now that the route is public.

## Update — 2026-12-06: vmalert-logs loads one rules file per source + RecyclarrSyncError

- [fact] `extraArgs.rule: /config/*.yaml` replaces the chart's single `--rule=/config/alert-rules.yaml`
  (chart `vmalert.args` mergeOverwrites extraArgs). The ConfigMap is mounted as a directory (no
  subPath), so each source keeps its own key: `alert-rules.yaml` (= `rules/pocket-id.yaml`) and
  `recyclarr.yaml` (= `rules/recyclarr.yaml`). Add a new source as a new key; a duplicate group name
  across files would fail the reload (`VMAlertLogsConfigReloadFailed`).
- [alert] `RecyclarrSyncError` (warning): `_time:10m` recyclarr pod lines matching
  `^\[[^]]+ ERR\] `, `rename kubernetes.pod_name as pod | stats by (pod)`. Reason: recyclarr v9 exits 0
  on a partial sync, so `KubeJobFailed` misses it. Query verified against the 2026-12-01..05 failures.
- [pitfall] A dotted field used as a stats group (`kubernetes.pod_name`) cannot be referenced as
  `{{ $labels.kubernetes.pod_name }}` — Go template parses it as nested access. Rename it first.
- Detail: [[arr-config-sync]] (2026-12-06 update).

## Update — 2026-12-06: grafana moved to mon.${PUBLIC_DOMAIN}

- [decision] The Grafana hostname is `mon.${PUBLIC_DOMAIN}`, not `grafana.`: a public subdomain should not name the software behind it (commit b306302b7). Changed: HTTPRoute hostname, `server.root_url` in grafana.yaml, `subdomain` in provision/pocket-id/clients.yaml.
- [fact] The external gateway serves the `*.${PUBLIC_DOMAIN}` wildcard certificate, so neither name appears in CT logs; only the DNS record exposes the hostname.
- [verified] 2026-12-06, live: HTTPRoute hostname mon.*, Flux at b306302b; /login/generic_oauth 302 to idm with client_id=grafana, PKCE S256 and redirect_uri on mon.

## Update — 2026-12-08: Grafana 24-hour date formats

- [fact] `grafana.ini` no longer sets `date_formats.use_browser_locale: true` (commit 0c8578fc5). It rendered timestamps in the browser locale (12-hour AM/PM on en-US); Grafana's defaults are ISO 24-hour (`YYYY-MM-DD HH:mm:ss`).

## Update — 2026-12-10: Hubble policy-drop flow log + HubblePolicyDeny fixes

- [claim] "Cilium exports every DROPPED/POLICY_DENIED flow as JSON on cilium-agent stdout; vlagent ships it to VictoriaLogs (14d), parsed into flow.* fields (flow.source.pod_name, flow.IP.destination, flow.l4.TCP|UDP.destination_port, flow.traffic_direction)" (evidence: repo + live end-to-end test, ref: kube-system/cilium/app/helmrelease.yaml hubble.export.static, be2ccf026, verified: 2026-12-10)
- [fact] Query: `{kubernetes.container_name="cilium-agent"} flow.verdict:=DROPPED`. The HubblePolicyDeny description carries this query pre-filled with the flow's source and destination IP, plus the drop count. The relay ring buffer holds only ~20 s, so the flow log is the only source of the port after the fact.
- [fact] flow.egress_denied_by / ingress_denied_by stay empty for default-deny drops (the usual case); they are filled only by explicit deny rules.
- [fact] The towonel iroh probe noise (towonel-agent UDP to 10/8) is denied at the exporter, mirroring the recording-rule exclusion; without it the log would take ~150k lines/day (see [[networking]]).
- [claim] "hubble_policy_denied_increase5m counts a series younger than 5m with its full value, so a short-lived pod's first drops page" (evidence: repo + promtool + back-test on live data where the old rule yielded nothing for 30 drops, ref: prometheusrules/hubble-policy-deny.yaml, 7e1d0f014, verified: 2026-12-10)
- [fact] Exclusions (qbittorrent ICMP ingress, towonel-agent UDP to 10/8) match on series existence, not on increase(), so they also hold for a brand-new series; the towonel exclusion no longer requires an empty destination_pod, which had paged twice when an edge candidate IP collided with a volsync mover's pod IP (05dafc88a).
- [gap] A pod whose drops appear and vanish within one scrape (60s) leaves no metric; only the flow log records it.

## Update — 2026-12-13: vmalert-logs jellyfin rules

- [change] `vmalert-logs/app/rules/jellyfin.yaml` (7094746b1), ConfigMap key `jellyfin.yaml`: `JellyfinEdgeDenyBypass` (critical — a path the external media route denies reached Jellyfin, detected as `upstream_host` set, since local replies log none), `JellyfinRemoteSignIn` (warning — 2xx on Quick Connect redemption/approval), `JellyfinLoginRateLimited` (warning — any 429 on the media host). All over the envoy-external access log; idle until the external media route exists ([[jellyfin-family-access]] Phase 3).
- [fact] Validation without Docker: pipe the rules file into the running pod, `kubectl exec -i … -c vmalert -- /vmalert-prod -rule=/dev/stdin -rule.defaultRuleType=vlogs -dryRun` (the pod filesystem is read-only; a broken template makes it exit fatal). LogsQL exprs were run against VictoriaLogs directly.
- [fact] Client IP from `downstream_remote_address` for both families: `extract_regexp "^\\[?(?P<ip>[^\\]]*?)\\]?:[0-9]+$"` (IPv6 is logged as `[addr]:port`).

## Update — 2026-12-17: jellyfin rules live

- [change] `JellyfinEdgeDenyBypass` follows the narrowed deny set (b69a9ee1a): `clientlog` dropped, `system/configuration.*` checked for POST only. Parsed with `/vmalert-prod -rule=/dev/stdin -dryRun` in the pod; the expr returns nothing over 2h of VictoriaLogs ([[jellyfin-family-access]]).
- [verified] `JellyfinLoginRateLimited` fired live at 2026-12-17 00:07 from a 429 burst through the public path. `JellyfinEdgeDenyBypass` fired live at 08:22 the same day (temporary match on `/System/Info/Public`, reverted in `a5c3bee0a`; Alertmanager routed it to the `pushover` receiver). `JellyfinRemoteSignIn` is not replayed live yet.
- [observation] [verify-status] verified_at deliberately NOT bumped; only the jellyfin rule claims were verified 2026-12-17.

## Update — 2026-12-27: grafana-operator held at 5.25.0 by a Renovate rule

- [observation] grafana-operator 5.26.0 restarts Grafana every few hours: it derives the plugin env var from `status.version` and clears that field whenever Grafana is unreachable, so each restart flips `GF_INSTALL_PLUGINS` <-> `GF_PLUGINS_PREINSTALL_SYNC` and rolls the deployment again (grafana-operator#3058; fix #3064 merged 2026-11-25, unreleased as of 2026-12-27). Live evidence: 11 ReplicaSets alternating the two env names, deployment at revision 350.
- [drift] The first hold (a70df4075, 2026-12-20) was only a comment on the OCIRepository tag; Renovate re-applied 5.26.0 on 2026-12-25 (#4980, automerge) and the restarts resumed. Since the HubblePolicyDeny stale-peer exclusion (2026-12-26) these restarts no longer page — the deny alert was their only signal.
- [change] 3794bb119: OCIRepository tag back to 5.25.0 plus a packageRule in `.renovate/overrides.json5` with `allowedVersions: "!/^v?5\\.26\\.0$/"` — skips exactly 5.26.0, so the release carrying #3064 gets a normal PR and no manual unhold is needed.
- [evidence] After the reconcile: operator image v5.25.0, grafana-deployment settled at revision 353 and held it for 5 min, operator log 0 errors.
- [action] When the next grafana-operator release lands, confirm its notes include #3064 before merging; then the packageRule can go.

## Update - 2026-12-29: AD-029 policy cleanup in observability

- [change] observability is under ingress-default-deny; Prometheus, victoria-logs and vmalert-logs lost their explicit host/kube-apiserver probe rules (host-to-pod needs none), and the ingress-only vmalert-logs CNP was deleted. grafana-operator and silence-operator reach the apiserver through to-apiserver (6443) only. Labels and legend: [[networking]] "Label legend (AD-029)"; older Update sections use the AD-023 names.
- [method] HubblePolicyDeny triage under AD-029: [[networking]] "Label legend (AD-029)", the [method] line.

## Update - 2026-12-30: Talos kernel log in VictoriaLogs + kernel storage alerts

- [component] The victoria-logs-collector file collector reads /var/log/kernel.log (Talos kmsg lines plus [talos] machined lines, plain text) into the stream `{file="/var/log/kernel.log", hostname=<node>}`; hostname comes from the kubelet's $(NODE_NAME) expansion, vlagent's own hostname field (the pod name) is stored as collector_pod; kernel.log.1 is not read (69b876e0b) ([[talos-kernel-log-to-victorialogs]])
- [fact] Plain-text lines carry no parsed time: _time is the read time, about 10 s after the kernel timestamp (measured 2026-12-30)
- [alert] vmalert-logs group talos-kernel (`rules/talos-kernel.yaml`, 46f063981): critical KernelNVMeControllerFailure, KernelBlockIOError, KernelXFSError, KernelPCIeUncorrectedError; warning KernelNVMeIOTimeout, KernelPCIeCorrectedError, KernelLogSilent (no kernel.log line for 1h; the node writes one at least every 15 min)
- [convention] A log rule over a plain-text source must filter on the timestamp embedded in the line, not on _time alone: `extract "[<ktime>]: " | math round((now() - ktime) / 1e9) as age_s | filter age_s:<900`. Without it a re-read of the file (first start, lost checkpoint) re-fires old errors. Verified live 2026-12-30: a re-read 2026-12-24 AER line inside the 5m window left KernelPCIeCorrectedError inactive
- [convention] Kernel patterns are anchored to `^kern: +[a-z]+: \[...\]: ` and the kernel's own format strings: plain `AER:` matches the boot line "AER: enabled with IRQ" and plain `timeout` matches the Talos dns-resolve-cache warnings in the same file
- [limit] An OS-disk (PC801) death is not recorded: kernel.log, the collector and VictoriaLogs all depend on that disk; only `talosctl dmesg` before a reboot captures it ([[pc801-nvme-controller-hang]]). A kernel line ingested more than 15 min late is searchable but does not page
- [gotcha] victoria-logs-collector chart 0.3.12 renders an empty-string extraArgs value as a bare positional argument (no `--`), which breaks the vlagent command line; never set a flag to "" through extraArgs

## Update - 2026-12-30: vlagent checkpoints persist on a PVC

- [observation] victoria-logs-collector tmpDataPath /vlagent-data (kubernetes + file checkpoints, remote-write persistent queue) is the PVC victoria-logs-collector-data (democratic-csi-local-hostpath, RWO, 1Gi, PC711 data disk), set through the chart's `persistence.volume.persistentVolumeClaim`; it was an emptyDir, so every pod re-create re-read every container log still on disk (collector/pvc.yaml, collector/helmrelease.yaml, b1358c9c0)
- [observation] Rootless baseline unchanged: uid 10001, fsGroup 10001 with OnRootMismatch makes the claim writable (CSIDriver fsGroupPolicy File); no hostPath, no init container
- [observation] Not backed up (no components/volsync); the collector Kustomization dependsOn democratic-csi
- [verified] A pod re-create resumes from the checkpoints: 0 duplicate groups around the 2026-12-30 21:07Z re-create, kernel.log not re-read
- [gotcha] Single-node ceiling: one RWO claim serves the whole DaemonSet (debt comment in pvc.yaml); a pod on a second node would stay Pending
- relates_to [[vlagent-persistent-checkpoint]]

## Update - 2027-01-02: SMART drive identity is model + serial; smartctl dashboard vendored

- [convention] Smartctl alerts are keyed by job + instance + model_name + serial_number, joined from the smartctl_device info series; `device` and `pod` are not alert labels. Kernel enumeration swaps nvme0 and nvme1 between boots and the exporter pod name changes, so either one re-opened alerts and named the wrong drive (dbd5c3b16, [[smartctl-swap-proof-identity]])
- [convention] The join's right-hand side is "newest info series wins": `group by (job, instance, device, model_name, serial_number) (topk by (job, instance, device) (1, timestamp(smartctl_device)))`. Two overlapping exporter pods (2026-12-29) or a fast reboot without stale markers otherwise leave duplicate info series and fail the evaluation
- [component] Recording rule smartctl_ata_attribute_raw_by_serial (smartctl-exporter-ata): nas-smartctl raw Reallocated_Sector_Ct and UDMA_CRC_Error_Count per serial; the two ATA growth alerts compare it with its own 7d minimum, so a disk taking over a device name cannot fire them
- [alert] SmartctlDeviceInfoMissing (warning, 15m): a device exports smartctl_device_* metrics without an info series and would drop out of every identity-joined alert
- [component] GrafanaDashboard smartctl-exporter reads app/dashboards/smartctl-exporter.json through configMapRef (ConfigMap annotated `kustomize.toolkit.fluxcd.io/substitute: disabled`); it is grafana.com 24922 rev 1 rewritten by the jq transform recorded in [[smartctl-swap-proof-identity]]: no $disk variable, trends per drive labelled by model, the device column kept in the two current-state tables, uid unchanged (b83f381c5). Regenerate it with the transform, do not hand-edit; vendoring drops upstream revisions
- [gotcha] A range query fails as a whole when one step has duplicate series on the "one" side of a join: the upstream dashboard's unaggregated smartctl_device joins broke 11 panels for every range containing the 2026-12-29 06:06 pod overlap (measured 2027-01-02)
- [gotcha] smartctl_device_temperature also carries critical_limit_max and op_limit_max for NVMe; the upstream temperature panels took max over them and showed 85 C for both drives. Filter temperature_type="current"
- [fact] The device name of a drive is boot-dependent: the PC801 was nvme1 in August 2026 and before the 2026-12-29 incident, nvme0 since. Name drives by model in notes and queries
- relates_to [[smartctl-swap-proof-identity]]
