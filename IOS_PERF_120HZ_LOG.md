# iOS 120 Hz p99 campaign — rules and running log

Branch: `users/stefen/ios-perf` (start 2026-12-03, from `030080bbb`). History and
methodology from earlier sessions: [P99_PROGRESS.md](P99_PROGRESS.md),
[tools/ios-perf-archive/README.md](tools/ios-perf-archive/README.md),
[.agents/testing/apple/uikit-perf.md](.agents/testing/apple/uikit-perf.md).
**Read this section first after any context compaction.**

## Standing instructions (owner, 2026-12-03 — verbatim intent)

- **Models.** Research: Opus 5.5 high. Design: Opus 5.5 high. Implementation:
  MAI-Code-2 xhigh. Menial tasks: GPT-6.1 Terra medium. Every work item is
  delegated to a subagent with the appropriate model; the main session only
  orchestrates.
- Most pages already scroll at 120 Hz 99% of the time. **Suggestions** is the exception.
- The iPhone 18 Pro is connected, unlocked and will not lock; the owner is away.
  - Run synthetic flicks via XCUITest without needing a password
    (DevToolsSecurity enabled by owner 2026-12-03; login keychain no-timeout).
  - Run tests in a **developer-signed app that talks to the prod service**, so the
    network is part of the measurement.
- Goals:
  1. Meticulously research how individual pages/components improved their
     performance, and coalesce those wins into higher-level/base components so
     every page that inherits/builds on them benefits.
  2. Suggestions: run a synthetic test against the prod backend; analyze opportunity
     areas to hit p99 120 Hz; make one improvement, test, compare to previous —
     **keep if improved, revert if not or if regressed**, keep iterating.
  3. If a change touches other pages broadly, test those pages too.
- Done when: **all pages scroll at p99 120 Hz**, and we know which code moved where
  so one change improves many pages/components.
- Approved to iterate autonomously. Track efforts, attempts, failures/successes here.

## Operating rules (derived from repo invariants)

- One device/simulator workload at a time on this host; hold `tools/devcap.py`
  leases. Pin `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` per command.
- Never send `X-API-Key` or selected-profile headers; only allowlisted keyless reads
  ([service-safety](.agents/platforms/service-safety.md)). No production load/route sweeps.
- p99 gate: nearest-rank p99 of presented-frame intervals (frame lifetimes
  `start+duration`, never swap-ID joins) ≤ `1000/120 + 0.05` = 8.3833 ms per window.
- A/B: same gestures, same device conditions (thermal nominal, Low Power off),
  change one thing at a time, compare against the immediately preceding kept build.
- Shared tools (`devcap`, `sim-slim`, pose code) are owned by `SFenton/apple-devtools`;
  don't edit them here.

## Baseline and per-attempt log

| # | Date | Build/commit | Change | Page(s) | Windows | p99 per window (ms) | Verdict |
|---|---|---|---|---|---|---|---|
| — | 2026-12-02 | `606e2f871` (prior session) | — | Suggestions live coasts | 3 | 20.84 / 20.84 / 20.84 | prior baseline, miss |

## Coalescing map (which code lives where)

_To be filled from research R1._

## Suggestions opportunity list

_To be filled from research R2._

## Session log

- 2026-12-03 08:50 — Session start. Read P99_PROGRESS.md (prior: live Suggestions
  coasts 20.84 ms p99, drags passing at 8.34 ms on some builds). Owner enabled
  DevToolsSecurity. Dispatching R1 (coalescing research), R2 (Suggestions
  opportunity analysis) and T1 (device baseline against prod).
- 08:58 — Dispatched: R1 coalescing research (Opus 5.5 high) → `session-state/…/research/R1-coalescing.md`;
  R2 Suggestions metric + opportunities (Opus 5.5 high) → `…/research/R2-suggestions.md`;
  T1 device baseline vs prod (Terra 6.1 medium) → primary repo
  `apple/build/perf/pro18-120hz-20261203/BASELINE.md` + reusable `run_suggestions_ab.sh`.
