---
name: pr-service
description: Validate and open or update the service repository pull request through pr_code.py without modifying a protected source checkout.
---

# Skill: service pull request

> **What:** the repository-safe path for service work. **Read when:** a separately owned service worktree is ready to push or create a PR.

## Steps

1. Select the exact service worktree with `--path`. Automatic selection accepts `$FST_SERVICE_WORKTREE`, the current checkout, or one same-branch non-protected candidate.
2. Put relevant `Release-Note:` trailers in commits first, then preview:

```bash
python3 tools/pr_code.py service --path <DIR> --dry-run --json
```

3. With `--create none`, hand the emitted `create` to `pull_request_create` (auto-links) or `update` to `pull_request_edit` (link if unlinked). With `--create gh`, link immediately. Both modes run `pr_monitor.py init`, pre-watch triage, and a single watch/unwatch under the [shared workflow](../../workflow/pull-requests.md); `expectAnyCheck: true` guards empty checks.
4. Never reset, amend or clean a protected source checkout. Use a dedicated worktree for the change.

## Safety

- Multiple pending worktrees with no single same-branch match return `candidates[]` and an ambiguity refusal; rerun with one explicit `--path`.
- `--allow-protected` requires a clean tree, performs no fetch and pushes via the selected GitHub push URL verbatim.
- Shared linked Git directories use the same no-fetch, URL-push rule even when the linked checkout is not itself protected.
- Protected checkouts never mutate or fetch for remediation; use an owned worktree instead.
- Auto-merge requires the exact configured author and enabled repository policy.
- The child-agent final line is `PR <full URL>, head <SHA>, checks and reviews <state>`; children never watch PRs.
- `apple-devtools` is a delegate-only repository and must use its `delegate.sh` workflow.

Read the shared [pull-request workflow](../../workflow/pull-requests.md) before mutating GitHub.
