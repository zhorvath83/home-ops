---
title: tailscale-remote-access
type: roadmap
permalink: docs/progress/tailscale-remote-access
topic: Remote cluster access from the owner's Mac through a private Tailscale tailnet,
  with the OpenWrt router as a least-privilege subnet router
status: done
priority: medium
scope: Tailscale on the OpenWrt router advertising three /32 routes (kube-apiserver
  + Talos API, envoy-internal, k8s-gateway DNS), a dedicated fw4 zone, tailnet policy
  + split DNS as OpenTofu code in provision/tailscale/, and the Mac client.
rationale: Remote access must work exactly when the cluster is broken, so the VPN
  endpoint lives on the router, not in the cluster. The WAN IP is dynamic and the
  home IP stays hidden since the towonel migration, so a DDNS-based WireGuard endpoint
  was dropped in favour of Tailscale (no open port, no DDNS).
related_areas:
- networking
---

> Originally at `docs/roadmap/tailscale-remote-access`. Moved to `docs/progress/` upon completion per the project's "Fully implemented roadmap items → progress/" convention.

# Tailscale remote access — router as least-privilege subnet router

## Metadata (observation-form, schema validation)

- [topic] Remote cluster access from the Mac via a private Tailscale tailnet, router as subnet router
- [status] done (2026-12-17): P0-P4 delivered, every acceptance criterion met from a mobile hotspot except sysupgrade survival, which is checked at the next `just openwrt upgrade`
- [priority] medium
- [created] 2026-12-17
- [effort] M
- [relates_to] [[networking]]
- [relates_to] [[AD-027-opentofu-encrypted-state]]
- [relates_to] [[cloudflare-tunnel-to-towonel]]

## Decisions (owner, 2026-12-17)

- [decision] Tailscale, not WireGuard: the WAN IPv4 is dynamic, the deSEC dedyn.io registration is suspended, and a Cloudflare DDNS token cannot be scoped below the whole zone. Tailscale needs no open port, no DDNS and keeps the home IP unpublished.
- [decision] Endpoint on the OpenWrt router (ASUS TUF-AX6000, OpenWrt 25.12.6, 4x A53, 496 MB RAM, 119 MB free overlay), NOT in the cluster: a cluster-resident VPN dies with the cluster, exactly when talosctl/kubectl are needed.
- [decision] Separate private tailnet; the Mac already has a company tailnet. Fast user switching, one active tailnet at a time is accepted (no simultaneous use needed).
- [decision] Tailnet config as OpenTofu code in provision/tailscale/ (pattern: pocket-id, cloudflare; encrypted state per AD-027), provider auth by OAuth client stored in 1Password.
- [decision] Tailscale account login: GitHub (with passkey/2FA). Pocket ID rejected as the tailnet IdP: it runs in the cluster.
- [decision] Headscale rejected: no OpenWrt package; in-cluster it has the same circular dependency, on OMV it needs its own public exposure.

## Rejected alternatives (evidence)

- [rejected] towonel raw UDP port + WireGuard in the cluster: the agent runs in the cluster; TCP/UDP services get no PROXY protocol; ports are supporter-gated (towonel.dev/docs/agent/tcp-udp).
- [rejected] WireGuard on the router + DDNS: dynamic IP; dedyn.io registration suspended (2026-12-17); DuckDNS reliability; publishes the home IP.
- [rejected] Sharing the router node into the company tailnet: shared nodes do not carry subnet routes (tailscale.com/kb/1084/sharing).
- [rejected] WireGuard app + Tailscale app simultaneously on macOS: only one NEPacketTunnelProvider runs at a time (Apple developer forums thread 687862).

## Design

- [design] Advertise only /32 routes: 192.168.1.11 (tcp 6443 kube-apiserver, tcp 50000 Talos API), 192.168.1.18 (tcp 443 envoy-internal), 192.168.1.19 (udp+tcp 53 k8s-gateway). Not the /24: at home the Mac would otherwise send all LAN traffic through the tailnet and the narrow grants would cut off the NAS and the rest.
- [design] Keep SNAT on subnet routes (Tailscale default): the envoy-internal CNP admits only RFC1918 sources (kubernetes/apps/networking/envoy-gateway/config/ciliumnetworkpolicy-internal.yaml:14); 100.64.0.0/10 would be dropped. With SNAT no cluster change is needed.
- [design] Router: package tailscale (1.106.4-r2 in the 25.12.6 feed, pulls kmod-tun); state in /etc/tailscale/ is a package conffile, so it survives sysupgrade. tailscale up with --accept-dns=false, --advertise-routes (the three /32), --advertise-tags=tag:router, a single-use preauthorized tagged key. No WAN port opened.
- [design] fw4: network interface on device tailscale0 in its own zone (input REJECT, forward REJECT), forward rules only to the three targets/ports above; the router itself is not reachable from the tailnet. Declared in provision/openwrt/uci/tailscale.uci.j2, applied by just openwrt plan/apply.
- [design] Tailnet policy (provision/tailscale/): replace the default allow-all; grants from the owner's user to the three targets/ports only; tagOwners for tag:router; autoApprovers for the three routes; tailscale_dns_split_nameservers horvathzoltan-domain (PUBLIC_DOMAIN) -> 192.168.1.19. Tagged node => no key expiry.
- [design] Mac: Tailscale app, private account added beside the company one (Settings > Accounts). Split DNS replaces any /etc/resolver file.

## Plan

- [step] P0 (owner): create the private tailnet with GitHub login + passkey/2FA; create an OAuth client (Settings > Trust credentials > Credential > OAuth) with policy_file (write), dns (write), devices:core:read, devices:posture_attributes (the last two are documented dependencies of policy_file); NO auth_keys scope. Store it as op://Private/Tailscale/terraform_oauth_client_id and terraform_oauth_client_secret (secret is shown once). Add the account on the Mac (check it is not MDM-locked to the company tailnet).
- [step] P1: provision/tailscale/ OpenTofu stack (policy incl. tagOwners tag:router + autoApprovers, split DNS), encrypted state per AD-027; tofu plan reviewed before apply. Policy goes live BEFORE any node joins.
- [decision] The router auth key is NOT created by OpenTofu: an auth_keys scope must be bound to tags at client creation, before tag:router exists, and it would leave a standing key-minting credential. The owner generates one single-use, preauthorized key with tag:router in the console (Settings > Keys) after P1.
- [step] P2: router package install, uci template, tailscale up with the key; just openwrt plan reviewed before apply.
- [step] P3: verification from a foreign network (phone hotspot).
- [step] P4: ADR AD-028 (remote access), networking area note update; move this note to docs/progress/ when done.

## Acceptance criteria

- [criterion] From a non-home network with the private tailnet active: kubectl get nodes and talosctl version succeed.
- [criterion] An internal hostname under PUBLIC_DOMAIN resolves to 192.168.1.18 on the Mac and an envoy-internal app loads.
- [criterion] Negative: from the tailnet the router (192.168.1.1 tcp 22/443), the NAS (192.168.1.10) and any other LAN host are NOT reachable.
- [criterion] tailscale ping to the router reports a direct path (not DERP-only) — informational, not blocking.
- [criterion] just openwrt plan and tofu plan report no drift after apply.
- [criterion] After a router sysupgrade the node reconnects without re-authentication.

## Execution log

- [done] 2026-12-17 P1: provision/tailscale/ applied (tailscale_acl.policy, tailscale_dns_split_nameservers.public_domain; 2 added); re-plan clean. Provider 0.30.0, lock verified (13 zh hashes). Policy tests pass at plan time.
- [done] 2026-12-17 P2: tailscale 1.106.4 installed on the router (+12 MB overlay); provision/openwrt/uci/tailscale.uci.j2 applied with just openwrt apply (also applied the pending weekly-reboot crontab from 603d8876b, owner-approved); fw4 check passes, forward_tailscale holds exactly the four accept rules then reject. Router joined via the new just openwrt tailscale-up recipe (key via op read on stdin into a 0600 tmpfs file, removed after); prefs: three /32 routes, tag:router, CorpDNS false, SNAT on, netfilter on. Routes auto-approved (PrimaryRoutes on the Mac).
- [evidence] 2026-12-17 from the Mac at home (the three /32 route via utun10, NAS via en0): tailscale ping direct via 192.168.1.1:41641 (5 ms); kubectl get nodes OK; talosctl version OK; mon.<PUBLIC_DOMAIN> resolves to 192.168.1.18 via split DNS and returns 302 (OIDC); negative: 192.168.1.11:10250, 192.168.1.18:80, 192.168.1.19:443 and the router tailnet IP :22/:443 all blocked.
- [decision] talosctl outside home: owner chose a Mac /etc/hosts line (192.168.1.11 k8s-cp0 k8s-cp0.lan) over split DNS for lan, which would have needed a router input rule, a tailnet-wide lan search path and dnsmasq localservice=0.
- [caveat] With the private tailnet active at home, the Mac reaches the three targets through the router, not directly; a stopped tailscaled on the router cuts them off until Tailscale is disconnected on the Mac.
- [evidence] 2026-12-17 from a mobile hotspot (en0 172.20.10.2, NAS unreachable): tailscale ping direct via the WAN IP :41641 (34 ms, no DERP); kubectl get nodes OK; talosctl by IP OK, by name fails without the hosts line ("produced zero addresses"); mon.<PUBLIC_DOMAIN> → 192.168.1.18 via split DNS, 302; kubelet 10250, envoy-internal 80 and router tailnet IP :22 blocked.
- [done] 2026-12-17 P4: [[AD-028-tailscale-remote-access]] written; networking area update appended.
- [done] 2026-12-17 talosctl by name off the LAN: new recipe `just talos hosts-entry` (idempotent, refuses a conflicting mapping, backs up /etc/hosts, needs sudo in a real terminal) pins `192.168.1.11 k8s-cp0 k8s-cp0.lan`; from the hotspot `talosctl version` and `talosctl health` pass.
- [pending] Sysupgrade survival: by design (/etc/tailscale/ is a package conffile, the daily package list feeds the reinstall script); verify at the next `just openwrt upgrade` with `tailscale status` on the router.
- [done] 2026-12-17 The used single-use key was cleared from `op://Private/Tailscale/router_auth_key` (field kept empty: a future re-join pastes a fresh key there for `just openwrt tailscale-up`). The CLI cannot edit that item (SSO field), so it is edited by hand.
