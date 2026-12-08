# Songs profile panel

> **What:** the wide Songs row that puts the selected profile's score cards on its right half: a player's per-instrument cards, or a band's score card. The song stays on the left; the list stays full width. **Read when:** changing wide Songs rows on iPad, the iPhone Duo inner display or the Mac; adding a selected-profile visual to a Songs row; or porting this to Android/Windows wide layouts.

Status: **current**, 2026-10-07. Provenance: #340 (split from #332; agent decision below), #388 design reviews (fit; R8 accessibility tree), #372 (R3 field order), #613 (R2/R6 Filter Invalid Scores splits; R8 indicator stop).

## Intent

The owner asked that on Duo unfolded, iPad and Mac, with a profile selected, "player/band data should take right side of the screen with nice graphs/chips/cards for each instrument, or just card/chip for band score(s) if band". Wide rows use their spare width for the selected profile's scores. With no profile, or for a song without scores, the row looks exactly as it does today. The panel only *presents* the Songs score index; it never decides availability, publication or load state.

## Web source (behavior reference)

| Web | Behavior |
|---|---|
| `FortniteFestivalWeb/src/pages/songs/SongsPage.tsx` (`bandPerformanceToPlayerScore`) | A selected band's `/song-rows` entry is shown as a score row: score, accuracy/FC, percentile, stars, season, end time. |
| `FortniteFestivalWeb/src/pages/songs/components/SongRow.tsx` | The selected player's metadata pills (score, accuracy, percentile, stars …) on each Songs row. |

The web has no wide split row; its desktop row puts the same pills inline. The panel is a native wide-layout addition (HIG Layout) built from the web's pills.

## Rules

1. **R1. Wide shells only.** iPad, the iPhone Duo inner display and the Mac opt in (`songRowsAllowProfilePanel`). iPhone, folded Duo and Item Shop rows never split. A row splits only when its card is at least 600 pt wide (`DeviceLayout.regularColumnWidth`) and R3's fit holds.
2. **R2. Selection, publication and load gates.** A row splits only for a selected player or band whose score index is available and observed in the same publication as the displayed Songs rows (`FestivalSession.hasCurrentPlayerScores(forCatalogue:)`, `hasCurrentBandScores(forCatalogue:)`). Loading, syncing (202), failed, 503-unpublished and publication-paused indexes keep the plain row with its existing loading/paused/unavailable line. Accessibility text sizes and an invalid accuracy value also keep the plain row. With Filter Invalid Scores on, a player's row splits and its cards show the effective scores ([invalid-scores](invalid-scores.md) R3). Supersedes: "Filter Invalid Scores (player only) keeps the plain row" (#613). The panel adds no transition of its own ([load-transition](load-transition.md): only the existing Songs reveal).
3. **R3. Compact cards keep one line, or the row stays plain.** "All instruments" and band cards show only Score, Accuracy/FC, Percentile and Stars (where enabled), in the effective Song row order: Settings' saved Song Row Visual Order only while Enable Independent Song Row Visual Order is on, otherwise the web `DEFAULT_METADATA_ORDER` (web `SongsPage.visibleMetadataOrder`). `MetadataField.songRowOrder(independent:saved:)` is the one resolver; the plain row, compact and single-chart cards and band cards all use it, never the saved order directly (#372). They use equal columns, take the most columns that fit, and drop Stars only to fit their line or save a line (VoiceOver still hears them). If even a starless compact card can't fit one line in the half (estimated per field, scaled by Dynamic Type), the row stays plain: at default text the 600 pt row's 282 pt half is below a six-digit card's 302 pt, so such rows split from about 640 pt. A single filtered chart's card shows every enabled field, takes the whole half and wraps its pills like the one-chart Songs row.
4. **R4. Player cards.** One card per Settings-visible, charted chart with a positive score, in the status chips' instrument order, with the chart icon. A song with no positive score on the shown charts keeps the plain row; that plain row shows song info only, with no score/no-chart summary text or standalone intensity meter.
5. **R5. Band card.** One card for the selected band's song row (score > 0), with the band-size symbol (`BandType.symbolName`, shared with Song Details' band Quick Links). Bands have no chart, so no Intensity or game difficulty. The band index comes only from the mutation-free `GET /api/rankings/bands/{bandType}/{teamKey}/song-rows` ([service safety](../platforms/service-safety.md)), validated for team, combo, count and value ranges. The plain (narrow or gated) band row shows the band's pills like the player's one-chart row.
6. **R6. Grid and fold.** While a profile is selected (Filter Invalid Scores on or off, #613), the landscape two-card grid shows one song per row so each row has the width (`SongProfilePanelPolicy.gridColumns`). The row's two halves are a two-up row: in iPhone Duo book pose they meet at the fold (`HingeRow`, [hinge-columns](hinge-columns.md) R1), and R3's fit uses the cards' trailing side (`SongProfilePanelPolicy.panelWidth`).
7. **R7. Surfaces.** Cards are flat `surfaceMuted` 35 % fills, 8 pt radius, a stroke under Increase Contrast, inside the one row card; no second material ([surface-materials](surface-materials.md) R6).
8. **R8. Accessibility and IDs.** The song stays one link (`fst.songs.row.<songId>`, button trait) and is read first. After it comes the panel container `fst.songs.profile-panel.<songId>`, with one labelled static-text element per card: `fst.songs.profile-panel.<songId>.<instrument rawValue | band>`, for example "Lead: Score 270,007, Full combo, …" or "The Duo, Duos band: Score 1,234,567, …". A link or button collapses its label into one element, and on the Mac it dropped the cards entirely. So the drawn panel inside the row is hidden from accessibility, and each card publishes its bounds and announcement (`SongProfilePanelCardsKey`). `songProfilePanelAccessibility(songId:)`, applied outside the link, places non-hit-testable stops over the drawn cards, and the link's sort priority keeps the song first. When the row shows the invalid-score indicator ([invalid-scores](invalid-scores.md) R6), its button is read after the song and before the cards (`songInvalidScoreIndicator(songId:)`, applied before `songProfilePanelAccessibility`). Never combine the panel into the row's element.
9. **R9. One component.** Consumers never build their own split: `SongRowView.profilePanel` asks `SongProfilePanelPolicy` (gate, tiles, arrangement) and renders `SongProfilePanel`.
10. **R10. Two song cards in UIKit on the Duo inner landscape display (owner decision, 2026-11-24).** A selected player or band does not replace the two-up catalogue with per-instrument score cards. Keep row-major song cards; the gutter animates between the free content midpoint when flat and the active hinge when held in book pose, without a new load or loss of scroll position ([wide-columns](wide-columns.md) R1–R4 and [reflow-motion](reflow-motion.md)). The catalogue's score filters and their availability gates still use the same selected-profile data. [HIG Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo) recommends expanding the existing layout and keeping important content clear of the fold. **Supersedes:** R1 and R6's profile panel and single-column override in this pose only.
11. **R11. Ordinary song cards in UIKit on the Duo inner portrait display (agent decision, notebook IMG_0113; owner may override).** Keep one song per row and its existing inline score presentation. Retaining R1's split panel when fitted would use the spare width, but would change how the same score is presented and read just by rotating. Use the ordinary row as on the cover and inner landscape, with portrait retaining one column. The iPad and Mac still use the existing measured fit for the panel. This follows [HIG Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)'s recommendation to expand the existing layout. **Supersedes:** R1's profile panel on UIKit Duo inner portrait only.

## Canonical implementation

| Sub-behavior | Apple | Android | Windows |
|---|---|---|---|
| Gate, fit, tiles, grid (R1–R6) | `apple/Sources/FestivalUI/Features/Songs/SongProfilePanelPolicy.swift` `SongProfilePanelPolicy` (`allows`, `arrangement`, `panelWidth`, `tiles`, `bandTiles`, `gridColumns`) | not ported | not ported |
| Panel view (R7, R8) | `apple/Sources/FestivalUI/Features/Songs/SongProfilePanel.swift` `SongProfilePanel` | — | — |
| Card accessibility stops (R8) | `apple/Sources/FestivalUI/Features/Songs/SongProfilePanel.swift` `songProfilePanelAccessibility(songId:)`, applied by `SongsScreen.songCell` | — | — |
| Field order (R3) | `apple/Sources/FestivalUI/Features/Settings/SettingsScreen.swift` `MetadataField.songRowOrder(independent:saved:)`, applied by `SongProfileCardPolicy.reordered` | — | — |
| Row integration | `apple/Sources/FestivalUI/Features/Songs/SongRowView.swift` `profilePanel` (halves in `HingeRow`) | — | — |
| Band index (R2, R5) | `apple/Sources/FestivalCore/FestivalAPI+Bands.swift` `bandSongRows`; `apple/Sources/FestivalUI/App/FestivalSession.swift` `refreshSelectedBand` | — | — |

Tests: `SongProfilePanelPolicyTests` (gate, fit including the 600 pt threshold, the fold's trailing width, player and band tiles), `SelectedBandSessionTests` (band index load, publication gate, 503), `SelectedSongRowRenderTests` (`wideSongRowsSplitOnlyForASelectedPlayersScores`, `wideSongRowsAtTheBreakpointKeepCompactCardsOnOneLine`, `wideSongRowsShowTheSelectedBandsScoreCard`, `wideSongRowsReadTheProfileCardsAfterTheSongLink`: the real Mac Songs tree reads the link, then the panel, then each player or band card), `FestivalAPIBandsTests` (`bandSongRows…`), `OnDemandSplitPolicyTests.songsGridColumnsWithSelectedPlayer`.

The band index's settled state must invalidate existing Songs rows even when their IDs and order are unchanged. UIKit observes `bandLoadState` before applying the snapshot; cells configured later do not register that dependency. A validated empty index removes the Loading status from paint and from each row's accessible name without a reload ([HIG Loading](https://developer.apple.com/design/human-interface-guidelines/loading), recommendation: replace loading placeholders as content becomes available).

The shell's layout and measured list width can update in either order. UIKit reconfigures selected-profile rows on each change so unfolding can replace inline fields with the trailing card, and folding replaces the card with inline fields without navigating or changing selection ([HIG Layout](https://developer.apple.com/design/human-interface-guidelines/layout): adapt to size classes; [Duo guidance](../design/apple/duo.md): preserve access as the display changes).

In book pose, UIKit uses `UKHinge` across the row's safe content span, inside the card padding and any trailing index reserve. The same band supplies both the compact fit and the rendered column widths. Remeasure it even when the collection width stays unchanged, and leave the full fold clearance between the song and its score cards ([HIG Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo): move important content out of the folding region).

`SongsJourneyTests.testScoreMetadataSurvivesPhysicalDuoDisplays` exercises both renderers with `XCUIHinge` on a dedicated Duo and the metadata-edge loopback fixture (`FST_DUO_SONGS_HINGE_TEST=1`, `FST_METADATA_FIXTURE_URL`). The same list must switch from the cover's individual metadata fields to the inner display's named Lead tile and back, never moving the Shop marker across the book fold or losing the painted score.

UIKit's player cards fit the decorative chart artwork to the same 24 pt image inside a 28 pt slot as SwiftUI ([HIG Icons](https://developer.apple.com/design/human-interface-guidelines/icons): add padding for alignment when needed). Card stops use the panel's layout plan as soon as the row has placed the panel, not geometry saved by a later subview layout callback. `UKSongsJourneyTests.testBookSongsExposeBothPlayerScoreCardsInRowOrder` checks two adjacent scored rows and their separate card stops.

The leading half measures the title after reserving the spacer and stack gaps before the invalid-score and Shop groups. Shop badges keep their own internal spacing; they are not independent stack items. The chips do not reserve those groups: they span the leading column from the title's leading edge, below the taller of the title block and the icon groups, so Shop and non-Shop rows centre their chips identically ([instrument-chip-rows](instrument-chip-rows.md) R8). Let the chips wrap within that width rather than shrinking their glyphs or borrowing fold clearance ([HIG Layout](https://developer.apple.com/design/human-interface-guidelines/layout): adapt content to the available space).

## Agent decision (#340, 2026-10-07)

With a profile selected on wide Songs, the right side of **each wide row** holds that profile's score cards (option A). Owner may override with `/choose`.

| Option | What you'd see | Guidance (strength) | Web / pattern precedent |
|---|---|---|---|
| **A. Split each wide row (chosen)** | Every scored song shows its per-instrument (or band) cards on the right half of its row. | HIG Layout: "Larger spaces may show more functionality" (should). HIG Lists and tables: "consider alternatives to over-large rows" (should), met by R3's one-line compact cards. | Operator 2026-10-04 ([split-view](../design/apple/split-view.md)): "screens like Songs should never be split". Reuses the Songs row card, status chips and the [song-score-metadata](../controls/song-score-metadata/spec.md) pills. |
| B. Songs list + selected-song pane | A list/detail split with the tapped song's scores on the right. | HIG Split views (should, regular width) | Contradicts the operator's never-split Songs verdict; Song Details already shows one song's scores. |
| C. No change | Today's chips/one-chart row. | — | Ignores the ask. |

Why A: an explicit owner choice (Songs never splits) outranks the platform's split-view recommendation, and A keeps it while using the width. The precedence tie-break favours the existing row, chips and pills over a new pane.

Fit sub-decision (#388 review): compact cards never wrap (R3) rather than wrapping at the 600 pt breakpoint. Options: (a) let compact cards wrap in a narrow half (rejected: two-line overview cards make rows taller than the plain row, against HIG Lists and tables' "alternatives to over-large rows"); (b) raise the breakpoint to a fixed width (rejected: a band's seven-digit score or larger text would still wrap); (c) measure the one-line fit per row and keep the plain row when it fails (chosen). The single filtered chart's card keeps wrapping because the one-chart Songs row already wraps the same fields (HIG Typography: "consider stacking text above secondary items").

Band sub-decision: the band card ships with this pattern, fed by the read-only `/song-rows` projection the web uses. Selecting a band is one profile at a time (the web's single `selectedProfile`), exclusive with a player, and in memory only.

## Known debt

| Debt | Breaks | Plan |
|---|---|---|
| Apple has no user-facing "select band" entry yet; a band is selected only through `FST_DEBUG_BAND` and tests. The web's band selection flow is unported. | Reach of R5 | Port band selection (separate issue); the panel needs no change. |
| Android and Windows wide Songs rows have no panel. | Parity | Their own issues. |

## Guards (`tools/pattern_guard.py`)

None yet; the policy and render tests above hold the rules.
