# Instrument chip rows

> **What:** how a Songs row's instrument status chips break onto more than one line when the row is narrow: the fewest balanced rows, each centred, in service order, never clipped. Used by Songs rows and the First Run Songs icons demo (and Apple Suggestions cards). **Read when:** you lay out a row of instrument status chips, or change how chips wrap at a narrow width or a large text size.

Status: **current**, 2026-10-14. Provenance: #645 (split from #637).

## Intent

Nine instrument chips read as one tidy block on a narrow screen instead of a long line that squeezes the title, runs off the card or leaves one chip stranded on a line of its own (owner, #645: "If app is narrow enough, instrument icons don't go multi-row like they do on web").

## Web source (behavior reference)

| Web | Behavior |
|---|---|
| `FortniteFestivalWeb/src/pages/songs/layoutMode.ts` (`resolveInstrumentChipRows`) | Row count 1, 2 or 3 from the row's container width minus its padding (`SONG_ROW_HORIZONTAL_PADDING`), the chip size (`InstrumentSize.chip`, 34 px) and gap (`Gap.sm`): the fewest rows whose `ceil(count / rows)` chips fit. Four chips or fewer never wrap. A 16 px hysteresis (`INSTRUMENT_ROW_HYSTERESIS`) keeps a resize from bouncing between counts. |
| `FortniteFestivalWeb/src/pages/songs/layoutMode.ts` (`splitInstrumentRows`) | Splits the chips in order into that many rows, earlier rows taking the remainder (9 over 2 rows → 5 + 4). |
| `FortniteFestivalWeb/src/pages/songs/components/SongRow.tsx` (`SongRow`) | Mobile layout: the chip rows sit under the art and title across the card (`mobileChipRowWrapper`), each row centred (`Justify.center`, `mobileInstrumentRows`). Chips never shrink (`flexShrink: 0`). |
| `FortniteFestivalWeb/src/pages/songs/firstRun/demo/SongIconsDemo.tsx` (`SongIconsDemo`) | The First Run Songs icons demo uses the same two helpers. |

## Rules

1. **R1. Fewest balanced rows.** When the chips don't fit on one line, use the fewest rows that fit every chip at its full size, and even them out in order, earlier rows taking the extra chip: nine chips read 5 + 4, never 7 + 2; seven chips at three per line read 3 + 2 + 2. Greedy filling (as many as fit, the rest below) is not this pattern.
2. **R2. Centred across the row.** Each line is centred horizontally in the chip area. In the narrow layout the chip area runs the full card width under the art and title (web `mobileChipRowWrapper`); inline at the trailing edge on wide rows, the chips stay one line.
3. **R3. Measured, not a breakpoint.** The row count comes from the chip area's actual width, chip width and gap at layout time, so split views, window resizes and text size changes re-flow the chips. A native layout that measures its own width needs no hysteresis (R6).
4. **R4. Never clip, overlap or shrink.** Chips keep their size and spacing at every width and text size; lines never overlap and the card grows to hold them. There is no cap on the number of lines (R6).
5. **R5. One reading order.** Chips keep the service's chart order, line by line, left to right. The row's accessible name speaks every chart and status in that order; chips are never separate screen-reader or Tab stops.
6. **R6. Native divergences from the web.** Natives keep R1's balancing and R2's centring but drop the web's three-row cap, its "four chips never wrap" rule and its 16 px hysteresis. **Agent decision (#645, 2026-10-14): option A below; owner may override with `/choose`.**
7. **R7. Not this pattern.** Songs metadata pills keep greedy, trailing-aligned wrapping (web `metadataWrap`, [metadata-pills](metadata-pills.md)); instrument pickers and the Song Detail instrument cards are separate controls.
8. **R8. Trailing accessories never move the chips.** The Item Shop bag, Leaving Tomorrow clock, New marker and invalid-score glyph sit on the art/title line, never beside the chip lines, so the chip area's width and centre are the same on every row of a list whether or not the song is in the Shop. In the wide profile panel's leading column the chips span that column from the title's leading edge and start below the taller of the title block and those accessories. **Agent decision (2026-12-08, iOS chip shift report): option B below; owner may override with `/choose`.**

## Decision record: row cap, four-chip rule and hysteresis (#645)

**Question.** The web caps the chips at three rows, never wraps four chips and damps the row count with 16 px of hysteresis. Should native rows copy those limits?

**Evidence.**

- **Web** (`SFenton/FortniteFestivalLeaderboardScraper`, `layoutMode.ts` above): past three rows the chips keep `flexShrink: 0` and overflow the card. The hysteresis exists because `SongRow` measures its container with a `ResizeObserver`, and its row count changes the row's own height.
- **Owner acceptance (#645):** "No icon is clipped or overlapped at any width or text size."
- **Fluent** (`winui-design` `references/layout-review.md`): "Pick the lightest change that preserves the task" (should); **Reflow**: "Sequence can wrap or change columns"; "Breakpoints are app-window effective pixels … The window can be `<640` epx on a 4K monitor." `winui-design` `SKILL.md`: "clipped content is a worse failure than a slightly-wide window."
- **Native precedent:** Apple `SongChipRows` and Android `ChipGrid` already balance with no row cap, no four-chip rule and no hysteresis.

| Option | What you'd see | Guidance (strength) | Web / pattern precedent | Trade-offs |
|---|---|---|---|---|
| **A. Balanced, centred, no cap, no hysteresis** | At any width the chips form even, centred lines; a very narrow window adds a fourth or fifth line. | Fluent reflow (should) and no clipping: met. Owner acceptance: met. | Web balancing and centring. Apple and Android already behave this way. | A window narrower than any phone shows more than three lines (the card grows taller). |
| B. Copy the web limits | Same as A down to three lines, then chips run past the card's edge. | Owner acceptance: fails (clipped chips). Fluent clipping guidance: fails. | Literal web copy. No native precedent. | Clipping at narrow Windows widths and large text. |
| C. Three lines, then shrink chips | Three lines, smaller chips below a width. | Owner acceptance: fails (chips change size; small targets for the tooltip). | No web or native precedent. | A second chip size and more states to test. |

**Chose A.** The owner's acceptance rules out clipping (B) and Fluent's lightest change is to reflow, not resize (C). The four-chip rule only matters below about 140 epx, where a single line of four would clip; letting it wrap there keeps R4. Hysteresis only damps the web's observer feedback; native layouts measure the chip area from its own width (R3), so there is no loop to damp.

## Decision record: chips beside the Shop bag (R8, 2026-12-08)

**Question.** Owner report: "On iOS, song row cards can have different positions for instrument chips on a selected profile based on if the song is in the shop or not." How should a compact Songs row place its chips so the Shop bag (and the Leaving clock or invalid-score glyph) can't move them?

**Evidence.**

- **Repro** (iPhone 17 Pro simulator, loopback `shop-single`, `fixture-player-2`): UIKit `UKSongRowView` `.plain` put the chips in the title column, whose width is the card minus the art and the trailing Shop group. The Shop row's 5 + 4 lines sat about 12 pt left of the non-Shop row's. The panel row's leading column and SwiftUI `SongRowView`'s compact branch reserve the same trailing group, so they shift too.
- **Web** (`SongRow.tsx`, mobile): `mobileTopRow` holds the art and title; the chips follow in `mobileChipRowWrapper`, centred across the card under a `Gap.md` (8) column gap. Nothing trailing shares their line.
- **Other natives:** Android `SongRow` puts `StatusChips` in the full-width `below` slot and `ShopBadge` in `trailing`; Windows runs the compact chip line under the art (#645).
- **HIG Layout:** "**Align elements to make them easier to scan** … Alignment makes an app look neat and organized, and can help people track content while scrolling" (should); "**Use consistent spacing.** When content isn't consistently spaced, it no longer looks like a grid and it's harder for people to scan" (should).
- **Precedent for option A:** the Mac one-line row reserves `SongRowLayoutPolicy.shopSlotWidth` on every row.

| Option | What you'd see | Guidance (strength) | Web / pattern precedent | Trade-offs |
|---|---|---|---|---|
| A. Reserve the Shop group on every row | Chips stay beside the art in a column narrowed on every row by the largest Shop group (bag + clock). | HIG alignment (should): met. | Mac one-line `shopSlotWidth`. Contradicts R2 and the web. | About 60 pt of chip width lost on every row, so more 3-line wraps on small phones; the reserve depends on which accessories any row of the list might show. |
| **B. Full-width chip lines under the art and title** | Art, title and any Shop/invalid icons share the top line; the chip lines are centred across the whole card below it. | HIG alignment and spacing (should): met. | Web `mobileChipRowWrapper`, R2, Android, Windows. | Visibly changes iOS compact rows; wide-screen rows without the A–Z rail fit nine chips on one line. |
| C. Keep the chips in the title column but pin the Shop icons to the title's line | Chips beside the art, Shop icons top-trailing. | HIG alignment (should): met. | No web or native precedent. | Third iOS-only layout to maintain; still contradicts R2. |

**Chose B.** The registered pattern (R2), the web, Android and Windows already agree; the iOS column layout was an undocumented native divergence (precedence: web behaviour beats an undocumented native copy). B also keeps every chip's full width (R4) instead of reserving space for accessories most rows don't show.

## Canonical implementation

| Sub-behavior | Apple | Android | Windows |
|---|---|---|---|
| Balanced, centred lines (R1–R4) | Shared `apple/Sources/FestivalUI/Features/Songs/SongInstrumentStatusChips.swift` `SongInstrumentStatus`; UIKit `apple/Sources/FestivalUI/UIKit/Features/Songs/UKSongMetadataViews.swift` `UKSongStatusChipsView` | `android/app/src/main/java/com/festivalscoretracker/android/ui/songs/SongRow.kt` `ChipGrid` (drawn by `StatusChips`) | `windows/Festival.Core/Domain/InstrumentChipRows.cs` `InstrumentChipRows` (split), laid out by `windows/Festival.App/Controls/FlowPanel.cs` `FlowPanel` (`BalanceLines`, `LineAlignment = Center`) |
| Chip area beneath the art/title line (R2, R8) | UIKit `apple/Sources/FestivalUI/UIKit/Features/Songs/UKSongRowView.swift` `UKSongRowView` (`.plain`, `.panel`); AppKit `apple/Sources/FestivalUI/Mac/AppKit/Features/Songs/AKSongsList.swift` `AKSongsCardView` (`AKSongsText.chipRows`, native list row); top gap `SongRowLayoutPolicy.chipLinesTopGap` (web `Gap.md`, 8). The retired SwiftUI `SongRowView` compact and `profilePanelRow` branches are historical comparison only. | `SongRow` `below` slot | `SongsPage.xaml.cs` `BuildTrailing` / `SetWrapped(fullWidth: true)` |

Consumers:

- Apple: UIKit `UKSongStatusChipsView` on `UKSongRowView` (Songs rows and First Run guide examples on iPhone, iPad and Duo); AppKit `AKSongsCardView` owns the native Songs rows. The retired `SongRowView`, `SuggestionCategoryCardView` and `FirstRunNativeSongsDemos` were SwiftUI consumers, not current AppKit or UIKit owners.
- Android: `StatusChips` on Songs rows (`SongRow`) and the First Run demo (`FirstRunRotatingDemos`).
- Windows: Songs rows (`Pages/SongsPage.xaml.cs` `BuildTrailing` puts compact-layout chips in `SongRowCard.Secondary` with `BalanceLines` and centred lines, and `SetWrapped(fullWidth: true)` runs that line under the art). The First Run Songs icons demo (`Controls/FirstRunDemo.Slides.cs` `BuildSongList`) shows four chips, which fit one line at every demo width. The Item Shop list's `SongRowCard`s show no chips. Metadata pills in the same `Secondary` slot turn `BalanceLines` off and align right (R7).
- Windows tests: `InstrumentChipRowsTests` (balanced split, rounding tolerance, never more chips per line than fit); UIA `tools/windows/journeys/a11y-songs-chip-rows.json`, run by `windows-ui` as `songs-chip-rows` and `songs-chip-rows-text-225` (`tools/windows/ui_ci.py`, checked by `test_ui_ci.test_songs_chip_rows_run_at_default_and_largest_text`): at a 360 epx window, 5 + 4 lines (`assertlevel`, `assertbelow`), each centred on the row within 4 epx (`assertmidline`), lines apart, 21-epx chip icons and the row's spoken order, at 100% and 150–225% text; back at the compact preset, one centred line below the title.

## Known debt

| Debt | Breaks | Plan |
|---|---|---|
| Android `ChipGrid` puts `ceil(count / rows)` chips on every line but the last, so seven chips at three per line read 3 + 3 + 1 (only below about 148 dp of chip area) | R1 | Android lane |
| Historical macOS-hosted SwiftUI rows: that retired List ordered a row's elements by geometry, so the invalid-score button (`InvalidScoreIndicatorStop.readsAfterTallRow`) hung a 44×60 pt frame from the glyph's top-leading corner to read after the song link; its hit region reached about 16 pt into the chip line and onto the Shop bag's leading edge. The native AppKit Songs card's chip and accessory hit regions are not certified by that evidence. | R8 (tap target, not layout) | Preserve the historical evidence; independently verify native AppKit Songs chip/accessory hit regions when audited. |

## Guards (`tools/pattern_guard.py`)

None yet.
