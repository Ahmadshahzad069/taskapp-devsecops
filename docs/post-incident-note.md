# Post-incident note

_Fill this in after running the deliberate failure in [demo-runbook.md §12](demo-runbook.md). Keep it
short and blameless. Replace every italic placeholder._

| | |
| --- | --- |
| **Incident** | _e.g. API returned HTTP 500 for all task requests_ |
| **Date / duration** | _yyyy-mm-dd, 14:05–14:21 UTC (16 min)_ |
| **Severity** | _High — core feature unavailable, site still loaded_ |
| **Detected by** | _CloudWatch alarm `taskapp-high-5xx-error-rate` → SNS email at 14:08_ |
| **Responders** | _names_ |

## Timeline (UTC)

| Time | Event |
| ---- | ----- |
| _14:05_ | _Deliberate failure injected: RDS instance stopped_ |
| _14:08_ | _`taskapp-high-5xx-error-rate` and `taskapp-api-error-logs` alarms fired, email received_ |
| _14:10_ | _Dashboard: target 5xx spike, RDS connections dropped to 0; ALB targets still healthy_ |
| _14:12_ | _Logs Insights on /taskapp/api: `connect ETIMEDOUT` errors; `/api/ready` → 503_ |
| _14:13_ | _Root cause identified: database unavailable_ |
| _14:14_ | _Fix applied: `aws rds start-db-instance`_ |
| _14:21_ | _5xx back to 0, alarms returned to OK, smoke test passed_ |

## Root cause

_One or two sentences._

## Why it was (or was not) caught earlier

_e.g. The ALB health check is a liveness check that intentionally does not depend on the DB, so
instances stayed in service (correct — replacing them would not have helped) and the failure was
caught by the error-rate alarm instead._

## What went well / what was hard

- _…_

## Action items

| Action | Owner | Done |
| ------ | ----- | ---- |
| _e.g. add an alarm on RDS `DatabaseConnections` = 0_ | _name_ | ☐ |
| _e.g. show a friendly "database unavailable" message in the UI_ | _name_ | ☐ |
