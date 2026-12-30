---
title: vlagent-persistent-checkpoint
type: roadmap
permalink: docs/roadmap/vlagent-persistent-checkpoint
topic: Keep the victoria-logs-collector checkpoints across pod re-creates so a rollout
  stops re-ingesting the container logs still on disk
status: proposed
priority: low
scope: Persist /vlagent-data (kubernetes and file checkpoints, remoteWrite buffer)
  of the victoria-logs-collector DaemonSet across pod re-creates, keeping the rootless
  baseline (uid 10001, read-only rootfs, no root init container).
rationale: The tmpDataPath is an emptyDir, so every pod re-create (Renovate chart
  or image bump, pod label change) starts without checkpoints and re-reads every container
  log still on disk. Measured 2026-12-30 after the 07:14:03Z re-create - 35506 duplicate
  groups (71083 of 124671 lines) in the hour before it, duplicates reaching back days.
  Counting log rules (Pocket ID, Jellyfin) can see doubled counts right after a rollout,
  and searches show repeated lines.
related_areas:
- observability
options:
- A - PVC on democratic-csi-local-hostpath mounted at /vlagent-data (fsGroup makes
  it writable for uid 10001; single node only - a DaemonSet sharing one RWO claim
  breaks on a second node)
- B - hostPath DirectoryOrCreate (the vlagent docs default) - kubelet creates it root-owned,
  so non-root vlagent needs a root chown init container; conflicts with the rootless
  baseline
- C - accept the duplicates (14d retention, de-duplicate at query time with uniq)
---

# vlagent-persistent-checkpoint

Split out of [[talos-kernel-log-to-victorialogs]] (decision D9, 2026-12-30). Not planned in detail yet.

## Metadata (observation-form, schema validation)

- [topic] victoria-logs-collector checkpoints survive pod re-creates
- [status] proposed - recorded 2026-12-30, not researched
- [priority] low - duplicates cost storage and search clarity; the kernel-log alerts are already immune (age filter on the embedded kernel timestamp)
- [created] 2026-12-30
- [area] observability (victoria-logs collector)

## Evidence (2026-12-30)

- [observation] Collector tmpDataPath /vlagent-data is an emptyDir (kubernetes/apps/observability/victoria-logs/collector/helmrelease.yaml); kubernetes and file checkpoints default to files under it
- [verified] `_time:[2026-12-30T06:00:00Z, 2026-12-30T07:13:00Z) | stats by (_stream_id, _time, _msg) count() as c | filter c:>1 | stats count()` = 35506 groups before the 07:14:03Z re-create; the 08:00-09:13Z control window has 0
- [verified] Older windows also hold duplicates from earlier re-creates (2026-12-29 07-08Z: 3574 groups, 2026-12-28: 9471, 2026-12-25: 1364)
- [gotcha] The old hostPath /var/lib/vl-collector was dropped because it sits under the read-only /var/lib mount and held root-owned data from the former root pod

## Open questions

- [open] Does a container restart (emptyDir kept) already resume from the checkpoint - only a pod re-create duplicates?
- [open] Option A: does the chart's persistence.volume accept a persistentVolumeClaim, and does fsGroupChangePolicy OnRootMismatch apply to the local-hostpath volume?

## Related

- relates_to [[talos-kernel-log-to-victorialogs]]
- relates_to [[observability]]
- relates_to [[victoria-logs-stack]]
