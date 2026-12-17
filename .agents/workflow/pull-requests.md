# Pull requests

> **What:** safe discovery, validation, push and PR idempotency for Festival code. **Read when:** handing a worktree to review, creating a PR, or coordinating app and service delivery.

## Entry points

- [pr-app](../skills/pr-app/SKILL.md) for one product checkout.
- [pr-service](../skills/pr-service/SKILL.md) for one separately owned service checkout.
- [pr-code](../skills/pr-code/SKILL.md) for `discover`, `app`, `service` or `all`.
- The CLI registry is `tools/pr_repos.json`; host-local additions merge by `key`.

## Before the PR

1. Put `Release-Note:` / canonical scoped trailers in commits before running the command. The merge setting uses the PR title, so a body-only note is warned as `release-notes-body-only` because it may disappear.
2. Run `python3 tools/pr_code.py discover --json`, then the matching mode with `--dry-run --json`.
3. Review `dirty`, `guards`, `preflight`, base, ahead/behind, remote, task set and delegate-only entries.
4. Use a single explicit `--path` for disambiguation. `--body-file` is invalid for a multi-repository create set.

## Creation modes and handback

| Mode | Parent action |
|---|---|
| `--create none` | Pass emitted `create` to `pull_request_create`, or emitted `update` to `pull_request_edit` |
| `--create gh` | Immediately call `link_pull_request` / `link_pull_requests` |

Link every created or updated PR. Start `watch_pull_request` only for actionable checks/reviews and call `unwatch_pull_request` before handback. A delegated child never watches. Its last line is `PR <full URL>, head <SHA>, checks and reviews <state>`.

## Safety and task selection

- `app` accepts the current app worktree or explicit app paths. `service` accepts an explicit path, `$FST_SERVICE_WORKTREE`, its current checkout or one same-branch non-protected candidate.
- `all` selects the current repo, explicit paths and every same-branch configured candidate. Other pending checkouts are skipped with `not-in-task-set`.
- Dirty work is refused unless `--allow-dirty`; the committed HEAD is pushed and dirty paths are warnings with advisory preflight. `--allow-protected` always requires a clean tree.
- Protected checkouts and linked worktrees with a protected common Git directory never fetch. Use `ls-remote`, compare local objects and push the selected remote's verbatim GitHub push URL.
- Only GitHub remotes are pushable. Local filesystems, force pushes, secret-bearing additions and added build-team settings are refused.
- `--auto-merge` first checks repository policy. If allowed, it still requires both the current user and PR author to be exactly `SFenton`.
- Explicit `apple-devtools` targets emit a delegate-only refusal. The documented command is `~/repos/apple-devtools/tools/delegate.sh --from fna --title "<what you need>" --spec FILE`. Passive discovery lists it as skipped.

## Idempotency

OPEN PRs are updated only when local commits are ahead or the effective body changed. Matching MERGED work is reported `already-merged`; zero-ahead work without a PR is `no-changes`. Remote divergence, wrong bases and unavailable remote objects stop the run before push.

An `all` run that creates or updates two or more PRs cross-links their URLs inside an idempotent marked body block.
