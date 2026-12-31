#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
fixture=$(mktemp -d "${TMPDIR:-/tmp}/lens-team.XXXXXXXX")
server=""
cleanup() {
  if [[ -n "$server" ]]; then
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
  fi
  rm -rf "$fixture"
}
trap cleanup EXIT
npm install --prefix "$fixture" --ignore-scripts --no-fund --no-audit @electric-sql/pglite@0.3.16 ws@8.23.2
cp backend/tests/team-space-loopback.mjs "$fixture/fixture.mjs"
node "$fixture/fixture.mjs" --test-sql
if [[ ${1:-} == --sql-only ]]; then exit 0; fi

node "$fixture/fixture.mjs" > "$fixture/port" &
server=$!
for ((i=0; i<200; i++)); do
  [[ -s "$fixture/port" ]] && break
  kill -0 "$server"
  sleep 0.1
done
read -r port < "$fixture/port"
[[ $port =~ ^[0-9]+$ ]]
if [[ ${1:-} == --ui ]]; then
  shift
  TEST_RUNNER_LENS_TEAM_TEST_PORT="$port" \
    bash scripts/ui-tests.sh -only-testing:LensUITests/TeamSpaceUITests "$@"
  exit 0
fi
TEST_RUNNER_LENS_TEAM_TEST_PORT="$port" TEST_RUNNER_LENS_TEST_ISOLATION=1 \
  bash scripts/ui-tests.sh -only-testing:LensTests/TeamSpaceSyncTests -only-testing:LensTests/TeamTextSequenceTests "$@"
