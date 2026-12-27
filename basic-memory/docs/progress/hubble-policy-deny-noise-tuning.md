---
title: hubble-policy-deny-noise-tuning
type: roadmap
permalink: docs/progress/hubble-policy-deny-noise-tuning
topic: Mute the benign HubblePolicyDeny classes (stale peer after a pod replacement,
  towonel edge ICMP) without hiding lasting or initiated denies
status: done
priority: medium
scope: Two new exclusions in the hubble_policy_denied_increase5m recording rule (egress
  to a just-vacated pod IP with an onset gate, ICMP ingress to towonel-agent) plus
  for 1m on HubblePolicyDeny. Follow-ups track the dead-redis-socket class it surfaced
  (sure, paperless) and the envoy reply-without-conntrack class.
rationale: Over 7 days (2026-12-19..26) half of the HubblePolicyDeny episodes were
  rollout transients or edge-outage symptoms, every one paged at critical. The earlier
  decision to defer rollout-transient tuning (observability area note) is reversed
  by the owner 2026-12-25.
related_areas:
- observability
- networking
options:
- A - generic vacated-pod-IP exclusion from kube_pod_info, onset gate, KSM guard,
  for 1m (chosen)
- B - per-source exclusions for prometheus, grafana-operator, victoria-logs-collector
  (rejected - whack-a-mole)
- C - mute egress to any destination without a namespace (rejected - too broad, would
  have hidden part of the sure incident)
- D - series-age gate (rejected - Hubble does not prune IP-context series, a recurring
  source/IP pair is never young)
- E - for 5m or a persistence threshold (rejected - drops every short real deny from
  a security alert)
- F - log-based vmalert rule on the flow log (deferred - sees TCP flags and policy
  name but not vacated IPs; candidate for class C)
---

> Originally at `docs/roadmap/hubble-policy-deny-noise-tuning`. Moved to `docs/progress/` upon completion per the project's "Fully implemented roadmap items → progress/" convention.

# HubblePolicyDeny noise tuning

## Metadata (observation-form, schema validation)

- [topic] Mute the benign HubblePolicyDeny classes without hiding lasting or initiated denies
- [status] done — 6f42762c8 pushed and live 2026-12-26 (Prometheus: both rules health=ok, alert for=60s); follow-ups dropped by the owner 2026-12-27
- [priority] medium
- [created] 2026-12-26
- [decision] 2026-12-25 (owner) option A for the stale-peer class with for 1m; towonel ICMP muted in the alert, not allowed in the CNP
- [closed] 2026-12-27: moved from docs/roadmap/ to docs/progress/; the two open follow-ups (dragonfly socket capture, class C) dropped by the owner, no further tracking

## Evidence — 7-day deny classes (2026-12-19..26)

Source: Prometheus ALERTS{alertname="HubblePolicyDeny"} + the cilium-agent flow log in VictoriaLogs (ports, TCP flags) + kube_pod_info history of every destination IP.

- [observation] Class A, stale peer after a pod replacement, 12 episodes, each 1-5 min, SYN only: grafana-operator to grafana:3000 (8, grafana was replaced every 4-5h until 2026-12-20 15:13), prometheus to cert-manager:9402 and postgres (2, Renovate bumps #4972 and #4981), victoria-logs-collector to victoria-logs:9428 (1, #4938), paperless to dragonfly (1)
- [observation] Class A', lasting stale peer: sure-server and sure-worker to the old dragonfly-0 IP 10.244.0.217:6379 from 2026-12-25 03:34 (dragonfly v2.1.0 to v2.2.1, #4921) for 34h, about 4 packets/s per socket; a real app fault, must keep paging
- [observation] Class B, towonel edge ICMP: ICMPv4 type 3 code 3 from edge-eu 54.36.18.175 and two OVH edges to towonel-agent during the 2026-12-24 12:17-14:48 edge outage; BlackboxProbeFailed already owns that outage
- [observation] Class C, envoy-internal replies without conntrack: 2 episodes (12-19 15:53, 12-20 08:23), ACK/PSH/FIN from :10443 to a LAN client ephemeral port, no cilium or envoy restart around them; the metric has no port or flag label, so a reply cannot be told from an initiated connection - left paging
- [observation] Class D, deliberate test: mealie and wallos to prometheus:9090 and apiserver:6443 on 2026-12-21 11:26-11:30, the live check of the exposed-app egress flip - must keep paging

## Design (chosen option A)

- [design] Stale-peer exclusion: an egress drop is muted when its destination_ip belonged in the last 15m to a pod that no longer exists (max_over_time(kube_pod_info{host_network="false"}[15m]) unless on (uid) kube_pod_info) AND the same series was not already increasing 10m earlier (onset gate)
- [design] Guard: and on () (count(kube_pod_info) > 0), so a kube-state-metrics outage does not turn every pod into a vacated one
- [design] host_network="false" instead of a pod-CIDR regex: the 7 hostNetwork pods carry the node IP 192.168.1.11, a vacated one would otherwise mute egress to the apiserver
- [design] for 1m on the alert: Cilium removes the endpoint before kube_pod_info loses the pod, so the first eval after a replacement is not yet excluded (seen once in the backtest, grafana-operator 12-19 22:09)
- [design] towonel ICMP: ingress ICMPv4/6 to towonel-agent-* muted like the qbittorrent ICMP exclusion; an allow in the CNP would buy nothing (QUIC does not need ICMP errors; iroh most likely uses unconnected UDP sockets - unverified)
- [tradeoff] A short real deny to a pod sitting on a recycled IP within 15m of its vacate is muted; a lasting one pages after about 10-12 min
- [tradeoff] Every real deny pages 1-2 min later
- [tradeoff] A recreated Service whose old ClusterIP is still cached by CoreDNS is not covered (seen only in the repro, 10.245.244.249)

## Verification

- [evidence] promtool: 10 new cases (26-35) in hubble-policy-deny_test.yaml - for boundary, towonel ICMP muted / TCP pages, vacated IP muted, the for-race, lasting stale peer pages, KSM-absent pages, hostNetwork IP pages, ingress pages, vacate older than 15m pages; all 35 pass, full suite passes, pre-commit passes
- [evidence] Mutation check: removing for, the onset gate, the KSM guard, the host_network filter, the egress scope, the 15m lookback (to 30m), the towonel exclusion or its ICMP scope each fails at least one case
- [evidence] Backtest of the exact recording expression from the file over 7 days: 72 episodes (old rule, no for) to 36 (new rule, for 1m); every class A and B episode gone, the residue is class A' (sure, as one continuous alert from 03:47 instead of 03:35 plus its IP-reuse duplicates), C, D and the repro's stale ClusterIP

## Follow-up — dead redis sockets after a dragonfly restart

- [observation] After the dragonfly-0 replacement sure kept 5 CLOSE_WAIT sockets (1 unread byte, keepalive timer) to the old IP and paperless 9 (no keepalive timer, silent until used - paperless wrote over two of them at 2026-12-26 00:00 local); both pods predate the event by days
- [observation] cilium-agent logged "Forcefully terminated sockets" for that backend (success=4 and success=1); the CLOSE_WAIT sockets survived it
- [hypothesis] The endless 4/s ACK stream is the keepalive retry path: netkit reports the policy drop to the sending stack synchronously, the kernel treats it as local congestion, retries every ~200 ms and never counts a probe, so the keepalive abort never comes (consistent with tr=02, retrnsmt=0, constant rate for 34h; no kernel trace)
- [evidence] Repro in a throwaway namespace (dragonfly v2.2.1 backend + Python client, sure-like egress CNP) did NOT reproduce: termination closed ESTABLISHED sockets (success=3), CLOSE_WAIT sockets made with CLIENT KILL (success=2), and both kinds after a cilium-agent restart (success=4); H1 "pods older than the agent restart are skipped" is refuted
- [open] Why production CLOSE_WAIT sockets were skipped is unexplained; one reading is that success=4 counted the 4 SYN_SENT sockets sure-worker opened to the old IP in the ~1s the service map still offered it
- [action] Done 2026-12-26: sure-server and sure-worker restarted, drops to the old IP stopped
- [action] Done 2026-12-26: paperless restarted, 0 sockets to the old IP afterwards (6 to the new one)
- [dropped] 2026-12-27 (owner): capture /proc/net/tcp of the dragonfly clients just before and after the next dragonfly upgrade, to see whether the CLOSE_WAIT sockets predate the termination; class A' keeps paging, so a recurrence is still visible
- [action] Repro manifest kept in the gitignored tmp/repro-sockterm.yaml

## Follow-up — class C

- [dropped] 2026-12-27 (owner): find why envoy-internal replies lose their conntrack entry (CT lifetime vs long-idle client connections) before deciding between muting and a flow-log rule; class C stays paging

## Relations

- relates_to [[observability]]
- relates_to [[networking]]
- relates_to [[promtool-unit-test-bar]]
