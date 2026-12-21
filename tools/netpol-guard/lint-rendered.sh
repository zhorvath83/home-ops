#!/usr/bin/env bash
# Exposed-app egress guard, layer 2 (rendered): checks a full render (flate build all -o json) for
# every carrier of ingress.home.arpa/allow-gateway-external, whatever the chart. I1: the pod
# template also carries egress.home.arpa/custom-egress. I2: a Service selecting the pod is the
# backend of an envoy-external HTTPRoute. Exemptions: exemptions.yaml (layer 1 owns their checks).
set -euo pipefail

rendered="${1:?usage: lint-rendered.sh <rendered.json>}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exemptions="${EXEMPTIONS:-${here}/exemptions.yaml}"

exempt_json="$(yq -o=json '.exempt // {}' "${exemptions}")"

# shellcheck disable=SC2016 # jq program, not shell expansions
jq -rn \
    --argjson ex "${exempt_json}" \
    --slurpfile stream "${rendered}" '
def podlabels:
  (if .kind == "CronJob" then .spec.jobTemplate.spec.template.metadata.labels
   elif .kind == "Pod" then .metadata.labels
   else .spec.template.metadata.labels end) // {};
def err($rule; $msg): {level: "error", text: "[\($rule)] \($msg)"};
def warn($rule; $msg): {level: "warn", text: "[\($rule)] \($msg)"};

[$stream[] | if type == "array" then .[] else . end | select(type == "object")] as $objs
| [$objs[] | select(.kind as $k | ["Deployment", "StatefulSet", "DaemonSet", "Job", "CronJob", "Pod"] | index($k))
   | {ns: (.metadata.namespace // ""), name: .metadata.name, kind, labels: podlabels}] as $workloads
| [$objs[] | select(.kind == "Service") | {ns: (.metadata.namespace // ""), name: .metadata.name, sel: (.spec.selector // {})}] as $svcs
| [$objs[] | select(.kind == "HTTPRoute" and any(.spec.parentRefs[]?; .name == "envoy-external"))
   | (.metadata.namespace // "") as $rns
   | .spec.rules[]?.backendRefs[]?
   | select((.kind // "Service") == "Service" and (.group // "") == "")
   | {ns: (.namespace // $rns), name}] as $backends
| [$svcs[] | . as $s | select(any($backends[]; .ns == $s.ns and .name == $s.name))] as $routed
| [$workloads[] | select(.labels["ingress.home.arpa/allow-gateway-external"] == "true") | . as $w
   | {key: "\($w.ns)/\($w.labels["app.kubernetes.io/instance"] // $w.name)",
      where: "\($w.kind) \($w.ns)/\($w.name)",
      i1: ($w.labels | has("egress.home.arpa/custom-egress")),
      i2: any($routed[]; .ns == $w.ns and (.sel | length) > 0
                         and (.sel | to_entries | all(.value == $w.labels[.key])))}] as $pods
| [
    # L2.1 sanity: an empty or partial render must never pass.
    (select(($workloads | length) == 0) | err("L2.1"; "rendered stream has no workload")),
    (select(($backends | length) == 0) | err("L2.1"; "rendered stream has no envoy-external HTTPRoute backend")),
    (select(($pods | length) == 0) | err("L2.1"; "no rendered pod carries ingress.home.arpa/allow-gateway-external")),

    ($pods[] | (select(.i1 | not) | . + {rule: "I1", msg: "allow-gateway-external without egress.home.arpa/custom-egress keeps the in-cluster egress baseline"}),
               (select(.i2 | not) | . + {rule: "I2", msg: "allow-gateway-external but no Service selecting it backs an envoy-external HTTPRoute"})
     | . as $v | $ex[$v.key] as $e
     | if $e != null and (($e.rules // []) | index($v.rule)) != null
       then warn("EXEMPT"; "\($v.where): \($v.rule) exempted by \($v.key): \($e.reason)")
       else err($v.rule; "\($v.where): \($v.msg)") end)
  ] | unique_by(.text) as $out
| ($out[] | if .level == "error" then "  \u001b[31m✗\u001b[0m \(.text)" else "  \u001b[33m!\u001b[0m \(.text)" end),
  (if any($out[]; .level == "error") then "FAIL"
   else "  \u001b[32m✓\u001b[0m \($pods | length) rendered exposed pod(s) carry custom-egress and an envoy-external route" end)
' | {
    status=0
    while IFS= read -r line; do
        if [ "${line}" = FAIL ]; then status=1; else printf '%s\n' "${line}"; fi
    done
    exit "${status}"
}
