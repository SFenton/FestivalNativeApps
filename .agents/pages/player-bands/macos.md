# Player bands — macOS

> **What:** native AppKit player-band list rules. **Read when:** changing `AKPlayerBandsController` or its links from Profile.

- HIG `references/hig/accessibility.md` (should): keep navigation in visual order. `AKPlayerBandsTable` exposes the mounted visible rows by list index, not reuse order, before the pinned pager. Scrolling must not create offscreen cells for traversal.

- The route retains account ID and optional route name. The All/Duos/Trios/Quads segmented control resets to page one on a group change; stale tasks cannot replace the current group or page.
- `NSTableView` reuses native row cells and exposes `AKListNavigable`: arrow selection, Return activation and selection copy. The selected row opens `AppRoute.band` carrying band ID, size and team key together; it never attempts a bare-band lookup.
- The full list and Profile Bands previews share `AKProfileUI.bandContents`: one line per member with that member's instruments trailing its name; every member stacks under its own name when the roster cannot fit or text is enlarged. Names share a leading edge, and decorative icons never become separate AX stops. Rows grow for wrapped names and stacked instruments without clipping the action.
- A row is one accessible button with a roster label, the meaningful `N songs together` value and an "Opens band" hint; accessibility press and native keyboard activation share the row's route. The Profile preview's group headings and View All actions stay in reading order around the rows; the full list keeps mounted rows before its pager.
- The pinned native pager uses the shared `RankingsPagerState`: First/Previous/Next/Last and a readable page value, hidden for a single page. The row and pager retain stable IDs (`fst.player-bands.row.*`, `fst.player-bands.page-*`).
- The list reads `GET /api/player/{accountId}/bands` only. A failure is explicit with Retry; empty data is not a service failure. See [service safety](../../platforms/service-safety.md).
- HIG `references/hig/lists-and-tables.md`: "Keep item text succinct" (should); `references/hig/labels.md`: "Prefer system fonts" (should); `references/hig/layout.md`: rows may stack and grow at larger text (should); `references/hig/voiceover.md`: group related content and exclude decorative images (should); `references/hig/accessibility.md`: support enlarging text and one accessible control (should); `references/hig/segmented-controls.md`: use closely related choices (should). Controls use native system sizing and focus.
