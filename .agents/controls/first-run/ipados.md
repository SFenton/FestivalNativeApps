# First-run experiences — iPadOS notes

> **What:** the UIKit first-run guide in portrait and landscape. Behavior:
> [spec.md](spec.md); shared Apple implementation: [ios.md](ios.md).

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
6. Player History Score History uses the same measured whole-row prefix and 4 pt
   gaps as iPhone. At ordinary iPad text, Sort's full composition is available;
   larger text remeasures the shared `UKFirstRunSortDemo`.
7. The active slide's measured preferred composition can grow the regular sheet.
   Closing or reflowing the guide never writes the page's saved Score History sort.
8. Rivals uses measured whole canonical groups. Portrait can add a second instrument
   section only when both complete sections fit; overview and Head-to-Head show the
   largest complete row prefix and leave surplus stage space empty rather than adding
   a guide-only cap, scale or crop.

## Evidence

- Portrait and landscape evidence captures settle all nine Songs slides with the loopback
  catalogue/profile fixture and the guide still override.
- The shared iPhone/iPad UIKit unit suites pin local-only demo state, no service
  reads, measured metrics and test identifiers; the iOS-family accessibility
  journey checks interactive order and audit at the largest text. Player
  History's dedicated suite also verifies sheet height, whole-row count and the
  saved production sort remains unchanged.
