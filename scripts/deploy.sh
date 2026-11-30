#!/usr/bin/env bash
# Rolling deployment with automatic rollback (pipeline stage 12, and the
# manual rollback workflow).
#
#   1. records the currently deployed release (image tags + compose file)
#   2. writes the new release to SSM Parameter Store
#   3. starts an Auto Scaling Group instance refresh: new instances are
#      launched first (MinHealthy 100% / MaxHealthy 150%), must pass the ALB
#      health checks, and only then are old instances terminated
#   4. runs scripts/smoke-test.sh against the load balancer
#   5. if the refresh or smoke test fails, restores the previous release,
#      refreshes again, re-tests, and exits non-zero
#
# Usage:
#   scripts/deploy.sh [--web-tag TAG] [--api-tag TAG] [--no-rollback]
# A service whose tag is omitted keeps its current tag.
#
# Environment: AWS credentials + region (AWS_REGION), optional
#   APP_NAME (default taskapp), STACK_NAME (default taskapp-app),
#   REFRESH_TIMEOUT seconds (default 1800).
set -euo pipefail

APP_NAME="${APP_NAME:-taskapp}"
STACK_NAME="${STACK_NAME:-taskapp-app}"
REFRESH_TIMEOUT="${REFRESH_TIMEOUT:-1800}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_FILE="${REPO_ROOT}/docker-compose.prod.yml"

WEB_TAG=""
API_TAG=""
ROLLBACK=true

log() { printf '[deploy %s] %s\n' "$(date -u +%H:%M:%S)" "$*" >&2; }
die() {
  log "ERROR: $*"
  exit 1
}
usage() {
  sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --web-tag) WEB_TAG="$2"; shift 2 ;;
    --api-tag) API_TAG="$2"; shift 2 ;;
    --no-rollback) ROLLBACK=false; shift ;;
    -h | --help) usage ;;
    *) log "unknown argument: $1"; usage ;;
  esac
done
[[ -n "$WEB_TAG" || -n "$API_TAG" ]] || die "pass --web-tag and/or --api-tag"
for bin in aws jq curl; do command -v "$bin" >/dev/null || die "'$bin' is required"; done

summary() {
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then echo "$*" >>"$GITHUB_STEP_SUMMARY"; fi
}

stack_output() {
  aws cloudformation describe-stacks --stack-name "$STACK_NAME" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text
}
get_param() { aws ssm get-parameter --name "$1" --query Parameter.Value --output text; }
put_param() { aws ssm put-parameter --name "$1" --value "$2" --type String --overwrite >/dev/null; }
put_param_file() { aws ssm put-parameter --name "$1" --value "file://$2" --type String --overwrite >/dev/null; }

image_exists() {
  aws ecr describe-images --repository-name "${APP_NAME}-$1" --image-ids "imageTag=$2" >/dev/null 2>&1
}

# The app reports its semantic version; map a commit-SHA tag to it.
version_of() {
  local service="$1" tag="$2"
  if [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "$tag"
    return
  fi
  aws ecr describe-images --repository-name "${APP_NAME}-${service}" --image-ids "imageTag=${tag}" \
    --query 'imageDetails[0].imageTags' --output json |
    jq -r '[.[] | select(test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))][0] // empty'
}

wait_for_refresh() {
  local asg="$1" id="$2" deadline=$((SECONDS + REFRESH_TIMEOUT)) status pct
  while true; do
    read -r status pct < <(aws autoscaling describe-instance-refreshes \
      --auto-scaling-group-name "$asg" --instance-refresh-ids "$id" \
      --query 'InstanceRefreshes[0].[Status,PercentageComplete]' --output text)
    log "instance refresh ${id}: ${status} (${pct}% complete)"
    case "$status" in
      Successful) return 0 ;;
      Failed | Cancelled | RollbackSuccessful | RollbackFailed) return 1 ;;
    esac
    if ((SECONDS >= deadline)); then
      log "instance refresh timed out after ${REFRESH_TIMEOUT}s, cancelling"
      aws autoscaling cancel-instance-refresh --auto-scaling-group-name "$asg" >/dev/null || true
      return 1
    fi
    sleep 20
  done
}

# release <web-tag> <api-tag> <compose-file>
release() {
  local web="$1" api="$2" compose="$3" id
  log "releasing web=${web} api=${api}"
  put_param "/${APP_NAME}/web/image_tag" "$web"
  put_param "/${APP_NAME}/api/image_tag" "$api"
  put_param_file "/${APP_NAME}/compose" "$compose"
  id="$(aws autoscaling start-instance-refresh --auto-scaling-group-name "$ASG" \
    --strategy Rolling \
    --preferences '{"MinHealthyPercentage":100,"MaxHealthyPercentage":150,"InstanceWarmup":180,"SkipMatching":false}' \
    --query InstanceRefreshId --output text)"
  log "started instance refresh ${id}"
  wait_for_refresh "$ASG" "$id"
}

# verify <web-tag> <api-tag>
verify() {
  "${REPO_ROOT}/scripts/smoke-test.sh" "$APP_URL" \
    --api-version "$(version_of api "$2")" \
    --web-version "$(version_of web "$1")" \
    --timeout 300
}

# ------------------------------------------------------------------ main
ASG="$(stack_output AsgName)"
APP_URL="$(stack_output AppUrl)"
[[ -n "$ASG" && "$ASG" != "None" ]] || die "stack ${STACK_NAME} not found - run scripts/infra-up.sh first"
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then echo "app_url=${APP_URL}" >>"$GITHUB_OUTPUT"; fi

PREV_WEB="$(get_param "/${APP_NAME}/web/image_tag")"
PREV_API="$(get_param "/${APP_NAME}/api/image_tag")"
PREV_COMPOSE="$(mktemp)"
trap 'rm -f "$PREV_COMPOSE"' EXIT
get_param "/${APP_NAME}/compose" >"$PREV_COMPOSE"

NEW_WEB="${WEB_TAG:-$PREV_WEB}"
NEW_API="${API_TAG:-$PREV_API}"
image_exists web "$NEW_WEB" || die "image ${APP_NAME}-web:${NEW_WEB} does not exist in ECR"
image_exists api "$NEW_API" || die "image ${APP_NAME}-api:${NEW_API} does not exist in ECR"

log "current: web=${PREV_WEB} api=${PREV_API}"
log "target : web=${NEW_WEB} api=${NEW_API}"
summary "### Deployment"
summary "| | web | api |"
summary "|---|---|---|"
summary "| previous | \`${PREV_WEB}\` | \`${PREV_API}\` |"
summary "| target | \`${NEW_WEB}\` | \`${NEW_API}\` |"

if release "$NEW_WEB" "$NEW_API" "$COMPOSE_FILE" && verify "$NEW_WEB" "$NEW_API"; then
  log "deployment succeeded: ${APP_URL}"
  summary "Deployment **succeeded** - ${APP_URL}"
  exit 0
fi

log "deployment FAILED"
summary "Deployment **failed**."
if [[ "$ROLLBACK" != true ]]; then
  exit 1
fi
if [[ "$PREV_WEB" == "$NEW_WEB" && "$PREV_API" == "$NEW_API" ]]; then
  log "previous release equals the target release; nothing to roll back to"
  exit 1
fi

log "AUTOMATIC ROLLBACK to web=${PREV_WEB} api=${PREV_API}"
summary "Automatic rollback to web \`${PREV_WEB}\`, api \`${PREV_API}\`..."
if release "$PREV_WEB" "$PREV_API" "$PREV_COMPOSE" && verify "$PREV_WEB" "$PREV_API"; then
  log "rollback succeeded; the application is back on the previous release"
  summary "Rollback **succeeded**: the previous release is live again."
  exit 1 # the deployment itself still failed
fi

log "ROLLBACK FAILED - manual intervention required"
summary "Rollback **FAILED** - manual intervention required."
exit 2
