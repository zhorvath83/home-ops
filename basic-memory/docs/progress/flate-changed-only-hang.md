---
title: flate-changed-only-hang
type: roadmap
permalink: docs/roadmap/flate-changed-only-hang
topic: Track the upstream flate regression that makes changed-only runs (--base) loop
  forever, keep the pre-commit flate-test hook usable meanwhile
status: done
priority: medium
scope: 'flate v0.8.0 (and main @ 7fdffc3d) never terminates in changed-only mode (test/diff
  all/build all with --base) for this repo shape; the pre-commit flate-test hook (flate
  test --base HEAD) hangs on ~9 of 16 probed app dirs. Covers: file the upstream issue
  with the minimal reproduction, pin flate to v0.7.3 locally until a fixed release,
  then unpin and re-verify.'
rationale: Commits touching affected apps cannot pass pre-commit (hook spins at ~180%
  CPU for hours); CI is unaffected because it runs a full render (no --base).
options:
- Pin aqua:home-operations/flate to 0.7.3 in .mise.toml + Renovate hold until a fixed
  release (recommended)
- Move cluster-settings into each namespace dir (workaround verified on the reproduction;
  impractical here, every namespace uses the shared components/common component)
- Drop --base from the pre-commit hook (full render ~4 s; loses changed-only scoping)
related_areas:
- flux-gitops
---

> Originally at `docs/roadmap/flate-changed-only-hang`. Moved to `docs/progress/` upon completion per the project's "Fully implemented roadmap items → progress/" convention.

# flate-changed-only-hang

flate is the GitOps render checker (CI full render in `.github/workflows/flate.yaml`, changed-only render in the pre-commit `flate-test` hook). Since v0.8.0 the pre-commit hook hangs forever on many commits under `kubernetes/`. Investigated 2026-11-25; root cause is an upstream regression, not this repository. This note tracks the upstream issue and the local mitigation until a fixed release ships.

## Metadata (observation-form)

- [type] roadmap
- [status] done — fixed upstream in flate v0.8.1 (#1688, closes #1680); 0.8.1 adopted 2026-11-30 via Renovate PR #4870, local 0.7.3 pin and Renovate hold dropped (never committed)
- [priority] medium
- [area] flux-gitops

## Findings

- [symptom] `flate test --path kubernetes/flux/cluster --base HEAD --strict-substitutions --no-progress` (pre-commit hook) never returns; ~180% CPU; observed running >7h. Full render (no --base) passes in ~4.4 s, 198 passed.
- [symptom] In this repo 9 of 16 probed app dirs hang on a comment-only edit (e.g. kube-system/k8tz, database/postgres, observability/speedtest-exporter, blackbox-exporter, smartctl-exporter, vmalert-logs); others pass (paperless, pocket-id, external-dns, llama-cpp, kube-prometheus-stack, victoria-logs, flux-instance). What distinguishes the two groups is NOT isolated.
- [regression] `git bisect run` v0.7.3..v0.8.0 → first bad commit `013afbd2` "fix(discovery): read a Flux object the way its parent renders it (#1547)". Deterministic: parent `d5f77eac` 6/6 pass, `013afbd2` 6/6 hang (two trigger edits x3).
- [regression] Still hangs on flate `main` @ `7fdffc3d8991124117a34cee0a8ac71f9fa90e82` (43 commits after v0.8.0, includes #1644 depwait readiness fix). No upstream issue existed as of 2026-11-25 (only open issue: Renovate Dashboard).
- [mechanism] Goroutine dump: both trees (orig/current) spin in `discovery.(*Session).advance` (`internal/engine/discovery/discard_pinned_working_tree_files.go`); inner `for d.request.Preparation != nil` loop only breaks when a round prepares nothing.
- [mechanism] Instrumented local v0.8.0 build (one slog.Debug after preparePendingProducer): the root `flux-system/cluster-apps` is re-prepared forever with prepared=true (616x in 20 s on the real tree, 17934x in 10 s on the reproduction).
- [trigger] Required: root Kustomization `postBuild.substituteFrom` ConfigMap `cluster-settings` that the root itself renders via an out-of-directory path (`resources: ../../components/...`), plus a change inside a child Kustomization spec.path. A HelmRelease in the child is sufficient but not necessary (postgres: CNPG Cluster, no HR, also hangs).
- [control] Passes on the reproduction (v0.8.0): no --base; root without substituteFrom; cluster-settings inside the namespace dir; child renders only a plain ConfigMap; editing the child ks.yaml or cluster-settings.yaml instead of the child path.
- [control] Hangs on the reproduction: adding a new file to the child path; HelmRelease with missing chart source; `diff all --base HEAD`; `build all --base HEAD`.
- [side-effect] The flate-test hook also needed the sandbox lifted in Claude sessions (promtool-rule-tests hook mktemp EPERM) — separate, environmental.

## Plan

- [done] Upstream issue filed 2026-11-25: https://github.com/home-operations/flate/issues/1680
- [done] 2026-11-25: `.mise.toml` `"aqua:home-operations/flate" = "0.7.3"` (was 0.8.0, Renovate PR #4809); `mise lock` regenerated (only flate entries changed: version, URLs, checksums).
- [done] 2026-11-25: Renovate hold in `.renovate/overrides.json5` — packageRule matchManagers [mise], matchPackageNames [aqua:home-operations/flate], `allowedVersions: "!/^0\\.8\\.0$/"`. Blocks ONLY 0.8.0, so any later release (0.8.1, 0.9.0, …) still opens a Renovate PR = the re-test trigger. renovate-config-validator: Passed.
- [verified] 2026-11-25 with flate 0.7.3 on the real tree: `flate test --base HEAD` with the staged speedtest-exporter change → 4 passed, 126 skipped, 3.6 s (hung forever on 0.8.0); full render → 198 passed, 4.1 s.
- [impact] CI was affected too: `.github/workflows/flate.yaml` PR diff job runs `flate diff "$KIND" --base "$BASE_SHA"` (capped by timeout-minutes: 15, PR #4825). CI installs flate via jdx/mise-action from `.mise.toml`, so the 0.7.3 pin covers CI as well.
- [done] 2026-11-30: speedtest-exporter cache fix committed and pushed as 36f744f14 (pre-commit flate-test passed on flate 0.8.1).
- [done] 2026-11-30: #1680 closed upstream; fix shipped in v0.8.1 as PR #1688 "discovery: stop re-preparing a producer that made no progress". Renovate PR #4870 (0.8.0 → 0.8.1) merged to main as 74db39491.
- [verified] 2026-11-30 flate 0.8.1: reproduce.sh → full and changed-only both `4 passed` in 1.2 s (no timeout). Real tree, hook command (`flate test --base HEAD --strict-substitutions`) on a comment edit in kube-system/k8tz/app/kustomization.yaml → exit 0, 72 passed · 71 skipped, 2.9 s.
- [done] 2026-11-30: the uncommitted 0.7.3 pin (.mise.toml, mise.lock) was discarded in favour of the upstream bump; the uncommitted flate packageRule was removed from `.renovate/overrides.json5` (file back to HEAD).
- [superseded] When Renovate opens a flate PR (> 0.8.0): run reproduce.sh with that version (`FLATE=$(mise where aqua:home-operations/flate@<ver>)/flate ./reproduce.sh`); also check #1680 status.
- [done] 2026-11-30 (passed on 0.8.1, see [verified] above) — was: If it passes: merge the Renovate bump, REMOVE the flate packageRule from `.renovate/overrides.json5`, run the pre-commit flate-test hook on a comment edit in kubernetes/apps/kube-system/k8tz/app/kustomization.yaml (must finish in seconds), then close this item (status done).
- [n/a] Not needed, 0.8.1 passes — was: If it still hangs: close the Renovate PR, extend the allowedVersions exclusion to that version, comment the result on #1680.

## Upstream issue

- [issue] https://github.com/home-operations/flate/issues/1680 — opened 2026-11-25
- [related] home-operations/flate PR #1547 (introduced), PR #1644 (merged, does not fix), PR #1672 (open, changed-only empty-diff fix, unrelated)

## Issue text (as filed in #1680)

~~~~markdown
**Title:** `--base` runs never finish when the root Kustomization substitutes from a ConfigMap it renders from outside the namespace directory

## Description

Since v0.8.0, `flate test`, `flate diff all` and `flate build all` with `--base` never finish when all three of these are true:

1. The root Kustomization has `postBuild.substituteFrom` with a ConfigMap.
2. The root Kustomization renders that ConfigMap, and the namespace layer includes it from a directory outside its own (`resources: - ../../components/vars`).
3. The change is inside the `spec.path` of a child Kustomization that renders a HelmRelease.

The process prints nothing and keeps using CPU until it is killed. Without `--base`, the same tree renders in about a second.

## Steps to reproduce

The script below creates a small Git repository, commits it, appends a comment to `kubernetes/apps/demo/app/manifests/kustomization.yaml`, and runs:

```
flate test --path kubernetes/flux/cluster --base HEAD --strict-substitutions --no-progress
```

```
FLATE=/path/to/flate ./reproduce.sh
```

It needs `git`, `timeout`, and network access to `ghcr.io`.

<details>
<summary>reproduce.sh</summary>

```bash
#!/usr/bin/env bash
# Minimal reproduction: changed-only run (--base) never terminates (flate >= 013afbd2, v0.8.0).
# Usage: FLATE=/path/to/flate ./reproduce.sh [workdir]   (needs git, timeout, network to ghcr.io)
set -euo pipefail

FLATE="${FLATE:-flate}"
DIR="${1:-$(mktemp -d)}"
mkdir -p "$DIR" && cd "$DIR"
git init -q -b main

write() { mkdir -p "$(dirname "$1")"; cat > "$1"; }

write kubernetes/flux/cluster/ks.yaml <<'EOF'
---
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata:
  name: cluster-apps
  namespace: flux-system
spec:
  interval: 1h
  path: ./kubernetes/apps
  prune: true
  sourceRef:
    kind: GitRepository
    name: flux-system
  postBuild:
    substituteFrom:
      - kind: ConfigMap
        name: cluster-settings
EOF

write kubernetes/apps/kustomization.yaml <<'EOF'
---
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - ./flux-system
  - ./demo
EOF

# The ConfigMap the root substitutes from is rendered by the root itself,
# reached through a path OUTSIDE the namespace directory.
write kubernetes/apps/flux-system/kustomization.yaml <<'EOF'
---
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
namespace: flux-system
resources:
  - ../../components/vars
EOF

write kubernetes/components/vars/kustomization.yaml <<'EOF'
---
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - ./cluster-settings.yaml
EOF

write kubernetes/components/vars/cluster-settings.yaml <<'EOF'
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: cluster-settings
data:
  GREETING: hello
EOF

write kubernetes/apps/demo/kustomization.yaml <<'EOF'
---
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
namespace: demo
resources:
  - ./app/ks.yaml
EOF

write kubernetes/apps/demo/app/ks.yaml <<'EOF'
---
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata:
  name: demo
spec:
  interval: 1h
  path: ./kubernetes/apps/demo/app/manifests
  prune: true
  sourceRef:
    kind: GitRepository
    name: flux-system
    namespace: flux-system
  targetNamespace: demo
EOF

write kubernetes/apps/demo/app/manifests/kustomization.yaml <<'EOF'
---
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - ./ocirepository.yaml
  - ./helmrelease.yaml
EOF

write kubernetes/apps/demo/app/manifests/ocirepository.yaml <<'EOF'
---
apiVersion: source.toolkit.fluxcd.io/v1
kind: OCIRepository
metadata:
  name: app-template
spec:
  interval: 1h
  layerSelector:
    mediaType: application/vnd.cncf.helm.chart.content.v1.tar+gzip
    operation: copy
  ref:
    tag: 4.4.0
  url: oci://ghcr.io/bjw-s-labs/helm/app-template
EOF

write kubernetes/apps/demo/app/manifests/helmrelease.yaml <<'EOF'
---
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: demo
spec:
  interval: 1h
  chartRef:
    kind: OCIRepository
    name: app-template
EOF

git add -A
git -c user.name=repro -c user.email=repro@example.invalid commit -qm init

# A comment-only edit inside the HelmRelease's Kustomization path.
echo "# comment-only change" >> kubernetes/apps/demo/app/manifests/kustomization.yaml

echo "full render (expected: passes):"
timeout 30 "$FLATE" test --path kubernetes/flux/cluster --strict-substitutions --no-progress || echo "exit=$?"

echo "changed-only render (v0.8.0: never returns, timeout exit 124):"
timeout 30 "$FLATE" test --path kubernetes/flux/cluster --base HEAD --strict-substitutions --no-progress || echo "exit=$?"
```

</details>

**Expected:** `✓ 4 passed`, which is what v0.7.3 prints.

**Actual:** no output, and the command never returns. `timeout 30` ends it with exit code 124.

## Regression

| Version | Result |
| --- | --- |
| v0.7.3 | passes |
| `d5f77eac` | passes |
| `013afbd2` (#1547) | never returns |
| v0.8.0 | never returns |
| `main` at `7fdffc3d` | never returns |

`git bisect` between v0.7.3 and v0.8.0 identifies `013afbd2` ("fix(discovery): read a Flux object the way its parent renders it", #1547) as the first bad commit. The result is the same on every run.

## What changes the result

Results with v0.8.0, starting from the reproduction:

| Change | Result |
| --- | --- |
| Run without `--base` | passes |
| Remove `postBuild.substituteFrom` from the root Kustomization | passes |
| Move `cluster-settings.yaml` into `kubernetes/apps/flux-system/` | passes |
| Replace the child's OCIRepository and HelmRelease with a plain ConfigMap | passes |
| Edit `kubernetes/apps/demo/app/ks.yaml` or `cluster-settings.yaml` instead of the child's files | passes |
| Add a new file to the child's path instead of a comment | never returns |
| Remove the OCIRepository so the chart source is missing | never returns |
| `flate diff all --base HEAD` or `flate build all --base HEAD` | never returns |

## Where it loops

A goroutine dump of the hung process shows each tree, orig and current, running the loop in `discovery.(*Session).advance` in `internal/engine/discovery/discard_pinned_working_tree_files.go`:

```go
for d.request.Preparation != nil {
    frontier, err := d.loader.Options.Session.RefreshProducers(ctx, admission, d.request)
    ...
    prepared, err = d.prepareDemandedProducers(ctx, slices.Collect(frontier.Demands()), root)
    ...
    if !prepared {
        break
    }
}
```

I added a debug log after `preparePendingProducer` in `prepareDemandedProducers`. On the reproduction it logs `Kustomization flux-system/cluster-apps` with `prepared=true` on every pass, about 18,000 times in 10 seconds, so the loop never breaks.

## Environment

- flate v0.8.0, the release binary installed with mise. Local builds of `013afbd2` and `main` at `7fdffc3d` behave the same way.
- macOS arm64
~~~~

## Reproduction script (reproduce.sh)

Validated 2026-11-25: v0.7.3 → full and changed-only pass; v0.8.0 and main@7fdffc3 → full passes, changed-only exits 124 under timeout.

```bash
#!/usr/bin/env bash
# Minimal reproduction: changed-only run (--base) never terminates (flate >= 013afbd2, v0.8.0).
# Usage: FLATE=/path/to/flate ./reproduce.sh [workdir]   (needs git, timeout, network to ghcr.io)
set -euo pipefail

FLATE="${FLATE:-flate}"
DIR="${1:-$(mktemp -d)}"
mkdir -p "$DIR" && cd "$DIR"
git init -q -b main

write() { mkdir -p "$(dirname "$1")"; cat > "$1"; }

write kubernetes/flux/cluster/ks.yaml <<'EOF'
---
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata:
  name: cluster-apps
  namespace: flux-system
spec:
  interval: 1h
  path: ./kubernetes/apps
  prune: true
  sourceRef:
    kind: GitRepository
    name: flux-system
  postBuild:
    substituteFrom:
      - kind: ConfigMap
        name: cluster-settings
EOF

write kubernetes/apps/kustomization.yaml <<'EOF'
---
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - ./flux-system
  - ./demo
EOF

# The ConfigMap the root substitutes from is rendered by the root itself,
# reached through a path OUTSIDE the namespace directory.
write kubernetes/apps/flux-system/kustomization.yaml <<'EOF'
---
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
namespace: flux-system
resources:
  - ../../components/vars
EOF

write kubernetes/components/vars/kustomization.yaml <<'EOF'
---
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - ./cluster-settings.yaml
EOF

write kubernetes/components/vars/cluster-settings.yaml <<'EOF'
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: cluster-settings
data:
  GREETING: hello
EOF

write kubernetes/apps/demo/kustomization.yaml <<'EOF'
---
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
namespace: demo
resources:
  - ./app/ks.yaml
EOF

write kubernetes/apps/demo/app/ks.yaml <<'EOF'
---
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata:
  name: demo
spec:
  interval: 1h
  path: ./kubernetes/apps/demo/app/manifests
  prune: true
  sourceRef:
    kind: GitRepository
    name: flux-system
    namespace: flux-system
  targetNamespace: demo
EOF

write kubernetes/apps/demo/app/manifests/kustomization.yaml <<'EOF'
---
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - ./ocirepository.yaml
  - ./helmrelease.yaml
EOF

write kubernetes/apps/demo/app/manifests/ocirepository.yaml <<'EOF'
---
apiVersion: source.toolkit.fluxcd.io/v1
kind: OCIRepository
metadata:
  name: app-template
spec:
  interval: 1h
  layerSelector:
    mediaType: application/vnd.cncf.helm.chart.content.v1.tar+gzip
    operation: copy
  ref:
    tag: 4.4.0
  url: oci://ghcr.io/bjw-s-labs/helm/app-template
EOF

write kubernetes/apps/demo/app/manifests/helmrelease.yaml <<'EOF'
---
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: demo
spec:
  interval: 1h
  chartRef:
    kind: OCIRepository
    name: app-template
EOF

git add -A
git -c user.name=repro -c user.email=repro@example.invalid commit -qm init

# A comment-only edit inside the HelmRelease's Kustomization path.
echo "# comment-only change" >> kubernetes/apps/demo/app/manifests/kustomization.yaml

echo "full render (expected: passes):"
timeout 30 "$FLATE" test --path kubernetes/flux/cluster --strict-substitutions --no-progress || echo "exit=$?"

echo "changed-only render (v0.8.0: never returns, timeout exit 124):"
timeout 30 "$FLATE" test --path kubernetes/flux/cluster --base HEAD --strict-substitutions --no-progress || echo "exit=$?"
```

## Relations

- relates_to [[flux-gitops]]
- relates_to [[flate-ci-adoption]]
