#!/usr/bin/env bash
# Failure-tolerance demo: terminates one running app instance while
# continuously sending requests through the load balancer, and reports how
# many requests failed. The ASG then replaces the instance automatically.
#
# Usage: scripts/chaos-terminate.sh <base-url> [--watch-seconds 420]
set -euo pipefail

APP_NAME="${APP_NAME:-taskapp}"
[[ $# -ge 1 ]] || { sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
BASE_URL="${1%/}"
WATCH_SECONDS=420
[[ "${2:-}" == "--watch-seconds" ]] && WATCH_SECONDS="${3:?}"

for bin in aws curl; do command -v "$bin" >/dev/null || { echo "'$bin' is required" >&2; exit 1; }; done

asg_state() {
  aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "${APP_NAME}-asg" \
    --query 'AutoScalingGroups[0].Instances[].[InstanceId,AvailabilityZone,LifecycleState,HealthStatus]' \
    --output text
}

echo "==> Instances before"
asg_state

victim="$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "${APP_NAME}-asg" \
  --query "AutoScalingGroups[0].Instances[?LifecycleState=='InService'].InstanceId | [0]" --output text)"
[[ "$victim" =~ ^i- ]] || { echo "no InService instance found" >&2; exit 1; }

echo "==> Terminating ${victim} (the ASG must replace it)"
aws ec2 terminate-instances --instance-ids "$victim" --output text >/dev/null

total=0
failed=0
end=$((SECONDS + WATCH_SECONDS))
next_report=$((SECONDS + 30))
while ((SECONDS < end)); do
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "${BASE_URL}/api/tasks" || echo 000)"
  total=$((total + 1))
  if [[ "$code" != "200" ]]; then
    failed=$((failed + 1))
    printf '%s  HTTP %s\n' "$(date -u +%H:%M:%S)" "$code"
  fi
  if ((SECONDS >= next_report)); then
    printf '%s  %d requests, %d failed\n' "$(date -u +%H:%M:%S)" "$total" "$failed"
    next_report=$((SECONDS + 30))
  fi
  sleep 0.5
done

echo "==> Instances after"
asg_state
awk -v t="$total" -v f="$failed" 'BEGIN { printf "==> Availability during the test: %.2f%% (%d of %d requests failed)\n", (t-f)*100/t, f, t }'
