#!/usr/bin/env bash
# Asks Turnstile Select which jobs of this run can be skipped. curl and jq only, so the gate job starts in seconds.
# It never fails the build: without a usable answer it writes skip=[] and runner={}, and every job runs.
set -uo pipefail

default_url="https://select.withturnstile.com"
url="${INPUT_URL:-}"
if [ -z "$url" ] || [ "$url" = "$default_url" ]; then url="${TURNSTILE_SELECT_URL:-$default_url}"; fi
max_time="${TURNSTILE_GATE_MAX_TIME_S:-5}"
poll_s="${TURNSTILE_GATE_POLL_S:-3}"
started=$SECONDS
out="${GITHUB_OUTPUT:-/dev/null}"

say() { echo "turnstile gate: $*" >&2; }

finish() {
  local passed="${3:-[]}"
  printf 'skip=%s\nrunner=%s\nsandbox_passed=%s\n' "$1" "$2" "$passed" >> "$out"
  exit 0
}

# Keeps only well-formed entries: job names as GitHub allows them in `needs`, runner labels as non-empty strings.
# A body that isn't an object with a `skip` array is not an answer.
clean='def name: type == "string" and test("^[A-Za-z_][A-Za-z0-9_-]*$");
  select(type == "object" and (.skip | type == "array"))
  | { skip: [.skip[] | select(name)] | unique,
      sandbox_passed: (if (.sandbox_passed | type) == "array" then [.sandbox_passed[] | select(name)] | unique else [] end),
      runner: (if (.runner | type) == "object" then .runner | with_entries(select((.key | name) and (.value | type == "string") and .value != "")) else {} end),
      final: (.final != false),
      deadline_s: (if .deadline_s == 155 then 155 else 90 end),
      reason: (if (.reason | type) == "string" then .reason else "" end) }'

token=$(curl -fsS --max-time "$max_time" -H "Authorization: Bearer ${ACTIONS_ID_TOKEN_REQUEST_TOKEN:-}" "${ACTIONS_ID_TOKEN_REQUEST_URL:-}&audience=turnstile-select" 2>/dev/null | jq -er .value 2>/dev/null) || {
  say "no GitHub Actions OIDC token (does the job have permissions: id-token: write?), so every job runs"
  finish '[]' '{}'
}
body=$(jq -nc --arg pr "${PR_NUMBER:-}" --arg job "${GITHUB_JOB:-}" '{pr_number: ($pr | tonumber? // null), job: $job}')

ask() {
  curl -fsS --max-time "$max_time" -X POST "${url%/}/v1/gate" -H "Authorization: Bearer $token" -H "content-type: application/json" --data "$body" 2>/dev/null | jq -ec "$clean" 2>/dev/null
}

answer=$(ask) || { say "could not get an answer from Turnstile Select, so every job runs"; finish '[]' '{}'; }
wait_s=${TURNSTILE_GATE_DEADLINE_S:-$(jq -r .deadline_s <<<"$answer")}
deadline=$((started + wait_s))
if [ "$(jq -r .final <<<"$answer")" != true ]; then say "waiting up to ${wait_s}s for a final answer"; fi
while [ "$(jq -r .final <<<"$answer")" != true ]; do
  if [ "$SECONDS" -ge "$deadline" ]; then say "stopped waiting for a final answer; using the latest one"; break; fi
  sleep "$poll_s"
  if latest=$(ask); then answer=$latest; else say "a later call failed; keeping the previous answer"; fi
done

say "$(jq -r '.reason' <<<"$answer")"
say "skipping: $(jq -r 'if .skip == [] then "nothing" else .skip | join(", ") end' <<<"$answer")"
finish "$(jq -c .skip <<<"$answer")" "$(jq -c .runner <<<"$answer")" "$(jq -c .sandbox_passed <<<"$answer")"
