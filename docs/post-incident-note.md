# Post-incident note — database outage (deliberate failure exercise)

| | |
| --- | --- |
| **Incident** | API returned HTTP 500 for all task requests; the site loaded but no tasks could be read or saved |
| **Date / duration** | 2026-12-01, 11:53–12:03 UTC — about 8 minutes of user impact (11:55–12:03) |
| **Severity** | High — core feature unavailable, static site and health endpoints still up |
| **Type** | Deliberate failure injected for the course exercise: `aws rds stop-db-instance` |
| **Detected by** | CloudWatch alarm `taskapp-api-error-logs` (11:55:57), then `taskapp-high-5xx-error-rate` (11:58:14) → SNS email |
| **Evidence** | `docs/evidence/incident-*.txt`, screenshots `11-alarm-fired-api-error-logs.jpg`, `11-dashboard-incident-*.jpg` |

## Timeline (UTC)

| Time | Event |
| ---- | ----- |
| 11:53:49 | Failure injected: RDS instance `taskapp-db` stopped while a traffic generator sent ~3 requests/s to `/api/tasks` |
| 11:54–11:55 | `taskapp-web/api-unhealthy-targets` alarms fired for the two instances the ASG had just launched during the load test — the api container on those new instances could not start without the database (see "Second finding") |
| 11:55:20 | First HTTP 500 responses observed by the traffic generator |
| 11:55:57 | **`taskapp-api-error-logs` → ALARM** (47 error log lines/min vs threshold 5), email sent |
| 11:57 | Diagnosis. Dashboard: target 5xx rising, latency p99 jumping to ~5 s, CPU normal, all targets still healthy. Logs Insights on `/taskapp/api`: 91 × `connect ECONNREFUSED 10.20.21.155:5432` and 15 × `Connection terminated due to connection timeout`. `GET /api/ready` → `503 {"database":"unreachable"}`. RDS console: status `stopping`. **Root cause identified: database unavailable** |
| 11:58:14 | **`taskapp-high-5xx-error-rate` → ALARM**. Fix applied: `aws rds start-db-instance` |
| 12:02 | RDS back to `available`; `/api/ready` → `{"database":"ok"}` |
| 12:02:43 | Smoke test passed (health, home page, DB readiness, full CRUD round trip); 5xx alarm back to OK |

## Root cause

The PostgreSQL instance was stopped. Every API request that touches the database failed with
`ECONNREFUSED` (and later connection timeouts) and the API returned HTTP 500.

## What worked

- **Detection in ~2 minutes without anyone watching**: the log-based alarm (`level = "error"` metric filter)
  fired before the 5xx-rate alarm because it evaluates one 1-minute datapoint instead of two.
- **Diagnosis in ~2 minutes**: structured JSON logs made the Logs Insights `stats count() by error` query
  point straight at the database address and port; `/api/ready` confirmed it from the outside.
- **Correct health-check design**: the ALB health check (`/api/health`) is a liveness check that does not
  touch the database, so running instances stayed in service. Replacing them would not have helped, and
  the static site kept working.

## Second finding — new instances could not start during the outage

The load test had just scaled the group to 4. The two new instances booted while the database was
down; the api process retries schema creation 10 × 3 s and then exits, so those targets never became
healthy until the database returned. During a real DB outage combined with scale-out or an instance
replacement, capacity would shrink exactly when it is needed.

## Action items

| Action | Owner | Status |
| ------ | ----- | ------ |
| Let the api start and answer `/api/health` even when the DB is down; retry schema init in the background | Application owner | ☐ |
| Add an alarm on RDS `DatabaseConnections` = 0 / an RDS event subscription for stop/failover events | Monitoring owner | ☐ |
| Lower the pg `connectionTimeoutMillis` (5 s) so failed requests fail fast instead of raising p95 latency | Application owner | ☐ |
| Enable `DbMultiAz=true` before any real production use (automatic failover to the standby in the other AZ) | Infrastructure owner | ☐ |
| Show a friendly "service temporarily unavailable" message in the UI instead of a generic error | Application owner | ☐ |
