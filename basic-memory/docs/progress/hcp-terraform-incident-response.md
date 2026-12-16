---
title: hcp-terraform-incident-response
type: roadmap
permalink: docs/progress/hcp-terraform-incident-response
topic: Respond to the HCP Terraform (Terraform Cloud) security incident — contain
  the secrets held in our three remote states, restore Terraform operability, and
  remove the dependency
status: done
priority: high
scope: 'Short term: neutralise every credential that lives in the cloudflare, ovh
  and pocket-id states stored in HCP Terraform (org zhorvath83) and remove the Cloudflare
  resources left live by the unapplied decommission. Recovery and de-risk are owned
  by docs/progress/tofu-encrypted-state-migration.'
rationale: HashiCorp reported unauthorized access within HCP Terraform on 2026-12-09
  and suspended the service (status.hashicorp.com, impact critical, HCSEC-2026-64).
  Our states hold plaintext secrets (tunnel secret, S3 keys, OIDC client secrets).
  Until HashiCorp says otherwise, treat them as disclosed. The service outage also
  blocks every plan/apply.
options:
- Superseded - backend, engine and encryption options are owned by docs/progress/tofu-encrypted-state-migration
related_areas:
- cloudflare
- ovh-storage
- iam
- volsync-backup
- resticprofile-backup
---

> Originally at `docs/roadmap/hcp-terraform-incident-response`. Moved to `docs/progress/` upon completion per the project's "Fully implemented roadmap items → progress/" convention.

# HCP Terraform incident response — contain, recover, de-risk

## Metadata (observation-form, schema validation)

- [topic] Respond to the HCP Terraform security incident: contain the secrets in our remote states, restore Terraform, remove the dependency
- [status] done (2026-12-16): containment complete (AC1-AC4 met). Recovery and the HCP teardown were done in [[tofu-encrypted-state-migration]]: all stacks on encrypted OpenTofu state, HCP workspaces and org deleted. No HashiCorp notice reached the owner; the account is kept with no org, workspace or valid token.
- [priority] high
- [created] 2026-12-10
- [relates_to] [[cloudflare-tunnel-to-towonel]]
- [relates_to] [[cloudflare-api-token-migration]]

## Trigger (evidence, 2026-12-10)

- [fact] status.hashicorp.com summary: "Major System Outage"; incident "HashiCorp has identified unauthorized access within the HCP Terraform environment", status investigating, first update 2026-12-09 16:11 UTC. HashiCorp: containment includes suspending HCP Terraform services; self-managed products and published releases not affected per their evidence; clients will be notified if impact is found. Bulletin: discuss.hashicorp.com HCSEC-2026-64.
- [fact] From the workstation and from mobile data, TCP 443 to app.terraform.io (75.2.98.97, 99.83.150.238) times out; registry.terraform.io answers. `just cloudflare plan` fails at backend discovery.
- [fact] All three Terraform stacks use the `cloud {}` backend, org zhorvath83: workspaces `cloudflare`, `ovh`, `pocket-id` (provision/*/main.tf). Execution is local, so provider credentials and TF_VAR values are not in HCP; state (including sensitive outputs) is.

## Exposure inventory — secrets in the remote states

| Workspace | Secret in state | Live consumer | Severity |
|---|---|---|---|
| cloudflare | `cloudflare_zero_trust_tunnel_cloudflared` tunnel_secret | none (cloudflared 0 replicas), but the tunnel and the proxied `external` CNAME still exist until the decommission apply | HIGH — a connector with the secret can serve content on `external.${PUBLIC_DOMAIN}` under Cloudflare's certificate |
| ovh | `ovh_cloud_project_user_s3_credential` access_key_id + secret_access_key (also as sensitive outputs); `ovh_cloud_project_user` password | 1Password item `ovh` (synced by `just ovh apply`) → ExternalSecrets of components/volsync, volsync maintenance, kopia, resticprofile | HIGH — read/delete of the backup bucket (Kopia/restic data is client-side encrypted; deletion and metadata exposure remain) |
| pocket-id | `pocketid_client` client_secret of every confidential client (output `client_secrets`; "state is the sole copy besides 1Password") | 1Password item `pocket-id-clients` → app OIDC ExternalSecrets | MEDIUM — a client secret alone does not log anyone in (redirect URI allowlist + PKCE + user auth), but enables token exchange with a stolen code |
| (all) | HCP user API token on the workstation (~/.terraform.d/credentials.tfrc.json) | Terraform CLI | MEDIUM — rotate once HCP is back |

- [fact] Not in state: the Cloudflare global API key, OVH application key/secret/consumer key (provider config via op run), Kopia/restic repository passwords (1Password only).

## Short term (now, while HCP is down)

1. [done] (2026-12-14) Cloudflare tunnel out-of-band: delete the tunnel (and its proxied `external` record) through the Cloudflare API/dashboard, without Terraform; check the tunnel's connector history and the account audit log for foreign connectors since 2026-12-09. Terraform's refresh drops them from state later.
   - [done] (2026-12-14) Also delete the other resources removed from code by commit 66e144401 but never applied, since the state rebuild cannot see them: the WAF and cache-bypass rulesets, the GitHub hooks list and its items, managed transforms, bot management, and the two tunnel notification policies. The proxy-only zone_settings are harmless in DNS-only mode and can stay.
2. [done] OVH S3 key: create a new S3 credential for the object-store user in the OVH console/API, write it to 1Password `ovh`, let ESO refresh (force-sync the 4 ExternalSecrets), verify one VolSync and one resticprofile run, then delete the old credential. Also reset the object-store user password. Terraform state drifts until the medium-term reconcile.
   - (2026-12-16) Rotated through the OVH API (consumer key from Private/OVHcloud): new credential `...9039` minted and written to HomeOps/ovh in one step (1Password read-back matched); `just k8s sync es` refreshed all 25 ExternalSecrets reading the item (SecretSynced 10:11:51Z); Reloader restarted kopia and resticprofile. Verified before the delete: a VolSync snapshot of wallos succeeded at 10:14:52Z, resticprofile read its repository and its pod holds `...9039`. Then the old credential `...6e78` (the one in the HCP state) was deleted, leaving exactly one; the user password was regenerated and discarded (no consumer). After the delete restic still reads and kopia logs no errors. The old HCP state now holds only a dead key.
3. [done] (2026-12-16) Pocket ID client secrets: rotated through the admin API (LAN, envoy-internal), with no downtime. One new secret was minted on each of the 26 confidential clients while the old secrets stayed active. The new secrets were written to `pocket-id-clients` and read back (all 26 matched). `just k8s sync es` synced 24 ExternalSecrets, and Reloader restarted the 8 native-OIDC apps. All 16 gateway-oidc SecurityPolicies are Accepted. A token-endpoint probe (bogus code) returned `invalid_grant` for every client, meaning the client was authenticated. The owner verified live logins (one gateway-oidc app, one native app) and pasted the new secrets into the calibre-web-automated and crosswatch admin UIs by hand. Then every other secret was deleted: 29 in total, the 26 old ones plus 2 stale extras on sure and open-webui plus the unused secret of the public client paperless. Read-back: each confidential client holds exactly its new secret and paperless holds none. A re-probe after the deletion still returned `invalid_grant` for all 26. Terraform state no longer matches (the provider's `client_secret` value is stale); the step 11 tofu import resolves this.
4. [done] Watch the HashiCorp bulletin; record whether our org is named as impacted.
   - (2026-12-15) HCSEC-2026-64 (discuss.hashicorp.com topic 78844, updated 2026-12-15 05:33 UTC): HCP Terraform is fully restored; auto-apply was turned off on every workspace and customers re-enable it themselves. Impacted customers: "a small subset ... notified directly" (2026-12-11); the bulletin names no organization and gives no rotation instruction for secrets in state or variables. HashiCorp rotated its own environment credentials and keys, rebuilt the hosting infrastructure, and found no unauthorized release signing (Dec 4-12). Audit trails back to 2026-11-26 are kept until 2026-12-28, Standard/Premium tiers only. IOCs to compare: 154.192.25.245, 32.197.127.15, 84.75.40.249, euploading.com, app.lhr.life. [NEEDS CLARIFICATION: owner checks the account mailbox for a direct HashiCorp impact notice; the free tier has no audit trail API]

### Result — 2026-12-14 (Cloudflare API, global key via op run)

- [verified] No foreign connector: tunnel home-ops-tunnel was `down` with 0 connections, `conns_inactive_at` 2026-12-06 05:47 UTC (the towonel cutover); account audit log since 2026-12-01 has no tunnel event, only owner DNS changes.
- [done] Deleted: proxied `external` CNAME, tunnel home-ops-tunnel (`deleted_at` 2026-12-14 15:56 UTC), rulesets "Zone custom WAF rules" and "Cache bypass", account list github_hooks_cidr_list, notification policies "Tunnel Health Alert" and "Tunnel Creation or Deletion Alert".
- [done] Turned off: managed transform add_visitor_location_headers, Bot Fight Mode (fight_mode + enable_js false), Universal SSL (the Terraform target state of cloudflare_universal_ssl_setting).
- [verified] Re-inventory: no tunnel, no proxied record, no zone-kind ruleset, no account list; remaining policies dos_attack_l7, abuse_report_alert, billing budget. DoH apex CAA = `issue letsencrypt.org` + `issuewild letsencrypt.org` only (injected CAs gone).
- [fact] Left as is: proxy-only zone settings (harmless in DNS-only mode); a Cloudflare-owned managed ruleset `rulesets-pdx-production-…-pytest-…` (http_response_firewall_custom) appeared in the zone listing — not ours, not touchable.
- [fact] AC1 and AC4 are met. The state rebuild in [[tofu-encrypted-state-migration]] starts from this account state.
- [verified] (2026-12-14, broad sweep) Account otherwise clean: no Access apps/policies/groups/IdPs/service tokens, no Gateway rules or lists, Workers, Pages, R2, page rules, cert packs, origin or custom certs, load balancers, Spectrum, account rulesets. Only API token: the cert-manager + ExternalDNS token (in use). Left: the empty Zero Trust organization (not removable via API, harmless).
- [done] (2026-12-14) Deleted 26 orphan ExternalDNS registry TXT records (`k8s.` prefix, each verified `heritage=external-dns`): 12 with no main record (`a-*`, `a-photos`, `photos`, `backup`, `bt`, `echo-server`, `indexers`, `movies`, `plex`, `requests`, `shows`, `subtitles`), 9 `a-<host>` for hosts that are CNAMEs now, 5 old-format `k8s.<host>` with a `cname-` twin. Remaining: exactly the 11 `k8s.cname-<host>` matching the 11 ExternalDNS CNAMEs.
- [done] ExternalDNS log check after the TXT purge (cluster unreachable off-LAN on 2026-12-14): expect no ownership error and no recreation. (2026-12-16: 771 reconcile loops over the last 30h, all "All records are already up to date"; no error, no ownership conflict, no record recreated. The 234 container restarts came from the 2026-12-15 DNS outage (`lookup api.cloudflare.com ... server misbehaving`), the last at 16:21Z; stable since.)

## Recovery and de-risk

- [pointer] Everything after containment is owned by [[tofu-encrypted-state-migration]]: state rebuilt by import, independent of HCP's return; OpenTofu with enforced client-side encryption on a dedicated state bucket; tooling; backup-bucket hardening; scoped credentials ([[cloudflare-api-token-migration]]); provider supply chain; HCP org and token teardown.
- [decision] A fully secret-free state was dropped as overkill next to encryption (owner, 2026-12-13); see the decision record there.

## Acceptance criteria

1. The tunnel no longer exists in the Cloudflare account; no foreign connector was seen (or its activity is recorded).
2. The S3 credential and object-store user password in the old state are revoked; backups run green on the new key.
3. Every confidential Pocket ID client has a new secret; all OIDC logins work.
4. No resource removed by 66e144401 remains in the Cloudflare account.

## Dependents

- [blocks] [[jellyfin-family-access]] — the Pocket ID client `jellyfin` needs `just pocket-id apply` (2026-12-13); every later Jellyfin phase waits on it. (2026-12-16: unblocked: `just pocket-id apply` works again on OpenTofu, from the LAN.)
