#!/usr/bin/env bash
# Runs the CI quality and security checks locally before you push, in the
# same order as the pipeline (stages 2-10, minus the SaaS-only SonarCloud
# and Snyk stages unless SNYK_TOKEN is set).
#
# Usage: scripts/build-and-test.sh [--skip-docker]
#   --skip-docker   skip Gitleaks/Hadolint/Trivy containers and image builds
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

SKIP_DOCKER=false
[[ "${1:-}" == "--skip-docker" ]] && SKIP_DOCKER=true

GITLEAKS_IMAGE="zricethezav/gitleaks:v8.30.1"
HADOLINT_IMAGE="hadolint/hadolint:v2.15.1"
TRIVY_IMAGE="aquasec/trivy:0.76.2"

step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok() { printf '\033[1;32m    ok\033[0m %s\n' "$*"; }
skip() { printf '\033[1;33m    skipped\033[0m %s\n' "$*"; }

if [[ "$SKIP_DOCKER" == false ]] && ! docker info >/dev/null 2>&1; then
  echo "Docker is not running; re-run with --skip-docker or start Docker." >&2
  exit 1
fi

step "2. Secret scanning (Gitleaks, full history)"
if [[ "$SKIP_DOCKER" == true ]]; then
  skip "gitleaks (docker disabled)"
elif [[ -d .git ]]; then
  docker run --rm -v "${REPO_ROOT}:/repo" -w /repo "$GITLEAKS_IMAGE" \
    git --redact --verbose --exit-code 1 /repo
  ok "no secrets found"
else
  skip "not a git repository yet"
fi

step "Installing dependencies"
npm ci --ignore-scripts --no-audit --no-fund >/dev/null
(cd services/api && npm ci --ignore-scripts --no-audit --no-fund >/dev/null)
(cd services/web && npm ci --ignore-scripts --no-audit --no-fund >/dev/null)
ok "npm ci"

step "3. Linting (ESLint + ShellCheck)"
./node_modules/.bin/eslint . --max-warnings 0
ok "eslint"
if command -v shellcheck >/dev/null; then
  shellcheck scripts/*.sh
  ok "shellcheck"
elif [[ "$SKIP_DOCKER" == false ]]; then
  docker run --rm -v "${REPO_ROOT}:/mnt" -w /mnt koalaman/shellcheck:v0.11.0 scripts/*.sh
  ok "shellcheck (docker)"
else
  skip "shellcheck not installed"
fi

step "4. Format check (Prettier)"
./node_modules/.bin/prettier --check . >/dev/null
ok "prettier"

step "5. Dockerfile lint (Hadolint)"
if [[ "$SKIP_DOCKER" == true ]]; then
  skip "hadolint (docker disabled)"
else
  for svc in api web; do
    docker run --rm -i -v "${REPO_ROOT}/.hadolint.yaml:/.config/hadolint.yaml:ro" "$HADOLINT_IMAGE" \
      hadolint --config /.config/hadolint.yaml - <"services/${svc}/Dockerfile"
    ok "hadolint ${svc}"
  done
fi

step "6. Unit tests with coverage (Jest)"
(cd services/api && npm test --silent)
(cd services/web && npm test --silent)
ok "jest"

step "7. Static analysis (SonarCloud)"
skip "runs in CI only (needs SONAR_TOKEN)"

step "8. Dependency scan (Snyk)"
if [[ -n "${SNYK_TOKEN:-}" ]] && command -v snyk >/dev/null; then
  snyk test --all-projects --detection-depth=3 --exclude=node_modules --severity-threshold=high
  ok "snyk"
else
  npm audit --audit-level=high --omit=dev --prefix services/api
  npm audit --audit-level=high --omit=dev --prefix services/web
  ok "npm audit (install the snyk CLI and set SNYK_TOKEN to run Snyk instead)"
fi

if [[ "$SKIP_DOCKER" == true ]]; then
  step "9-10. Image build and scan"
  skip "docker disabled"
  exit 0
fi

step "9. Build images (multi-stage)"
for svc in api web; do
  docker build -q --build-arg APP_VERSION=local -t "taskapp-${svc}:local" "services/${svc}" >/dev/null
  ok "taskapp-${svc}:local ($(docker image inspect "taskapp-${svc}:local" --format '{{.Size}}' | awk '{printf "%.0f MB", $1/1024/1024}'))"
done

step "10. Image scan (Trivy, HIGH/CRITICAL)"
for svc in api web; do
  docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v "${REPO_ROOT}/.trivyignore:/.trivyignore:ro" \
    "$TRIVY_IMAGE" image --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed \
    --ignorefile /.trivyignore --exit-code 1 --quiet "taskapp-${svc}:local"
  ok "trivy ${svc}"
done

printf '\n\033[1;32mAll local checks passed.\033[0m Run the stack with: docker compose up --build\n'
