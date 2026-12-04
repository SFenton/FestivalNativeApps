# Physical iPhone 18 Pro p99 snapshot

Physical observations through 2026-12-02; the Suggestions simulator comparison
below is separate from the new physical measurements. This is not a production
qualification or a claim that all hitches are gone. Binary identifiers below
are executable SHA-256 prefixes, not source commits. The scroll gate is
nearest-rank p99 at 120 Hz-class cadence on **each** of two moving windows;
opening, launch and transition hitches are separate measurements.

## Current state: 120 Hz deep-flick campaign

Status on `users/stefen/ios-perf` at `6ae3a2d23` (2026-12-04). Every page passes
both gates on its latest capture. The sections after this one are earlier history.
Code moves: [IOS_PERF_CODE_MAP.md](IOS_PERF_CODE_MAP.md). Chronological log:
[IOS_PERF_120HZ_LOG.md](IOS_PERF_120HZ_LOG.md).

**Gates** (per run, pooled over every gesture; nearest-rank p99 of target-scoped
frame-lifetime presentation intervals ≤ `1000/120 + 0.05` = **8.3833 ms**):

1. **Contact** (drag-begin → release): graded n must be at least 300, otherwise the
   run is inconclusive. Only the strict static-press, touch-down-ramp and R16
   stationary-hold exclusions apply, and the raw contact figures stay in the report.
2. **Fast coast** (release → the earliest of settle, the modeled 300 pt/s point and
   the first content boundary).
3. Post-boundary, tail, release +400 ms and `masked_late_app_frames` are report-only.

**Workload:** `deep-flicks` through the in-app driver (`FST_PERF_TOUCH_DRIVER`) on the
iPhone 18 Pro against the production service. Thermal state nominal, Low Power Mode off.
Each run is 14 forward and 4 reverse contacts covering 87% of the viewport, with a
10 ms press and a 300 ms gap; finite pages reset to the top or bottom between flicks. The default
release speed is 4,500 pt/s. The exceptions are Notifications (3,800 pt/s), Search
(3,000 pt/s) and Song Leaderboard (3,000 pt/s, stroke `0.74 → 0.10`).

Values are p99 ms / graded n / slow; "—" means the log has no p99, only the counts.
Revisions are the captured build. T20 and T21 used the scorer from before R12
(I28b), and T20–T22 predate the I33 stationary-hold exclusion. Neither rescore
changed a non-dwell verdict.

| Page (`--page`) | Release pt/s | Evidence | Contact | Fast coast | T28 final sweep |
|---|---:|---|---|---|---|
| `songs` | 4,500 | T20 `89d4713ce` | — / 373 / 1 | — / 906 / 1 | PASS 8.3419/342/0; FC 8.3417/905/0 |
| `suggestions` | 4,500 | T21 `89d4713ce` | — / 348 / 0 | — / 2066 / 0 | PASS 8.3415/321/1, 8.3419/322/1; FC 2166/0, 1912/0 |
| `leaderboards` | 4,500 | T20 `89d4713ce` | — / 345 / 0 | — / 2870 / 0 | PASS 8.3420/323/1; FC 2863/0 |
| `rivals` | 4,500 | T20 `89d4713ce` | — / 334 / 0 | — / 2863 / 0 | PASS 8.3419/318/1; FC 2869/0 |
| `compete` | 4,500 | T20 `89d4713ce` | — / 343 / 0 | — / 2863 / 0 | PASS 8.3420/319/0; FC 2864/0 |
| `shop` | 4,500 | T22 `a70154db4` | — / 356 / 1 | — / 963 / 0 | PASS 8.3418/333/0; FC 966/0 |
| `settings` | 4,500 | T27 `ba33b711f` (P4 regression check) | 8.3417 / 306 / 0 | n/a (no fast-coast window) | PASS 8.3421/305/2; FC n/a |
| `song-detail` | 4,500 | T21 `89d4713ce` | — / 365 / 1 | — / 1418 / 0 | PASS 8.3419/330/1; FC 1415/0 |
| `player-profile` | 4,500 | T22 `a70154db4` | — / 367 / 1 | — / 1079 / 0 | PASS 8.3420/341/1; FC 1073/0 |
| `search` | 3,000 | T25 `9c366b49b` | 8.3420 / 371 / 0 | 8.3409 / 97 / 0 | PASS 8.3418/362/2; FC 90/0 |
| `notifications` | 3,800 | T27 `ba33b711f` (P4), ×2 | 8.3417 / 340 / 0; 8.3420 / 337 / 0 | 8.3419 / 2520 / 0; 8.3419 / 2518 / 0 | PASS 8.3420/341/0, 8.3420/343/1; FC 2518/0, 2519/0 |
| `song-leaderboard` | 3,000 | T26 `6c08205f6`, ×2 | 8.3419 / 326 / 1; 8.3420 / 324 / 1 | 8.3416 / 127 / 0; 8.3420 / 180 / 0 | PASS 8.3422/328/3, 8.3419/335/1; FC 126/0, 180/0 |

T28 ran every page on one revision, `6ae3a2d23` (shared + P4 + I33/I34 scorer and plan). **12/12 pages pass both gates, with 0 reset timeouts and no ineligible gestures.** Suggestions, Notifications and Song Leaderboard pass twice. Each T28 cell is graded p99/n/slow, then fast-coast (FC) n/slow; every FC p99 is ≤ 8.3420 ms.

**What moved the gates:** O1b's shared fast-coast hold took fast-coast slow intervals
to 0 on every page. On Suggestions they had been 570 of about 1,500 at 80 Hz. P4's
per-identity Notifications cell reuse took contact from 16.67 ms / 14 slow to
8.342 ms / 0. The remaining fixes were harness and scorer corrections (see the code map).

**Reproduce** (one device workload per host; the script takes the `devcap` lease).
Suggestions, Rivals, Compete, Player Profile and Notifications need an existing
selected profile on the phone; Notifications also needs a populated feed:

```bash
tools/ios_flick_ab.sh --dry-run <commit-or-worktree> <label> --page <page> --workload deep-flicks
tools/ios_flick_ab.sh <commit-or-worktree> <label> --page <page> --workload deep-flicks
python3 tools/live_suggestions_capture.py rescore <capture-dir>   # offline, no device
```

Artefacts go to `apple/build/perf/pro18-120hz-20261203/<label>/` in the operator
checkout. The script exits with 0 for a pass, 1 for a miss and 2 for inconclusive
evidence. Compare A/B arms with the same gestures and device conditions, changing one
thing at a time ([uikit-perf: Native flick A/B](.agents/testing/apple/uikit-perf.md#native-flick-ab)).

## Live Suggestions: physical iPhone 18 Pro

**The shared preference can meet the target; a live pass is not yet repeatable on every drag.** On build
`5d0bc030e`, the worst of three separately qualified p99s was **8.3410 ms**,
against an 8.3833 ms limit. The matched control on `b1ed2b52e` was **16.6695 ms**
on each drag. These were three native 5.1-second drags of the same populated
Suggestions page, up/up/down, with an existing profile and normal networking.
All six windows exceeded the 300-interval minimum, were thermally nominal with
Low Power Mode off, and had one artwork response per window. No publication
response or change notice overlapped these windows; a live rollover is untested.

| Drag | Control: intervals / p99 | Candidate: intervals / p99 | Over budget, control → candidate |
|---|---:|---:|---:|
| First up | 315 / 16.6695 ms | 612 / 8.3403 ms | 293 → 2 |
| Second up | 305 / 16.6695 ms | 611 / 8.3410 ms | 305 → 1 |
| Reverse | 308 / 16.6695 ms | 612 / 8.3407 ms | 308 → 2 |

Core Animation requested a slower interval on most of the control's drags:
916/928 intervals could be matched to desired presentation pairs, and all 916
followed those pairs within tolerance. The candidate matched 1,820/1,835 and
1,815 of those requests fit the 120 Hz budget. Missing swap records remained
unknown; presented intervals always came from frame lifetimes. Total reported
hitch time fell from 33.34 to 16.67 ms, but three first-drag hitches remained
and the worst individual candidate interval was 29.17 ms. This is **not**
a guarantee about every frame, deceleration, power consumption or system state.

The higher cadence has a cost. On the longer **fixture** A/B (same phone, executable
and data), device-wide GPU utilization during complete in-drag sampling seconds
averaged 15.5–17% per control drag versus 30.6–40.3% with the preference (4–5
samples per drag). These are neither app-specific GPU times nor battery measurements.
This is why the preference is passive and contact-only, with motion, power, thermal,
visibility and lifecycle guards rather than a permanent 120 Hz request.

The shared native scroll owner uses one passive, view-bound `UIUpdateLink` per
scroller, only for eligible direct contact. It does not drive content offsets
or request continuous updates. Two controlled physical A/Bs on the same
loopback executable reproduced the gain in opposite orders, with comparable
travel, before installing the normal candidate. A fixture-only prototype
crashed on iOS 27 when setting `requiresContinuousUpdates = false` on a link
without phase actions; it was rejected. The deployed implementation leaves
that property at its passive default.

The normal candidate's observed marker UUID was
`C52C6DA2-BD99-35AD-8ADA-A565097BE141`. Keep the short-drag baseline below
separate: the sustained workload was calibrated on the fixture and applied
identically to both arms, not used to reclassify the earlier short swipes.
Local receipts (relative to the primary repository):
`apple/build/perf/pro18-live-suggestions-prep/live-sustained-{control,candidate}.json`.

The expanded viewport build `cc218202a` also passed its three live drags
(604/611/611 intervals, worst p99 8.3422 ms). A subsequent build with more
reliable observation of loaded virtualized rows and self-sizing (`e96f67e26`,
same frame preference) **missed**: p99 **16.6695 / 8.3420 / 16.6695 ms** in
599/612/592 intervals. The general page observer and the independent Suggestions
delegate markers agreed. Of the 31 intervals over budget, 30 followed the
requested cadence within tolerance; one had no verified desired pair. No
measured interval exceeded its verified requested period by more than 1 ms,
and no frame reported render-server work above budget. All starts were nominal,
Low Power Mode was off, and each drag received one artwork response with no
publication response or notice. These captures do not identify who chose the
slower requests or establish that the observer caused them. Do not rerun
unchanged production workloads until one passes or discard this run.

A separate same-binary **fixture** experiment raised the adaptive minimum from
60 to 80 Hz, still preferring 120 during contact only. The 60 Hz-floor control
passed all three drags; the 80 Hz-floor candidate missed the reversal at
16.6695 ms. Eight 16.67 ms intervals occurred 2.1–5.1 s into that drag, not just
at touch-down. The higher minimum was rejected and never shipped.

### Physical Pro after finger-up (sealed fixture, December 2)

The moving interval here begins at UIKit's release callback when deceleration is
confirmed and ends at `scrollViewDidEndDecelerating`. No display link drives
the list. With the installed renderer and nominal thermal/power conditions,
eight ordinary Suggestions coasts missed 120 Hz p99. Seven remained within a
stable batch; one requested more content. Songs also missed on the same
fixture and phone. No verified Suggestions interval exceeded the requested
presentation spacing by more than 1 ms in the settled reference. This is not a
measurement of the server-backed app.

A faster native flick also exposed a separate positioning bug. After the list
settled at y=3,917 pt, the first continuation increased the scrollable range
by 4,201 pt. UIKit moved the offset to y=8,118 during the nonanimated snapshot
apply; the next forward flick bounced at the new end instead of reading the
appended rows. Restoring the position from a completion corrected the next
turn but still returned from apply at the wrong offset. A synchronous
correction kept y=3,917 both immediately and on the next turn in A/B and B/A
order. The fourth forward flick gained 1,392 and 1,390 pt respectively versus
zero net travel in either control. The hosted regression also caught the old
behavior (2,429 pt under its fixture). This fixes a jump, not the presentation
cadence. Private same-binary evidence is under
`apple/build/perf/pro18-postrelease-20261202/captures/retained-{a1,b1,b2,a2}`.

**Rate experiments, not retained.** A first passive extension never
established a coast arm. Keeping the preference from UIKit's confirmed release
through settlement did increase 120 Hz intervals, but none of eight full-coast
sample p99s met budget (29.17–37.51 ms). A bounded maximum-rate display clock
that did not touch offsets also missed all eight (25.00–33.34 ms). No verified
candidate interval exceeded its requested presentation period by more than
1 ms. The clocks increased measured device-wide GPU utilization during the
coasts; these sparse gauges do not measure app energy or battery drain. Neither
rate change is in the normal app. The separate offset diagnostic saw only
7–8 pt of native travel in the final quarter of an ordinary control coast.
This is genuine slow movement, not an idle interval to discard. Two attempts
to start a separate `UIUpdateLink` phase-action measurement failed before
usable input. Xcode's certificate-trust suggestion was not a diagnosis: the
same installed runner subsequently launched over the paired USB connection
without re-signing, reinstalling it, or changing trust settings. Neither
failed attempt is a cadence result. The subsequent same-binary control,
`UIUpdateLink` phase-action and `CADisplayLink` runs each completed eight real
coasts. The phase-action arm received 213–221 update callbacks per coast but
only 130–138 distinct native position changes. Its eight presented-frame p99s
were 16.67–33.34 ms. A callback is not a new scrolling frame; the extra
update clock was not retained. The private receipts are under
`apple/build/perf/pro18-postrelease-20261202/captures/verified-runner-*`.
Apple documents refresh requests as
[preferences, not guarantees](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays).

### Keeping a fast flick moving across the first page

After fixing the stationary position jump, the compact list still stopped a
fast flick at the old end. In the first timed physical fixture run, ten more
categories were ready **24 ms after the claim**. The first snapshot did not
start until **1,607 ms after the claim**, after UIKit left tracking mode; the
next continuation had the same separation. A separate CPU profile put 20 of
35 sampled main-thread milliseconds in compact item sizing on the first
continuation. Simply claiming from UIKit's projected landing at finger-up
still installed the batch after settlement and did not recover any travel.

The first ten compact categories share one collection cell. Applying the
existing last-three-category prefetch rule when a forward gesture settles
lets the list prepare the next batch before another flick. In A/B and B/A
order, both controls stopped at y=3,917 and the candidates coasted **176 and
90 pt beyond it**. In the product-guarded repeat the batch was installed
361 ms before the next contact and the flick travelled **177 pt beyond** the
old end. The offset did not change during the append. The same eight-command
workloads kept the same generation sequence (10, 20, 30); reverse and
stationary callbacks do not claim a new boundary. These are native **fixture**
results, not a live p99 pass. Private captures: `logical-rest-{a1,b1,b2,a2}`
and `product-settled-{a1,b1,ordinary}` in the December 2 postrelease kit.

A second workload stopped one card earlier, then issued a faster native
flick. Offering the **next** card to the same trailing-three rule rather
than waiting for that card to become visible recovered **640 and 838 pt**
past the old end in opposite-order A/Bs; both controls stopped at the old
end. The batch was installed between flicks with no change in content
offset during application. Both arms still claimed the same two local
continuations. The per-coast p99 target did not pass. Receipts:
`burst-settled-{a1,a2}` versus `burst-next-{b1,b2}`.

Across 24 separate ordinary fixture coasts, every recorded content offset in
the last quarter was on a physical-pixel boundary. That quarter had only
22–24 pixels of monotonic travel in 53–55 nominal 120 Hz periods. The clock
can fire on the intermediate refreshes without a different native position
to display. Keep the full presentation gate; do not score callbacks or
insert duplicate frames.

On the ordinary physical Suggestions fixture, 881 of 887 presentation
intervals could be matched to the built-in display's desired swap interval.
All 881 matched its timing within the scorer's tolerance, including 726
longer than the 120 Hz budget. The other six are unknown, not passes. On
Songs, 886 of 920 matched and 34 were unknown. Neither page had a recorded
Instruments hitch after the first 400 ms in these eight coasts per page.
That distinguishes the slow tail from an app missing a known presentation
deadline; it does not identify who chose each interval. Both signed apps
have the high-refresh opt-in. [Apple's ProMotion guidance](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays)
explains that the app can express a preference, not force a display rate.
Private receipts: `handoff-reference-{songs,suggestions}`.

**Bare UIKit reference.** In one sealed binary, the same gestures scrolled
either Suggestions or an opaque native `UIScrollView` containing only
static markings. Both used the same contact-only rate preference, 402×874
viewport and initial offset; the bare view had no pagination, artwork or
custom scrolling. In both orders, none of 16 coasts per controller had a
sample p99 within 8.38 ms. For the bare view it was 20.84 ms on 15 coasts
and 41.67 ms on one. Its final quarter moved just 21–23 physical pixels
over 54–55 nominal 120 Hz intervals. Twelve input pairs met the comparison
guards; four had frame coverage gaps at an edge of the window. All are
retained. No measured interval exceeded its verified desired period by
more than the scorer's tolerance in either controller; 26 of 1,784 bare
and 38 of 1,782 Suggestions intervals had unknown requests. This reproduces
the slow tail without Suggestions rendering. It does **not** make every
Suggestions hitch a system issue or establish a hard hardware limit.
Receipts: `bare-reference-{stock,native,native-b2,stock-a2}`.

Removing only the backdrop animation's 30 Hz rate preference, without
changing its discrete keyframes, did not fix the coast. At release all eight
windows in both arms witnessed a visible motion with 181 values over six
seconds; the requested maximum changed from 30 to default, but neither arm
had a qualifying per-coast sample p99. The shared artwork policy is unchanged.

### Filtered first-batch identity

With the same catalogue restricted to the four standard charts, the first
ten generated categories produced four visible cards. The old compact list
added later categories to that same cell, growing its ID from four to seven
to ten cards. On the seven-to-thirteen-visible append, the stationary offset
jumped **2,248 pt** (1,943 to 4,191) in both control runs; the following forward
flick bounced to its starting point. With the original group restricted to
the first generated page, its four cards stayed put and later categories
used recyclable continuation rows from the start. In A/B and B/A order,
no append moved the reader; the fourth flick advanced **710 and 705 pt**.
The improved representation also changed when native prefetch requested
the append, so this is not a same-duration p99 comparison. In those two
pairs the first continuation's nonanimated snapshot call took 12–13 ms
instead of 44–45 ms; these are wall times, not frame intervals. The hosted
accessible-card regression failed on the preceding implementation and passed
with the change. Private captures: `filtered-group-control{,-a2}` and
`filtered-group-stable{,-b2}`. This is a fixture finding, not an inference
about the production player's filter settings.

### A flick that reaches an unprepared batch

A distinct, faster fixture workload starts its third flick before the
settled one-card lead was reached. Committing the already-generated page
immediately during deceleration recovered **2,047 and 2,085 pt** past the
old end in opposite-order A/Bs, with no synchronous jump. But in both
candidates the first moving append took about 16 ms, overlapped a **25 ms**
presentation interval and an Instruments GPU-rendering hitch. The controls
installed only at rest. The recovered coasts cover more content; their p99s
are not a matched-latency win. Do not retain the broad immediate commit.
Requesting at the moving logical-card threshold alone still applied after
settlement and did not recover the flick. Keep these separate from the
retained between-flick prefetch. Receipts: `inflight-stock-{a1,a2}`,
`inflight-prompt-{b1,b2}` and `inflight-logical-c1`.

A separate rest-only prototype widened the logical lookahead only after two
recent forward flicks. Its physical run and deliberate reading-pause
control both have native input receipts, but the control/candidate pair
failed the predeclared agreement check between projected and actual
settlement: the candidate stopped 4.333 pt short of projection, one
physical pixel beyond the 4 pt allowance. The deliberate pause correctly
prevented the early claim. The unpaused candidate had 5.78 s between
the second rest and third contact, versus 0.46 s for the control; it
does not establish the gain for a rapid third flick. The cause of the
projection difference is unknown. The prototype is parked outside the normal
build: `recency-product-{a1,b1,pause}`, `recency-qualification` and `rest-product-qual`.

Avoiding redundant work on the unchanged footer shortened the first
in-motion snapshot from 17.2 to 14.2 ms in one pair. Both arms still
overlapped a 12.5 ms GPU-rendering hitch. A shorter snapshot call alone
is not a fix for the visible hitch. The variant remains fixture-only:
`render-footer-{a1,b1}`.

On a distinct fast-release pacing A/B, a passive high-rate hint limited to
the faster part of deceleration met the **first 400 ms** sample budget on
8/8 flicks versus 2/8 without it. It did **not** meet the full-coast gate:
seven candidate p99s were about 25 ms, versus about 20.84 ms in seven
controls. All eight speed handoffs were independently witnessed. The hint
is not in the normal app. Receipts: `speed-handoff-fast-{a1,b1}`.

This result is for the callback-order correction, not the initial proposed
patch. The unmodified trial required the contact hint to still be armed
in `scrollViewWillEndDragging`. On all eight ordinary releases UIKit still
reported tracking, but the hint had already disarmed. Zero coasts exercised
the initial treatment. Keeping the genuine contact eligibility until the
release callback yielded eight witnessed starts and stops in the corrected
arm (`fast-phase-treatment/ordinary-{native,ordered}.json`).

A narrower handoff armed only above one viewport per second and returned
control to UIKit below half a viewport per second. In A/B then B/A order,
5/8 and 7/8 inputs matched the predeclared position, speed and travel
tolerances. All 12 matched candidates met the first-400-ms budget, versus
2/12 controls. On those matched flicks the candidate reported 48 changes
of native offset in the first 400 ms, versus 44–48, so the extra early
presentations were accompanied by actual motion. Across **all** inputs,
including the four unmatched pairs, the first-400-ms counts were 8 vs 1
and 7 vs 1. **Every full-coast p99 was 20.84 ms in both arms.** The ordinary
eight-flick negative never armed. The complete-workload hitch counts did
not improve consistently (6 to 4, then 7 to 11), and whole-device GPU
samples do not establish energy cost. Kept in the fixture, not the normal
app: `screen-handoff-{a1,b1,b2,a2,ordinary}`.

On **Songs**, the same binary and fast gesture driver also showed an
early-only benefit. With 1,512 songs and no publication change, 13 of
16 pairs matched across A/B and B/A. Twelve matched candidates met the
first-400-ms sample budget, versus two controls. The other three pairs
are retained but excluded from this matched comparison. None of the 16
candidate or 16 control coasts met the full budget. Three candidate p99s
were 16.67 ms rather than 20.84 ms in the first ordering; this did not
repeat in reverse order. The candidates had two then one reported hitches
over complete coasts, versus zero in both controls. Do not enable the
shared hint based on its early result. Private receipts:
`songs-screen-handoff-{a1,b1,b2,a2}`.

Spreading exact UIKit fits for the first 43 continuation items over actual
display updates reduced final snapshot time from **16.7 to 4.1 ms** in a
matched comparison against immediate in-motion apply. Count the whole
preparation, not just that call: model-ready-to-applied grew from about
18 to 145 ms, but its largest intersecting presentation gap fell from
25.0 to 12.5 ms, with no overlapping hitch versus a 12.5 ms GPU hitch.
Both arms still crossed the old end. Their third-coast p99s stayed at
20.84 ms; the candidate's worst full-coast interval was 41.67 ms and
there was an isolated 112.9 ms Instruments render-duration sample near
settlement, not a 112.9 ms presentation gap. In reverse order the snapshot
times were 17.8 and 3.3 ms, again with a hitch in the immediate arm only
during that work. The native contact distances differed beyond the
predeclared workload tolerance, so the reverse pair does **not** qualify
as a second matched latency comparison. Neither immediate apply nor these
experimental fits are installed. Receipts: `exact-prefit-{a1,b1,b2,a2}`.

Against a separate same-binary control using the installed `77efd2161`
paging behavior, the designated third flick stopped at y=3,917 in both
orders. The exact-fit arm coasted **1,970 and 1,843 pt beyond that end**
without an offset jump. Both input pairs matched; the recovered coasts
lasted about 3.38 s instead of 1.2 s, so comparing their p99s as though
they covered the same motion would be misleading. The candidates had a
20.84 ms complete-coast p99 each. The 2.9 and 3.9 ms final snapshot calls
had no overlapping hitch, but the **whole** 142 and 133 ms preparation
windows had one 6.2 ms GPU hitch and no hitch respectively. The additional
distance is repeatable; hitch-free preparation and first-frame row painting
are not qualified. The normal app remains unchanged. Receipts:
`stock-exact-{a1,b1,b2,a2}`.

A separate physical diagnostic located the **first new category's song
title** during the third forward coast. In the native offset samples bracketing
the old end (35 pt before to 13 pt beyond), the matching mounted label's
presentation rectangle was wholly inside the clipped viewport: 282 × 18 pt
at effective opacity 1. Its window, rendered generation and context matched
through settlement, 1,903 pt past the old end. Stock stopped at the old end
and installed the next page only afterward; it emitted no such witness.
This is one presentation-layer observation, **not pixel or continuous
visibility proof**, and this instrumented run does not qualify cadence.
Private receipts: `visible-crossing-proof/trial/visible-captures/{prepared-third,stock-third}`.

A second diagnostic counted hits **and misses** on every native offset
callback in the first 250 pt beyond the old bottom. All six candidate
callbacks (8 to 230 pt past it) had a fully mounted next-page title;
the largest gap between bracketing callbacks was 12.62 ms. The candidate
coasted 1,889 pt beyond the boundary. Stock bounced back to its old end:
ten callbacks fell inside the same band during the bounce, but none saw a
new title because the page had not yet been installed. This rules out missing
mounted titles at these sampled positions, not blanks between them or in
the compositor. Private receipts: `visible-crossing-proof/span/{coverage-result,pair-result}.json`.

### Fitting against UIKit's submission deadline

The passive `UIUpdateLink.afterUpdateComplete` trial uses remaining time
on UIKit's callback stack. It neither requests refreshes nor drives the scroll
offset. The original implementation compared `UIUpdateInfo` objects by
identity. It skipped all 16 updates, fitted nothing and fell back to the
ordinary post-settlement append. The corrected trial observed distinct objects
with equal clock values. It used the phase argument synchronously, with the
same headroom, cancellation and timeout gates.

Against the fixed-frame exact-fit candidate, the corrected scheduler fitted
the same 43 items in **57.1 vs 144.8 ms** from ready to installed in a matched
pair. It finished with 2.99 ms before the callback deadline and crossed the
old end without moving the reader during the append. There was no Instruments
hitch overlapping its preparation, versus a 6.62 ms GPU hitch in the control;
the complete crossing coast's maximum interval went from 41.67 to 20.84 ms.
**Full-coast p99 stayed at 20.84 ms.** In reverse order the candidate took
57.8 ms and had 3.18 ms of time left; neither preparation overlapped a hitch.
Release offsets differed beyond the predeclared limit, so this is not a second
matched latency win. The reverse-order complete-coast maximum was 41.67 ms
in both arms. Private receipts: `deadline-{fixed-a1,passive-b1}` and
`deadline-callback-{a1,b1,b2,a2}`. Finishing an apply before a submission
deadline is not proof of when that content was presented.

Against installed paging behavior in the same fixture binary, stock
stopped at the old bottom in both orders. The deadline-aware arm crossed
by **1,897 and 1,946 pt** with zero synchronous offset change. All 43 items
were fitted in each run, the page was installed in 57.7 and 55.2 ms from
readiness, and the callback had 2.52 and 3.73 ms remaining. None of the
four corrected timing runs had a hitch overlapping preparation. This is
a local improvement, not a hitch-free scroll: the two extended coasts
in the stock comparison had four and five reported hitches respectively
and 20.84 ms sample p99. Inputs matched, but the stock coasts were clipped,
so those are not same-travel latency comparisons. Receipts:
`stock-deadline-{a1,b1,b2,a2}`; reproducible fixture delta:
`deadline-callback-physical/tested-deadline.patch`.

**Does inserting the page during the flick cause the remaining hitches?**
A diagnostic installed the same next page after the second flick settled,
without waiting artificially, changing scroll physics or adding a service
read. An off-main digest verified identical ordered category, song, artwork
and row metadata inputs. All four runs had the same old and new lower
bounds and genuinely crossed the old end. In A/B and B/A order the ready
page was installed **503 and 361 ms before** the third contact. Instruments
still reported **three hitches after crossing in each ready run**, versus
four and three when installation happened during the flick. No later page
was installed during any third flick; one ready run did generate the next
local page after crossing. All four complete third-coast p99s were 20.84 ms.
This rules out mid-flick snapshot insertion as a *necessary* cause. It
doesn't establish the cost of insertion or identify a particular row as
the cause: neither pair met the 10% post-cross travel match, and first-order
contact travel also differed. All 15 hitch presentations across these four
full coasts occurred when consecutive verified desired intervals differed
by at most 1 ms; a rate transition at presentation wasn't necessary either.
Diagnostic only: `preinstalled-runway/result-{1,2}.json` and
`preinstalled-runway/runway-rate-context.json`.

A separate diagnostic recorded only time intervals for actual continuation
cell providers, `willDisplay` callbacks and image assignments on tiles
attached to the list. In each arm there were two post-cross hitch
presentations. In one lifetime a cell bind and an image assignment both
occurred; in the other, **none of the measured callbacks occurred**.
Neither hitch lifetime in either arm overlapped a `willDisplay` callback.
New-row provider calls still occupied 49 ms across 16 calls in the
on-demand coast and 63 ms across 15 calls in the preinstalled coast
(maximum individual calls 3.92 and 5.79 ms). These are wall times, not
additive GPU costs. Binding is a measurable cost, not a sufficient
explanation of the remaining hitch labels. The diagnostic arms also
differed in release position; this was not a latency A/B. Numeric evidence:
`continuation-bind-witness/result.json`.

The faster gesture was also run on the **already populated Suggestions
page versus the nearly empty UIKit scroll view**, using the same signed
binary, driver and coordinate (y=3,917). The first pair met all contact,
speed, travel, duration and frame-coverage checks. After crossing,
Suggestions had two reported hitches totalling 13.76 ms over 237 intervals;
the static control had none over 233 intervals. In reverse order the counts
were five and zero, but the static trace had a 37.24 ms unobserved window
edge, so that comparison remains descriptive. All four complete third-coast
p99s were 20.84 ms. This distinguishes remaining content-scene hitches
from the adaptive tail; the static view changes the whole scene and does
not identify a particular row, material or artwork layer as the cause.
Receipts: `fast-runway-native-reference/result-{1,2}.json`.

The spatial check on four previous deadline-aware coasts retained all
14 Instruments GPU-rendering hitch lifetimes. All 14 had confirmed display
swaps; none overlapped the actual snapshot apply. In three runs, presentation
samples bracketed similar positions about 550 pt **before** the old bottom
and 1,320 and 1,850 pt beyond it. The fourth had a different pattern. Three
of the four coasts stopped inside the 1,500–2,000 pt band, so it is not a
fully traversed comparison band in those runs. A bracket is two observed
offsets, not an exact position, visible row identity, or cause. Private tool
and evidence: `spatial-hitch-evidence/{spatial.py,report.json,findings.md}`.

**Middle-row clipping trial.** Giving the two already rectangular clipping
layers an explicit radius of zero did not earn a change to the shared card.
In a foreground UIKit test, control and candidate produced identical RGBA
pixels for middle → first → last → middle reuse. The test also proved that
the different corner states actually painted differently; a detached layer
render had failed that sensitivity check. Existing row geometry, reading order
and rebinding tests passed. On the physical Pro, an actual middle row about
to display during the third coast witnessed two treated layers, versus zero
in control. Each arm still reported two post-cross hitches and 20.84 ms
complete-coast p99. The largest observed gap was 41.67 ms in the candidate
and 20.84 ms in control, but finger-contact distances were outside the
predeclared match, so this is not proof of a regression either. The repeat
gate failed; the trial remains disabled. Receipts:
`rectangular-middle-physical/{first-result,pixel-result}.json`.

A diagnostic removed the **decorative backdrop only**, keeping the same
populated rows, row covers and native chrome. The regular arm had a visible
moving artwork slot at contact, release and settlement; the flat arm had an
opaque backing and no artwork or cover slot at those boundaries. A/B gave
four versus zero post-cross hitches, but the flat capture had a 37.32 ms
unobserved edge and the workloads did not match. In the **matched reverse
pair**, the regular scene had one hitch (8.40 ms), the flat scene three
(23.71 ms total). All four complete third-coast p99s stayed at 20.84 ms.
This does not isolate a particular blend or prove decoration is free; it
does rule out removing the backdrop as a reliable remedy. No user setting
or normal appearance changed. Receipts: `preinstalled-backdrop-reference/result-{1,2}.json`.

The three suggested locations were also checked on seven separate captures
of preinstalled, normally decorated content with the same ordered-content
digest. A confirmed hitch had to be bracketed by native samples wholly
within 75 pt of the proposed location, with gaps at most 25 ms. All seven
fully traversed the pre-edge band around −550 pt without an observed hitch
there. The +1,320 pt band had a confirmed hitch on four of seven eligible
traversals. All three fully sampled traversals of the +1,850 pt band had a
confirmed hitch there; the other four were incomplete or sparse, not misses.
These are retrospective location checks, not proof of a content or timer
trigger. Receipts: `spatial-hitch-evidence/held-out-report.json`.

A further diagnostic shifted only the **second setup gesture**. The signed
app and first 20 categories were unchanged; the original XCTest attachment
in every arm still recorded the same 8,500 pt/s command for the third flick.
The third releases moved by 280 and 554 pt. In the first pair both late
bands again contained a hitch at the shifted content position rather than
at the original elapsed time. In the reverse pair the shifted flick had
none in the +1,320 pt band, and the unshifted flick did not fully sample
the +1,850 pt band. The 10% contact-travel guard failed in both pairs, and
frame-edge coverage also failed in the first. **Neither pair qualifies to
distinguish a content location from a timing trigger.** Do not special-case
a row or change the full-coast gate based on this finding. The four complete
third-coast sample p99s stayed at 20.84 ms. Receipts:
`shifted-runway/result-{1,2}.json`.

The deadline-specific visibility probe saw a new mounted title at six
callbacks but its first strict through-settlement check was inconclusive:
the model had generated 30 categories while the screen still showed 20.
Retain that result. A separate prospective run checked equality of the
actual installed category and song values, not just identifiers. In that
run the model and screen both remained at 20; the original strict check
also passed. All six samples from 17 to 239 pt beyond the old bottom had a
valid mounted new title. This run did not exercise the pending-successor
case and neither diagnostic captured pixels or qualified cadence. Receipts:
`visible-crossing-proof/{deadline,rendered-prefix}`.

A separate Time Profiler capture of the **fixed-frame** candidate attributed 24 ms of sampled main-thread
CPU to exact item preparation over 139 ms of wall time. Heading fitting
accounted for 14 ms inclusive and heading construction for 8 ms inclusive;
row construction accounted for 2 ms. The final snapshot used 4 ms of
sampled main-thread CPU. These are sampled stacks, not additive frame
durations. Target the heading path or defer work when UIKit has little
submission time left; do not alter row heights to improve this metric.
Diagnostic only: `stock-exact-prep-profile-retry`.

That profile also sampled 8 ms of heading construction **after** the first
continuation was installed. A separate trial reused the very same heading
views that had been fitted. Seven requested headings were constructed again
in the control and all seven were reused in the candidate. Both installed
the same 8,118 pt lower boundary and crossed the old end. There was no
demonstrated presentation gain: both designated coasts had 20.84 ms sample
p99, a 41.67 ms maximum gap and one reported hitch. The inputs passed the
input check but not the realized-workload match, so even these observations
do not establish equivalent latency. Do not retain extra views merely to
reduce an allocation count. Receipts: `fit-heading-{create-a1,reuse-b1}`.

The same CPU profile sampled 53 ms inside continuation cell binding after
the append, including 33 ms constructing previously unmounted song rows.
One fixture variant shared a recycling pool between standard nonwrapping
metadata layouts, leaving rival/chip and accessibility layouts alone.
It did not reuse a single row **across** layout kinds during the designated
third flick. All six cross-kind reuses occurred on the eighth gesture.
Neither arm changed the 8,118 pt lower boundary or reported a stale spoken
title prefix/row identifier, but the third inputs differed in release
position and cannot be compared for latency. The trial is not retained:
`row-pool-{stock-a1,shared-b1}`.

### Production-backed coast confirmation (December 2)

The first normal developer-signed Release measured here contained the append fix from `b3cd932e8`
and passive release/settlement signposts (image `EDDACEAF-6317-3AF3-A15A-A15E82556814`).
One bounded recording on the USB Pro used the existing profile and normal
networking: three actual flicks, no forced refresh or production route grid.
The coasts lasted 2.59–2.60 s and travelled +875, +875 and -863 pt. All three
sample p99s were **20.84 ms**. They contained **219, 201 and 203** distinct
presentation intervals; none reached the predeclared 300 per coast. These are
descriptive results, not a 120 Hz qualification. Do not pool the coasts or
repeat the same production workloads until a passing result appears. The
private aggregate is `apple/build/perf/pro18-postrelease-20261202/ordinary-live-confirmation/observed.json`.

The latest live recording used Release `606e2f871` plus the passive witness,
image `13E7E2D7-88BB-38DD-B695-7292AE8163B6`. Its single bounded repeat
kept the existing profile and normal service traffic. Three complete
coasts had 217, 201 and 198 intervals; all three sample p99s were **20.84
ms**, again descriptive only. One first continuation was installed, but
the new grouped-prefetch path did not claim it in this recording. The
640–838 pt crossing gain is therefore established on the matched physical
fixture, not independently on this live profile. Private aggregate:
`apple/build/perf/pro18-postrelease-20261202/continuity-live-confirmation/observed.json`.

The current normal installation also includes the filtered first-batch fix:
`77efd2161`, image `2279D8F4-2527-369A-81BC-05280C6D99FB`. It was
installed in place without generating another production workload. The
previous live figure is not a measurement of this later build.

### Remaining scrolling destinations (December 2)

The Pro exercised all 29 inventory entries against hashed, device-local fixtures.
All **25 moving screens** passed both full **programmatically driven** windows in
both arms: 50 candidate windows, 34,487 intervals, worst p99 8.3422 ms; 50 control
windows, 34,684 intervals, worst p99 8.3422 ms. Bands, Licenses and the selected
Settings topic fit this viewport; Home redirected to Songs. These four are not
scroll passes. The display-link driver does not activate the finger-drag policy,
so equal fixture results establish regression coverage, not 25 live native passes.

With actual native input on the final **isolated fixture renderer**, Songs and
Item Shop each qualified on three independent windows (worst p99 8.3420 ms for
both). Full Rankings and Privacy Policy yielded some qualifying windows but not
three valid drags including a reversal. The isolated Global Search journey did
not verify its results viewport. None of those was counted as production
coverage. Ordinary observation on the real server-backed build generated no
navigation or gestures and witnessed no other named pages.

The normal app used for that contact inventory was source `e96f67e26`, Mach-O UUID
`9E1FFE7A-A3E3-39FA-AF35-10855C29EFB6`. The [passive recording and offline
merge instructions](.agents/testing/apple/uikit-perf.md#scripted-hardware-stress)
allow separate normal-use sessions to accumulate evidence without a production
route/load sweep. The private local per-route ledger in the primary repository
is `apple/build/perf/pro18-live-suggestions-prep/qualified-page-witness/route-coverage.json`.
On this build, 1/3 measured live Suggestions drags qualified at the target and
the other 24 moving pages lack live native observation: **no all-live pass**.

**First server-backed native-drag baseline (December 2).** With operator approval the
normal all-up Release `b1ed2b52e` replaced build 245 **in place**; the existing
profile produced hittable Suggestions rows. Starting the standalone XCTest runner
first and then launching the signed normal bundle under Instruments worked on the
USB Pro, even though attaching to its already verified PID did not. No fixture
origin, forced refresh, frame-rate driver or new profile was used. Every measured
window ran from the collection's native drag-begin marker to release, not through
deceleration or XCTest waiting. The marker image matched the installed binary UUID.

| Live drag | Presented intervals | p95 | p99 | Over 8.3833 ms | Instruments hitch time | Marked arrivals during drag |
|---|---:|---:|---:|---:|---:|---|
| First up | 160 | 12.50 ms | 33.34 ms | 28 (17.5%) | 20.84 ms (2 hitches) | 1 artwork response |
| Second up | 136 | 16.67 ms | 33.34 ms | 74 (54.4%) | 0 ms | None |
| Reverse | 135 | 16.67 ms | 33.34 ms | 77 (57.0%) | 0 ms | None |

**No 120 Hz qualification:** all three observed sample p99s exceeded budget, and
none reached the minimum of 300 intervals per drag. Thermal state was nominal and
Low Power Mode off throughout the three recorded starts. No publication response
or change notice overlapped these drags. Artwork timing alone does not establish
causation; an over-budget interval is not automatically an Instruments hitch.

The 20/20 result below was driven motion on a loopback
fixture. Even on that fixture the separate native-pan experiment did not hit 120 Hz
p99. Do not compare the two as if the data source were the only change. The folded
Duo recording is not a Pro baseline either.

1. Verify the USB Pro, installed FST version/build, running container and Instruments
   target. Leave the existing profile, network and accessibility settings alone.
   Record the actual build; do not attribute an all-up observation to the superseded build.
2. Observe one populated Suggestions list, with three native drags: first traversal,
   continuation, reversal. Keep the naturally occurring artwork and publication
   work enabled. No forced refresh, induced latency, search, synthetic notice, route
   sweep or run-until-it-passes loop.
3. Report the presented-frame p95/p99, sample count, fraction over 8.3833 ms, worst
   interval and Instruments hitch time for each gesture. Count artwork completions,
   publication responses and socket notices **inside** the measured motion. If none
   arrive, that workload remains untested. On a build without event markers, overlap
   is **unknown**, not zero. Short windows are descriptive, not qualification.
4. If a repeatable miss appears, distinguish a native refresh-rate choice from
   app or render-server work, then profile the implicated phase separately. Reproduce
   with the same gestures on a fixture, change one thing, and confirm on-device
   against a comparable live observation before keeping the change. A coincident
   response alone does not establish cause.

The [capture command](tools/live_suggestions_capture.py) uses a separate test runner.
It never installs FST. Raw Instruments and XCTest data stays temporary on the host;
the retained result is a per-gesture timing and event-count report.
The locally signed, previously deployed all-up **control** with arrival markers was
`b1ed2b52e` (arm64 UUID `D08A22DB-0565-3D37-A22F-29033DB28AB9`, executable
SHA-256 `837265e2493a7dbc70a71356a0546669b8fd2d4e57c04118a23c8180d12ec581`).
Use the marker image UUID, not just `0.1.0 (1)`, to match a recording to it.
The standalone runner moved rows on three loopback-fixture drags and issued no
swipe on the wrong page. Neither check is a production timing result.

On the USB Pro, the separate `open-tab` setup launched the installed build 245
(`2610.20.01`) and verified hittable Suggestions rows using the existing profile. CoreDevice
and XCTest could operate it, but Instruments could not resolve the verified running
PID. An Instruments-owned launch did not produce both a running XCTest target and an
attributable frame trace. No p99 or hitch result was established **for build 245**.

## December 1 follow-up: fast Suggestions scrolling

**Final result:** The signed Release comparison app `1f9bd8470a27` (product
source `5221c6cd0`) passed the
8.3833 ms threshold in **20/20 full driven windows** on the physical iPhone
18 Pro. The largest of the 20 p99s was **8.3422 ms**. There were still
individual late frames (78 of 14,443 intervals); this is a per-window percentile, not zero hitches.
No experiment switch, scroll-speed reduction or spinner exclusion was used.

| Final product workload | Complete windows | Worst p99 |
|---|---:|---:|
| 2,500 pt/s, unchanged-publication notices | 6/6 | 8.3422 ms |
| 2,500 pt/s, publication 7 → 8 in window one of each run | 6/6 | 8.3421 ms |
| 2,500 pt/s, reverse every 1.2 s | 4/4 | 8.3422 ms |
| 900 pt/s, unchanged-publication notices | 4/4 | 8.3420 ms |

During each of the three generation changes, the first window contained a real
socket notice, publication check, catalogue, selected scores, rivals response
and 59–61 artwork responses. The replacement list was populated and the phone
was thermally nominal. This is optimized production **code** using real HTTP
and WebSocket connections to a synthetic on-device server, not a production
player, retail build or whole-app qualification.

The page now discards the displayed mix **before** UIKit can
rebuild old cards against a new publication. A failed replacement now offers
Retry instead of leaving the old mix as a successful result. Songs only
observes and sorts the catalogue for presentation while its page is visible;
it re-reads the latest revision and re-establishes observation on return.
The existing Suggestions reload arc requests the display's preferred rate
only while replacing visible content, not during the initial load or after
the list returns, and not in Low Power Mode or with Reduce Motion. There is no
extra display link. Stale-mix reset alone missed at 16.67 ms twice; adding
visibility-scoped Songs observation without the arc still missed twice.
The same-binary diagnostic control that retained the old mix missed while
three independent runs with the reset passed. The table above measures the
flag-free implementation, not that prototype.

**Why some repeats had a 400 ms bad stretch:** the timer could enter
content-in before UIKit delivered the previous spinner-out completion. That
completion set the collection's ancestor back to hidden until the *new*
animation finished, even though the result was already interactive and
exposed to accessibility. A hosted test using a slower layer clock reproduced
the old hide and failed before the fix. In a separate instrumented physical
A/B, one control recorded the stale hide during rollover and missed p99
(23/696 late). With the obsolete callback rejected, the same event occurred
but did not hide content, and the window passed (5/712 late). An independent
control where the race did not occur also passed. Only the current render may
finalize visibility; spinner hold, fade durations and reduced-motion behavior
remain unchanged.

The compact phone also updates a changed loading footer without reapplying a
stable list snapshot. With the phone renderer scoped away from iPad, the
footer change alone reached 19/20 windows; the remaining rollover reached
25 ms p99. It was not accepted as a substitute for fixing the visibility race.

**Actual finger input is separate.** On the final product source, eight of eight
native pans on a stable generation reached the list, with one continuation
claim. Contact p99 was 16.67 ms; coast p99 was 16.67–33.34 ms. In a separate
[native rollover](apple/build/perf/pro18-p99-iteration-20261201/settled-native-rollover/first-gesture-timeline.json),
the first 700 ms contact received the notice at 103 ms and publication check at
187 ms. Its two 16.67 ms gaps began at 16 and 32 ms, **before** that traffic;
both matched the display's requested interval. The scores, catalogue and rivals
responses arrived after that coast settled. Seven of the eight issued drags
produced a list pan in this run. Neither recording is a native-touch 120 Hz pass.

### Intermediate renderer results

`dc39481cc` recycles individual song rows after the first ten compact categories.
The first batch still uses its original cards and entrances. Regular-width and
accessibility-size lists still use wrapping cards. The change is on the local
performance branch, not in the retail app.

On the physical 18 Pro, the pre-change renderer missed both full 2,500 pt/s
windows at **16.67 ms**. Switching the layout off and back on in one comparison
executable (`541b27fc7`) reproduced **16.67/16.67 → 8.34/8.34 ms**.
The row-only renderer (`0eeac1f67`) then passed **all six fast windows across
three launches**. Each window received a WebSocket notice, checked publication
and completed 30–46 artwork responses during motion. The signed Release
comparison used the same `5eb3f59f6` loopback archive, 1,512 songs, 6,048 scores,
108 covers and response delays. This is not a production-account result.

| Row-only executable, no Time Profiler | First p99 | Second p99 |
|---|---:|---:|
| 2,500 pt/s, three independent runs | 8.34 ms each | 8.34 ms each |
| 900 pt/s, two independent runs | 8.34 ms each | 8.34 ms each |
| Fast with reversals every 1.2 s, first run | 8.34 ms | 8.34 ms |
| Same reversals, repeat | 8.34 ms | 16.67 ms (8/715 late) |
| Same reversals, third candidate run | 8.34 ms | 8.34 ms |
| Publication 7 → 8 during first window | 16.67 ms | 8.34 ms |
| Same rollover, repeat | 33.34 ms | 16.67 ms |

The third reversal run was bracketed by the exact pre-change binary on the
same phone. Both controls missed their second window (11/731 and 9/739 late).
The one candidate miss is not a new reproducible reversal regression, but the
candidate did **not** pass every reversal.

**The row-only misses were not equivalent.** In a separate native-input
recording, all eight contacts had a 16.67 ms p99. All 12 over-budget intervals
in 635 contact intervals began in the first 33 ms and matched the interval
between the display's requested presentation times. Coast p99 was 16.67–33.34 ms.
No contact samples were trimmed. The gestures claimed one continuation from
the tenth category; they are not substitutes for the driven 2,500 pt/s test.

During a diagnostic rollover, **14 of 18** over-budget intervals in the first
window began with the collection hidden or at zero opacity under the required
reload transition. The scroll driver still changed the offset. Other gaps
were real visible delays: the main thread also sorted and rebuilt the offscreen
Songs catalogue. The full window still fails; neither excluding the spinner
nor disabling its transition is an acceptance test.

**Rollover experiments that did not suffice.** Deferring hidden Songs presentation
removed all its sampled `recompute` time in the first profiled window (124 ms
before, including 51 ms in `SongCatalogSort.sorted`; zero samples after), but
the low-overhead rollover p99 still measured 16.67 and 33.33 ms on repeat.
The next late-frame stacks included fitting and attaching the replacement
Suggestions cards. Splitting the replacement batch into individual card cells
missed at 16.67 ms twice. A preferred frame rate on the visible reload arc
didn't pass either. Combining it with hidden-page deferral gave 9 late
intervals in each first window (733 and 728 intervals; at most 7 may be late).
Waiting for the gate to expose the list before allowing pagination also missed;
it introduced a change of travel direction on a nominally straight scroll.
None of these is a 120 Hz rollover fix.

**UI qualification.** The navigation journey taps a named song in an individual
continuation cell and compares the Song Detail title. The mixed-chart filter,
incremental loading, artwork accessibility and live Large → AX5 → Large card
layout checks passed. The iPad's regular-width audit and Filter action passed.
At 375 × 1,210 pt the iPad audit reported possible Dynamic Type clipping of
the system “Suggestions” navigation title, not a row. The [pre-change](apple/build/perf/pro18-p99-iteration-20261201/baseline-ipad-window/compact-profile.json)
and [scoped candidate](apple/build/perf/pro18-p99-iteration-20261201/ipad-pair-scoped-repeat/compact-profile.json)
runs flagged the same label at the identical 111 × 24 pt frame. This remains
an open finding, not a waiver or a compact-iPad audit pass.
Compact iPad initially adopted the phone's flow layout and the audit reported
unattributed potentially inaccessible text. In a same-simulator comparison,
the original first card landed at y=102 pt but the phone renderer's card was
at y=−1,617 pt. Keeping the original iPad renderer restored y=102 pt and
removed that additional finding twice, without adding an accessibility waiver.

[Final source and fixture hashes](apple/build/perf/pro18-p99-iteration-20261201/qualification.json)
· [per-window measurements](apple/build/perf/pro18-p99-iteration-20261201/measurements.tsv)
· [late intervals vs. requested cadence](apple/build/perf/pro18-p99-iteration-20261201/late-intervals.tsv)
· [final native contact and coast](apple/build/perf/pro18-p99-iteration-20261201/release-settled-native/report.json).

## December 1: Suggestions on the physical 18 Pro

**Fixed a native pagination burst, not the whole frame budget.** In eight
XCTest-driven pans on a populated Suggestions tab, one visible ten-category
batch claimed **16** continuations in **266 ms**. The backing list went from
10 to 157 categories even though the same tenth category was still the
visible boundary. Checking the visible index alone reproduced the burst.
`d0a6ae018` ties each request to the mix, batch, filter and visible instruments
in the **installed collection snapshot**. The same eight gestures now issue
**one** continuation and reach **20** categories, in two independent runs.
The [before](apple/build/perf/pro18-suggestions-20261201/native-boundary-off/boundaries.tsv)
and [after](apple/build/perf/pro18-suggestions-20261201/release-native-boundary/boundaries.tsv)
receipts record the claims, not inferred fetches: generating suggestions is local.

**What was live:** a signed, optimized comparison app on the actual 18 Pro,
with native materials, fades, artwork, real HTTP transfers and the production
anonymous WebSocket client. The server and selected profile were synthetic:
1,512 songs, 6,048 scores and 108 distinct cover images. The socket delivered
a notice during each driven window. An unchanged generation re-read publication;
a changed generation also reloaded the catalogue, scores and rivals. API replies
had 80 ms fixture delay; covers arrived with 0–160 ms delay. No personal
production profile was selected, and the retail app was not replaced.

| Final Suggestions tab workload | First p99 | Second p99 | Late / total, by window |
|---|---:|---:|---|
| Standard, 900 pt/s | 8.34 ms | 16.67 ms | 6/716 · 13/726 |
| Fast continuation, 2,500 pt/s | 16.67 ms | 16.67 ms | 25/701 · 38/692 |
| Fast, reversing every 1.2 s | 8.34 ms | 8.34 ms | 4/718 · 7/710 |
| Fast, publication changes during window one | 16.67 ms | 16.67 ms | 26/688 · 34/687 |
| Publication change, independent repeat | 16.67 ms | 16.67 ms | 28/703 · 33/690 |

These are complete low-overhead programmatic scroll windows, **not** pooled
samples. Actual finger-path automation was separate and did not request 120 Hz:
on the first fixed [native run](apple/build/perf/pro18-suggestions-20261201/release-native-boundary/report.json),
all eight contact p99s were 16.67 ms; coast p99s ranged from 16.67 to 33.34 ms.
Short contact windows include display ramp-up, and coast includes deliberate
variable refresh. Neither should be substituted for sustained-scroll p99.

**Attribution and retained changes.**

- An earlier 108-song fast run missed on first traversal even with no socket
  notices (30/714 late). With unchanged-generation notices, it missed at
  16.67/16.67 ms; the largest gaps did not coincide with the two publication
  responses. Notification timing alone does not explain the stutter.
- `a8673159d` moves the mutable generator onto one serial actor per source;
  it also shuffles candidate indices instead of copying whole songs and scores.
  At large-library scale, matched Time Profiler windows moved **111/93 ms**
  of sampled `getNext` work off the main thread (candidate: **0/0 ms on main**).
  Full output fingerprints matched for 901 categories across three seeds and
  two mixes each. That removes a source of UI blocking, not every hitch:
  card creation, self-sizing and cell attachment remained in the late-frame
  stacks. Two-card grouping and alternate card layouts were not retained.
- Overlapping catalogue requests were real, not thumbnail lookups. Without
  sharing, a rollover on the tab returned the same **403,560-byte** catalogue
  three times. `bf5e65ae8` shares only a pending same-revision read; sequential
  revalidation, cancellation and publication checks are preserved. The final
  two runs transferred the catalogue **twice and once**, respectively; the
  selected scores and rivals still loaded. This did not make rollover pass p99.

**Broader p99:** the previously unrun bounded-board fixture binary `7ef5df2d0`
[completed all 29 destinations](apple/build/perf/pro18-suggestions-20261201/bounded-inventory-grade/per-pass.tsv):
**24/25** moving pages passed both windows. The first standalone Leaderboards
scroll missed at 16.67 ms (14/704 late); its second passed at 8.34 ms, and
four nonmoving routes remain unscored. Build 35 is **not** cleared for a live
rerun. A separate [ordinary anonymous production navigation on installed build 33](apple/build/perf/pro18-pages-20261128/evidence/pro99-loaded-render-1201-130801/results.json)
confirmed the Duos song-board miss again (16.67/8.34 ms); returned Song Detail
passed both at 8.34 ms. There were 15 service and 32 image replies before
sealing, **zero** new admissions during scroll. This was **not** production
Suggestions evidence.

[Physical measurements](apple/build/perf/pro18-suggestions-20261201/physical-results.tsv)
· [main vs worker samples](apple/build/perf/pro18-suggestions-20261201/generator-sample-ms.json)
· [arrival timing](apple/build/perf/pro18-suggestions-20261201/arrival-offsets.json).
Raw captures are ignored local artifacts under the operator checkout.

## Current standing

- **Accepted fixture baseline `047012c92`:** 25/25 moving destinations passed
  both windows, with 102 late intervals out of 34,779 and maximum per-window
  p99 8.3421 ms. Three fitting screens and the Home redirect are unscored.
  The signed fixture executable is not proof of live selected-profile behavior.
- **Newer candidate `a5a188f15`:** 25/25 moving fixtures passed twice
  (93/34,716 late), but its corresponding live build 33 **failed** the first
  real Duos song-board scroll: 16.67 / 8.34 ms p99, 9/677 and 0/696 late,
  at 25 rows and 2,091 pt range. No requests were admitted during the windows.
  The real returned Song Detail passed both scrolls. A single observed Duos
  opening's maximum flagged hitch was 16.67 ms, versus 62.50 ms on the
  earlier build 23 observation; this does not repair the scroll miss or prove
  hitch-free opening.
- **Later bounded first-page work:** the retained fixture (`7ef5df2d0`) and
  service comparison (build 35, `f1c8fab0b`) both passed local
  `codesign --verify --deep --strict` on December 1, and their executable
  hashes match the build logs. The later physical fixture gate passed 24/25
  moving routes, so build 35 has no production p99 result.
  Earlier first-page experiments have separate receipts: one full-page-fit
  fixture missed its first scroll (16.6694 / 8.3412 ms); a mounted-page
  experiment passed twice (8.3419 / 8.3419 ms). Neither qualifies the final
  bounded candidate.
- **User report:** the physical network fixture reproduced fast-scroll
  stutter and isolated a pagination burst. A populated production-account
  session has not been measured; it is not qualified by the fixture results.

## Destination inventory

The 29 destinations below are the fixture inventory. All 25 moving entries
passed twice on `047012c92`; the other four have no independent scroll score.
The 13 prior public/local-content observations are **scoped results across
different builds**, not 13 passes on the latest candidate. They use populated
content where applicable and sealed moving windows; do not count superseded
builds 24–26 or the earlier unqualified Search attempt.

| Scope | Destinations and prior observation |
|---|---|
| Public or local content in a live process: 13 | Leaderboards overview, Songs, Full Rankings (Lead), Song Detail, Song Leaderboard (Lead), Song Band Leaderboard (Duos), Band Rankings (Duos), Item Shop, Settings (local content), Privacy Policy (local content), Global Search **Songs scope only**, Full Combo Rankings (Lead + Bass), Song Paths (Lead/Expert text path). Each has a prior passing pair; build 33 subsequently missed the first Duos song-board scroll. |
| Fixture only: 12 | Compete, Player Profile, Statistics, Rivals, All Rivals, Rival Detail, Rivalry, Suggestions, Player Bands, Band Detail, Player History, Notifications. Populated live qualification needs an approved non-personal profile or band and an authorized safe workload. |
| Unscored: 4 | Bands, Licenses, Settings instrument topic (fit without independent scroll); Home redirects to Songs. |

Search's All-scope query returned songs but no players or bands in the settled
model: it is **not** a qualified mixed-results scroll. The service-backed
records measure app-driven motion after network admission was sealed, not a
full retail finger-scroll or continuing network delivery. A separate Songs
decode-overlap probe demonstrated app-side cover presentation from retained
bytes during motion, not CDN delivery during scrolling.

## Foreground and opening remain open

Scroll p99 does not score launch, navigation, mounting or other foreground
phases. In the accepted baseline inventory the largest pre-scroll hitch was
61.80 ms at scene creation. Public build 23's Duos opening had a 62.50 ms
flagged hitch; build 33's observed Duos opening improved, but its first motion
window missed. The earlier public Lead board transition fell from 229.21 to
16.67 ms in a matched comparison, while another Detail push still hit 58.34 ms.
These are individual trace observations, not population percentiles.

## Suggestions simulator comparison — not a physical p99 result

The folded 466 × 678 pt Duo simulator ran an optimized build with 108 synthetic
songs, 432 scores, staggered cover arrivals, and a 2,500 pt/s scroll through
continuation batches. `62b123eb4` prepares newly appended card views before the
collection needs them and avoids requesting already decoded covers. Across the
instrumented cold passes, main-thread turns over 8 ms went from **36 and 47**
to **16, 18 and 16**; the worst turn went from **18.39–19.29 ms** to
**14.72–15.22 ms**. This spreads work rather than removing all of it: cold
run-loop p95 rose from **0.77–0.83 ms** to **2.71–2.79 ms**.

The before sample put 30 of 43 collection stacks in cell preparation; 15
reached Suggestions card or row construction. Main-thread CPU over ten seconds
was **968–1,029 ms before** and **1,011–1,057 ms after**. Lookahead artwork
requests fell from **1,643–1,682 to 11**; these count app requests, not network
transfers. The fixture reused four cover images across the 108 songs, so it
does not establish performance on a cold library of distinct covers.

The render-service CPU and GPU data are simulator-host measurements. Aggregate
GPU time was **116 vs 115 ms/s** in the instrumented comparison and **132 ms/s**
in the lower-overhead candidate runs; there is no demonstrated GPU win.
Those repeat runs still had cold turns over 8 ms (24, 37, 40), and their
reverse passes peaked at **23.64–33.03 ms**. The guest app Time Profiler stream
did not return usable samples; the [exported Instruments trace](apple/build/perf/suggestions-simulator-20261201/suggestions-render-profiler/time-profile.xml)
is `SimRenderServer`, not the app. Use the [per-round evidence](apple/build/perf/suggestions-simulator-20261201/)
for comparison. The simulator runs do not establish that the reported live
Suggestions stutter is fixed.

### Distinct-cover reversals

`09b8980d4` limits advance card construction to the newly appended batch and
discards it when the page, filter, batch or scroll direction changes. A second
fixture gives all 108 songs different URLs **and** different decoded images.
With direction reversals every 1.2 s, the median across six 10 s windows per
arm fell from **525 to 473 ms of main-thread CPU**, **596 to 565 ms of process
CPU**, and **0.96 to 0.75 ms for run-loop p95**. Simulator render-server CPU
fell from **2,094 to 1,995 ms/window**; host GPU time was effectively unchanged
at **121.6 vs 119.9 ms/s**.

The worst reverse turn did **not** improve consistently: the three instrumented
rounds were **10.84 / 22.35 / 9.07 ms** before and **11.07 / 15.78 / 16.25 ms**
after. Three lower-overhead candidate rounds still reached **24.13 / 22.15 /
12.95 ms**. Filter and page-departure probes each recorded one cancellation.
This is evidence of less CPU work, not a physical frame-pacing verdict.
[Per-round receipts](apple/build/perf/suggestions-simulator-20261201/distinct-art/)
include the unchanged comparison and both interruption runs.

## November 30 handoff (historical)

1. Establish the exact source, executable hash, signing/install receipt and
   active build before testing; do not treat an artifact hash or fixture
   result as device acceptance. Preserve existing unrelated work.
2. With the approved device and [service safety policy](.agents/platforms/service-safety.md),
   reproduce the reported selected-profile Suggestions stutter using an
   approved non-personal workload. Record actual interaction, populated state,
   opening and motion windows separately; distinguish the first continuation
   with arriving covers from a warmed reverse on the same list. Report actual
   presentation intervals, not simulator CPU turns. Avoid collecting identities
   or payloads; a fixture substitute leaves the live result open.
3. Qualify any bounded-board candidate first on the complete fixture inventory
   and then on the populated public Duos journey, with two sealed scroll
   windows and opening measurements. Compare the same range and content with
   build 23 and build 33; retain misses rather than substituting retries.
4. With authorized non-personal data and mutation-free service access, cover
   the 12 fixture-only destinations and a genuinely mixed Search result; keep
   the existing 13 historical scopes separate until repeated on the candidate.

## Evidence

Tracked narrative: [physical p99 and service-backed overview](DUO_REGRESSIONS.md#physical-iphone-18-pro-p99-and-the-service-backed-overview).
The following raw files are **ignored local artifacts**, not portable with the
repository; preserve them separately if the machine is cleaned:

- [Accepted inventory](apple/build/perf/pro18-pages-20261128/evidence/pro99-duos-slots-final/pages.json) and [per-pass results](apple/build/perf/pro18-pages-20261128/evidence/pro99-duos-slots-final/per-pass.tsv).
- [Newer fixture inventory](apple/build/perf/pro18-pages-20261128/evidence/pro99-fresh-board-final/pages.json), [per-pass results](apple/build/perf/pro18-pages-20261128/evidence/pro99-fresh-board-final/per-pass.tsv), and [coverage by scope](apple/build/perf/pro18-pages-20261128/evidence/pro99-fresh-board-final/coverage.tsv).
- [Build 33 live results](apple/build/perf/pro18-pages-20261128/evidence/pro99-loaded-render-1130-152902/results.json) and [install verification](apple/build/perf/pro18-pages-20261128/evidence/manual-v33/verification.json).
- [Full-page fit experiment](apple/build/perf/pro18-pages-20261128/evidence/p99-fit-entire-first-page.json), [mounted-page cadence](apple/build/perf/pro18-pages-20261128/evidence/p99-fit-mounted-cadence.json), [bounded fixture build log](apple/build/perf/pro18-pages-20261128/pro99-bounded-board-final/accepted.log), and [bounded live build log](apple/build/perf/pro18-pages-20261128/pro99-bounded-board-live/accepted.log).
