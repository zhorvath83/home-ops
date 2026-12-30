#!/usr/bin/env bash
# Exposed-app egress guard, layer 1 (static): an app-template pod labelled
# ingress.home.arpa/from-gateway-external carries none of to-cluster, to-kubelet, to-talos-api (I1), and its
# app directory publishes an envoy-external route in values.route or a sibling HTTPRoute (I2).
# Exemptions: exemptions.yaml, keyed <namespace>/<release>. Layer 2 (lint-rendered.sh) sees every chart and
# alone evaluates I3/I4, so it checks their staleness; this layer checks the registry and I1/I2 staleness.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="${REPO_ROOT:-$(git rev-parse --show-toplevel)}"
exemptions="${EXEMPTIONS:-${here}/exemptions.yaml}"

cd "${repo_root}"

yaml_files() {
    find kubernetes -type f \( -name '*.yaml' -o -name '*.yml' \) -print0
}

# Fail closed: a file the parser cannot read could hide a labelled pod.
if ! parse_errors="$(yaml_files | xargs -0 yq -o=json -I0 'true' 2>&1 >/dev/null)"; then
    printf '  \033[31m✗\033[0m [PARSE] %s\n' "${parse_errors}"
    exit 1
fi

# Route discovery is schema-agnostic (any map with a parentRefs list); jq does the walk, as yq's
# recursive descent inside an object constructor drops the sibling keys.
releases="$(yaml_files | xargs -0 yq -o=json -I0 '
    select(tag == "!!map" and .kind == "HelmRelease")
    | {"file": filename, "release": (.metadata.name // ""), "values": (.spec.values // {})}
' | jq -c 'select(.file != null)
    | (.values.defaultPodOptions.labels // {}) as $d
    | {file, release,
       routed: [.values | .. | objects | select((.parentRefs | type) == "array") | .parentRefs[] | (.name // "")],
       pods: [(.values.controllers // {}) | to_entries[] | {controller: .key, labels: ($d + (.value.pod.labels // {}))}]}
')"

routes="$(yaml_files | xargs -0 yq -o=json -I0 '
    select(tag == "!!map" and .kind == "HTTPRoute")
    | {"file": filename, "parents": [(.spec.parentRefs // [])[] | (.name // "")]}
' | jq -c 'select(.file != null)')"

kustomizations="$(yaml_files | xargs -0 yq -o=json -I0 '
    select(tag == "!!map" and .kind == "Kustomization" and ((.apiVersion // "") | test("^kustomize.toolkit.fluxcd.io/")))
    | {"file": filename, "path": ((.spec.path // "") | sub("^\./"; "") | sub("/$"; "")), "ns": (.spec.targetNamespace // "")}
' | jq -c 'select(.file != null)')"

exempt_json="$(yq -o=json '.exempt // {}' "${exemptions}")"

# shellcheck disable=SC2016 # jq program, not shell expansions
jq -rn \
    --argjson ex "${exempt_json}" \
    --slurpfile rels <(printf '%s\n' "${releases}") \
    --slurpfile routes <(printf '%s\n' "${routes}") \
    --slurpfile kss <(printf '%s\n' "${kustomizations}") '
def dir: sub("/[^/]*$"; "");
def nodegrants: ["egress.home.arpa/to-cluster", "egress.home.arpa/to-kubelet", "egress.home.arpa/to-talos-api"];
def exposed: .["ingress.home.arpa/from-gateway-external"] == "true";
def nonempty: type == "string" and length > 0;
def err($rule; $where; $msg): {level: "error", text: "[\($rule)] \($where): \($msg)"};
def warn($rule; $where; $msg): {level: "warn", text: "[\($rule)] \($where): \($msg)"};

# Namespace comes from the owner Kustomization (longest spec.path prefix of the file).
[$rels[] | . as $r
 | ([$kss[] | .path as $p | select($p != "" and ($r.file | startswith($p + "/")))] | max_by(.path | length)) as $owner
 | ($r.file | dir) as $d
 | ($r.routed + [$routes[] | select((.file | dir) == $d) | .parents[]]) as $parents
 | .pods[] | select(.labels | exposed)
 | {key: "\($owner.ns // "?")/\($r.release)",
    where: "\($r.file) (controller \(.controller))",
    held: ([nodegrants[] as $k | select(.labels[$k] == "true") | $k] | map(sub("^egress.home.arpa/"; ""))),
    i2: ($parents | index("envoy-external") != null)}] as $pods
| [($pods[] | select((.held | length) > 0)
   | {rule: "I1", key, where, msg: "from-gateway-external with \(.held | join(", ")) gives an internet-exposed pod in-cluster or node egress"}),
  ($pods[] | select(.i2 | not)
   | {rule: "I2", key, where, msg: "from-gateway-external but the app directory has no envoy-external route (values.route or a sibling HTTPRoute)"})] as $viol
| ([
    ($viol[] | . as $v | $ex[$v.key] as $e
     | if $e != null and (($e.rules // []) | index($v.rule)) != null
       then warn("EXEMPT"; $v.where; "\($v.rule) exempted by \($v.key): \($e.reason)")
       else err($v.rule; $v.where; $v.msg) end),

    # Registry consistency.
    ($ex | keys[] | select(test("^[a-z0-9-]+/[a-z0-9-]+$") | not)
     | err("REG"; "exemptions.yaml"; "key \(.) is not <namespace>/<release>")),
    ($ex | to_entries[] | .key as $k | .value
     | (select((.reason | nonempty) | not) | err("REG"; "exempt.\($k)"; "reason is mandatory")),
       (select((.control | nonempty) | not) | err("REG"; "exempt.\($k)"; "control is mandatory")),
       (select(((.rules // []) | length) == 0 or any((.rules // [])[]; IN("I1", "I2", "I3", "I4") | not))
        | err("REG"; "exempt.\($k)"; "rules must be a non-empty subset of I1, I2, I3, I4")),
       (select(.temporary == true and ((.tracking | nonempty) | not))
        | err("REG"; "exempt.\($k)"; "temporary exemption needs a tracking BM permalink"))),

    # No stale exemptions.
    ($ex | to_entries[] | .key as $k | (.value.rules // [])[] | select(IN("I1", "I2")) | . as $rule
     | select(any($viol[]; .key == $k and .rule == $rule) | not)
     | err("STALE"; "exempt.\($k)"; "no pod violates \($rule), remove the exemption")),

    # Temporary exemptions stay visible on every run.
    ($ex | to_entries[] | select(.value.temporary == true)
     | warn("TEMP"; .key; "temporary exemption, tracked in \(.value.tracking // "?")"))
  ] | unique_by(.text)) as $out
| ($out[] | if .level == "error" then "  \u001b[31m✗\u001b[0m \(.text)" else "  \u001b[33m!\u001b[0m \(.text)" end),
  (if any($out[]; .level == "error") then "FAIL"
   else "  \u001b[32m✓\u001b[0m \($pods | length) exposed pod(s) lack to-cluster/to-kubelet/to-talos-api and have an envoy-external route" end)
' | {
    status=0
    while IFS= read -r line; do
        if [ "${line}" = FAIL ]; then status=1; else printf '%s\n' "${line}"; fi
    done
    exit "${status}"
}
