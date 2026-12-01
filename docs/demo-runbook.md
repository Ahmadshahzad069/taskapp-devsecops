# Demo runbook and screenshot checklist

Step-by-step instructions to produce every piece of evidence the brief asks for. Save screenshots in
`docs/screenshots/` with the file names below so they are easy to drop into `GroupX.pdf`.

Set these once in your terminal:

```bash
export AWS_REGION=us-east-1
export APP_URL="$(aws cloudformation describe-stacks --stack-name taskapp-app \
  --query "Stacks[0].Outputs[?OutputKey=='AppUrl'].OutputValue" --output text)"
echo "$APP_URL"
```

---

## 1. CI run with every stage as a separate job — `01-ci-stages.png`

Open a PR from any `feature/*` branch. Actions → the run → screenshot the graph showing jobs
1 → 10 (and 11 → 12 on the merge run to `main`).

## 2. A security stage failing and blocking a PR — `02-security-gate-blocked.png`

Demonstrate a vulnerable dependency being blocked by Snyk (this is also what you will show live in
the viva):

```bash
git switch -c test/vulnerable-dependency
cd services/api && npm install lodash@4.17.20 && cd ../..   # known HIGH: command injection (CVE-2021-23337)
git commit -am "test: add vulnerable lodash to demonstrate the Snyk gate"
git push -u origin test/vulnerable-dependency
```

Open a PR. Stage **8. Dependency scan (Snyk)** fails, stages 9–10 are skipped, and the PR shows
"Merging is blocked". Screenshot the failed job log and the blocked merge box. Then close the PR and
delete the branch (record the finding in SECURITY.md as fixed).

Alternative (Trivy): change a Dockerfile base image to an old one such as `node:18.0.0-alpine3.15`
→ stage 10 fails with HIGH/CRITICAL CVEs.

> Do not demonstrate Gitleaks with anything that looks like a real credential — the brief penalises any
> secret in the repository history.

## 3. Branch protection settings — `03-branch-protection.png`

Settings → Branches → `main` rule (or Rules → Rulesets). Show: require PR + 1 approval, dismiss stale
approvals, required status checks 1–10, require branch up to date, do not allow bypass, no force push.

## 4. Container registry with tagged images — `04-ecr-tags.png`

ECR → `taskapp-api` → Images. Show the `vX.Y.Z` and commit-SHA tags on the same digest, and the
repository's **Tag immutability: Immutable** setting.

## 5. IAM OIDC trust policy — `05-oidc-trust.png`

IAM → Roles → `taskapp-github-ci` → Trust relationships (and `taskapp-github-deploy`). Also screenshot
IAM → Identity providers → `token.actions.githubusercontent.com`.

## 6. Multi-zone setup — `06-multi-az-*.png`

* VPC → Subnets filtered by `taskapp`: six subnets across two AZs.
* EC2 → Auto Scaling Groups → `taskapp-asg` → Instance management: instances in two AZs.
* EC2 → Target groups → `taskapp-api-tg` and `taskapp-web-tg` → Targets: all healthy, two AZs.
* EC2 → Load balancers → `taskapp-alb`: two AZs, and Listener rules showing `/api/*` routing.

## 7. Failure tolerance — `07-chaos-*.png`

```bash
./scripts/chaos-terminate.sh "$APP_URL"
```

The script terminates one instance while sending ~2 requests/second through the ALB for 7 minutes and
prints the availability percentage. Keep the app open in a browser and keep using it. Screenshot:
the script output, ASG **Activity** tab (termination + automatic launch), and target group health
returning to 2 healthy targets.

## 8. Load test: scale-out and scale-in — `08-scaling-*.png`

```bash
./scripts/load-test.sh "$APP_URL" --rps 60 --duration 12m
```

Even 20 req/s ≈ 1,200 req/min ⇒ ~600 per target, well above the 200 target, so the ASG scales out (up to 4)
within a few minutes. After the test it scales back in to 2 (≈15 min). Screenshot:

* the CloudWatch dashboard (request rate, CPU, instances in service rising then falling),
* ASG → Activity → Activity history (launches and terminations with "target tracking" causes),
* ASG → Monitoring, and the k6 summary in the terminal.

## 9. A commit deployed automatically — `09-auto-deploy-*.png`

```bash
git switch -c feature/new-subtitle
# edit services/web/public/index.html - change the subtitle text
git commit -am "web: update subtitle" && git push -u origin feature/new-subtitle
```

PR → review → merge. Screenshot the main-branch run with stages 11 and 12 green, the deploy log
("instance refresh … Successful", "PASS: all smoke checks"), and the live site with the new subtitle and
new version numbers in the footer.

## 10. Rollback — `10-rollback-*.png`

**Manual:** Actions → **Manual rollback** → Run workflow → `image_tag` = the previous version (see ECR),
`service` = both. When it finishes, the footer of the live site shows the old version.

**Automatic:** merge a change that passes CI but breaks in production, for example in
`docker-compose.prod.yml` change `DB_NAME: ${DB_NAME}` to `DB_NAME: wrong_db`. New instances fail their
health checks → the instance refresh does not complete (or the smoke test fails) → `deploy.sh` restores
the previous release and the job ends red with "Rollback succeeded". Revert the change with a PR
afterwards. This is also a good "deliberate failure" for the incident note.

## 11. Monitoring dashboard and a fired alarm — `11-dashboard.png`, `11-alarm.png`

CloudWatch → Dashboards → `taskapp-overview`. For a fired alarm, use the deliberate failure below, then
screenshot the alarm in **In alarm** state, its history graph, and the SNS email.

## 12. Deliberate failure + incident note

Pick one (A is recommended):

**A. Bad deployment** — see section 10 "Automatic". Alarm `taskapp-api-unhealthy-targets` fires.

**B. Exhausted / lost dependency (database down)**

```bash
aws rds stop-db-instance --db-instance-identifier taskapp-db
./scripts/load-test.sh "$APP_URL" --rps 10 --duration 8m    # generate traffic
```

`/api/tasks` starts returning 500 → alarms `taskapp-high-5xx-error-rate` and `taskapp-api-error-logs`
fire and email the group. Diagnose with:

* dashboard: 5xx spike, RDS CPU/connections flat at zero, latency unchanged for `/api/health`;
* Logs Insights on `/taskapp/api`: `filter level = "error" | stats count() by error`;
* `curl "$APP_URL/api/ready"` → `503 {"database":"unreachable"}`.

Fix: `aws rds start-db-instance --db-instance-identifier taskapp-db`, watch the alarm return to OK,
then fill in [post-incident-note.md](post-incident-note.md).
