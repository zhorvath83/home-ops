---
title: AD-026-renovate-automerge-policy
type: decision
permalink: home-ops/docs/decisions/ad-026-renovate-automerge-policy
decision_id: AD-026
topic: Renovate automerge and release-age policy
status: active
decided_at: '2026-12-03'
decision: Renovate auto-merges patch and digest updates for every package and minor
  updates outside a platform list, 3 days after release, at any time of day, merging
  itself (platformAutomerge false) once every CI check and the release-age gate are
  green, without rebasing a PR that is only behind main (rebaseWhen conflicted); majors
  and platform minors stay manual and carry the renovate/manual-merge label.
rationale: Manual merging of 15-20 low-risk Renovate PRs a day was pure toil; the
  3-day soak guards against broken or compromised releases; the platform list keeps
  changes that can take down the single node, its network, GitOps, secrets, ingress,
  auth or the per-app network policies under review; Renovate-side merging is the
  only way path-filtered workflows can gate a merge.
tradeoffs: No required status checks on main (enforce_admins would block direct pushes);
  unattended node reboots at any time of day on Talos/Kubernetes patch bumps; the
  soak for undated registries is PR age, not release age, via repo-owned workflow;
  a PR merges on CI that ran against an older main, so two updates can land without
  being tested together (rebaseWhen conflicted); Renovate merges one PR per run.
related_areas:
- talos-cluster
- flux-gitops
- networking
verified_against:
- .renovaterc.json5
- .renovate/autoMerge.json5
- .github/workflows/release-age-gate.yaml
- .github/labels.yaml
---

# AD-026 — Renovate automerge and release-age policy

## Metadata (observation-form, schema validation)

- [decision_id] AD-026
- [status] active
- [decided_at] 2026-12-03
- [topic] Renovate automerge and release-age policy

## Context

- [observation] Automerge had been switched off for every rule since f4893aac9 (2026-08-19, no recorded reason), so every Renovate PR was merged by hand; on 2026-12-03 that was 17 PRs in one day, all green.
- [observation] `main` has `required_signatures` + `enforce_admins` and no required status checks. The CI workflows Flate and Route Auth Guard are path-filtered (`kubernetes/**`, `.mise.toml`), so they cannot be required checks without blocking every PR that does not touch those paths.
- [observation] Renovate 42+ defaults `minimumReleaseAgeBehaviour` to `timestamp-required`: a release without a timestamp is never treated as old enough. Only Docker Hub, GitHub, Helm repos, pre-commit, Actions and the mise tool datasources return timestamps; ghcr.io, quay.io, registry.k8s.io, public.ecr.aws, azurecr and the custom Talos factory datasource do not, and they carry most of this repo's dependencies (122 of the ghcr.io kind on 2026-12-03).
- [observation] 2026-12-30: green, gated non-platform minor PRs had waited up to 24 days (#4906 since 2026-12-06, 11 such PRs) while Renovate merged 37 PRs between 2026-12-14 and 2026-12-30, almost all patch or digest. Cause, from the Renovate source: `process/sort.ts` orders branches pin → digest → patch → minor, `process/write.ts` stops the run after one automerge, and `rebaseWhen: auto` acts as `behind-base-branch` under automerge, so every merge or push to `main` rebased every open PR and re-ran its CI (#4906 was force-pushed 139 times, about 6 a day). The run after a merge only rebased; the next one merged the first green branch, which was always a patch or digest while one was waiting. The Renovate docs describe the same deferral under `automergeType`.

## Decision

- [decision] Patch and digest updates auto-merge for every package, platform included.
- [decision] Minor updates auto-merge, 0.x included, except for the platform list: Talos, Kubernetes, Cilium, Flux Operator/CLI, cert-manager, External Secrets, 1Password Connect, Envoy Gateway, democratic-csi, VolSync, pocket-id, cloudflared, tuppr, the Prometheus stack and the bjw-s app-template chart (it renders the per-app CNPs, [[AD-025-app-template-chart-generated-cnps]]). The platform list sets `separateMinorPatch` so its patches still arrive as separate, auto-mergeable PRs. Majors never auto-merge.
- [decision] Every update waits 3 days. Where the datasource has release timestamps, Renovate's global `minimumReleaseAge: 3 days` enforces it. The undated registries use `timestamp-optional` plus the `renovate/release-age-gate` label, and `.github/workflows/release-age-gate.yaml` keeps a pending `release-age-gate` commit status until the versions in the PR are 72 hours old (hourly re-check). Age is measured from PR creation or the last force-push whose commit message differs from the previous one: Renovate rewrites the same PR when a newer version appears, and `commitBodyTable` puts every version (group PRs included) into the message, while a rebase re-pushes the same message. Removing the label lifts the gate manually.
- [decision] Merges run at any time of day: no `automergeSchedule`. The 23:00-07:00 window it replaced (2026-12-03 to 2026-12-13) let through only 2-3 merges a night against 3-4 new gated PRs a day, so the backlog grew.
- [decision] Renovate merges itself (`platformAutomerge: false`), so every reported status gates the merge, including the path-filtered workflows and the release-age gate. No required status checks are configured on `main`.
- [decision] `rebaseWhen: conflicted` (amended 2026-12-30): Renovate rebases a branch only when it conflicts and automerges a green PR even when it is behind `main`. The queue drains at one merge per run without a rebase and CI round between merges, and a PR's commit status (the release-age gate included) stays on its SHA.
- [decision] `renovate/manual-merge` label (added 2026-12-30): every update Renovate will not merge itself carries it, whatever its registry: majors, platform minors, towonel, pins. `is:open label:renovate/manual-merge` lists the PRs that need a human; the release-age-gate label says nothing about that, it only marks the undated registries. The last rule of `autoMerge.json5` sets it with `matchJsonata: ["$exists(updateType) and automerge = false"]`: Renovate applies the packageRules in order on the config the earlier rules already changed, so the rule reads the settled `automerge` value without repeating the platform list. The guard matters: in the pre-lookup pass no update type is known and `automerge` is still the default false (checked with Renovate 45.55.1's `applyPackageRules`: without the guard every update got the label).

## Rationale

- [observation] Platform components are the ones whose failure takes out the single node, the CNI, GitOps reconciliation, secret delivery, ingress, SSO or per-app network policy, and whose recovery may need out-of-band `kubectl`/`talosctl` work; a patch is low enough risk to automate, a minor is reviewed.
- [observation] The 3-day soak lets broken or compromised releases be pulled before they reach the cluster. The time since the versions last changed in the PR is never longer than the release age, so it is a conservative stand-in where no release timestamp exists. Measuring from PR creation alone was rejected: a PR opened for 1.2.3 and rewritten to a fresh 1.2.4 would pass with no soak.
- [observation] Two mechanisms, not one: Renovate's native `minimumReleaseAge` stays wherever timestamps exist because it measures true release age, restarts on a re-pushed Docker Hub tag, picks the newest version that is already old enough instead of chasing the latest, opens no PR during the wait (less CI and rebase churn), and needs no repo-owned code. The gate covers only the registries where the native check cannot work.
- [observation] Throughput beats timing: Renovate stops a run after one automerge, so a merge window caps merges per day by the number of runs inside it. Failures surface through Flux Pushover alerts.
- [observation] GitHub native auto-merge waits only for required checks; with none configured it would merge before CI. Renovate-side merging reads every status instead.

## Tradeoffs

- [observation] No required status checks on `main`: a manual merge of a red PR is not blocked by GitHub. Required checks were rejected because `enforce_admins` would also block the maintainer's direct signed pushes.
- [observation] Talos and Kubernetes patch bumps reboot the only node unattended at any time of day, including when the cluster is in use (see `kubernetes/apps/system-upgrade/CLAUDE.md`).
- [observation] For undated registries the soak is measured from PR creation, by repo-owned machinery (one workflow, an hourly scheduled run). A new undated registry must be added to the list in `autoMerge.json5`, otherwise its updates wait in the dashboard's Pending Status Checks. A gated package that releases more often than every 72 hours (e.g. llama.cpp server builds) never passes the gate on its own; its PR is merged by hand or by removing the label.
- [observation] With `rebaseWhen: conflicted` a PR merges on CI that ran against an older `main`, so two updates can land one after the other without being tested together; the Renovate docs call `conflicted` not recommended with automerge for this reason. Accepted: the updates touch independent apps and CI renders the manifests statically. The docs' other objection, branch protection that requires up-to-date PRs, does not apply: `main` has no required checks.
- [observation] Renovate still merges at most one PR per run, patch and digest first. Grouping the non-platform patch/digest updates is not an upgrade path for the gated registries: a group's commit message lists every version, so a new release of any member resets the release-age gate, and a large group would rarely stay unchanged for 72 hours.
- [observation] The dashboard permanently shows two `timestamp-optional` warnings under Repository Problems; they are expected.
- [observation] `renovate/manual-merge` marks only the PRs that are manual by config. A PR that should automerge but is blocked (red CI, a `renovate/artifacts` failure, a gate that never passes) carries no label; `is:pr is:open author:app/renovate status:failure` lists the red ones.
- [observation] Renovate stops updating a PR's labels once the Labeler workflow has added an `area/*` label: it compares the labels it recorded in the PR body with the current ones and treats any difference as a user edit. A label rule change therefore reaches only new PRs, and a PR rewritten from patch to minor keeps `type/patch` (#4933 recorded `type/minor` but shows `type/patch`, 2026-12-30).

## Related

- extends [[AD-020-renovate-cloud-fragments]]
- relates_to [[AD-025-app-template-chart-generated-cnps]]
- relates_to [[AD-019-tuppr-system-upgrade]]
- relates_to [[talos-cluster]]
- relates_to [[main-branch-protection-and-commit-signing]]
