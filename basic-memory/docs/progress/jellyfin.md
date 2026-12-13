---
title: jellyfin
type: note
permalink: home-ops/docs/progress/jellyfin
---

# jellyfin — execution progress

## Metadata (observation-form)

- [type] progress-note
- [topic] Jellyfin 10.11.11 media server alongside plex in the media namespace, with Introskipper support
- [status] DEPLOYED - metadata PVC now mounts at the app-default /config/metadata (commit 49c412119); pod 1/1 Running 0 restart, HR Ready=True. Earlier CrashLoopBackOff fixed via fsGroupChangePolicy=Always (commit 88cfbb544). One metadata refresh still owed - see Session 2026-08-21 (2). (2026-08-21)
- [branch] feat/jellyfin
- [area] k8s-workloads, networking, volsync-backup
- [created] 2026-08-20
- [reference] bjw-s-labs/home-ops kubernetes/apps/media/jellyfin (helmrelease.yaml + ks.yaml)
- [relates_to] [[k8s-workloads]]
- [relates_to] [[networking]]

## Decisions (with the human, 2026-08-20)

- [decision] **Image**: `ghcr.io/jellyfin/jellyfin:10.11.11@sha256:45f648c382a0c8b552582fcea40e95cb17c5d475473a891cba0eb7523fb92112` — **REVISED 2026-08-21.** The first round pinned the explicitly requested pre-release `12.0-rc5@sha256:669d234c…`; the human then switched to the stable 10.11.11, which is byte-identical to the tag+digest the bjw-s reference pins. Note `v10.11.11` does NOT exist in the registry — the tag carries no `v` prefix. Side effects of the switch: Introskipper now runs on its **stable 10.11 track** (`10.11/v1.10.11.22`) instead of the `12.0` pre-release track, and its documented system requirement is literally "Jellyfin 10.11.11 (or newer)" — an exact match. Renovate needs no extra config: every `automerge` rule in `.renovate/autoMerge.json5` is `false`, so both 10.11.x patches and a future 12.x major arrive as reviewable PRs.
- [decision] **Exposure**: `envoy-internal` HTTPRoute ONLY (`jellyfin.${PUBLIC_DOMAIN}`), **no LoadBalancer service**. Deliberately different from both the reference (which adds an LB IP) and plex (LB-only, no route). No `JELLYFIN_IP` cluster-setting was added.
- [decision] **No OIDC gate**: `components/gateway-oidc` deliberately NOT attached — the Envoy OIDC redirect breaks native Jellyfin clients (Android TV, iOS). Jellyfin's own auth is the boundary; acceptable because the route is internal-only.
- [decision] **GPU**: the node advertises exactly ONE `gpu.intel.com` device (`0000-00-02-0-0x9bc5`, `allowMultipleAllocations: None`), and plex's DRA claim held it. Human chose to **hand the iGPU to jellyfin**; plex loses hardware transcode. The alternative (one shared `ResourceClaim` in the `media` namespace referenced by both pods via `resourceClaimName`, which DRA's `reservedFor` permits) was surfaced and not taken.
- [decision] **Egress deviation from the discussed FQDN allowlist**: implemented as `egress.home.arpa/allow-world: "true"` (the `allow-world-egress` CCNP), NOT a per-app `toFQDNs` CNP. Rationale: a media server needs metadata providers (TMDB/TVDB image CDNs) on top of the plugin catalog, and every close sibling in the same class (plex, sonarr, radarr) uses `allow-world`. An FQDN allowlist would be a fragile, high-maintenance list. Consequence: no per-app `ciliumnetworkpolicy.yaml` exists for jellyfin at all — ingress is the `ingress-from-gateway-internal` CCNP, egress the `allow-world-egress` CCNP.
- [decision] **Storage split**: config PVC (`jellyfin`, 5Gi, VolSync-backed) + separate `jellyfin-metadata` PVC (10Gi, deliberately NOT backed up) carrying `/metadata` (library artwork) and `/config/data/introskipper` (fingerprint DB). Mirrors the plex `plex` + `plex-rebuildable` split and the reference's metadata PVC.
- [decision] **Introskipper**: plugin installation is unavoidably a manual UI step (there is no GitOps plugin installer). GitOps prepares the mount + the internet egress; the human installs from the plugin catalog. Human also chose to include the **File Transformation** plugin (optional web-UI enhancements).

## What was implemented

New app `kubernetes/apps/media/jellyfin/`:

- `ks.yaml` — components `gpu` + `volsync` + `zeroscaler`; dependsOn `onepassword-connect`, `democratic-csi`, `intel-gpu-resource-driver`; `postBuild.substitute`: `APP: jellyfin`, `VOLSYNC_CAPACITY: "5Gi"`; `targetNamespace: media`
- `app/helmrelease.yaml` — app-template 5.1.0 via the shared OCIRepository, `defaultPodOptions` style (the reference pins the SAME chart version 5.1.0 but sets pod options per-controller via `controllers.jellyfin.pod`; this repo's house style is the global `defaultPodOptions`); UID/GID/fsGroup 10001 (repo default, matches the VolSync mover); `readOnlyRootFilesystem: true`, drop ALL caps, seccomp RuntimeDefault; `/health` probes on 8096 with `startup: disabled` (sonarr pattern); `JELLYFIN_PublishedServerUrl` = the internal route URL; resources 25m CPU / 512Mi request, 4Gi memory limit
- `app/pvc-metadata.yaml` — `jellyfin-metadata`, 10Gi, `democratic-csi-local-hostpath`
- `app/kustomization.yaml` — pvc-metadata + helmrelease (no ExternalSecret: jellyfin needs no bootstrap secret; the VolSync ES comes from the component)
- `kubernetes/apps/media/kustomization.yaml` — jellyfin ks.yaml registered

Plex change (separate commit `8fbb42332`):

- `plex/ks.yaml` — removed `components/gpu` and the `intel-gpu-resource-driver` dependsOn
- `plex/app/helmrelease.yaml` — removed `defaultPodOptions.resourceClaims` and `resources.claims`

Mounts that differ from the reference by intent:

- `/cache` emptyDir instead of a separate `/transcode` volume — `JELLYFIN_CACHE_DIR=/cache` (from the image config) already holds the transcode working directory, so a second volume plus a UI path change would be redundant
- ~~`DOTNET_SYSTEM_IO_DISABLEFILELOCKING` omitted~~ — **CORRECTED 2026-08-21, now set to `"true"`.** The original rationale ("the reference needs it for config on network storage") was wrong: the reference's config PVC uses `storageClassName: ${KOPIUR_STORAGECLASS:=miroir-local}` (components/kopiur/backup/pvc.yaml), a local class just like ours. The flag's real target is the **NFS media mount**, which we have identically: .NET 6+ enforces `FileShare` with `flock()`, which is unreliable over NFS and surfaces as intermittent "file in use" IOExceptions during scan/playback. A `gh api search/code` over the reference repo returns exactly ONE hit for the variable (jellyfin only, not their .NET *arr apps), confirming it is a deliberate jellyfin-specific setting rather than a house-wide default.

## Verification (local, pre-deploy)

- [verified] `yamllint` + `yamlfmt -lint` clean on all new/touched files
- [verified] `pre-commit run --files …` — all applicable hooks Passed (gitleaks, yamlfmt, yamllint, secret check)
- [verified] `flux-local test --all-namespaces --enable-helm --path kubernetes/flux/cluster` → **134 passed** (0 failed). Note: must run with `dangerouslyDisableSandbox` — inside the Bash sandbox every `helm template` OCI pull fails with the known Go TLS error `x509: OSStatus -26276`, which is environmental and unrelated to the change.
- [verified] Rendered Deployment carries `resourceClaims: [{name: gpu, resourceClaimTemplateName: jellyfin-gpu}]`, `resources.claims: [{name: gpu}]`, all six volumeMounts (`/cache`, `/config`, `/metadata`, `/config/data/introskipper`, `/media`, `/tmp`), and the two CCNP labels. The 10.11.11 image config exposes the same `JELLYFIN_DATA_DIR=/config` / `JELLYFIN_CACHE_DIR=/cache` layout as 12.0-rc5, so the mount design is unaffected by the version switch.
- [verified] Rendered `ResourceClaimTemplate jellyfin-gpu` exists; `plex-gpu` is gone from the build output and the plex Deployment has no GPU claim
- [verified] Rendered HTTPRoute: single `envoy-internal/https` parentRef, hostname `jellyfin.horvathzoltan.me`, Homepage annotations (group `Media`, icon `jellyfin.svg`)
- [verified] Introskipper supports our version — the upstream repo ships parallel `10.11` and `12.0` release tracks (`10.11/v1.10.11.22` is current on the stable track we now target, and its stated requirement is Jellyfin 10.11.11+); manifest URL `https://intro-skipper.org/manifest.json` is version-aware and returns the right build per server version, so the URL is the same either way
- [not verified] Nothing is deployed. Live behavior (pod scheduling with the freed GPU, VAAPI/QSV transcode, plugin install, NFS library scan) is post-merge work.

## Post-deploy manual steps (Jellyfin UI, after Flux reconciles)

1. Complete the Jellyfin setup wizard; add libraries from `/media`.
2. Set the metadata path to `/metadata` (Dashboard → Playback/Library settings) so artwork lands on the non-backed-up PVC instead of the config PVC.
3. Enable hardware acceleration → **Intel QuickSync (QSV)** or VAAPI on `/dev/dri/renderD128` (CDI-injected by the Intel DRA driver; same manual toggle plex needed).
4. Add plugin repository `https://intro-skipper.org/manifest.json` → install **Intro Skipper** from the catalog → restart.
5. Optional: add `https://www.iamparadox.dev/jellyfin/plugins/manifest.json` → install **File Transformation** for the web-UI extras.
6. Verify the Introskipper fingerprint DB materializes under `/config/data/introskipper` (i.e. on `jellyfin-metadata`, not the backed-up config PVC).

## Follow-ups

- [task] ~~Plex now transcodes in software. Decide whether plex stays at all~~ — resolved: plex was removed for good (573c7eeb5, 2026-10-13; leftover references dropped 2026-12-10). Jellyfin is the only media server, so the shared-`ResourceClaim` route is moot.
- [task] Any in-cluster consumer of jellyfin needs a per-app CNP admitting it on 8096, because the baseline is ingress default-deny and jellyfin has no CNP today. Two concrete cases: (a) `seerr` if it should drive jellyfin instead of plex; (b) `sonarr`/`radarr`/`bazarr` library-refresh notifications (Connect → Emby/Jellyfin) — the reference's own CNP admits exactly `bazarr`, `sonarr`, `radarr`, `maintainerr` plus two apps we do not run (`mumc`, `jellyplex-watched`).
- [task] Update BM `docs/areas/k8s-workloads` after deployment: media namespace grows to 5 apps, and the "Plex GPU wiring" component claim becomes a jellyfin claim.
- [task] Sizing is estimated from plex, not measured — revisit `requests.memory: 512Mi` / `limits.memory: 4Gi` and the 10Gi metadata PVC once the library is scanned.
- [task] ~~12.0-rc5 pre-release risk~~ — dropped, we ship stable 10.11.11. A future 12.x major bump will need an Introskipper track change (`10.11` → `12.0` plugin build) and a plugin-ABI check; Renovate PRs are review-gated, not auto-merged.

## Reference diff — full field-by-field audit (2026-08-21)

Triggered by the human asking whether any other reference setting we skipped is actually needed.
Reference: `bjw-s-labs/home-ops` @ main, `kubernetes/apps/media/jellyfin/` (helmrelease.yaml, ks.yaml,
ciliumnetworkpolicy.yaml, ocirepository.yaml).

**Adopted after the audit:**

- [decision] `DOTNET_SYSTEM_IO_DISABLEFILELOCKING: "true"` — ADDED. See the corrected rationale above (NFS media mount, not config storage).

**Reviewed and deliberately NOT adopted, with evidence:**

- [decision] `service.app.ports.http.appProtocol: kubernetes.io/ws` — **verified no-op for us.** Envoy Gateway's `kubernetes.io/ws` / `kubernetes.io/wss` handling does NOT enable websocket support (Envoy upgrades websockets on HTTP routes regardless); per the EG v1.8.1 release note it "force[s] HTTP/1.1 upstream connections instead of negotiating HTTP/2, avoiding compatibility issues with WebSocket backends that do not support RFC 8441 extended CONNECT", implemented in `internal/gatewayapi/route.go` (`shouldForceHTTP1Upstream`). Our EG is 1.9.0 and we set no `kubernetes.io/h2c`, BackendTrafficPolicy, or BackendTLSPolicy that would push the upstream to HTTP/2, so the upstream is already HTTP/1.1. Zero `appProtocol` occurrences exist anywhere in this repo. Becomes relevant only if HTTP/2-to-backend is ever enabled.
- [decision] Per-app `ciliumnetworkpolicy.yaml` — not needed for the envoy-internal ingress, which the `ingress-from-gateway-internal` CCNP already grants (the reference has no such CCNP layer, so they must spell the gateway out in the app CNP). Their CNP additionally admits `bazarr`, `sonarr`, `radarr`, `maintainerr`, `mumc`, `jellyplex-watched` — see the consumer follow-up above; none of those integrations are wired here yet.
- [decision] Probes — reference: `initialDelaySeconds: 0`, `periodSeconds: 10`, `timeoutSeconds: 1`, `failureThreshold: 3`. Ours: 30/30/5/5 (sonarr house pattern). Ours is deliberately more forgiving, which matters for a 12.0-rc first boot that may run DB migrations. Kept.
- [decision] Resources — reference: `requests.cpu: 100m`, NO memory request, `limits.memory: 8Gi`. Ours: 25m + 512Mi request, 4Gi limit. A memory request is mandatory per the repo resource baseline; 8Gi is not defensible on a single node that also runs plex. Kept, revisit after measurement.
- [decision] Metadata PVC — reference declares it chart-managed (`persistence.metadata.size/accessMode/storageClass/suffix`). Ours is an explicit `pvc-metadata.yaml` matching `plex-rebuildable`. Same resulting name (`jellyfin-metadata`); ours survives a HelmRelease deletion, which is the safer lifecycle.
- [decision] NFS mount shape — reference mounts a `Library` subPath at `/data/nas-media/Library`. We mount `${NAS_IP}:/media` wholesale at `/media`, matching plex/sonarr/radarr so library paths line up with the *arr import paths. Kept.
- [decision] `tmpfs` single emptyDir with cache/tmp/transcode subPaths — split into `cache` + `tmp` emptyDirs here; the transcode dir lives under `JELLYFIN_CACHE_DIR=/cache` anyway.
- [decision] Per-app `ocirepository.yaml` — the reference pins app-template 5.1.0 per app; this repo consumes the shared `components/common/repos/app-template` OCIRepository at the same 5.1.0. No per-app file needed.
- [decision] Pod `securityContext` — reference runs UID/GID 2000 with no `runAsNonRoot` and no `seccompProfile`. Ours is strictly harder (10001 + `runAsNonRoot: true` + RuntimeDefault + drop ALL + `readOnlyRootFilesystem`). Kept.
- [decision] `service.type: LoadBalancer` + `externalTrafficPolicy: Local` — dropped per the exposure decision (envoy-internal only).

## Session 2026-08-21 - CrashLoopBackOff fix (fsGroupChangePolicy Always)

### Root cause (live-proven)
The introskipper subPath mount at /config/data/introskipper (metadata PVC, nested under
the config PVC's /config/data) makes kubelet create /config/data as root-owned
(uid 0:10001, mode 0755) on the config PVC. fsGroupChangePolicy=OnRootMismatch skips the
recursive chown because the config volume root gid already matches fsGroup (10001), so
Jellyfin (uid 10001) gets only group r-x on /config/data and cannot write its
/config/data/.jellyfin-data sanity marker, raising UnauthorizedAccessException and
CrashLoopBackOff (27 restarts). Evidence: debug pod (uid 10001, no fsGroup) showed
/config/data owner=0:10001 mode=2755, and touch /config/data/.jellyfin-data was denied.

Why plex (same nested-subPath pattern) is unaffected: plex only writes INSIDE its
subPaths (Cache/Metadata/Scanners), never into the root-owned parent; Jellyfin writes the
sanity marker INTO the parent (/config/data) that the nested mount stole.

### Why the cleaner paths do not apply
Intro Skipper hardcodes its storage to {JellyfinDataPath}/introskipper/ (introskipper.db
plus chromaprints/); not configurable. So the nested mount is REQUIRED to keep the
fingerprint DB on the rebuildable jellyfin-metadata PVC. A non-nested /introskipper mount
would be ignored by the plugin (it writes to /config/data/introskipper on the config PVC
instead). JELLYFIN_DATA_DIR alone does not help (the nested mount re-creates the new data
dir as root) unless paired with a dedicated data PVC - a bigger diff than warranted.

### Fix
kubernetes/apps/media/jellyfin/app/helmrelease.yaml: fsGroupChangePolicy OnRootMismatch to
Always (1 file, +5/-1). kubelet now chmods g+rwX over the config volume tree on every
mount, making /config/data group-writable so the sanity marker writes.
debt: recursive chown per restart; move to a dedicated data PVC if startup slows.

### Live verification (post-push, commit 88cfbb544)
- Flux: git source flux-system fetched 88cfbb5444; cluster-apps applied it; HR jellyfin was
  initially Stalled (rollback-remediation "missing target release for rollback" from the
  prior crashloop), cleared via flux reconcile helmrelease jellyfin -n media --force, then
  Ready=True, Released=True, "Helm upgrade succeeded ... jellyfin.v4", history deployed(5.1.0).
- Pod: jellyfin-698d8586-r7g79 1/1 Running, 0 restart, Ready.
- Filesystem (live pod): /config/data now owner=0:10001 mode=2775 (group-writable);
  .jellyfin-data marker plus jellyfin.db (-wal/-shm) created as uid 10001:10001.
- Introskipper: plugin not yet installed; the /config/data/introskipper mount already points
  at the metadata PVC, so installing the plugin writes its hardcoded path to the rebuildable
  PVC automatically - no plugin reconfiguration needed.

### Maestro verification (independent)
Verified from the control lane, not from the worker self-report: pod 1/1 Running 0 restart,
HR Ready=True, diff is 1 file / 5 lines, origin/main = 88cfbb544, unrelated in-progress
working-tree files untouched.

## Session 2026-08-21 (2) — metadata path moved to the app default (commit 49c412119)

### What was wrong
Post-deploy step 2 (`Set the metadata path to /metadata`) was never done, so `system.xml` had an
empty `<MetadataPath />` and Jellyfin used its default `{JELLYFIN_DATA_DIR}/metadata` =
`/config/metadata` — i.e. **62 MB of rebuildable artwork on the 5 Gi VolSync-backed config PVC**,
while the dedicated 10 Gi `jellyfin-metadata` PVC at `/metadata` was empty (0 B). Cache was
correct all along: `/cache` emptyDir, `CachePath=/cache`, transcodes underneath it.

### Key discovery — image paths in jellyfin.db are ABSOLUTE
- [observation] `jellyfin.db` stores image paths as absolute strings (`/config/metadata/library/<hash>/poster.jpg`).
  Changing the metadata path **neither moves files nor rewrites the DB**. Moving the files by hand would
  therefore strand every poster. The operation that rewrites both disk and DB is a library
  **Refresh metadata → Replace all metadata/images**; it also deletes the old files itself
  (`ProviderManager: Deleting previous image …`).
- [observation] Grepping the raw `.db`/`-wal` for path counts is NOT a reliable liveness measure —
  freed SQLite pages still hold strings from earlier eras. Use it to prove a path *exists*, never to
  count live rows.
- [observation] A library-wide `Replace all` refresh moved 24 items but **skipped 5 `.png` posters and
  7 `Studio` logos** (their DB rows kept the pre-change timestamp). Their names are not recoverable from
  the DB blob and `sqlite3` is absent from the image. On the human's explicit instruction the whole old
  `/config/metadata` was deleted, so those **12 images are dangling until the affected items get an
  individual refresh**.

### The design change
`kubernetes/apps/media/jellyfin/app/helmrelease.yaml`: the metadata PVC mount moved
`/metadata` → `/config/metadata` (`subPath: metadata` unchanged; introskipper mount and
securityContext untouched). Jellyfin's metadata path is **not settable via env var**, so mounting the
claim where the empty-default already points is what makes the setting declarative: a fresh or restored
config PVC needs no UI step. **Post-deploy manual step 2 above is now obsolete.**

### HARD ORDERING CONSTRAINT — learned by breaking it
- [observation] `system.xml` `MetadataPath` MUST be cleared **before** the mount moves. With
  `readOnlyRootFilesystem: true`, a stale `MetadataPath=/metadata` makes
  `ServerConfigurationManager.UpdateMetadataPath()` call `Directory.CreateDirectory("/metadata")` on the
  read-only root → `Unhandled exception. System.IO.IOException: Read-only file system : '/metadata'`,
  **exit 139, CrashLoopBackOff before any HTTP listener starts**. This fired live: the manifest was
  pushed before the UI change landed.
- The safe sequence is: clear the path in the UI (leave the field EMPTY = default), do **not** restart,
  then push — the Flux-triggered restart is the first one, and it gets both halves consistently.

### Recovery procedure (works when Jellyfin crashloops and the UI is unreachable)
The config lives on the PVC, so it must be fixed there:
1. Short-lived pod in `media`: the jellyfin image itself (already on the node, no pull), mounting ONLY
   the `jellyfin` config PVC, `nodeName: k8s-cp0`. RWO co-mount on the same node works even while the
   crashlooping pod holds the claim; the `media` namespace has no PSA enforcement label.
2. `sed -i "s|<MetadataPath>/metadata</MetadataPath>|<MetadataPath />|" /config/config/system.xml`
   (the empty-element form is exactly what Jellyfin writes for "default"). The crashing pod dies before
   config write-back, so there is no write conflict.
3. Delete the pod, `kubectl -n media rollout restart deploy/jellyfin` to drop the backoff.

### Live verification (post-recovery)
- Pod `jellyfin-7bd9495b4c-2rbxt` 1/1 Running, **0 restart**, `/health` → `Healthy`;
  HR `Ready=True`, "Helm upgrade succeeded … jellyfin.v5".
- Mounts: `/cache`, `/config`, `/config/metadata`, `/config/data/introskipper` — **no `/metadata`**.
- `/config/metadata` = 60 MB (library 49M, People 12M) on the rebuildable claim.
- Config PVC's own content down from ~71 MB to **5.3 MB** (jellyfin.db 1.3M, log 128K, config 32K,
  plugins 16K, root 8K) — the VolSync/Kopia backup no longer carries rebuildable artwork.

### Still open
- [verified] The `Replace all metadata` refresh ran 2026-08-21 ~12:44 and closed the path migration: **24/24 library items have a poster** (23 poster.jpg + 1 poster.png), plus 21 backdrop.jpg, 17 landscape.jpg, 16 logo.png = 78 library files, and 59 People files — 137 total, all under `/config/metadata` on the rebuildable claim. Jellyfin logged 78 `Image not found at /metadata/...` warnings while re-validating during the refresh and **none since 12:44:25** — that clean-since signal, not a grep over the DB, is the reliable proof the rows were re-pointed. No metadata leaked back onto the config PVC.
- [observation] Residue after the refresh is ONLY the 7 `Studio` landscape logos (`/config/metadata/Studio` absent, 7 DB rows still name them). A full `Replace all metadata` refresh ALREADY ran without restoring them, so they do NOT self-heal — Jellyfin does not re-fetch studio images during a library refresh. Cosmetic (studio logos missing on item detail pages). Counter-note: the `backdrop1.jpg`/`backdrop2.jpg` strings in the DB are freed-page remnants of earlier refresh generations — the live files are 21 `backdrop.jpg` and nothing references a missing backdrop.
- [observation] `SaveSubtitlesWithMedia: true` on the "Docu films" library writes downloaded subtitles
  onto the NFS media share (`/media` is mounted read-write). Deliberate, but worth knowing.

## GPU / hardware transcode — measured capability matrix (2026-08-21)

Probed live inside the running pod (`vainfo` + real `ffmpeg` encode tests), so a future session does
not have to re-derive any of this. Post-deploy step 3 is still OPEN at the time of writing:
`<HardwareAccelerationType>none</HardwareAccelerationType>` in `/config/config/encoding.xml` — the iGPU
was taken from plex and given to jellyfin, `/dev/dri/renderD128` is CDI-injected (`crw-rw-rw-`), but
Jellyfin is not using it. **Right now neither media server has hardware transcode.**

### The hardware
- [verified] `/sys/class/drm/renderD128/device/device` = `0x9bc5`, vendor `0x8086`, driver `i915` →
  Intel **UHD Graphics 630 (Comet Lake-S GT2), Gen9.5**. iHD driver 25.4.6, VA-API 1.23 (libva 2.23.0).

### Decision: QSV, not VAAPI
- [decision] Use **Intel QuickSync (QSV)**. Both paths were live-tested and BOTH work
  (`h264_qsv` and `h264_vaapi`, 50 frames each, exit 0) — so this is not a functionality gate, it is
  which path Jellyfin drives better on Intel. QSV is Jellyfin's recommended Intel path.
- [verified] **The Gen12-only oneVPL concern does not bite.** `libmfx-gen` (the VPL GPU runtime) is
  Gen12+, but the ffmpeg debug log shows the dispatcher falling back to the bundled legacy Media SDK:
  `Use Intel(R) oneVPL to create MFX session, API version is 2.16` →
  `Initialize MFX session: implementation version is 1.35` (`libmfxhw64.so.1.35`), which is the
  Gen8–Gen11 path. QSV therefore initialises correctly on Gen9.5.

### What the GPU actually exposes (vainfo)
| Codec | Decode | Encode |
|---|---|---|
| H.264 (Baseline/Main/High) | yes | yes (+ `EncSliceLP` low-power) |
| HEVC Main | yes | yes |
| HEVC Main10 (10-bit) | yes | yes |
| VP9 Profile0 / Profile2 (8/10-bit) | yes | no |
| VP8 | yes | yes |
| MPEG-2, VC-1, JPEG | yes | MPEG-2 + JPEG only |
| **AV1** | **NONE** | **NONE** |

### Settings that follow from the matrix
- [decision] Enable decode for H.264, HEVC, HEVC 10-bit, VP9 (both profiles), VP8, MPEG-2, VC-1.
- [decision] **Do NOT enable AV1 decode.** Gen9.5 has zero AV1 profiles; ticking it makes Jellyfin
  believe the path is hardware and silently fall back to CPU. Material for this library — AV1 content
  will always transcode in software.
- [decision] **Leave the low-power (LP) encoder OFF.** `VAEntrypointEncSliceLP` exists for H.264, but on
  Gen9.5 the LP path costs noticeable quality; LP is worth enabling from Gen11+.
- [decision] Keep the default **H.264 encode** (HEVC Main/Main10 encode is available if ever needed).
- [verified] **OpenCL tone mapping is usable**: `/etc/OpenCL/vendors/` has `intel.icd` +
  `intel_legacy1.icd`, `ffmpeg -init_hw_device opencl` exits 0, and the `tonemap_opencl` filter is
  present. Use the OpenCL "Enable tone mapping" toggle — **not** the VPP variant, which is Intel's
  Gen12+ route.
- [observation] Only the render node is needed. Both encode tests passed using `/dev/dri/renderD128`
  alone, so `card0` being mode `crw-------` (0600) is not a problem.

### Reproducing the probe
```sh
P=$(kubectl -n media get pods -l app.kubernetes.io/name=jellyfin -o jsonpath='{.items[0].metadata.name}')
kubectl -n media exec $P -c app -- sh -c 'export LIBVA_DRIVERS_PATH=/usr/lib/jellyfin-ffmpeg/lib/dri LIBVA_DRIVER_NAME=iHD
/usr/lib/jellyfin-ffmpeg/vainfo --display drm --device /dev/dri/renderD128
/usr/lib/jellyfin-ffmpeg/ffmpeg -init_hw_device qsv=hw -f lavfi -i testsrc=size=640x480:rate=25 \
  -frames:v 50 -c:v h264_qsv -f null -'
```
Needs `dangerouslyDisableSandbox: true` like every other cluster command here.

## Session 2026-09-19 — 12.1 major migration (roadmap jellyfin-12-migration executed)

- [decision] Image bumped 10.11.11 -> 12.1@sha256:c0166b09f7068e7738d006d86a71ad58b981e4ecf1bf0a24fbba2498ecfe8715
  (amd64 manifest digest), commit be3c07022 direct on main. Startup probe landed first via PR #4390
  (httpGet /health:8096, period 30s, failureThreshold 60 = ~30 min slow-start budget); the actual
  migration finished in ~19s ("Startup complete 0:00:18.8"), pod 1/1, 0 restarts, /health 200.
  Full record: [[jellyfin-12-migration]].
- [observation] The 10.11 encoding.xml was rejected by 12.1 (empty EncoderPreset value) and hw accel
  fell back to 'none'; config rebuilt by the human in the UI instead of recovering the old one:
  QSV, /dev/dri/renderD128, hw encoding on. The 2026-08-21 capability matrix still applies (AV1 decode
  stays off, LP encoder off, VPP tone mapping not for Gen9.5).
- [decision] HEVC hardware encoding ALLOWED (2026-09-19) — a deliberate change from the 2026-08-21
  "keep H.264" decision; hevc_qsv encode verified live (h264_qsv decode -> vpp_qsv scale -> hevc_qsv
  encode, ffmpeg exit 0) on a forced 2 Mbps transcode.
- [observation] Plugins: Introskipper 1.10.11.24 failed ABI load (auto-disabled); server auto-installed
  12.0-track 12.0.4.0 which also stays dark on 12.1 (targetAbi 12.0.0.0). Fingerprint DB intact on the
  jellyfin-metadata PVC. File Transformation vanished from /config/plugins during migration -> dropped.
- [observation] Full library scan (required post-12) ran from the UI, completed in 28s; web UI +
  multi-version movie + series spot-checks OK after hard-refresh.

## Session 2026-10-11 — SkipMe.db plugin installed (roadmap jellyfin-skipme-db-plugin executed)

- [decision] SkipMe.db **0.2.5.0** installed 2026-10-11 via manual DLL copy into
  `/config/plugins/SkipMe.db/` (kubectl cp into the running pod, uid 10001) — the only documented
  path: the plugin publishes no catalog manifest, so the Jellyfin UI cannot install or update it.
  sha256 of the DLL: d988b90f1900eb263fc4de06981b44536079cad122157104df533ee9b2eba72e.
  Leftover `Intro Skipper_12.0.4.0` directory removed in the same step.
- [verified] Load on 12.2 clean: startup log "Loaded plugin: SkipMe.db 0.2.5.0" from
  /config/plugins/SkipMe.db/SkipMe.Db.Plugin.dll; scheduled task registered ("Daily trigger for
  Sync SkipMe.db Segment Database ... 01:00:00"). No plugin errors in the log (the
  DropDisabledItemSeasonId migration warning is 12.2 server behavior, unrelated).
- [verified] First manual sync (run from UI by the human): "Starting SkipMe.db sync for 217
  movie(s) and 2621 episode(s)" -> "SkipMe.db sync complete. Stored segments for 1008 of 2838
  item(s)" in 6s. SQLite cache at /config/data/introskipper/skipme-segments.db (+wal/shm).
- [decision] **D3 provider order — flipped same day to SkipMe.db FIRST (human, 2026-10-11)**.
  Initially set local-first on the frame-exactness argument (local fingerprint analysis exact
  for our cuts, crowd timestamps version-approximate, priority only deciding overlap); the
  human's measured experience is missing segments on locally analyzed content, so crowd
  timestamps now win on overlap (917 covered episodes). Intro Skipper stays second and is the
  sole provider on the ~64% crowd-uncovered items; its tuning (Regenerate All + re-analysis)
  is a follow-up.
- [decision] **D2 sharing OFF** (human, 2026-10-11) — local Intro Skipper timestamps are not
  uploaded; the Share tab is left untouched.
- [observation] Gap coverage proven immediately: the Media Segment Scan attached SkipMe.db
  segments to shows/docuseries episodes (The Wire, Dark Matter 2024, Tell Me Lies...) that the
  local analysis had not covered — the known Intro Skipper re-enqueue churn area.
- [verified] Coexistence server-side: Intro Skipper 12.0.5.0 loads, introskipper-v2.db actively
  written post-restart; both plugins registered as Media segment providers.
- [pending-human] Playback-level spot-check: skip button on an Intro-Skipper-analyzed episode
  during the next watch (the only checklist item not machine-verifiable).
- [observation] No manifest change; plugin + SQLite cache live on the /config PVC (VolSync-covered),
  so future snapshots capture them. Upgrade = re-download release zip + re-copy DLL; watch the repo
  for a future catalog manifest that would supersede the manual path.

## Session 2026-12-13 — family access groundwork ([[jellyfin-family-access]])

- [change] Hostname `media.${PUBLIC_DOMAIN}` (d444ec59b), query-free access log for the media host (76351c522), route-level 4h `requestTimeout` (cbf645c1f).
- [change] Server settings via the API: KnownProxies `10.244.0.0/16`, LocalNetworkSubnets LAN + IoT + pod CIDR, admin remote access off, lockout 5; be-nj/jellyfin-sso v1.12.26 installed (provenance verified), not configured yet.
- [status] Remaining steps blocked on the Pocket ID client (HCP Terraform); full record in the roadmap implementation log.
