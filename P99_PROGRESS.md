# Physical iPhone 18 Pro p99 snapshot

Physical observations through 2026-12-01; the Suggestions simulator comparison
below is separate from the new physical measurements. This is not a production
qualification or a claim that all hitches are gone. Binary identifiers below
are executable SHA-256 prefixes, not source commits. The scroll gate is
nearest-rank p99 at 120 Hz-class cadence on **each** of two moving windows;
opening, launch and transition hitches are separate measurements.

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
