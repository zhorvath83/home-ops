---
title: AD-028-tailscale-remote-access
type: decision
permalink: docs/decisions/AD-028-tailscale-remote-access
decision_id: AD-028
topic: Remote LAN access - private Tailscale tailnet with the OpenWrt router as subnet
  router for the whole LAN, tailnet policy as OpenTofu code
status: active
decided_at: '2026-12-17'
decision: The owner's Mac reaches the home LAN from outside through a private Tailscale
  tailnet; the OpenWrt router is the only subnet router (tag:router) and advertises
  LAN_SUBNET, granted to the owner on every port, the router included (widened from
  three /32 targets on 2026-12-29); the policy file and split DNS live in provision/tailscale.
rationale: The access path must survive a broken cluster, so the endpoint sits on
  the router; the WAN IP is dynamic and the home IP stays unpublished, which rules
  out a DDNS-based WireGuard endpoint.
tradeoffs: Depends on the Tailscale coordination service; one active tailnet per Mac
  (the company tailnet is switched, not concurrent); a compromised owner login or
  tailnet device reaches the whole LAN; at home with the tailnet active LAN traffic
  may go through the router.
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
- [decision] The router advertises `LAN_SUBNET` (/24), auto-approved for `tag:router`; the owner's login is granted every port on it. Amended 2026-12-29 at the owner's request: full remote LAN access replaced the original three /32 targets (control plane tcp 6443/50000, envoy-internal tcp 443, k8s-gateway udp/tcp 53).
- [decision] Two independent filters: the tailnet policy grants only the owner's login, and only `LAN_SUBNET`; the router's fw4 `tailscale` zone (input ACCEPT, forward REJECT) has a single forwarding to `lan`, so the router and the LAN are open to the tailnet and the IoT subnet and WAN are not.
- [decision] Policy file and split DNS (`PUBLIC_DOMAIN` → k8s-gateway) are OpenTofu code in `provision/tailscale/` with encrypted state ([[AD-027-opentofu-encrypted-state]]); the OAuth client has `policy_file`, `dns`, `devices:core:read`, `devices:posture_attributes`, `webhooks` and no `auth_keys` (scopes are editable on the existing client in the console).
- [decision] Tailnet change alerting (added 2026-12-29): `tailscale_webhook.pushover` in `provision/tailscale/webhook.tf` pushes node create/delete/approval, key expiry, policy update, user events and `subnetIPForwardingNotEnabled` to a Pushover native webhook receiver (`op://Private/Tailscale/pushover_webhook_url`); the Pushover selectors (title `Tailscale: {{0.type}} ({{count}} events)`, body `{{0.message}}`, URL `{{0.data.url}}`) live in the Pushover dashboard; the chain was verified end to end with an API test event on 2026-12-29. Tailnet Lock was considered and declined by the owner.
- [decision] The policy carries API-run tests (accept router, NAS, control plane, envoy-internal, k8s-gateway ports; deny an IoT subnet host) that gate every plan.
- [decision] Separate private tailnet with GitHub login; not Pocket ID (it runs in the cluster).
- [decision] `talosctl` resolves `k8s-cp0` remotely through a Mac `/etc/hosts` line written by `just talos hosts-entry`, not split DNS for `lan` (that would need a router input rule, a tailnet-wide search path and dnsmasq `localservice=0`).

## Rationale

- [observation] A cluster-resident VPN (towonel agent, Tailscale operator, in-cluster Headscale) fails exactly when the cluster is broken.
- [observation] SNAT keeps the cluster untouched: envoy-internal's CNP admits RFC1918 sources only, and 100.64.0.0/10 is not RFC1918.
- [observation] Tailscale needs no inbound port, no DDNS and publishes no home IP; NAT traversal gave a direct path from a mobile hotspot.

## Tradeoffs

- [observation] Trust in the Tailscale coordination service (Tailnet Lock not enabled).
- [observation] One active tailnet per Mac: the company and private tailnets are switched with fast user switching; the WireGuard and Tailscale macOS apps cannot run at the same time (one NEPacketTunnelProvider).
- [observation] At home with the private tailnet active, LAN traffic may go through the router's tailscale0 instead of the local link; a stopped tailscaled on the router can cut it off until Tailscale is disconnected on the Mac.
- [observation] The Pushover receiver checks no `Tailscale-Webhook-Signature`: anyone holding the URL can push fake alerts (no network access); one notification per request, so a batched payload reports only its first event.
- [observation] A compromised owner login or tailnet device reaches every LAN host and the router's own services; the per-port blast-radius limit of the original /32 grants is gone.
- [observation] The control-plane IP is a literal in three places (Talos config, `locals.tf`, the uci template and the recipe) because cluster-settings does not carry it.

## Revisit when

- [revisit_when] A second remote device or user needs access (grants per user/device, Tailnet Lock).
- [revisit_when] The company Mac becomes MDM-locked to the company tailnet.
- [revisit_when] The LAN subnet changes: `LAN_SUBNET` in cluster-settings drives `locals.tf` and the `tailscale-up` routes; re-run `just openwrt tailscale-up` or `tailscale set --advertise-routes` on the router.

## Relations

- relates_to [[networking]]
- relates_to [[tailscale-remote-access]]
- relates_to [[AD-027-opentofu-encrypted-state]]
- relates_to [[cloudflare-tunnel-to-towonel]]
