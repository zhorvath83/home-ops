# Publication And Jobs

Use this reference for routes, Homepage metadata, media-app decisions, and scheduled jobs.

## External Publication

Routes default to LAN-only: `parentRefs` targeting `envoy-internal` in namespace `networking`, hostname under `PublicDomain`, backend pointing to the app service identifier.

Publish to the internet only deliberately, by adding `envoy-external`. Pocket ID is then the only gate (no edge identity layer in front):

- `gate: envoy` client → include `components/gateway-oidc` in the `ks.yaml`
- `gate: native` client → declare `framework` and `local_auth_deny` in `provision/pocket-id/clients.yaml` and deny every listed path on the route with an `ExtensionRef` `HTTPRouteFilter` (guard rule R8; use a `RegularExpression` match for Rails format suffixes or Express case variants)

Leave technical or internet-only endpoints on `envoy-external` only.

If the change requires listener, certificate, public edge, or ExternalDNS work, switch to `networking-platform`.

## Homepage

For user-facing apps that should appear on the dashboard, inspect sibling annotations and keep the same group and icon conventions.

Common fields include:

- `gethomepage.dev/enabled: "true"`
- `gethomepage.dev/name`
- `gethomepage.dev/group`
- `gethomepage.dev/icon`

## Auth

Every published app sits behind Pocket ID (`kubernetes/apps/security/pocket-id`): native OIDC when the app supports it well, otherwise the shared `kubernetes/components/gateway-oidc` component. See `kubernetes/apps/security/CLAUDE.md`.

- prefer native OIDC when the target app supports it well; use `gateway-oidc` for apps without it
- inspect sibling apps before inventing an auth dependency
- register every new hostname in `provision/pocket-id/clients.yaml` (a `clients` entry, or an `exempt` entry with reason, control and gateways); `provision/pocket-id/lint.sh` fails pre-commit and CI otherwise

## Media App Questions

For media-oriented apps, inspect `jellyfin`, `calibre-web-automated`, `maintainerr`, and `home-gallery` before designing the workload.

Answer these questions explicitly:

- only Gateway exposure, or also LAN-oriented service exposure
- hardware transcoding, or only software and transient transcode space
- which NFS paths are read-only vs read-write
- whether cache should be isolated from the backed-up config PVC

## CronJobs

The repo uses bjw-s `app-template` with `type: cronjob`, not raw Kubernetes CronJob manifests, when a scheduled job belongs to an app.

Rules:

- keep the job in a sibling directory such as `backup/` when that fits the existing app pattern
- use `concurrencyPolicy: Forbid`
- reuse the main image and security context when practical
- disable service exposure and probes for the job
- mount only the volumes the job actually needs
