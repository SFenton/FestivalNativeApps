# First-run experiences — iPhone Duo notes

> **What:** the UIKit Songs guide on the folded outer display and the unfolded inner
> display. Behavior: [spec.md](spec.md); shared Apple implementation: [ios.md](ios.md).

## Rules

1. The modal owns rail/status clearance. Songs demos receive only the published stage;
   they never subtract the physical rail again, pin themselves to an edge or overlap the
   hinge. Whole rows are centred, with the ring's 1 pt outset retained.
2. Navigation follows the applied shell. Folded outer-display poses and unfolded landscape
   show the narrow, labelled rail specimen; unfolded portrait shows the bottom-tab specimen.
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
7. HIG [Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)
   requires state and hierarchy to survive pose changes. HIG
   [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
   requires the full labels and minimum targets used here.
8. Rivals overview, instrument sections and Head-to-Head rows are refitted from the
   published stage after fold or rotation. They preserve committed windows and the
   next five-second deadline, never subtract the physical rail locally and never
   clip a whole grouped card to manufacture a pose-specific count. The header, pills,
   separators and rank badge remain inside the stage at both folded landscape rails.

## Evidence

- Folded portrait and both outer-display landscape rail edges, plus unfolded portrait and
  landscape, are captured through `FirstRunJourneyTests`' settled nine-slide evidence
  journey. The same journey uses `FST_DEBUG_STILL_BACKGROUND=1`; pulse motion has separate
  unit timing coverage.
- The largest-text journey walks folded Duo and checks narration/demo order, 44 pt controls,
  no decorative row leakage, Back/Close/Next/Done reachability and the system accessibility
  audit. Rank By participates as the live demo, with heading/hint/visible rows after the
  narration and before dots.
