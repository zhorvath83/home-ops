#!/usr/bin/env bash
# Fixture tests for lint.sh (L1) and lint-rendered.sh (L2): each case mutates a copy of
# fixtures/base and asserts the exit code plus the rule tag in the output.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
base="${here}/fixtures/base"
lint="${here}/../lint.sh"
lint_rendered="${here}/../lint-rendered.sh"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/netpol-guard-tests.XXXXXX")"
trap 'rm -rf "${scratch}"' EXIT

passed=0
failed=0

# check <name> <layer: l1|l2> <expected exit> <expected output regex> <mutation script>
check() {
    local name="$1" layer="$2" want_rc="$3" want_re="$4" mutation="$5"
    local dir="${scratch}/${name}" out rc
    cp -R "${base}" "${dir}"
    (cd "${dir}" && eval "${mutation}")
    set +e
    if [ "${layer}" = l1 ]; then
        out="$(REPO_ROOT="${dir}" EXEMPTIONS="${dir}/exemptions.yaml" "${lint}" 2>&1)"
    else
        out="$(EXEMPTIONS="${dir}/exemptions.yaml" "${lint_rendered}" "${dir}/rendered.json" 2>&1)"
    fi
    rc=$?
    set -e
    if [ "${rc}" -eq "${want_rc}" ] && grep -qE -- "${want_re}" <<<"${out}"; then
        passed=$((passed + 1))
        printf '  ok   %s\n' "${name}"
    else
        failed=$((failed + 1))
        printf '  FAIL %s (rc=%s, want %s, pattern %s)\n%s\n' "${name}" "${rc}" "${want_rc}" "${want_re}" "${out}" | sed 's/^/       /'
    fi
}

exposed_hr=kubernetes/apps/web/exposed/app/helmrelease.yaml
sibling_hr=kubernetes/apps/web/sibling/app/helmrelease.yaml
sibling_rt=kubernetes/apps/web/sibling/app/httproute.yaml
internal_hr=kubernetes/apps/web/internal/app/helmrelease.yaml
ext_label='ingress.home.arpa/from-gateway-external'
cluster_label='egress.home.arpa/to-cluster'
exempt_i1='yq -i ".exempt[\"web/exposed\"] = {\"rules\": [\"I1\"], \"reason\": \"r\", \"control\": \"c\"}" exemptions.yaml'
add_i1="yq -i '.spec.values.defaultPodOptions.labels[\"${cluster_label}\"] = \"true\"' ${exposed_hr}"
# A rendered workload outside app-template: a raw Deployment with its own Service.
raw_deploy() { # labels-json
    jq --argjson l "$1" '. + [
      {kind: "Deployment", metadata: {name: "raw", namespace: "web"},
       spec: {template: {metadata: {labels: ({"app": "raw"} + $l)}}}},
      {kind: "Service", metadata: {name: "raw", namespace: "web"}, spec: {selector: {"app": "raw"}}}]' rendered.json >r && mv r rendered.json
}
export -f raw_deploy

echo "L1 - static"
check clean l1 0 '2 exposed pod' ':'
check i1-default-labels l1 1 '\[I1\].*exposed/app/helmrelease.yaml' "${add_i1}"
check i1-controller-labels l1 1 '\[I1\].*sibling.*controller sibling' "yq -i '.spec.values.controllers.sibling.pod.labels[\"${cluster_label}\"] = \"true\"' ${sibling_hr}"
check i1-labels-merge l1 1 '\[I1\].*sibling.*controller sibling' "yq -i '.spec.values.defaultPodOptions.labels = {\"${cluster_label}\": \"true\"}' ${sibling_hr}"
check i1-kubelet l1 1 '\[I1\].*exposed/app/helmrelease.yaml.*with to-kubelet' "yq -i '.spec.values.defaultPodOptions.labels[\"egress.home.arpa/to-kubelet\"] = \"true\"' ${exposed_hr}"
check i1-talos-api l1 1 '\[I1\].*sibling.*with to-cluster, to-talos-api' "yq -i '.spec.values.controllers.sibling.pod.labels[\"${cluster_label}\"] = \"true\" | .spec.values.controllers.sibling.pod.labels[\"egress.home.arpa/to-talos-api\"] = \"true\"' ${sibling_hr}"
check i1-controller-only-exposed l1 1 '\[I1\].*controller worker' "yq -i '.spec.values.controllers.worker.pod.labels = {\"${ext_label}\": \"true\", \"${cluster_label}\": \"true\"}' ${sibling_hr}"
check i2-route-internal l1 1 '\[I2\].*exposed/app/helmrelease.yaml' "yq -i '.spec.values.route.app.parentRefs[0].name = \"envoy-internal\"' ${exposed_hr}"
check i2-sibling-route-internal l1 1 '\[I2\].*sibling' "yq -i '.spec.parentRefs[0].name = \"envoy-internal\"' ${sibling_rt}"
check i2-no-route-anywhere l1 1 '\[I2\].*internal' "yq -i '.spec.values.defaultPodOptions.labels[\"${ext_label}\"] = \"true\"' ${internal_hr}"
check label-not-true l1 0 '1 exposed pod' "yq -i '.spec.values.defaultPodOptions.labels[\"${ext_label}\"] = \"false\"' ${exposed_hr}"
check exempted l1 0 '\[EXEMPT\].*I1 exempted by web/exposed' "${add_i1} && ${exempt_i1}"
check exempt-wrong-rule l1 1 '\[I1\]' "${add_i1} && yq -i '.exempt[\"web/exposed\"] = {\"rules\": [\"I2\"], \"reason\": \"r\", \"control\": \"c\"}' exemptions.yaml"
check exempt-stale l1 1 '\[STALE\].*web/exposed' "${exempt_i1}"
check exempt-no-reason l1 1 '\[REG\].*web/exposed.*reason' "${add_i1} && ${exempt_i1} && yq -i 'del(.exempt[\"web/exposed\"].reason)' exemptions.yaml"
check exempt-no-control l1 1 '\[REG\].*web/exposed.*control' "${add_i1} && ${exempt_i1} && yq -i '.exempt[\"web/exposed\"].control = \"\"' exemptions.yaml"
check exempt-bad-rule l1 1 '\[REG\].*rules' "${add_i1} && ${exempt_i1} && yq -i '.exempt[\"web/exposed\"].rules += [\"I9\"]' exemptions.yaml"
check exempt-bad-key l1 1 '\[REG\].*key exposed' "yq -i '.exempt.exposed = {\"rules\": [\"I1\"], \"reason\": \"r\", \"control\": \"c\"}' exemptions.yaml"
check temporary-no-tracking l1 1 '\[REG\].*tracking' "${add_i1} && ${exempt_i1} && yq -i '.exempt[\"web/exposed\"].temporary = true' exemptions.yaml"
check temporary-warns l1 0 '\[TEMP\].*web/exposed' "${add_i1} && ${exempt_i1} && yq -i '.exempt[\"web/exposed\"].temporary = true | .exempt[\"web/exposed\"].tracking = \"docs/roadmap/x\"' exemptions.yaml"
check parse-error l1 1 '\[PARSE\]' "printf 'a: [\\n' > kubernetes/apps/web/exposed/app/broken.yaml"

echo "L2 - rendered"
check rendered-clean l2 0 '2 rendered exposed pod' ':'
check rendered-empty l2 1 '\[L2\.1\]' "echo '[]' > rendered.json"
check rendered-no-exposed l2 1 '\[L2\.1\].*no rendered pod' "jq 'map(if .kind == \"Deployment\" then .spec.template.metadata.labels |= del(.[\"${ext_label}\"]) else . end)' rendered.json >r && mv r rendered.json"
check rendered-raw-i1 l2 1 '\[I1\].*Deployment web/raw' "raw_deploy '{\"${ext_label}\": \"true\", \"${cluster_label}\": \"true\"}' && jq '(.[] | select(.kind == \"HTTPRoute\" and .metadata.name == \"exposed\") | .spec.rules[0].backendRefs) += [{\"name\": \"raw\", \"port\": 80}]' rendered.json >r && mv r rendered.json"
check rendered-raw-i1-node l2 1 '\[I1\].*Deployment web/raw.*with to-kubelet, to-talos-api' "raw_deploy '{\"${ext_label}\": \"true\", \"egress.home.arpa/to-kubelet\": \"true\", \"egress.home.arpa/to-talos-api\": \"true\"}' && jq '(.[] | select(.kind == \"HTTPRoute\" and .metadata.name == \"exposed\") | .spec.rules[0].backendRefs) += [{\"name\": \"raw\", \"port\": 80}]' rendered.json >r && mv r rendered.json"
check rendered-raw-i2 l2 1 '\[I2\].*Deployment web/raw' "raw_deploy '{\"${ext_label}\": \"true\"}'"
check rendered-cronjob-i1 l2 1 '\[I1\].*CronJob web/job' "jq '. + [{kind: \"CronJob\", metadata: {name: \"job\", namespace: \"web\"}, spec: {jobTemplate: {spec: {template: {metadata: {labels: {\"${ext_label}\": \"true\", \"${cluster_label}\": \"true\"}}}}}}}]' rendered.json >r && mv r rendered.json"
check rendered-route-internal l2 1 '\[I2\].*web/exposed' "jq '(.[] | select(.kind == \"HTTPRoute\" and .metadata.name == \"exposed\") | .spec.parentRefs[0].name) = \"envoy-internal\"' rendered.json >r && mv r rendered.json"
check rendered-selector-miss l2 1 '\[I2\].*web/sibling' "jq '(.[] | select(.kind == \"Service\" and .metadata.name == \"sibling\") | .spec.selector[\"app.kubernetes.io/controller\"]) = \"worker\"' rendered.json >r && mv r rendered.json"
check rendered-backend-other-ns l2 1 '\[I2\].*web/exposed' "jq '(.[] | select(.kind == \"HTTPRoute\" and .metadata.name == \"exposed\") | .spec.rules[0].backendRefs[0].namespace) = \"other\"' rendered.json >r && mv r rendered.json"
check rendered-exempted l2 0 '\[EXEMPT\].*web/exposed' "jq 'map(if .kind == \"Deployment\" and .metadata.name == \"exposed\" then .spec.template.metadata.labels[\"${cluster_label}\"] = \"true\" else . end)' rendered.json >r && mv r rendered.json && ${exempt_i1}"

echo "L2 - service labels"
# jq filter over rendered.json, applied in place.
mut() { jq "$1" rendered.json >r && mv r rendered.json; }
export -f mut
fc='ingress.home.arpa/from-consumers'
check svc-clean l2 0 '6 service label CCNP' ':'
check svc-no-ccnp-for-label l2 1 '\[S1\].*Deployment web/internal.*to-nope' "mut '(.[] | select(.metadata.name == \"internal\" and .kind == \"Deployment\") | .spec.template.metadata.labels[\"egress.home.arpa/to-nope\"]) = \"true\"'"
check svc-ccnp-removed l2 1 '\[S1\].*web/sibling-worker.*to-llama-cpp' "mut 'map(select(.metadata.name != \"to-llama-cpp\"))'"
check svc-callee-deploy-no-label l2 1 '\[S2\].*to-llama-cpp.*Deployment ai/llama-cpp' "mut '(.[] | select(.metadata.name == \"llama-cpp\") | .spec.template.metadata.labels) |= del(.[\"${fc}\"])'"
check svc-callee-cnpg-no-label l2 1 '\[S2\].*to-postgres.*Cluster database/postgres' "mut '(.[] | select(.kind == \"Cluster\") | .spec.inheritedMetadata.labels) |= del(.[\"${fc}\"])'"
check svc-callee-missing l2 1 '\[S2\].*to-postgres.*no rendered pod' "mut 'map(select(.kind != \"Cluster\"))'"
check svc-callee-other-ns l2 1 '\[S2\].*to-llama-cpp.*no rendered pod' "mut '(.[] | select(.metadata.name == \"llama-cpp\") | .metadata.namespace) = \"other\"'"
check svc-selector-expressions l2 1 '\[S2\].*to-postgres.*matchExpressions' "mut '(.[] | select(.metadata.name == \"to-postgres\") | .specs[1].endpointSelector.matchExpressions) = [{key: \"x\", operator: \"Exists\"}]'"
check svc-unused l2 0 '\[S3\].*to-postgres' "mut '(.[] | select(.metadata.name == \"internal\" and .kind == \"Deployment\") | .spec.template.metadata.labels) |= del(.[\"egress.home.arpa/to-postgres\"])'"
check svc-orphan-from-consumers l2 0 '\[S4\].*Deployment web/exposed' "mut '(.[] | select(.metadata.name == \"exposed\" and .kind == \"Deployment\") | .spec.template.metadata.labels[\"${fc}\"]) = \"true\"'"
check svc-callee-dragonfly-no-label l2 1 '\[S2\].*to-dragonfly.*Dragonfly database/dragonfly' "mut '(.[] | select(.kind == \"Dragonfly\") | .spec.podMetadata.labels) |= del(.[\"${fc}\"])'"
check svc-callee-dragonfly-legacy-labels l2 0 '6 service label CCNP' "mut '(.[] | select(.kind == \"Dragonfly\") | .spec) |= (del(.podMetadata) + {labels: {\"${fc}\": \"true\"}})'"
check svc-callee-alertmanager-no-label l2 1 '\[S2\].*to-alertmanager.*Alertmanager observability/kube-prometheus-stack' "mut '(.[] | select(.kind == \"Alertmanager\") | .spec.podMetadata.labels) |= del(.[\"${fc}\"])'"
check svc-callee-alertmanager-other-instance l2 1 '\[S2\].*to-alertmanager.*no rendered pod' "mut '(.[] | select(.kind == \"Alertmanager\") | .metadata.name) = \"other\"'"
check svc-callee-grafana-no-label l2 1 '\[S2\].*to-grafana.*Grafana observability/grafana' "mut '(.[] | select(.kind == \"Grafana\") | .spec.deployment.spec.template.metadata.labels) |= del(.[\"${fc}\"])'"
check svc-grafana-consumer-label l2 1 '\[S1\].*Grafana observability/grafana.*to-nope' "mut '(.[] | select(.kind == \"Grafana\") | .spec.deployment.spec.template.metadata.labels[\"egress.home.arpa/to-nope\"]) = \"true\"'"
check svc-callee-prometheus-no-label l2 1 '\[S2\].*to-prometheus.*Prometheus observability/kube-prometheus-stack' "mut '(.[] | select(.kind == \"Prometheus\") | .spec.podMetadata.labels) |= del(.[\"${fc}\"])'"
check svc-callee-prometheus-other-instance l2 1 '\[S2\].*to-prometheus.*no rendered pod' "mut '(.[] | select(.kind == \"Prometheus\") | .metadata.name) = \"other\"'"
check svc-name-not-callee l2 1 '\[S5\].*to-db.*to-postgres' "mut '(.[] | select(.metadata.name == \"to-postgres\") | .metadata.name) = \"to-db\" | (.[] | select(.metadata.name == \"internal\" and .kind == \"Deployment\") | .spec.template.metadata.labels) |= (del(.[\"egress.home.arpa/to-postgres\"]) + {\"egress.home.arpa/to-db\": \"true\"})'"
check svc-name-instance l2 0 '6 service label CCNP' "mut '(.[] | select(.metadata.name == \"to-alertmanager\") | .metadata.name) = \"to-kube-prometheus-stack\" | (.[] | select(.metadata.name == \"to-kube-prometheus-stack\") | .specs[0].endpointSelector.matchLabels) = {\"egress.home.arpa/to-kube-prometheus-stack\": \"true\"} | (.[] | select(.metadata.name == \"to-kube-prometheus-stack\") | .specs[1].ingress[0].fromEndpoints[0].matchLabels) = {\"egress.home.arpa/to-kube-prometheus-stack\": \"true\"} | (.[] | select(.metadata.name == \"sibling-worker\") | .spec.template.metadata.labels) |= (del(.[\"egress.home.arpa/to-alertmanager\"]) + {\"egress.home.arpa/to-kube-prometheus-stack\": \"true\"})'"
check svc-name-unnamed-callee l2 1 '\[S5\].*to-llama-cpp.*names no app' "mut '(.[] | select(.metadata.name == \"to-llama-cpp\") | .specs[1].endpointSelector.matchLabels) |= del(.[\"app.kubernetes.io/name\"])'"
check svc-no-ccnp-rendered l2 1 '\[L2\.1\].*CiliumClusterwideNetworkPolicy' "mut 'map(select(.kind != \"CiliumClusterwideNetworkPolicy\"))'"

echo "L2 - listed grants"
internal_labels='(.[] | select(.kind == "Deployment" and .metadata.name == "internal") | .spec.template.metadata.labels)'
internal_cnp='(.[] | select(.kind == "CiliumNetworkPolicy" and .metadata.name == "internal") | .spec)'
envoy_pod_labels='(.[] | select(.kind == "EnvoyProxy") | .spec.provider.kubernetes.envoyDeployment.pod.labels)'
check listed-clean l2 0 '3 listed grant' ':'
check listed-lan-needs-no-ccnp l2 0 '6 service label CCNP' ':'
check listed-internet-hidden l2 1 '\[G1\].*Deployment web/internal.*without egress.home.arpa/to-internet' "mut '${internal_labels} |= del(.[\"egress.home.arpa/to-internet\"])'"
check listed-internet-open-covers l2 0 '2 listed grant' "mut '${internal_labels}[\"egress.home.arpa/to-internet\"] = \"open\" | . + [{kind: \"CiliumClusterwideNetworkPolicy\", metadata: {name: \"to-internet\"}, spec: {endpointSelector: {matchLabels: {\"egress.home.arpa/to-internet\": \"open\"}}}}]'"
check listed-internet-no-list l2 1 '\[G1\].*Deployment web/internal.*listed but no' "mut '${internal_cnp}.egress |= map(select(.toFQDNs | not))'"
check listed-internet-public-cidr l2 0 '3 listed grant' "mut '${internal_cnp}.egress[0] = {toCIDRSet: [{cidr: \"0.0.0.0/0\", except: [\"10.0.0.0/8\"]}]}'"
check listed-internet-bad-value l2 1 '\[G1\].*Deployment web/internal.*value true' "mut '${internal_labels}[\"egress.home.arpa/to-internet\"] = \"true\"'"
check listed-lan-hidden l2 1 '\[G2\].*Deployment web/internal.*without egress.home.arpa/to-lan' "mut '${internal_labels} |= del(.[\"egress.home.arpa/to-lan\"])'"
check listed-lan-no-list l2 1 '\[G2\].*Deployment web/internal.*listed but no' "mut '${internal_cnp}.egress |= map(select(.toCIDR | not))'"
check listed-lan-bad-value l2 1 '\[G2\].*Deployment web/internal.*value open' "mut '${internal_labels}[\"egress.home.arpa/to-lan\"] = \"open\"'"
check listed-envoy-hidden l2 1 '\[G3\].*Gateway networking/envoy-internal.*without ingress.home.arpa/from-lan' "mut '${envoy_pod_labels} = {}'"
check listed-envoy-gateway-ref l2 0 '3 listed grant' "mut '(.[] | select(.kind == \"Gateway\") | .spec.infrastructure) = {parametersRef: {group: \"gateway.envoyproxy.io\", kind: \"EnvoyProxy\", name: \"envoy-internal\"}} | (.[] | select(.kind == \"GatewayClass\") | .spec) |= del(.parametersRef)'"
check listed-from-lan-no-list l2 1 '\[G3\].*Deployment web/internal.*listed but no' "mut '${internal_labels}[\"ingress.home.arpa/from-lan\"] = \"listed\"'"
check listed-cnp-unmatched l2 1 '\[G0\].*web/internal.*no rendered pod' "mut '${internal_cnp}.endpointSelector.matchLabels[\"app.kubernetes.io/name\"] = \"nope\"'"
check listed-cnp-expressions l2 1 '\[G0\].*web/internal.*matchExpressions' "mut '${internal_cnp}.endpointSelector.matchExpressions = [{key: \"x\", operator: \"Exists\"}]'"

echo "L2 - node grants"
check node-entity-apiserver l2 1 '\[N1\].*web/internal.*kube-apiserver' "mut '${internal_cnp}.egress += [{toEntities: [\"kube-apiserver\"], toPorts: [{ports: [{port: \"6443\", protocol: \"TCP\"}]}]}]'"
check node-entity-host-cluster l2 1 '\[N1\].*web/internal.*host, cluster' "mut '${internal_cnp}.egress += [{toEntities: [\"host\", \"world\", \"cluster\"]}]'"
check node-entity-world-ok l2 0 '3 listed grant' "mut '${internal_cnp}.egress += [{toEntities: [\"world\"]}]'"

echo "L2 - gateway labels"
int_label='ingress.home.arpa/from-gateway-internal'
ghost_route="mut '. + [{kind: \"HTTPRoute\", metadata: {name: \"ghost\", namespace: \"web\"}, spec: {parentRefs: [{name: \"envoy-internal\"}], rules: [{backendRefs: [{name: \"ghost\", port: 80}]}]}}]'"
exempt_i4='yq -i ".exempt[\"web/ghost\"] = {\"rules\": [\"I4\"], \"reason\": \"r\", \"control\": \"c\"}" exemptions.yaml'
grafana_ext="mut '(.[] | select(.kind == \"Grafana\") | .spec.deployment.spec.template.metadata.labels[\"${ext_label}\"]) = \"true\"'"
check gw-i3-deployment l2 1 '\[I3\].*Deployment web/raw' "raw_deploy '{\"${int_label}\": \"true\"}'"
check gw-i3-alertmanager l2 1 '\[I3\].*Alertmanager observability/kube-prometheus-stack' "mut '(.[] | select(.kind == \"Alertmanager\") | .spec.podMetadata.labels[\"${int_label}\"]) = \"true\"'"
check gw-i2-grafana l2 1 '\[I2\].*Grafana observability/grafana' "${grafana_ext}"
check gw-grafana-operator-service l2 0 '3 rendered exposed pod' "${grafana_ext} && mut '. + [{kind: \"HTTPRoute\", metadata: {name: \"grafana\", namespace: \"observability\"}, spec: {parentRefs: [{name: \"envoy-external\"}], rules: [{backendRefs: [{name: \"grafana-service\", port: 3000}]}]}}]'"
check gw-i4-unlabelled l2 1 '\[I4\].*Service web/internal.*Deployment web/internal lacks ingress.home.arpa/from-gateway-internal' "mut '(.[] | select(.kind == \"Deployment\" and .metadata.name == \"internal\") | .spec.template.metadata.labels) |= del(.[\"${int_label}\"])'"
check gw-i4-not-rendered l2 1 '\[I4\].*Service web/ghost.*not in the render' "${ghost_route}"
check gw-i4-no-pod l2 1 '\[I4\].*Service web/ghost.*selects no rendered pod' "${ghost_route} && mut '. + [{kind: \"Service\", metadata: {name: \"ghost\", namespace: \"web\"}, spec: {selector: {app: \"ghost\"}}}]'"
check gw-i4-exempted l2 0 '\[EXEMPT\].*I4 exempted by web/ghost' "${ghost_route} && ${exempt_i4}"
check gw-i4-stale l2 1 '\[STALE\].*web/ghost' "${exempt_i4}"
check gw-i4-exemption-l1 l1 0 '2 exposed pod' "${exempt_i4}"

echo "L2 - gateway proxies"
check proxy-clean l2 0 '1 gateway proxy pod' ':'
check proxy-i1-cluster l2 1 '\[I1\].*Gateway networking/envoy-internal.*with to-cluster' "mut '${envoy_pod_labels}[\"${cluster_label}\"] = \"true\"'"
check proxy-i1-node l2 1 '\[I1\].*Gateway networking/envoy-internal.*with to-kubelet, to-talos-api' "mut '${envoy_pod_labels} += {\"egress.home.arpa/to-kubelet\": \"true\", \"egress.home.arpa/to-talos-api\": \"true\"}'"
check proxy-none l2 1 '\[L2\.1\].*no Gateway' "mut 'map(select(.kind != \"Gateway\"))'"

echo "L2 - volsync movers"
mover_labels() { # kind name
    printf '(.[] | select(.kind == "%s" and .metadata.name == "%s") | .spec%s.moverPodLabels)' "$1" "$2" \
        "$([ "$1" = KopiaMaintenance ] || printf '.kopia')"
}
rs_labels="$(mover_labels ReplicationSource internal)"
rd_labels="$(mover_labels ReplicationDestination internal-bootstrap)"
km_labels="$(mover_labels KopiaMaintenance kopia-daily-maintenance)"
mover_cnp="mut '. + [{kind: \"CiliumNetworkPolicy\", metadata: {name: \"movers\", namespace: \"web\"}, spec: {endpointSelector: {matchLabels: {\"app.kubernetes.io/created-by\": \"volsync\"}}, egress: [{toFQDNs: [{matchName: \"s3.example.com\"}]}]}}]'"
check mover-clean l2 0 '3 listed grant' ':'
check mover-rs-unknown-label l2 1 '\[S1\].*ReplicationSource web/internal.*to-nope' "mut '${rs_labels}[\"egress.home.arpa/to-nope\"] = \"true\"'"
check mover-rd-unknown-label l2 1 '\[S1\].*ReplicationDestination web/internal-bootstrap.*to-nope' "mut '${rd_labels}[\"egress.home.arpa/to-nope\"] = \"true\"'"
check mover-no-to-s3-ccnp l2 1 '\[S1\].*KopiaMaintenance volsync-system/kopia-daily-maintenance.*to-s3' "mut 'map(select(.metadata.name != \"to-s3\"))'"
check mover-listed-without-list l2 1 '\[G1\].*KopiaMaintenance volsync-system/kopia-daily-maintenance.*listed but no' "mut '${km_labels}[\"egress.home.arpa/to-internet\"] = \"listed\"'"
check mover-cnp-list-needs-label l2 1 '\[G1\].*ReplicationSource web/internal.*without egress.home.arpa/to-internet' "${mover_cnp}"
check mover-cnp-list-with-label l2 0 '5 listed grant' "${mover_cnp} && mut '${rs_labels}[\"egress.home.arpa/to-internet\"] = \"listed\" | ${rd_labels}[\"egress.home.arpa/to-internet\"] = \"listed\"'"

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[ "${failed}" -eq 0 ]
