# Statistics — macOS

> **What:** selected-player Statistics on native macOS. **Read when:** changing the Statistics root or its relationship to a viewed player.

- The Statistics root is the same `AKPlayerProfileController` as a viewed player, but always follows `FestivalSession.selectedPlayer`. It is not a second renderer or data model.
- No selected player shows "No Profile Selected" and a named "Choose Profile" button (`fst.statistics.choose-profile`). The button opens the shared Profile sheet; this lane does not own the picker.
- The root declares `FirstRunPageKey.statistics`; a pushed viewed player does not declare that guide.
- An account switch resets only that page's account-scoped data, not the shared session or Songs preferences. Publication refresh remains in place and never pops the navigation stack.
- Profile's global, instrument, chart and Bands rules apply; see [player-profile/macos.md](../player-profile/macos.md). HIG `references/hig/designing-for-macos.md` recommends familiar native interaction; `references/hig/accessibility.md` requires accessible controls and state.
