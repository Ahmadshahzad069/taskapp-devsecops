#!/usr/bin/env bash
# Post-deployment smoke test (pipeline stage 12).
#
# Verifies, through the load balancer, that:
#   1. every api target serves the expected version (so we are not testing
#      an old instance that is still draining)
#   2. the web health endpoint, home page and version file are served
#   3. the api can reach the database (/api/ready)
#   4. a full create -> read -> delete round trip works
#
# Usage:
#   scripts/smoke-test.sh <base-url> [--api-version vX.Y.Z] [--web-version vX.Y.Z] [--timeout 300]
# Example:
#   scripts/smoke-test.sh http://taskapp-alb-123.us-east-1.elb.amazonaws.com --api-version v1.0.42
set -euo pipefail

usage() {
  sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

log() { printf '[smoke %s] %s\n' "$(date -u +%H:%M:%S)" "$*" >&2; }
fail() {
  log "FAIL: $*"
  exit 1
}

[[ $# -ge 1 ]] || usage
BASE_URL="${1%/}"
shift
API_VERSION=""
WEB_VERSION=""
TIMEOUT=300

while [[ $# -gt 0 ]]; do
  case "$1" in
    --api-version) API_VERSION="$2"; shift 2 ;;
    --web-version) WEB_VERSION="$2"; shift 2 ;;
    --timeout) TIMEOUT="$2"; shift 2 ;;
    -h | --help) usage ;;
    *) log "unknown argument: $1"; usage ;;
  esac
done

for bin in curl jq; do
  command -v "$bin" >/dev/null || fail "'$bin' is required"
done

TMP_BODY="$(mktemp)"
trap 'rm -f "$TMP_BODY"' EXIT

# http <method> <path> [json-body] -> prints the status code, body in $TMP_BODY
http() {
  local method="$1" path="$2" data="${3:-}"
  local args=(-sS -o "$TMP_BODY" -w '%{http_code}' --max-time 10 -X "$method")
  if [[ -n "$data" ]]; then
    args+=(-H 'Content-Type: application/json' --data "$data")
  fi
  curl "${args[@]}" "${BASE_URL}${path}" || echo "000"
}

expect_status() {
  local expected="$1" actual="$2" what="$3"
  [[ "$actual" == "$expected" ]] || fail "$what returned HTTP $actual (expected $expected): $(head -c 300 "$TMP_BODY")"
  log "ok  $what -> $actual"
}

# ---- 1. wait until the load balancer only serves the expected api version
deadline=$((SECONDS + TIMEOUT))
consecutive=0
REQUIRED_CONSECUTIVE=6
log "waiting for ${BASE_URL}/api/health${API_VERSION:+ to report ${API_VERSION}} (timeout ${TIMEOUT}s)"
while true; do
  code="$(http GET /api/health)"
  version="$(jq -r '.version // empty' "$TMP_BODY" 2>/dev/null || true)"
  if [[ "$code" == "200" && (-z "$API_VERSION" || "$version" == "$API_VERSION") ]]; then
    consecutive=$((consecutive + 1))
    if ((consecutive >= REQUIRED_CONSECUTIVE)); then
      log "ok  api health -> 200, version ${version} (${consecutive} consecutive)"
      break
    fi
  else
    consecutive=0
  fi
  if ((SECONDS >= deadline)); then
    fail "api did not become healthy with version '${API_VERSION:-any}' (last: HTTP ${code}, version '${version}')"
  fi
  sleep 2
done

# ---- 2. web service
expect_status 200 "$(http GET /healthz)" "web /healthz"

expect_status 200 "$(http GET /)" "web home page"
grep -q '<title>TaskApp</title>' "$TMP_BODY" || fail "home page does not contain the TaskApp title"

expect_status 200 "$(http GET /version.json)" "web /version.json"
if [[ -n "$WEB_VERSION" ]]; then
  served="$(jq -r .version "$TMP_BODY")"
  [[ "$served" == "$WEB_VERSION" ]] || fail "web serves version '$served', expected '$WEB_VERSION'"
  log "ok  web version ${served}"
fi

# ---- 3. database connectivity
expect_status 200 "$(http GET /api/ready)" "api /api/ready (database)"

# ---- 4. CRUD round trip
title="smoke-test $(date -u +%Y%m%dT%H%M%SZ) $RANDOM"
expect_status 201 "$(http POST /api/tasks "$(jq -cn --arg t "$title" '{title: $t}')")" "create task"
id="$(jq -r .id "$TMP_BODY")"
[[ "$id" =~ ^[0-9]+$ ]] || fail "create task did not return a numeric id"

expect_status 200 "$(http GET "/api/tasks/${id}")" "read task ${id}"
[[ "$(jq -r .title "$TMP_BODY")" == "$title" ]] || fail "read task returned the wrong title"

expect_status 200 "$(http PATCH "/api/tasks/${id}" '{"status":"done"}')" "update task ${id}"
expect_status 204 "$(http DELETE "/api/tasks/${id}")" "delete task ${id}"
expect_status 404 "$(http GET "/api/tasks/${id}")" "deleted task is gone"

log "PASS: all smoke checks succeeded against ${BASE_URL}"
