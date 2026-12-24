---
name: pr-code
description: Coordinate safe app and service pull requests through the repository registry, task-set selection, preflight, idempotency and cross-link rules.
---

# Skill: code pull requests

> **What:** the multi-repository PR coordinator. **Read when:** delivering app and service work together or operating `tools/pr_code.py`.

## Procedure

1. Inventory without mutation:

```bash
python3 tools/pr_code.py discover --json
```

2. Preview only the intended task set with `app`, `service` or `all`. Explicit `--path` values disambiguate; `all` includes only the current repo, explicit paths and same-branch candidates.
3. Put release-note trailers in commits. A body-only note triggers `release-notes-body-only`.
4. Use `--create none` to emit T3 `pull_request_create` (auto-links) / `pull_request_edit` (link if unlinked) payloads, or `--create gh` and immediately link the resulting PR. Both modes enter the shared [monitoring workflow](../../workflow/pull-requests.md).
5. In `all`, created or updated sibling PRs receive an idempotent related-PR block.
6. Follow shared pre-watch triage and watch/unwatch rules; [pr-app](../pr-app/SKILL.md) owns continuous remediation for app PRs. Delegated children never watch; PR-operating children end with the PR URL, SHA and check/review state.

## Result semantics

- `0`: all selected repos succeeded, or at least one succeeded while the rest were already handled.
- `1`: partial success plus a refusal/failure.
- `2`: usage or missing `git`/`gh`.
- `3`–`6`: the first task-set failure when none succeeded.
- `7`: every target has no changes or is already merged.

## Hard refusals

Do not use local remotes, force push, bypass dirty/protected guards, fetch in protected/shared Git directories, or auto-merge for anyone other than `SFenton`.

An explicitly targeted `apple-devtools` checkout is refused with its delegate command. Passively discovered worktrees are listed as skipped. Read [pull-requests.md](../../workflow/pull-requests.md) for the complete contract.
