# Rectangular-middle fixture host contract

## Scope

`rectangular-middle.patch` is the only implementation artifact. It targets the
sealed `deadline-callback-physical` benchmark and leaves that baseline read-only.
The patch is active only in an `FST_NATIVE_FIXTURE` build and only on compact
Suggestions continuation cells launched with
`FST_TRIAL_RECTANGULAR_MIDDLE=1`.

The treatment changes only the tint/content corner radius from the configured
positive radius to zero when `FestivalGroupSegment` has no masked corners. The
canonical `UKCardView` still owns tint, clipping and content; the rim, fill
colour, alpha, contrast, separators, row content, accessibility and event
ordering are unchanged.

This is an exact-geometry trial, not a material or visual-design decision. The
content-layer material rule remains the HIG basis in
`.agents/design/apple/liquid-glass.md` (`materials.md`: do not use Liquid Glass
in the content layer).

## Apply and reverse

From `deadline-callback-physical`:

```bash
git apply --no-index --unsafe-paths ../rectangular-middle-impl/rectangular-middle.patch
git apply -R --no-index --unsafe-paths ../rectangular-middle-impl/rectangular-middle.patch
```

The benchmark's existing `build.sh` already adds `FST_NATIVE_FIXTURE`. Launch a
Suggestions candidate through the existing capture script:

```bash
python3 capture.py <label> suggestions candidate \
  --flag FST_TRIAL_RECTANGULAR_MIDDLE
```

The existing `pro18-native-gesture.tsv` receipt gains one numeric column,
`rectangular_middle_layers`. It counts only actual treated clipping layers in
visible compact continuation cells at the existing contact/release/settled
delegate boundaries. It records no row text, identifiers or per-frame samples,
adds no product-global counter, requests no layout and changes no scroll path.

## Verification

```bash
python3 verify_contract.py
python3 verify_contract.py --capture ../captures/<label>
```

The host contract proves:

- the one patch applies to the exact baseline without mutating it;
- the trial flag is accepted only for Suggestions;
- a control middle segment and zero-radius middle segment have identical exact
  effective corner geometry;
- reuse from middle to first and last restores every control corner and radius;
- changed product lines do not alter the rim or the existing gesture boundaries.

The patch also carries a hosted UIKit test that compares control/trial PNG bytes
for middle, first and last and checks that the reused accessibility element
survives. That pixel test is **not run by this host contract** because the task
forbids device and simulator use. The exact-geometry oracle above is the proof
provided here. Neither the geometry oracle nor the numeric witness is a timing
pass, cadence pass, shipping qualification or permission to ship.

After a physical A/B, `--capture` requires the third real flick to contain an
even, positive count of treated clipping layers in the existing receipt. No
performance conclusion is inferred from this count.
