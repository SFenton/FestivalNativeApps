# Page preferences

> **What:** saving and restoring the choices a player makes on a page (filters, sorts, grouping, view mode, Rank By, the Songs instrument filter): one typed registry per platform, loaded with the launch settings, written on apply, with declared reset policies. **Read when:** adding, changing or removing any user-picked filter, sort, view mode or metric on any page, touching launch settings loading, Reset App Settings, profile deselect, or UI-test launch resets.

Status: **current**, 2026-12-07. Provenance: owner request (2026-12-07): "Song filters/sorts …, suggestions filters, and anywhere else in the app we allow filters and sorts … persisted across launches … loaded as part of launch like other settings are … architect this for minimal changes required in the future if we need to alter multiple surfaces." Related: [catalogue-sort](catalogue-sort.md) R5, [experimental-ranks](experimental-ranks.md), [invalid-scores](invalid-scores.md).

## Intent

A player who picks a filter, sort or metric expects it to still be there after the app relaunches, as it is on the web. Each platform declares every such choice **once**, in one registry, so a new page or a changed default touches one entry rather than every reader, reset path and test helper.

## Web source (behavior reference)

| Web | Behavior |
|---|---|
| `FortniteFestivalWeb/src/utils/songSettings.ts` (`loadSongSettings`, `normalizeSongSettings`, `resetSongSettingsForDeselect`) | `localStorage` `fst:songSettings`: Songs sort, direction, filters **and instrument**; a chart sort without an instrument normalizes to Title. |
| `FortniteFestivalWeb/src/state/selectedProfile.ts` (`shouldResetSongSettingsForProfileChange`) | Deselect or player↔band switch resets the Songs filters and instrument. |
| `FortniteFestivalWeb/src/pages/suggestions/suggestionsHelpers.ts` | `fst-suggestions-filter` `{version: 1, data}`; malformed reads as defaults. |
| `FortniteFestivalWeb/src/pages/shop/shopSort.ts`, `pages/shop/ShopPage.tsx` | `fst:shopSort`, `fst:shopView`. |
| `FortniteFestivalWeb/src/utils/leaderboardSettings.ts` | `fst:leaderboardSettings` `{rankBy}`, shared by Leaderboards, Full Rankings and Band Rankings; a URL `rankBy` wins for that visit. |

## Rules

- **R1. Every user-picked choice is a page preference.** A filter, sort and direction, grouping, view mode, Rank By/metric or instrument filter that a player picks on a page is saved and restored across launches. Free-text search, scroll position, expanded/collapsed state, navigation tabs, chart hover/selection and first-run demo state are **not** page preferences. Owner request (2026-12-07): this includes choices the web keeps in memory only (Score History sort, Rivals Rank By, Band Rank By).
- **R2. One registry per platform.** Each preference is declared once in the platform registry (*Canonical implementation*) with its storage key, default, codec, sanitizer and reset policy (R6). Pages, launch priming, Reset App Settings, profile reset and UI-test resets read the registry; no page reads or writes a raw key or keeps a parallel store. Keys are stable: an existing key keeps its name and format (legacy keys stay readable for migration).
- **R3. Loaded with the launch settings.** Page preferences are read in the same launch step as the other app settings, and each page's first frame shows the saved value; no default-then-saved flash and no page-mount-only load. Apple: `UserDefaults`, read synchronously before the first window. Android: the launch settings snapshot from the shared DataStore. Windows: `AppSettings` loaded by `FestivalSession` in `App.OnLaunched`.
- **R4. Saved on apply.** A choice is written when it applies (live sorts on pick; sheet filters on Apply/Close), under its page's own key ([catalogue-sort](catalogue-sort.md) R5). A value supplied by a route or deep link wins for that visit and is **not** written; picking a value on that page writes it.
- **R5. Sanitized on read, never trusted.** Unknown enum values, removed modes and out-of-range numbers read as the default. A saved instrument that Settings hides reads as no instrument (a live hide shows the existing "… was hidden" notice). A chart or player sort without the inputs it needs normalizes to Title ascending as on the web. Experimental-rank gating coerces the **shown** metric only and keeps the saved request ([experimental-ranks](experimental-ranks.md)). Corrupt Songs filters keep their existing blocking state until Reset (AGENTS.md invariant).
- **R6. Declared reset policies.** Each entry declares whether it is reset by (a) **profile change**, the web's deselect / player↔band switch: the Songs General and player filters and the Songs instrument, plus a chart/player sort reverting to Title; and (b) **Reset App Settings**: only the entries that already reset there (Suggestions filter on Apple), so existing behavior is kept. Everything else survives both. UI-test launch resets clear the whole registry through one switch, so a test that picks a filter cannot leak into the next launch.
- **R7. Shared Rank By where the web shares it.** Leaderboards, Full Rankings and Band Rankings read and write the one Leaderboards Rank By. Rivals Rank By and a band's own Rank By (Band detail) are separate entries.

## Registry entries

| Page | Entry | Apple key | Android key | Windows `AppSettings` | Reset policy |
|---|---|---|---|---|---|
| Songs | Sort + direction | `fst.songs.sortMode`, `fst.songs.sortAscending` | `fst.songs.sort`, `fst.songs.sortAscending` | `songSort`, `songSortAscending` | profile change → Title if chart/player sort |
| Songs | General filter | `fst.songs.generalFilters` (migrates `fst.songs.filterInShop`, `fst.songs.filterLeavingTomorrow`) | `fst.songs.filters` | `songGeneralFilter`, `songShopFilter` | profile change |
| Songs | Player score/FC filter | `fst.songs.playerScoreFilters` | `fst.songs.playerScoreFilters` | `songPlayerScoreFilter` | profile change |
| Songs | Instrument filter | `fst.songs.instrument` (new) | in `fst.songs.filters` | `songFilter` | profile change |
| Item Shop | Sort + direction | `fst.shop.sortMode`, `fst.shop.sortAscending` | `fst.shop.sort`, `fst.shop.sortAscending` | `shopSort`, `shopSortAscending` | kept |
| Item Shop | Offer filter | `fst.shop.offerFilter` (migrates `fst.shop.filterNew`, `filterAvailable`, `filterLeavingTomorrow`) | `fst.shop.offerFilter` (new) | `shopOfferFilter` (new) | kept |
| Item Shop | Grid/List | `fst.shop.viewMode` | `fst.shop.viewMode` | `shopViewMode` | kept |
| Suggestions | Filter | `fst.suggestions.filter` | `fst.suggestions.filter` | `suggestionFilter` (new; migrates `suggestions-filter.json`) | Apple: Reset App Settings; else kept |
| Leaderboards, Full Rankings, Band Rankings | Rank By | `fst.leaderboards.rankBy` | `fst.leaderboards.rankBy` | `leaderboardRankBy` | kept |
| Rivals | Rank By | `fst.rivals.rankBy` (new) | `fst.rivals.rankBy` (new) | `rivalsRankBy` (new) | kept |
| Band detail | Rank By | `fst.bandDetail.rankBy` (new) | `fst.bandDetail.rankBy` (new) | `bandDetailRankBy` (new) | kept |
| Score History | Sort + direction | `fst.history.sortMode`, `fst.history.sortAscending` (new) | `fst.history.sort`, `fst.history.sortAscending` (new) | `historySort`, `historySortAscending` (new) | kept |
| Rivalry | Sort | (no picker) | `fst.rivalry.sort` (new) | `rivalrySort` (new) | kept |
| Songs | Metadata order | (Settings-owned) | `fst.songs.metadataOrder` | (Settings-owned) | kept |

## Canonical implementation

| Platform | Registry and store |
|---|---|
| Apple | `apple/Sources/FestivalCore/PagePreferences.swift`: `PagePreference` (typed descriptor), `PagePreferences` (the entries), `PagePreferenceStore` (`UserDefaults`-backed load/save/reset, profile and UI-test resets). |
| Android | `android/app/src/main/java/com/festivalscoretracker/android/core/settings/PagePreferences.kt`: `PagePreference`, `PagePreferences`; `android/app/src/main/java/com/festivalscoretracker/android/data/PagePreferencesStore.kt`: `PagePreferencesStore` on the shared DataStore, keys also declared in `SettingsRegistry`. |
| Windows | `windows/Festival.Core/Domain/PagePreferences.cs`: `PagePreferenceRegistry` (entries, sanitizers and reset policies over `AppSettings` properties); persisted by `JsonFileSettingsStore`, loaded by `FestivalSession`. |

Not page preferences (R1 sweep, 2026-12-07): Rivals tabs, Global Search query and scope, chart and navigation tabs, paging and jump, the Full/Band/Song-Band board instrument and band-size pickers and Player Bands grouping (route/entity dimensions: the route value wins), Paths instrument/difficulty/view (the global default stays an app setting), Song Detail chart selection, rank/score history windows, scroll, expansion and modal drafts.

## Platform notes

- **Apple.** iOS resets (UI-test) and primes in `FestivalMobileAppDelegate` before `UKApp` builds its root; macOS does it in `MacAppModel`'s launch initializer, and `MacRootView` restores the Songs instrument before `SongsScreen` normalizes the sort (previously a saved chart sort reverted to Title on every launch). `FST_UI_TEST_RESET_PAGE_PREFERENCES=1` (in `FestivalLaunchResets`) clears the registry; the iOS and macOS UI-test launch helpers set it by default and accept `resetPagePreferences: false` for relaunch journeys. `SettingsRegistry.resetAll` calls `PagePreferenceStore.resetForAppSettings()`. SwiftUI screens read and write through `@AppStorage` with the registry's key constants (tests inject `.defaultAppStorage`); UIKit uses `PagePreferenceStore`. `AppRoute.bandRankings` has an optional `rankBy`: nil opens at the saved shared metric (`BandRankingMetric.initial(route:)`), so the Leaderboards Bands card no longer resets the board to Total Score.
- **Android.** `PagePreferencesStore` reads one bounded DataStore snapshot; `MainActivity` keeps the splash until it arrives or 750 ms elapse, then seeds `ShellViewModel` and each page's initial state. `FST_DEBUG_RESET_PAGE_PREFERENCES=1` clears the registry. Android selects players only, so the profile-change reset runs on player → none. Full Rankings with no `rankBy` route argument uses the saved shared metric.
- **Windows.** `JsonFileSettingsStore.Load()` migrates a sibling `suggestions-filter.json` into `suggestionFilter` once when the key is absent; the legacy file is then ignored. Suggestions reads and writes through `FestivalSession`; an open Suggestions filter rebuilds its switches only when it is stale (visible charts or the applied filter changed elsewhere), never for its own live save, which would drop keyboard focus (#715). An in-memory launch (`FST_DEBUG_PROFILE`, `--anonymous`) loads through `Load(launchOverlay)`, which applies the launch-only player **before** sanitization (R5: that player is the sort's input) and never saves it (#715). Notification and route Rank By values no longer write on navigation; only picker choices do.

## Known debt

None recorded.

## Guards

- `page-preferences/apple-raw-key`: no `@AppStorage("fst.<page>.…")` or `forKey: "fst.<page>.…"` outside `PagePreferences.swift`.
- `page-preferences/android-raw-key`: no `…PreferencesKey("fst.<page>.…")` outside `SettingsRegistry.kt` and `PagePreferences.kt`.
- `page-preferences/windows-legacy-suggestions-store`: only the settings migration constructs `JsonFileSuggestionFilterStore`.
