# What's New — Mac notes

> **What:** the Mac launch and Settings changelog. **Read when:** changing changelog content, dismissal or replay. Spec: [spec.md](spec.md).

- `AKWhatsNewSheetController` presents the hardcoded Apple notes from `FestivalCore/ReleaseNotes.swift` without a version heading or channel-detection UI. It shows one category heading per group and the supplied bullets verbatim; a group without a category has no heading. The native surface is titled **What's New**.
- A guide holds the shared launch slot first; What's New waits for it. Debug does not auto-present by default. Dismiss/Close/Escape record the current content hash; relaunching does not re-show it, but Settings replay remains available without changing the gate.
- Content scrolls natively. Entry and category headings are real accessibility headings; the visible bullet glyphs are decorative and each note reads once, verbatim, in visual order. The Close action is last in accessibility order; the separate footer Dismiss is the prominent default action and keeps a 44 pt target below the scroll viewport. HIG: `sheets.md` (reasonable size, should), `modality.md` (obvious dismissal, must) and `accessibility.md` (named controls and reading order, must).
