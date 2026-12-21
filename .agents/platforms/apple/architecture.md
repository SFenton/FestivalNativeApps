# Apple architecture

> **What:** how the shared Swift code is structured and the runtime invariants every Apple feature must keep. **Read when:** adding Apple code, a network read, a cache or a shared component. Folder ownership per lane: [PROGRESS.md §1](../../../PROGRESS.md).

## Layout

| Path | Contents |
|---|---|
| `apple/Sources/FestivalCore` | URLSession wire models, publication consistency (pin / 409 retry / 304 ETag), session cache, policies (`SongShopFilter`, `SongPlayerScoreFilter`, `SongInstrumentStatusPolicy`, …). New domains go in `FestivalAPI+<Domain>.swift` |
| `apple/Sources/FestivalDesign` | Generated `BrandTokens.swift` ([tokens](../../design/fluent.md)), renderer-free `BrandColor`, `FestivalText` (text colour rule), and native branded values such as `DifficultyMeter` |
| `apple/Sources/FestivalAppSupport` | Package-internal, renderer-free `AppRoute`, root sections and tab policy, Settings topics, Debug launch routing and the public client factory. Depends only on `FestivalCore`. |
| `apple/Sources/FestivalUI/{App,Features}` | `FestivalSession`, shared `PageMenuCommands`, and renderer-independent per-feature state, policies and loaders. Shared native layer helpers may live here; feature controllers belong to AppKit/UIKit. |
| `apple/Sources/FestivalUI/{Background,Common,Design}` | Shared metrics, surface, content and animation policies, plus platform-neutral Core Animation/Core Graphics support; renderer-specific controllers and views belong to AppKit/UIKit. |
| `apple/Sources/FestivalUI/UIKit` | Primary iPhone, iPad and Duo renderer. Owns the root and route-to-controller map (`UKRouteDestination`), Fenton split/push containment, and UIKit feature and control adapters. No SwiftUI hosts or imports. |
| `apple/Sources/FestivalUI/Mac` | Shared Mac model/navigation and the native shipping tree `Mac/AppKit` (`AKMainWindowController`, `AKRouteDestination`, `AKSectionStack`). See [Mac runtime](macos.md#native-architecture). |
| `apple/Apps/{iOS,macOS}`, `apple/Apps/*UITests` | `FestivalMobile` UIKit application/scene delegates, `FestivalDesktop` native AppKit entry, and the platform journey bundles. The tracked Mac entry now imports AppKit. |
| `apple/Tests/{FestivalCoreTests,FestivalDesignTests,FestivalUITests}` | SwiftPM policies and native hosted tests; `NativeHostedSnapshot.swift` supplies native AppKit pixel/AX and UIKit snapshot infrastructure |

`FestivalUI` remains one target for the renderers and existing feature state. Each renderer
adapts the shared page commands to its own menu API; native focus and command publication
belong to that renderer. The app-support boundary does not depend on either renderer. Keep app identity,
preferences and the launch screen on the application target when changing a renderer.
Deployment targets: iOS 17, macOS 14.

SwiftUI, Charts and renderer-hosting components are retired across Apple source, apps, tests
and tools; no inert, excluded, or test-only renderers. Keep pure policy/model names and use
Foundation, Core Graphics or native framework types. The retired implementation names and
measurements below are historical, not active architecture or AppKit evidence.

Declare `UKSceneDelegate` in `FestivalMobile`'s scene manifest. Do not rely on
[`configurationForConnecting`](https://developer.apple.com/documentation/uikit/uiapplicationdelegate/application(_:configurationforconnecting:options:))
alone: it configures new scenes, but the same app identity can reconnect a window
from an older renderer after an update. At scene foreground, attach the same UIKit root
to a restored application scene only if it has neither the UIKit delegate nor a normal
window with a root controller. Keep this recovery in the app target; it must not reset
preferences or replace a working window.

Mac Catalyst can reuse the UIKit app and route factory only as a compile probe. It is
not the native `FestivalDesktop` product or a supported shipping destination. Do not import
UIKit renderer views into `Mac/AppKit`, or AppKit views into UIKit; share policies and data
only. A Catalyst build does not certify native desktop behavior.

## Runtime invariants

- **Network:** keyless public HTTPS by default; fixture origin only by explicit Debug override ([build-and-run](build-and-run.md), [service safety](../service-safety.md)).
- **One request path:** every service GET goes through `FestivalAPI.send(_:)` (`FestivalAPI+Request.swift`): keyless guard (rejects `X-API-Key`, `x-fst-selected-*`, non-GET), 30 s timeout, cancellation checks, then `mapStatus` (2xx; 202 syncing only where the endpoint accepts it; 404; 503 → `publicReadFrozen`/`unavailable` with `Retry-After`). Pinned reads use `read(_:)` (`PublicEndpoint`); unpinned reads use `fetch`/`fetchJSON` (`OperationalEndpoint`, `RivalsEndpoint`). **Add endpoints via the [add-endpoint skill](../../skills/add-endpoint/SKILL.md); never create another `URLSession` or call `transport.send` directly.**
- **Errors:** screens store `ServiceIssue(error)` and render native `UKServiceStatusView` / `UKServiceStatusInlineView` or `AKStateView` ([service-status](../../controls/service-status/ios.md)); they never switch on HTTP codes. `ServiceRetryScheduler` owns retry countdowns.
- **Online-only:** in-process caches for speed are fine; do not build offline/warm-cache disclosure UX. Existing publication guards (`SongShopPublicationPolicy`, `SongRelatedPublicationPolicy`) stay; new features should not add provenance machinery.
- **Publication joins:** Shop-derived state and the selected-player score index each record their observed publication; catalogue, related data and session must agree before decorating Songs rows. On mismatch show a readable paused state rather than hiding, reordering or badging older rows. An observed ID is not response-header proof.
- **Caches (process-only):** `SessionResponseCache` holds publication-bound ETag responses; typed-and-validated headerless snapshots are bounded (16 MB / 128 entries), never sent as conditional ETags, and cleared when another publication is observed. `ArtworkCache` = 32 MB evictable `NSCache` + strongly held 16 MB / 64-URL recent LRU (evictable-only lost visible Shop covers on route re-entry) + 24 MB decoded thumbnails; all cleared on a known publication change; never persisted to disk; never replace a failed image with success-shaped data. CHOpt PNGs: 32 MB / 16-entry LRU, 8 MB per response before caching.
- **Always-on Songs sync:** `SongsSyncStore` owns the single `Sync/Songs/v1/snapshot.json`; composition roots supply the durable root while bare/hosted `FestivalSession` values remain in memory. `SongsSyncEngine` is independent of artwork preferences and network gates, uses a 16 MiB/20 s/60 s Songs policy and applies digest/count-verified deltas. `catalogRevision` is the same-publication, in-place revision; `publicationRevision` remains the atomic generation boundary. Disk-only payloads set `isStale` and never observe a publication. Clear All keeps `committedCatalog` visible and re-runs Songs immediately on any network.
- **Cancellation:** check cancellation before any cache mutation and again inside the cache actor, so a cancelled older reply cannot overwrite a newer one or poison the next 304.
- **Accessibility settings:** the app may expose additive Reduce Motion / Contrast / Transparency / artwork-animation overrides; it never toggles VoiceOver.

### Per-entity screens

A screen showing one account, band or rival must reset its state when that entity changes. It must never draw, or accept a late response for, a different entity.

- **Key identity with the entity.** `AKRouteDestination.identityKey(for:session:)` supplies viewed-account identity for `.player`/`.playerBands`/`.band` and selected plus viewed account for `.rivalDetail`/`.rivalry`; selected-account screens include `.rivals`, `.allRivals`, `.compete`, `.statistics` and `.suggestions`. `AKSectionStack` retains/replaces controllers by route and identity. UIKit feature controllers must likewise reset account-scoped state; `PlayerProfilePhase.shown(for:)` still refuses to draw a payload for another account.
- **Include the id in request and late-response guards.** The parent that retains a controller must replace it when identity changes; starting a load alone is too late if old data can render once. `UKPlayerBandsViewController`'s private `RequestKey` carries `accountId`; use the same rule in native feature loads and cancel work when a controller disappears.
- **Selected-player reads** (`FestivalSession+Rivals`) resolve `session.selectedPlayer` at call time. Controllers and request keys must therefore include the selected account, not just instrument/scope.
- **Never cache the entity in session-level singletons.** `FestivalSession` holds only the *selected* identity and its score index, never a "last viewed" profile.

### Reappearance keeps loaded content

Native navigation may reappear after Back or a tab/section switch. A load that starts with `state = .loading` therefore swaps loaded rows for a shorter spinner and re-fades them, shifting the page under the pop transition (#39: Compete › View Full Leaderboard › Back). AppKit's `AKSectionStack` retains controllers and their reading position; UIKit applies the same content rule in its native lifecycle.

- Guard such loads with a remembered key: `ReappearanceLoadGate` (FestivalCore). Skip while `needsLoad(for:)` is false and call `markLoaded(_:)` only after a successful read, so a failure or cancellation retries on the next appearance.
- The key holds everything the read depends on. Rivals hub sections use `RivalsSectionLoadKey<Scope>` (scope, selected account and `session.publicationRevision`): Common (`[Instrument]`), Combo (token), each instrument's Song card (`Instrument`) and Leaderboard card (`TaskKey`: instrument and Rank By). `CompetePageLoadKey` (visible instruments, account, revision) keys the whole page; native feature controllers should use the same policy. #410 found Common, Combo and the Leaderboard tab still at "Loading" after Back.
- `AKSectionStack` retains native controllers across pushes, but a native reappearance test must still hold reads before return and assert loaded content remains. The retired hosted `competeKeepsLoadedLeaderboardsWhenItReappears` and `CompeteReturnAccessibilityTests` are historical evidence, not AppKit coverage.

### List rows hold one action

Emit one row per action, or give intentionally side-by-side controls distinct hit targets. The retired renderer's shared result row fired every action on one tap (2026-09-28 wrong-account bug: the *last* result's profile ended on top). UIKit search results use native per-row actions; AppKit tables/collections must also expose one distinct action per result. `ProfileJourneyTests` is historical on-device evidence; retain a native row/action AX or journey assertion for each renderer.

### Drops onto a List or Form (iOS 18+)

AppKit feedback uses `AKFeedbackDropView` (`NSDraggingInfo`/pasteboard URLs) and `NSOpenPanel` for file selection. UIKit feedback uses `UKFeedbackPhotoLibrary` (`PHPickerViewController`) plus `UKFeedbackFormViewController`; its native drop handling must be verified separately from the picker. The retired collection-view drop delegate workaround (#373) is historical, not a UIKit renderer requirement. Verify an iOS drop with a cross-app drive (`tile:` + `screenDrag:`, [simulator driver](../../workflow/simulator-driver.md)); a same-app XCUITest drag does not prove it.

## Shared components and conventions

| Use | Not | Why |
|---|---|---|
| `StarRating` (`Design/StarRating.swift`; web `star_white`/`star_gold` in `Resources/Stars.xcassets`; 6 → five gold; inline 14 pt or mini web `MiniStars` circles) | SF Symbol `star`/`star.fill` | Operator rule (2026-09-28): stars use the game's own artwork everywhere |
| Instrument headers above the card they title (`UKInstrumentSectionHeaderView`, `UKProfileInstrumentHeader`; web `InstrumentHeader` SM 36 pt / MD 48 pt) | Instrument icon + name inside a glass card | Operator rule (2026-09-28): instrument headers sit outside containers |
| `UKServiceStatusView` / `UKServiceStatusInlineView`, `AKStateView` (heading, opaque ≥44 pt Retry on mobile, scrolling at large text, freeze countdown) | A bare message for service errors | One vocabulary for freeze/offline/syncing; native controls must remain accessible |
| Refresh on loaded native list content only | On an error scroller | Replacing an active refresh source can strand a spinner |
| Explicit scaled geometry inside shared badges | Padding inside the fixed score badge | Padding caused an iPad split-view layout loop ([score-accuracy](../../controls/score-accuracy/ipados.md)) |
| `InstrumentSelectorMetrics` (`Design/InstrumentSelector.swift`, rules in Core `InstrumentSelection`; [instrument-selector](../../controls/instrument-selector/ios.md)) | A plain picker/menu of instrument names | Operator batch 6.36: the web's selector with all its modes, everywhere the web uses it |
| `PurpleActionSurface` (`Features/Leaderboards/PurpleActionButton.swift`) for every "View full leaderboard" / "View all …" | Per-screen purple surfaces | Operator batch 6.29/7.6: one purple button |
| `LeaderboardRowMetrics` (48 pt) and `RankingRowSurface` (web `purpleHighlight` player row; native shared policies) for every leaderboard row | A card around rows, or a purple stroke only | Operator batch 7.4: one leaderboard design (web `entryRow`) |
| Page-level gate: spinner until the page's reads settle, then the native renderer's fade-in; shared `FestivalFadeIn` and `FestivalReloadGate` policies | Cards popping in one by one | Operator batch 6.41 (web `useLoadPhase`) |
| Accessibility IDs from the `product.json` registry | Ad-hoc IDs | `tools/verify_product.py` checks the registry |

Code style: DocC `///` with parameters/returns, `// MARK: -` regions, clarifying comments only.

## Text colour rule (operator rule, 2026-09-28)

**Text is white everywhere.** Use `FestivalText.primary` (`FestivalDesign/FestivalText.swift`) for titles, values, stat-tile captions, row subtitles (artist names, "N songs together"), descriptions, and empty-state or status messages. Only HIG de-emphasis uses `FestivalText.deemphasized` (muted blue-grey, ≥4.5:1 on app and card backgrounds but **fails over bright artwork** ([fluent.md](../../design/fluent.md)), so only inside opaque cards, sheets or lists): timestamps and dates, chart axis labels, text-field placeholders, and decorative glyphs (disclosure chevrons, search magnifier, clear buttons). `FestivalText.disabled` is for inactive controls. Do not use `.secondary`/`.tertiary`/`.gray` or raw `BrandTokens.textSecondary`/`textMuted` for text in feature code. Semantic colours (gold, status green/red, accent blue) are unaffected. `FestivalTextTests` pins white and the de-emphasis contrast.

Status countdowns, section-header subtitles and the tab-accessory Search button stay primary because they can sit over artwork. The native renderers must apply the semantic rule rather than raw `BrandTokens.text*` in feature code.

## New content fades in as it loads (operator rule, 2026-09-28)

Loaded content never pops in. The shared `FestivalFadeIn` policy (`Common/FadeInOnLoad.swift`) ports the web's `fadeInUp` (opacity 0 → 1 while rising 12 pt, 400 ms CSS `ease-out`, `FADE_DURATION`) and `staggerDelay` ((index + 1) × 125 ms; items past the first ~8 appear instantly unless a scope holds them for the stagger tail; same values as Android and Windows). `UKFadeIn` is the UIKit renderer; an AppKit consumer must apply the shared timings and Reduce Motion, not introduce a renderer host. The fade plays once per view lifetime, is instant under system or in-app Reduce Motion, and can be disabled in hosted snapshots (`UKFadeIn.isEnabled`). Put it on loaded content, never on a container that also holds the spinner. `AKStateView` currently supplies native loading/empty/failed/paused states, not an equivalent timed entrance; no Mac fade implementation should be inferred from UIKit or retired captures.

**Only load-time content fades (issue #30).** A lazy container (`LazyVStack`, `LazyVGrid`, `List`) builds rows as they scroll near the screen and rebuilds them after they scroll away, so a per-view fade would replay on scroll. Each page therefore limits fading to what is visible when it opens:

- Scroll pages with lazy sections (Song Detail, Leaderboards, Player Profile, Shop) use `FestivalFadeInScope` at the native content boundary. It records resting offset and closes once it moves more than 4 pt; later rows appear instantly, while a running fade finishes. Don't use the scope on appending feeds.
- List pages stagger only until the rows settle: `FadeStagger.index(_:settled:)` and `FadeStagger.settle` are renderer-free (Songs, Solo Leaderboard, Notifications, Global Search, Player Bands).
- Suggestions fades each newly loaded batch: `SuggestionsViewModel.batchGeneration`/`latestBatchIds` and `FadeStagger.batchIndexes` stagger the newest batch in display order until it settles. Earlier cards never fade again.
- Eager pages build everything at load and need nothing extra. The historical `ios_sim.py drive` still override belongs to reference tooling; UIKit's `UKFadeIn.isEnabled` is the native control. [load-transition](../../patterns/load-transition.md) owns the shared rule and guards.

## Publication changes refresh in place (issue #304)

A new score publication never pops a stack or shows a "returned to Songs" notice. The visible page runs the load-transition R3 phases (`PublicationRefreshTransition`): content out 300 ms, spinner in 150 ms and held at least 400 ms and until the page has prepared for the new generation, spinner out 500 ms, then the rebuilt page fades in, like the web `PublicationBoundary` with `useLoadPhase` timings. Preparation (for example re-reading the route's song) starts only once the old content is hidden, so a fading page never draws new data. Under system or in-app Reduce Motion every fade is an instant swap and the 400 ms hold stays. HIG: `apple-hig/references/hig/progress-indicators.md` ("Perform automatic content updates regularly; don't make people initiate every update"), `hig/accessibility.md` (Reduce Motion) and `hig/loading.md`.

- **Live updates:** `PublicationLiveConnection` (`App/`) owns one process subscription and delegates demand to native scene/window owners. `AKMainWindowController` acquires/releases one token for visible/activation and close/reopen; UIKit owns its scene demand. It uses the service's sync hint/socket plus supported publication polling and legacy fallback; it sends nothing ([service safety](../service-safety.md)). Fixture origins must explicitly select loopback, and the Debug override `FST_LIVE_PUBLICATION_UPDATES=1/0` controls live behavior. Settings → Check Publication remains an explicit fixture path.
- **Native publication boundary:** `AKSectionStack.publicationDidChange()` guards by generation, publication and account; `RouteSongRefresh` re-resolves song-valued routes against the current catalogue, replacing a changed song or showing an explicit unavailable state without popping. UIKit reloads through its own visible-page lifecycle. Songs runs `FestivalReloadGate` (issue #71), and Settings retains its publication-check status. Shared `PublicationRefreshTransition` owns timing; `AKStateView` alone is not evidence of that choreography. Native pages must never expose old content as hit-testable or accessible after hiding it.
- **VoiceOver (load-transition R9):** hiding old content would drop VoiceOver focus inside it. `Common/PublicationFocusProbe` (an inert `UIView` attached to a UIKit page) reads `UIAccessibility.focusedElement(using: .notificationVoiceOver)`; `PublicationRefreshFocus.Location` (FestivalCore) decides whether it belongs to the page (on screen, uncovered, same hierarchy and frame). Only then should a native boundary show the 44 pt heading anchor (`fst.publication.page-anchor`, "Loading new scores") and restore focus unless the reader moved elsewhere. Otherwise leave focus alone and announce once per publication via `PublicationRefreshAnnouncements`; a page claiming focus cancels it. macOS exposes no VoiceOver cursor: native Mac must announce without moving focus. UIKit's current native publication ownership and Mac's R9 behavior need explicit renderer evidence; do not infer it from retired captures. `Common/PublicationRefreshBoundary` now contains only shared announcement constants, not a renderer boundary.

## Loading indicators (operator rule)

Use `UKLoadingView` on UIKit and the canonical native Mac state owner `AKStateView`; `Common/FestivalLoadingView` and `FestivalArcMetrics` hold the shared placement and web `ArcSpinner` metrics (white arc on a 10% white track; fill 48 pt, inline 24/36/48 pt), **no visible title/subtitle**, spoken label only ([empty-error-states](../../patterns/empty-error-states.md) R6, #635). A form status row may show its text beside the small arc. `AKStateView` currently uses `NSProgressIndicator` and displays a loading title; that is an explicit native gap, not a reason to reintroduce a retired spinner. Determinate progress bars (e.g. Paths image download, feedback upload) are exempt.

## Performance

The rules in this section describe native work to preserve; the measurements below are historical renderer evidence, not current AppKit or UIKit qualification.

Measured with [`tools/apple_perf.py`](../../../tools/apple_perf.py) (live SFentonX, Mac window 1280×820, FST iPad Pro 11" simulator). Rules that keep the numbers down:

- **Continuous decoration runs on Core Animation.** The carousel (`CarouselSlotPlan`/`CarouselSlotView`, 30 fps discrete keyframes), Shop pulse (`ShopPulseLayer`/`ShopPulseClock`, 30 fps, also used for the first-run demo), marquee (`MarqueeTrackLayer`), and the Settings Service Info sweep use render-server animations, not a renderer graph per display frame. Host views reattach animations on window entry or size change (UIKit drops animations from detached/lazily realized views). A still model remains legible; native still states must draw in native views, not a retired renderer or hosted capture. HIG `motion.md`: purposeful, honours Reduce Motion.
- **Mac dimming:** `DimmedArtwork` pre-multiplies cover pixels once per cover to avoid AppKit's brighter translucent-black compositing; UIKit retains its native black layer.
- **Rows must not lay out twice.** Native lists reuse stable IDs and retain selection/anchor; measure overflowing marquees once and only update the affected row. `MarqueeTiming` supplies overflow/distance; cache pre-drawn chip bitmaps where needed. Do not write state from geometry for every row.
- **No formatter construction in row rendering:** use `ISO8601Parsing` (cached `ISO8601DateFormatter`s).
- **No gradient-styled shapes on cards or rows (issue #553).** The historical CPU-shaded shape paths were expensive on scroll. Use a native gradient view/layer cut by a solid mask (`RowCardStyle` metrics; tiny legend swatches exempt).
- **Scroll-dependent reads only where they draw something (issue #553).** Songs row masks use `PinnedHeaderEdgeFade.RowMaskDepth` near the bar; the Duo fold span is measured only while a fold exists. Do not install window-space layout observers on an eager page unless the consumer actually draws from them.

### Historical methodology

Compare mobile UIKit with the pinned external SwiftUI reference for scroll, launch and navigation using [`tools/uikit_perf.py`](../../../tools/uikit_perf.py): [testing/apple/uikit-perf.md](../../testing/apple/uikit-perf.md). The figures below are historical, not native AppKit evidence; the AppKit qualification path is [Mac performance](../../testing/apple/mac-perf.md).

| Command | Measures |
|---|---|
| `apple_perf.py build mac\|ipad [--configuration Release] [--probe]` | `--probe` = Release optimization with the `DEBUG` condition (own DerivedData), so the Debug overrides and stall monitor run on optimized code. True Release ignores `FST_DEBUG_*` and opens on the persisted page (the first-run sheet over Songs on this Mac) |
| `apple_perf.py mac\|ipad --tab songs` | Process CPU (`ps` time delta, one core = 100%) in 2 s windows over 20 s after a 20 s settle; the Mac window must be uncovered (occlusion pauses everything) |
| `… --stress` (historical Mac or pinned reference) | `FST_DEBUG_SONGS_SCROLL_STRESS` (6 rounds of animated section jumps) with `MainThreadStallMonitor`; counts units ≥ 100 ms between the pass's `marks`. Use `--fling` for UIKit. |
| `ipad [--device iphone27] --probe --fling --tab …\|--route …` | `FST_DEBUG_FLING_STRESS` (`Common/ScrollFlingStress.swift`): after 14 s, 2 rounds × 8 flings each way at 5000 pt/s with UIKit's normal deceleration, driven on the page's largest scroll view by a display link. Prints `frames` (`FrameBudgetTally`): `late` (interval > 1.5× target), `hitchMsPerS` (Apple's hitch-time ratio), `over8ms`/`over16ms` (frames whose main-thread CPU missed the 120/60 Hz budget; the sim display link runs at 60 Hz, so `over8ms` stands in for ProMotion), `meanWorkMs`, `worstWorkMs` |
| `… --sample 30` | macOS `sample` of the app for 30 s from the pass's start mark (`<label>-sample.txt` in `apple/DerivedData/perf`); count a symbol's inclusive main-thread samples to compare runs on a loaded host |
| `mac … --trace 'Time Profiler' --top 30` (or `'SwiftUI'`, `'Animation Hitches'`; xctrace cannot attach to simulator apps here) | `xctrace record --attach` for `--duration`; with `--stress` it covers the pass. `--top` lists leaf and first-app-frame symbols |

### Historical last measured (2026-10-02; retired renderer)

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
