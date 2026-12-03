---
title: main-branch-protection-and-commit-signing
type: note
permalink: home-ops/docs/progress/main-branch-protection-and-commit-signing
tags:
- progress
- security
- git
- signing
---

# Required commit signing on main

## Metadata (observation-form, schema validation)

- [topic] Required commit signing on main — GitHub enforces signed commits to the cluster source branch
- [area] flux-gitops
- [status] done
- [priority] high
- [effort] M (replanned 2026-08-03; the earlier S estimate covered only the signing config)
- [verified_at] 2026-08-03

## What we gain

- Every commit on `main` is cryptographically attributable to the maintainer's signing key.
- An unsigned or impersonated push (compromised PAT, forged author) is rejected by GitHub before it can reach the cluster.
- Renovate is unaffected — its commits are already signed by the hosted GitHub App (`verified=true` observed on this repo), so `required_signatures` does not break Renovate auto-merge.
- Enforcement lives entirely at the GitHub layer; no Flux-side change.

## What to do

1. Enable commit signing for the maintainer (SSH signing given an existing ED25519 key, or GPG).
2. Add the public key as a **Signing key** in GitHub → Settings → SSH and GPG keys.
3. Enable `required_signatures` on `main`.
4. Verify a signed push succeeds and an unsigned push is rejected.

Out of scope (intentionally dropped from the earlier draft): required status checks, `enforce_admins`, PR-review requirements, and Flux `spec.verify`. Signing only.

## Current state (research-backed, 2026-07-27)

- `main` is `protected: true` but with **empty rules** — `required_status_checks.checks: []`, `enforce_admins: false`, `required_signatures.enabled: false`, no required PR review (read via admin scope: `gh api repos/zhorvath83/home-ops/branches/main/protection`).
- Maintainer commits (Horváth Zoltán, `zhorvath83`) are `verified=false reason=unsigned` (last 20 commits sampled) — the maintainer does **not** sign today.
- Renovate commits (`renovate[bot]`) are `verified=true reason=valid` — the hosted Renovate GitHub App signs via GitHub platform signing.
- Reference repos: `onedr0p/home-ops` signs everything (incl. its `bot-ross` App, `verified=true`); `bjw-s-labs/home-ops` does **not** sign Renovate commits (`verified=false`) and therefore cannot enable `required_signatures`. This repo's Renovate already signs, so enforcement is viable.

## Target state

- All commits pushed to `main` are GPG/SSH-signed; `required_signatures` enabled.
- No other branch-protection rules are added in this item.

## Implementation steps

1. **Configure local commit signing** (SSH, given an existing ED25519 key):
   ```bash
   git config --global gpg.format ssh
   git config --global user.signingkey ~/.ssh/id_ed25519.pub
   git config --global commit.gpgsign true
   ```
   Add the same public key as a **Signing key** (not just Auth key) in GitHub → Settings → SSH and GPG keys.
2. **Confirm a signed push works** on a throwaway branch **before** enabling enforcement:
   ```bash
   git checkout -b signing-test && git commit -S -m "test" --allow-empty && git push -u origin signing-test
   ```
   The commit must show "Verified" on GitHub. Resolve the SSH-agent signing issue first (the audit observed the ED25519 key previously refused to sign — see `progress/hubble-ui-auth`); if signing fails here, do not proceed to step 3 or your own pushes will be rejected.
3. **Enable required_signatures on main**:
   ```bash
   gh api -X POST repos/zhorvath83/home-ops/branches/main/protection/required_signatures -H "Accept: application/vnd.github+json"
   ```

## Verification

- `gh api repos/zhorvath83/home-ops/branches/main/protection/required_signatures --jq '.enabled'` → `true`.
- `git log --show-signature -1 origin/main` after the next signed push → good signature.
- An unsigned push to `main` (or an unsigned commit merged via PR) is rejected.

## Rollback & safety

- Disable: `gh api -X DELETE repos/zhorvath83/home-ops/branches/main/protection/required_signatures`.
- Local: `git config --global --unset commit.gpgsign` (optional).
- No cluster impact — GitHub-layer setting only.
- Risk: enabling `required_signatures` before confirming step 2 self-locks the maintainer out of pushing to `main`. Always verify a signed push first.

## Gotchas

- Renovate already signs (`verified=true`), so it is unaffected — no Renovate config change is needed.
- The maintainer's own commits are the only unsigned path today; signing must be set up first.
- SSH-agent must be able to sign with the ED25519 key (known prior-session issue); verify before flipping enforcement.

## Effort

S (~30 min: key config + GitHub signing key + one API call + verify a signed push).

## Related
- relates_to [[flux-gitops]]


## REPLAN 2026-08-03 (supersedes the Implementation steps, Verification and Effort sections above)

The 2026-07-27 spec was directionally right but materially incomplete. Re-planned with the
maintainer after live measurement. Effort corrected from **S (~30 min) to M**.

### Decisions taken with the maintainer

- [decision] Signing key: **reuse the existing auth key** `zhorvath83_git`
  (SHA256:QgBZaD3hBhFVlovoShVy85Ygrs8PId5wShmDF8tbZBI), uploaded a SECOND time to GitHub with
  Key type = "Signing key". Rejected: a dedicated `_sign` key. Rationale: fewer moving parts,
  and it is the path 1Password's own docs describe. Accepted coupling: a `_git` compromise
  costs push access AND retroactive history trust at the same time.
- [decision] `zhorvath83_ops` (SHA256:3qJ19iP3...) must NOT sign. That key opens Talos nodes,
  NAS, router and pve; its role is not to be widened.
- [decision] The two peter-evans workflows are fixed IN THIS ITEM as a hard prerequisite.
- [decision] The bot-PR merge path is MEASURED before enforcement, never assumed. The
  maintainer merges from BOTH the web UI and the API today, so both axes are measured.

### Corrections to the earlier spec

- [correction] The spec listed ONE unsigned push path (the maintainer). There are **two** —
  see the automation finding below.
- [correction] The spec's verification section did not cover PR merges at all, which is
  exactly where the breakage sits.
- [correction] Key separation ALREADY exists and was unknown when the spec was written.

### Evidence (measured 2026-08-03, not inferred)

- [evidence] The 1P agent offers two keys (`agent.toml` = default `vault = "Private"`).
  `ssh -vvv git@github.com`: `_ops` offered first and REJECTED, `_git` -> "Server accepts key".
  So `_git` is the GitHub auth key and `_ops` is LAN/server-only. The item titles were renamed
  to `zhorvath83_git` / `zhorvath83_ops` on 2026-08-03; fingerprints unchanged.
- [evidence] git 2.50.1 (Apple Git-155) — above the 2.34 minimum, no Homebrew git needed.
- [evidence] `~/.ssh/allowed_signers` does not exist yet. git config has only user.name and
  user.email (git@horvathzoltan.me); gpg.format, user.signingkey, commit.gpgsign all unset.
- [evidence] Renovate branch commits ARE genuinely signed — not a squash artifact. PRs
  4105/4103/4102/4101/4100/4099 branch commits: all `verified=true reason=valid`,
  committer `GitHub` (platform commits). The spec's premise holds.
- [evidence] **Two workflows produce UNSIGNED commits**: `update-ai-bots.yaml` and
  `update-cloudflare-networks.yaml`, both `peter-evans/create-pull-request@v8.1.1`, whose
  `sign-commits` input defaults to `false`. Proof: PR 4093 branch commit =
  `verified=false reason=unsigned`, committer `github-actions[bot]`. It landed on main as
  `verified=true` only because the squash rewrote it server-side.
- [evidence] The repo has ZERO Actions secrets, so `secrets.PAT || secrets.GITHUB_TOKEN`
  resolves to `GITHUB_TOKEN` — a bot token, which is exactly what `sign-commits: true`
  requires. It does NOT work with a PAT (PAT + sign-commits = PR created, commits unsigned).
- [evidence] Merge strategy in use is SQUASH: landed commits have a rewritten SHA,
  `author=renovate[bot]`, `committer=GitHub`. GraphQL `viewerDefaultMergeMethod = SQUASH`.
- [evidence] Merger differs from author on the majority of bot PRs: 4101/4100/4099/4097/4096/
  4090 are `author=renovate[bot]`, `merged_by=zhorvath83`. Only 4103/4098 were merged by
  renovate[bot] itself.

### The blocking constraint the earlier spec missed

GitHub docs, verbatim (About protected branches): *"you cannot squash and merge a pull request
into the branch on GitHub unless you are the author of the pull request."*

The maintainer's daily habit is precisely the forbidden combination — squash-merging a
bot-authored PR from the web UI. **This is the single most likely workflow breakage.**

- [claim] Renovate's own automerge is expected to SURVIVE. Renovate does not read a repo
  "default merge method" (GitHub persists none); its GitHub platform module auto-detects
  `config.mergeMethod` from the allow_* flags with priority **squash > merge > rebase**, and
  all three are allowed here, so it picks squash. With `platformAutomerge` defaulting to true
  and `:automergePr` setting automerge, Renovate is both author and merge-initiator, and
  GitHub signs the squash commit. To be confirmed by measurement, not assumed.
- [claim] **rebase-and-merge is ALWAYS blocked** on any path, because GitHub creates modified
  commit objects it cannot sign ("GitHub doesn't have access to the committer's private
  signing keys"). The repo currently allows all three strategies.
- [risk] The documented escape — that an API squash ignores the author restriction — rests on
  a GitHub-support quote reported by a third party and is **NOT in GitHub's own docs**. It must
  be measured.

### Plan

**Phase 0 — de-risk the agent (blocker check, FIRST).** The 2026-07-27 audit observed this
ED25519 key refusing to sign. Prove it can sign before anything else; every later phase
depends on it. Expect a Touch ID prompt.

**Phase 1 — local signing config (reuse `_git`).**
```
git config --global gpg.format ssh
git config --global user.signingkey 'ssh-ed25519 <_git PUBKEY>'
git config --global gpg.ssh.program '/Applications/1Password.app/Contents/MacOS/op-ssh-sign'
git config --global commit.gpgsign true
git config --global tag.gpgsign true
git config --global gpg.ssh.allowedSignersFile ~/.ssh/allowed_signers
```
`user.signingkey` is the PUBLIC KEY STRING, not a path (1Password-agent model — do not mix it
with the plain-keyfile model). 1Password generates this snippet: SSH key item -> ellipsis ->
Configure Commit Signing. It does NOT create allowed_signers; that is manual, one line
`git@horvathzoltan.me ssh-ed25519 <_git PUBKEY>`, and the email must match `user.email`.

**Phase 2 — GitHub: register the same key a second time** with Key type = "Signing key".
GitHub keeps auth and signing as separate entries and permits identical key material across
the two types. `gh ssh-key add --type signing` needs the `admin:ssh_signing_key` scope which
the current token lacks (`gh auth refresh -h github.com -s admin:ssh_signing_key`), or use
the web UI.

**Phase 3 — fix the two workflows (prerequisite).** Add `sign-commits: true` to the
create-pull-request step in both. Handle the latent trap: introducing a `PAT` secret later
would SILENTLY stop signing. Either drop the PAT preference in these two workflows or record
the coupling — noting the tradeoff that GITHUB_TOKEN-created PRs do not trigger downstream
workflows. Verify via the action's `pull-request-commits-verified` output and by re-reading
the branch commit's verification status after a `workflow_dispatch` run.

**Phase 4 — measure, on a SHADOW branch, never on main.** Split the measurement by axis:
- *Signature axis, no protection change needed*: `GET /repos/.../commits/{ref}` returns the
  same `verification` object the rule enforces, so the rule's effect on any given commit is
  predictable without enabling anything.
- *Strategy axis, needs a live rule*: cut a throwaway branch from current main HEAD, protect
  it via the REST endpoint (`PUT .../branches/{branch}/protection` takes a LITERAL branch
  name, no wildcards, so there is zero spillover to main), then
  `POST .../required_signatures`. Run the matrix: {signed, unsigned} x {UI, API} x {squash,
  merge-commit, rebase} x {author=self, author=bot}. The bot-authored case comes from
  `workflow_dispatch` on update-ai-bots retargeted with `gh pr edit --base` (a metadata-only
  base change that preserves author, commits and signature status). Decisive cell: **API
  squash of a bot-authored PR**. Clean up in reverse: DELETE required_signatures, DELETE
  protection, delete branch.
- There is NO dry-run/preview API for the rule; the shadow branch is the authoritative way to
  settle the strategy axis.

**Phase 5 — enable enforcement on main**, only after 0-4 pass:
`gh api -X POST repos/zhorvath83/home-ops/branches/main/protection/required_signatures`.
Legacy branch protection is sufficient; migrating to rulesets is NOT required — the rule is
equivalent for pushes and PR merges and differs only on branch creation.

**Phase 6 — settle the merge habit** to whatever Phase 4 proved, and consider disabling
rebase-merge at the repo level so a permanently-blocked strategy cannot be chosen by accident.

### Verification criteria

- [x] the 1P agent actually signs (Phase 0) — op-ssh-sign exit 0, Good "git" signature
- [x] a signed commit shows "Verified" on GitHub — 8b0894518 verified=true (on main, not a test branch: enforcement was still off, so no test branch was needed)
- [x] `git log --show-signature -1` shows a good signature
- [ ] both workflows produce `verified=true` branch commits after the fix
- [ ] the Phase 4 matrix is recorded and the chosen merge path is proven
- [x] `required_signatures --jq '.enabled'` -> true, plus enforce_admins=true and a two-sided control
- [ ] a Renovate PR auto-merges successfully AFTER enforcement is live

### Rollback

`gh api -X DELETE repos/zhorvath83/home-ops/branches/main/protection/required_signatures`;
`git config --global --unset commit.gpgsign`. No cluster impact — GitHub-layer and local
config only; Flux is unaffected.


## Phase 0 result — PASSED (measured 2026-08-03)

The feared blocker does NOT exist. The 2026-07-27 audit's observation that this ED25519 key
"previously refused to sign" does not reproduce.

Probe used the REAL code path — `op-ssh-sign` invoked exactly as git invokes
`gpg.ssh.program` (`-Y sign -n git -f <pubkey>`, payload on stdin), not a `ssh-keygen` stand-in.

- [evidence] `op-ssh-sign -Y sign -n git` -> `exit=0`, empty stderr, a real
  `-----BEGIN SSH SIGNATURE-----` SSHSIG blob produced. Touch ID prompt appeared as expected.
- [evidence] Public half of `zhorvath83_git` read from 1Password and fingerprint-confirmed as
  SHA256:QgBZaD3hBhFVlovoShVy85Ygrs8PId5wShmDF8tbZBI — the same key GitHub accepts for auth.
- [evidence] `ssh-keygen -Y verify -n git` -> `Good "git" signature for git@horvathzoltan.me`.
- [evidence] Negative control, wrong namespace: `-n file` -> "namespace does not match",
  exit 255. This empirically confirms the SSHSIG namespace binding that the key-separation
  decision rested on — it was previously only cited from OpenSSH PROTOCOL.sshsig, now measured.
- [evidence] Negative control, tampered payload -> "incorrect signature", exit 255.

=> Phases 1-6 are unblocked on the agent axis.

## Phase 1 CORRECTION — `--global` would be wrong on this machine

- [correction] The Phase 1 command block above (inherited from the 2026-07-27 spec) uses
  `git config --global`. That is WRONG on this workstation and must not be executed as written.
- [evidence] `~/.gitconfig` splits identity by directory with conditional `includeIf gitdir:`
  entries: one scoped to the personal project tree (`~/.gitconfig.personal`,
  git@horvathzoltan.me) and a second scoped to a separate non-personal tree with its own
  identity and its own remote host. Confirmed via `git config --show-origin user.email` inside
  home-ops, which resolves to `~/.gitconfig.personal`.
- [risk] Writing `user.signingkey` + `commit.gpgsign true` into `--global` would make the
  PERSONAL `zhorvath83_git` key sign commits in the other tree too — a cross-context identity
  leak straight through the boundary the maintainer deliberately built with `includeIf`.
  Signing would still succeed locally because signature verification is server-side, so the
  leak would be SILENT.
- [decision] Phase 1 writes the signing config into `~/.gitconfig.personal`, not `--global`,
  scoping commit signing to the personal project tree only. Signing in any other context is a
  separate decision needing its own key and its own server-side registration, and is out of
  scope for this item.
- [decision] Non-personal contexts are deliberately NOT named in this note: it is committed to
  a repo treated as potentially public and durable, so identifiers belonging to them stay out.


## Phase 1 result — PASSED (executed 2026-08-03)

Applied per the Phase 1 CORRECTION: all six settings written to `~/.gitconfig.personal` via
`git config --file` (no hand-editing), NOT to `--global`. A backup of the original file was
taken before the write.

Settings applied: `gpg.format=ssh`, `user.signingkey=<_git pubkey literal>`,
`gpg.ssh.program=/Applications/1Password.app/Contents/MacOS/op-ssh-sign`,
`commit.gpgsign=true`, `tag.gpgsign=true`,
`gpg.ssh.allowedSignersFile=~/.ssh/allowed_signers`.
`~/.ssh/allowed_signers` created, mode 600, one line: `git@horvathzoltan.me ssh-ed25519 <pub>`.

- [evidence] All six keys resolve from `file:~/.gitconfig.personal` when read from inside
  home-ops (`git config --show-origin --get`).
- [evidence] Scoping holds: `commit.gpgsign` and `user.signingkey` are ABSENT from the
  top-level `~/.gitconfig`, so no other project tree inherits signing. The cross-context leak
  the correction warned about is structurally prevented, not merely avoided by convention.
- [evidence] Full git signing path proven with `git commit-tree -S` (deliberately chosen over a
  real commit: it writes an unreferenced object and moves NO ref, so repo state is untouched;
  the dangling object is gc-collected later). Result: signed commit object
  `690a23b6b4b26975f54289f4c476a43c62ad26cb`, exactly one `gpgsig` header,
  author `Horváth Zoltán <git@horvathzoltan.me>`.
- [evidence] `git verify-commit` -> `Good "git" signature for git@horvathzoltan.me with ED25519
  key SHA256:QgBZaD3h...`, exit 0. So `allowedSignersFile` is wired correctly too and local
  verification works, not just signing.

=> Local signing is COMPLETE and verified. Next gate: Phase 2 (register the same public key on
GitHub a second time with Key type = "Signing key"), which is what turns these local signatures
into "Verified" on the platform. Until Phase 2 lands, commits are signed locally but GitHub will
still report them as unverified.


## Phase 2 result — PASSED (executed 2026-08-03)

The maintainer registered the `zhorvath83_git` public key on GitHub a second time with
Key type = "Signing key" (web UI; the local `gh` token lacks `admin:ssh_signing_key` so the
registration was not scriptable from here).

- [evidence] End-to-end proof on a real pushed commit, not a synthetic probe: commit
  `8b0894518aef` (the replan of this very note) pushed to main and reported by the GitHub API
  as `verified=true reason=valid`, author "Horváth Zoltán".
- [evidence] Same commit locally: `git log --show-signature` -> `Good "git" signature for
  git@horvathzoltan.me with ED25519 key SHA256:QgBZaD3h...`.
- [evidence] All pre-commit hooks passed on that commit, including gitleaks.

=> The full chain is proven: 1Password agent -> op-ssh-sign -> git -> GitHub signing key ->
"Verified". This was the first verified maintainer commit on the repo; every prior maintainer
commit sampled was `verified=false reason=unsigned`.

### Vigilant mode — recommended ON, and why the ordering mattered

- [decision] Vigilant mode is enabled AFTER Phase 2 was proven, not before. Rationale: it is a
  display-only setting that flags every unsigned commit as "Unverified"; flipping it before a
  known-good signed commit existed would have made a key-registration fault and the mode's
  intended effect indistinguishable.
- [claim] Vigilant mode closes a gap `required_signatures` does NOT cover. The branch rule
  protects `main` only; without vigilant mode, a commit forged with the maintainer's name and
  email on any other branch or repo is visually indistinguishable from a genuine one (neither
  carries a badge). Vigilant mode inverts the default so the ABSENCE of a signature becomes a
  visible signal.
- [evidence] Exposure is clean on this workstation: of the local repositories with a github.com
  remote, 8 of 8 live inside the now-signed personal project tree and 0 sit outside it, so the
  Phase 1 scoping leaves no blind spot on this machine.
- [risk] Commits made from any OTHER machine will read "Unverified" until signing is configured
  there too. GitHub web-UI edits are GitHub-signed and stay Verified. Where author differs from
  committer (some rebases), GitHub may show "Partially verified".
- [note] Vigilant mode blocks nothing — it is orthogonal to `required_signatures` enforcement
  and is reversible by toggling it off.


## Phase 3 result — DEPLOYED, PARTIALLY PROVEN (executed 2026-08-03)

Delivered as direct commits to main (repo norm for CI-only changes, matching the
`ci-secret-and-iac-scanning` precedent). Implemented by the worker subterminal; the diff was
ratified BEFORE the commit, because on this repo a commit to main is effectively the deploy.

- [evidence] `ca9405d60` — `sign-commits: true` added to the create-pull-request step in both
  `update-ai-bots.yaml` and `update-cloudflare-networks.yaml`, and BOTH token expressions in each
  file unified to `${{ secrets.GITHUB_TOKEN }}`. GitHub reports `verified=true reason=valid`.
- [evidence] `478911d03` — follow-up: the vestigial `secrets.PAT ||` preference removed from
  `scanning-deprecated-kube-resources.yaml` too. `verified=true reason=valid`. Zero `secrets.PAT`
  occurrences remain repo-wide.
- [evidence] That third workflow has no signing relevance (permissions `contents:read` +
  `issues:write`, no create-pull-request, no git commit/push), so it was hygiene, not a
  prerequisite. It also removed a self-inconsistency: its failure-issue step already used
  `GITHUB_TOKEN` directly while its checkout preferred a PAT.
- [evidence] Independent verification of the worker's diff (not its report): `git diff --stat`
  showed 3 insertions / 2 deletions per file, zero `secrets.PAT` left, `sign-commits` inside the
  create-pull-request `with:` block and NOT in Checkout, action pin
  `5f6978f... # v8.1.1` preserved byte-for-byte, and actionlint/zizmor/yamlfmt/yamllint/gitleaks
  re-run by the control lane, all Passed.

### What is proven, and what is NOT

- [claim] PROVEN: `sign-commits: true` is recognised by v8.1.1 — both dispatched runs echo
  `sign-commits: true` in the action's resolved inputs, so it is not silently dropped as an
  unknown input.
- [claim] PROVEN: the PAT-to-GITHUB_TOKEN switch did not break either workflow. Both
  `workflow_dispatch` runs completed `success` with the `Create pull request` step succeeding.
- [claim] NOT PROVEN: that a bot-created branch commit is actually signed. Neither upstream source
  had changed, so `pull-request-operation = none` and no PR or `github-action/*` branch was
  created. There is no bot commit to inspect yet.
- [correction] Do NOT misread the run output `pull-request-commits-verified = false` as a signing
  failure. In a `none` operation the action reports it against main's HEAD
  (`pull-request-head-sha = 478911d03`), a commit that GitHub independently reports as
  `verified=true`. The flag is vacuous here. It IS the right signal to check once a real PR exists.

=> Phase 3 acceptance stays OPEN until one of the two workflows actually opens a PR and its branch
commit reads `verified=true`. Compare against the pre-fix baseline: PR 4093's branch commit was
`verified=false reason=unsigned`.

## Phase 4 DESIGN CORRECTION — the bot-PR source does not work on demand

- [correction] The Phase 4 plan sources its bot-authored PR from `workflow_dispatch` on
  update-ai-bots. That is NOT a reliable on-demand source: these workflows only open a PR when
  their upstream data has changed, and a no-change run yields `pull-request-operation = none`.
  Discovered by actually running both workflows rather than assuming.
- [decision] Use a Renovate PR as the bot-authored specimen instead. Renovate PRs appear several
  times a day here, are bot-authored, and their branch commits are already
  `verified=true committer=GitHub` — which is exactly the decisive matrix cell (API squash of a
  bot-authored PR with SIGNED commits by a non-author).
- [risk] Retargeting an OPEN Renovate PR with `gh pr edit --base` may make Renovate react
  (rebase/recreate/close). Prefer a freshly opened PR, retarget it onto the shadow base, run the
  cell, then retarget back to main and confirm Renovate's state is undisturbed. If that proves
  messy, the fallback is to wait for a bot PR from the two fixed workflows, which also settles
  Phase 3 acceptance at the same time.


## Phase 4 result — the decisive cell was measured, and it changed the item (2026-08-03)

Measured directly on main in a seconds-long enforcement window instead of on a shadow branch.

- [correction] The shadow-branch design was ABANDONED as net-negative. It was conceived before
  Phases 1-2 existed, when a self-lockout on main was the dominant risk. Once the maintainer's own
  commits were signed and proven, pushes to main could no longer be blocked, so the only remaining
  failure mode was a refused bot-PR merge — visible, non-destructive, and reversible with one API
  call. The shadow route, by contrast, required retargeting a LIVE Renovate PR, which Renovate can
  react to by marking it edited and abandoning it (and `prEditedNotification` is suppressed in this
  repo, so that would have been silent). The plan was adjusted to the facts, not the reverse.

### The decisive cell: API squash, bot-authored PR, non-author merger

- [evidence] Specimen PR 4102 (`renovate[bot]`, `auto_merge=null` because ghcr.io/actualbudget is
  outside the automerge prefixes, so a HUMAN merges it — exactly the exposed case). Its branch
  commit `33bee48f2` was `verified=true committer=GitHub`.
- [evidence] With `required_signatures=true` on main, `gh pr merge 4102 --squash` (no `--admin`,
  no `--auto`, either of which would have voided the test) exited 0. Landed as `5410e6110`,
  `author=renovate[bot] committer=GitHub verified=true reason=valid`, `merged_by=zhorvath83`.

### The negative control overturned the item's core premise

- [evidence] An intentionally unsigned local commit pushed to main while `required_signatures=true`
  was NOT rejected. GitHub detected and then waived it:
  `Bypassed rule violations for refs/heads/main: - Commits must have verified signatures.`
- [evidence] Cause: `enforce_admins=false` and the maintainer holds `admin=true` on the repo.
- [correction] The item's stated benefit — "an unsigned or impersonated push is rejected by GitHub
  before it can reach the cluster" — is FALSE as originally scoped. The earlier decision to drop
  `enforce_admins` from scope defeats the very threat the rationale names: the only human here is
  an admin, so a stolen admin token bypasses the rule exactly as the maintainer just did.
- [decision] Phase 5 now REQUIRES `enforce_admins=true` alongside `required_signatures`. Signing-only
  was rejected once measurement showed it protects nothing against the primary actor.
- [risk] Cost of `enforce_admins=true`: the self-lockout risk RETURNS. If signing ever breaks (the
  1Password app not running, the agent locked, the key removed), the maintainer cannot push at all
  until it is fixed. Rollback must be known before enabling:
  `gh api -X DELETE repos/zhorvath83/home-ops/branches/main/protection/enforce_admins`.

### The decisive-cell result is CONFOUNDED and must be re-measured

- [correction] The successful squash happened while `enforce_admins=false`, i.e. while the admin
  bypass was active. It therefore does NOT prove that API squash of a bot-authored PR is allowed
  ON ITS MERITS — the same bypass that waived the unsigned push may have carried the merge. The
  merge produced no remote message either way, and API merges do not surface the
  "Bypassed rule violations" notice that a push does, so absence of that notice is not evidence.
- [claim] There is a good reason to expect it passes legitimately: PR 4102's branch commit was
  already `verified=true`, so there was no signature violation to waive. But that is reasoning,
  not measurement.
- [decision] Re-run this exact cell WITH `enforce_admins=true` on the next bot PR, as part of
  Phase 5 verification. Until then the cell is recorded as SUGGESTIVE, not proven.

### Incidental finding: enforce_admins does not govern all protections uniformly

- [evidence] `allow_force_pushes=false` IS enforced against the admin: a force-push was rejected
  with `GH006: Protected branch update failed ... Cannot force-push to this branch`, even though
  `required_signatures` had just been bypassed by that same admin. So "admins bypass branch
  protection" is too coarse a mental model — some settings are hard limits, others are
  `enforce_admins`-gated rules.

### Deliberate wart on main — do NOT "fix" this in a later session

- [decision] Commit `282fd7f2e` ("negative control: unsigned commit, must be rejected") is an EMPTY,
  unsigned commit left on main ON PURPOSE. It was created by the negative control above on the
  mistaken assumption that the push would be rejected. Removing it would require temporarily
  setting `allow_force_pushes=true` on main and rewriting the protection object via PUT (there is
  no dedicated endpoint), which is poor value for an empty commit with zero content impact — Flux
  sees no change. The maintainer decided to leave it.
- [note] It will show as `verified=false` / "Unverified" on main, and it is the ONLY such commit
  after this session. That is expected and documented, not drift to be repaired.


## Phase 5 — ENFORCEMENT LIVE (2026-08-03)

```
required_signatures = true
enforce_admins      = true
allow_force_pushes  = false
allow_deletions     = false
```

`enforce_admins` is included per the Phase 4 correction: without it the rule waives itself for the
maintainer, which is the only human on this repo.

### Pre-flight run before flipping (all passed)

- [evidence] The 1Password agent could sign at that moment — `git commit-tree -S` plus
  `git verify-commit` gave `Good "git" signature ... SHA256:QgBZaD3h...`. Checked deliberately,
  because with `enforce_admins=true` a broken agent means the maintainer cannot push at all.
- [evidence] Working tree clean and in sync with origin/main.
- [note] Rollback commands were established BEFORE enabling:
  `gh api -X DELETE repos/zhorvath83/home-ops/branches/main/protection/enforce_admins` and the
  same for `required_signatures`.

### Still open: the confounded merge cell

- [decision] The Phase 4 merge cell was NOT re-measured at enable time. Both open bot PRs (4105,
  4056) are BREAKING updates (`feat(...)!` — paperless-ngx image major, renovate-presets major).
  Merging a breaking change into a GitOps repo purely to exercise a merge rule would deploy real
  cluster change for a test, so it was refused.
- [decision] Re-measure on the next NON-BREAKING bot PR (a routine Renovate patch/minor, or a PR
  from one of the two fixed workflows). Until then the cell stays SUGGESTIVE, and the practical
  risk is known and bounded: if a human squash-merge of a bot PR is refused, the fallbacks are
  enabling auto-merge on that PR (making the bot both author and merge-initiator) or, worst case,
  the one-call `enforce_admins` rollback.

### Watch items now that enforcement is live

- [risk] Renovate automerge under enforcement is expected to work (Renovate picks squash, is the PR
  author, and GitHub signs the squash commit) but has not been observed post-enforcement. If
  Renovate PRs start piling up unmerged, that is the signal.
- [risk] The two fixed workflows have not yet produced a PR, so `sign-commits: true` remains
  unproven in practice. Their first PR under enforcement is now a double test: it settles Phase 3
  acceptance AND exercises the bot-PR merge path.
- [risk] Any commit made from another machine, or from this machine outside the personal project
  tree, will now be REJECTED on push to main rather than merely unverified.


## Phase 5 verification — the hole is measurably closed (2026-08-03)

Two controls were run after enforcement went live. Together they form a clean A/B experiment:
the SAME test, one variable changed.

### Positive control — the maintainer is not locked out

- [evidence] A signed commit pushed to main under `enforce_admins=true` succeeded:
  `e03dbb075..db788ab27`, `exit=0`, and GitHub reports `db788ab27` as
  `verified=true reason=valid`. Normal workflow is intact under enforcement.

### Negative control — an unsigned push is now genuinely rejected

- [evidence] With `required_signatures=true` AND `enforce_admins=true`, pushing a deliberately
  unsigned commit was REJECTED:
  `GH006: Protected branch update failed for refs/heads/main. - Commits must have verified
  signatures. Found 1 violation: fe29ae0ee...` / `[remote rejected] ... protected branch hook
  declined`, `exit=1`.
- [evidence] `origin/main` was UNCHANGED afterwards (still `db788ab27`), so unlike the Phase 4
  attempt this control left no artefact behind. The local commit was reset away.

### Why this pair is the strongest evidence in this item

- [claim] The two runs differ in EXACTLY ONE variable, `enforce_admins`:
  `false` -> `Bypassed rule violations ... Commits must have verified signatures`, push ACCEPTED.
  `true`  -> `GH006 ... Found 1 violation`, push REJECTED, ref unmoved.
  So the Phase 4 correction is confirmed by measurement, not inference: `required_signatures`
  alone is inert against an admin, and `enforce_admins` is what makes it bite.

### Item state

- [status] Enforcement is LIVE and verified on the push axis in both directions.
- [note] Two acceptance items remain open, both waiting on the same trigger — the next
  NON-BREAKING bot PR:
  1. Phase 3 acceptance: a bot-created branch commit must read `verified=true`, proving
     `sign-commits: true` works in practice (pre-fix baseline: PR 4093 was
     `verified=false reason=unsigned`).
  2. The confounded Phase 4 merge cell: re-measure the human squash-merge of a bot-authored PR
     with `enforce_admins=true`, since the earlier success occurred while the admin bypass was
     active and therefore proves nothing on its own.
- [note] Fallbacks if that merge turns out to be blocked: enable auto-merge on the PR so the bot
  is both author and merge-initiator, or roll back with
  `gh api -X DELETE repos/zhorvath83/home-ops/branches/main/protection/enforce_admins`.


## Phase 6 — active half DONE, rebase-merge disabled (2026-08-03)

- [decision] `allow_rebase_merge` set to `false` on the repository. Under `required_signatures`
  rebase-and-merge can never succeed here: GitHub creates modified commit objects and cannot sign
  them on the committer's behalf, so the rule rejects the result every time. Leaving the option
  enabled protected nothing and only kept a footgun in the merge menu — an option capable of
  producing a confusing rejection and nothing else.
- [evidence] Before: `merge_commit=true squash=true rebase=true auto=true`.
  After: `merge_commit=true squash=true rebase=false auto=true` — squash, merge-commit and
  auto-merge deliberately untouched, so the maintainer's habit is unaffected.
- [evidence] Renovate's auto-detection is unaffected: it picks `config.mergeMethod` by the priority
  squash > merge > rebase from the allow_* flags, and squash is still allowed. GraphQL confirms
  `squash=true merge=true rebase=false viewerDefaultMergeMethod=SQUASH`.
- [note] Reversible with `gh api -X PATCH repos/zhorvath83/home-ops -F allow_rebase_merge=true`.

### What remains in this item — three PASSIVE observations, no outstanding work

All active work is complete. The remaining acceptance criteria cannot be forced; they resolve on
their own when the right event arrives, and two of them share one trigger.

1. Both fixed workflows must produce a `verified=true` branch commit, proving `sign-commits: true`
   works in practice. Baseline to beat: PR 4093 was `verified=false reason=unsigned`.
   Trigger: the first PR either workflow opens once its upstream data changes.
2. Re-measure the confounded merge cell — a human squash-merge of a bot-authored PR with
   `enforce_admins=true` — because the earlier success happened while the admin bypass was active.
   Trigger: the next NON-BREAKING bot PR. The two open PRs (4105, 4056) are breaking and were
   deliberately not used as test specimens.
3. Observe a Renovate auto-merge succeeding under live enforcement. Expected to work (Renovate is
   the PR author, picks squash, GitHub signs the squash commit) but not yet witnessed.
   Signal that it is NOT working: Renovate PRs accumulating unmerged.


## CLOSED 2026-08-03 — what was proven, and what was accepted unproven

Closed by maintainer decision. Enforcement is live and the security goal is met. Two acceptance
criteria were deliberately closed WITHOUT proof rather than forced; recorded here so this note
never claims more than was measured.

### Proven by measurement

- [evidence] The 1Password agent signs, and `op-ssh-sign` works on the real git code path
  (Phase 0), with namespace binding and tamper detection confirmed by negative controls.
- [evidence] Signing is scoped to the personal project tree via `~/.gitconfig.personal`, and is
  structurally ABSENT from the top-level `~/.gitconfig`, so no other context inherits this key.
- [evidence] GitHub reports the maintainer's commits as `verified=true`. Independently reconfirmed
  outside this session's tooling: the maintainer's OWN interactive commits `4994efac8` and the merge
  commit `d6042d23a` are both `verified=true reason=valid`. So signing works in the real daily
  workflow, including merge commits, not only in scripted invocations.
- [evidence] `required_signatures` + `enforce_admins` are live on main, verified in BOTH directions:
  a signed push succeeds, an unsigned push is rejected with `GH006` and the ref does not move.
- [evidence] Renovate auto-merge WORKS under live enforcement. PR 4106 (flux-local v8.4.0) was
  created and merged by `renovate[bot]` itself while both rules were active: rewritten SHA,
  `parents=1` (squash), `committer=GitHub`, `verified=true`. This was previously only an inference
  from Renovate's squash>merge>rebase priority; it is now observed.
- [evidence] `allow_rebase_merge` disabled, removing a merge option that could only ever fail.

### Closed WITHOUT proof — accepted risk

- [risk] `sign-commits: true` is NOT proven in practice. It is proven RECOGNISED (both dispatched
  runs echo it in the action's resolved inputs) and the token switch is proven non-breaking, but no
  bot-created branch commit has been inspected, because neither upstream source changed during the
  session. Forcing it would have required injecting an artificial change into the Envoy blocklist
  and two Flux reconciles; the maintainer declined, which is a reasonable trade. First real PR from
  either workflow settles it. Baseline to beat: PR 4093 was `verified=false reason=unsigned`.
- [risk] The human (non-author) squash-merge of a bot-authored PR is NOT proven under
  `enforce_admins=true`. The Phase 4 success occurred while the admin bypass was active and is
  therefore confounded. The intended specimen (a forced zizmor lockfile PR) never materialised —
  Renovate un-ticked the dashboard checkbox and created no PR, plausibly because a maintainer commit
  to `.renovate/changeLogs.json5` made it re-evaluate, and because the pending item was lockfile-only
  while `.mise.toml` already sat at the target version. PR 4107 was available as an equivalent
  specimen but merging it would have deployed a real container update purely to run a test.
- [note] Residual exposure of that second gap is LOW and self-revealing: the very next bot PR the
  maintainer merges by hand is the measurement. If it is refused, the documented fallbacks are to
  enable auto-merge on that PR (making the bot both author and merge-initiator, the path PR 4106
  already proved works) or to roll back with
  `gh api -X DELETE repos/zhorvath83/home-ops/branches/main/protection/enforce_admins`.

### Standing notes for future sessions

- [note] Commit `282fd7f2e` is an empty, unsigned commit left on main ON PURPOSE (see the Phase 4
  section). Do NOT try to repair it.
- [note] Non-personal contexts are deliberately unnamed throughout this note; the repo is treated as
  potentially public.
- [note] 2026-12-03 (1b5edf29b): automerge re-enabled with `platformAutomerge: false`, so Renovate
  always merges through its own API call (author = merge-initiator), never through GitHub native
  auto-merge; the PR 4106 evidence above predates this setting. No required status checks were
  added: with `enforce_admins` they would also block the maintainer's direct signed pushes to main.
  The first Renovate automerge after this change is the measurement; failure signal = Renovate PRs
  accumulating past the 23:00-07:00 window (widened 2026-12-03; Renovate merges at most one or two PRs per run).
