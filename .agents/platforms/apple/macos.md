# macOS host limits and tooling

> **What:** native AppKit architecture, storage and host constraints for FestivalDesktop, plus `tools/mac_app.py`, the window-only evidence tool. **Read when:** building, launching or capturing the Mac app, or claiming macOS evidence. In-process alternative: [hosted snapshots](../../testing/apple/hosted-snapshots.md). Design: [design/apple/macos.md](../../design/apple/macos.md).

## Native architecture

File > Close releases the primary window's live and artwork demand, not the process or navigation stack. A Dock reopen shows the same window, even if Settings is already open. Quit ends the process. HIG `references/hig/multitasking.md` (should): preserve context across interruptions.

| Owner | Contract |
|---|---|
| `apple/Apps/macOS/FestivalDesktopApp.swift` | Native `NSApplication` + retained delegate; one reopenable `NSWindowController`, default 1280×820, minimum 760×540, restored frame. `AKMainWindowController` is the native owner, not a hosted view. |
| `Mac/AppKit/App/AKContext.swift` | `AKContext` holds `MacAppModel`, `FestivalSession`, a weak `AKNavigating`, and visible instruments. `AKNavigating`: `push`, `pop`, `select`, `replaceTop`, `selectDetail`, `closeDetail() -> Bool`, `presentSheet`, `dismissSheet`, `openSettings(pane, topic:)`, `showLicenses`, `presentPopover(_:from:)`. The one-argument Settings convenience delegates to `topic: nil`. |
| `Mac/AppKit/App/AKPageController.swift` | `AKPageController(context:)`: title, `refresh()`, page-tool changes, active `NSScrollView`, `primaryList`, `firstRunPage`, `publicationDidChange()`, Quick Links and the focused top column's commands. `AKListNavigable` supplies selection/activation/scroll/section/Copy. |
| `Mac/AppKit/App/AKRouteDestination.swift` | One exhaustively typed route/root factory. Feature factories implement `make(_ route: AppRoute, context: AKContext) -> NSViewController?` and `root(for section: FestivalSection, context: AKContext) -> NSViewController?`; Settings also implements `settings(_ pane: SettingsPane, context: AKContext) -> NSViewController`. Unknown/missing native owners fail explicitly. |
| `Mac/AppKit/App/AKSectionStack.swift` | Owns retained controllers, route/account identity and reading positions; content width after the sidebar drives `OnDemandSplitPolicy`. A changed song re-resolves; unavailable stays readable without popping. Core owns the shared policy and tests; R2 aligns desktop Compete-to-Rival Detail with UIKit without affecting UIKit. |
| `Mac/AppKit/Common/AKLayout.swift`, `AKStates.swift` | Native layout/AX, card and row surfaces, plus explicit loading/empty/failed/paused states. Feature-local parallel state or material surfaces are not native owners. |
| `Mac/MacAppModel.swift`, `Mac/MacNavigation.swift` | Keep one existing Mac model, navigation model and session. `AKObservation` observes model changes and schedules native updates outside tracking. Routes and launch policy remain in `FestivalAppSupport`. |

`AKSheets` owns native Search, Profile, Notifications, What's New and First Run: `firstRun(page: FirstRunPageKey, context: AKContext)` plus the context-only factories. The `Settings` selection opens the window, never the sidebar; `showLicenses()` opens inside About. Popovers use a toolbar identifier or native view anchor; a menu is the fallback. `AK` is the AppKit prefix, not `MK`/MapKit.

## Artwork and Songs storage

- `FestivalLaunch.makeSession` constructs both renderers' cache and sync stores from the validated client's origin. An invalid launch configuration must surface the original client error without attaching live updates or production stores. Only the isolated optimized driver supplies a separate home and exact-origin artwork transport.
- Artwork remains decorative, muted behind content and absent from AX. Use the shared bounded decoded `ArtworkCache` plus user-controlled local-first `ArtworkDiskStore` in `Caches`; no bundled third-party art and no renderer-specific image pipeline.
- Album Art Sync defaults ON. OFF only blocks future disk writes; local art stays readable and mounted layers remain. Explicit Clear Album Art renames only `Sync/Artwork`; Clear All renames `Sync/Artwork` and `Sync/Songs` separately while retaining committed rows in memory. The Apple disk owner uses `Sync/Artwork/v2`, directory `flock` leases and same-directory POSIX rename staging; hygiene never broadens a shallow fixture root or modifies manifests when writes are OFF.
- Songs uses the independent, always-writable atomic `Sync/Songs/v1/snapshot.json`, `/api/sync?domains=songs` and `/api/sync/ws?v=1`; it never consults `ArtworkNetworkGate` or Low Power. A disk snapshot is stale, never observes publication, and waits for a live replacement. The same-publication revision is `catalogRevision`; publication rollover uses a separate generation. Artwork still stops fetches under Low Data/Low Power/inactive rules while allowing existing local art.
- Bare/hosted `FestivalSession` stores stay in memory. Native fixture launches must use an explicit numeric loopback origin before model creation or sync/art networking; an invalid or absent probe origin fails closed, without fallback or touching real defaults. No live service calls for this lane; [service safety](../service-safety.md) owns the allowlist and side effects.

## Limits

- The macOS UI-test scheme uses local **ad-hoc signing for development only**; distribution signing needs separate approval.
- `xcrun automationmodetool status` reports Automation Mode **disabled, requiring user authentication**. The ad-hoc runner timed out enabling automation before running a test. **Do not enable or bypass this setting from an agent.**
- Claim no macOS GUI/accessibility pass until a signed `.xcresult` actually contains test results. SwiftPM does not measure `apple/Apps/macOS` coverage.
- `AKJourneyShellTests`, `AKJourneyPagesTests` and `AKStateJourneyTests` exercise the real AppKit window, split toolbar, keyboard navigation, pages, settings and sheets. Keep pure policies separate. An interface or a compiled XCUITest is not parity evidence.
- The 120 Hz p99 target belongs to the authorized physical Macmini9,1 M1 8 GiB lab, not this M5. `AKMacPerf.start(window:)` is `#if FST_PERF_MAC_DRIVER` only. Distribution, protected signing/ASC, hardware qualification and authenticated GUI execution are separate owner gates.

## `tools/mac_app.py`

Debug `song:history` and `song:leaderboard` use the same `selectDetail` path as the visible actions. This gives the selected board the window title and commands in a wide split and pushes it at compact widths.

| Command | Does |
|---|---|
| `build [--configuration Debug]` | xcodegen + `xcodebuild -scheme FestivalDesktop` into `apple/DerivedData/mac` under `~/.fst-build.lock` |
| `launch [--tab T] [--route R] [--profile sfentonx\|id:name] [--anonymous] [--size WxH] [--env K=V]` | Quits the previous instance (`~/.fst-mac-app.pid`, one per host), starts the app with `-ApplePersistenceIgnoreState YES` and Debug deep links (`FST_DEBUG_TAB`, `FST_DEBUG_ROUTE`, in-memory `FST_DEBUG_PROFILE`, `FST_DEBUG_WINDOW_SIZE`), waits for its window |
| `resize --size WxH` | Sets the running window's content size |
| `command <c>` | Debug shell driver: `select:<n\|destination>`, `route:<FST_DEBUG_ROUTE syntax>`, `back`, `refresh`, `search`, `profile`, `notifications`, `whatsnew`, `sort`, `filter`, `settings[:<pane>]` (General…About), `song:<leaderboard\|history\|paths>` (the selected song), `menus` (writes the menu bar to `/tmp/fst-mac-menus.txt`; enabled states read disabled while the app is in the background, which the tool never changes), `key:<up\|down\|left\|right\|home\|end\|return\|escape\|j…>[:cmd+opt…]` (a key press through `NSWindow.sendEvent`, menu key equivalents first; the real responder chain, no event tap or permission), `minimize` / `restore` (covers the main window with an opaque window of the app's own and removes it, which changes its occlusion state: AppKit ignores `miniaturize` from an inactive app, an ordered-out last window quits a SwiftUI `Window` app and AppKit keeps a moved window partly on screen), `dismiss` |
| `shot --out PATH [--out …] [--wait S] [--window TITLE]` | `screencapture -x -o -l <CGWindowID>` of the app's largest layer-0 window only (or the one whose title contains `TITLE`: the Settings window is titled for its pane, e.g. `General`, `Paths`; `Songs` also matches the main window) |
| `quit` | Debug quit notification → `NSApp.terminate` (SIGTERM fallback) |

- **Never capture the full screen** (the operator's private desktop): `shot` refuses without the app's window ID, which `tools/mac_window.swift` finds through `CGWindowListCopyWindowInfo` filtered to the app's PID. Captures need the terminal's Screen Recording permission (granted on this Mac as of 2026-10-02).
- `resize`, `command` and `quit` are Debug-only distributed notifications handled by `MacDebugHooks` (`apple/Sources/FestivalUI/Mac/MacDebugHooks.swift`): no Apple Events, so no Automation or Accessibility prompt. Release builds ignore them. The native shell must preserve the debug command seam, not a SwiftUI host.
- A Debug `--size` launch skips the frame autosave so a saved frame cannot override it.
- Operator-facing shots use the live service with `--profile sfentonx` and go to `~/FestivalShowcase/native-mac/` ([strategy](../../testing/strategy.md)); never commit them.
- Menu-bar focused values (Sort/Filter, the Song menu) are nil while the app is not frontmost, so `sort`/`filter` do nothing from a background launch; `song:paths` posts its own Debug notification instead.
- Pure parts are tested in `tools/tests/test_mac_app.py`.
- The inactive window may draw a gray selection. Check focused keyboard behavior independently on an authorized GUI runner.

## Historical SwiftUI performance

These entries describe the historical shell and do not certify native AppKit frame rates or behavior.

Methodology, rules and the last measured numbers (Debug, Release probe, Release; Mac and iPad): [architecture.md § Performance](architecture.md#performance), tool `tools/apple_perf.py`.

- On macOS `scenePhase` stays `.active` for a visible-or-hidden window of a background app, so every continuous decoration also checks `AnimationActivity.sceneActive` (scene active and `\.festivalWindowVisible`, set from `NSWindow.occlusionState` by `MacWindowConfigurator`). A covered window reads 0% CPU; measure with the window uncovered.
- `FST_DEBUG_STILL_BACKGROUND=1` stills carousel, pulses, marquees and the arc spinner; `FST_DEBUG_NO_BACKDROP=1` drops the backdrop, for bisecting.
- **Songs scroll stress** (`apple_perf.py mac --stress`): far jumps teleport ([architecture.md § Performance](architecture.md#performance)); near jumps still animate and build rows inside `NSTableView`'s scroll, so the pass logs ~23–26 units ≥ 100 ms. Manual trackpad scrolling cannot be driven without Automation Mode.

## Historical SwiftUI Release build (2026-10-02)

These are the retired shell's measurements, not current AppKit performance or first-run behavior.

- `python3 tools/mac_app.py build --configuration Release` (1 min 50 s clean on this Mac) produces a universal (arm64 + x86_64) `FestivalDesktop.app` of 61 MB, **ad-hoc signed** (`Signature=adhoc`, no team; project `CODE_SIGN_IDENTITY: "-"`). Distribution signing and notarization need separate approval.
- `launch --configuration Release` showed the window in 1.3–1.7 s over three launches (tool-measured, includes its 0.25 s poll). Release ignores the `FST_DEBUG_*` environment and the Debug notifications, so it opens with the persisted profile and its own first-run state (the Song Info carousel on first launch) and `quit` falls back to SIGTERM.
- Historical SwiftUI Release with the first-run sheet over Songs: see the CPU row in [architecture.md § Performance](architecture.md#performance) (the retired sheet's demo glow was a SwiftUI `repeatForever` shadow). This measurement does not describe current AppKit first-run behavior or performance.
