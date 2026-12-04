# UIKit port performance

> **What:** how the SwiftUI app and its UIKit port are measured A/B on simulators (frame rate, hitches, main-thread cost, CPU, GPU, memory, cold launch, navigation), how to run it, how to read the tables and the last measured numbers. **Read when:** running `tools/uikit_perf.py` or judging a port change's cost.

The method is the one Fenton-HASS-Native used for its UIKit port (owner request, 2026-10-31), rebuilt for FST. Both apps run the same session, loaders, routes and fixtures, so a difference between the rows of one table is the cost of the view layer.

## Method

Per surface, per round, per app (the app order alternates each round so neither always runs first):

1. **Fresh install** (`simctl uninstall` then `install`), so no cache, stored profile or setting is carried over.
2. **Launch** with `SIMCTL_CHILD_` environment that opens the surface (`FST_DEBUG_TAB`, `FST_DEBUG_ROUTE`, `FST_DEBUG_PROFILE`, `FST_DEBUG_SONG` … from `tools/uikit-perf-surfaces.txt`), points the app at the fixture service (`FST_API_BASE_URL`, `tools/mock_service.py --large-catalogue --large-rankings`, started and stopped by the tool) and asks the app to measure itself (`FST_PERF_AUTORUN=<settle s>`).
3. **In-app autorun** ([`Diagnostics/ScrollCostAutorun.swift`](../../../apple/Sources/FestivalUI/Diagnostics/ScrollCostAutorun.swift)): after the settle time it writes the *launch* line, then **8 s idle** and **two 8 s scrolls at 900 pt/s**. The scroll is a `CADisplayLink` setting the front scroll view's content offset each frame (`ScrollCostDriver`, up and down, back to the resting top inset every pass so a large title collapses and expands), so no XCUITest swipe or accessibility snapshot is in the number. The code finds the scroll view in the key window and needs no SwiftUI view or UIKit controller, so the same code measures both apps; `FestivalMobileApp.init` starts it for the SwiftUI app and `UKApp.didFinishLaunching` for the port.

For a cold/flick continuation probe, `--cold-scroll` waits for first visible content and starts the first scroll without an idle window; `--speed` sets committed travel and `--probe-continuation` admits the same `remainingHeight` callbacks as a native touch gesture. Keep a warmed reverse pass separate. These modes exercise work; they are not substitutes for native touch/deceleration evidence.
4. **Probes** over each run: `FramePacer` (display-link frames per second, dropped frames, hitch ms per second, `phys_footprint` now and peak) and `MainThreadCostMeter` (main-thread CPU, process CPU, run-loop turns over 4/8/16 ms, worst and p95 turn; `ProcessCPU` reads `proc_pid_rusage`).
5. **Host sampler** (`tools/perf_sampler.py`, 4 Hz): the simulator's own cumulative GPU time (the Mac keeps a GPU-time total per process in `ioreg -c AGXDeviceUserClient`; each simulator draws through its own `SimRenderServer` and `SimMetalHost` processes, matched to the simulator by start time), the whole Mac GPU's utilisation (IOAccelerator), the simulator render server's (`backboardd`) cumulative CPU, and the app process's CPU and RSS. The report matches the samples to each run's `t0`/`t1` wall-clock window.
6. **Navigation scenarios** (`[nav]` section, `FST_PERF_NAV=<route tokens separated by ;>`): instead of scrolling, the app pushes the route and pops it `FST_PERF_NAV_CYCLES` (default 6) times through hooks each root registers (`PerfNavigationHooks`: the SwiftUI root's `paths`, the port's `UKNavigating`), watching the front `UINavigationController` (a `NavigationStack` is one) with the same rule in both apps.

- **Layer census:** `FST_PERF_LAYER_CENSUS=1` or `uikit_perf.py --layer-census` walks the key window's layer tree once at the end of the idle window and once at the end of each scroll window. It is Debug-only and compiled out of Release; the off path does no traversal. The numeric `FSTPERF` fields are `layers_total`, `layers_visible`, `layers_masked`, `masked_area_pt2`, `layers_rasterized`, `layers_group_opacity`, `layers_shadow_no_path`, `layers_animating`, `rim_masks` and `rim_masked_area_pt2`. Masks count as layer-tree nodes; masked area is the masked layer's local bounds in points squared. The rim fields isolate the `UKRimView` subtree so a card-rim mask change is measurable without changing the rim. `uikit_perf_report.py` carries every field into the scroll table.
- **Paint census:** the same switch appends `paint_*` fields from `PaintCensus`: blended and opaque on-screen area by kind (`effect`, `artwork`, `card`, `rim`, `text`, `image`, `other`) in hundredths of the window's area, views hosting a system effect and their area, layers that re-sample what is behind them (`paint_backdrop_*`, class name contains `Backdrop`), filtered layers and rounded clips of several sublayers. `FST_PERF_PAINT_DUMP=<path>` also appends one line per system-effect layer (class, on-screen frame, share of the window, owning views) at each census. A simulator cannot report GPU load; this reports the fill work that causes it, so rank suspects with it and confirm on a device. It reads the model tree: transforms other than translation are ignored and a layer under an opaque sibling still counts. Measured 2026-11-27 on the iPad and Duo simulators: every page carries 4.0 screens of blended artwork backdrop (two slots, each an image and a 70% black dim layer), 0.6–0.9 screens of card fill and the same again in masked rim, and while scrolling 0.6–1.2 screens under live-sampled system effects.

Measure with **optimized code**: `uikit_perf.py` builds `FestivalMobile` as `Release` with `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG`. The current checkout builds UIKit; the `--swiftui-reference` checkout must have a clean `apple/` tree at `e9d633cd302dbd8bec32f3fd2f13f56b51907f5d`. Each build has its own probe DerivedData; the two apps have the same bundle ID and install sequentially. Without a reference the tool measures UIKit only. A true Release build ignores `FST_DEBUG_*`/`FST_PERF_*`; never ship a probe.

### Suggestions continuation stress

- For a physical network-overlap run, use an isolated optimized app, synthetic scores and a device-loopback HTTP server. Exercise the normal anonymous WebSocket receive → `/api/publication` recheck path; distinguish an unchanged generation from one that reloads the score index, catalogue and rivals. Do not select a production account or use production as a stress server.
- Verify response completions fall **inside** each Mach-timed motion window. Record counts and bytes by resource family, frontmost controller, visible covers, range, travel and phase-local p99. Keep an idle socket control, first traversal, warmed reversal and ordinary 900 pt/s scroll separate from a 2,500 pt/s stress run. Use the actual Suggestions tab as well as a pushed route where relevant. A connection existing at launch, or a request that completed before the motion, is not overlap evidence.
- Use a separate Time Profiler run to distinguish UI-thread generation, off-main work and collection-cell realization. Elapsed time across an `await` is not main-thread CPU time. A passing standard-speed pair does not qualify fast scrolling, a native finger gesture or a live profile.
- For native continuation tests, record the category count in the installed snapshot when each boundary is claimed, and actual contact, release, travel and settlement. Multiple advancing model generations requested from a single unchanged rendered batch are a failure even if frame p99 passes. Compare visible rows, not all accessibility elements mounted in the first compact batch.
- Select `Suggestions` with `--dense-suggestions`. The fixture uses `fixture-suggestions-dense` (432 scores across 108 generated catalogue songs), varied loopback PNG covers and staggered 0–160 ms arrivals. Run the cold first pass, sustained/continued paging, and reverse pass with the same simulator geometry, profile and artwork bytes.
- Preserve the original arm's four motifs × five delays (20 cache keys) as a control. Add `--distinct-suggestions-art` for the production-shaped 108-key arm; each URL has an independently generated, decodable PNG. `--reverse-every 1.2` forces matched cold reversals while art and an appended page can still be in flight.
- `--suggestions-interrupt filter` applies one live instrument-filter update 32 ms after the first continuation warmup; `--suggestions-interrupt leave` pushes Statistics at the same point. Read `suggestions_warmup_cancellations` and post-interruption card builds, not the destination page's latency, to verify no old work restarts.
- Use `--uikit-costs` only to attribute generation, list snapshot application, card-tree construction and per-scroll visible scans. Validate final CPU/GPU numbers in a no-census/no-counter repeat; the opt-in counters add Debug overhead.
- On a simulator, guest `Time Profiler --device <UDID> --all-processes` may export only a schema if ktrace cannot start, and host attach cannot find the simulator app PID. Record the attempt; use `sample` for app stacks and the probe's thread CPU counters, not a fabricated app Time Profiler result. Host `xctrace --template "Time Profiler" --attach <SimRenderServer PID>` is valid for simulator-render-service CPU attribution. `Metal System Trace`/Core Animation host attachments may fail to finalize or yield no exportable template on this runtime; do not call `iokit_user_client_trap`, host-wide GPU %, elapsed render duration or `sim_gpu_s` per-phone GPU milliseconds. Report `SimRenderServer`/`SimMetalHost` GPU-time deltas only as aggregate simulator-host render work.

### Named-scroll diagnostics (D07/D18 ad hoc use)

- Set a scratch app's bundle identifier on the **app target**, not as a global `xcodebuild PRODUCT_BUNDLE_IDENTIFIER=…` override. The latter also renames SwiftPM resource bundles: UIKit can return `nil` for instrument and star images even though `Assets.car` contains them. Verify distinct bundle identifiers **and a non-nil on-device image lookup** before attributing scroll work. Missing glyphs alter the rendered workload and can add repeated filesystem lookups.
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

### Physical-device 120 Hz A/B

Use the [device perf runbook](device-perf.md) for the physical ProMotion gates, in-app driver commands, A/B rules, accepted candidates and code map. Simulator autoruns below remain attribution and UI-cost probes; they do not qualify physical display cadence.

### Scripted hardware stress

For the **other production-backed pages**, a marked build can observe actual use
without a route driver. Use `tools/live_scroll_observation.py --observe-normal-use
--device UDID --image-uuid UUID --seconds 180 --output REPORT` under the physical
device lease. The tool launches normal FST under Instruments but **does not choose
a destination, search, tap or swipe**. Only paired `NativePageDrag` events from
the expected app container, PID, image and `com.sfenton.fst.page-scroll` subsystem
are graded. Static numeric page codes are mapped to route names; no profile,
song, team, query, URL or page text is recorded. Cancellation, lack of content
proof, missing pairs, fewer than 300 intervals, missing direction reversal and
never-observed routes do not establish qualification. Combine distinct ordinary
sessions offline with `--merge REPORT1 REPORT2 --image-uuid UUID --output TOTAL`.
This never combines intervals across drags, builds or OS versions, and a duplicate
recording or a still-unseen page cannot fill a coverage gap. This is separate
from the fixture matrix and the bounded Suggestions comparison.

- For the physical Pro's 120 Hz **p99** gate, grade the first and second complete moving windows separately. Use the unrounded nearest-rank interval and compare with `1000/120 + 0.05` ms. Count actual presented intervals, late frames and the worst hitch; an opening hitch is not a scroll percentile. Require one signed binary for the whole inventory and a positive loaded-state and fixture receipt on each route. Pages that fit and redirects have no scroll result.
- Exercise both the default Song Detail and the extra [`--dense-song-detail` fixture](../fixtures.md). Check chart and roster counts and actual content range; a short fixture can miss the cost of the same view with every preview filled.
- **Approved Pro service-backed comparison (not a production load test):** perform an ordinary anonymous, allowlisted navigation, verify nonempty native content and real displayed artwork, drain pending reads, then permanently close network admission before simulated scrolling. Verify unchanged admission counters and publication across both windows. Report coverage by route and distinguish already-presented covers, new decodes from downloaded bytes, and CDN transfers. Do not select real identities or drive a production route grid to fill missing cases.
- Regrade exported `journey-motion` receipts offline: `python3 tools/apple_perf.py sealed-scroll CAPTURE --page song-paths --controller UKSongPathsViewController --expect-counter path_reads=1`. Exit 0 means both complete passes met p99, 1 is a measured miss, and 2 means the evidence cannot establish the result. Check the signed target and exercise the comparison build's actual pre-seal admission code without a network before recording. Zero successful search replies is **not** proof that no search was admitted: Songs-scope Search must record zero upstream search admissions and All must record both.
- Drive named scroll views and production navigation handlers in an isolated optimized probe; keep the operator's signed Release and profile untouched. Route all API and artwork reads to device-local synthetic fixtures that fail closed. Leave native fades and artwork motion enabled for the primary run; use a matched still-background run only as a diagnostic control.
- Log the actual pane, scroll range and committed travel. Measure fast reversals separately from repeated split opens/closes, rapid tab switches and immediate post-navigation scrolls. A navigation controller mounting is not proof that loaded content has painted.
- Stamp each action with device `mach_absolute_time()` and convert it using the trace's `time-info` epoch and timebase. Require that every action fits inside the app-targeted recording; compute intervals from frame lifetimes only within each action, never across gaps between actions. Count actions with fewer than two presented frames and report the longest frame-free span separately so sparse output cannot create a false pass. A programmatic scroll driver requesting 120 Hz is not evidence of the panel's cadence under finger input.
- For the scroll autorun use `apple_perf.py frame-lifetimes lifetimes.xml --time-info time-info.xml --window scroll MACH_T0 MACH_T1` with the TSV's `mach_t0` and `mach_t1`. The export's wall `trace-start-time` can truncate the fractional second; subtracting it from `Date` can include the *idle* tail in a scroll score. Keep both complete scroll windows and grade each p95, plus the interval distribution and hitch time. A 16.67 ms p95 with mostly 8.33 ms intervals is not a 60 Hz lock.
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
- **Collection-cell identity ([list-cell-reuse](../../patterns/list-cell-reuse.md)):** small finite lists with expensive heterogeneous rows use `UKIdentityReusePool` to assign a bounded stable identifier; Notifications retains P4's 60 registered slots, final-slot overflow and direct self-sizing path. Large lists keep structural identifiers and adopt `UKBindingKeyed` so an equal render key skips only expensive content work. The action, accessibility proxy and retryable artwork state still refresh. Suggestions' existing per-identity card path uses the shared `UKIdentityLRU` with a 384-entry cap (above its 282 current non-rival category slots) and protects visible/near-visible cards; Board head views get identity host slots, while rows stay structural. Tests cover pool cap/reset/overflow, same-key artwork/actions/accessibility and overflow collisions.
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
python3 tools/uikit_perf.py --family duo --only Suggestions --apps uikit --rounds 3 --dense-suggestions \
  --cold-scroll --probe-continuation --uikit-costs --speed 2500 --seconds 10 --label suggestions-stress
python3 tools/uikit_perf.py --family duo --only Suggestions --apps uikit --rounds 3 --dense-suggestions \
  --distinct-suggestions-art --cold-scroll --probe-continuation --reverse-every 1.2 \
  --uikit-costs --speed 2500 --seconds 10 --label suggestions-distinct-art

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

- **Scroll and idle:** `fps`/`dropped frames`/`hitch ms/s` are the display link (the simulator's 60 Hz); `main p95 ms`, `turns >8 ms`, `main CPU ms` and `process CPU ms` are the stable signals (CPU instructions do not move with other work on the Mac). Subtract the **idle** row from the **scroll** row of the same app for the cost of scrolling. `render server CPU ms` is `backboardd` compositing the layer tree; `sim GPU ms/s` is the GPU time this simulator's render processes used per second of the window (1,000 would be the whole Mac GPU) and `sim GPU ms/frame` the same per display-link frame; `Mac GPU %` is the whole host GPU during the window, other apps included; `memory MB`/`peak MB` are `phys_footprint`.
- **Cold launch:** `first content ms` (lower is better) with the CPU, instructions and memory the process had used at the end of the settle time.
- **Navigation:** first-frame and settled percentiles in ms, and the main thread's turn costs while pushing/popping.

- **Compare rendering cost both at idle and under matched scroll.** Report total `sim GPU ms/s` in each phase before subtracting idle. Stopping artwork can save work in both phases while making *scroll minus idle* larger. `backboardd` CPU and the model tree's blended area are not GPU time; a cheaper layer tree can use less GPU without changing display-link FPS. For effects toggled by periodically walking the tree, use the same binary and a no-change walk as the control. Use frame lifetimes on a physical device for presentation timing.
- **Count live blurs with a layer census.** Attach `lldb` to the simulator app and walk the window's layer tree, counting `UICABackdropLayer` (one per `UIVisualEffectView` blur, each with its own corner mask) and `CABackdropLayer` (system Liquid Glass chrome). Folded Duo cover, 2026-11-25: Full Rankings 17 + 10 of 610 layers (12 are the visible board rows), the selected profile 26 + 7 of 1,040, Songs 9 + 13 of 445. Treat the census as fill-work attribution and confirm cadence on a physical device.

`render server CPU ms` comes from `ps` TIME deltas of `backboardd`; `Mac GPU %` is a host-wide gauge. Prefer `sim GPU ms/s` for relative comparisons, but verify the target UDID's render-process cohort is unambiguous (the sampler matches start times), the cumulative counter does not reset, and valid samples bracket the measurement window. Report windows with missing endpoints rather than treating a clamped endpoint as fully observed. Compare several launches, with the same target, viewport, range and scroll speed. GPU ms per display-link callback is amortized work, not GPU frame latency, panel FPS, power or utilization on a phone.

## Pure-logic tests

`apple/Tests/FestivalUITests/PerfProbeTests.swift` (report math, percentiles, `HitchTally`, config parsing, result lines and the synthetic Debug layer-tree census) and `tools/tests/test_uikit_perf.py` (surfaces file, run plan, launch environment, sampler and report parsing, table rendering).

## Last measured

| Date | Family | Result |
|---|---|---|
| 2026-10-31 | iPhone simulator | The optimized SwiftUI/UIKit autorun and navigation pipelines completed end to end. The original UIKit shell was intentionally a placeholder, so its launch rows were a shell floor, not app parity. |
| 2026-11-26 | Duo simulator and physical device | Blur-off content cards were the strongest render-cost lever; mask-free rim experiments did not qualify, and the simulator's 60 Hz cap cannot prove retail cadence. Physical evidence ranks render cost and row-entry work but did not close D07 or D18. |
