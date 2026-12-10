---
title: talos-multidoc-config-migration
type: roadmap
permalink: docs/roadmap/talos-multidoc-config-migration
topic: Migrate the Talos machine config from the legacy v1alpha1 machine.*/cluster.*
  sections to dedicated config documents, matching the reference repos and the Talos
  1.14 defaults
status: planned
priority: low
scope: Move every remaining legacy v1alpha1 field of kubernetes/talos/machineconfig.yaml.j2
  and nodes/k8s-cp0.yaml.j2 to its dedicated document kind, one restart class per
  apply, each gated by a talosctl dry-run diff that shows only moved fields with identical
  values. Blocked on P0 (kubelet static-pod stall) for every step that replaces a
  control-plane static pod.
rationale: All five reference repos run fully multi-document configs (as of 2026-12-10
  onedr0p and buroa run the v1.15.0-beta.1 pre-release, bjw-s v1.14.8, szinn and billimek
  v1.14.7, so the migration does not need 1.15), and a freshly generated 1.14.7 config
  is multi-document by default. Talos deprecates legacy fields one by one (machine.files
  warned on every apply until 2026-12-10); migrating ahead of removal avoids an upgrade
  failing on a dropped field, and keeps us on the configuration shape upstream documents
  and tests.
related_areas:
- talos-cluster
---

# Talos config — migrate to dedicated config documents

## Metadata (observation-form, schema validation)

- [topic] Full migration of the Talos machine config to dedicated document kinds
- [status] planned — P0 blocker open
- [priority] low (P0 itself: medium — it turns every control-plane apply into an API outage)
- [created] 2026-12-10
- [effort] M (P0 investigation S–M; migration 4 applies)
- [relates_to] [[talos-cluster]]
- [relates_to] [[talos-config-refactor]]
- [relates_to] [[AD-019-tuppr-system-upgrade]]

## Baseline (2026-12-10)

- [fact] Node k8s-cp0 (192.168.1.11), Talos v1.14.7, Kubernetes v1.37.3, single control plane, allowSchedulingOnControlPlanes.
- [fact] Render path: `just talos render-config` = minijinja -> op inject -> `talosctl machineconfig patch base --patch nodes/k8s-cp0.yaml.j2`; apply path: `just talos apply-node k8s-cp0 [args]` = render | `talosctl apply-config -f /dev/stdin`. Extra args pass through (e.g. --dry-run).
- [fact] Already dedicated documents: BondConfig, DHCPv4Config, WatchdogTimerConfig (base); HostnameConfig, LinkAliasConfig, VolumeConfig EPHEMERAL, UserVolumeConfig local-hostpath (node patch).
- [fact] Migrated 2026-12-10 (live): ResolverConfig searchDomains.domains: [] (DHCP 'lan' dropped); CRICustomizationConfig 'containerd' + EtcFileConfig nfsmount.conf (machine.files removed, deprecation warning gone; Talos merges the CRI content into /etc/cri/conf.d/cri.toml, no separate part file); FilesystemTrimConfig + FilesystemScrubConfig 168h (VolumeTrimSchedule/FSScrubSchedule live on EPHEMERAL, STATE, u-local-hostpath, all xfs; first runs 2026-12-11 02:23Z STATE).
- [fact] KubeAuthenticationConfig was applied and removed the same day: inert on this legacy config (apiserver kept --anonymous-auth=false, no --authentication-config flag; anonymous /readyz and /version both 401).

## P0 — blocker: kubelet stalls when a Talos apply replaces the kube-apiserver static pod

- [incident] #1 2026-12-10: apply at 16:22:58Z (CRI + EtcFile + trim/scrub + KubeAuthenticationConfig). containerd restarted 16:22:58–16:23:08Z (cri.toml rewritten) AND the kube-apiserver static pod was replaced. API down 16:23–16:29Z. Kubelet looped "Error syncing pod ... mounted volumes=[run tmp audit config secrets]: context deadline exceeded" for the new pod UID every ~2 min. `talosctl service kubelet restart` at 16:28:38Z -> /readyz ok at 16:29:09Z.
- [incident] #2 2026-12-10: apply at 16:35:40Z removing only the inert KubeAuthenticationConfig. containerd NOT restarted (cri 'starting containerd' count unchanged), yet the apiserver static pod was replaced (StaticPodStatus version bumped) and stalled identically. API down 16:35:55–16:39:16Z; kubelet restart at ~16:38:45Z fixed it in ~30 s.
- [lesson] Root cause is NOT containerd: any config change that re-renders the apiserver static pod triggers the stall on this node. The dry-run summary ("Applied configuration without a reboot") does not reveal it. Running workloads and the public towonel path stayed up both times; control plane, controllers (flux, cilium-operator, metrics-server, snapshot-controller, kube-state-metrics) crash-looped until the API returned, Flux recovered within ~1 min after.
- [todo] Investigate before any S3 step below:
  - Reproduce with a harmless apiserver-only change (e.g. a no-op extraArgs reorder or a comment-free audit tweak) in a quiet window, capturing `talosctl logs kubelet`, `talosctl dmesg`, `talosctl get staticpodstatus`, mounts of the old pod UID (are its hostPath/emptyDir volumes stuck unmounting?).
  - Check whether Tuppr TalosUpgrade/KubernetesUpgrade runs hit the same stall (compare with [[post-upgrade-pod-cleanup]] evidence; upgrades reboot, which may mask it).
  - Search siderolabs/talos and kubernetes/kubernetes issues for kubelet static pod replacement + "context deadline exceeded" on volume mount for Talos 1.14 / Kubernetes 1.37.
  - Re-test after the next Talos/Kubernetes patch upgrade.
- [runbook] Until fixed, every apply that may touch a control-plane static pod: quiet window; poll `kubectl get --raw /readyz`; if not ok after ~2 min and `talosctl -e 192.168.1.11 -n 192.168.1.11 logs kubelet | grep kube-apiserver-k8s-cp0 | grep "Error syncing pod"` shows the new UID, run `talosctl -e 192.168.1.11 -n 192.168.1.11 service kubelet restart` (needs owner approval; does not stop running containers). Then wait for static pods READY True, all pods Running, Flux ready.

## P0 investigation — 2026-12-10 (kubelet logs of incident #2)

- [finding] The kubelet saw the kube-apiserver static pod flip between two UIDs during one apply. Incident #2 (apply 16:35:40Z), with A = cb1b6117 (running before) and B = 239fd9b7: 16:35:59 B's volumes enter the volume manager (VerifyControllerAttachedVolume) but never reach MountVolume; 16:36:29 A is broadcast ADDED again while A is being replaced; 16:38:33 "Error syncing pod" for A, "mounted volumes=[...]: context deadline exceeded". After `service kubelet restart` only B arrives, starts in ~3 s, and A's dir is cleaned up as orphaned. Incident #1 shows the same A/B pair in the opposite order (after its restart A ran and B was orphan-cleaned at 16:29).
- [finding] The UID is the hash of the served manifest, and Talos stamps talos.dev/config-version, config-file-version and secrets-version annotations on it, so an apply changes the UID even when the apiserver flags do not change (incident #2 removed an inert document).
- [hypothesis] The pod worker will not start a static pod UID that it is terminating or has just terminated in the same kubelet process, so the re-added UID's volumes never mount; a kubelet restart drops that state. Same class as kubernetes/kubernetes#104648 (static pod recreated with the same UID stays in error) and #116880 (static pod not restarted while the API source is not ready). On a single node the API source disappears exactly when the apiserver pod is replaced.
- [open] Why the kubelet receives the old UID again after the new one (an intermediate Talos render, or the kubelet static-pod source replaying the previous version) is not proven. Talos v1.14.8 release notes list no related fix; no matching siderolabs/talos issue found.
- [next] Reproduce in a quiet window with a harmless apiserver-only change while recording `talosctl -e 192.168.1.11 -n 192.168.1.11 get staticpods kube-apiserver -w -o yaml` (annotation sequence) and `talosctl logs kubelet -f` (UID sequence). If Talos emits two renders, report it upstream with the evidence; if it emits one, report the kubelet side (Kubernetes 1.37.3).
- [mitigation] Until fixed: right after any apply that touches control-plane config, watch `kubectl get --raw /readyz`; if not ok within ~1 min, restart the kubelet (owner approval). Both incidents recovered within ~30 s of the restart.

## Field inventory — legacy path -> target (line numbers: machineconfig.yaml.j2 as of 2026-12-10)

Target shapes come from `talosctl gen config` 1.14.7 output and the reference repos (onedr0p 1.15, billimek 1.14.7). [verify] marks a mapping not yet seen in a 1.14.7 example: confirm with `talosctl validate --mode metal` on a rendered config before the step.

### Stays in the v1alpha1 document (fresh 1.14.7 configs keep these)
- [map] machine.ca.crt/key (L17-21) -> v1alpha1 machine.ca (unchanged)
- [map] machine.token (L87) -> v1alpha1 machine.token (unchanged) [verify]
- [map] machine.features.diskQuotaSupport (L24) -> v1alpha1 (fresh config keeps it)
- [map] machine.features.apidCheckExtKeyUsage (L23), rbac (L25) -> v1alpha1 if still accepted, else drop if they are now defaults [verify]
- [map] machine.type controlplane (node patch L6) -> v1alpha1 machine.type (unchanged)
- [map] cluster.token (L168) -> stays or moves [verify — not visible in the redacted fresh output]

### S1 — node-level, no control-plane static pod expected to change
- [map] machine.sysctls (L65-86, 21 keys) -> SysctlConfig.params (same keys and string values)
- [map] machine.kernel.modules: [] (L48-49) -> delete (empty); no KernelModuleConfig needed
- [map] machine.install.image (L45) + wipe (L46) + node patch install.diskSelector.model (L7-11) -> UnattendedInstallConfig installer.image, provisioning.wipe: false, provisioning.diskSelector.match: disk.model == "PC801 NVMe SK hynix 1TB" (CEL; the node patch keeps it per-node)
- [map] machine.features.kubePrism (L30-32) -> KubePrismConfig port: 7445 (kubelet and Cilium use 127.0.0.1:7445 — a KubePrism restart briefly cuts them; check)
- [map] machine.features.kubernetesTalosAPIAccess (L38-43) -> KubeTalosAPIAccessConfig allowedRoles [os:admin], allowedKubernetesNamespaces [system-upgrade] (Tuppr depends on it — verify tuppr ServiceAccount secret still issued)
- [map] machine.features.hostDNS (L26-29) -> the existing ResolverConfig document: hostDNS.enabled, forwardKubeDNSToHost, resolveMemberNames (onedr0p/buroa/szinn shape). One ResolverConfig only — merge, never a second document.
- [map] cluster.discovery (L151-157) -> DiscoveryServiceConfig name: default, endpoint https://discovery.talos.dev/; kubernetes registry disabled -> [verify] how it is expressed (or whether it is the new default)
- [map] cluster.id (L158) + cluster.secret (L167) -> DiscoveryIdentityConfig clusterID / clusterSecret (op:// refs unchanged). Values MUST be identical — a changed identity splits the node from its discovery record.

### S2 — kubelet restart expected
- [map] machine.kubelet.image (L61) -> KubeletConfig.image
- [map] machine.kubelet.defaultRuntimeSeccompProfileEnabled (L51) -> KubeletConfig.defaultRuntimeSeccompProfileEnabled
- [map] machine.kubelet.extraConfig (L53-60: crashLoopBackOff.maxContainerRestartPeriod 60s, imageGCHigh 70, imageGCLow 50, imageMaximumGCAge 168h, maxPods 150, serializeImagePulls false) -> KubeletConfig.config (same keys)
- [map] machine.kubelet.disableManifestsDirectory (L52) -> [verify] target field (KubeletConfig) or now default
- [map] machine.kubelet.nodeIP.validSubnets (L62-64) -> KubeNodeConfig.nodeIP.validSubnets [192.168.1.0/24]
- [risk] CRITICAL: the fresh 1.14.7 KubeNodeConfig carries taints node-role.kubernetes.io/control-plane: NoSchedule. Our only node must stay schedulable (legacy allowSchedulingOnControlPlanes: true, L93). Write KubeNodeConfig with labels only (onedr0p shape: labels node-role.kubernetes.io/control-plane: "") and NO taints; after apply assert `kubectl get node k8s-cp0 -o jsonpath='{.spec.taints}'` is empty.

### S3 — control-plane static pods (BLOCKED on P0)
- [map] cluster.apiServer.image (L95), extraArgs (L96-98: enable-aggregator-routing, feature-gates HPAScaleToZero), certSANs (L106-109: 127.0.0.1, 192.168.1.11, k8s.lan) -> KubeAPIServerConfig image, extraArgs, certExtraSANs. Cert SAN change would re-issue the apiserver cert — the list must be identical.
- [map] cluster.apiServer.auditPolicy (L101-105) -> KubeAuditPolicyConfig.configuration (same Policy)
- [map] cluster.apiServer.disablePodSecurityPolicy (L110) -> drop (PSP removed upstream) [verify accepted silently]
- [map] PodSecurity admission (implicit legacy default) -> KubeAdmissionControlConfig name: PodSecurity — the fresh default is enforce baseline, audit/warn restricted, exempt kube-system. [verify] the live admission config before the step (read the apiserver admission-control config under /system/secrets/kubernetes/kube-apiserver/) and write the document to match it exactly; a stricter enforce would reject running pods on restart.
- [map] KubeAuthorizerConfig node + rbac (fresh default, two documents) -> add only if required; matches today's Node,RBAC
- [decision] KubeAuthenticationConfig -> DO NOT ADD unless a consumer needs anonymous health. After S3, assert anonymous /readyz and /version are still 401 (curl -sk https://192.168.1.11:6443/readyz). If the multi-doc apiserver starts honouring a default anonymous config, pin it off explicitly.
- [map] cluster.controllerManager (L111-115: image, bind-address 0.0.0.0, HPAScaleToZero) -> KubeControllerManagerConfig
- [map] cluster.scheduler (L131-134: image, bind-address 0.0.0.0) -> KubeSchedulerConfig (no profile changes; ImageLocality/PodTopologySpread tweaks were rejected for single-node in [[talos-config-refactor]])
- [map] cluster.proxy (L128-130: disabled, image) -> KubeProxyConfig enabled: false, image
- [map] cluster.coreDNS.disabled (L116-117) -> KubeCoreDNSConfig enabled: false (CoreDNS is Flux-managed)
- [map] cluster.network (L159-166: cni none, dnsDomain, podSubnets 10.244.0.0/16, serviceSubnets 10.245.0.0/16) -> KubeNetworkConfig (+ cni none [verify field]); subnets MUST be identical
- [map] cluster.controlPlane.endpoint (L149) + clusterName (L150) -> KubeClusterConfig endpoint https://192.168.1.11:6443, clusterName main
- [map] cluster.allowSchedulingOnControlPlanes (L93) -> no field; expressed by the untainted KubeNodeConfig (S2)
- [map] cluster.ca (L139-143) -> KubeAPIServerCAConfig.issuingCA.cert/key (field names change: crt -> cert)
- [map] cluster.aggregatorCA (L90-92) -> KubeAggregatorCAConfig.issuingCA.cert/key
- [map] cluster.serviceAccount.key (L136-137) -> KubeServiceAccountConfig.issuer.privateKey (+ issuerURL [verify] — must equal today's issuer, otherwise every projected SA token is rejected)
- [map] cluster.secretboxEncryptionSecret (L135) -> KubeEtcdEncryptionConfig secretbox. [risk] CRITICAL: the key name and secret must match the live encryption config (fresh default names the key 'key2'); read the live encryption config first. A mismatched key makes every Secret in etcd unreadable. Keep identity as the second provider only if the live config has it.
- [map] cluster.etcd.advertisedSubnets (L119-120) + extraArgs (L124-127: auto-compaction-mode periodic, retention 1h, listen-metrics-urls) -> EtcdMemberConfig
- [map] cluster.etcd.ca (L121-123) -> EtcdCAConfig.issuingCA.cert/key

### Housekeeping
- [todo] Update the yaml-language-server schema comment (L2) from release-1.13 to the 1.14 schema, and the header comment examples (L8, L10).
- [todo] Keep every 1Password op:// reference; only the surrounding field names change.

## Out of scope — seen in the reference repos, decide separately
- [candidate] KubeletConfig.config shutdownGracePeriod 90s / shutdownGracePeriodCriticalPods 60s (onedr0p) — graceful node shutdown; relevant to Tuppr reboots.
- [candidate] KubeletConfig.config maxParallelImagePulls: 3 (onedr0p).
- [candidate] SecurityProfileConfig workloadIsolation: true (fresh 1.14.7 default, billimek) — read the Talos docs for what it changes before adopting.
- [candidate] KmsgLogConfig + relay to VictoriaLogs (onedr0p) — Talos host/kernel logs are not collected today.
- [rejected] RegistryMirrorConfig (needs a mirror), EthernetConfig (NIC specific), OOMConfig/TimeSyncConfig (1/5).

## Procedure per step
- [step] Edit template/node patch for ONE restart class (S1, S2, S3; S3 only after P0).
- [step] `talosctl validate --config <rendered> --mode metal` (render via `just talos render-config k8s-cp0`; needs 1Password approval).
- [step] `just --yes talos apply-node k8s-cp0 --dry-run`: the diff must show only removed legacy lines and added documents with identical values. Any value change = stop.
- [step] Consider `--mode try --timeout 2m` for S1/S2 so Talos auto-reverts unless confirmed [verify flag behaviour on 1.14.7].
- [step] Apply in a quiet window; record StaticPodStatus versions and the cri 'starting containerd' count before and after.
- [step] Verify: `kubectl get --raw /readyz`; `talosctl -e 192.168.1.11 -n 192.168.1.11 get staticpodstatus` all READY True; no non-Running pods; `flux get ks -A --status-selector ready=false` empty; step-specific checks (sysctl values via `talosctl read /proc/sys/...`, node taints empty, tuppr ServiceAccount secret present, anonymous 401, `talosctl get resolvers` hostDNS, VolumeTrimSchedule still present).
- [step] Rollback: re-apply the previous template from git (`git stash` or checkout the prior commit of kubernetes/talos/, then apply-node). Talos keeps no automatic rollback outside try mode.
- [step] Commit each step (template only) right after a successful verify, so a later apply from main never reverts live state.
- [step] Close: update [[talos-cluster]] and the stale "All clusters: Talos v1.13.2" baseline in [[talos-config-refactor]].

## Operational notes
- [lesson] The talosconfig endpoint is the hostname k8s-cp0 and the workstation intermittently fails to resolve it ("name resolver error: produced zero addresses"); pass `-e 192.168.1.11` to verification commands.
- [lesson] Never `talosctl patch mc` / `edit mc` a document with an empty list (ResolverConfig searchDomains.domains: []) — they drop it (onedr0p #11619). Local `talosctl machineconfig patch` 1.14.7 (our render path) preserves it (tested 2026-12-10).
- [lesson] A CRI customization change rewrites cri.toml and restarts containerd; running pods survive it.
