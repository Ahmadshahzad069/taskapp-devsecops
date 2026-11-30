#!/usr/bin/env bash
# Load test to demonstrate Auto Scaling scale-out and scale-in.
# Runs k6 (in Docker) against the load balancer, then prints the Auto
# Scaling activity history so you can screenshot scale-out / scale-in.
#
# Usage: scripts/load-test.sh <base-url> [--duration 12m] [--rps 60]
#   (requires Docker; AWS CLI is optional, used for the activity history)
set -euo pipefail

K6_IMAGE="grafana/k6:2.4.0"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="${APP_NAME:-taskapp}"

[[ $# -ge 1 ]] || { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
BASE_URL="${1%/}"
shift
DURATION="12m"
RPS="60"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --duration) DURATION="$2"; shift 2 ;;
    --rps) RPS="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

docker info >/dev/null 2>&1 || { echo "Docker must be running" >&2; exit 1; }

show_asg() {
  command -v aws >/dev/null || return 0
  aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "${APP_NAME}-asg" \
    --query "AutoScalingGroups[0].{Desired:DesiredCapacity,Min:MinSize,Max:MaxSize,InService:length(Instances[?LifecycleState=='InService'])}" \
    --output table 2>/dev/null || true
}

echo "==> ASG before the test"
show_asg

echo "==> Running k6: ${RPS} req/s for ${DURATION} against ${BASE_URL}"
docker run --rm -i \
  -e BASE_URL="$BASE_URL" -e DURATION="$DURATION" -e RPS="$RPS" \
  -v "${REPO_ROOT}/load-test:/scripts:ro" \
  "$K6_IMAGE" run /scripts/k6.js

echo "==> ASG right after the test (scale-in follows ~10-15 minutes later)"
show_asg

if command -v aws >/dev/null; then
  echo "==> Recent Auto Scaling activities"
  aws autoscaling describe-scaling-activities --auto-scaling-group-name "${APP_NAME}-asg" --max-items 10 \
    --query 'Activities[].[StartTime,StatusCode,Description]' --output table || true
fi
