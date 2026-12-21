# Global search — Mac notes

> **What:** how global search differs on macOS from the [iPhone design](ios.md). **Read when:** changing global search on the Mac. Behavior: [spec.md](spec.md).

Search and Profiles use `AKSheetsNativeTable`'s visible cells in row order, including full-width headings and both results of a paired row. A resize or scope change must not leave a proxy for the previous selection. HIG `references/hig/lists-and-tables.md` recommends clear selection feedback; `references/hig/accessibility.md` requires meaningful navigation. Test `akJourneyReachableAX`, not just presence in the view hierarchy.

Centre a heading or single-line title vertically. A reused cell must release the hidden subtitle's bottom constraint, or the subtitle compresses the heading to half a line.

| Aspect | Mac |
|---|---|
| Entry point | Unified toolbar Search, Go › Search… **⌘K** and Edit › Search Festival… **⌘F**. No separate sidebar destination. |
| Accessibility test (#450) | `AKStateJourneyTests` hosts the native window. Read the Search heading, focused field, four scopes (All selected), hint, then Close. Close must be at least 20×20 pt (HIG `accessibility.md`, macOS minimum). |
| Empty state | Same centred title and subtitle as [ios.md](ios.md) (issue #99; no Retry since #299, Return in the field re-runs a failed or empty search), centred in the sheet below the scope bar; the #299 spinner centres in the same area |
| Size and columns (#350) | `WideColumns.macSheetSize` chooses 880 × 640 or 620 × 680 pt. Resizable (minimum 560 × 520); `WideColumns.count(size:)` uses the measured results viewport for two columns under full-width headings ([wide-columns](../../patterns/wide-columns.md)). HIG `sheets.md`: "Present a sheet in a reasonable default size" (should). |
| Why | Mac users expect ⌘F for find and a toolbar search affordance; a sheet matches the web desktop dialog and keeps results separate from the Songs list filter |

Down from the field selects and reveals the first actionable result, even after a right-column selection. The highlight, accessibility selection and Return refer to the same entity across reflow. Clear selection if that entity disappears. HIG `focus-and-selection.md` recommends native selection feedback and `keyboards.md` recommends full keyboard operation.

At the column breakpoint, preserve the top result and any visible keyboard selection. Use [reflow motion](../../patterns/reflow-motion.md) for visible cells only. HIG `motion.md` recommends brief feedback and requires optional motion; Reduce Motion immediately settles results.

The native AppKit renderer uses `AKSearchSheetController` and `AKSheetsTable`: Search focuses its native field on open; All, Songs, Players and Bands are native scope controls; headings identify rendered sections; and results are single named actions. Close is last in accessibility order, Escape dismisses, and Return activates a selected row without changing the local Songs filter. The global and profile sheets share that controller and the same query engine. HIG: `sheets.md` (reasonable size and modality), `focus-and-selection.md` (keyboard focus), `search-fields.md` (native search), and `accessibility.md` (named controls and reading order).

Band results in both sheets use the shared `AKProfileUI.bandContents` and `bandRowHeight`: names lead on one shared edge, each member's own instruments trail, and the whole roster stacks when it cannot fit. The shared song count follows the roster. The row remains one named native button, including the existing joined member name and song count; decorative members and instruments are not extra VoiceOver stops. Row height follows the measured native column on resize, and reflow keeps the same logical selection. See [band member lines](../../patterns/band-member-lines.md). HIG `lists-and-tables.md` recommends appropriate selection feedback; `layout.md` recommends aligning related elements and adapting to constrained width; `accessibility.md` recommends named controls and the 20 pt minimum / 28 pt default Mac target (the shared band row is at least 48 pt).
