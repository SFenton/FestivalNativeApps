# First-run experiences — iPadOS notes

> **What:** the UIKit Songs guide in portrait and landscape. Behavior: [spec.md](spec.md);
> shared Apple implementation: [ios.md](ios.md).

## Rules

1. Regular-width iPad presentation uses the shared 520 pt form-sheet plan. Demos consume
   their live `FirstRunStage`; they do not embed a second navigation stack or scale a
   fixed 520 pt drawing.
2. Navigation uses the production flyout order in a 260 pt labelled row list: Search,
   browse destinations, Item Shop when shown, then Settings. It has no sidebar, profile
   block or route side effects; selection is local.
3. Song rows fill the published stage with measured whole cards. iPad portrait or landscape
   may show a different whole-row count from the web when the same fit rule and native row
   height produce it; the gap is not filled by holder padding.
4. Sort, Navigation and Filter remain interactive at Large and AX text. Their rows wrap,
   the flyout/lesson becomes scrollable only after the modal fallback requires it, and
   Back/Close/dots/Next remain pinned outside that scroll.
5. Suggestions category cards and the six-card glide use the same measured whole-row
   rules and scene horizontal size class as the Suggestions page. The global and
   per-instrument filter lessons expose native switches after narration; values remain
   local to the guide and rows disappear as whole units before body overflow.
6. HIG [Layout](https://developer.apple.com/design/human-interface-guidelines/layout) and
   [Typography](https://developer.apple.com/design/human-interface-guidelines/typography)
   favor whole content and adaptable text over a cropped or shrunken miniature.

## Evidence

- Portrait and landscape evidence captures settle all nine Songs slides with the loopback
  catalogue/profile fixture and the guide still override.
- The shared iPhone/iPad UIKit unit suites pin local-only demo state, no service reads,
  measured metrics and test identifiers; the iOS-family accessibility journey checks the
  interactive control order and audit at the largest text.
