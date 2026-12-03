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

## Metric decision (2026-12-03, from R2)

Earlier "passing" pages were graded **finger-down only** (sustained drags ≥300 intervals);
Suggestions also passes that (8.340–8.341 ms live). The 20.84 ms Suggestions miss was
**release→full stop**, which every page *and a bare UIScrollView* fails (slow tail moves
<1 px/refresh; ProMotion rate is a preference). Uniform gate adopted for ALL pages:
1. **Contact** (drag-begin→release): p99 ≤ 8.3833 ms.
2. **Fast coast** (release→speed < 300 pt/s, from release velocity + UIKit decel rate): p99 ≤ 8.3833 ms.
3. **Tail** (<300 pt/s → settle): report only (hitches, actual-over-requested period).
New finding: every page dips to 80 Hz for 5–7 frames ~33 ms after release (our contact
rate link disarms before UIKit's coast vote) → fails gate 2 on stock builds.

## Suggestions opportunity list (R2, ranked)

- **O1** shared: hold contact `UIUpdateLink` ~100 ms after release when decelerating
  (`UKEdgeFades.swift:122-181`) — all pages; only lever on gate 2.
- **O2** Suggestions: in-place metadata rebind instead of rebuild (`UKSuggestionCardView.swift:326-363`).
- **O3** Suggestions: arithmetic rival/chip row heights (`UKSuggestionsViewController.swift:970-981`).
- **O4** remove no-op rounded clips on continuation panels / first-page cards (GPU offscreen).
- O5/O6 minor. Full tried-and-rejected list: `session-state/…/research/R2-suggestions.md` §2.

## Session log

- 2026-12-03 08:50 — Session start. Read P99_PROGRESS.md (prior: live Suggestions
  coasts 20.84 ms p99, drags passing at 8.34 ms on some builds). Owner enabled
  DevToolsSecurity. Dispatching R1 (coalescing research), R2 (Suggestions
  opportunity analysis) and T1 (device baseline against prod).
- 08:58 — Dispatched: R1 coalescing research (Opus 5.5 high) → `session-state/…/research/R1-coalescing.md`;
  R2 Suggestions metric + opportunities (Opus 5.5 high) → `…/research/R2-suggestions.md`;
  T1 device baseline vs prod (Terra 6.1 medium) → primary repo
  `apple/build/perf/pro18-120hz-20261203/BASELINE.md` + reusable `run_suggestions_ab.sh`.
- 09:02 — T1 **blocked**: HEAD has no release→settle signpost; runner/scorer hard-code 3 slow drags.
  Release `1546d27ba` built (UUID `FD8379E6-…`), runner built; no capture. Report:
  primary repo `apple/build/perf/pro18-120hz-20261203/BASELINE.md`.
- 09:04 — Dispatched I1 (MAI-Code-2 xhigh): passive `NativePageCoast` signpost in the
  shared scroll owner (all pages), N-flick XCUITest runner + generic page opener,
  contact/coast/fast-coast scorer, tracked one-command `tools/ios_flick_ab.sh`.
- 09:06 — R2 done (metric + O1–O6). Steered I1 to grade contact / fast-coast(<300 pt/s) / tail.
  Dispatched I2 (MAI-Code-2 xhigh, worktree branch `perf/o2-suggestions-inplace-metadata`) for O2.
  O1 waits for I1 (same shared scroll owner file).
