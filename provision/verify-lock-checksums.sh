#!/usr/bin/env bash
# Check every zh: hash in the given .terraform.lock.hcl files against the provider's signed
# SHA256SUMS, fetched via the registry named in the lock address (HCSEC-2026-64 supply-chain check).
set -euo pipefail

[ "$#" -gt 0 ] || { echo "usage: $0 <lock file>..." >&2; exit 2; }

gnupg="$(mktemp -d "${TMPDIR:-/tmp}/lock-checksums.XXXXXX")"
trap 'rm -rf "${gnupg}"' EXIT
fetch() { curl -fsSL --retry 3 "$1"; }

# verifyProvider <host/ns/type> <version> <zh hash...>: 0 when every hash is a signed zip checksum.
verifyProvider() {
    local addr="$1" version="$2" host="${1%%/*}" meta keys sums sig keyring hash missing=()
    shift 2
    [ "$#" -gt 0 ] || { echo "No zh hashes for ${addr} ${version}" >&2; return 1; }
    meta="$(fetch "https://${host}/v1/providers/${addr#*/}/${version}/download/linux/amd64")" \
        || { echo "Registry lookup failed for ${addr} ${version}" >&2; return 1; }
    keys="$(jq -r '.signing_keys.gpg_public_keys // [] | .[].ascii_armor' <<<"${meta}")"
    # registry.opentofu.org lacks the author key of some providers; the same release is signed for registry.terraform.io.
    if [ -z "${keys}" ] && [ "${host}" != registry.terraform.io ]; then
        keys="$(fetch "https://registry.terraform.io/v1/providers/${addr#*/}/${version}/download/linux/amd64" \
            | jq -r '.signing_keys.gpg_public_keys // [] | .[].ascii_armor')" || keys=""
        [ -z "${keys}" ] || echo "Note: signing keys of ${addr} ${version} taken from registry.terraform.io"
    fi
    [ -n "${keys}" ] || { echo "No signing keys for ${addr} ${version}" >&2; return 1; }
    sums="${gnupg}/sums" sig="${gnupg}/sums.sig" keyring="${gnupg}/keyring.gpg"
    if ! { fetch "$(jq -r '.shasums_url' <<<"${meta}")" >"${sums}" \
        && fetch "$(jq -r '.shasums_signature_url' <<<"${meta}")" >"${sig}"; }; then
        echo "SHA256SUMS download failed for ${addr} ${version}" >&2
        return 1
    fi
    # gpgv against a dearmored keyring: no gpg-agent and no trust database involved.
    if ! { gpg --batch --yes --dearmor --output "${keyring}" <<<"${keys}" 2>/dev/null \
        && gpgv --keyring "${keyring}" "${sig}" "${sums}" >/dev/null 2>&1; }; then
        echo "Signature check failed for ${addr} ${version}" >&2
        return 1
    fi
    for hash in "$@"; do
        awk -v h="${hash}" '$1 == h { found = 1 } END { exit !found }' "${sums}" \
            || missing+=("${hash}")
    done
    [ "${#missing[@]}" -eq 0 ] \
        || { echo "Lock hashes of ${addr} ${version} not in the signed SHA256SUMS: ${missing[*]}" >&2; return 1; }
    echo "Verified $# zh hashes of ${addr} ${version}"
}

rc=0
for lock in "$@"; do
    # One line per provider block: <address> <version> <zh hash...>
    providers="$(awk '
        /^provider "/ { if (addr != "") print addr, ver, zh; addr = $2; gsub(/"/, "", addr); ver = ""; zh = "" }
        /^  version *=/ { ver = $3; gsub(/"/, "", ver) }
        /"zh:/ { h = $1; gsub(/[",]|zh:/, "", h); zh = zh " " h }
        END { if (addr != "") print addr, ver, zh }' "${lock}")"
    [ -n "${providers}" ] || { echo "No providers in ${lock}" >&2; rc=1; continue; }
    while read -r addr version hashes; do
        # shellcheck disable=SC2086 # the hashes are split on purpose
        verifyProvider "${addr}" "${version}" ${hashes} || rc=1
    done <<<"${providers}"
done
exit "${rc}"
