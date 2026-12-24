# Pull requests

> **What:** safe discovery, PR creation, continuous monitoring and remediation. **Read when:** handing a worktree to review, creating a PR, or coordinating app and service delivery.

## Entry points

- [pr-app](../skills/pr-app/SKILL.md) owns continuous app monitoring and remediation; [pr-service](../skills/pr-service/SKILL.md) owns separately selected service worktrees.
- [pr-code](../skills/pr-code/SKILL.md) coordinates `discover`, `app`, `service` and `all`; registry: `tools/pr_repos.json`. Host-local additions merge by `key`.
- [tandem-delegation](../skills/tandem-delegation/SKILL.md) defines the implementation/validation model roles and strict verdict gate.

## Before the PR

1. Put `Release-Note:` / canonical scoped trailers in commits before running the command. The merge setting uses the PR title, so a body-only note warns `release-notes-body-only`.
2. Run `python3 tools/pr_code.py discover --json`, then the matching mode with `--dry-run --json`.
3. Review `dirty`, `guards`, `preflight`, base, ahead/behind, remote, task set and delegate-only entries.
4. A single explicit `--path` disambiguates; `--body-file` is invalid for a multi-repository create set.

## Creation modes and handback

| Mode | Parent action |
|---|---|
| `--create none` | Pass emitted `create` to `pull_request_create` (auto-links), or `update` to `pull_request_edit` (link if unlinked) |
| `--create gh` | Immediately call `link_pull_request` / `link_pull_requests` |

Both modes converge on `pr_monitor.py init --pr URL --head SHA --thread-owner ID`, then pre-watch `triage --pr URL --snapshot FILE|-` (no `--wake`). Handle pre-existing items, arm one `watch_pull_request` only when `shouldWatch: true`, then `record-watch`; end the turn. Link every created or updated PR. Delegated PR-operating children never watch and end with `PR <full URL>, head <SHA>, checks and reviews <state>`.

## Safety and task selection

- `app` accepts the current app worktree or explicit app paths. `service` accepts an explicit path, `$FST_SERVICE_WORKTREE`, its current checkout or one same-branch non-protected candidate.
- `all` selects the current repo, explicit paths and every same-branch configured candidate. Other pending checkouts are skipped with `not-in-task-set`.
- Dirty work is refused unless `--allow-dirty`; the committed HEAD is pushed and dirty paths are warnings with advisory preflight. `--allow-protected` always requires a clean tree.
- Protected checkouts and linked worktrees with a protected common Git directory never fetch. Use `ls-remote`, compare local objects and push the selected remote's verbatim GitHub push URL; never fetch or mutate them for remediation.
- Only GitHub remotes are pushable. Local filesystems, force pushes, secret-bearing additions and added build-team settings are refused.
- `--auto-merge` first checks repository policy. If allowed, it still requires both the current user and PR author to be exactly `SFenton`.
- Explicit `apple-devtools` targets emit a delegate-only refusal: `~/repos/apple-devtools/tools/delegate.sh --from fna --title "<what you need>" --spec FILE`. Passive discovery lists it as skipped.

## Idempotency

OPEN PRs are updated only when local commits are ahead or the effective body changed. Matching MERGED work is `already-merged`; zero-ahead work without a PR is `no-changes`. Remote divergence, wrong bases and unavailable remote objects stop the run before push.
An `all` run that creates or updates two or more PRs cross-links their URLs inside an idempotent marked body block.

## State and command examples

- Pass `--config PATH` explicitly in hermetic tests; normal invocations use the checked-in registry and optional host overrides.
- `--state-file PATH` overrides the derived ledger filename; `--state-dir DIR` overrides the external state root.
- Every command accepts `--json`; JSON is emitted even when it is omitted.
- Ledger creation is atomic and idempotent. A terminal ledger requires explicit `--reset`.
- `init` with an owned ledger requires the same non-empty `--thread-owner`; an omitted owner is a mismatch.
- `init --reset` restores fresh policy lists and clears `threadOwner` when omitted; `watchUntil` resets to `checks` unless `--watch-until merged --auto-merge-enabled` explicitly renews authorization.
- The initial `expectedHead` and all heads subsequently pushed by this monitor are retained in `pushedHeads`.
- A stale owned head never consumes a wake or fix cycle; a foreign head escalates without overwriting external work.
- `status` is read-only and is the recovery entry point after compaction; it never fetches GitHub.
- `inspect` is stateless and writes no ledger, including when it emits a watch action.
- `record-watch` without `--ended` is idempotent while pre-watch or watching.
- `record-watch --ended` is permitted in all non-terminal phases and never implicitly ends a fix.
- `record-comment` persists the parent's explicit disposition, so it survives same-wake re-triage.
- `record-rerun` checks atomic per-key and session caps before recording any new key.
- `record-fix-start` checks atomic cycle and signature caps before incrementing counts.
- `record-candidate` never trusts caller-provided tree strings.
- `record-validation` recomputes the validator verdict; caller strings such as `PASS` are not evidence.
- `record-commit` is a pre-push gate, not a command that commits; the parent performs Git mutations.
- `record-push` is a post-push gate that rechecks the real worktree; it does not perform a push.
- `record-abort` clears an active fix and returns escalation for the parent to report.
- `record-unwatch` makes the session terminal and clears the active fix.
- The parent owns all remaining Git operations and all PR links/watches; delegates own neither.
- Logs and verdicts are external artifacts, never added to the repository or `.git`.
- The default clock is UTC; history retains only the most recent 100 entries.

```bash
python3 tools/pr_monitor.py inspect --pr URL --snapshot FILE
python3 tools/pr_monitor.py triage --pr URL --snapshot FILE --wake
python3 tools/pr_monitor.py triage --pr URL --snapshot FILE --log CHECK=FILE
python3 tools/pr_monitor.py record-comment --pr URL --item KEY --as actionable
python3 tools/pr_monitor.py record-rerun --pr URL --head SHA --key run:123
python3 tools/pr_monitor.py record-fix-start --pr URL --item conflict
python3 tools/pr_monitor.py record-candidate --pr URL --worktree DIR
python3 tools/pr_monitor.py record-validation --pr URL --verdict-file FILE --worktree DIR
python3 tools/pr_monitor.py record-commit --pr URL --worktree DIR
python3 tools/pr_monitor.py record-push --pr URL --head SHA --worktree DIR
python3 tools/pr_monitor.py status --pr URL
```

## Continuous monitoring and remediation

- Default `until: "checks"`; `until: "merged"` requires `--auto-merge-enabled` plus repository policy and exact author `SFenton`. Wake is never a merge decision: `handback_clean` emits `mergeDecision: false`.
- Prefer T3 `pull_request_read(include=["checks","threads","comments"])` (full check lists; count-only summaries cannot verify must-exist checks), `ci_logs`, `ci_rerun`, `watch_pull_request`, `unwatch_pull_request`. `--fetch-gh` / `gh` is a fallback only when T3 PR tools are absent or for explicit read-only smoke checks.
- Normal monitoring is snapshot-first and network-free: save PR state externally, then use `python3 tools/pr_monitor.py triage --pr URL --snapshot FILE|- --wake`. Omit `--wake` for pre-watch and same-wake re-triage after `inspect_logs` or `classify_comments`.
- The CLI emits `fst.pr-monitor/v1`; dispatch on JSON `action`, `shouldWatch`, `shouldUnwatch`. State is `${FST_PR_MONITOR_STATE_DIR:-${XDG_STATE_HOME:-~/.local/state}/fst-pr-monitor}`; optional `--state-dir` / `--state-file` overrides it. Ledger: `<owner>__<repo>__pr-<n>.json`. Artifacts, logs and validator verdicts stay outside Git: `<state-dir>/artifacts/<owner>__<repo>__pr-<n>/`.
- A T3 watch persists across pushes and reruns until explicitly unwatched or T3 reports it ended. Never re-arm while `watching == true`. On explicit watch-end at any non-terminal phase call `record-watch --pr URL --ended`; this preserves `fixing`/`pushing`, clears `watching`, and the next `record-push` / `record-rerun` / `triage` can arm a fresh watch.
- `record-unwatch --reason clean|merged|closed|escalated` is terminal. Unwatch before every clean, merged, closed or escalated handback; merged/closed unwatch is idempotent. A child never watches or unwatches; parent owns Git mutations and watch lifetime.
- No polling: no `sleep`, loops, `gh pr checks --watch`, `gh run watch`, `Monitor` or `ScheduleWakeup`. No silent model fallback: confirm `mai-code-2.1` and `gpt-6.1-terra` via `orchestrator_capabilities` (search if omitted); if unavailable, `record-abort --reason model-unavailable`, unwatch and escalate.

### Decision precedence (first match wins)

| # | Condition | Action / exit |
|---|---|---|
| 1 | Ledger terminal | `terminal` / `0`; no wake |
| 2 | PR `MERGED` | `terminate_merged` / `0`; preempts all phases; cancel delegates, unwatch idempotently, record merged; no wake |
| 3 | PR `CLOSED` | `terminate_closed` / `0`; same handling, record closed; no wake |
| 4 | `fixing` / `pushing` | `wait`, `busy` / `21`; no wake |
| 5 | Head differs but is in `pushedHeads` | Stale: `watch` / `20` if unarmed; `wait` / `21` if armed; no wake |
| — | `--wake` supplied and Rows 1–5 did not fire | Increment and persist `totalWakes` now |
| 6 | `totalWakes > 25` | `escalate`, `max-total-wakes-exceeded` / `4` |
| 7 | Foreign head not in `pushedHeads` | `escalate`, `foreign-head` / `4`; never overwrite external pushes |
| 8 | Blocking check `ACTION_REQUIRED` | `escalate`, `action-required` / `4` |
| 9 | Unhandled human comment, non-empty `COMMENTED`/`APPROVED` review, or empty 0-thread `CHANGES_REQUESTED` | `classify_comments` / `15`; parent records disposition, re-triages without `--wake` |
| 10 | Failing non-derivative blocking Actions check with `runId`, no logs, no pending sibling | `inspect_logs` / `11`; use canonical `checkKey`, then re-triage without `--wake` |
| 11 | Conflict, deterministic/unknown blocking failure, or actionable item | `delegate_fix` / `10`; exhausted fix/item cap: `escalate` / `4`; batch all active items, even while other runs pending |
| 12 | Blocking pending, failing run in progress, or empty checks when `expectAnyCheck` | `watch` / `20` if unarmed; otherwise `wait` / `21` |
| 13 | Only transient failures remain | `rerun_checks` / `12`; cap: `escalate` / `4`; wait for all sibling jobs first |
| 14 | Must-exist checks missing and none pending | `watch` / `20` pre-watch; `escalate`, `required-check-missing` / `4` while watching |
| 15 | All blocking checks pass, `watchUntil: merged` | `watch` / `20` if unarmed; otherwise `wait` / `21` |
| 16 | All blocking checks pass, `watchUntil: checks` | `handback_clean` / `0`; unwatch if armed |

### Budgets and check policy

| Budget | Default |
|---|---:|
| Fix cycles per session | 4 |
| Attempts for each item signature | 2 |
| Non-PASS validations plus preflight bounces per cycle | 3 |
| Reruns per `run:<runId>` on one head | 1 |
| Total unique rerun invocations | 2 |
| Non-terminal, non-busy, non-stale wakes | 25 |

- Registry only defines blocking/advisory/must-exist/aggregate checks; ignore snapshot `isRequired`. `app`: `inventory` must exist, `apple-ci` aggregates; `service`: no must-exist or aggregate checks. Missing `mustExistChecks`/`advisoryChecks`/`aggregateChecks` default to `[]`; `expectAnyCheck` defaults true for PR repos. All other checks are blocking, including absent path-filtered `apple-ci` only when it actually appears.
- Group by `(workflowName, name)`; latest start wins, zero-dates are missing, and queued reruns beat old completed failures. A failing aggregator sharing `runId` with failing blocking siblings is derivative: deterministic > unknown > transient; defer while siblings need logs or are pending. Standalone aggregators are normal blocking checks.
- Unknown, unavailable and non-Actions logs are always `unknown` → `delegate_fix`; a transient conclusion alone cannot authorize rerun. `--log CHECK=FILE` accepts canonical `workflow/name` or unambiguous bare name; `--log-unavailable CHECK` is for unavailable/expired logs, never for a run still in progress. Pending sibling jobs defer the failed job's logs and reruns.
- Deterministic diagnostics override transient patterns on other lines; on the same line transient wins. Generic Actions exit lines, `Run` headers and compiler warnings are ignored. Reruns use unique `run:<runId>` keys and wait until all sibling jobs finish.
- Unresolved, non-outdated inline threads are actionable and must contain at least one comment; absent, null or empty comment connections refuse `invalid-snapshot` / `incomplete review thread comments`.
  Parent replies marked `<!-- fst-pr-monitor -->` are ignored when selecting the latest comment; if every comment is marked, the thread is ignored. An empty comment object is not discarded. Resolved/outdated threads may omit comments; known bot banners, `<!-- pr_code:related -->` and pure acknowledgements are ignored. Edited bodies change their SHA-8 keys.
- Latest decisive review per author: non-empty `CHANGES_REQUESTED` is actionable and always warns `awaiting-re-review` until superseded by newer `APPROVED`/`DISMISSED`, even after addressed. Empty `CHANGES_REQUESTED` with threads opened by that reviewer is not actionable; zero reviewer-owned threads requires parent classification. Non-empty `COMMENTED`/`APPROVED` and human top-level comments (including `SFenton`) require classification.
- `record-comment --item KEY --as actionable|informational|declined`: actionable suppresses classification and enters fix; addressed/informational/declined suppress classification and fix; declined warns `declined-comments`. `record-push` marks active review/comment/thread signatures and explicit `--addressed-item` keys addressed.
- `mergeable: UNKNOWN` warns `mergeable-unknown`; conflicting/dirty merge state is actionable. Advisory failures warn `advisory-check-failed` without blocking. `ACTION_REQUIRED` escalates. Count-only failures synthesize blocking `ci-summary`; count-only passing with must-exist checks cannot prove them.
- Check sort: `(started or created or 9999 for pending, pending bit, numeric ID, completed, index)`. Sanitize `0001-01-01` and `0000-` before sorting.
- A GitHub Actions URL is parseable only when it contains `/actions/runs/<runId>` and optionally `/job/<jobId>`.
- A `StatusContext` uses its context as the bare name and cannot authorize a flake rerun without an Actions run ID.
- A non-empty count-only summary without positive failures or pending checks requires explicit non-null `passing`/`passed`, `failing`/`failed` and `pending`/`queued` counts; otherwise refuse `invalid-snapshot` / `incomplete checks summary`. Explicit zeros are valid. Listed checks and positive failures/pending do not require a complete summary.
- An empty check list is pending when `expectAnyCheck` is true, even for a service repo with no must-exist checks. `--no-expect-any-check` disables that expectation for `inspect` or `triage`, or stores it when initializing/resetting a ledger with `init`; must-exist checks still apply.
- A failing aggregator emits no item signature when it is derivative; failing siblings own the remediation signatures.
- Purely transient checks do not consume same-failure budgets in a mixed deterministic fix cycle.
- Deterministic diagnostic lines include compiler errors, test failures, guard diagnostics and Python runtime errors.
- Generic GitHub `Error:` lines are not deterministic evidence; transient runner/network patterns are explicitly enumerated in `pr_monitor.py`.
- `--log-unavailable` takes precedence over a transient conclusion: it cannot turn a failed check into a rerun.
- Parent attempts to fetch logs for an active run must wait, not mark those logs unavailable.
- The conflict signature is `conflict`; a check signature is `check:<canonical key>`.
- Inline threads, reviews and comments use their exact edit-sensitive keys, including `sha8(body.strip())`.
- Batch signatures are `batch:` plus 12 SHA-256 hex characters of sorted comma-joined item signatures.
- `handledItems` dispositions of `addressed`, `informational` and `declined` suppress actionable items; `actionable` explicitly enters the fix.

### Commands and exit dispatch

`inspect` is stateless; `init` is idempotent (`--reset` starts a new session); `triage` owns precedence; `record-watch` arms/ends; `record-comment` persists disposition; `record-rerun` records unique keys; `record-fix-start` starts a cycle; `record-candidate` captures the tree; `record-validation` gates with `tandem_signoff.py`; `record-commit` pins `pushHead`; `record-push-failed` bounces/escalates; `record-push` advances the owned head; `record-abort` exits active work; `record-unwatch` terminates; `status` dumps the ledger. All commands output one JSON object.

Exit `0`: clean/merged/closed, successful mutations or validation PASS; `2`: usage/invalid config or JSON/flags; `3`: precondition refusal, never directly unwatch; `4`: escalation, unwatch if armed; `5`: explicit `--fetch-gh` read failure; `10`: fix; `11`: logs; `12`: rerun; `13`: bounce; `14`: revalidate; `15`: classify; `20`: watch; `21`: wait.

### Conflict and remediation order

1. Verify local `HEAD == expectedHead` (`git -C <dir> rev-parse HEAD`); mismatch → `record-abort --reason local-head-mismatch`. For conflict, probe `pr_code.py <mode> --dry-run --skip-preflight --json` regardless of exit; empty `repos`, protected/shared common Git, `protected-checkout`, or null/empty remote → `record-abort --reason conflict-needs-fetch`.
2. Run `record-fix-start --item <sigs...>`; batch all actionable items.
3. For conflict, parent runs `git fetch <remote> <base> && git merge --no-ff --no-commit <remote>/<base>`; on non-conflict failure → `record-abort`. Never rebase, amend pushed history, force-push or reset hard.
4. Delegate `mai-code-2.1` (`high`, `isolation: "shared"`, `role: "implementation"`) to fix/resolve uncommitted (no subagents, watch or commit/push). A commit-message-only preflight bounce, e.g. missing trailer, where `HEAD != expectedHead` and worktree is clean: parent instead amends ONLY that unpushed local commit, never `expectedHead` or pushed history.
5. Run `record-candidate --worktree <dir>`: verifies HEAD against `expectedHead` / `bouncedHead` and captures the exact working tree; no-diff on expected HEAD is refused. Any exit `3` → `record-abort --reason <refusal>`.
6. Delegate fresh `gpt-6.1-terra` (`medium`, `isolation: "shared"`, `role: "review"`, read-only) to validate `git diff <expectedHead>` plus untracked files, unpushed commit messages (`git log <expectedHead>..HEAD` when present) and verification commands. Strict final non-empty line: `VALIDATION: PASS` or `VALIDATION: FAIL`; never append a PR line.
7. Save verdict at `<state-dir>/artifacts/<owner>__<repo>__pr-<n>/cycle<N>-v<M>.txt`; run `tandem_signoff.py check --kind validation <file> --json` and `pr_monitor.py record-validation --verdict-file <file> --worktree <dir>`. Non-PASS: `13` bounce, `14` revalidate within cap; any exit `3` → `record-abort --reason <refusal>`.
8. Only on `PASS`: if uncommitted changes or `MERGE_HEAD` (`git rev-parse --verify --quiet MERGE_HEAD`) exist, parent stages `git add -A` and commits forward (`git commit --no-edit` for merge; otherwise `git commit`, preserving `Release-Note:` + `Co-authored-by`). Skip an empty commit for a clean message-only bounce. Immediately run `record-commit --worktree <dir>` BEFORE Steps 9–10: HEAD differs, is forward, tree equals validated tree, worktree clean and no MERGE_HEAD; pins `pushHead`. Exit `3` → abort before push.
9. Run `pr_code.py <mode> --dry-run --json` (full preflight). Exit `6` → `record-push-failed --reason <reason> --bounce --worktree <dir>`; other failures → `record-push-failed --reason <reason>`.
10. Push through `pr_code.py <mode> --create none --json`. Exit `6` follows the same bounce; other failures escalate via `record-push-failed --reason <reason>`. Call `pull_request_edit` if `update` emitted: `contracts.yml` re-triggers on `edited` and cancels its in-flight run; dedup supersedes it when the new run registers. Then `record-push --head <sha> --worktree <dir> [--addressed-item ...]`; exit `3` → abort.
11. Dispatch on `shouldWatch`: arm `watch_pull_request` and `record-watch` only when true; end turn.

ANY unexpected exit from a `record-*` command during `fixing`/`pushing` (anything other than that command's documented `0`/`4`/`13`/`14` codes), including exit `3`, routes immediately to `record-abort --reason <refusal>` → exit `4` → unwatch if `shouldUnwatch` → `record-unwatch escalated` → report. Never stall in `busy` or unwatch directly on exit `3`.

### Compaction and escalation

- Run `pr_monitor.py status`. In `fixing`, check live delegates; if none, `record-abort --reason lost-delegate`. In `pushing`, reconcile only when `HEAD != expectedHead`, worktree clean (`git status --porcelain=v1 --untracked-files=all` empty, no MERGE_HEAD), and `HEAD^{tree} == validatedTree`: if `pushHead` unset, `record-commit --worktree <dir>` first; if `HEAD == pushHead` and remote already matches, `record-push`; if `HEAD == pushHead` unpushed, `pr_code.py` push follows Step 10 (exit `6` bounces; other failures escalate; `pull_request_edit` on `update`), then `record-push`; otherwise `record-abort --reason lost-push-state`.
- Uniform escalation report: PR URL; `expectedHead` vs `snapshot.headSha`; exact reason; used/max `totalWakes`, `fixCycles`, `rerunsTotal`, `validationAttempts`; failing checks with evidence ≤300 chars/line and ≤20 lines / 4 KB per check; per-signature `failureCounts`; local `git status --short` and MERGE_HEAD (untouched); last validator verdict file under artifacts if any; concrete manual next steps.
- Escalation is non-destructive: never `git reset --hard`; leave uncommitted edits and MERGE_HEAD intact for operator inspection.
- Reports retain exact `reason`, `expectedHead` and `snapshot.headSha`, plus every relevant failure signature.
- A fix cap is checked again by `record-fix-start`, independently of triage's earlier decision.
- A validation cap counts FAIL, MISSING and preflight bounces within that cycle; a cap clears active work and returns to the applicable monitoring phase.
- A preflight bounce records `bouncedHead`/`bouncedTree` only for a local commit distinct from `expectedHead`.
- A bounced candidate may edit files atop that commit or amend only its unpushed message; a rogue tree-changing commit is refused.
- The candidate snapshot preserves tracked-but-ignored entries and uses a private index; the real index remains unchanged.
- `record-commit` and `record-push` use `git status --porcelain=v1 --untracked-files=all`, plus the Git MERGE_HEAD probe.
- The remote branch is checked only during recovery reconciliation; normal monitoring remains snapshot-first.
- A clean handback still reports `awaiting-re-review` if the latest decisive review remains CHANGES_REQUESTED.
- `record-unwatch` must not be called merely because a command refused with exit `3`; only escalation after `record-abort` ends the watch.
