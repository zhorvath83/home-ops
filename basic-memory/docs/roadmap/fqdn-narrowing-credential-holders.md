---
title: fqdn-narrowing-credential-holders
type: roadmap
permalink: docs/roadmap/fqdn-narrowing-credential-holders
topic: FQDN-scoped internet egress for the pods that hold credentials or backup data
status: proposed
priority: low
scope: Move the credential and data holders from egress.home.arpa/to-internet open
  to listed, with an FQDN list in their own CNP - the backup plane (kopia UI, KopiaMaintenance,
  VolSync movers) through a shared to-s3 label, alertmanager, recyclarr, crosswatch and sure.
  Apps whose destination list is owned by their UI stay open.
rationale: AD-029 closed in-cluster lateral reach; internet exfiltration is the residual
  half of the AD-023 threat model. A compromised or supply-chain-poisoned pod with
  to-internet open can send its keys (S3, Pushover, arr API keys, provider tokens)
  or the backed-up data to any public host; a listed pod reaches only its legitimate
  endpoints.
related_areas:
- networking
- volsync-backup
- observability
- k8s-workloads
---

# fqdn-narrowing-credential-holders

Split out of [[network-policy-label-model]] (its optional Phase 8) on 2026-12-29, when that roadmap closed with Phases 0-7 live. The label model it builds on is [[AD-029-network-policy-label-model]]; the label legend is in [[networking]].

## Metadata (observation-form, schema validation)

- [topic] FQDN-scoped internet egress for the pods that hold credentials or backup data
- [status] proposed (2026-12-29)
- [priority] low

## Method

- [method] Classify every to-internet: open pod by who owns its destination list: image- or git-owned -> convert to listed; UI-owned (indexers, subtitle providers, notification agents, recipe URLs) -> keep open, converting installs a silent-breakage trap; DNS-blind (raw IPs, a resolver bypassing the L7 DNS proxy) -> structurally impossible.
- [method] Evidence before each conversion: a capture of the pod's real destinations over its whole cycle (a nightly job needs a run), as in the AD-029 phases.

## Scope

- [scope] Backup plane: kopia UI, KopiaMaintenance and the ReplicationSource/ReplicationDestination movers (moverPodLabels) through a shared to-s3 label and CCNP.
- [scope] alertmanager: api.pushover.net, hc-ping.com.
- [scope] recyclarr: github.com, raw.githubusercontent.com (radarr/sonarr already via service labels).
- [scope] crosswatch: only the providers actually enabled.
- [scope] sure-server and sure-worker (moved here from [[netpol-residual-hardening]] Phase 4 on 2026-12-30, its finding F5): financial data, app-native auth, internet-exposed on envoy-external without gateway OIDC, and both carry to-internet: open. Capture their internet destinations over a full cycle, the scheduled Sidekiq jobs included, then classify by the method above: image-owned destinations -> listed; UI-owned ones (user-configured providers) -> stay open with a one-line reason next to the label.
- [exception] Stay open, with a one-line reason next to the label: qbittorrent (DNS-blind peers), isponsorblocktv (DoH sidecar), prowlarr (UI-owned indexer concentrator - keeping it open is what lets sonarr/radarr reach trackers only through it), jellyfin (UI-owned plugins), mealie (scraping arbitrary URLs is the feature), speedtest-exporter (dynamic server pool), bazarr and wallos (UI-owned).

## Open decisions

- [decision-open] to-s3 names the OVH endpoint in git while 1Password owns it for the movers (backrest already names it in git). A region or endpoint change then breaks backups until the CCNP follows - write that coupling into the file comment, or find a way to keep one source.

## Rules

- [rule] One work unit per app: the label change and its CNP list in one commit; rollback is reverting that commit.
- [rule] netpol-guard G1 already enforces that a pod with an own FQDN list carries to-internet: listed and that listed never stands without its list.

## Acceptance criteria (proposed)

- [criterion] Every pod in scope carries to-internet: listed with its list, and a capture over a full cycle (incl. a nightly backup and Kopia maintenance) shows no HubblePolicyDeny for legitimate traffic.
- [criterion] Every exception keeps to-internet: open with a one-line reason next to the label.

## Relations

- split_from [[network-policy-label-model]]
- builds_on [[AD-029-network-policy-label-model]]
- relates_to [[networking]]
- relates_to [[netpol-residual-hardening]]
