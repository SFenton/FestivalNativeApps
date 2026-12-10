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
5. HIG [Layout](https://developer.apple.com/design/human-interface-guidelines/layout) and
   [Typography](https://developer.apple.com/design/human-interface-guidelines/typography)
   favor whole content and adaptable text over a cropped or shrunken miniature.
6. Song Info uses the same measured native demos in portrait and landscape:
   canonical Score History charts/rows, the production Paths menus with local
   staff art, and one intrinsic Shop capsule. iPad's form-sheet width changes
   whole-row/bar capacity; it never switches to a fixed web drawing.
7. Statistics consumes the same production column rule at the measured stage:
   global and instrument tile grids shed complete rows, the percentile table keeps
   its header with a whole-band prefix, and Top Songs uses the extracted Band row.
   The iPad portrait/landscape row count is measured, not copied from the web.

## Evidence

- Portrait and landscape evidence captures settle all nine Songs slides with the loopback
  catalogue/profile fixture and the guide still override.
- The shared iPhone/iPad UIKit unit suites pin local-only demo state, no service reads,
  measured metrics and test identifiers; the iOS-family accessibility journey checks the
  interactive control order and audit at the largest text.
