---
title: pc801-nvme-controller-hang
type: progress-note
permalink: docs/progress/pc801-nvme-controller-hang
---

# PC801 NVMe controller hang on k8s-cp0 (2026-12-29) - incident record

## Metadata (observation-form)

- [topic] k8s-cp0 outage: the PC801 system NVMe controller hung, the EPHEMERAL /var died, recovered by an owner-run reboot
- [status] recovered 2026-12-29; root cause not proven (leading hypothesis: firmware hang on an APST power-state wake); APST stays enabled for now (owner, 2026-12-29)
- [area] talos-cluster, observability
- [created] 2026-12-29

## Summary

The SK hynix PC801 (OS / EPHEMERAL / etcd disk, see [[AD-012-nvme-split-os-vs-data]]) stopped answering I/O, refused the controller reset and was disabled by the kernel. XFS on the EPHEMERAL partition shut down, so /var vanished: containerd, kubelet, etcd and the apiserver failed, and every in-cluster signal (Prometheus, Alertmanager, vmalert) died with it. apid and machined run from the RAM rootfs, so the Talos API kept answering and the node could be rebooted remotely. After the reboot both disks enumerated cleanly, SMART shows no media errors, and nothing in the persisted kernel logs points to earlier trouble on the PC801.

## Timeline (2026-12-29, UTC; CET = UTC+1)

- [event] 14:00-14:10 and 15:00-15:10 - llama-cpp model swaps wrote 72 GB and 25 GB to the PC711 (model PVC on democratic-csi-local-hostpath), 273 GB read in total; the PC801 wrote only 3-4 GB/h (normal 1-2 GB/h)
- [event] 15:37:58 - first timeouts on nvme1 (the PC801 in that boot): `nvme nvme1: I/O tag 56 (6038) opcode 0x2 (I/O Cmd) QID 10 timeout, aborting req_op:READ(0) size:4096`, plus WRITE/READ timeouts on QID 14/15
- [event] 15:38:28 - `nvme nvme1: I/O tag 56 (6038) opcode 0x2 (I/O Cmd) QID 10 timeout, reset controller`
- [event] 15:39:40, 15:39:50, 15:40:00 - `nvme nvme1: Device not ready; aborting reset, CSTS=0x1`; queued commands failed with `I/O Error (sct 0x3 / sc 0x71)` and `I/O error, dev nvme1n1, sector ...`
- [event] 15:40:00 - `nvme nvme1: Disabling device after reset failure: -19`; `XFS (nvme1n1p4): log I/O error -5`, `Filesystem has been shut down due to log error (0x2)` - the EPHEMERAL (/var) is gone; sysfs state of the PC801 `dead`, the PC711 `live`
- [event] ~15:42 - Prometheus stops ingesting (its TSDB is on the PC711 and survived, but its container rootfs was on /var)
- [event] afterwards - cri loops on `mkdir /var: file exists`, etcd and kubelet unhealthy, the apiserver refuses connections; no AER, thermal or MCE message anywhere around the event
- [event] 16:02:02 - reboot started by the owner (`just talos reboot-node k8s-cp0` = `talosctl reboot -m powercycle`; the recipe is on the agent's auto-mode deny list, so the owner ran it with `!`)
- [event] 16:02:25 to ~16:09 - the reboot stalled in `volumeFinalize` -> `teardownLifecycle`: volumes on the dead disk could not close and logged I/O errors; it proceeded on its own after ~6.5 min
- [event] ~16:10 - node back: both disks present (the PC801 is now nvme0), XFS log recovery on nvme0n1p4 completed, all Talos services OK, etcd healthy, node Ready, all Flux objects ready, pods recovered, no new NVMe errors

## Evidence before the failure (Prometheus)

- [observation] PC801 temperature 56-62 C in the hour before, 7-day max 65 C (both disks peaked at 65 C today, the weekly maximum); far below the drive's warning threshold
- [observation] PC801 write rate 0.2-0.4 MB/s and ~0 utilisation at the moment of the hang - the drive was idle, which fits a failed wake from a low-power state better than an overload
- [observation] smartctl exit status stayed 0; only Watchdog and KubeHpaMaxedOut were firing in the window
- [observation] The model downloads went to the PC711, not the PC801; the hang came ~28 min after the last download ended, with the PC801 idle. A direct link is unlikely; an indirect one (shared thermal history, CPU at ~80 C from llama-server) cannot be excluded

## SMART after recovery

| | PC801 (OS / EPHEMERAL / etcd) | PC711 (local-hostpath data) |
|---|---|---|
| PCI vendor:device | 1c5c:1959 | 1c5c:174a |
| PCI address | 0000:02:00.0 | 0000:01:00.0 |
| Firmware | 51003141 | 41001131 |
| Kernel quirks | none | bogus_nid |
| Media errors / error log entries | 0 / 0 | 0 / 0 |
| critical_warning | 0 | 0 |
| percentage_used | 2% | 2% |
| Power-on hours | 5304 | 17486 (includes a previous life before this server) |
| Power cycles | 136 | 144 |
| Unsafe shutdowns | 77 | 72 |
| Last extended self-test | at 208 h | at 12398 h |

## APST analysis

- [concept] APST (Autonomous Power State Transition): after an idle timeout the controller drops itself into a lower power state; the non-operational states PS3/PS4 take milliseconds to exit. A firmware that fails to come back from such a state leaves the controller unresponsive - here the reset could not even bring CSTS out of 0x1
- [observation] PC801 power states: PS0 7.5 W (5/305 us entry/exit), PS1 3.9 W (30/330), PS2 1.5 W (100/400), PS3 0.05 W (500/1500, non-op), PS4 0.005 W (1000/9000, non-op)
- [observation] PC711 power states: PS0 6.3 W (5/5), PS1 2.4 W (30/30), PS2 1.9 W (100/100), PS3 0.05 W (1000/1000), PS4 0.004 W (1000/9000)
- [observation] Kernel parameters on the node: `default_ps_max_latency_us=100000` (all states allowed, PS4 included), `apst_primary_timeout_ms=100`, `apst_secondary_timeout_ms=2000`, `apst_primary_latency_tol_us=15000`, `apst_secondary_latency_tol_us=100000`; `pm_qos_latency_tolerance_us=100000` exposed on both disks (APST active); PCIe ASPM policy `[default]`
- [observation] Upstream (linux-nvme, Nov-Dec 2025): an SK hynix 1c5c:1d59 (BC901 family) hung the same way; NVME_QUIRK_NO_DEEPEST_PS did not help, NVME_QUIRK_NO_APST did; the proposed quirk covers only 1d59. Our 1c5c:1959 carries no quirk
- [decision] Proposed rule: disable APST (`nvme_core.default_ps_max_latency_us=0` in `kubernetes/talos/schematic.yaml` extraKernelArgs -> new installer image -> Talos upgrade + reboot, run by the owner). If the hang recurs with APST off, replace the PC801 (the AD-012 split stays)
- [decision] 2026-12-29 (owner): leave APST as it is for now. On a recurrence the proposed rule applies - APST off first, replacement if it hangs again with APST off
- [assessment] Most likely a firmware hang on an APST wake; early hardware degradation is possible but unproven (0 media errors, no earlier timeouts, spare 100%)

## Firmware

- [observation] No public firmware newer than 51003141 was found for the PC801; no HP SoftPaq covers it; the subsystem ID is SK hynix's own (generic OEM part), so retail Platinum P41 firmware does not apply
- [constraint] Flashing from Talos is not possible without physical access (no vendor tool in the image)

## Device-name swap (nvme0 / nvme1)

- [observation] Kernel enumeration order is not stable across boots: before the incident the PC801 was nvme1, after the reboot nvme0; in the last 90 days of Prometheus data both names carried both models. The August mapping in [[observability-probes-and-disk-health]] (nvme1 = PC801) was a snapshot, not a constant
- [observation] Talos itself is immune: install, EPHEMERAL and the local-hostpath UserVolume pin the disks by model in `kubernetes/talos/nodes/k8s-cp0.yaml.j2`
- [observation] Stable identifiers in Prometheus: `model_name` and `serial_number` on `smartctl_device`; the PCI path in the `path` label of `node_disk_info`
- [resolved] (2027-01-02) SMART alerts and the smartctl dashboard keyed on `device`, so a swap re-opened alerts and split or mislabelled graphs - now keyed by model + serial, [[smartctl-swap-proof-identity]]

## Persisted kernel logs

- [observation] Talos keeps `/var/log/kernel.log` (+ one `.1`), rotation at ~5 MB, ~250 KB/day; the Dec 15-29 history shows no earlier PC801 timeout or reset
- [observation] One correctable PCIe AER (RxErr, Physical Layer) on the PC711 (0000:01:00.0) at 2026-12-24T18:18:47Z
- [gotcha] The incident itself is NOT in kernel.log: /var/log lives on the EPHEMERAL that died. The evidence above came from `talosctl dmesg` (in-memory ring buffer) before the reboot; a reboot without that capture loses it
- [follow-up] Forwarding kernel.log to VictoriaLogs is planned in [[talos-kernel-log-to-victorialogs]] (it cannot capture an OS-disk death, by design)

## Monitoring gaps exposed

- [gap] Every in-cluster alerting path dies with the OS disk (Prometheus stopped at ~15:42). The only outside signal is the Watchdog route to the `heartbeat` receiver (webhook to an external ping URL); whether its external side alerted during the ~30 min outage was not checked
- [gap] No etcd snapshot backup (the DR gap already listed in [[talos-cluster]])
- [gap] No out-of-band power control: the owner was away; the remote reboot worked only because apid lives in RAM
- [gap] smartctl_exporter v0.15.0 exports neither the NVMe unsafe-shutdown counter nor self-test results

## Questions answered (2026-12-29)

- [answer] Can a hang like this raise the SMART unsafe-shutdown counter? Yes - today's certainly did: a dead controller cannot receive the shutdown notification before power is cut. The 77 / 136 ratio cannot be mostly hangs, though: the PC711 shows a similar 72 / 144 on the same power supply, and many hangs would have meant many outages. Shared causes are likelier (power outages, hard power-offs, setup-phase resets, possibly the reboot path). Cheap test: read both counters before and after the next planned clean reboot - if only the PC801's grows, the event is PC801-specific
- [answer] Scheduled extended self-test with alerting? Feasible (both drives support `smartctl -t long`), not recommended: the exporter has no NVMe self-test metric, so it needs a new privileged CronJob with raw access to the OS disk plus a Pushgateway push; the gain is small (media errors are already alerted, a controller hang is not predicted by a self-test). The NAS HDD is different: a monthly long test belongs in OMV (no schedule exists in provision/openmediavault) and its effect shows up in the already-alerted ATA attributes

## Follow-ups

- [follow-up] APST off on k8s-cp0 - deferred by the owner 2026-12-29; trigger: a recurrence of the hang (Talos upgrade + reboot run by the owner)
- [follow-up] Unsafe-shutdown counter experiment at the next planned clean reboot
- [follow-up] OMV scheduled long self-test for the NAS HDD
- [follow-up] [[talos-kernel-log-to-victorialogs]] (done 2026-12-30: 69b876e0b collector, 46f063981 alert rules)
- [follow-up] [[smartctl-swap-proof-identity]] (accepted 2026-12-29, done 2027-01-02)
- [follow-up] Offered, undecided: check that the external heartbeat side alerts on a missed ping, etcd snapshot backup, smart plug for out-of-band power
- [follow-up] If the hang recurs with APST off: replace the PC801

## Related

- relates_to [[AD-012-nvme-split-os-vs-data]]
- relates_to [[talos-cluster]]
- relates_to [[observability]]
- relates_to [[observability-probes-and-disk-health]]
- relates_to [[talos-kernel-log-to-victorialogs]]
- relates_to [[smartctl-swap-proof-identity]]
