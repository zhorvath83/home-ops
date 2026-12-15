#!/usr/bin/env bash
# Tests for sync-secrets.sh against stubbed `op` and `just`: each case seeds the 1Password
# item, feeds a client_secrets map on stdin and asserts the exit code, the output and the op calls.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
sync="${here}/../sync-secrets.sh"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/pocket-id-sync-tests.XXXXXX")"
trap 'rm -rf "${scratch}"' EXIT

mkdir -p "${scratch}/bin"
cat >"${scratch}/bin/op" <<'EOF'
#!/usr/bin/env bash
# op stub: item state lives in ${OP_STUB}/labels (absent file = no item), every call is logged.
set -euo pipefail
printf '%s\n' "$*" >>"${OP_STUB}/calls"
[ ! -e "${OP_STUB}/fail-list" ] || [ "$1 $2" != "item list" ] || { echo "op: transient error" >&2; exit 1; }
case "$1 $2" in
    "item list")
        if [ -e "${OP_STUB}/labels" ]; then echo '[{"title":"pocket-id-clients"}]'; else echo '[]'; fi ;;
    "item create")
        : >"${OP_STUB}/labels" ;;
    "item edit")
        shift 5
        for f in "$@"; do printf '%s\n' "${f%%\[*}" >>"${OP_STUB}/labels"; done ;;
    "item get")
        jq -Rn '{fields: [inputs | select(length > 0) | {label: .}]}' <"${OP_STUB}/labels" ;;
    *)
        echo "op stub: unexpected call: $*" >&2; exit 2 ;;
esac
EOF
cat >"${scratch}/bin/just" <<'EOF'
#!/usr/bin/env bash
# just stub: `just log <lvl> <msg> [k v...]` prints one line.
shift
printf '%s\n' "$*"
EOF
chmod +x "${scratch}/bin/op" "${scratch}/bin/just"

passed=0
failed=0

# check <name> <seed labels, comma-separated or "absent"> <secrets json> <expected exit> <output regex> <calls check>
check() {
    local name="$1" seed="$2" secrets="$3" want_rc="$4" want_re="$5" calls_check="$6"
    local dir="${scratch}/${name}" out rc
    mkdir -p "${dir}"
    case "${seed}" in
        absent) ;;
        fail-list) touch "${dir}/fail-list" ;;
        *) tr ',' '\n' <<<"${seed}" >"${dir}/labels" ;;
    esac
    : >"${dir}/calls"
    set +e
    out="$(printf '%s' "${secrets}" | OP_STUB="${dir}" PATH="${scratch}/bin:${PATH}" "${sync}" 2>&1)"
    rc=$?
    set -e
    if [ "${rc}" -eq "${want_rc}" ] && grep -qE -- "${want_re}" <<<"${out}" && (cd "${dir}" && eval "${calls_check}"); then
        passed=$((passed + 1))
        printf '  ok   %s\n' "${name}"
    else
        failed=$((failed + 1))
        printf '  FAIL %s (rc=%s, want %s, pattern %s)\n%s\ncalls:\n%s\n' "${name}" "${rc}" "${want_rc}" "${want_re}" "${out}" "$(cat "${dir}/calls")" | sed 's/^/       /'
    fi
}

echo "sync-secrets"
check all-null-labels-present 'a_client_secret,b_client_secret' '{"a":null,"b":null}' 0 \
    'Nothing to sync' '! grep -q "^item edit" calls'
check mixed-syncs-only-non-null 'a_client_secret,b_client_secret' '{"a":"s3cret","b":null}' 0 \
    'Synced 1 client secrets' 'grep -q "^item edit .* a_client_secret\[password\]=s3cret$" calls && ! grep -q "b_client_secret\[password\]" calls'
check null-secret-label-missing 'a_client_secret' '{"a":null,"b":null}' 1 \
    'missing client secret fields.*b' 'true'
check new-item-created-then-synced absent '{"a":"s3cret"}' 0 \
    'Synced 1 client secrets' 'grep -q "^item create" calls && grep -q "^item edit" calls'
check new-item-all-null absent '{"a":null}' 1 \
    'missing client secret fields.*a' 'grep -q "^item create" calls'
check no-clients-in-state 'a_client_secret' '{}' 1 \
    'No clients in state' '! grep -q "^item edit" calls'
check list-failure-creates-nothing fail-list '{"a":"s3cret"}' 1 \
    'transient error' '! grep -q "^item create" calls && ! grep -q "^item edit" calls'
# shellcheck disable=SC2016 # ${out} is expanded later, by the eval in check()
check secret-value-never-printed 'a_client_secret' '{"a":"s3cret"}' 0 \
    'Synced 1' '! grep -q s3cret <<<"${out}"'

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[ "${failed}" -eq 0 ]
