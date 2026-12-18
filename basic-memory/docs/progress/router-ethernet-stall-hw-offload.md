---
title: router-ethernet-stall-hw-offload
type: roadmap
permalink: docs/progress/router-ethernet-stall-hw-offload
topic: Silent stall of the router's whole wired Ethernet data plane (WAN + LAN) on
  2026-12-15 and 2026-12-18; mitigation by turning off hardware flow offloading
status: monitoring
priority: high
scope: Root-cause evidence for the two router outages, the hardware flow offloading
  switch-off declared in provision/openwrt/uci/firewall-offload.uci.j2, and the observation
  period that decides whether the hypothesis holds.
rationale: Two outages in three days, each fixed only by a manual reboot; while the
  wired plane is dead the stream to VictoriaLogs and every alert path are dead too,
  so the next one would again be noticed only by the owner.
options:
- Hardware flow offloading off, software offloading kept — CHOSEN (cheap, reversible,
  the only config-level suspect)
- Router-side watchdog (restart network or reboot after N min of PADO timeouts) —
  deferred, symptomatic only
- Firmware change (snapshot or downgrade) — deferred until the observation period
  ends
related_areas:
- networking
- observability
---

# Router wired data plane stall — hardware flow offloading off

## Metadata (observation-form, schema validation)

- [topic] Silent stall of the router's wired Ethernet data plane (eth0 LAN switch uplink + eth1 WAN), mitigated by turning off hardware flow offloading
- [status] monitoring — mitigation live on the router since 2026-12-18 (just openwrt apply by the owner; plan reports "Router matches the declared config."). Template not committed yet (owner decision 2026-12-18).
- [priority] high
- [created] 2026-12-18
- [relates_to] [[openwrt-syslog-to-victorialogs]]
- [relates_to] [[networking]]
- [relates_to] [[observability]]

## Incident 2026-12-18 (timeline, CET)

- [fact] 11:03:43 pppd: "No response to 5 echo-requests", "Serial link appears to be disconnected", connect time 1893.1 min (up since the 2026-12-17 03:30 reboot).
- [fact] 11:03:50 → 12:38: pppd retried 159 times, each "Timeout waiting for PADO packets" / "Unable to complete PPPoE Discovery phase 1" (~35 s cadence). No eth1 link-down in the kernel log: the WAN link stayed up, nothing came back on it.
- [fact] 11:03:51 → 12:38:33: zero router lines reached VictoriaLogs (5-minute buckets empty); Prometheus up{job="openwrt"} = 0 from ~11:04 to 12:38 — the cluster could not reach the router over the wired LAN.
- [fact] Cluster side in the same window: every outbound dial timed out (external-dns → api.cloudflare.com, VolSync → OVH S3, ctrld upstreams).
- [fact] Still alive during the outage: CPU, logging, cron, Wi-Fi; dnsmasq kept answering DHCP for Wi-Fi clients and the owner logged in to LuCI from the Mac at 11:04 and 12:35.
- [fact] lan4 flapped 11 times (link down/up ~3 s) between 11:05 and 11:57 — started after the onset, most likely a wired host reacting to the lost connectivity, not the cause.
- [fact] 12:38:35 manual reboot by the owner (node_boot_time_seconds); PPPoE up at 12:38:37, syslog stream and scrape back immediately.
- [fact] Pendrive log (/mnt/sda1/syslog/system.log) holds the whole window: ~21.4k lines, 15.9k of them tailscaled retries. No kernel error at all: no NETDEV WATCHDOG, no "transmit queue timed out", no mtk_soc_eth / mt7530 / PPE message.

## Pattern with 2026-12-15

- [fact] 2026-12-15 02:05–17:24 the same picture (see [[openwrt-syslog-to-victorialogs]] Background): no PADO for 15 h, cluster could not reach the router or the NAS by IP, CPU / logging / Wi-Fi alive, fixed by reboot. Onset lost to the then 1 MB pendrive log rotation.
- [observation] Both outages on OpenWrt 25.12.6 (r33311), kernel 6.12.112, ASUS TUF-AX6000 (MT7986).

## Analysis

- [observation] eth0 (2.5G fixed link to the MT7530 switch, i.e. all wired LAN ports) and eth1 (WAN, GPY211C PHY) are the two GMACs of the same frame engine, mtk_soc_eth 15100000.ethernet. Exactly these two died together; Wi-Fi to router-local services does not traverse the frame engine and survived.
- [hypothesis] Silent DMA / PPE stall of the MT7986 frame engine with hardware flow offloading on (flow_offloading_hw='1'). Not proven: no kernel trace exists, and no forum report with this exact no-log symptom was found. WED was already off (mt7915e wed_enable=N), so it is not a factor.
- [evidence] OpenWrt forum reports of Filogic/TUF-AX6000 instability that went away with software-only offloading: forum.openwrt.org/t/asus-tuf-gaming-ax6000-support/163002 (page 59), forum.openwrt.org/t/belkin-rt3200-linksys-e8450-wifi-ax-discussion/94302/2444.
- [rejected] ISP fault as the sole cause: it would not take down the wired LAN (cluster ↔ router) at the same moment.
- [rejected] Cable / port fault: eth1 never lost link, and the LAN outage covered every wired host, not one port.

## Mitigation (2026-12-18)

- [step] provision/openwrt/uci/firewall-offload.uci.j2 declares firewall.@defaults[0].flow_offloading='1' and flow_offloading_hw='0'; picked up by render-uci through the uci/*.uci.j2 glob.
- [verified] just openwrt plan before apply showed exactly one delta: firewall.cfg01e63d.flow_offloading_hw='0'; pre-commit hooks passed on the file.
- [verified] After the owner's just openwrt apply: plan says "Router matches the declared config."; uci shows flow_offloading='1', flow_offloading_hw='0'; nft flowtable ft no longer carries "flags offload"; no pending uci changes.
- [fact] After the apply the PPE still held hardware-bound flows: 1 BND entry from before the reload, and ~2 h later a second one (both UDP to remote :51822, counters rising) with no matching conntrack entry, while conntrack showed only [OFFLOAD] (software) and no [HW_OFFLOAD]. Likely the driver kept flows registered before the flowtable was re-created; a fw4 reload alone does not clear hardware offload state.
- [verified] 2026-12-18 ~15:14 CET router rebooted (owner-approved, over SSH). At 4 min uptime: WAN up, /sys/kernel/debug/ppe0/bind 0 BND entries, conntrack 0 [HW_OFFLOAD] / 68 [OFFLOAD], flowtable without "flags offload", ping to the internet OK. The observation period starts at this reboot.
- [accept] Routing now runs on the CPU (software fastpath); expected to be sufficient on 4x A53 for the ~1 Gbps PPPoE line — check CPU load under a full-speed download if throughput complaints appear.

## Acceptance / exit criteria

- [criterion] No wired-plane stall for at least 14 days after the 2026-12-18 ~15:14 CET reboot (clean PPE) with hw offload off → hypothesis accepted, status done.
- [criterion] If it recurs: before rebooting, capture ethtool -S eth0 / eth1 (install ethtool-full if missing), /proc/interrupts twice 10 s apart, and nft list flowtables, to tell RX from TX stall; then reconsider firmware change or a watchdog.

## Follow-ups

- [open] Commit firewall-offload.uci.j2 (owner deferred the commit).
- [open] Alerting gap: during this failure class the syslog stream and Pushover both go through the dead router, so OpenWrtPPPoEDiscoveryFailing cannot fire; only a router-local watchdog or an out-of-band notifier would cover it.
- [resolved] 2026-12-18 [[openwrt-syslog-to-victorialogs]] linked a router-reachability-probes note that never existed (not in git history either); both links now point to this note.
