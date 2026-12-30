# Apple architecture

> **What:** how the shared Swift code is structured and the runtime invariants every Apple feature must keep. **Read when:** adding Apple code, a network read, a cache or a shared component. Folder ownership per lane: [PROGRESS.md §1](../../../PROGRESS.md).

## Layout

| Path | Contents |
|---|---|
| `apple/Sources/FestivalCore` | URLSession wire models, publication consistency (pin / 409 retry / 304 ETag), session cache, policies (`SongShopFilter`, `SongPlayerScoreFilter`, `SongInstrumentStatusPolicy`, …). New domains go in `FestivalAPI+<Domain>.swift` |
| `apple/Sources/FestivalDesign` | Generated `BrandTokens.swift` ([tokens](../../design/fluent.md)), `FestivalText` (text colour rule), branded controls (difficulty meter) |
| `apple/Sources/FestivalAppSupport` | Package-internal, renderer-free `AppRoute`, root sections and tab policy, Settings topics, Debug launch routing and the public client factory. Depends only on `FestivalCore`. |
| `apple/Sources/FestivalUI/{App,Features}` | `FestivalSession`, shared `PageMenuCommands`, and per-feature state, policies, loaders and SwiftUI views retained for native Mac. Extract shared logic from mixed files instead of moving a SwiftUI view into UIKit. |
| `apple/Sources/FestivalUI/{Background,Common,Design}` | Shared metrics, surface and content policies, and native SwiftUI components for the Mac renderer. |
| `apple/Sources/FestivalUI/UIKit` | Primary iPhone, iPad and Duo renderer. Owns the root and route-to-controller map (`UKRouteDestination`), Fenton split/push containment, and UIKit feature and control adapters. No SwiftUI hosts or imports. |
| `apple/Sources/FestivalUI/Mac` | Native SwiftUI window, sidebar, menu and route assembly (`MacRouteDestination`). |
| `apple/Apps/{iOS,macOS}`, `apple/Apps/*UITests` | `FestivalMobile` UIKit application/scene delegates, `FestivalDesktop` native Mac scenes, and the platform journey bundles. |
| `apple/Tests/{FestivalCoreTests,FestivalDesignTests,FestivalUITests}` | SwiftPM tests; hosted snapshot helpers in `FestivalUITests` |

`FestivalUI` remains one target for the renderers and existing feature state. Each renderer
adapts the shared page commands to its own menu API; UIKit does not use SwiftUI focused
values. The app-support boundary does not depend on either renderer. Keep app identity,
preferences and the launch screen on the application target when changing a renderer.
Deployment targets: iOS 17, macOS 14.

Declare `UKSceneDelegate` in `FestivalMobile`'s scene manifest. Do not rely on
[`configurationForConnecting`](https://developer.apple.com/documentation/uikit/uiapplicationdelegate/application(_:configurationforconnecting:options:))
alone: it configures new scenes, but the same app identity can reconnect a window
from an older renderer after an update. At scene foreground, attach the same UIKit root
to a restored application scene only if it has neither the UIKit delegate nor a normal
window with a root controller. Keep this recovery in the app target; it must not reset
preferences or replace a working window.

Mac Catalyst can reuse the UIKit app and route factory in an opt-in XcodeGen overlay. It is
not the native `FestivalDesktop` product or a supported shipping destination. Put any future
Catalyst-specific chrome, commands and window policy at the UIKit app/shell boundary;
do not fork data or feature logic. A Catalyst build does not certify desktop behavior.

## Runtime invariants

- **Network:** keyless public HTTPS by default; fixture origin only by explicit Debug override ([build-and-run](build-and-run.md), [service safety](../service-safety.md)).
- **One request path:** every service GET goes through `FestivalAPI.send(_:)` (`FestivalAPI+Request.swift`): keyless guard (rejects `X-API-Key`, `x-fst-selected-*`, non-GET), 30 s timeout, cancellation checks, then `mapStatus` (2xx; 202 syncing only where the endpoint accepts it; 404; 503 → `publicReadFrozen`/`unavailable` with `Retry-After`). Pinned reads use `read(_:)` (`PublicEndpoint`); unpinned reads use `fetch`/`fetchJSON` (`OperationalEndpoint`, `RivalsEndpoint`). **Add endpoints via the [add-endpoint skill](../../skills/add-endpoint/SKILL.md); never create another `URLSession` or call `transport.send` directly.**
- **Errors:** screens store `ServiceIssue(error)` and render `ServiceStatusView` / `ServiceStatusInline` ([service-status](../../controls/service-status/ios.md)); they never switch on HTTP codes.
- **Online-only:** in-process caches for speed are fine; do not build offline/warm-cache disclosure UX. Existing publication guards (`SongShopPublicationPolicy`, `SongRelatedPublicationPolicy`) stay; new features should not add provenance machinery.
- **Publication joins:** Shop-derived state and the selected-player score index each record their observed publication; catalogue, related data and session must agree before decorating Songs rows. On mismatch show a readable paused state rather than hiding, reordering or badging older rows. An observed ID is not response-header proof.
- **Caches (process-only):** `SessionResponseCache` holds publication-bound ETag responses; typed-and-validated headerless snapshots are bounded (16 MB / 128 entries), never sent as conditional ETags, and cleared when another publication is observed. `ArtworkCache` = 32 MB evictable `NSCache` + strongly held 16 MB / 64-URL recent LRU (evictable-only lost visible Shop covers on route re-entry) + 24 MB decoded thumbnails; all cleared on a known publication change; never persisted to disk; never replace a failed image with success-shaped data. CHOpt PNGs: 32 MB / 16-entry LRU, 8 MB per response before caching.
- **Always-on Songs sync:** `SongsSyncStore` owns the single `Sync/Songs/v1/snapshot.json`; composition roots supply the durable root while bare/hosted `FestivalSession` values remain in memory. `SongsSyncEngine` is independent of artwork preferences and network gates, uses a 16 MiB/20 s/60 s Songs policy and applies digest/count-verified deltas. `catalogRevision` is the same-publication, in-place revision; `publicationRevision` remains the atomic generation boundary. Disk-only payloads set `isStale` and never observe a publication. The snapshot is read once, on the store's actor, not in its initializer (that runs on the main thread at launch). `FestivalSession.catalog(…)` and `observe(publicationId:)` await `SongsSyncEngine.waitForDiskSeed()` first: pages ask in the same turn that starts the read, so without it they miss the saved songs and wait for the sync, and an ID observed early would make the snapshot unusable. Disk rows stay adoptable while a publication is only staging. Clear All keeps `committedCatalog` visible and re-runs Songs immediately on any network. Time cold launches of a synced install with [`tools/cold_launch.py`](../../../tools/cold_launch.py) (`LaunchTimeline` marks).
- **Selected scores at launch:** `startSavedScoresRead()` reads the saved scores beside the songs snapshot. `acceptsSelected(…savedCatalogue:)` lets them join saved songs of the same publication even while a newer one is staging; the staged commit then replaces both. The last live scores of one player are kept in the offline store's `local:scores_*` meta rows, cleared with the Selected Profile Scores domain.
- **Offline store reads never wait for a commit:** `OfflineSQLiteGate` guards connection choice only. Disk writes run outside its lock (WAL), because every page's routing reads this store.
- **Cancellation:** check cancellation before any cache mutation and again inside the cache actor, so a cancelled older reply cannot overwrite a newer one or poison the next 304.
- **Accessibility settings:** the app may expose additive Reduce Motion / Contrast / Transparency / artwork-animation overrides; it never toggles VoiceOver.

### Per-entity screens

A screen showing one account, band or rival must reset its state when that entity changes. It must never draw, or accept a late response for, a different entity.

- **Key identity with the entity.** Apply `.id(entityId)` wherever the entity can change under a surviving view: `MacRouteDestination` does this for `.player`/`.playerBands` (the viewed account) and for `.allRivals`/`.rivalDetail`/`.rivalry` (the selected account). `StatisticsScreen` keys `PlayerProfileContent` by `selected.accountId`, and the Rivals/Compete hubs key their sections by `session.selectedPlayer?.accountId`. `.id` must be applied by the *parent*: inside a view's own `body` it resets only children, not that view's `@State`.
- **Include the id in `task(id:)`**, and in any late-response guard key (`PlayerBandsScreen.RequestKey` carries `accountId`). `task(id:)` alone is not enough: it reloads *after* the new id has already rendered once with the old state. That is why `PlayerProfilePhase.shown(for:)` also refuses to draw a payload whose `accountId` differs.
- **Selected-player reads** (`FestivalSession+Rivals`) resolve `session.selectedPlayer` at call time. Their views must therefore key on the selected account, not just on instrument/scope.
- **Never cache the entity in session-level singletons.** `FestivalSession` holds only the *selected* identity and its score index, never a "last viewed" profile.

### Reappearance keeps loaded content

SwiftUI restarts `.task(id:)` each time a view reappears in a `NavigationStack` (Back from a pushed page, a tab switch), even with an unchanged id. A load that starts with `state = .loading` therefore swaps loaded rows for a shorter spinner and re-fades them, shifting the page under the pop transition (#39: Compete › View Full Leaderboard › Back).

- Guard such loads with a remembered key: `ReappearanceLoadGate` (FestivalCore). Skip while `needsLoad(for:)` is false and call `markLoaded(_:)` only after a successful read, so a failure or cancellation retries on the next appearance.
- The key holds everything the read depends on. Every Rivals hub section that reads uses `RivalsSectionLoadKey<Scope>` (its scope, selected account and `session.publicationRevision`): Common (`[Instrument]`), Combo (token), each instrument's Song card (`Instrument`) and Leaderboard card (`TaskKey`: instrument and Rank By). Compete keys the whole page with `CompetePageLoadKey` (visible instruments, account, revision) in `CompeteHubModel`. A new section that reads on `.task(id:)` adds its own gate; #410 found Common, Combo and the Leaderboard tab still back at "Loading" after Back.
- Earlier inline variants: Leaderboards `loadedKey`, `PlayerProfileContent`/`InstrumentStatsCard`/`PlayerProfileCharts` `loadedKey`, Suggestions `handled*Revision`.
- Hosted macOS `NavigationStack`s keep the root appeared across a push. To test the cycle, take the host out of its window and back (`competeKeepsLoadedLeaderboardsWhenItReappears`). Hold the reads before the return so a reload stays on its spinner and fails deterministically (`CompeteReturnAccessibilityTests`, #410).

### List rows hold one action

Never put several default-style `Button`s or `NavigationLink`s in **one** `List`/`Form` row (e.g. a `LazyVStack` of results inside a single `Section` row). On iOS such a row makes the whole row the hit target and fires **every** control in it on one tap. This caused the 2026-09-28 wrong-account bug: tapping any profile search result pushed one `/player/:id` per result, leaving the *last* result's profile on top. Emit one row per action (`PlayerSearchResultRows` is a bare `ForEach`), or give intentionally side-by-side controls `.buttonStyle(.borderless)`/`.plain` (as `ProfileSelectionSheet.selectedProfileRow` does). macOS hosted tests cannot reproduce the iOS tap behavior, so `ProfileSearchResultRowsTests` pins the row structure via `_VariadicView`, and `ProfileJourneyTests` covers the tap on-device.

### Drops onto a List or Form (iOS 18+)

On iOS/iPadOS 18+ a SwiftUI `List`/`Form` is a `UICollectionView` whose own drop controller claims every drag over its rows and then cancels it, so `onDrop`/`dropDestination` on rows, sections or any ancestor never see the session (no highlight, no perform; Apple Developer Forums thread 758015). A `TextEditor` in a row declines images too. To accept drops on a form, wrap the collection view's public `dropDelegate`, take the content you accept and forward everything else to SwiftUI's delegate, as `FeedbackSheetDropInteraction` does (#373; same proxy shape as `SheetDismissAttemptObserver`). macOS `Form` is not a collection view: SwiftUI `onDrop` on rows and headers works there. Verify an iOS drop with a cross-app drive (`tile:` + `screenDrag:`, [simulator driver](../../workflow/simulator-driver.md)); a same-app XCUITest drag does not prove it.

## Shared components and conventions

| Use | Not | Why |
|---|---|---|
| `StarRating(stars:gold:style:)` (`Design/StarRating.swift`; web `star_white`/`star_gold` in `Resources/Stars.xcassets`; 6 → five gold; `.inline` 14 pt or `.mini` web `MiniStars` circles) | SF Symbol `star`/`star.fill` | Operator rule (2026-09-28): stars use the game's own artwork everywhere |
| `InstrumentSectionHeader(_:title:size:)` (`Features/Profile/InstrumentSectionHeader.swift`, web `InstrumentHeader` SM 36 pt / MD 48 pt) **above** the card it titles | Instrument icon + name inside a glass card | Operator rule (2026-09-28): instrument headers sit outside containers |
| `ServiceStatusView(ServiceIssue(error), title:)` (`.title2`/`.body`, heading trait, opaque ≥44pt Retry, scrolls at large text, freeze countdown) | `ContentUnavailableView` or a bare message for service errors | iOS 26.5's system view failed Dynamic Type audits; one vocabulary for freeze/offline/syncing |
| `.refreshable` on the loaded List only | on an error `ScrollView` | Replacing an active refresh source can strand a spinner |
| Explicit scaled `frame` inside shared badges | SwiftUI `padding` inside the fixed score badge | Padding caused an iPad split-view layout loop ([score-accuracy](../../controls/score-accuracy/ipados.md)) |
| `InstrumentSelector` (`Design/InstrumentSelector.swift`, rules in Core `InstrumentSelection`; [instrument-selector](../../controls/instrument-selector/ios.md)) | A `Picker`/menu of instrument names | Operator batch 6.36: the web's selector with all its modes, everywhere the web uses it |
| `PurpleActionLabel` (`Features/Leaderboards/PurpleActionButton.swift`) for every "View full leaderboard" / "View all …" | Per-screen purple surfaces | Operator batch 6.29/7.6: one purple button |
| `RankingRowSurface` (48 pt material row card, web `purpleHighlight` player row; glass until issue #295) for every leaderboard row | A card around rows, or a purple stroke only | Operator batch 7.4: one leaderboard design (web `entryRow`) |
| Page-level gate: spinner until the page's reads settle, then `festivalFadeIn(isLoaded:index:)` (Profile `ProfileExtrasLoader`, Song Detail `SongDetailPreloader`, `LeaderboardsPreloader`) | Cards popping in one by one | Operator batch 6.41 (web `useLoadPhase`) |
| Accessibility IDs from the `product.json` registry | Ad-hoc IDs | `tools/verify_product.py` checks the registry |

Code style: DocC `///` with parameters/returns, `// MARK: -` regions, clarifying comments only.

## Text colour rule (operator rule, 2026-09-28)

**Text is white everywhere.** Use `FestivalText.primary` (`FestivalDesign/FestivalText.swift`) for titles, values, stat-tile captions, row subtitles (artist names, "N songs together"), descriptions, and empty-state or status messages. Only HIG de-emphasis uses `FestivalText.deemphasized` (muted blue-grey, ≥4.5:1 on app and card backgrounds but **fails over bright artwork** ([fluent.md](../../design/fluent.md)), so only inside opaque cards, sheets or lists): timestamps and dates, chart axis labels, text-field placeholders, and decorative glyphs (disclosure chevrons, search magnifier, clear buttons). `FestivalText.disabled` is for inactive controls. Do not use `.secondary`/`.tertiary`/`.gray` or raw `BrandTokens.textSecondary`/`textMuted` for text in feature code. Semantic colours (gold, status green/red, accent blue) are unaffected. `FestivalTextTests` pins white and the de-emphasis contrast.

Status countdowns, `FestivalSectionHeader` subtitles and the tab-accessory Search button stay primary because they can sit over artwork. Status (2026-09-28, Lane AP): applied to Profile, Statistics, Rivals, Compete (foreground only), Suggestions, Bands, Notifications, Search, `Common` and `Design`. Songs, Song Detail, Shop, Leaderboards/Song Leaderboard, Settings, First Run and What's New still use raw `BrandTokens.text*` and need the same sweep by their owning lanes.

## New content fades in as it loads (operator rule, 2026-09-28)

Loaded content never pops in: apply `.festivalFadeIn(isLoaded:)` (`Common/FadeInOnLoad.swift`) to the view that replaces a spinner, and `.festivalFadeIn(isLoaded:index:)` to list rows and card stacks. It ports the web's `fadeInUp` (opacity 0 → 1 while rising 12 pt, 400 ms CSS `ease-out`, `FADE_DURATION`) and `staggerDelay` ((index + 1) × 125 ms; items past the first ~8 appear instantly; same values as Android and Windows). The fade plays once per view lifetime, is instant under system or in-app Reduce Motion, and is disabled in hosted snapshots (`\.festivalFadeInEnabled`, set by `NativeHostedRoot`). Put it on the loaded content, never on a container that also holds the spinner (the content is invisible until `isLoaded`). Applied to Suggestions, Profile/Statistics, Rivals, Compete, Bands, Player Bands and Notifications; other lanes adopt it on their pages. `festivalFadeInOnAppear()` (Lane W4) is the same as `festivalFadeIn(isLoaded: true)`.

**Only load-time content fades (issue #30).** A lazy container (`LazyVStack`, `LazyVGrid`, `List`) builds rows as they scroll near the screen and rebuilds them after they scroll away, so a per-view fade would replay on scroll. Each page therefore limits fading to what is visible when it opens:

- Scroll pages with lazy sections (Song Detail, Leaderboards, Player Profile, Shop) apply `.festivalFadeInScope()` to the content directly inside the `ScrollView`. `FestivalFadeInScope` records the content's resting offset in the `.scrollView` space and closes once it moves more than 4 pt; after that, newly built `festivalFadeIn` views appear instantly. A fade that is already running finishes. Don't use the scope on appending feeds.
- `List` pages stagger only until the rows settle: `FadeStagger.index(_:settled:)` plus a `.task(id:)` that calls `FadeStagger.settle` (Songs, Solo Leaderboard, Notifications, Global Search, Player Bands).
- Suggestions fades each newly loaded batch: `SuggestionsViewModel.batchGeneration`/`latestBatchIds` and `FadeStagger.batchIndexes` stagger the newest batch in display order until it settles. Earlier cards never fade again.
- Eager (`VStack`) pages build everything at load, so they need nothing extra. `ios_sim.py drive` keeps the background still and so turns Song Detail/Shop/Solo fades off; add the Debug-only `FST_DEBUG_KEEP_FADES=1` to record them.

## Publication changes refresh in place (issue #304)

A new score publication never pops a stack or shows a "returned to Songs" notice. The visible page runs the load-transition R3 phases (`PublicationRefreshTransition`): content out 300 ms, spinner in 150 ms and held at least 400 ms and until the page has prepared for the new generation, spinner out 500 ms, then the rebuilt page fades in, like the web `PublicationBoundary` with `useLoadPhase` timings. Preparation (for example re-reading the route's song) starts only once the old content is hidden, so a fading page never draws new data. Under system or in-app Reduce Motion every fade is an instant swap and the 400 ms hold stays. HIG: `apple-hig/references/hig/progress-indicators.md` ("Perform automatic content updates regularly; don't make people initiate every update"), `hig/accessibility.md` (Reduce Motion) and `hig/loading.md`.

- **Live updates:** `PublicationLiveConnection` (`App/`) keeps one anonymous `URLSessionWebSocketTask` per process on `/api/ws?publicationId=N` while any scene is active; `PublicationLiveUpdates.run` (FestivalCore) re-reads `/api/publication` on connect and on `publication_changed`, reconnecting with 1 s → 30 s backoff. It sends nothing ([service safety](../service-safety.md)). Disabled for loopback fixture origins (Debug `FST_LIVE_PUBLICATION_UPDATES=1/0` overrides). With the override on, the mock (no `/api/ws`) still drives it: each reconnect round re-reads `/api/publication`, so `testLiveRolloverKeepsVoiceOverOnDetail` sees an advance with no user action; other fixture tests change generations through Settings → Check Publication.
- **SwiftUI boundary:** `Common/PublicationRefreshBoundary` keys native Mac content with a generation (`PublicationRefreshTransition`, FestivalCore), so the rebuilt page cannot draw rows from the old publication. Hidden old content is not hit-testable or accessible. `MacRouteDestination` wraps pushed pages; `RouteSongRefresh` resolves songs against the current catalogue. UIKit reloads its visible pages through its own lifecycle. Songs runs `FestivalReloadGate` (issue #71), and Settings retains its publication-check status.
- **VoiceOver (load-transition R9):** hiding the old content would drop a VoiceOver focus inside it. Just before hiding it, `Common/PublicationFocusProbe` (an inert `UIView` behind the page) reads `UIAccessibility.focusedElement(using: .notificationVoiceOver)` and `PublicationRefreshFocus.Location` (FestivalCore) decides whether that element is inside the page: the page is on screen (appeared), nothing is presented over its view controller, the element is not in another view hierarchy (its accessibility containers lead to a view outside the page controller's view) and its frame's centre lies in the page's screen frame (so the tab bar, navigation bar and toolbar never count). Only then does the boundary show a page anchor, a clear 44 pt heading overlay (`fst.publication.page-anchor`) whose label is the page title and whose value is "Loading new scores", and move focus there with `@AccessibilityFocusState`, and back after the rebuild unless the reader moved elsewhere during the spinner. Otherwise focus is left alone and one on-screen page posts an `AccessibilityNotification.Announcement("Loading new scores")` per publication (`PublicationRefreshAnnouncements`; a page that claims focus for the same publication cancels it). macOS exposes no VoiceOver cursor to apps, so the Mac always announces and never moves focus. Debug `FST_UI_TEST_PAGE_ANCHOR=inside|outside` simulates the focus location for XCUITest, which cannot run VoiceOver; under `outside` the announcing boundary also shows a 1 pt `fst.publication.announced` marker (value: the revision), because XCUITest cannot hear announcements and a slow simulator query can miss the ~1 s spinner. The anchor label comes from `festivalNavigationTitle(_:)` (`Common/PageTitle.swift`), which sets `navigationTitle` and the `FestivalPageTitleKey` preference; guard `load-transition/apple-page-title` keeps pages inside the boundary on it.

## Loading indicators (operator rule)

Every spinner is `Common/FestivalLoadingView`: the web `ArcSpinner` drawn by `FestivalArcProgressStyle` (white arc on a 10% white track; `.fill` LG 48 pt, inline `controlSize` small/regular/large → 24/36/48 pt), **no visible title/subtitle**, spoken label only ([empty-error-states](../../patterns/empty-error-states.md) R6, #635). A form status row passes `status:` to show its text beside the small arc. Never a raw indeterminate `ProgressView` (`pattern_guard` `empty-error-states/apple-one-spinner`). Determinate progress bars (e.g. Paths image download, feedback upload) are exempt.

## Performance

Measured with [`tools/apple_perf.py`](../../../tools/apple_perf.py) (live SFentonX, Mac window 1280×820, FST iPad Pro 11" simulator). Rules that keep the numbers down:

- **Continuous decoration runs on Core Animation, never in SwiftUI.** A SwiftUI animation, `TimelineView` or `phaseAnimator` that never ends re-renders the window's graph every display frame (on the Mac, a NSHostingView layout per frame). The carousel (`CarouselSlotLayer`, 30 fps discrete keyframes), the Shop row border and Song Detail breathe (`ShopPulseLayer`, one wall-clock phase `ShopPulseClock` for every pulse, 30 fps) marquee scrolling (`MarqueeTrackLayer`, a bitmap of the text), the first-run demo pulse (the web's `pulseWrap`, #380: a 2 pt border on the same `ShopPulseLayer`, traced on the surface by `FirstRunGlowShape.pulseShape` / `ShopPulseShape.capsuleStroke`, opacity 0 → 0.7 → 0 every 2 s) and the Settings Service Info indeterminate sweep (`ServiceProgressSweep`, #556: the web keyframes as a `CAKeyframeAnimation`, phased on `ShopPulseClock`) are render-server animations; the app does no work per frame. Their host view re-adds the animation whenever it enters a window or its size changes (UIKit drops layer animations from detached or lazily realized views; a one-shot SwiftUI `repeatForever` started in `onAppear` was lost that way and left the Service Info bar still, #556), and the model value is a resting state that never looks stalled. HIG motion (`apple-hig` `distilled/motion.md`): purposeful, honours Reduce Motion, which all three still do.
- **Still states draw with SwiftUI** (Mac still carousel slot, paused pulses, fitting or paused marquees) so `ImageRenderer` captures keep their pixels; platform views do not render there.
- **Mac dimming:** AppKit composites a translucent black layer about twice as bright as SwiftUI's `colorMultiply`, so the Mac multiplies cover pixels once per cover (`DimmedArtwork`). iOS keeps the black layer (unchanged).
- **Rows must not lay out twice.** No `@State` written from geometry or preferences for every row: `MarqueeText` measures with `MarqueeFitLayout` and only overflowing text flips one Bool. A platform view per row is expensive in a `List`; create one only where needed (overflowing marquees, animating Shop rows). `ViewThatFits` costs about as much as the old double layout.
- **Fewer views per row:** status chips are pre-drawn bitmaps (`SongStatusChipImages`); a custom `Layout` with icon-only children returns nil from `explicitAlignment` (the default re-measures every child per parent alignment query).
- **No formatter construction in bodies:** use `ISO8601Parsing` (cached `ISO8601DateFormatter`s).
- **No gradient-styled shapes on cards or rows (issue #553).** `shape.fill(LinearGradient…)` / `strokeBorder(gradient)` is rasterized on the CPU (CoreGraphics axial shading over the shape's whole bounding box) each time the layer draws, so a card entering a fast scroll paid for its area. Draw the gradient as a view and cut it with a solid-shape mask (`CardRim`, the material card's rim); tiny legend swatches are exempt.
- **Scroll-dependent reads only where they draw something (issue #553).** A value that moves every scroll frame is read only by the views that need it then: Songs row masks read the fade depth only near the bar (`PinnedHeaderEdgeFade.RowMaskDepth`), `measuresHorizontalSpan` measures only while a Duo fold exists (its reader sits in a background, so the fold coming or going rebuilds nothing), and `NearViewport` stops observing once latched. Every window-space `onGeometryChange`/`GeometryReader` on an eager page is re-evaluated on every scroll frame.

### Methodology

Compare mobile UIKit with the pinned SwiftUI reference for scroll, launch and navigation using [`tools/uikit_perf.py`](../../../tools/uikit_perf.py): [testing/apple/uikit-perf.md](../../testing/apple/uikit-perf.md).

| Command | Measures |
|---|---|
| `apple_perf.py build mac\|ipad [--configuration Release] [--probe]` | `--probe` = Release optimization with the `DEBUG` condition (own DerivedData), so the Debug overrides and stall monitor run on optimized code. True Release ignores `FST_DEBUG_*` and opens on the persisted page (the first-run sheet over Songs on this Mac) |
| `apple_perf.py mac\|ipad --tab songs` | Process CPU (`ps` time delta, one core = 100%) in 2 s windows over 20 s after a 20 s settle; the Mac window must be uncovered (occlusion pauses everything) |
| `… --stress` (native Mac or the SwiftUI reference) | `FST_DEBUG_SONGS_SCROLL_STRESS` (6 rounds of animated section jumps) with `MainThreadStallMonitor`; counts units ≥ 100 ms between the pass's `marks`. Use `--fling` for UIKit. |
| `ipad [--device iphone27] --probe --fling --tab …\|--route …` | `FST_DEBUG_FLING_STRESS` (`Common/ScrollFlingStress.swift`): after 14 s, 2 rounds × 8 flings each way at 5000 pt/s with UIKit's normal deceleration, driven on the page's largest scroll view by a display link. Prints `frames` (`FrameBudgetTally`): `late` (interval > 1.5× target), `hitchMsPerS` (Apple's hitch-time ratio), `over8ms`/`over16ms` (frames whose main-thread CPU missed the 120/60 Hz budget; the sim display link runs at 60 Hz, so `over8ms` stands in for ProMotion), `meanWorkMs`, `worstWorkMs` |
| `… --sample 30` | macOS `sample` of the app for 30 s from the pass's start mark (`<label>-sample.txt` in `apple/DerivedData/perf`); count a symbol's inclusive main-thread samples to compare runs on a loaded host |
| `mac … --trace 'Time Profiler' --top 30` (or `'SwiftUI'`, `'Animation Hitches'`; xctrace cannot attach to simulator apps here) | `xctrace record --attach` for `--duration`; with `--stress` it covers the pass. `--top` lists leaf and first-app-frame symbols |

### Last measured (2026-10-02)

Before = `a64b8fae`/`301adecf`, after = this lane's commits; CPU is the mean of the 2 s windows.

| Measure | Before | After |
|---|---|---|
| Mac Songs idle CPU, Debug / Release probe | 57.7% / 59.9% | **0.6% / 0.6%** |
| Mac Leaderboards / Statistics / Item Shop idle, probe | 39.5% / 37.4% / 18.3% | 0.7% / 0.7% / 0.7% |
| Mac true Release (first-run Song Info sheet over Songs) | 38.9% | 14.3% (the sheet's `repeatForever` shadow glow) |
| Mac Songs scroll stress, units ≥ 100 ms (worst), Debug | 62 (526 ms) | 22–23 (376–436 ms) |
| Mac Songs scroll stress, probe | 68 (631 ms) | 13–29 (293–420 ms) |
| iPad Songs idle CPU, Debug / probe | 3.1% / 2.4% | 4.3% / 1.0% (iPad already used the Core Animation carousel; noise ±3%) |
| iPad Songs scroll stress, Debug / probe | 38 (714 ms) / 39 (717 ms) | 40 (378 ms) / 37 (446 ms) |

**Far jumps teleport (Lane A11Y, 2026-10-04).** A programmatic jump further than one screenful of rows (`ListJump.isFar`: row distance > viewport ÷ 56 pt) scrolls instantly behind a 70 ms fade-out / 160 ms fade-in (`ListJumpFade`, opacity read only by `ListJumpFadeEffect`, so the screen body does not re-render), then scrolls once more after 50 ms to land on built rows; an animated far scroll built every row it passed (~25 per jump). Near jumps still animate. The stress pass uses the same rule (`songs.stress.teleport` counts 36 of its 60 jumps); `FST_DEBUG_SONGS_SCROLL_STRESS=animated` restores all-animated jumps for same-binary A/B (`apple_perf.py --env` now overrides the stress defaults). Section-index and Quick Links jumps were already instant (no fade, operator batch 7); the Songs reorder-to-top jump is now explicitly instant.

| Debug `--stress`, units ≥ 100 ms (worst) / main-thread s / rows built | Animated far jumps | Teleported far jumps |
|---|---|---|
| iPad Pro 11" sim (2 runs each; before = this lane's base build) | 33–37 (438–462 ms) / 14.6–15.5 / 1419–1463 | **8–9 (149–299 ms) / 7.0–7.3 / 526–547** |
| iPhone 17 Pro sim, same binary A/B, 2 interleaved pairs | 34–39 (423–427 ms) / 13.9–15.5 / 1014–1159 | **3–4 (120 ms) / 6.0–6.2 / 313–315** |
| Mac 1280×820, same binary A/B, 2 interleaved pairs | 76–79 (418–455 ms) / 22.2 / 2589–2637 | **23–26 (432–483 ms) / 14.5–14.9 / 1474–1555** |

- The remaining iPad units are ~110–150 ms: an instant jump still builds the destination screen (~10–14 rows × ~10 ms). Cheaper rows are the next lever.
- The Mac's worst unit (~450 ms) is the same in both modes (not a jump), and its teleports still build ~3× the iPad's rows (`NSTableView` lays out more around the target). Earlier Mac stress numbers included launch work: the window's first one-column Songs list, replaced once the width is measured, recorded the pass's start mark before its cancelled task stopped (fixed: the pass checks cancellation after its 3 s wait).

iPad scroll stalls (Lane IPAD2, 2026-10-03): **not iPad-specific.** The stall log now lists the events counted during each long unit (`Stall.counts`) and the main-thread CPU at the pass's marks (`cpuMarks`; `apple_perf.py` prints `main_cpu_s` and `rows_built`). Every stall ≥ 100 ms in the pass is Songs rows being built (`songs.row`, ~10 per 100 ms); no root, split, detail or artwork work appears, and the iPad stress runs in portrait with no detail column. The iPhone 17 Pro simulator gives the same picture: 39 units, 1316 rows, 12.6 ms main-thread CPU per row, against the iPad's 32–43 units, 1150–1420 rows, 12–14.5 ms per row. Per-row CPU with one part removed (same build, flags since removed): plain card instead of Liquid Glass `glassEffect` 9.2 ms (about −27%), no invisible `ListDetailLink` 10.8 ms (−15%); fade, hover, auto-select, context menu, chips, artwork and marquee were each within noise. Measured while other lanes loaded the host (load average 20–190 on 10 cores), so wall-clock stall counts varied by ±6 between identical runs; compare `main_cpu_s` per row. Open (operator/design): the row glass is the largest single cost; the only lever is a cheaper card surface or fewer rows built per animated jump (the stress pass's jumps build ~25 rows each; real `jumpToSection` jumps are instant). Rows already built by scrolling now skip the fade modifier (`festivalFadeIn(staggerIndex:)`) and one-stack rows carry no auto-select geometry observer; neither moved the numbers measurably.

Songs row card (Lane CARD, 2026-10-03): the per-row Liquid Glass card became a standard material tuned to the same look ([liquid-glass.md § Material card](../../design/apple/liquid-glass.md#material-card)). Same-session `--stress` runs, main-thread ms per row built (`main_cpu_s` / `rows_built`), host load average 20–250:

| Target | Glass card | Material card | Stalls ≥ 100 ms (worst) |
|---|---|---|---|
| Mac Release probe, same binary (A/B switch), 3 interleaved pairs | 7.7–8.1 (mean 7.9) | 7.2–7.4 (7.3), −8% | 19–29 (297–339 ms) → 11–14 (271–327 ms) |
| iPad Pro 11" sim, Debug, separate builds (5 / 6 runs) | 11.4–12.0 (median 11.6) | 9.1–10.3 (9.9), −15% | ~38 → ~37 (worst 423–520 → 392–433 ms) |
| iPhone 17 Pro sim, Debug, separate builds (3 / 5 runs) | 12.1–13.5 (13.4) | 10.7–13.5 (11.9), −11% | ~39 → ~39 |

- On the Mac, a trace of the glass build spent 8.3% of main-thread samples under `Glass*` frames (`GlassEffectContextDisplayList`, `GlassContainerPositionModifier`, `GlassEntryModifier`, `SDFLayer`); the material build 0.6% under any material or backdrop frame.
- **Structure matters more than the effect:** material, tint and rim as one `background(_:in:)` each cost the same as the material alone (iPad 8.6–8.7 ms per row in one session); the same layers in a nested `.background { shape.fill(…).background(material, …) }` plus a gradient overlay view cost 11.4 (glass 12.2).
- iOS stall counts did not move with the cheaper card: each animated far jump built ~25 rows (25 × ~10 ms > 100 ms). Fewer rows per jump was the lever: see far jumps above.
- With `FST_DEBUG_ROW_CARD_AB` set, Debug rows also read the switch (up to ~1 ms more per row on the iOS sims); compare A/B runs only with each other.
- Other row costs on the Mac trace: `MarqueeFitLayout.sizeThatFits` 3.1% (the title and subtitle text measurement itself), `SongsScreen.songLink` 0.9%, chips 0.7%; none is a cheap win without changing the row layout.

Every card and custom control on the material card (issue #291, 2026-10-04): same-binary A/B (`FST_DEBUG_ROW_CARD_AB`) on the iPad Pro 11" sim, Debug, `apple_perf.py ipad --stress --env FST_DEBUG_PAGE_SCROLL_STRESS=1` (6 rounds of animated bottom↔top scrolls, `Common/PageScrollStress.swift`), main-thread CPU between the pass's marks (`main_cpu_s`), 2 interleaved runs each, host load average 20–200:

| Page | Glass cards | Material cards | Stalls ≥ 100 ms |
|---|---|---|---|
| Leaderboards (`--tab leaderboards`) | 14.1, 14.1 s | 4.1, 3.8 s (−72%) | 28, 26 → 0, 0 |
| Statistics / Profile (`--route statistics`) | 10.1, 10.6 s | 9.4, 5.8 s (−26%, noisy) | 26, 26 → 24, 3 |
| Settings (`--tab settings`) | 3.0, 3.0 s | 2.3, 1.9 s (−32%) | 0 → 0 |

- On iPad, `--tab statistics` leaves Songs on screen; use `--route statistics`. The Mac was not measured: its Debug app shares the bundle ID (and defaults) with a long-running Release instance on the host.

Fast flicks (issue #553, 2026-10-09): iPhone 17 Pro sim (iOS 27), Release probe, `--fling`, before = `40380d7`'s code (the reported build), after = `report/553`. Host load average 18–28 before and 70–300 after, so wall-clock columns favour *before*; compare the main-thread sample counts (`--sample 30`, inclusive samples of 30 s).

| Page | Main-thread samples before → after | Fling frames before → after |
|---|---|---|
| Songs | CPU gradient shading (`ripc_DrawShading`) 702 → **0**; `CABackingStoreUpdate_` 781 → 50; `GraphHost.flushTransactions` 1345 → 837 | stalls ≥ 100 ms 4–13 → **0**; worst frame work 177–203 → 55 ms; mean work 6.5–7 → 5 ms; `over16ms` 83–165 → 45 |
| Song Details | shading 1310 → **0**; `CABackingStoreUpdate_` 1466 → 192 | stalls 4 (worst 118 ms) → 1 (108 ms); `over16ms` 65 → 43 |
| Statistics | `measuresHorizontalSpan` 47 → **0**, `NearViewport` 21 → 3, shading 28 → 0; `flushTransactions` 6180 → 5030 | `over16ms` 12 → 9 (stalls and mean work not comparable at load 275) |

- Root causes: the material card rim (`strokeBorder(RowCardStyle.rim)`, every content card and the purple action button) was CPU-shaded per card; the Songs row masks all observed `rowFadeLimit`, which moves every frame while a section title passes the bar; hinge grids and titles read their window frame each scroll frame on devices without a fold; the profile chart placeholders kept observing after loading.
- iPad Songs (iPad Pro 11" sim, after only, load 280): shading 0, rim and mask fixes apply unchanged. macOS shares the code (rim drawn by the same `CardRim`; builds and hosted card tests pass) and was not re-measured: the Mac Debug app shares its defaults with a long-running Release instance on the host.
- Remaining iOS cost is SwiftUI itself: `UICollectionView` cell creation and self-sizing for Songs rows (~1300 samples, `MarqueeFitLayout` ~90) and, on eager pages (Statistics, Profile), SwiftUI's per-frame graph update for every scroll-dependent observer (Quick Links section frames ~100 samples, chart plot-frame readers ~35, Swift Charts ~650). Quick Links section frames are reported in the scroll view's space; moving them to content space with one offset reading is the next lever. Suggestions' `loadMore` generates a batch on the main thread (~120 samples per pass), and Item Shop's `FestivalRootTrailingProvidedKey` reduce (~110) is SwiftUI preference propagation as grid cells appear.

First-run sheet (Lane IPAD2, 2026-10-03, iPad Debug, sheet open on its first slide): Leaderboards 4.1% → 0.0%, Statistics ("Select This Player" pill glowing) 2.6% → 0.0%. The glow still breathes (`~/FestivalShowcase/native-ipad/2/first-run-glow-{rest,lit}.png`) and rests under Reduce Motion or off screen.
