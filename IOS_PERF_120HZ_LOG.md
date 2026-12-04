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

Source: `session-state/…/research/R1-coalescing.md` (28 techniques inventoried). Status column
is tracked in the attempt log above; proposals land only after an on-device A/B keeps them.
Key facts: the shared drag-rate owner (`UKEdgeFades.swift`, bound via `ukRegisterScrollReflow`) already
covers every page except the Drawer and First Run; ~10 duplicated "rebuild only when shape changes" slots;
four ad-hoc height caches; artwork lookahead duplicated in Songs + Suggestions; only Songs measures arithmetically.

Ranked: P1 shared text/heading measurement → P2 one artwork lookahead pipeline → P3 shared measured-height
cache → P4 visible-range callbacks on the reflow collection view → P5 frame-yield warmer → P6 reuse slot /
rebind protocol → P7 grouped section material → P8 append anchor restore → P9 drag-rate owner file
(+ O1 grace) → P10 sheet pre-fit.

| From (current) | To (proposed) | Proposal |
|---|---|---|
| `UKSongInfoView.lineHeight(of:forWidth:)` UKSongRowView.swift:82-87 | `UKTextMeasure.height(_:font:width:maxLines:scale:)` in new `apple/Sources/FestivalUI/UIKit/Design/UKTextMeasure.swift` | P1 |
| `UKSectionHeaderView` stack layout, UKSections.swift:11-58 | frame layout plus `static func UKSectionHeaderView.height(title:subtitle:width:traits:)` (same file) | P1 |
| Suggestions heading fit, UKSuggestionsViewController.swift:968-969 | `UKSuggestionCardView.headingHeight(for:width:traits:)` (UKSuggestionCardView.swift) | P1 |
| Continuation row fit via `makeRow` + `fittedBody`, UKSuggestionsViewController.swift:976-979 / UKSuggestionContinuation.swift:69-80 | `static func UKSuggestionSongRowView.height(for:key:width:traits:)` | P1 / gap 2 |
| `Features/Songs/SongsArtworkLookahead.swift` (`SongsArtwork*`) | `apple/Sources/FestivalUI/Common/ArtworkLookahead.swift` (`ArtworkLookahead*`, with typealiases) | P2 |
| Songs driver UKSongsViewController+List.swift:585-692; Suggestions driver UKSuggestionsViewController.swift:344-393 | `UKArtworkLookahead` in new `apple/Sources/FestivalUI/UIKit/Background/UKArtworkLookahead.swift` | P2 |
| `UKSuggestionSongRowView.defersArtwork` / `beginDeferredArtwork` UKSuggestionCardView.swift:396-400 | `UKArtworkTileView.configure(raw:session:deferred:)` / `beginLoad()` | P2 |
| `UKShopGridCell.loadImage` UKShopViewController.swift:101-115; tile body UKArtworkTileView.swift:115-140 | `UKArtworkImageLoader` (UKArtworkTileView.swift) | P2 |
| `UKFittedCardBatchCell.fit` UKPageChrome.swift:425-463; `UKSuggestionCardView.measuredCell` :566-579; `UKSuggestionCell.preferredLayoutAttributesFitting` UKSuggestionsViewController.swift:30-43; Suggestions `heights`/`rowHeights`/`measuredAt` :947-990 | `UKMeasuredHeightCache<Key>` (UKPageChrome.swift, beside `UKSelfSizing`) and `UKSelfSizingCell.measurementKey` | P3 |
| `refreshVisibleBatch` trigger UKSuggestionsViewController.swift:1085-1097 | `UKScrollReflowCollectionView.onVisibleRangeChange` (UKScrollReflowCoordinator.swift) | P4 |
| `warmAppendedCards` / `cancelCardWarmup` UKSuggestionsViewController.swift:788-850 | `UKFrameYieldWarmer` in new `apple/Sources/FestivalUI/UIKit/Common/UKFrameYieldWarmer.swift`; the policy stays in `SuggestionCardWarmupPolicy` | P5 |
| `UKRowHostView` UKLeaderboardKit.swift:138; `UKSuggestionHeadingCell` UKSuggestionContinuation.swift:93; `UKSuggestionFooterCell` UKSuggestionsViewController.swift:66; `UKSearchResultCardSlot`; `UKBandViews` cards | `UKReuseSlot<V: UKRebindable>` in new `apple/Sources/FestivalUI/UIKit/Common/UKReuseSlot.swift` | P6 |
| `UKBoardMaterialDecorationView` / `UKBoardMaterialPolicy` (Leaderboards) | `UKGroupedSectionMaterial` in `apple/Sources/FestivalUI/UIKit/Design/`; adopted by `UKSuggestionCompactLayout` | P7 |
| Append anchor restore UKSuggestionsViewController.swift:686-707 | `UKScrollReflowCollectionView.ukApplyAppend(_:previousItemCount:isPureAppend:)` | P8 |
| `UKPassiveNativeDragRate*` + `UKNativeDragRate` UKEdgeFades.swift:7-201 | `apple/Sources/FestivalUI/UIKit/App/Layout/UKNativeDragRate.swift`; bind the Drawer and First Run | P9 |
| Notifications pre-fit (UKRootViewController+Navigation.swift) and Privacy preparation (UKSettingsPages.swift) | `UKModalScrollProviding.prepareForPresentation(width:)`, called by `UKSheet` | P10 |

Registry follow-up: after P1, P2 and P6 land, record the new canonical components in `contracts/patterns.json` (`section-headers`, `artwork-background`, `leaderboard-row` or a new `row-reuse` pattern), and add a `pattern_guard.py` rule against new page-local `prefetchArtwork(` drivers and `systemLayoutSizeFitting` inside `sizeForItemAt`.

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
- 09:07 — R1 done. Plan order: harness → baseline → O1 (+P9) shared → O2 → P1 shared measure
  (Suggestions headings + 11 section-header pages) → O3/P3 → P2/P4–P6; each A/B'd on device.
- 09:31 — I2 done: O2 candidate `26f52d294` on `perf/o2-suggestions-inplace-metadata`
  (worktree `t3-844b635f-…`): in-place metadata + rival/chip reuse; iOS/macOS builds, 27 card tests pass.
  Awaiting device A/B. I3 (P1, branch `perf/p1-shared-text-measure`) dispatched 09:07.
- 09:40 — I3 done: P1 candidate `7f7687758`+`ae7de4961` on `perf/p1-shared-text-measure`
  (worktree `t3-aafc5aaf-…`): `UKTextMeasure` + `UKSectionHeaderView.height` + Suggestions heading
  arithmetic; affects Songs, Suggestions, Search, Song Detail, Settings, Profile/Bands, Band Detail,
  Compete, Rivals, Leaderboards. 120 height comparisons ≤0.5 pt; AX1 keeps Auto Layout. Awaiting device A/B
  (Suggestions + spot-check several affected pages).
- 09:51 — I1 done (`2f819f033` coast witness, `416c4956c` runner, `22c9fd40d`+`bea6f2dd6` capture/grading,
  `tools/ios_flick_ab.sh <commit> <label> --page suggestions --workload flicks|sustained-drags`).
  Dispatched T2 (Terra): device baseline on `bea6f2dd6` (Suggestions flicks ×2, sustained, Songs flicks).
  Dispatched I4 (O4 clips, branch `perf/o4-suggestions-noop-clips`) at 09:40 and I5 (P9 file move +
  O1 100 ms release grace, branch `perf/o1-release-rate-grace`).
- 09:56 — T2 **blocked**: XCTest "Timed out while enabling automation mode". Device screenshot
  (`devicectl device capture screenshot`) shows iOS prompt **"Enter iPhone Passcode for XCTest — Enable UI
  Automation"**. DevToolsSecurity (Mac) is not enough; the phone passcode is needed once (or Settings ›
  Developer › UI Automation). Owner is away → fallback: in-app perf-only touch synthesizer (KIF-style
  UITouch/IOHIDEvent injection, compiled only with `FST_PERF_DRIVER`, launched via xctrace launch args).
  Caveat: in-process touches bypass backboardd HID touch boost — results labeled "in-app driver".
  Before each device run, re-check via screenshot whether XCTest automation became available.
- 09:58 — Dispatched **I6** (MAI-Code-2 xhigh, shared checkout): `FST_PERF_TOUCH_DRIVER`-gated in-app
  UITouch/IOHIDEvent driver + `ios_flick_ab.sh --driver inapp`, songs/suggestions page registry, on-device
  smoke captures. I4 (O4) and I5 (O1+P9) still running in worktrees.
- 10:00 — Dispatched **I7** (O3 arithmetic rival/chip heights, on top of O2 `26f52d294`, branch
  `perf/o3-suggestions-arith-heights`) and **I8** (O5/P4 shared visible-range callback in
  UKScrollReflowCollectionView, branch `perf/o5-visible-range-callbacks`), both MAI-Code-2 xhigh in
  worktrees, no device use. Running: I4, I5, I6, I7, I8.

## A/B queue (device, in-app driver; one arm change at a time vs. last kept build)
| # | Candidate | Branch / commit | Pages to measure | Status |
|---|---|---|---|---|
| 0 | Baseline HEAD (+driver) | users/stefen/ios-perf `7f8251a41` | suggestions (flicks ×2, sustained), songs | smoke done; deep-flick baseline pending |
| 1 | O1+P9 release rate grace (shared) | perf/o1-release-rate-grace `3f787af90` (P9) + `9e5a45bc0` (O1) | suggestions, songs, leaderboards, rivals | ready |
| 2 | O2 in-place metadata rebind | perf/o2-suggestions-inplace-metadata `26f52d294` | suggestions | ready |
| 3 | P1 shared text measure (shared) | perf/p1-shared-text-measure `ae7de4961` | suggestions, songs, search, settings | ready |
| 4 | O4 no-op clip removal | perf/o4-suggestions-noop-clips `9011c2ba5` | suggestions | ready (0 px diff /36, offscreen layers 2→1) |
| 5 | O3 arithmetic heights (on O2) | perf/o3-suggestions-arith-heights `9ff453b2a` (contains O2+P1 cherry-picks) | suggestions | ready |
| 6 | O5/P4 visible-range callback (shared) | perf/o5-visible-range-callbacks `f9d298d7d` | suggestions, songs | ready |
| 7 | P5 UKFrameYieldWarmer (compact warm-up on) | perf/p5-frame-yield-warmer `e1e15a18b` | suggestions | ready |
| 8 | P6 UKReuseSlot (shared) | perf/p6-rebind-slot `4c0c787ee` | leaderboards, song detail, profile bands, search, notifications, suggestions | ready |
| 9 | P3 UKMeasuredHeightCache (shared) | perf/p3-measured-height-cache `0738dba24` | suggestions, songs, shop, player bands | ready (conflicts with O3 in sizeForItemAt) |
| 10+ | P2, P7, P10 | — | per change | not started |

Page coverage target (all must pass contact + fast-coast gates): Songs, Suggestions, Leaderboards,
Song Detail, Band Detail, Player Profile/Bands, Rivals, Compete, Shop, Search, Notifications, Settings.
- 10:16 — **I4 done**: `9011c2ba5` (worktree t3-17af2200). 0 differing pixels across 36 RGBA comparisons;
  rounded offscreen-requiring layers 2→1 (continuation + first-page). iOS/macOS Release builds green.
  Pre-existing sim failure `settledGroupedCardsPrefetchBeforeNextFlick` (also fails on base).
- 10:16 — **I5 done**: P9 `3f787af90` (drag-rate owner → UKNativeDragRate.swift), O1 `9e5a45bc0`
  (100 ms post-release rate grace), worktree t3-9155bbf8. 3/3 unit tests, iOS/macOS builds, guards green.
- 10:17 — Dispatched **I9** (P5 shared UKFrameYieldWarmer; enable compact Suggestions warm-up), MAI xhigh, worktree. Running: I6, I7, I8, I9.
- 10:17 — **I7 done**: O3 `9ff453b2a` on top of O2 `4aedc927b` + P1 `342a29e69`/`326bf3980` (worktree
  t3-b80d2f19). 273 arithmetic-vs-AutoLayout height comparisons within 0.5 pt; row-shape height cache; AX
  sizes keep fitter. Builds/guards green. A/B order: measure after O2 and P1 are judged (stacked).
- 10:24 — **I8 done**: `f9d298d7d` (worktree t3-1d945505). Shared visible-range callback; migrated
  Suggestions refreshVisibleBatch + Songs artwork lookahead. Not migrated (every-frame geometry): Songs /
  Notifications row fades, Leaderboards reflow/fade/probe. Builds/tests/guards green.
- 10:41 — **I9 done**: P5 `e1e15a18b` (worktree t3-bd8659d6). Shared UKFrameYieldWarmer; Suggestions
  regular+compact warm-up and Privacy Policy migrated; Leaderboards/Compete/Rivals/Song Detail still on
  UKOpeningFrame. Builds/tests/guards green. Only I6 (driver) still running.
- 10:42 — Dispatched **I10** (P6 shared UKRebindable/UKReuseSlot; migrate ~10 shape-change rebuild copies, Suggestions card excluded), MAI xhigh, worktree. Running: I6, I10.
- 11:29 — **I10 done**: P6 `04dc6f6a0`..`4c0c787ee` (worktree t3-d3a1ae0a). UKReuseSlot migrated: leaderboard
  row/cell hosts, band score parts, score-history rows, band views, notifications flags, global search,
  Suggestions continuation heading + footer. Not migrated: Songs dynamic pool, Suggestions card metadata
  (O2), board/page-chrome batch orchestration. Builds/tests/6 sim journeys green.
- 11:30 — I6 still iterating on device (smoke dirs inapp-smoke-suggestions-final{,2,3,4}, release-velocity/event-timestamp fixes). Dispatched **I11** (P3 shared UKMeasuredHeightCache, migrate 4 caches), MAI xhigh, worktree.
- 11:55 — **I11 done**: P3 `0738dba24` (worktree t3-0374f199). Shared UKMeasuredHeightCache; migrated
  Suggestions card/item/row caches, fitted-card batches (Suggestions + Player Bands), Songs metadata plans
  (Songs, Shop, First Run). Builds/tests green. Rebase conflict surface with O3: Suggestions sizeForItemAt.
- 13:00 — **I6 done**: in-app driver `7f8251a41` (FST_PERF_TOUCH_DRIVER-gated; `--driver inapp`).
  First on-device numbers this campaign (prod backend, in-app driver):
  | Capture | Contact p99 / n (per gesture) | Fast-coast p99 | Release pt/s |
  |---|---|---|---|
  | Suggestions flicks | 8.341/47, 8.342/47, **16.670/49**, 8.342/48 | 8.341, 8.339, 8.342, 8.342 (pass) | 1561,1591,1554,-1553 |
  | Suggestions sustained | 8.342/196, 8.341/200, 8.342/200, 8.342/201 (797 total) | 8.338, 8.342, 8.336, 8.342 | ~395 |
  | Songs flicks | **25.004/43**, 8.341/46, 8.342/45, 8.342/44 | 8.340, 8.342, 8.342, 8.342 | ~1560 |
  Findings: (a) fast-coast gate already PASSES on Suggestions/Songs at ~1550 pt/s; tail is 20.84 ms
  (48 Hz) report-only as expected. (b) flicks only travel ~1,440 pt → never reach continuation batches
  (where Suggestions' append/fit work lives) → workload too gentle. (c) contact fails are single-frame
  hitches (1 of ~47); per-gesture p99 == max at n<100 → need pooled contact grading (≥300 intervals).
  Next: I12 adds `deep-flicks` workload (≥3,500 pt/s, chained forward flicks deep into continuations)
  + pooled per-run gates; baseline ×2.
- 13:03 — Dispatched **I12** (MAI, shared checkout + device): deep-flicks/deep-drags workloads, pooled gates, more pages registered, baseline (Suggestions ×2, Songs, each new page). Dispatched **T3** (Terra): merge driver 7f8251a41 into all 9 candidate branches/worktrees.
- 13:05 — **T3 done**: driver 7f8251a41 merged into all candidates (O1 `87c66a3d4` — UKEdgeFades conflict
  resolved keeping relocation + driver hooks; O2 `2efe6a943`; P1 `d109a34f7`; O4 `956eee1df`; O3 `63efd776d`;
  O5 `c50bdbb02`; P5 `e48879bb6`; P6 `12b3f0f16`; P3 `d6d88b580`). macOS swift builds pass (iOS-only driver
  code not compiled there — first A/B build per arm is the iOS check).
- 14:49 — **I12 done** (HEAD `9ba50a828`): `deep-flicks` workload (16 flicks, release ~4,300–4,500 pt/s,
  250–400 ms gaps), pooled gates, page registry (12 pages). **Baseline (in-app driver, prod)**:
  | Capture | Depth / batches | Contact p99 / n / hitches | Fast-coast p99 / n / hitches | Tail |
  |---|---|---|---|---|
  | base-sugg-deep-1 | 18,793 / 6 | **16.67** / 312 / 22 | **20.84** / 813 / 513 | 20.84 |
  | base-sugg-deep-2 | 18,798 / 6 | **16.67** / 306 / 22 | **20.84** / 808 / 514 | 20.84 |
  | base-songs-deep-1 | 70,390 / 0 | **16.67** / 331 / 5 | **12.50** / 614 / 22 | 20.84 |
  Run-to-run variance is tiny (hitches 22/22, 513/514) → A/B resolution is good.
  Observations: Suggestions fast-coast is 63% at 48 Hz (20.84 ms) — a rate-selection problem, not
  sporadic hitches; Songs fast-coast drops to 80 Hz (12.5 ms) 22×. Contact hitches cluster in first
  ~28 ms of a gesture (catching a coasting list). Appends happen in gaps, not scored windows. Suspect:
  Suggestions (18.8k pt total) may hit content end while the modeled window still counts as fast.
  Pages not gradeable yet: Song Leaderboard (readiness timeout), Search (1-char query < 2 min),
  Settings (no coast signpost), Song Detail (marker count 15/16).
- 14:52 — Dispatched **R3** (Opus high, offline): is Suggestions' 48 Hz fast-coast real or content-end/next-contact artifact; touch-down hitch cause; ranked experiments. Dispatched **T4** (Terra, device): merge HEAD into O1 arm, A/B O1 deep-flicks (sugg ×2, songs ×1) + baseline re-check base-sugg-deep-3.
- 14:53 — Dispatched **I13** (MAI, worktree, no device): make Song Leaderboard / Search / Settings / Song Detail gradeable (bind Settings to shared scroll owner if missing); audit other registry entries. Running: R3, T4, I13.
- 14:59 — **R3 failed**: disk full (ENOSPC). Each capture writes ~500 MB derived-data. Cleanup: removed derived-data/xcodegen-cache from completed capture dirs (perf dir 27→6.4 GB) and Xcode DerivedData entries older than 36 h (caches; ~3.9k entries). Free space 2 GB → 85 GB. Re-dispatched as **R3b** (Opus high, same brief). TODO: harness should delete per-capture derived-data after install.
- 15:01 — **O1 partial (T4, Suggestions deep-flicks ×2)**: contact p99 16.67/16.67 (303/308 iv, 19/23 hitches) vs base 16.67 (312/306, 22/22) — no change. Fast-coast p99 20.84/20.84 (878/867 iv, **398/399** >8.38 ms) vs base 20.84 (813/808, 513/514) — ~22% fewer slow frames and more frames in window, but p99 gate unchanged. Songs arm (ab-o1-songs-deep-1) stalled at source checkout when disk filled; T4 session idle since 14:57.
- 15:04 — T4 session wedged after ENOSPC (no events since 14:57; task_cancel unavailable). Dispatched **T4b** (Terra, device): ab-o1-songs-deep-1 + base-sugg-deep-3, deleting derived-data after each capture.
- 15:04 — **T5** done: perf/harness-dd-cleanup (9151616d3 + orchestrator fix 71336839c: rsync also excluded apple/DerivedData, which made worktree-arm source/ copies ~1.1 GB). Merge into users/stefen/ios-perf deferred until T4b's captures finish (don't edit the running bash script).
- 15:05 — Dispatched **T6** (Terra, no device): merge harness 9ba50a828 into the 8 remaining candidate branches. Running: T4b, R3b, I13, T6.
- 15:06 — Dispatched **I14** (MAI xhigh, worktree, perf/p2-artwork-pipeline) and **I15** (MAI xhigh, worktree, perf/p7-grouped-section-material; simulator only). P8/P10 deferred: correctness / sheet-open only, no scroll-p99 gain per R1.
- 15:08 — **R3b done** (research/R3-baseline-analysis.md). Q1: Suggestions 20.84 ms fast-coast p99 is an artifact — odd gestures hit loaded-content end 10–343 ms after release; all ≥20 ms intervals are post-boundary bounce/settle; cut at boundary → p99 12.50 ms. That 12.50 is real: after release UIKit decel is given **80 Hz** because the drag-rate link disarms at release (O1 shows 8.33 ms exactly for its 100 ms hold). Next-touch overlap and model divergence refuted. Q2: contact hitches are a driver artifact (exact 12.5/16.67 quanta within 50 ms of touch-down, before the driver's 120 Hz link starts); excluding them → contact p99 8.34 on all captures. Other candidates (O2,P1,O4,O3,O5/P4,P5,P6,P3) not expected to move either gate (no app stalls in scored windows) — re-test later for headroom.
- 15:08 — Dispatched **I16** (MAI, perf/harness-boundary-driver: boundary signpost + fast-coast cut + post-boundary report window, driver pre-arms 120 Hz before touch-began, Suggestions waits for loaded range), **I17** (MAI, perf/o1b-fast-coast-hold: keep drag-rate link armed until coast speed < 300 pt/s — revisits rejected "speed handoff" under the new gate), **I18** (MAI, perf/o6-footer-spinner-rate: pause offscreen UKLoadingView + explicit frame-rate range; tests sticky-80 Hz hypothesis). A/B order revised: harness (I13+I16+T5) → re-baseline → O1b → O6 → O1b+O6 → others for headroom.
- 15:18 — **T4b done; O1 verdict: REJECT (not merged).** Songs: contact p99 16.67→12.50 (5→8 slow), fast-coast p99 12.50→12.50 but slow **22→91** (regression); Suggestions: fast-coast slow 513→398 but p99 unchanged. base-sugg-deep-3 reproduces base (16.67/306/19; 20.84/817/510). Hypothesis: disarming the 100 ms hold re-triggers system rate selection → 80 Hz on Songs, whose coast was natively 120 Hz. O1b (I17) must be judged on Songs as well as Suggestions; a hold that disarms mid-coast may need to hand off to a non-voting state rather than an explicit lower range.
- 15:18 — Merged **T5** perf/harness-dd-cleanup (+71336839c) into users/stefen/ios-perf (5def87650); harness tests 15/15.
- 15:18 — **T6 done**: 9ba50a828 merged into O2 8d5f333aa, P1 784be72e3, O4 523614738, O3 f8090c5f5, O5/P4 e3a9af926, P5 96d049b21 (resolved Suggestions overlap), P6 596eddb43, P3 2f1fc8312; all build. Dispatched **T7** (Terra, device): base-songs-deep-2 + ab-o1-songs-deep-2 to confirm O1 Songs regression.
- 15:24 — **T7 done: Songs is bimodal run-to-run.** base fast-coast slow 22 / 86; O1 91 / 16 (contact p99 base 16.67/12.50, O1 12.50/8.34). The O1 Songs "regression" was noise → O1 verdict amended: **neutral on Songs, not merged, superseded by O1b**. Rule from now: Songs needs ≥3 runs per arm (compare medians of slow counts) until the bimodal cause is found — likely the same sticky-80 Hz state R3 saw (G12/G13 after list-end); O6 (I18) tests it.
- 15:25 — **I14 done (P2)**: perf/p2-artwork-pipeline (wt t3-71f709d9-e42a0d31f8ea9874; c6bed83d6, 0c8116acb, d7cc5c89c). Moved: Songs plan → Common/ArtworkLookahead.swift; Songs+Suggestions drivers → UIKit/Background/UKArtworkLookahead.swift; Suggestion-row deferral → UKArtworkTileView.configure(deferred:)/beginLoad(); tile+Shop loaders → UKArtworkImageLoader. Builds/tests/guards pass. Queued for headroom A/B (not expected to move gates per R3).
- 15:25 — Dispatched **T8** (Terra, device): base-songs-deep-3 + one-run survey on 9ba50a828 of Leaderboards, Rivals, Compete, Shop, Player Profile, Notifications (pre-I16 harness; for prioritisation only). **R4** (Opus) analysing Songs bimodal 80 Hz.
- 15:27 — **I17 done (O1b)**: perf/o1b-fast-coast-hold (wt t3-ee7c0eb6-d0b446a966ac17c0; merge 2019c1ac6, impl 6b61bed13, docs 81448562a). UKNativeDragRate holds 60–max/pref-max ≥100 ms then while smoothed speed ≥300 pt/s (model fallback |v0|·0.998^t); disarms at boundary/bounce, touch-down, decel end, visibility loss, Low Power, serious thermal, Reduce Motion, 3 s cap. A/B deferred until I16 harness lands (Suggestions ×2, Songs ×3 vs re-baseline).
- 15:29 — **I16 done**: perf/harness-boundary-driver (wt t3-d32c9db4-d4d4e59fc0aa8334; 1bb967509 driver pre-arm + range-wait + shared NativePageCoastBoundary signpost in UKObservedPageDrag/UKEdgeFades; 61c2ffd91 scorer boundary cut + post-boundary report window + legacy proxy). Offline re-score (proxy): Suggestions fast-coast 20.84/813/513 → **12.50/452/319** (post-boundary 25.00/361/194); O1 sugg 12.50/504/206; Songs unchanged. Real target confirmed: 80 Hz coast. Merge deferred until T8 survey finishes (scorer swap mid-survey would mix scorers); candidates must then merge it (boundary signpost lives in app code).
- 15:38 — **R4 done** (research/R4-songs-bimodal.md): Songs G1–G11 always 120 Hz, G12 always 80 Hz; runs diverge only at G14–G16. Likely cause is the **driver**: its setContentOffset(animated:false) reset truncates G11's list-end bounce (~301 ms after release, all runs) → next coast sticky 80 Hz; G13's top bounce usually clears it. 80 Hz follows release speed, not app cost; a 120 Hz app request overrides it. No spinner on Songs (spinner theory Suggestions-only). With current workload ~10 runs/arm needed; expect ~3 after driver fix. Dispatched **I19** (MAI, in I16 worktree): driver waits for full settle (no rubber-band) before reset + PerfDriverReset signpost parsed as report-only marker.
- 15:38 — **I15 done (P7)**: perf/p7-grouped-section-material (wt t3-d2ef4e65-8bb34005a475ab8c; 27df9232e, 940eb342d). Moved UKBoardMaterialDecorationView/Policy → Design/UKGroupedSectionMaterial.swift (Leaderboards via UKGroupedSectionMaterialProviding; Suggestions one decoration per category in UKSuggestionCompactLayout). Code census: Suggestions corner-clip card sites R→G (rows→category runs). **Visual parity unverified** (simulator boot status 148) — gate: device A/B screenshot-before.png diff vs base on Suggestions + Leaderboards before keeping.
- 15:44 — **I18 done (O6)**: perf/o6-footer-spinner-rate (wt t3-38eaaaa4-9906c9bcd9756d59; 0882e2ddc, 7cd579d7c). Canonical UKLoadingView arc pauses when hidden/offscreen/detached, explicit 30–60 Hz range; Suggestions footer pauses via willDisplay/didEndDisplaying; sweep covered all consumers. Awaiting device A/B (Suggestions).
- 15:51 — **T8 survey done** (9ba50a828, pre-I16 harness, 1 run each): Songs base-3 contact 12.50/323/11, fast-coast 12.50/549/**154** (Songs slow counts so far 22/86/154 — bimodal/driver-reset). Leaderboards 8.34/193/1 | 20.84/350/30; Rivals 8.34/194/1 | 20.84/369/17; Compete 16.67/194/2 | 20.84/356/25; Shop 16.67/197/2 | **8.34/390/0**; Player Profile 8.34/194/0 | **8.34/388/0**; Notifications 8.34/179/0 | 20.84/269/20 (inconclusive: incomplete interval + direction mismatch). Short pages (~2.5–4.3k pt) likely bounce at list end inside the fast-coast window like Suggestions → re-score after I16 boundary cut. Contact <300 intervals on short pages → pool ≥2 runs.
- 15:58 — **I16 harness merged** into users/stefen/ios-perf (d90810fa3; scorer tests OK). Merged into O1b (9e051b6a1; UKEdgeFades conflict resolved by porting the I16 scrollViewDidScroll coast-boundary hook into UKNativeDragRate.swift; swift build release OK) and O6 (clean). Dispatched **T9** (Terra, device): Suggestions base/O1b/O6 x2 interleaved, labels h2-*-sugg-{1,2}. I19 (driver settle-before-reset) and I13 still running; Songs A/B waits for I19.
- 15:59 — Merged d90810fa3 (I16 harness) cleanly into P2 f6de2b2d3, P7 d29193c02, P5 7ab4eb90b, P6 13f9bb459, O2 407149d32, O3 7bac0b3d3, O4 a184d6c0b, P1 ba5538380, P3 933c87799, O5/P4 00af375ab (no conflicts; builds verified at A/B time).
- 16:35 — **T9 round 1 failed (all 3 arms x2 retries, exit 2):** I16's per-forward-flick range wait (<=8 s, Suggestions logged 2 PerfDeepForwardRangeWaitTimeout) pushed the deep plan past the fixed 60 s xctrace limit (no PerfPlanComplete), and the 75 s poll then deleted the temp dir mid-save ('Cannot save trace document'). Fixed in 94d4d020a: 150 s record + 180 s save grace, after-screenshot at 135 s. T9's later runs pick it up (scorer runs from shared ROOT); round 1 will be re-run. **I19b done** (c879678df on perf/harness-boundary-driver: settle-before-reset <=2 s, PerfDriverReset/PerfDriverResetWaitTimeout report-only markers; 562 py + 13 Swift tests). Merge held until T9 finishes so its arms share one scorer.
- 17:00 — **T9 partial (fixed 150 s window, boundary evidence = signposts):** Suggestions fast-coast (p99 / n / >8.3833): base 12.50/1500/570, 12.50/1495/571; O1b 12.50/1495/570, 12.50/1487/571; O6 12.50/1501/573, 12.50/1509/569. Contact 12.5–16.67 / ~305 / 7–12; post-boundary 20.84 / ~138 / ~83 (report-only). O1b and O6 show **no effect**; O1b not even its 100 ms floor that O1 achieved → suspect hold not engaging. Dispatched **R5** (Opus) to root-cause. Note: the fast-coast window is now ~3x larger (1500 vs 450 intervals) because the range wait keeps content ahead of the coast.
- 17:02 — **T9 final:** round-1 base and O1b failed twice (pre-fix 60 s window); O6-1-retry scored. O1b = base (570), O6 = base (571 avg) → both **no gain** on Suggestions as built; O1b under R5 investigation, O6 held for combined retest. **I19b merged** into users/stefen/ios-perf (b9b74eb8a; live tests + docs OK). Dispatched **T10** (Terra): h3 re-baseline Songs x3, Leaderboards, Rivals, Compete, Notifications, Shop, Player Profile, Suggestions.
- 17:05 — **R5 done** (Opus): O1b hold is cancelled in the same call that starts it — didEndDragging→beginFastCoast→refresh passes touching: isTracking, which UIKit still reports true inside didEndDragging, so shouldRemainArmed fails before the 100 ms floor. Evidence: release→first 80 Hz interval base ~25 ms, O1 ~125 ms, O1b ~25.5 ms. Real HID touches hit the same ordering (harness representative). Merge resolution was fine. Side finding: gesture 1 stays 8.33 ms on every arm (another 120 Hz request after page open). Dispatched **I20** (MAI): tracking latch + pure isNewContact + driver-only NativeDragRateHold signpost (report-only) + merge b9b74eb8a. Merged b9b74eb8a into O6.
- 17:21 — **I20 done** (O1b fix: merge d1df26362, fix ee7a79169 — release-tracking latch, driver-only NativeDragRateHold signpost + report-only scorer parsing; tests OK). **T10 h3 runs inconclusive** ('invalid-page-marker-count'): with I19's settle-before-next-gesture, a forward flick at the list end gives a contact (completed=0, travel 0) but no coast signpost at all (Songs 16/15 after G11 hits end; Leaderboards 16/6, G3-G12 no-ops each burning the 8 s range-wait timeout). Frame XML isn't retained, so no offline rescore. Dispatched **I21** (MAI, harness worktree): time-based contact<->coast pairing with no-coast samples, retain frame XML + rescore subcommand, skip range wait on finite pages, adopt hold parsing. T10 can't be cancelled; its remaining runs will need re-capture after I21.
- 17:35 — **T10 final:** all 9 non-Suggestions pages inconclusive (invalid-page-marker-count; awaiting I21). h3-base-sugg-3 (b9b74eb8a): contact 16.67/305/11, fast-coast 12.50/1489/570, post-boundary 20.84/145/86 — Suggestions baseline stable at ~570 across 4 runs and 2 harness revisions. Dispatched **T11** (Terra): fixed O1b (ee7a79169) Suggestions x3 + base x1 interleaved, labels h4-*.
- 17:36 — **I21 done** (perf/harness-boundary-driver a9e574c3f..e226ea37f): time-paired contact/coast with no-coast samples (equal-count output byte-stable), frame XML retained (gzip >5 MiB) + rescore subcommand, finite pages skip deep range waits (Suggestions waits only while continuation can extend), hold parsing adopted; 572 tools tests + Swift/Release builds OK. Merged e226ea37f into O6, P2, P7, P5, P6, O2, O3, O4, P1, P3, O5/P4 (all clean). Shared branch + O1b merge deferred until T11 finishes.
- 17:46 — **T11 partial (fixed O1b ee7a79169, Suggestions):** h4-o1b-sugg-1 fast-coast **pass** 8.342 ms / 1791 / **0 slow**; h4-base-sugg-1 fast-coast miss 12.50 / 1507 / 570; h4-o1b-sugg-2 fast-coast **pass** 8.342 / 1774 / 0. O1b eliminates the 80 Hz post-release cadence. Contact unchanged (O1b 8/306, 8/307; base 9/309; p99 16.67): one 16.67 ms interval starting 0-12 ms after touch-down. Dispatched **R6** (Opus): contact first-frame hitch mechanism (rate ramp vs work vs scoring artifact).
- 17:49 — **T11 final:** O1b-3 fast-coast 8.342/1788/0 (contact 16.67/310/5). O1b 3/3 runs 0 slow fast-coast vs base 570 → **O1b ACCEPTED**. Merged I21 (e226ea37f) into shared as 931c5ffac (=X, harness-only base), then O1b as f4b99b928 (=Y; tools/ took I21 superset, uikit-perf.md combined O1b bullets + I21 range-wait bullet; tools unittest OK, swift release build OK). Next: T12 A/B X vs Y on Songs + finite pages for regressions/re-baseline.
- 17:49 — Dispatched **T12** (Terra): X 931c5ffac vs Y f4b99b928, deep-flicks inapp: Songs x2 each + Leaderboards, Rivals, Compete, Notifications, Shop, Player Profile x1 each, interleaved; labels h5-{x,y}-<page>-N.
- 18:01 — **R6 done** (research/R6-contact-hitch.md): contact 16.67 ms intervals are mainly 'holes' — display already 120 Hz, first post-pan-began commit lands a frame early (driver sends .began after an await and .moved from CADisplayLink, outside the event-dispatch phase), next commit misses → one 16.67 ms present. Minor: 12.5 ms catches during 80 Hz coast (O1b fixes), one 25 ms first-drag (lazy UIUpdateLink in arm()?). Not a scorer artifact. Gesture-1 8.33 ms is a 1.09 s boundary hit, no app 120 Hz hold. **T12 bug:** Y (O1b) Songs captures exit 2 ×3 — 'Drag-rate hold has no unique release' (list-end no-coast contact arms a 0 ms hold). Fixed in 074778026 (drop unmatched holds; test added), cherry-picked to harness (93a63f756); harness synced with shared (b9fcf69a9). Y Songs needs re-capture. Dispatched **I22** (MAI): driver touch phases from UIUpdateLink .beforeEventDispatch, sync .began, ~3-frame pre-arm; report-only hole/rate-transition/app-late labels.
- 18:23 — **T12 interim + scorer fix 2:** every finite-page capture (X and Y) exited 2 with `invalid-reset-markers`: driver logs Int32 %d offsets, xctrace exports negatives (top inset, e.g. -116) as unsigned 64-bit (18446744073709551500). Fixed in dc69b2813 (signed decode; test added). Regenerated page-markers.json from retained os-signpost.xml (original kept as page-markers.json.orig) and rescored offline (report.rescore.*):
  | Page | X contact (p99/n/slow) | X fast-coast | Y contact | Y fast-coast |
  |---|---|---|---|---|
  | Songs | 16.66/328/7; 16.67/325/7 | 12.50/593/139; 12.50/597/139 | (scorer bug, re-run) | — |
  | Leaderboards | 16.67/308/11 | 12.50/190/108 | 16.67/304/9 | **8.34/248/0** |
  | Rivals | 8.34/302/3 | 12.50/218/132 | 8.34/301/3 | **8.34/286/0 → PASS** |
  | Compete | 16.67/307/13 | 12.50/200/118 | 16.67/303/8 | **8.34/262/0** |
  | Notifications | 16.67/271/5 (n<300) | 12.50/56/45 | 16.67/270/3 (n<300, inconclusive) | **8.34/77/0** |
  O1b removes every slow fast-coast interval on every page; Songs X also shows the 80 Hz coast (139 slow). Remaining gate = contact holes (R6 → I22).
- 18:25 — **I22 done** (harness 72c2e207a, 5d569d7a1, f016b5e77, 5b6d59720): all synthetic touch phases via UIUpdateLink .beforeEventDispatch, 3 pre-arm updates then synchronous .began; pure UKPerfTouchFrameSchedule (16 tests); report-only hole/rate-transition/app-late/unknown labels. Harness synced with shared fixes → 3727e0439 (575 tools tests OK). Dispatched **T13** (Terra, run from harness worktree so both arms get labels): Y f4b99b928 vs F1 3727e0439 on Suggestions x2, Songs x2, Compete, Leaderboards; labels h6-*.
- 18:30 — **T12 final** (Shop/Profile scored live with both fixes): Shop X contact 16.67/300/10, fast-coast 12.50/263/102 → Y 16.67/304/7, **8.34/318/0**; Player Profile X 16.67/312/9, 12.50/293/130 → Y 16.67/312/10, **8.34/358/0**. O1b: fast-coast 0 slow on all 6 pages measured (Suggestions, Leaderboards, Rivals, Compete, Notifications, Shop, Profile); contact delta within noise (-5..+1). Contact slow intervals cluster 0-8 ms after touch-down on every page (R6 hole). Y Songs pending (T13 re-captures).
- 19:18 — T13 wait loop self-matched its own 'xctrace record' text (deadlock); killed the wait shell, T13 resumed. **T13 interim:** Sugg Y contact 313/7, 307/5 vs F1 306/10, 310/9 (no gain); Songs Y 325/3 (PASS), 326/5 vs F1 331/4 (fc 2 slow), 335/1 (PASS). Fast-coast 0 on all Suggestions arms. New labels: Y slow contact intervals start 0.04-0.4 ms after contact = rate-transition; F1 slow interval moves to the 2nd interval (~8.3 ms) — display below 120 Hz at touch-down, pre-arm does not avoid ramp. I22 driver change: **no gain so far** (hold verdict for compete/leaderboards). Dispatched **R7** (Opus): per-touch cadence-before-touch analysis + design options (extend O1b to settle / post-settle touch-ready hold / earlier touch-down request / workload).
- 19:26 — **T13 final:** Compete Y 303/7 vs F1 301/9; Leaderboards Y 305/8 vs F1 302/7. Contact slow means Y→F1: Sugg 6→9.5, Songs 4→2.5, Compete 7→9, Leaderboards 8→7 (overall 6.25→7.0). Fast-coast 0 everywhere except F1 songs-1 (2). Causes mostly rate-transition/unknown, zero holes, zero app-late. **I22 driver dispatch change: REJECTED (no gain)**; keep its report-only cause labels. Revert of the driver part deferred until R7 reports.

## R7 (Opus research): contact rate-transition at touch-down

Report: research/R7-contact-rate-transition.md. Of 75 slow contact intervals in 12 h6 runs: 61 are touch-downs onto a display below 120 Hz (24-60 Hz after settle/range wait or list-end pushes); 50 of those end on the first moved frame (one frame of system ramp latency, no judder). 10 are Songs catches during a 120 Hz coast where the pan-began +2 frame commit takes 2.6 ms vs 0.4 ms (real product bug). 4 first touches. F1 pre-arm leads only ~42 ms vs a 36-57 ms ramp, and its synchronous .began causes 8.33-then-16.67: revert. Real HID touch shows the same ramp; Apple: apps cannot force a ProMotion rate.

Decisions: (a) DESIGN DECISION (c-strict) - exclude from the contact gate only the single slow interval per contact that ends on the first-motion/stale frame when the display was below 120 Hz 45-100 ms before touch-down and not app-late/hole; report it as a separate touch-down-ramp metric with raw contact still reported. Rejected c-wide (hides visible 60 Hz motion = gaming) and a post-settle 120 Hz hold (power cost vs ProMotion guidance, fixes only a driver-gap artefact). (b) Product P1: touch-down 120 Hz vote with 300 ms timeout, measured with an 80 ms dwell driver arm. (d2) Songs catch commit fix researched separately (R8).

Dispatched: I23 (MAI, harness worktree): revert I22 driver, H1 scorer exclusion, finite-page reset-and-flick, 18 gestures, dwell option. I24 (MAI, new worktree perf/p1-touchdown-vote): P1. R8 (Opus): Songs catch commit.

## T14 (Y, Notifications x2 pooled): inconclusive

h7-y-notifications-1/2: contact 270/5 and 270/2 (pooled 540/7, over the floor(n/100)=5 limit, descriptive only); fast-coast 76/0 and 77/0 (ineligible, too few intervals); 11 reset timeouts per run. Max depth 1418 pt: the list is short, so most forward flicks push against the end (no coast) and resets time out. Retest after I23 (finite-page reset-and-flick, 18 gestures, touch-down-ramp scorer).

## I23 / I24 / R8 results (2026-12-03 evening)

I23 (MAI, harness 1481846a5..7f692e067; merged into shared as 32baf36f3): reverted I22 driver; strict touch-down-ramp exclusion (graded + raw reported); finite pages reset-and-flick instead of list-end pushes; deep-flicks 16 -> 18 gestures; optional 0-300 ms --dwell-ms. Offline h6 rescore raw -> graded slow/n (ramps): Y sugg 7/313->0/306 (7), 5/307->0/302 (5); F1 sugg 10/306->3/299, 9/310->3/304; Y songs 3/325->2/324, 5/326->5/326; F1 songs 4/331->3/330, 1/335->1/335; Y compete 7/303->4/300; Y LB 8/305->2/299; F1 compete 9/301->3/295; F1 LB 7/302->3/298. 581 tool tests pass.

I24 (MAI, perf/p1-touchdown-vote 9125d9a06..c2623afca, worktree t3-5135f655-f8f769a1fce0b716): touch-down 120 Hz vote via a non-recognising simultaneous observer, up to 300 ms, hands off at pan-began. 11 policy tests, builds green. Awaiting A/B (needs the 80 ms dwell arm).

R8 (Opus): the Songs catch hole is NOT a slow commit. The driver holds 10 ms still; a catch stops the coast, so the next update has no damage and CA presents no frame (empty-update/static press); the next frame is on time (25.0 ms latency). 39 such intervals across 14 runs on all pages; on Songs catches they land at +22-24 ms. DESIGN DECISION: add a report-only static-press label (excluded from the contact gate, raw still reported) plus a driver PerfTouchMoveStarted signpost; rejected press_duration 0 for catches (hides a real-finger behaviour); rejected forcing frames (power, render-on-change guidance). Separate real candidate: y-songs-2 g15 14 ms commit stall with RenderBox commits, suspect addSymbolEffect(.pulse, .repeating) re-added on every row reuse (UKSongRowView, UKStates).

Dispatched: I25 (MAI, harness) static-press + PerfTouchMoveStarted; I26 (MAI, perf/p2-symbol-effect-reuse) symbol-effect reuse fix; T15 (Terra) h7-y baseline on shared 32baf36f3.

I26 (MAI, perf/p2-symbol-effect-reuse e7fbe342e, worktree t3-d1f26556-937d3fb8d1b2c81c): shared UKRepeatingSymbolPulse installs the repeating pulse only on transition into pulsing and removes it on transition out (previously every row reuse did removeAll + add). Call sites UKSongRowView invalid glyph, UKServiceStatusView. Reviewed: OK. Pending Songs A/B (base 32baf36f3 vs e7fbe342e, 3 runs each).

## T15 (h7-y baseline on merged harness 32baf36f3)

| Capture | Status | Raw contact p99/n/slow | Graded p99/n/slow | Ramp | Fast-coast p99/n/slow | Reset timeouts |
|---|---|---|---|---:|---|---:|
| suggestions-1 | PASS | 16.67/349/9 | 8.342/340/0 | 9 | 8.342/2002/0 | 0 |
| suggestions-2 | PASS | 16.67/342/8 | 8.342/334/0 | 8 | 8.342/2065/0 | 0 |
| compete-1 | PASS | 16.67/340/6 | 8.342/334/0 | 6 | 8.342/2396/0 | 13 |
| leaderboards-1 | PASS | 16.67/357/6 | 8.342/351/0 | 6 | 8.342/2388/0 | 13 |
| notifications-3 | inconclusive (g17 no fast-coast) | 8.342/295/2 | 8.342/295/2 | 0 | 8.342/1425/0 | 13 |
| notifications-4 | inconclusive (g17 no fast-coast) | 16.67/297/3 | 8.342/294/0 | 3 | 8.342/1425/0 | 13 |

Suggestions, Compete and Leaderboards PASS both gates (graded contact 0 slow). Notifications pooled graded contact 589/2 (passes); inconclusive only because reverse g17 starts at ~666 pt after g16 and reaches the top within 736 pt (no fast-coast): harness bug, finite reverse gestures need a reset to the bottom when the remaining range is short. Also every forward finite-page reset waits the full 2 s timeout (settle wait does not see a boundary-ending coast): harness bug. Both queued as I27 after I25. T16 dispatched: Songs I26 A/B (3+3) plus Rivals and Shop baseline.

I25 (MAI, harness dbfd145dc..1ad6a1dd0; merged into shared as 62990a60b): driver PerfTouchMoveStarted signpost; report-only static-press label (no-damage update during the press, next frame on time, at most one per contact, precedence over touch-down-ramp); raw contact still reported. Offline rescore raw -> graded slow/n: h6-y sugg 7/313->0/306, 5/307->0/302; h6-y songs 3/325->1/323, 5/326->2/323 (g15 stall stays graded); h6-y compete 7/303->4/300; h6-y LB 8/305->2/299; h5-x songs 7->0, 7->0; h6-f1 sugg 10->0, 9->0. 587 tool tests pass. I27 (MAI, harness) dispatched for the finite-page reset-wait timeout and the reverse-gesture reset.

## T16 + h7 rescore with static-press (scorer 62990a60b, move-start fallback)

T16 (Terra): Songs BASE 32baf36f3 x3 vs I26 FIX e7fbe342e x3, plus Rivals and Shop. Rescored all h7 dirs (report.rescore.*), raw -> graded contact slow/n:
- Songs BASE: 2/372->0/370, 4/371->0/367, 5/372->0/367. FIX: 4/369->0/365, 2/371->0/369, 6/371->0/365. Fast-coast 0-1 slow of ~780 (pass).
- Suggestions 9/349->1/341, 8/342->0/334; Compete 6/340->0/334; Leaderboards 6/357->0/351; Rivals 7/347->1/341; Shop 7/358->0/351. Fast-coast 0 slow on all.
- Notifications 1-4: graded 1/266, 0/268, 1/294, 0/294 (pooled pass); inconclusive on fast-coast (harness bugs, I27).

All gradeable pages now PASS both gates on graded contact. I26 symbol-effect reuse: no measurable gain (both arms 0 graded; raw 3.67 vs 4.00 mean) and the g15 stall did not reproduce on BASE -> REJECTED per the no-gain rule (branch kept).

I13 found dead (no commits, clean worktree); re-dispatched as I13b (MAI, perf/harness-page-fixes-2). Dispatched R9 (Opus review: are the ramp/static-press exclusions principled or gaming; empirical per-interval audit). T17 (Terra): 62990a60b with real PerfTouchMoveStarted on Player Profile x2, Suggestions, Songs. P1 branch merged with shared (e2c7ce525), waiting on I27 for the dwell A/B.

## I27 harness: finite-page reset wait and reverse reset (MAI-Code-2), merged

- `4082a984d` on `perf/harness-boundary-driver`, merged into shared as `c8fa8a3bc`.
- **Bug 1:** the reset wait rejected stable clamped-edge offsets and ignored native settle state, so every finite forward reset waited the full 2 s timeout. Fixed.
- **Bug 2:** the deep range now requires contact plus modeled coast (fallback: contact plus one viewport), and a shortage resets to the top or bottom by direction. The old reverse g17 started at about 666 pt and had no fast coast.
- **Validation:** 587 tool tests, 20 Swift perf-plan tests, release build and unsigned perf-driver build passed. Not yet verified on the device; T18 covers that.
- `perf/p1-touchdown-vote` now includes shared as `2ffdd3c0b`. The one conflict, in the `UKNativeDragRate` pan-began branch, was resolved by keeping both the touch-down vote end and the `perfHasSettled` reset. Release build passes.

## T17: real move-start signpost check and Player Profile (GPT-6.1 Terra), at `62990a60b`

| Capture | Raw n/slow | Graded p99/n/slow | Ramp | Fast coast p99/n/slow | Reset timeouts |
|---|---|---|---|---|---|
| h7-m-player-profile-1 | 365/2 | 8.3420/363/0 | 2 | 8.3420/954/0 | 0 |
| h7-m-suggestions-1 | 346/5 | 8.3420/341/0 | 5 | 8.3420/2061/0 | 0 |
| h7-m-songs-1 | inconclusive: the app exited with no ready/complete pair, so there is no report | | | | |
| h7-m-player-profile-2 | 364/0 | 8.3418/364/0 | 0 | 8.3418/954/0 | 0 |

- **Player Profile:** PASS on both gates, twice. **Suggestions:** PASS.
- `PerfTouchMoveStarted` arrives (move-start=`signpost`).
- **Evidence gap:** static-press is `unavailable` because the in-app captures have no commit or UpdateSequence signposts (`signpost_evidence_status`). For the same reason, the app-late counts cannot prove absence (also seen in T16). No graded pass above relies on static-press; every excluded interval is touch-down-ramp. Waiting on R9 before deciding whether to fix signpost recording.
- Songs is rerun in T18.

## R9 exclusion review and R10 commit-signpost gap (Opus 5.5): design decision

- **R9 verdict: partly gaming.** Of 65 static-press exclusions, 28 (43%) hide real lost motion frames. In each, a catch's first displaced-move update changed the offset and was never presented (Songs 17, Shop 6, Notifications 5). R8's premise of "no damage" was false for these. The ramp also absorbs 4 Suggestions motion-lost cases.
- With honest rules, Songs fails 2 of 6 h7 runs (16.67 ms p99) and Shop fails 1 of 1. **Every page does not yet pass.**
- **R10:** live reports always said commit-signposts=missing because live scoring reads the temp dir, which never gets `os-signpost.xml`. Rescores were always `available`. The gap has existed since the in-app driver was added; it is not a regression.
- **Decision:** adopt R9's fixes so the contact gate is honest:
  - Static-press counts only when the slot holds updates that finished before the move dispatch.
  - The ramp is not excluded when a motion update lost its frame.
  - Live scoring gets the signposts.
  - Rejected: keeping the looser rules, which would claim a pass while the user sees a 16.7 ms hold and then a jump.
- Cancelled I28 (wrong premise). Dispatched **I28b** (MAI, harness) for R10 and R9 fixes plus a full rescore, and **R11** (Opus) on the root cause of the catch first-move lost frame and product fixes.

## I13b: make the remaining pages gradeable (MAI-Code-2), reviewed

- `perf/harness-page-fixes-2` `bade9a505`, `3d04ba07f`. Not merged yet: T18 is using the shared checkout.
- **Pages:**
  - Song Leaderboard: deterministic catalogue song and row readiness.
  - Search: the perf-only seed (`FST_PERF_TOUCH_DRIVER`) is query `the`, song scope only, with no player or band reads.
  - Settings: root scroll owner and real-range readiness.
  - Song Detail: hero readiness.
  - All four use the finite reset.
- **Notifications** now adopts the shared scroll-reflow pattern (`UKScrollReflowSource`), which also gives the driver its scroll binding.
- `hasProof` (Instruments-only) now rejects scroll views without a real range.
- **Validation:** 588 tool tests, Swift tests, release build, unsigned perf build and 4 dry-runs pass. Not yet captured on the device.
- **R9 completion:** see the R9/R10 entry above. I28b and R11 are in flight.

## R11: catch first-move "lost frame" (Opus 5.5) contradicts R9

- R11 finds that the scorer and R9 pair frames with updates one vsync late: a frame's swap lands about 9 ms after its update, inside the next update's window. Pairing by CA lifetime start instead, all 28 dispatch updates are on time. The frameless slot is the press update before motion, so nothing visible is lost and R8's reading stands.
- **Second small commit:** UIKit idle-time collection-view prefetch, not the cause.
- **Display rate:** never drops at a catch (`arm()` is already armed), so neither a longer 120 Hz hold nor P1 helps these 28 cases.
- **Remaining pan-began cases:** 8 drags that start from rest (mostly Suggestions). P1 is the candidate fix there.
- **Decision:** I28b was steered to implement the corrected pairing (by lifetime start) under R9's dispatch-anchored rules, reporting both pairings. **R12** (Opus review) independently adjudicates R9 against R11 before anything is accepted.

## R12 adjudication, R9 against R11 (Opus 5.5 review): R11 is right about the 28

- **Pairing:** lifetime start comes 0.95 ms after the update starts; presentation comes at 25.96 ms.
  - Pairing by swap generation (about 9.6 ms) credits each frame to the next update. It breaks causality in 3818 of 9822 frames; pairing by lifetime start breaks it in 0 of 7655.
- **The 28:** all are press-slot gaps. The dispatch update presents its own frame at the normal latency. R9's `offsets=N` count leaves out the press update in 28 of 28 cases, so it was the dispatch update that moved content, and it was on time. Not visible to the user.
- **Rules adopted** (R12 §3) and sent to I28b:
  - Pair frames by lifetime start within [-1.5, +2.5] ms of the update start.
  - Start a check only on a real gap between presented frames.
  - Static-press requires every update behind the gap to have ended before the dispatch update, the dispatch frame at 26.0 ± 0.6 ms with no flags, and a matching `offsets` count.
  - The ramp grades every gap at or after the dispatch frame.

## T18: I27 reset check and P1 dwell A/B (GPT-6.1 Terra), BASE `c78921c0c` vs P1 `2ffdd3c0b`, old scorer

**Part A** (no dwell; slow intervals out of n):

| Capture | Raw slow/n | Graded slow/n | Reset timeouts |
|---|---|---|---|
| Notifications 1 | 13/304 | 0/291 | 0 |
| Notifications 1 retry | 10/302 | 0/292 | 0 |
| Notifications 2 | 10/302 | 1/293 | 0 |
| Songs | 2/372 | 1/371 (PASS) | 1 |
| Compete | 6/341 | 0/335 (PASS) | 17 |

- **Notifications:** reset timeouts went from about 11 to 0, but graded n is about 292, still under 300, so it stays inconclusive. It needs more gestures.
- **Songs:** the earlier app exit did not recur.
- **Compete, Leaderboards and Rivals:** still 17 reset timeouts per run. That is a harness bug I27 did not cover.

**Part B** (`--dwell-ms 80`, two runs per arm). Columns are raw / ramp-excluded / graded / fast-coast slow:

| Page | BASE | P1 |
|---|---|---|
| Suggestions | 14/3/11/0 | 22/4/18/2 |
| Compete | 10/1/9/0 | 8/3/5/2 |
| Leaderboards | 7/3/4/0 | 9/3/6/0 |
| Rivals | 7/4/3/0 | 7/0/7/0 |
| Songs | 68/0/68/2 | 73/0/73/1 |
| **Total** | **106/11/95/2** | **119/10/109/5** |

- **P1 is REJECTED.** It gives no gain: graded slow is 109 against 95, and fast-coast slow is 5 against 2. Its vote stayed within the 300 ms limit, with a median of about 98 ms.
- **Dwell exposes a new class.** Songs with an 80 ms dwell has 32–39 slow intervals at 25–33 ms p99, with n of about 470, against 1 slow without dwell. Suggestions and Compete also miss with dwell.
- **Open question:** are these stationary-hold gaps (no content change, so invisible) or real first-motion hitches after the display drops its rate during the hold? Analysis is due once the I28b scorer is in. The old scorer marks static-press `unavailable` in every live report (the R10 bug).

## I13b merged into shared (`4d342ff26`); T19 dispatched

- The one test conflict was resolved by keeping I27's reset-wait test along with I13b's new tests.
- **Checks:** 22 perf-plan Swift tests pass (`-DFST_PERF_TOUCH_DRIVER`), tool tests OK, docs and pattern guards 0 errors.
- **T19** (Terra): Song Leaderboard, Search, Settings and Song Detail, 2 captures each, no dwell.

## I29: reset timeouts and Notifications sample size (MAI-Code-2)

- `perf/harness-reset-fixes-3` `a12004bc0`. Merge is deferred until T19 finishes.
- **Root cause of the 17 reset timeouts** on Compete, Leaderboards and Rivals: their native coasts last 2.312–2.325 s, so the 2 s reset wait expired 8–20 ms early. No product animation or settle bug was found. The perf-only wait is now 3 s.
- **Notifications:** the deep-flick velocity is 3800 pt/s for this page only, still 18 gestures. The model predicts 346 contact intervals, above the 300 gate with margin. An explicit `--velocity` still overrides it.
- **Validation:** 22 Swift tests, 589 tool tests, release build and unsigned iOS perf build pass; docs 0 errors.

## T19: four new pages ×2 (shared 97262d041, old scorer)

| Page | Result | Graded slow/n | Fast-coast | Reset timeouts |
|---|---|---|---|---|
| Settings | PASS ×2 | 1/334, 1/326 | n/a | 0 |
| Song Detail | PASS ×2 | 1/368, 3/363 | 0/1414, 1/1411 | 5 each |
| Search | INCONCLUSIVE ×4 | 0–1 of 222–225 (n<300) | 0 of ~37 | 0 |
| Song Leaderboard | INCONCLUSIVE ×4 | no report: "shared page contact intervals missing" | — | — |

Search p99 is within budget but the sample is too small. Song Leaderboard has a binding or signpost failure. `ios_flick_ab.sh` exits 0 on `capture_status=2` (bug). Artifacts: `apple/build/perf/pro18-120hz-20261203/h9-*`.

## I29 merged (a399c6cb3)

`perf/harness-reset-fixes-3` a12004bc0. Swift perf tests 22/22, tool tests OK, release build OK, guards 0 errors.

## T20: I29 verification (shared 89d4713ce, old scorer)

| Page | Status | Graded slow/n | Fast-coast slow/n | Reset timeouts |
|---|---|---|---|---|
| Notifications 1 | MISS | 13/335 (p99 16.67) | 11/2550 | 0 |
| Notifications 2 | MISS | 12/341 (p99 16.67) | 9/2552 | 0 |
| Compete | PASS | 0/343 | 0/2863 | 0 |
| Leaderboards | PASS | 0/345 | 0/2870 | 0 |
| Rivals | PASS | 0/334 | 0/2863 | 0 |
| Songs | PASS | 1/373 | 1/906 | 0 |

I29 confirmed: 0 reset timeouts, and Notifications n ≥ 300. At 3,800 pt/s Notifications shows 12–13 slow contact intervals of unknown cause; R14 is investigating.

## R13: new-page harness diagnosis

- Song Leaderboard: the `hasProof` breadth-first search (cap 96) never reaches rows nested in 4-row `UKScoreBlockCell`s. Fix: a typed proof.
- Search: the range grows 591→735 pt during gesture 1, so the window is ineligible. Fix: prime the range before PerfReady. Raise n with 3,000 pt/s.
- `ios_flick_ab.sh` always exits 0. Fix: exit with the capture status.
- Song Detail timeouts: the h9 build predates the 3 s wait. Coast is about 3.04 s, settling about 2.75 s after the wait starts. No change needed.

I30 (MAI) is implementing the first three fixes.

## T21: Song Detail and Suggestions (89d4713ce)

- Song Detail PASS: graded 1/365, fast-coast 0/1418, **0 reset timeouts**. This confirms R13 Q4.
- Suggestions PASS: graded 0/348, fast-coast 0/2066.

## I28b merged (e23e95503)

R12 lifetime-start pairing, strict static-press/ramp rules, `ramp-motion-lost`, and live commit-signpost staging. The rescore of all h7/h8 captures changes no qualifying h7 verdict; h8-yd-suggestions-2 moves from miss to pass. Dwell Songs (32–39 slow) and dwell Suggestions (7–8 slow) remain misses under the strict rules. Tools tests (600) and guards OK. Conflicts resolved: uikit-perf.md keeps the 3 s reset paragraph plus the new grading paragraph; both test additions kept.

## R14: Notifications contact misses are a real hitch

At about +107 ms into each forward drag, a reused `UKNotificationCell` binding a different row costs 7.5–9.5 ms (`setRail` rebuild, `rebuildFlags` with per-chip `systemLayoutSizeFitting`). That pushes the UpdateSequence to 12.5–14.9 ms and drops one 120 Hz frame while content moves. At 4,500 pt/s the cost was hidden by idle-time prefetch. Both scorers give 13/335 and 12/341 MISS.

R14 also found two scorer label bugs, which leave counts unchanged:

- `*.Stalls` categories are dropped, so `app-late` can never fire.
- `ramp-motion-lost` is unbounded in time.

Dispatched P3 (MAI: in-place cell rebind) and I31 (MAI: scorer labels).

## T22: Shop and Player Profile on a70154db4 (live R12 scorer)

- Shop PASS: graded 1/356, fast-coast 0/963. Commit signposts **available** (R10 fix confirmed live).
- Player Profile PASS: graded 1/367, fast-coast 0/1079. Signposts available.

Status: 9 of 12 pages pass on the current shared build. Notifications needs P3. Search and Song Leaderboard need I30.

## I30: new-page harness fixes (`perf/harness-new-page-fixes`)

- **Song Leaderboard:** the shared witness uses a typed `UKSongBoardViewController`
  proof, so four-row block cells no longer depend on the bounded generic tree scan.
- **Search:** the driver primes the finite self-sizing range before `PerfReady`, and
  both `search` aliases use 3,000 pt/s for `deep-flicks`; modeled contact sample
  remains at least 330 even with one lost gesture.
- **Exit propagation:** `ios_flick_ab.sh` now returns the capture status after
  preserving its artifacts. Validation is in the implementation branch.

## I30 merged (80f8d55ad)

Swift perf tests 23/23, tool tests OK, release build OK, guards 0 errors. T23 (Search and Song Leaderboard ×2) is dispatched.

## R15: dwell Songs misses are a stationary-hold artefact

Of 102 slow intervals across three dwell Songs runs, 81 fall in the stationary press/dwell, 21 end on the first moving frame, and 0 are mid-drag. Songs catches a coasting list, so dragging starts at touch-down and the whole hold enters the graded window. Hold frames are render-server only (no app damage); the first moving frame is on time (25.85–26.0 ms latency). R15 proposes a `stationary-hold` exclusion, under which all 14 dwell runs would pass. Before any implementation, R16 (Opus) is reviewing the rule adversarially, given the R9→R11 precedent.

## T23: Search and Song Leaderboard on 80f8d55ad

| Capture | Exit | Status | Graded p99/n/slow | Fast-coast n/slow |
|---|---|---|---|---|
| Search 1 | 0 | PASS | 8.3417/369/0 | 90/0 |
| Search 2 | 0 | PASS | 8.3417/369/0 | 90/0 |
| Song Leaderboard 1 | 2 | INCONCLUSIVE | 8.3420/308/1 | 12/0 |
| Song Leaderboard 2 | 2 | unscored | no receipt, despite PerfPlanComplete | — |
| Song Leaderboard 2 retry | 2 | INCONCLUSIVE | 8.3421/305/1 | 12/0 |

- **Search:** I30 fixed it. Gesture 1 is clean and `PerfRangePrimed` is present.
- **Song Leaderboard:** the typed proof works. The page is inconclusive only because gesture 1 is ineligible (incomplete-native-interval + direction mismatch, the same signature as Search).
- **Exit propagation:** confirmed (exit 2).

Dispatched I32 (MAI): range priming for song-leaderboard plus the missing-receipt investigation.

## T24: P3 (Notifications cell in-place rebind) — REJECTED

| Capture | Exit | Graded p99/n/slow | Fast-coast p99/n/slow |
|---|---|---|---|
| P3 1 (d46a1206a) | 1 miss | 16.6695/342/10 | 8.3418/2531/9 |
| P3 2 (d46a1206a) | 1 miss | 16.6695/343/12 | 8.3420/2530/7 |
| Base (ec67b51b7) | 1 miss | 16.6695/333/12 | 8.3420/2552/11 |

There is no gain: the slow frame at about +125 ms into each drag persists. On the iOS simulator, 2 of P3's own reuse tests fail: the rail returns `[lead, lead]`, and reused flag layout ≠ fresh layout. The branch is not merged.

## I31 + I32 merged

- **I31:** `UpdateCycle.Stalls` spans now feed `app-late`, and `ramp-motion-lost` is bounded to the first dispatch gap. On a rescore, Notifications' h10 slow intervals move from 11 ramp-motion-lost + 2 unknown to 13 app-late. Verdicts are unchanged.
- **I32:**
  - Range priming is on for Song Leaderboard.
  - The missing receipt came from Instruments duplicating `PerfPlanComplete`. Duplicate one-shot rows are now tolerated, and failures write `capture-diagnostics.json`.
  - `PerfRangePrimed` is now reported.
- **Validation:** tools 611 OK, Swift perf 23/23, release build OK, guards 0 errors.

## R16: stationary-hold rule ACCEPTED with amendments

The full rule is in `research/R16-stationary-hold-review.md`. It depends on I31 (Stalls), adds a D+1 grid guard, removes hold intervals from both n and slow, and keeps the touch-down ramp. Non-dwell verdicts are unchanged, and all 14 dwell runs pass.

R16 also found a scorer gap: a render-server-only frame can mask a late app frame (latency 34 ms, hitch 8.34 ms, while every interval reads 8.33 ms). I33 adds this as a report-only metric first.

## T25: Song Leaderboard ×2 and Search on 9c366b49b

| Capture | Exit | Status | Graded p99/n/slow | Fast-coast p99/n/slow |
|---|---|---|---|---|
| Song Leaderboard 1 | 2 | INCONCLUSIVE | 8.3420/308/2 | 8.3411/12/0 |
| Song Leaderboard 2 | 2 | INCONCLUSIVE | 8.3421/306/1 | 8.3385/12/0 |
| Search 1 | 0 | PASS | 8.3420/371/0 | 8.3409/97/0 |

- I32 fixed gesture 1, so Song Leaderboard's contact window now passes and `PerfRangePrimed` is reported.
- Fast-coast is inconclusive: gestures 2–15 have no fast-coast frames. Each coast goes straight to post-boundary (66 intervals, about 31 at 16.67 ms).
  - Maximum depth is 11,046 pt, with no continuation batches.
- R18 (Opus) is diagnosing whether this is a finite page, the pattern, or a real 60 Hz bounce.

## R17: the residual Notifications hitch is real

- Rescoring all 58 slow intervals across 5 captures gives 58 app-late, each exactly 16.67 ms.
- Each follows one `CellForItem` on a reused cell that last showed a different notification, costing 6.4–9.5 ms (the same row on a fresh cell costs 1.4–2.9 ms). Binds of 5.3 ms or less never stalled.
- P3 cut 25M instructions but only about 0.6 ms, because the time goes on re-solving the layout and redrawing text.
- At 4,500 pt/s the same prefetch fell into the excluded touch-down window.

Fix #1 (P4, MAI) gives each notification a stable reuse identifier (bounded pool) and makes `configure` skip unchanged content.

## R18: Song Leaderboard fast-coast is a harness geometry problem

- The board is one 25-row page with only 789 pt of scroll range. The 87% stroke leaves 39 pt of runway, so every coast hits the end about 7 ms after release.
- The ~60 Hz cadence after the content edge is normal iOS bounce (R11 gives up the 120 Hz request at the edge), the same on Search, Songs and Suggestions.
- Fix (I34, MAI): a Song Leaderboard plan at 3,000 pt/s with a 0.74→0.10 stroke, giving about 9 fast-coast intervals per gesture.

## I33 + I34 merged (6c08205f6)

- **I33 (stationary-hold exclusion, R16 rule, plus a report-only `masked_late_app_frames` count):** on a rescore of 27 captures:
  - All 10 dwell (`h8-yd-*`) captures pass.
  - Non-dwell verdicts are unchanged.
  - n drops by 8–34 per run; every gated page stays at 300 or above.
  - Notifications still misses: 13/314, 12/316, 12/316.
- **I34:** the Song Leaderboard deep-flick plan is now 3,000 pt/s with a 0.74→0.10 stroke. Other pages' plans are unchanged.
- **Validation:** tools OK, guards 0 errors.

T26 captures Song Leaderboard ×2 on 6c08205f6.

## T26: Song Leaderboard on 6c08205f6 — PASS ×2

| Capture | Graded p99/n/slow | Exclusions (static/ramp/hold) | Fast-coast p99/n/slow | Fast-coast n per gesture |
|---|---|---|---|---|
| 1 | 8.3419/326/1 | 0/6/22 | 8.3416/127/0 | 7–8 per gesture |
| 2 | 8.3420/324/1 | 0/7/21 | 8.3420/180/0 | 10 per gesture |

There were no ineligible gestures and 0 reset timeouts. The report-only masked late app frames were 12 and 10.

## P4 (Notifications per-identity reuse) done

Commit 3fac8804d: 60 bounded reuse identifiers, full binding equality, rebind on Dynamic Type change, and a retained rail. Tests: 49/49 on the iOS simulator and 863 on the host; release and unsigned iOS builds OK. T27 is running the A/B: candidate ba33b711f (shared + P4) against base 58ab910a5.

## T27: P4 A/B on Notifications — ACCEPTED (merged 9f0432623)

| Capture | Rev | Status | Graded p99/n/slow | Fast-coast p99/n/slow |
|---|---|---|---|---|
| P4 1 | ba33b711f | PASS | 8.3417/340/0 | 8.3419/2520/0 |
| Base | 58ab910a5 | MISS | 16.6695/322/14 | 8.3420/2544/18 |
| P4 2 | ba33b711f | PASS | 8.3420/337/0 | 8.3419/2518/0 |
| P4 Settings (regression) | ba33b711f | PASS | 8.3417/306/0 | n/a |

P4's worst contact interval is 8.342 ms, and R17's app-late frames are gone. Release build OK, guards 0 errors.

## I35: P4 generalized as the collection-cell reuse pattern

The later physical comparison selected P4 rather than the design draft's preferred content-view candidate:

| Candidate | Total slow | Fast-coast slow | Masked late |
|---|---:|---:|---:|
| A — P4 per-identity reuse (`ba33b711f`) | 2 / 692 | 0 | 0 |
| B — Apple row model, manual layout, prefetch (`97a3e8acc`) | 3 / 683 | 2 | 5 |
| C — bounded identity content-view cache (`b314b1236`) | 4 / 657 | 36 | 15 |

P4 moves into `UKIdentityReuse`; Notifications keeps the same 60 identifiers and final-slot overflow. Songs and Shop keep structural IDs with binding-key early-outs, Suggestions' existing identity cards use a bounded shared LRU with visible/near-visible protection, and `UKBoardView` applies identity slots only to heads. Search and Board rows stay structural.

## Code map

Where the campaign's code moved, what each harness file owns, and the accepted and rejected candidates: [IOS_PERF_CODE_MAP.md](IOS_PERF_CODE_MAP.md). Per-page current state: [P99_PROGRESS.md](P99_PROGRESS.md#current-state-120-hz-deep-flick-campaign).

## T28: final sweep on 6ae3a2d23 — 12/12 PASS

| Page | Graded p99/n/slow | Fast-coast n/slow |
|---|---|---|
| Songs | 8.3419/342/0 | 905/0 |
| Suggestions ×2 | 8.3415/321/1; 8.3419/322/1 | 2166/0; 1912/0 |
| Leaderboards | 8.3420/323/1 | 2863/0 |
| Rivals | 8.3419/318/1 | 2869/0 |
| Compete | 8.3420/319/0 | 2864/0 |
| Shop | 8.3418/333/0 | 966/0 |
| Settings | 8.3421/305/2 | n/a |
| Song Detail | 8.3419/330/1 | 1415/0 |
| Player Profile | 8.3420/341/1 | 1073/0 |
| Search | 8.3418/362/2 | 90/0 |
| Notifications ×2 | 8.3420/341/0; 8.3420/343/1 | 2518/0; 2519/0 |
| Song Leaderboard ×2 | 8.3422/328/3; 8.3419/335/1 | 126/0; 180/0 |

There were no retries, 0 reset timeouts and no ineligible gestures. Every fast-coast p99 is ≤ 8.3420 ms. The report-only masked late app frames are 0–4 per page, but 10 on Song Leaderboard; that is a candidate for a follow-up and is not gated.

R19's code map (IOS_PERF_CODE_MAP.md) and P99_PROGRESS.md's current-state section are merged.

## R20: cell reuse — P4 vs Apple guidance vs OSS (design c1bdf302b)
Design: `IOS_PERF_CELL_REUSE_DESIGN.md`. P4's "show the same identity without rebinding" goal matches RecyclerView's view cache, Texture, and Signal. Using item identity as the UIKit reuse identifier is unusual. Two challengers were built:
- **P5 = C** (bounded identity content-view cache in one host cell; `perf/p5-identity-view-cache` b314b1236)
- **P6 = B** (Apple/Signal/Epoxy: per-shape reuse, precomputed row models, manual layout, prefetch; `perf/p6-apple-row-model` 97a3e8acc)

## T29–T31: Notifications A/B (in-app driver, 3,800 pt/s, 2 runs per arm)
| Arm | Graded p99 / n / slow | Fast-coast slow | Masked late | Memory peak / final MiB |
|---|---|---|---|---|
| P4 control (c1bdf302b) | 8.3419/351/1, 8.3421/341/1 | 0, 0 | 0, 0 | 130.94 / 66.50 |
| P5 = C | 8.3421/332/2, 8.3422/325/2 | 19, 17 | 7, 8 | 125.83 / 64.27 |
| P6 = B | 8.3421/336/2, 8.3420/347/1 | 2, 0 | 3, 2 | 124.69 / 64.97 |

All arms pass the gates. Neither challenger beats P4: C's cache misses bring the +125 ms app-late signature back, and B comes close but is slightly worse. **P4 is kept.** C and B are rejected and left unmerged. Memory differences are 6 MiB or less, within sampling noise.
Next: I35 generalizes P4 as the shared `UKIdentityReuse` and applies it per the design's "where to apply".

## I35 + R21 + I35b: P4 generalized as shared `UKIdentityReuse` (merged 52d627458)
- **I35** (d78f37bbc, d959da0da) extracted P4 into `UIKit/Common/UKIdentityReuse.swift`:
  - Notifications keeps 60 per-identity identifiers plus the binding-key early-out.
  - Songs and Shop rows get a binding-key early-out on top of per-shape reuse.
  - Suggestions' unbounded card cache becomes a 384-entry LRU that protects cards within ±10 of the visible range and purges on memory warning.
  - Song Board heads get 12 identity-stable slots.
  - New pattern record `.agents/patterns/list-cell-reuse.md` and an entry in `contracts/patterns.json`.
- **R21** review (Opus) found no blockers. **I35b** (f707a444e) fixed what it did flag:
  - Removed the untested fitted-height cache, so Notifications is identical to P4 again.
  - Equal-key Songs rebinds retry failed artwork.
  - Songs/Shop accessibility is rebuilt only when a value changes.
  - Suggestions `protectedCardIDs` is clamped against stale indices.
- The DEBUG `.songCellConfigure` probe now counts only real rebinds, so don't compare its counts with pre-I35 captures.
- **T33** (simulator): `ios_sim.py` aliases point at deleted simulator UDIDs, which causes the bootstatus 148 failures. Using an existing FST-owned UDID worked; the aliases are still unfixed.
  - UIKit tests: identity/layout reuse 60/60, Songs fade/jumps 8/8, Notifications and Song Board accessibility 5/5, Suggestions accessibility 1/1 (one artwork flake passed on retry).
  - The Songs sort-label and Shop drawer accessibility failures also fail at c1bdf302b, so they predate this work.

## T32: 12-page sweep on I35 d959da0da — 12/12 PASS
Graded slow ≤ 2 on every page. Fast-coast bursts of "unknown" 12.5 ms intervals appeared on Notifications run 1 (19), Suggestions (18, 8) and Leaderboards (18, a page I35 didn't touch). That points to device-session drift, which T34's interleaved baseline confirms.

## T34: I35b f707a444e A/B with interleaved baseline Suggestions — ACCEPTED
| Page | I35b graded n/slow; fast-coast slow | Base c1bdf302b graded n/slow; fast-coast slow |
|---|---|---|
| Suggestions | 321/0, 320/0; 0, 1 | 323/1, 317/1; 1, 0 |
| Notifications | 342/1, 340/2; 8, 0 | (T29: 351/1, 341/1; 0, 0) |
| Songs | 343/1; 1 | (T28: 342/0; 0) |
| Shop | 331/1; 0 | (T28: 333/0; 0) |

All pass. The Songs screenshot shows populated rows with artwork and chips. **Final:** P4's per-identity reuse stays the canonical approach, now shared through `UKIdentityReuse` (pattern `list-cell-reuse`). The Apple-style B and identity-cache C remain rejected (unmerged branches `perf/p6-apple-row-model`, `perf/p5-identity-view-cache`).

## Commit ID map (email rewrite before push)

Before the first push, the unpushed commits were rewritten to use the GitHub noreply author email. Their trees are unchanged. The commit IDs cited above are the pre-rewrite IDs; the published ID for each is listed below.

<details><summary>Old → new (177 commits)</summary>

| Old | New | Subject |
|---|---|---|
| `1546d27ba` | `4e5525cd3` | Start the 120 Hz p99 campaign log with standing instructions |
| `1c657c3d0` | `9e179931c` | Record the uniform scroll metric and Suggestions opportunities |
| `da7edba36` | `b26d4a99f` | Record the coalescing map from the cross-page research |
| `2f819f033` | `e9476d167` | Add shared native page coast witness |
| `416c4956c` | `b1ce58b1f` | Add native page flick gesture runner |
| `22c9fd40d` | `2ee96744d` | Add native flick capture and A/B tooling |
| `345ba0056` | `569039734` | Log O2 candidate |
| `e8e804c33` | `98ec297c9` | Log P1 candidate |
| `bea6f2dd6` | `ab07e943b` | Adopt uniform native scroll grading |
| `f16fedbc1` | `37e443e05` | Log harness completion and baseline dispatch |
| `c6ffd470f` | `8e94a8f56` | Log the device automation-mode blocker |
| `69584d754` | `b16019c1f` | Log in-app touch driver dispatch |
| `2ed2d6771` | `d5bb9dd18` | Log O3 and O5 dispatch |
| `2204b3a8f` | `f10d1f558` | Add A/B queue and page coverage target to perf log |
| `7c6f085d3` | `bee75849e` | Log O4 completion |
| `3d5ddede3` | `152d7446d` | Log O1/P9 completion |
| `255bea199` | `57bd439d2` | Log P5 dispatch |
| `8f260ede0` | `edfa9b361` | Log O3 completion |
| `7be6589b9` | `06c7452b9` | Log O5/P4 completion |
| `a60afc356` | `4829c9f2b` | Log P5 completion |
| `6a898ee66` | `e745f04f0` | Log P6 dispatch |
| `45c05cbb4` | `26a6a9156` | Log P6 completion |
| `ef290f950` | `035c409f7` | Log P3 dispatch |
| `e7262a542` | `fa62efbab` | Log P3 completion |
| `7f8251a41` | `e54e28101` | Add in-app iOS perf touch driver |
| `d78803c32` | `6012d19af` | Log in-app driver results |
| `993640ab0` | `277f2aa86` | Log deep-flick baseline and candidate merge dispatch |
| `4a0b784f2` | `bbfdafbea` | Log candidate driver merges |
| `f9a0af44c` | `acbc3e88d` | Add deep iOS perf workload pooling |
| `0f2f5aa75` | `260b2f14e` | Wait for Suggestions perf continuations |
| `1e9b5f72b` | `ebcbe6671` | Bound in-app performance trace duration |
| `ab2072179` | `f3dc3ded4` | Reduce in-app perf trace footprint |
| `d0719c86e` | `0c31dd400` | Qualify pooled deep contact samples |
| `4bf8df8e9` | `d836ebed0` | Handle clamped coast boundaries in perf scoring |
| `bfb8a97b1` | `2e7c1abf1` | Stop perf traces at plan completion |
| `9ba50a828` | `96e6c7c88` | Allow slow perf route readiness |
| `078b27a2c` | `e1cb888ae` | Log deep-flick baseline |
| `955b505b6` | `42de68ac8` | Fix baseline HEAD in perf log |
| `ec4625227` | `f9d7380d6` | Log R3 and O1 A/B dispatch |
| `5f31c13d3` | `b388e17f7` | Log harness page-fix dispatch |
| `e13c63e0c` | `e3cdeb987` | Log R3 disk failure and re-dispatch |
| `8c3dd6446` | `78c1df914` | Log O1 partial A/B |
| `f4309754f` | `bfeda5f96` | Log T4b dispatch |
| `292e51a1b` | `8c694295b` | Log T5 harness cleanup |
| `9bf374ca3` | `83d939889` | Log T6 dispatch |
| `8cedfb280` | `4e3c22557` | Log I14/I15 dispatch |
| `5df942991` | `05fbc97b9` | Log R3b findings and I16-I18 dispatch |
| `9151616d3` | `08a43c143` | perf harness: delete per-capture derived-data after install |
| `71336839c` | `9ebadb9da` | perf harness: exclude DerivedData from worktree source copies |
| `5def87650` | `7920c4f2c` | Merge branch 'perf/harness-dd-cleanup' into users/stefen/ios-perf |
| `0ed568998` | `8a754c951` | Log O1 rejection and T5 merge |
| `c294d88f0` | `e548c1f9f` | Log T6/T7 |
| `5b7f12fff` | `5af01cadf` | Log T7 Songs variance |
| `bce23a22a` | `4cba06ff6` | Log I14 P2 |
| `bc5d81e6e` | `f864f65d6` | Log T8/R4 |
| `82677b0b0` | `a96ce87b4` | Log I17 O1b |
| `bec2621fc` | `4ba16d0b9` | Log I16 |
| `12aa38c38` | `1ec824f13` | Log R4 and I19 |
| `8f7773a07` | `daff3ec26` | Log I15 P7 |
| `f5e04e1dc` | `1c9f3cb5a` | Log I18 O6 |
| `23299dff2` | `7aa6b8a2b` | Log T8 survey |
| `1bb967509` | `9a237f8a1` | Prime perf touch driver and emit coast boundaries |
| `61c2ffd91` | `142b813bb` | Cut flick scoring at content boundaries |
| `35be311ff` | `752123314` | Merge branch 'users/stefen/ios-perf' into perf/harness-boundary-driver |
| `d90810fa3` | `9842d2b2b` | Merge commit '35be311ff' into users/stefen/ios-perf |
| `b62c1952c` | `a542691d7` | Log I16 merge, T9 dispatch |
| `0d2e1fbf1` | `572ca6ce8` | Log candidate harness merges |
| `94d4d020a` | `21d065b04` | Extend in-app perf recording window to 150 s |
| `41e6487f0` | `b82706c32` | Log T9 round-1 failure, I19b |
| `1bd7dbf5d` | `325ebd097` | Log T9 partial results, R5 |
| `c879678df` | `a6d2c326f` | Fix perf driver boundary settling |
| `b9b74eb8a` | `ef41cabb3` | Merge commit 'c879678df' into users/stefen/ios-perf |
| `d5e6d715e` | `557e46f46` | Log T9 final, I19b merge, T10 |
| `3fc08a0ac` | `22bcde5f6` | Log R5, I20 |
| `fdcdccd89` | `3e0191608` | Log I20, T10 failure, I21 |
| `1ffa4b6fa` | `bc98e59e1` | Log T10 final, T11 |
| `616632189` | `a34baf3a3` | Log I21 |
| `e4747d64a` | `1019dec02` | Log T11 partial, R6 |
| `a9e574c3f` | `04390d862` | Adopt NativeDragRateHold report-only parsing |
| `9d350e9c7` | `1e5470ea6` | Score native flicks without coast markers |
| `1196f4baa` | `854dedeb3` | Retain flick artifacts for offline rescore |
| `8a28c7b2b` | `fd5b33fd8` | Complete no-coast report handling |
| `e226ea37f` | `d7e19de71` | Skip deep range waits on finite pages |
| `931c5ffac` | `38b933eee` | Merge commit 'e226ea37f' into users/stefen/ios-perf |
| `3f787af90` | `db1ed9188` | Refactor native drag rate owner |
| `9e5a45bc0` | `93f9b143f` | Add native drag rate release grace |
| `87c66a3d4` | `8c2962100` | Merge in-app perf touch driver for A/B |
| `7d01ef89c` | `0d63339ef` | Merge perf harness HEAD for A/B |
| `2019c1ac6` | `0ce010c3c` | Merge branch 'perf/o1-release-rate-grace' into perf/o1b-fast-coast-hold |
| `6b61bed13` | `32484f3af` | perf(ios): hold fast coast display rate |
| `81448562a` | `c8725dc0a` | docs(ios): record fast coast rate policy |
| `9e051b6a1` | `6befde734` | Merge commit 'd90810fa3' into perf/o1b-fast-coast-hold |
| `d1df26362` | `b29cceec0` | Merge commit 'b9b74eb8a' into perf/o1b-fast-coast-hold |
| `ee7a79169` | `da61f54fe` | Fix O1b fast-coast release latch |
| `f4b99b928` | `d1971a864` | Merge branch 'perf/o1b-fast-coast-hold' into users/stefen/ios-perf |
| `c5e54bcdf` | `4f52b8a58` | Log O1b acceptance and merge |
| `57c5f841b` | `7fa0558c6` | Log T12 dispatch |
| `074778026` | `b241f4202` | Drop drag-rate holds that have no native coast |
| `d8e4316d3` | `5b88adc49` | Log R6, hold-pairing fix, I22 |
| `dc69b2813` | `6ee004f39` | Read xctrace's unsigned rendering of negative reset offsets |
| `430fd557e` | `4cf3b7f40` | Log T12 interim, reset-offset fix |
| `42238717c` | `2b5a503c7` | Log I22, T13 |
| `f8397b23b` | `9f76ec0ae` | Log T12 final |
| `52a4e58b1` | `4ec2e496b` | Log T13 interim, R7 |
| `83bfe53df` | `76f99eab8` | Log T13 final |
| `da538fbf8` | `a465dd99c` | perf log: R7 findings and decisions |
| `ffcd91707` | `e610ea569` | perf log: T14 notifications pooled |
| `93a63f756` | `624b2a43b` | Drop drag-rate holds that have no native coast |
| `b9fcf69a9` | `73d983197` | Merge branch 'users/stefen/ios-perf' into perf/harness-boundary-driver |
| `72c2e207a` | `0523aa7d3` | Fix perf touch driver update phase timing |
| `5d569d7a1` | `ce65572ed` | Add report-only contact hitch classification |
| `f016b5e77` | `a10a0c8c2` | Document phased perf touch scheduling |
| `5b6d59720` | `ec660c889` | Accept trailing perf harness dry run flag |
| `3727e0439` | `133fd505b` | Merge branch 'users/stefen/ios-perf' into perf/harness-boundary-driver |
| `1481846a5` | `0c085b986` | Revert perf touch driver update phase timing |
| `3a0e80340` | `88a68a011` | Exclude strict touch-down ramp intervals |
| `607c0f53a` | `e72fd116b` | Keep finite deep flicks moving |
| `7f692e067` | `0eaf6ed16` | Document strict contact ramp scoring |
| `32baf36f3` | `be26f3bd4` | Merge harness: revert I22 driver, touch-down-ramp scorer, finite reset-and-flick, 18 deep flicks, dwell option |
| `a32fb4afa` | `7f1675607` | perf log: I23, I24, R8 and decisions |
| `a168ab118` | `0d28cd31b` | perf log: I26 |
| `b55220d39` | `86ab6994e` | perf log: T15 h7-y baseline |
| `dbfd145dc` | `4bd7f2e7d` | Mark perf touch movement start |
| `4b95a89dd` | `be863b1be` | Score stationary perf press intervals |
| `1ad6a1dd0` | `dd2835e9e` | Document static press scoring decision |
| `62990a60b` | `f9f85e897` | Merge harness: static-press label and PerfTouchMoveStarted |
| `107e779f6` | `1211b187b` | perf log: I25 |
| `d936c4c24` | `dbed7042e` | perf log: T16, h7 rescore, I26 rejected |
| `4082a984d` | `8f6c6e2c9` | Fix perf driver finite-page boundaries |
| `c8fa8a3bc` | `0db5e4fde` | Merge harness: finite-page reset wait and reverse reset fixes |
| `c78921c0c` | `13b3d273d` | Log I27 merge |
| `0bd93dcdf` | `3f7b9a588` | Log T17 |
| `d9ab6d362` | `2c33179e3` | Log R9/R10 and exclusion design decision |
| `997a222d5` | `f7f750234` | Log I13b |
| `103421cbb` | `90c6d24ca` | Log R11 and R12 adjudication dispatch |
| `173790666` | `5160f4d4d` | Log R12 adjudication |
| `58b840045` | `fc6c3edfa` | Log T18 and P1 rejection |
| `bade9a505` | `a8246ea14` | Make UIKit perf pages gradeable |
| `3d04ba07f` | `e720f18e8` | Bind perf scroll audit gaps |
| `4d342ff26` | `756526db2` | Merge harness: make remaining UIKit perf pages gradeable (I13b) |
| `97262d041` | `17cc586b6` | Log I13b merge, T19 dispatch |
| `20feba763` | `433f3ddfa` | Log I29 |
| `a12004bc0` | `62a47aa5f` | Fix iOS perf reset settle budget |
| `a399c6cb3` | `3ba98a07f` | Merge harness: reset-wait coast timeout and Notifications sample size (I29) |
| `89d4713ce` | `8dc1869d8` | Log T19 new-page captures and I29 merge |
| `2358f8bec` | `2913a0130` | Log T20 and R13 |
| `9bff4971a` | `ef643ec75` | Make live flick exclusions evidence-honest |
| `a01d91f5b` | `85daaaaea` | Attribute live flick frames by lifetime start |
| `8969177b9` | `2e46410cb` | Apply adjudicated live flick exclusion rules |
| `e23e95503` | `81f68ec9b` | Merge harness: evidence-honest live flick exclusions and lifetime-start frame pairing (I28b) |
| `a70154db4` | `edaa27c56` | Log T21 and I28b merge |
| `ec67b51b7` | `5110b5d1a` | Log R14 |
| `ffb5aa230` | `1fbc2fc6d` | Log T22 |
| `0e8561a24` | `b18d87835` | Fix perf proof for chunked song rows |
| `bb135ac33` | `cbfdda5b4` | Prime Search perf range and velocity |
| `41f884944` | `8d48e7840` | Propagate flick capture exit status |
| `80f8d55ad` | `74bce05d0` | Merge harness: Song Board row proof, Search range priming and velocity, A/B exit status (I30) |
| `5a9616c8c` | `e68da0c1f` | Log I30 merge and R15 |
| `fa9fcae7f` | `82aef024b` | Log T23 |
| `ab838d768` | `fcee89f9f` | Fix live flick slow-interval labels |
| `72ca033cd` | `056290a5a` | Merge branch 'perf/scorer-labels' into users/stefen/ios-perf |
| `b434c0500` | `cd6d751a2` | Prime Song Board perf range and retain receipt diagnostics |
| `479136653` | `a398ff620` | Merge branch 'perf/harness-songboard-priming' into users/stefen/ios-perf |
| `9c366b49b` | `084f13565` | Log T24 P3 rejection, I31/I32 merge, R16 verdict |
| `5132355dc` | `564cd2392` | Log T25 |
| `15e61d88f` | `b4650a6c3` | Log R17/R18 and dispatch P4/I34 |
| `99c873897` | `32612165d` | Add stationary-hold flick exclusion |
| `a1575cd36` | `03f212b33` | Merge branch 'perf/scorer-stationary-hold' into users/stefen/ios-perf |
| `726034929` | `9fce46d45` | Fix Song Leaderboard deep-flick runway |
| `6c08205f6` | `acf3192e0` | Merge branch 'perf/harness-songboard-plan' into users/stefen/ios-perf |
| `58ab910a5` | `f349c9437` | Log I33/I34 merge |
| `5399d9646` | `14b105b3b` | Log T26 and P4 |
| `3fac8804d` | `1c2f1b676` | Optimize notification cell identity reuse |
| `9f0432623` | `c32c3cacb` | Merge branch 'perf/p4-notification-identity-reuse' into users/stefen/ios-perf |
| `6ae3a2d23` | `a01d197d1` | Log T27: P4 accepted |
| `a24a28647` | `3ec603d9e` | Map iOS 120 Hz perf code moves and current page status |
| `8e7978140` | `d0b2314c4` | Record T28 final 12/12 sweep |

</details>
