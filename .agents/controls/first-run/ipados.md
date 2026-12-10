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
6. Item Shop overview uses the 520 pt form-sheet stage for a measured 2–5-column artwork
   grid with 4 pt gutters, canonical 12 pt corners and no fixed row cap. The three row
   lessons use whole measured cards from the same native guide-row family as Songs;
   a sparse or publication-limited plan refits whole rows and never invents a status.
   [HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion)
   and [VoiceOver](https://developer.apple.com/design/human-interface-guidelines/voiceover)
   apply to the shared pulse/hidden-demo policy.

## Evidence

- Portrait and landscape evidence captures settle all nine Songs slides with the loopback
  catalogue/profile fixture and the guide still override.
- The shared iPhone/iPad UIKit unit suites pin local-only demo state, no service reads,
  measured metrics and test identifiers; the iOS-family accessibility journey checks the
  interactive control order and audit at the largest text.
