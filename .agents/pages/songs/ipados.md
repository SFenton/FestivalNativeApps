# Songs — iPad notes

> **What:** iPad-specific Songs behavior and open gaps. **Read when:** the iPadOS phase, or when a change affects split-view Songs. Behavior: [spec.md](spec.md); iPhone: [ios.md](ios.md).

- Split navigation recreates Songs on a section switch, so its initial `.loading` task recovers independently of the iPhone retained-error fix; the instrument filter is scene-owned and survives section switches.
- The detail pane wraps nine status chips 5+4; the 820px web tablet shows one row. Explicit platform-layout gap, not a match.
- Sort sheet is centered; Reset may need a Form scroll above the pinned footer.
- Open (seen during #77, 2026-10-02, also with anonymous Sort before #77): in a compact Stage Manager window the floating Filter/Sort dock sits at tab-bar height, so a tap on Filter can land on the Settings tab; scrolling moves the tools into the navigation bar and they work there.
- Open: full `.all` audits report unnamed "Potentially inaccessible text"; grouped Shop headers report full-window accessibility frames (focus bounds unverified) — see [accessibility](../../testing/apple/accessibility.md). Always test Hide/Show Sidebar with Detail visible.
- Jumps land the title where it pins, with an unfaded first row, on iPad as on iPhone (issue #298; shared `SongsScrollChrome`, see [ios.md](ios.md)).
- R31: iPad Songs keeps the native `UISearchTextField`; `UKSongsFilterActions` presents Sort and Filter as independently accessible siblings beside it and uses only a decorative right-view reserve for editing/Clear space. The labelled mode requires 160 pt of text room after the actions and native Clear; icons remain named at narrower widths or accessibility sizes. HIG [UISearchTextField](https://developer.apple.com/documentation/uikit/uisearchtextfield) and [Search fields](https://developer.apple.com/design/human-interface-guidelines/search-fields) retain the system Search, Clear and placeholder behavior.
- Section titles push each other out on iPad as on iPhone (issue #288; shared `SongsSectionBar`, see [ios.md](ios.md)). Verified on the iPad simulator with accessibility frames at about 6 pt steps through the `#`→`A` boundary, including the early hand-off, where `A` becomes current a point before the landing line and `#` keeps sliding out. Accessibility tests: see [ios.md](ios.md) (#452, `SongsSectionPushAccessibilityTests`).
