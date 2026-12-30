# Config Files

Use this reference when changing Renovate policy.

## Entry Point

`.renovaterc.json5` at the repo root is the main config. It extends the imported fragments under `.renovate/`.

## Imported Fragments

- `.renovate/autoMerge.json5`
- `.renovate/changeLogs.json5`
- `.renovate/customManagers.json5`
- `.renovate/disabledDatasources.json5`
- `.renovate/groups.json5`
- `.renovate/overrides.json5`
- `.renovate/prBodyNotes.json5`
- `.renovate/semanticCommits.json5`
- `.renovate/talosFactory.json5`

One external preset is also extended: `github>home-operations/renovate-presets//apps/grafanaDashboards.json5` (Grafana dashboard revision tracking).

The decision record behind the automerge and release-age policy is BM `docs/decisions/AD-026-renovate-automerge-policy`.

## Current Live Behavior To Preserve Unless Intentional

- dependency dashboard enabled (via `config:recommended`)
- semantic commits enabled, refined per update type and per datasource in `semanticCommits.json5` (`feat`/`fix`/`chore` × `container`/`helm`/`github-action`/`github-release`/`talos` scopes)
- `:automergePr` preset at the root — every update opens a PR; `platformAutomerge: false` makes Renovate merge it itself after all checks (including path-filtered Flate / Route Auth Guard) are green; `main` has no required status checks
- patch and digest updates auto-merge for every package, platform included
- minor updates auto-merge except the platform list in `autoMerge.json5` (Talos, Kubernetes, Cilium, Flux, cert-manager, ESO, 1Password, Envoy Gateway, democratic-csi, VolSync, pocket-id, tuppr, Prometheus stack, bjw-s app-template — it renders the per-app CNPs, AD-025); the platform list also sets `separateMinorPatch` so its patches arrive as separate, auto-mergeable PRs; majors never auto-merge
- no `automergeSchedule`: Renovate merges at any time, Talos/Kubernetes patch reboots included; it merges at most one PR per run
- global `minimumReleaseAge: 3 days` in the root config; it only works where the datasource returns a release timestamp (Docker Hub, GitHub, Helm repos, pre-commit, Actions, mise tools)
- ghcr.io, quay.io, registry.k8s.io, public.ecr.aws, `*.azurecr.io` images and the Talos factory have no timestamp: they use `minimumReleaseAgeBehaviour: timestamp-optional` (the Renovate 42+ default would hold them forever) and get the `renovate/release-age-gate` label, and `.github/workflows/release-age-gate.yaml` keeps a pending `release-age-gate` status until the versions in the PR are 72h old, measured from PR creation or the last force-push that changed the commit message (a version bump; rebases keep the message). A package that releases more often than every 72h therefore never passes on its own. Removing the label lifts the gate. A new registry without timestamps must be added to that list, otherwise its updates sit in the dashboard's Pending Status Checks
- `rebaseWhen: "conflicted"` — Renovate rebases only a conflicted branch and automerges a green PR even when it is behind `main` (AD-026). `auto` would act as `behind-base-branch` under automerge: every merge rebased every open PR and re-ran its CI, and since Renovate merges one PR per run, sorted pin → digest → patch → minor, the minor PRs never got their turn
- the Talos group holds only the `custom.talos-factory` versions; the `aqua:siderolabs/talos` (talosctl) mise tool gets its own PR, because Renovate passes every updated `.mise.toml` dep of a branch to `mise lock`, and `mise lock` rejects the `siderolabs/talos` depName of the `TALOS_VERSION` annotation (`renovate/artifacts` failure)
- `commitBodyTable: true` — dependency comparison table in commit body
- `registryAliases` maps `mirror.gcr.io` → `docker.io` so version lookups hit the source of truth
- labels follow a composable pattern: `type/*` labels (major/minor/patch/digest)
  via `labels:`, datasource/manager labels (`renovate/container`, `renovate/helm`,
  `renovate/github-action`, `renovate/github-release`) via `addLabels:`;
  Talos gets `renovate/talos` from talosFactory.json5; undated-registry updates get
  `renovate/release-age-gate` from autoMerge.json5. Every label must also exist in
  `.github/labels.yaml`, because Label Sync runs with `delete-other-labels: true`
- `renovate/manual-merge` marks every update Renovate will not merge itself (majors, platform
  minors, towonel, pins), whatever its registry. The last rule of autoMerge.json5 sets it with
  `matchJsonata` on the `automerge` value the earlier rules settled on, so it must stay after
  every automerge rule; its `$exists(updateType)` guard keeps the pre-lookup pass, where
  `automerge` is still the default false, from labelling every update
- Renovate stops updating a PR's labels once the Labeler workflow has added an `area/*` label
  (it treats that as a user edit), so a label rule change reaches only new PRs; the same is why
  a PR rewritten from patch to minor can keep `type/patch`
- Kubernetes YAML and Talos Jinja templates under `kubernetes/` are scanned by the Flux, Helm values, Kubernetes, and custom managers (`.yaml` and `.yaml.j2`)
- `kubernetes/bootstrap/helmfile.d/*.yaml` is scanned by the helmfile manager
- Flux controller images are explicitly disabled in `disabledDatasources.json5` (managed by FluxInstance)
- OCI URIs (`oci://...:VERSION`) are tracked by a custom regex manager
- inline `# renovate: datasource=X depName=Y` annotations are tracked in `kubernetes/**/*.yaml(.j2)` and `mise.toml`
- Talos installer images referenced by literal `factory.talos.dev/...:vX.Y.Z` URLs are tracked against the `custom.talos-factory` datasource (`https://factory.talos.dev/versions` — factory-buildable versions only, narrower than github-releases)
- `registry.k8s.io/<image>:vX.Y.Z` tags are tracked against the docker datasource
- minor and patch updates produce separate PRs for every Helm chart (`separateMinorPatch: true` in overrides.json5) and for every package on the platform list (autoMerge.json5); other packages get a single PR for the highest non-major version

If update behavior changes, inspect both the root config and the impacted fragment together before editing.
