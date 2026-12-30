---
title: netpol-residual-hardening
type: roadmap
permalink: docs/progress/netpol-residual-hardening
topic: Residual network policy hardening after AD-029 - gateway proxy egress, fail-closed
  ingress default-deny, truthful labels, internet egress of exposed apps
status: done
priority: medium
scope: Four findings of the 2026-12-29 CNP security review. Make ingress-default-deny
  fail closed (every namespace except kube-system, flux-system and networking); drop
  the stale alertmanager from-gateway-internal label and make netpol-guard check the
  gateway labels in both directions; replace to-cluster on the two Envoy proxies with
  grants in the existing AD-029 carriers. The sure-server internet egress (F5) moved
  to fqdn-narrowing-credential-holders.
rationale: AD-029 holds and its structure is sound, but the most exposed pod in the
  cluster (envoy-external parses internet HTTP) carries the widest in-cluster grant,
  and netpol-guard I1 never looks at it because it is not labelled from-gateway-external.
  The namespace allowlist of ingress-default-deny fails open for any new namespace.
  One label still lies, which is exactly what AD-029 set out to remove.
options:
- A - one new label-less gateway-egress CCNP holding every proxy egress rule (rejected
  2026-12-30 - re-encodes the to-gateways hairpin, keeps the ingress mirror in a separate
  file that can drift, adds a carrier kind AD-029 does not have)
- B - keep to-cluster on the proxies and accept the node and platform-namespace reach
  (rejected - contradicts I1 for the most exposed pod)
- C - per-route egress generated from the HTTPRoutes (rejected - machinery for no
  extra containment, the callee ingress labels already decide)
- D - the existing AD-029 carriers - backend egress as a second spec of from-gateway-*,
  the OIDC hairpin through the to-gateways label, the proxies' own plumbing explicit
  in their CNPs (chosen 2026-12-30)
related_areas:
- networking
- k8s-workloads
- observability
---

> Originally at `docs/roadmap/netpol-residual-hardening`. Moved to `docs/progress/` upon completion (2026-12-30) per the project's "Fully implemented roadmap items -> progress/" convention.

# netpol-residual-hardening

Findings 1, 2, 5 and 6 of the CNP security review of 2026-12-29, run on the day [[network-policy-label-model]] closed and [[AD-029-network-policy-label-model]] became active. Finding 3 (shared Dragonfly) is [[dragonfly-tenant-isolation]]; finding 4 (router WAN address) was assessed in the same session: a to-internet pod reaches the router WAN address, uhttpd rfc1918_filter answers 403 and dropbear listens on the LAN address only; the rebinding controls are now declared in provision/openwrt/uci/dns-rebind.uci.j2.

The plan was reviewed on 2026-12-30 (repo + live); the owner accepted every proposal, and every follow-up stays in this item.

## Metadata (observation-form, schema validation)

- [topic] Residual network policy hardening after AD-029
- [status] done (2026-12-30, Phases 1, 2, 3a and 3b live; Phase 4 moved to [[fqdn-narrowing-credential-holders]] (D4); the 24h watches dropped (D5); was: proposed 2026-12-29)
- [decision] 2026-12-30 (owner) Do not wait for the Phase 1 24h watch before Phase 2; the watch keeps running alongside.
- [priority] medium
- [created] 2026-12-29
- [effort] M - Phases 1 and 2 are one commit each, Phase 3 is two (3a, 3b) with a capture between them; Phase 4 moved out (D4)
- [decision] 2026-12-30 (owner) Accept the plan review below; no new roadmap item for any follow-up.

## Review baseline (2026-12-29, repo + live)

- [strength] World egress is default-deny fleet-wide; to-cluster sits on three pods only (envoy-external, envoy-internal, prometheus); node grants are port-pinned; the PROXY v2 trust anchor, hubble-relay and the Prometheus API are closed; all 68 live CNP/CCNP objects are valid.
- [finding] F1 (medium) - envoy-external and envoy-internal carry egress.home.arpa/to-cluster (live pod labels). After an Envoy RCE the proxy reaches every node port (kubelet 10250, Talos apid 50000, etcd, controller-manager) and every ingress-open pod in kube-system, flux-system and networking (envoy-gateway xDS, source-controller artifacts, the notification-controller event endpoint, webhooks). The app namespaces add nothing because their ingress default-deny holds. These flows are allowed, so HubblePolicyDeny never fires.
- [finding] F1 guard gap - netpol-guard I1 checks only pods labelled from-gateway-external, so the proxies themselves are outside the rule that exists to contain internet-exposed pods.
- [finding] F2 (low-medium) - ingress-default-deny selects namespaces with an In list; default, kube-public, kube-node-lease and cilium-secrets are outside it today (no pods), and a new namespace starts ingress-open with no guard noticing.
- [finding] F5 (low) - internet-exposed pods with to-internet: open: jellyfin, mealie, sure-server. jellyfin and mealie are accepted exceptions in [[fqdn-narrowing-credential-holders]]; sure-server (financial data, app-native auth, no gateway OIDC) is in neither its scope nor its exception list.
- [finding] F6 (hygiene) - alertmanager carries ingress.home.arpa/from-gateway-internal although its envoy-internal route was removed; a live check of every from-gateway-* label against the route backends found this one stale grant. Its to-internet: open to api.pushover.net is already in the scope of [[fqdn-narrowing-credential-holders]].

## Plan review (2026-12-30, repo + live)

- [fact] F1, F2, F5 and F6 hold against the repo: to-cluster on both EnvoyProxy pod labels (envoy-gateway/config/envoy.yaml); the 15 repo namespaces are the 12 listed plus the three recovery-path ones; no default-deny namespace has a fromEntities cluster/world or an empty fromEndpoints ingress; the alertmanager label backs no route; sure-server and sure-worker both carry to-internet: open.
- [fact] Route backends in the ingress-open namespaces: echo-server (both gateway labels), hubble-ui (from-gateway-internal) and the flux webhook-receiver (flux-operator pods, unlabelable).
- [fact] Live: the EG controller pod carries control-plane=envoy-gateway and app.kubernetes.io/name=gateway-helm; xDS is 18000 (18001 ratelimit and 18002 wasm are unused, rate limiting is local); webhook-receiver selects app=notification-controller with targetPort http-webhook = 9292.
- [fact] Live 45 s capture: both proxies reached only coredns 53, pocket-id 1411 (a route backend with both gateway labels), crowdsec-bouncer 8080 and the EG controller 18000. No OIDC login ran in the window, so the idm hairpin to envoy-internal 10443 was not seen.
- [fact] Hubble policy-verdict events (event_type 5) carry egress_allowed_by with every policy that allowed the flow (e.g. notification-controller to the GitHub API: flux-system-egress, to-internet). Verdicts fire on new connections only, and the proxies' xDS, bouncer and backend connections are long-lived.
- [gap] lint-rendered I1 and I2 iterate the rendered workloads only; operator-made pods (Alertmanager, Prometheus, Grafana, CNPG, Dragonfly) and the Gateway proxies exist only in the modelled members, so a literal I2 mirror would miss the alertmanager case. Closed in Phase 2: I1-I3 run over the modelled members.
- [gap] After Phase 3 a backend's from-gateway-* label is the proxy's egress grant, but in the three ingress-open namespaces nothing requires it today: a new route there without the label would 503. Closed in Phase 2: I4.
- [gap] A NotIn selector also matches identities without the namespace label (reserved:health, reserved:host). Harmless on one node (host to local endpoint passes); with a second node the remote health probe would break. Closed in Phase 1: the Exists guard.

## Phase 1 - fail-closed ingress default-deny (F2)

- [step] ingress-default-deny.yaml: endpointSelector matchExpressions k8s:io.kubernetes.pod.namespace Exists AND NotIn [flux-system, kube-system, networking]; Exists keeps the label-less reserved identities out; the header comment says a new namespace starts closed.
- [step] Networking legend fact: ingress default-deny covers every namespace except the three recovery-path ones. AD-029 gets a dated D2 revision line, not a rewrite of D1/D2.
- [criterion] Live: the CCNP is valid; cilium-dbg endpoint list shows the health endpoint's ingress enforcement unchanged and ingress enforcement enabled on a throwaway pod in the existing default namespace (out-of-band kubectl run, deleted after); no new HubblePolicyDeny for 24h.
- [progress] 2026-12-30 live: commit d7bf7814d applied by the cilium-netpols Kustomization; the CCNP is Valid; cilium-dbg endpoint list is identical to the pre-deploy baseline (84 endpoints, reserved:health egress-only, reserved:host none); a netpol-probe pod in default got enforcement both (egress-only before) and was deleted; no POLICY_DENIED drop in the first 25 minutes. The 24h HubblePolicyDeny watch was dropped (D5).
- [fact] dns-egress (endpointSelector {}) already selects reserved:health, so that endpoint is egress-enforced today; harmless on one node, and the live evidence for the Exists guard.

## Phase 2 - truthful gateway labels, guard I3 and I4 (F6)

- [step] Drop ingress.home.arpa/from-gateway-internal from the alertmanager podMetadata in the kube-prometheus-stack HelmRelease.
- [step] netpol-guard lint-rendered.sh: I2 moves to the modelled members, and the new I3 mirrors it for envoy-internal - a member labelled from-gateway-internal must be selected by a Service that backs an envoy-internal HTTPRoute.
- [step] netpol-guard I4 (route to label): every rendered Service backing an envoy-X HTTPRoute selects a member labelled from-gateway-X; a backend the render cannot see (flux-operator's webhook-receiver) is an exemptions.yaml entry whose control names the explicit egress rule in the proxy CNP.
- [criterion] lint-rendered passes on the full render; fixtures: a stale from-gateway-internal label fails I3 on an Alertmanager CR and on a Deployment; a route backend without its label fails I4; netpol-guard tests green; live: alertmanager still reachable from grafana, silence-operator and flux notification-controller.
- [progress] 2026-12-30 live: commit d84c2e042 (CI Netpol Guard, Flate and Route Auth Guard green). On the real render before the label removal the new guard failed exactly I3 on the Alertmanager and I4 on flux-system/webhook-receiver; after it: 11 exposed pods (grafana now counted), 41 gateway route backends, the webhook-receiver I4 exemption. Tests 82/82, the 10 new cases each seen failing first. The alertmanager pod rolled without the label; its BPF policy allows grafana, silence-operator and notification-controller on 9093 and prometheus on any port, with no entry for envoy-internal.
- [fact] I4 exemptions are keyed <namespace>/<service>; lint-rendered owns the staleness of I3/I4 exemptions, lint.sh keeps the registry checks and the I1/I2 staleness. The grafana-operator Service is modelled as <cr>-service selecting app=<cr> (live: grafana-service selects app=grafana).

## Phase 3 - the proxies leave to-cluster (F1, option D)

- [step] 3a, one commit, to-cluster still on the proxies, so it narrows nothing:
  - from-gateway-external and from-gateway-internal become two-spec CCNPs: spec 1 is the current ingress rule; spec 2 selects the owning proxy (matchLabels namespace networking, app.kubernetes.io/name=envoy, gateway.envoyproxy.io/owning-gateway-name) with egress to every pod carrying the label, any namespace, no port list (D1).
  - Both EnvoyProxy pod labels add egress.home.arpa/to-gateways: "true" for the idm OIDC hairpin (coredns rewrites idm.* to the envoy-internal Service).
  - ciliumnetworkpolicy-external/-internal.yaml gain an egress section: EG controller (control-plane=envoy-gateway) 18000 for xDS; crowdsec-bouncer 8080 for ext_authz; envoy-external only: flux-system app=notification-controller 9292 for the github-webhook route. The header comment names the egress sources in one line.
- [step] Capture across the 3a rollout: the label change restarts both proxies, so every upstream connection is new. Start just k8s hubble-live-capture before the reconcile, then run an OIDC login on each gateway, a GitHub webhook delivery, a CrowdSec check and one request per route.
- [criterion] 3a (revised 2026-12-30, see the finding below): every proxy egress policy verdict captured across the rollout is still allowed once the to-cluster selectors are removed from the proxy's realized policy (cilium-dbg endpoint get + policy selectors), while a negative control is denied; and every live route backend pod identity is in its gateway's from-gateway-* egress selector.
- [finding] egress_allowed_by cannot prove 3a while to-cluster is still on the proxy. to-cluster and the from-gateway-* spec 2 merge into one 0/ANY L4 filter; an identity that both select yields a single (identity, ANY) policy-map key, and Hubble names only to-cluster for it. Measured: every backend verdict listed to-cluster alone, though the realized filter is derived from both. Port-specific rules (xDS, ext_authz, webhook, DNS) keep their own key and are named correctly.
- [progress] 2026-12-30 live: commit e29ef34fa, pushed 16:22Z; both proxies rolled, ready 16:22:43Z; CCNPs and CNPs Valid. Realized egress on both proxy endpoints: dns-egress 53, the own CNP 18000 + 8080 (+ 9292 on envoy-external), to-gateways 10443, and 0/ANY from from-gateway-* + to-cluster. Capture: just k8s hubble-live-capture 3600 from 16:21Z, plus one request per envoy-internal route through the VIP and a GitHub push webhook through the new envoy-external (16:25Z, 200).
- [progress] Replay without to-cluster allowed 273/273 envoy-external and 290/290 envoy-internal egress verdicts; the negative controls (wallos through the envoy-external policy, prometheus 9090 through both, crowdsec-bouncer 9090) were denied. Live coverage: 11/12 envoy-external and 29/29 envoy-internal backends are in the spec-2 selector; the twelfth, flux-system/webhook-receiver, is the I4 exemption, allowed by the 9292 rule. The to-gateways selector selects the envoy-internal proxy identity on both proxies.
- [progress] The full 60 min capture (16:21-17:21Z) replayed the same way: 1428/1428 envoy-external and 1436/1436 envoy-internal egress verdicts allowed without to-cluster, no drop from either proxy, no OIDC token call in the window.
- [progress] 2026-12-30 18:54Z capture with an OIDC login through each gateway (closes the pre-3b open item): envoy-external to envoy-internal 10443 was FORWARDED with egress_allowed_by to-gateways; the window replayed 104/104 envoy-external and 129/129 envoy-internal verdicts allowed without to-cluster, no drop.
- [fact] envoy-internal's own token call goes to the envoy-internal Service (a SOCK trace event names it) and socket-LB translates it to the proxy's own pod IP, so it stays in the pod network namespace and gets no policy verdict. to-gateways on envoy-internal still matters while a rolling update runs two proxy pods.
- [step] 3b, one commit: drop egress.home.arpa/to-cluster from both EnvoyProxy pod labels; netpol-guard I1 extends to the Gateway members, so to-cluster, to-kubelet and to-talos-api cannot return on a proxy; legend: to-cluster is prometheus only, and the proxy row names its three egress carriers.
- [criterion] 3b live: every route answers on both gateways (OIDC login, github-webhook, a CrowdSec ban test), zero HubblePolicyDeny egress from either proxy for 24h, and a probe from the envoy-external pod to the node on 10250 is dropped.
- [rollback] 3b: re-add the to-cluster label. networking is outside ingress default-deny, so a miss shows as a 503 on one route plus an egress drop from the proxy and cannot block its own revert. If the miss is the github-webhook route, the revert lands on the 1h GitRepository interval unless flux reconcile source git is run by hand.

- [progress] 2026-12-30 3b live: commit 0f7670be8 (CI Netpol Guard, Flate, Route Auth Guard green); both proxies rolled at 19:12:39Z without to-cluster. Realized egress: the 0/ANY filter derives from from-gateway-* alone; the BPF policy map holds no egress entry for reserved:host, kube-apiserver or remote-node, so the node (10250 included) is unreachable. Hubble now names the real carriers (from-gateway-*, the proxy CNP for bouncer and xDS, dns-egress); no drop from either proxy after the rollout.
- [progress] 3b routes: all 31 envoy-internal routes through the VIP answer as in 3a; all 13 envoy-external routes through the public edge answer, the open ones from their backend. netpol-guard I1 now covers the Gateway proxies and L2.1 fails a render without a Gateway; on the real render it failed exactly both Gateways before the label removal, rc 0 after; tests 86/86, the four new cases seen failing first.
- [progress] 3b OIDC: the LAN login through envoy-internal succeeded (oauth.logged_in, 19:26:48Z); the login through envoy-external succeeded at 19:29:38Z (oauth.logged_in), its token call a FORWARDED envoy-external to envoy-internal 10443 verdict with egress_allowed_by to-gateways. A first phone attempt (19:17Z) stopped at the HU-only geo gate (403 rbac_access_denied on idm from two client addresses outside the HU GeoIP ranges, likely iCloud Private Relay), unrelated to 3b.
- [decision] 2026-12-30 (owner) The CrowdSec ban test and the 10250 probe are replaced by equivalent evidence: ext_authz is fail-closed (failOpen: false), so every route answering from its backend proves the proxy-to-bouncer path, and the BPF policy map shows no egress entry for the node identities.
- [progress] 3b webhook: the GitHub push delivery of the 3b docs commit (19:31:24Z) reached notification-controller 9292 through the new envoy-external (200; Hubble verdict FORWARDED by the envoy-external CNP), and Flux applied that revision.
- [progress] Close (2026-12-30 19:45Z, D5): Prometheus over the last 6h shows no policy-denied drop from either proxy or in the Phase 1 scope. The window held only drops unrelated to this item: towonel-agent UDP to its peers' private candidate addresses (a constant 6480/h, already before Phase 1), ICMP to qbittorrent (already before Phase 1), and one HubblePolicyDeny for open-webui egress to a public address (16:23-16:26Z), which is open-webui's own internet grant.

## Phase 4 - sure-server internet egress (F5)

- [moved] 2026-12-30 (owner, D4) to [[fqdn-narrowing-credential-holders]], whose scope now holds sure-server and sure-worker with the capture-and-classify step and the listed-or-open criterion that stood here.

## Decisions

- [decision] D1 2026-12-30 (owner) The proxies' backend egress grants any port: the from-gateway-* ingress side has no port list either, so an egress-only port list would contain nothing, and the HTTPRoutes already name the ports.
- [decision] D2 2026-12-30 (owner) Phase 4 stays in this item.
- [decision] D3 2026-12-30 (owner) Phase 3 uses option D, the existing AD-029 carriers; option A is rejected.
- [decision] D4 2026-12-30 (owner) Phase 4 (sure-server and sure-worker internet egress) moves to [[fqdn-narrowing-credential-holders]]; supersedes D2.
- [decision] D5 2026-12-30 (owner) The Phase 1 and 3b 24h HubblePolicyDeny watches are dropped; the item closes on the live verification recorded above. HubblePolicyDeny remains the standing signal for a missed grant, and the Phase 3b rollback stays valid.

## Rules

- [rule] One phase per commit, each verified live before the next; Phase 3 is two commits (3a widens nothing, 3b removes to-cluster) with the capture between them, and needs break-glass readiness like any networking change.
- [rule] No public addresses or hostnames in the manifests; cluster-settings variables only.

## Relations

- builds_on [[AD-029-network-policy-label-model]]
- follows [[network-policy-label-model]]
- relates_to [[fqdn-narrowing-credential-holders]]
- relates_to [[dragonfly-tenant-isolation]]
- relates_to [[networking]]
