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
- [status] in-progress (2027-01-02; proposed 2026-12-29)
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

- [decision] Resolved 2027-01-02 (D2): the endpoint is derived in git, not owned by 1Password. local.region in provision/ovh/buckets.tf feeds the tofu output s3_endpoint, which just ovh apply copies into the 1Password item the movers read. to-s3.yaml and buckets.tf point at each other in a one-line comment, so a region change moves both.

## Decisions (2027-01-02 review)

- [decision] D1 to-s3 scope: the VolSync movers (RS/RD moverPodLabels), KopiaMaintenance and the kopia UI take egress.home.arpa/to-s3 instead of to-internet; backrest and resticprofile drop their copied S3 FQDN list for to-s3 and keep to-internet: listed for hc-ping.
- [decision] D2 endpoint coupling: see Open decisions (resolved).
- [decision] D3 netpol-guard models the VolSync mover and maintenance pods from RS/RD/KopiaMaintenance moverPodLabels, and CI renders the three kinds, so S1 and G1 cover mover labels.
- [decision] D4 UI-owned destinations in crosswatch and sure are listed from the capture anyway; a newly enabled provider then surfaces as a HubblePolicyDeny alert, not a silent break.
- [decision] D5 scope gaps: cert-manager (Cloudflare DNS token, ACME account key) joins the scope as listed; radarr, sonarr, seerr and maintainerr become UI-owned exceptions.
- [decision] D6 one unit per commit straight to main, each verified live before the next.

## Review findings

- [finding] Kopia talks to S3 path-style, so to-s3 can only name the regional FQDN: a compromised mover can still write into a foreign bucket in the same OVH region. Accepted residual; bucket-level narrowing needs an L7 HTTP rule behind TLS interception.
- [finding] just volsync restore built its ad-hoc ReplicationDestination without moverPodLabels, so under the AD-029 default-deny its mover had no S3 egress. Fixed with to-s3 in the same unit as the movers.
- [finding] Live bootstrap RDs are frozen by kustomize.toolkit.fluxcd.io/ssa: IfNotPresent. After the mover unit 16 carry no moverPodLabels and 6 the legacy AD-023 allow-world label (the commit message of the unit wrongly says to-internet). Harmless: an RD mover runs only when its RD is created, and a new RD takes to-s3 from git. Recreating them is a separate decision.
- [finding] The KopiaMaintenance manual-trigger Job path applies moverPodLabels too (kopiamaintenance_controller.go, the Job template labels), so just volsync kopia-maintenance runs with the same grant as the CronJob.
- [finding] The roadmap reason for prowlarr (open so sonarr/radarr reach trackers only through it) assumed listed arrs; with the arrs as UI-owned exceptions the reason is its UI-owned indexer list.
- [finding] sure ImportMarketDataJob runs 22:00Z on weekdays only (0 22 * * 1-5): a full sure cycle needs a weekday-night capture.
- [finding] volsync-kopiur-migration: its W2 selector spec for kopiur movers (no podLabels) should target the to-s3 CCNP, and its D3 claim that the OVH endpoint stays out of git contradicts the repo (buckets.tf output, to-s3.yaml).
- [finding] Pre-existing, out of scope: sure-server and sure-worker egress to postgres:5432 and dragonfly:6379 drops as world in bursts after pod restarts (stale backend IPs, ~42k drops each over 14 days); open-webui (57.150.192.193:443, 22) and calibre-web-automated (140.82.121.5:443, 12) hit unlisted IPs. Follow-ups, not this item.

## Progress

- [progress] 10b5c7bd5 netpol-guard models mover pods: six new fixture cases seen failing first, 93/93 pass, Netpol Guard CI green on the 45 rendered mover CRs.
- [progress] 4d6e7ea09 to-s3 CCNP (s3.de.io.cloud.ovh.net and *.s3.de.io.cloud.ovh.net, TCP 443): Valid=True.
- [progress] cb97e40c5 RS/RD movers and the restore RD on to-s3: 22 live ReplicationSources carry it.
- [progress] bcdd0ae8f backrest and resticprofile take S3 from to-s3; egress unchanged.
- [progress] b66cc44aa alertmanager listed (api.pushover.net from notify/pushover v0.35.1, hc-ping.com from the capture): probes show pushover and hc-ping open, example.org closed; one pushover and one heartbeat sent, 0 failed.
- [progress] cc924f7f4 cert-manager listed (ACME directory, api.cloudflare.com from the v1.21.4 solver, DoH 1.1.1.1/1.0.0.1 by CIDR): CNP Valid; the controller skipped ACME re-verification on restart, so live proof is the next renewal of the networking wildcard certificate (2027-01-03 12:19Z).
- [progress] c694e4568 one-line open reasons on the twelve exceptions.
- [pending] kopia UI and KopiaMaintenance (to-s3), recyclarr, crosswatch, sure-server and sure-worker (listed).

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
