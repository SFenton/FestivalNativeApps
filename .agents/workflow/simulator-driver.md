# Simulator driver

> **What:** scripting taps, swipes, scrolling, sheets and screenshots on the iPhone simulator from any lane, when `python3 tools/ios_sim.py shot` (install + launch + screenshot only) can't reach the state you need. **Read when:** you need to verify a drawer, sheet, gesture, scroll position or multi-step navigation flow that a single static screenshot can't show.

## Why this exists

`tools/ios_sim.py shot` installs the built app, launches it on a debug route (`FST_DEBUG_TAB`/`FST_DEBUG_ROUTE`), and screenshots — it cannot tap, scroll, swipe, type or open sheets. `tools/ios_sim.py drive` adds a small XCUITest (`apple/Apps/iOSUITests/DriverTests.swift`) that executes a scripted sequence of steps against the running app, still serialized through the same shared-simulator machinery as `shot`.

## Command

To drive the installed **web** app (Safari, Add to Home Screen, SpringBoard, standalone PWA) instead of ours, use `python3 tools/pwa_ios.py` (same locks and build; see [pwa-reference/apple.md](../testing/pwa-reference/apple.md#tooling)).


```
python3 tools/ios_sim.py drive [--device iphone|ipad|duo|<UDID>] \
    [--tab <FST_DEBUG_TAB>] [--route <FST_DEBUG_ROUTE>] [--env KEY=VALUE ...] [--launch-arg=ARG ...] \
    (--steps "verb:arg; verb:arg; ..." | --steps-file /path/to/steps.txt) \
    [--rebuild]
```

- `--tab`/`--route`/`--env` set the same app-launch environment as `shot` (`FST_DEBUG_TAB`, `FST_DEBUG_ROUTE`, and any extra `FST_*` key), applied when `DriverTests` launches the app.
- `--env FST_DRIVER_CONTENT_SIZE=<UIContentSizeCategory raw value>` (e.g. `UICTContentSizeCategoryAccessibilityXL`) launches the app at that Dynamic Type size via `-UIPreferredContentSizeCategoryName`, for large-text captures without touching the simulator's global settings. It is a driver control key, not forwarded to the app.
- `--launch-arg=ARG` (repeatable, as for `shot`) appends app launch arguments, e.g. argument-domain settings defaults (`--launch-arg=-fst.settings.showKaraoke --launch-arg='<false/>'`). They travel as the JSON array control key `FST_DRIVER_LAUNCH_ARGS`.
- `shot --a11y increase-contrast|reduce-transparency` (repeatable) switches that simulator accessibility setting on for one capture and restores it afterwards, inside the lock (`simctl ui … increase_contrast`; Reduce Transparency writes `com.apple.Accessibility EnhancedBackgroundContrastEnabled`, which the app reads at launch). Right-to-left needs no setting: pass `--launch-arg=-AppleLanguages --launch-arg='(ar)' --launch-arg=-AppleTextDirection --launch-arg=YES --launch-arg=-NSForceRightToLeftWritingDirection --launch-arg=YES` (the app has no Arabic localization, so the language alone stays left-to-right).
- `--steps` is `;`-separated; `--steps-file` is newline-separated. Both may be given (file first, then inline); blank lines and `#` comments are dropped.
- First run builds the UI-test bundle with `build-for-testing` into `apple/DerivedData/lane-driver` (a few minutes, serialized on the build lock below); later runs skip straight to `test-without-building` (well under 30s) unless `Sources/`, `Apps/iOS/`, `Apps/iOSUITests/` or `project.yml` changed since the last build, or `--rebuild` is passed.
- On success, prints `ok: <path>` / `MISSING: <path>` for every `shot:`/`tree:` step so you know immediately whether an output actually landed.
- On failure, prints the last ~40 lines of the `xcodebuild` log and the `.xcresult` path; `DriverTests` itself also writes `/tmp/fst-driver-failure-<n>.png` and `.tree.txt` for the step that failed.

## Step vocabulary

Defined in `apple/Apps/iOSUITests/DriverTests.swift` (`DriverStep.parse`):

| Step | Effect |
|---|---|
| `tap:<id-or-label>` | Tap the first element whose accessibility identifier matches; falls back to an exact label match |
| `tapText:<label>` | Tap the first element with an exact label match |
| `tapRail:<id>\|<menu label>` | Tap a bar item, or, when the iPhone Duo vertical bar overflowed it, open the system More menu (`BottomOverflowBarButtonItem`) and tap the entry whose label starts with `<menu label>` (e.g. `tapRail:fst.song-detail.paths\|Paths`) |
| `tapIfExists:<id-or-label>` | Tap only if the element appears within 3 s (optional Close buttons, one-time alerts) |
| `tapXY:<x>,<y>` | Tap a point; both components `<= 1.0` are a normalized fraction of the window, otherwise device points |
| `swipe:<up\|down\|left\|right>[@id]` | Swipe the whole app, or one element when `@id` is given |
| `drag:<x1>,<y1>,<x2>,<y2>` | Press, drag slowly between two normalized window points and hold before release: an exact, momentum-free partial scroll (e.g. App Store captures) |
| `scrollTo:<id>` | Swipe up (up to 12 times) until the element exists and is hittable |
| `type:<text>` | Type into the current first responder |
| `wait:<seconds>` | Sleep |
| `waitFor:<id>` | Wait up to 20s for an element to exist |
| `back` | Tap the system `BackButton` (iPhone Duo puts it in the vertical bar), else the leading navigation bar button |
| `shot:<path>` | Write a full-screen PNG to an absolute host path |
| `tree:<path>` | Write `app.debugDescription` (the accessibility hierarchy) to an absolute host path — the fastest way to discover identifiers before scripting taps |
| `audit:<path>` | Run `performAccessibilityAudit(for: .all)` on the app as it is and write one line per issue (type, summary, element type, identifier, label, frame; `none` when clean) to an absolute host path. Bisect one audit finding without the full `IPadAccessibilityAuditTests` journey; never fails the drive |
| `duoWindow:<folded\|unfolded-landscape\|unfolded-portrait\|book>` | Switch the simulated iPhone Duo window of an app launched with `--env FST_DEBUG_DUO_WINDOW_REMOTE=1` (Darwin notification; no Device Hub or Accessibility permission). Shell evidence only: the real panel keeps its pixels ([platforms/apple/duo.md](../platforms/apple/duo.md)) |
| `rotate:<portrait\|portraitUpsideDown\|landscapeLeft\|landscapeRight\|faceUp\|faceDown>` | Set device orientation (ignored by the iPhone Duo outer display) |
| `home[:<icon label>]` | Press Home; with a label, page the Home Screen (up to 3 swipes) until an icon with that label is on screen. For Home Screen captures of the just-installed build, e.g. `home:FST; wait:1.5; shot:/tmp/home.png`. Run install and capture in one `drive` so other jobs' installs of the same bundle can't intervene |
| `resize:<fraction>` | iPad windowed multitasking: drag the window's resize corner towards that fraction of the screen width. From full screen iPadOS re-centres the window and clamps to its ~375 pt minimum, so small fractions give the compact (⅓ / Slide Over-like) window; a second `resize:0.5` from there grows to an intermediate regular width (~830 pt). For exact ½ / ⅓ use `tile:` |
| `fill[:<bundleId>]` | iPad: window controls › **Zoom**, so the window fills the screen. **End every resizing script with it**: iPadOS remembers each app's window size per orientation for the next launch. With a bundle ID it fills that app's window (bring it forward with `appLaunch` first) |
| `systemTree:<path>` / `systemTap:<id-prefix-or-label>` / `systemHold:<…>` | Dump, tap or long-press SpringBoard elements (window controls `window-controls:…`, `Zoom-button`, `resize-grabber`). The iPadOS **menu bar** belongs to SpringBoard: reveal it with `drag:0.5,0.0,0.5,0.12`, then `systemTap:Go` (or View, Song, Profile, Help) opens a menu. App queries by label (`tapText`) hung while the live menu bar was up |
| `systemDrag:<id-prefix-or-label>><x>,<y>` | Long-press a SpringBoard element 1 s, drag it slowly to a normalized screen point and hold 1 s (a Multitasking Dock icon to a screen edge: the iPhone Duo Split View attempt, [duo.md](../platforms/apple/duo.md#simulator-alias-duo)) |
| `appDrag:<bundleId>\|<id-prefix-or-label>><x>,<y>` | Long-press another app's element 1 s, drag it slowly to a normalized screen point and hold 1 s: drag and drop from another app (a Photos photo, identifier `PXGGridLayout-Info`, onto the feedback form beside it, #373) |
| `screenDrag:<x>,<y>><x>,<y>` | Long-press a normalized screen point 1 s, drag slowly to another and hold 1 s. Use it to drag from a background app tiled beside yours (`tile:Right@<bundleId>`): only the front app's elements are in the tree, so `appDrag` can't find them (#373) |
| `tile:<Left\|Right\|Arrange thirds\|Left and Right>[@<bundleId>]` | iPad: exact tiling (with `@<bundleId>`, of that app's front window, e.g. `appLaunch:com.apple.mobileslideshow` then `tile:Right@com.apple.mobileslideshow`; a background app's elements are not in the tree, so tile the source app beside yours before `appDrag`) from the window-controls menu (expand the controls, long-press Zoom, choose). A full-width window hides its controls a moment after filling, so the step drag-resizes first when needed. Measured on the 11-inch iPad Pro: landscape ½ = 600 pt, ⅓ = 396.5 pt; portrait ½ = 412 pt, ⅓ = the 375 pt minimum (all compact). "Fill" is deliberately not offered: it enters full screen, the controls leave the tree and the next SpringBoard query hung XCUITest; use `fill` |
| `windowFrame:<path>` | Append the app window's frame (points) to a host file (tiling evidence) |
| `appLaunch:<bundleId>` / `appTap:<bundleId>\|<id-or-label>` / `appTree:<bundleId>\|<path>` | Bring another app forward, tap or dump it (e.g. `com.apple.Preferences` to read Accessibility › Keyboards & Typing). Never change protected settings this way |
| `hold:<id-or-label>` | Long-press an app element 1.2 s (context menus, e.g. **Open in New Window**) |
| `closeWindow` | iPad: close the front app window (controls › Close; resizes a full-width window first so the controls show). iPadOS reconnects every open window at the next launch, so close any window a script opened; closing the last visible window ends the app process |
| `key:<[cmd+][shift+][alt+][ctrl+]key>` | Hardware-keyboard press: `key:cmd+2`, `key:shift+cmd+p`, `key:tab`, `key:down`, `key:return`, `key:escape`, `key:space` |
| `host:<command>` | The host (`ios_sim.py`) runs a command while the app keeps running, and the step waits for it: `host:pose folded\|unfolded\|half\|rotate-left\|rotate-right` (Duo, Device Hub), `host:capture outer\|inner\|auto <abs path>` (one Duo panel via `simctl io`), `host:menu Device/Keyboard/Toggle Software Keyboard` (a Device Hub menu command), `host:control Capture Keyboard` (a Device Hub window control by exact description; Toggle Software Keyboard is disabled until Capture Keyboard is on). Handshake: `<n>.request`/`<n>.done` files in `FST_DRIVER_HOST_DIR` (`HostBridge` in `DriverTests.swift` and `ios_sim.py`). Use for fold/unfold continuity: the app is never relaunched |

A `tree:` dump early in a script is the standard way to find an unknown identifier: run `drive` with just `wait:1; tree:/tmp/x.txt`, `grep` the file for `identifier:`, then script the real steps.

## Duo poses and panels

For a real unfolded-landscape comparison on iOS 27.3 use `hinge:3.14159265`, then `windowFrame:…`, `tree:…` and `host:capture inner …` inside the same `drive --device duo`. Verify the 951×669 app window and the lit 2853×2007 framebuffer. A Debug geometry override or a runner screenshot does not establish panel identity. See [Mac and Duo validation](../testing/apple/mac-journeys.md#unfolded-duo-comparison).

Xcode 27.1 has no `simctl`/XCTest fold or rotation for iPhone Duo (`rotate:` leaves the outer window portrait). The only controls are Device Hub's on-screen pose buttons (Xcode 27.1: **Rotate Right**, **Closed**, **Book**, **Open** under the device; no Rotate Left), which `ios_sim.py` drives by **UI scripting** (operator decision, 2026-09-28): the Accessibility API presses the button, then the lit-panel check verifies the result ([platforms/apple/duo.md](../platforms/apple/duo.md#simulator-alias-duo)). The lit-panel check screenshots each panel with `simctl io` and retries a failed or stalled screenshot (3 attempts, 120 s each, reason logged to stderr): a Duo's first screenshot after its first boot on a new runtime can fail on a slow host. A pose that reads `unknown` (neither or both panels lit yet) is re-detected up to four times, 15 s apart, before `--pose` fails. System Events cannot do it on macOS 27 (it reports every DeviceHub process with unix id 0 and no windows), so the presses go through `tools/device_hub_ax.swift`, compiled on first use to `apple/DerivedData/sim-tool/device_hub_ax` and addressed by pid.

**Opening Device Hub.** Every pose/menu command first looks for a Device Hub window titled `iPhone Duo (FST) – …` that shows the pose buttons (visible standard windows first; a minimized one is restored). Without one it launches Xcode if no `/Applications/Xcode*.app` copy is running (copies share one bundle id, so `open -a Xcode.app` only activates a running `Xcode-beta.app`; any running copy's Xcode and Device Hub are accepted), chooses **Xcode › Open Developer Tool › Device Hub**, waits for the window, and otherwise opens **File › New Window** in the frontmost DeviceHub process and selects the device's sidebar row (`TableRow.Device.<UDID>`). Windows showing other projects' devices (`iPhone Duo (HASS)`, HA probes) are never reused or closed, and Xcode documents are never touched. Each wait times out after 45 s with a message naming the step (exit 5).

```
python3 tools/ios_sim.py pose                               # prints folded | unfolded | unknown (lit panel)
python3 tools/ios_sim.py pose --set unfolded                # folded | unfolded | half | rotate-left | rotate-right
python3 tools/ios_sim.py pose --list-controls               # device window controls + Device Hub menus (calibration)
python3 tools/ios_sim.py pose --menu "Device/Keyboard/Toggle Software Keyboard"
python3 tools/ios_sim.py drive --device duo --pose folded --set-pose --timeout 400 \
    --steps "wait:5; host:pose unfolded; wait:3; host:capture inner /tmp/inner.png; host:pose folded"
python3 tools/ios_sim.py shot --device duo --pose half --set-pose --display auto --out /tmp/half.png
python3 tools/ios_sim.py shot --device duo --pose folded --set-pose --rotate right --out /tmp/rot.png
python3 tools/ios_sim.py drive --device duo --pose unfolded --steps "wait:3; shot:/tmp/inner.png"
python3 tools/ios_sim.py drive --device duo --pose folded --record /tmp/pop.mp4 --display outer --steps "…"
python3 tools/ios_sim.py shutdown --device duo              # leave the Duo off when done
```

- `--pose folded|unfolded|half` (`shot`, `drive`): checked right after boot inside the lock. `half` (partially open) runs on the inner panel, so it verifies like `unfolded`. A mismatch exits **3** with instructions; `--set-pose` presses the Device Hub control first (same lock hold, so another lane's shutdown cannot reset the pose in between).
- `--rotate left|right` (`shot`, repeatable): rotates through Device Hub after the pose check (left = three Rotate Right presses); each press waits for an unchanged pose plus a changed lit-panel image, and only warns when the panel never changes (an orientation the app or system does not use, such as upside down).
- `pose --set …`: same actions standalone. Exit codes: 3 pose not reached, 4 no permission, 5 no matching Device Hub control or a Device Hub step timed out (run `--list-controls` and adjust `_POSE_KEYWORDS` in `tools/ios_sim.py`; calibrated 2026-10-04).
- Tab buttons on Duo: tap them by symbol identifier, which differs by bar: the vertical bar (folded, inner landscape) reports filled symbols (`trophy.fill` for Compete); the inner-portrait horizontal bar reports outline ones (`trophy`). `tapText:<title>` can hit a zero-size duplicate and fail. Every pose shows the phone tabs (#337): with a player, `FST_DEBUG_TAB=statistics` pushes Statistics on a tab and `leaderboards`/`rivals` resolve to Compete; use `FST_DEBUG_ROUTE` to open those pages.
- Gestures at a point on the Duo inner display: `app.coordinate(withNormalizedOffset:)` taps and drags (`tapXY`, `drag`) do not land there, while element taps do. A coordinate taken from the app window lands (`IPadAccessibilityAuditTests.screenOrigin`: the window's origin coordinate offset back by its frame; scrim tap and evidence scrolls, Lane A11Y4). Start drags left of the vertical bar (≈ 80 pt at the trailing edge): a drag started on it presses its tab buttons.
- `shot:` captures the outer (primary) panel: on the inner display it writes a black image, so use `host:capture inner <path>` there.
- Give `drive` a longer `--timeout` (e.g. 400) when it has `host:pose` steps: each pose change takes 5–15 s.
- `--display outer|inner|auto` (`shot`; `drive` with `--record`): which panel is captured or recorded (`primary` / `primary-1`); `auto` is the lit one (`shot` only).
- `--record <file.mp4>` (`shot`, `drive`): `simctl io recordVideo` for the run. `shot:` steps run only after XCUITest sees the app idle, so they never show push/pop or toolbar transitions; a recording does.
- Every command boots through `boot_exclusive`, which shuts down other FST devices first. A pose does not survive the Duo being shut down (it boots closed), so set it in the same command as the capture.

### Accessibility permission (UI scripting)

The scripting needs the macOS **Accessibility** permission for the *responsible* process (the app that started the agent or terminal, not `python3` or the helper; granted to the Claude Code helper 2026-10-04). The helper uses the Accessibility API directly, so no Automation → System Events approval is needed. Without it every scripting command exits **4** before taking the simulator lock and prints the exact app, found with `responsibility_get_pid_responsible_for_pid`:

```
System Settings > Privacy & Security > Accessibility > "+" > <that .app> > switch on
```

Quit and reopen that app, then re-run. For Claude Code sessions launched by the Claude desktop app the responsible app is `~/Library/Application Support/Claude/claude-code/<version>/claude.app`. **Agents never change privacy settings**: no `tccutil`, no TCC database edits, no clicking the prompt for the operator.

## Examples

```
# Discover what's on screen, then open the drawer and confirm it renders.
python3 tools/ios_sim.py drive --tab settings \
    --steps "wait:1; tree:/tmp/tree.txt"
python3 tools/ios_sim.py drive --tab settings \
    --steps "tap:fst.shell.drawer.open; wait:1; shot:/tmp/drawer.png"

# Scroll a sheet and confirm a lower section appears.
python3 tools/ios_sim.py drive --tab settings \
    --steps "wait:1; swipe:up; wait:1; shot:/tmp/settings-scrolled.png"

# Open the profile sheet and search.
python3 tools/ios_sim.py drive \
    --steps "wait:1; tap:fst.profile.open; wait:1; tap:fst.profile.search; type:Fixture; shot:/tmp/search.png"
```

## How it works

`drive` builds `FestivalMobileUITests` once with `build-for-testing`, then re-runs only `DriverTests/testDrive` with `test-without-building -only-testing:FestivalMobileUITests/DriverTests/testDrive`. The step script is written to a temp file and passed to `xcodebuild` as `TEST_RUNNER_FST_DRIVER_STEPS_FILE`; xcodebuild's `TEST_RUNNER_` convention re-exposes it (prefix stripped) as `FST_DRIVER_STEPS_FILE` in the *test process's* own environment — the same mechanism carries `--tab`/`--route`/`--env` in as `FST_DEBUG_*`, which `DriverTests` then forwards onto `app.launchEnvironment` before `app.launch()`. The simulator shares the host filesystem, so `DriverTests` reads the step file and writes `shot:`/`tree:` outputs with plain absolute paths — no `simctl push`/`pull` needed.

## Locks

Two separate `flock`s, never held at once. Inside each, `tools/devcap.py` also takes the matching machine-wide gate (a `build` slot, or the device gate plus a `simulator` slot) shared with other repositories ([capacity](../platforms/apple/capacity.md)):

- `~/.fst-build.lock` — held only around the `xcodebuild build-for-testing` compile step (see `build_lock()` in `tools/ios_sim.py`; `build` and `lane_integrate.sh`'s `swift build` use the same lock). Released before touching the simulator.
- `~/.fst-sim.lock` — held for the `test-without-building` run, exactly like `shot`'s install/launch/screenshot sequence. Never call `simctl` or `xcodebuild test` directly against the shared simulator; always go through `tools/ios_sim.py`.

### 5-minute lock-hold rule (added after a real starvation incident)

One lane's `xcodebuild test-without-building` run held `~/.fst-sim.lock` for
10+ minutes covering many `-only-testing:` selectors in one invocation,
starving every other lane's queued `shot`/`drive`/`uitest`. Rules for any
script that takes the simulator lock:

- **Bound every single lock hold to ≤5 minutes.** `drive`'s `--timeout`
  defaults to 180s; `uitest`'s defaults to 300s. Both kill `xcodebuild` (via
  `subprocess.run`'s own timeout) and the app under test (`simctl terminate`)
  on expiry, so a hang can never pin the lock past the timeout.
- **Batch, don't bundle.** A long list of tests must run as several bounded
  `xcodebuild` invocations, each acquiring and then fully releasing the lock,
  rather than one invocation covering the whole list. `uitest` does this
  automatically via `--batch-size` (default 3 selectors per lock hold).
- Never write a one-off runner that calls `xcodebuild test`/`simctl` directly
  against the shared simulator to work around this — extend `tools/ios_sim.py`
  instead so every lane gets the same bounded-hold behavior.

## uitest (real XCUITest classes)

`python3 tools/ios_sim.py uitest --only <Class>[/<testMethod>] [--only ...]`
runs ordinary `XCTestCase` journey files under `apple/Apps/iOSUITests/`
(anything added there builds automatically — no project.yml change needed),
as opposed to `drive`'s single scripted `DriverTests/testDrive` step sequence.
It reuses `drive`'s build-for-testing product/DerivedData and staleness check,
then runs the given selectors in batches per the lock-hold rule above:

```
python3 tools/ios_sim.py uitest \
    --only ShellJourneyTests --only LeaderboardsJourneyTests \
    --only NotificationsJourneyTests --only FirstRunJourneyTests
```

Journey tests that need the loopback mock service start/assert it themselves
(same `FST_API_BASE_URL`/`FST_FIXTURE_SCENARIO` convention as
`FestivalMobileUITests.swift`); `uitest` does not manage
`tools/mock_service.py` for you — start it separately first.

Selectors are `Class/testMethod`: `uitest` adds the target itself, and a
target-prefixed selector runs nothing (which `--fail-on-skip` reports). On a CI
runner, `ci-device --type "<type>"` creates (or reuses) that type's simulator for
`--device "$UDID"`, and `--pose folded` checks an iPhone Duo UDID by screenshot,
so a CI Duo runs folded journeys without Device Hub
([CI journeys](../testing/apple/xcuitest.md#ci-journeys)).

## Limitations

- One step failure stops the whole script (steps are not retried or skippable).
- `type:` sends keys to whatever the OS considers the first responder; tap the target field first.
- `tapXY`/coordinate taps are a last resort — prefer `tap:<identifier>` so scripts survive layout changes.
- The XCUITest process itself only speaks the accessibility tree; anything invisible to accessibility (e.g. raw Metal/Canvas content) can't be asserted this way, only screenshotted.

## Known quirks

| Symptom | Resolution |
|---|---|
| `tap:<identifier>` doesn't reliably toggle a SwiftUI `Form` `Toggle` row (found by the Suggestions lane; `tapXY` worked around it) | Fixed in `DriverTests.swift`: `element(identifierOrLabel:)` now checks `app.switches[id]` first (a generic `.any` descendant match can resolve to a non-hittable container instead of the actual switch), and `.tap` taps a `.switch` element at its trailing-edge coordinate (`dx: 0.9`) instead of dead center, since a Form Toggle row's center can land on the label rather than the knob. No script changes needed going forward — plain `tap:<toggle-id>` now works. |
