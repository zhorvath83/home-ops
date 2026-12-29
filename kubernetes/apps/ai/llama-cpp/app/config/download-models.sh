#!/bin/sh
# Downloads pinned GGUF files from HuggingFace into /models and verifies their sha256.
# Each line of /config/models.conf: <repo> <revision> <file> <sha256>
# <file> may sit in a repo sub-folder; it is stored flat as /models/<basename>, next to its split siblings.
set -eu

# Prune GGUFs no longer listed, so the PVC holds only the current candidates.
listed="$(awk '!/^#/ && NF { n = split($3, p, "/"); print p[n] }' /config/models.conf)"
for path in /models/*.gguf /models/*.gguf_file; do
  [ -e "${path}" ] || continue
  name="$(basename "${path}")"
  if ! echo "${listed}" | grep -qxF "${name}"; then
    echo ">> ${name}: no longer listed, removing"
    rm -f "${path}" "${path}.verified"
  fi
done

while read -r repo revision file sha256; do
  case "${repo}" in "" | "#"*) continue ;; esac
  name="$(basename "${file}")"
  target="/models/${name}"
  marker="${target}.verified"

  if [ -f "${marker}" ] && [ "$(cat "${marker}")" = "${sha256}" ]; then
    echo ">> ${name}: verified, skipping"
    continue
  fi

  # Same file name, different pin: never resume on top of the old bytes.
  if [ -f "${marker}" ]; then
    echo ">> ${name}: pin changed, discarding the old file"
    rm -f "${target}"
  fi

  echo ">> ${name}: downloading ${repo}@${revision}"
  rm -f "${marker}"
  # A resume of an already complete file can fail; the checksum below decides.
  curl --fail --location --retry 5 --retry-all-errors --continue-at - \
    --output "${target}" \
    "https://huggingface.co/${repo}/resolve/${revision}/${file}" ||
    echo ">> ${name}: download failed, verifying what is on disk"

  if ! echo "${sha256}  ${target}" | sha256sum -c -; then
    echo "error: ${name} sha256 mismatch, removing" >&2
    rm -f "${target}"
    exit 1
  fi
  echo "${sha256}" > "${marker}"
done < /config/models.conf
