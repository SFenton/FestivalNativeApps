# Physical iPhone Duo regression tracker

Scope: the 22 follow-up reports from the physical iPhone Duo running the locally installed Release build from `115a7c76e`. Fixes belong on local branch `integration/uikit-regressions`. This is separate from the [completed first regression pass](PROGRESS.md#2-priorities-from-operator-2026-09-27-updated-2026-09-28).

**Status:** 20 verified on simulators; D07 and D18 still need matched physical Duo Release traces. Signed Release `72374f899` (`0.1.0`, build `1`) was installed and launched on the physical Duo on 2026-11-25.

**Reported** = owner observed it; not independently confirmed. **In progress** = reproduction or implementation underway. **Committed** = code on the integration branch, but native acceptance still pending. **Verified** = recorded evidence meets acceptance on the stated simulator display or device. **Blocked** = include the exact dependency needed. Record the fix commit and evidence separately; a successful deployment does not verify behavior.

Use real cover and inner display bounds, not a debug width signal. Cover folded portrait and unfolded landscape first; add book pose and filled iPad where a shared layout is affected. Use loopback fixtures for held loads and deterministic UI journeys. Release-device scroll results are separate from simulator runs.

| ID | Report / reproduction | Acceptance | Likely owner | Status | Commit / evidence |
|---|---|---|---|---|---|
| D01 | Songs → scroll across A/B sections: opaque purple headings cover artwork. | Artwork remains visible behind the heading without showing outgoing rows or letters through it. The live pin edge and one accessible header remain; opaque accessibility settings retain contrast. | Songs pinning and shared scroll-edge policy | Verified | `7aea841e1`; folded Duo simulator checked the pin line, one accessible heading and readable text. Replacing the fixture artwork with a flat backdrop changed over half the non-glyph sample at the same heading frame. Reduce Transparency and Increase Contrast independently kept the painted surface opaque. |
| D02 | On several pages, native More contains Notifications or Profile. | Back/Hamburger, then Profile/Notifications, then contextual tools, then navigation tabs, in visual and accessible order. Inspect actual More contents; it never owns account actions. Open each visible action. | Root chrome | Verified | `8c14b7035`; native More on the 678 × 466 pt Duo simulator cover exposed Paths and Quick Links without either account duplicate. Both page actions worked, and the account group was still directly reachable after dismissing them and selecting a different tab. |
| D03 | Scroll Song Detail, Songs, and Compete on the cover and in a split. Song Detail gets a compact soft header; Songs and folded Compete lose their titles. | Expanded headers collapse to one readable compact title with the shared soft edge. Verify top, midway, and return-to-top states, including the trailing pane and accessibility settings. | Page and split chrome | Verified | `b9d015e63`, `e32830f4b`; the 466 × 678 pt cover painted one native Songs and Compete title at the top, after measurable content travel and after returning, at Large and opaque AX5. Song Detail passed the native title-threshold journey. Book Rankings also painted one trailing title before, during and after scroll. |
| D04 | Compete → Lead Rankings: the first rows appear abruptly. | On a held first request, the spinner gives way to a visible board fade, with no immediate flash of settled rows; Reduce Motion follows the shared load rule. | Full Rankings and shared load transition | Verified | `cda510068`; flat Duo footage showed 13 partially painted frames and about 350 ms from first visible row paint to full opacity. With Reduce Motion, the first row went from empty to settled between consecutive captured frames 12 ms apart, with no intermediate paint. |
| D05 | Instrument Rankings: glyph in the native instrument button is small; check the dropdown beside its text too. | The glyph is visibly larger without enlarging the button, compressing adjacent actions, or changing the accessible label/target. Verify the dropdown affordance at AX5. | Shared rankings instrument picker | Verified | `cda510068`; matched Book simulator captures measured the Lead glyph at 16.7→20 pt with the same 38 pt native glass frame. The standard menu painted a 16.7 pt Lead glyph and selection changed to Drums. The native AX5 menu painted the complete Bass option, kept Lead selected until activation, and then updated the picker value and Rankings title to Bass. |
| D06 | Folded Duo → Instrument Rankings → Next: spinner sits off vertical center. | Compare the named visible arc with the usable viewport under a held pagination request. It centers on both axes, including an open split where applicable. | Full Rankings and shared loading placement | Verified | `cda510068`, `e5665c2cd`; held Next on the Duo simulator centered the 48 pt arc at (191, 337) on cover and (650.5, 332.5) in the flat split, above the retained pager. |
| D07 | Scroll Profile on the physical Duo: substantial stutter. | Record baseline and fixed Release scroll traces on equivalent content and gestures; demonstrate reduced scroll hitches, with the same card layout and reachability. Hinge-motion evidence does not count. | Profile; reuse the grid/cell lifecycle only if the trace implicates it | Blocked | `055d58aa0`, `e394235e4`; matched optimized simulator runs on `fst.player.available` (951 × 669 pt, ~6,880 pt travel) reduced idle main-thread CPU from 7,705 to 35 ms over 7.71 s and scroll CPU from ~7,700 to ~604 ms per pass. Scroll p95 main-thread turn fell from 4.67–4.84 to 1.32–1.39 ms; both recorded 59.9 fps and no missed callbacks. Focused hosted tests passed. Still needs matched physical Release traces. |
| D08 | Profile: Quick Links appears ahead of the account chrome. | Quick Links follows the account group on Profile and when reused on other pages. Opening, selecting, and closing it does not hide either account action. | Root chrome and Quick Links | Verified | `b9d015e63`; the flat Duo simulator checked native Back above both account actions and Quick Links below both. Selecting Lead Rank History returned to the same page, and the history chart remained operable. |
| D09 | Unfolded landscape → Compete → View Full Leaderboard: scrolling loses the right-pane title; hamburger appears beside Quick Links/instrument picker. | The trailing board keeps a compact title and soft edge. The trailing pane has only its own tools and correct Back; any shell drawer belongs to the shell, not to the board's tool group. | Split and root chrome | Verified | `b9d015e63`, `8c14b7035`, `e32830f4b`; the Book simulator verified a single painted trailing Rankings title after scroll and return. Flat Compete kept that title in the actual trailing pane after scrolling under both motion settings. The drawer did not appear alongside its tools, and Back closed the split and restored the Compete action. |
| D10 | Standalone Rivals on Duo landscape: no multi-column layout/reflow. | The page uses the shared adaptive card layout, avoids active hinges, and reflows in both directions. AX5 preserves a readable order and avoids clipping. | Rivals hub and shared adaptive grid | Verified | `fb6320152`, `8c14b7035`; flat → Book → flat at AX5 passed on the 951 × 669 pt Duo simulator. The shared page layout re-runs even when the active hinge changes without resizing the window. |
| D11 | Find Rival modal: opaque purple surfaces, oversized icons, and poor visual hierarchy. | Use the shared native search-sheet structure/material and readable icon and text sizes. Exercise query, empty, results, failure/retry, selection, dismissal, and AX5. | Find Rival and shared search-sheet controls | Verified | `5930c1985` and the full-width result follow-up; the folded Duo simulator passed focus, held loading/cancellation, failure and Retry, empty, result selection and system rail Close. At AX5 the journey reached Retry and results above the keyboard, read the painted full name, dismissed the keyboard and passed the scoped app accessibility audit. |
| D12 | Find Rival chrome uses the global Search glyph. | Use a distinct people/rival affordance; keep a visible, 44 pt, independently labeled action. | Rivals tool | Verified | `fb6320152`; Duo simulator exposed a separate Find Rival button with a painted person/question-mark glyph beside the system Search magnifier. A tap 20 pt from its center opened the named search field, outside the visible 38 pt glass. |
| D13 | Rivals shows loading spinners in individual cards rather than a page spinner. | Held initial reads show one centered page loader, with no card spinners. Preserve scoped failure/retry and independent public-read policy. | Rivals and shared load gate | Verified | `fb6320152`, `e5665c2cd`, `d4cb0e1d3`; held initial and scoped Retry reads on the Duo simulator showed one named page spinner, no early cards or links, and no interactive cards behind the retry spinner. The fixture recorded exactly one new Lead song-rivals read and no unrelated reads. |
| D14 | On unfolded Duo, the system rail doesn't receive the same translucent background panel as the main area. | Rail and page share the intended backdrop over the same artwork without a naked or double-tinted seam. Verify on an artwork page, across split changes, and with opaque accessibility settings. | Shell backdrop and shared surface materials | Verified | `9b18eb89b`, `6d8489607`; the 951 × 669 pt flat Duo simulator passed moving-artwork pixel comparisons across the Rivals split and the separate opaque backing test. Opening the split neither rebuilt the backdrop nor restarted the carousel. |
| D15 | Standalone Rivals should show Song Rivals and Leaderboard Rivals sections like Compete. | Both groups use shared section headings and expose all eligible cards in reading and Quick Links order. Don't change data eligibility or introduce new service reads. | Rivals hub grouping and shared rail publication | Verified | `fb6320152`, `d4cb0e1d3`; the folded Duo simulator confirmed heading and menu order, and the Leaderboard Rivals entry jumped to its heading. Retaining the bar items but republishing the changed native group made the previously installed but unpainted action reachable. |
| D16 | Leaderboards → Instrument Rankings: the leading overview still shows multiple columns when split on unfolded Duo; check iPad. | The leading list reflows to one readable column in the split and restores its standalone layout when closed. Check full and book poses and filled iPad, including AX5. | Leaderboards overview and shared split geometry | Verified | `998e2c1ec`, `020681423`, `43938588c`; the flat and Book Duo simulator passed 2→1→2 at Large and 1→1→1 at AX5. Filled iPad passed AX5 and, after measuring the page's current width, restored two columns at Large. Journeys checked selection, reading order, hit regions and the restored Quick Links jump. |
| D17 | Leaderboards: header uses translucent frost instead of a soft edge. | Leaderboards uses the same soft scroll-edge policy as other pages, with the shared accessibility fallback, not feature-local frost. | Page chrome | Verified | `998e2c1ec`; flat and Book Duo simulator captures show the native soft edge at Large and the defined cutoff at AX5 with Reduce Transparency, with the compact title readable in both. No page-local frosted material is installed. |
| D18 | Scroll Instrument Rankings in the trailing pane from Leaderboards and Compete: stutter. | Compare baseline/fixed Release scroll traces on matching ranked fixtures and gestures under both entrances. Reduce hitches without losing row selection, pagination, or AX order. | Shared board scrolling and layout | Blocked | `055d58aa0`; the 517 × 669 pt trailing scroller moved about 6,800 pt per pass from each entrance at 59.9 fps with zero missed display-link callbacks. No simulator repro; needs matched physical Release traces. |
| D19 | Leaderboards → Instrument Ranking: Back chevron in the header; header appears not to extend across the split. | Match the shared split header/rail geometry used by Compete and distinguish split-close Back from navigation-depth Back. No duplicate or inappropriately scoped Back; closure still works at the display edge. | Split and root chrome | Verified | `b9d015e63`, `8c14b7035`, `e32830f4b`; Book split-close Back activated off-center, restored the overview and brought back the drawer. The painted title belonged to the trailing pane at the top and after scroll. The flat Duo Compete journey passed nested Rivals depth-Back through to the preserved leading pane. |
| D20 | Instrument Rankings → change instrument: spinner is vertically off-center. | Verify the named visible arc against the usable viewport during a held change on cover and split, independently of pagination. | Full Rankings and shared loading placement | Verified | `cda510068`, `e5665c2cd`; held Drums on the Duo simulator centered the 48 pt arc at (191, 363) on cover and (650.5, 358.5) in the flat split; the new board restored its pager on release. |
| D21 | Open Leaderboards → Instrument Ranking, then switch to Songs: the whole app appears to reflow. | Switching tabs replaces page content without moving the shell, rail, or other stable chrome. Preserve Songs' own state and avoid changing existing tab reset behavior. | Split/tab ownership and shell layout | Verified | `b9d015e63`; the flat Duo simulator retained the Rankings split on return and matched settled tab frames within 1 pt. Across 42 recorded switch frames, the Profile and Search glyphs moved less than 0.04 pt. The Settings glyph moved up to 5.64 pt with UIKit's selection animation, then returned to the same center; the shell did not reflow. |
| D22 | Songs: Sort and Filter look joined to the Filter Songs field instead of being separate glass buttons. | Use two standalone 44 pt glass buttons with a visible gap from the field and each other. Independently show clear glass with white content when inactive and blue glass with white content when active. Check cover, inner, filled iPad, and opaque accessibility settings. | Songs tools and shared glass chrome | Verified | `7fd33d3a6`, `db8e009b2`, `97d70887f`, `88270e83e`; the Duo simulator passed cover inactive/active paint and reset, flat inner labels and opaque Book AX5. The filled 1210 × 834 pt iPad simulator passed Large and opaque AX5 with separate targets, painted query and native Clear, and a scoped accessibility audit. The keyboard journey passed both Quick Links shortcuts; it did not verify Full Keyboard Access traversal. The Duo Book AX5 and heading-paint smoke passed after the iPad change. |

## Unfolded Rivals rail: pre-fix simulator evidence

On the 951 × 669 pt unfolded simulator, opening Rival Detail adds **View Profile**
and moves **Quick Links** down one 52 pt slot. Song Detail → Lead is a useful
control, not an insertion test: Shop, Paths and Quick Links keep their IDs and
positions. The bell is a shared account action on both routes.

In the recorded Rivals baseline, the outgoing Quick Links dimmed at its old
location. On the very next captured frame it was at the new location and View
Profile already had its settled glyph contrast. This repeated on **all four
opens**, measured independently of the bell. The time between those two
frames was **5.0, 6.7, 10.0 and 11.7 ms** respectively. On Back, the recording
left **138.3, 131.7, 220.0 and 216.7 ms** between the two states; it cannot tell
us how the controls returned.

The [per-frame measurements](apple/build/perf/duo-reflow-20261201/rail-glyph-analysis/rivals-context-frames.csv)
use the settled accessibility bounds and a glyph template, not whole-rail
pixel differences. The [matcher](apple/build/perf/duo-reflow-20261201/rail-glyph-analysis/context-actions.swift)
also found a half-contrast glyph placed midway as a positive control. No
recorded open showed a recognizable Quick Links glyph between the two slots.
This establishes an abrupt visible handoff in this route's baseline, not the
absence of every animation or a result for the pending fix. For candidate
acceptance, measure the contextual actions themselves in both directions;
neither bell blur nor pane opacity is a substitute.

The combined candidate is `integration/duo-simulator-candidate` at `9ff19193e`.
It installs the native contextual items during the pane animation, keeps one
Back owner through interruptions and releases the outgoing controller at
settlement. An ordinary iPhone 18 Pro simulator verified the native item group
held View Profile and Quick Links during Open, and only Quick Links during Back.
It also restored two independently scrolled boards after an offset clamp.
[Hosted verdicts](apple/build/perf/duo-reflow-20261201/combined-hosted/tests.tsv)
do not measure the system-rendered vertical bar on a Duo. Keep the candidate off
the integration branch until the real Duo journeys and synchronized glyph
captures can run.

## Inner-display fold: vertical motion and reading position

The [real hinge recording](apple/build/perf/duo-reflow-20261201/reflow-gif/duo-reflow.gif)
at `9ff19193e` reproduced two different problems. Songs kept the same two
columns, but replacing the entire collection layout moved a 64 pt card about
121 pt upward before returning it to its original Y. In a separate stack
reproduction, Compete's content briefly measured 113 pt rather than 5,227 pt;
UIKit clamped the offset from 162 pt to the top (-82 pt). A settled snapshot
alone misses the Songs motion; a test that starts at the top misses the stack
regression. Both require a real scrolled, same-scene flat → book → flat journey.

The [baseline recordings and per-frame measurements](apple/build/perf/duo-global-axis-20261201/before/)
cover populated native pages, split panes, a sheet, largest text and Reduce Motion
on the 951 × 669 pt Duo simulator. Three independent accessibility-frame
checks failed on the original candidate: Compete, Player Profile and Song
Detail each returned **244.33 pt** away from the original reading position.
Smooth horizontal motion, actual content wrapping, and final reading position
must be checked separately. No production service or physical device is part
of these comparisons.

**Fix and native results (`integration/duo-simulator-candidate`, `61871237e`).**
Songs, Shop, Suggestions and wide boards now refit the installed collection
layout rather than swapping away its vertical measurements. The stack grids
used by Profile, Statistics, Compete, Rivals and Song Detail retain their row
containers and constraints when only the column widths change. Split panes
resize without publishing navigation; the full-screen Paths viewer follows the
current reserved region. Genuine text wrapping, topology changes and end clamps
still use native layout. With Reduce Motion, no extra glide is added.

Across [24 fixture page and mode configurations, both directions](apple/build/perf/duo-global-axis-20261201/motion-matrix.tsv),
no sampled retained top edge went outside its two settled Y positions. The
independently measured Songs card stayed at **Y = 363 pt** while changing width;
previously it reached **242 pt**. Compete, Profile, Song Detail and Statistics
each went from **244.33 pt to 0 pt** of round-trip reading-position drift. The
scrolled Leaderboards/Rankings, Song Detail/Duos and Rivals/detail splits also
returned to their original widths and reading positions. These are measurements
of the named targets, **not** an FPS result or a claim about unsampled frames.
The [capture receipt](apple/build/perf/duo-global-axis-20261201/complete/receipt.json)
records all 24 configurations from the same product revision. For unchanged
pane arrangements, both painted edges stayed within 1 pt of the interval
between their endpoints. Edges moving at least 8 pt showed at least two
intermediate positions; with app Reduce Motion enabled they had none.
Paths switching from Text to Side by Side changes the arrangement and is not
a horizontal-glide test; the already-paired Paths recording is. Raw evidence
and GIFs are local ignored artifacts.

Recordings: [matched before/after](apple/build/perf/duo-global-axis-20261201/gifs/before-after.gif)
· [four pages](apple/build/perf/duo-global-axis-20261201/gifs/pages.gif)
· [three split views and Paths](apple/build/perf/duo-global-axis-20261201/gifs/splits.gif).

## Physical Duo performance

### Suggestions: manual production scroll on the cover

December 1, physical iPhone Duo, iOS 27.3, 466 × 678 pt cover portrait. The
operator used their existing profile and manually scrolled the **installed
Release** `d1ceedfcc` with the normal production backend. The probe did not
select an account, send a service request, change settings, or drive gestures.
This measures the build **before** the Suggestions header correction.

The app's Instruments frame lifetimes, not the simultaneously recorded video
frame rate, give the presentation intervals. Ten input bursts had corroborating
moving Suggestions rows on screen. From the first fresh input timestamp through
the last plus up to 400 ms of early coast, average cadence was **100–109 fps**.
One of ten windows met the **8.38 ms** p95 budget; none met p99. Per-window
p99 was **16.67–66.67 ms**. There were 42 late intervals among 524. Each short
window had 47–76 intervals, so nearest-rank p99 is its worst interval. These
are input-correlated windows, not instrumented touch-down/release boundaries.

Local video analysis tracked at least three agreeing lines at 125 ms intervals.
Across the 86 confirmed moving samples (absolute speed ≥30 pt/s), median row
speed was **560 pt/s**, and the fastest sampled interval was **3,717 pt/s**.
This is on-screen content speed, not finger speed. Exclude navigation and
idle; do not infer a network or GPU cause from coincident slow frames.

[Per-burst measurements and method](apple/build/deploy/duo-suggestions-header-20261201/live-launch/report.json)
· [cadence chart](apple/build/deploy/duo-suggestions-header-20261201/live-scroll.html).

Initial device comparison: iOS 27.3, unfolded landscape (951 × 669 pt), optimized probe builds of the reported Release revision `115a7c76e` and follow-up `72374f899`. Both used the same device-local synthetic fixtures. The separate probe app froze background and marquee animation, settled for 12 s, then recorded one idle window and two near-8 s scroll passes at a requested 900 pt/s per build and surface. A pair required the same scroller, viewport and content range, with committed travel speed within 2% and total travel within 5%. These are in-app display-link and CPU counters, not shipping Release swipe traces or display scanout measurements.

| Surface | Main-thread scroll CPU (ms/s) | Main-thread turn p95 (ms) | Display-link hitch time (ms/s) |
|---|---:|---:|---:|
| Profile | 211.3 → 170.2 | 2.56 → 2.13 | 6.04 → 8.04 |
| Lead Rankings from Leaderboards | 175.7 → 166.8 | 5.39 → 5.61 | 2.55 → 1.05 |
| Lead Rankings from Compete | 180.7 → 165.6 | 5.56 → 5.67 | 2.02 → 1.55 |

- **D07:** Profile `fst.player.available` had the same 2,838 pt scroll range and 7,056–7,362 pt of committed travel per pass. Idle CPU was already low on hardware (14.5 → 13.5 ms/s); the simulator's feedback loop did not reproduce in this pair. Scroll CPU fell 19%, but the current build missed 4 and 11 callbacks versus 6 in each baseline pass. This does not establish a reduction in hitches. The attempted USB Instruments recordings did not finalize.
- **D18:** Launch shortcuts landed on Songs, so the probe selected each native tab after the window mounted and opened the board using the matching row action's navigation path. Both entrances measured `fst.full-rankings.rows` in a 517 × 669 pt trailing pane with the intended overview still leading. Scroll ranges matched (773 pt from Leaderboards, 827 pt from Compete); baseline/current passes missed 0–5 callbacks and stayed around 120 fps. The reported substantial stutter did not reproduce in these controlled passes; live motion, touch scrolling, pagination and accessibility on the physical Release remain outside this probe.

Neither report meets physical Release acceptance yet. Only the isolated probe was removed; the operator's signed follow-up app remains installed.

**Retail follow-up (2026-11-25):** The same signed Release launched on the unfolded physical Duo with the public HTTPS backend, populated Songs and moving artwork. No fixture, Debug override or automated production interaction was used. Two exportable, app-targeted Core Animation captures (25 s and 45 s) matched 1,028 and 1,852 display swaps respectively, but neither had a confirmed active scroll interval. Do not treat idle artwork cadence as scroll FPS. D07 and D18 still need manual retail scroll traces against the [8.33 ms p95 presentation target](.agents/testing/apple/uikit-perf.md#retail-scroll-target); 6.94 ms is the internal headroom goal, not a 144 Hz display requirement.

**Manual retail rerun:** A 120 s recording matched 5,594 app presentations on the built-in inner display. Three dense input bursts had 19 input-linked frames. From the first to the last of those frames (13.874–15.358 s), 119 intervals averaged 80.2 fps: p95 **16.67 ms**, p99 **20.84 ms**, and 97/119 (81.5%) exceeded one 120 Hz period with 0.05 ms tolerance. Extending the window by 0.5 s for settling left p95 at 16.67 ms. Instruments flagged no hitches in the measured interaction window despite the slower cadence. Server render duration was 10.41 ms at p95; that stage alone does not establish the end-to-end headroom. No later app swaps carried input timestamps. The trace identifies the app, not the active page or gesture, so this is an interaction sample below target, not a Profile or Rankings acceptance result. D07 and D18 remain open pending separate, confirmed scroll windows on the named surfaces.

**Scripted fast-scroll and navigation stress (2026-11-25):** An isolated optimized build of the same product code ran 68 flings and 144 navigation transitions on the unfolded 120 Hz inner display. It used device-local synthetic data and two 1024 px covers, with the normal artwork animation and load fades. Each steady-scroll sample drove eight alternating 5,000 pt/s-start flings on the named view. Instruments joined app-attributed display swaps to exact action windows. The selected-profile run was repeated with only animated artwork disabled.

| Steady fast scroll | p95 / p99 with moving art (ms) | Over 8.33 ms budget (0.05 ms tolerance) | p95 with still art (ms) |
|---|---:|---:|---:|
| Songs | 16.67 / 33.34 | 14.2% | 16.67 |
| Profile | 8.34 / 20.84 | 3.7% | 8.34 |
| Lead Rankings from Compete | 20.84 / 33.33 | 13.9% | 16.67 |
| Lead Rankings from Leaderboards | 16.67 / 20.83 | 8.0% | Not run |

Opening the Rankings split repeatedly gave p95 presentation intervals of 29.17 ms from Compete and 33.34 ms from Leaderboards. Rapid Songs → Settings → Compete tab switches presented at about 60 fps within their action windows. On the mixed open → fling → close loop, the Rankings scroller became available at about 1.25–1.28 s p95 after open with moving artwork, even on local fixtures; the pane itself appeared earlier. The first flings hit 33.34 ms p95 on both entrances. With still artwork, one mixed fling went 167 ms without an app swap inside its action window, so the seven observed intervals are not evidence of smooth scrolling. Disabling artwork did not bring steady Songs or Compete Rankings to target. Profile met the 120 Hz p95 budget with tolerance, but that doesn't establish a matched retail improvement or 6.94 ms frame-work headroom. These are programmatic scrolls, not finger gestures or a live-backend test. The probe was removed without touching the installed Release.

### Rankings row-cost experiment

The controlled baseline ran 72 alternating fast flings per entrance, three times, with artwork moving, nominal thermal state and Low Power Mode off. This gave 3,954 steady-scroll presentation intervals from Leaderboards and 4,210 from Compete. The over-budget share was 8.37–8.84% and 10.32–10.88%, respectively. Immediate post-open flings are a separate workload: the first scrollable frame can still be part of the reveal.

The baseline row path rebuilt its stack on every configure: 687 times per Leaderboards run and 723 per Compete run. Configuration averaged 3.02–3.14 ms and 3.21–3.22 ms per call, respectively. The marquee controls also built 1,119 and 1,152–1,155 bitmaps per run (all visible marquees, not just ranking names). These counts identify repeated work; they do not attribute the presentation stalls by themselves.

Local candidate `82a3ddf29` (`experiment/duo-rankings-row-cost`) rendered bitmap tracks only for overflowing names and reused unchanged row stacks and column constraints. The table gives **medians of per-run measurements**, original → candidate. Both entrances had three candidate rounds; Leaderboards had four baseline rounds and Compete five, including a baseline using the recorder-launch method needed for the last Compete capture.

| Measure, per 72-fling run | Rankings from Leaderboards | Rankings from Compete |
|---|---:|---:|
| Whole-cell configure time (ms/call) | 3.06 → 1.14 | 3.21 → 1.21 |
| Marquee bitmaps / stack rebuilds | 1,119 / 687 → 216 / 7 | 1,155 / 723 → 252 / 7 |
| Main-thread CPU (ms/callback) | 3.36 → 2.35 | 3.19 → 2.15 |
| Over the 120 Hz presentation budget | 8.59% → 8.57% | 10.73% → 13.23% |

All six candidate runs measured **16.67 ms p95**, not the 8.33 ms target. The first fling immediately after opening the board remained at **33.34 ms p95** from both entrances. Recorded steady-scroll hitch time fell, but the share over budget did not consistently improve; it was higher in all three Compete candidate runs. The unchanged controls also drifted, so this is a repeatable CPU saving, not proof that the patch caused a pacing regression or fixed D18. It does not establish 6.94 ms critical-path headroom. Keep the candidate off the integration/release path.

In the first two matched Compete pairs, excluding the first fling of each run, roughly 99% of presentation intervals were within 1 ms of the interval between the corresponding Core Animation *desired presentation times*. The candidate's over-budget share was 13.21% presented versus 12.74% desired; the originals were 10.48% and 10.13%. The steady p95 was 16.67 ms in both arms. Most slow frames were therefore already scheduled at a slower cadence, not arriving a refresh late against an 8.33 ms request. This does not identify *why* Core Animation requested those times or exclude upstream app work. The roughly 1.25 s until rows became scrollable is also not a measured render stall: it includes the loading/reveal choreography, and the trace did not mark the first fully opaque presented frame.

Seven app-hosted UIKit layout/reuse tests passed on Mac Catalyst, including Large → AX5 → Large. On the physical Duo, both the candidate and the unchanged baseline failed the same pager assertion (missing `fst.full-rankings.title`) and reported “Dynamic Type font sizes are partially unsupported” in the AX5 audit. Neither audit identified the element, so the matching description does not establish an identical underlying defect. The two device journeys are not passes. The probe and test runner were removed; the installed retail app's URL remained unchanged.

### Follow-up hypotheses for simulator isolation

| Hypothesis | What supports it | What would distinguish it |
|---|---|---|
| Short flings spend much of their time ramping up from idle cadence. | The 773–827 pt board is traversed in roughly 0.2 s. There were >1,300 presentation intervals per 72-fling round, but few frames per individual fling. Actual intervals usually matched Core Animation's desired intervals. | Bin by frame position within each fling. Compare default versus 120-preferred links against their **own** target intervals, entry lateness and committed travel. A slow mid-fling interval against a fast target is not evidence of a deliberately low link rate. An offset-driven test is not a native touch gesture. |
| The first fling overlaps presentation of the board, rather than exercising an already visible list. | `UKReloadGate` reveals its content, `UKBoardView.fadeContentOnReveal` also fades cells, and a selected-player spotlight can rerender an open board. A visible controller or a scrollable model does not establish painted opacity. | From the same route, compare starting at row discovery versus starting only after the pane, content and visible cells have settled. Record reveal boundaries, spotlight completions, diffable reconfigurations and row travel. Do not shorten user-visible loading choreography to make the test pass. |
| Unchanged mask writes or compositing row materials contribute independently of row construction. | `UKBottomChromeFade` observes scroll position; its mask can be assigned on every change. Rankings rows draw above a backdrop. These facts alone do not identify a GPU bottleneck. | Count mask update attempts versus actual distinct geometry/stops before suppressing identical writes. Verify the active pager/footer and visible fade survive the variant. Keep any visual ablation separate; an opaque fallback that also suppresses artwork is not a blur-only test. |

Two candidate explanations do **not** describe the previous steady test: its direct board route left `focusSelected` at the default `false`, and the still-art comparison set `fst.accessibility.disableAnimatedArtwork` rather than the general `FST_DEBUG_STILL_BACKGROUND` switch. Selected-player focus scrolling and globally disabled fades therefore cannot be assumed to have caused those results. Compare those cases separately if testing the corresponding user journey.

Apple's [ProMotion guidance](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays) describes a preferred range as a hint to Core Animation, not a guaranteed display frequency. Its [visual-effect view guidance](https://developer.apple.com/documentation/uikit/uivisualeffectview) explains why animated ancestor opacity can require offscreen rendering. The latter supports testing the reveal hypothesis, not a conclusion that this board throws a masking exception or that any measured render duration was spent in a particular row's blur.

**Timing within the fling:** An offline check of the three original hardware rounds excluded the first fling after opening, leaving 213 later flings per entrance. In the first two complete app presentation intervals of each fling, 159/426 (37.3%) exceeded budget at **each** entrance. In the interior (excluding the last two as well), that fell to 227/3,301 (6.9%) from Compete and 170/3,051 (5.6%) from Leaderboards. Startup is disproportionately costly, but **even the interior missed the 95% target**. This is not touch latency and does not distinguish refresh-rate ramp-up from initial layout work. No interval was bridged across gestures.

**Simulator refresh calibration:** An isolated native scroll on the iOS 27.3 Duo cover (466 × 678 pt) verified the repository's `simslim` UI profile and required features. The simulated screen reported `maximumFramesPerSecond = 60`, with **60.00 display callbacks/s** both at the system default and with a 60–120 Hz range preferring 120. Each arm moved 6,025 pt over 241 measured intervals; p50/p95/p99 were 16.667 ms. This was a lightweight calibration, not a Rankings frame-presentation measurement or an inner-panel result. No supported per-device refresh-rate override was found in the installed CLI.

### Simulator A/B results: Leaderboards split

Actual iPad simulator, iOS 27.3, 1210 × 834 pt, selected synthetic profile, Lead Rankings in the trailing pane. Same optimized probe and fixture bytes across all six arms; 2,500 pt/s initial velocity, still background and marquees, finite loading fades on, no auto-focus scroll. Each arm completed four opens and first flings, then eight steady flings. The reverse-order batch had exclusive simulator capacity at both endpoint checks; continuous isolation was not proven. An earlier batch ended with another simulator active and is not used for the timings below. These are main-thread CPU per display-link callback, **not GPU time or frame presentations**.

Private replay artifacts: `sim-next-perf/sim-rankings-diagnostics.patch` against `3af2cf05e`, `sim-instrumentation-manifest.json` with source/runner hashes, and the `ab-probe` loopback-only runner. The iPad fixture SHA-256 is `f427e5fa80fc60284691313289d42cb026f84e03509445aa1e5e8f5e8a187897`. Keep the isolated fixture routing and simulator bundle ID; do not apply the diagnostic overlay to a distributable app.

**Coverage:** With a player selected, `FestivalTabPolicy.sections` exposes Leaderboards and Rivals in the regular-width iPad sidebar, not the phone's Compete tab. The separate Compete-only Duo run could not obtain an exclusive simulator window. An XCTest hinge launcher compiled, but did not run. No Compete numbers, direct GPU timings or new physical-device measurements are included here.

| Change in one arm | First-fling CPU, ms/callback | Steady CPU, ms/callback | Interpretation |
|---|---:|---:|---|
| System default → prefer 120 Hz | 2.91 → 2.93 | 2.03 → 2.00 | All arms had 16.67 ms p95 link intervals. The simulator did not exercise a faster cadence. |
| Always write mask stops → skip identical writes | 2.76 → 4.14 | 2.05 → 1.98 | Skipped 397/414 location writes and 413/414 color writes in steady flings. This proves redundant setters, not a pacing or GPU win. |
| First scrollable model → three settled layer samples | 2.70 → 2.87 | 2.02 → 2.08 | The immediate arm started with zero gate opacity in 4/4 opens; median wait in the readiness check was 107 ms versus 1,610 ms. First-fling travel changed from 783 to 677 pt, so this is not a matched causal estimate of the fade's CPU cost. |

Those readiness waits begin **after** the synchronous navigation handler returns. Measured from calling `selectDetail`, the corresponding medians were 384 ms to model readiness (gate opacity 0) and 1,888 ms to verified settlement (opacity 1). They bound different events; neither measures the first frame on which a finger could scroll a painted row. The gap between navigation call and return is wall time, not evidence of 277 ms of main-thread CPU.

**Where the time went:** In the mask baseline, each open averaged four `UKFullRankingsViewController.render` calls (30.85 ms inclusive CPU total per open) and four `UKBoardView.setContent` calls (25.60 ms inclusive). Across the active hierarchy, `UKRankingRowView.apply` ran 135 times per open (31.38 ms). In a steady fling, `UKLeaderboardRowCell.configure` averaged 6.6 calls and 11.49 ms inclusive CPU, versus about 52 `UKEdgeFadeMask.apply` calls and 0.76 ms. Do not add nested timings, or attribute every `apply` to a trailing cell. An app-PID stack sample identified both overview `renderCards` during layout and board-cell configuration; it includes waiting stacks and is **not** a weighted CPU or GPU trace. Use the [phase-scoped profiling procedure](.agents/testing/apple/uikit-perf.md#attributing-work-to-code).

**Next device experiment:** Instrument each `render` with a reason (`layout`, data, spotlight, settings) and each `setContent` with changed versus merely reconfigured item counts, distinguishing leading overview from trailing board. Try a content-identical snapshot/row-update guard without suppressing real changes, accessibility updates or reveal callbacks. Test native touch/deceleration as well as the scripted driver. Start the first-fling comparison at an actually hittable row versus a verified settled row with equal committed travel. Capture app signposts alongside app-attributed swaps, Core Animation commits and available render-server/GPU tracks; do not infer GPU milliseconds for a Swift method from its CPU interval.

### Native touch and deceleration on the physical Duo

The sealed fixture-only probe captured actual pans through the end of UIKit deceleration on the 951 × 669 pt inner window, with moving artwork and no display link driving the scroll. In the primary eight-swipe run per entrance, **all 16 gestures measured 16.67 ms p95**. Of the 1,348 consecutive app presentation intervals on Leaderboards, 47.1% exceeded one 120 Hz period (0.05 ms tolerance); on Compete it was 45.6% of 1,354. P99 reached 50.00 ms on individual swipes. These percentages include the slow tail of deceleration; they are not comparable to the 5,000 pt/s constant-start programmatic flings or necessarily compositor misses.

On Compete, spotlight data sometimes arrives after the board already displays 25 identical rows. When all 25 were unchanged in the primary run, that render took a median **12.15 ms of main-thread CPU** across three baseline opens, versus **4.52 ms** across four candidate opens that skipped their reconfiguration. Headers, footer and pager still updated. Leaderboards (no selected profile) had no spotlight update to skip. Only the settled Compete row-policy comparison passed all matching checks in the primary batch; during two subsequent repeat batches the phone entered or remained in fair thermal state, so they are not equivalent confirmation. The guard is an open-time CPU saving, not an observed scroll-pacing fix.

Median time from navigation to the painted-row hit-test marker was 1.73 s on Leaderboards and 1.72 s on Compete, versus 1.94 s and 1.92 s to verified layer settlement. All primary gestures actually began **after settlement**, including the ones instructed to start early. Separate Time Profiler captures saw the board render three times per Leaderboards open and four on Compete; the initial data render remained material, distinct from the spotlight update. No per-class GPU time or improvement to 6.94 ms critical-path headroom was established.

An additional four-swipe Compete probe used a direct readiness notification rather than polling the accessibility marker before issuing the gesture. Its two first-hit gestures still started 1.61–1.67 s after the marker, with the gate already fully opaque; that capture was also thermally fair. This does not test finger input during the reveal. The crossed timing arms cannot be reported as equivalent or as proof that the reveal is inexpensive.

**Holding 120 Hz while coasting (2026-11-25, capture `20261125-184000-49db30`, thermal nominal).** The same probe logged the actual finger release. On cycles 1, 4, 6 and 7, it requested 80–120 Hz (preferred 120) with an empty `CADisplayLink` from release until deceleration ended. Swipes released at about 330 pt/s and travelled about 390 pt on both arms. Contact lasted about 0.22 s; its slow intervals were only the first two of each gesture (the display ramping up from idle). Coasting lasted 1.9 s:

| Entrance | Coasting arm | Presented frames/s | p95 | Over 8.33 ms |
|---|---|---:|---:|---:|
| Leaderboards | system default | 76 | 16.67 ms | 54.6% |
| Leaderboards | hold 120 Hz | 117 | 8.34 ms | 1.0% |
| Compete | system default | 76 | 16.67 ms | 52.6% |
| Compete | hold 120 Hz | 113 | 8.34 ms | 2.5% |

With the system default, coasting stays at 120 Hz for about 0.6 s, then drops to 60 Hz for the rest while the list still moves. No frame in either arm was more than 1 ms late against its requested time, and main-thread CPU per gesture was unchanged within noise. The 60 Hz tail is Core Animation's rate choice when nothing asks for more, not a missed deadline. Power (GPU, render server, display) wasn't measured. The kit is cloned at `apple/build/perf/duo-coast120/`.

**Custom vs native viewport edges (physical Duo, 2026-11-25).** Four blocks in old/native/native/old order compared `3a28913ee` with `a1cac6593`, with no display link or frame-rate hint added by the probe. Every block ran four native swipes at each Rankings entrance with the same moving artwork and signed fixture-only setup. The board was settled and the device thermally nominal at the start and end of all 32 gestures. Each drag confirmed the custom list-host mask was present on the old build and absent on the new one. Coasting p95 was **16.67 ms on every swipe**; both builds typically shifted from about 120 to 60 app presentations/s about 0.6 s after release. Six of the 16 preassigned before/after pairs matched release speed and travel within 5% as well as the viewport, range and starting offset (four Leaderboards, two Compete); the same pacing result holds in these pairs.

| Entrance (8 swipes per build) | Coast intervals over 8.33 ms + 0.05 ms, old → native | Same-cell movement p95, old → native | Main CPU per whole swipe, old → native |
|---|---:|---:|---:|
| Leaderboards | 52.2% → 53.1% | 16.92 → 16.92 ms | 350 → 329 ms |
| Compete | 52.1% → 52.3% | 16.88 → 16.96 ms | 311 → 305 ms |

Movement and CPU are medians of per-swipe results. Movement is the time between distinct model positions of the same ranked cell sampled in `scrollViewDidScroll`, not optical scanout. The first 500 ms also had a median presentation p95 of 16.67 ms for both builds at both entrances. Rare long gaps remained on both builds; the worst coast gap moved in opposite directions between entrances. Leaderboards used less main CPU in both orders, but Compete's difference reversed. This is a native chrome simplification, not a demonstrated fix for D18. No retail installation was changed. Private capture IDs, in run order: `20261125-193926-4836ea`, `20261125-194302-ab0f1f`, `20261125-194611-8d670e`, `20261125-194915-d470e3`.

### Re-reading the captures: render-bound, not main-thread-bound (2026-11-25)

No new device run; the raw captures above were recomputed with `python3 tools/apple_perf.py frame-lifetimes` ([rules](.agents/testing/apple/uikit-perf.md#retail-scroll-target)).

- **The "long gaps" were an export artifact.** The analysis joined frame lifetimes to `display-surface-swap` by swap ID, and that export had no row for 466 of the 24,358 frames in the four edge captures (bursts of 1–12). A frame's lifetime `start + duration` equals its swap timestamp on 32,362 of 32,366 frames that have both, so the lifetime table alone gives every presentation. Recomputed, the largest gap before the slow tail is **16.7 ms on all 32 swipes** (the join reported 33–108 ms), with the scroll position still updating every 8.3 ms through each reported gap. The p99, maximum and "longest swap-free span" figures in the sections above came through the join and overstate stalls.
- **The probe already meets the target while content moves.** From touch-down to 400 ms after release: 2,240 intervals, p95 **8.34 ms**, 3.7% over budget (the two ramp-up frames of each gesture), maximum 16.67 ms. The 16.67 ms p95 reported for every swipe is the 60 Hz tail alone. No A/B on this probe (viewport edges, row cost) could have shown a pacing fix, because the probe does not stutter.
- **The probe's gesture is not the report.** All 32 swipes are one XCTest gesture: about 328 pt/s at release, about 390 pt of travel, from the top of a settled, warm 760–814 pt board. None is a fast flick, reaches the end of the range, bounces, or starts during the reveal.
- **Render-server time is bimodal at the artwork's rate.** In the probe 31.7% of frames took more than 8 ms in the render server (p50 4.0 ms, p95 10.9 ms); 96% of those recur exactly every fourth 120 Hz frame, the backdrop's 30 fps step. The multi-buffered pipeline absorbs them on the probe.
- **The operator's retail trace is render-bound.** Under a finger the panel ran mostly at **80 Hz** (84 of 120 intervals at 12.5 ms in 13.874–15.358 s) with a render-server median of **8.2 ms** and 55 of 121 frames over one 120 Hz period. The two idle retail traces presented about 42 frames/s, mostly at 20.8 ms (the panel at 48 Hz, not the backdrop's 30 fps), and each frame took a median **11.2–11.3 ms** (p95 14.3 ms) in the render server: over one 120 Hz period on 78% of frames with nothing scrolling.
- **The retail hitches sat outside the analysed window.** The operator trace has ten hitch rows, 16.7–183.3 ms, typed `Complex Layer Tree` and `GPU Rendering`. Nine are at 7.8–11.8 s, at 60 frames/s or fewer; the window analysed above started at 13.874 s, which is why it reported none. The trace wasn't annotated, so whether they are a page open, a split transition or a scroll is unknown.

D07 and D18 stay open. The next physical step is a perceptual and traced A/B on the retail build: Reduce Transparency on, then Disable Animated Artwork on, with render-server time and hitch types as the measures. Why retail holds 80 Hz under a finger while the probe holds 120 Hz is unexplained.

**Local kit:** `apple/build/perf/duo-home-study/` holds the isolated signed device probe, XCTest runner, matching symbols, fixtures and `RUNBOOK.md`. `duo.py verify` is device-free; `duo.py run` measures presentation and `duo.py run --profile` samples CPU separately. Physical runs require the device window policy (not the simulator's full-screen compatibility setting). The trace must match both the launched PID and the installed scratch app's container. Production code, profile and retail installation are not replaced.

### Card material A/B on the physical Duo (2026-11-26)

One signed optimized probe built from the baked-card prototype (`t3/baked-card-material-prototype`, `1d2c0f43f`, not merged), unfolded inner display, 951 × 669 pt, live service with real artwork, backdrop as shipped (30 fps). Three launches per page and round: shipped card, baked card (`FST_DEBUG_BAKED_CARD_MATERIAL=1`), card blur off (`FST_DEBUG_NO_CARD_BLUR=1`). Two rounds; each launch has one idle window and two 8 s programmatic scrolls at 900 pt/s, read from frame lifetimes. Kit and captures: `apple/build/perf/baked-device/` (`duo_ab.py`, `captures/ab-1/report.txt`).

| Page, window | Measure | Shipped | Baked | Blur off |
|---|---|---|---|---|
| Rankings split, scrolling | Frames over 8.33 ms in the render server, per window | 27–33% | 14–24% | 1–8% |
| Rankings split, scrolling | Render p50 / p95 ms | 7.76 / 9.97 | 7.39 / 9.15 | 5.38 / 8.11 |
| Rankings split, scrolling | `Complex Layer Tree` hitches, four windows | 81 (700 ms) | 60 (500 ms) | 10 (83 ms) |
| Rankings split, scrolling | `GPU Rendering` hitches, four windows | 227 (1,900 ms) | 226 (1,892 ms) | 224 (1,876 ms) |
| Rankings split, idle | Frames over 8.33 ms, per round | 21%, 11% | 5%, 0% | 0%, 0% |
| Profile, scrolling | Frames over 8.33 ms, per window | 19–23% | 14–20% | 7–14% |
| Profile, scrolling | Presented intervals over 8.33 ms | 3.4% | 1.3% | 0.2% |
| Profile, scrolling | Main-thread CPU per window, ms | 728–843 | 1,784–1,956 | 789–832 |
| Profile, scrolling | Hitches, four windows | 4 (21 ms) | 15 (185 ms) | 0 |

- **The baked card recovers part of the render time, not all of it.** On Rankings it removes about half of the over-budget frames that turning the blur off removes, and nearly all of them at idle. On Profile the gain is smaller.
- **About 225 `GPU Rendering` hitches per Rankings arm do not depend on the card material.** They are there with the card blur off, and Profile has almost none. Their cause is not identified; the live-blurred pager chrome over scrolling rows and the second pane are untested candidates.
- **On Profile the baked card more than doubles main-thread work while scrolling** (one geometry update per visible card per frame, at 120 Hz) and adds hitches up to 37.5 ms. Rankings, with one card per column, shows no such cost.
- **This driver does not reproduce the report.** Every arm presented 115–120 frames/s with at most 3.4% of intervals over budget, while the operator's finger trace on retail ran at 80 Hz. The run compares render cost between arms; it does not show whether the stutter is gone.
- Limits: two rounds; artwork differs per launch; the idle window is held at 120 Hz by the probe's own display link; Profile idle shows a render p95 near 90 ms in all three arms, unexplained.
- **Debug launch routes do not hold on the physical Duo.** `FST_DEBUG_TAB` and `FST_DEBUG_ROUTE` reach the process (the drawer and profile switches apply) but the app shows Songs; the same build honours them on the simulator. The probe copy re-applies them 2.5 s after launch. Cause unknown.

D07 and D18 stay open.

### Rankings `GPU Rendering` hitches are row-entry stalls on the main thread (2026-11-26)

Same probe and device as the card A/B, card blur off, Rankings split, one round per arm (`apple/build/perf/baked-device/captures/hitch-3/`, `cpu-1/`; `hitch_probe.py`).

| Arm | Travel per 8 s window, pt | `GPU Rendering` hitches | Main-thread passes over 8 ms |
|---|---|---|---|
| 450 pt/s | 3,385–3,506 | 41, 42 | 43, 46 |
| 900 pt/s | 7,133–7,447 | 80, 82 | 87, 89 |
| 1,800 pt/s | 13,726–14,019 | 140, 150 | 160, 167 |
| 900 pt/s, still artwork | 7,210–7,470 | 66, 77 | 74, 88 |
| 900 pt/s, no backdrop | 7,234–7,501 | 83, 93 | 86, 95 |

- **One hitch per 85–95 pt scrolled, whatever the speed** (a row is about 49 pt). None at idle, none on Profile, which builds its content once and had no pass over 8 ms.
- **Not the artwork and not the card material.** Still artwork and no backdrop leave the count unchanged, as blurred, baked and blur-off cards did.
- **Each hitch follows a main-thread stall.** In a Time Profiler pass at 900 pt/s, 87 and 83 main-thread busy runs of 6.5 ms or more (median 12–13 ms, maximum 18 ms) sat beside 88 and 79 hitches; 136 of the 167 hitch frames were presented 15–30 ms after such a run ended, against a fifth of other frames. Instruments types the frame `GPU Rendering` ("waiting on GPU and VSync"), but the late frame starts on the main thread.
- **Where the time goes.** Of 2,040 ms of main-thread samples in one 7.5 s scroll window, 1,686 ms is the Core Animation commit, 1,328 ms of it layout. Inside that, the board's cell provider takes 735 ms (`UKLeaderboardRowCell.configure` 690 ms, of which `UKRankingRowView.apply` 344 ms and `UKMarqueeLabel.refresh` 128 ms) and self-sizing (`preferredLayoutAttributesFitting`) 97 ms.
- The parked row-cost candidate `82a3ddf29` (`experiment/duo-rankings-row-cost`) cut configure time from about 3.1 to 1.1 ms per call and was set aside because pacing did not move while the render server was the limit. It has not been measured with the card blur off.
- One unexplained reading: with still artwork the scroll presented 110 frames/s with 8.6% of intervals at 16.7 ms, worse than with moving artwork (0.4%). Single run.

### Row reuse fixes remove the Rankings hitches on the physical Duo (2026-11-26)

Three probe builds of the same source, card blur off, Rankings split, installed in turn; four 8 s scroll windows per cell (`apple/build/perf/baked-device/captures/rowcost-20261126-0949/` and the `rowcost2-*` folder beside it; `rowcost_report.py`, `cpu_report.py`).

| Scroll speed | Build | `GPU Rendering` hitches per window | Main-thread passes over 8 ms | Main-thread p95 ms |
|---|---|---|---|---|
| 450 pt/s | integration | 33–35 | 44 | 2.3 |
| 450 pt/s | + row-cost (`776076fc2`) | 20–32 | 34 | 2.4 |
| 450 pt/s | + row-cost + kept cell layout | 9, 0, 10, 0 | 7 | 2.2 |
| 900 pt/s | integration | 72–75 | 92 | 12.3 |
| 900 pt/s | + row-cost | 23–57 (two runs) | 55–78 | 7.4–9.2 |
| 900 pt/s | + row-cost + kept cell layout | 5, 0, 1, 0 | 4 | 3.9 |
| 1,800 pt/s | integration | 138–152 | 178 | 11.5 |
| 1,800 pt/s | + row-cost | 45–78 | 118–119 | 9.0–9.1 |
| 1,800 pt/s | + row-cost + kept cell layout | 1, 0, 0, 0 | 6 | 5.9 |

- **The board grouping commit `618cd331e` added a per-reuse layout rebuild.** `UKLeaderboardRowCell.configure` has called `rebuildLayout(in:segment:)` unconditionally since that commit: eleven constraints deactivated and recreated and three views re-parented for every row scrolled in. In the profile of the row-cost build it was 642 ms of the 1,020 ms the cell provider cost per 16 s of scrolling. The commit is on the local integration branch only.
- **Keeping the cell's layout across reuse, on top of the row-cost change, removes the stalls.** The cell provider falls from 1,387 ms (integration) to 461 ms per 16 s; main-thread busy runs of 6.5 ms or more fall from 159 to 24.
- **What remains is in the first scroll pass after launch** (9 and 10 hitches in the first 450 pt/s window, none in the second), consistent with cells being created for the first time. Not investigated.
- The share of frames over 8.33 ms in the render server varied between 5% and 23% across these runs with no hitches and no late intervals; it tracks the artwork on screen, not the build.
- The kept-layout change here is a probe patch; the product change is measured in the next section. Not yet measured: a finger.

### The row reuse fix as product code, on the physical Duo (2026-11-26)

The product change (`6d782c4d8`, `19c755dff`, tests `563ba604e`) built as a probe and compared with the integration probe from before it, card blur off, Rankings split (517 × 669 pt pane), two launches per build with two 8 s windows each (`apple/build/perf/baked-device/captures/reuse-20261126-2045/`, `reuse_run.sh`).

| Scroll speed | Build | `GPU Rendering` hitches per window | Other hitches | Main-thread passes over 8 ms | Main-thread p95 ms | Render over 8.33 ms |
|---|---|---|---|---|---|---|
| 900 pt/s | before | 52, 49, 63, 62 | 16 | 86 | 10.7 | 13.6% |
| 900 pt/s | row reuse | 5, 0 | 0 | 6 | 3.8 | 20.3% |
| 1,800 pt/s | before | 1, 84, 118, 101 | 16 | 162 | 10.2 | 11.3% |
| 1,800 pt/s | row reuse | 3, 0, 0, 0 | 0 | 0 | 4.9 | 15.1% |

- **The product change matches the probe patch.** The hitches that remain are again in the first window after launch.
- One 900 pt/s launch of the row reuse build recorded no scroll windows (the device was still unlocking), so that cell has two windows, not four. The first 1,800 pt/s window of the old build shows 1 hitch against 84–118 in the other three; not explained.
- The share of frames over 8.33 ms in the render server was higher with the fix in both speeds (20.3% against 13.6%, 15.1% against 11.3%) while every interval was presented on time. Earlier runs put this figure between 5% and 23% with no build change, so it is not attributed to the fix; it is still unexplained.
- The Duo simulator at 60 Hz, four fresh installs: main-thread p95 5.54 → 1.71 ms, turns over 8 ms 4 → 0, main-thread CPU 853 → 560 ms per window (medians). A first scroll pass creates seven more cells at 0.33–0.37 ms each, which is why the first window keeps a few slow turns.
- Still not measured: a finger. D18 stays open until one confirms it.

### The tint-only card as product code, on the physical Duo (2026-11-26)

The merged integration build (row reuse plus the card without backdrop blur), one binary: the shipped card against the temporary Debug switch `FST_DEBUG_CARD_BLUR=1` that restores the old blurred card. Unfolded, 900 pt/s programmatic scroll, two launches per cell with two 8 s windows each (`apple/build/perf/baked-device/captures/cardblur-20261126-2103/` for Songs, `cardblur-20261126-2125b/` for Rankings and Profile; `blur_run.sh`).

| Page | Card | Scroll fps | Intervals over 8.33 ms | Render over 8.33 ms | Render p50 ms |
|---|---|---|---|---|---|
| Songs | blurred (Debug switch) | 115.5 | 4.0% | 50.5% | 8.34 |
| Songs | tint only (shipped) | 118.5 | 1.3% | 23.0% | 5.84 |
| Profile | blurred (Debug switch) | 115.8 | 3.7% | 21.4% | 6.32 |
| Profile | tint only (shipped) | 118.2 | 1.5% | 17.3% | 7.08 |
| Rankings split | blurred (Debug switch) | 119.8 | 0.1% | 23.6% | 7.38 |
| Rankings split | tint only (shipped) | 119.5 | 0.4% | 18.7% | 7.38 |

- **The tint-only card is cheaper on every page, most on Songs.** Songs halves its share of slow render-server frames and presents two thirds fewer late intervals.
- **Rankings and Profile gained less here than in the first A/B** (`ab-1`: Rankings 27–33% → 1–8%, Profile 19–23% → 7–14%). The blurred arm reproduces; the unblurred arm is higher in this session. The render-over-8.33 ms share has moved by this much between sessions before with no code change, so treat the single figures as indicative.
- In the first session one Rankings and one Profile launch of the tint-only arm recorded no scroll window, and the surviving Rankings launch was misaligned with its trace (6.6 s slack), so those two pages were repeated; the table uses the repeat. Launches that record no scroll are a kit problem on the device, not yet explained.
- Songs still loses about 32–36 ms of hitch time per second in both arms: its main-thread work is unchanged by the card.
- Profile at rest still shows a render p95 near 85–94 ms in three of four launches of either card; unexplained.
- Not measured: a finger. D07 and D18 stay open until one confirms them.

### Re-reading the device traces: render time over 8.33 ms is not a miss (2026-11-26)

No new device work: the existing captures (`ab-1`, `hitch-3`, `pages-1`, `reuse-20261126-2045`, both `cardblur-*` folders) re-read with `apple/build/perf/baked-device/render_probe.py`, which adds the frame-lifetime table's render start and the GPU utilization each trace recorded once a second. 73,630 frames inside scroll windows.

- **The frame pipeline is three refreshes deep.** A frame is displayed 25.0 ms after it starts (median, every run). The render server starts 7.9 ms in (median) and takes about 7 ms, so a finished frame waits a further 9–10 ms for the display. A render of 9–11 ms still makes that display time.
- **Render time does not predict a late frame.** Share of frames displayed late or flagged as a hitch, by render time: 3 ms 0.6%, 5 ms 3.0%, 7 ms 5.2%, 8 ms 5.7%, 9 ms 5.3%, 10 ms 7.4%, 11 ms 5.4%. The "render over 8.33 ms" share used in the sections above therefore counts frames that were on time. It cut through the middle of a distribution that sits at 6–9 ms on every page, which is why it moved between sessions with no code change. Do not use it as a pass/fail figure.
- **Only "Complex Layer Tree" hitches are caused by the render server.** Their render times are 8.6–10.1 ms (p10–p90); "GPU Rendering" hitches have the render times of ordinary frames (5.7–8.3 ms) and follow main-thread stalls, as found before.
- **After row reuse and the tint-only card, those hitches remain only on Songs.** Per 8 s window, merged build: Rankings 2, 0, 0, 0 "Complex Layer Tree" and 3, 0, 6, 0 "GPU Rendering"; Profile none and at most 1; Songs 4, 2, 4, 4 and 27, 23, 28, 11. Songs with a player selected had 18 and 25 "Complex Layer Tree" on the earlier blur-off probe and has not been run on the merged build.
- **About 0.4% of render records are inconsistent**: 265 frames whose recorded render ends 60–95 ms after the frame was displayed, always 84–118 ms long, never flagged as a hitch and never at a gap in presentation. They are 7% of Profile's frames at rest and are the whole of the "render p95 near 85–94 ms at rest" noted above; without them Profile at rest is p50 5.7 ms, p95 7.1 ms. Treat them as an instrument artifact and exclude records whose render ends after presentation.

GPU utilization (device, mean of the once-a-second samples):

| Page, state | Frames per second | GPU |
|---|---|---|
| Rankings split scrolling, tint-only card | 119 | 49–50% |
| Rankings split scrolling, blurred card | 120 | 55–60% |
| Rankings split scrolling, artwork still | 110 | 38% |
| Rankings split scrolling, no artwork | 117 | 37% |
| Profile scrolling, tint-only / blurred | 118 / 116 | 47–49% / 52–56% |
| Songs scrolling, tint-only / blurred | 118 / 116 | 67% / 73–74% |
| Rankings split at rest, artwork animating | 111 | 23–43% |
| Rankings split at rest, no artwork | 109 | 0% |
| Rankings split at rest, artwork still (names still too) | 0 | 0% |
| Profile at rest | 40 | 9–22% |
| Songs at rest | 58 | 38–54% |
| Song Detail at rest | 0 | 0% |

- **The GPU is not saturated on any page**, and the card blur was worth 6–7 points of it.
- **The animating artwork is the largest single GPU cost, and scrolling names multiply it at rest.** On Rankings at rest the scrolling names alone redraw 109 times a second for no measurable GPU; with the artwork animating underneath, the same 111 frames a second cost 23–43%. Each of those frames costs about what a full-screen frame costs while scrolling (0.24–0.3% per frame; Profile's 40 frames a second cost 9%), so every frame is being recomposited in full although the artwork changes 30 times a second. Capping the names to the artwork's 30 fps would put Rankings at rest near Profile's 9%; this is a projection from the per-frame cost, not a measurement.
- **Songs costs about 2.5 times more per composited frame** (0.78% per frame at rest) and composites 58 frames a second at rest. In the code every Songs row keeps a gradient mask over its whole content even when it is not under the pinned heading (`UKPinnedHeaderEdgeFade.updateRow` applies an opaque mask), every card rim is a masked gradient (`UKRimView`), and the row pulse and the artwork are two 30 fps discrete animations with unrelated phases, which is consistent with 58 frames a second. These are inferences from the code and the counts; none has been confirmed on the device.

### Row masks only under the heading, one clock for 30 fps decoration, and a layer census (2026-11-26)

Simulator only; nothing here has been run on the physical Duo (`aa08246fa`, `d97b2bee6`, `d9b3ef2b8`, docs `eebe67655`).

- **A Songs or Notifications row now has no mask unless it is inside the pinned heading's cut or ramp.** The look of a row under the heading is unchanged. Layer census on the folded Duo simulator after the change: Songs at rest has 9 masks, all card rims; while scrolling 18–19, of which 14 are rims and 4–5 are rows under the heading. Before the change every visible row carried one more.
- **Every mask left on Rankings (12), Profile (26) and Song Detail (8) is a card rim** (`UKRimView`, a gradient cut by a ring mask). Those pages show no "Complex Layer Tree" hitches on the device, so the rim is a GPU-cost question, not a hitch cause; it has not been changed. Price it on the device with a switch that hides rims before building a replacement.
- **The artwork and the row pulse now start on one 1/30 s grid** (`DecorationFrameClock`), shifting either by at most a thirtieth of a second. Unit-tested; its effect on frames composited at rest cannot be read on the simulator, because the harness's idle frame rate comes from its own display link (it read 60 before and after).
- **No main-thread gain showed on the simulator.** Songs scroll windows cost 1,050–1,230 ms of main thread before and after on the folded and unfolded Duo simulator, within launch-to-launch variation. The 347 ms per 15.4 s the device profile charged to row fades was not reproduced as a saving there.
- `FST_PERF_LAYER_CENSUS=1` (`tools/uikit_perf.py --layer-census`) adds layer, mask, masked-area, rasterized, group-opacity, shadow and animated-layer counts to each perf window.
- To confirm on the device when allowed: Songs "Complex Layer Tree" hitches per window (were 2–4, and 18–25 with a player on an older build), Songs GPU while scrolling (was 67%) and at rest (was 38–54% at 58 frames a second).

### Which other pages stall while scrolling (2026-11-26)

Physical Duo, unfolded, probe with card blur off and both row reuse fixes, 900 pt/s programmatic scroll, one launch per page with two 8 s windows (`apple/build/perf/baked-device/captures/pages-1/`, `pages-cpu/`).

| Page | Main-thread ms per window | Passes over 8 ms | `GPU Rendering` / `Complex Layer Tree` hitches per window | Intervals over 8.33 ms |
|---|---|---|---|---|
| Songs, no player | 2,924–2,947 | 57, 75 | 30, 42 / 6, 9 | 3.4% |
| Songs, player selected | 2,715–2,722 | 48, 50 | 20, 28 / 20, 27 | 3.4% |
| Song Detail | 715–733 | 0, 1 | 0 / 0 | 1.8% |
| Profile | 872–913 | 0, 0 | 0 / 0 (one 16.7 ms frame) | 1.3% |

- **Leaderboard pages share the fix.** Instrument Rankings, band rankings and song leaderboards all draw `UKLeaderboardRowCell` through `UKBoardView`; only Instrument Rankings was measured.
- **Songs stalls for different reasons.** The main thread is about 40% busy while it scrolls (6,115 ms per 15.4 s in the profile, 156 busy runs of 6.5 ms or more, median 10 ms). Per scroll event, `UKSongsViewController.updateScrollChrome` costs 684 ms, of which 347 ms updates every visible row's section fade (`UKSongRowCell.updateSectionFade`, `UKPinnedHeaderEdgeFade.updateRow`, `UKEdgeFadeMask.apply(stops:)` 175 ms) and reads accessibility and settings values on the way (`UKAccessibility.hardEdge` 89 ms, `UKSettings.bool` 74 ms). Building rows costs 465 + 261 ms in the two cell providers (`UKSongRowCell.configure` 236 ms, `prepareForReuse` 121 ms, artwork tiles about 320 ms, `UKRowPulseBorderView.layoutSubviews` 143 ms). Layout is 2,930 ms of the 4,303 ms commit.
- Song Detail and Profile build their content once and show no stalls.
- Not measured: Shop, Suggestions, Search, Compete, Notifications, a player's bands. Single runs.

### Device check of the row-mask and clock changes; rims, marquee cap and album art priced (2026-11-27)

Physical Duo, unfolded, connected wirelessly, 900 pt/s programmatic scroll, two 8 s windows per launch (`apple/build/perf/baked-device/captures/next-11271014/`). "Before" is the probe built before `aa08246fa`; "after" is `710352aa9`. The rim, marquee and album-art arms are probe-only environment switches in the ignored device tree, not product code. Hitch counts on the same build were higher than on 2026-11-26, so compare only within this session.

| Songs | `Complex Layer Tree` hitches per window | `GPU Rendering` hitches per window | Passes over 8 ms per window | GPU while scrolling | Frames per second at rest |
|---|---|---|---|---|---|
| No player, before | 18, 6, 16, 12 | 34, 19, 31, 22 | 71, 66, 67, 64 | 66% | 56, 57 |
| No player, after | 12, 8, 13, 13 | 17, 5, 31, 15 | 54, 43, 72, 63 | 65% | 55, 68 |
| Player selected, before | 19, 30, 25, 21 | 28, 21, 23, 29 | 48, 49, 48, 49 | 66% | 56, 53 |
| Player selected, after | 13, 10, 14, 12 | 40, 32, 26, 32 | 46, 43, 47, 48 | 67% | 58, 56 |

- **Row masks only under the heading: a gain with a player selected, none measurable without.** `Complex Layer Tree` hitches roughly halved with a player (24 to 12 per window). The profile charges `updateScrollChrome` 508 ms per 15.4 s, down from 684 ms on 2026-11-26 (row fades 164 ms, down from 347 ms). GPU while scrolling did not move.
- **The shared 30 fps clock did not change what the device composites at rest.** Songs still presents about 56 frames a second at rest, in gaps of 1, 2, 3 and 4 refreshes. With the artwork off, the two Item Shop pulses on screen run at a clean 29 frames a second and 0.4% GPU; Profile, with artwork and no pulse, runs at 37. So each animation holds 30 on its own and the render server does not put them on the same refreshes even though they start on one grid. Open.
- **Songs still stalls on the main thread, and the stall is a new row.** Time Profiler, 15.4 s of scrolling: 5,866 ms of main thread; 142 passes of 6.5 ms or more (10.5 ms mean), 140 of which dequeue a cell, about 4 ms per new cell against about 0.35 ms on Rankings. Inside them: self-sizing checks and the layout re-solve they trigger (about 400 ms of 1,492 ms; the layout estimates 60 and 72 pt), `UKSongRowView.configure` 142 ms, `UKRowPulseBorderView.layoutSubviews` 126 ms, `prepareForReuse` 109 ms, trait propagation 120 ms, label drawing 116 ms. `GPU Rendering` hitch counts follow the passes over 8 ms across every arm of this session.
- **Card rims cost 6–8 points of GPU while scrolling Rankings and Profile, and cause Songs' `Complex Layer Tree` hitches.** Rims hidden: Rankings 50.6% to 42.5% scrolling and 35% to 30% at rest; Profile 49.7% to 43.5%; Songs GPU unchanged, but `Complex Layer Tree` hitches fell from 12, 8, 13, 13 to 0, 1, 0, 7 per window. Those Songs runs came last and had more main-thread stalls (79–96 passes over 8 ms), which explains their extra `GPU Rendering` hitches.
- **A marquee capped at 30 halves Rankings' GPU at rest; a cap at 60 does not help.** Uncapped: 120 frames a second and 35% GPU at rest. Capped at 30: 38 frames a second and 16%, scrolling unchanged at 50%. Capped at 60: 63 frames a second and 31% at rest, and 61% while scrolling against 50% uncapped. Songs showed no overflowing marquee in this pose.
- **Album art in Songs rows is not a GPU cost and is a small main-thread one.** Hiding the tile, or clipping the image instead of its container, left GPU while scrolling at 64–67%. Art-related main-thread stacks are about 190 ms of 5,866 ms; downloads (634 ms) and decodes (118 ms) run off the main thread, and covers are decoded at 132 px for a 44 pt tile. Never loading covers, or loading them without the spinner, cut passes over 8 ms from 59–72 to 22–56 per window and `GPU Rendering` hitches from 14–25 to 2–14: a new row's pass sits at the 8 ms line, so the spinner start and the later image swap push some over. Songs has no prefetch, so every cover starts loading when its row appears.
- Intervals over 8.33 ms ranged from 0.2% to 4.5% across arms without following any of them; do not rank arms by it from two launches.

### Songs row appearance cost, on the physical Duo (2026-11-27)

`b73d5d740`, `8f015aa9a`, `a7c19d036`: the layout's estimated row height is the measured one, a reused row with the same shape updates in place, the Item Shop pulse view exists only on Shop rows, and the per-frame chrome pass resolves its accessibility policy once. Same conditions as the section above; "before" is `710352aa9`, alternating order, two launches per build (`apple/build/perf/baked-device/captures/row-11271130/`).

| Songs | Passes over 8 ms per window | Main-thread pass p95 | Hitch time per launch | `GPU Rendering` hitches per window | `Complex Layer Tree` hitches per window |
|---|---|---|---|---|---|
| No player, before | 74, 71, 80, 76 | 8.0–8.5 ms | 471, 592 ms | 20, 25, 32, 30 | 13, 8, 16, 9 |
| No player, after | 24, 10, 19, 7 | 5.4–5.7 ms | 204, 75 ms | 20, 7, 11, 2 | 3, 1, 4, 0 |
| Player selected, before | 48, 48, 48, 47 | 3.7–4.2 ms | 742, 692 ms | 37, 30, 34, 32 | 14, 17, 13, 14 |
| Player selected, after | 15, 7, 15, 10 | 3.1–4.0 ms | 104, 142 ms | 9, 3, 9, 6 | 1, 1, 5, 1 |

- **Long passes fell from 142 to 31 in the profile** (15.4 s of scrolling), and those left create cells for the first time (`UKSongRowCell.init`, `UKRowPulseBorderView.init`); the second window of each launch, where cells are reused, has 7–10 passes over 8 ms.
- A pass without a new row still costs 2.6 ms, and the main thread is 35% busy while Songs scrolls (5,441 ms per 15.4 s). `UKSongsViewController.updateScrollChrome` is 515 ms of that and `UKRowPulseBorderView.layoutSubviews` 158 ms.
- GPU while scrolling is unchanged at 63–67%.
- **No visual change found.** Before and after stills match pixel for pixel outside the status-bar clock: Songs with and without a player and the Shop grid, at the default text size and AX5, on the iPad simulator and the Duo simulator's cover display (animated backdrop off, fixture service). Not compared pixel for pixel: the unfolded two-column grid and Item Shop rows (checked by eye on device screenshots over moving artwork), Shop in list mode, and rows mid-scroll.
- With a player selected, whether the scores had finished loading 17 s after launch varied between launches on both builds; the two "after" launches differ in that and agree in their numbers.
- **At 1,800 pt/s the gain is larger** (one launch per build, `captures/sweep-11271154/`): passes over 8 ms per window 105, 111 to 28, 19 without a player and 95, 93 to 32, 19 with one; hitch time per launch 643 to 104 ms and 1,471 to 242 ms; pass p95 with a player 11.5 to 6.9 ms.
- **Other pages are unchanged on the same build** (one launch each): Rankings 15 and 5 passes over 8 ms and 49.6% GPU while scrolling, Profile 0 and 48.6%, Song Detail 1 and 46.3%.
- Hosted iOS unit tests 45 of 45, shared Swift tests 862. The task that wrote the change could not boot a simulator, so its own simulator measurements, journeys and screenshots were not run; the journeys have still not been run on this change.

### What `swift test` does and does not prove here; album-art prefetch not accepted (2026-11-27)

- **`swift test` runs three bundles and its exit code does not cover the largest.** `FestivalUITests` (the macOS-hosted bundle, about 1,630 tests) runs first. On `710352aa9` and on `5cb3efb28` it reports the same 11 failing tests, ends after about four and a half minutes without a `Test run with …` summary line, and the command still exits 0. The `862 tests in 26 suites passed` line is `FestivalCoreTests` alone. Read the `✘` lines of the first run, not the exit code. The failing tests on both tips: `legacyWatchSettlesAProgrammaticParkOnce`, `phaseWatchSettlesOnlyWhenIdle`, `pressingGroupsAndOptionsAppliesAndReportsState`, `fittingNamesKeepOneLineRowsInTheTrailingPane`, `longNameStacksTheWholeTrailingBoard`, `loadFadeKeepsWaitingContentOutOfTheTreeThenReadsInOrder`, `cardsScrolledIntoViewAreReadyAtOnce`, `pressingDuosReplacesTheOpenBoardAndMovesTheSelection`, `profileSheetPaintsEmptySearchSeparatelyFromAccessDenied`, `songsListPaintsShopAndSearchDependentStates`; `legacyWatchWaitsOutTouchesAndDeceleration` and `reduceMotionHoldsRotatingDemoStill` fail in some full runs and pass alone. Why the bundle ends without a summary is not known. Not caused by the 2026-11-26/27 changes; not fixed.
- **The native album-art prefetch for Songs was not accepted.** On the Duo it changed nothing (passes over 8 ms per window 13, 6, 21, 8 against 15, 7, 19, 8 for the product build), and the counters show why: under the harness's per-frame programmatic scroll UIKit asked for no prefetch at all (`artwork_prefetch_asked=0`), so every configured cell still started its spinner (202 of 202, 195 of 195). A real 40 s finger scroll does trigger it (`artwork_prefetch_asked=383` for 385 configured cells, 232 started) but too late: the spinner still started on 291 of 385 cells, because UIKit asks about one row ahead and a cover needs a download and a decode. See the look-ahead section below.
- **Songs under a real finger on the row-fix build** (same 40 s, prefetch build): 9 main-thread passes over 8 ms, one over 16 ms, pass p95 4.3 ms, 385 cells configured. The branch also makes a download stop when its last waiting tile leaves, which may leave covers uncached after a fast scroll; unmeasured.

### Album-art look-ahead for Songs, on the physical Duo (2026-11-27)

`f2fe2c4e4` and `d42787bd5` (with the session entry point from `d759afd2a`): as each Songs row is about to be displayed, covers for the next two visible windows in the direction of travel are requested through `FestivalSession.prefetchArtwork` (six at a time, 48 queued; a full queue keeps the nearest and refuses the farthest; downloads in flight finish into the bounded cache). The native prefetch callbacks were removed: UIKit asks about one row ahead, too late for a download. Visible tiles load as before. Counters from `FST_PERF_UIKIT_COSTS=1`, cells that started the loading spinner of cells configured, per 8 s window (`apple/build/perf/baked-device/captures/lookahead-11271337/`):

| Songs | Product before | 900 pt/s | 1,800 pt/s | 1,800 pt/s with twelve downloads at a time |
|---|---|---|---|---|
| No player | every cell | 0 of 201, 1 of 198 | 329 of 389, 383 of 383 | 304 of 391, 381 of 381 |
| Player selected | every cell | 0 of 100, 29 of 98 | 0 of 190, 39 of 186 | 0 of 190, 39 of 186 |

- **Under a finger with hard flicks** (40 s, 685 cells configured): 353 cells started the spinner (52%), against 291 of 385 (76%) with the native callbacks alone. Main thread in that window: 6 passes over 8 ms, none over 16 ms, pass p95 4.6 ms.
- **Cost:** 21 ms of main thread per 8 s window at 900 pt/s, about 0.1 ms per new row. Pass p95 without a player 4.3–4.8 ms against 5.5–5.9 ms on the product build; passes over 8 ms and hitch time unchanged.
- **Twelve concurrent downloads changed nothing**, so six stays. What limits delivery at 1,800 pt/s, and why a second window can miss rows the first did not, is not known; candidates not examined are the connection limit per host, the utility-priority decode and the 24 MB decoded cache (about 340 covers) turning over.
- **The look-ahead's hit rate is not stable, and the cache is not why.** Later the same afternoon, same build and speed (900 pt/s, no player), 102 to 162 of 202 cells started the spinner in the first window and nearly all in the second, where the table above has 0 and 1. A probe with a 96 MB decoded cache instead of 24 MB gave the same counts (48 and 162 of 202, then 185 and 197), so cache turnover is ruled out. The device was connected wirelessly and every run streams its trace over the same Wi-Fi; download time per cover was not measured. Treat the table as the best case.
- Hosted iOS unit tests 49 of 49. Songs journeys not run.

### Shared arc on the album-art tile (2026-11-27)

`964f3e1a0`: `UKArtworkTileView` holds one `UKArcView` built with the tile and already spinning on the shared wall clock; the loading state only un-hides it. The system `UIActivityIndicatorView` is gone from the tile, matching the SwiftUI `ArtworkTile`. `UKArcView` now also pauses in an inactive scene and resumes in phase. Physical Duo, Songs, against the build before it, alternating, two launches each (`apple/build/perf/baked-device/captures/arc-11271430/`):

- **Hidden arcs do not keep the screen compositing.** Songs at rest 58–63 frames a second, against 56–62 before.
- Pass p95 without a player 5.1–5.4 ms against 5.9–6.2 ms; passes over 8 ms per window 17, 4, 19, 5 against 24, 9, 22, 10. With a player, no change.
- A screenshot mid-scroll at 2,400 pt/s shows every loading tile's arc at the same angle (`arc-midscroll-1.png`).
- A new hosted test found that the failed-cover symbol name, `photo.bad`, is not an SF Symbol, so a failed tile drew nothing in the SwiftUI and UIKit tiles; fixed to `photo.badge.exclamationmark` with `photo` as fallback. Hosted iOS unit tests 55 of 55.

### List rows truncate instead of scrolling as a marquee (owner, 2026-11-27)

`5bf604160`, `37d2fe80a`, `ad5142e69`, `1c30495ae`: every UIKit list and card row uses `UKRowLabel` (one line, default tightening, tail ellipsis, wrapping at accessibility text sizes, full string for VoiceOver); only the song page header and its pinned bar title still marquee. The rule and its guard are in `.agents/patterns/row-text.md`. The SwiftUI macOS rows are unchanged. Physical Duo, against the build before it, alternating, two launches each (`apple/build/perf/baked-device/captures/trunc-11271517/`):

| Instrument Rankings | Frames per second at rest | GPU at rest | GPU while scrolling | Main-thread ms per scroll window |
|---|---|---|---|---|
| Before | 119, 117 | 35%, 37% | 50% | 1,726, 1,637, 1,674, 1,598 |
| After | 42, 36 | 17%, 14% | 50% | 1,441, 1,364, 1,459, 1,391 |

- Songs is unchanged at rest (56–58 frames a second, where the Item Shop pulse and the artwork still land on different refreshes) and while scrolling (62–65% GPU, 2–21 passes over 8 ms per window on both builds).
- Hosted iOS unit tests 58 of 58. Simulator stills before and after (iPad and Duo cover display, default text size and AX5, synthetic overflowing player names through `tools/mock_service.py --long-row-text`) show unchanged row heights and layout; the fixture does not lengthen song titles, so an overflowing Songs title was not captured. UI journeys not run.

### Mask-free card rim: two attempts, neither accepted (2026-11-27)

The rim is still the gradient cut by a ring mask. Branches kept for reference: `t3/card-rim-without-mask` and `t3/card-rim-pattern-border-reviewed`.

- **Cached cap and centre bitmaps (`4a217c41f`)** removed the masks but drew a flat spur past the rounded corner on Rankings and Songs rows (hundreds of pixels more than 20 levels off); its 540-case unit matrix passed regardless.
- **One native bordered layer whose border colour is a vertical gradient pattern (`dbac7c4af`)** matched the old pixels (no still more than 3 levels off, 14 stills on the iPad and Duo simulators; hosted tests 61 of 61) and costs more on the device. Physical Duo, alternating, two launches each (`apple/build/perf/baked-device/captures/rim-11271604/`):

| Page | GPU while scrolling, before → after | Tiler, before → after | Render time p50, before → after |
|---|---|---|---|
| Rankings | 50.6%, 51.9% → 55.1%, 54.0% | 19–21% → 26% | 6.5 → 7.0 ms |
| Profile | 49.0%, 49.3% → 53.5%, 52.3% | 19% → 24–25% | 7.3 → 7.1 ms |
| Songs | 63.0%, 64.5% → 60.4%, 62.7% | 25–26% → 25–27% | 7.9 → 8.2 ms |

  Songs' `Complex Layer Tree` hitches went from 3, 0, 4, 1 to 8, 0, 6, 0 per window. Hiding rims had promised 6–8 points less on Rankings and Profile; a patterned border is not the way to get it.
- Not tried: one bitmap rendered from the existing layer tree at the card's height and stretched only horizontally, or a solid one-colour border on the tint layer (a visible change).

### Where the fill work is: paint census on the simulators (2026-11-27)

GPU while scrolling had not moved all day (about 50% on Rankings and Profile, 63–65% on Songs): the day's fixes were main-thread ones. `PaintCensus` (`FST_PERF_LAYER_CENSUS=1`, `.agents/testing/apple/uikit-perf.md`) totals what each page asks the render server to blend. iPad and Duo simulators agree (`apple/build/perf/paint-ipad`, `paint-duo`); areas are screens of blended pixels per frame:

| Source | Blended area | What it is |
|---|---|---|
| Artwork backdrop | 4.0 on every page | Two carousel slots, each a non-opaque image layer and a black dim layer at about 70%; the slot underneath stays painted after its cross-fade ends |
| Card rims | 0.6–0.9 | A full-card gradient cut by a mask: the card's whole area goes through an off-screen pass |
| Card fills | 0.6–0.9 | The translucent tint |
| Layers that re-sample what is behind them (system glass, scroll-edge effect) | 0.2–0.8 at rest, 0.6–1.2 scrolling; most on Songs | Count and area only; their cost per pixel is not known |
| Text | 0.2–0.5 | |

- The total is 6 to 7 screens of blended pixels per frame while scrolling, more than half of it the backdrop. This agrees with the device, where Rankings scrolls at about 50% with the backdrop and 37–38% without.
- **Nearly all the live-sampled area is the system scroll-edge effect, at both edges.** Effect-layer dump (`FST_PERF_PAINT_DUMP`), Duo simulator cover display, 466 by 678 pt. Instrument Rankings while scrolling: three sampling layers over the top 120 pt (18% of the screen each) and three over the bottom 115–126 pt (17–19% each), 107% of the screen in total, plus the tab rail's 7%. Songs while scrolling: top 150 pt three times (22% each), bottom 98–112 pt three times (14–17%), 111% in total, plus the bottom search field (4%), two glass buttons (1% each) and the rail (7%). At rest the same layers remain (76–78%) and re-sample whenever the artwork moves. The hard style used for Increase Contrast samples about as much (100% on Songs). Their cost per pixel is unknown until the device run; a blur costs more per pixel than a blend.
- These are counts from the model layer tree, not GPU measurements. The device run that hides one class of layer at a time (`apple/build/perf/baked-device/gpu_run.sh`, probe tree `src-gpu`) is built and has not been run.
- **Solid rim (`444e8f13c`, owner 2026-11-27):** `UKRimView` is one bordered layer in one colour (white at 8.5%, midway between the gradient's 14% and 3%). Rim masks drop to zero on Rankings, Statistics and Songs; Songs keeps only the rows under its pinned heading. Hosted tests 59 of 59. Against the gradient the stills differ by at most 14 levels along card edges. GPU effect not yet measured on the device (hiding rims was worth 6–8 points on Rankings and Profile).
- **Backdrop as one opaque layer:** integrated locally in `f07926b2c`; `d01c1d754` uses a cover-sized bitmap rather than a screen-sized bitmap.
- **Simulator aliases are stale.** `ipad` and `duo` in `tools/ios_sim.py` and `.agents/platforms/apple/simulators.md` name simulators that no longer exist on the operator Mac, so `simctl bootstatus` exits 148; that is why delegated tasks could not boot a simulator on 2026-11-27. Existing simulators used instead, by UDID: `64E05E11-FF19-419B-9822-18ECAB8A2BBC` (iPad), `5EF16EF4-6311-4142-9A5A-80E861635790` (Duo, folded), `8A2428BB-C704-4C52-B9F2-F4250A1D52E8` (iPhone). The alias table has not been changed; the owner decides which simulators are canonical.

### Folded Duo simulator: GPU work, not display cadence (2026-11-27)

Apple M5 Max, Xcode 27.3, 466 × 678 pt. `simgpu-duo-1` ran 13 arms, each with two independent launches on each of Songs and Full Rankings. Each launch measured idle and two programmatic scroll sweeps over loopback fixtures. All 104 scroll windows had the expected named list, nonzero travel and unchanged viewport. The metric below is cumulative Mac GPU time charged to the simulator render processes divided by wall time (ms/s), **not** iPhone utilization, per-frame GPU latency, or panel refresh rate.

| Median GPU ms/s while scrolling | Full Rankings | Songs |
|---|---:|---:|
| Existing masked-gradient rim build | 309.7 | 463.3 |
| Solid rim, original backdrop | 274.4 | 403.2 |
| Solid rim, baked opaque backdrop | 258.3 | 392.3 |
| Diagnostic build, native edges on | 267.2 | 390.7 |
| Same diagnostic build, both native edges hidden | 156.3 | 299.5 |

The solid-rim build used 11–13% less simulator GPU time than the older gradient build. Baking the backdrop cut the estimated blended area during Songs from 7.00 to 2.38 screen areas, but GPU time by only 2.7% (the two ranges overlap). In contrast, hiding the *native* scroll-edge effects reduced GPU time by 42% on Rankings and 23% on Songs, while the display link still delivered about 60 callbacks/s. Hiding either edge separately saved about 22–23% on Rankings and 12–13% on Songs. These deltas are not additive. This is a different contrast from removing Festival's *custom* mask while leaving the native edges on; the earlier physical result measured pacing, not the cost of disabling UIKit's effects.

Seven scroll windows in the initial matrix ended up to 0.21 s beyond the last GPU sample. Excluding them preserves the direction and approximate magnitude of these comparisons. The rim/backdrop contrasts span binaries; the edge contrast uses switches in one binary. The original edge controls also traverse the view tree periodically while the no-switch baseline does not. Local evidence: `apple/build/perf/simgpu-duo-1/ab-report.md` and the adjacent per-arm TSVs.

**Same-binary follow-up:** `simgpu-duo-edge-split-20261127/aggregate/ab-report.md`, 32 launches, both routes, same geometry, fixture and speed. Every arm walked the view tree every 400 ms. The control changed nothing. Each pair reversed launch order in the second round. All arms have four scroll windows per page except hard style, which has three after excluding two unbracketed GPU samples. Below are medians, in simulator GPU ms/s.

| What the diagnostic changed | Rankings | Songs |
|---|---:|---:|
| Nothing (walk-only control) | 246.8 | 364.4 |
| Hid both native edges | 140.4 | 281.0 |
| Changed both edges to hard | 232.9 | 347.0 |
| Removed the interaction registering floating controls with the edge effect | 198.1 | 319.4 |
| Hid both edges and added a stationary scrim | 157.1 | 280.9 |
| Hid both edges and added a viewport mask | 163.1 | 302.9 |

The direct, order-reversed control-vs-hidden pair reproduced the first study (-43% and -23%), not an FPS increase. The other arms ran in separate stages rather than alternating with the control: use them to rank hypotheses, not to promise exact savings. Hard style did not approach the cost of disabling the effects. Removing the custom bottom-control registrations left more GPU work than hiding both edges. A separate pair that hid glass views versus only views named `BackdropView` measured 163.5 vs 244.1 on Rankings and 276.4 vs 369.0 on Songs. These are overlapping diagnostic ablations, not additive component costs. Do not select private UIKit classes in the product. The scrim/mask experiments establish cost only, not legibility, accessibility, or visual equivalence to native edges.

**Instruments cross-check (2026-11-28):** Metal System Trace exported a GPU timeline for both arms on Full Rankings. Each arm ran two sweeps (6,891 and 6,877 pt in both). Used the `time-info` epoch to clip `metal-gpu-intervals` to each scroll's `t0/t1`; selected only the folded simulator's render-process PIDs, depth zero and `Active` state. The Metal table's `SINGLE` target label alone is insufficient: it also contained other host processes. Taking the union of overlapping intervals rather than adding parallel engines gave **161.9 → 100.1 GPU-active ms/s** with both native edges hidden (−38%; individual passes −38.6% and −37.7%). Vertex and fragment each fell about 42%, compute about 6%. The independent cumulative GPU counter on these same traced passes fell from 267.8 to 169.8 ms/s. The two measurements use different accounting; compare direction, not absolute values. Display-link callbacks averaged 59.85/s for both. Animation Hitches explicitly does not support this simulator, and the frame-lifetimes fallback produced no usable app presentations. This experiment provides direct evidence of less GPU rendering work, **not** of fewer missed presentations or lower battery consumption on the physical phone.

Local trace and per-window measurements: `apple/build/perf/simgpu-xctrace-20261127/duo-edge-sham-paired-02/`, especially `cohort-active-windows.json`. Keep the native soft/hard treatment as the product default; a physical-device edge A/B with real row motion, legibility, hitch and energy evidence would be needed to justify changing it.

### Standalone Leaderboards on the physical iPhone 18 Pro (2026-11-28)

This is the overview, not the Full Rankings table or a Duo split pane. An ordinary
launch of the live Edges Off app had 62.51 and 83.35 ms hitches during initial
card construction and layout. The repeatable workload used a separate signed,
loopback-only Release app, the full-width 402 pt overview, a populated Lead
card, and nominal thermal state with Low Power Mode off. A first capture that
scrolled against onboarding was discarded. The first signed scratch builds
also gave the app and its SwiftPM resource bundle the same identifier. Four
bundled instrument/star lookups returned nil on the phone despite the images
being in `Assets.car`. With distinct identifiers all four resolved. The
page measurements below use **only** the corrected, on-device-verified assets.

The initial layout constructed five skeleton rows per card behind the page
spinner, only to replace them when the requests settled. Skipping that one
unseen pass removed about 17 sampled main-thread ms on opening in the original
intervention and reversal. The populated and error cards still render. Opening
is not hitch-free: even with the optimization an individual startup had a
133 ms hitch. The initial Songs layout and scratch route restoration are in
these traces; first content is **not** time to a usable overview.

The corrected steady-scroll reference presented **113.0 frames/s**, with
**8.34 ms p95**, zero hitch time and **21.9% whole-device GPU**. Deferring native
Quick Links menu construction until opening reduced main CPU in both matched
runs (81.8 → 75.6 and 76.9 → 69.1 ms/s); the frame interval stayed at 8.34 ms
p95. The current section remains accessible while scrolling. An attempted
menu-image cache did not show an end-to-end benefit and was dropped.

### iPhone 18 Pro page pass (2026-11-29)

All **23 contract pages and six additional destinations** had a front-controller
and content receipt. Nineteen had actual motion, nine loaded fixtures fit without
vertical scrolling, and Home redirected to Songs. No score was assigned to a
background scroll view or to a fixture miss. The raw traces and the complete
per-page `all-pages.html` and `page-coverage.tsv` are in
`apple/build/perf/pro18-pages-20261128/evidence/`.

| Page / isolated change | Hitch ms per scrolling second, before → after | Frame interval p95 (ms) | Main CPU (ms/s) | Whole-device GPU (%) |
|---|---:|---:|---:|---:|
| Solo song leaderboard: reuse compatible score rows | 57.6 → 5.2 | 16.67 → 8.34 | 187 → 137 | 21.0 → 22.1 |
| Player Bands: rebind compatible member cards | 58.2 → 24.0 | 16.66 → 8.34 | 135 → 103 | 18.6 → 18.6 |
| Song band leaderboard: same cell sizing change | 74.4 → 58.8 | 16.67 → 16.67 | 190 → 185 | 20.8 → 20.3 |
| Notifications: read the Edges Off flag once | 34.4 → 8.7 | 8.34 → 8.33 | 275 → 195 | 31.9 → 35.0 |
| Songs: same flag change | 0.0 → 3.4 | 8.34 → 8.34 | 313 → 244 | 23.3 → 23.8 |

Two 900 pt/s fixture sweeps per arm; interval p95 pools actual in-window
presentations, not callback times. The three leaderboard pairs kept the same
viewport and scroll range. Hitch time and CPU gains do not mean every gauge
improved: the **band song leaderboard still hitched**, and GPU did not generally
fall. Songs/Notifications retained the requested clear pinned headings, hard
row clipping and opaque accessibility fallback in the separate Edges Off app;
the flag measurement did not change shipping edge policy.

The shared sizing change alone looked promising on Player Bands in isolation,
but that gain did not repeat in the integrated build. Reusing the member lines
only when their instrument layout matched did repeat (55.7 → 24.0 and
58.2 → 24.0 hitch ms/s). Rebinding updates names, counts, accessibility and
the tap destination; changed artwork or member count gets a fresh row. On the
song band board, reversing single-pass sizing in the integrated build raised
hitch time from 58.6 to 71.6 ms/s; its p95 remained 16.67 ms either way.
The integrated solo score board recorded zero hitch time across two short
windows; that is not a general zero-hitch guarantee.

**Installed for manual use:** FST Edges Off **build 8**, live and instrument-free,
opens the standalone overview. The signed executable's SHA-256 is
`7723a2acaac9ea79af4046c305a59d477a9961f9f1b5307d06023726e5d6d140`.
Only the separate Edges Off install on the Pro changed; the receipt and
other-app comparison are in `evidence/manual-v8/`. No changes were deployed
to the Duo or retail.

The fixture driver requests a fast display link and does **not** reproduce finger
deceleration. The physical native-flick retry after reconnect again timed out
enabling XCTest Automation Mode before any input. The original unfolded Duo
observation remains unverified, not contradicted by the Pro measurements.

### What the 16.67 ms p95 meant on the 18 Pro

The earlier wall-clock windows above are historical estimates. The Instruments
`time-info` wall epoch in those exports dropped the fractional second; on one
Band Rankings trace the offset to the fractional TOC date alone was 959 ms.
That could include idle presentations at the end of a nominal scroll window.
The TOC wall date is not a replacement calibration. Use the app's device Mach
ticks and the same trace's absolute epoch/timebase, without trimming either
end of the measured action.

On the unchanged render-complete probe with that measurement fix, **Band
Rankings** had 98.81% and 100% of intervals inside one refresh; **Player Bands**
had 97.90% and 97.98%. The actual problem on the **song band leaderboard** was
different: the first pass delivered 637 of 674 intervals in about 8.33 ms;
the other 37 took about 16.67 ms and were flagged hitches. Its driver requested
the fast interval on all 715 moving-driver callbacks. P95 therefore stepped to
16.67 ms at **113 presentations/s**, not a 60 fps lock. Row construction and
layout recurred before these stalls. No global display-rate override is needed.

Notifications already met the p95 target but still had intermittent stalls.
Keeping unchanged flag-chip layouts brought hitch time from **21.5 to 3.6**
and **17.6 to 2.8 ms per scrolling second** in matched comparisons. Different
flag groups and Dynamic Type sizes rebuild their content.

The original sealed archive reused two 128 px covers. A separate stress fixture
served 110 distinct, locally generated 1,024 × 1,024 JPEGs through the normal
client image pipeline. Songs showed 12–13 decoded tiles plus the composited
backdrop at the phase boundaries; it and the standalone overview still met
the target in both passes. The band song table still missed (95.25% and 94.04%
within one refresh). This is **image-bearing fixture evidence, not live service
evidence**. A Suggestions reparenting trial lost its initial hitch-time gain
on reversal and was not retained.

**Band song leaderboard correction:** its reusable cell had still rebuilt the
member lines and score footer for each incoming row. The full board and Song
Detail now share the same content view. Rebind the names, score, emphasis,
badges and spoken action on reuse; rebuild the affected hierarchy when its
shape or accessibility layout changes. On the rich-art fixture, the treatment,
reversal, and repeat had **8.1 → 61.9 → 9.9 hitch ms/s**. Both reversal passes
had **16.67 ms** p95; all four treatment passes had **8.34 ms** p95, at the same
2,091 pt scroll range. On the last pair, `UKSongBandCardView.apply` fell from
501 to 125 sampled main-thread ms. Whole-device GPU changed from 21.7% to
22.4%: the evidence is for fewer row-entry stalls, not reduced GPU utilization.

**Final fixture gate, one signed Release executable:** all 25 independently
scrollable destinations passed both 900 pt/s runs. Across 50 windows and
34,709 presented intervals, the worst p95 was **8.342 ms** (one 120 Hz refresh,
with 0.05 ms clock tolerance). Three fixed screens fit and Home redirects;
none received an invented scroll score. The newly moving states included 40
Shop offers, 36 All Rivals rows, 20 Almost Passed comparisons, 32 Lead history
entries, 20 local Search song results and 12 text-path activations. Each
variant changed only its own sealed replies. The full route/controller,
content, travel, per-window frame and artwork evidence is in
`apple/build/perf/pro18-pages-20261128/evidence/cad9-final-acceptance/`.
Passing p95 is not the same as hitch-free: dense Score History had the least
headroom (96.07% in budget in its slower pass, 45.1 hitch ms/s overall).

**Service-backed observation (build 9):** after the fixture gate passed, the
separate Edges Off Release app made 18 successful public API reads and 39
HTTPS image reads by the last snapshot (10.0 MB of service data, 7.0 MB of
image data, decimal). Four independent snapshots found the populated standalone
overview and a visible bitmap on its presentation layer. The interval between
the first and last snapshots was stationary: 0 ms of hitch time, 6.6%
whole-device GPU and 33.1 presentations/s with the artwork animating. During
opening there were three flagged hitches, worst **85.1 ms**; `renderCards`
sampled 111 main-thread ms for the populated cards. The two-minute recording
contained no accepted human scrolls. Its idle interval is **not** a live scroll
p95, and the fixture pass does not certify production scrolling. Raw receipts
are in `evidence/cad9-service-1129-115218/`; the app executable SHA-256 is
`ac86fc89361ec8def74bfb511dab22f69094eca1ce649eabe5bc6a30ebcf4212`.

### Physical iPhone 18 Pro: p99 and the service-backed overview

Regrading the same 50 complete motion windows at nearest-rank **p99** rather
than p95 yields **18/25** passing both times. Score History, Search, Player
Bands and Suggestions missed on both passes; the two song boards and Band
Rankings missed on their first pass. Static screens and the Home redirect
remain unscored. `evidence/pro99-baseline/per-pass.tsv` records both intervals,
the longest gap, and the largest Instruments hitch separately for each run.

On Edges Off build 10 the anonymous standalone Leaderboards actually displayed
remote artwork and rankings. After 17 public data reads and 30 image reads
finished, the diagnostic closed its network transport and moved the loaded
scroll view at 900 pt/s. No new request went upstream during either pass; one
attempt was blocked locally. Across 5,405 and 5,375 pt of travel, **701/702**
and **696/697** presented intervals fell within the 120 Hz budget. Each
pass measured **8.34 ms p99**, **16.67 ms maximum** and **zero flagged hitch
time**, at nominal temperature with Low Power Mode off. Whole-device GPU
utilization was 22.0% and 21.6%. This measures real-data, real-image rendering
during local simulated motion, not finger input, image arrivals during motion
or any other production destination.

Opening was worse than scrolling: the trace flagged **20.84 and 170.86 ms**
before motion. The first coincided with the comparison build restoring its
requested tab. Near the second, 105 sampled main-thread ms were in
`renderCards`, including 79 ms in `instrumentCard`; those counts overlap.
The frame's reported render duration was only 6.47 ms. On a matched fixture
pair, caching scaled fonts did not improve the worst opening hitch
(58.34 vs 58.35 ms), nor did it improve either Player Bands p99. The shared
font cache was not integrated. Raw evidence: `evidence/pro99-loaded-render-1129-122457/`
and `evidence/pro99-font-verdict.json` under `apple/build/perf/pro18-pages-20261128/`.

**Opening treatment, rich fixture:** the standalone UIKit overview now builds the
first hidden grid one visual row per display update; visible reflows and retries
still replace it atomically. In a control/treatment/reversal/repeat, the worst
hitch after data arrived was **58.34 / 20.84 / 58.34 / 20.84 ms**. Staging
alone postponed the actual reveal by about 130 ms. Fixing the shared spinner
timer (it restarted its minimum hold when reads finished) removed that tradeoff.
With the final link preparation, the whole 12-card grid revealed **934 ms**
after data, versus **1,001–1,005 ms** in the original controls, with the same
6,893 pt range and 8.34 ms scroll p99. One **16.67 ms** hitch remained 57 ms
after reveal, when the floating tool and content appeared. This is a reduced
opening stall, **not** a hitch-free opening (`evidence/pro99-product-links.json`).

**Player Bands, rich fixture:** an incoming trio previously discarded the entire
duo card, including its material, labels and unchanged first two instruments.
The card now rebinds its member lines, adding/removing only the necessary views.
Treatment/reversal/repeat produced **8.34 / 16.67 / 8.34 ms p99** on both
passes at each step. Late intervals per pair were **5 / 28 / 4**, with the
same 2,221 pt range. A separate native reuse pool per band size helped the
return pass but still missed the first; it was not retained.
`evidence/pro99-playerbands-reversal.json` records the per-pass evidence.

**Integrated recheck:** one signed rich-art fixture build, `ccd62501c…`,
produced 50 complete scroll windows and 34,688 presented intervals. **20 of 25**
scrollable destinations met p99 on both passes; all 25 still met p95. Score
History, Global Search and Suggestions missed p99 twice; the solo and band
song leaderboards missed on first traversal. Band Rankings passed this time
but was borderline in the original run. Compete and Privacy Policy still
had pre-motion hitches of **100.02 and 95.85 ms**. Switching Privacy's text
engine or changing Compete's ranking-column reflow did not resolve them;
neither change was integrated. Per-pass results, not just averages:
`evidence/pro99-current-all/per-pass.tsv`.

**Service-backed comparison (build 11):** the measured maximum opening hitch
fell from **170.86 to 20.84 ms**; five smaller opening hitches remained. Each
number describes one live opening, not a population percentile. The phone
received 17 public data replies and 33 image replies, displayed real artwork,
then closed network admission before moving. Both local scrolls still had
**8.34 ms p99**, at **119.7 and 119.8 presentations/s**. The longest gaps were
20.84 and 16.67 ms; Instruments flagged one 16.67 ms hitch on the second pass.
No new request was admitted in either pass; one attempt was blocked locally
over the entire sealed run. Retail was not replaced. This comparison covers
only the standalone Leaderboards overview: `evidence/pro99-loaded-render-1129-140017/`.

**First complete p99 fixture pass:** `ab11d876d…` met the 120 Hz budget on both
scrolls on **25/25** moving destinations (34,880 presented intervals, 97 late).
Bands, Licenses and the Settings instrument topic fit; Home redirected to Songs.
This is not hitch-free: the largest moving gap was **37.51 ms** on Item Shop.
The previously missed Search, Score History, Suggestions and both song boards
all passed. Compatible row contents, exact card-height reuse and keeping the
song title installed at the pin boundary reduced row-entry work. Only compact
one-column solo scores share collection cells; each score still has its own
action and measured jump target. Whole-page cells moved work into opening and
were rejected. See `evidence/pro99-integrated-tail/{per-pass.tsv,opening-inventory.json}`.

On this sweep Compete opened without a flagged hitch (previously 100.02 ms).
Privacy's maximum fell from 95.85 to **45.84 ms** with the whole selectable
document prepared during sheet presentation. Notifications (**79.18 ms**) and
Song Detail (**66.68 ms**) still hitched on opening. The opening measurement
includes process launch: for several other routes the largest frame coincided
with resolving the root tabs, not rendering the destination. Removing a duplicate
Notifications snapshot did not improve its 79.18 ms maximum; it was not adopted.

**Real data is a separate workload.** After a normal anonymous Leaderboards load
on build 12, the full-range Songs scroll reached **16.67 / 8.34 ms p99**.
Eight of its nine late intervals on the first pass began in the first 0.52 s,
while UIKit was mounting cells. A catalogue cell used to create both official
Shop buttons even when it had no external link. After deferring those buttons,
a direct Songs launch on build 14 loaded five public replies and 33 image replies;
both scrolls measured **8.34 ms p99**, with 5/682 and 2/699 late intervals.
This was a different launch, not a matched causal reversal. Ten real covers
were visible at the start; new covers could not load once the transport closed,
and none was visible at the end. Real catalogue data, remote backdrop and a
warm first viewport are proved, not continued image delivery during scrolling.
Build 13's post-seal Songs and Shop pages had no populated scroll range and
are **not** passes. Build 12 Settings and Privacy measured 8.34 ms on each
pass but are local content within a live process, not remote-data feeds.

**November 30, final compact card batches:** build `5cf2d2a1f` passed all 25
moving fixtures on both windows, with 89/34,910 intervals over budget. The
interrupted Paths capture contained only the launch receipt; it was replaced
on the same installed executable and the same dense fixture. No valid miss was
replaced. The longest moving gap was 37.51 ms (All Rivals); the largest flagged
moving hitch was 25.01 ms (solo song leaderboard). Earlier complete repeats
at 23/25 and 24/25 remain in the comparison. A 16.67 ms p99 on those builds
was a missed refresh at row entry, not a 60 Hz lock; the final scroll driver
requested no slow intervals. Rivals' 19 cards mount behind the gate instead
of being built when it reveals. Its previous 133.36 ms opening hitch was
absent on this run, as was Compete's. These are individual trace results.

**Build 15, anonymous service and art:** Leaderboards, Songs, and Item Shop
each measured 8.34 ms p99 on both full scrolls. In a separate pair on each list,
at least nine Songs covers or six Shop covers were on screen at all 25 samples
per window. These pairs used a fixed 524 pt range; they did not replace the
full-range measurements. Settings and Privacy also passed in the live process
with local content. The overview's post-seal attempt to open Songs and Shop
had no populated range; their successful numbers are from direct normal loads.
The three captures are `evidence/pro99-loaded-render-1130-{090203,090433,090640}`.

**Build 16, actual thumbnail arrivals:** after one normal Songs load (five
public API and 33 image replies), the probe sealed network admission and
evicted only offscreen 132 px decoded thumbnails, not the downloaded bytes.
Each 1,748 pt-range scroll decoded and visibly presented **20 distinct covers**
inside the measured window. Both ran at **8.34 ms p99**, with 2/678 late
intervals each and zero flagged motion hitches. Decode and presentation were
matched by image identity and device clock. This proves app-side image arrival
under motion, not CDN delivery during scrolling; no new request went upstream.
Raw evidence: `evidence/pro99-loaded-render-1130-091720`.

**Notifications and the repeat inventory.** Laying out the compact list at the
presenter's width before animating the sheet reduced the largest presentation
hitch from **79.18 ms** to **16.67 and 37.50 ms** in two treatments. The 24
rows, 2,488 pt range and bell-to-appearance time stayed comparable
(593.6 / 592.0 / 582.9 ms). Signed `9c29f7aef` then passed both full scrolls on
**25/25** moving fixture destinations, with **94/34,762** late intervals;
Notifications opened with a 37.50 ms hitch. These are not zero-hitch claims:
the largest pre-scroll hitch across that run was 70.84 ms during scene launch.
Full inventory: `evidence/pro99-resumed-final`.

**Public song drill-down, control (build 17).** One anonymous Songs → Song
Detail → Lead board journey loaded nine solo previews, one band preview, one
25-score board and focused song artwork. No new request was admitted during
either board scroll, Back, or either detail scroll. The board measured
**12.50 / 8.34 ms p99**, and the returned detail **16.67 / 16.67 ms**. Its
9,667.33 pt range was over six times the standard fixture's 1,465.33 pt.
The board transition included **229.21 and 125.02 ms** hitches, with outgoing
preview-grid reconstruction in the latter. The local-only Search attempt
didn't produce a verified result list and was not scored. Raw trace:
`evidence/pro99-loaded-render-1130-100417`.

**Dense reproduction.** Nine solo charts and three band sizes with ten rows
each reproduce the public detail range without retaining any service payload.
Mounting the settled grids beneath the existing spinner and suppressing only
distant preview bodies cut the worst pre-scroll hitch to **33.34 ms** twice;
reverting the treatment restored a **275.05 ms** hitch. Data-to-built took
about **231 ms instead of 61 ms**. Those are construction times, not
action-to-appearance times. Gating that work on density left the 120-row
reproduction at **8.342 / 8.342 ms p99**, 2/685 and 1/720 late intervals,
with unchanged range and a 33.34 ms pre-scroll maximum.
Comparisons: `evidence/p99-detail-combined-reversal.json` and
`evidence/p99-protected-dense-score.json`.

**Matched public treatment (build 21).** All 25 moving standard destinations
passed twice on fixture executable `31e35df4e` (90 late out of 34,791,
worst per-pass p99 8.3422 ms). The extra dense fixture passed at its original
9,667.33 pt range with a 33.34 ms pre-scroll maximum. With real scores and
focused art, the 25-row Lead board measured **8.3421 / 8.3420 ms** and the
returned Song Detail **8.3419 / 8.3420 ms**. Both ranges matched build 17.
The largest board transition hitch fell **229.21 → 16.67 ms** and navigation
to confirmed board readiness fell **1,466.69 → 1,079.38 ms**. Detail readiness
took **623.52 rather than 451.19 ms**. A 58.34 ms frame occurred on the first
push to Detail; the same trace's largest *scrolling* hitch was 33.34 ms on
the board. The fixture run also had a 70.84 ms scene-launch hitch: meeting the
scroll budget does not remove all visible stalls.

The public treatment admitted 16 service and 31 artwork replies before sealing
(nine solo previews, one band preview, one full board), no requests afterwards.
Build 22 independently repeated the dense Detail result but exposed a Duos
board miss at **16.67 / 16.67 ms**, 33/665 and 27/691 late. It had the same
25 rows and 2,091 pt range as the standard fixture. The real member instrument
combinations change between rows; the original fixture used Lead/Bass for
every pair. Both live scroll windows sampled `rebuildMembers` repeatedly.
The sealed Search attempt still lacked qualified content. No account was
selected and none of these measurements certifies profile-only routes.
Evidence: `evidence/pro99-bar-fit-qualified` and
`evidence/pro99-loaded-render-1130-{122308,122853}`.

**Mixed Duos rosters (build 23).** A nonperiodic synthetic mix reproduced both
16.67 ms p99s, with 35/680 and 20/655 late frames. A repeating four-pair mix
had not reproduced them. Keeping the member lines and rebinding the actual
instrument glyphs cut sampled main-thread time in `rebuildMembers` from
**200 to 8 ms** across two scrolls. Without changing the 2,091 pt range,
fixture p99 became **8.3420 / 8.3419 ms**. The public repeat matched both
the 25 Duos scores and the range: **8.3421 / 8.3418 ms**, 7/701 and 1/705
late (control 33/665 and 27/691). Returned dense Song Detail passed again,
with 1/688 and 0/680 late. No upstream requests occurred in any moving window.
The same product passed the full standard fixture inventory on executable
`047012c92`: **25/25 twice, 102/34,779 late**, maximum per-pass p99
**8.3421 ms**. Three fitting screens and Home's redirect remain unscored.
Evidence: `evidence/p99-nonperiodic-member-slots.json`,
`evidence/pro99-duos-slots-final` and `evidence/pro99-loaded-render-1130-131729`.

**Remaining opening hitches.** The real Duos push still hit **62.50 ms**.
The nearby samples included 57 main-thread ms in board rendering and 40 ms
in snapshot application (inclusive, not additive). Removing the first hidden
snapshot moved fitting to reveal: time from reveal to the final fitted snapshot
rose from **16 to 52 ms**. Waiting for the native push before preparing the
snapshot also failed a matched fixture experiment: the largest transition
hitch went from **33.34 to 37.51 ms**, and reveal was **162 ms later**.
Neither treatment shipped. Deferring inactive tab stacks improved one startup
but worsened another; that change did not ship either. The final inventory's
largest pre-scroll hitch was **61.80 ms at scene creation**, not during Paths
scrolling. Keep startup, page transition and motion evidence separate.

**Correction to builds 24–26.** Their general HTTPS/GET/header checks and
permanent post-load network seal were active. The diagnostic's additional
pre-seal Search/rankings check, however, was nested inside a different,
mutually exclusive mode. A zero Search reply count in those builds did **not**
establish zero admissions. Their frames are retained, but they no longer count
toward scoped service qualification. The replacement probes exercise the actual
Swift transport actor offline (wrong endpoint, duplicate request, selected
header and post-seal refusal) before recording. `tools/apple_perf.py sealed-scroll`
also refuses the old Songs-scope receipt because it lacks `search_admissions`.

**Guarded anonymous rankings, Search and Paths.** Each ranking session in build
27 admitted exactly one full 25-row ranking page, displayed real carousel
art and sealed before both scrolls. Lead Full Rankings passed at **8.3419 /
8.3420 ms** (758 pt range), Duos Band Rankings **8.3421 / 8.3420 ms** (645 pt),
and Lead + Bass Combo Rankings **8.3418 / 8.3419 ms** (740 pt). Build 28
retested 12 actual Songs-scope Search results at **8.3418 / 8.3420 ms**, with
zero search admissions and two requests blocked locally. A separate All-scope
query returned successfully from both endpoints, but its settled native model
had 12 songs, zero players and zero bands; it did not exercise a mixed list.
Build 29 opened a real song's Lead/Expert text path, loaded nine activations
and measured **8.3419 / 8.3420 ms** on its 1,081 pt range. Neither scroll
admitted traffic or had a flagged hitch.

Receipts: `evidence/pro99-loaded-render-1130-{140126,140303,140443,140641,141332,142830}`.
Across the investigation **13 of the 25** moving destinations now have passing
service-backed observations, including local Settings and Privacy. The other
12 need a populated player or band workload: Compete, Player Profile,
Statistics, Rivals, All Rivals, Rival Detail, Rivalry, Suggestions, Player
Bands, Band Detail, Player History and Notifications. No service-sanctioned
synthetic player/band was supplied or identified. Do not select an arbitrary
person, count an anonymous empty state, or call a blocked endpoint to fill
these rows. This is not full production certification.

## Ownership boundaries

- Use the canonical FestivalNativeApps patterns for account/tool order, titles and soft edges, split route ownership, backdrop materials, and page loading. Sweep their UIKit consumers rather than patching individual screens.
- Keep eligibility, sections, labels, route destinations, and style/activation decisions in FestivalNativeApps. Keep genuine feature-specific layout and content near the owning page.
- Consider a FentonPlatform change only if the defect reproduces in a generic pane, chrome, layout, or materials primitive independently of product routes and policy. Identify that invariant and a minimal reproduction before requesting an upstream change; don't fork a shared primitive.

## Triage notes

- `FentonCoverSplitViewController` already owns generic pane frames. `UKSectionStack` owns Festival routes, chrome ownership and the shared header surface; `UKRootChrome` owns the account/tool grouping. The split close and supplemental drawer currently originate from those product adapters, not FentonPlatform.
- Song Detail's pinned title and Full Rankings' native title share `UKPageTitlePolicy`; do not add a second title renderer. Compare the painted header, not only the navigation bar's accessibility name.
- Leaderboards and Full Rankings register their own scroll views with `UKScrollEdge`. UIKit owns the viewport effect; app accessibility choices select the hard style. The earlier mask measurements describe the pre-migration build, not a new device performance result.
- D14 requires matching the two surfaces over moving artwork and checking the opaque fallback. Measuring rail tint in isolation does not establish that match.
- On iPad, Songs keeps the stacked controller's layout reserve and uses a native inline `UISearchTextField` and native Clear beside the shared actions. Retain the custom Duo field and book hinge gap.
- D07/D18 use the named scroll probe, which records the actual scroll-view ID, viewport and committed offset travel. Use a synthetic selected profile for Compete and no selected profile for the Leaderboards root: on Duo, a selected player makes a launch requesting the Leaderboards tab resolve to Compete. Preserve the trailing scroller's measured bounds and target ID when comparing both entrances.
- The physical Duo now runs the follow-up build `72374f899`; `115a7c76e` is the pre-fix baseline. Installation and launch do not provide scroll measurements. The optimized simulator probe uses Debug fixture hooks that a shipping Release build does not have. Do not substitute a production load test for the fixture comparison.
- Full Rankings' per-scroll title lookup is disabled on the existing Duo vertical bar. It can't explain D18 in that pose; measure the baseline before treating that lookup or the Profile Quick Links updates as the cause of a physical-device hitch.

## Web reference

Source inspected at [`be7722209b1e`](https://github.com/SFenton/FortniteFestivalLeaderboardScraper/commit/be7722209b1e8d8233ef06c25d34d2c02b45fa45). This establishes source behavior, not a native paint or PWA verification.

| Reference | Reusable behavior | Native decision |
|---|---|---|
| [Rivals ready gate and search](https://github.com/SFenton/FortniteFestivalLeaderboardScraper/blob/be7722209b1e8d8233ef06c25d34d2c02b45fa45/FortniteFestivalWeb/src/pages/rivals/RivalsPage.tsx#L195-L244) | Wait for the eligible instrument and combo reads to settle before revealing the page. Find Rival is a player search. | Reuse the UIKit page load gate and modal shell. Display both groups per the owner's explicit choice rather than reproducing the web tab switch. |
| [Full Rankings loading](https://github.com/SFenton/FortniteFestivalLeaderboardScraper/blob/be7722209b1e8d8233ef06c25d34d2c02b45fa45/FortniteFestivalWeb/src/pages/leaderboards/FullRankingsPage.tsx#L136-L195) | An instrument change starts on page one; pagination can keep prior data within the same scope while a fetch resolves. | Preserve request/selection semantics and reuse the native load transition. The loader centers in the current usable pane, not the full window or scroll content. |
| [Artwork compositing](https://github.com/SFenton/FortniteFestivalLeaderboardScraper/blob/be7722209b1e8d8233ef06c25d34d2c02b45fa45/FortniteFestivalWeb/src/components/shell/AnimatedBackground.tsx#L215-L247) | One dim layer covers the shared backdrop; it doesn't stack a second shade under an individual nav group. | Keep the native glass above a single consistent window backdrop. Check the actual paint on both sides of the rail edge and retain the opaque accessibility policy. |
