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

- [step] pending

## Phase 3 — Optional alerting

- [decision] In scope, after Phase 2 (human, 2026-12-16): write the LogsQL once real router logs are ingested.
- [commit] Phase 1 code: 6e6c330a8
