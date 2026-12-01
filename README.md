# TaskApp — DevSecOps on AWS

A small task tracker (web frontend + REST API + PostgreSQL) used to demonstrate a complete
DevSecOps workflow: a 12-stage security-gated pipeline, immutable versioned images in Amazon ECR,
a multi-AZ Auto Scaling deployment behind an Application Load Balancer, rolling deploys with
automatic rollback, and CloudWatch monitoring with alarms.

> **Live link:** <http://taskapp-alb-887855420.ap-southeast-2.elb.amazonaws.com> (AWS region `ap-southeast-2`, Sydney)
> **Repository:** <https://github.com/Ahmadshahzad069/taskapp-devsecops>
> **Architecture diagram:** [docs/architecture.svg](docs/architecture.svg)

---

## Contents

1. [Architecture](#1-architecture)
2. [Repository layout](#2-repository-layout)
3. [Run the stack locally](#3-run-the-stack-locally)
4. [The DevSecOps pipeline](#4-the-devsecops-pipeline)
5. [Deploy to AWS from scratch](#5-deploy-to-aws-from-scratch)
6. [Infrastructure configuration (how to rebuild it)](#6-infrastructure-configuration)
7. [Network design](#7-network-design)
8. [Security and IAM](#8-security-and-iam)
9. [Observability](#9-observability)
10. [Operations: deploy, rollback, scale, chaos](#10-operations)
11. [Tear everything down](#11-tear-everything-down)
12. [Branching strategy and collaboration](#12-branching-strategy-and-collaboration)

---

## 1. Architecture

![Architecture](docs/architecture.svg)

```mermaid
flowchart LR
  user((User)) -->|HTTP :80| alb[Application Load Balancer<br/>public subnets, 2 AZs]
  alb -->|"/*  → :8080"| web1[web container]
  alb -->|"/api/* → :3000"| api1[api container]
  subgraph asg[Auto Scaling Group — private app subnets, AZ-a + AZ-b]
    web1
    api1
  end
  api1 -->|TLS :5432| rds[(RDS PostgreSQL<br/>private data subnets)]
  asg -->|via NAT| ecr[(Amazon ECR)]
  asg --> ssm[SSM Parameter Store<br/>image tags + compose]
  asg --> sm[Secrets Manager<br/>DB credentials]
  asg --> cw[CloudWatch Logs + Metrics]
  cw --> alarms[Alarms] --> sns[SNS email]
```

| Service | Tech | Port | Health endpoint | Image |
| ------- | ---- | ---- | --------------- | ----- |
| `web` | static HTML/JS served by `nginx-unprivileged` | 8080 | `GET /healthz` | `taskapp-web` |
| `api` | Node.js 24 + Express 5 | 3000 | `GET /api/health` (liveness), `GET /api/ready` (DB) | `taskapp-api` |
| `db` | PostgreSQL 17 (container locally, Amazon RDS on AWS) | 5432 | `pg_isready` | — |

Each service has its own `Dockerfile`, `package.json`, lockfile, tests and ECR repository, so it can be
built and deployed independently (`scripts/deploy.sh --api-tag vX.Y.Z` deploys only the api).

## 2. Repository layout

```
.github/
  workflows/ci.yml          12-stage DevSecOps pipeline (CI on every push/PR, CD on main)
  workflows/rollback.yml    manual rollback to any image tag
  dependabot.yml            Dependabot (npm, Docker, GitHub Actions)
  CODEOWNERS, pull_request_template.md
services/
  api/                      Express API, Jest tests, Dockerfile, .dockerignore
  web/                      static frontend, nginx.conf, Jest tests, Dockerfile, .dockerignore
infra/
  bootstrap.yml             ECR repos, GitHub OIDC provider, CI + deploy IAM roles
  app.yml                   VPC, subnets, NAT, SGs, ALB, launch template, ASG, RDS, CloudWatch, SNS, Budget
scripts/
  build-and-test.sh         run the pipeline checks locally
  smoke-test.sh             post-deployment smoke test (pipeline stage 12)
  deploy.sh                 rolling deploy + automatic rollback (pipeline stage 12)
  infra-up.sh / infra-down.sh   create / destroy the whole AWS environment
  load-test.sh              k6 load test for the scaling demo
  chaos-terminate.sh        failure-tolerance demo (kills an instance under traffic)
  protect-main.sh           branch protection + production environment via gh
load-test/k6.js             k6 scenario
docker-compose.yml          local stack (web + api + postgres)
docker-compose.prod.yml     production variant run on every EC2 instance
SECURITY.md                 security controls and every scanner finding with its resolution
docs/                       architecture diagram, demo runbook, incident note, findings report
```

## 3. Run the stack locally

Requirements: Docker Desktop (or Docker Engine + Compose v2). Node.js 24 only if you want to run
tests/linters outside Docker.

```bash
docker compose up --build
```

Open <http://localhost:8080>. The API is also exposed on <http://localhost:3000/api/health>.
Optional: `cp .env.example .env` to change the local database password or port.

Run all pipeline checks locally before pushing (Gitleaks, ESLint, ShellCheck, Prettier, Hadolint, Jest,
npm audit/Snyk, image build, Trivy):

```bash
./scripts/build-and-test.sh
```

Stop and delete local data: `docker compose down -v`.

## 4. The DevSecOps pipeline

Defined in [.github/workflows/ci.yml](.github/workflows/ci.yml). Every stage is a separate job that
`needs:` the previous one, so a failure stops everything after it. Stages 1–10 run on every push and
pull request and are **required status checks** on `main`; stages 11–12 run only on pushes to `main`
(i.e. merged PRs).

| # | Job | Tool | Fails when |
| - | --- | ---- | ---------- |
| 1 | Code commit | git / branch policy | PR branch is not `feature/*`, `fix/*`, `hotfix/*`, `chore/*`, `docs/*`, `test/*` |
| 2 | Secret scanning | Gitleaks 8.30 (checksum-verified), **full history** (`fetch-depth: 0`) | any secret is found |
| 3 | Linting | ESLint 10 (+ ShellCheck for all scripts) | any error or warning |
| 4 | Format check | `prettier --check` | any unformatted file |
| 5 | Dockerfile lint | Hadolint (`failure-threshold: warning`) | any warning |
| 6 | Unit tests | Jest 30 with coverage (thresholds: 80 % lines, 70 % branches) | a test fails or coverage drops |
| 7 | Static analysis | SonarCloud (`sonar.qualitygate.wait=true`) | the quality gate fails |
| 8 | Dependency scan | Snyk (`--severity-threshold=high`, all 3 lockfiles) + Dependabot | a high/critical vulnerability |
| 9 | Build images | Docker multi-stage builds, saved as artifacts | the build fails |
| 10 | Image scan | Trivy 0.76 on the exact built image (`HIGH,CRITICAL`) | a fixable high/critical CVE |
| 11 | Push images | ECR via GitHub OIDC (CI role) | — |
| 12 | Rolling deploy | ASG instance refresh + `smoke-test.sh`; auto-rollback on failure | refresh or smoke test fails |

**Versioning.** Every image is pushed with two immutable tags: the full commit SHA and a semantic
version `vMAJOR.MINOR.PATCH`, where MAJOR.MINOR come from the [VERSION](VERSION) file and PATCH is the
workflow run number (e.g. `v1.0.42`). Bump `VERSION` for a new minor/major release. `latest` is
never used. The image that is pushed is the exact tarball that Trivy scanned in stage 10.

All third-party actions are pinned to full commit SHAs (Dependabot keeps them updated).

## 5. Deploy to AWS from scratch

### Prerequisites

* AWS account with admin access for the initial setup, AWS CLI v2, Docker, `jq`, `git`, `gh`.
* A GitHub repository containing this code (the group's repo).
* Accounts on [SonarCloud](https://sonarcloud.io) and [Snyk](https://snyk.io) (both free for public repos).

### Step 1 — GitHub configuration

1. **SonarCloud:** import the repository, **turn off Automatic Analysis** (Administration → Analysis
   Method), create a token.
2. **Snyk:** Account settings → copy the API token.
3. Repository → Settings → Secrets and variables → Actions:

   | Type | Name | Value |
   | ---- | ---- | ----- |
   | Secret | `SONAR_TOKEN` | SonarCloud token |
   | Secret | `SNYK_TOKEN` | Snyk token |
   | Variable | `SONAR_ORGANIZATION` | your SonarCloud organization key |
   | Variable | `SONAR_PROJECT_KEY` | your SonarCloud project key |
   | Variable | `AWS_REGION` | e.g. `us-east-1` (step 2 can set the AWS ones for you) |
   | Variable | `AWS_CI_ROLE_ARN` | output `CiRoleArn` of `taskapp-bootstrap` |
   | Variable | `AWS_DEPLOY_ROLE_ARN` | output `DeployRoleArn` of `taskapp-bootstrap` |

   Add `SONAR_TOKEN` and `SNYK_TOKEN` under **Dependabot secrets** too, so Dependabot PRs can pass CI.
4. Edit [.github/CODEOWNERS](.github/CODEOWNERS) with your team or members' usernames.

### Step 2 — Create the AWS environment

```bash
aws configure            # or aws sso login - an admin profile, used only for setup
git add -A && git commit -m "Initial commit" && git push -u origin main
./scripts/infra-up.sh --github-repo OWNER/REPO --alert-email you@example.com --region us-east-1 --configure-github
```

This deploys `taskapp-bootstrap`, pushes a first image (`v1.0.0` + commit SHA) if ECR is empty, seeds
the SSM release parameters, deploys `taskapp-app` (≈15 min, RDS is the slow part), writes the GitHub
variables and finishes with the smoke test. It prints the **live link** and the dashboard URL.
Confirm the SNS subscription email. Use `--oidc-provider-exists` if your account already has the GitHub
OIDC provider.

### Step 3 — Protect `main`

Run this after the pipeline has run at least once (so GitHub knows the check names):

```bash
./scripts/protect-main.sh OWNER/REPO
```

It requires PRs with one approving review (CODEOWNERS), dismisses stale approvals, requires
stages 1–10 to pass, blocks force pushes and direct pushes (also for admins), creates the `production`
environment (only `main` can deploy) and enables Dependabot alerts and security updates.

From now on every merged PR deploys automatically.

## 6. Infrastructure configuration

All infrastructure is defined in two CloudFormation templates and created with the AWS CLI
(`aws cloudformation deploy`, wrapped by `scripts/infra-up.sh`). The templates are the
authoritative documentation; the table below summarises every choice.

| Component | Configuration | Why |
| --------- | ------------- | --- |
| **VPC** | `10.20.0.0/16`, DNS support + hostnames on | room for many /24 subnets; DNS needed for RDS endpoint |
| **Subnets** | 2 AZs × 3 tiers (public, app, data), each `/24` — see [§7](#7-network-design) | tier isolation, HA across AZs |
| **Internet gateway** | attached to the VPC, only public route table uses it | only the ALB and NAT are internet-facing |
| **NAT gateway** | 1 in public-a (default) or 1 per AZ (`NatGatewayPerAz=true`) | private instances need outbound HTTPS to ECR/SSM/CloudWatch; one NAT saves ~$32/month — trade-off documented below |
| **Route tables** | public: `0.0.0.0/0 → IGW`; app-a/app-b: `0.0.0.0/0 → NAT`; data: local only | data tier has no internet path at all |
| **Security groups** | ALB: 80 from internet, egress only to app SG 8080/3000. App: 8080/3000 from ALB SG only, egress 443 + 5432 to DB SG, **no port 22**. DB: 5432 from app SG only, no egress | instances accept traffic only from the load balancer |
| **ALB** | internet-facing, public-a + public-b, HTTP :80, default → web TG, rule `/api/*` → api TG, drops invalid headers | path-based routing to two independent services |
| **Target groups** | web :8080 `/healthz`, api :3000 `/api/health`; interval 15 s, healthy 2, unhealthy 3, deregistration delay 30 s | fast detection, quick but graceful drain during deploys |
| **Launch template** | Amazon Linux 2023 (latest via SSM public parameter), `t3.micro`, 10 GB gp3 encrypted, IMDSv2 required with hop limit 1, detailed monitoring, no key pair, instance profile, user-data bootstrap | small + cheap, no SSH, containers cannot steal instance credentials |
| **User data** | installs Docker, Compose (checksum-verified) and CloudWatch agent; reads image tags + compose file from SSM and DB credentials from Secrets Manager; `docker compose up -d` | instances are immutable and self-configuring; a new instance always runs the current release |
| **Auto Scaling Group** | app-a + app-b, min 2 / max 4, ELB health checks, grace 240 s, warm-up 180 s, 1-minute group metrics, attached to both TGs | survives an AZ or instance failure, replaces unhealthy instances |
| **Scaling policies** | target tracking: ASG average CPU 50 % **and** ALB request count per api target 200/min | scale out on whichever signal is hot; scale in when both are calm |
| **RDS** | PostgreSQL 17.11, `db.t4g.micro`, 20 GB gp3 encrypted, data subnets in both AZs, not public, password managed by RDS in Secrets Manager, logs exported to CloudWatch, Multi-AZ optional (`DbMultiAz=true`) | managed DB, no credentials anywhere in code |
| **ECR** | `taskapp-api`, `taskapp-web`: **tag immutability on**, scan on push, keep last 30 images | versioned, tamper-proof releases |
| **SSM parameters** | `/taskapp/web/image_tag`, `/taskapp/api/image_tag`, `/taskapp/compose` | the "release" the instances run |
| **CloudWatch** | log groups `/taskapp/web`, `/taskapp/api`, `/taskapp/instance` (14 days); dashboard; 6 alarms → SNS email | see [§9](#9-observability) |
| **Budget** | monthly cost budget (default $40) with 50 %/80 % actual and 100 % forecast email alerts | cost control |

**Cost estimate (us-east-1, running 24/7):** NAT ≈ $1.10/day, ALB ≈ $0.60/day, 2 × t3.micro ≈ $0.55/day,
RDS t4g.micro ≈ $0.40/day → **≈ $2.70/day**. Scale down when not testing (see [§10](#10-operations)).

## 7. Network design

| Subnet | AZ | CIDR | Route | Contains |
| ------ | -- | ---- | ----- | -------- |
| public-a | AZ 1 | 10.20.0.0/24 | 0.0.0.0/0 → IGW | ALB node, NAT gateway |
| public-b | AZ 2 | 10.20.1.0/24 | 0.0.0.0/0 → IGW | ALB node (+ NAT b if enabled) |
| app-a | AZ 1 | 10.20.10.0/24 | 0.0.0.0/0 → NAT | EC2 instances (ASG) |
| app-b | AZ 2 | 10.20.11.0/24 | 0.0.0.0/0 → NAT (b or a) | EC2 instances (ASG) |
| data-a | AZ 1 | 10.20.20.0/24 | local only | RDS primary |
| data-b | AZ 2 | 10.20.21.0/24 | local only | RDS standby (Multi-AZ) / subnet group |

**Why three tiers?** Only the load balancer is reachable from the internet. Instances have no public IP
and are reachable only from the ALB security group. The database subnets have no route to the internet
in either direction, and the DB security group only admits the app security group.

**NAT trade-off.** With the default single NAT gateway, losing AZ 1 would also stop instances in AZ 2
from pulling new images (running containers keep serving). Set `NatGatewayPerAz=true` for fully
zone-independent egress at roughly double the NAT cost.

**How services find each other**

* **Internet → services:** the ALB listener routes by path: `/api/*` → api target group (port 3000),
  everything else → web target group (port 8080). Both target groups contain every instance in the ASG.
* **Browser → API:** the frontend only uses relative URLs (`/api/tasks`), so the same build works locally
  and on AWS without configuration.
* **Locally (Docker Compose):** services resolve each other by name on user-defined networks. `edge`
  holds web + api; `data` (internal, no outbound) holds api + db. nginx proxies `/api/` to `api:3000`.
  The database is not reachable from web.
* **API → database:** on AWS the instance user-data writes the RDS endpoint into the container
  environment; the connection uses TLS verified against the RDS CA bundle.

## 8. Security and IAM

See [SECURITY.md](SECURITY.md) for the full list of controls and every scanner finding.

**Three separate least-privilege roles, no long-lived AWS keys anywhere:**

| Role | Assumed by | Can do |
| ---- | ---------- | ------ |
| `taskapp-github-ci` | GitHub Actions via OIDC, **only** `repo:OWNER@OWNER_ID/REPO@REPO_ID:ref:refs/heads/main` | push to the two ECR repos |
| `taskapp-github-deploy` | GitHub Actions via OIDC, **only** jobs in the `production` environment | read/write `/taskapp/*` SSM params, start/cancel instance refresh on `taskapp-asg`, read stack outputs, describe images |
| `taskapp-ec2-instance` | EC2 instances | pull from the two ECR repos, read `/taskapp/*` params and the DB secret, write container logs, SSM Session Manager, CloudWatch agent |

OIDC trust policy (CI role) — screenshot this from IAM for the submission:

GitHub now puts the immutable numeric owner and repository IDs into the OIDC subject
(`OWNER@OWNER_ID/REPO@REPO_ID`), so a deleted and re-created repository with the same name cannot
assume the role. `scripts/infra-up.sh` looks the IDs up with `gh api`.

```json
{
  "Effect": "Allow",
  "Principal": { "Federated": "arn:aws:iam::<ACCOUNT>:oidc-provider/token.actions.githubusercontent.com" },
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Condition": {
    "StringEquals": {
      "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
      "token.actions.githubusercontent.com:sub": "repo:Ahmadshahzad069@114825181/taskapp-devsecops@1477850025:ref:refs/heads/main"
    }
  }
}
```

**Where secrets live:** SonarCloud/Snyk tokens → GitHub Secrets. AWS access → short-lived OIDC
credentials. DB password → generated by RDS, stored in AWS Secrets Manager, read by instances at boot.
Release config → SSM Parameter Store. Nothing sensitive is in the repository (enforced by Gitleaks).

**Shell access:** port 22 is closed and there is no key pair. Use Session Manager:

```bash
aws ssm start-session --target i-0123456789abcdef0
```

## 9. Observability

* **Dashboard** `taskapp-overview` (CloudWatch): request rate, 4xx/5xx errors, latency p50/p95/p99,
  CPU (ASG + RDS), memory (CloudWatch agent), in-service/desired instances, healthy/unhealthy targets,
  alarm status, and a Logs Insights table of recent api errors and slow requests.
* **Centralised logs:** every container logs JSON to stdout → Docker `awslogs` driver → `/taskapp/web`
  and `/taskapp/api` (one stream per instance). Instance bootstrap logs → `/taskapp/instance`. RDS logs →
  `/aws/rds/instance/taskapp-db/postgresql`.
* **Alarms → SNS email** (`taskapp-alerts` topic):

  | Alarm | Condition |
  | ----- | --------- |
  | `taskapp-high-5xx-error-rate` | target 5xx > 10/min for 2 min |
  | `taskapp-alb-5xx` | ALB-generated 5xx > 5/min for 2 min |
  | `taskapp-api-unhealthy-targets` | any unhealthy api target for 2 min |
  | `taskapp-web-unhealthy-targets` | any unhealthy web target for 2 min |
  | `taskapp-high-p95-latency` | p95 latency > 1 s for 3 min |
  | `taskapp-api-error-logs` | > 5 `level=error` api log lines in 1 min (log metric filter) |

Useful Logs Insights query:

```
fields @timestamp, @logStream, method, path, status, durationMs, error
| filter status >= 500 or level = "error"
| sort @timestamp desc
```

## 10. Operations

| Task | How |
| ---- | --- |
| Deploy a change | open a PR from `feature/*` → review → merge. Stages 11–12 push and roll out automatically. |
| Manual rollback | Actions → **Manual rollback** → enter `v1.0.41` (or a SHA) and choose both/api/web |
| Deploy one service from a laptop | `AWS_REGION=us-east-1 ./scripts/deploy.sh --api-tag v1.0.41` |
| Load test (scaling demo) | `./scripts/load-test.sh http://<alb-dns> --rps 60 --duration 12m` |
| Failure-tolerance demo | `./scripts/chaos-terminate.sh http://<alb-dns>` |
| Shell on an instance | `aws ssm start-session --target <instance-id>` |
| Save money when idle | `aws autoscaling update-auto-scaling-group --auto-scaling-group-name taskapp-asg --min-size 0 --desired-capacity 0` and `aws rds stop-db-instance --db-instance-identifier taskapp-db` (restore with min 2 and `start-db-instance`). **Keep it running during the grading period.** |

How the rolling deploy works ([scripts/deploy.sh](scripts/deploy.sh)): it records the current image
tags and compose file, writes the new tags to SSM, and starts an ASG **instance refresh** with
`MinHealthyPercentage=100, MaxHealthyPercentage=150`: new instances are launched first, must pass both
ALB health checks, and only then are old ones drained (30 s) and terminated — capacity never drops.
Then `smoke-test.sh` waits until every request reports the new version and runs a CRUD round trip. If
the refresh or the smoke test fails, the script restores the previous tags and compose file, refreshes
again, re-runs the smoke test and fails the job.

Step-by-step instructions for every demo and screenshot required by the brief are in
[docs/demo-runbook.md](docs/demo-runbook.md).

## 11. Tear everything down

**Only after grading is complete:**

```bash
./scripts/infra-down.sh --region us-east-1
```

Deletes the app stack (ASG, ALB, NAT, RDS without a final snapshot, VPC, alarms, dashboard, budget),
the SSM parameters, and the bootstrap stack (ECR repositories including images, OIDC provider, roles).
Locally: `docker compose down -v`.

## 12. Branching strategy and collaboration

Trunk-based with short-lived branches — details in [CONTRIBUTING.md](CONTRIBUTING.md).

* `main` is always deployable and protected: no direct pushes, PR + 1 approving review from another
  group member, all 10 CI checks must pass, branch must be up to date.
* Work happens on `feature/<short-name>`, `fix/<short-name>`, `hotfix/…`, `chore/…`, `docs/…`, `test/…`.
* Merging to `main` = releasing to production.

### Team

Roll numbers are listed in the submitted report (`GroupX.pdf`). The ownership split below is a
proposal; adjust it to match who actually did what.

| Member | GitHub | Owns |
| ------ | ------ | ---- |
| Ahmad Shahzad | `Ahmadshahzad069` | AWS infrastructure (VPC, ALB, ASG, RDS), IAM / OIDC |
| Muhammad Hassan Lodhi | `mhassanlodhi` | Application (api + web) and unit tests |
| Syed Muhammad Mazan | `mazvnx` | Containers, Compose, CI pipeline and security scanners |
| Sarmad Irfan | `sarmad0324` | Monitoring, alarms, load + chaos tests, incident note |
| Natiq Ali | `natiqali` | Deployment / rollback scripts, documentation, diagram |
