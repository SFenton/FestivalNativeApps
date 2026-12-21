# Native macOS AppKit journeys

> **What:** the native Mac journey matrix and its evidence boundary. **Read when:** adding AppKit UI, accessibility or navigation coverage. The Mac is not an iOS simulator; do not use iPhone evidence to certify it.

## Rules

- Native AppKit hosted tests retain an offscreen `NSWindow` and real `NSViewController`s. The previous SwiftUI hosts are retired. Use target/action rather than modal mouse tracking for offscreen segmented controls; require completed Swift Testing summaries, not just a zero exit status.
- Shell-hosted guide isolation follows the [hosted snapshot recipe](hosted-snapshots.md#recipe).
- Use `RivalsMockService` for hosted fixture sessions (`tools/mock_service.py --port 0`). GUI journeys require `TEST_RUNNER_FST_MAC_FIXTURE_URL` (or `FST_MAC_FIXTURE_URL`) containing an explicit numeric loopback origin, `http://127.0.0.1:<port>` or `http://[::1]:<port>`. They fail closed without it; they never fall back to the live service.
- GUI journeys do not enable Automation Mode or request Accessibility, Screen Recording or Apple Events permission. `mac_app.py test` requires `--automation-authorized`; the operator must already have authorized the external runner. Compile and hosted tests are distinct from an executed GUI journey.
- Fixture launches clear first-run, visuals, song cards, path-warning and page preferences unless a persistence journey explicitly preserves page preferences. The selected fixture identity is in memory; do not overwrite the operator's stored player. Use a dedicated fixture process/port for concurrent runs.
- Export private hosted bitmaps with `FST_AK_RENDER_OUT=<existing-directory>`; `FST_AK_AX_OUT` exports the native accessibility tree. Captures use the real AppKit backing, at least 2×, and assert non-background/ink plus a ready state. Never commit images or service payloads.
- HIG [accessibility](../../design/apple/macos.md) (native names, roles, order, keyboard); [toolbars](../../design/apple/macos.md) (every toolbar item is a menu command); [split views](../../design/apple/macos.md) (persistent selection); [keyboards](../../design/apple/macos.md) (standard navigation). macOS does not offer iOS Dynamic Type: native font and window resizing are separate from iPhone Duo AX5 evidence.

## Matrix

For a wall-clock-aligned repeating animation, polling must retain the exact
installed start. After rehosting, check the duration and compare the difference
between cycle starts modulo that duration. A cycle boundary is not a restart.
For page loads, exercise a real stack return before the old transport drains,
as well as completed-page returns that must not reread or reset selection.
On retry, wait for the replacement control or accessible value, not the removal
of the error (which also happens while loading). After a sibling card renders,
look up the live Retry button again. For Search, verify the field-to-results
handoff, right-column selection, Escape, reentry and Return through the window.

The `AK*EquivalenceTests.swift` suites exercise the native replacements for retired hosts. Run them alongside `AKStateJourneyTests` (held responses, retry, publication and profile changes), `AKCardParityTests` and `BoardBottomChromeReadingOrderTests`. Match the actual Swift Testing symbols, including top-level functions, not just filenames. Use `akJourneyAX(_:includeSubviews: false)` for the system-provided collection order; the default walk also visits diagnostic subviews and can include both native proxies and backing views. Neither is an authorized VoiceOver walkthrough.

| Family | Hosted native coverage | XCUITest / trace |
|---|---|---|
| Shell | `AKJourneyShellTests`: anonymous/selected sidebar, footer, labelled native toolbar and split Close/Back | `AKJourneyXCUITests`: navigation, Command-Comma and toolbar/menu equivalence; Duo shell |
| Songs and Shop | `AKJourneyPagesTests`: root content, native AX, bitmap; `FestivalDesktopUITests`: sort persistence | `AKJourneyXCUITests`: catalogue, song row and Detail; Duo Songs/Shop |
| Song Detail and Paths | `AKJourneyPagesTests` root and `AKJourneyShellTests` split; native route identifiers | `AKJourneyXCUITests`: Song Detail; Duo Paths and History; `FestivalDesktopUITests`: Detail and board paging |
| Leaderboards | `AKJourneyPagesTests`: native root and content; `AKJourneyShellTests`: split selection | `AKJourneyXCUITests`: root; Duo full boards, song/band/combo and paging |
| Profile and Bands | `AKJourneyPagesTests`: selected Statistics and native controls | `AKJourneyXCUITests`: Statistics; Duo Profile, player bands and account changes |
| Rivals, Compete and Suggestions | `AKJourneyPagesTests`: selected roots; `AKJourneyShellTests`: keyboard and split resize | `AKJourneyXCUITests`: roots and split; Duo rivalry, detail and suggestions |
| Settings and sheets | `AKJourneyPagesTests`: all panes and Search/Profile/Notifications/What's New/First Run; `AKJourneyShellTests`: native Settings is not a sidebar row | `AKJourneyXCUITests`: Command-Comma, toolbar equivalence and scoped native AX; Duo sheet navigation |

## Commands

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swiftc -frontend -parse \
  apple/Apps/macOSUITests/*.swift apple/Tests/FestivalUITests/AKJourney*.swift
python3 -m unittest tools.tests.test_mac_app tools.tests.test_apple_xccov_gate
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path apple --filter AKJourney
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path apple \
  --filter 'Equivalence|akQuickLinksNative|akFilters|AKStateJourneyTests|AKCardParityTests|BoardBottomChromeReadingOrderTests'
python3 tools/mac_app.py build-for-testing
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path apple \
  --filter 'RecoveryTests|akArtworkSync|macStorage|AKMetadataRenderingTests'
python3 tools/mac_app.py test --automation-authorized --fixture http://127.0.0.1:8765 \
  --only AKJourneyXCUITests --only FestivalDesktopUITests
```

For hosted bitmaps, create a private output directory, set both `FST_AK_RENDER_OUT`
and `FST_AK_AX_OUT` to it, then run the `AKJourney` Swift filter. For GUI
journeys, launch `tools/mock_service.py --port 8765` (or an available explicit
port) separately, wait for its ready line and use the same origin in `--fixture`.
Retain the `.xcresult` or `--result <private>/journeys.xcresult`. The authorized
CI job writes and uploads the same runner-temporary `journeys.xcresult`, including
on failure. A missing bundle, unreadable summary, zero passes, skip or failure
cannot establish a GUI pass, even if `xcodebuild` exits successfully.

## Unfolded Duo comparison

Run these commands from the root with a **fresh private directory** for each candidate. The `mac` and `duo` commands use the existing build and simulator locks. The Mac tests mount real AppKit controllers offscreen without closing an operator's running desktop app. Duo uses the iOS 27.3 simulator hinge API, not a Debug window override. The driver may take several minutes.

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
OUT="$(mktemp -d)"
python3 -m tools.apple_parity mac "$OUT" --seed "$SEED" --isolation-profile "$PROFILE"
python3 -m tools.apple_parity duo "$OUT"
python3 -m tools.apple_parity compare "$OUT" > "$OUT/comparison.json"
```

- `mac` is the isolated Mac arm. It requires `--seed`, a private pre-resolved SwiftPM seed, and `--isolation-profile`, a reviewed sandbox profile whose SHA-256 is on the tool's approved list. Both are private paths outside the repository. Until a reviewed change approves a profile, the list is empty and `mac` exits 2 before it locks, spawns or writes anything. There is no waiver. `duo` and `compare` take neither option.
- `mac` copies only the seed's `checkouts/`, `repositories/` and `workspace-state.json`, re-links them in its own scratch, and builds once into private scratch, cache, config and security paths under `mac.build`. The build is trusted compilation. SwiftPM keeps its own sandbox, egress proxies are blocked and resolution is disabled, but the compiler, its macros and the linker run without enclosing isolation. Listing and every test process run inside the approved profile.
- It pins inputs, tool binaries and the whole products tree before the build, at build-complete and after every function. Each discovered parity function runs in its own `swift test --skip-build` process with `FST_`, `GIT_`, `DYLD_` and `SWT_` variables stripped.
- It signals only its own process group. A descendant that leaves the group is waited for, within a fixed bound, but never signalled. If it is still running, the run fails and the process is left for the operator.
- It grades the full event sequence and each exact case line, argument by argument. Infrastructure failures, including `No matching test cases were run`, outrank test results, and app output containing a forbidden word fails the selector (fail closed). It keeps the duplicate `rivalDetailPairedPage()` graded but unpromoted and requires the `artwork-background` AX capture to stay empty. It removes `mac.build` and writes `mac.json` only when all 18 functions pass. `compare --require-isolated-mac` rejects older single-process receipts. Moving, renaming or adding a parity `@Test` fails `test_apple_parity` until a reviewed table change.
- Keep the mock service, fixture data, test sources and product build fixed between arms. Loopback ports differ by construction. For a single investigation use `duo "$OUT" --only <product-id>`. A failed drive is not evidence. Preserve its log separately and retry in a fresh directory.
- `AKDuoPageParityTests` covers the 23 page destinations. `AKDuoControlParityTests` covers overlays and controls. Inline meters, accuracy, stars, selectors and offer badges use their real page or sheet owner. The dedicated backdrop capture has **no** accessibility stops. Search and Profiles require reachable result buttons; a diagnostic walk of subviews is not a substitute. Use the native sidebar table bitmap, not a white offscreen material snapshot.
- Compare the landed section and next row, not the presentation of the chooser: AppKit uses Go / Quick Links and Duo has a touch index. Compare the wide desktop score panel separately from the compact Songs card. Shop must use the same view mode. A bare band ID's recovery screen does not count as a ranked team. Compare the multi-score profile for History, not an unrelated player's chart.
- `landmarks-matched` checks one scenario's ordered names, values and IDs, plus the real 951×669 app geometry and 2853×2007 inner capture. Inspect the pixels for clipping, content order and hit targets. `blocked` is a missed landmark or invalid capture. Neither result certifies every state, folded or portrait Duo, spoken VoiceOver, desktop GUI, hardware performance or four-platform `--strict` parity. Keep bitmaps, trees and checksums private.
- Notifications requires the declared `notification_state` on both sides (currently `unread`), including exact ordered rows and displayed state; `all-read` must be explicitly declared. The bell, page/list IDs, row presence and badge text are not evidence. R83 notifications receipts are superseded for unread evidence.
  Only the `apple_parity` notifications Duo capture opts in to `FST_UI_TEST_CLEAR_PROFILE=1`, which clears that simulator app's persisted selected player and seen GUIDs; it runs only under the parent's scheduling reservation with device holds taken by `ios_sim` itself; edge and state drives never receive it.
