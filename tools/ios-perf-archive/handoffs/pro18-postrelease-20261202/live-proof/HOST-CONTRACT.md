# Suggestions post-release coast confirmation

## Scope

- Instrumentation base: `e96f67e26b2e72c79e705ea9c54fe05c6b2153b8`.
- Runner and tool base: `d73040d2ee410a845af1a1f93a885a353fc91b62`.
- One physical, USB iPhone 18 Pro; one approved signed normal candidate; one
  already-open populated native Suggestions collection.
- Exactly three gestures: `.fast`, zero post-drag hold, up, up, down.
- No launch, tab navigation, profile selection, search, refresh, fixture service,
  profile/song/label export or passive-page observer in this branch.

## Parent-owned preparation

1. Apply `instrumentation.patch` to a scratch copy of the approved app tree at
   `e96f67e26` (and verify it does not alter the normal drag scorer).
2. Build and sign the normal candidate. Derive `$MACH_O_UUID` from the signed
   `FestivalMobile` executable with `xcrun dwarfdump --uuid`.
3. Apply `runner.patch` to a runner/tool copy at `d73040d2e`; build the standalone
   signed runner with its documented script. Do not apply this patch to the
   normal app.
4. Install/approve only the candidate and runner under the parent's existing
   signing/account gates. Leave normal FST foregrounded on populated Suggestions.

## Bounded run

```bash
python3 tools/live_suggestions_capture.py preflight \
  --manifest "$MANIFEST" --device "$UDID"

DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
python3 tools/devcap.py run --device "$UDID" --wait 120 --hold 420 \
  --purpose "Three ordinary Suggestions release-to-rest confirmations" -- \
  python3 tools/live_suggestions_capture.py record \
    --device "$UDID" --manifest "$MANIFEST" \
    --observe-loaded-suggestions --flicks \
    --expected-marker-image-uuid "$MACH_O_UUID" \
    --output "$NEW_PRIVATE_REPORT"
```

Do not substitute `open-tab`, `--launch-marked-suggestions`, `--sustained`,
`--include-passive-pages`, `simctl`, a service URL or a production fixture flag.
Do not rerun on failure without an explicit new approval.

## Acceptance

The app emits one `SuggestionsCoast` interval only from the actual same-collection
`scrollViewDidEndDragging(... willDecelerate: true)` transition through
`scrollViewDidEndDecelerating`. A new touch, no deceleration, page removal/change,
programmatic interruption, missing endpoint or failed visibility/range/movement
proof closes it as invalid. No display link or observer runs.

The host verifies the physical USB target, installed container, exact PID, expected
Mach-O image, three external contacts, target-scoped frame lifetimes, forward /
forward / reverse direction, movement and the three marker pairs. Qualification
uses the raw integer nearest-rank p99 of each complete coast:

- `pass`: all three have at least 300 intervals and p99 is at most `8,383,333` ns.
- `miss`: all three qualify by evidence and at least one raw p99 is larger.
- `descriptive`: valid complete evidence exists, but at least one coast has fewer
  than 300 intervals. This is not qualified.
- `inconclusive`: missing/mismatched markers, invalid/cancelled coast, zero motion,
  wrong direction, contact mismatch, hole, trace edge, ambiguous lifetime or
  unverified target/image.

Exit codes are `0` for pass, `1` for measured miss and `2` for descriptive or
inconclusive. `live_suggestions_coast.py CAPTURE_DIRECTORY` is the checked offline
grader; it accepts no device or network options and publishes anonymous numeric
cadence evidence only.
