# Catalogue sort

> **What:** the Sort control for song catalogues (Songs and Item Shop): the sheet or flyout, its mode radios and Sort Direction section, the shared comparator, default and Reset, the trigger's active state, persistence, and the pause when a mode's data is missing. **Read when:** adding a sort to a page that lists catalogue songs, changing Songs or Item Shop sorting, or touching the Sort sheet's direction rows on any platform.

Status: **current**, 2026-10-08. Provenance: #125 (Songs Sort on Android), #218 (Windows direction group), #379 (Item Shop sort; agent decision below). Control spec: [songs-sort](../controls/songs-sort/spec.md); page: [shop](../pages/shop/spec.md).

## Intent

A page that lists catalogue songs sorts them the same way Songs does. The owner asked for Item Shop sorts "same as song list" (#379), so a new consumer reuses the Songs Sort control and comparator with its own subset of modes. It never builds its own picker, direction control or ordering rules.

## Web source (behavior reference)

| Web | Behavior |
|---|---|
| `FortniteFestivalWeb/src/pages/songs/modals/SortModal.tsx` (`SortModal`) | Songs Sort modal: mode radio rows, then the ↑/↓ direction rows, Reset, Apply. |
| `FortniteFestivalWeb/src/hooks/data/useFilteredSongs.ts` | Songs comparator: Title/Artist by locale compare, Year/Duration numeric with missing values as 0, title as the tie-breaker. |
| `FortniteFestivalWeb/src/pages/shop/ShopPage.tsx` | Item Shop page: Sort before Filter, the sorted offers in grid and list. |
| `FortniteFestivalWeb/src/pages/shop/shopSort.ts` (`sortShopSongs`, `enrichShopSongs`), `pages/shop/modals/ShopSortModal.tsx` (SFenton/FortniteFestivalLeaderboardScraper#175, #379) | Item Shop sort: Title, Artist, Year, Duration with direction in a modal built from the Songs `SortModal` pieces; one comparator for grid and list; Duration from the catalogue; saved in `localStorage` `fst:shopSort`. |

## Rules

1. **R1. One sort UI per platform.** A catalogue page's Sort opens the platform's Songs Sort frame: the modal sheet (iOS/iPadOS, Android), Mac popover or flyout (Windows, light dismiss / Esc closes it) with the mode choices as one single-select radio group, then the shared **Sort Direction** section (Ascending "A–Z, low–high" / Descending "Z–A, high–low"), Reset and Close. A page passes its own mode subset and its own title and test-ID prefix. Never a page-local dropdown, segmented control, chip row or copied direction rows; first-run demos of the sheet reuse the same direction section. On UIKit, one purple capsule thumb slides between the two arrow buttons with a system spring (`springDuration 0.35`, `bounce 0.22`); the newly selected arrow bounces once and a selection haptic plays. Programmatic Reset/restore changes move without bounce or haptic. System or in-app Reduce Motion crossfades the thumb without travel or symbol bounce and keeps the haptic. IDs and selected traits remain on the two buttons. **Agent decision R4.1, 2026-12:** `UISegmentedControl` is rejected because its bounce is iOS-26-only, Liquid Glass can override purple and native segments cannot preserve the existing test IDs; owner may override. AppKit uses native radio controls in the shared popover.
2. **R2. One comparator.** Title and Artist compare locale-aware; Year and Duration numerically, with a missing value sorting as 0; ties break by title, then song ID, in the sort direction (web `useFilteredSongs`). Player and single-chart modes put missing values last ascending and first descending, except Intensity, Max Score % / Diff and unfiltered Last Played, whose measurable values come first in both directions. With a filtered chart, Item Shop ties compare score before title → artist → year. The page filter runs first, then the sort.
3. **R3. Item Shop modes.** Title, Artist, Year and Duration, in that order. No player, score, Shop or single-chart modes: the Shop has no selected-player dimension.
4. **R4. Default, Reset and trigger state.** Default and Reset are Title ascending. The trigger shows its non-default state; Apple UIKit uses the page-tools R33 neutral/prominent accent appearance, while Android and Windows currently retain their gold cue (follow-up). Its accessible state reads "<Mode>, <direction>" ("Artist, descending"; Songs vocabulary), so TalkBack, VoiceOver and Narrator hear the state without relying on colour.
5. **R5. Live apply, saved per page.** A choice applies as it is picked and is saved under the page's own keys (Songs and Item Shop never share one) through the platform's [page-preferences](page-preferences.md) registry. An Item Shop sort is not a player setting: deselecting a player keeps it.
6. **R6. One order for every layout.** Grid, list and hinge-split layouts render the one sorted list in reading order (row-major; around a separating hinge the rows run across it, [hinge-columns](hinge-columns.md)). A changed sort scrolls back to the top.
7. **R7. Missing data pauses, never guesses.** When a mode needs data the page's feed lacks (Item Shop Duration: `/api/shop` has no length), it reads it from the catalogue of the **same observed publication**. While that loads, the page stays in its loading state. When it fails or the publications differ, the page shows title order in the chosen direction with a visible pause notice (`fst.shop.sort-paused`) and keeps the choice (the Songs paused-sort rule). The web joins by song ID without the publication check; the native check is the publication-provenance invariant (AGENTS.md).

First-run opt-ins preserve the production controls but not their sheet: `UKRadioRow` can
reserve its trailing check slot, use an explicit horizontal inset and commit only on a
12 pt-slop release; `UKSortDirectionControl` can expose a fixed heading, preserve the tallest
direction caption, and stack copy above the pill at AX or narrow widths. These parameters
default off, so production Songs, Item Shop and Score History sheets remain pixel-identical.
`FirstRunSortDemoConfiguration` owns render-independent mode/window policy.

## Canonical implementation

UIKit Songs and Item Shop use the same `UKSortDirectionControl` as Score History. The arrows use the preferred semibold body symbol size, independent of the fixed visual capsules; let them paint beyond the capsule at accessibility sizes. Reserve at least 32 pt between the description column and the pill, and use system hyphenation for the current direction title when it wraps. The painted direction title and detail form one `.staticText` accessibility element for their complete two-line copy; each labelled arrow button remains separate and carries the selected trait. Exposing the adjacent title and detail labels independently produces an unattributed XCTest `elementDetection` finding. The arrows are decorative; the named buttons expose the selected direction ([HIG Typography](https://developer.apple.com/design/human-interface-guidelines/typography), [HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)). UIKit's Player History first-run form reuses this control through `UKFirstRunSortDemo`; it changes local demonstration state only and cannot call a production apply closure.

The AppKit Mac renderer owns `AKSongsSortController` in
`apple/Sources/FestivalUI/Mac/AppKit/Features/Songs/AKSongsControls.swift`.
It is the native popover owner for catalogue sorting; use the same comparator
and per-page preference rules without importing the UIKit or legacy SwiftUI
renderer. The popover is an AppKit control surface, not a UIKit sheet.

| Sub-behavior | Apple | Android | Windows | Web |
|---|---|---|---|---|
| Comparator (R2) | `apple/Sources/FestivalCore/SongCatalogSort.swift` `SongCatalogSort` | `android/app/src/main/java/com/festivalscoretracker/android/core/songs/SongCatalogSort.kt` `SongCatalogSort` | `windows/Festival.Core/Domain/SongQuery.cs` `SongCatalogQuery` (`Compare`) | `hooks/data/useFilteredSongs.ts` |
| Publication-matched sort inputs (R2, R7) | `apple/Sources/FestivalCore/SongCatalogSort.swift` `SongSortScores` | `android/.../SongCatalogSort.kt` `SongSortScores` | `SongQuery` score projection | `useFilteredSongs` score maps |
| Row field priority (R2) | `apple/Sources/FestivalUI/Features/Songs/SongProfileMetadata.swift` `SongRowFieldOrder` | `android/.../SongRowProjection.kt` | `SongsViewModel` metadata order | `SongRow.tsx` display order |
| Sort UI (R1, R4) | UIKit `apple/Sources/FestivalUI/UIKit/Features/Songs/UKSongsForm.swift` `UKSongsSortSheetController`, `UKSortDirectionControl`; AppKit `apple/Sources/FestivalUI/Mac/AppKit/Features/Songs/AKSongsControls.swift` `AKSongsSortController` | `android/app/src/main/java/com/festivalscoretracker/android/ui/songs/SongsSheets.kt` `LiveSheet`, `RadioRow`, `SortDirectionSection` | `windows/Festival.App/Controls/SongSortForm.xaml.cs` `SongSortForm` (heading, Sort By and Direction `RadioButtons`, red Reset); `windows/Festival.Core/ViewModels/SongsViewModel.cs` `SongSortDraft` (live draft, `ForShop`) | `pages/songs/modals/SortModal.tsx` `SortModal` |
| Item Shop consumer (R3–R7) | `apple/Sources/FestivalCore/ShopOfferSort.swift` `ShopOfferSort` (`ShopSortChoice`, `durations`); `apple/Sources/FestivalUI/Features/Shop/ShopScreen.swift` `ShopScreen` (`sortPausedMessage`); UIKit `apple/Sources/FestivalUI/UIKit/Features/Songs/UKShopViewController.swift` `UKShopViewController`; AppKit `apple/Sources/FestivalUI/Mac/AppKit/Features/Songs/AKShopViewController.swift` `AKShopViewController` | `android/app/src/main/java/com/festivalscoretracker/android/core/shop/ShopSort.kt` `ShopOfferSort` (`ShopSortChoice`, `ShopDurations`); `android/app/src/main/java/com/festivalscoretracker/android/ui/shop/ShopSortSheet.kt` `ShopSortSheet` | `windows/Festival.Core/Data/ShopModels.cs` `ShopOfferSort` (`Modes`, `Sort`, `DurationPause`); `windows/Festival.Core/ViewModels/ShopViewModel.cs` `ShopViewModel` (`SortDraft`, `SortPaused`); `ShopPage.xaml` Sort `DropDownButton` | `pages/shop/shopSort.ts` `sortShopSongs`, `enrichShopSongs`; `pages/shop/modals/ShopSortModal.tsx` `ShopSortModal` |

Apple consumers: Songs (`fst.songs.sort.*`, saved in `fst.songs.sortMode` / `fst.songs.sortAscending`) and Item Shop (`fst.shop.sort.*`, saved in `fst.shop.sortMode` / `fst.shop.sortAscending`) use `UKSongsSortSheetController` on iPhone/iPad and `AKSongsSortController` in the Mac toolbar popover. UIKit First Run's Songs and Player History lessons share `UKFirstRunSortDemo`, which recomposes the same `UKRadioRow` (`.compact`) and `UKSortDirectionControl` primitives with no sheet chrome, scaling or production persistence. The Leaderboards experimental-rank lesson also reuses that compact `UKRadioRow` for single selection, while keeping its local-only metric data and [experimental-ranks](experimental-ranks.md) gate separate from catalogue sorting. The Shop's paused Duration notice is `fst.shop.sort-paused`.

Tests: `apple/Tests/FestivalCoreTests/ShopOfferSortTests.swift` `shopSortOffersTheFourCatalogueModesInSongsOrder` covers comparator parity, ties, missing values and publication matching. `apple/Tests/FestivalUITests/ShopSortRenderTests.swift` `shopSortOrdersListAndGrid` uses the native Mac Shop menu and popover, all four modes, list and grid geometry and accents, saved direction on a new controller, and Reset. `shopSortChoiceDescribesPausedDuration` checks paused copy. iPhone `ShopJourneyTests/testShopSortReordersOffersAndPersists` covers sheet modes, order, relaunch, Reset and the accessibility audit. Do not count host evidence as an iPhone journey.

Android consumers: Songs `SortSheet` (`fst.songs.sort.*`), Item Shop `ShopSortSheet` (`fst.shop.sort.*`, saved in `fst.shop.sort` / `fst.shop.sortAscending`), and the first-run Songs sort demo (`SongsSortDemo`, `fst.first-run.demo.sort.*`). Tests: `core/shop/ShopSortTest` (modes, directions, ties, missing values, decoding, Duration pauses), `presentation/songs/SongDetailAndShopTest` (view model), Robolectric `ui/shop/ShopSortUiTest`, connected `shop/ShopSortDeviceJourneyTest` (sheet → Duration descending → grid and list order → relaunch on the same settings → Reset; ATF and reading order; `--posture half` for the hinge split).

Windows consumers: Songs `SortButton` flyout (`fst.songs.sort.*`, saved `songSort`/`songSortAscending`) and Item Shop `SortButton` flyout (`fst.shop.sort.*`, saved `shopSort`/`shopSortAscending`, kept by Reset App Settings and player deselect), both a `SongSortForm`; gold and contrast-theme marking via `AppliedButtonState`, the applied sort as `AutomationProperties.HelpText`. Tests: Core `ShopModelTests.OfferSort_*` (modes, directions, ties, missing values, Duration pause), `Settings_ShopSortPersistsSanitizesAndSurvivesResets`, `ShopViewModelTests.Sort_*` (live apply, both layouts, relaunch, Reset, Duration pause on a failed or older catalogue), `ShopMarkupTests` (shared form, header order, notices); UIA `songs_journey.py --only shop-sort-states`, `kb-shop-sort`, `narr-shop`, `hit-shop`/`press-shop`, `a11y.json` `shop-sort`. Notes: [songs-sort/windows.md](../controls/songs-sort/windows.md#item-shop-issue-379).

Web consumers: Songs `SortModal` and Item Shop `ShopSortModal` (saved in `localStorage` `fst:shopSort`), merged in SFenton/FortniteFestivalLeaderboardScraper#175.

**Not this pattern:** the Score History **Sort Scores** sheet (`fst.history.sort.*`, Android `ScoreSortControls`, issue #380) sorts a player's scores, not catalogue songs; its segmented direction row is its own control. Rivalry's "Sort By" combo box (`fst.rivalry.sort`) orders rival songs by score gap and is not a catalogue sort.

## Decision: Item Shop sorts on native and web (#379)

**Question.** Owner (#379, split from #357): "Item Shop should have sorts by Title, Artist, Year, Duration, same as song list (multi-plat and web?)". Should the sorts ship on the web as well as the native apps?

| Option | What you'd see | Guidance (strength) | Web / pattern precedent | Trade-offs |
|---|---|---|---|---|
| A | Native Item Shop gets the Sort control; the web Shop keeps title order | Material 3 Bottom Sheet: "Modal (blocks interaction, has scrim)" (should: the Songs sheet); Radio Button: "Group radios in a container with `role="radiogroup"`" (should); Buttons: "Minimum touch target 48x48dp" (must). Fluent (winui-design): "contextual action → `Flyout`" and `RadioButtons` for "a small set of mutually exclusive options" (should); targeting "a minimum target size of 40x40 epx" (should). HIG: none decides scope | The web Shop sorted by title only before #379; the Shop Filter (#19/#376) shipped natively first | The natives diverge from the web, the product source of truth |
| B | The same four sorts with direction on every native app **and** the web Shop, each through its Songs Sort control | Same as A on native; the web reuses its Songs `SortModal` | Web Songs `SortModal` already offers Title/Artist/Year/Duration with direction; the Shop becomes its second consumer | One more web change, in the web repo |

**Agent decision (#379, 2026-10-07; status updated 2026-10-08): option B; owner may override with `/choose A`.** The owner asked for the sorts "multi-plat and web" and "same as song list". No platform *must* separates the options (the guidance above governs how the control looks, which both options share), and there is no explicit owner choice, so the precedence rule "web behavior beats native copies" decides: shipping the sorts natively only would make the web the exception to its own Songs behavior. Each platform reuses its Songs Sort control and comparator (R1, R2), so there is no new UI to learn; on Apple HIG has no rule on scope and governs only the control (a sheet on iPhone and iPad, a popover on the Mac). Delivered: web SFenton/FortniteFestivalLeaderboardScraper#175 and Android #424 and Windows #428 (merged), Apple #431 (`report/379`).

## Known debt

| Debt | Breaks | Plan |
|---|---|---|
| Web Item Shop sort not cited in `contracts/patterns.json` | Guard coverage only | The web sort is on web `master` (SFenton/FortniteFestivalLeaderboardScraper#175), but the local web checkouts `pattern_guard` reads predate it, so it cannot resolve `pages/shop/shopSort.ts` yet; cite `sortShopSongs` and `ShopSortModal` once a checkout has it |

## Guards (`tools/pattern_guard.py`)

- `catalogue-sort/android-copied-direction-rows`
- `catalogue-sort/windows-forked-sort-form`
