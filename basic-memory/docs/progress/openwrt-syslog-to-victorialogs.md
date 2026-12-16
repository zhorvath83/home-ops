---
title: openwrt-syslog-to-victorialogs
type: progress-note
permalink: docs/progress/openwrt-syslog-to-victorialogs
status: in-progress
---

# openwrt-syslog-to-victorialogs — execution progress

## Metadata (observation-form)

- [topic] Execution state for the openwrt-syslog-to-victorialogs roadmap
- [status] in-progress — Phase 1 (cluster side) started 2026-12-16
- [roadmap] [[openwrt-syslog-to-victorialogs]] (docs/roadmap)
- [area] observability
- [created] 2026-12-16

## Resolved open questions

- [decision] 192.168.1.20 is free: it was PLEX_IP until commit 573c7eeb5 (2026-10-13, plex removed, LoadBalancer pruned); live LoadBalancers hold only .18 (envoy-internal) and .19 (k8s-gateway); no reference in my-scripts-and-configs/OpenWRT/provision.

## Phase 1 — Cluster side

- [step] HelmRelease server.syslog.udp listener :5140, streamFields hostname+app_name, decolorize _msg, useRemoteIP (D2) — done locally
- [deviation] D2's syslog.timezone flag dropped: the roadmap fact "container runs in UTC" is wrong. k8tz injects TZ=Europe/Budapest and /etc/localtime into vlsingle (verified live 2026-12-16), so the default syslog.timezone=Local already parses RFC3164 as Budapest time; k8tz owns container timezone repo-wide (kubernetes/CLAUDE.md).
- [step] Service victoria-logs-syslog (app/service-syslog.yaml), LoadBalancer, lbipam VICTORIA_LOGS_SYSLOG_IP, externalTrafficPolicy Local, 514/udp -> syslog-udp (D3) — done locally
- [step] cluster-settings VICTORIA_LOGS_SYSLOG_IP "192.168.1.20" (D4) — done locally
- [step] CNP victoria-logs ingress fromCIDR ROUTER_IP/32 -> 5140/UDP (D5) — done locally
- [verified] helm template (chart 0.13.14) renders --syslog.listenAddr.udp=:5140, --syslog.streamFields.udp, --syslog.decolorizeFields.udp, --syslog.useRemoteIP.udp, containerPort syslog-udp 5140/UDP; kustomize build of app/ includes the Service; pre-commit all hooks passed.
- [verified] Live 2026-12-16 after push of 72e600add + Flux reconcile: Service victoria-logs-syslog EXTERNAL-IP 192.168.1.20 (514/UDP); pod args contain --syslog.listenAddr.udp=:5140, streamFields, decolorizeFields, useRemoteIP; log "started accepting syslog messages at :5140".
- [verified] CNP: 3 test datagrams from a non-router LAN host (192.168.1.100) to 192.168.1.20:514 -> Hubble DROPPED POLICY_DENIED world:192.168.1.100 -> victoria-logs-server-0 5140/UDP; LogsQL `_time:10m cnpprobe` returns 0 rows.
- [status] Phase 1 done.

## Phase 2 — Router side

- [step] Applied 2026-12-16 19:33 CET via SSH: uci system log_ip=192.168.1.20, log_port=514, log_proto=udp, log_hostname=openwrt; uci commit system; /etc/init.d/log restart. Two logread instances now run: the file logger (-F /mnt/sda1/syslog/system.log -S 20480) and the remote one (-h openwrt -r 192.168.1.20 514 -u). No pending uci changes before the edit.
- [verified] `logger -t vltest` lands in VictoriaLogs as {hostname="openwrt", app_name="vltest"}, _time equal to the router clock (18:33:50Z = 19:33:50 CET, 0 s skew), remote_ip=192.168.1.1, format rfc3164. Timezone handling via the k8tz TZ is confirmed.
- [verified] ANSI: a synthetic coloured line (logger -t ansitest with ESC[33m...) is stored as plain "WRN colour probe"; decolorizeFields works. ctrld itself had not logged since 08:26, so a real ctrld line is still to be seen.
- [fact] Lines logged before "Logread connected" are not streamed: a vltest line sent 1 s before the connect was lost (no replay). This confirms the early-line limit of the roadmap.
- [pending] Early-boot acceptance: after the Sunday 03:30 reboot (weekly since 603d8876b, daily before), record which boot lines reached VictoriaLogs (query hostname:openwrt around 03:30-03:35). A manual reboot was not done because it would cut WAN.
- [resolved] Persistence in git (2026-12-16, feeace743): a declarative uci starter now lives in home-ops. provision/openwrt/uci/system-log.uci.j2 holds the four remote-syslog `set` lines, log_ip rendered from cluster-settings VICTORIA_LOGS_SYSLOG_IP; `just openwrt plan` (stage, `uci changes`, revert) and `just openwrt apply` (confirm, commit, reload_config, re-plan). Verified live: plan on the converged router says "matches"; a drifted template (log_port 515) shows `system.cfg01e48a.log_port='515'` and leaves no pending change; a pending foreign uci edit makes plan refuse; apply on the converged router is a no-op. The my-scripts-and-configs OpenWRT/provision scaffold is not used. The 2026-12-15 local log settings (log_size, log_buffer_size, cronloglevel, rc.local, reboot cron) are not declared yet. Extended 2026-12-16 (bad1db2f3) with the local log sizing from 2026-12-15: log_size 20480, log_buffer_size 1024, cronloglevel 8; plan on the router says "matches". log_file /mnt/sda1/syslog/system.log added in 42fdfd9b4, plan still "matches". Whole files added in fd0b8d79d: provision/openwrt/files/<path> mirrors /<path>; plan shows a unified diff (router -> git), apply overwrites in place (mode kept). First file: /etc/rc.local, its 30 s USB-mount log reload now backgrounded in a subshell so boot completion is not delayed. Applied 2026-12-16 by the operator (`just openwrt apply`: "Applied; router matches the declared config."); on the router /etc/rc.local is mode 644, passes `sh -n`, and line 5 is the backgrounded reload. Root crontab declared in 603d8876b (files/etc/crontabs/root): the reboot moves from daily to weekly, Sunday 03:30 (`30 3 * * 0`); the acme renew, local backup and package-list jobs are unchanged. apply now pushes only differing files and restarts cron after a crontab push (busybox crond rereads only on restart). [pending] operator `just openwrt apply` for the crontab. [pending] Boot-time effect is seen only after the next 03:30 reboot: the pendrive logread should still start ~30 s after boot.

## Phase 3 — Optional alerting

- [decision] In scope, after Phase 2 (human, 2026-12-16). Validation option 1 chosen: no synthetic pppd line (it would page via Pushover and leave a fake record for 14 d).
- [step] vmalert-logs/app/rules/openwrt.yaml, group openwrt (type vlogs, 1m): OpenWrtPPPoEDiscoveryFailing = `_time:10m {hostname="openwrt",app_name="pppd"} "Timeout waiting for PADO" | stats count() as timeouts | filter timeouts:>=3`, severity warning; wired into the vmalert-logs-rules configMapGenerator. Commit 28e9a3506.
- [fact] Threshold basis: the 2026-12-15 pendrive log shows pppd retrying every ~35 s with "Timeout waiting for PADO packets" (daemon.warn), "Unable to complete PPPoE Discovery phase 1", "Exit." per attempt, about 17 timeouts per 10m during the outage; >= 3 skips a lone timeout around the 03:30 reboot.
- [verified] The live VictoriaLogs query runs without error (empty result); a same-shape analog on the vltest line returns {"timeouts":"1"} at >= 1 and nothing at >= 3. After push + reconcile, vmalert-logs /api/v1/rules shows the openwrt group: health ok, lastError empty, lastSamples 0.
- [limit] There is no historic PADO data in VictoriaLogs (the incident predates the stream), so the roadmap acceptance "returns results for a known past window" cannot be met; the first real match will come from the next PPPoE outage.
- [commit] Phase 1 code: 6e6c330a8
