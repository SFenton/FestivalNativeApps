# UIKit mobile renderer

> **What:** the iPhone, iPad and iPhone Duo renderer. **Read when:** writing or reviewing anything under `apple/Sources/FestivalUI/UIKit/` or `apple/Apps/iOS/`.

`FestivalDesktop` uses its native AppKit renderer. See [architecture](architecture.md) for the shared boundary and Catalyst policy.

This file retains the original 2026-10-31 lane notes for provenance. The **current** mobile owners are the UIKit seams and controllers below; the separate mobile SwiftUI app and its port workflow are retired. Historical `SwiftUI` references and “not ported” notes describe the original comparison, not unfinished shipping requirements. [UIKit architecture](../../skills/uikit-architecture/SKILL.md) is the current boundary.

## Shape

- **One universal app.** `FestivalMobile` builds UIKit with the existing `…native` bundle ID and `FST` Home Screen name. Keep the existing app resources, preferences, paths and fixture launch contract. The separate SwiftUI reference target is retired; reference work, if needed, uses a clean pinned historical checkout, not a second shipping target.
- **Where the code lives.** `apple/Sources/FestivalUI/UIKit/<Area>/`, inside `FestivalUI` so the port uses its internal models, routes and policies without making them public. Areas: `Foundation`, `Design` (the `FestivalUI/Design` components), `Common`, `Background`, `App` (root, shell, layout), `Features/<Lane>`, `Diagnostics`.
- **Every file is wrapped in `#if os(iOS)` … `#endif`**: `FestivalUI` also compiles for macOS (`swift build`, `FestivalDesktop`).
- **Every new UIKit type is prefixed `UK`** (`UKSongRowCell`, `UKSongsViewController`), so renderer types stay distinct and discoverable.
- **No SwiftUI on screen.** Never `UIHostingController`, `UIHostingConfiguration` or a SwiftUI `View` in the port, and no file under `UIKit/` imports SwiftUI. The retired reference is historical, not a live target. Colours come from `BrandUIColors` (generated beside `BrandTokens` by `tools/generate_tokens.py`). Shared models expose renderer-neutral values (`FestivalEdgeInsets`, `FestivalEdge`, `FestivalLayoutDirection`, `FestivalDynamicTypeSize` and `BrandColor` channels); native adapters belong to `UIKit/Design` or `UIKit/Common`, never to SwiftUI. Swift Charts has no UIKit API: a chart is drawn with Core Graphics / `CAShapeLayer` from the same chart model (`RankHistoryChartModel` …).

## Reuse, never fork

- **Logic is shared.** Models, loaders, policies, formatting, routes (`AppRoute`, `FestivalSection`, `FestivalTabPolicy`, `ShellPresentation`, `DeviceLayout`) and copy are used as they are. When a renderer needs a label, colour choice, state mapping or load sequence, extract it into a renderer-independent `static func` or model under the owning feature; never copy-paste logic or reintroduce a SwiftUI view.
- **Launch.** `FestivalAppSupport` owns client construction and Debug route parsing. `FestivalLaunch.resolve()` wires them into the UIKit window; `MacAppModel` does so for native Mac. `FestivalLaunchResets` owns the `FST_UI_TEST_RESET_*` resets.
- **Service rules are unchanged** (AGENTS.md, [service-safety.md](../service-safety.md)): the port calls the same `FestivalSession` / `FestivalAPI` methods, never a new endpoint.
- **Identifiers and labels are stable.** Preserve the accessibility names, states, reading order and test IDs from the reference. `FestivalMobileUITests` and `FestivalMobileIPadUITests` exercise the UIKit product; adapt selectors to the native controls without dropping behavioral assertions.
- **Element types match too.** A `UICollectionViewListCell` reads as `Cell`, not `Button`, even with the button trait: a tappable row puts its one stop on a `UKRowAccessibilityView` (`Common/UKRowAccessibilityView.swift`) over the card and sets `cell.accessibilityElements = [proxy]`, as Songs and search rows do.
- **Custom controls fire on `.touchUpInside`.** UIKit sends `.primaryActionTriggered` only from `UIButton` and other system controls, never from a plain `UIControl` subclass, so a row control listening for it does nothing when tapped (the 2026-11-01 View All, ranking and rival row failures).
- **Sheets dismiss from their presenter.** While a sheet's search field is active its page is presenting the `UISearchController`, so `page.dismiss(animated:)` closes only the search: dismiss through `navigationController?.presentingViewController`.
- **Fonts come from `UKFont`.** It scales a system font through `UIFontMetrics` and sets the base so the result is the text style's own size at the current category. Fonts that are neither preferred text styles nor scaled through `UIFontMetrics` can drop their subtree from XCUITest snapshots; `UIFontMetrics` alone runs about 20% under SwiftUI at AX5. Never feed `preferredFont(...).pointSize` into `UIFontMetrics`: that scales twice when the app launches at a large size. Use `UKFont.preferredFont` where SwiftUI's optical spacing matters to measured text fitting and wrapping: [leaderboard names](../../patterns/leaderboard-row.md) and [notification messages](../../controls/notifications/ios.md#row-formatting-issue-76).
- **Pinned parts of a stack shrink to fit.** Stack views have no intrinsic height, so hugging cannot keep a header or footer compact: give each a zero-height constraint just above the flexible part's own height request, so the scroll view (as SwiftUI's flexible `ScrollView`) takes the spare room.
- **Reload only on change.** A view the shell refreshes often (the drawer) rebuilds its controls only when their content changes; replacing a control between touch-down and touch-up loses the tap.
- **Match tools by identifier.** Pages build fresh bar items on every request; the floating tools match them by identifier and update in place, and replace a menu only when its rows change (swapping one while it opens crashes the context menu).

## Seams (orchestrator-owned)

| File | What |
|---|---|
| `UIKit/Foundation/UKContext.swift` | What SwiftUI hands down through `@Environment`: session, navigator, section, shell state, surface. Add a field here rather than a singleton. |
| `UIKit/Foundation/UKObservation.swift` | `UKObservation` / `UKObservationBag`: the port's `@Observable` binding. A closure reads observable state and writes it into views; it re-runs once per run-loop turn after anything it read changes. Cells `removeAll()` in `prepareForReuse` and bind again in `configure`. |
| `UIKit/Foundation/UKSettings.swift` | `@AppStorage` reads (same `fst.*` keys); observe `UKSettings.didChange` to follow a write. |
| `UIKit/App/UKRouteDestination.swift` | `AppRoute` / root section → controller. Lanes fill `Features/<Lane>/UK<Lane>Routes.swift` and never edit the switch. `UIViewController.ukRoute` records each pushed route. |
| `UIKit/App/UKRootViewController.swift` | The window root and `UKNavigating`; the Shell lane owns its body. |
| `apple/project.yml`, `tools/ios_sim.py` (`--app phone`, `--app ipad`) | Shipping target, journey schemes and the simulator tool. The old UIKit CLI aliases resolve to these same products. |

## Look and motion

- **Same tokens and metrics.** Spacing, radii, colours, row metrics (`LeaderboardRowMetrics` …) and motion durations come from the shared types. Never retype a number that exists as a token or metric.
- **Text.** Use `UKFont` / `UKLabel` for native Dynamic Type up to AX5 (wrap, stack, scroll); weights and monospaced digits come through `UIFontDescriptor`. Text is white (`FestivalText` rule): `BrandUIColors.textPrimary`.
- **Appearance.** Pages are dark over the shared artwork background (`overrideUserInterfaceStyle = .dark` on the shell).
- **Materials.** `UKGlassView` owns `UIGlassEffect` and its pre-26 / opaque accessibility fallbacks; content cards use `UKCardView` without blur. Follow [surface-materials](../../patterns/surface-materials.md) R2–R4, including system and in-app accessibility settings.
- **Motion.** `UKFadeIn` and native controller animators own motion; UIKit uses `UIViewPropertyAnimator` and `UIView.animate(springDuration:bounce:…)` as appropriate. Follow shared motion policies and Reduce Motion (system and `fst.accessibility.reduceMotion`).
- **Layout.** Long lists are `UICollectionView` with a compositional layout and a diffable data source (self-sizing cells, measured at the proposed width); short fixed pages may be a `UIScrollView` with `UIStackView`s. `UKSheet` owns `UISheetPresentationController`, detents and the grabber through `FestivalSheetSizing`.
- **Navigation.** Sections use FentonPlatform's `FentonNavigationController` without pop admission or custom motion, keeping the system Back and swipe. `UKRootViewController` uses `ShellPresentation` to choose phone tabs (including Search) or the flyout at regular iPad width. `UKSectionStack` supplies Festival's route cut, free-span or hinge geometry and deferred window reshaping to the shared `FentonCoverSplitViewController`. The leading list stays mounted when a full-width profile covers it, but is excluded from hit testing and accessibility.

## Tools

| Command | What |
|---|---|
| `python3 tools/ios_sim.py build` | Builds the UIKit app. |
| `python3 tools/ios_sim.py shot --tab … --route …` | Captures UIKit; a historical SwiftUI comparison required a pinned checkout, not a current second target. |
| `python3 tools/ios_sim.py uitest --only <Class>` | iPhone journeys; `--app ipad --device ipad` selects the iPad journey bundle. |
| `python3 tools/uikit_perf.py --swiftui-reference <checkout>` | Historical reference comparison only; the current renderer is UIKit ([performance](../../testing/apple/uikit-perf.md)). |

## Lanes

Historical lane assignment (2026-10-31): each lane worked in its own worktree off `claude/uikit-port` and owned its `UK<Lane>Routes.swift`. The branch and staging workflow are not current instructions; see [lanes](../../workflow/lanes.md) for current integration. The UIKit feature areas below remain useful ownership references.

| Lane | Ports | UIKit area |
|---|---|---|
| Design | `Design/`, `Common/` primitives (glass, section header, status, empty and loading states, star rating, instrument icon, marquee, edge fades, modal/sheet chrome) | `UIKit/Design`, `UIKit/Common` |
| Background | `Background/` (artwork carousel, song backdrop) | `UIKit/Background` |
| Shell | `App/Shell`, `App/Layout`, `Features/Search`, `Common/QuickLinks`, `Common/Chrome` (tabs, Search tab, drawer, iPad flyout, profile button, menus, Duo layouts) | `UIKit/App` |
| Perf | Measurement probes and the A/B tool | `UIKit/Diagnostics`, `FestivalUI/Diagnostics`, `tools/uikit_perf*` |
| Songs | `Features/Songs`, `Shop` | `UIKit/Features/Songs` |
| Song Detail | `Features/SongDetail` | `UIKit/Features/SongDetail` |
| Leaderboards | `Features/Leaderboards`, `SongLeaderboard` | `UIKit/Features/Leaderboards` |
| Profile | `Features/Profile`, `Bands`, `Statistics` | `UIKit/Features/Profile` |
| Rivals | `Features/Rivals`, `Compete`, `Suggestions` | `UIKit/Features/Rivals` |
| Settings | `Features/Settings`, `FirstRun`, `WhatsNew`, `Notifications` | `UIKit/Features/Settings` |

## Shell

Rules for `UIKit/App` (Shell lane, 2026-10-31). The shell is `UKRootViewController` (split across `+Layout`, `+Navigation`, `+Chrome`, `+Commands`), one `UKSectionStack` per section, `UKDrawerViewController`, `UKGlobalSearchViewController`, `UKRootChrome`, `UKMenuBar`, `UKWindows`, `UKQuickLinks`.

- **One shell, three layouts.** A `UITabBarController` holds the section stacks plus a trailing `UISearchTab` (`UITab` API, iOS 18+; a classic `viewControllers` fallback before). At regular iPad width (`ShellPresentation.Navigation.flyout`) it is the same controller with `setTabBarHidden(true)` and the drawer as the flyout, so each section stays alive and the responder chain keeps the menu bar working (the SwiftUI shell's reason for the same choice). Compact iPad windows and every phone, iPhone Duo included, keep the tab bar.
- **Layout is published, not read from SwiftUI.** `refreshLayout` builds `LayoutSignals` from the root view (size, size classes, safe area, `traitCollection.verticalBarEdge`, `UIHingeInteraction`, `reservedRegions(kind:)`; iOS 27.1+), applies the `FST_DEBUG_DUO_POSE` / `FST_DEBUG_DUO_WINDOW` overrides, resolves `DeviceLayout` and `ShellPresentation` and writes both into `UKShellState`. Pages read `UIViewController.ukWindowLayout` / `ukLayout` (re-classified by the pane width inside a split). The section set trails a size-class change by a run-loop turn (`ShellPresentation.applying`), the same guard against the 2026-10-04 tab-rebuild crash.
- **Duo bottom search.** Songs and Search share `UKBottomSearchField`: apply `BottomSearchFieldPlacement` inside the horizontal safe area, center on the rail Search button while the keyboard is hidden, and use the keyboard layout guide when it is visible. The magnifier is decorative and never stretched by the text field. HIG Search fields: "Place search at the bottom if there's room; this keeps priority search easy to reach" (should).
- **The `[AppRoute]` path is the navigation state.** `UKSectionStack.path` is the leading stack's routes plus the trailing pane's; `reshape` lays them out as one pushed stack or, in a landscape regular window with a list page on top, as `OnDemandSplitPolicy.cut` (leading list, trailing detail), moving page controllers between the two navigation controllers instead of rebuilding them. Rows call `navigator.selectDetail(route)` (replaces the open item); `push` appends.
- **Chrome.** Section roots get the drawer button (leading) and the bell and profile (trailing, avatar last) from `UKRootChrome.install`; pages add tools by adopting `UKPageToolsProviding` and calling `ukPageToolsDidChange()`; a pushed page that shows the account group calls `ukInstallAccountItems()`. Set the title once through `ukSetPageTitle`; the section stack reapplies `FestivalTitlePlacement` when the window changes chrome. Don't override `largeTitleDisplayMode` after this: the horizontal bar needs a leading inline title, and the Duo rail needs the page's requested mode ([page-tools-and-nav-chrome R28](../../patterns/page-tools-and-nav-chrome.md)). HIG `toolbars.md`: the leading zone includes navigation controls and the view title (should). Identifiers: `fst.shell.drawer.open`, `fst.shell.notifications`, `fst.shell.profile`, `fst.shell.drawer.*`, `fst.split.*`, `fst.global-search.*`, `fst.profile.*`.
- **Duo toolbar overflow.** Supply the native `menuRepresentation` for profile and notifications actions: More uses the named action, not the SF Symbol's fallback label. The in-bar items keep their original names, hints and imagery (HIG `designing-for-iphone-duo.md`).
- **Drawer.** Display-link driven so the scrim's cut-out follows the panel (`DrawerMotion` is the one source of timing and stage maths). The panel is `UIGlassEffect` with `UICornerConfiguration.containerConcentric` corners on iOS 26 (`UKGlassView(.overlay)` with `concentricMinimumRadius`, so it takes the Reduce Transparency and Increase Contrast fallbacks).
- **Menu bar.** `UKMenuBar.build(with:)` (called from the app delegate's `buildMenu(with:)`) sends `UKShellCommands` selectors down the responder chain; `UKRootViewController.canPerformAction` enables or disables each. Phones get the same shortcuts as `keyCommands`.
- **Refresh and Quick Links.** Refreshable pages register with `UKRefreshCommands.shared`; scrolling pages bind a `QuickLinksController` with `UKQuickLinks` (frames against the visible region below the bars, jump with the corrective re-landing pass). The bar item keeps the `UIMenu` (iPad, Duo, any navigation-bar placement, `.fixed` order); `UKQuickLinks.tool` also carries a `UKPageToolSheet`, which `UKFloatingPageToolsView` opens on tap instead (the approved iPhone variant, quick-links R5): `UKPageToolMenuViewController` in a compact `UKSheet` titled "Quick Links", close id `fst.page-tools.menu.close`, one `fst.quick-links.item.<id>` button per section (`UKRowAccessibilityView` proxy, spoken title, `.selected` on the current row, figure-space depth indent, 44 pt minimum), the instrument disc 24 pt and symbols 17 pt point size scaled along `QuickLinkLabel`'s plateau curve (`UKPageToolMenuMetrics.scaled`). Picking a row closes the sheet, then jumps. Other tools keep their inline menus. A floating button refreshes its accessibility value whenever the shell refreshes the row.

## Design primitives (Design lane)

Feature lanes build pages from these (`UIKit/Design`, `UIKit/Common`); see each type's DocC for parameters. `FST_UIKIT_GALLERY=design` (Debug) launches `UKDesignGalleryViewController`, which shows every one in its states, and `UKDesignGalleryJourneyTests` checks it.

| Historical SwiftUI reference | Current UIKit owner | Notes |
|---|---|---|
| `.font(.body.weight(…))`, `FestivalText` | `UKFont.font(_:weight:monospacedDigit:)`, `UKLabel` (white, Dynamic Type) | `UKAccentText.blue` / `.prominentFill` |
| `festivalCard`, `festivalCardCapsule`, group segments | `UKCardView(cornerRadius:segment:capsule:)` | add views to `contentView`, or `embed(_:insets:)` |
| `festivalGlass` | `UKGlassView(role,…)` | settings from `UKAccessibility`; observe with `UKAccessibilityObserver` |
| `FestivalSectionHeader`, `SectionViewAllLink`, `FestivalGlassSection`, `FestivalFootnote` | `UKSectionHeaderView`, `UKViewAllButton`, `UKGroupSectionView.setRows/setAction`, `UKFootnoteLabel` | |
| `InstrumentIcon`, `StarRating`, `DifficultyMeter` | `UKInstrumentIconView`, `UKInstrumentIconRow`, `UKStarRatingView`, `UKDifficultyMeterView` | spoken labels come from shared statics |
| `InstrumentSelector` | `UKInstrumentSelectorView` (`onSelect`, optional `panel`) | |
| `MarqueeText`, `.marqueeSync()` | `UKMarqueeLabel`, `UKMarqueeSyncGroup` | |
| `FestivalAccordion*`, `FestivalDisclosureGroup` | `UKAccordionView<Value>.follow(_:)`, `UKDisclosureGroupView` | |
| scroll-edge fades | `UKScrollEdge` (native viewport edge), `UKPinnedHeaderEdgeFade` (in-content headings only) | |
| `festivalSheet`, `FestivalModal`, `festivalModalPresentation` | `UKSheet.present(_:from:title:closeIdentifier:size:sizing:coverage:)`; pages adopt `UKModalScrollProviding` | |
| `FestivalEmptyState`, `FestivalLoadingView`, `ServiceStatusView/Inline`, `FreshnessDisclosure`, `RefreshErrorBanner` | `UKEmptyStateView`, `UKLoadingView`, `UKServiceStatusView/InlineView`, `UKFreshnessDisclosureView`, `UKRefreshErrorBanner` | fill placements take `hingeProvider` |
| `FestivalReloadGate`, `festivalFadeIn`, `ListJump` | `UKReloadGate`, `UKFadeIn.fadeIn`, `UKListJump.teleport` | |
| `festivalNavigationTitle`, `InstrumentPageTitle`, `SongHeaderText`, `SongBoardLine` | `UIViewController.ukSetPageTitle`, `UKInstrumentPageTitleView`, `UKSongHeaderTextView`, `UKSongBoardLine` | `UKSongHeaderRowView` / `UKSongBarTitleView` use `UKArtworkTileView` |
| `LeaderboardColumnSlot`, `LeaderboardRowMetrics` | `UKLeaderboardColumnSlot`, `UKLeaderboardRowMetrics` | |
| `HorizontalCarousel` | `UKHorizontalCarouselView` | |
| self-sizing rows | `UKSelfSizingCell`, `UKSelfSizing.fittingHeight(of:width:)` | |

## Settings lane (Settings, topics, Licenses, Privacy, First Run, What's New, Notifications)

Rules for `UIKit/Features/Settings` (Settings lane, 2026-10-31).

- **Settings write the same keys.** Every row writes its `fst.*` key through `UKSettingsStore` (the write side of `UKSettings`) in the representation `@AppStorage` uses: Booleans, `Double` for Leeway, the raw string for the path view and the comma-joined orders. `SettingsRegistry.resetAll()` is Reset App Settings for both apps. A row follows its key by observing `UKSettings.didChange`, so a change made elsewhere (Reset, another window, the SwiftUI app) shows at once. The in-app Reduce Motion, Increase Contrast and Reduce Transparency keys are the ones `UKAccessibility` reads.
- **Shared strings and mappings live in `SettingsCopy`** (`Features/Settings`, no SwiftUI): the Accessibility and Show Instrument Metadata descriptions, the metadata hints and disabled states, the build and service-version text. `FirstRunPresentationPolicy` owns the first-run gate context and slide choice, `AppRoute.firstRunPage` maps a route to its guide, `NotificationFlagChip.hex` the flag colours. Change them there, not in a UIKit file.
- **Rows.** A toggle is `UKSettingsToggleRow`: the row is the one accessibility element (toggle button, value `1` or `0`, label "title, description"), at least 44 pt tall, and a tap anywhere but the switch flips it; the system switch inside is decoration. A group card is `UKSettingsSection` (header above the card; an untitled card shows only the description for a topic page). A block that opens under a switch is a `UKSettingsAccordionRow`, which joins the card only while open. Both use `FestivalGroupRows.padded.separatorInset` so their decorative hairlines start at the content's leading edge ([Apple HIG Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables), use visual details to communicate grouping). The read-only title/value row is `UKSettingsValueRow` and decides inline or stacked with the shared `SettingsValueRowLayout.fitsInline` (pattern `settings-value-row`); never write another fit rule. Link rows (`UKSettingsLinkRow`) call `navigator.selectDetail(route)`, which opens beside the list where the window splits and pushes elsewhere, and show the open topic with the accent fill and bar.
- **List or page.** The root Settings page is the list where `ukSectionStack.geometry` is set (the window splits) and the long page otherwise; it rebuilds when that changes. A topic route (`.settingsTopic`) is the same controller showing one card, untitled.
- **Reorder lists** (`UKSettingsReorderList`) drag by the 44 pt grip with a zero-duration long press (the SwiftUI drag has no minimum distance), so the page's own pan scrolls everywhere else; the page scroll stops only while a row is lifted. Each row also offers Move Up and Move Down actions.
- **Sheets.** Notifications, What's New, Privacy Policy, the licence text and the first-run carousel are `UKSheet` pages with their SwiftUI close identifiers. `UKShellSheets.notificationsFactory` and `whatsNewFactory` are set by `UKSettingsRegistration.install()`, called from `UKApp.didFinishLaunching()` and from the lane's route factories (idempotent).
- **First Run is a hook, not per-page code.** `UKFirstRunHook` exchanges `viewDidAppear` and `viewDidDisappear` on `UIViewController` once and attaches a `UKFirstRunPageWatcher` to each controller that is a guide's page (a section root, or a route with `AppRoute.firstRunPage`). The watcher presents the carousel on the SwiftUI conditions, re-evaluates when the selected player or a gate setting changes, and releases the shared slot when the page goes. The first appearance of the window root starts the launch What's New flow (`UKWhatsNewLaunch`, the shared `WhatsNewLauncher`). A new page lane needs no first-run code; a page that is not a guide's page returns nil from `AppRoute.firstRunPage`. The method exchange is a stopgap (orchestrator, 2026-10-31): it runs only in the UIKit app (installed from `UKApp.didFinishLaunching` and the Settings route factories) and calls the originals, but it should become an explicit page-appearance call from `UKSectionStack` and the shell, and no other lane may add a second exchange on `UIViewController`.
- **Current native owners.** First Run uses `UKFirstRunPresentation` / `UKFirstRunDemoHosting` and the native demo views; Feedback uses `UKFeedbackFormViewController` and `UKFeedbackPhotoLibrary`, not a missing SwiftUI form; Notifications uses `UKNotificationsViewController` and `UKModalList` primitives. The older lane's “not ported” notes are not open gaps for these native surfaces.

## Rivals, Compete and Suggestions (Rivals lane)

`UIKit/Features/Rivals` ports `Features/Rivals`, `Compete` and `Suggestions`. `UKRivalsRoutes` serves the `.rivals`, `.allRivals`, `.rivalDetail`, `.rivalry`, `.compete` and `.suggestions` routes and the Rivals, Compete and Suggestions section roots.

- **One page base.** `UKRivalsPageViewController` is a transparent page over the shared backdrop: a scroll view with one vertical column, full-page states (`showLoading`, `showStatus`, `showEmpty`, `showChooseProfile`) swapped in place of it, Quick Links over the column's sections (`makeQuickLinks`, `registerQuickLink`), the leading in-list title that pins to the bar once scrolled away (`makeHeroTitle`; the bar holds a 1 pt placeholder until then and keeps the system title on the Duo vertical bar), a rebuild when the selected account or `settingsSignature` changes (the SwiftUI pages key their state by account), and the bell and profile on a pushed page (not in a sheet). Short pages are stacks in this scroll view; only Suggestions, whose list is endless, is a diffable `UICollectionView` (self-sizing cards, two columns at regular width, next page from `willDisplay`).
- **Independent hub sections.** The Rivals hub loads each instrument card independently, rendering its spinner, inline failure with Retry or rows without blocking sibling cards. `UKRivalCards` builds the shared cards (`songCard` is also Compete's rivals card), and the hub registers each visible card with Quick Links after its load.
- **Rows.** Rival rows select (`navigator.selectDetail`), View All and song rows push. `UKRivalRowView` words come from `RivalRowCopy` (shared with the SwiftUI row: the "ahead" pill shows `behindCount`). Pills use the lighter red for text only. `UKFittingStack` is `ViewThatFits(in: .horizontal)` for the song rows' two pills.
- **Shared pieces.** Compete's Top 5 row wraps the Leaderboards lane's `UKRankingRowView` (`UKRivalsRankingRow` only adds the tap and the purple band); the View All buttons are `UKPurpleActionButton` (Common/UKScoreRowParts). `UKSuggestionMetadataPill` (accuracy, season, percentile) and `UKSuggestionStatusChips` are lane-local and should merge with `UKAccuracyBadgeView` / `UKSeasonPillView` and the Songs lane's status chips; `UKRivalRowView` / `UKRivalSongRowView` are rival-specific. Do not add another copy.
- **Shelved Duo dual-source panes** (`RivalDualDetailPane`, `CompeteLeaderboardsCarousel`, `CompeteRivalsCarousel`, `SuggestionsCarouselPane`) are not ported: `DualSourcePolicy.isEnabled` is false, so `DeviceLayout` never produces `.dualSource` and the SwiftUI pages render their primary region alone. Port them with `UKHorizontalCarouselView` (`onNearEnd` pages Suggestions) if the policy is ever enabled.
- **Find Rival** pushes Rival Detail inside the sheet's own stack through `UKSheetPathNavigator`, a `UKNavigating` for any sheet that pushes routes.

## Songs and Item Shop (Songs lane)

Rules for `UIKit/Features/Songs` (`UKSongsViewController`, `UKShopViewController`, `UKSongRowView`/`UKSongRowCell`). Page specs: [songs](../../pages/songs/spec.md), [shop](../../pages/shop/spec.md).

- **One pipeline, two front ends.** What Songs shows (saved-filter decoding, Shop and score-index provenance, paused sorts and filters, the sorted rows, A–Z/Year/Duration/Shop/score groups, the notices above the rows) is `SongsPipeline` (+ `SongsSettings`, the `@AppStorage` values as one value); what one row says (score data currency, status chips versus score fields, band content, invalid-score warning, subtitle) is `SongRowPresentation`, and the profile summary words are `SongProfileSummaryText`. `SongsScreen` and `SongRowView` delegate to them, so a rule changes in one place. Add a rule there, never in a view.
- **The row is laid out by hand.** `UKSongRowView` computes one `Plan` per width (frames for art, title lines, chips, pills, Shop icons, the wide-row profile panel) and `UKSongRowCell` answers `preferredLayoutAttributesFitting` from it: no Auto Layout in a scrolling cell. The card is `UKCardView` (material, tint, 1 pt rim); title lines are plain labels that swap to a `UKMarqueeLabel` only when a line overflows (a marquee renders its text to an image). Status chips are pre-drawn bitmaps (`UKSongStatusChipsView`), cached per instrument, status, size and scale.
- **Accessibility parity.** The cell is a container: one `fst.songs.row.<id>` button element with the combined label, then (only while VoiceOver is off, so XCUITest sees what it sees on the SwiftUI row, where combined children stay addressable) the child elements (`fst.songs.metadata.*`, `fst.songs.instrument-status.*`, `fst.songs.shop-*`), then the invalid-score button and the profile-panel cards. With VoiceOver on, only the combined row, the button and the cards are exposed, so nothing is read twice.
- **Section titles.** The in-list title is a non-pinned supplementary header; once the list has scrolled, `UKSongsSectionBar` (a sibling above the list, clipped to its top) draws the current title and pushes it out for the next, and `UKPinnedHeaderEdgeFade` masks the list container below the bar's bottom edge. The A–Z rail is `UKSongSectionIndexView`; Quick Links come from `UKQuickLinks` over the header frames; far jumps teleport with `UKListJump`.
- **Forms.** Sort, Filter and Shop Filter are `UKFormViewController` pages (`UKSongsForm.swift`): grouped `UKGroupSectionView` cards of switch, radio and button rows whose closures re-read the draft (`refresh()`), presented through `UKSheet`. Constrain the scrolling form to the sheet's horizontal safe area to keep rows clear of the folded Duo rail. Radio and action rows have at least 44 pt of interactive height before decorative padding ([HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility#Mobility), should). Changes apply as they are made, as in SwiftUI. Bulk Select All / Clear All sit as the first row of an open group, not in the section header.
- **Known native differences.** The wide-row panel splits the row evenly (no iPhone Duo fold gutter); Mac keyboard rows are AppKit-owned, not a mobile port; the historical per-row stagger and Duo list-jump scroll-stress notes are not current gaps. The Filter Songs `UISearchController` is the stacked system field.


## Profile lane

Rules for `UIKit/Features/Profile` (Player profile, Statistics, Player Bands, Bands, Band Detail; 2026-10-31).

- **Shared logic.** Tiles, formatting, link decisions, identity rules and the profile load sequence live in `Features/Profile/PlayerProfileTiles.swift` (`PlayerProfileTiles`, `PlayerProfileLoader`); both front ends call them. `PlayerStatNavigator.follow(_:session:)` is the one link switch.
- **Width is passed down.** UIKit has no custom `Layout`, so width-dependent views conform to `UKWidthDependent` and the page (`UKProfileScrollViewController`) calls `prepare(width:)` before Auto Layout sizes them. `UKProfileColumnGrid` is the stat-grid / two-column / Duo-fold grid.
- **Charts.** `UKRankHistoryChartView` draws the Rank History chart with Core Graphics from `RankHistoryChartScale` / `RankHistoryPaging`; the plot is an accessibility container with one adjustable chart element (Audio Graph through `AXChart`) and three axis elements.
- **Statistics** is `UKPlayerProfileViewController` pointed at the selected player (root or pushed). The Profiles sheet is the Shell lane's `UKProfileSelection`. The dual-source graphs carousel is shelved (`DualSourcePolicy.isEnabled` is false) and not ported.
- **Songs link seam.** A tile that filters Songs saves the preset (`SongsPresetStore`), posts `UKProfileLinks.songsPresetApplied` (instrument in `userInfo`) and selects Songs; the Songs lane may instead set `UKProfileLinks.showSongsHandler`.
- **Service safety.** Calls are exactly the SwiftUI pages': `viewPlayer`, `playerInstrumentRanking`, `playerRankHistory`, `playerBandsPreview`, `playerBands`, `bandProfile`, `bandRankHistory`, `bandSongExtremes`, `catalog`. No band search, band detail by id, stats or sync-status.

## Leaderboards (Leaderboards lane)

Rules for `UIKit/Features/Leaderboards` (Leaderboards, Full Rankings incl. combo boards, Band Rankings, Song Leaderboard, Song Band Leaderboard, Score History).

- **One scaffold, one row cell.** Every board is a `UKBoardView`: a `UKReloadGate` around a compositional-layout collection view (head items, rows, tail items) with a bottom chrome stack (the player's footer, then the pager) pinned over the bottom edge, registered through `UKScrollEdge`. Rows are always `UKLeaderboardRowCell`, a segment of its column's group card (`UKCardView` + `FestivalGroupSegment`, hairline above all but the first); the cell hosts one content view chosen by `UKLeaderboardRow.Kind` (`UKRankingRowView`, `UKSongScoreRowView`, `UKSongBandCardView`, `UKScoreHistoryRowView`). Score History sets `separateCards` (each row its own card). Never add a second row cell.
- **Name columns use `ukNameHolder`.** The name marquee sits in a holder with no intrinsic width that takes the row's slack; without it the marquee's inner label (hugging 251) loses to the slots and the songs/value columns stop aligning.
- **Songs-column fit (#38)** is computed from text measurement (`UKRankingRowModels.requiredRowWidth`), not a hidden probe row, and re-run on width, column-count and text-size changes.
- **Song boards** share `UKSongBoardViewController` (song-cover backdrop through `UKBackgroundRegistration(.song)`, scroll-away header, pinned bar title, chrome). `UKSongBoardSeam.makeHeader/makePinnedTitle` exposes the header and pinned-title seam; `Common/UKSongHeaderRow.swift` owns `UKSongHeaderRowView` and `UKSongBarTitleView`. The older lane-local stand-ins were historical, not a current dependency on a SwiftUI header.
- **Paging updates the route**: a board that pages sets `ukRoute` (the shell rebuilds its path from it), the UIKit counterpart of rewriting the last `path` element.
- **Page tools** (Instrument, Rank By, Band Size, Sort, Quick Links) are `UIBarButtonItem`s with menus returned from `ukPageTools`; the band board's switcher also appears in the floating bar's pill except on the Duo vertical bar, where it is a rail item.
- **Historical gaps (2026-10-31).** The Leaderboards “Your Rank History” dual-source pane for iPhone Duo, Mac-only commands and the multi-row stacked card of a crowded trailing pane on song boards (#364) are recorded as original lane gaps, not current UIKit feature claims. Native Mac commands belong to `AKMainMenu`.

## Song Detail

Rules for `UIKit/Features/SongDetail` (Song Detail lane, 2026-10-31). Entry: `UKSongDetailViewController` (route `.songDetail`).

- **Shape.** One `UIScrollView` with a vertical stack: hero, Intensity, Score History, the instrument cards, the Duos/Trios/Quads previews. A fill spinner shows until the gate (every card's top ten, the selected player's history, the band read, the Shop feed) settles, then the page fades in with `UKFadeIn` stagger. The gate, tools and Quick Links rules are the SwiftUI page's, shared through `SongDetailPlan`, `SongDetailPageTools`, `SongDetailPreloader` and `SongBandPreviewLoader`.
- **Shared seams (renderer-independent).** `SongDetailPlan` (charts, path instruments, Quick Links order, card captions), `SongScoreHistoryChartMath` (colour ramp, date and axis labels, spoken rows, score ticks), `SongPathsLoad.swift` (`SongPathsLoadState.fetch`, `SongPathsActivation`). Change a rule there, never in the UIKit copy.
- **Cards.** `UKSongScorePreviewView` adopts the page's preload once and reloads only for a new publication, leeway or Retry. Instrument and band previews share the eager `UKProfileColumnGrid` (`HingeColumns.spec`); cards are built once, never lazily.
- **Rows are one button.** A score row with a destination is a single accessibility element (label `#2, Name, 99,800, Full combo, accuracy 98%`, hint, button trait), as VoiceOver reads the SwiftUI row. XCUITest cannot query the accuracy text inside it (`previewText` helpers in `SongDetailJourneyTests` find nothing under a UIKit button); assert the row label instead.
- **Score History chart** is Core Graphics (`UKScoreHistoryPlotView`): bars, monotone score line, axes, tap to select the nearest bar, swipe to page. One chart element plus three axis elements, the same labels as the SwiftUI chart.
- **Paths** (`UKSongPathsViewController`) reuses `SongPathsPolicy`, `PathSwitchTransition` and `SongPathsSheet`'s shared statics; panes load independently and fade through the spinner. Zoom is `UKPathImageScrollView.zoom`, 1x to 3x.
- **Shop action.** `UKSongDetailShopAction.item`: a breathing glyph (Core Animation opacity) in the navigation bar; a still image as a floating tool (floating tools draw bar items from their image); a titled `bag` item in the Duo vertical bar.
- **Debug entry.** `FST_UIKIT_DEBUG_SONGDETAIL=<songId or title>` (Debug only, `UKSongDetailDebug`, called from `UKApp`) pushes the page once the catalogue loads; the Songs lane's `FST_DEBUG_SONG` is separate.
- **Common native owners.** `Common/UKScoreRowParts.swift` (`UKAccuracyBadgeView`, `UKSeasonPillView`, `UKPurpleActionButton`, `UKLeaderboardNameView`, `UKSongLeaderboardEntryRowView`) and `Common/UKSongHeaderRow.swift` (`UKSongHeaderRowView`, `UKSongBarTitleView`) are for Song Leaderboard too.
