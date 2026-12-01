#!/usr/bin/env bash
# Builds the whole AWS environment from scratch (idempotent: re-running it
# updates the stacks in place).
#
#   1. bootstrap stack: ECR repos (immutable tags), GitHub OIDC provider,
#      CI role and deploy role                       (infra/bootstrap.yml)
#   2. makes sure an initial image exists in ECR (builds + pushes the
#      current commit if the repositories are empty)
#   3. seeds the release parameters in SSM Parameter Store
#   4. app stack: VPC, subnets, NAT, ALB, ASG, RDS, logs, dashboard,
#      alarms, SNS, budget                           (infra/app.yml)
#   5. optionally writes the GitHub repository variables with gh
#   6. runs the smoke test against the new load balancer
#
# Usage:
#   scripts/infra-up.sh --github-repo OWNER/REPO --alert-email you@example.com \
#       [--region us-east-1] [--oidc-provider-exists] [--configure-github]
set -euo pipefail

APP_NAME="${APP_NAME:-taskapp}"
BOOTSTRAP_STACK="${APP_NAME}-bootstrap"
APP_STACK="${APP_NAME}-app"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

GITHUB_REPO=""
ALERT_EMAIL=""
REGION="${AWS_REGION:-us-east-1}"
CREATE_OIDC=true
CONFIGURE_GITHUB=false

log() { printf '\n==> %s\n' "$*" >&2; }
die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}
usage() {
  sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --github-repo) GITHUB_REPO="$2"; shift 2 ;;
    --alert-email) ALERT_EMAIL="$2"; shift 2 ;;
    --region) REGION="$2"; shift 2 ;;
    --oidc-provider-exists) CREATE_OIDC=false; shift ;;
    --configure-github) CONFIGURE_GITHUB=true; shift ;;
    -h | --help) usage ;;
    *) printf 'unknown argument: %s\n' "$1" >&2; usage ;;
  esac
done

[[ "$GITHUB_REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "--github-repo OWNER/REPO is required"
[[ -n "$ALERT_EMAIL" ]] || die "--alert-email is required"
for bin in aws docker git jq curl; do command -v "$bin" >/dev/null || die "'$bin' is required"; done
export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)" || die "AWS credentials are not configured"
REGISTRY="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com"
log "AWS account ${ACCOUNT_ID}, region ${REGION}"

# ---------------------------------------------------------------- 1
# GitHub's OIDC subject contains the immutable numeric owner and repo IDs.
command -v gh >/dev/null || die "'gh' is required (to look up the GitHub repository IDs)"
GITHUB_OWNER_ID="$(gh api "repos/${GITHUB_REPO}" --jq .owner.id)" || die "cannot read repos/${GITHUB_REPO} with gh"
GITHUB_REPO_ID="$(gh api "repos/${GITHUB_REPO}" --jq .id)"

log "Deploying ${BOOTSTRAP_STACK} (ECR + OIDC + IAM roles)"
aws cloudformation deploy \
  --stack-name "$BOOTSTRAP_STACK" \
  --template-file "${REPO_ROOT}/infra/bootstrap.yml" \
  --capabilities CAPABILITY_NAMED_IAM \
  --no-fail-on-empty-changeset \
  --parameter-overrides \
  "AppName=${APP_NAME}" \
  "GitHubOrg=${GITHUB_REPO%%/*}" \
  "GitHubRepo=${GITHUB_REPO##*/}" \
  "GitHubOwnerId=${GITHUB_OWNER_ID}" \
  "GitHubRepoId=${GITHUB_REPO_ID}" \
  "CreateOidcProvider=${CREATE_OIDC}" \
  "AppStackName=${APP_STACK}"

bootstrap_output() {
  aws cloudformation describe-stacks --stack-name "$BOOTSTRAP_STACK" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text
}

# ---------------------------------------------------------------- 2
latest_version_tag() {
  aws ecr describe-images --repository-name "${APP_NAME}-$1" \
    --query 'imageDetails[].imageTags[]' --output json |
    jq -r '[.[] | select(test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))] | sort_by(ltrimstr("v") | split(".") | map(tonumber)) | last // empty'
}

TAG="$(latest_version_tag api)"
if [[ -z "$TAG" || -z "$(latest_version_tag web)" ]]; then
  TAG="v$(cut -d. -f1,2 "${REPO_ROOT}/VERSION").0"
  SHA="$(git -C "$REPO_ROOT" rev-parse HEAD)" || die "commit your code first (need a git SHA to tag the bootstrap image)"
  log "ECR is empty - building and pushing bootstrap images ${TAG} / ${SHA}"
  aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY"
  for svc in api web; do
    docker build --platform linux/amd64 --build-arg "APP_VERSION=${TAG}" \
      -t "${REGISTRY}/${APP_NAME}-${svc}:${TAG}" "${REPO_ROOT}/services/${svc}"
    docker tag "${REGISTRY}/${APP_NAME}-${svc}:${TAG}" "${REGISTRY}/${APP_NAME}-${svc}:${SHA}"
    docker push "${REGISTRY}/${APP_NAME}-${svc}:${TAG}"
    docker push "${REGISTRY}/${APP_NAME}-${svc}:${SHA}"
  done
  docker logout "$REGISTRY" >/dev/null
else
  log "Using existing images tagged ${TAG}"
fi

# ---------------------------------------------------------------- 3
ensure_param() {
  local name="$1" value="$2"
  if ! aws ssm get-parameter --name "$name" >/dev/null 2>&1; then
    aws ssm put-parameter --name "$name" --value "$value" --type String >/dev/null
    printf '   created %s = %s\n' "$name" "${value:0:60}" >&2
  fi
}
log "Seeding release parameters in SSM Parameter Store"
ensure_param "/${APP_NAME}/web/image_tag" "$TAG"
ensure_param "/${APP_NAME}/api/image_tag" "$TAG"
aws ssm put-parameter --name "/${APP_NAME}/compose" --type String --overwrite \
  --value "file://${REPO_ROOT}/docker-compose.prod.yml" >/dev/null

# ---------------------------------------------------------------- 4
log "Deploying ${APP_STACK} (VPC, ALB, ASG, RDS, monitoring) - this takes 10-15 minutes"
aws cloudformation deploy \
  --stack-name "$APP_STACK" \
  --template-file "${REPO_ROOT}/infra/app.yml" \
  --capabilities CAPABILITY_NAMED_IAM \
  --no-fail-on-empty-changeset \
  --parameter-overrides "AppName=${APP_NAME}" "AlertEmail=${ALERT_EMAIL}"

app_output() {
  aws cloudformation describe-stacks --stack-name "$APP_STACK" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text
}
APP_URL="$(app_output AppUrl)"

# ---------------------------------------------------------------- 5
CI_ROLE="$(bootstrap_output CiRoleArn)"
DEPLOY_ROLE="$(bootstrap_output DeployRoleArn)"
if [[ "$CONFIGURE_GITHUB" == true ]]; then
  command -v gh >/dev/null || die "gh CLI is required for --configure-github"
  log "Writing GitHub repository variables"
  gh variable set AWS_REGION --repo "$GITHUB_REPO" --body "$REGION"
  gh variable set AWS_CI_ROLE_ARN --repo "$GITHUB_REPO" --body "$CI_ROLE"
  gh variable set AWS_DEPLOY_ROLE_ARN --repo "$GITHUB_REPO" --body "$DEPLOY_ROLE"
fi

# ---------------------------------------------------------------- 6
log "Waiting for the application to become healthy behind the load balancer"
"${REPO_ROOT}/scripts/smoke-test.sh" "$APP_URL" --timeout 600

cat >&2 <<EOF

==========================================================================
 Environment is up.
   Live link        : ${APP_URL}
   Dashboard        : $(app_output DashboardUrl)
   GitHub variables : AWS_REGION=${REGION}
                      AWS_CI_ROLE_ARN=${CI_ROLE}
                      AWS_DEPLOY_ROLE_ARN=${DEPLOY_ROLE}
 Confirm the SNS subscription email sent to ${ALERT_EMAIL}.
==========================================================================
EOF
