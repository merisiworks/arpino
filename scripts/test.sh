#!/bin/bash
# Runs all tests, one at a time.
#
# macOS code can end a test process early with exit status 0. The tests that
# were left then never run, and nothing says so. So each test target must also
# print its own line that it passed.
set -euo pipefail
unset CDPATH
cd "$(dirname "$0")/.."

log="$(mktemp)"
trap 'rm -f "$log"' EXIT
# With the SF Symbols app, Swift Testing would print another check mark.
SWT_SF_SYMBOLS_ENABLED=0 swift test --no-parallel 2>&1 | tee "$log"

targets="$(grep -c '\.testTarget(' Package.swift)"
passed="$(grep -c '^✔ Test run with [1-9][0-9]* tests .*passed' "$log" || true)"
if [ "$passed" != "$targets" ]; then
  printf 'error: %s of %s test targets passed.\n' "$passed" "$targets" >&2
  exit 1
fi
printf 'All %s test targets passed.\n' "$targets"
