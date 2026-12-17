---
name: pr-app
description: Validate and open or update the product application pull request through pr_code.py, preserving release notes and protected-checkout safety.
---

# Skill: product application pull request

> **What:** the repository-safe path for the app PR. **Read when:** the app work is ready to validate, push or hand to T3 for PR creation.

## Steps

1. Put user-facing `Release-Note:` or canonical platform-scoped trailers in the commits before running the PR command. PR-body-only notes may be lost because the merge setting uses the PR title.
2. Inspect the full plan:

```bash
python3 tools/pr_code.py app --dry-run --json
```

3. For T3-owned PR creation, use `--create none` plus `--release-note` or a single `--body-file`; pass the emitted `create` or `update` payload to `pull_request_create` or `pull_request_edit`.
4. For direct CLI creation, use `--create gh`, then immediately call `link_pull_request` or `link_pull_requests`. Start `watch_pull_request` only while checks remain relevant; call `unwatch_pull_request` before handback.
5. Use `--auto-merge` only for author `SFenton`. The tool checks repository policy first; the app repository currently reports auto-merge unavailable.

## Safety

- Never bypass `dirty`, diff-secret, protected-checkout or linked-common-directory refusals.
- Protected or shared Git directories use `ls-remote` and push by the selected remote's verbatim push URL; they never fetch.
- A `--body-file` may name only one create-set repository.
- A delegated child never watches PRs. Its last line must report `PR <full URL>, head <SHA>, checks and reviews <state>`.
- A request concerning `apple-devtools` is refused; use its `delegate.sh` workflow instead.

Read the shared [pull-request workflow](../../workflow/pull-requests.md) for task-set, idempotency and cross-link rules.
