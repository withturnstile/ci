#!/usr/bin/env bash
# Installs the chosen plugin outside the repository, so nothing lands in package.json or a lockfile.
set -euo pipefail

client="${INPUT_CLIENT:-js}"
version="${VERSION:?}"
dir="${INSTALL_DIR:?}"
env_file="${GITHUB_ENV:-/dev/null}"

if [ "$client" = "js" ]; then
  home="$dir/node_modules/@withturnstile/select"
  if [ ! -f "$home/package.json" ] || ! grep -q "\"version\": \"$version\"" "$home/package.json"; then
    mkdir -p "$dir"
    npm install --prefix "$dir" --no-save --no-package-lock --no-audit --no-fund --loglevel=error "@withturnstile/select@$version"
  fi
  echo "$dir/node_modules/.bin" >> "${GITHUB_PATH:-/dev/null}"
  echo "TURNSTILE_SELECT_HOME=$home" >> "$env_file"
  for hook in VITEST_SETUP:vitest-setup.mjs JEST_FILTER:jest-filter.cjs JEST_REPORTER:jest-reporter.cjs JEST_SEQUENCER:jest-sequencer.cjs JEST_SETUP:jest-setup.cjs; do
    file="$home/src/${hook#*:}"
    if [ -f "$file" ]; then echo "TURNSTILE_SELECT_${hook%%:*}=$file" >> "$env_file"; fi
  done
else
  "${INPUT_PYTHON:-python3}" -m pip install --disable-pip-version-check --quiet "turnstile-select==$version"
  echo "TURNSTILE_SELECT=1" >> "$env_file"
fi

if [ -z "${TURNSTILE_SELECT_URL:-}" ]; then echo "TURNSTILE_SELECT_URL=${INPUT_API:-https://select.withturnstile.com}" >> "$env_file"; fi
echo "TURNSTILE_SELECT_PLUGIN_VERSION=$version" >> "$env_file"
