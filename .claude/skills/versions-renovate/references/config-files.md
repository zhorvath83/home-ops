# Config Files

Use this reference when changing Renovate policy.

## Entry Point

`.renovaterc.json5` at the repo root is the main config. It extends the imported fragments under `.renovate/`.

## Imported Fragments

- `.renovate/autoMerge.json5`
- `.renovate/customManagers.json5`
- `.renovate/disabledDatasources.json5`
- `.renovate/groups.json5`
- `.renovate/overrides.json5`
- `.renovate/prBodyNotes.json5`
- `.renovate/semanticCommits.json5`
- `.renovate/talosFactory.json5`

## Current Live Behavior To Preserve Unless Intentional

- dependency dashboard enabled
- semantic commits enabled, refined per update type and per datasource in `semanticCommits.json5` (`feat`/`fix`/`chore` × `container`/`helm`/`github-action`/`github-release`/`talos` scopes)
- `:automergePr` preset at the root — every update opens a PR; `platformAutomerge: false` makes Renovate merge it itself after all checks (including path-filtered Flate / Route Auth Guard) are green; `main` has no required status checks
- patch and digest updates auto-merge for every package, platform included
- minor updates auto-merge except the platform list in `autoMerge.json5` (Talos, Kubernetes, Cilium, Flux, cert-manager, ESO, 1Password, Envoy Gateway, democratic-csi, VolSync, pocket-id, cloudflared, tuppr, Prometheus stack); the platform list also sets `separateMinorPatch` so its patches arrive as separate, auto-mergeable PRs; majors never auto-merge
- `automergeSchedule` 23:00–07:00 Europe/Budapest daily; Renovate merges at most one or two PRs per run
- global `minimumReleaseAge: 3 days` in the root config; it only works where the datasource returns a release timestamp (Docker Hub, GitHub, Helm repos, pre-commit, Actions, mise tools)
- ghcr.io, quay.io, registry.k8s.io, public.ecr.aws, `*.azurecr.io` images and the Talos factory have no timestamp: they use `minimumReleaseAgeBehaviour: timestamp-optional` (the Renovate 42+ default would hold them forever) and get the `renovate/release-age-gate` label, and `.github/workflows/release-age-gate.yaml` keeps a pending `release-age-gate` status until the PR is 72h old. Removing the label lifts the gate. A new registry without timestamps must be added to that list, otherwise its updates sit in the dashboard's Pending Status Checks
- `rebaseWhen: "auto"` — Renovate rebases when the base branch updates
- `commitBodyTable: true` — dependency comparison table in commit body
- `registryAliases` maps `mirror.gcr.io` → `docker.io` so version lookups hit the source of truth
- labels follow a composable pattern: `type/*` labels (major/minor/patch/digest)
  via `labels:`, datasource/manager labels (`renovate/container`, `renovate/helm`,
  `renovate/github-action`, `renovate/github-release`) via `addLabels:`;
  Talos gets `renovate/talos` from talosFactory.json5
- Kubernetes YAML and Talos Jinja templates under `kubernetes/` are scanned by the Flux, Helm values, Kubernetes, and custom managers (`.yaml` and `.yaml.j2`)
- `kubernetes/bootstrap/helmfile.d/*.yaml` is scanned by the helmfile manager
- Flux controller images are explicitly disabled in `disabledDatasources.json5` (managed by FluxInstance)
- OCI URIs (`oci://...:VERSION`) are tracked by a custom regex manager
- inline `# renovate: datasource=X depName=Y` annotations are tracked in `kubernetes/**/*.yaml(.j2)` and `mise.toml`
- Talos installer images referenced by literal `factory.talos.dev/...:vX.Y.Z` URLs are tracked against the `custom.talos-factory` datasource (`https://factory.talos.dev/versions` — factory-buildable versions only, narrower than github-releases)
- `registry.k8s.io/<image>:vX.Y.Z` tags are tracked against the docker datasource
- Helm chart minor and patch updates produce separate PRs (`separateMinorPatch: true` in overrides.json5); Docker and other datasources do not

If update behavior changes, inspect both the root config and the impacted fragment together before editing.
