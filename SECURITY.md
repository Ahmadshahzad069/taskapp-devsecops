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

Every finding reported by the scanners, with its resolution. First SonarCloud analysis: 2026-12-01
(13 security + 2 reliability issues on commit 5d44b52).

| Date | Scanner | Finding | Severity | Resolution | Status |
| ---- | ------- | ------- | -------- | ---------- | ------ |
| 2026-11-30 | Local run (Docker) | nginx `log_format` inside `server {}` — web container crash-looped | — | moved to http context (`services/web/nginx.conf`) | Fixed |
| 2026-12-01 | Trivy (stage 10) | api image: OpenSSL CVE-2026-124709 (libcrypto3 3.5.9-r0) — published between two pipeline runs, failed the next run | HIGH | installed the patched libcrypto3/libssl3 3.5.9-r2, pinned | Fixed |
| 2026-12-01 | Trivy (stage 10) | web image: 26 HIGH/CRITICAL CVEs with fixes (nginx 1.30.6, libxml2, libxslt, expat, curl, musl, zlib, brotli) — upstream base image not rebuilt since 2026-10-19 | 5 CRITICAL, 21 HIGH | removed unused nginx modules (geoip, image-filter, njs, xslt → drops libxml2/libxslt/expat) and installed the patched Alpine packages, pinned (nginx 1.30.8 etc.); Trivy now 0 | Fixed |
| 2026-12-01 | SonarCloud S6329 | Launch template did not explicitly disable public IPs | Blocker | `NetworkInterfaces[0].AssociatePublicIpAddress: false` | Fixed |
| 2026-12-01 | SonarCloud S6327 | SNS topic not encrypted | Low | customer-managed KMS key (rotation on) with a key policy that lets CloudWatch publish | Fixed |
| 2026-12-01 | SonarCloud S6258 | ALB access logging disabled | Medium | access logs to a private, encrypted, versioned S3 bucket (14-day lifecycle, TLS-only policy) | Fixed |
| 2026-12-01 | SonarCloud S6504 ×2 | Web image files owned by the runtime user (could modify its own config/content) | Low | files copied as root-owned, readable by uid 101 | Fixed |
| 2026-12-01 | SonarCloud S6506 ×2 | `curl` in CI could follow redirects to non-HTTPS URLs | Medium | `--proto '=https' --tlsv1.2` | Fixed |
| 2026-12-01 | SonarCloud S6505 ×4 | `npx` can install packages on demand | Medium | CI: pinned Snyk binary with SHA-256 check; script: local `node_modules/.bin` tools, Snyk only if installed | Fixed |
| 2026-12-01 | SonarCloud S9383 ×2 | Floating promises in `main.js` | Medium (reliability) | marked with `void` (errors are already handled inside the functions) | Fixed |
| 2026-12-01 | SonarCloud S6364 | RDS backup retention 1 day | Medium | tried 7 days — rejected by AWS: account is on the free plan, max 1 day | Accepted (see below) |
| 2026-12-01 | SonarCloud S5332 | ALB listener uses clear-text HTTP | Low | needs a domain + ACM certificate | Accepted (see below) |
| 2026-12-01 | SonarCloud S6258 | The new ALB access-log bucket has no S3 server access logging of its own | Medium | logging it would need another bucket that raises the same finding | Accepted (see below) |

### Accepted / deferred findings

| Finding | Why it cannot be fixed now | Mitigation | Fix when |
| ------- | -------------------------- | ---------- | -------- |
| S5332 — HTTP (not HTTPS) listener on the ALB | TLS on an ALB needs an ACM certificate, which needs a domain name we own; the course deployment uses the ALB's AWS hostname | no credentials or personal data are handled by the app; all traffic behind the ALB stays inside the VPC; the DB connection is TLS-verified | add a Route 53 domain + ACM certificate, an HTTPS :443 listener and an HTTP → HTTPS redirect |
| S6364 — 1-day RDS backup retention | the AWS account is on the free plan, which rejects retention > 1 day (verified: stack update failed with "exceeds the maximum available to free tier customers") | daily automated snapshot is kept; data is non-critical demo data | upgrade the account plan and set `BackupRetentionPeriod: 7` |
| S6258 — no server access logging on the ALB log bucket | access-logging a log bucket requires a second bucket, which would itself need logging (the finding repeats forever); AWS advises against logging a bucket to itself | bucket is private (all public access blocked), TLS-only policy, SSE-S3 encrypted, versioned, writable only by the regional ELB log-delivery account; CloudTrail records management API calls | central log-archive account with S3 access logs if this became a multi-account setup |
