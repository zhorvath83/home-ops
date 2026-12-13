---
title: hcp-terraform-incident-response
type: roadmap
permalink: docs/roadmap/hcp-terraform-incident-response
topic: Respond to the HCP Terraform (Terraform Cloud) security incident — contain
  the secrets held in our three remote states, restore Terraform operability, and
  remove the dependency
status: proposed
priority: high
scope: 'Short term: neutralise every credential that lives in the cloudflare, ovh
  and pocket-id states stored in HCP Terraform (org zhorvath83). Medium term: get
  the states back (pull or re-import) into a backend we control and finish the pending
  Cloudflare decommission apply. Long term: keep secrets out of Terraform state and
  harden the backup bucket against a leaked key.'
rationale: HashiCorp reported unauthorized access within HCP Terraform on 2026-12-09
  and suspended the service (status.hashicorp.com, impact critical, HCSEC-2026-64).
  Our states hold plaintext secrets (tunnel secret, S3 keys, OIDC client secrets).
  Until HashiCorp says otherwise, treat them as disclosed. The service outage also
  blocks every plan/apply.
options:
- 'State backend after recovery: (A) S3 backend on OVH Object Storage with use_lockfile
  — RECOMMENDED candidate; (B) local state in the repo, encrypted (OpenTofu state
  encryption or sops); (C) stay on HCP Terraform after its post-incident report'
related_areas:
- cloudflare
- ovh-storage
- iam
- volsync-backup
- resticprofile-backup
---

# HCP Terraform incident response — contain, recover, de-risk

## Metadata (observation-form, schema validation)

- [topic] Respond to the HCP Terraform security incident: contain the secrets in our remote states, restore Terraform, remove the dependency
- [status] proposed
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

1. [todo] Cloudflare tunnel out-of-band: delete the tunnel (and its proxied `external` record) through the Cloudflare API/dashboard, without Terraform; check the tunnel's connector history and the account audit log for foreign connectors since 2026-12-09. Terraform's refresh drops them from state later.
2. [todo] OVH S3 key: create a new S3 credential for the object-store user in the OVH console/API, write it to 1Password `ovh`, let ESO refresh (force-sync the 4 ExternalSecrets), verify one VolSync and one resticprofile run, then delete the old credential. Also reset the object-store user password. Terraform state drifts until the medium-term reconcile.
3. [todo] Pocket ID client secrets: regenerate the secret of each confidential client (Pocket ID admin UI) and update `pocket-id-clients` in 1Password; restart/verify each consumer login. [NEEDS CLARIFICATION: does regeneration keep the client ID, and does the pocketid provider detect the changed secret or silently keep the old one in state?]
4. [todo] Watch the HashiCorp bulletin; record whether our org is named as impacted.

## Medium term (HCP back, or 1–2 weeks)

5. [todo] Recover state: if HCP returns, `terraform state pull` each workspace to a local encrypted copy immediately; otherwise rebuild by `terraform import` into the new backend (cloudflare ~25 resources after the decommission, ovh 4, pocket-id per client/group).
6. [todo] Decide and migrate the backend (options above). Note the bootstrap loop for option A: the ovh stack manages the bucket it would store state in — keep the ovh stack's own state local/encrypted, or use a separate bucket created by hand.
7. [todo] Reconcile: plan every stack until "No changes" against the rotated reality (new S3 credential imported or managed outside Terraform, new client secrets).
8. [todo] Finish [[cloudflare-tunnel-to-towonel]]: the decommission apply (tunnel, WAF, proxy settings removal, Universal SSL off) and the DoH CAA check.
9. [todo] Rotate the HCP user token; delete the HCP org/workspaces once migrated (or keep, per decision in 6).

## Long term

10. [todo] Keep secrets out of state (planned in [[terraform-secret-free-state]]): generate the S3 credential and OIDC client secrets outside Terraform or use write-only/ephemeral attributes where the providers support them; state then holds identifiers only.
11. [todo] Backup bucket hardening: versioning/object lock or a separate delete-protected copy, so a leaked S3 key cannot destroy backups.
12. [todo] Fold [[cloudflare-api-token-migration]] in: scoped tokens limit the blast radius of the next credential leak.
13. [todo] Provider supply chain: keep .terraform.lock.hcl hashes committed; verify provider checksums on upgrades while the HashiCorp CI investigation (HCSEC-2026-64) is open.

## Acceptance criteria

1. The tunnel no longer exists in the Cloudflare account; no foreign connector was seen (or its activity is recorded).
2. The S3 credential and object-store user password in the old state are revoked; backups run green on the new key.
3. Every confidential Pocket ID client has a new secret; all OIDC logins work.
4. Every stack plans "No changes" on the chosen backend; the HCP token is rotated or the org removed.

## Dependents

- [blocks] [[jellyfin-family-access]] — the Pocket ID client `jellyfin` needs `just pocket-id apply` (2026-12-13); every later Jellyfin phase waits on it.
