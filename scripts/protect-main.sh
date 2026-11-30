#!/usr/bin/env bash
# Configures the GitHub side of the project with the gh CLI (needs admin):
#   - branch protection on main: no direct pushes, PR with >= 1 approving
#     review, stale reviews dismissed, CODEOWNERS review, conversations
#     resolved, stages 1-10 of the pipeline as required status checks
#   - the "production" environment (deployments only from main), used by
#     the deploy role's OIDC trust policy
#
# Usage: scripts/protect-main.sh OWNER/REPO
set -euo pipefail

REPO="${1:?usage: scripts/protect-main.sh OWNER/REPO}"
command -v gh >/dev/null || { echo "gh CLI is required" >&2; exit 1; }

CHECKS=(
  "1. Code commit"
  "2. Secret scanning (Gitleaks)"
  "3. Linting (ESLint + ShellCheck)"
  "4. Format check (Prettier)"
  "5. Dockerfile lint (Hadolint)"
  "6. Unit tests (Jest + coverage)"
  "7. Static analysis (SonarCloud)"
  "8. Dependency scan (Snyk)"
  "9. Build images (Docker multi-stage)"
  "10. Image scan (Trivy)"
)

checks_json="$(printf '%s\n' "${CHECKS[@]}" | jq -R '{context: ., app_id: 15368}' | jq -s .)"

echo "==> Protecting main on ${REPO}"
jq -n --argjson checks "$checks_json" '{
  required_status_checks: { strict: true, checks: $checks },
  enforce_admins: true,
  required_pull_request_reviews: {
    required_approving_review_count: 1,
    dismiss_stale_reviews: true,
    require_code_owner_reviews: true
  },
  restrictions: null,
  required_conversation_resolution: true,
  allow_force_pushes: false,
  allow_deletions: false
}' | gh api --method PUT "repos/${REPO}/branches/main/protection" --input - >/dev/null
echo "    done"

echo "==> Creating the production environment (main branch only)"
gh api --method PUT "repos/${REPO}/environments/production" --input - >/dev/null <<'JSON'
{ "deployment_branch_policy": { "protected_branches": true, "custom_branch_policies": false } }
JSON
echo "    done"

echo "==> Enabling Dependabot alerts and security updates"
gh api --method PUT "repos/${REPO}/vulnerability-alerts" >/dev/null
gh api --method PUT "repos/${REPO}/automated-security-fixes" >/dev/null
echo "    done"

echo "Branch protection now requires these checks:"
printf '  - %s\n' "${CHECKS[@]}"
