---
title: jellyfin-family-access-research-gateway-20261213
type: research-note
permalink: docs/research/jellyfin-family-access-research-gateway-20261213
---

# Raw evidence — Envoy Gateway 1.10.0 / Envoy 1.40.2 / Jellyfin 12.4 source check

- [type] research-note
- [captured_at] 2026-12-13
- [source] Final report of a source-reading subagent (gh / raw.githubusercontent.com at the release tags: envoyproxy/gateway v1.10.0 commit ad44e2c, jellyfin/jellyfin v12.4 commit 83d0d0e, envoyproxy/envoy v1.40.2), plus the CrowdSec hub parser read directly. Model output; items marked UNVERIFIED were not confirmed. Report body condensed to the verdicts and citations.
- [evidence_for] [[jellyfin-family-access]]

---

## Q1 BTP targeting a single HTTPRoute rule
- Yes. `targetRefs []gwapiv1.LocalPolicyTargetReferenceWithSectionName` (api/v1alpha1/policy_helpers.go#L38); BTP rejects sectionName only for backend targets (backendtrafficpolicy_types.go#L62); translator applies it at rule level (internal/gatewayapi/backendtrafficpolicy.go#L213-L214). EG bundles Gateway API v1.6.1 (go.mod#L78); HTTPRoute rule `name` is in the standard CRD.

## Q2 Local rate limit client selectors
- `RateLimitSelectCondition` fields: headers, methods, path, sourceCIDR, queryParams (api/v1alpha1/ratelimit_types.go#L226-L258). `PathMatch`: type Exact | PathPrefix | RegularExpression, value, invert. Local translation is a HeaderValueMatch on `:path` (internal/xds/translator/local_ratelimit.go#L335-L360) — `:path` includes the query string (inference), so an Exact match fails with a query; prefix or regex with a trailing `.*` avoids that.

## Q3 Access log path without query
- EG 1.10.0 ships Envoy v1.40.2 (api/v1alpha1/shared_types.go#L30). `%PATH(NQ:...)%` is core since Envoy 1.34.0 (NQ = without query, WQ = with query). `%REQ_WITHOUT_QUERY(...)%` also works: EG appends the `envoy.formatter.req_without_query` extension automatically when a format uses it (internal/xds/translator/accesslog.go#L33, #L434-L453).

## Q4 Path normalization
- EG defaults: escapedSlashesAction UnescapeAndRedirect, MergeSlashes true (internal/gatewayapi/listener.go#L354-L356); HCM `normalize_path: true` hardcoded (internal/xds/translator/listener.go#L397-L400).
- Envoy normalize_path calls googleurl `CanonicalizePath` (source/common/http/path_utility.cc#L19-L24); the pinned googleurl revision dd4080f marks A-Z a-z 0-9 - _ ~ as UNESCAPE (url/url_canon_path.cc#L37-L72, #L333-L335): `/Users/%41uthenticateByName` becomes `/Users/AuthenticateByName` before routing. UNVERIFIED: whether Envoy's `.envoy` module patch changes this. Envoy does no case normalization.

## Q5 Route precedence
- internal/gatewayapi/sort.go#L19-L65, #L128-L135: Exact > RegularExpression > PathPrefix, then longer match value (a `/` prefix counts 0), then header / query match counts. A RegularExpression deny is evaluated before a `PathPrefix /` catch-all unless `EnvoyProxy.spec.preserveRouteOrder: true`.

## Q6 Jellyfin 12.4 UserController routes (class route `Users`)
- L178-185 `[HttpPost("{userId}/Authenticate")]`, `[Obsolete]`, hidden from API docs, `pw` from query — still present.
- L209 `AuthenticateByName`; L245 `AuthenticateWithQuickConnect`; L541 `ForgotPassword`; L566 `ForgotPassword/Pin`; L517-518 `New` (RequiresElevation); L107 `GET Public`.
- Also still present and `[Obsolete]`: `POST {userId}/Password` (L330), `POST {userId}` (L391).

## Q7 Access log match conditions
- `ProxyAccessLogSetting.matches []string` CEL, max 10 (api/v1alpha1/envoyproxy_accesslogging_types.go#L23-L45). The doc comment says OR, the code ANDs multiple entries (internal/xds/translator/accesslog.go#L390-L422): use one expression per settings entry. Attributes: request.host, request.path (with query), request.url_path (without query), request.method, request.headers, response.code. UNVERIFIED: whether request.host carries a port.

## CrowdSec envoy parser (read directly, crowdsecurity/hub parsers/s01-parse/yanis-kouidri/envoy-logs.yaml)
- JSON node: `request` = `evt.Unmarshaled.envoy["x-envoy-origin-path"]` → `meta.http_path`; `verb` = method; `status` = response_code; `target_fqdn` = `:authority`; source IP = `downstream_remote_address`. The http_path meta therefore carries the query string as long as the log field does.

## Sources
- https://github.com/envoyproxy/gateway/tree/v1.10.0
- https://github.com/envoyproxy/envoy/blob/v1.40.2/docs/root/configuration/advanced/substitution_formatter.rst
- https://github.com/envoyproxy/envoy/blob/v1.40.2/docs/root/intro/arch_overview/advanced/attributes.rst
- https://github.com/google/gurl/blob/dd4080f/url/url_canon_path.cc
- https://github.com/jellyfin/jellyfin/blob/v12.4/Jellyfin.Api/Controllers/UserController.cs
- https://github.com/crowdsecurity/hub/blob/master/parsers/s01-parse/yanis-kouidri/envoy-logs.yaml
