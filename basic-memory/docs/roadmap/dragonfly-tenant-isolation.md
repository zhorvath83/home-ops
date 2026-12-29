---
title: dragonfly-tenant-isolation
type: roadmap
permalink: docs/roadmap/dragonfly-tenant-isolation
topic: Separate Dragonfly per consumer - the shared instance's database index is not
  a security boundary between paperless and sure
status: proposed
priority: low
scope: Replace the shared database/dragonfly instance (paperless on SELECT 1, sure
  on SELECT 2, one requirepass) with one Dragonfly CR per consumer, each with its
  own password and its own service label, so a compromise of one internet-exposed
  app no longer reaches the other's queue and cache.
rationale: Finding 3 of the 2026-12-29 CNP security review. The to-dragonfly service
  label reads like a per-service grant, but both consumers hold the same password
  and a Redis-protocol DB index separates nothing - SELECT, KEYS and FLUSHALL cross
  it. Both apps are internet-exposed with app-native auth only. The network policy
  cannot fix this; the boundary has to be the credential.
options:
- A - one Dragonfly CR per consumer through the existing operator (recommended)
- B - Dragonfly ACL users per app (rejected - celery and Sidekiq keys carry no app
  prefix, so key-pattern ACLs cannot separate them, and ACLs do not scope the DB index)
- C - a redis sidecar inside each app pod (rejected - leaves the operator model and
  duplicates lifecycle handling)
- D - accept the risk (viable - the worst paperless-side outcome is integrity and
  availability, not code execution)
related_areas:
- k8s-workloads
- networking
- external-secrets
---

# dragonfly-tenant-isolation

Split out of the CNP security review of 2026-12-29 as its own item; the rest of the review is [[netpol-residual-hardening]].

## Metadata (observation-form, schema validation)

- [topic] Separate Dragonfly per consumer
- [status] proposed (2026-12-29)
- [priority] low
- [created] 2026-12-29
- [effort] S-M - one new CR, ExternalSecret and service label per consumer, plus a cutover per app

## Evidence (2026-12-29, repo + live)

- [fact] One Dragonfly CR (database/dragonfly, 1 replica, maxmemory 384mb) and one password: paperless/app/externalsecret.yaml builds redis://...@dragonfly.database.svc:6379/1, sure/app/externalsecret.yaml the same URL on /2, both from the 1Password item dragonfly.
- [fact] Consumers by label: paperless, sure-server and sure-worker carry egress.home.arpa/to-dragonfly; no other pod does.
- [fact] paperless and sure-server carry from-gateway-external and are not behind the gateway-oidc component; their own login is the only gate.
- [fact] paperless signs its Celery messages: CELERY_TASK_SERIALIZER and CELERY_RESULT_SERIALIZER = signed-pickle, CELERY_ACCEPT_CONTENT = application/json + application/x-signed-pickle (settings/__init__.py:709, 745-747 in the running image, checked live). A task forged from sure's side fails the signature, so the chain sure -> dragonfly -> paperless code execution does not exist.
- [observation] What remains from paperless's side of a sure compromise: read its task results and cache, delete or reorder its queue, FLUSHALL both databases.
- [observation] From sure's side of a paperless compromise: sure-worker runs Sidekiq, whose jobs are plain JSON naming a job class, so enqueuing existing sure jobs with chosen arguments is plausible (not verified against sure's job classes).
- [fact] The operator labels every instance app=<CR name>, app.kubernetes.io/name=dragonfly, app.kubernetes.io/part-of=dragonfly and sets no instance label; netpol-guard S5 accepts cnpg.io/cluster, app.kubernetes.io/name or app.kubernetes.io/instance as the callee name.

## Plan (option A)

- [step] Two CRs, dragonfly-paperless and dragonfly-sure, each with spec.labels app.kubernetes.io/instance=<name> so S5 can name the callee, its own 1Password item and ExternalSecret, and right-sized maxmemory.
- [step] Service labels to-dragonfly-paperless and to-dragonfly-sure (one CCNP each, callee by app.kubernetes.io/instance); the dragonfly CNP (operator 9999 ingress) selects app.kubernetes.io/name=dragonfly so it covers both instances.
- [step] Cut over one app at a time: switch its ExternalSecret URL to the new Service and DB 0, then its label; both apps tolerate an empty broker and cache (queue and cache only, no durable data) - confirm for sure's Sidekiq scheduled jobs before its cutover.
- [step] Remove the shared CR, its ExternalSecret, the to-dragonfly CCNP and the 1Password item once neither app uses it.

## Acceptance criteria (proposed)

- [criterion] Each app authenticates with its own password against its own instance; the other instance's password is not in its namespace's Secrets.
- [criterion] lint-rendered passes S1-S5 for the new service labels; zero HubblePolicyDeny for legitimate traffic over 24h; paperless consumes a document and sure-worker runs its scheduled jobs after the cutover.

## Open decisions

- [decision-open] D1 - option A or D: the gain is integrity and availability of the other app's queue, not code execution on the paperless side.

## Relations

- relates_to [[netpol-residual-hardening]]
- builds_on [[AD-029-network-policy-label-model]]
- relates_to [[k8s-workloads]]
