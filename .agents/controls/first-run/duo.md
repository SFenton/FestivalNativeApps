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
5. HIG [Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)
   requires state and hierarchy to survive pose changes. HIG
   [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
   requires the full labels and minimum targets used here.
6. Item Shop's 2–5-column artwork grid re-solves from the published outer/inner stage on
   every pose. Mounted tiles resize in place and retain painted art during exact-size
   re-decode. The shared Shop row family keeps every 1 pt outset pulse inside the stage,
   drops whole trailing rows first and preserves the live group's pulse epoch across
   reflow, fold and foreground resume. [HIG Layout](https://developer.apple.com/design/human-interface-guidelines/layout)
   favours adapting content instead of clipping it; the modal never subtracts the rail twice.

## Evidence

- Folded portrait and both outer-display landscape rail edges, plus unfolded portrait and
  landscape, are captured through `FirstRunJourneyTests`' settled nine-slide evidence
  journey. The same journey uses `FST_DEBUG_STILL_BACKGROUND=1`; pulse motion has separate
  unit timing coverage.
- The largest-text journey walks folded Duo and checks narration/demo order, 44 pt controls,
  no decorative row leakage, Back/Close/Next/Done reachability and the system accessibility
  audit.
