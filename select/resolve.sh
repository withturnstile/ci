#!/usr/bin/env bash
# Picks the plugin version for this run: the version input if set, else the version Turnstile Select's
# server has for this repository's release channel, else the version built into this action.
set -euo pipefail

client="${INPUT_CLIENT:-js}"
api="${INPUT_API:-https://select.withturnstile.com}"
pinned="${INPUT_VERSION:-}"
case "$client" in
  js) builtin="${BUILTIN_JS:?}" ;;
  py) builtin="${BUILTIN_PY:?}" ;;
  *) echo "::error::client must be js or py, not '$client'"; exit 1 ;;
esac
pattern='^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}(-?[0-9A-Za-z][0-9A-Za-z.]{0,31})?$'

field() {
  sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p"
}

ask_server() {
  if [ -z "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ] || [ -z "${ACTIONS_ID_TOKEN_REQUEST_TOKEN:-}" ]; then
    echo "no GitHub Actions OIDC token (add 'permissions: id-token: write'; fork PRs never get one)" >&2
    return 1
  fi
  local sep='&' token answer
  case "$ACTIONS_ID_TOKEN_REQUEST_URL" in *\?*) ;; *) sep='?' ;; esac
  token="$(curl -fsS --max-time 10 -H "Authorization: Bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" "${ACTIONS_ID_TOKEN_REQUEST_URL}${sep}audience=turnstile-select" | field value)" || return 1
  [ -n "$token" ] || return 1
  answer="$(curl -fsS --max-time 10 -X POST -H "Authorization: Bearer $token" -H "content-type: application/json" --data "{\"client\":\"$client\"}" "$api/v1/plugin-version")" || return 1
  printf '%s\n' "$(printf '%s' "$answer" | field version)" "$(printf '%s' "$answer" | field channel)"
}

channel=""
if [ -n "$pinned" ]; then
  version="$pinned"
  source="the version input"
else
  answer="$(ask_server || true)"
  version="$(printf '%s\n' "$answer" | sed -n 1p)"
  channel="$(printf '%s\n' "$answer" | sed -n 2p)"
  source="Turnstile Select (${channel:-unknown} channel)"
  if ! [[ "$version" =~ $pattern ]]; then
    echo "::notice::Turnstile Select did not name a plugin version, so this run uses the action's built-in $builtin."
    version="$builtin"
    channel=""
    source="this action's built-in version"
  fi
fi
if ! [[ "$version" =~ $pattern ]]; then
  echo "::error::'$version' is not a version number like 0.1.10"
  exit 1
fi

echo "Turnstile Select plugin: $client $version, from $source"
{
  echo "version=$version"
  echo "channel=$channel"
} >> "${GITHUB_OUTPUT:-/dev/null}"
