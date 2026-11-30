#!/usr/bin/env bash
# Usage: scripts/smoke-test.sh <base_url>
# End-to-end checks through the public ALB (TLS, routing, app, database).
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

BASE_URL="${1:?usage: smoke-test.sh <base_url>}"
ATTEMPTS="${SMOKE_ATTEMPTS:-10}"
SLEEP="${SMOKE_SLEEP:-6}"

check() { # path expected_status
  local code i
  for ((i = 1; i <= ATTEMPTS; i++)); do
    code="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 "${BASE_URL}$1" || true)"
    if [[ "$code" == "$2" ]]; then
      log "✓ GET $1 -> $code"
      return 0
    fi
    log "… GET $1 -> $code (want $2), attempt $i/$ATTEMPTS"
    sleep "$SLEEP"
  done
  die "smoke test failed: GET $1"
}

check /orders 200           # app + MySQL read
check /orders/health/db 200 # explicit DB connectivity
check /notify 202
check /notify/health 200
check /does-not-exist 404 # ALB default rule
log "smoke tests passed against ${BASE_URL}"
