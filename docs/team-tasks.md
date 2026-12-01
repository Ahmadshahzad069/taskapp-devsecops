# Team tasks — one real pull request per member

The brief requires commits, pull requests or reviews from **every** member, and any member may be asked
in the viva to explain and run a change through the pipeline. Each task below is a small, real
improvement taken from the post-incident note's action items. Do it yourself, in your own branch, so
the history shows your work.

## How every member works (do this once)

1. Accept the GitHub invitation (check your email or <https://github.com/notifications>).
2. Clone and set up:
   ```bash
   git clone https://github.com/Ahmadshahzad069/taskapp-devsecops.git
   cd taskapp-devsecops
   npm ci && (cd services/api && npm ci) && (cd services/web && npm ci)
   ```
3. For your task: `git switch -c feature/<short-name>` → make the change → `./scripts/build-and-test.sh --skip-docker`
   → commit → `git push -u origin feature/<short-name>` → open a PR to `main`.
4. Ask **another member** to review and approve it. Reviewing someone else's PR also counts as a contribution.
5. After merge, watch stages 11–12 deploy your change to the live site.

## Tasks

| Member | Branch | Task | Files |
| ------ | ------ | ---- | ----- |
| Muhammad Hassan Lodhi | `feature/api-start-without-db` | Let the api start and serve `/api/health` when the database is down: start listening first, then retry `repo.init()` in the background instead of exiting. Add a unit test. | `services/api/src/server.js`, `services/api/tests/` |
| Syed Muhammad Mazan | `fix/pg-fail-fast` | Lower `connectionTimeoutMillis` from 5000 to 2000 so failed DB calls fail fast (incident: p95 latency alarm). Update the config test. | `services/api/src/config.js`, `services/api/tests/config.test.js` |
| Sarmad Irfan | `feature/rds-connection-alarm` | Add a CloudWatch alarm `taskapp-db-no-connections` on `AWS/RDS DatabaseConnections` (Maximum) < 1 for 3 minutes, notifying the SNS topic, and add it to the dashboard alarm widget. | `infra/app.yml` |
| Natiq Ali | `feature/friendly-db-error` | When the API returns 500/503, show "The service is temporarily unavailable, please retry in a minute." in the UI instead of the raw error. Add a unit test for the message function. | `services/web/public/js/`, `services/web/tests/` |
| Ahmad Shahzad | (reviews) | Review and approve the PRs above; apply the `infra/app.yml` change with `scripts/infra-up.sh` after Sarmad's PR merges. | — |

Every member should also be able to explain: the 12 pipeline stages, how OIDC replaces AWS keys, how a
rolling deploy and rollback work, and the network design (README §7).
