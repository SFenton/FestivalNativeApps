# Fixture-only continuation visibility diagnostic

This is a **patch against `../exact-vs-installed`**, not a product change. It has not
been built, signed, installed or run on a device. Apply only to a separate copy at
`visible-crossing-proof/trial`, never to the baseline. The diagnostic is compiled
only with `FST_NATIVE_FIXTURE` and activates only with both
`FST_VISIBLE_CROSSING_PROOF=1` and a valid `FST_COAST_CAPTURE` UUID.

The existing input runner supplies two preparatory flicks and its 8,500 pt/s third
forward flick. The probe observes existing scroll callbacks only. It records no
names, account identifiers, title text, song IDs, artwork or screenshots. It
confirms in memory that an already-mounted compact title matches the snapshot
item, then records only generation/context counters, logical category ordinal,
bounded title/intersection sizes and effective presentation-layer opacity. It
requires the 10-to-20 append to preserve the original category prefix and the
new suffix to match the latest batch. Ancestor clipping and window/viewport bounds
are included; missing presentation layers, context changes and hidden views fail
closed. It neither requests frames nor forces layout or starts artwork.

The host checker requires the sealed fixture and exact runner digest, attributed
trace and launch, the third input's native contact/release/settled callbacks,
forward coast, matching window/context/generations/width, the installed append,
and exactly one witness from ordinal 10–19 between release and settlement.
Absence of a witness is **inconclusive**, not proof of blank content. All measurements
are perturbing diagnostics, not cadence acceptance data. Only compact row titles
are eligible; unsupported row layouts also produce an inconclusive result. One
witness does not establish continuous visibility or exclude a brief earlier blank.

**Limit:** this is a mounted-title presentation-geometry witness, not evidence
that glyph pixels reached the display. Presentation layers and their opacity do
not prove glyph rendering or rule out unrelated occlusion. Stronger proof needs
an authorized, privacy-reviewed compositor/display pixel capture during the same
numbered coast, correlated to its native markers, with a way to distinguish the
expected continuation glyphs without retaining sensitive content. That is outside
the specified no-pixels/no-capture constraints.

## Offline checks

From the repository root:

```
python3 -B apple/build/perf/pro18-postrelease-20261202/visible-crossing-proof/test_check_visible.py -v
patch --dry-run -p1 -d apple/build/perf/pro18-postrelease-20261202/exact-vs-installed \
  < apple/build/perf/pro18-postrelease-20261202/visible-crossing-proof/fixture.patch
```

## Future authorized host trial

The following only describes a later trial; it was not run here. In the directory
containing this README, create `trial`, copy the baseline's `apple`, `dd`, `runner`,
`build.sh` and `capture.py` into it, and apply `fixture.patch` with `patch -p1 -d trial`.
The copied derived data and runner are needed for the baseline's offline build and
standalone input driver. Keep the directory name and nesting: the patched capture
locates the repository relative to `trial`. Do not modify the original baseline.
Before any physical operation follow the existing capacity, safety, authorization,
fixture isolation and signing procedures. A separate host can then build the copy
using `trial/build.sh` and run `trial/capture.py LABEL suggestions candidate
--fast --unprepared --visible-proof --flag FST_TRIAL_AMORTIZED_FEED_APPEND`.
Omit the flag for the fixture control. The capture writes only under
`trial/visible-captures/LABEL`, separate from cadence captures. Run
`python3 check_visible.py trial/visible-captures/LABEL` after the capture completes.
The host must retain the sanitized receipts and trace attribution together.

The checker pins the runner binary digest from this baseline. If an independently
rebuilt driver differs, it must be inspected and the checker deliberately updated
before a trial; a different digest is not automatically equivalent.
