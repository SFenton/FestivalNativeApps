# Accordion

> **What:** every in-place expand/collapse: filter-sheet disclosure groups, a switch that reveals a block under it, a selector that opens a panel of options, Settings choice rows. Owns the open/close motion, its timing, interruption, Reduce Motion and the VoiceOver state. **Read when:** adding or changing anything that expands or collapses content in place.

Status: **current**, 2026-10-09. Provenance: #20, #561 (owner-approved variant of [load-transition](load-transition.md)).

## Intent

An accordion should read as one deliberate motion, never a snap. The owner's ask (#561): "Accordion animated open then content fades in; when closing, content fades out then accordion collapses. This should happen anywhere there's an accordion style element in the app." The space moves first and the content fades into it, so nothing draws over rows that are still moving.

## Web source (behavior reference)

| Web | Behavior |
|---|---|
| `FortniteFestivalWeb/src/components/common/Accordion.tsx` (`Accordion`) | Shared by the Songs Filter/Sort, Suggestions Filter and Paths modals; animates `grid-template-rows` over `QUICK_FADE_MS` (150 ms), height only. |
| `FortniteFestivalWeb/src/components/page/CollapseOnExit.tsx` (`CollapseOnExit`) | Fade out, then collapse (300 ms): the closing half of this sequence. |
| `FortniteFestivalWeb/packages/theme/src/animation.ts` (`QUICK_FADE_MS`) | 150 ms. |

**Owner-approved variant (#561).** The web accordion animates height only. The native apps add the sequenced content fade the owner asked for; the timings stay the web's. The base [load-transition](load-transition.md) rules still apply to loads and reloads; this pattern applies only to in-place expand/collapse.

## Rules

1. **R1. Open, then fade in; fade out, then close.** Opening grows the container (150 ms ease-in-out) with its content laid out but transparent, then fades the content in (150 ms). Closing fades the content out (150 ms), then collapses the container (150 ms). Each half uses web `QUICK_FADE_MS`; the close totals the web `CollapseOnExit` 300 ms. Owner, #561.
2. **R2. Interruptible.** A new tap or value change cancels the pending step and plans from where the motion is: reopening during the fade-out only fades back in, closing before the fade-in finished collapses at once. Nobody waits for an animation (HIG Motion: "let people cancel animations rather than wait for completion", **should**). Swapping the value while open (another instrument chosen) swaps the content in place without collapsing.
3. **R3. Reduce Motion keeps only the fade.** Under the system or the app's own Reduce Motion (`fst.accessibility.reduceMotion`), the container opens and closes without animation and the content fade remains (HIG Accessibility: "replacing axis transitions with fades", **should**; HIG Motion: "Make motion optional", **should**).
4. **R4. Accessibility state is immediate; hidden content is hidden.** VoiceOver reports the requested state at once (`FestivalAccordionAccessibility`), not the animation phase. Keep transparent and outgoing choices out of click handling, accessibility and the key loop. A header that includes the requested state in its own value need not announce it twice.
5. **R5. Native control, one component.** Keep `FestivalAccordionState` on the persistent owner, not on a revealed row. UIKit uses `UKAccordionView` and `UKDisclosureGroupView`; AppKit uses a native disclosure button and `AKAccordionView`. The AppKit header provides a descriptive label and announces Expanded or Collapsed before the body changes (HIG `disclosure-controls.md`, `motion.md`).
6. **R6. Not this pattern.** Page, board and modal loads ([load-transition](load-transition.md)), a "View all" that navigates ([view-all-cta](view-all-cta.md) R8), list/detail pane swaps ([split-panes](split-panes.md)) and selector-driven graph swaps (load-transition R7/R8) are not accordions. The Mac Settings window's choice rows are pop-up buttons, not disclosures, so they have no accordion motion.

## Canonical implementation

| Sub-behavior | Apple | Android | Windows |
|---|---|---|---|
| Sequence and timing (R1–R3) | `apple/Sources/FestivalUI/Design/FestivalAccordion.swift` `AccordionChoreography` (`plan`, `animation`, `run`) | `android/app/src/main/java/com/festivalscoretracker/android/ui/songs/SongsSheets.kt` `Accordion` (debt below) | WinUI `Expander` (debt below) |
| Disclosure group (R4, R5) | UIKit `UKDisclosureGroupView`; AppKit `apple/Sources/FestivalUI/Mac/AppKit/Design/AKAccordionView.swift` `AKAccordionView` with `AKSongsFilterController` | — | — |
| Value- or switch-driven reveal (R5) | `FestivalAccordionState`, `UKAccordionView`, `AKAccordionView` | — | — |

In AppKit, commit the natural height before fading in the choices. A delayed animation completion is not a layout barrier. Publish the key loop and accessibility children only after the fade and a layout pass for the current expansion.

Apple consumers: AppKit Songs Filter, UIKit's selector-driven modal-row reveal (`UKModalListViewController.setRows`), Settings and the instrument selector panel. UIKit Songs Filter drill-downs (Year through Intensity, All Enabled Charts and Individual Charts) are navigation, not accordions: they push one modal sub-page as the owner requested, while the web and Mac keep inline accordions.

Tests: `FestivalAccordionTests` (plan, phases, interruption, Reduce Motion, hidden-until-faded accessibility, transparent rows take no clicks, Collapsed spoken before the fade ends, driven sequence order), `SuggestionsJourneyTests.testSuggestionsFilterInstrumentSelectorRevealsPerInstrumentToggles` (reveal, hittable 44 pt switches, collapse on deselect), `SongsFilterAccessibilityJourneyTests` (Year header actions: named, 44 pt, a real tap changes the decades' reported state, default size and AX5).

## Known debt

| Debt | Breaks | Plan |
|---|---|---|
| Android `Accordion` (Songs Filter/Sort) and `InstrumentSelector` panel use `expandVertically() + fadeIn()` / `shrinkVertically() + fadeOut()` together, not in sequence | R1 | Android check of #561 |
| Windows `Expander`s (Songs, Suggestions, Settings, Song Paths) use WinUI's built-in expand animation without the sequenced fade | R1 | Windows check of #561 |
| iOS 27 beta (simulator 24A5355p): a List section header's `FestivalAccordionContent` (Songs Filter Year's Select All / Clear All) that fades in while scrolled under the sheet's bar can stay out of the accessibility hit test (VoiceOver touch exploration) until its next state change; swipe navigation and real touches work. Whether opacity or `.allowsHitTesting` keeps the stale hit test is unproven | R4 | Open finding from #432; `SongsFilterAccessibilityJourneyTests` proves those actions by a real tap and their reported state. Recheck on the iOS 27 release runtime before changing the component |
| The iOS 27.3 beta SwiftUI Form can start collapsing Double Bass while its option label is still fading | R1 | Keep UIKit's fade-then-collapse order. Diagnose the reference Form's effective animation separately; do not use a whole-sheet pixel window to tune either phase. |
| The SwiftUI reference's Year disclosure in the iOS 27.3 beta Form still moves surrounding sections over several frames with in-app Reduce Motion on. UIKit must retain the immediate resize and content fade rather than copy that motion. | R3 | Investigate SwiftUI's implicit Form/disclosure animation separately; use frame timestamps to distinguish layout movement from opacity. |

UIKit: `UKAccordionView` (runs `AccordionChoreography.plan` with `UIView.animate`) and `UKDisclosureGroupView` in `UIKit/Design/UKAccordion.swift`; `UKInstrumentSelectorView` opens its panel in one. Set a newly inserted body's initial alpha before layout animates, so it cannot flash during the resize.

The UIKit right/down disclosure indicator scales with the header's Dynamic Type, preserving its regular-size glyph and one accessible button (HIG [Typography](https://developer.apple.com/design/human-interface-guidelines/typography), `typography.md`: "Increase the size of meaningful interface icons as font size increases", **should**). `UKDesignGalleryJourneyTests.testDisclosureIndicatorScalesWithText` compares painted indicator ink at Large and AX5 and confirms the same named header still expands.

## Guards (`tools/pattern_guard.py`)

- `accordion/apple-raw-disclosure-group`
