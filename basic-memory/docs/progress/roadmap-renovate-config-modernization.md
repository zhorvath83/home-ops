---
title: roadmap-renovate-config-modernization
type: note
permalink: home-ops/docs/progress/roadmap-renovate-config-modernization
tags:
- renovate
- roadmap
- config
- completed
---

# Renovate Config Modernization — Completed

## Status: completed
## Priority: medium
## Area: renovate
## Created: 2026-05-25
## Completed: 2026-05-25

## Summary

Surveyed 6 reference repos (buroa, szinn, billimek, onedr0p, heavybullets, bjw-s-labs) and aligned our Renovate config with community patterns. Made 4 user decisions converging toward bjw-s-labs defaults.

## Changes Made

| Change | Before | After |
|--------|--------|-------|
| `:separatePatchReleases` preset | In extends array | Removed — only Helm charts get separateMinorPatch |
| `minimumReleaseAge` | Global 3-day cooldown | Removed — per-rule cooldowns on GitHub Actions |
| `rebaseWhen` | `"conflicted"` | `"auto"` — aligns with bjw-s-labs |
| Helm chart automerge | All minor/patch automerged | Selective: only kube-prometheus-stack |
| GitHub Actions automerge | None | Minor/patch with 3-day cooldown; actions/* fast-track at 1 min |
| Container automerge rules | Digest rule + minor/patch rule (4 prefixes each) | Merged: digest+minor+patch for 3 trusted prefixes; coredns minor+patch separately |
| Labels | renovate/image + dep/major/minor/patch | type/major/minor/patch/digest + renovate/container/helm/github-action/github-release (composable) |
| GitHub labels | No Renovate labels | 5 labels: renovate/container, renovate/helm, renovate/github-action, renovate/github-release, renovate/talos |
| commitBodyTable | Not set | true |
| suppressNotifications | prIgnoreNotification only | + prEditedNotification |
| automergeType | Repeated per rule in autoMerge.json5 | Set globally via :automergeBranch preset — removed per-rule overrides |

## Bug Fix (second commit)

- GHA fast-track rule used matchPackageNames (regex) — both GHA rules matched actions/*, Renovate took the most restrictive minimumReleaseAge (3 days). Fixed by: adding excludePackagePrefixes to general rule + using matchPackagePrefixes for fast-track.
- Deduplicated trusted container prefixes (merged digest + minor/patch rules into one, separate coredns-only rule).
- Removed redundant ghcr.io/bjw-s-labs prefix (ghcr.io/bjw-s already matches it).

## Files Modified

- `.renovaterc.json5` — root config
- `.renovate/autoMerge.json5` — automerge rules
- `.renovate/overrides.json5` — labels and overrides
- `.github/labels.yaml` — GitHub labels

## Deferred

- home-operations/renovate-presets adoption — revisit after changes stabilize
- Grafana dashboard custom manager — add when repo has GrafanaDashboard CRs
- platformAutomerge — only meaningful with PR-based automerge
- helpers:pinGitHubActionDigestsToSemver upgrade

## Survey Reference

Full 6-repo comparison tables are preserved in the original roadmap note.

## Relations

- implements [[AD-020-renovate-cloud-fragments]]
- relates_to [[docs/areas/flux-gitops]]
- relates_to [[docs/areas/k8s-workloads]]
## Follow-up (2026-08-06) — talos-group renovate/artifacts false negative fix

- [problem] Every talos-group PR failed the `renovate/artifacts` check (state=failure, "Artifact file update failure") — a structural false negative, not a content defect (PR #4112 merged correct).
- [mechanism] The talos group bumps `siderolabs/talos` via two managers in one branch: `mise` (aqua tool, github-tags) and `regex` custom (`custom.talos-factory` datasource — `.mise.toml` TALOS_VERSION + `talosupgrade.yaml` version). A git-tracked `mise.lock` exists, so `mise.updateArtifacts` runs `mise lock`, which fails in Renovate's temp env ("mise trust"). The existing `matchManagers:["mise"]` `skipArtifactsUpdate:true` rule covered only the mise upgrade; Renovate reads `skipArtifactsUpdate` at branch level (`get-updated.ts`; `patchConfigForArtifactsUpdate` does not re-derive per manager), so the mixed branch's skip was non-uniform → `mise lock` ran → `artifactError` → check failed.
- [fix] commit c6d4ef3b2 — added `matchDatasources:["custom.talos-factory"], skipArtifactsUpdate:true` to `.renovate/overrides.json5`, so every upgrade in the talos branch skips → branch-level skip uniform → `mise.lock` regen no longer runs.
- [why-not-repo-wide] A repo-root `skipArtifactsUpdate:true` would also disable terraform `.terraform.lock.hcl` updates (PRs #4130/#4131 pass today with lock updates). The `custom.talos-factory` match is targeted — docker/helm/terraform unaffected.
- [evidence] talos PRs #4112/#4044/#3979 all show the failure; pure mise-manager tool PRs #4122/#4113/#4109/#4096 do not (skip uniform there). The exact `mise lock` stderr is Mend-hosted-log-only (auth-gated); mise attribution triangulated from the repo's own skip-rule comment + Renovate source + behavior.
- [open-verification] End-to-end green only observable on the NEXT talos bump or a manual Renovate dry-run — not yet confirmed.
- [follow-up out-of-scope] `renovate-config-validator` reports 5 pre-existing version-skew errors in `.renovaterc.json5` root (`baseBranchPatterns` + `flux`/`helm-values`/`helmfile`/`kubernetes` `managerFilePatterns`); orthogonal, separate task.
### Correction (2026-08-06)

The `[follow-up out-of-scope]` bullet above is SUPERSEDED - it framed the 5 `renovate-config-validator` errors as "version-skew ... orthogonal, separate task". Verified verdict: FALSE POSITIVE, not a real config error.

- [cause] The 5 errors (`baseBranchPatterns` + `flux`/`helm-values`/`helmfile`/`kubernetes` `managerFilePatterns`) came from a stale npx-cached validator `renovate@37.440.7`. `managerFilePatterns` is the current name since Renovate v40.2.0 (PR #34615, renamed from `fileMatch`); `baseBranchPatterns` since v41.34.0 (PR #35579, renamed from `baseBranches`). The stale validator predates both renames -> "Invalid configuration option" x5.
- [confirm] `renovate@44.14.1` validates the same config with 0 errors; Mend hosted Renovate accepts it (Dependency Dashboard #631 active 2026-08-06, no open "Fix Renovate Configuration" issue; PRs generate correctly).
- [warning] Do NOT revert to the old names `baseBranches`/`fileMatch` - they are the deprecated predecessors; the current names are correct and the hosted Renovate expects them.
- [durable fix] A pre-commit hook now validates `.renovaterc.json5` + all `.renovate/*.json5` fragments on every change (commit 55bb8fd56). Three findings shaped it:
  1. The root validator does NOT read local fragments - root-only validation is false security; the hook validates every fragment standalone (proven: a broken fragment passes root validation but fails standalone).
  2. Validation is offline-capable and deterministic with GITHUB_TOKEN unset (the validator skips `github>` preset resolution without a token - no network dependency, no secret in the repo).
  3. The hook uses `language: node` (not mise-pinned `npm:renovate`): mise aube npm backend refuses to install renovate on a `@yarnpkg/libzip@3.2.2` provenance downgrade. Bypassing aube (`npm.shell_out=true` or `trust_policy_excludes`) would weaken supply-chain trust repo-wide for a lint hook - rejected. The pre-commit node env installs `renovate@44.14.1` via plain npm, sidestepping both aube and the node-engine constraint.
- [open] Auto-bump of the pinned `renovate@44.14.1` is deferred: the existing customManagers regex captures the whole `package@version` string as `currentValue` (verified), so a new matchStrings/manager is needed for the `# renovate:` annotation - separate follow-up (no new machinery built without approval).

- [superseded] The "[open] Auto-bump ... deferred" bullet above is SUPERSEDED. Case C auto-bump follow-up CLOSED (2026-08-06): ZERO code change - not a new customManager, but the finding that the built-in Renovate `pre-commit` manager natively handles `language: node` hook `additional_dependencies` (depType `pre-commit-node`, datasource `npm`). The auto-bump has been functional since commit `55bb8fd56` (when `language: node` + `additional_dependencies: ["renovate@44.14.1"]` landed), with no extra machinery.
- [proof] Reproduce with `renovate --platform=local --dry-run=extract` (renovate@44.14.1) from the repo root: the dep extracts as depType `pre-commit-node`, depName `renovate`, currentValue `44.14.1`, datasource `npm`, packageFile `.pre-commit-config.yaml`, no `skipReason`. Verified against the committed config WITH NO customManager - count=1 - so the customManager was redundant.
- [why-not] A customManager would have been WORSE: it loses `autoMerge.json5` `matchManagers:["pre-commit"]` (minor/patch/digest automerge) and `semanticCommits.json5` `matchManagers:["pre-commit"]` (the `chore(pre-commit): hook renovate` scope) - the built-in path keeps both.
- [audit] npm-datasource audit: the `renovate` dep hits no docker/helm/github group/label/changelog/disabledDatasources rule; only the generic `type/{major,minor,patch,digest}` labels apply (all present in `.github/labels.yaml` -> label-sync stays green). No exclusion or label addition needed.

## Follow-up (2026-12-30) — talos group mise lock failure (#4983)

- [problem] The Talos patch PR #4983 (v1.14.8 → v1.14.9) sat red from 2026-12-22 on `renovate/artifacts`: `mise ERROR cannot lock siderolabs/talos: not configured in this project`. The 2026-11-30 group PR #4843 failed the same way, and `mise.lock` was fixed by hand in 382e43b30.
- [mechanism] Renovate gathers every upgrade of a branch per package file (`update/branch/get-updated.ts`, `packageFileUpdatedDeps`) and passes all of them to each manager's `updateArtifacts`; the mise manager runs `mise lock <depName...>` over them (`manager/mise/artifacts.ts`). The Talos group put the mise tool `aqua:siderolabs/talos` (datasource github-tags, packageName `siderolabs/talos`) and the regex-annotated `TALOS_VERSION` (`custom.talos-factory`, depName `siderolabs/talos`) into one branch, both in `.mise.toml`, so `mise lock 'aqua:siderolabs/talos' siderolabs/talos` ran and mise rejected the second name.
- [evidence] Split arrivals pass: #4924 (factory version only, `.mise.toml` + `talosupgrade.yaml`) and #4941 (the aqua tool only, `mise.lock` regenerated) were both merged by Renovate in December.
- [fix] `.renovate/groups.json5` Talos group: `matchDatasources` narrowed to `custom.talos-factory` + `docker`, so talosctl gets its own PR. No `installer`/`talosctl` image is referenced in the repo today, so the group now holds only the factory versions (`.mise.toml` TALOS_VERSION + tuppr `talosupgrade.yaml`).
- [why-not-skip] Re-adding `skipArtifactsUpdate` (the 2026-05-26 and 2026-08-06 fix) was rejected: 3c32d360b removed it because a skipped lock leaves stale URLs and checksums in `mise.lock`.
- [tradeoff] talosctl and the cluster Talos version now arrive in separate PRs and can differ by a patch for a few days; minor bumps of both stay manual (platform list).
- [latent] Any future group mixing a mise tool with a regex-annotated `.mise.toml` env var (e.g. `KUBERNETES_VERSION` with kubectl) would fail the same way.
- [open-verification] Pending until the config is on `main`: Renovate should rewrite #4983 without the aqua tool (green `renovate/artifacts`, gate restarts) and open a separate talosctl PR with `mise.lock` updated.
- [related] Same change set: `rebaseWhen: conflicted` against the automerge starvation, recorded in [[AD-026-renovate-automerge-policy]].
