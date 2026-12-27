# Profile selection — iPhone notes

> **What:** the SwiftUI selection sheet and session as built, decisions and open gaps. **Read when:** changing `Features/Profile` or `FestivalSession` identity (Lane P). Spec: [spec.md](spec.md). Player-profile page: [player-profile/ios.md](../../pages/player-profile/ios.md).

## Cold-start persistence bug — fixed

**Symptom (operator, 2026-09-27):** the selected profile did not reliably stay selected across closing/reopening the app or a cold start.

**Root cause:** `FestivalSession.refreshSelectedPlayer()` — the call every relaunch makes to reload an already-persisted identity's scores — compared `payload.publicationId` against `self.publicationId`:

```swift
guard payload.publicationId == publicationId else {
    throw FestivalAPIError.invalidPublication
}
```

but `self.publicationId` had already been advanced, moments earlier in the same call, to `payload.observedPublicationId` by `profile(accountId:)`'s own `observe(publicationId:)` call. So the guard was really comparing the response's own two fields to each other: `payload.publicationId == payload.observedPublicationId`. `payload.publicationId` is the header-verified `X-FST-Publication-Id` (nil when the response is headerless — a real, documented state per [spec.md](spec.md), e.g. before edge pinning is enabled for that read), while `observedPublicationId` is always a concrete generation number. A headerless-but-otherwise-current response therefore **always** failed this tautology, permanently downgrading a valid restored selection to `.failed` on the very next launch, even though nothing was actually stale — the identity itself (`selectedPlayer`) survived (`FestivalSession.init` already decodes and validates it from `UserDefaults` correctly), but its scores could never successfully reload, so the profile looked lost.

**Fix:** removed the redundant check. `observe(publicationId:)` (already called by `profile(accountId:)`) still rejects a regressed generation and resets state on an actual rollover, and `hasCurrentPlayerScores(forCatalogue:)` independently gates whether these scores may be shown against a specific Songs generation (via `SongRelatedPublicationPolicy`, which only ever compares generation counters, never the nullable header-verified field) — so dropping the tautological guard does not weaken either safeguard. `selectPlayer()` (the initial, explicit selection) is untouched and still requires a header-verified `payload.publicationId` match before promoting a viewed player, per spec.

**Regression coverage:** `ProfileSelectionSessionTests.relaunchReloadSurvivesAHeaderlessButOtherwiseCurrentProfileRead` selects a player, constructs a second `FestivalSession` from the same storage (simulating a cold restart), forces the next `/api/player/...` fixture response to omit its publication header while `/api/publication` stays pinned, and asserts `refreshSelectedPlayer()` still reaches `.available` with the correct scores rather than `.failed`. All 9 existing `ProfileSelectionSessionTests` cases (switch/deselect, 403, 202, generation rollover, late-read races) still pass unchanged.

## Debug profile is in-memory only — fixed

**Symptom (operator, 2026-09-27):** lanes share one simulator; `FST_DEBUG_PROFILE=<accountId>:<displayName>` was clobbering whatever real profile another lane's own launch had actually persisted.

**Root cause:** `DebugLaunchRoute.applyProfile(to:)` wrote the debug identity straight into `UserDefaults.standard` (`defaults.set(data, forKey: SelectedPlayerIdentity.storageKey)`) before `FestivalSession` was constructed, so `FestivalSession.init` loaded it exactly like a real persisted selection — a launch meant only for screenshotting overwrote the one shared `UserDefaults.standard` domain every other lane's debug (and real) launches also read from.

**Fix:** `FestivalSession.init` gained an additive `debugSelectedPlayer: SelectedPlayerIdentity?` parameter that seeds `selectedPlayer`/`playerLoadState` directly, entirely bypassing `selectionStorage`. `DebugLaunchRoute.applyProfile(to:)` was replaced with `debugSelectedPlayer()`, which only *builds* a validated `SelectedPlayerIdentity` (via `PlayerSearchResult` + `SelectedPlayerIdentity.init(searchResult:)`) and never touches any `UserDefaults` domain. `FestivalRootView.init()` passes the built identity straight into the new session parameter instead of writing it to `.standard` first. `FST_UI_TEST_CLEAR_PROFILE=1`'s existing real-storage cleanup is untouched — it still runs, but is now irrelevant to a debug-profile launch since nothing debug-related is stored anymore. `FST_DEBUG_ANONYMOUS=1` is unaffected (still only nils out `selectionStorage`, independent of this).

**Regression coverage:** `ShellNavigationPolicyTests.debugProfileSelectsInMemoryWithoutTouchingUserDefaults` builds the debug identity, asserts a fresh `UserDefaults` suite never receives it, constructs a `FestivalSession(debugSelectedPlayer:)` from that same suite and confirms `session.selectedPlayer` is set while the suite is still untouched afterward. Verified live: `FST_DEBUG_PROFILE=195e93ef108143b2975ee46662d4d0e1:SFentonX --tab statistics` renders the selected (Deselect) state correctly with no write side effect.

## Player profile page

`AppRoute.player`/`.playerBands` are implemented (see [player-profile/ios.md](../../pages/player-profile/ios.md)); the sheet's search results and its "View Profile" action now dismiss the sheet and push the real route onto the presenting tab (see "Sheet redesign" below — this supersedes that section's earlier in-sheet-push decision).

## Sheet redesign (native, dark glass)

Per `.agents/design/apple/liquid-glass.md`'s "sections inside sheets" rule (native `Form` + `FestivalSectionHeader` + tinted `listRowBackground`, never a nested glass card):

- **Superseded 2026-09-28 (Lane AP2, operator):** no "Selected Profile"/"Public Profile" container (the web modal has none; the selected player is reached from the header profile button and deselected on their own page). iOS uses the system `.searchable` field in the navigation-bar drawer (no custom purple fill) with `searchPresentationToolbarBehavior(.avoidHidingContent)`, so the "Profiles" title and Close stay while searching (`ProfileJourneyTests.testSearchFocusKeepsTitleAndCloseInProfileSheet`). UI tests find it by prompt (`searchFields` where `placeholderValue == "Search players or bands"` on All, issue #600). The scope bar, hint, results and empty state are global search's (see [Profile search scopes](#profile-search-scopes-issue-600)). macOS uses the shared `GlobalSearchField` (`fst.profile.search`) for the off-window hosted tests. The bullets below describe the previous design.
- White Title Case section headers: "Selected Profile", "Find a Profile" (was grey system uppercase).
- Segmented Players/Bands scope kept as a real `Picker(.segmented)` (an `NSSegmentedControl` under the existing macOS `NSHostingView` render tests) rather than switched to `.searchScopes`, to keep those tests introspecting a real control.
- Search field: a styled pill (leading magnifying glass, rounded capsule, trailing clear button) whose placeholder switches "Find Player" / "Find Band" with the scope. **Not** a literal `.searchable` — that field is system-placed chrome the existing off-window `NSHostingView` snapshot tests (`ProfileSelectionSheetRenderTests.swift`) cannot reliably introspect; the styled `TextField` matches `.searchable`'s shape while staying a directly hosted, testable control. Documented in `ProfileSelectionSheet`'s own doc comment for whoever revisits this.
- Bands scope now keeps the search field visible (disabled) with an honest gating explanation below it, instead of hiding the field outright — matches the requirement that the prompt itself says "Find Band". Updated `profileBandScopeKeepsUnsafeSearchBlocked` to assert `isEnabled` toggles rather than the field disappearing.
- The "Enter at least two characters…" hint now centers in the remaining sheet space (`containerRelativeFrame(.vertical) { length, _ in max(length * 0.55, 180) }`) instead of sitting as a small inline row.
- **Navigation choice — dismiss-then-push (updated 2026-09-28):** a result row and the selected-profile summary's "View Profile" now call a shared `openPlayer(accountId:displayName:)` that calls `dismiss()` then a passed-in `openRoute(route)` closure. The sheet no longer owns any navigation state: `@State private var path`/`.navigationDestination(for: AppRoute.self)` were removed, and its `NavigationStack` only supplies the "Profiles" title and Close button. An earlier draft pushed `AppRoute.player` inside the sheet's own `NavigationStack` instead (simpler, no cross-file seam) but was the wrong UX: the pushed screen's Select/Switch/Deselect actions change app-wide state, and doing that one level inside a still-presented sheet reads as "still searching," with an extra manual dismiss afterward.
- **A custom `@Entry` environment action does not reach this sheet's content (found 2026-09-28) — plain closure parameter instead.** The first attempt added `OpenRouteAction`/`EnvironmentValues.openRoute` in `FestivalRootView.swift`, set via `.environment(\.openRoute, …)` on the same view chain as the working `\.openProfile`/`\.openDrawer`, and read via `@Environment(\.openRoute)` inside `ProfileSelectionSheet`. It silently never fired: `tools/ios_sim.py drive` proved this by swapping the handler body for `drawerPresented = true` (a `FestivalRootView` `@State` with a visible, already-proven side effect) and separately by reading the pre-existing `\.openDrawer` the same way from inside this sheet — **neither ever ran**, confirmed by both screenshots and `tree:` dumps showing no drawer content after the tap, across several fresh (`--rebuild`) driver builds. `\.openProfile`/`\.openDrawer` are read correctly everywhere else in the app (ordinary pushed/tab-root screens), so the failure is specific to reading a custom environment value from *inside* `.sheet(isPresented:)`-presented content in this SwiftUI setup, not to `openRoute` itself or to anything sheet-adjacent like `festivalSheet()` (ruled out by inspection — it only sets presentation styling). The fix: `ProfileSelectionSheet` now takes `openRoute: (AppRoute) -> Void = { _ in }` as a plain stored/init property, and `FestivalRootView`'s `.sheet` content closure passes `{ route in paths[selected, default: []].append(route) }` directly — ordinary Swift closure capture, the same mechanism `FestivalDrawer`'s already-working `onIntent: handleDrawer` uses, with no environment involved. Verified live via `tools/ios_sim.py drive`: the sheet's `fst.profile.view-selected` button now reliably dismisses and lands on the pushed player screen (Quick Links, global rank, avatar all visible). **Worth flagging to other lanes:** if a future sheet needs to read a value the presenter injected via `.environment()`, prefer a direct init parameter over an environment key until this is understood — it may be a broader SwiftUI/OS quirk in this project's toolchain, not unique to this one case.

Screenshots: `/tmp/laneP/sheet-anon.png` (`FST_DEBUG_SHEET=profile`) shows the redesigned sheet with a real selected identity, segmented scope, styled search pill and centered hint in one shot.

## Profile search scopes (issue #600)

**Owner (2026-10-07):** "Profile search should be All, Players, Bands, similar to global search." The sheet used its own Players/Bands picker, searched players only and showed a gate message in Bands.

**Now:** `ProfileSelectionSheet` hosts global search's own state and results: `GlobalSearchModel(targets: .profiles)` and `GlobalSearchResults` ([search-scopes](../../patterns/search-scopes.md), no parallel implementation). The scope bar is `GlobalSearchTargets.profiles.scopes` = All · Players · Bands and starts on All. Players and bands are searched together in parallel (`/api/account/search`, `/api/bands/search`); the scope only filters what shows, without another read. All titles Players then Bands; a section with no results hides, and both empty show the centred "No Results Found" state (`fst.profile.hint`). There is no Retry; the keyboard Search key re-runs a failed or empty search (#299). A player opens their profile (the selected player opens Statistics) and a band opens its band page, as global search does. Bands can't be selected as the profile yet.

- Prompts: All "Search players or bands" (web `PROFILE_SEARCH_CONFIG`), Players "Search players", Bands "Search bands". The hint reads "Enter at least two characters to search for players or bands."
- Identifiers keep the `fst.profile.*` namespace through `GlobalSearchIdentifiers(.profiles)`: `fst.profile.scope`, `.hint`, `.section.players|bands`, `.result.<accountId>` (players), `.result.band`, `.players-error`, `.bands-error`, `.search`/`.clear` (macOS field). The old `fst.profile.bands-unavailable`, `search-error`, `search-empty` and `search-retry` are gone.
- HIG Search fields (`apple-hig/references/hig/search-fields.md`): "Use scope bars before or after a search for defined categories, starting broad and letting people narrow" (should). `searching.md`: "Show current scope with descriptive placeholder, scope bar, or title" (should). `segmented-controls.md`: "Label with nouns or noun phrases in title-style capitalization" (should). The bar stays a real `Picker(.segmented)` (an `NSSegmentedControl` on macOS) rather than `.searchScopes`, matching global search.
- Find Rival is not part of this: the web's rival search is players-only, so `FindRivalSheet` keeps its own player search.
- Tests: Core `GlobalSearchTests` (`profileTargets*`); hosted `ProfileSelectionSheetRenderTests` (`profileScopeBarStartsOnAllAndNarrowsWithoutRefetching`, `profileSheetPaintsEmptySearchSeparatelyFromAccessDenied`, `profileSheetExposesNativeSearchField`); XCUITest `ProfileSearchScopeJourneyTests` (All → Bands → Players, band opens its page, accessibility audit) and `FestivalMobileUITests.testProfileSearchAccessDeniedAndEmptyStayDistinct` (Players scope: 403 reads "Players unavailable", empty reads "No Players Found", no Retry).

**iPhone Duo field at the bottom, no X beside the field (owner, 2026-12-27).** In every Duo pose
the sheet shows the shared `UKBottomSearchField` at its bottom
(`GlobalSearchFieldPlacement.resolve(pose:asTab:inSheet:)`), and it rises above the keyboard like
Songs' and Search's. `sitsInSheet` measures the row from the sheet's own bottom edge, never the
covered rail or tab bar, because a sheet can end above the window's bottom. The scope bar stays
at the top in the same column as the field, including the folded rail edge where the safe area
supplies the gutter. The hint, spinner and empty state centre above the field through
`UKReloadGate` ([load-transition](../../patterns/load-transition.md) R15), and results fade under
it through `UKScrollEdge` ([scroll-edge](../../patterns/scroll-edge.md) R1). iPhone and iPad keep
the system field under the title, without its Cancel X: the sheet's Close is the only one.
[HIG Search fields](https://developer.apple.com/design/human-interface-guidelines/search-fields):
"Place search at the bottom if there's room" (should). Tests: `BottomSearchFieldPlacementTests`,
hosted `UKSearchSpinnerRegionTests.profilesSheetShowsBottomField`, XCUITest
`ProfileJourneyTests.testSearchFocusKeepsTitleAndCloseInProfileSheet` and, with a real hinge,
`testProfileSearchFieldStaysAtSheetBottomAcrossPhysicalDuoPoses`.
At accessibility text sizes result cells lay out at their width before they are fitted, so a
band card keeps every wrapped line (`bandResultWrapsWithoutLosingText`).

UIKit presents Profiles through `UKSheet`, so the native inline title, Close
and accessibility appearance use the shared modal shell. The system search
field keeps the title and Close while focused ([HIG Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets)).
UIKit opens a result on the presenting tab without a push animation, then uses
the native sheet dismissal to reveal it. On a viewed profile, the pinned
Select/Switch action precedes the app's horizontal account group rather than replacing it
([navigation chrome R28](../../patterns/page-tools-and-nav-chrome.md), Apple
[HIG Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars):
trailing controls are for important, always-available actions).
`NavButtonHitRegionJourneyTests.testViewedPlayerSwitchKeepsAccountGroupInTheHeader`
checks the order, labels and confirmation on the horizontal bar.
On the Duo rail the prominent action follows native Back or Close rather than
competing with the account items for a trailing slot (HIG Designing for iPhone
Duo: put Back/Close first, followed by prominent actions).
On portrait iPhone and folded Duo, Switch uses a native action sheet anchored
to the page, not to the toolbar button. UIKit uses the horizontal safe-area
midpoint so the folded rail stays clear. Cancel leaves any statistics link
unfollowed; only a successful confirmed switch can open it. This keeps the
SwiftUI page-level confirmation's placement and follows Apple
[HIG Action sheets](https://developer.apple.com/design/human-interface-guidelines/action-sheets)
(use the native action sheet for choices about an intentional action).
`PlayerIdentityRailJourneyTests` checks the drawn fill, confirmation placement,
and visible question above its destructive action. In Profiles, the native
search field's spoken name follows the visible scope prompt.

- Use the native action sheet for identity confirmations. In portrait on iPhone and on folded Duo, drawer Deselect attaches to the bottom of the presenting surface, while Profile Switch follows the horizontal header or folded rail placement. The shared anchor is documented in [modal-shell](../../patterns/modal-shell.md#canonical-implementation).

## Implemented (carried over)

- `FestivalSession` persists only a validated player ID + display name; corrupt stored identity is removed with a visible error. The score index records its observed publication; `hasCurrentPlayerScores(forCatalogue:)` reuses `SongRelatedPublicationPolicy`, so retained older Songs rows show an accessible **paused** state (`fst.songs.profile-paused`, `fst.songs.profile-paused-row.*`).
- Selected Songs disclosure offers manual Retry for 202 and errors, clearing old score bytes first.
- Profile avatar top-right on every tab root via `festivalRootChrome`; in-page "Choose Profile" buttons present the sheet through `@Environment(\.openProfile)`, never your own sheet. The avatar itself calls `@Environment(\.profileButtonAction)` (see below).

## Profile button routes to the selected player (issue #290)

**Symptom (2026-10-04):** with a player selected, the top-bar avatar reopened the Profiles search sheet instead of showing that player. **Cause:** every `RootProfileButton` call site (`FestivalRootTrailingItems`, `PageTrailingItems`, the macOS toolbar) called `openProfile`, which always presents the sheet. **Fix:** `ProfileButtonAction.resolve` (`App/Shell/ProfileButtonAction.swift`, mirroring the web's `getProfileClickDestination`): anonymous opens the sheet; with a player it selects the Statistics tab/sidebar row where visible (iPad sidebar, regular widths), otherwise pushes `.statistics` on the current stack like the drawer (iPhone and iPhone Duo, where Statistics left the compact tabs), and does nothing when Statistics or that player's own page is already on top. From the Search tab it leaves Search first. The root installs it as `\.profileButtonAction` (`ProfileButtonHandler`, equal per Statistics visibility so a size-class change reaches every reader). VoiceOver hint: "Opens your statistics" / "Opens profile selection". Profile search with a selection stays reachable from the Search tab (and macOS/iPad ⇧⌘P "Switch Profile…"). HIG: buttons.md "Toolbar buttons suit navigation to related areas or contextual actions"; modality.md "Use modality only when it helps people focus or make choices"; design-principles.md "Keep visual and interaction behavior consistent so people … can predict new interactions" (the drawer and sidebar names already open the profile). Tests: `ProfileButtonActionTests`, `ProfileJourneyTests.testProfileButtonOpensSelectedPlayerInsteadOfSearch` (the reported steps), `NavButtonHitRegionJourneyTests.testHeaderButtonsAcceptNearMisses`.
- Provisional 16 MB post-transport body cap for player responses — measure real p99 payload size and decode latency before certifying large profiles.

## Gotchas

- **Wrong-account push (fixed 2026-09-28):** search results used to share one `Form` row (a `LazyVStack`), and on iOS one tap fired every result's Button, so the *last* result's profile landed on top. Results now render through `PlayerSearchResultRows`, one row each. The rule is in [architecture.md](../../platforms/apple/architecture.md#list-rows-hold-one-action), and `ProfileJourneyTests` guards it on-device.

- `FST_UI_TEST_CLEAR_PROFILE=1` (set by the shared XCUITest launcher) resets only this app's identity; the cold-restore test removes it for its second launch. A failed profile test must not leak identity into anonymous tests.
- `FST_DEBUG_PROFILE=<accountId>:<displayName>` (`FestivalRootView.DebugLaunchRoute`) selects a player **in memory only** before the session loads — the tool of record for screenshotting a selected state; prefer it over hand-writing `UserDefaults`. It never persists (see "Debug profile is in-memory only" above), so it is safe to run alongside other lanes' launches on the shared simulator.

## Open (iPhone)

Live account search re-probe, band selection (not built; band search is allowed since #320 and the sheet's All and Bands scopes list bands that open their band page, issue #600), guarded-tab focus restoration, hosted/XCUITest coverage for the player-profile page and the redesigned sheet (Wave 1 is unit + visual smoke only, per `PROGRESS.md` §3). The root cause of custom `@Entry` environment values not reaching `.sheet` content (see above) was found empirically, not diagnosed to a specific SwiftUI mechanism — worth a real investigation (minimal repro, SDK version check) before any other lane relies on the same pattern.
