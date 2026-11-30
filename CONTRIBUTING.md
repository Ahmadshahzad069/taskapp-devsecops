# Contributing

## Branching strategy

We use trunk-based development with short-lived branches.

| Branch | Purpose | Example |
| ------ | ------- | ------- |
| `main` | always deployable; every merge is deployed to AWS | — |
| `feature/*` | new functionality | `feature/task-due-dates` |
| `fix/*` | bug fixes | `fix/empty-title-500` |
| `hotfix/*` | urgent production fixes | `hotfix/db-ssl` |
| `chore/*` | tooling, dependencies, pipeline, infra | `chore/bump-node` |
| `docs/*` | documentation only | `docs/network-section` |
| `test/*` | tests, demos (e.g. the blocked-PR security demo) | `test/gitleaks-demo` |

Stage 1 of the pipeline rejects pull requests from branches that do not follow these prefixes.

## Workflow

1. `git switch main && git pull`
2. `git switch -c feature/my-change`
3. Make the change, then run `./scripts/build-and-test.sh` (add `--skip-docker` for a quick run).
4. Commit with a clear message, e.g. `api: validate task status on update`.
5. `git push -u origin feature/my-change` and open a PR to `main` (the template has a checklist).
6. **Another group member reviews and approves.** All 10 CI checks must be green.
7. Squash-merge. Delete the branch. The pipeline deploys the change.

`main` is protected: direct pushes and force pushes are blocked for everyone, approvals are
dismissed when new commits are pushed, and conversations must be resolved before merging.

## Code style

- JavaScript: ESLint (`npm run lint`) and Prettier (`npm run format`) at the repository root.
- Shell: `set -euo pipefail`, must pass ShellCheck.
- Dockerfiles: must pass Hadolint, pin base image versions, run as a non-root user.

## Never commit secrets

Use GitHub Secrets, AWS Secrets Manager or SSM Parameter Store. `.env` files are git-ignored. If a
secret is ever committed, **rotate it immediately** — removing it from history is not enough — and
record it in SECURITY.md.
