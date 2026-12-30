---
title: talos-kernel-log-to-victorialogs
type: roadmap
permalink: docs/progress/talos-kernel-log-to-victorialogs
topic: Forward the Talos kernel log of k8s-cp0 to VictoriaLogs through the existing
  vlagent collector and alert on kernel storage errors
status: done
priority: medium
scope: Add a fileCollector for /var/log/kernel.log to the existing victoria-logs-collector
  DaemonSet and one vmalert-logs rule group for kernel storage errors (NVMe timeout
  or reset, block I/O error, XFS error or shutdown, PCIe AER). Kernel log only; no
  new component, no Talos machine config change, no LAN listener.
rationale: The 2026-12-29 PC801 hang was visible only in the in-memory dmesg ring
  buffer. Talos persists kernel.log on the node, but nobody reads it and nothing alerts
  on it. The collector already mounts /var/log read-only with group 0, so the kernel
  log costs one flag and ~250 KB/day of ingestion. It cannot capture a total OS-disk
  death (/var/log and the whole in-cluster pipeline live on that disk), but it catches
  data-disk errors, recoverable PC801 errors, AER and other kernel trouble while the
  cluster is alive.
related_areas:
- observability
- talos-cluster
options:
- A - vlagent fileCollector on /var/log/kernel.log in the existing collector + a vmalert-logs
  LogsQL alert (chosen)
- B - Talos KmsgLogConfig (json_lines over TCP/UDP) to a new in-cluster relay in front
  of VictoriaLogs (new component, still dies with the node)
- C - KmsgLogConfig to an off-node receiver on the NAS (the only option that records
  an OS-disk death; a new service outside GitOps - rejected on cost, like the relay
  in the OpenWrt syslog item)
- D - all Talos service logs (kubelet, etcd, machined, containerd, cri) - high volume
  and noisy, out of scope
---

# talos-kernel-log-to-victorialogs

> Originally at `docs/roadmap/talos-kernel-log-to-victorialogs`. Moved to `docs/progress/` upon completion per the project's "Fully implemented roadmap items -> progress/" convention.

Follow-up of [[pc801-nvme-controller-hang]]. Plan accepted by the owner 2026-12-29, delivered 2026-12-30.

## Metadata (observation-form, schema validation)

- [topic] Talos kernel.log -> VictoriaLogs via the existing vlagent collector, plus kernel storage-error alerts
- [status] done - Phases 1-4 delivered and verified live 2026-12-30 (69b876e0b collector, 46f063981 rules)
- [priority] medium - closes the "kernel errors are seen only by luck" gap; does not cover an OS-disk death
- [created] 2026-12-29
- [effort] S - one HelmRelease flag, one rules file, one configMapGenerator line, live verification
- [area] observability (victoria-logs collector, vmalert-logs), talos-cluster (log source)

## Decisions (owner, 2026-12-29)

- [decision] D1 - option A: the existing victoria-logs-collector reads the file; no new component, no Talos config change
- [decision] D2 - kernel.log only; Talos service logs stay out
- [decision] D3 - accepted limitation: an OS-disk death is not recorded (the file, the collector and VictoriaLogs' rootfs all depend on the PC801); option C stays rejected unless that changes
- [decision] D5 - severity: critical for NVMe reset or disable, block I/O errors and XFS shutdown or corruption; warning for a corrected PCIe AER (Q1, 2026-12-29)
- [decision] D4 - rollout re-read (see gotchas): first try a LogsQL filter on the timestamp embedded in each kernel line; if LogsQL cannot do it, accept a rare re-fire and show the original kernel timestamp in the annotation. A PVC-backed checkpoint is the alternative if re-fires become a problem

- [decision] D6 - an NVMe I/O timeout without a reset alerts as warning (KernelNVMeIOTimeout); during a hang it precedes the critical reset alert (Q2, 2026-12-30)
- [decision] D7 - an uncorrectable PCIe AER alerts as critical (KernelPCIeUncorrectedError) (Q3, 2026-12-30)
- [decision] D8 - KernelLogSilent guard as warning: no kernel.log line for 1h (normal maximum gap 15 min) (Q4, 2026-12-30)
- [decision] D9 - the kubernetes-collector duplicates go to a separate roadmap item, [[vlagent-persistent-checkpoint]]; not touched here (Q5, 2026-12-30)

## Current state (verified 2026-12-29)

- [observation] Collector: DaemonSet victoria-logs-collector, image quay.io/victoriametrics/vlagent:v1.56.0 (chart victoria-logs-collector 0.3.11); args `--kubernetesCollector`, `--kubernetesCollector.includePodLabels`, msgField message,msg,log, streamFields kubernetes.container_name / pod_name / pod_namespace, timeField time,ts,timestamp, remoteWrite to victoria-logs-server :9428 native, `--tmpDataPath=/vlagent-data` (kubernetes/apps/observability/victoria-logs/collector/helmrelease.yaml)
- [observation] Collector mounts: hostPath /var/log (ro), /var/lib (ro), emptyDir at /vlagent-data; runs as uid 10001 with supplementalGroups [0]; no env vars set; `--envflag.enable` is on
- [observation] kernel.log: /var/log/kernel.log, 0640 root:root (readable through group 0), Talos rotates at ~5 MB with one `.1` backup, ~250 KB/day; SELinux on the node is enabled, permissive
- [observation] Line format: `kern: warning: [2026-12-24T18:18:47.460609528Z]: nvme ...` and `user: warning: [<RFC3339>]: [talos] ...` - plain text, facility and level first, RFC3339 UTC timestamp in brackets
- [observation] vlagent v1.56.0 file flags (from `-help` of the running image): `fileCollector.glob`, `excludeGlob`, `checkpointsPath` (default under -tmpDataPath), `streamFields` (default: the file and hostname fields), `extraFields` (JSON, injected into every line), `hostnameField` (default `hostname`), `fileField` (default `file`), `msgField`, `timeField` (JSON lines only; otherwise the read time is used), `decolorizeFields`, `ignoreFields`, `refreshInterval` (10s), `tenantID`
- [observation] Rotation: vlagent supports the create and nocreate strategies, finishes a renamed file before moving to the new one and resumes rotated files from its checkpoint after a restart; `.gz` files are not read
- [observation] VictoriaLogs retention 14d. vmalert-logs rule files live in kubernetes/apps/observability/vmalert-logs/app/rules/*.yaml and are mounted through the `vmalert-logs-rules` configMapGenerator; the PrometheusRule `vmalert-logs` already alerts on VMAlertLogsDown, RuleErrors, NotifierErrors and ConfigReloadFailed
- [observation] Alertmanager sends every non-Watchdog alert to Pushover (default receiver; critical also explicitly)

## Gotchas

- [gotcha] Plain-text lines carry no parsed time: `_time` is the read time, not the kernel timestamp
- [gotcha] The checkpoint sits in the /vlagent-data emptyDir, which is lost whenever the pod is re-created (DaemonSet rollout on a chart or image bump). The next pod re-reads the whole kernel.log with fresh `_time` values: duplicate lines in VictoriaLogs, and an old storage error inside the window would fire the alert again
- [gotcha] The first deploy reads the backlog the same way; the 2026-12-24 AER line on the PC711 is in the current files and must not page as if it were new
- [gotcha] Inside a pod the hostname is the pod name, so the default `hostname` stream field would change on every rollout; prefer a fixed node field via `fileCollector.extraFields` and set the stream fields explicitly
- [gotcha] Open check: does the kubernetes collector lose its checkpoint the same way? Pod log lines carry CRI timestamps, so their times stay right, but duplicates would be possible

## Plan (option A)

### Phase 1 - verification (no commit)

- [step] LogsQL: test against the live VictoriaLogs whether an alert query can keep only lines whose embedded timestamp is recent - extract the bracketed RFC3339 value and compare it with `_time` or with the evaluation time (math pipe, field-to-field filters)
- [step] Confirm how vlagent stores a non-JSON line (whole line into `_msg`) and that `--kubernetesCollector` and `--fileCollector.glob` run together in one process (docs or a scratch run)
- [step] Decide the stream and extra fields (`file`, a fixed node name, a `source` marker) and whether `hostnameField` is disabled
- [criterion] Each check answered in this note with the query or flag that proves it

### Phase 2 - collector commit

- [step] helmrelease.yaml `extraArgs`: `fileCollector.glob: /var/log/kernel.log` plus the stream and extra field flags chosen in Phase 1
- [step] Validation before commit: kustomize build of the collector, helm template shows the flags, pre-commit
- [criterion] After reconcile `_time:15m {file="/var/log/kernel.log"}` returns kernel lines, the ingestion rate matches ~250 KB/day, and the pod logs show no permission error

### Phase 3 - alert commit

- [step] New rules/talos-kernel.yaml (type vlogs): storage-error patterns - `nvme nvme[0-9]+: .*(timeout|reset|Disabling device)`, `I/O error, dev`, `XFS .*(error|shut down|corrupt)`, `Buffer I/O error`, PCIe `AER:` - grouped by device and message class, with the kernel timestamp in the annotation
- [step] Severity per D5: critical for NVMe reset or disable, block I/O errors and XFS shutdown or corruption; warning for a corrected AER
- [step] configMapGenerator entry in vmalert-logs/app/kustomization.yaml
- [criterion] vmalert-logs loads the group (VMAlertLogsConfigReloadFailed and RuleErrors stay silent), the query evaluates, and the same query over a 7d window finds the 2026-12-24 AER line while the alert stays quiet on the backlog
- [note] LogsQL rules cannot be promtool-tested; the vmalert-logs PrometheusRule tests are unchanged

### Phase 4 - documentation

- [step] docs/areas/observability: kernel.log as a log source, the new rule group, the OS-disk limitation
- [step] This note: execution log, then moved to docs/progress

## Phase 1 findings (2026-12-30)

Verification only, nothing committed. Scratch evidence: helm template of chart 0.3.12, a read-only copy of both kernel.log files (talosctl read), LogsQL against the live VictoriaLogs through a temporary port-forward.

### Collector and chart

- [verified] Renovate bumped the collector to chart 0.3.12 / vlagent v1.57.0 (bee2eb8aa, 2026-12-30 07:13Z); the pod was re-created at 07:14:03Z
- [verified] Chart 0.3.12 has a native `fileCollector` list value (each item renders positional `--fileCollector.*` flags) and an `env` value, so the glob needs no extraArgs
- [gotcha] An empty-string value in extraArgs (`fileCollector.hostnameField: ""`) renders as the bare positional argument `fileCollector.hostnameField` without `--`, which breaks the whole vlagent command line. The hostname field cannot be disabled through this chart
- [proposal] Fields: `fileCollector.hostnameField: collector_pod` (the pod name lands there, not a stream field), fileCollector item `extraFields: {"hostname":"%{NODE_NAME}"}` with env NODE_NAME from spec.nodeName (expanded because `--envflag.enable` is on), `fileCollector.streamFields: hostname,file`. Stream: `{hostname="k8s-cp0", file="/var/log/kernel.log"}`, the same shape as the router's `{hostname="openwrt"}`. helm template renders exactly these four flags; the %{NODE_NAME} expansion is checked after deploy

### Rollout re-read (D4)

- [verified] D4 primary path works on the live VictoriaLogs: `extract "[<ktime>]: " | math round((now() - ktime) / 1e9) as age_s | filter age_s:<900`. The math pipe parses the RFC3339 value (8- and 9-digit fractions) into Unix ns; a 2026-12-24 line gives age_s=524136 and is dropped, a fresh line gives 0 and is kept. The same works through /select/logsql/stats_query (the vmalert path) with `by (dev)` labels. No timestamp annotation fallback and no PVC checkpoint are needed for the alert
- [decision-proposal] row_min/row_max are not used for a timestamp label: they create labels, so every newer line would open a new alert instance and page again
- [verified] Open check answered: the kubernetes collector loses its checkpoint with the emptyDir too. `_time:[2026-12-30T06:00:00Z, 2026-12-30T07:13:00Z) | stats by (_stream_id, _time, _msg) count() as c | filter c:>1` = 35506 duplicate groups (71083 of 124671 lines) before the 07:14:03Z re-create, 0 in the 08:00-09:13Z control window; duplicates reach back days (2026-12-25 07-08Z: 1364 groups). Every collector pod re-create (Renovate bump, pod label change) re-ingests the container logs still on disk. Out of scope here

### kernel.log content (15 days, 2026-12-15 to 2026-12-30)

- [observation] kernel.log 2.9 MB / 21582 lines (since 2026-12-18), kernel.log.1 5.2 MB / 31442 lines; 37524 `user: warning` lines (Talos [talos] messages, mostly dns-resolve-cache), 13640 kern info, 895 kern warning, 323 kern notice, 131 kern err (memory-cgroup OOM kills and one kvm_amd line), plus kmsg continuation lines (` SUBSYSTEM=`, ` DEVICE=`)
- [observation] The level is space-padded (`kern:    info:`, `kern:  notice:`); timestamps are not strictly ordered
- [gotcha] The roadmap patterns are too loose: plain `AER:` matches the boot line `pcieport ...: AER: enabled with IRQ`, and `timeout` matches 31251 Talos `user:` DNS lines. Every pattern is anchored to `^kern: +[a-z]+: \[...\]: ` and to the kernel's own format strings
- [observation] Longest gap between lines: 901 s (the 15-minute `eth0: renamed from tmp...` CronJob veths); the only longer one is the incident itself (2264 s, 2026-12-29 15:31-16:09Z)
- [observation] SELinux enabled, permissive; kernel.log carries var_log_t (container logs: pods_log_t / containers_log_t). An enforcing switch could block the read without any error in VictoriaLogs
- [observation] No PrometheusRule watches the collector itself; vmalert-logs groups jellyfin, openwrt, pocket-id, recyclarr all report health ok

### Pattern calibration

- [verified] 19 synthetic lines in the kernel's format strings (including the 2026-12-29 incident lines) all match their own class; over the 53024 history lines there is no false positive, the only hit is the real corrected AER on 0000:01:00.0 at 2026-12-24T18:18:47Z
- [verified] The same on the live engine (stats_query, exact YAML escaping): 38/38 - fresh lines fire the right rule with the right dev label, the same lines with the 2026-12-24 timestamp fire nothing
- [note] The NVMe timeout pattern also matches `timeout, reset controller`; during a hang the warning comes first and the critical about 30 s later

### Proposed rule set (group talos-kernel, type vlogs, interval 1m)

- [design] Every expr: `_time:5m {file=~"/var/log/kernel\\.log.*"} _msg:~"<class>" | extract "[<ktime>]: " | math round((now() - ktime) / 1e9) as age_s | filter age_s:<900 | <dev extract> | stats by (hostname, dev) count() as lines`
- [design] Window 5m (repo convention); age limit 900 s = window + 10 min ingestion lag. A storage error less than 15 min old at a collector re-create pages again; a line ingested more than 15 min late (collector down longer) is searchable but does not page
- [design] KernelNVMeControllerFailure (critical): reset controller, Device not ready, Disabling device, controller is down, Removing after
- [design] KernelBlockIOError (critical): `error, dev X, sector`, `Buffer I/O error on dev`, NVMe `I/O Error (sct`
- [design] KernelXFSError (critical): XFS error, shut down, shutting down, corrupt (case-insensitive)
- [design] KernelPCIeCorrectedError (warning): `PCIe Bus Error: severity=Correctable`, dev = PCI address
- [design] Pending owner decision: KernelNVMeIOTimeout (warning), KernelPCIeUncorrectedError (critical), KernelLogSilent (`_time:1h ... | stats count() as lines | filter lines:=0`)
- [design] Annotations: device names swap between boots, so they point to the model check; the controller rule reminds to capture `talosctl dmesg` before any reboot

## Execution log

### Phase 2 - collector (2026-12-30)

- [deviation] NODE_NAME is expanded by the kubelet (`$(NODE_NAME)` in the container args), not by vlagent's `%{NODE_NAME}`: it is the repo's existing pattern (isponsorblocktv) and does not depend on vlagent's envflag handling of array flags
- [step] collector/helmrelease.yaml: `env` NODE_NAME (fieldRef spec.nodeName), `fileCollector` item glob /var/log/kernel.log + extraFields `{"hostname":"$(NODE_NAME)"}`, extraArgs `fileCollector.hostnameField: collector_pod` and `fileCollector.streamFields: hostname,file`
- [verified] Local: kustomize build OK; helm template (chart 0.3.12) renders the four --fileCollector flags, no bare argument, the kubernetes collector flags unchanged, /var/log still read-only; pre-commit all hooks passed (flate-test outside the sandbox: the Go TLS verifier fails inside it)
- [commit] 69b876e (code), pushed to main 2026-12-30; live verification pending

- [verified] Live 2026-12-30: Flux applied b443663be, the DaemonSet rolled out at 20:49:10Z (pod p444x, 0 restarts) with the four --fileCollector flags. vlagent logs `-fileCollector.extraFields="{\"hostname\":\"k8s-cp0\"}"` (kubelet expansion worked) and `no checkpoints file found ... vlagent will read log files from the beginning`; no warn or error line
- [verified] VictoriaLogs: one stream `{file="/var/log/kernel.log",hostname="k8s-cp0"}`, collector_pod set; 21652 lines (the whole current kernel.log, kernel.log.1 not read) ingested 20:49:12-20:49:23Z; the 2026-12-24 AER line is there with _time 20:49:12Z, the expected backlog
- [verified] Lag: the first line after the start (kernel 20:59:58.61Z) has _time 21:00:08.60Z, 10 s (the refresh interval); criterion "within ~1 min" met
- [note] The ~250 KB/day ingestion criterion is read after a day; vlagent reads the file 1:1 and the file grows ~240 KB/day

### Phase 3 - alert rules (2026-12-30)

- [step] vmalert-logs/app/rules/talos-kernel.yaml, group talos-kernel (vlogs, 1m): KernelNVMeControllerFailure, KernelBlockIOError, KernelXFSError, KernelPCIeUncorrectedError (critical); KernelNVMeIOTimeout, KernelPCIeCorrectedError, KernelLogSilent (warning); configMapGenerator key talos-kernel.yaml
- [verified] The exact exprs from the file on the live VictoriaLogs: all seven evaluate without error and return nothing on live data; the AER rule over 1h finds the backlog AER line without the age filter (dev 0000:01:00.0) and nothing with it - the roadmap backlog criterion; 19 synthetic lines through the exact filters fire the right rule with the right dev, the same lines with the 2026-12-24 timestamp fire nothing; KernelLogSilent returns lines=0 on an empty stream
- [verified] kustomize build lists the talos-kernel.yaml key in vmalert-logs-rules; pre-commit passed (flate-test outside the sandbox)
- [commit] 46f063981 (code), pushed to main 2026-12-30
- [verified] Live: ConfigMap vmalert-logs-rules carries talos-kernel.yaml; vmalert-logs loaded the group, all seven rules evaluated at 21:06:56Z with health ok and no lastError; vmalert_config_last_reload_successful 1 and vmalert_alerting_rules_errors_total 0 for every rule, so VMAlertLogsConfigReloadFailed and RuleErrors stay silent
- [verified] Backlog in production: the vlagent-persistent-checkpoint rollout re-created the collector at 21:03:53Z (pod zhwhb, empty PVC) and it re-read the whole kernel.log, the 2026-12-24 AER line included; the 21:06:56Z evaluation had that line inside its 5m window and KernelPCIeCorrectedError stayed inactive
- [observation] The next re-create (pod mwdlj, 21:07:03Z) read 1 new line: with the PVC the file checkpoint survives a pod re-create ([[vlagent-persistent-checkpoint]])

### Phase 4 - documentation (2026-12-30)

- [step] docs/areas/observability: Update section for the kernel log source, the talos-kernel group, the embedded-timestamp convention and the OS-disk limit
- [step] This note moved from docs/roadmap to docs/progress; the incident follow-up marked done

## Acceptance criteria

- [criterion] Kernel lines of k8s-cp0 are searchable in VictoriaLogs within ~1 min of being written
- [criterion] A new storage-error line pages via Pushover; backlog lines re-read on a rollout do not (or, under the D4 fallback, the page shows the original kernel timestamp)
- [criterion] No new component, no Talos machine config change, no new LAN exposure

## Out of scope (deliberate)

- [out-of-scope] Talos service logs (kubelet, etcd, machined, containerd, cri)
- [out-of-scope] KmsgLogConfig and any off-node receiver (option C)
- [out-of-scope] Alerting during an OS-disk death - needs an outside dead-man check, tracked in [[pc801-nvme-controller-hang]] follow-ups

## Open questions

- [resolved] Q1 - a corrected PCIe AER alerts as warning (owner, 2026-12-29) - recorded as D5
- [resolved] Q2 - NVMe I/O timeout without reset: own warning rule (owner, 2026-12-30) - D6
- [resolved] Q3 - uncorrectable PCIe AER: critical (owner, 2026-12-30) - D7
- [resolved] Q4 - KernelLogSilent guard, warning, 1h (owner, 2026-12-30) - D8
- [resolved] Q5 - kubernetes-collector duplicates: separate roadmap item (owner, 2026-12-30) - D9

## Related

- relates_to [[pc801-nvme-controller-hang]]
- relates_to [[observability]]
- relates_to [[talos-cluster]]
- relates_to [[openwrt-syslog-to-victorialogs]]
- reference https://docs.victoriametrics.com/victorialogs/vlagent/
