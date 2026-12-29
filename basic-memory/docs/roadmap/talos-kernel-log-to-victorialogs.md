---
title: talos-kernel-log-to-victorialogs
type: roadmap
permalink: docs/roadmap/talos-kernel-log-to-victorialogs
topic: Forward the Talos kernel log of k8s-cp0 to VictoriaLogs through the existing
  vlagent collector and alert on kernel storage errors
status: accepted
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

Follow-up of [[pc801-nvme-controller-hang]]. Plan written and accepted by the owner 2026-12-29; nothing implemented yet.

## Metadata (observation-form, schema validation)

- [topic] Talos kernel.log -> VictoriaLogs via the existing vlagent collector, plus kernel storage-error alerts
- [status] accepted - plan approved 2026-12-29 (option A), not started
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

## Related

- relates_to [[pc801-nvme-controller-hang]]
- relates_to [[observability]]
- relates_to [[talos-cluster]]
- relates_to [[openwrt-syslog-to-victorialogs]]
- reference https://docs.victoriametrics.com/victorialogs/vlagent/
