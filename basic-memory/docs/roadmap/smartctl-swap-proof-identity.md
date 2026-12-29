---
title: smartctl-swap-proof-identity
type: roadmap
permalink: docs/roadmap/smartctl-swap-proof-identity
topic: Identify drives by model and serial instead of the kernel device name in the
  smartctl alerts and dashboard (NVMe on k8s-cp0 and the NAS ATA disk)
status: accepted
priority: medium
scope: Rework the smartctl-exporter PrometheusRule and its tests so every alert is
  keyed by job, instance, model_name and serial_number (device and pod dropped from
  the identity), add a serial-keyed recording rule for the ATA growth alerts, and
  vendor the smartctl dashboard (grafana.com 24922 rev 1) into the repo with model-based
  legends and serial-based grouping. Covers the NVMe disks of k8s-cp0 and the nas-smartctl
  ATA disk.
rationale: Kernel enumeration swaps nvme0 and nvme1 between boots (the PC801 was nvme1
  before the 2026-12-29 incident and nvme0 after it; in 90 days both names carried
  both models), and the USB-attached NAS disk can re-enumerate. Today a swap re-opens
  firing alerts under another name, the annotation names the wrong physical drive,
  the 7-day ATA growth baseline mixes two disks (false positive or missed growth),
  and the dashboard splits or mislabels the series.
related_areas:
- observability
options:
- A - keep device-keyed rules and dashboard (zero cost, the problems above stay)
- B - model + serial identity via a join on smartctl_device, a serial-keyed recording
  rule for the growth alerts, vendored and modified dashboard (chosen)
- C - exporter scan with by-id device names (rejected - smartctl applies by-id to SATA
  and SCSI only, not to NVMe)
- D - explicit by-id device paths (rejected - real serials in git, no rescan, udev-dependent
  names)
- E - explicit by-path device paths (rejected - names the M.2 slot, not the drive)
---

# smartctl-swap-proof-identity

Follow-up of [[pc801-nvme-controller-hang]]. Plan written and accepted by the owner 2026-12-29 (alerts and dashboard in one item); nothing implemented yet.

## Metadata (observation-form, schema validation)

- [topic] Swap-proof SMART alerts and dashboard: drive identity = model + serial, not the kernel device name
- [status] accepted - plan approved 2026-12-29 (option B); exporter-side alternatives C-E checked the same day at the owner's request and rejected on evidence; not started
- [priority] medium - wrong-drive notifications and a corrupted growth baseline are silent correctness bugs
- [created] 2026-12-29
- [effort] M - rules + recording rule + test rewrite (one commit), dashboard vendoring via a reproducible jq transform (one commit)
- [area] observability (kubernetes/apps/observability/smartctl-exporter)

## Decisions (owner, 2026-12-29)

- [decision] D1 - alert identity = job + instance + model_name + serial_number; `device` and `pod` leave the alert labels (an exporter pod restart re-opens alerts today for the same reason)
- [decision] D2 - annotations name the drive by model and serial (e.g. `PC801 NVMe SK hynix 1TB (SN ...)`); serial numbers reach the Pushover notifications - accepted
- [decision] D3 - the ATA growth alerts (reallocated sectors, UDMA CRC) compare a serial-keyed recording rule with its own 7-day minimum
- [decision] D4 - the dashboard is vendored from 24922 rev 1 and modified; NAS scope = the SATA part of this dashboard plus the nas-smartctl ATA alerts; Node Exporter Full (1860, also used for the NAS host) stays upstream
- [decision] D5 - tests use made-up serials; real serial numbers are not committed (the repo is treated as potentially public)

## Current state (verified 2026-12-29)

- [observation] Live mapping this boot: k8s-cp0 nvme0 = `PC801 NVMe SK hynix 1TB` (fw 51003141), nvme1 = `PC711 NVMe SK hynix 1TB` (fw 41001131); NAS sda = `QEMU QEMU HARDDISK` (interface scsi, a VM disk), sdb = `TOSHIBA MG08ACA16TE` (interface sat, USB-attached, the only disk with ATA attributes)
- [observation] `smartctl_device` (value 1) carries device, instance, job, interface, protocol, model_name, model_family, firmware_version, serial_number and more; on k8s-cp0 also pod, container, endpoint, namespace, service (ServiceMonitor target, job `smartctl-exporter`); the NAS is the static job `nas-smartctl`, instance `nas`
- [observation] `smartctl_device_attribute` labels: attribute_flags_long, attribute_flags_short, attribute_id, attribute_name, attribute_value_type (value, worst, thresh, raw), device, instance, job; the NAS disk exposes ~26 attributes
- [observation] Exporter v0.15.0 (chart 0.20.1); no unsafe-shutdown or self-test metric
- [observation] Rules (app/prometheusrule.yaml): group smartctl-exporter - SmartctlMediaErrors, SmartctlCriticalWarning, SmartctlSmartStatusFailed, SmartctlAvailableSpareLow, SmartctlWearHigh, SmartctlWearCritical, SmartctlTempHigh, SmartctlTempCritical (Temp* exclude job nas-smartctl); group smartctl-exporter-ata - SmartctlAtaPrefailBelowThreshold, SmartctlAtaReallocatedSectorsGrowing, SmartctlAtaPendingSectors, SmartctlAtaOfflineUncorrectable, SmartctlAtaCrcErrorsGrowing, SmartctlAtaTempHigh, SmartctlAtaTempCritical. All key on device; annotations say "Drive <device> on <instance>"
- [observation] The growth alerts use `raw > min_over_time(raw[7d])` per device series - after a rename that series holds two physical disks
- [observation] Tests: app/prometheusrule_test.yaml (452 lines), input series keyed by device, exp_labels contain device; includes cross-job temperature cases and a baseline-quiet case with the measured NAS attribute set
- [observation] Dashboard: GrafanaDashboard `smartctl-exporter` pulls `https://grafana.com/api/dashboards/24922/revisions/1/download` (folder observability, DS_PROMETHEUS -> Prometheus). 19 query panels; variables node, disk, type, device_model, serial_number; `device=~"$disk"` appears 57 times; legends `{{device}}` (Health Status, Current Temperature, Power On Hours, Power Cycles, Available Spare, Spare Threshold) and `{{instance}} {{device}} {{model_name}}` (Temperature, Reads, Writes, Critical Warnings, Media Errors trends); two gauges use displayName `${__field.labels.device}`; the SATA Reliability Table has a UDMA CRC delta over 24h computed per device
- [observation] Vendoring precedent: networking/envoy-gateway/config - JSON under dashboards/, configMapGenerator with disableNameSuffixHash and the `kustomize.toolkit.fluxcd.io/substitute: disabled` annotation, GrafanaDashboard `configMapRef`
- [concept] PromQL: one-to-one matching with `on(...)` keeps only the on-labels (why the prefail result has no attribute_value_type); `group_left(model_name, serial_number)` keeps all left labels plus the two joined ones

## Alternatives checked (2026-12-29)

The owner asked why the alert identity is the unstable device name and not the model. The device name is the exporter's choice: smartctl_exporter labels every measured series with `device` (plus job and instance) only and keeps model and serial on the single `smartctl_device` info series. The model alone is not unique either once two drives of the same model exist - they would collapse into one alert. Exporter-side alternatives were checked before keeping option B:

- [rejected] C - `--smartctl.scan-device-type=by-id`: exporter v0.15.0 passes `--device by-id` to `smartctl --scan`, and `buildDeviceLabel` (smartctl.go) strips `/dev/disk/by-id/`, so the label would read `nvme-<model>__<serial>`. But smartmontools 7.5 (os_linux.cpp, `scan_smart_devices` + `devxy_to_n`) uses a by-id link only when it points to `../../sdXY`; NVMe is always scanned as `/dev/nvme[0-9]`. It cannot fix the k8s-cp0 NVMe swap, the actual problem. Also, the pod mounts host /dev at /hostdev, so /dev/disk/by-id does not exist in the container (`smartctl --scan -d by-id` there returns /dev/nvme0 and /dev/nvme1)
- [rejected] D - explicit `--smartctl.device=/dev/disk/by-id/nvme-...` paths: the label would carry model and serial, but the real serials would have to be committed (against D5), an explicit device list disables rescanning, a drive replacement needs a repo change, and the link names depend on udev rules - the node already carries two variants per disk (`__<serial>` and `____<serial>`), so a Talos upgrade could rename them
- [rejected] E - explicit `/dev/disk/by-path` paths (`pci-0000:02:00.0-nvme-1`): stable per M.2 slot without a serial, but the label names the slot, not the drive or its model, and follows the slot if drives are moved
- [rejected] C for the NAS only (its sdb is a SAT/USB disk, where by-id works): the NAS exporter is an imperative Debian package install outside the repo ([[nas-host-exporters]]), and two mechanisms for one problem are worse than option B, which covers both hosts the same way
- [verified] Option B on live data: the joined temperature query returns one series per physical drive (PC801, PC711, TOSHIBA, QEMU), the joined media-error query returns PC801 and PC711, the NAS recording-rule expression returns Reallocated_Sector_Ct and UDMA_CRC_Error_Count for the TOSHIBA, the guard query returns nothing. serial_number is non-empty on every disk except the QEMU VM disk (empty, still unique by model)
- [finding] The info series is not always unique per device: on 2026-12-29 06:06-06:09 UTC two exporter pods (cn9lt and fn8hl) were scraped at once, so `smartctl_device` had two series per device that differ only in `pod`. A plain `group_left (...) smartctl_device` join fails to evaluate in such a window; the right-hand side must be aggregated without pod: `max by (job, instance, device, model_name, serial_number) (smartctl_device)`
- [gotcha] A reboot that swaps the names and brings Prometheus back within its 5 min lookback could briefly see the old and the new info series under one device name with different models; the join then fails to evaluate for a few minutes (no false alert, a short delay). The 2026-12-29 gap was 30 min. PrometheusRuleFailures (default rules, enabled) covers longer evaluation failures
- [observation] The exporter pod changed three times in 7 days (cn9lt, fn8hl, rq7r8) - live evidence for dropping `pod` from the alert identity (D1)

## Plan (option B)

### Phase 1 - alert rules, recording rule, tests (one commit)

- [step] Wrap every alert condition as `max without (device, pod) ((<condition>) * on (job, instance, device) group_left (model_name, serial_number) max by (job, instance, device, model_name, serial_number) (smartctl_device))` - the inner `max by` keeps the join valid while two exporter pods overlap - the value stays the metric value, the identity becomes job + instance + model + serial (+ attribute or temperature labels where present)
- [step] Recording rule at the top of the ATA group: raw attributes of job nas-smartctl for Reallocated_Sector_Ct and UDMA_CRC_Error_Count, joined to model and serial, device dropped; the two growth alerts compare it with its own `min_over_time[7d]` (name chosen at implementation, following the repo's existing recording rule style)
- [step] Proposed guard, because the join can silently drop an alert: a warning when any `smartctl_device_*` series of a device has no matching `smartctl_device` info series (Q1)
- [step] Annotations: summary `... on {{ $labels.model_name }} ({{ $labels.instance }})`, description `Drive {{ $labels.model_name }} (SN {{ $labels.serial_number }}) on {{ $labels.instance }} ...`
- [step] Tests: every case gets a `smartctl_device` info series; exp_labels carry model_name and serial_number, no device; existing boundary and cross-job cases kept. New swap cases: (a) the same serial moving from nvme0 to nvme1 keeps one alert identity and the `for` timer continues; (b) a different disk taking over sdb with a higher raw value does not fire a growth alert; (c) the same serial growing across a rename does fire; (d) two exporter pods overlapping (same device, different pod) evaluate without error and fire once
- [criterion] `just k8s test-prom-rules` passes; after reconcile the rules load, nothing new fires, and each alert expression without its threshold returns series labelled by model and serial

### Phase 2 - dashboard (one commit)

- [step] Download 24922 rev 1 and transform it with a recorded jq script into app/dashboards/smartctl-exporter.json: drop the `$disk` variable and every `device=~"$disk"`; legends to `{{model_name}}` / `{{instance}} {{model_name}}`; panel aggregations from `by (device)` and `by (instance, device, ...)` to `by (instance, model_name, serial_number, ...)` with `group_left(..., serial_number)`; displayName to `${__field.labels.model_name}`; the 24h UDMA CRC delta computed per serial; the device column stays in the two current-state tables; uid kept so links survive
- [step] kustomization.yaml: configMapGenerator + GrafanaDashboard `configMapRef` per the envoy-gateway precedent; the DS_PROMETHEUS datasource mapping stays
- [criterion] kustomize build passes; after reconcile the GrafanaDashboard is synced, legends show model names, no `$disk` variable exists, and the series do not split across a device-name change (check over the 2026-12-29 reboot window)
- [note] Vendoring drops upstream updates; the URL already pins revision 1 and Renovate does not track it

### Phase 3 - documentation

- [step] docs/areas/observability: drive identity convention for SMART alerts and the vendored dashboard
- [step] Where docs/areas/observability states the August mapping (nvme1 = PC801) as a fact, mark it boot-dependent
- [step] This note: execution log, then moved to docs/progress

## Acceptance criteria

- [criterion] A reboot that swaps nvme0 and nvme1 neither resolves nor re-opens any SMART alert, and every notification names the right physical drive
- [criterion] A different NAS disk appearing under an old device name cannot fire a growth alert
- [criterion] The dashboard shows one continuous series per physical drive, labelled by model

## Out of scope (deliberate)

- [out-of-scope] Exporter-side device naming (options C-E, rejected above)
- [out-of-scope] Forking Node Exporter Full (1860) for the NAS host
- [out-of-scope] Exporter upgrade, unsafe-shutdown or self-test metrics
- [out-of-scope] node_disk_info based joins for node-exporter disk panels

## Open questions

- [question] Q1 - add the missing-info guard alert (warning)? Proposed: yes, it protects the new join

## Related

- relates_to [[pc801-nvme-controller-hang]]
- relates_to [[observability]]
- relates_to [[observability-probes-and-disk-health]]
- relates_to [[promtool-unit-test-bar]]
- relates_to [[nas-host-exporters]]
- reference https://github.com/prometheus-community/smartctl_exporter/blob/v0.15.0/smartctl.go
- reference https://github.com/smartmontools/smartmontools/blob/RELEASE_7_5/smartmontools/os_linux.cpp
