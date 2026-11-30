# Findings report (one page) — Group X

_Template for item 4 of the submission. Write it in your own words after you have done the demos;
keep it to one page. Replace every italic placeholder._

## What we built

_Two-sentence summary: TaskApp (nginx web + Node.js API + RDS PostgreSQL) deployed on an Auto Scaling
Group across two AZs behind an ALB, delivered by a 12-stage GitHub Actions DevSecOps pipeline with
OIDC to AWS, rolling deploys and automatic rollback, monitored with CloudWatch._

## What we learned

- **DevOps / automation:** _…_
- **Security:** _e.g. what shifting security left meant in practice; OIDC vs access keys; least privilege …_
- **Reliability:** _e.g. what the chaos test and the instance refresh taught us about health checks …_
- **Cloud infrastructure:** _e.g. why private subnets + NAT, the cost of NAT gateways …_

## Main problems and how we solved them

| Problem | Cause | Solution |
| ------- | ----- | -------- |
| _e.g. Trivy failed on the first api image_ | _CVEs in npm bundled in the Node base image_ | _removed npm from the runtime stage_ |
| _e.g. instances unhealthy after first deploy_ | _…_ | _…_ |
| _…_ | | |

## Incident summary

_3–4 lines from [post-incident-note.md](post-incident-note.md): what failed, how the alarm caught it, how
logs/metrics showed the cause, how it was fixed, and the follow-up action._

## Impact on our understanding

_A short paragraph._

## Contributions

| Name | Roll number | Contributions |
| ---- | ----------- | ------------- |
| _Name 1_ | _roll_ | _…_ |
| _Name 2_ | _roll_ | _…_ |
| _Name 3_ | _roll_ | _…_ |
| _Name 4_ | _roll_ | _…_ |
| _Name 5_ | _roll_ | _…_ |
