# Offline native-coast A/B grader

This directory is an ignored, local experiment, not a capture tool. It reads
only local files; it never runs a device, simulator, network client or service.
It imports the deployed `apple_perf.py` and `_requested_cadence` diagnostic.
Keep output private and do not include player or service payloads in manifests.

## Run

From the repository root, the retained, historical example is executable:

```sh
python3 -B apple/build/perf/pro18-postrelease-20261202/scoring/grader.py \
  apple/build/perf/pro18-postrelease-20261202/scoring/retained-example.json \
  > apple/build/perf/pro18-postrelease-20261202/scoring/retained-result.json
python3 -B apple/build/perf/pro18-postrelease-20261202/scoring/test_grader.py -v
```

The retained example's attestations are **test inputs**, not independently
revalidated current-arm provenance. Its eight coasts give seven misses and one
inconclusive trailing coverage hole. See `retained-result.json`. This old
capture is not a new sealed-fixture A/B, and is not a product acceptance.

For two independently captured arms, create one manifest per arm using the
example structure and absolute paths, then run:

```sh
python3 -B apple/build/perf/pro18-postrelease-20261202/scoring/grader.py \
  /absolute/path/baseline.json /absolute/path/candidate.json \
  --travel-tolerance 0.25 --duration-tolerance 0.25 \
  > apple/build/perf/pro18-postrelease-20261202/scoring/comparison.json
```

These tolerance arguments are fractions of the larger paired measurement and
must be fixed before observing results. Both contact and coast absolute travel
and coast duration must agree within tolerance; index, direction and
classification must match. A match with both classifications `unknown` is
explicitly unknown, not proof of stable workload. Comparison `pass` means the
candidate meets the per-coast sample budget and pairs are qualified, even if
the baseline missed; it does not assert an improvement. `miss` means the
qualified candidate missed. Missing, mismatched or unqualified pairs make the
comparison inconclusive. The command exits 2 on invalid evidence, otherwise 0;
consume JSON `status`, not exit code, as the measurement verdict.

## Manifest and host verification

Before capture, predeclare the exact ordered `expected_directions`, pairing
tolerances and arm identity. Use `baseline` and `candidate` for `metadata.arm`
in paired reports. Every arm must supply:

* `files.toc`, `files.time_info`, `files.lifetimes`, and `files.gestures`:
  absolute paths to the same recording's run-one TOC, `time-info` XML,
  **target-scoped** `coreanimation-lifetime-interval` XML, and the fixture
  app's `Documents/pro18-native-gesture.tsv`. Copy the app document from the
  actual fixture container for this run, not a preceding app launch. Optional
  `files.swaps` is same-run `display-surface-swap` XML;
  `files.boundaries` is the same app/run's `pro18-boundaries.tsv`.
* `metadata`: arm, route, fixture archive SHA-256, installed executable
  SHA-256, source revision/identity, capture ID unique to the recording,
  device UUID, model and exact OS version, exact installed app path as shown in
  TOC, and a concise, identical `conditions` identifier covering fixture
  configuration, device state, test script, launch settings and workload.
  Arm build/source and executable hashes may differ; route, fixture, device,
  OS and conditions must match. Use genuine capture identities, not relabelled
  copies of a trace.
* `attestations`: the five booleans in the example must all be true, **only
  after** the host independently checks same-run association of every file,
  installed signed fixture app and binary hash, correct route and sealed
  fixture hash with zero fixture misses, exact expected gestures and directions
  and matching environmental conditions. Confirm the test completed, and
  confirm Low Power Mode and other cadence-affecting settings are equivalent.
  Preserve the host evidence privately; these booleans are assertions, not
  cryptographic proof. Do not mark them true just to make a score run.
* `stable_gestures`: optional 1-based indexes only where the host independently
  establishes a stable, non-continuation workload for the **whole gesture**,
  with complete same-run boundary evidence. Otherwise use `[]`. No boundary
  file means stable is never inferred. A boundary claim or category count
  change between contact and settlement is `continuation-observed`; remaining
  gestures are `unknown` unless stability was independently attested.

Export the three XML tables and TOC from the **same saved trace**, selecting
run 1, using xctrace export offline. Preserve the `<node xpath=...>` in each
XML. The TOC must contain one launched target, matching PID/process path and
device UUID/model/OS, and one run. The grader checks those values and binds
each XML table index/schema to the TOC, requiring `target-pid="SINGLE"` for
lifetimes. The host must additionally verify the installed bundle, signature,
binary hash, trace-to-marker association, fixture archive, route and launch
guards; table indices or user-provided metadata alone do not prove them. If
the TOC has multiple runs or target-scoped tables, resolve ambiguity before
export; do not rewrite XML to force a match.

For an existing local trace, the host can use the following offline exports,
substituting absolute `TRACE` and `OUT` paths and pinning Xcode. These commands
do not record or connect to a device:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun xctrace export --input "$TRACE" --toc --output "$OUT/toc.xml"
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun xctrace export --input "$TRACE" --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-info"]' --output "$OUT/time-info.xml"
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun xctrace export --input "$TRACE" --xpath '/trace-toc/run[@number="1"]/data/table[@schema="coreanimation-lifetime-interval" and @target-pid="SINGLE"]' --output "$OUT/coreanimation-lifetime-interval.xml"
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun xctrace export --input "$TRACE" --xpath '/trace-toc/run[@number="1"]/data/table[@schema="display-surface-swap"]' --output "$OUT/surface-swaps.xml"
```

The optional swaps table is not a frame source. Requested-cadence diagnostics
only use a unique matching swap ID, Built-In Display, matching framebuffer and
swap timestamp within 1 ms of the lifetime presentation; missing or ambiguous
matches are counted unknown. They are temporal diagnostics, not causation or a
replacement for lifetime intervals.

## Coast semantics and limits

The historical producer in
`apple/build/perf/pro18-pages-20261128/dec01-p99-iter-touch/source/apple/Sources/FestivalUI/UIKit/Features/Rivals/UKSuggestionsViewController.swift`
records `contact` in `scrollViewWillBeginDragging`, `release` only when
`willDecelerate` is true, `end` otherwise, and `settled` on
`scrollViewDidEndDecelerating`. Offset, visible category count and thermal
state are sampled at each marker. The continuation boundary file records a
pagination claim, not every frame or proof that all continuation work ended.
Ensure the new sealed fixture uses the same marker semantics.

The only scored window is consecutive release→settled within one gesture.
Interrupted or no-deceleration gestures stay inconclusive; contact is not
spliced in. Mach timestamps use the same trace's absolute epoch and rational
timebase. Every distinct displayed frame comes from lifetime `start+duration`;
all adjacent in-window intervals are kept, including slow intervals and
internal gaps. Duplicate IDs/presentations are rejected, not collapsed.
Nearest-rank p99 must be **at most 8,383,333 ns**, per coast. Each reports
duration, signed coast and contact travel, count, median, worst, late count,
first-frame delay and trailing frame-free time. A first/last gap over 25 ms
(predeclared roughly three 120 Hz periods) is inconclusive. Both at least 100
intervals and 1.5 seconds are predeclared minimums for a useful diagnostic;
short complete coasts still report their raw samples but cannot pass. There is
no 300-interval floor, pooling, trimming, or interpolation. At 100 intervals
p99 is determined by only about one tail observation: this is a sample-level
diagnostic, not a confidence bound or population guarantee.
