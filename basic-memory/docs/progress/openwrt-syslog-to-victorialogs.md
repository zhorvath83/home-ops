---
title: openwrt-syslog-to-victorialogs
type: roadmap
permalink: docs/progress/openwrt-syslog-to-victorialogs
status: done
topic: Stream the OpenWrt router syslog into VictoriaLogs (native UDP syslog listener
  behind a router-only LoadBalancer), keeping the USB-pendrive log as the local fallback
priority: medium
scope: VictoriaLogs chart syslog UDP listener (:5140, stream fields, decolorize, remote
  IP, Europe/Budapest timezone), a separate router-only LoadBalancer Service (514/udp,
  Cilium LB-IPAM IP, externalTrafficPolicy Local), a cluster-settings IP variable,
  a CNP ingress rule from ROUTER_IP only, router-side logread remote config (log_ip/log_port/log_hostname)
  persisted in my-scripts-and-configs, optional vmalert-logs rules on router log patterns.
rationale: The 2026-12-15 router incident lost its onset because the pendrive log
  rotated at 1 MB (fixed on 2026-12-15, now 2x20 MB). Router logs live only on the
  router, are not searchable next to the cluster logs and are not alertable. VictoriaLogs
  already runs (14d retention), has a native syslog receiver, and vmalert-logs evaluates
  LogsQL rules, so the router plane can join the existing log platform without a new
  component.
options:
- VictoriaLogs native syslog UDP listener + dedicated router-only LoadBalancer Service
  — PROPOSED
- Syslog TCP instead of UDP (logread has no buffering on TCP either; adds reconnect
  semantics, no real gain while the pendrive stays) — not chosen
- Relay with a buffer (vlagent / vector / rsyslog on the NAS) — rejected for now,
  an extra component for a low-volume source
- Switch the chart Service to LoadBalancer — rejected, it would expose :9428 (query
  + ingest API) on the LAN and bypass gateway-oidc
- Replace the pendrive log with the stream — rejected, the stream dies in exactly
  the failure class seen on 2026-12-15
related_areas:
- observability
- networking
---

> Originally at `docs/roadmap/openwrt-syslog-to-victorialogs`. Moved to `docs/progress/` upon completion per the project's "Fully implemented roadmap items → progress/" convention; the separate execution progress note was merged in as the Execution log section.

# OpenWrt router syslog → VictoriaLogs

## Metadata (observation-form, schema validation)

- [topic] Stream the OpenWrt router syslog into VictoriaLogs, pendrive log kept as fallback
- [status] done — Phases 1-3 delivered and verified live 2026-12-16 (6e6c330a8, router uci, 28e9a3506); router config declared in provision/openwrt/uci (feeace743); rc.local and the root crontab declared in provision/openwrt/files (fd0b8d79d, 603d8876b; reboot now weekly, Sunday 03:30); early-boot check done 2026-12-17 (stream starts at ~18 s kernel uptime, pendrive at ~14 s; full boot only in the RAM ring buffer); follow-up outside scope: operator `just openwrt apply` for the weekly-reboot crontab (router still reboots daily). Execution log below.
- [priority] medium
- [researched_at] 2026-12-16
- [effort] S
- [relates_to] [[observability]]
- [relates_to] [[networking]]
- [relates_to] [[router-ethernet-stall-hw-offload]]
- [relates_to] [[victoria-logs-stack]]

## Background — the 2026-12-15 router incident

- [fact] 2026-12-15 02:05–17:24 the router (ASUS TUF-AX6000, OpenWrt 25.12.6) lost its whole wired Ethernet data plane: WAN PPPoE got no PADO for 15 h, the cluster could not reach the router or the NAS (by IP), and the node's DHCP went unanswered; CPU, logging and Wi-Fi kept working. A router reboot fixed it. The 2026-12-18 recurrence and the root-cause analysis are in [[router-ethernet-stall-hw-offload]].
- [fact] The onset (02:05) was lost: the pendrive log (/mnt/sda1/syslog/system.log) rotated at log_size=1024 KB with one .old, about 2–3 h of history.
- [fact] Fixed on the router on 2026-12-15 (declared in git since 2026-12-16, reboot changed to weekly): log_size=20480, log_buffer_size=1024, cronloglevel=8, rc.local log reload guarded by a /mnt/sda1 mount check, daily reboot at 03:30. Backups of the previous files: /mnt/sda1/backups/manual-20261215-pre-log-reboot/ on the router.

## Requirements

- [requirement] Keep the pendrive log as the local record; the stream is an addition, not a replacement.
- [requirement] Only the router may write into the syslog listener (syslog is unauthenticated).
- [requirement] No LAN exposure of the VictoriaLogs HTTP API (:9428); it stays behind envoy-internal + gateway-oidc.
- [requirement] Correct timestamps (the router sends RFC3164 local time with no year and no timezone).
- [requirement] No new secret, no plaintext sensitive identifier in the repo.
- [requirement] No router reboot needed to apply; the router change is persisted in my-scripts-and-configs (OpenWRT/provision).

## What we gain

- Router logs next to the cluster logs, 14 d retention, LogsQL search in vmui / Grafana (existing VictoriaLogs datasource).
- Log-based alerts on router events through the existing vmalert-logs (for example PPPoE discovery failures).
- A second copy of router logs that survives a pendrive failure.

## What we lose / accept

- [limit] UDP has no delivery guarantee and logread does not buffer: lines sent while VictoriaLogs restarts (Talos upgrade, node reboot, pod restart) are lost from the stream. The pendrive keeps them.
- [limit] In the 2026-12-15 failure class (router wired data plane dead) the stream carries nothing; only the pendrive records it.
- [limit] Early boot lines are probably not streamed: in a live test only lines after "Logread connected" arrived and the -l replay did not. Verify in Phase 2.
- [accept] A LAN host could spoof the router IP at L2; the LAN is trusted, and the CNP limits sources to ROUTER_IP.
- [accept] Router logs carry LAN hostnames and MAC addresses (DHCP); VictoriaLogs is behind gateway-oidc, same as the cluster logs.

## Current state (verified 2026-12-16)

### Router

- [fact] OpenWrt 25.12.6 (r33311), logd -S 1024, file logger `logread -f -F /mnt/sda1/syslog/system.log -S 20480`; log_proto=udp is set but there is no log_ip, so no remote logger runs.
- [fact] /etc/init.d/log starts a separate "logremote" logread instance when log_ip is set (-r ip port, -u for udp, -h hostname). The hostname defaults to the kernel hostname ("OpenWrt").
- [fact] Wire format captured live (UDP to a test listener): `<13>Dec 16 11:07:00 openwrt sltest: remote syslog format probe` — RFC3164, local time (CET), no newline per datagram.
- [fact] ctrld (DNS proxy) writes ANSI colour codes into its messages.
- [fact] Volume estimate: about 1–5 MB/day normally, about 12 MB/day during an outage (ctrld and pppd error spam), measured on 2026-12-15.

### Cluster

- [fact] VictoriaLogs v1.55.0 from chart victoria-logs-single 0.13.14 (kubernetes/apps/observability/victoria-logs/app/), headless Service victoria-logs-server :9428, 10Gi PVC, 14d retention, runs as uid 1000 (cannot bind ports below 1024).
- [fact] No syslog listener is configured today.
- [fact] The chart supports syslog natively: the server.syslog.udp list (name, value, streamFields, ignoreFields, decolorizeFields, extraFields, tenantID, useLocalTimestamp, useRemoteIP). Rendered with a test override it produced --syslog.listenAddr.udp, --syslog.streamFields.udp and --syslog.decolorizeFields.udp args, a UDP containerPort and a syslog-udp port on the headless Service. If extraArgs sets syslog.listenAddr.*, the list is ignored, so the listener goes in server.syslog.udp only.
- [fact] VictoriaLogs flags: streamFields and decolorizeFields take a JSON array; the default stream fields are hostname, app_name, proc_id; syslog.timezone is a global flag (default "Local", and the container runs in UTC); useRemoteIP stores the sender in remote_ip.
- [fact] CNP victoria-logs (app/ciliumnetworkpolicy.yaml) allows ingress only from kubelet probes, the collector, crowdsec, grafana and vmalert-logs, all on :9428.
- [fact] LB-IPAM pool ${LB_IP_POOL_START}–${LB_IP_POOL_STOP} (.15–.25); in use: .18 envoy-internal, .19 k8s-gateway. The router DHCP dynamic range starts at .200. 192.168.1.20 has no service, no static lease and no neighbour entry.
- [fact] Patterns to reuse: the lbipam.cilium.io/ips annotation (envoy-gateway/config/gateway-internal.yaml), externalTrafficPolicy Local (k8s-gateway, envoy-internal), fromCIDR ingress (envoy-gateway/config/ciliumnetworkpolicy-internal.yaml); the L2 announcement policy selects every Service unless it is labelled policy.cilium.io/exclude=true.

## Design (proposed)

- [design] D1 Transport: UDP syslog RFC3164 from the router's own logread; nothing gets installed on the router.
- [design] D2 Listener via chart values: server.syslog.udp = [{name: syslog-udp, value: ":5140", streamFields: '["hostname","app_name"]', decolorizeFields: '["_msg"]', useRemoteIP: true}] and server.extraArgs syslog.timezone: Europe/Budapest. Port 5140 because the pod is non-root; proc_id is left out of the stream fields so that each pppd PID does not open a new stream.
- [design] D3 Exposure: a separate Service manifest in victoria-logs/app/ (not the chart Service): type LoadBalancer, annotation lbipam.cilium.io/ips: ${VICTORIA_LOGS_SYSLOG_IP}, externalTrafficPolicy Local (keeps the router source IP for the CNP and remote_ip), port 514/UDP → targetPort syslog-udp, selector matching the victoria-logs-single server pod.
- [design] D4 New cluster-settings variable VICTORIA_LOGS_SYSLOG_IP: "192.168.1.20" (free per the checks above; confirm against the AD-016 history first).
- [design] D5 CNP: add an ingress rule to CNP victoria-logs: fromCIDR ${ROUTER_IP}/32, toPorts 5140/UDP.
- [design] D6 Router: uci system log_ip=<VICTORIA_LOGS_SYSLOG_IP>, log_port=514, log_proto=udp, log_hostname=openwrt; then /etc/init.d/log restart. A second logread instance starts and the file logger stays.
- [design] D7 Optional: a vmalert-logs rule group openwrt (type vlogs), for example OpenWrtPPPoEDiscoveryFailing on "Timeout waiting for PADO" in `{hostname="openwrt", app_name="pppd"}` over a 10m window, severity warning. It is delivered only after the WAN is back, because Pushover goes out through the router.

## Plan

### Phase 1 — Cluster side

- [step] HelmRelease values (D2), Service manifest (D3) added to app/kustomization.yaml, cluster-settings variable (D4), CNP rule (D5).
- [step] Validate locally (kustomize build of the app path, pre-commit hooks) before committing.
- [acceptance] The Service has EXTERNAL-IP 192.168.1.20; the pod args contain --syslog.listenAddr.udp=:5140, the streamFields/decolorizeFields/useRemoteIP flags and --syslog.timezone=Europe/Budapest.
- [acceptance] A test datagram from a non-router LAN host to 192.168.1.20:514 is NOT ingested (the CNP deny is visible in Hubble).

### Phase 2 — Router side

- [step] Apply D6 on the router; persist it in my-scripts-and-configs (OpenWRT/provision), together with the 2026-12-15 log/cron/rc.local/reboot changes.
- [acceptance] `logger -t vltest hello` on the router appears in VictoriaLogs under {hostname="openwrt", app_name="vltest"} within seconds, with _time within ±5 s of the router clock and remote_ip=192.168.1.1.
- [acceptance] ctrld lines contain no ANSI escape codes.
- [acceptance] After a router reboot, record which boot lines reached VictoriaLogs (documents the early-boot limit).

### Phase 3 — Optional alerting

- [step] D7 rule(s) in vmalert-logs/app/rules/openwrt.yaml, with the LogsQL checked in vmui before commit.
- [acceptance] The rule evaluates without error in vmalert-logs and returns results for a known past window.

## Open questions

- [resolved] 192.168.1.20 is free — last used as PLEX_IP, removed in 573c7eeb5 (2026-10-13); see the progress note.
- [resolved] Phase 3 is in scope, after Phase 2 (human decision 2026-12-16).
- [correction] D2 syslog.timezone is not needed: k8tz injects TZ=Europe/Budapest into the pod, so the container does not run in UTC.

## Sources

- https://docs.victoriametrics.com/victorialogs/data-ingestion/syslog/ (via Context7, /victoriametrics/victorialogs)
- victoria-logs-single chart 0.13.14 values and templates (helm show values / helm template, 2026-12-16)
- Router: /etc/init.d/log, logread -h, and a live UDP capture of the wire format (2026-12-16)

## Execution log

### Resolved open questions

- [decision] 192.168.1.20 is free: it was PLEX_IP until commit 573c7eeb5 (2026-10-13, plex removed, LoadBalancer pruned); live LoadBalancers hold only .18 (envoy-internal) and .19 (k8s-gateway); no reference in my-scripts-and-configs/OpenWRT/provision.

### Phase 1 — Cluster side

- [step] HelmRelease server.syslog.udp listener :5140, streamFields hostname+app_name, decolorize _msg, useRemoteIP (D2) — done locally
- [deviation] D2's syslog.timezone flag dropped: the roadmap fact "container runs in UTC" is wrong. k8tz injects TZ=Europe/Budapest and /etc/localtime into vlsingle (verified live 2026-12-16), so the default syslog.timezone=Local already parses RFC3164 as Budapest time; k8tz owns container timezone repo-wide (kubernetes/CLAUDE.md).
- [step] Service victoria-logs-syslog (app/service-syslog.yaml), LoadBalancer, lbipam VICTORIA_LOGS_SYSLOG_IP, externalTrafficPolicy Local, 514/udp -> syslog-udp (D3) — done locally
- [step] cluster-settings VICTORIA_LOGS_SYSLOG_IP "192.168.1.20" (D4) — done locally
- [step] CNP victoria-logs ingress fromCIDR ROUTER_IP/32 -> 5140/UDP (D5) — done locally
- [verified] helm template (chart 0.13.14) renders --syslog.listenAddr.udp=:5140, --syslog.streamFields.udp, --syslog.decolorizeFields.udp, --syslog.useRemoteIP.udp, containerPort syslog-udp 5140/UDP; kustomize build of app/ includes the Service; pre-commit all hooks passed.
- [verified] Live 2026-12-16 after push of 72e600add + Flux reconcile: Service victoria-logs-syslog EXTERNAL-IP 192.168.1.20 (514/UDP); pod args contain --syslog.listenAddr.udp=:5140, streamFields, decolorizeFields, useRemoteIP; log "started accepting syslog messages at :5140".
- [verified] CNP: 3 test datagrams from a non-router LAN host (192.168.1.100) to 192.168.1.20:514 -> Hubble DROPPED POLICY_DENIED world:192.168.1.100 -> victoria-logs-server-0 5140/UDP; LogsQL `_time:10m cnpprobe` returns 0 rows.
- [status] Phase 1 done.

### Phase 2 — Router side

- [step] Applied 2026-12-16 19:33 CET via SSH: uci system log_ip=192.168.1.20, log_port=514, log_proto=udp, log_hostname=openwrt; uci commit system; /etc/init.d/log restart. Two logread instances now run: the file logger (-F /mnt/sda1/syslog/system.log -S 20480) and the remote one (-h openwrt -r 192.168.1.20 514 -u). No pending uci changes before the edit.
- [verified] `logger -t vltest` lands in VictoriaLogs as {hostname="openwrt", app_name="vltest"}, _time equal to the router clock (18:33:50Z = 19:33:50 CET, 0 s skew), remote_ip=192.168.1.1, format rfc3164. Timezone handling via the k8tz TZ is confirmed.
- [verified] ANSI: a synthetic coloured line (logger -t ansitest with ESC[33m...) is stored as plain "WRN colour probe"; decolorizeFields works. ctrld itself had not logged since 08:26, so a real ctrld line is still to be seen.
- [fact] Lines logged before "Logread connected" are not streamed: a vltest line sent 1 s before the connect was lost (no replay). This confirms the early-line limit of the roadmap.
- [verified] Early-boot acceptance, measured on the 2026-12-17 03:30 reboot (the router still ran the daily crontab): both logread instances (pendrive pid 1552, remote pid 1553) start at ~11.4 s uptime (03:30:08 router clock); the remote one logs "Failed to send" at 03:30:08 and "Logread connected" at 03:30:11, neither line reaches VictoriaLogs. The first streamed boot line is kernel uptime 18.17 s (link-up of lan3/4/5, pppd connect); kernel 0-18 s is not in the stream. 194 lines reached VictoriaLogs for 03:29:50-03:40 CET, the shutdown sequence (crond reboot, procd shutdown, hostapd disconnects) included.
- [fact] The pendrive log has no early boot either: its first post-boot line is kernel 13.85 s, no "Booting Linux". The full boot from 0.000 s stays only in the RAM ring buffer (logread) until the next reboot.
- [fact] The pendrive logread starts at ~11.4 s, not ~30 s: the pendrive is mounted by then, and the backgrounded rc.local "log reload" at +30 s does not respawn the instances (pids unchanged), so it is a no-op when the mount was already there.
- [resolved] Persistence in git (2026-12-16, feeace743): a declarative uci starter now lives in home-ops. provision/openwrt/uci/system-log.uci.j2 holds the four remote-syslog `set` lines, log_ip rendered from cluster-settings VICTORIA_LOGS_SYSLOG_IP; `just openwrt plan` (stage, `uci changes`, revert) and `just openwrt apply` (confirm, commit, reload_config, re-plan). Verified live: plan on the converged router says "matches"; a drifted template (log_port 515) shows `system.cfg01e48a.log_port='515'` and leaves no pending change; a pending foreign uci edit makes plan refuse; apply on the converged router is a no-op. The my-scripts-and-configs OpenWRT/provision scaffold is not used. The 2026-12-15 local log settings (log_size, log_buffer_size, cronloglevel, rc.local, reboot cron) are not declared yet. Extended 2026-12-16 (bad1db2f3) with the local log sizing from 2026-12-15: log_size 20480, log_buffer_size 1024, cronloglevel 8; plan on the router says "matches". log_file /mnt/sda1/syslog/system.log added in 42fdfd9b4, plan still "matches". Whole files added in fd0b8d79d: provision/openwrt/files/<path> mirrors /<path>; plan shows a unified diff (router -> git), apply overwrites in place (mode kept). First file: /etc/rc.local, its 30 s USB-mount log reload now backgrounded in a subshell so boot completion is not delayed. Applied 2026-12-16 by the operator (`just openwrt apply`: "Applied; router matches the declared config."); on the router /etc/rc.local is mode 644, passes `sh -n`, and line 5 is the backgrounded reload. Root crontab declared in 603d8876b (files/etc/crontabs/root): the reboot moves from daily to weekly, Sunday 03:30 (`30 3 * * 0`); the acme renew, local backup and package-list jobs are unchanged. apply now pushes only differing files and restarts cron after a crontab push (busybox crond rereads only on restart). [open] operator `just openwrt apply` for the crontab — not applied as of 2026-12-17 (the router rebooted at 03:30 on a Thursday, so the daily entry is still live); deferred by the operator. [verified] Boot-time effect of the backgrounded rc.local: see the early-boot entry above.

### Phase 3 — Optional alerting

- [decision] In scope, after Phase 2 (human, 2026-12-16). Validation option 1 chosen: no synthetic pppd line (it would page via Pushover and leave a fake record for 14 d).
- [step] vmalert-logs/app/rules/openwrt.yaml, group openwrt (type vlogs, 1m): OpenWrtPPPoEDiscoveryFailing = `_time:10m {hostname="openwrt",app_name="pppd"} "Timeout waiting for PADO" | stats count() as timeouts | filter timeouts:>=3`, severity warning; wired into the vmalert-logs-rules configMapGenerator. Commit 28e9a3506.
- [fact] Threshold basis: the 2026-12-15 pendrive log shows pppd retrying every ~35 s with "Timeout waiting for PADO packets" (daemon.warn), "Unable to complete PPPoE Discovery phase 1", "Exit." per attempt, about 17 timeouts per 10m during the outage; >= 3 skips a lone timeout around the 03:30 reboot.
- [verified] The live VictoriaLogs query runs without error (empty result); a same-shape analog on the vltest line returns {"timeouts":"1"} at >= 1 and nothing at >= 3. After push + reconcile, vmalert-logs /api/v1/rules shows the openwrt group: health ok, lastError empty, lastSamples 0.
- [limit] There is no historic PADO data in VictoriaLogs (the incident predates the stream), so the roadmap acceptance "returns results for a known past window" cannot be met; the first real match will come from the next PPPoE outage.
- [commit] Phase 1 code: 6e6c330a8
