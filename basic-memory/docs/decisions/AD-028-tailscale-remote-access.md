---
title: AD-028-tailscale-remote-access
type: decision
permalink: docs/decisions/AD-028-tailscale-remote-access
decision_id: AD-028
topic: Remote cluster access - private Tailscale tailnet with the OpenWrt router as
  a least-privilege subnet router, tailnet policy as OpenTofu code
status: active
decided_at: '2026-12-17'
decision: The owner's Mac reaches the cluster from outside through a private Tailscale
  tailnet; the OpenWrt router is the only subnet router (tag:router) and advertises
  three /32 targets on fixed ports; the policy file and split DNS live in provision/tailscale.
rationale: The access path must survive a broken cluster, so the endpoint sits on
  the router; the WAN IP is dynamic and the home IP stays unpublished, which rules
  out a DDNS-based WireGuard endpoint.
tradeoffs: Depends on the Tailscale coordination service; one active tailnet per Mac
  (the company tailnet is switched, not concurrent); at home with the tailnet active
  the three targets go through the router.
related_areas:
- networking
verified_against:
- provision/tailscale/policy.tf
- provision/tailscale/locals.tf
- provision/openwrt/uci/tailscale.uci.j2
- provision/openwrt/mod.just
- kubernetes/talos/mod.just
---

# AD-028 — Remote access through a private Tailscale tailnet, router as subnet router

## Metadata (observation-form, schema validation)

- [decision_id] AD-028
- [status] active
- [decided_at] 2026-12-17
- [topic] Remote cluster access from the owner's Mac

## Context

- [observation] The only public path is the towonel TLS-passthrough edge for HTTPS hosts; kubectl (6443) and talosctl (50000) had no remote path.
- [observation] The WAN IPv4 is dynamic (PPPoE) and not behind CGNAT; since the towonel cutover no public DNS record points at the home IP.
- [observation] Options weighed: towonel raw UDP port + WireGuard in the cluster; WireGuard on the router + DDNS (deSEC, DuckDNS, delegated subzone, Cloudflare); Headscale; Tailscale on the router; sharing a node into the company tailnet. Evidence and rejection reasons: [[tailscale-remote-access]].

## Decision

- [decision] Tailscale on the OpenWrt router (package `tailscale`), joined with a single-use, pre-approved, `tag:router` key through `just openwrt tailscale-up`; `--accept-dns=false`, SNAT on, no WAN port opened.
- [decision] The router advertises only /32 routes: control plane (tcp 6443, 50000), envoy-internal (tcp 443), k8s-gateway (udp/tcp 53). Never the /24: at home the Mac would route the whole LAN through the narrow grants.
- [decision] Two independent filters: the tailnet policy grants only the owner's login on those ports; the router's fw4 `tailscale` zone (input and forward REJECT) forwards only the same targets/ports, so the router itself is closed to the tailnet.
- [decision] Policy file and split DNS (`PUBLIC_DOMAIN` → k8s-gateway) are OpenTofu code in `provision/tailscale/` with encrypted state ([[AD-027-opentofu-encrypted-state]]); the OAuth client has `policy_file`, `dns`, `devices:core:read`, `devices:posture_attributes` and no `auth_keys`.
- [decision] The policy carries API-run tests (accept the granted targets, deny router/NAS/other ports) that gate every plan.
- [decision] Separate private tailnet with GitHub login; not Pocket ID (it runs in the cluster).
- [decision] `talosctl` resolves `k8s-cp0` remotely through a Mac `/etc/hosts` line written by `just talos hosts-entry`, not split DNS for `lan` (that would need a router input rule, a tailnet-wide search path and dnsmasq `localservice=0`).

## Rationale

- [observation] A cluster-resident VPN (towonel agent, Tailscale operator, in-cluster Headscale) fails exactly when the cluster is broken.
- [observation] SNAT keeps the cluster untouched: envoy-internal's CNP admits RFC1918 sources only, and 100.64.0.0/10 is not RFC1918.
- [observation] Tailscale needs no inbound port, no DDNS and publishes no home IP; NAT traversal gave a direct path from a mobile hotspot.

## Tradeoffs

- [observation] Trust in the Tailscale coordination service (Tailnet Lock not enabled).
- [observation] One active tailnet per Mac: the company and private tailnets are switched with fast user switching; the WireGuard and Tailscale macOS apps cannot run at the same time (one NEPacketTunnelProvider).
- [observation] At home with the private tailnet active, the three targets go through the router; a stopped tailscaled on the router cuts them off until Tailscale is disconnected on the Mac.
- [observation] The control-plane IP is a literal in three places (Talos config, `locals.tf`, the uci template and the recipe) because cluster-settings does not carry it.

## Revisit when

- [revisit_when] A second remote device or user needs access (grants per user/device, Tailnet Lock).
- [revisit_when] The company Mac becomes MDM-locked to the company tailnet.
- [revisit_when] A new remote target is needed: `locals.tf`, the uci template and the `tailscale-up` routes change together.

## Relations

- relates_to [[networking]]
- relates_to [[tailscale-remote-access]]
- relates_to [[AD-027-opentofu-encrypted-state]]
- relates_to [[cloudflare-tunnel-to-towonel]]
