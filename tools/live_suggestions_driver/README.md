# Live Suggestions gesture runner

`LiveSuggestionsDriver` is a standalone, opt-in iOS UI-test runner under the runner
lane. It has no application or package dependency. Its only supported target is:

- scheme: `LiveSuggestionsDriver`
- product: `LiveSuggestionsGestures.xctest`
- test bundle: `com.sfenton.live-suggestions-gestures`
- measurement: `LiveSuggestionsGestureTests/testLiveSuggestionsThreeNativeDrags`
- native flicks: `LiveSuggestionsGestureTests/testLivePageNativeFlicks`
- optional setup: `LiveSuggestionsGestureTests/testOpenExistingSuggestionsTab`
- generic setup: `LiveSuggestionsGestureTests/testOpenNamedPage`
- attachment: `live-suggestions-gestures`, JSON UTI
- flick attachment: `live-page-flicks`, JSON UTI

## Build only

From the named all-up checkout, run:

```bash
tools/live_suggestions_driver/build_for_testing.sh
```

The script generates all project, DerivedData, cache and log files under the primary
checkout's ignored `apple/build/perf/pro18-live-suggestions-prep/driver/`. It pins
`DEVELOPER_DIR`, holds the `devcap` build pool, uses a generic iOS destination and
does not allow provisioning updates. It verifies the generated `.xctestrun` before
returning.

The default build requests normal automatic Apple Development signing with the
locally available team. A signing failure is retained in
`build-for-testing-signed.log`; build preparation does not modify an account,
provisioning policy or production target. It never passes
`-allowProvisioningUpdates`.

To compile and inspect the standalone runner when no local provisioning profile
matches the runner's `.xctrunner`, set `FST_LIVE_SUGGESTIONS_SIGNING=unsigned`.
That build is compile-only and must not be represented as installable:

```bash
FST_LIVE_SUGGESTIONS_SIGNING=unsigned tools/live_suggestions_driver/build_for_testing.sh
```

## Physical-device preconditions

1. Connect the unlocked Pro over USB. Use the normal
   `com.sfenton.festivalscoretracker.native` installation, not the fixture comparison.
2. With the operator's authorization, use `open-tab` below to launch FST if stopped,
   dismiss its What's New sheet if shown, and open the existing player's Suggestions
   tab. It verifies hittable rows, does not swipe, and stops on a missing profile,
   onboarding, or unavailable results. Manual navigation is not required.
3. Keep the app foregrounded or running in the background. Do not run the method
   when the page is wrong, the player is missing, the list is empty or the app is
   stopped.

The default measurement method never launches, terminates or navigates. For an
explicit recorder-owned launch, `FST_LIVE_SUGGESTIONS_WAIT_FOR_TRACED_LAUNCH=1`
waits for the normal bundle to become foreground and invokes the same bounded
existing-tab setup before timing. Start XCTest first, wait for the test method
to start, then launch that exact bundle with Instruments. This avoids starting
XCTest over a freshly launched trace target. Do not send fixture or profile flags.
Use the trace TOC to verify target device, PID and exact installed container;
for a marked Release also match the event image UUID to the signed binary.

## Preflight and capture

Use the [host capture](../live_suggestions_capture.py), not `xcodebuild` alone:
it verifies the signed runner, current retail PID and Instruments target and is
the only step that sets the gesture opt-in. The build script prints `MANIFEST`'s
path. `UDID` must be the USB Pro's UDID; `REPORT` must name a new file.

```bash
python3 tools/live_suggestions_capture.py preflight --manifest "$MANIFEST" --device "$UDID"
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
python3 tools/devcap.py run --device "$UDID" --wait 120 --hold 200 \
  --purpose "Open the existing Suggestions tab" -- \
  python3 tools/live_suggestions_capture.py open-tab --device "$UDID" --manifest "$MANIFEST" \
    --open-existing-profile
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
python3 tools/devcap.py run --device "$UDID" --wait 120 --hold 420 \
  --purpose "Three observed live Suggestions drags" -- \
  python3 tools/live_suggestions_capture.py record --device "$UDID" --manifest "$MANIFEST" \
    --observe-loaded-suggestions --output "$REPORT"
```

## Configurable native scroll plans

The separate method operates on an already-open registered page. The generated
default is three forward flicks and one reverse at 700 points/second across 80%
of the viewport, producing a roughly 0.5–1 second moving contact at ordinary list
heights. `sustained-drags` defaults to 400 points/second.

  ```bash
  python3 tools/live_suggestions_capture.py open-page \
    --manifest "$MANIFEST" --device "$UDID" --open-existing-profile --page suggestions

  python3 tools/live_suggestions_capture.py record \
    --manifest "$MANIFEST" --device "$UDID" --observe-loaded-page --flicks \
    --page suggestions \
    --flick-pattern forward,forward,forward,reverse \
    --flick-velocity 700 \
    --expected-marker-image-uuid "$MACH_O_UUID" \
    --output "$REPORT_JSON" --markdown "$REPORT_MD"
  ```

Each release uses
`XCUICoordinate.press(forDuration:thenDragTo:withVelocity:thenHoldForDuration:)`
with no post-release hold. A step is rejected before input when its nominal moving
contact is below 450 ms. Before the next touch, the runner waits for repeated
accessible row identities and geometry to become idle; it never sleeps for a
guessed coast duration. The registry currently contains Suggestions. Adding
another tab/route requires only another `PageContract` plus its list/row
identifiers.

For an exact named workload, pass a JSON plan with
`--gesture-plan /path/to/plan.json` instead of pattern/velocity options:

```json
{"workload":"sustained-drags","gestures":[{"direction":"forward","start_y":0.92,"end_y":0.12,"velocity":400,"press_duration":0.05,"hold_duration":0}]}
```

The allowed workloads are `flicks` and `sustained-drags`; both use the same native
gesture and UUID-attributed marker contract. Plans contain 1–8 gestures.

The host pairs the runner's variable-length receipt with shared
`NativePageDrag`/`NativePageCoast` intervals and validates every marker image.
Contact is the primary gated window (`drag-begin → release`, 120 Hz p99 at most
8.3833 ms; fewer than 300 intervals is descriptive). Fast-coast is the secondary
gated window: the scorer uses signed integer release velocity and
`decelerationRate` from the coast begin marker to compute
`ln(300 / |v0|) / ln(rate_per_ms)`, clamped to settle; a release below 300 pt/s has
an empty fast-coast. Tail, fixed 400 ms and continuous moving windows are
report-only. Partial-coast travel is unknown because no intermediate offset
marker is emitted.

Run the complete build/install/capture arm from one tracked entry point:

  ```bash
  tools/ios_flick_ab.sh "$SOURCE_COMMIT_OR_WORKTREE" suggestions-candidate \
    --page suggestions \
    --flick-pattern forward,forward,forward,reverse
  ```

The script holds a `devcap` device lease for install, `open-page` and capture.
It requires `FST_PERF_DEVICE_UDID`, preserves the app container and writes
`identity.json`, `report.json` and `report.md` under the fixed Pro performance
directory. Use `--workload sustained-drags` or `--gesture-plan plan.json` for the
alternate workload. `--dry-run` prints the resolved source, label and workload
without building or using a device.
The script preserves the capture artifacts and exits with the recorded capture
status: `1` for a measured miss and `2` for inconclusive or unscored evidence.
Code `2` is also used for usage errors, so `capture.exit` disambiguates the
failure after a capture started.

For the developer-signed Release with dynamic event markers, use
`--launch-marked-suggestions "$MACH_O_UUID"` **instead of** `--observe-loaded-suggestions`.
This mode stops only an existing verified normal FST process, starts the runner first,
then launches FST under Instruments. Supply the executable's UUID from
`xcrun dwarfdump --uuid` on the signed binary. The host rejects a different installed
container, target process, device or marker image. It makes no production requests
of its own and keeps the optional setup outside the measured drags.

Add `--sustained` for the separately qualified workload. The standalone runner uses
the list's margin for a long direct pan without a stationary tail and proves that
multiple stable row or category frames moved together. Geometry validation runs
outside the device-clock gesture bounds. Keep this arm separate from the original
short drags and use the exact same workload on control and candidate. A missing
marker pair, trace gap, or fewer than 300 intervals is not a pass.

`preflight` is offline, including the provisioning check. Do not add the opt-in
to CI or the retail app's launch environment. The prepared runner manifest disables
video and discards system attachments even on failure. Only the aggregate JSON
survives the host's temporary directory.

## Gesture and attachment contract

The method performs exactly three bounded native `XCUICoordinate` drags on safe
inner list coordinates: up (first traversal), up (continuation) and down (reversal).
Before and after every drag it requires a hittable collection view and at least one
hittable native `fst.suggestions.row.*` button. It proves movement only from
matching on-device AX row identities and frame displacement. Labels and identifiers
are never serialized.

Only the native gesture call is bracketed by `mach_absolute_time`. `conditions`
records the device thermal state (0 nominal to 3 critical) and Low Power Mode
at the start of each drag, without changing either. The attachment shape is:

```json
{"version":1,"gestures":[{"index":1,"start_mach":1,"end_mach":2,"moved":true},{"index":2,"start_mach":3,"end_mach":4,"moved":true},{"index":3,"start_mach":5,"end_mach":6,"moved":true}],"conditions":[{"thermal":0,"low_power":false},{"thermal":0,"low_power":false},{"thermal":0,"low_power":false}]}
```

The values shown above are examples only. All timing values and indexes are integers,
all keys are fixed, and each record must report `moved: true`.

The flick attachment uses version 2, a fixed page identifier, 1–8 gesture
records, a `forward`/`reverse` direction and matching per-gesture conditions.
The host rejects reordered, partial or identifier-bearing payloads:

```json
{"version":2,"page":"suggestions","gestures":[{"index":1,"direction":"forward","start_mach":1,"end_mach":2,"moved":true}],"conditions":[{"thermal":0,"low_power":false}]}
```
