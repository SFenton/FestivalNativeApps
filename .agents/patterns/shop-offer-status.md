# Item Shop offer status

> **What:** how a song's Item Shop state (New, Leaving Tomorrow) shows on Songs rows, Item Shop list rows, Item Shop grid cards and the first-run demos that replicate them: the gold or red outline, the only visible indicator (Leaving Tomorrow), and the spoken state. **Read when:** changing a Shop or Songs row's badge, outline, trailing icons or accessible name, or adding a surface that shows Shop offers.

Status: **current**, 2026-10-10. Provenance: operator 2026-09-28 (no visible New chip on Songs rows), #562 (no New badge on Shop rows and cards, every platform).

## Intent

New and Leaving Tomorrow look the same wherever a Shop song appears. New is a calm gold outline; only Leaving Tomorrow, which asks people to act today, earns a visible indicator. Screen-reader users still hear both states.

## Web source (behavior reference)

| Web | Behavior |
|---|---|
| `FortniteFestivalWeb/src/pages/songs/components/SongRow.tsx` (`shopHighlightGold`, `leavingCircleMobile`) | Row outline: red Leaving, gold New, green in Shop. `leavingIndicator` adds the "Leaving Tomorrow" pill (wide) or the timer circle (`IoTimerOutline`, compact) **only** for Leaving; then the bag and chevron. No New indicator. |
| `FortniteFestivalWeb/src/pages/shop/ShopPage.tsx` (`shopHighlightGold`) | The Shop list passes `shopHighlightGold` / `shopHighlightRed` to the shared `SongRow`. |
| `FortniteFestivalWeb/src/pages/shop/components/ShopCard.tsx` (`shopPulseRed`/`shopPulseGold`, `leavingTomorrowPill`) | Grid card: the highlight outline pulses (`shopPulseRed`/`shopPulseGold`, 2 s, opacity 0→0.7→0) and a "Leaving Tomorrow" pill with a breathing fill (`leavingTomorrowPill` → `shopBreatheRed`, 3 s, base→full red) only when leaving. No New pill. |

The web gives New no accessible text at all; the natives add it (R3).

## Rules

1. **R1. New is the gold outline alone.** A New song shows the gold outline/pulse and nothing else: no chip, pill, sparkles or other glyph, on Songs rows, Item Shop list rows, Item Shop grid cards and first-run demo rows. Owner decisions: Songs rows (operator, 2026-09-28) and the Item Shop ("Stars icon is unexpected and not needed … No stars icon, compare to web", #562).
2. **R2. Only Leaving Tomorrow gets a visible indicator.** Leaving Tomorrow keeps its red outline plus a visible indicator: the red clock circle on rows (web `leavingCircleMobile`; Android and Windows list rows use the red "Leaving Tomorrow" pill, web `leavingPillDesktop`) and the red "Leaving Tomorrow" pill on grid cards (web `leavingTomorrowPill`). On rows it sits before the official Item Shop bag and the chevron (web `externalIndicator` order). Songs rows keep the in-Shop bag for every Shop song.
   **DD-03:** live Apple First Run song rows use the same real `GuideExample`
   `bag.fill` as the production row, plus the Leaving `clock`; redacted rows never
   show either. The native specimen may add an existing production badge that web
   omits because the guide is demonstrating the real native row, not replacing
   its status rule.
3. **R3. The state stays spoken.** Removing the glyph never removes the state from assistive technology: a New row or card says "New" (Songs rows "Item Shop: New") in its accessible name or state, and Leaving rows say "Leaving Tomorrow". HIG Color: "**Avoid relying solely on color** to differentiate objects, indicate interactivity or communicate essential information; be sure to also convey it another way, like text labels or glyph shapes" (should). On the Shop page the outline's presence (not only its colour) separates New from plain offers, Leaving adds its glyph, and the spoken state covers VoiceOver, TalkBack and Narrator.
4. **R4. One component per platform.** Each platform draws the status through its canonical pieces below; a feature folder never adds its own New badge, Leaving pill or status marker.
5. **R5. Highlighting off or Shop hidden shows no state.** When Item Shop highlighting is off or the Shop is hidden, no outline, indicator or spoken state appears (Apple `ShopPresentationPolicy.highlight(for:hidden:highlightingDisabled:)`); the official link stays.
6. **R6. The status colours follow a live contrast switch (#516).** Switching a contrast theme on or off while a Shop or Songs page is open repaints the outline and the Leaving pill at once (Highlight / HighlightText under a contrast theme, the brand gold/red otherwise), with no reload. On Windows the code-set brushes don't follow `{ThemeResource}`, so `ShopPulseRing` repaints itself and `ShopPage` re-applies `ApplyBadge` to its realized tiles and rows on `ContrastTheme.Changed`, as `SuggestionSongRow` and `MetadataPill` do ([metadata-pills](metadata-pills.md)). Evidence: `tools/windows/journeys/a11y-shop-offers.json` `shop-offers-contrast-live` (Desert paint check on the pill).
7. **R7. A grid card's outline pulses and its Leaving pill breathes with it on the shared clock (Agent decision, 2026-12-26; documented deviation from the web timing).** The web `ShopCard` pulses its highlight outline (`shopPulseRed`/`shopPulseGold`, 2 s opacity 0→0.7→0, `animations.module.css`) and its Leaving Tomorrow pill cross-fades the fill from the resting base to the full status colour (`leavingTomorrowPill` → `shopBreatheRed`, 3 s), both live; a static red border and solid pill were the bug. Apple uses the canonical row pulse (`UKRowPulseBorderView` / `ShopRowPulseBorder`, 2 s, outset like the rows). After the owner's physical-Duo report, the grid pill deliberately uses that outline's **2 s raised-cosine intensity and shared `ShopPulseClock` phase**, so the border and fill beat together instead of drifting against the web's independent 3 s breathe; Song Detail's 3 s disc breathe is unchanged. The pill base and animated fill use identical capsule geometry, with no separate badge background/corner radius. The fill reaches the **full** status colour (the web cross-fades there, unlike the Song Detail disc's 0.8-capped opacity). A plain offer keeps the neutral rim with no pulse (web passes no highlight class). Reduce Motion, an inactive scene and the UI-test still override hold the static full colour, mirroring the web reduced-motion rule (border held at its visible state, breathe held at the target fill). The spoken state is unchanged (R3). Evidence: `ShopGridCardPulseTests` (iOS), before/after captures and the physical-Duo follow-up in the lane log.

## Canonical implementation

| Sub-behavior | Apple | Android | Windows |
|---|---|---|---|
| Spoken New with no visible badge (R1, R3) | `apple/Sources/FestivalUI/Features/Songs/SongRowView.swift` `ShopNewStatusMarker` (1 pt clear element: label plus `fst.shop.badge.new.<id>` / `fst.songs.shop-badge.<id>`), used by `SongRowView` (`shopBadge`, `shopOfferTrailing`) and the grid card's `offerBadge` in `ShopScreen.swift`; the grid card's name also includes the state (`cardAccessibilityLabel`) | `ShopListRow` `stateDescription = "New"` (`ui/shop/ShopScreen.kt`); Songs `ShopBadge` shows the bag, never a New glyph (`ui/songs/SongRow.kt` `shopBadgeIcon`) | `ShopOfferItem.Announcement` ends in "New" (`Festival.Core/ViewModels/ShopViewModel.cs`) |
| Leaving indicator (R2) | `SongRowView.swift` `ShopLeavingIndicator` (rows); `ShopScreen.swift` `offerBadge` (grid pill) | `ui/shop/ShopScreen.kt` `ShopBadgeLabel` (Leaving only) | `ShopOfferItem.ShowsPill` (Leaving only) applied by `ShopPage.xaml.cs` `ApplyBadge` |
| Outline (R1, R2) | `SongRowView` row border (`ShopRowPulseBorder`); UIKit `UKRowPulseBorderView` in `UKSongRowCell.swift`; grid cards reuse both (`ShopScreen.swift` `gridOffer` overlay via `highlightTone(for:)`, `UKShopGridCell` pulse) — R7 | `ui/shop/ShopScreen.kt` `shopOutline` | `ShopOfferItem.Pulse` (`SongRowShopPulse`) drawn by `Controls/ShopPulseRing.cs` (repaints on a contrast switch, R6) |
| Grid card pill breathe (R7) | `ShopStatusPulse.swift` `ShopStatusBreathePill` (SwiftUI); `UKShopViewController.swift` `UKShopBreatheFillView` (UIKit); curve/period `ShopRowPulseBorder.intensity(at:animating:)` / `ShopRowPulseBorder.period` (2 s), with identical capsule base/fill geometry | — (grid cards use `ShopBadgeLabel`) | — |

Apple consumers: Songs rows, Item Shop list rows (`SongRowView` with `SongRowShopOffer`), Item Shop grid cards (`ShopScreen` in a regular-width window: iPadOS, macOS and the unfolded iPhone Duo) and the first-run Songs/Shop demos (`FirstRunNativeShopDemo`, `FirstRunShopDemos`, both through `FirstRunSongRow` → `SongRowView`). Tests: `ShopRowAccessibilityTests` (`newShopRowsDrawNoBadgeButStillSayNew`, `newShopCardsDrawNoPillButStillSayNew`, `shopRowsNameTheirActionsAndShopState`, `shopRowsReadInVisualOrderWithFullSizeBagTargets`), `ShopScreenRenderTests` (gold outline, no gold glyph), the iOS `ShopJourneyTests` compact-row journey (clock before bag) and `ShopGridCardPulseTests` (R7 card outline pulse and pill breathe, iOS).

The UIKit first-run Shop row family is an approved inert exception to the production
trailing controls: `UKFirstRunSongsPreview` uses `UKSongRowView`'s `GuideExample` plus
the `UKRowPulseBorderView`; the tone is drawn only on that outset ring and the narration
carries the meaning. Highlighting-off replay uses redacted/plain rows (or the Highlights
preference card), and named rows are never assigned a tone without a matching loaded Shop
snapshot. Its opt-in guide pulse uses the web ease-in-out keyframes, one epoch from the
first live bind, per-tone peak opacity and a static peak whenever motion is held; Low Data
stops artwork only. The shared family is consumed by the three Songs Shop slides and all
three Item Shop row slides. Other production and SwiftUI row controls keep R2's bag/clock
behavior and the production shared-clock style.

**DD-01 (First Run truthfulness):** Gate 1 permits no named row or Shop tone
without a publication-matched, non-empty Shop observation. Gate 2 mirrors the
web fallback only after that valid Shop load: a zero New/Leaving tier may draw
simulated regular/other rows, tagged `"Some demo data may be simulated."` exactly
when `dataState == .live && isSimulated`. The simulation never crosses the
publication/provenance boundary.

Song Info's three Item Shop lessons do not draw a row or make a Shop claim. They
use the production bar item through `UKFirstRunBarSpecimen`, so there is no
guide-local Shop capsule, contrast resolver or extra status model. The production
action and its shared-clock `origin == nil` path are unchanged.

In UIKit Songs, reserve the configured SF Symbol's fitted width for the noninteractive bag, not a square text line height. This lets the adjacent status wrap only when needed ([Apple HIG SF Symbols](https://developer.apple.com/design/human-interface-guidelines/sf-symbols) and [Typography](https://developer.apple.com/design/human-interface-guidelines/typography)). The official Shop link keeps its independent target.
Measure the bag and status as one Shop group with `SongRowLayoutPolicy.shopIconGap` between them. The gap between unrelated trailing items belongs outside the group; counting it inside shifts the bag and shrinks the adjacent chip column.

The shared UIKit Songs and Shop row clock likewise fits the scaled `.subheadline` symbol, with the same 30 pt minimum as `ShopLeavingIndicator`. Do not add a text-line inset to the graphic; it is an indicator, not a separate control.

## Known debt

- Apple Songs-row Leaving indicator (clock circle / pill) is static while the web
  `leavingIndicator` fill breathes; the grid card fix (R7) does not cover it. Bring the
  row indicator onto the shared clock in a follow-up (web `shopBreatheRed` curve, same
  hold rules as R7).

## Guards (`tools/pattern_guard.py`)

- `shop-offer-status/apple-shop-new-glyph`
- `shop-offer-status/apple-songrow-new-glyph`
- `shop-offer-status/android-new-glyph`
