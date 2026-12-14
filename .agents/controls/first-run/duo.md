# First-run experiences — iPhone Duo notes

> **What:** UIKit first-run guide behavior on the folded outer display and unfolded
> inner display. Behavior: [spec.md](spec.md); shared Apple implementation:
> [ios.md](ios.md).

## Rules

1. The modal owns rail/status clearance. Songs demos receive only the published stage;
   they never subtract the physical rail again, pin themselves to an edge or overlap the
   hinge. Whole rows are centred, with the ring's 1 pt outset retained.
2. Navigation follows the applied shell (Round 4 P1). Folded outer-display poses and
   unfolded landscape render the real `UITabBar` with `.edgeBar` narration ("Use the tabs
   along the edge of the screen to navigate the app...") using 320 pt (4 tabs) / 356 pt
   (5 tabs, compact) / 396 pt (5 tabs, regular) profile minima (Spikes S3 & S4 measured
   0.00 pt label overflow across Large and AX3 while keeping compact split under the 360 pt
   ceiling); unfolded portrait shows the bottom-tab specimen.
   Selection is local and survives fold, unfold and rotation, while the demo remount resets it.
3. The measured card count drops whole rows before text is reduced. At AX sizes, the
   labelled-row fallback or the modal's body overflow owns scrolling; no demo scales or
   clips a card. A pulse stroke remains inside the stage in every rotation.
4. Sort, Navigation and Filter expose real 44 pt controls in the demonstrated visual order.
   A short drag does not select, and a qualifying horizontal drag from a row or selector
   pages without activating it. A UISwitch keeps ownership of its native drag.
5. Leaderboards re-solves the same measured policy after every display/pose change. The
   overview and Your Rank hide whole rows without moving #42 or its CTA; the interactive
   Rank By lesson keeps a selected visible metric, with its 5 s deadline preserved for
   geometry-only reflow and re-armed when the visible count changes.
6.    Compete uses the same canonical pieces: its Leaderboards twin is the measured R9
   overview, Hub alternates a Lead-headed complete ranking group with complete rival
   groups, and Rivals reuses the measured Above/Below group specimen. Hub centres a
   group at most 472 pt wide; Leaderboards fills the published stage. Fold or rotation refits whole rows without
   replaying an entrance or introducing a second card style.
7. Player History Score History stacks whole canonical rows inside the safe width
   beside the physical rail. Both folded-landscape rail edges use the split only
   when the five-row sample's measured unshrunk width and the 220 pt narration
   column fit.
8. Player History Sort shares the Songs `UKFirstRunSortDemo`, keeps local state
   across pose changes and leaves the native guide title, Back and Close to `UKSheet`.
   Folded poses let UIKit place Back and Close together in the active vertical rail;
   no custom-view target, `.horizontalOnly` override or feature-local glass replaces the
   system items. Its mode window always contains the selected mode.
9. Rivals overview, instrument sections and Head-to-Head rows are refitted from the
   published stage after fold or rotation. They preserve committed windows and the
   next five-second deadline, never subtract the physical rail locally and never
   clip a whole grouped card to manufacture a pose-specific count. The header, pills,
   separators and rank badge remain inside the stage at both folded landscape rails.
10. Item Shop's 2–5-column artwork grid re-solves from the published outer/inner stage on
   every pose. Mounted tiles resize in place and retain painted art during exact-size
   re-decode. The shared Shop row family keeps every 1 pt outset pulse inside the stage,
   drops whole trailing rows first and preserves the live group's pulse epoch across
   reflow, fold and foreground resume. [HIG Layout](https://developer.apple.com/design/human-interface-guidelines/layout)
   favours adapting content instead of clipping it; the modal never subtracts the rail twice.
11. Suggestions receives the window scene's horizontal size class on both outer-display
    rail sides, so percentile metadata stacks only when the measured title column is under
    120 pt or text is an accessibility size. Fold, rotation and rail-side changes preserve
    the committed card/track anchor and local switch values without replaying an entrance.
12. HIG [Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)
   requires state and hierarchy to survive pose changes. HIG
   [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
   requires the full labels and minimum targets used here.
6. Song Info demos receive the modal's rail-safe stage only. The chart and score
   cards shed whole rows, Paths keeps its local menu state and at least one whole
   staff, and the shared Shop capsule centres without consulting the production
   rail/disc resolver. Fold or rotation changes geometry in place and preserves
   selection, pulse phase and ticker deadlines where the lesson permits motion.
7. Statistics reuses the production tile/table/percentile-row family at the same
   rail-safe stage. Fold and rail-side changes refit whole rows or bands in place;
   the Drill Down pulse keeps one epoch, and Top Songs keeps its visible-slot
   percentiles and swap deadline unless its measured row count changes. Statistics
   slide two is the Apple-only Switch Player Profile lesson and uses the production
   switch item in `UKFirstRunBarSpecimen`.
8. Folded Duo rails (`pose == .folded && sectionChrome.isVerticalBar`, Round 4 DDR-F2)
   install Close, Previous (`fst.first-run.back`), and Next (`fst.first-run.next`) as
   separate `sharesBackground = false` `UIBarButtonItem` capsules via
   `navigationItem.setRightBarButtonItems(_:animated:)` in bottom-to-top order
   (`[next, back, close]`, rendering Close at the top, Previous below it, and Next last).
   Using `setRightBarButtonItems(_:animated:)` with stable `UIBarButtonItem` instances and
   `identifier`s drives UIKit's native Liquid Glass show/hide transition on the vertical
   rail (toggling `item.isHidden` inside `trailingItemGroups` snaps without animation on
   iOS 27). Previous is omitted on page zero and Next is omitted on the last page; there
   is no Done button or checkmark anywhere — Close finishes the guide. Unfolded Duo
   `.formSheet` uses a horizontal top bar with Close alone and keeps Previous/Next in the
   footer beside the dots (Spike S1 recorded that UIKit renders `trailingItemGroups`
   horizontally in unfolded formSheet nav bars). Single-slide guides install only Close.

## Evidence

- Folded portrait and both outer-display landscape rail edges, plus unfolded portrait and
  landscape, are captured through `FirstRunJourneyTests`' settled nine-slide evidence
  journey. The same journey uses `FST_DEBUG_STILL_BACKGROUND=1`; pulse motion has separate
  unit timing coverage.
- The largest-text journey walks folded Duo and checks narration/demo order, 44 pt
  controls, no decorative row leakage, Back/Close/Next/Done reachability and the
  system accessibility audit. Player History journeys additionally keep local Sort
  state through reflow and verify the compact or whole-control fallback at AX. Rank By
  participates as the live demo, with heading/hint/visible rows after the narration and
  before dots.
