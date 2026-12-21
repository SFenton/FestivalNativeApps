# Native macOS AppKit renderer

> **What:** the shipping Mac renderer boundary and its native feature seams. **Read when:** implementing a Mac shell, route, page or control, or registering its canonical owner.

Status: **current**, 2026-12-18. Provenance: approved MAC spec and R2; no tracker issue supplied. This is a renderer decision, not a feature-parity or certification claim.

## Rules

- **R1. FestivalDesktop is native AppKit.** `NSApplication`, a retained delegate and one reopenable window own the shipping shell; do not host or import SwiftUI, use Catalyst, a WebView, a placeholder route or a fake-success fallback. Apple source, apps, tests and templates must not import SwiftUI or Charts or introduce hosting, representable, photo-picker, image-rendering or preview components; there is no inert exemption.
- **R2. Share data and policy, never renderer views.** `MacAppModel`, `MacNavigationModel`, `FestivalSession`, `FestivalAppSupport` routes/launch policy and renderer-independent feature models remain shared. UIKit and AppKit controllers, views and chrome stay in their own trees; do not import either renderer's views into the other. Keep pure models and policies under their existing names; remove rendering-only definitions.
- **R3. Use the typed feature seams.** `AKContext` carries the model/session, weak `AKNavigating` and visible instruments. `AKPageController` owns title, refresh, page tools, active scroll view, `primaryList`, `firstRunPage`, `publicationDidChange()` and Quick Links. The factory is `AKRouteDestination`; absent downstream factories fail explicitly, not with an empty controller. The AppKit renderer keeps native AppKit controls, focus and accessibility.
- **R4. Preserve navigation and reading position.** `AKSectionStack` retains controllers per route and account, stores scroll positions by controller and applies the shared `OnDemandSplitPolicy` to content width after the sidebar. Songs never splits; narrow content pushes. Escape/Back close an open detail before leaving a pushed list. Publication changes refresh in place and re-resolve song routes without popping; stale work is guarded by generation, entity, publication and account.
- **R5. Keep actions and surfaces native.** A page publishes actions to the unified toolbar and menu bar through the same state and selector; disabled and checked states stay equivalent. Use native list/table/collection reuse, standard controls and `AKListNavigable` for selection, scrolling and Copy. Explicit native state views own loading, empty, failure and paused outcomes. `AKMainWindowController` owns the one sheet queue and popover; Settings is a separate window, not a sidebar row.
- **R6. Keep performance and storage independent of rendering.** Stable identities, lazy realization and bounded off-main projection/decode are required; no scroll-time full reload or synchronous IO. Keep the shared bounded decoded cache, local-first artwork disk store and independent always-writable Songs snapshot. The renderer never decides network or publication safety. HIG [Accessibility](../design/apple/macos.md#hig-routing) and [Focus and selection](../design/apple/macos.md#hig-routing) govern native AX, contrast and scaling; `tools/pattern_guard.py` enforces the renderer boundary, not product completion.

## Canonical implementation

| Mac owner | Responsibility |
|---|---|
| `apple/Sources/FestivalUI/Mac/AppKit/App/AKContext.swift` `AKContext`, `AKNavigating` | Shared feature context and shell operations |
| `apple/Sources/FestivalUI/Mac/AppKit/App/AKPageController.swift` `AKPageController` | Page, tools, Quick Links, list and publication seam |
| `apple/Sources/FestivalUI/Mac/AppKit/App/AKRouteDestination.swift` `AKRouteDestination` | Exhaustive route and root dispatch |
| `apple/Sources/FestivalUI/Mac/AppKit/App/AKSectionStack.swift` `AKSectionStack` | Retained route controllers, split geometry, scroll restoration and song re-resolution |
| `apple/Sources/FestivalUI/Mac/AppKit/App/AKMainWindowController.swift` `AKMainWindowController` | Native window, navigation, toolbar and modal policy |
| `apple/Sources/FestivalUI/Mac/AppKit/App/AKApplicationDelegate.swift` `AKApplicationDelegate` | Retained process entry/delegate |
| `apple/Sources/FestivalUI/Mac/AppKit/App/AKMainMenu.swift` `AKMainMenu` | Native menu-bar adapter; one page-command state |
| `apple/Sources/FestivalUI/Mac/AppKit/Common/AKLayout.swift` `AKLayout` | Shared native layout and accessibility helpers |
| `apple/Sources/FestivalUI/Mac/AppKit/Common/AKListNavigable.swift` `AKListNavigable`, `AKToolbarAction` | Selection navigation and toolbar/menu descriptors |

The feature factories (`AKSongsRoutes`, `AKSongDetailRoutes`, `AKLeaderboardsRoutes`, `AKProfileRoutes`, `AKRivalsRoutes`, `AKSettingsRoutes`) and sheet factory (`AKSheets`) are downstream contracts, not a claim that every consumer exists or is wired. The explicit R2 detail seam is `selectDetail(_:)`, `closeDetail() -> Bool`; `openSettings(_ pane: SettingsPane, topic: SettingsTopic? = nil)` keeps a one-argument convenience, `showLicenses()` lives in About, and `presentPopover(_:from:)` anchors to a toolbar identifier or native view with a menu fallback. See [Mac architecture](../platforms/apple/macos.md#native-architecture).

## Decision

The operator's 2026-12-18 AppKit mandate overrides the historical SwiftUI Mac default; no tracker issue was supplied. **Chosen:** native AppKit, AK prefix, not MK/MapKit. Alternatives: (A) keep SwiftUI as the shipping shell (rejected: explicit mandate and native menu/window/AX seams); (B) Catalyst (rejected: explicitly not the shipping target); (C) replace the shared stack (rejected: retain the existing Mac model, session and renderer-independent policies). HIG `designing-for-macos.md` says to use the menu bar and support large displays, keyboard and pointer workflows; `toolbars.md` requires every toolbar item to be a menu command. The native split's no-divider/fixed-midpoint choice remains separately owned by [split-panes](split-panes.md).

## Known debt

- Historical SwiftUI Mac tests, captures and menu rules are reference evidence only; they are not active AppKit owners. Feature completion and native hosted/GUI/AX evidence are separate gates.

## Guards (`tools/pattern_guard.py`)

- `appkit-renderer/apple-no-swiftui`: no SwiftUI/Charts imports or qualified use, conditional imports, unqualified SwiftUI view/property-wrapper components, hosting, representable, `PhotosPicker(Item)`, `ImageRenderer` or preview components across Apple sources/apps/tests and Swift tool templates; the token generator must not emit imports either.
- `appkit-renderer/appkit-no-legacy-renderer`: AppKit sources cannot import SwiftUI/UIKit, host them or reference their renderer types.
- `appkit-renderer/appkit-app-no-swiftui-import`: no SwiftUI imports in the Mac application, including its entry point.
- `appkit-renderer/appkit-app-no-hosting`: no UIKit import or legacy hosting/controller use in the Mac application.
- `appkit-renderer/uikit-no-appkit-renderer`: UIKit cannot import AppKit or reference its controllers/views; `AK` names are not a shared namespace.
