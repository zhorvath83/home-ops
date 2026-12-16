#!/usr/bin/env bash
# Tests for verify-lock-checksums.sh against stubbed `curl`, `gpg` and `gpgv`: each case writes a lock
# file and registry fixtures, then asserts the exit code and the output.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
verify="${here}/../verify-lock-checksums.sh"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/lock-checksum-tests.XXXXXX")"
trap 'rm -rf "${scratch}"' EXIT

mkdir -p "${scratch}/bin"
cat >"${scratch}/bin/curl" <<'EOF'
#!/usr/bin/env bash
# curl stub: serves ${STUB}/<url with / replaced by _>; an absent fixture is an HTTP error.
url="${*: -1}"
f="${STUB}/$(tr '/:' '__' <<<"${url}")"
[ -e "${f}" ] || { echo "curl: (22) 404 for ${url}" >&2; exit 22; }
cat "${f}"
EOF
cat >"${scratch}/bin/gpg" <<'EOF'
#!/usr/bin/env bash
# gpg stub: --dearmor always succeeds.
exit 0
EOF
cat >"${scratch}/bin/gpgv" <<'EOF'
#!/usr/bin/env bash
# gpgv stub: fails when ${STUB}/bad-sig exists.
[ ! -e "${STUB}/bad-sig" ] || { echo "gpgv: BAD signature" >&2; exit 1; }
EOF
chmod +x "${scratch}/bin/curl" "${scratch}/bin/gpg" "${scratch}/bin/gpgv"

passed=0
failed=0

# fixture <dir> <host> <ns/type> <version> <sums line...>: registry metadata plus SHA256SUMS.
# KEYS=0 publishes the metadata without signing keys, as registry.opentofu.org does for some providers.
fixture() {
    local dir="$1" host="$2" addr="$3" ver="$4"
    shift 4
    local base="https://github.com/${addr}/releases/download/v${ver}/sums"
    jq -n --arg s "${base}" --argjson k "${KEYS:-1}" '{shasums_url: $s, shasums_signature_url: ($s + ".sig"),
        signing_keys: {gpg_public_keys: (if $k == 1 then [{ascii_armor: "KEY"}] else null end)}}' \
        >"${dir}/$(tr '/:' '__' <<<"https://${host}/v1/providers/${addr}/${ver}/download/linux/amd64")"
    printf '%s\n' "$@" >"${dir}/$(tr '/:' '__' <<<"${base}")"
    echo sig >"${dir}/$(tr '/:' '__' <<<"${base}.sig")"
}

# check <name> <expected exit> <output regex> <setup fn>
check() {
    local name="$1" want_rc="$2" want_re="$3" setup="$4"
    local dir="${scratch}/${name}" out rc
    mkdir -p "${dir}"
    "${setup}" "${dir}"
    set +e
    out="$(STUB="${dir}" PATH="${scratch}/bin:${PATH}" "${verify}" "${dir}/lock.hcl" 2>&1)"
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

lock() {
    local host="$1" addr="$2" ver="$3"
    shift 3
    printf 'provider "%s/%s" {\n  version = "%s"\n  hashes = [\n    "h1:abc=",\n' "${host}" "${addr}" "${ver}"
    for h in "$@"; do printf '    "zh:%s",\n' "${h}"; done
    printf '  ]\n}\n\n'
}

setupGood() {
    lock registry.opentofu.org acme/foo 1.2.0 aa11 bb22 >"$1/lock.hcl"
    fixture "$1" registry.opentofu.org acme/foo 1.2.0 "aa11  foo_1.2.0_linux_amd64.zip" "bb22  foo_1.2.0_darwin_arm64.zip" "cc33  foo_1.2.0_manifest.json"
}
setupTwoProviders() {
    { lock registry.opentofu.org acme/foo 1.2.0 aa11; lock registry.terraform.io acme/bar 0.3.0 dd44; } >"$1/lock.hcl"
    fixture "$1" registry.opentofu.org acme/foo 1.2.0 "aa11  foo_1.2.0_linux_amd64.zip"
    fixture "$1" registry.terraform.io acme/bar 0.3.0 "dd44  bar_0.3.0_linux_amd64.zip"
}
setupUnknownHash() {
    lock registry.opentofu.org acme/foo 1.2.0 aa11 ee55 >"$1/lock.hcl"
    fixture "$1" registry.opentofu.org acme/foo 1.2.0 "aa11  foo_1.2.0_linux_amd64.zip"
}
setupManifestHash() {
    lock registry.opentofu.org acme/foo 1.2.0 cc33 >"$1/lock.hcl"
    fixture "$1" registry.opentofu.org acme/foo 1.2.0 "aa11  foo_1.2.0_linux_amd64.zip" "cc33  foo_1.2.0_manifest.json"
}
setupBadSig() {
    setupGood "$1"
    touch "$1/bad-sig"
}
setupNoZh() {
    lock registry.opentofu.org acme/foo 1.2.0 >"$1/lock.hcl"
    fixture "$1" registry.opentofu.org acme/foo 1.2.0 "aa11  foo_1.2.0_linux_amd64.zip"
}
setupRegistryDown() {
    lock registry.opentofu.org acme/foo 1.2.0 aa11 >"$1/lock.hcl"
}
setupEmptyLock() {
    : >"$1/lock.hcl"
}
setupSecondFails() {
    { lock registry.opentofu.org acme/foo 1.2.0 aa11; lock registry.opentofu.org acme/bar 0.3.0 ff66; } >"$1/lock.hcl"
    fixture "$1" registry.opentofu.org acme/foo 1.2.0 "aa11  foo_1.2.0_linux_amd64.zip"
    fixture "$1" registry.opentofu.org acme/bar 0.3.0 "dd44  bar_0.3.0_linux_amd64.zip"
}
setupKeysFallback() {
    lock registry.opentofu.org acme/foo 1.2.0 aa11 >"$1/lock.hcl"
    KEYS=0 fixture "$1" registry.opentofu.org acme/foo 1.2.0 "aa11  foo_1.2.0_linux_amd64.zip"
    fixture "$1" registry.terraform.io acme/foo 1.2.0 "aa11  foo_1.2.0_linux_amd64.zip"
}
setupNoKeysAnywhere() {
    lock registry.opentofu.org acme/foo 1.2.0 aa11 >"$1/lock.hcl"
    KEYS=0 fixture "$1" registry.opentofu.org acme/foo 1.2.0 "aa11  foo_1.2.0_linux_amd64.zip"
    KEYS=0 fixture "$1" registry.terraform.io acme/foo 1.2.0 "aa11  foo_1.2.0_linux_amd64.zip"
}

echo "verify-lock-checksums"
check good-lock-verifies 0 'Verified 2 zh hashes of registry.opentofu.org/acme/foo 1.2.0' setupGood
check two-providers-both-checked 0 'acme/foo.*' setupTwoProviders
check two-providers-second-reported 0 'registry.terraform.io/acme/bar 0.3.0' setupTwoProviders
check unknown-hash-fails 1 'not in the signed SHA256SUMS.*ee55' setupUnknownHash
check signed-manifest-entry-accepted 0 'Verified 1 zh hashes' setupManifestHash
check bad-signature-fails 1 'Signature check failed for registry.opentofu.org/acme/foo 1.2.0' setupBadSig
check no-zh-hashes-fails 1 'No zh hashes for registry.opentofu.org/acme/foo' setupNoZh
check registry-error-fails 1 'Registry lookup failed for registry.opentofu.org/acme/foo 1.2.0' setupRegistryDown
check empty-lock-fails 1 'No providers in' setupEmptyLock
check any-failure-fails-run 1 'not in the signed SHA256SUMS.*ff66' setupSecondFails
check keys-fall-back-to-terraform-registry 0 'Verified 1 zh hashes of registry.opentofu.org/acme/foo 1.2.0' setupKeysFallback
check keys-fallback-reported 0 'signing keys of registry.opentofu.org/acme/foo 1.2.0 taken from registry.terraform.io' setupKeysFallback
check no-signing-keys-fails 1 'No signing keys for registry.opentofu.org/acme/foo 1.2.0' setupNoKeysAnywhere

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[ "${failed}" -eq 0 ]
