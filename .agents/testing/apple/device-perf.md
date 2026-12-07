# iPhone ProMotion 120 Hz device A/B

> **What:** physical-device scroll p99 gates, commands, scorer and code map. **Read when:** changing scrolling, cell reuse or the perf harness, or before claiming a 120 Hz result.

## Prerequisites

- Use the authorized physical iPhone 18 Pro for cadence. The authorized iPhone Duo is accepted for Suggestions loading; its cadence gate applies only when the receipt reports `maximumFramesPerSecond >= 120`. Override the target with `FST_PERF_DEVICE_UDID`.
- Keep the device unlocked, trusted, on Developer Mode and a wired connection. Perf-driver builds disable the idle timer while their plan runs, since synthetic touches don't reset Auto-Lock. The device must still be unlocked when a capture starts, and the iPhone Duo's devicectl marketing name reads "iPhone", so its UDID is what pins it. Require nominal thermals and Low Power Mode off.
- The script pins `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`; signing uses the repository's Apple Development team. Override it with `FST_PERF_DEVELOPMENT_TEAM`.
- Device runs use the keyless public service. Do not send an API key or selected-profile headers, and do not add blocked reads; follow [service safety](../../platforms/service-safety.md). Search's perf seed is song-only and does not query players or bands.
- An existing selected profile is required for Suggestions, Rivals, Compete, Player Profile and Notifications. Notifications also needs a populated feed.
- Run one device workload per host. `tools/ios_flick_ab.sh` takes the `tools/devcap.py` device lease.

## Commands

```bash
# Validate source resolution and the generated plan without building or touching a device.
tools/ios_flick_ab.sh --dry-run HEAD smoke --page songs --workload deep-flicks

# Run one physical-device arm.
tools/ios_flick_ab.sh HEAD smoke-songs --page songs --workload deep-flicks

# Repeat offline from retained evidence.
python3 tools/live_suggestions_capture.py rescore <capture-dir>
```

Page keys are `songs`, `suggestions`, `leaderboards`, `rivals`, `compete`, `shop`, `settings`, `song-detail`, `player-profile`, `search`, `notifications`, `song-leaderboard`, `songs-filter`, `songs-sort`, `suggestions-filter` and `songs-filter-sub:<id>`; `global-search` is a Search alias. Sub-page IDs are the suffix after `fst.songs.filter.` (for example `year`, `double-bass`, `season` or `score.individual`). Numeric page code 29 (`songs-filter-sub`) resolves the top `UKModalSubpage`; root and pushed pages intentionally share `fst.songs.filter.form`, so ownership is proved from navigation depth and `topViewController`, not the identifier. Captures go below `${FST_PERF_OUTPUT_ROOT:-apple/build/perf/flick-ab}/<label>/`. Set `FST_PERF_KEEP_DERIVED_DATA=1` only while debugging a build.

Exit codes are `0` for a pass, `1` for a measured miss and `2` for inconclusive/unscored evidence. A CLI usage error can also use `2`; a started capture records its numeric result in `capture.exit`. An explicit `not-applicable` result records exit `2`, but `ios_flick_ab.sh` treats it as a completed N/A arm rather than a failure.

## Workload

`deep-flicks` generates 14 forward contacts and 4 reverse contacts, each covering 87% of the viewport with a 10 ms press and a 300 ms post-release gap. Finite ranges reset to the correct end and in-app plans are capped at 20 gestures.

Sheet scroll keys open the host page and present today's controller programmatically. They are finite: 2,000 pt/s, stroke `0.80 → 0.25`, alternating `forward,reverse` for ten pairs, with contacts in the 2% leading scroll gutter so a row control cannot consume the pan. Synthetic `UITouch` retains its initial view through release; if UIKit omits `scrollViewWillEndDragging`, the passive witness still closes at the pan end but accepts travel only when it can prove a real bounded movement. The `songs-filter-sub:<id>` key also activates the named navigation row before grading the pushed page. A populated sheet with no stable vertical range at default size finishes as `not-applicable` / `sheet-fits-no-scroll-range`; measure it at AX3 and gate its transitions at the default size when that runner exists. A deep plan whose finite range cannot contain contact plus modeled coast finishes as `not-applicable` / `deep-flicks-range-insufficient`; do not inject a clamped gesture. These results recommend AX3/transition work or a sized scroll plan and do not create an AX3 runner.

`sheet-cycle` presents, settles and dismisses a registered root sheet ten times; `subpage-cycle` pushes, settles and pops the named Songs Filter sub-page ten times; `toggle-cycle` opens a root sheet or the named Songs Filter sub-page, waits for readiness and applies 64 actions to a bounded accessibility identifier. Paired segmented controls alternate the selected and unselected accessibility targets; repeated taps on the requested descending target alone are not valid cycles. `UISwitch` uses its native animated `setOn`.

| Page | Scroll | `sheet-cycle` | `subpage-cycle` | `toggle-cycle` |
|---|---|---|---|---|
| `songs-filter`, `songs-sort`, `suggestions-filter` | yes; fitting sheet is N/A | yes | no | yes |
| `songs-filter-sub:<id>` | yes; fitting sheet is N/A | no | yes | yes |

The canonical Songs Filter toggle is:

```bash
tools/ios_flick_ab.sh HEAD r8-filter-toggle \
  --page songs-filter-sub:shop --workload toggle-cycle \
  --control fst.songs.filter.shop-available
```

The driver waits after initial presentation and after every sheet re-presentation before it injects a gesture or starts a transition interval. Readiness requires the sheet navigation controller's completed `viewDidAppear` and a finished presentation transition, the page-owned target to be in the key window and topmost, laid-out finite geometry, the first visible content proof and, for scroll workloads, a real vertical range. The wait is bounded at 45 seconds except for a stably fitting form sheet, which emits `PerfDriverNotApplicable` promptly. `PerfDriverReadinessSatisfied` records the wait and `scrollable=0|1`; transition-only pages may explicitly finish populated but non-scrollable. `PerfDriverReadinessTimeout` records a distinct `presentation`, `target`, `topmost`, `layout`, `content`, `range` or `stable` failure and ends the plan before any touch. A timeout remains an inconclusive `driver-readiness-timeout:<stage>` result, never an empty or zero-travel success. A driver error is reported as `driver-failed: <message>` before interval-pairing diagnostics, and every started `PerfTransition` is closed even when its action fails.

| Page | Release velocity | Special geometry |
|---|---:|---|
| Default | 4,500 pt/s | 14 forward + 4 reverse |
| Notifications | 3,800 pt/s | retain at least 300 graded contact intervals |
| Search | 3,000 pt/s | compensate for the finite 20-result list |
| Song Leaderboard | 3,000 pt/s | stroke `0.74 -> 0.10`, mirrored for reverse |

Choose finite-page endpoints and velocity so contact plus 200 pt of modeled fast-coast runway fits every chrome state. Page readiness requires visible-content proof and a real vertical range. The driver may extend Suggestions through its bounded continuation path; other finite shortages reset.

## Transitions

`sheet-cycle` and `subpage-cycle` emit one `PerfTransition` window for each actual visual phase (present/dismiss or push/pop); inter-phase settle time is outside every graded window. `toggle-cycle` uses the bounded post-action animation/settle window plus one frame. All workloads grade nearest-rank p99 of target-scoped frame-lifetime intervals with an 8.3833 ms limit and `n ≥ 300` over all actions. Action-to-first/last-frame edge latency is report-only. `detent-cycle` is reserved and not yet accepted as a measurement surface.

If a matched baseline and candidate both show 16.67 ms intervals for an animated `UISwitch`, with no `app-late` frames, classify that as the system-control 60 Hz rate and retain it as report-only evidence rather than an app regression. Do not broaden exclusions or alter the gated sample; report the baseline/candidate equality separately. A trace gesture with no `NativePageDrag` emits `gesture-produced-no-drag:<index>`; resets and contacts are paired by gesture time, never by compacted list index.

## Loading

The Suggestions receipt reports successful range waits, timeouts, coast-boundary hits while more content remains, load-more footer shows (`load_more_footer_shown`), claims by trigger (including boundary reason 7) and append-to-boundary timing. Deep-flick loading passes require zero boundary hits and zero footer shows.

## Gates and exclusions

- Both windows grade nearest-rank p99 of target-scoped frame-lifetime presentation intervals (`start + duration`), with a limit of **8.3833 ms** (`1000 / 120 + 0.05`).
- **Contact:** drag begin through release. Graded `n >= 300`; fewer samples is inconclusive.
- **Fast coast:** release through the earliest of native settle, the modeled 300 pt/s cutoff and the first coast boundary.
- Keep strict post-contact evidence separate. Post-boundary, slow tail, release +400 ms and `masked_late_app_frames` are report-only and never turn a contact/fast-coast pass into a miss.
- The only contact exclusions are static press, touch-down ramp and R16 stationary hold. Add no broader exclusion merely to remove a visible miss.
- A single leading incomplete zero-travel contact is a counted pre-readiness warm-up only when a UUID-attributed, non-timed-out `PerfDriverReset` immediately before it was also a no-op. It is excluded from the contact pool and listed by gesture. Pooled contact still requires **n >= 300**, and the p99 limit is unchanged. A zero-travel contact without that exact reset evidence remains inconclusive.
- The receipt records `maximumFramesPerSecond` and the Duo pose. Below 120 Hz the cadence gate is not applicable (exit 2, `display-not-promotion`); Suggestions loading evidence still applies.
- Frame ownership follows Frame Lifetimes `start`; never join a swap by ID to infer presentation time.

Finger-down-only grading is incomplete: it misses the accepted fast-coast regression. Grading release through full stop is also not valid because the slow tail asks less than one 120 Hz presentation per movement increment, and a bare `UIScrollView` fails that metric. Gate contact plus modeled fast coast instead and retain the tail descriptively.

## A/B rules

1. Change one thing per arm.
2. Hold page, service state, gestures, velocity, device, thermal state and app settings constant.
3. Interleave baseline and candidate; run at least two arms on pages known to be bimodal, including Songs.
4. Compare in-app driver captures only with in-app captures. Synthetic in-process touches bypass `backboardd`'s physical-HID display-rate boost and are not comparable with historical XCTest numbers.
5. Diagnose retained `app-late`, `hole`, `rate-transition`, stationary-hold and masked-late evidence without changing eligibility after the capture.

## Code map

| Concern | Canonical owner / symbols | Next change |
|---|---|---|
| Scroller registration and Duo reading position | `UKScrollReflowCoordinator.ukRegisterScrollReflow` and `DuoScrollReflowPolicy` | Register a new scroller once, then sweep every measured page |
| ProMotion preference | `UKNativeDragRate`, `UKNativeDragRateFastCoastPolicy`; bound by `UKScrollReflowCoordinator`, `UKEdgeFades.UKScrollEdge` or a direct `UKNativeDragRate.bind` | Change cadence here, never per page |
| Contact/coast/boundary evidence | `UKObservedPageDrag`: `UKObservedScrollPage`, `UKObservedPageDrag`, `UKObservedPageCoast` | Extend signposts and `live_flick_score.py` together |
| Recycled identity | `UKIdentityReuse.swift`: `UKIdentityReusePool`, `UKBindingKeyed`, `UKRenderedTraitInputs`, `UKIdentityLRU`; [list-cell reuse](../../patterns/list-cell-reuse.md) | Use bounded identity pools only for small finite heterogeneous lists; large lists stay structural plus binding keys |
| Perf-only touch stream | `UKPerfTouchDriver`, `UKPerfTouchPlan`, `UKPerfTouchPageDefaults`; compiled only with `FST_PERF_TOUCH_DRIVER` | Add a page registration, visible proof, readiness state, finite-range policy and velocity |
| Perf launch/search/content hooks | `UKApp.startIfRequested`, `GlobalSearchModel.ukPerfPopulateSongSearch`, `UKGlobalSearchViewController.ukPerfPopulateSongResults`, `UKPerfTouchContentExtending` in Suggestions | Keep the hooks behind `FST_PERF_TOUCH_DRIVER` and service-safe |
| Capture/scoring | `tools/ios_flick_ab.sh`, `tools/live_suggestions_capture.py`, `tools/live_flick_score.py`, `tools/apple_perf.py` | Keep capture metadata self-contained so offline `rescore` remains valid; readiness remains a JSON list |
| Focused tests | `UKNativeDragRateFastCoastTests`, `UIKitNativeScrollEdgeTests`, `UKObservedPageDragTests`, `UKPerfTouchPlanTests`, `UIKitLayoutReuseTests`, `test_live_flick_score.py`, `test_live_suggestions_capture.py`, `test_apple_perf.py` | Add pure policy cases with each new gate or ownership rule |

## Accepted and rejected candidates

| Candidate | Decision and reason |
|---|---|
| O1b fast-coast hold | **Accepted:** O1b keeps the post-release preference until native settle or the modeled 300 pt/s cutoff; fast-coast slow intervals reached 0 on every measured page |
| R1-P9 owner extraction | **Accepted architecture:** one drag-rate owner supports the policy and witness across all registered scrollers |
| Notifications on the canonical owner | **Accepted:** made the page participate in the shared owner, O1b and the witness |
| P4 bounded per-identity reuse / I35 A | **Accepted:** Notifications contact fell from 16.6695 ms with 14 slow intervals to 8.3417-8.3420 ms with 0; I35 adds the bounded shared mechanism without authorizing per-item IDs for long lists |
| Observed signposts | **Accepted measurement:** numeric contact/coast/boundary evidence emits no work when signposts are disabled |
| O1 fixed release grace | **Rejected:** no fast-coast gain; superseded by O1b's speed-based hold while retaining its 100 ms floor |
| O6 footer spinner rate, I22 dispatch phase | **Rejected:** no improvement or worse contact evidence; I22 remains reverted |
| P1 touch-down vote, P2/I26 symbol-effect reuse, P3 in-place rebind | **Rejected:** regressed, did not reproduce or left the measured hitch intact |
| I35 B Apple/Signal-style row models and C identity content-view cache | **Rejected for this rollout:** worse slow/fast-coast or masked-late counts than A; preserve only generally useful consolidation |
| Wider exclusions and a post-settle 120 Hz hold | **Rejected:** hide visible motion or spend power on a driver-only state |
| R1-P1/P2/P3/P5/P6/P7 and O2-O5 | **Parked:** built or designed without a gate-changing device A/B; retest only to gain measured headroom |

## Duo render findings

- Read render-server duration and hitch type before main-thread CPU. Rankings hitches labeled `GPU Rendering` can be row-entry stalls on the main thread, while sustained over-budget render time is compositor work.
- `UKIdentityReuse`/row reuse removed the measured row-entry stalls; it did not prove reduced whole-device GPU use.
- On the physical Duo, tint-only cards cut render-server frames over 8.33 ms on the Rankings split from 27-33% to 1-8% and Profile from 19-23% to 7-14%. The remaining GPU Rendering hitches are a separate problem.
- Mask-free rim experiments did not qualify: a stretched bitmap drew a corner spur and a patterned border cost more render work. UIKit ships the solid `UKRimView`, not a hidden mask.
- Album-art look-ahead should start from the shared prefetch pipeline, keep visible loads independent and bound outstanding work. It is a row-preparation optimization, not a cadence guarantee.
- A folded Duo simulator calibrates at 60 Hz even with a 120 Hz preference. Use it for geometry, layout and attribution, never physical cadence acceptance.
- D07 Profile and D18 Instrument Rankings still require matched physical Release traces with equivalent content, named scroll-view IDs, committed travel and hinge state. Simulator or hinge-motion evidence does not close either item.

## Last measured

| Date | Target | Scope | Result |
|---|---|---|---|
| 2026-12-04 | iPhone 18 Pro, production service, in-app driver | PR #877 (merged with `master`), 12 `deep-flicks` pages; review-touched pages (Compete, Leaderboards, Songs, Player Profile, Rivals) re-measured on the review-fix head | 12/12 pages passed contact and fast-coast gates; every contact and fast-coast p99 was <= 8.3422 ms (Settings has no fast-coast samples), and Song Leaderboard retained up to 10 report-only masked-late frames |
| 2026-12-05 | iPhone 18 Pro, production service, in-app driver | PR #877 final head `7603f8d85` (D23 page tools and CI fixes), Songs `deep-flicks` x2 | Both arms passed: contact p99 8.3398 / 8.3397 ms, fast-coast p99 8.3397 / 8.3394 ms. An earlier arm at `d3101f9f4` missed only on a first-gesture refresh-rate ramp (12.5 ms steps classed unknown, app-late 1), which is why Songs needs at least 2 arms |
