---
name: appkit-design
description: Apply Apple HIG to native FestivalDesktop AppKit windows, sidebar, toolbar and menu commands, on-demand split, popovers, sheets, focus, materials, text and accessibility. Use for Mac UI decisions and review, not UIKit mobile adaptation.
---

# Skill: AppKit design

> **What:** the native Mac design workflow for `FestivalDesktop`. **Read when:** choosing a Mac control, changing shell chrome or adapting a page/control to the desktop. Architecture and source rights: [AppKit architecture](../appkit-architecture/SKILL.md).

## Before deciding

1. Read the owning [pattern](../../patterns/README.md), page/control spec and Mac notes; run `python3 tools/pattern_guard.py which <file>`. Check the web's behavior and states, not mobile geometry. The [consistency sweep](../consistency-sweep/SKILL.md) decides conflicts; [design-decision](../design-decision/SKILL.md) records owner-chosen or new decisions.
2. Run `python3 ~/.claude/skills/apple-hig/scripts/hig_route.py --request-file -` with the exact request, then read every routed reference. Start with `designing-for-macos`, `windows`, `sidebars`, `split-views`, `toolbars`, `the-menu-bar`, `keyboards`, `focus-and-selection`, `accessibility`, `materials` and `motion` when relevant; use `lists-and-tables`, `sheets`, `popovers` or `settings` when the request names them. The pin and rights boundary are [here](../appkit-architecture/SKILL.md#sources-and-rights).
3. Preserve each HIG clause's strength: must, prefer/should or consider. Apple HIG wins over Fluent on conflicts; native Mac chrome does not copy web chrome. Cite the routed reference file and clause strength in page/control Mac notes. No unreviewed external scripts or optional MCP tools are required.

## Shell and native controls

- `NSWindowController`: one primary reopenable window, default 1280×820 pt and minimum 760×540 pt; restore frame and destination/reading position. This is a product decision, not a generic AppKit sizing recommendation. Keep system close/minimize/zoom/full-screen behavior, title and inactive appearance; avoid custom window chrome. Settings is a separate native window, not a sidebar row.
- `NSSplitViewController`: collapsible native sidebar (shown by default), then content; native selection and a profile footer. Critical profile actions are also available elsewhere (toolbar/menu). Use native `NSToolbar` items and a unified shell toolbar: Back/sidebar, contextual actions and trailing Search/bell/profile. Every toolbar action must also be a menu command; use shared validation and enabled/check state, and include tooltips where appropriate.
- Keep native `NSMenu`/responder-chain text editing ahead of row copy; use standard File Close, Edit, View, Go, Song, Profile, Window and Help organization from the [Mac design note](../../design/apple/macos.md). Use standard key equivalents without repurposing them (e.g. Command-Comma for Settings); provide focused top-column commands and do not let a page under a push publish actions.
- Use `OnDemandSplitPolicy` on eligible routes: full width initially, fixed midpoint in the content area when both panes can be at least 360 pt, push at narrower sizes and on Songs. Keep selected trail and preserve position; Escape/Back/Close return as specified by the route. The no-drag/no-drawn-divider decision has an Increase Contrast exception; do not silently replace it with a draggable system divider. See [split panes](../../patterns/split-panes.md).
- Prefer a native popover for a compact set of related choices (e.g. Songs Sort); use a native sheet for longer forms (e.g. Songs Filter), explicit completion or a queued modal. Do not stack sheets. `presentPopover(_:from:)` identifies a toolbar item or `NSView` anchor; fall back to a menu when there is no anchor. Keep profile/search/notification/first-run/What's New presentation separate from persistent navigation.
- Use a view-based `NSTableView`/`NSTableCellView` for selectable rows and `NSCollectionView` for a genuine grid. Use semantic native controls rather than click handling on plain `NSView`s. Keep list rows/cells reusable and let keyboard focus, selection and accessibility describe the same logical item.
- System chrome uses system materials; do not apply glass to content or decorate art as information. Use the shared design tokens and `FestivalText`/contrast rules for content, semantic colors for native controls and system text styles for scaling. Gate newer visual APIs to their SDK availability; macOS 14 remains the baseline. Respect Increase Contrast, Reduce Motion and Reduce Transparency without hiding actionable content.

## Accessibility and evidence

- Every interactive control needs a stable registry-backed identifier and a separate meaningful name/role/state. Icon-only controls need explicit labels and useful tooltips; decorative artwork must not enter the AX tree. Preserve reading order and focus; do not duplicate an action for toolbar and menu in the page's AX tree.
- Use native focus rings/selection, support Full Keyboard Access and row arrows, Home/End, Return, Escape and scrolling selection into view. Keep native edit actions before list copy. At large text verify reflow, no clipping, no overlap and usable hit targets; contrast and selection cannot rely on color alone.
- Cover toolbar/menu parity, focus, `AKListNavigable`, sheet queue, split-to-push resize and restore in hosted AppKit tests. Check native `NSView` AX hierarchy, names/roles/values/order and bitmaps of real states. A SwiftUI host, mock control or static capture is not AppKit evidence. GUI XCUITest must actually execute with existing authorization; do not enable Automation Mode.
- Follow [fixture policy](../../testing/fixtures.md), and report fixture versus live data explicitly. AppKit design is distinct from [UIKit design](../uikit-design/SKILL.md); do not use iPhone hit targets or Duo geometry as Mac defaults.

## Official references

- [Apple HIG: Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos), [Windows](https://developer.apple.com/design/human-interface-guidelines/windows), [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars), [Split views](https://developer.apple.com/design/human-interface-guidelines/split-views), [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars), [The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar), [Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility).
- [Apple AppKit: NSToolbar](https://developer.apple.com/documentation/appkit/nstoolbar), [NSResponder](https://developer.apple.com/documentation/appkit/nsresponder), [Accessibility for AppKit](https://developer.apple.com/documentation/appkit/accessibility-for-appkit). These references are linked, not copied; see [sources and rights](../appkit-architecture/SKILL.md#sources-and-rights).
