`FST_TRIAL_PROMPT_APPEND=1` offers exactly one successfully generated continuation to the already installed compact Suggestions list immediately after `loadMore` returns.

The default remains unchanged. The handoff checks cancellation, live foreground visibility, sheet coverage, compact layout, account, available-player state, publication, mix, filter, instruments, claim ledger and rendered boundary. It then uses the existing `updateList` path; a later observer callback takes the normal stable-snapshot fast path.

Baseline: `duo-suggestions-header-20261201/source` at `57e79276f`, with product fix `b3cd932e8`. The hunk sits between the immutable task token and existing live-boundary guard, leaving fixture telemetry around the existing await intact.
