#!/usr/bin/env bash
# Exposed-app egress guard, layer 2 (rendered): checks a full render (flate build all -o json) for
# every carrier of ingress.home.arpa/from-gateway-external, whatever the chart or operator. I1: neither such a pod
# nor a Gateway proxy carries to-cluster, to-kubelet, to-talos-api. I2 (I3): a Service selecting the pod is the
# backend of an envoy-external (envoy-internal) HTTPRoute. I4: every pod behind a gateway's route backend carries
# that gateway's label, which is the proxy's egress grant. Exemptions: exemptions.yaml (layer 1 owns their checks,
# this layer the staleness of I3/I4).
# Service labels (AD-029): S1 every egress.home.arpa/to-<x> label has a CCNP to-<x>; S2 every callee of
# a to-<x> CCNP carries ingress.home.arpa/from-consumers; S5 <x> is the callee's name (cnpg.io/cluster,
# app.kubernetes.io/name or app.kubernetes.io/instance in the callee selector); S3/S4 warn on an unused CCNP or callee label.
# Listed grants (AD-029): a pod whose own CNP holds a public egress list carries to-internet open|listed (G1),
# a LAN egress list to-lan: listed (G2), a CIDR ingress list from-lan: listed (G3), and listed never stands without
# its list; G0 a list-holding CNP selects a rendered pod.
# Node grants (AD-029): N1 no CiliumNetworkPolicy egress names a node entity; node access comes only from the
# to-apiserver/to-kubelet/to-talos-api/to-node-dns/to-hubble labels (to-cluster covers the node too).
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
def nodegrants: ["egress.home.arpa/to-cluster", "egress.home.arpa/to-kubelet", "egress.home.arpa/to-talos-api"];
# A Service selector against a rendered pod of its namespace; an empty selector selects nothing.
def selects($s; $p): $s.ns == $p.ns and ($s.sel | length) > 0 and ($s.sel | to_entries | all(.value == $p.labels[.key]));
def mkey: "\(.ns)/\(.labels["app.kubernetes.io/instance"] // .name)";
def mwhere: "\(.kind) \(.ns)/\(.name)";
def err($rule; $msg): {level: "error", text: "[\($rule)] \($msg)"};
def warn($rule; $msg): {level: "warn", text: "[\($rule)] \($msg)"};
# RFC1918 and CGNAT count as LAN; any other CIDR is the public internet.
def lan: test("^(10\\.|172\\.(1[6-9]|2[0-9]|3[01])\\.|192\\.168\\.|100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.)");
def cidrs($k): ((.[$k] // []) | map(if type == "object" then .cidr else . end));

[$stream[] | if type == "array" then .[] else . end | select(type == "object")] as $objs
| [$objs[] | select(.kind as $k | ["Deployment", "StatefulSet", "DaemonSet", "Job", "CronJob", "Pod"] | index($k))
   | {ns: (.metadata.namespace // ""), name: .metadata.name, kind, labels: podlabels}] as $workloads
# Operator-made pods are not in the render: model CNPG, Dragonfly, Alertmanager, Prometheus, Grafana and
# VolSync mover/maintenance pods from their CRs and the labels each operator sets.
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
   elif IN(.kind; "ReplicationSource", "ReplicationDestination") and ($api | startswith("volsync.backube/")) then
     {labels: (([(.spec // {})[] | objects | .moverPodLabels // empty] | add // {}) + {"app.kubernetes.io/created-by": "volsync"})}
   elif .kind == "KopiaMaintenance" and ($api | startswith("volsync.backube/")) then
     {labels: ((.spec.moverPodLabels // {})
               + {"volsync.backube/kopia-maintenance": "true", "volsync.backube/maintenance-name": .metadata.name})}
   else empty end]
   # Envoy Gateway makes one proxy per Gateway, labelled from its EnvoyProxy (Gateway ref, else the GatewayClass ref).
   + [$objs[] | select(.kind == "Gateway") | . as $gw
      | ($gw.spec.infrastructure.parametersRef
         // [$objs[] | select(.kind == "GatewayClass" and .metadata.name == $gw.spec.gatewayClassName)][0].spec.parametersRef) as $ref
      | [$objs[] | select(.kind == "EnvoyProxy" and $ref != null and .metadata.name == $ref.name)][0] as $ep
      | {ns: ($ep.metadata.namespace // $gw.metadata.namespace // ""), name: $gw.metadata.name, kind: "Gateway",
         labels: (($ep.spec.provider.kubernetes.envoyDeployment.pod.labels // {})
                  + {"app.kubernetes.io/name": "envoy", "app.kubernetes.io/component": "proxy",
                     "app.kubernetes.io/managed-by": "envoy-gateway", "gateway.envoyproxy.io/owning-gateway-name": $gw.metadata.name,
                     "gateway.envoyproxy.io/owning-gateway-namespace": ($gw.metadata.namespace // "")})}]) as $members
| [$objs[] | select(.kind == "CiliumClusterwideNetworkPolicy")
   | {name: .metadata.name, specs: ([.spec // empty] + (.specs // []))}] as $ccnps
| [$ccnps[] | {name, consumer: "egress.home.arpa/\(.name)",
               callees: [.specs[].endpointSelector // {} | select((.matchLabels // {}) | has("ingress.home.arpa/from-consumers"))]}
   | select(.callees | length > 0)] as $svc
| [$objs[] | select(.kind == "CiliumNetworkPolicy") | (.metadata.namespace // "") as $ns | .metadata.name as $n
   | ([.spec // empty] + (.specs // []))[] | [(.egress // [])[]] as $eg | [(.ingress // [])[]] as $in
   | {name: $n, ns: $ns, sel: (.endpointSelector // {}),
      "egress.home.arpa/to-internet": any($eg[]; ((.toFQDNs // []) | length) > 0 or any((cidrs("toCIDR") + cidrs("toCIDRSet"))[]; lan | not)),
      "egress.home.arpa/to-lan": any($eg[]; any((cidrs("toCIDR") + cidrs("toCIDRSet"))[]; lan)),
      "ingress.home.arpa/from-lan": any($in[]; ((cidrs("fromCIDR") + cidrs("fromCIDRSet")) | length) > 0)}
   | select(.["egress.home.arpa/to-internet"] or .["egress.home.arpa/to-lan"] or .["ingress.home.arpa/from-lan"])] as $lists
| [{rule: "G1", key: "egress.home.arpa/to-internet", ok: ["open", "listed"]},
   {rule: "G2", key: "egress.home.arpa/to-lan", ok: ["listed"]},
   {rule: "G3", key: "ingress.home.arpa/from-lan", ok: ["listed"]}] as $grants
| [$members[] | . as $m | $grants[] | . as $g
   | {m: $m, g: $g, v: $m.labels[$g.key],
      by: [$lists[] | select(.[$g.key] and ((.sel.matchExpressions // []) | length) == 0
                             and selmatch({matchLabels: ((.sel.matchLabels // {}) + {"k8s:io.kubernetes.pod.namespace": .ns})}; $m))
           | "\(.ns)/\(.name)"] | unique}] as $listed
# grafana-operator makes the Service <cr>-service selecting app=<cr>; the render holds only the CR.
| ([$objs[] | select(.kind == "Service") | {ns: (.metadata.namespace // ""), name: .metadata.name, sel: (.spec.selector // {})}]
   + [$objs[] | select(.kind == "Grafana" and ((.apiVersion // "") | startswith("grafana.integreatly.org/")))
      | {ns: (.metadata.namespace // ""), name: "\(.metadata.name)-service", sel: {app: .metadata.name}}]) as $svcs
| [{gw: "envoy-external", label: "ingress.home.arpa/from-gateway-external", rule: "I2"},
   {gw: "envoy-internal", label: "ingress.home.arpa/from-gateway-internal", rule: "I3"}
   | . as $g
   | . + {backends: ([$objs[] | select(.kind == "HTTPRoute" and any(.spec.parentRefs[]?; .name == $g.gw))
                     | (.metadata.namespace // "") as $rns
                     | .spec.rules[]?.backendRefs[]?
                     | select((.kind // "Service") == "Service" and (.group // "") == "")
                     | {ns: (.namespace // $rns), name}] | unique)}] as $routes
| $routes[0].backends as $backends
| [$members[] | select(.labels["ingress.home.arpa/from-gateway-external"] == "true")] as $pods
| [$members[] | select(.kind == "Gateway")] as $proxies
| [
    ($pods[], $proxies[] | . as $w | [nodegrants[] as $k | select($w.labels[$k] == "true") | $k | sub("^egress.home.arpa/"; "")] as $held
     | select(($held | length) > 0)
     | {rule: "I1", key: ($w | mkey), where: ($w | mwhere),
        msg: (if $w.kind == "Gateway"
              then "gateway proxy with \($held | join(", ")) gets in-cluster or node egress; backends come from from-gateway-*, plumbing from the proxy CNP"
              else "from-gateway-external with \($held | join(", ")) gives an internet-exposed pod in-cluster or node egress" end)}),
    ($routes[] | . as $r | [$svcs[] | . as $s | select(any($r.backends[]; .ns == $s.ns and .name == $s.name))] as $routed
     | $members[] | select(.labels[$r.label] == "true") | . as $w
     | select(any($routed[]; selects(.; $w)) | not)
     | {rule: $r.rule, key: ($w | mkey), where: ($w | mwhere),
        msg: "\($r.label | sub("^ingress.home.arpa/"; "")) but no Service selecting it backs an \($r.gw) HTTPRoute"}),
    ($routes[] | . as $r | $r.backends[] | . as $b | "\($b.ns)/\($b.name)" as $key
     | {rule: "I4", key: $key, where: "Service \($key)"} as $v
     | [$svcs[] | select(.ns == $b.ns and .name == $b.name)][0] as $s
     | if $s == null then $v + {msg: "backs an \($r.gw) HTTPRoute but is not in the render"}
       else [$members[] | select(selects($s; .))] as $hits
         | if ($hits | length) == 0 then $v + {msg: "backs an \($r.gw) HTTPRoute but selects no rendered pod"}
           else ($hits[] | select(.labels[$r.label] != "true")
                 | $v + {msg: "backs an \($r.gw) HTTPRoute but \(.kind) \(.ns)/\(.name) lacks \($r.label)"}) end
       end)
  ] as $viol
| [
    # L2.1 sanity: an empty or partial render must never pass.
    (select(($workloads | length) == 0) | err("L2.1"; "rendered stream has no workload")),
    (select(($backends | length) == 0) | err("L2.1"; "rendered stream has no envoy-external HTTPRoute backend")),
    (select(($pods | length) == 0) | err("L2.1"; "no rendered pod carries ingress.home.arpa/from-gateway-external")),
    (select(($proxies | length) == 0) | err("L2.1"; "rendered stream has no Gateway, so no proxy is checked")),
    (select(($ccnps | length) == 0) | err("L2.1"; "rendered stream has no CiliumClusterwideNetworkPolicy")),

    ($members[] | . as $m | .labels | keys[] | select(startswith("egress.home.arpa/to-"))
     | sub("^egress.home.arpa/"; "") as $n
     | select($m.labels["egress.home.arpa/\($n)"] != "listed")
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

    ($lists[] | if ((.sel.matchExpressions // []) | length) > 0
       then err("G0"; "CiliumNetworkPolicy \(.ns)/\(.name): a list-holding selector uses matchExpressions, which the guard cannot evaluate")
       else . as $l | select(any($members[]; selmatch({matchLabels: (($l.sel.matchLabels // {}) + {"k8s:io.kubernetes.pod.namespace": $l.ns})}; .)) | not)
         | err("G0"; "CiliumNetworkPolicy \(.ns)/\(.name): no rendered pod matches its selector") end),
    ($listed[] | "\(.m.kind) \(.m.ns)/\(.m.name)" as $w | .v as $v
     | if $v != null and (.g.ok | index($v)) == null
       then err(.g.rule; "\($w): \(.g.key) has value \(.v), allowed \(.g.ok | join(" or "))")
       elif (.by | length) > 0 and .v == null
       then err(.g.rule; "\($w): \(.by | join(", ")) holds a list without \(.g.key)")
       elif (.by | length) == 0 and .v == "listed"
       then err(.g.rule; "\($w): \(.g.key) is listed but no CiliumNetworkPolicy selecting it holds such a list")
       else empty end),

    ($objs[] | select(.kind == "CiliumNetworkPolicy") | "\(.metadata.namespace // "")/\(.metadata.name)" as $w
     | ([.spec // empty] + (.specs // []))[] | (.egress // [])[]
     | [(.toEntities // [])[] | select(IN("host", "kube-apiserver", "remote-node", "cluster", "all"))] as $hit
     | select(($hit | length) > 0)
     | err("N1"; "CiliumNetworkPolicy \($w): egress toEntities \($hit | join(", ")) reaches the node; grant it with a to-apiserver, to-kubelet, to-talos-api, to-node-dns or to-hubble label")),

    ($viol[] | . as $v | $ex[$v.key] as $e
     | if $e != null and (($e.rules // []) | index($v.rule)) != null
       then warn("EXEMPT"; "\($v.where): \($v.rule) exempted by \($v.key): \($e.reason)")
       else err($v.rule; "\($v.where): \($v.msg)") end),
    ($ex | to_entries[] | .key as $k | (.value.rules // [])[] | select(IN("I3", "I4")) | . as $rule
     | select(any($viol[]; .key == $k and .rule == $rule) | not)
     | err("STALE"; "exempt.\($k): nothing in the render violates \($rule), remove the exemption"))
  ] | unique_by(.text) as $out
| ($out[] | if .level == "error" then "  \u001b[31m✗\u001b[0m \(.text)" else "  \u001b[33m!\u001b[0m \(.text)" end),
  (if any($out[]; .level == "error") then "FAIL"
   else "  \u001b[32m✓\u001b[0m \($pods | length) rendered exposed pod(s) lack to-cluster/to-kubelet/to-talos-api and have an envoy-external route",
        "  \u001b[32m✓\u001b[0m \($proxies | length) gateway proxy pod(s) lack to-cluster/to-kubelet/to-talos-api",
        "  \u001b[32m✓\u001b[0m \([$routes[].backends[]] | length) gateway route backend(s) select only pods with their gateway label",
        "  \u001b[32m✓\u001b[0m \($svc | length) service label CCNP(s) match their consumers and callees",
        "  \u001b[32m✓\u001b[0m \([$listed[] | select(.v == "listed" and (.by | length) > 0)] | length) listed grant(s) match their labels" end)
' | {
    status=0
    while IFS= read -r line; do
        if [ "${line}" = FAIL ]; then status=1; else printf '%s\n' "${line}"; fi
    done
    exit "${status}"
}
