#!/usr/bin/env bash
# Tears the whole AWS environment down (do NOT run before grading is done).
#   1. deletes the app stack (ASG, ALB, RDS, VPC, NAT, monitoring, budget)
#   2. deletes the release parameters from SSM Parameter Store
#   3. deletes the bootstrap stack (ECR repos incl. images, OIDC, IAM roles)
#
# Usage: scripts/infra-down.sh [--region us-east-1] [--keep-bootstrap] [--yes]
set -euo pipefail

APP_NAME="${APP_NAME:-taskapp}"
REGION="${AWS_REGION:-us-east-1}"
KEEP_BOOTSTRAP=false
ASSUME_YES=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --region) REGION="$2"; shift 2 ;;
    --keep-bootstrap) KEEP_BOOTSTRAP=true; shift ;;
    --yes) ASSUME_YES=true; shift ;;
    *) printf 'unknown argument: %s\n' "$1" >&2; exit 2 ;;
  esac
done
export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"
for bin in aws jq; do command -v "$bin" >/dev/null || { echo "$bin is required" >&2; exit 1; }; done

account="$(aws sts get-caller-identity --query Account --output text)"
echo "This permanently deletes the ${APP_NAME} environment in account ${account} (${REGION}),"
echo "including the RDS database and all ECR images."
if [[ "$ASSUME_YES" != true ]]; then
  read -r -p "Type the app name (${APP_NAME}) to confirm: " answer
  [[ "$answer" == "$APP_NAME" ]] || { echo "aborted"; exit 1; }
fi

delete_stack() {
  local stack="$1"
  if aws cloudformation describe-stacks --stack-name "$stack" >/dev/null 2>&1; then
    echo "==> deleting stack ${stack}"
    aws cloudformation delete-stack --stack-name "$stack"
    aws cloudformation wait stack-delete-complete --stack-name "$stack"
    echo "    ${stack} deleted"
  else
    echo "==> stack ${stack} does not exist, skipping"
  fi
}

# The ALB access-log bucket is versioned; CloudFormation can only delete it
# once every object version is gone.
empty_bucket() {
  local bucket="$1" batch
  aws s3api head-bucket --bucket "$bucket" 2>/dev/null || return 0
  echo "==> emptying s3://${bucket}"
  while true; do
    batch="$(aws s3api list-object-versions --bucket "$bucket" --max-items 500 --output json \
      --query '{Objects: [Versions[].{Key:Key,VersionId:VersionId}, DeleteMarkers[].{Key:Key,VersionId:VersionId}][] | [?Key]}')"
    [[ "$(jq '.Objects | length' <<<"$batch")" -gt 0 ]] || break
    aws s3api delete-objects --bucket "$bucket" --delete "$batch" >/dev/null
  done
}

empty_bucket "${APP_NAME}-alb-logs-${account}-${REGION}"
delete_stack "${APP_NAME}-app"

echo "==> deleting SSM parameters under /${APP_NAME}/"
for name in "/${APP_NAME}/web/image_tag" "/${APP_NAME}/api/image_tag" "/${APP_NAME}/compose"; do
  aws ssm delete-parameter --name "$name" 2>/dev/null && echo "    deleted ${name}" || true
done

if [[ "$KEEP_BOOTSTRAP" == true ]]; then
  echo "==> keeping ${APP_NAME}-bootstrap (ECR + OIDC roles)"
else
  delete_stack "${APP_NAME}-bootstrap"
fi

echo "Done. Check the Billing console tomorrow to confirm nothing is still running."
