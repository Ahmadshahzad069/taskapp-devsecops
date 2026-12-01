#!/usr/bin/env bash
# Sends steady light traffic to the API and logs every non-200 response.
# Used during the deliberate-failure demo so the error alarms have data.
#
# Usage: scripts/traffic.sh <base-url> [seconds] [requests-per-second]
set -euo pipefail

BASE_URL="${1:?usage: scripts/traffic.sh <base-url> [seconds] [rps]}"
BASE_URL="${BASE_URL%/}"
DURATION="${2:-600}"
RPS="${3:-3}"

end=$((SECONDS + DURATION))
ok=0
bad=0
while ((SECONDS < end)); do
  for _ in $(seq 1 "$RPS"); do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "${BASE_URL}/api/tasks" || true)"
    if [[ "$code" == "200" ]]; then
      ok=$((ok + 1))
    else
      bad=$((bad + 1))
      printf '%s HTTP %s\n' "$(date -u +%H:%M:%S)" "$code"
    fi
  done
  sleep 1
done
printf 'done: %d ok, %d failed\n' "$ok" "$bad"
