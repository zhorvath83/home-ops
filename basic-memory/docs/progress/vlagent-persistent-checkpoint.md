---
title: vlagent-persistent-checkpoint
type: progress-note
permalink: docs/progress/vlagent-persistent-checkpoint
topic: Keep the victoria-logs-collector checkpoints across pod re-creates so a rollout
  stops re-ingesting the container logs still on disk
status: done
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
option_chosen: A
---

# vlagent-persistent-checkpoint

Split out of [[talos-kernel-log-to-victorialogs]] (decision D9, 2026-12-30). Researched, implemented and live-verified 2026-12-30 (option A); moved from docs/roadmap on completion.

## Metadata (observation-form, schema validation)

- [topic] victoria-logs-collector checkpoints survive pod re-creates
- [status] done 2026-12-30 - commit b1358c9c0 live, AC1-AC3 verified on the cluster
- [priority] low - duplicates cost storage and search clarity; the kernel-log alerts are already immune (age filter on the embedded kernel timestamp)
- [created] 2026-12-30
- [effort] S - one PVC, one HelmRelease value, one dependsOn entry, live verification
- [area] observability (victoria-logs collector)

## Evidence (2026-12-30)

- [observation] Collector tmpDataPath /vlagent-data is an emptyDir (kubernetes/apps/observability/victoria-logs/collector/helmrelease.yaml); kubernetes and file checkpoints default to files under it
- [verified] `_time:[2026-12-30T06:00:00Z, 2026-12-30T07:13:00Z) | stats by (_stream_id, _time, _msg) count() as c | filter c:>1 | stats count()` = 35506 groups before the 07:14:03Z re-create; the 08:00-09:13Z control window has 0
- [verified] Older windows also hold duplicates from earlier re-creates (2026-12-29 07-08Z: 3574 groups, 2026-12-28: 9471, 2026-12-25: 1364)
- [gotcha] The old hostPath /var/lib/vl-collector was dropped because it sits under the read-only /var/lib mount and held root-owned data from the former root pod

## Research (2026-12-30)

- [verified] vlagent v1.57.0 source (app/vlagent/tail/checkpoints_db.go): checkpoints are written atomically every 1 minute and once more on graceful stop; each entry carries path, inode and fingerprint, so a resumed tailer recognises a rotated or reused file
- [verified] `-help` of the running image: kubernetes checkpoints default to `vlagent-kubernetes-checkpoints.json`, file checkpoints and the remote-write queue (`vlagent-remotewrite-data/persistent-queue/`) also default under -tmpDataPath
- [verified] Upstream docs (Context7, vlagent.md "Checkpoints") recommend a hostPath DirectoryOrCreate for exactly this reason; the root-owned directory it creates is option B's conflict with the rootless baseline
- [verified] Chart 0.3.12 templates/server.yaml renders `persistence.volume` verbatim (tpl) as the volume source of the tmpDataPath mount, so `persistentVolumeClaim.claimName` works; an empty value falls back to a hostPath at tmpDataPath
- [verified] CSIDriver org.democratic-csi.local-hostpath has fsGroupPolicy File, so the kubelet applies fsGroup 10001 (OnRootMismatch) to the claim - the rootless pod can write it
- [verified] DaemonSet updateStrategy is RollingUpdate maxSurge 0 / maxUnavailable 1 with a 30 s grace period: the old pod stops (final checkpoint sync) before the new one mounts the claim, so two vlagents never share the files
- [verified] Re-create frequency: 9 collector pods started in 14 days, 8 of them 2026-12-28..30 (Renovate bump, netpol pod-label commits, the kernel.log commit)
- [verified] Cost of one re-create: the 20:49:10Z pod ingested 384k rows / 405 MB raw in its first 6 minutes; `_time:[2026-12-30T19:45:00Z, 2026-12-30T20:48:00Z) kubernetes.pod_namespace:* | stats by (_stream_id, _time, _msg) count() as c | filter c:>1` = 65976 groups, 131956 of 135380 lines duplicated
- [observation] Steady remote-write volume ~490 MB/day compressed (increase of vlagent_remotewrite_bytes_sent_total over 24h, two re-reads included); the emptyDir sat on /var (PC801 OS disk, 941 GB free); the claim lands on /var/mnt/local-hostpath (PC711 data disk, AD-012, 818 GB free, node_filesystem_avail_bytes)

## Decision (2026-12-30)

- [decision] Option A - a democratic-csi-local-hostpath PVC (victoria-logs-collector-data, RWO, 1Gi) holds the whole /vlagent-data; B rejected (root chown init container against the rootless baseline), C rejected (8 re-creates in 3 days, ~97% of the last hour duplicated at each)
- [decision] The whole tmpDataPath moves, not only the checkpoint files: a checkpoint advances once a line is handed to remote write, so a checkpoint that outlives its buffer would drop the queued lines when a re-create meets a VictoriaLogs outage. Together they give no loss and no duplicates
- [decision] No remoteWrite.maxDiskUsagePerURL cap: the emptyDir was unbounded too; a one-day server outage queues ~0.5 GB against 818 GB free on the data disk. The difference is that a PVC is not cleaned by an eviction - revisit if the node volume shrinks
- [decision] Not backed up - no components/volsync on the collector Kustomization, and resticprofile does not read /var/mnt/local-hostpath; node-local state, worthless after a restore (a restored stale checkpoint would only re-read from an older offset)
- [decision] The collector Kustomization gains dependsOn democratic-csi (kube-system), as every PVC-backed app declares it
- [debt] One RWO claim for the whole DaemonSet works on the single node only; a pod on a second node would stay Pending on the volume node affinity. Marked with a debt comment in pvc.yaml; upgrade trigger: a second node joins

## Plan and acceptance criteria

- [step] collector/pvc.yaml (new), collector/kustomization.yaml (+pvc), collector/helmrelease.yaml (persistence.volume -> persistentVolumeClaim), victoria-logs/ks.yaml (collector dependsOn democratic-csi)
- [criterion] AC1 - after reconcile the PVC is Bound, the collector pod Running with the claim at /vlagent-data, and its log shows no permission error
- [criterion] AC2 - the first pod on the empty claim re-reads once more (expected, unavoidable); a second pod re-create then logs no `no checkpoints file found` line and the hour before it holds no new duplicate groups
- [criterion] AC3 - kernel.log is not re-read on the second re-create (vl_rows_ingested_total{type="file_logs"} of the new pod stays at the lines written since)

## Execution log

- [step] Local validation: kustomize build lists the PVC; helm template (chart 0.3.12, values from the HelmRelease) renders the claim as the volume of the /vlagent-data mount, fsGroup 10001 / OnRootMismatch unchanged; pre-commit all hooks passed (flate-test outside the sandbox: the Go TLS verifier fails inside it)
- [commit] b1358c9c0 (code) + e97d702f2 (docs), pushed to main 2026-12-30 21:03Z; flux reconcile applied, HelmRelease upgrade v24 succeeded
- [verified] AC1 - PVC victoria-logs-collector-data Bound (pvc-bf25dab7, 1Gi, democratic-csi-local-hostpath); pod victoria-logs-collector-zhwhb mounts it as vl-collector-data; the persistent queue opened under /vlagent-data with persistence enabled; no warn/error and no permission line in the log
- [verified] First pod on the empty claim (21:03:53Z) logged `no checkpoints file found` for both collectors and re-read the backlog once: 373k kubernetes rows and the whole kernel.log (21685 lines) within ~1 min, then ~3-4k rows/min
- [verified] AC2 - owner-approved pod delete at 21:07:01Z; the new pod victoria-logs-collector-mwdlj (21:07:05Z) logged no `no checkpoints file found` line and ingested 2122 kubernetes rows in its first ~53 s. Duplicate groups (`stats by (_stream_id, _time, _msg) count() as c`): [21:04:30, 21:07:00) 0 of 8433, boundary [21:06:30, 21:07:30) 0 of 1836, [21:07:10, 21:08:30) 0; [20:50, 21:03) max c stays 2 (the one-time empty-claim re-read, not a third copy)
- [verified] AC3 - kernel.log after the second re-create: 2 lines in [21:07, 21:10) against 21694 at the empty-claim start
- [observation] The only warn of the new pod: the deleted collector pod's own container log vanished before it was fully read - expected, it loses at most the old collector's last own lines
- [observation] Alertmanager: only Watchdog active after both re-creates; no counting log rule fired on the one-time re-read
- [follow-up] [[talos-kernel-log-to-victorialogs]] D4 named a PVC-backed checkpoint as the fallback for rollout re-fires - it is now in place; the age filter stays as the guard for a lost claim or the first start

## Open questions

- [resolved] Does a container restart (emptyDir kept) already resume from the checkpoint? Yes - the files stay and are synced every minute and on stop; only a pod re-create lost them
- [resolved] Option A: the chart accepts a persistentVolumeClaim in persistence.volume, and fsGroupChangePolicy OnRootMismatch applies to the local-hostpath claim (fsGroupPolicy File)

## Related

- relates_to [[talos-kernel-log-to-victorialogs]]
- relates_to [[observability]]
- relates_to [[victoria-logs-stack]]
