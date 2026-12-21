# Rival rows

> **What:** the rows inside Rivals cards: the hub's rival rows (name, "N ahead" / "N behind" pills) and the song comparison rows on Rival Detail, Rivalry and the Duo dual-pane category cards (album art, instrument icon, title, artist, "#rank Name" pills and a rank-delta badge). **Read when:** changing a Rivals row, its status pills or its album art, or adding a new surface that compares the player with a rival.

Status: **current**, 2026-10-10 (updated 2026-11-05: equal-width single-line standing chips across cards). Provenance: #558 (owner report from iPhone), #603 (one card per list; Android and Windows song rows adopt R3).

## Intent

Every Rivals card says who is ahead the same way: a red or green capsule with text in it. A song comparison row also shows the song's album art, like every other song row in the app, so people recognise songs at a glance.

## Web source (behavior reference)

| Web | Behavior |
|---|---|
| `FortniteFestivalWeb/src/pages/rivals/components/RivalRow.tsx` (`RivalRow`) | Hub rival row: avatar, name, ahead/behind counts. |
| `FortniteFestivalWeb/src/pages/rivals/components/RivalSongRow.tsx` (`RivalSongRow`) | Song comparison row on `RivalDetailPage`, `RivalryPage` and the first-run `RivalsDetailDemo`: 40 px album art (purple placeholder), title/artist, instrument glyph; then "You #rank score" · green/red/neutral rank-delta and score-delta chips · "Them #rank score". |

## Rules

1. **R1. One row component per kind, shared by every surface.** Apple: UIKit uses `UKRivalRowView` and `UKRivalSongRowView`; AppKit uses `AKRivalsCell` for its native hub and comparison rows. The shared `RivalRowCopy` and `RivalSongRowContent` provide row data/policy, not a Mac renderer. Android: `RivalRow` / `RivalSongRow`, drawn like the Apple rows since #603 (hub row: green/red standing dot, name, the two pills, chevron; song row: art over the instrument icon, title, artist, R3 pills, ▲/▼ badge). Windows: `RivalRowView` / `RivalSongRowView`. A page never draws its own variant.
2. **R2. One status pill.** Standing is drawn as a capsule: the status tint at 16 % fill, a 40 % 1 pt stroke and semibold caption text in the readable tint (red text uses the lighter `RivalStatusText.red`, ≈ 6.5:1 on the dark cards). Apple `RivalStatusPill`, Android `RivalPill`, Windows `FSTRivalPillStyle`. Green is `BrandTokens.statusGreen`, red `BrandTokens.statusRed`, neutral the primary text colour. The hub-row visible chips use Title Case `Ahead` / `Behind`; spoken accessibility prose and longer summary sentences keep lowercase `ahead` / `behind`. Every pill carries text, so colour is never the only signal (HIG Color: "Avoid relying solely on color … convey it another way, like text labels", **should**).
3. **R3. Song rows: "#rank Name" pills (agent decision #558; Android and Windows #603; owner chip-width rule).** The bottom line of a song comparison row is two pills, "#12 Player" and "#13 Rival": the leader's green, the trailer's red, both neutral when tied. The trailing ▲/▼ rank-delta badge stays (Android `RivalDeltaBadge`: arrow, or "=" when tied, over the unsigned abbreviated gap, `RivalHeadToHead.deltaMagnitude`; Windows: the unsigned rank gap under a Segoe Fluent arrow, "=" when tied). **Equal-width single-line standing chips (owner rule):** the selected player and rival chips are always equal width to each other and consistent across cards on the same screen (shared `RivalPillWidthBenchmark` computed across the page's visible rows and across all rotating First Run Head-to-Head categories). Each chip is only as wide as needed to show `#rank` on the left and the wider name without dead trailing space — never stretched to half or full card width — and caps at the available card column width with tail ellipsis if too long, **never wrapping to multi-line** at any text size. Both chips sit on **one row** when `2 * needed + 6 <= availableWidth`, and stack onto **two rows** otherwise (`width = min(needed, availableWidth)`). The trailing delta owns one fixed tabular column. Keep the ▲/▼/=`KeyDrifter` treatment verbatim; no web-style score-delta chips or guide-only width model. Apple since #558, Android and Windows since #603, on every song-row surface; no score or score-delta chips (dropped with the owner's "align to the iOS design", #603), so the spoken label no longer reads a score gap. [Agent decision below](#agent-decision-apple-song-row-pills-558); [Windows decision](#agent-decision-windows-song-rows-and-one-card-603).
4. **R4. Album art leads every song row.** The row's leading column shows the song's art through the shared bounded-cache `ArtworkTile` at the native song-row size (Apple 44 pt; Android 48 dp; web 40 px), with the standard placeholder when there is none; it is decorative and hidden from accessibility (HIG Images). The instrument icon sits directly below the art; the column is vertically centred in the row, so art alone sits in the middle (owner, #558). The art comes from the catalogue the page already loads (`songsById`); no new reads.
5. **R5. One accessibility element per row; single-line song pills, wrapping hub rows.** A song row reads as one element: "Song, Lead, you rank 12, Rival ranks 13, you lead" (or "Rival leads", "tied"), naming the instrument when the chart is known because a combo scope lists one song once per instrument (#444; web icon alt text, Windows parity), with a 44 pt minimum height. Song-row standing pills sit on one row when both equal-width chips fit and stack onto two rows otherwise (R3); each pill stays single-line with tail ellipsis (owner rule, overriding multi-line pill wrapping so chip widths stay consistent across cards, while VoiceOver still reads the complete untruncated ranks and names). A hub row reads as one Button element, "Name, N songs ahead, N songs behind" (never a "shared" count, #40), at least 44 pt tall and full width; at accessibility text sizes its "N ahead" / "N behind" pills stack one per line so no word breaks mid-word (#411; HIG Typography: "consider stacking text above secondary items"). Both row kinds keep wrapped text leading-aligned inside their link label (`.multilineTextAlignment(.leading)`). Apple tests: hosted `RivalRowAccessibilityTests` and `RivalDetailAccessibilityTests`, iPhone journey `RivalsAccessibilityJourneyTests/testRivalRowsAreReadableAtAX5`, device journeys `RivalDetailFrozenAccessibilityJourneyTests` (#444). Android (#603): `RivalHeadToHead.songRowLabel` ("Song, Lead, You rank 12, Rival rank 13, you lead by 1 rank"), a 48 dp minimum and the pills in a `FlowRow`.
6. **R6. One card per semantic list; rows draw no card of their own (owner #603).** Owner: "Compete: Rivals cards need consolidation into a single card like iOS / Rival page: Cards have web-style which is good start but I think they should align to the iOS design / Sub-page also needs consolidation to one card". Every unbucketed rival list is one card with hairlines between rows ([surface-materials](surface-materials.md) R8): the hub's and Compete's rivals cards, each Rival Detail category, and Rivalry. All Rivals is two semantic lists when both directions exist: `above` rows form one **Ahead** card and `below` rows form one **Behind** card, in that order; an empty direction and its heading/card are omitted. UIKit composes each whole bucket in `UKGroupSectionView`; AppKit groups native rows under `AKRivalsGroup` in `AKRivalsListController`. Android keeps the single-column `LazyColumn` virtualized but each bucket's `RivalCardSegment` indices reset to its own first/last row; the fold lane stays in the leading pane. Windows groups `CollectionViewSource` rows and `GroupedRows.ApplyToGroupContainer` restarts each card's corners at the bucket boundary. Hairlines remain between rows only, never between page-level direction cards. Rows retain one focus/press target and spoken name; split-pane selection, sort and View All behavior are unchanged. The First Run rivals demos group their rows with the same row/card primitive.
7. **R7. Rivals hub cards use the shared pinned-title fade.** UIKit's self-sizing hub card is one `UKPinnedFadeRow` under its Song, Instrument or Leaderboard heading. `UKPinnedRowFade` derives the edge and a section-relative depth, so a Quick Links landing leaves its first card opaque; a card wholly covered by the edge leaves the accessibility tree, while a partly covered card remains one stop. Never add a Rivals-local shape clip or container mask. HIG [Scroll views](https://developer.apple.com/design/human-interface-guidelines/scroll-views#Scroll-edge-effects) applies the shared edge treatment to floating chrome.

## Canonical implementation

In the UIKit port, `UKRivalSongRowView` reserves the same space before the
trailing delta as the SwiftUI row, then fits the two pills into the remaining
width. `UKRivalsPageViewController` keeps the column inside the horizontal safe
area, including when Compete mounts it in its load gate. This keeps the Duo
rail from covering the row or taking space intended for the rank badge.
UIKit row names, song titles and artists use [row-text](row-text.md): one
native label line at standard size with tail truncation and full accessibility
wrapping at AX sizes. AppKit `AKRivalsCell` uses native labels: the title and
subtitle tail-truncate at standard size and wrap when the row requests it;
the comparison pills stay single-line with tail truncation, while the row owns
their full spoken label. The retired SwiftUI `MarqueeText` is historical only.
Hub rows use the shared deemphasized text color for the trailing chevron.

The AppKit Mac renderer owns `AKRivalsListController` in
`apple/Sources/FestivalUI/Mac/AppKit/Features/Rivals/AKRivalsList.swift`.
Use the native row controller for Mac hub and comparison-list consumers
without importing UIKit or the legacy SwiftUI renderer; R1–R6 still apply.
`AKRivalsCell` bounds the artwork stack to 44 pt and removes the slot for
headings and text-only rows. The text column takes the remaining width.
Measure the same slot in the table's height calculation, including the vertical
insets and any chart below the art. Reserve the page's widest scaled rank
delta and its gap before deciding whether to stack or cap the standing pills.
Keep this geometry through reuse in Rivals, Compete and Suggestions. HIG
`layout.md` recommends aligning related elements toward the leading edge.

`AKRivalsListController` owns the page-load lifetime. A disappearing page
cancels active loads, retries and continuations and suppresses hidden refreshes.
On return, resolve the current account, publication and settings first. Restart
interrupted work, but keep a settled list and its reading position when the
inputs are unchanged.

| Sub-behavior | Apple | Android | Windows |
|---|---|---|---|
| Status pill (R2) | Shared `apple/Sources/FestivalUI/Features/Rivals/RivalsSupport.swift` `RivalStatusText`; UIKit `apple/Sources/FestivalUI/UIKit/Features/Rivals/UKRivalCards.swift` `UKRivalCards` | `android/app/src/main/java/com/festivalscoretracker/android/ui/rivals/RivalComponents.kt` `RivalPill` | `windows/Festival.App/Controls/RivalsResources.xaml` `FSTRivalPillStyle` |
| Hub row (R1) | Shared `RivalsSupport.swift` `RivalRowCopy`; UIKit `apple/Sources/FestivalUI/UIKit/Features/Rivals/UKRivalsKit.swift` `UKRivalRowView`; AppKit `apple/Sources/FestivalUI/Mac/AppKit/Features/Rivals/AKRivalsList.swift` `AKRivalsCell` | `RivalComponents.kt` `RivalRow` | `windows/Festival.App/Controls/RivalRowView.xaml` |
| Song row (R1, R3–R5) | Shared `RivalsSupport.swift` `RivalSongRowContent` (standing `RivalSongStanding`); UIKit `apple/Sources/FestivalUI/UIKit/Features/Rivals/UKRivalsKit.swift` `UKRivalSongRowView`; AppKit `apple/Sources/FestivalUI/Mac/AppKit/Features/Rivals/AKRivalsList.swift` `AKRivalsCell` | `RivalComponents.kt` `RivalSongRow` (standing `core/rivals/RivalAnalysis.kt` `RivalSongStanding`, `RivalHeadToHead.standingPill`, `songRowLabel`) | `windows/Festival.App/Controls/RivalSongRowView.xaml`; text and standing `windows/Festival.Core/ViewModels/RivalDetailViewModels.cs` `RivalSongItem` (`PlayerPillText`, `RivalOutcome`, `RankGapText`, `AccessibleName`); tints `Controls/RivalsUi.cs` |
| One card per semantic list (R6) | UIKit `apple/Sources/FestivalUI/UIKit/Features/Rivals/UKRivalCards.swift` `UKRivalCards.section`; `apple/Sources/FestivalUI/UIKit/Features/Rivals/UKRivalsViewController.swift` `UKRivalsSectionCell` / `UKAllRivalsViewController` (one group per direction); AppKit `apple/Sources/FestivalUI/Mac/AppKit/Features/Rivals/AKRivalsList.swift` `AKRivalsListController` / `AKRivalsGroup` | `RivalComponents.kt` `RivalPreviewRows`, `RivalCardSegment`; All Rivals resets indices per bucket | `Controls/RowSeparators.cs`; `Controls/GroupedRows.cs` `ApplyToContainer` for flat lists and `ApplyToGroupContainer` for All Rivals |
| Pinned hub-card fade (R7, UIKit) | `apple/Sources/FestivalUI/UIKit/Design/UKPinnedRowFade.swift` `UKPinnedRowFade`; `UKRivalsViewController.swift` `UKRivalsSectionCell` | — | — |

Apple consumers: UIKit `UKRivalsViewController`, `UKAllRivalsViewController`,
`UKCompeteViewController`, `UKRivalDetailViewController` and
`UKRivalryViewController`; AppKit `AKRivalsController`, `AKAllRivalsController`,
`AKCompeteController`, `AKRivalDetailController` and `AKRivalryController`.
The UIKit First Run Rivals overview/per-instrument and Head-to-Head category
cards use `UKFirstRunRivalRowGroup`; that guide group is inert and hidden from
accessibility. The retired SwiftUI screens and `RivalDualCategoryCard` are
historical comparisons only.

Android consumers (R6, #603): `RivalPreviewRows` (Rivals hub cards on both tabs, Compete's rivals cards via `CompeteScreen.RivalsCard`), `RivalPages.kt` All Rivals (one `RivalCardSegment` card per Ahead/Behind bucket) and Rivalry, Rival Detail categories (one `GlassCard`), and `ui/firstrun/FirstRunRotatingDemos.kt` `DemoRivalCard` (rivals hub, instruments and detail demos).

Windows consumers: `Pages/RivalsPage.xaml` section cards, `Pages/AllRivalsPage.xaml` (one grouped `ListView` card per Ahead/Behind group), `Pages/RivalDetailPage.xaml` category cards, `Pages/RivalryPage.xaml`, and the First Run rivals demos. All use shared row separators and grouped-card geometry; All Rivals alone resets that geometry per `CollectionViewSource` group.

### Agent decision: Apple song row pills (#558)

Agent decision (#558, 2026-10-09, owner may override with `/choose`). The owner asked: "Bottom row should be the red and green pills from other rivals cards. Album art should appear in these cards too- vertically centered if the only thing, above instrument icon if both present."

| Option | What you'd see | Guidance (strength) | Web / pattern precedent | Trade-offs |
|---|---|---|---|---|
| **A. "#rank Name" pills (chosen)** | "#12 You" and "#13 Rival" as hub-style capsules, the leader green, the trailer red, neutral when tied; ▲/▼ badge kept. | HIG Color "Avoid relying solely on color" (**should**): text in every pill plus the arrow badge and a spoken leader. | The hub rows' pills (R2), the exact pills the owner points at. | Least churn; keeps the wide iPad/Mac layout. |
| B. Web/Android/Windows delta chips | "You #rank" · rank-delta and score-delta chips · "Rival #rank", no trailing badge. | Same guidance. | Web `RivalSongRow`, Android `RivalSongRow`. | Not the "pills from other rivals cards"; rebuilds the row and adds scores. |

**Chose A.** No platform **must** applies; the owner's explicit words outrank web parity in the precedence table, and A reuses the one shared pill (R2) rather than adding chips. `RivalSongRowTests` pins the tints, art placement, spoken label and AX stacking.

### Agent decision: Windows song rows and one card (#603)

Agent decision (#603, 2026-10-10, owner may override with `/choose`). The owner (Android report, Windows checked as the same feature): "Compete: Rivals cards need consolidation into a single card like iOS / Rival page: Cards have web-style which is good start but I think they should align to the iOS design / Sub-page also needs consolidation to one card." Windows had the same gaps: All Rivals and Rivalry drew a card per row, the hub and Rival Detail cards had no separators, and song rows were web-style (compact "#you you · #them rival" text plus one pill; Rivalry added score and score-delta chips).

| Option | What you'd see | Guidance (strength) | Web / pattern precedent | Trade-offs |
|---|---|---|---|---|
| **A. iOS row everywhere, one card per list (chosen)** | Every song row: art over the instrument icon, title, artist, "#12 You" / "#13 Rival" pills, ▲/▼ rank gap; each list one card with hairlines. | Fluent/WinUI: "Vertical list → `ListView`" and `DividerStrokeColorDefaultBrush` for "separator lines" (winui-design); keep the platform collection and virtualisation. | iOS `RivalSongRowContent` (R3), #543 grouped boards (`GroupedRows`). | Rivalry loses the score columns; its sorts are rank-based, so nothing it sorts by disappears. |
| B. One card, keep the web full row on Rivalry | Cards consolidated; Rivalry keeps "You #rank score" · chips · "Rival #rank score". | Same. | Web `RivalSongRow`. | Two song-row layouts (breaks R1) and not "align to the iOS design". |

**Chose A.** No platform **must** applies; the owner's explicit words ("align to the iOS design", "consolidation to one card") outrank web parity, and A keeps one row component (R1) and reuses the #543 grouping rather than adding a card style.
## Known debt

- **Android & Windows equal-width single-line standing chips (R3/R5):** `RivalComponents.kt` (`RivalSongRow`) and `RivalSongRowView.xaml` still use natural-width flow/wrap pills that wrap at large text; align them to the Apple `RivalPillWidthBenchmark` + equal-width single-line 1-row/2-row rule in their respective platform lanes.

## Guards (`tools/pattern_guard.py`)

None yet.
