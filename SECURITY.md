# Security

This document lists the security controls in this project and records **every finding** reported by
the pipeline scanners with its resolution. Policy: findings are fixed; if a finding cannot be fixed it
is documented below with a reason, an owner and a review date. Disabling a scanner or lowering its
threshold is not allowed.

## Reporting a vulnerability

Do not open a public issue. Message the group in the private group channel or use GitHub's
"Report a vulnerability" (private advisory) on this repository.

## Pipeline security gates

| Stage | Tool | Gate (fails the pipeline and blocks the merge) |
| ----- | ---- | ---------------------------------------------- |
| 2 | Gitleaks | any secret in the **full git history** |
| 7 | SonarCloud | quality gate failed (bugs, vulnerabilities, security hotspots, coverage on new code) |
| 8 | Snyk | any **high or critical** vulnerable dependency (all three `package-lock.json` files) |
| 8 | Dependabot | runs alongside Snyk: alerts + automatic security-update PRs (which go through the same pipeline) |
| 10 | Trivy | any **HIGH or CRITICAL** OS/library CVE with a fix available in either image |

Trivy uses `--ignore-unfixed`: CVEs with no released fix cannot be remediated by us and would block every
build until upstream ships a patch. They are still visible in the ECR scan-on-push results and are
re-checked on every build — as soon as a fix exists, Trivy fails the build and we must update.

## Controls

**Code and supply chain**
- All GitHub Actions pinned to full commit SHAs; Gitleaks binary verified against its release checksum;
  Docker Compose binary on instances verified with a pinned SHA-256.
- Base images pinned to exact versions (`node:24.22.3-alpine3.24`, `nginxinc/nginx-unprivileged:1.30.6-alpine3.24`,
  `postgres:17.12-alpine3.24`); never `latest`.
- `npm ci --ignore-scripts` everywhere: lockfiles are respected and install scripts are not executed.
- The image pushed to ECR is the exact tarball scanned by Trivy (built once in stage 9).
- ECR tag immutability: a released tag can never be overwritten.

**Containers**
- Multi-stage builds; runtime images contain no compilers, no tests, and (api) no npm/npx/corepack.
- Non-root users: api runs as `node` (uid 1000), web as nginx uid 101 on port 8080.
- `read_only` root filesystem, `no-new-privileges`, memory limits in Compose.
- `.dockerignore` keeps `.env`, keys, tests and `node_modules` out of build contexts.

**Application**
- Parameterised SQL only; input validation with length/enum limits; 10 kB JSON body limit.
- Output escaping in the frontend (`escapeHtml`) and a strict Content-Security-Policy (`script-src 'self'`).
- Security headers (`X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`), `x-powered-by` and
  nginx version hidden; internal errors never leak details to clients.
- TLS to PostgreSQL verified against the RDS CA bundle (`rejectUnauthorized: true`).

**AWS**
- No long-lived AWS keys: GitHub Actions uses OIDC; the trust policies are pinned to this repository's
  `main` branch (CI role) and `production` environment (deploy role).
- Separate least-privilege roles for CI, deployment and EC2 instances (see README §8).
- Secrets: DB password generated and stored by RDS in **AWS Secrets Manager**; release config in **SSM
  Parameter Store**; SaaS tokens in **GitHub Secrets**.
- Network: instances in private subnets, security groups admit traffic **only from the ALB**; DB only from
  the app SG; data subnets have no internet route. **SSH closed** (no port 22, no key pair) — access via
  **SSM Session Manager**.
- IMDSv2 required with hop limit 1 (containers cannot reach instance credentials); EBS, RDS and ECR
  encrypted at rest.

## Findings register

Record every finding here, including ones that were fixed (this is evidence for the report).

| Date | Scanner | Finding | Severity | Resolution | Status | Owner |
| ---- | ------- | ------- | -------- | ---------- | ------ | ----- |
| _yyyy-mm-dd_ | _e.g. Trivy_ | _CVE-XXXX-YYYY in libfoo 1.2 (api image)_ | _HIGH_ | _bumped base image to …_ | _Fixed_ | _name_ |
| _yyyy-mm-dd_ | _Gitleaks_ | _test secret added on branch `test/gitleaks-demo` (demo of a blocked PR)_ | _—_ | _PR closed, branch deleted, key never valid_ | _Fixed_ | _name_ |

### Accepted / deferred findings

Each entry here must also appear in `.trivyignore` (Trivy) or `.snyk` (Snyk) with an expiry date.

| ID | Scanner | Why it cannot be fixed now | Mitigation | Review by | Owner |
| -- | ------- | -------------------------- | ---------- | --------- | ----- |
| _none_ | | | | | |
