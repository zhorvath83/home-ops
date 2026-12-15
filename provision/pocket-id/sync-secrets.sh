#!/usr/bin/env bash
# Push the non-null client secrets (client_secrets output JSON on stdin) into HomeOps/pocket-id-clients.
# An imported client has a null secret: it is skipped, but its 1Password field must already exist.
set -euo pipefail

vault=HomeOps
item=pocket-id-clients

secrets="$(cat)"
[ "$(jq 'length' <<<"${secrets}")" -gt 0 ] || { just log error "No clients in state - refusing to report success"; exit 1; }

# Every `op item` call gets a closed stdin: on a non-TTY stdin op reads it as a JSON item template.
# Create only on a confirmed absence: a transient `op` error must not mint a duplicate item.
items="$(op item list --vault "${vault}" --format json </dev/null)"
jq -e --arg t "${item}" 'any(.[]; .title == $t)' <<<"${items}" >/dev/null \
    || op item create --category "Secure Note" --title "${item}" --vault "${vault}" </dev/null >/dev/null

fields=()
while IFS= read -r app; do
    [ -n "${app}" ] || continue
    value="$(jq -er --arg k "${app}" '.[$k]' <<<"${secrets}")" || exit 1
    fields+=("${app}_client_secret[password]=${value}")
done < <(jq -r 'to_entries[] | select(.value != null) | .key' <<<"${secrets}")

if [ "${#fields[@]}" -gt 0 ]; then
    op item edit "${item}" --vault "${vault}" "${fields[@]}" </dev/null >/dev/null
fi

# Post-condition on labels only, never values: every client in state must have its field.
labels="$(op item get "${item}" --vault "${vault}" --format json </dev/null | jq -c '[.fields[].label]')"
missing="$(jq -r --argjson have "${labels}" \
    'keys[] | select((. + "_client_secret") as $l | $have | index($l) | not)' <<<"${secrets}")"
[ -z "${missing}" ] || { just log error "1Password is missing client secret fields" missing "$(paste -sd, - <<<"${missing}")"; exit 1; }

if [ "${#fields[@]}" -eq 0 ]; then
    just log info "Nothing to sync: no client in state has a readable secret, every 1Password field exists"
else
    just log info "Synced ${#fields[@]} client secrets to ${vault}/${item}"
fi
