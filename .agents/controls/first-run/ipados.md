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
5. Leaderboards uses the same measured rows as iPhone: the overview and Compete twin fit
   a Lead heading plus complete native rows at full stage width, Your Rank keeps #42 in the player-centred window and the
   experimental-rank lesson remains locally interactive with 44 pt radio targets.
6. Player History Score History uses the same measured whole-row prefix and 4 pt
   gaps as iPhone. At ordinary iPad text, Sort's full composition is available;
   larger text remeasures the shared `UKFirstRunSortDemo`.
7. The active slide's measured preferred composition can grow the regular sheet.
   Closing or reflowing the guide never writes the page's saved Score History sort.
8. Rivals and Compete Rivals use measured whole canonical groups. Portrait can add a second instrument
   section only when both complete sections fit; overview and Head-to-Head show the
   largest complete row prefix and leave surplus stage space empty rather than adding
   a guide-only cap, scale or crop.
9. Item Shop overview uses the 520 pt form-sheet stage for a measured 2–5-column artwork
   grid with 4 pt gutters, canonical 12 pt corners and no fixed row cap. The three row
   lessons use whole measured cards from the same native guide-row family as Songs;
   a sparse or publication-limited plan refits whole rows and never invents a status.
   [HIG Motion](https://developer.apple.com/design/human-interface-guidelines/motion)
   and [VoiceOver](https://developer.apple.com/design/human-interface-guidelines/voiceover)
   apply to the shared pulse/hidden-demo policy.
10. Suggestions category cards and the six-card glide use the same measured whole-row
    rules and scene horizontal size class as the Suggestions page. The global and
    per-instrument filter lessons expose native switches after narration; values remain
    local to the guide and rows disappear as whole units before body overflow.
11. Song Info uses the same measured native demos in portrait and landscape:
    canonical Score History charts/rows, the production Paths menus with local
    staff art, and one intrinsic Shop capsule. iPad's form-sheet width changes
    whole-row/bar capacity; it never switches to a fixed web drawing.
12. Statistics consumes the same production column rule at the measured stage:
    global and instrument tile grids shed complete rows, the percentile table keeps
    its header with a whole-band prefix, and Top Songs uses the extracted Band row.
    The iPad portrait/landscape row count is measured, not copied from the web.
    The Apple-only Switch Player Profile slide is Statistics slide two and uses the
    same production `ProfileIdentityItemFactory` specimen as iPhone.
13. HIG [Layout](https://developer.apple.com/design/human-interface-guidelines/layout) and
   [Typography](https://developer.apple.com/design/human-interface-guidelines/typography)
   favor whole content and adaptable text over a cropped or shrunken miniature. HIG
   [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
   (**should**, 200% text and 44×44 pt iPad targets) applies to the radio lesson; HIG
   Materials keeps the content-layer ranking card on standard material.
14. In the stacked overflow path (combined body scroll or narration scroll), the form
    sheet grows the stage to the mounted demo's measured whole compact sample at the
    live portrait width and current traits. The extra stage height is demo-local
    measurement, not a split-plan height change; a stacked stage that already fits
    its sample is unchanged. Back, Close, page position and Next/Done remain pinned.
    This follows
    HIG [Layout](https://developer.apple.com/design/human-interface-guidelines/layout)
    and [Typography](https://developer.apple.com/design/human-interface-guidelines/typography)
    by preserving complete rows and native text size instead of clipping a preview.
15. The footer keeps Previous and Next at fixed 44 pt positions around the dots (Round 4
    DDR-F2). Previous hides on page zero and Next hides on the last page (`alpha = 0`,
    `scale = 0.8`) while reserving each slot so the dots never shift, returning when
    navigating away from either boundary. There is no Done button or checkmark; Close in the
    horizontal top bar finishes the guide.

## Evidence

- Portrait and landscape evidence captures settle all nine Songs slides with the loopback
  catalogue/profile fixture and the guide still override.
- The shared iPhone/iPad UIKit unit suites pin local-only demo state, no service
  reads, measured metrics and test identifiers; the iOS-family accessibility
  journey checks interactive order and audit at the largest text. Player
  History's dedicated suite also verifies sheet height, whole-row count and the
  saved production sort remains unchanged.
- The shared iPhone/iPad UIKit unit suites pin local-only demo state, no service reads,
  measured metrics and test identifiers; the iOS-family accessibility journey checks the
  interactive control order and audit at the largest text.
- Leaderboards fit/rotation core tests, `FirstRunUIKitDemoTests` and the interactive Rank
  By AX5 journey pin whole-row fit, player visibility, no clipping and one selected row.
