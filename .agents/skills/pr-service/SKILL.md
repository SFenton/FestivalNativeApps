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

3. With `--create none`, hand the emitted `create` or `update` payload to T3's PR tools. With `--create gh`, link the resulting PR immediately and watch only while checks are actionable.
4. Never reset, amend or clean a protected source checkout. Use a dedicated worktree for the change.

## Safety

- Multiple pending worktrees with no single same-branch match return `candidates[]` and an ambiguity refusal; rerun with one explicit `--path`.
- `--allow-protected` requires a clean tree, performs no fetch and pushes via the selected GitHub push URL verbatim.
- Shared linked Git directories use the same no-fetch, URL-push rule even when the linked checkout is not itself protected.
- Auto-merge requires the exact configured author and enabled repository policy.
- The child-agent final line is `PR <full URL>, head <SHA>, checks and reviews <state>`; children never watch PRs.
- `apple-devtools` is a delegate-only repository and must use its `delegate.sh` workflow.

Read the shared [pull-request workflow](../../workflow/pull-requests.md) before mutating GitHub.
