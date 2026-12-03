# Bare native control host contract

## Baseline

The only accepted source is the read-only `fast-phase-reference` kit beside this
directory. Verify `BASELINE.sha256` before applying the patch:

```sh
cd ../fast-phase-reference
shasum -a 256 -c ../bare-native-control/BASELINE.sha256
git apply --check ../bare-native-control/bare-native-control.patch
```

Apply it only to a disposable copy of that kit. Do not modify the sealed baseline.
The existing `build.sh`, `capture.py`, route, fixture, gesture runner, `CoastFixtureReceipt`
and `NativeHandoffSampling` are not patched.

## Change and guards

- `UKRivalsRoutes` substitutes `UKBareNativeControlViewController` only when both
  `FST_NATIVE_FIXTURE` is active at compile time and
  `FST_TRIAL_BARE_NATIVE_CONTROL=1` is present at launch.
- With either guard absent, the Suggestions route remains `UKSuggestionsViewController`.
- The controller uses one stock `UIScrollView`, the Suggestions page's leading/trailing
  safe-area and full vertical pin geometry, stock `.normal` deceleration, automatic
  adjusted insets, vertical-only non-paging motion, and 1x zoom.
- The control has 65,536 points of static runway and 292 nonperiodic, pixel-aligned,
  high-contrast horizontal views. It has no custom gesture, content-offset write,
  velocity write, display link, timer, animation, pagination, artificial redraw or
  service read.
- No native contact-only preference exists in the sealed stock route. The control keeps
  the stock pan gesture and records only UIKit's real drag/release/deceleration
  delegates through the existing signposts and receipt writers.
- The viewport identity remains `fst.suggestions.list`, route remains `suggestions`,
  and visible row identities retain `fst.suggestions.row.*`, so the existing real-contact
  runner and offset transport are reused unchanged.

## Ordinary reference run

On the host-owned physical queue, build the disposable patched copy with its existing
script, then run the existing ordinary (not `--fast`) reference:

```sh
python3 capture.py LABEL suggestions control \
  --flag FST_TRIAL_BARE_NATIVE_CONTROL
```

Retain the `launch.json` trial flag with the result and classify the controller
explicitly as `UKBareNativeControlViewController`. Accept the attempt only if the
existing capture proves all eight forward/reverse real contacts, release-to-native-
settlement records, matching route/fixture/binary, nominal power/thermal state, and
non-clipped scroll travel. This is not a paging test.

## Limit

**A passing native-control result can attribute stock/UIKit baseline behavior. It can
never grant Suggestions a p99 pass, excuse an existing Suggestions miss, or replace
the Suggestions full release-to-rest result.** Suggestions remains independently
subject to the unmodified protocol's eight-window 8,383,333 ns full-coast gate.
