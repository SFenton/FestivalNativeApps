# Profile selection — Mac notes

> **What:** native Mac player and band discovery and selection. **Read when:** changing the Mac profile picker or deselection. Spec: [spec.md](spec.md).

- The shell's profile action opens the picker only without a selected identity; with a player selected, it opens Statistics. The AppKit picker is `AKSearchSheetController` with the same field, query engine and native scope controls as [global search](../global-search/macos.md), but only All, Players and Bands (All first).
- Opening a player or band views its route on the current section; it does not select it. The profile picker shows **Deselect Profile** only for a selected player and confirms before clearing it. Cancel is safe; confirming deselects and returns to Songs.
- The native sheet is titled **Profiles**; the search field receives focus, Close is last in accessibility order, and Escape dismisses. A selected player's availability in the picker is independent of the shell action's normal Statistics shortcut. HIG: `sheets.md` (modality), `focus-and-selection.md` (focus) and `accessibility.md` (named actions).
