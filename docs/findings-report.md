# Findings report

_Draft written from the project's real logs and evidence. The group should edit it into its own words
before submitting — especially "What we learned" and "Impact on our understanding"._

## What we built

TaskApp — an nginx web frontend and a Node.js API backed by Amazon RDS PostgreSQL — running in Docker
Compose on an Auto Scaling Group across two Availability Zones (ap-southeast-2a/2b) behind an
Application Load Balancer. A 12-stage GitHub Actions pipeline gates every change with secret
scanning, linting, formatting, Dockerfile linting, tests, SonarCloud, Snyk and Trivy, then pushes
immutable versioned images to ECR through GitHub OIDC and performs a rolling deploy with an automatic
smoke test and rollback.

## What we learned

- **Security is cheapest early.** The first SonarCloud scan of our infrastructure code, Dockerfiles and
  workflows reported 13 security issues (rating E). Fixing them took one commit; we fixed 10 kinds of
  finding and documented 3 that cannot be fixed on our setup — all ratings are now A.
- **No long-lived keys.** GitHub OIDC with roles locked to `main` and the `production` environment
  replaced AWS access keys entirely; secrets live in GitHub Secrets, Secrets Manager and SSM.
- **Health checks shape reliability.** A DB-independent liveness check kept instances in service
  during a database outage; an instance killed under traffic was replaced automatically (97.7 % of
  requests succeeded during the test).
- **Cloud limits are real constraints.** The new account only allowed its home region and capped
  RDS backups at one day; NAT gateways are the largest cost of a private-subnet design.

## Main problems and how we solved them

| Problem | Cause | Solution |
| ------- | ----- | -------- |
| Web container crash-looped on the first local run | nginx `log_format` placed inside `server {}` | moved to the http context — caught before it reached AWS because we ran the whole stack locally |
| AWS API calls denied | new account restricted to its home region | deployed everything to ap-southeast-2 |
| Load test did not trigger scale-out | our internet link to Sydney capped the load at ~30 req/s; servers sat at ~7 % CPU | lowered the request-count target to 200/target/min → scaled 2→3→4 and back to 2 |
| 7-day RDS backups rejected | free-plan limit | kept 1 day and documented it in SECURITY.md |
| SonarCloud quality gate failed on new code | 3 findings that need a domain, a paid plan, or an endless chain of log buckets | marked Accepted with written justification; no scanner or threshold changed |
| 7 of 304 requests failed when an instance was killed | ALB routes to the dead instance until 3 health checks fail (~45 s) | documented; next step is a shorter health-check interval |

## Incident summary

We deliberately stopped the RDS database at 11:53 UTC while sending traffic. The log-based alarm
fired at 11:55:57 and the 5xx-rate alarm at 11:58, emailing the group. Logs Insights showed 91
`ECONNREFUSED 10.20.21.155:5432` errors and `/api/ready` reported the database unreachable. We restarted
the database and the service recovered at 12:02 (~8 minutes of impact). Follow-up: let the API start
without the database, so new instances can join during an outage.

## Impact on our understanding

DevOps stopped being a list of tools: every stage exists because of a failure it prevents. Seeing a
security gate fail, an alarm fire, an instance being replaced and the group scale out and back in on
real infrastructure made automation, observability and least privilege concrete.
