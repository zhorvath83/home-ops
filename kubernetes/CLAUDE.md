# Kubernetes Agent Guide

This guide applies to everything under `kubernetes/`. It captures durable guardrails for the GitOps cluster state; for current-state detail per area read the matching Basic Memory area-reference via the `basic-memory` MCP.

## What Lives Here

`kubernetes/` contains the declarative cluster state reconciled by Flux:

- `apps/` — application and platform workloads grouped by namespace or domain
- `bootstrap/` — Talos + Kubernetes platform bootstrap chain (helmfile + `resources.yaml.j2`), wrapped by `just cluster-bootstrap cluster`
- `components/` — reusable Kustomize components (notably `components/volsync/`)
- `flux/cluster/` — the single root `cluster-apps` Kustomization that FluxInstance reconciles
- `talos/` — Talos `machineconfig` template, schematic, and node values consumed by `just talos *` recipes
- `volsync/` — operational helpers (`mod.just` recipes) for the VolSync + Kopia backup plane

## Subtree Guides

- selfhosted applications: [apps/selfhosted/CLAUDE.md](apps/selfhosted/CLAUDE.md) (BM: `docs/areas/k8s-workloads`)
- media applications: [apps/media/CLAUDE.md](apps/media/CLAUDE.md) (symlink to the selfhosted apps guide; BM: `docs/areas/k8s-workloads`)
- downloads applications: [apps/downloads/CLAUDE.md](apps/downloads/CLAUDE.md) (symlink to the selfhosted apps guide; BM: `docs/areas/k8s-workloads`)
- networking platform: [apps/networking/CLAUDE.md](apps/networking/CLAUDE.md) (BM: `docs/areas/networking`)
- external secrets platform: [apps/external-secrets/CLAUDE.md](apps/external-secrets/CLAUDE.md) (BM: `docs/areas/external-secrets`)
- VolSync platform: [apps/volsync-system/CLAUDE.md](apps/volsync-system/CLAUDE.md) (BM: `docs/areas/volsync-backup`)
- IAM platform (Pocket ID + gateway-oidc): [apps/security/CLAUDE.md](apps/security/CLAUDE.md) (BM: `docs/areas/iam`)
- system upgrades (tuppr Talos/K8s): [apps/system-upgrade/CLAUDE.md](apps/system-upgrade/CLAUDE.md) (BM: `docs/decisions/AD-019-tuppr-system-upgrade`)
- cert-manager (TLS issuance): [apps/cert-manager/CLAUDE.md](apps/cert-manager/CLAUDE.md) (BM: `docs/areas/cloudflare`, `docs/areas/networking`)

Additional BM area-references with no subtree CLAUDE.md (read via `basic-memory` MCP):

- `docs/areas/flux-gitops` — Flux Operator + FluxInstance, cluster-apps root Kustomization, shared HelmRelease defaults, Pushover alerting
- `docs/areas/talos-cluster` — single control-plane Talos node, machine config templating, op-inject flow, `just talos` recipes
- `docs/areas/resticprofile-backup` — file-level NAS `/backups` plane + Backrest browse UI
- `docs/areas/observability` — kube-prometheus-stack + grafana + speedtest-exporter + victoria-logs (logs plane)

## GitOps Apply Boundary

Treat everything under `kubernetes/` as desired state for Flux, not as an imperative apply tree.

- Local edits in this repository do not change the cluster by themselves.
- `flux reconcile` only refreshes committed state that Flux can fetch.
- If changes are uncommitted or not pushed to the watched Git source, a reconcile will not deploy them.
- Be explicit whether you are describing local-only, committed, or live state.
- Use `just k8s flux-reconcile` or `flux reconcile ...` only for committed GitOps state, not as a substitute for commit or push.
- If verifying or applying uncommitted changes against the cluster, call out that this is intentionally outside the normal GitOps flow.

## Cross-Cutting Platform Facts

- Gateway API with Envoy Gateway is the active ingress model, split between `envoy-external` (public, behind the towonel TLS-passthrough agent) and `envoy-internal` (LAN VIP). `k8s-gateway` provides LAN split DNS for the public domain.
- External Secrets with the `onepassword-connect` ClusterSecretStore is the only standard for app-managed secrets.
- App PVC backups use the shared `components/volsync/` component (VolSync + Kopia + OVH Object Storage).
- File-level backups for shared user data, documents, and media use the `resticprofile` workload (OVH Object Storage); Backrest is the browsing surface.
- Critical apps may intentionally use both backup layers — PVC snapshots for the live volume AND a curated export into `/backups/...` for the file-level plane. Paperless is the canonical example.
- The shared auth platform is Pocket ID (OIDC IdP) under `apps/security/`, with the `components/gateway-oidc` Envoy-native OIDC gate for consuming apps. Its clients and groups are Terraform-managed in `provision/pocket-id/`.
- Container timezone is owned cluster-wide by the k8tz mutating webhook (`apps/kube-system/k8tz`, Europe/Budapest, kube-system excluded); do not set `TZ` env in manifests — k8tz injects it at admission. App-level display settings that are not the container clock (e.g. Paperless `PAPERLESS_TIME_ZONE`, crowdsec web-ui `CONFIG_UI_TIME_ZONE`) stay explicit.

## Default Patterns

- Optimize for low resource usage on a single-node cluster, hardened execution, GitOps-safe declarations, and reuse of existing repo patterns.
- Flux `Kustomization` objects in `ks.yaml` are the entry points for deployable app units.
- App manifests usually live under an `app/` directory referenced by `ks.yaml`.
- Shared reusable logic belongs in `components/` only when it is already proven across multiple apps.
- Dependencies between apps must be declared in `spec.dependsOn`; do not rely on creation order.
- Prefer official Helm charts first, then bjw-s `app-template`, then custom manifests only when needed.
- **HelmRelease minimal-spec policy**: an app `helmrelease.yaml` `spec` block should contain only `chartRef`, `interval`, `values` (and, very rarely, `postRenderers` when an upstream chart leaves no other way to patch a manifest field — `nextcloud`-style). The cluster-root `Kustomization` (`kubernetes/flux/cluster/ks.yaml`) injects `install.crds`, `install.strategy.name`, `rollback.cleanupOnFail`, `timeout`, `upgrade.cleanupOnFail`, `upgrade.crds`, `upgrade.strategy.name`, `upgrade.remediation.remediateLastFailure`, `upgrade.remediation.retries` into every HelmRelease through a kustomize patch — never repeat or override those fields per-app. The exact injected field/value set is verified in BM `docs/areas/flux-gitops`; treat that note as the single source for the values, and keep this list to field names only so the two do not drift. Per-HR `install.createNamespace`, `install.remediation.retries: -1`, `upgrade.remediation.strategy: rollback`, `upgrade.remediation.retries: <N>`, `uninstall.keepHistory` were historical K3s-era noise and have been dropped. If a future app genuinely needs a different remediation profile, change the root patch or accept the default rather than re-introducing per-HR drift.
- **`app.kubernetes.io/name` on every pod**: every workload pod template carries `app.kubernetes.io/name` with the app's name (for a multi-component app, the component's, e.g. `crowdsec-lapi`).
  - Why: it is the pod identity Cilium policies select on. An AD-029 `to-<app>` service-label CCNP is named after it, and netpol-guard S5 rejects any other name. Grep, Hubble and Grafana use the same label.
  - When the chart does not set it, add it through the chart's pod-labels value, or through a HelmRelease `postRenderers` patch when the chart has none (`silence-operator`). Never override a value the chart already sets (the workload selector is immutable); for a chart-internal name such as `victoria-logs-single`, S5 also accepts `app.kubernetes.io/instance`.
- **Resource policy baseline**:
  - user-facing workloads should declare explicit `resources.requests.cpu`, `resources.requests.memory`, and `resources.limits.memory`
  - CPU limits are optional and should be added only when there is a clear workload-specific reason
  - observability and platform components may use different resource profiles than user-facing apps, but should still set explicit requests and memory limits where the chart allows it

## Editing And Validation

- Optimize for hardened, rootless, low-overhead workloads unless a live sibling pattern or upstream requirement justifies an exception.
- Start Kubernetes YAML files with `---`, use 2-space indentation, and keep formatting close to neighboring manifests.
- Conventional top-level field order is `apiVersion → kind → metadata → spec`; within `metadata`, the order is `name → annotations → labels`. App-level manifests under `kubernetes/apps/*/app/` **do not carry `metadata.namespace`** — the Flux Kustomization `spec.targetNamespace` in the owning `ks.yaml` is the single source of namespace placement. The same applies to `app/kustomization.yaml`: no top-level `namespace:` field.
- Include `yaml-language-server` schema comments when the live sibling files already do so or when a stable schema URL is known.
- **YAML anchor policy**:
  - *Allowed*: anchors for **scalar values** reused several times in the same manifest — typical examples are port numbers (`&port 8080`, `&httpPort 3000`), hostnames (`&host dash.horvathzoltan.me`), env-derived paths (`&exportDir "/data/nas/export"`), shared resource blocks (`&resources`, `&probes`, `&image`). Naming follows **lowerCamelCase**.
  - *Forbidden*: anchors for **scalar app names** (`name: &app paperless`) or for `controllers`, `persistence`, `serviceAccount`, `bindings` map **keys** (`*app :`). These collapse to literals that future readers (and grep) can follow without indirection.
  - Rule of thumb: an anchor must save at least 2 reuses **and** name a value the chart values themselves understand. Anchors that exist only to deduplicate the app name are removed.
- Keep YAML formatting close to neighboring files rather than reformatting entire manifests.
- Preserve existing inline `# renovate:` annotations when touching versioned manifests.
- **Inline comment policy**: comments in manifests are terse and explain WHY, never WHAT. One short line is the default; two or three lines only when a non-obvious constraint, upstream bug reference, or trust-boundary rationale genuinely needs spelling out. Header-comment blocks that summarize obvious behavior, header-by-header policy walk-throughs, or comments that restate the field name in prose are removed. The `yaml-language-server` schema line at the top of a document and `# renovate:` annotations on versioned values are not subject to this — they are machine-readable directives, not prose.
- Use repo-local skills for detailed procedures:
  - app workloads: `.claude/skills/k8s-workloads/`
  - shared Flux wiring: `.claude/skills/flux-gitops/`
  - networking platform: `.claude/skills/networking-platform/`
  - shared secret delivery: `.claude/skills/external-secrets/`
  - backup policy and restore flow: `.claude/skills/volsync/`
- After edits, read the touched `ks.yaml`, `kustomization.yaml`, and primary manifests together, check dependency and naming consistency against sibling trees, and run the smallest relevant validation the environment allows.

## PrometheusRule Unit Tests

- Each PrometheusRule `<basename>.yaml` is unit-tested by a sibling `<basename>_test.yaml` in the same directory (e.g. `app/prometheusrule_test.yaml` beside `app/prometheusrule.yaml`); rules under `prometheusrules/` follow the same pairing (e.g. `dns-exfil_test.yaml` beside `dns-exfil.yaml`).
- Run the whole suite with `just k8s test-prom-rules`; pass rule or `_test.yaml` paths to run only their paired tests (the pre-commit hook does this with the staged files). The recipe copies each test and an extracted `.extracted_prometheus_rules.yaml` into a `mktemp -d` scratch dir and runs `promtool` there — it writes nothing under `kubernetes/`, so nothing pollutes the working tree even on failure.
- Bar for every alert: a positive case (fires) + a negative case (does not fire) + asserted `exp_annotations` (a broken `{{ $labels.* }}` or `$value` template must fail the suite). Threshold alerts (`> N`, `< N`, `== N`) add a boundary pair matching the operator's strictness. `keep_firing_for: Xh` alerts add a past-latch case (condition false for >X past the fire, alert still firing).
- A `_test.yaml` is a test fixture, never a manifest: it MUST NOT appear in any `kustomization.yaml` resources list (Flux would try to apply it).
- The reasoned record behind this bar (the evidence that produced it, GUARD A/B, the EnvoyProxyDown worked example) is BM ADR `docs/decisions/promtool-unit-test-bar`; read it before relaxing any of the above.
