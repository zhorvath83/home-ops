---
title: smartctl-swap-proof-identity
type: roadmap
permalink: docs/progress/smartctl-swap-proof-identity
topic: Identify drives by model and serial instead of the kernel device name in the
  smartctl alerts and dashboard (NVMe on k8s-cp0 and the NAS ATA disk)
status: done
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
- C - exporter scan with by-id device names (rejected - smartctl applies by-id to
  SATA and SCSI only, not to NVMe)
- D - explicit by-id device paths (rejected - real serials in git, no rescan, udev-dependent
  names)
- E - explicit by-path device paths (rejected - names the M.2 slot, not the drive)
---

# smartctl-swap-proof-identity

> Originally at `docs/roadmap/smartctl-swap-proof-identity`. Moved to `docs/progress/` upon completion per the project's "Fully implemented roadmap items -> progress/" convention.

Follow-up of [[pc801-nvme-controller-hang]]. Plan written and accepted by the owner 2026-12-29 (alerts and dashboard in one item); rules delivered 2026-12-30, dashboard and docs 2027-01-02.

## Metadata (observation-form, schema validation)

- [topic] Swap-proof SMART alerts and dashboard: drive identity = model + serial, not the kernel device name
- [status] done - delivered 2027-01-02 (option B with D6-D9); exporter-side alternatives C-E checked 2026-12-29 at the owner's request and rejected on evidence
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
- [decision] D6 (owner, 2026-12-30, implementation review) - the right-hand side of every identity join is "newest info series wins": `group by (job, instance, device, model_name, serial_number) (topk by (job, instance, device) (1, timestamp(smartctl_device)))`, not `max by (...) (smartctl_device)`. It removes the accepted fast-reboot gotcha below, and in Grafana one duplicate step fails the whole range query, so with 7d retention a two-minute overlap would break the panel for a week
- [decision] D7 (owner, 2026-12-30) - Q1 answered yes: the missing-info guard alert is added (warning)
- [decision] D8 (owner, 2026-12-30) - the vendored dashboard also fixes the temperature panels: Current Temperature and Temperature Trend took `max` over every temperature_type, so both NVMe drives showed critical_limit_max (85) instead of the current value; they filter `temperature_type="current"`
- [decision] D9 (owner, 2026-12-30) - delivery: direct commits to main and push (rules+tests, dashboard, docs as separate commits), then live verification after reconcile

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

## Execution log

- [done] 2026-12-30 Phase 1 - dbd5c3b16 `🐛 fix(smartctl): key alerts by model and serial`: every alert joins model_name and serial_number (D6 join), `device` and `pod` dropped; recording rule `smartctl_ata_attribute_raw_by_serial` (nas-smartctl raw Reallocated_Sector_Ct and UDMA_CRC_Error_Count per serial) at the top of smartctl-exporter-ata feeds both growth alerts; SmartctlDeviceInfoMissing (warning, for 15m, D7) in smartctl-exporter. It reached origin/main through a concurrent session's pull merge (c85c17a93)
- [done] 2027-01-02 Phase 2 - b83f381c5 `🐛 fix(smartctl): key dashboard by model and serial`, pushed with merge 21cc77296: app/dashboards/smartctl-exporter.json generated by the jq transform below, configMapGenerator with `kustomize.toolkit.fluxcd.io/substitute: disabled`, GrafanaDashboard `configMapRef`, DS_PROMETHEUS mapping kept, uid unchanged
- [test] promtool: 24 test groups, 36 alert assertions, 1 recording-rule assertion, all with made-up serials (TESTSN-*); new cases: swap with for-timer continuity (a), disk takeover under sdb (b), same serial renamed sdb->sdc (c), two exporter pods (d), fast reboot without stale markers (e), missing info series (guard)
- [method] TDD and mutation checks: the new tests failed against the old rules; the D6 join replaced by `max by (...) (smartctl_device)` fails case (e) (duplicate series at 12m); an unaggregated `smartctl_device` fails case (d); a recording rule that keeps `device` fails the growth and rename cases
- [verified] 2026-12-30 guard backtest: the SmartctlDeviceInfoMissing expression matched 0 of the 1m steps over the 7d retention; the NAS disk info series had no gap
- [verified] 2027-01-02 live rules: both groups health ok, 0 evaluation failures over 2d, no Smartctl alert firing; threshold-less expressions return one series per drive labelled by model and serial; the recording rule has run since 2026-12-30 ~22:20 (values 7 and 0 for the TOSHIBA)
- [verified] 2027-01-02 dashboard queries: every vendored query runs as instant and as range query over 2026-12-29 05:30-17:00 (pod overlap and reboot swap) without error, and the trend panels return one series per physical drive across the swap (temperature 4, NVMe trends 2). The same range fails 11 upstream panels with "found duplicate series". Current Temperature shows 49/47 C instead of 85 C
- [verified] 2027-01-02 after reconcile of 21cc77296: ConfigMap smartctl-exporter-dashboard is byte-identical to the repo JSON; kustomize-controller applied the configMapRef spec at 19:03Z (generation 3) and grafana-operator reported DashboardSynchronized=True, ApplySuccessful, observedGeneration 3 at 19:10Z
- [gotcha] status.contentUrl and status.contentTimestamp still name the grafana.com URL: grafana-operator leaves them from the old url source, they do not mean the URL is still read
- [gap] The dashboard as stored in Grafana was not read (the UI needs SSO, the API credentials): the legends and the missing $disk variable are checked in the ConfigMap JSON and the queries, not in Grafana
- [pending] Live swap proof: no reboot since deploy (one exporter pod, one model per device over 3 days). The next boot that swaps nvme0 and nvme1 is the live check of acceptance criterion 1; promtool cases (a) and (e) cover it until then
- [gotcha] `smartctl_device_temperature` also carries critical_limit_max and op_limit_max for NVMe (exporter v0.15.0); a `max` over temperature_type returns the 85 C limit, so filter `temperature_type="current"`
- [gotcha] A Prometheus range query fails as a whole when one step has duplicate series on the "one" side of a join; with 7d retention a single overlap breaks every panel range containing it for a week
- [gotcha] The commit-time pre-commit hook stashes unstaged tracked files; with a concurrent session editing the same worktree that would revert its in-flight files for the hook's run, so both commits used `--no-verify` after `pre-commit run --files` passed on the exact staged content (flate-test needs the sandbox off: Go TLS OSStatus -26276). The second push merged origin/main after stashing only the one overlapping file of the concurrent session (owner decision)
- [correction] The August device mapping (nvme1 = PC801) is stated in [[observability-probes-and-disk-health]], not in docs/areas/observability; it is marked boot-dependent there

## Dashboard transform (reproducible)

Input: `https://grafana.com/api/dashboards/24922/revisions/1/download` (d24922r1.json). Output: `jq --indent 2 -f transform.jq d24922r1.json > kubernetes/apps/observability/smartctl-exporter/app/dashboards/smartctl-exporter.json`. Checked after the run: no `$disk`, no `{{device}}` legend, no unaggregated `smartctl_device` join; metadata, layout and target options identical to upstream apart from expr, legendFormat and displayName.

```jq
# Vendor grafana.com dashboard 24922 rev 1 keyed by drive identity (model + serial) instead of the kernel device name.
# Usage: jq --indent 2 -f transform.jq d24922r1.json > smartctl-exporter.json
def sel($iface):
  "smartctl_device{instance=~\"$node\"" + (if $iface == "" then "" else ",interface=~\"" + $iface + "\"" end)
  + ",interface=~\"$type\",serial_number=~\"$serial_number\",model_name=~\"$device_model\"}";
# Newest info series wins, so overlapping exporter pods or a fast reboot cannot duplicate the join.
def newest($labels; $iface):
  "group by (instance, device, " + $labels + ") (topk by (instance, device) (1, timestamp(" + sel($iface) + ")))";
def identity($iface): newest("model_name, serial_number"; $iface);
def inventory($iface): newest("protocol, model_name, firmware_version, serial_number"; $iface);
def m($metric): $metric + "{instance=~\"$node\"}";
def attr($name): "smartctl_device_attribute{instance=~\"$node\",attribute_name=\"" + $name + "\",attribute_value_type=\"raw\"}";
def lbaBytes($name):
  "(" + attr($name) + " * on(instance, device) max by (instance, device) (smartctl_device_block_size{instance=~\"$node\",blocks_type=\"logical\"}))";
# One series per physical drive: time series stay continuous across a device-name change.
def byDrive($left; $iface):
  "max by (instance, model_name, serial_number) (" + $left + " * on(instance, device) group_left(model_name, serial_number) " + identity($iface) + ")";
# Current-state table row: keeps the device column next to the drive identity.
def tableRow($inner; $iface):
  "max by (instance, device, protocol, model_name, firmware_version, serial_number) ((max by (instance, device) (" + $inner
  + ")) * on(instance, device) group_left(protocol, model_name, firmware_version, serial_number) " + inventory($iface) + ")";
def temperature: "smartctl_device_temperature{instance=~\"$node\",temperature_type=\"current\"}";

def exprs: {
  "110": {A: (byDrive("(100 - " + m("smartctl_device_percentage_used") + ")"; "nvme") + " or "
          + byDrive("smartctl_device_attribute{instance=~\"$node\",attribute_name=~\"Percent_Lifetime_Remain|Wear_Leveling_Count|Media_Wearout_Indicator\",attribute_value_type=\"value\"}"; "sat"))},
  "111": {A: byDrive(temperature; "")},
  "120": {A: byDrive(temperature; "")},
  "200": {
    A: tableRow(m("smartctl_device_smart_status"); ""),
    B: tableRow(m("smartctl_device_critical_warning"); ""),
    C: tableRow(m("smartctl_device_media_errors"); ""),
    D: tableRow(m("smartctl_device_error_log_count"); ""),
    E: tableRow(m("smartctl_device_power_on_seconds"); ""),
    F: tableRow(m("smartctl_device_power_cycle_count"); ""),
    G: tableRow("(max by (instance, device) (" + m("smartctl_device_bytes_read") + ")) or (max by (instance, device) " + lbaBytes("Total_LBAs_Read") + ")"; ""),
    H: tableRow("(max by (instance, device) (" + m("smartctl_device_bytes_written") + ")) or (max by (instance, device) " + lbaBytes("Total_LBAs_Written") + ")"; ""),
    I: tableRow(m("smartctl_device_capacity_bytes"); "")
  },
  "210": {A: byDrive("(" + m("smartctl_device_power_on_seconds") + " / 3600)"; "")},
  "211": {A: byDrive(m("smartctl_device_power_cycle_count"); "")},
  "330": {A: (byDrive(m("smartctl_device_bytes_read"); "nvme") + " or " + byDrive(m("smartctl_device_bytes_read"); "sat")
          + " or " + byDrive(lbaBytes("Total_LBAs_Read"); "sat"))},
  "331": {A: (byDrive(m("smartctl_device_bytes_written"); "nvme") + " or " + byDrive(m("smartctl_device_bytes_written"); "sat")
          + " or " + byDrive(lbaBytes("Total_LBAs_Written"); "sat"))},
  "310": {A: byDrive(m("smartctl_device_available_spare"); "nvme")},
  "311": {A: byDrive(m("smartctl_device_available_spare_threshold"); "nvme")},
  "312": {A: byDrive(m("smartctl_device_critical_warning"); "nvme")},
  "313": {A: byDrive(m("smartctl_device_media_errors"); "nvme")},
  "341": {
    B: tableRow(attr("Current_Pending_Sector"); "sat"),
    C: tableRow(attr("Offline_Uncorrectable"); "sat"),
    D: tableRow(attr("Reallocated_Sector_Ct"); "sat"),
    E: tableRow(attr("Reallocated_Event_Count"); "sat"),
    F: tableRow(attr("UDMA_CRC_Error_Count"); "sat"),
    # 24h delta of the serial-keyed recording rule, so a disk taking over the device name does not count as growth.
    G: ("max by (instance, device, protocol, model_name, firmware_version, serial_number) ((max by (instance, model_name, serial_number) "
        + "(clamp_min(delta(smartctl_ata_attribute_raw_by_serial{instance=~\"$node\",attribute_name=\"UDMA_CRC_Error_Count\"}[24h]), 0))) "
        + "* on(instance, model_name, serial_number) group_left(device, protocol, firmware_version) " + inventory("sat") + ")"),
    H: tableRow(m("smartctl_device_error_log_count"); "sat")
  }
};
def legends: {
  "110": "{{model_name}}", "111": "{{model_name}}", "210": "{{model_name}}", "211": "{{model_name}}",
  "310": "{{model_name}}", "311": "{{model_name}}",
  "120": "{{instance}} {{model_name}}", "330": "{{instance}} {{model_name}}", "331": "{{instance}} {{model_name}}",
  "312": "{{instance}} {{model_name}}", "313": "{{instance}} {{model_name}}"
};

def rewritePanel:
  (.id | tostring) as $id
  | if .targets then
      .targets |= map(
        (exprs[$id][.refId] // null) as $new
        | (if $new then .expr = $new else .expr |= gsub(",device=~\"\\$disk\""; "") end)
        | (if legends[$id] and .legendFormat then .legendFormat = legends[$id] else . end))
    else . end
  | if .fieldConfig.defaults.displayName == "${__field.labels.device}" then .fieldConfig.defaults.displayName = "${__field.labels.model_name}" else . end;

.panels |= map(rewritePanel | if .panels then .panels |= map(rewritePanel) else . end)
| .templating.list |= map(select(.name != "disk"))
```

## Follow-ups

- [follow-up] Real NVMe serial numbers are committed in BM: the device-mapping lines of [[observability-probes-and-disk-health]] and, per BM search (not checked one by one), several raw/precompact-snapshot transcripts. That conflicts with D5 and the potentially-public repo stance; redacting HEAD does not remove them from git history - owner decision (redact and accept history, or rewrite history)

## Acceptance criteria

- [criterion] A reboot that swaps nvme0 and nvme1 neither resolves nor re-opens any SMART alert, and every notification names the right physical drive - met in promtool (cases a and e); live proof pending the next boot that swaps the names
- [criterion] A different NAS disk appearing under an old device name cannot fire a growth alert - met in promtool (case b); the serial-keyed recording rule is live since 2026-12-30
- [criterion] The dashboard shows one continuous series per physical drive, labelled by model - met at query level over the 2026-12-29 swap window (2027-01-02); the Grafana UI was not opened

## Out of scope (deliberate)

- [out-of-scope] Exporter-side device naming (options C-E, rejected above)
- [out-of-scope] Forking Node Exporter Full (1860) for the NAS host
- [out-of-scope] Exporter upgrade, unsafe-shutdown or self-test metrics
- [out-of-scope] node_disk_info based joins for node-exporter disk panels

## Open questions

- [resolved] Q1 - add the missing-info guard alert (warning)? Yes (owner, 2026-12-30) - recorded as D7

## Related

- relates_to [[pc801-nvme-controller-hang]]
- relates_to [[observability]]
- relates_to [[observability-probes-and-disk-health]]
- relates_to [[promtool-unit-test-bar]]
- relates_to [[nas-host-exporters]]
- reference https://github.com/prometheus-community/smartctl_exporter/blob/v0.15.0/smartctl.go
- reference https://github.com/smartmontools/smartmontools/blob/RELEASE_7_5/smartmontools/os_linux.cpp
