# App navigation — macOS

> **What:** desktop equivalents of mobile navigation. **Read when:** changing the shell, actions or navigation comparisons.

- The primary window owns `AKSidebarViewController`, per-section paths and the focused column. Go and toolbar commands share validation. Settings opens its own window. Follow the [Mac command map](../../design/apple/macos.md) and HIG `sidebars.md` / `the-menu-bar.md` recommendations.
- `AKSidebarViewController.configure(visible:selected:player:)` mirrors the resolved selection; it never calls `onSelect`, navigates, writes `fst.mac.destination`, clears a path or constructs/mounts a transient root. A source-list reload can transiently select Songs; it must not cause a Songs root or its `/api/shop` read when another destination is resolved. Apply this to restoration, profile selection/deselection, Hide Item Shop fallback and the first-run demo. Genuine user selection (pointer or keyboard) and explicit `selectRowIndexes` outside `configure` still navigate; repeated selection retains native reselect-to-root behavior. HIG `lists-and-tables.md`: “In general, hierarchy-navigation tables persistently highlight the selected row” (general selection-feedback guidance).
- Compare reachable destinations, selected state and restored paths with the unfolded drawer and rail, not item counts or pixel positions. In particular, do not remove the desktop's separate Rivals destination because a phone tab hosts Compete.
- Offscreen material caching can omit sidebar contents. Check the actual mounted source list and its accessible navigation order before switching sections.
- This rule is not runtime acceptance: offscreen checks do not certify desktop GUI, pointer journeys or spoken VoiceOver.
