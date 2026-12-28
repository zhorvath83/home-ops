#!/usr/bin/env bash
# Exposed-app egress guard, layer 2 (rendered): checks a full render (flate build all -o json) for
# every carrier of ingress.home.arpa/allow-gateway-external, whatever the chart. I1: the pod
# template also carries egress.home.arpa/custom-egress. I2: a Service selecting the pod is the
# backend of an envoy-external HTTPRoute. Exemptions: exemptions.yaml (layer 1 owns their checks).
# Service labels (AD-029): S1 every egress.home.arpa/to-<x> label has a CCNP to-<x>; S2 every callee of
# a to-<x> CCNP carries ingress.home.arpa/from-consumers; S5 <x> is the callee's name (cnpg.io/cluster,
# app.kubernetes.io/name or app.kubernetes.io/instance in the callee selector); S3/S4 warn on an unused CCNP or callee label.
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
# Cilium matchLabels against a rendered pod; the k8s:/any: source prefix is dropped.
def selmatch($sel; $p):
  ($sel.matchLabels // {}) | to_entries
  | all((.key | sub("^(k8s|any):"; "")) as $k
        | if $k == "io.kubernetes.pod.namespace" then .value == $p.ns else $p.labels[$k] == .value end);
def err($rule; $msg): {level: "error", text: "[\($rule)] \($msg)"};
def warn($rule; $msg): {level: "warn", text: "[\($rule)] \($msg)"};

[$stream[] | if type == "array" then .[] else . end | select(type == "object")] as $objs
| [$objs[] | select(.kind as $k | ["Deployment", "StatefulSet", "DaemonSet", "Job", "CronJob", "Pod"] | index($k))
   | {ns: (.metadata.namespace // ""), name: .metadata.name, kind, labels: podlabels}] as $workloads
# Operator-made pods are not in the render: model CNPG, Dragonfly, Alertmanager, Prometheus and Grafana
# pods from their CRs and the labels each operator sets.
| ($workloads + [$objs[] | (.apiVersion // "") as $api | {ns: (.metadata.namespace // ""), name: .metadata.name, kind} +
   if .kind == "Cluster" and ($api | startswith("postgresql.cnpg.io/")) then
     {labels: ((.spec.inheritedMetadata.labels // {}) + {"cnpg.io/cluster": .metadata.name})}
   elif .kind == "Dragonfly" and ($api | startswith("dragonflydb.io/")) then
     {labels: ((.spec.labels // {}) + (.spec.podMetadata.labels // {})
               + {"app": .metadata.name, "app.kubernetes.io/name": "dragonfly", "app.kubernetes.io/part-of": "dragonfly"})}
   elif .kind == "Alertmanager" and ($api | startswith("monitoring.coreos.com/")) then
     {labels: ((.spec.podMetadata.labels // {})
               + {"alertmanager": .metadata.name, "app.kubernetes.io/name": "alertmanager",
                  "app.kubernetes.io/instance": .metadata.name, "app.kubernetes.io/managed-by": "prometheus-operator"})}
   elif .kind == "Prometheus" and ($api | startswith("monitoring.coreos.com/")) then
     {labels: ((.spec.podMetadata.labels // {})
               + {"prometheus": .metadata.name, "app.kubernetes.io/name": "prometheus", "app.kubernetes.io/instance": .metadata.name,
                  "app.kubernetes.io/managed-by": "prometheus-operator", "operator.prometheus.io/name": .metadata.name})}
   elif .kind == "Grafana" and ($api | startswith("grafana.integreatly.org/")) then
     {labels: ((.spec.deployment.spec.template.metadata.labels // {}) + {"app": .metadata.name})}
   else empty end]) as $members
| [$objs[] | select(.kind == "CiliumClusterwideNetworkPolicy")
   | {name: .metadata.name, specs: ([.spec // empty] + (.specs // []))}] as $ccnps
| [$ccnps[] | {name, consumer: "egress.home.arpa/\(.name)",
               callees: [.specs[].endpointSelector // {} | select((.matchLabels // {}) | has("ingress.home.arpa/from-consumers"))]}
   | select(.callees | length > 0)] as $svc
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
    (select(($ccnps | length) == 0) | err("L2.1"; "rendered stream has no CiliumClusterwideNetworkPolicy")),

    ($members[] | . as $m | .labels | keys[] | select(startswith("egress.home.arpa/to-"))
     | sub("^egress.home.arpa/"; "") as $n
     | select(any($ccnps[]; .name == $n) | not)
     | err("S1"; "\($m.kind) \($m.ns)/\($m.name): label egress.home.arpa/\($n) but no CiliumClusterwideNetworkPolicy \($n)")),
    ($svc[] | . as $s | .callees[]
     | if ((.matchExpressions // []) | length) > 0
       then err("S2"; "\($s.name): callee selector uses matchExpressions, which the guard cannot evaluate")
       else (.matchLabels |= del(.["ingress.home.arpa/from-consumers"])) as $base
         | [$members[] | select(selmatch($base; .))] as $hits
         | if ($hits | length) == 0 then err("S2"; "\($s.name): no rendered pod matches the callee selector")
           else ($hits[] | select(.labels["ingress.home.arpa/from-consumers"] != "true")
             | err("S2"; "\($s.name): callee \(.kind) \(.ns)/\(.name) lacks ingress.home.arpa/from-consumers")) end
       end),
    ($svc[] | . as $s | .callees[]
     | ((.matchLabels // {}) | with_entries(.key |= sub("^(k8s|any):"; ""))
        | [.["cnpg.io/cluster"], .["app.kubernetes.io/name"], .["app.kubernetes.io/instance"]] | map(select(. != null))) as $names
     | if ($names | length) == 0
       then err("S5"; "\($s.name): callee selector names no app (cnpg.io/cluster, app.kubernetes.io/name or app.kubernetes.io/instance)")
       elif ($names | map("to-\(.)") | index($s.name)) == null
       then err("S5"; "\($s.name): the callee is \($names | join(" / ")), so the policy and label must be named \($names | map("to-\(.)") | join(" or "))")
       else empty end),
    ($svc[] | . as $s | select(any($members[]; .labels[$s.consumer] == "true") | not)
     | warn("S3"; "\(.name): no rendered pod carries \(.consumer)")),
    ($members[] | select(.labels["ingress.home.arpa/from-consumers"] == "true") | . as $m
     | select(any($svc[]; any(.callees[]; selmatch(.; $m))) | not)
     | warn("S4"; "\(.kind) \(.ns)/\(.name): ingress.home.arpa/from-consumers but no service label CCNP selects it")),

    ($pods[] | (select(.i1 | not) | . + {rule: "I1", msg: "allow-gateway-external without egress.home.arpa/custom-egress keeps the in-cluster egress baseline"}),
               (select(.i2 | not) | . + {rule: "I2", msg: "allow-gateway-external but no Service selecting it backs an envoy-external HTTPRoute"})
     | . as $v | $ex[$v.key] as $e
     | if $e != null and (($e.rules // []) | index($v.rule)) != null
       then warn("EXEMPT"; "\($v.where): \($v.rule) exempted by \($v.key): \($e.reason)")
       else err($v.rule; "\($v.where): \($v.msg)") end)
  ] | unique_by(.text) as $out
| ($out[] | if .level == "error" then "  \u001b[31m✗\u001b[0m \(.text)" else "  \u001b[33m!\u001b[0m \(.text)" end),
  (if any($out[]; .level == "error") then "FAIL"
   else "  \u001b[32m✓\u001b[0m \($pods | length) rendered exposed pod(s) carry custom-egress and an envoy-external route",
        "  \u001b[32m✓\u001b[0m \($svc | length) service label CCNP(s) match their consumers and callees" end)
' | {
    status=0
    while IFS= read -r line; do
        if [ "${line}" = FAIL ]; then status=1; else printf '%s\n' "${line}"; fi
    done
    exit "${status}"
}
