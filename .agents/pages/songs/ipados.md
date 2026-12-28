# Songs — iPad notes

> **What:** iPad-specific Songs behavior and open gaps. **Read when:** the iPadOS phase, or when a change affects split-view Songs. Behavior: [spec.md](spec.md); iPhone: [ios.md](ios.md).

- The UIKit Songs root declares page-tools R38's `role: .root`, so regular iPad keeps its leading inline-large title in every scroll state; compact iPad uses the phone's leading inline chrome. A visible Statistics sidebar row leaves own-profile routing in the opening context rather than moving it to Songs.
- Split navigation recreates Songs on a section switch, so its initial `.loading` task recovers independently of the iPhone retained-error fix; the instrument filter is scene-owned and survives section switches.
- The detail pane wraps nine status chips 5+4; the 820px web tablet shows one row. Explicit platform-layout gap, not a match.
- Sort sheet is centered; Reset may need a Form scroll above the pinned footer.
- Open (seen during #77, 2026-10-02, also with anonymous Sort before #77): in a compact Stage Manager window the floating Filter/Sort dock sits at tab-bar height, so a tap on Filter can land on the Settings tab; scrolling moves the tools into the navigation bar and they work there.
- Open: full `.all` audits report unnamed "Potentially inaccessible text"; grouped Shop headers report full-window accessibility frames (focus bounds unverified) — see [accessibility](../../testing/apple/accessibility.md). Always test Hide/Show Sidebar with Detail visible.
- In two columns, neighbouring one-song sections share a line, each title over its own card ([wide-columns](../../patterns/wide-columns.md) R11). Both titles pin together (`fst.songs.section-bar`, `fst.songs.section-bar.trailing`), and a title past its pin line stops painting so it never shows through the centred page title.
- Jumps land the title where it pins, with an unfaded first row, on iPad as on iPhone (issue #298; shared `SongsScrollChrome`, see [ios.md](ios.md)).
- Same-publication Songs sync deltas are quiet on iPad as on iPhone: rows and detail update through `catalogRevision` without a publication spinner, focus move, scroll reset or filter/search reset. A publication advance and a cold stale disk snapshot still take the publication boundary.
- Unchanged publication rollovers follow v8's silent `SongsVisibleInputs` adoption on iPad: UIKit preserves scroll, cells, focus and the backdrop. Changed rollovers retain R9 and wait out active collection or modal interaction before rebuilding.
- Section titles push each other out on iPad as on iPhone (issue #288; shared `SongsSectionBar`, see [ios.md](ios.md)). Verified on the iPad simulator with accessibility frames at about 6 pt steps through the `#`→`A` boundary, including the early hand-off, where `A` becomes current a point before the landing line and `#` keeps sliding out. Accessibility tests: see [ios.md](ios.md) (#452, `SongsSectionPushAccessibilityTests`).
