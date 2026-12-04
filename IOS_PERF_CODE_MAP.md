# iOS 120 Hz scroll performance: code map

> **What:** which product, harness and test code the iOS 120 Hz p99 effort moved, extracted or added, and where it lives now. Also lists the accepted product changes with their measured effect, and rejected or parked candidates with the reason. **Read when:** changing scroll cadence, the observed-drag witness, Notifications cell reuse or the perf harness, or choosing where a new scroll-performance fix belongs.

The effort is `030080bbb..6ae3a2d23` on `users/stefen/ios-perf` (first commit `1546d27ba`; `030080bbb` is the pushed `origin/users/stefen/ios-perf`). The full chronological record is in [IOS_PERF_120HZ_LOG.md](IOS_PERF_120HZ_LOG.md), with the per-page status in [P99_PROGRESS.md](P99_PROGRESS.md#current-state-120-hz-deep-flick-campaign). The rules live in [scroll-edge R11](.agents/patterns/scroll-edge.md) and [uikit-perf: Native flick A/B](.agents/testing/apple/uikit-perf.md#native-flick-ab). The research reports `R1`–`R18` are session artefacts and are not committed. Every path below exists at `6ae3a2d23`. Paths are relative to the repo root, and `UIKit/` means `apple/Sources/FestivalUI/UIKit/`.

**Naming:** R1's coalescing proposals are written **R1-P1…R1-P10**. The later product candidates **P1–P4** (touch-down vote, symbol-effect reuse, Notifications in-place rebind, Notifications per-identity reuse) are separate items that happen to reuse the same labels.

## 1. Product code moved or extracted

| Old location | New location | Symbols | Why | Commit (merge) |
|---|---|---|---|---|
| `UIKit/Design/UKEdgeFades.swift` (lines 7–201 at `030080bbb`) | [UIKit/App/Layout/UKNativeDragRate.swift](apple/Sources/FestivalUI/UIKit/App/Layout/UKNativeDragRate.swift) | `UKPassiveNativeDragRatePolicy`, `UKPassiveNativeDragRatePreference` (private), `UKNativeDragRate.bind/acquire`, `UKObservedScrollDelegateProxy` | R1-P9: one file owns the passive ProMotion preference for every scroller. `UKScrollEdge` now calls `UKNativeDragRate.acquire(_:)` instead of the private type, which leaves `UKEdgeFades.swift` with edge styling only | `3f787af90` (via O1b merge `f4b99b928`) |
| Coast witness hooks added to `UKEdgeFades.swift` during the effort (`beginObservedCoastIfEligible`, `finishObservedCoast`, delegate proxy) | Same `UKNativeDragRate.swift`, moved with the owner | `UKPassiveNativeDragRatePreference.willEndDragging`, `installDelegateProxy`, `UKObservedScrollDelegateProxy.scrollViewWillEndDragging/scrollViewDidScroll` | The release velocity and the boundary event come from the single owner that already observes every registered scroller, so no page adds its own observer | `2f819f033`, `bea6f2dd6`, `1bb967509` → moved in `3f787af90` |
| `UIKit/App/Layout/UKNativeDragRateReleaseGrace.swift` (O1's 100 ms grace) | [UIKit/App/Layout/UKNativeDragRateFastCoastPolicy.swift](apple/Sources/FestivalUI/UIKit/App/Layout/UKNativeDragRateFastCoastPolicy.swift) (grace file deleted) | `UKPassiveNativeDragRateFastCoastPolicy` (`shouldRemainArmed`, `disarmReason`, `isNewContact`, `modeledSpeed`), `UKNativeDragRateFastCoastDisarmReason` | O1b replaced the fixed grace with a speed-based hold that keeps O1's 100 ms floor. It is a pure policy so unit tests can cover it | `9e5a45bc0` → `6b61bed13`, `ee7a79169` (merge `f4b99b928`) |
| Bounded generic `hasProof` tree scan in [UIKit/Common/UKObservedPageDrag.swift](apple/Sources/FestivalUI/UIKit/Common/UKObservedPageDrag.swift) for Song Leaderboard | [UKSongBoardViewController.swift](apple/Sources/FestivalUI/UIKit/Features/Leaderboards/UKSongBoardViewController.swift) | `ukDisplaysBoardRows(in:)` (typed proof); `UKObservedPageDrag.eligibility` now also requires a real vertical range | Rows nested in 4-row `UKScoreBlockCell`s were beyond the 96-view scan cap (R13) | `bade9a505`, `0e8561a24` |
| One shared `UKNotificationCell` reuse identifier and an unconditional `configure` in [UKNotifications.swift](apple/Sources/FestivalUI/UIKit/Features/Settings/UKNotifications.swift) | Same file | `UKNotificationReuseIdentifierPool` (60 identifiers, overflow shares the last), private `BindingKey`/`TraitInputs`, `rebindForTraitChange()` | P4: a reused cell that rebinds a different notification cost 6.4–9.5 ms (`setRail` plus per-chip `systemLayoutSizeFitting`, R14/R17). Stable per-identity cells skip unchanged binds | `3fac8804d` (merge `9f0432623`) |
| Notifications-local P4 pool and early-out | [UIKit/Common/UKIdentityReuse.swift](apple/Sources/FestivalUI/UIKit/Common/UKIdentityReuse.swift), then Notifications, Songs, Shop, Suggestions and Board consumers | `UKIdentityReusePool`, `UKBindingKeyed`, `UKRenderedTraitInputs`, `UKIdentityLRU`, `UKFittedHeightCache` | I35 generalizes P4 without changing Notifications identifiers or overflow; large lists keep structural IDs | I35 |
| Page-local scroll handling in `UKNotificationsViewController` | Shared `ukRegisterScrollReflow` in [UKScrollReflowCoordinator.swift](apple/Sources/FestivalUI/UIKit/App/Layout/UKScrollReflowCoordinator.swift) via `UKScrollReflowSource` | `ukScrollReflowPosition(in:)`, `ukScrollReflowFrame(...)` | Notifications was the only measured page outside the canonical owner. It now gets the drag-rate owner, O1b and the observed-drag witness | `3d04ba07f` (merge `4d342ff26`) |

No product file was renamed (`git diff -M --summary 030080bbb 6ae3a2d23` shows only creations).

## 2. Shared owners after the effort

| Concern | Canonical owner | Bound by | Pages that inherit it |
|---|---|---|---|
| Contact and fast-coast ProMotion preference (scroll-edge R11) | [UKNativeDragRate.swift](apple/Sources/FestivalUI/UIKit/App/Layout/UKNativeDragRate.swift), policy in [UKNativeDragRateFastCoastPolicy.swift](apple/Sources/FestivalUI/UIKit/App/Layout/UKNativeDragRateFastCoastPolicy.swift) | `ukRegisterScrollReflow` ([UKScrollReflowCoordinator.swift](apple/Sources/FestivalUI/UIKit/App/Layout/UKScrollReflowCoordinator.swift)), `UKScrollEdge` ([UKEdgeFades.swift](apple/Sources/FestivalUI/UIKit/Design/UKEdgeFades.swift)), direct `UKNativeDragRate.bind` in [UKSongPathsViewController.swift](apple/Sources/FestivalUI/UIKit/Features/SongDetail/UKSongPathsViewController.swift) | All 12 measured pages plus Player Bands, Full Rankings, Band Rankings, Song Paths panes and `UKSheet` sheets. The Drawer and First Run still do not bind it (an R1-P9 follow-up that was not done) |
| Contact, coast and boundary signposts (`NativePageDrag`, `NativePageCoast`, `NativePageCoastBoundary`) | [UKObservedPageDrag.swift](apple/Sources/FestivalUI/UIKit/Common/UKObservedPageDrag.swift): `UKObservedScrollPage`, `UKObservedPageDrag`, `UKObservedPageCoast` | The drag-rate owner's pan observation and delegate proxy | Every registered page. Physical device only, emitted only while signposts are enabled |
| Patterns registry | `contracts/patterns.json` `scroll-edge` lists `UKNativeDragRate` as a canonical component | — | — |
| Collection-cell identity and binding reuse | [UKIdentityReuse.swift](apple/Sources/FestivalUI/UIKit/Common/UKIdentityReuse.swift), registered by [list-cell-reuse](.agents/patterns/list-cell-reuse.md) | `UKIdentityReusePool`, `UKBindingKeyed`, `UKIdentityLRU`, `UKFittedHeightCache` | Notifications, Songs/Shop, Suggestions cards and Board head hosts; Search and Board rows stay structural |

## 3. Perf-only product hooks (`FST_PERF_TOUCH_DRIVER`; not in shipping builds)

| Location | Symbols | Owns | Commits |
|---|---|---|---|
| [UIKit/Perf/UKPerfTouchDriver.swift](apple/Sources/FestivalUI/UIKit/Perf/UKPerfTouchDriver.swift) | `UKPerfTouchDriver.startIfRequested`, `UKPerfTouchPage` registry (12 pages and aliases), `UKPerfTouchRun`, `UKPerfTouchGestureRunner`, `UKPerfTouchInjector`, `UKPerfTouchTrace`, receipts | In-app `UITouch`/IOHID stream, route opening and readiness, range priming, finite resets, `Perf*` signposts | `7f8251a41` (created), `f9a0af44c`, `bfb8a97b1`, `1bb967509`, `c879678df`, `e226ea37f`, `607c0f53a`, `dbfd145dc`, `4082a984d`, `bade9a505`, `a12004bc0`, `bb135ac33`, `b434c0500` |
| [UIKit/Perf/UKPerfTouchPlan.swift](apple/Sources/FestivalUI/UIKit/Perf/UKPerfTouchPlan.swift) | `UKPerfTouchWorkload`, `UKPerfTouchGesture`, `UKPerfTouchPlan`, `UKPerfTouchRangePolicy`/`RangePrimePolicy`/`RangeWaitPolicy`, `UKPerfTouchScrollRest`, `UKPerfTouchScrollSettlePolicy`, `UKPerfTouchVelocityProfile`, `UKPerfTouchMoveStartPolicy` | Pure, unit-tested plan decoding plus range, reset, settle and velocity policy | `7f8251a41` onward |
| [UIKit/Perf/UKPerfTouchPageDefaults.swift](apple/Sources/FestivalUI/UIKit/Perf/UKPerfTouchPageDefaults.swift) | `UKPerfTouchPageDefaults.catalogueSong(in:)`, `searchQuery` | Deterministic Song Detail / Song Leaderboard song and the Search seed | `bade9a505` |
| [UKNativeDragRate.swift](apple/Sources/FestivalUI/UIKit/App/Layout/UKNativeDragRate.swift) | `finishPerfCoast(on:)`, `hasPerfSettled(on:)`, driver-only `NativeDragRateHold` interval | The reset settle signal and the hold-duration/disarm-reason evidence | `ee7a79169`, `4082a984d` |
| [UKApp.swift](apple/Sources/FestivalUI/UIKit/App/UKApp.swift) | `UKPerfTouchDriver.startIfRequested(on:)` | Launch hook | `7f8251a41` |
| [GlobalSearchModel.swift](apple/Sources/FestivalUI/Features/Search/GlobalSearchModel.swift), [UKGlobalSearchViewController.swift](apple/Sources/FestivalUI/UIKit/App/Search/UKGlobalSearchViewController.swift) | `ukPerfPopulateSongSearch()`, `ukPerfUsesNetworkSearch`, `ukPerfPopulateSongResults()` | Song-only query `the`; player and band reads disabled (service safety) | `bade9a505` |
| [UKSuggestionsViewController.swift](apple/Sources/FestivalUI/UIKit/Features/Rivals/UKSuggestionsViewController.swift) | `UKPerfTouchContentExtending` conformance, `UKPerfTouchTrace.suggestionsBatchAppend()` | Continuation-aware range wait and the batch-append marker | `f9a0af44c`, `e226ea37f` |

## 4. Harness and tooling

| File | What it owns now | Key commits |
|---|---|---|
| [tools/ios_flick_ab.sh](tools/ios_flick_ab.sh) | One-command A/B arm: copies the source, signs a Release build (`--driver inapp` adds `FST_PERF_TOUCH_DRIVER`), records the Mach-O UUID and SHA-256, installs in place under a `devcap` lease, captures and scores. Flags: `--page`, `--workload`, `--dwell-ms`, `--gesture-plan`, `--dry-run`. Deletes per-capture derived data, exits with `capture.exit` (0 pass, 1 miss, 2 inconclusive) | `22c9fd40d`, `9151616d3`, `71336839c`, `5b6d59720`, `41f884944` |
| [tools/live_flick_score.py](tools/live_flick_score.py) | The grader: pairs frames to updates by lifetime start (R12), pooled contact and fast-coast gates, the three exclusions (static press, touch-down ramp, R16 stationary hold), slow-interval labels, report-only `masked_late_app_frames`, post-boundary/tail/400 ms windows | `22c9fd40d`, `bea6f2dd6`, `f9a0af44c`, `4bf8df8e9`, `61c2ffd91`, `9d350e9c7`, `3a0e80340`, `4b95a89dd`, `9bff4971a`, `a01d91f5b`, `8969177b9`, `ab838d768`, `99c873897` |
| [tools/live_suggestions_capture.py](tools/live_suggestions_capture.py) | Instruments capture (`xctrace` record and export, 150 s window), signpost and marker extraction (signed offsets, duplicate one-shot rows), artefact retention with gzip, `capture-diagnostics.json`, `rescore` subcommand | `22c9fd40d`, `bea6f2dd6`, `94d4d020a`, `1196f4baa`, `dc69b2813`, `b434c0500` |
| [tools/apple_perf.py](tools/apple_perf.py) | `frame_presentations` now returns `lifetime_start_ns` and `render_start_ns` used for frame ownership | `a01d91f5b` |
| [tools/live_suggestions_driver/](tools/live_suggestions_driver/README.md) | XCUITest runner (`testLivePageNativeFlicks`, `testOpenNamedPage`). Blocked on the device's UI Automation passcode prompt, so the in-app driver is the default | `416c4956c`, `22c9fd40d`, `bea6f2dd6`, `41f884944` |

## 5. Tests

| Test file | Covers |
|---|---|
| [UKNativeDragRateFastCoastTests.swift](apple/Tests/FestivalUITests/UKNativeDragRateFastCoastTests.swift) (replaces `UKNativeDragRateGraceTests.swift`) | Release-tracking latch, new-contact disarm, 100 ms floor, 300 pt/s cutoff, lifecycle cancellation, modeled decay |
| [UIKitNativeScrollEdgeTests.swift](apple/Tests/FestivalUITests/UIKitNativeScrollEdgeTests.swift) | Edgeless ownership, one owner per scroller, adaptive range, release hold and guards |
| [UKObservedPageDragTests.swift](apple/Tests/FestivalUITests/UKObservedPageDragTests.swift) | Visible-content proof, typed Song Board proof, coast movement, release evidence, boundary event, delegate forwarding |
| [UKPerfTouchPlanTests.swift](apple/Tests/FestivalUITests/UKPerfTouchPlanTests.swift) | Plan decoding, range/reset/settle/prime policy, velocity profiles (compiled with `-DFST_PERF_TOUCH_DRIVER`) |
| [UIKitLayoutReuseTests.swift](apple/Tests/FestivalUITests/UIKitLayoutReuseTests.swift) | Shared-pool bounds/reset/overflow, P4-compatible identity reuse, fitted-height and LRU policy, Notifications collisions, Songs/Shop equal-binding actions and accessibility |
| [tools/tests/test_live_flick_score.py](tools/tests/test_live_flick_score.py) with [fixtures/h3-base-songs-1-page-markers.json](tools/tests/fixtures/h3-base-songs-1-page-markers.json), [test_live_suggestions_capture.py](tools/tests/test_live_suggestions_capture.py), [test_apple_perf.py](tools/tests/test_apple_perf.py) | Scorer rules and labels, capture/marker parsing and rescore, lifetime-start frame fields |

## 6. Accepted product changes and measured effect

All measurements are deep-flick captures with the in-app driver on the iPhone 18 Pro against the production service. Notation: p99 ms / n / slow intervals (> 8.3833 ms).

| Change | Commits | Effect |
|---|---|---|
| **O1b fast-coast hold** (shared) | `6b61bed13`, `ee7a79169`, docs `81448562a`; merge `f4b99b928` | Suggestions fast coast 12.50 / ~1500 / 570 → **8.342 / ~1790 / 0** on 3 of 3 runs (T11). T12: fast-coast slow intervals went to 0 on every measured page (Leaderboards 108, Rivals 132, Compete 118, Notifications 45, Shop 102, Player Profile 130). Removes the 80 Hz cadence after release. Contact unchanged |
| **R1-P9 owner extraction** | `3f787af90` | No behaviour change; this is the single file O1b and the witness build on |
| **Notifications on the canonical owner** | `3d04ba07f` | Brought Notifications under the drag-rate owner, O1b and the witness, which made the page gradeable. No isolated A/B |
| **P4 Notifications per-identity reuse** | `3fac8804d`; merge `9f0432623` | Contact 16.6695 / 322 / 14 → **8.3417 / 340 / 0** and **8.3420 / 337 / 0**; fast-coast slow 18 → 0 (T27). Settings regression check passed (8.3417 / 306 / 0) |
| **I35 P4 generalization comparison** | branch `perf/i35-identity-reuse` | Supplied physical comparison: P4 candidate A **2/692** total slow, 0 fast-coast, 0 masked late; B 3/683, 2, 5; C 4/657, 36, 15 |
| Observed coast/boundary signposts | `2f819f033`, `bea6f2dd6`, `1bb967509` | Measurement only; they emit no work when signposts are disabled |

## 7. Rejected or parked candidates

| Candidate | Where | Reason |
|---|---|---|
| O1 100 ms release grace | `9e5a45bc0` (`perf/o1-release-rate-grace`) | Fast-coast p99 unchanged (T4, T4b, T7). Superseded by O1b, which kept the 100 ms floor; the grace file was deleted |
| O6 footer spinner rate | `perf/o6-footer-spinner-rate` | No gain: 571 slow against 570 (T9) |
| I22 driver dispatch-phase timing | `72c2e207a`, reverted `1481846a5` | Mean contact slow 6.25 → 7.0 (T13). Its report-only cause labels were kept |
| P1 touch-down 120 Hz vote | `perf/p1-touchdown-vote` | Graded slow 109 against 95, fast-coast 5 against 2 (T18) |
| I26 / P2 symbol-effect reuse | `perf/p2-symbol-effect-reuse` `e7fbe342e` | Both arms 0 graded slow; the stall did not reproduce (T16) |
| P3 Notifications in-place rebind | `perf/p3-notification-cell-reuse` `d46a1206a` | The +125 ms hitch persisted (T24), and 2 of its own reuse tests failed. P4 replaced it |
| I35 candidate B (Apple row models, manual layout, prefetch) | `perf/p6-apple-row-model` `97a3e8acc` | 3/683 slow, 2 fast-coast and 5 masked-late frames |
| I35 candidate C (bounded identity content-view cache) | `perf/p5-identity-view-cache` `b314b1236` | 4/657 slow, 36 fast-coast and 15 masked-late frames; keep C's rendering-path consolidation only for Suggestions |
| Wider scorer exclusions | — | c-wide ramp (R7) and R8/R9's looser static press would hide visible motion; a post-settle 120 Hz hold costs power for a driver-only artefact |
| O2, O3, O4 (Suggestions); R1-P1, P2, P3, P5, P6 and P7; O5 (R1-P4) | `perf/o2-…`, `o3-…`, `o4-…`, `o5-visible-range-callbacks`, `p1-shared-text-measure`, `p2-artwork-pipeline`, `p3-measured-height-cache`, `p5-frame-yield-warmer`, `p6-rebind-slot`, `p7-grouped-section-material` | **Parked, not merged:** built and unit-tested but never A/B'd on the device. R3b found no app stalls in the scored windows, so no gate effect is expected. P7's visual parity was also never verified. Re-test only to gain headroom |
| R1-P8 append anchor, R1-P10 sheet pre-fit | — | Not started: they affect correctness and sheet opening, not scroll p99 |

## 8. Pre-campaign canonical homes (already on origin)

R1 inventoried 28 earlier techniques. The shared ones this effort built on:

| Technique | Canonical home at HEAD |
|---|---|
| Native scroll edge, pinned-heading row fade | `UKScrollEdge`, `UKPinnedHeaderEdgeFade` in [UKEdgeFades.swift](apple/Sources/FestivalUI/UIKit/Design/UKEdgeFades.swift) |
| Tint-only card, solid rim | `UKCardView` in [UKSurfaces.swift](apple/Sources/FestivalUI/UIKit/Design/UKSurfaces.swift) |
| Board materials grouped by column (local) | [UKBoardMaterialPolicy.swift](apple/Sources/FestivalUI/UIKit/Features/Leaderboards/UKBoardMaterialPolicy.swift), [UKBoardView.swift](apple/Sources/FestivalUI/UIKit/Features/Leaderboards/UKBoardView.swift) |
| Baked backdrop, 30 fps decoration clock | [UKBackgroundView.swift](apple/Sources/FestivalUI/UIKit/Background/UKBackgroundView.swift), [DecorationFrameClock.swift](apple/Sources/FestivalUI/Design/DecorationFrameClock.swift) |
| Fit-once self-sizing, fitted card batches | `UKSelfSizingCell`, `UKFittedCardBatchCell` in [UKPageChrome.swift](apple/Sources/FestivalUI/UIKit/Common/UKPageChrome.swift) |
| Arithmetic row measure (Songs) | [UKSongRowView.swift](apple/Sources/FestivalUI/UIKit/Features/Songs/UKSongRowView.swift) |
| Compatible rebind on reuse (about 10 copies) | [UKLeaderboardKit.swift](apple/Sources/FestivalUI/UIKit/Features/Leaderboards/UKLeaderboardKit.swift) and the band, search and Suggestions cells; R1-P6 is parked |
| Artwork lookahead (2 drivers), tile cache hit | [SongsArtworkLookahead.swift](apple/Sources/FestivalUI/Features/Songs/SongsArtworkLookahead.swift), [UKSongsViewController+List.swift](apple/Sources/FestivalUI/UIKit/Features/Songs/UKSongsViewController+List.swift), [UKArtworkTileView.swift](apple/Sources/FestivalUI/UIKit/Background/UKArtworkTileView.swift); R1-P2 is parked |
| Reload gate, spinner rate | `UKReloadGate` in [UKLoadTransitions.swift](apple/Sources/FestivalUI/UIKit/Common/UKLoadTransitions.swift), [UKStates.swift](apple/Sources/FestivalUI/UIKit/Common/UKStates.swift) |
| Suggestions warm-up, pagination | [SuggestionCardWarmupPolicy.swift](apple/Sources/FestivalUI/Features/Suggestions/SuggestionCardWarmupPolicy.swift), `SuggestionsPaginationPolicy` in [FestivalSession+Suggestions.swift](apple/Sources/FestivalUI/App/FestivalSession+Suggestions.swift) |
| Layout cost probe | [UIKitLayoutCostProbe.swift](apple/Sources/FestivalUI/Diagnostics/UIKitLayoutCostProbe.swift) |

## 9. Where the next change goes

- **Scroll cadence:** change `UKNativeDragRate` and its policy, never a page. New scrollers register with `ukRegisterScrollReflow` (or `UKScrollEdge`), then sweep with `--page` across all 12 pages.
- **Measurement:** extend `UKObservedPageDrag` signposts and `live_flick_score.py` together. Add a scorer exclusion only as a reviewed design decision (scroll-edge R11).
- **Recycled list identity:** follow [list-cell-reuse](.agents/patterns/list-cell-reuse.md). Small finite heterogeneous lists use `UKIdentityReusePool`; large lists use structural IDs plus `UKBindingKeyed`; Suggestions identity views use `UKIdentityLRU`; Board heads use identity host slots while rows remain structural.
- **New harness page:** add a `UKPerfTouchPage` entry with a visible-content proof and range priming when its range self-sizes, plus a velocity and stroke that leave at least 200 pt of runway (R18).
