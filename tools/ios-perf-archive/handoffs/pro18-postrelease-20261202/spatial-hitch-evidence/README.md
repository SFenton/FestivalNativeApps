# Offline spatial hitch evidence

Run from the repository root:

```sh
python3 apple/build/perf/pro18-postrelease-20261202/spatial-hitch-evidence/spatial.py > apple/build/perf/pro18-postrelease-20261202/spatial-hitch-evidence/report.json
python3 -m unittest discover -s apple/build/perf/pro18-postrelease-20261202/spatial-hitch-evidence -p 'test_*.py'
```

The tool reads only the four named saved captures, with no device, network or source changes. `--captures PATH` selects a directory containing those same four names. It validates the original XCTest input attachment against `inputs.json`, eight linked directional inputs, nominal native markers and page contact attestations, sealed fixture/transport receipts, launch and process provenance, trace TOC scope, and compatible capture identities. Fresh SHA-256 digests in the output identify the files read; absent an independently signed input manifest, they do not prove earlier files were unmodified.

Each displayed lifetime uses the target-scoped Core Animation table and its run-relative start and duration, joined by swap ID and timestamp to the display swap table. Unmatched or timestamp-disagreeing lifetimes are retained and explicitly marked unconfirmed. Mach ticks use the run's own epoch and timebase. The half-open third release-to-settled presentation window counts all its presentations; hitch lifetimes intersecting the window are retained even if their start or presentation is outside it. A hitch is any lifetime with positive Instruments hitch duration, not a reported callback; no types are filtered. Append overlap is with the native before-to-after geometry interval.

The old edge is the unique before-geometry maximum at the first 10-to-20 installation, checked against the release's original range. Native moving-offset receipts strictly inside the third coast bracket each start and presentation by time, with both observed offsets and the time gap. They are **not** interpolation, a proof of the continuous position between samples, a visible-content identity, or a root cause. Missing brackets and observed reversals are unknown, not invented coordinates.

All samples are counted as pre-edge, one of the half-open 0–500, 500–1000, 1000–1500, 1500–2000 pt spans, or outside. Frames and hitches also retain boundary-ambiguous, unknown and unconfirmed counts. Full sampled traversal only means the endpoints were crossed by ordered samples without an observed reversal. Partial spans are ineligible; even fully sampled spans are descriptive only, with no assertion of equal workload or cadence acceptance. The report retains individual captures and never pools intervals. See `findings.md` for the observed results and important limitations.
