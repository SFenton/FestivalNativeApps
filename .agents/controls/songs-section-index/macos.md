# Songs section navigation — macOS

> **What:** the desktop equivalent of the touch index. **Read when:** changing alphabetical navigation or checking a jump.

- Use `AKPageController.quickLinksMenu()` and `AKSongsList.jump(to:)` with the actual collection headers, as specified by [section-jump landing R6–R7](../../patterns/section-jump-landing.md). Keep native scroll bars. This is not a claim that AppKit implements a touch scrubber.
- On Title or Artist order, compare the same heading and first reachable song after the jump. Year remains a decade-based Quick Links case, not an alphabetical index. Selecting the current section again must still land on it.
- Verify the selected menu item, keyboard focus and row order (HIG `keyboards.md` and `focus-and-selection.md`, should). The large fixture lands at M, followed by Mirage Garden.
