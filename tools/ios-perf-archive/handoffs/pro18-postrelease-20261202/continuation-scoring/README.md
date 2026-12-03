# Offline continuation grader

This local, ignored tool reads saved captures only. It never captures, connects,
changes a capture, or accesses the network. Python 3 and the standard library
are sufficient. Run from the repository root:

```sh
python3 -B apple/build/perf/pro18-postrelease-20261202/continuation-scoring/grader.py \
  apple/build/perf/pro18-postrelease-20261202/captures/retained-a1 \
  apple/build/perf/pro18-postrelease-20261202/captures/retained-b1

python3 -B apple/build/perf/pro18-postrelease-20261202/continuation-scoring/test_grader.py -v
```

Provide one capture for a single-arm report, or control then candidate for a
pair. Standard output is JSON; invalid/missing evidence exits 2. A valid report
is not an acceptance verdict. Set comparison tolerances *before* capturing:
`--speed-fraction` (default 0.15), `--starting-offset-tolerance-pt` (100),
`--workload-fraction` (0.10). Differences use the larger magnitude as the
fraction denominator; the offset tolerance applies separately to contact and
release positions.

The required capture files are `provenance.json`, `launch.json`, `inputs.json`,
`input-links.json`, `pro18-native-gesture.tsv`, `feed-boundaries.tsv`,
`append-geometry.tsv`, `toc.xml`, `time-info.xml` and the target-scoped
`coreanimation-lifetime-interval.xml` from the same trace. Optional
`stages.tsv` has columns `mach,kind,mix,batch,count,mode` separated by tabs.
Missing or ambiguous stage marks are JSON `null`; stage times are relative to
the triggering release and settlement, not inferred from other events. The
producer uses batch `-1` for actor marks, so stages are associated by mix and
the interval between claims, and retain their original batch/count/mode.

Each of the eight input receipts is linked to its own contact, release and
settled markers and page-contact direction. A false input link remains
unauthorized; it is not discarded. Stable means no boundary event in the
gesture and an unchanged count established by a preceding install. Contact
and coast frame statistics are separate, as are forward and reverse inputs.
No intervals are pooled or trimmed. Frame p99 is the nearest-rank p99 of
successive target presentation timestamps within that window; hitches are the
Instruments lifetime hitch fields, not inferred from offset. Edge gaps over
25 ms or fewer than 100 coast intervals / 1.5 seconds are explicitly flagged.
The contact window is generally short and is therefore diagnostic only.

The first installed 10-to-20 transition is located by Mach time, not by an
input receipt's wider envelope. Its trigger may already have settled. The old
bottom is the old gesture's range plus the independent pre-apply geometry
minimum, checked against that geometry's maximum within one point. A
synchronous offset change from before to after apply disqualifies crossing,
even if frames were presented. `cross_during_coast` requires an authorized
forward coast, its claim and install inside that same gesture, matching old
bottom, no apply jump, and a 20-category settled position beyond the old
bottom. It also requires the next-turn observation to stay at or before the
old bottom; otherwise a jump and movement cannot be separated from these
markers. The reported beyond-bottom distance is a **marker-derived net
lower bound**, not per-frame visible-position samples or proof of displayed
motion. `null` means insufficient evidence, never zero.

Pair input comparability requires the same binary, driver, fixture, route,
device/OS, viewport and nominal thermal/low-power readings, matching direction,
similar native release speed and contact/release offsets, and exactly one
candidate trial flag. It relies on capture-time provenance and page-contact
attestations; it cannot independently recreate capture or measure thermal
state between markers. It checks trace PID/path/table and launch environment
but cannot prove file integrity or that markers were exported from that trace.
Preserve the host's sealed-fixture and same-run evidence.

Longer recovered travel or coast duration does **not** make inputs
incomparable or invalidate crossing. It makes the realized workload different
and the latency comparison ineligible; same applies to changed contact travel
or continuation/stable classification. Unknown classification, missing
coverage or short samples cannot qualify a latency comparison. No performance
improvement is inferred from crossing alone.

The saved retained A1/B1 and A2/B2 examples both settle at the old bottom
before installation. Controls synchronously jump 4201 pt; candidates preserve
the stationary offset. Neither is a cross-during-coast result. Both controls'
fourth input is marked unauthorized by its capture, independently of the
third input that triggered the first append.
