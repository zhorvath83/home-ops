#!/usr/bin/env bash
# Sourced by mise ([env] _.source): exports the personal Claude subscription token from the
# macOS keychain when present; elsewhere (CI, other machines) it exports nothing.

if command -v security >/dev/null 2>&1 \
  && token="$(security find-generic-password -a "$USER" -s claude-oauth-private -w 2>/dev/null)" \
  && [[ -n "$token" ]]; then
  export CLAUDE_CODE_OAUTH_TOKEN="$token"
fi
unset token
