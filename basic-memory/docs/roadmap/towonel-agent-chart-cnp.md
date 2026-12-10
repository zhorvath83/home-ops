---
title: towonel-agent-chart-cnp
type: roadmap
permalink: docs/roadmap/towonel-agent-chart-cnp
topic: Move the towonel-agent CiliumNetworkPolicy from the hand-written manifest into
  chart-generated HelmRelease networkpolicies.main once the towonel chart is built
  on bjw-s common >= 5.3.0 (AD-025)
status: planned
priority: low
scope: Replace kubernetes/apps/networking/towonel-agent/app/ciliumnetworkpolicy.yaml
  with values.networkpolicies.main (type cilium) in the towonel-agent HelmRelease,
  rule-for-rule, using the AD-025 retire -> add migration.
rationale: AD-025 makes chart-generated CNPs the carrier for bjw-s app-template-family
  workloads (selector derived from release + controller, no rename desync, schema
  checked at helm template time). The towonel-agent chart 1.16.0 depends on bjw-s
  common 5.1.0, which cannot render type cilium policies (that arrived in common 5.3.0),
  so the CNP stays hand-written until upstream bumps the dependency.
related_areas:
- networking
---

# towonel-agent CNP — move to the chart-generated form (AD-025)

## Metadata (observation-form, schema validation)

- [topic] Convert the towonel-agent CNP to HelmRelease networkpolicies.main when the chart supports it
- [status] planned — blocked on upstream
- [priority] low
- [created] 2026-12-10
- [effort] S
- [relates_to] [[AD-025-app-template-chart-generated-cnps]]
- [relates_to] [[AD-023-cnp-threat-model-audit]]
- [relates_to] [[networking]]

## Trigger

- [trigger] A towonel-agent chart release whose Chart.yaml depends on bjw-s `common` >= 5.3.0. Check with `helm show chart oci://codeberg.org/towonel/charts/towonel-agent --version <v>` on every Renovate bump of the towonel-agent OCIRepository.
- [fact] Baseline 2026-12-10: chart 1.16.0 depends on common 5.1.0 (helm show chart, digest sha256:08885a6c…f7a9).

## Current state (the policy to carry over)

- [fact] Hand-written CNP `towonel-agent` (app/ciliumnetworkpolicy.yaml), egress only, on a pod labelled custom-egress + allow-prometheus and WITHOUT allow-world (hardened 2026-12-10):
  - envoy-external endpoints TCP 10080/10443 (the origin)
  - toFQDNs towonel.dev + *.towonel.dev on TCP 443, TCP 80, UDP 7842 (hub, relay, relay-na, relay-apac)
  - toCIDRSet 0.0.0.0/0 except 10/8, 172.16/12, 192.168/16, 100.64/10 on UDP 51822 (edge iroh endpoints, handed out by the hub as IP literals)
- [fact] TowonelAgentEdgePathNotDirect (app/prometheusrule.yaml) guards the UDP 51822 pin: an upstream port change degrades the edges to the relay path.

## Plan

- [step] Verify the new chart passes `networkpolicies` through to common (helm template with a networkpolicies.main block renders a CiliumNetworkPolicy named towonel-agent).
- [step] Single controller `main`: omit `controller` (AD-025 selector rule). Check that the rendered endpointSelector (name + instance + controller labels) matches the live pod labels.
- [step] Chart schema limits (AD-025 tradeoffs): one peer kind per rule — the three rules above already use one peer kind each.
- [step] Migrate retire -> add in two commits (AD-025 migration constraint). Caution, specific to this app: with custom-egress and no allow-world, the CNP-less window leaves the agent with DNS-only egress, so public ingress drops until the add commit reconciles. Either temporarily put `egress.home.arpa/allow-world: "true"` back in the retire commit and remove it in the add commit, or run both commits back to back in a quiet window.
- [step] Verify after the add commit: `just k8s show-cnp-matrix`, towonel_agent_edge_path{path="direct"} == 1 for every edge, a Hubble DROPPED capture for the towonel-agent pod (only the known 10/8 UDP probes), and a public host opened from outside.
