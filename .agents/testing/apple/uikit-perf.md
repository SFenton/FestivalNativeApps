# UIKit port performance

> **What:** how the SwiftUI app and its UIKit port are measured A/B on simulators (frame rate, hitches, main-thread cost, CPU, GPU, memory, cold launch, navigation), how to run it, how to read the tables and the last measured numbers. **Read when:** running `tools/uikit_perf.py` or judging a port change's cost.

The method is the one Fenton-HASS-Native used for its UIKit port (owner request, 2026-10-31), rebuilt for FST. Both apps run the same session, loaders, routes and fixtures, so a difference between the rows of one table is the cost of the view layer.

## Method

Per surface, per round, per app (the app order alternates each round so neither always runs first):

1. **Fresh install** (`simctl uninstall` then `install`), so no cache, stored profile or setting is carried over.
2. **Launch** with `SIMCTL_CHILD_` environment that opens the surface (`FST_DEBUG_TAB`, `FST_DEBUG_ROUTE`, `FST_DEBUG_PROFILE`, `FST_DEBUG_SONG` … from `tools/uikit-perf-surfaces.txt`), points the app at the fixture service (`FST_API_BASE_URL`, `tools/mock_service.py --large-catalogue --large-rankings`, started and stopped by the tool) and asks the app to measure itself (`FST_PERF_AUTORUN=<settle s>`).
3. **In-app autorun** ([`Diagnostics/ScrollCostAutorun.swift`](../../../apple/Sources/FestivalUI/Diagnostics/ScrollCostAutorun.swift)): after the settle time it writes the *launch* line, then **8 s idle** and **two 8 s scrolls at 900 pt/s**. The scroll is a `CADisplayLink` setting the front scroll view's content offset each frame (`ScrollCostDriver`, up and down, back to the resting top inset every pass so a large title collapses and expands), so no XCUITest swipe or accessibility snapshot is in the number. The code finds the scroll view in the key window and needs no SwiftUI view or UIKit controller, so the same code measures both apps; `FestivalMobileApp.init` starts it for the SwiftUI app and `UKApp.didFinishLaunching` for the port.
4. **Probes** over each run: `FramePacer` (display-link frames per second, dropped frames, hitch ms per second, `phys_footprint` now and peak) and `MainThreadCostMeter` (main-thread CPU, process CPU, run-loop turns over 4/8/16 ms, worst and p95 turn; `ProcessCPU` reads `proc_pid_rusage`).
5. **Host sampler** (`tools/perf_sampler.py`, 4 Hz): the Mac GPU's utilisation (IOAccelerator; the simulator renders on the Mac GPU, so this is its only GPU signal), the simulator render server's (`backboardd`) cumulative CPU, and the app process's CPU and RSS. The report matches the samples to each run's `t0`/`t1` wall-clock window.
6. **Navigation scenarios** (`[nav]` section, `FST_PERF_NAV=<route tokens separated by ;>`): instead of scrolling, the app pushes the route and pops it `FST_PERF_NAV_CYCLES` (default 6) times through hooks each root registers (`PerfNavigationHooks`: the SwiftUI root's `paths`, the port's `UKNavigating`), watching the front `UINavigationController` (a `NavigationStack` is one) with the same rule in both apps.

- **Layer census:** `FST_PERF_LAYER_CENSUS=1` or `uikit_perf.py --layer-census` walks the key window's layer tree once at the end of the idle window and once at the end of each scroll window. It is Debug-only and compiled out of Release; the off path does no traversal. The numeric `FSTPERF` fields are `layers_total`, `layers_visible`, `layers_masked`, `masked_area_pt2`, `layers_rasterized`, `layers_group_opacity`, `layers_shadow_no_path`, `layers_animating`, `rim_masks` and `rim_masked_area_pt2`. Masks count as layer-tree nodes; masked area is the masked layer's local bounds in points squared. The rim fields isolate the `UKRimView` subtree so a card-rim mask change is measurable without changing the rim. `uikit_perf_report.py` carries every field into the scroll table.
- **Paint census:** the same switch appends `paint_*` fields from `PaintCensus`: blended and opaque on-screen area by kind (`effect`, `artwork`, `card`, `rim`, `text`, `image`, `other`) in hundredths of the window's area, views hosting a system effect and their area, layers that re-sample what is behind them (`paint_backdrop_*`, class name contains `Backdrop`), filtered layers and rounded clips of several sublayers. `FST_PERF_PAINT_DUMP=<path>` also appends one line per system-effect layer (class, on-screen frame, share of the window, owning views) at each census. A simulator cannot report GPU load; this reports the fill work that causes it, so rank suspects with it and confirm on a device. It reads the model tree: transforms other than translation are ignored and a layer under an opaque sibling still counts. Measured 2026-11-27 on the iPad and Duo simulators: every page carries 4.0 screens of blended artwork backdrop (two slots, each an image and a 70% black dim layer), 0.6–0.9 screens of card fill and the same again in masked rim, and while scrolling 0.6–1.2 screens under live-sampled system effects.

Measure with **optimized code**: `uikit_perf.py` builds `FestivalMobile` as `Release` with `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG`. The current checkout builds UIKit; the `--swiftui-reference` checkout must have a clean `apple/` tree at `e9d633cd302dbd8bec32f3fd2f13f56b51907f5d`. Each build has its own probe DerivedData; the two apps have the same bundle ID and install sequentially. Without a reference the tool measures UIKit only. A true Release build ignores `FST_DEBUG_*`/`FST_PERF_*`; never ship a probe.

### Named-scroll diagnostics (D07/D18 ad hoc use)

- `FST_PERF_SCROLL_ID=<accessibilityIdentifier>` is an opt-in measurement constraint. The probe selects only a visible `UIScrollView` with that exact identifier; a missing, hidden/ineligible or duplicate identity produces `no scroll view` diagnostics and never falls back to another pane. With no value, the legacy largest-visible heuristic and `FirstContentProbe` remain unchanged.
- Scroll rows include the selected `target_id`, window-relative `target_x`/`target_y`/`target_w`/`target_h`, `range_x`/`range_y`, and `no_op`. `travelled` sums committed `contentOffset` changes rather than requested deltas, so a clipped or blocked move is a no-op instead of a false baseline.
- The identifiers and numeric geometry are the complete probe payload. Do not add labels, route content, profile data or service responses to the diagnostics.
- D07/D18 entries are deliberately ad hoc. Do not add them to `tools/uikit-perf-surfaces.txt` or the default matrix. Keep the fixture service; never add `--live` to this recipe.

Create a temporary surface file with both Full Rankings entrances and the one fixture Profile page:

```text
# /tmp/fst-d07-d18-surfaces.txt
[surfaces]
D18 Full Rankings from Leaderboards|FST_DEBUG_TAB=leaderboards FST_DEBUG_ROUTE=fullRankings:Solo_Guitar FST_PERF_SCROLL_ID=fst.full-rankings.rows
D18 Full Rankings from Compete|FST_DEBUG_TAB=compete FST_DEBUG_PROFILE=fixture-player-1:FixturePlayer FST_DEBUG_ROUTE=fullRankings:Solo_Guitar FST_PERF_SCROLL_ID=fst.full-rankings.rows
D07 Selected Profile fixture|FST_DEBUG_TAB=songs FST_DEBUG_PROFILE=fixture-player-1:FixturePlayer FST_DEBUG_ROUTE=statistics FST_PERF_SCROLL_ID=fst.player.available
```

Run the optimized UIKit build only, against the loopback fixture service on one Duo pose/host:

```bash
python3 tools/uikit_perf.py \
  --surfaces /tmp/fst-d07-d18-surfaces.txt \
  --family duo --apps uikit --rounds 3 \
  --label d07-d18-baseline
```

Use the same file, pose, fixture set and command for the fixed checkout. Compare scroll-minus-idle `main p95 ms`, `turns >8 ms`, `main CPU ms`, process CPU and render-server CPU. Before interpreting hitches, require both raw scroll rows to report the expected `target_id`, nonzero `travelled`, `no_op=0`, matching geometry and equivalent range; `n=0`, a wrong target, an ambiguous target or `no_op=1` invalidates that sample. The separate D07/D18 baseline runner owns pairing and evidence; this probe prerequisite does not replace or rerun it.

If Device Hub cannot set the pose, the opt-in `UKLeaderboardsJourneyTests/testMeasureDuoProfileOrRankingsScroll` uses XCTest to set and restore the real hinge. Build the UIKit test app with optimization (`SWIFT_OPTIMIZATION_LEVEL=-O`) and Debug hooks, then run under the simulator lock. Supply `TEST_RUNNER_FST_FIXTURE_URL` (loopback), `TEST_RUNNER_FST_DUO_SCROLL_SURFACE` (`profile`, `leaderboards` or `compete`) and `TEST_RUNNER_FST_DUO_SCROLL_FILE` (a writable absolute host path). This variant records the app's TSV without a host GPU sample; neither variant substitutes for physical Release traces.

### Retail scroll target

- On a physical 120 Hz-capable display, measure **p95 time between presented app frames during active scrolling**: at least 95% of frame intervals should fit one 120 Hz refresh period (8.33 ms). Report the fraction over budget and recorded hitch time separately; a slower variable-refresh cadence is not necessarily a missed refresh. Do not average FPS across idle and scroll, or use app CPU, display-link callbacks, or a screen recording's encoding rate as a presentation measurement.
- The shipping iOS app opts into ProMotion with `CADisableMinimumFrameDurationOnPhone`; native Rankings scrolling and split navigation do not pin the display to 120 Hz. The programmatic fling requests 60–120 Hz, preferred 120, **for its driver**. Neither is a guarantee of a new app presentation at each 8.33 ms refresh.
- Aim for **6.94 ms of frame-producing work** on the critical path for headroom (the budget equivalent of 144 fps). It does not raise the panel refresh limit. Check app commit and render-server/GPU work separately from the measured presentation cadence; multi-buffered frame lifetime can span multiple refreshes even when pacing is correct. The decorative backdrop keeps its [separate 30 fps cap](../../controls/artwork-background/ios.md#power-and-frame-budget-issue-28).
- For retail acceptance, preserve the signed Release's artwork and backend settings, profile the app during ordinary manual scrolls, and mark each surface's active intervals. Only allowlisted reads may occur; automated journeys stay on fixtures. Require exportable, app-attributed frame evidence for Profile and each Rankings entrance. An idle, incomplete, or unattributed recording is not a pass.
- When a trace does not identify the surface, record one named page per trace. Open it and let it settle before attaching; cue the operator to scroll once recording is confirmed and note the start and stop. Swap input timestamps can corroborate interaction, but cannot identify the page or distinguish a scroll from navigation on their own.
- For USB recording, hold the physical device gate and attach `xctrace` to the running app PID. The minimal `--instrument "Core Animation FPS" --instrument "Frame Lifetimes"` combination can be used independently of the Animation Hitches template. Export `coreanimation-lifetime-interval` and read it with `python3 tools/apple_perf.py frame-lifetimes lifetimes.xml [--swaps swaps.xml] [--window LABEL START_NS END_NS] [--per-second 70]`. The template's one-second FPS estimate and event-to-presentation latency are different metrics.
- **A frame's presentation time is its lifetime's `start + duration`. Never join `display-surface-swap` by swap ID to get it.** The swap export drops rows in bursts of 1–12 frames (1.9% of 24,358 frames across the four 2026-11-25 edge captures, 2.4% of the operator's retail trace). Each dropped burst reads as a 33–108 ms gap while the frames were in fact presented every 8.33 ms; lifetime end equals the swap timestamp on 32,362 of the 32,366 frames that have both. Every "longest swap-free span", p99 and maximum computed through the join before this rule is suspect. The swap table is still the only source of `desired-presentation-time` and `hid-time`; `--swaps` reports how many rows it lost.
- **Read render-server time and hitch types before main-thread CPU.** `render-duration` over one refresh period means the render server could not composite a 120 Hz frame whatever the app's CPU cost; Instruments labels the resulting hitches `Complex Layer Tree` or `GPU Rendering`. List every hitch row in the trace, not only those inside a window picked from input-linked frames: the operator's retail trace had ten (16.7–183.3 ms), nine of them 2–6 s before the scroll window that was analysed. A cadence of 12.5 ms intervals is the panel at 80 Hz.
- **Split a gesture into its fast phase and its slow tail.** UIKit coasting drops to 60 Hz once the list is slow, so a p95 over the whole gesture is 16.67 ms on a list that never missed a frame. Judge the 8.33 ms target from touch-down to about 400 ms after release, and report the tail separately.

### Scripted hardware stress

- Drive named scroll views and production navigation handlers in an isolated optimized probe; keep the operator's signed Release and profile untouched. Route all API and artwork reads to device-local synthetic fixtures that fail closed. Leave native fades and artwork motion enabled for the primary run; use a matched still-background run only as a diagnostic control.
- Log the actual pane, scroll range and committed travel. Measure fast reversals separately from repeated split opens/closes, rapid tab switches and immediate post-navigation scrolls. A navigation controller mounting is not proof that loaded content has painted.
- Stamp each action with device `mach_absolute_time()` and convert it using the trace's `time-info` epoch and timebase. Require that every action fits inside the app-targeted recording; compute intervals from frame lifetimes only within each action, never across gaps between actions. Count actions with fewer than two presented frames and report the longest frame-free span separately so sparse output cannot create a false pass. A programmatic scroll driver requesting 120 Hz is not evidence of the panel's cadence under finger input.
- For a Rankings row-cost experiment, keep three windows separate: a steady fling, the first fling as soon as rows become scrollable, and a fling after the reveal animations settle. The first two need not have the same rendering cost. Sample both entrances; the short trailing list can reach its end in less than a quarter second, so report interval counts as well as percentiles.
- Establish run-to-run variation on the unchanged build before interpreting a candidate. Use identical instrumentation, fixture bytes, artwork policy, pose and fling driver. Compare actual bitmap draws and row-configuration cost separately from display swaps: cheaper configuration without a presentation improvement is a CPU saving, not evidence that the stutter is fixed. Average CPU per frame cannot establish p95 critical-path headroom.
- `FST_PERF_UIKIT_COSTS=1` in a Debug-enabled autorun reports `ui_bitmap_builds`, `ui_cell_configures`, `ui_cell_builds`, `ui_row_applies`, `ui_row_arranges`, `ui_column_checks` and `ui_column_updates`. Songs also reports `songs_cell_configures`, `songs_preferred_checks`/`songs_preferred_matches`, `songs_row_configures`/`songs_row_builds`, `songs_subview_adds`/`songs_subview_removes`, `artwork_spinner_starts`, `artwork_prefetch_asked`, `artwork_prefetch_started`, `songs_artwork_lookaheads`, `songs_artwork_lookahead_ms`, `songs_pulse_layouts`, `songs_chrome_updates`, `songs_visible_checks` and `songs_supplementary_checks`. These distinguish drawing from configuring or rebuilding a collection cell, replacing or resizing a row hierarchy, starting a visible tile's fallback spinner, asking/starting speculative artwork and spending main-thread time on directional look-ahead, issuing a matching preferred height, and scanning scroll chrome. The corresponding `*_ms` fields are aggregate wall times, not per-frame CPU percentiles; nested timings overlap. Use the same counters in both arms of a comparison.
- When presentation misses persist after CPU cost falls, compare consecutive `display-surface-swap` timestamps with consecutive valid `desired-presentation-time` values for those same swaps. Report missing, stale or reordered requests separately, and skip intervals that span a swap row the export dropped. Tracking a slower requested cadence distinguishes it from missing an 8.33 ms request; it does not identify who chose the cadence.
- Split each gesture's intervals at the **logged release** (`scrollViewDidEndDragging`), never at an estimated time, and report contact and coasting p95 separately. On the physical Duo (native XCTest swipes releasing at about 330 pt/s, 2026-11-25), contact lasted about 0.22 s. Its only slow intervals were the first two of every gesture, while the display ramped up from idle. With no app request, UIKit coasting stayed at 120 Hz for about 0.6 s after release. It then dropped to 60 Hz for the remaining 1.3 s while the list still moved, giving 16.67 ms coasting p95 and 53–55% of intervals over budget. Every frame was on time against its requested presentation, so cutting CPU cannot move this tail.
- A probe that kept an empty `CADisplayLink` requesting 80–120 Hz (preferred 120) from release until deceleration ended held coasting at 113–117 presented frames per second. Coasting p95 fell to 8.34 ms, with 1.0% (Leaderboards) and 2.5% (Compete) of intervals over budget. Main-thread CPU per gesture didn't change measurably. GPU, render-server and display power weren't measured; weigh them before shipping.

### Attributing work to code

- **CPU:** run an optimized build with debug symbols. Attach Time Profiler to the **app PID**, not the Simulator window or every host process. Mark the navigation, reveal and scroll intervals with Points of Interest. Keep the linked binary and matching-UUID dSYM. Use the trace table of contents to verify the target and available schemas before exporting:

  ```sh
  xcrun xctrace export --input "$trace" --toc
  xcrun xctrace export --input "$trace" --xpath '/trace-toc/run/data/table[@schema="time-profile"]' --output cpu.xml
  xcrun xctrace export --input "$trace" --xpath '/trace-toc/run/data/table[@schema="os-signpost" and @target-pid="SINGLE"]' --output phases.xml
  ```

- Rank **self CPU** from the running sample's leaf and **inclusive CPU** from stacks containing the function. Run `python3 tools/apple_perf.py profile-window cpu.xml --pid PID --start-ns BEGIN --end-ns END --main-only`, using trace-relative signpost times from the same run. The command sums sample weights, counts a recursive symbol once per stack for inclusive totals and excludes other processes, threads and phases. Omit `--main-only` for all app threads. Inclusive totals overlap; neither time nor sample count is an invocation count. The older `--top` report counts *samples* and its app-only mode attributes a sample to the first app frame, not necessarily the leaf.
- **Frequency:** count actual operations (e.g. a snapshot applied, cell configured, or bitmap drawn) and record one aggregate per action. Distinguish calls attempted from work performed after a no-op guard. Divide by opens, committed scroll distance, or number of cells as appropriate. An interval around a function measures elapsed time, including callees and waits, not its self CPU. Validate an instrumented baseline against a low-overhead run; a signpost on every display callback can change the workload.
- For a simulator that won't export a usable Time Profiler table, a short, separate `sample APP_PID 10 1 -file stacks.txt` capture can identify callers. Use the PID returned by launching the fixture app on the owned simulator; verify the sample header names that executable and simulator container. The sampler includes waiting threads. Use it for call paths, not CPU percentages or invocation counts. For exact inclusive CPU in synchronous main-thread scopes, difference `CLOCK_THREAD_CPUTIME_ID` at entry and exit; do not span an `await`. Report each scope separately, including counts and cost per call.
- **GPU/compositor:** UIKit classes submit layers, not individually labeled GPU command buffers. Correlate app phases with Core Animation commits, render-server frame lifetimes, presentation intervals and hitch types; change one layer effect at a time in diagnostic builds. GPU/Metal counters, where supported for the target, describe GPU work, not “GPU milliseconds in this Swift function.” Host GPU utilization in a simulator is shared with the Mac; neither it nor elapsed render duration is per-component GPU time.

### Definitions

| Term | Meaning |
|---|---|
| **first content** | Milliseconds from the process's start (`kern.proc.pid` start time) to the first display frame on which the key window's front vertical scroll view shows content: at least three rows for a list or collection view, content taller than 300 pt for any other scroll view. Spinners and placeholders do not count. A page may call `FirstContentProbe.markFirstContent()` to declare it itself; the earlier of the two wins. `-1` = never seen (a placeholder page has no scroll view) |
| **launch code ms** | Process start to `startIfRequested` (pre-main, runtime and `App.init`/app-delegate time; a floor shared by both apps) |
| **push / pop first** | Milliseconds from the call to the first display frame on which the stack has changed and the new top page's view is in the window |
| **push / pop settled** | Milliseconds until the stack's transition coordinator is gone (animation finished) |
| **cold first** | The first cycle's first-frame time; the percentiles use the remaining cycles |
| **main p95 / turns >8 ms** | A run-loop turn is one wake-to-sleep of the main run loop; over 8 ms of main-thread CPU in a turn flags a risk to the 120 Hz budget, not proof of a missed presentation |

## Surfaces

`tools/uikit-perf-surfaces.txt` (`Name|ENV=value …`): Songs (long list), Song Detail, Song Leaderboard, Leaderboards, Full Rankings, Player Profile, Statistics, Rivals, Suggestions, Settings, Shop, Global Search, plus `[nav]` scenarios (push Leaderboards, Shop, Full Rankings, Player Profile, a Settings topic). Data are the fixtures (`fixture-pulse`, `fixture-player-1`, a 108-song padded catalogue, 1,200-account rankings). `--live` uses the keyless public service for read-only GETs the allowlist permits ([service-safety](../../platforms/service-safety.md)); never anything it blocks. A page the UIKit port has not built yet is a placeholder: its row reads `no scroll view: …` (n = 0), which is a gap, not a pass.

## Commands

```bash
# Full A/B, one family at a time (each takes the simulator lock and a devcap slot; builds under the build lock)
python3 tools/uikit_perf.py --swiftui-reference "$SWIFTUI_CHECKOUT" --family iphone --rounds 3 --label iphone-final
python3 tools/uikit_perf.py --swiftui-reference "$SWIFTUI_CHECKOUT" --family ipad   --rounds 3 --label ipad-final
python3 tools/uikit_perf.py --swiftui-reference "$SWIFTUI_CHECKOUT" --family duo    --rounds 3 --label duo-final

# A subset, one app, without rebuilding
python3 tools/uikit_perf.py --family iphone --only "Songs (long list),Settings" --apps uikit --rounds 1 --no-build

# Re-print the tables of a finished run
python3 tools/uikit_perf.py --report apple/build/perf/<label>
python3 tools/uikit_perf_report.py apple/build/perf/<label> --csv apple/build/perf/<label>/report.csv
```

Results: `apple/build/perf/<label>/` (`r<round>-<app>-<surface>.tsv` from the app, `….samples.tsv` from the sampler, `report.md`). Do not run it while other simulator work is active on the Mac: GPU and CPU numbers share the host. The `duo` family needs the iPhone Duo simulator in the pose you want measured (`tools/ios_sim.py pose`).

The automated Profile scroll doesn't press the chart's arrows. For a separate Debug
measurement, run `UKProfileJourneyTests/testMeasureRankHistoryArrowDraws` with
`TEST_RUNNER_FST_FIXTURE_URL` pointing to the loopback service and
`TEST_RUNNER_FST_PERF_PROFILE_PAGER_FILE` set to an absolute output-file path.
It samples five native Back/Forward pairs in each mode (one entry and one page)
after revealing the chart. Turn off system Reduce Motion for this selector.
It measures the button handler to the first changed and first fully settled
plot draw, not XCTest overhead or physical display scanout.

## Reading the tables

Medians over rounds (`n` = runs behind the cell; a scroll cell has two runs per round).

- **Scroll and idle:** `fps`/`dropped frames`/`hitch ms/s` are the display link (the simulator's 60 Hz); `main p95 ms`, `turns >8 ms`, `main CPU ms` and `process CPU ms` are the stable signals (CPU instructions do not move with other work on the Mac). Subtract the **idle** row from the **scroll** row of the same app for the cost of scrolling. `render server CPU ms` is `backboardd` compositing the layer tree; `Mac GPU %` is the host GPU during the window; `memory MB`/`peak MB` are `phys_footprint`.
- **Cold launch:** `first content ms` (lower is better) with the CPU, instructions and memory the process had used at the end of the settle time.
- **Navigation:** first-frame and settled percentiles in ms, and the main thread's turn costs while pushing/popping.

- **Compare material or backdrop cost at idle, never while scrolling.** While a list scrolls, the simulator's render server costs about the same for every presented frame whatever is in it: Full Rankings scrolled at 433 ms/s with moving artwork and blurred cards, 428 with still artwork, 438 with no backdrop and 448 with opaque cards and no artwork. With nothing touched and the backdrop moving, every arm presents the same frames, so the difference is the layer tree: the same page idled at 332 ms/s as shipped, 226 with every card blur off and 248 with the board's rows on one material instead of one each (Mac GPU 34%, 24%, 27%). Idle is also how many frames a page makes the system composite for nothing: 0 with still artwork, and 166–192 ms/s on Rankings with no artwork at all (marquee text). Absolute render time still needs a device's `render-duration`.
- **Count live blurs with a layer census.** Attach `lldb` to the simulator app and walk the window's layer tree, counting `UICABackdropLayer` (one per `UIVisualEffectView` blur, each with its own corner mask) and `CABackdropLayer` (system Liquid Glass chrome). Folded Duo cover, 2026-11-25: Full Rankings 17 + 10 of 610 layers (12 are the visible board rows), the selected profile 26 + 7 of 1,040, Songs 9 + 13 of 445. The driver and its report are kept locally in `apple/build/perf/render-levers/` with the Debug experiment patch they use.

`render server CPU ms` comes from `ps` TIME deltas of `backboardd` (coarse, often 0 for an idle run) and `Mac GPU %` is blank when `ioreg` returned no reading in the window; compare scroll minus idle over several rounds, not single cells. A difference smaller than the spread between rounds is noise; rerun with more rounds before reading it. The simulator's frame rate says little; trust CPU, turns over 8 ms, render-server CPU and memory first.

## Pure-logic tests

`apple/Tests/FestivalUITests/PerfProbeTests.swift` (report math, percentiles, `HitchTally`, config parsing, result lines and the synthetic Debug layer-tree census) and `tools/tests/test_uikit_perf.py` (surfaces file, run plan, launch environment, sampler and report parsing, table rendering).

## Last measured

| Date | Family | Scope | Result |
|---|---|---|---|
| 2026-10-31 | iPhone (FST iOS 26.5 iPhone 17 Pro) | Smoke: Songs (long list) and Settings, 1 round, fixtures, optimized probe builds. UIKit pages are still placeholders (no scroll view, first content -1); the idle rows and launch CPU/memory are the empty shell's | Pipeline proven end to end. SwiftUI Songs scroll: 52 fps, 59 dropped frames, main p95 21 ms, 170 turns over 8 ms, 4.3 s main CPU per 16 s of scrolling, first content 2.8 s; SwiftUI Settings scroll: main p95 2.1 ms, 0 turns over 8 ms; SwiftUI idle main CPU 100-106 ms vs UIKit shell 50-60 ms |
| 2026-11-25 | Duo (FST Parity iPhone Duo UIKit, iOS 27.3, folded cover) | Render-cost ablation, fixtures, optimized probe, two rounds: Full Rankings, selected profile, Songs with moving artwork, still artwork, no backdrop, opaque cards; then Full Rankings with card blurs off and with one material per board | Scrolling does not separate the arms (above). Idle Full Rankings render-server CPU 332 → 248 ms/s with one board material, → 226 with no card blur. One round ran after the Mac slept mid-matrix with another project compiling; the idle comparison is from the clean rerun |
| 2026-11-25 | Duo (same simulator, folded cover) | Backdrop experiments at idle, two rounds, Debug patch `apple/build/perf/render-levers/backdrop-experiments.patch`: dim baked into the cover bitmap; backdrop at 20 and 15 fps | Selected profile (no marquee) idle render-server CPU 176 ms/s → 175 baked, → 98 at 20 fps, → 91 at 15 fps. Full Rankings 375 → 385 baked, → 342 at 20 fps, → 324 at 15 fps: its marquee text presents frames whatever the backdrop does. Baking the dim is not worth shipping on this evidence; frames presented at idle are the lever |
| 2026-11-25 | Duo (same simulator, unfolded inner display, Leaderboards + Full Rankings split and the selected profile) | Idle and layer census, two rounds, Debug patch `apple/build/perf/render-levers/frost-mirror-experiment.patch`: card blurs off, and each card showing a window-sized mirror of the backdrop with covers blurred once (public API only) | The split is 2,815 layers with 29 app blurs and 13 system backdrops; the profile 1,034 with 26 and 7. Idle render-server CPU, Rankings: 380 ms/s as shipped, 330 with card blurs off, 361 with the mirror; profile: 198, 175, 194. This mirror recovers under half of what removing the blurs does: every card hosts and round-clips its own window-sized layer tree. Telegram gets the effect with one private `_UIPortalView` per bubble; its earlier public form was one image layer per bubble positioned by `contentsRect` |
| 2026-11-26 | Duo (same simulator, unfolded inner display) | Layer tree by owner (`tree_report.py`), then idle and scroll, four rounds, Debug patch `apple/build/perf/render-levers/frost-rect-and-overview-experiment.patch`: one contents-only image layer per card showing the cover blurred and dimmed once, positioned by an animated `contentsRect`; and the Leaderboards overview limited to its first two cards | In the Leaderboards + Full Rankings split, `UKLeaderboardsViewController` owns 2,199 of 2,699 layers: its plain scroll view builds all twelve boards (132 `UKRankingRowView`s, twelve blurred group cards) with about one in view; the recycling board owns 299, the selected profile's scroll view 814 of 1,008. Idle render-server CPU, Rankings split: 404 ms/s as shipped, 355 card blurs off, 342 image-layer cards, 322 overview limited, 244 both. Profile: 189, 155, 178. While scrolling, image-layer cards cut render-server CPU 436 → 372 (Rankings) and 360 → 218 (profile), but this prototype re-adds every card's animation on each scroll frame: app CPU 94 → 166 and 62 → 157 ms/s. The blur-off arm keeps the card's rounded clipping container; the image-layer arm does not |
| 2026-11-26 | Duo (physical, unfolded inner display, 951 × 669 pt, live service) | Card material A/B, signed optimized probe of the baked-card prototype (`1d2c0f43f`, not merged), two rounds, idle plus two 8 s programmatic scrolls at 900 pt/s per launch, frame lifetimes; kit `apple/build/perf/baked-device/` | Frames over 8.33 ms in the render server while scrolling the Rankings split: 27–33% shipped, 14–24% baked, 1–8% card blur off; Profile 19–23%, 14–20%, 7–14%. About 225 `GPU Rendering` hitches per Rankings arm in all three. Baked Profile scrolling costs 1,784–1,956 ms of main-thread CPU per 8 s window against 728–843 shipped. Every arm presented 115–120 frames/s, so the run ranks render cost and does not reproduce the reported stutter ([details](../../../DUO_REGRESSIONS.md#card-material-ab-on-the-physical-duo-2026-11-26)) |
| 2026-10-31 | iPhone | Smoke navigation: push Leaderboards from Songs, 6 cycles, 1 round | Both apps push and pop through the shared hooks. First frame p50: SwiftUI 203 ms push / 234 ms pop, UIKit 22 / 24 ms (the port's page is still a placeholder); settled 684 vs 500 ms |
