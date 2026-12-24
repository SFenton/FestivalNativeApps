---
name: pr-app
description: Open or update, continuously monitor and remediate product application pull requests through pr_code.py and pr_monitor.py.
---

# Skill: product application pull request

> **What:** the repository-safe path to open, monitor and remediate the app PR. **Read when:** app work is ready to validate, push, hand to T3, or follow through checks and reviews.

## Prepare and open or update

1. Put user-facing `Release-Note:` or canonical platform-scoped trailers in commits. PR-body-only notes may be lost because the merge setting uses the PR title.
2. Inspect the full plan and resolve dirty, protected and preflight refusals:

```bash
python3 tools/pr_code.py app --dry-run --json
```

3. For T3 creation, use `--create none` plus `--release-note` or one `--body-file`; pass emitted `create` to `pull_request_create` (auto-links) or `update` to `pull_request_edit` (link if unlinked).
4. For direct CLI creation use `--create gh` and immediately call `link_pull_request` / `link_pull_requests`.
5. Both modes initialize the ledger, then triage without `--wake`:

```bash
python3 tools/pr_monitor.py init --pr URL --head SHA --thread-owner ID
python3 tools/pr_monitor.py triage --pr URL --snapshot FILE
```

6. Handle pre-existing comments or failures. Arm exactly one `watch_pull_request(until: "checks")` only when `shouldWatch: true`, then `record-watch`; end the turn.

## Operational examples

- Use one explicit app worktree when multiple checkouts are visible.
- Keep all PR state, logs and validator verdicts outside the repository and `.git`.
- `--config PATH` is explicit in tests; normal invocation uses the checked-in registry.
- `--state-dir DIR` or `--state-file PATH` overrides the external ledger location.
- A missing `inventory` check blocks a clean wake; absent path-filtered `apple-ci` does not block.
- Snapshot `isRequired` is never authority: all non-advisory checks are blocking.
- Unknown/non-Actions or unavailable logs route to a fix, never a flake rerun.
- A failed job sharing a run ID with a pending sibling waits for the sibling to finish.
- A failing aggregator inherits its failing sibling verdicts, not an independent unknown failure.
- For count-only results, request a full list before treating must-exist checks as verified.
- `record-rerun` records unique `run:<runId>` keys; never rerun an active workflow.
- `classify_comments` takes precedence over `inspect_logs` because its disposition is persisted.
- Parent marker replies do not become fresh actionable inline threads.
- Editing an existing human comment changes its key and re-triggers classification.
- Empty `CHANGES_REQUESTED` with threads is carried by those threads; without threads it requires classification.
- A newer approval or dismissal supersedes the same author's change request.
- A clean handback can still warn `awaiting-re-review` after the review was addressed.
- `declined` is a parent disposition and remains visible as `declined-comments`.
- `record-abort` clears active work before an exit-`3` refusal can leave the monitor busy.
- The fix budget is checked again at `record-fix-start`; triage's earlier result is not sufficient.
- The validation budget includes FAIL, MISSING and preflight bounces in that cycle.
- A validation PASS is only accepted after HEAD and the private-index working tree are unchanged.
- The parent stages and commits forward only after PASS, never the fixer or validator.
- `record-commit` must run before preflight and push; it pins the exact `pushHead`.
- A preflight bounce may amend only the unpushed commit message, never pushed history.
- A bounced file edit may change the working tree; a rogue tree-changing commit is refused.
- `record-push` rechecks ancestry, exact tree and clean worktree before advancing expected HEAD.
- Pushing or rerunning does not end an existing T3 watch; only an explicit end does.
- Recovery in `pushing` reconciles a clean forward commit before pushing or recording it.
- Escalation reports include budgets, capped evidence, local state and concrete manual steps.
- Never silently fall back from either required tandem model.
- No PR line follows a read-only validator's strict terminal verdict.

## Continuous monitoring and wake loop

1. Read full PR state via `pull_request_read(include=["checks","threads","comments"])`; save externally and pass `--snapshot FILE|-`.
2. Run `triage --wake`; omit `--wake` on re-triage after `inspect_logs` or `classify_comments`.
3. Dispatch on `action`, `shouldWatch` and `shouldUnwatch`. `inspect_logs` yields canonical check keys and fallback `gh` commands; prefer T3 `ci_logs`.
4. For a failing Actions check, use `--log CHECK=FILE`; unavailable/expired logs use `--log-unavailable CHECK`. Never use that flag when GitHub says the run is still in progress: wait for the next wake.
5. `classify_comments`: parent calls `record-comment --item KEY --as actionable|informational|declined`, then re-triages without `--wake`.
6. Only transient checks with actual logs and completed siblings may rerun; use `ci_rerun`, then `record-rerun --head SHA --key run:<runId>`.
7. Never re-arm a watch that is still active. T3 may explicitly report watch end: `record-watch --ended` preserves `fixing`/`pushing`; the next push/rerun/triage can arm again.
8. Unwatch before clean, merged, closed or escalated handback, then `record-unwatch --reason clean|merged|closed|escalated`. Merged/closed preempt active fixes and cancel delegates.
9. Follow the single authoritative [decision precedence, budgets and command exits](../../workflow/pull-requests.md#decision-precedence-first-match-wins); do not duplicate them in this skill.

## Tandem remediation loop

1. On `delegate_fix`, verify local `HEAD == expectedHead`; if conflict, probe protected/shared Git guards before fetching and merging forward. Follow the exact [conflict order](../../workflow/pull-requests.md#conflict-and-remediation-order).
2. `record-fix-start --item <signatures...>`; delegate `mai-code-2.1` at `high` with `isolation: "shared"`, `role: "implementation"`. It edits uncommitted, starts no subagents and never watches, commits or pushes.
3. Parent runs `record-candidate --worktree <dir>` to pin HEAD and exact working tree before validation.
4. Fresh `gpt-6.1-terra` at `medium`, `isolation: "shared"`, `role: "review"`, read-only; validate `git diff <expectedHead>`, untracked files, unpushed commit messages and required commands. Its strict terminal line is `VALIDATION: PASS` or `VALIDATION: FAIL`.
5. Save verdict outside Git under artifacts; run `tandem_signoff.py check --kind validation <file> --json` and `record-validation --verdict-file <file> --worktree <dir>`.
6. `13`: bounce to fixer; `14`: revalidate. At cap, unwatch/escalate. Any exit `3` in fixing/pushing immediately runs `record-abort --reason <refusal>` (exit `4`), then unwatch, `record-unwatch escalated`, and report.
7. Only `PASS`: parent stages and commits forward, preserving release trailers and `Co-authored-by`; immediately `record-commit --worktree <dir>` before preflight or push.
8. Run `pr_code.py app --dry-run --json`; exit `6` bounces through `record-push-failed --reason <reason> --bounce --worktree <dir>`. Other failures escalate.
9. Push via `pr_code.py app --create none --json`, then `record-push --head <sha> --worktree <dir> [--addressed-item ...]`. Call `pull_request_edit` when `update` is emitted; `contracts.yml` retriggers on `edited`.
10. Dispatch on `shouldWatch`: arm only when true, call `record-watch`, and end turn. See [compaction recovery](../../workflow/pull-requests.md#compaction-and-escalation) if context resumes mid-fix.

## Safety

- Never bypass `dirty`, diff-secret, protected-checkout or linked-common-directory refusals. Protected/shared Git directories never fetch for remediation.
- Never rebase, amend pushed commits, force-push or reset hard; escalation leaves uncommitted edits and MERGE_HEAD untouched.
- Parent alone watches and mutates Git. Delegated PR children end `PR <full URL>, head <SHA>, checks and reviews <state>`; read-only validators end strictly in `VALIDATION: PASS|FAIL`.
- No polling, silent model fallback, or merge decision on wake. `--auto-merge` is repository-policy-gated and exact-author `SFenton` only; this app currently reports auto-merge unavailable.
- `--body-file` may name only one create-set repository. `apple-devtools` is delegate-only; use its `delegate.sh` workflow.

Read the shared [pull-request workflow](../../workflow/pull-requests.md) for selection, idempotency and cross-links; [tandem-delegation](../tandem-delegation/SKILL.md) defines the gated model roles.
