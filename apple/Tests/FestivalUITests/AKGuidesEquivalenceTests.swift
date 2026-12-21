#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Native guide hosting

@MainActor
private func akGuidesContext(_ session: FestivalSession) -> AKContext {
    AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: .settings)
}

@MainActor
private func akGuidesDemo(in root: NSView) -> AKFirstRunDemoView? {
    if let demo = root as? AKFirstRunDemoView { return demo }
    return root.subviews.lazy.compactMap { akGuidesDemo(in: $0) }.first
}

@MainActor
private func akGuidesControl(_ id: String, in root: NSView) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akGuidesControl(id, in: $0) }.first
}

@MainActor
private func akGuidesViewing(_ sheet: AKFirstRunSheetController) throws -> FirstRunViewing {
    try #require(Mirror(reflecting: sheet).children.first { $0.label == "viewing" }?.value as? FirstRunViewing)
}

@MainActor
private func akGuidesSettings(_ pane: SettingsPane, context: AKContext, size: CGSize) -> (AKSettingsViewController, NSWindow) {
    let page = AKSettingsViewController(context: context, pane: pane)
    page.loadView()
    let host = NSViewController()
    host.view = page.view
    return (page, akJourneyWindow(host, size: size))
}

@MainActor
private func akGuidesAssertAX(_ sheet: AKFirstRunSheetController, slide: FirstRunSlide) throws {
    let nodes = akJourneyAX(sheet.view, includeSubviews: false).filter(\.isElement)
    let title = try #require(nodes.firstIndex { $0.id == "fst.first-run.slide.title" && $0.name == slide.title })
    let detail = try #require(nodes.firstIndex {
        $0.id == "fst.first-run.slide.description" && $0.name == FirstRunCopy.mac(slide.description)
    })
    #expect(nodes[title].role == "AXStaticText")
    #expect(nodes[detail].role == "AXStaticText")
    let demo = try #require(akGuidesDemo(in: sheet.view))
    #expect(!demo.isAccessibilityElement())
    #expect(akJourneyAX(demo).isEmpty)
    let dots = try #require(akGuidesControl("fst.first-run.dots", in: sheet.view))
    let pointerDots = dots.subviews.compactMap { $0 as? NSButton }
    #expect(pointerDots.count == 2)
    #expect(pointerDots.allSatisfy { !$0.isAccessibilityElement() && $0.title.isEmpty })
    #expect(title < detail)
    #expect(akJourneyNamedControls(nodes).isEmpty)
    #expect(nodes.filter { $0.id == "fst.first-run.close" }.map(\.name) == ["Close"])
    #expect(nodes.filter { $0.id == "fst.first-run.next" }.map(\.name) == ["Next"])
}

@MainActor
@Suite("AppKit Guides equivalence", .serialized)
struct AKGuidesEquivalenceTests {
    /// Drives the attached Songs replay with the same Next and Close controls used on Duo.
    @Test(.disabled("Requires an injected session first-run store and isolated shell defaults"))
    func edgeFirstRunNextAndClose() async throws {
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: [])
        defer { fixture.terminate() }
        let session = try akJourneySession(origin: origin, account: ("fixture-player-1", "Fixture Player 1"))
        let center = session.firstRunCenter
        try #require(center.store.load().isEmpty, "First-run preferences must start isolated and empty")
        let owner = AKMainWindowController(model: MacAppModel(session: session, storage: nil, initial: .songs))
        let window = try #require(owner.window)
        window.orderOut(nil)
        window.setContentSize(NSSize(width: 951, height: 669))
        defer { owner.close() }
        let root = try #require(window.contentView)
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(root)
            return nodes.contains { $0.id == "fst.songs.row.fixture-orbit" }
                && nodes.contains { $0.id == "fst.songs.row.fixture-pulse" }
        }
        let sheet = try #require(AKSheets.replayFirstRun(page: .songs, context: owner.context) as? AKFirstRunSheetController)
        owner.presentSheet(sheet)
        let sheetWindow = try #require(window.attachedSheet)
        #expect(sheetWindow.contentViewController === sheet)
        #expect(center.activeKey == FirstRunPageKey.songs.rawValue)
        #expect(sheet.slides.count == 9 && sheet.index == 0)
        let next = try #require(akGuidesControl("fst.first-run.next", in: sheet.view) as? NSButton)
        try akJourneyPress(next)
        try #require(sheet.index == 1)
        let nodes = akJourneyReachableAX(sheet.view)
        #expect(nodes.contains { $0.id == "fst.first-run.slide.title" && $0.name == "Sort Songs" })
        #expect(nodes.contains { $0.id == "fst.first-run.dots" && $0.value == "2 of 9" })
        #expect(nodes.contains { $0.id == "fst.first-run.next" && $0.role == "AXButton" && $0.enabled })
        _ = try akJourneyBitmap(sheetWindow, name: "edge-first-run-next", reachableOnly: true)
        print("EDGE_FIRST_RUN_NEXT title=Sort Songs page=2 of 9 focus=\(String(describing: sheetWindow.firstResponder))")
        let close = try #require(akGuidesControl("fst.first-run.close", in: sheet.view) as? NSButton)
        try akJourneyPress(close)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(center.activeKey == nil)
        let seen = Set(center.store.load().keys)
        #expect(seen == Set(sheet.slides.prefix(2).map(\.id)))
        #expect(center.closedThisSession == Set(sheet.slides.map(\.id)))
        let returned = akJourneyReachableAX(root)
        #expect(returned.contains { $0.id == "fst.songs.row.fixture-orbit" && $0.role == "AXButton" })
        #expect(returned.contains { $0.id == "fst.songs.row.fixture-pulse" && $0.role == "AXButton" })
        _ = try akJourneyBitmap(window, name: "edge-first-run-dismissed", reachableOnly: true)
        print("EDGE_FIRST_RUN_CLOSED seen=\(seen.sorted()) focus=\(String(describing: window.firstResponder))")
    }

    /// Closes an attached What's New sheet and checks its private launcher store and Songs owner.
    @Test(.disabled("Requires isolated session notification and shell defaults"))
    func edgeWhatsNewClose() async throws {
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: [])
        defer { fixture.terminate() }
        let session = try akJourneySession(origin: origin, account: ("fixture-player-1", "Fixture Player 1"))
        let suite = "fst.guides.edge.changelog.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ChangelogSeenStore(defaults: defaults)
        let launcher = WhatsNewLauncher(store: store, environment: ["FST_DEBUG_WHATS_NEW": "force"],
                                        changelogHash: "edge-guides-fixture")
        let owner = AKMainWindowController(model: MacAppModel(session: session, storage: nil, initial: .songs),
                                           launcher: launcher)
        let window = try #require(owner.window)
        window.orderOut(nil)
        window.setContentSize(NSSize(width: 951, height: 669))
        defer { owner.close() }
        let root = try #require(window.contentView)
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(root)
            return nodes.contains { $0.id == "fst.songs.row.fixture-orbit" }
                && nodes.contains { $0.id == "fst.songs.row.fixture-pulse" }
        }
        try #require(launcher.resolveIfNeeded())
        try #require(launcher.claim(in: session.firstRunCenter))
        owner.fstWhatsNew(nil)
        let sheetWindow = try #require(window.attachedSheet)
        let sheet = try #require(sheetWindow.contentViewController as? AKWhatsNewSheetController)
        #expect(session.firstRunCenter.activeKey == WhatsNewGate.slotKey)
        let close = try #require(akGuidesControl("fst.whats-new.close", in: sheet.view) as? NSButton)
        #expect(akJourneyReachableAX(sheet.view).contains { $0.id == "fst.whats-new.close" && $0.role == "AXButton" })
        try akJourneyPress(close)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(session.firstRunCenter.activeKey == nil && !launcher.pending)
        #expect(store.load()?.hash == "edge-guides-fixture")
        let returned = akJourneyReachableAX(root)
        #expect(returned.contains { $0.id == "fst.songs.row.fixture-orbit" && $0.role == "AXButton" })
        #expect(returned.contains { $0.id == "fst.songs.row.fixture-pulse" && $0.role == "AXButton" })
        _ = try akJourneyBitmap(window, name: "edge-whats-new-dismissed", reachableOnly: true)
        print("EDGE_WHATS_NEW_CLOSED hash=\(store.load()?.hash ?? "missing") focus=\(String(describing: window.firstResponder))")
    }

    @Test(arguments: FirstRunPageKey.allCases)
    func everyRegisteredNativeDemoPaintsWithoutExposingItsContents(_ page: FirstRunPageKey) async throws {
        for slide in FirstRunCatalog.slides(for: page) {
            let controller = NSViewController()
            let demo = AKFirstRunDemoView(page: page, slide: slide)
            controller.view = demo
            let window = akJourneyWindow(controller, size: CGSize(width: 390, height: 300))
            defer { window.close() }
            let image = try nativeHostedImage(demo)
            let content = nativeHostedContent(image)
            #expect(content.nonBackgroundFraction > 0.01, "\(slide.id) did not paint: \(content)")
            if page == .songs {
                #expect(content.inkFraction > (slide.id == "songs-navigation" ? 0.0005 : 0.002)
                        || content.nonBackgroundFraction > 0.05, "\(slide.id): \(content)")
            }
            #expect(!demo.isAccessibilityElement(), "\(slide.id)")
            #expect(akJourneyAX(demo).isEmpty, "\(slide.id)")
        }
    }

    @Test(arguments: [
        (FirstRunPageKey.songs, "songs-sort"), (.songs, "songs-navigation"), (.songs, "songs-filter"),
        (.songInfo, "songinfo-view-all"), (.songInfo, "songinfo-paths"), (.songInfo, "songinfo-shop-button"),
        (.playerHistory, "playerhistory-sort"), (.statistics, "statistics-select-profile"),
        (.statistics, "statistics-switch-profile"), (.suggestions, "suggestions-global-filter"),
        (.suggestions, "suggestions-instrument-filter"), (.leaderboards, "leaderboards-overview"),
        (.leaderboards, "leaderboards-your-rank"), (.compete, "compete-leaderboards"),
    ])
    func realControlSlidesKeepNativeTextBeforeDotsAndNext(_ page: FirstRunPageKey, _ id: String) async throws {
        let context = akGuidesContext(try await akJourneySession())
        let slide = try #require(FirstRunCatalog.slides(for: page).first { $0.id == id })
        let other = try #require(FirstRunCatalog.slides(for: page).first { $0.id != id })
        let sheet = AKFirstRunSheetController(page: page, slides: [slide, other], context: context)
        let window = akJourneyWindow(sheet, size: CGSize(width: 520, height: 680))
        defer { sheet.onSheetClose = nil; window.close() }
        try akGuidesAssertAX(sheet, slide: slide)
        let nodes = akJourneyAX(sheet.view, includeSubviews: false).filter(\.isElement)
        let detail = try #require(nodes.firstIndex { $0.id == "fst.first-run.slide.description" })
        let dots = try #require(nodes.firstIndex { $0.id == "fst.first-run.dots" })
        let next = try #require(nodes.firstIndex { $0.id == "fst.first-run.next" })
        #expect(detail < dots && dots < next)
        #expect(nodes[dots].name == "Page" && nodes[dots].value == "1 of 2")
        #expect(nodes[next].role == "AXButton" && nodes[next].name == "Next")
        let button = try #require(akGuidesControl("fst.first-run.next", in: sheet.view) as? NSButton)
        #expect(button.frame.height >= 28 && button.frame.width >= 120)
        #expect(sheet.view.bounds.contains(button.convert(button.bounds, to: sheet.view)))
        #expect(akGuidesControl("fst.first-run.back", in: sheet.view)?.isHidden == true)
        #expect(akGuidesControl("fst.first-run.done", in: sheet.view) == nil)
    }

    @Test func nativeGuideSpecificControlsAndSamplesRemainInertAndHaveDistinctNativeParts() throws {
        let samples: [(FirstRunPageKey, String, [String])] = [
            (.songInfo, "songinfo-paths", ["Instrument", "Difficulty", "View", "Path Preview"]),
            (.playerHistory, "playerhistory-score-list", FirstRunDemoPool.ownHistory.map { $0.newScore.formatted() }),
            (.playerHistory, "playerhistory-sort", ["Sort Player Scores", "Sort By", "Score", "Sort Direction", "Descending"]),
            (.statistics, "statistics-select-profile", ["GoldStreak", "Select"]),
            (.statistics, "statistics-switch-profile", ["GoldStreak", "Switch"]),
            (.statistics, "statistics-drill-down", ["played", "gold", "accuracy", "fc"]),
            (.statistics, "statistics-percentiles", ["Percentile", "Songs", "Top 1%:3", "Top 5%:12", "Top 10%:28", "Top 25%:55", "Top 50%:89", "Top 100%:142"]),
            (.suggestions, "suggestions-global-filter", ["General"] + SuggestionCategoryType.allCases.map(\.rawValue)),
            (.suggestions, "suggestions-instrument-filter", ["Instruments", "Solo_Guitar", "Solo_Bass", "Solo_Drums", "Solo_Vocals", "Instrument-Specific", "Choose Instrument"]),
        ]
        for (page, id, parts) in samples {
            let demo = AKFirstRunDemoView(page: page, slide: try #require(FirstRunCatalog.slides(for: page).first { $0.id == id }))
            let controller = NSViewController()
            controller.view = demo
            let window = akJourneyWindow(controller, size: CGSize(width: 390, height: 300))
            defer { window.close() }
            #expect(demo.sampleParts == parts, "\(id): \(demo.sampleParts)")
            #expect(nativeHostedContent(try nativeHostedImage(demo)).nonBackgroundFraction > 0.01, "\(id)")
            #expect(!demo.isAccessibilityElement() && akJourneyAX(demo).isEmpty, "\(id)")
            let controls = demo.sampleControls
            #expect(controls.allSatisfy { $0.target == nil && $0.action == nil && !$0.isAccessibilityElement() }, "\(id)")
            if id == "songinfo-paths" {
                let picker = try #require(controls.compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == "Difficulty" })
                #expect(picker.titleOfSelectedItem == "Expert")
            }
            if id == "suggestions-instrument-filter" {
                let picker = try #require(controls.compactMap { $0 as? NSPopUpButton }.first)
                #expect(picker.itemTitles == ["Choose Instrument", "Lead", "Bass", "Drums", "Tap Vocals"])
                #expect(picker.indexOfSelectedItem == 0)
            }
        }
    }

    @Test func nativeSongInfoChartsActionsAndPercentileTablePaintTheirRealSpecimens() throws {
        for (id, title) in [("songinfo-view-all", ViewAllCta.viewAllScores),
                            ("songinfo-top-scores", ViewAllCta.viewFullLeaderboard)] {
            let demo = AKFirstRunDemoView(page: .songInfo, slide: try #require(FirstRunCatalog.slides(for: .songInfo).first { $0.id == id }))
            let controller = NSViewController()
            controller.view = demo
            let window = akJourneyWindow(controller, size: CGSize(width: 390, height: 300))
            defer { window.close() }
            #expect(demo.sampleParts.contains(title))
            let action = try #require(demo.sampleControls.compactMap { $0 as? AKViewAllButton }.first)
            #expect(action.title == title && action.target == nil && action.action == nil)
            #expect(nativeHostedContent(try nativeHostedImage(demo)).inkFraction > 0.002)
            #expect(akJourneyAX(demo).isEmpty)
        }
        let chart = AKFirstRunDemoView(page: .songInfo, slide: try #require(FirstRunCatalog.slides(for: .songInfo).first { $0.id == "songinfo-chart" }),
                                       instruments: [.bass, .drums])
        let chartController = NSViewController()
        chartController.view = chart
        let chartWindow = akJourneyWindow(chartController, size: CGSize(width: 390, height: 300))
        defer { chartWindow.close() }
        let selector = try #require(chart.sampleControls.compactMap { $0 as? NSPopUpButton }.first)
        #expect(selector.itemTitles == ["Bass", "Drums"] && selector.titleOfSelectedItem == "Bass")
        #expect(selector.target == nil && selector.action == nil && !selector.isAccessibilityElement())
        #expect(chart.sampleParts == ["Score", "Accuracy", "Full Combo", "186,200", "309,800", "438,700"])
        #expect(nativeHostedContent(try nativeHostedImage(chart)).inkFraction > 0.002)
        #expect(akJourneyAX(chart).isEmpty)

        let selection = AKFirstRunDemoView(page: .songInfo, slide: try #require(FirstRunCatalog.slides(for: .songInfo).first { $0.id == "songinfo-bar-select" }),
                                           reduceMotion: { true })
        let selectionController = NSViewController()
        selectionController.view = selection
        let selectionWindow = akJourneyWindow(selectionController, size: CGSize(width: 390, height: 300))
        defer { selectionWindow.close() }
        #expect(selection.sampleParts == ["Score", "Accuracy", "Full Combo", "9/12", "218,400", "62%", ""])
        #expect(selection.selectedDetail != nil)
        #expect(nativeHostedContent(try nativeHostedImage(selection)).inkFraction > 0.002)
        #expect(akJourneyAX(selection).isEmpty)
    }

    @Test func nativeSingleAndMultipleSlideStatesKeepTheirControlsAndSeenBoundaries() async throws {
        let context = akGuidesContext(try await akJourneySession())
        let songs = FirstRunCatalog.slides(for: .songs)
        let single = try #require(songs.first)
        let lone = AKFirstRunSheetController(page: .songs, slides: [single], context: context)
        let loneWindow = akJourneyWindow(lone, size: CGSize(width: 520, height: 680))
        defer { lone.onSheetClose = nil; loneWindow.close() }
        #expect(lone.index == 0)
        #expect(lone.context.session.firstRunCenter.activeKey == "songs")
        #expect(lone.context.session.firstRunCenter.closedThisSession.isEmpty)
        let loneViewing = try akGuidesViewing(lone)
        #expect(loneViewing.seenSlides([single]).map(\.id) == [single.id])
        #expect(akGuidesControl("fst.first-run.done", in: lone.view)?.accessibilityLabel() == "Done")
        #expect(akGuidesControl("fst.first-run.back", in: lone.view)?.isHidden == true)
        #expect(akGuidesControl("fst.first-run.dots", in: lone.view)?.isHidden == true)
        #expect(akGuidesControl("fst.first-run.next", in: lone.view) == nil)
        #expect(!akJourneyAX(lone.view).contains { $0.name == "Skip" })
        let visible = akJourneyAX(lone.view).filter { $0.id == "fst.first-run.slide.title" }
        #expect(visible.map(\.name) == [single.title])
        var calls = 0
        let original = lone.onSheetClose
        lone.onSheetClose = { calls += 1; original?() }
        #expect(calls == 0)
        let suite = "fst.guides.seen.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = FirstRunCenter(store: FirstRunSeenStore(defaults: defaults), debugMode: .normal)
        center.close(page: .songs, offered: [single], viewed: loneViewing.seenSlides([single]))
        #expect(center.store.load().keys.contains(single.id))
        #expect(calls == 0)
        let close = try #require(akGuidesControl("fst.first-run.close", in: lone.view) as? NSButton)
        try akJourneyPress(close)
        #expect(calls == 1)
        #expect(lone.context.session.firstRunCenter.activeKey == nil)
        lone.closeSheet()
        #expect(calls == 1)

        let multi = AKFirstRunSheetController(page: .songs, slides: Array(songs.prefix(3)), context: context)
        let multiWindow = akJourneyWindow(multi, size: CGSize(width: 520, height: 680))
        defer { multi.onSheetClose = nil; multiWindow.close() }
        #expect(multi.index == 0)
        var multiCalls = 0
        let multiOriginal = multi.onSheetClose
        multi.onSheetClose = { multiCalls += 1; multiOriginal?() }
        let multiViewing = try akGuidesViewing(multi)
        #expect(multiViewing.seenSlides(Array(songs.prefix(3))).map(\.id) == [single.id])
        #expect(akGuidesControl("fst.first-run.slide.title", in: multi.view)?.accessibilityLabel() == single.title)
        #expect(akGuidesControl("fst.first-run.dots", in: multi.view)?.accessibilityValue() as? String == "1 of 3")
        #expect(akGuidesControl("fst.first-run.next", in: multi.view)?.accessibilityLabel() == "Next")
        #expect(akGuidesControl("fst.first-run.back", in: multi.view)?.isHidden == true)
        #expect(akGuidesControl("fst.first-run.done", in: multi.view) == nil)
        #expect(!akJourneyAX(multi.view).contains { $0.name == "Skip" })
        #expect(multiCalls == 0)
    }

    @Test func nativeSettingsListsEveryGuideActionInOrderWithoutSlideCounts() async throws {
        let context = akGuidesContext(try await akJourneySession())
        let (page, window) = akGuidesSettings(.guides, context: context, size: CGSize(width: 720, height: 700))
        defer { window.close() }
        let nodes = akJourneyAX(page.view)
        let actions = nodes.filter { $0.id.hasPrefix("fst.settings.first-run.") }
        #expect(Set(FirstRunCenter.registeredPages.map(\.page)) == Set(FirstRunPageKey.allCases))
        #expect(FirstRunCenter.registeredPages.map(\.page) == FirstRunPageKey.allCases)
        #expect(FirstRunCenter.registeredPages.map(\.label) == FirstRunPageKey.allCases.map(\.label))
        #expect(FirstRunCenter.registeredPages.map(\.page) != FirstRunSettingsSection.settingsOrder)
        #expect(actions.map(\.id) == FirstRunSettingsSection.settingsOrder.map { "fst.settings.first-run.\($0.rawValue)" })
        #expect(actions.map(\.name) == ["Songs", "Song Info", "Statistics", "Suggestions", "Score History",
                                        "Leaderboards", "Compete", "Rivals", "Item Shop"])
        #expect(actions.allSatisfy { $0.role == "AXButton" && $0.enabled })
        #expect(nodes.contains { $0.name == "First Run Guides" })
        #expect(!nodes.contains { $0.name.localizedCaseInsensitiveContains("slide") })
        for action in actions {
            let row = try #require(akGuidesControl(action.id, in: page.view) as? AKSettingsAction)
            #expect(row.frame.height >= 28)
            let label = try #require(row.subviews.first?.subviews.compactMap { $0 as? NSTextField }.first)
            #expect(label.stringValue == "Show")
        }
    }

    @Test func nativeServiceInfoRendersUpdatingDiscoveryAndLoadingAsDistinctStates() async throws {
        let context = akGuidesContext(try await akJourneySession())
        let (page, window) = akGuidesSettings(.service, context: context, size: CGSize(width: 720, height: 700))
        defer { window.close() }
        page.renderService(.loading)
        let loading = akJourneyAX(page.view)
        #expect(loading.contains { $0.id == "fst.settings.service-info.state" && $0.value == "Loading" })
        #expect(!loading.contains { $0.id == "fst.settings.service-info.last-published" })

        page.renderService(try serviceInfoUpdatingSnapshot())
        let updating = akJourneyAX(page.view)
        #expect(updating.contains { $0.name == "Service Info" })
        #expect(updating.contains { $0.id == "fst.settings.service-info.state"
            && $0.name == "Leaderboard Service State, Scraping Leaderboard Scores" && $0.value == "Updating" })
        #expect(updating.contains { $0.id == "fst.settings.service-info.phase" && $0.name.contains("Scraping Leaderboard Scores") && $0.value.contains("42.0%") })
        #expect(updating.contains { $0.id == "fst.settings.service-info.last-published" && $0.value.contains("2026") })
        #expect(akGuidesControl("fst.settings.service-info.progress", in: page.view) != nil)

        page.renderService(try serviceInfoDiscoverySnapshot())
        let discovery = akJourneyAX(page.view)
        #expect(discovery.contains { $0.id == "fst.settings.service-info.phase" && $0.name == "Registered Player Band Discovery" && $0.value.contains("1,310 attempted this pass") && $0.value.contains("70 temporarily unavailable") })
        #expect(discovery.contains { $0.id == "fst.settings.service-info.last-published" })
        page.renderService(.loading)
        #expect(akGuidesControl("fst.settings.service-info.phase", in: page.view) == nil)
        #expect(akGuidesControl("fst.settings.service-info.last-published", in: page.view) == nil)
        #expect(akGuidesControl("fst.settings.service-info.progress", in: page.view) == nil)
    }

    @Test func nativePathChoiceExposesImageAndTextWithoutMutatingPreferences() async throws {
        let context = akGuidesContext(try await akJourneySession())
        let (page, window) = akGuidesSettings(.paths, context: context, size: CGSize(width: 720, height: 700))
        defer { window.close() }
        let choice = try #require(akGuidesControl("fst.settings.path-default-view", in: page.view) as? NSPopUpButton)
        #expect(choice.accessibilityLabel() == "CHOpt Path Default View")
        #expect(choice.itemTitles == PathDisplayMode.allCases.map(\.label))
        #expect(choice.itemTitles == ["Image", "Text"])
        #expect(choice.accessibilityValue() as? String == choice.titleOfSelectedItem)
        #expect(choice.itemArray.allSatisfy { $0.isEnabled })
        var selected: [Int] = []
        let control = AKSettingsControls.choice("CHOpt Path Default View", detail: "Path display",
                                                identifier: "fst.test.guides.path-choice",
                                                options: PathDisplayMode.allCases.map(\.label), selected: 0) {
            selected.append($0)
        }
        let popup = try #require(akGuidesControl("fst.test.guides.path-choice", in: control) as? NSPopUpButton)
        let host = NSViewController()
        host.view = control
        let popupWindow = akJourneyWindow(host, size: CGSize(width: 420, height: 80))
        defer { popupWindow.close() }
        for index in popup.itemArray.indices {
            popup.selectItem(at: index)
            #expect(popup.sendAction(popup.action, to: popup.target))
            #expect(popup.accessibilityValue() as? String == popup.itemTitles[index])
        }
        #expect(selected == [0, 1])
    }

    @Test func nativeWhatsNewKeepsItsNoteAboveASeparateBottomDismiss() async throws {
        let context = akGuidesContext(try await akJourneySession())
        let sheet = AKWhatsNewSheetController(context: context)
        let size = CGSize(width: 402, height: 600)
        let window = akJourneyWindow(sheet, size: size)
        defer { sheet.onSheetClose = nil; window.close() }
        let note = try #require(ReleaseNotes.entries.first?.sections.first?.items.first)
        let nodes = akJourneyAX(sheet.view)
        let title = try #require(nodes.firstIndex { $0.id == "fst.whats-new.close.title" })
        let item = try #require(nodes.firstIndex { $0.id == "fst.whats-new.item" && $0.name.contains(note) })
        let dismiss = try #require(nodes.firstIndex { $0.id == "fst.whats-new.dismiss" })
        #expect(title < item && item < dismiss)
        #expect(nodes[title].role == "AXHeading")
        #expect(nodes[dismiss].role == "AXButton" && nodes[dismiss].name == "Dismiss")
        #expect(!nodes.contains { $0.name == "•" })
        let button = try #require(akGuidesControl("fst.whats-new.dismiss", in: sheet.view) as? NSButton)
        let scroll = try #require(sheet.view.subviews.flatMap(\.subviews).first { $0 is NSScrollView })
        let scrollFrame = scroll.convert(scroll.bounds, to: sheet.view)
        let buttonFrame = button.convert(button.bounds, to: sheet.view)
        #expect(button.frame.height >= 32 && button.frame.width >= size.width - 41)
        #expect(abs(buttonFrame.minY - 16) <= 0.5)
        #expect(scrollFrame.minY >= buttonFrame.maxY + 11)
    }

    @Test func narrowNativeWhatsNewKeepsTheActualReleaseNoteAndDismissInsideTheSheet() async throws {
        let context = akGuidesContext(try await akJourneySession())
        let sheet = AKWhatsNewSheetController(context: context)
        let size = CGSize(width: 240, height: 700)
        let window = akJourneyWindow(sheet, size: size)
        defer { sheet.onSheetClose = nil; window.close() }
        let note = try #require(akGuidesControl("fst.whats-new.item", in: sheet.view) as? NSTextField)
        #expect(note.maximumNumberOfLines == 0)
        #expect(note.convert(note.bounds, to: sheet.view).maxX <= size.width + 0.5)
        #expect(note.frame.height > 20)
        let dismiss = try #require(akGuidesControl("fst.whats-new.dismiss", in: sheet.view) as? NSButton)
        let noteFrame = note.convert(note.bounds, to: sheet.view)
        let dismissFrame = dismiss.convert(dismiss.bounds, to: sheet.view)
        #expect(dismiss.frame.height >= 32 && dismissFrame.maxY <= sheet.view.bounds.maxY)
        #expect(noteFrame.minY >= dismissFrame.maxY + 11)
        #expect(sheet.view.bounds.contains(noteFrame) && sheet.view.bounds.contains(dismissFrame))
    }

    @Test func nativeWhatsNewUsesAnInjectedForcedLauncherAndPersistsDismissal() async throws {
        let context = akGuidesContext(try await akJourneySession())
        let suite = "fst.guides.changelog.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ChangelogSeenStore(defaults: defaults)
        let launcher = WhatsNewLauncher(store: store, environment: ["FST_DEBUG_WHATS_NEW": "force"], changelogHash: "guides-fixture")
        let sheet = AKWhatsNewSheetController(context: context, launcher: launcher)
        #expect(launcher.resolveIfNeeded())
        #expect(launcher.claim(in: context.session.firstRunCenter))
        #expect(!launcher.pending)
        let window = akJourneyWindow(sheet)
        defer { window.close() }
        #expect(context.session.firstRunCenter.activeKey == WhatsNewGate.slotKey)
        #expect(!launcher.claim(in: context.session.firstRunCenter))
        let dismiss = try #require(akGuidesControl("fst.whats-new.dismiss", in: sheet.view) as? NSButton)
        try akJourneyPress(dismiss)
        #expect(context.session.firstRunCenter.activeKey == nil)
        #expect(store.load()?.hash == "guides-fixture")
    }

    @Test func nativeGuideCataloguePoolStartsEmptyThenPublishesOnlyRealArtBearingSongs() async throws {
        let session = try await akJourneySession()
        let context = akGuidesContext(session)
        let slide = try #require(FirstRunCatalog.slides(for: .statistics).first { $0.id == "statistics-top-songs" })
        let demo = AKFirstRunDemoView(page: .statistics, slide: slide)
        let controller = NSViewController()
        controller.view = demo
        let window = akJourneyWindow(controller, size: CGSize(width: 390, height: 300))
        defer { window.close() }
        #expect(context.session.firstRunSongPool.isEmpty)
        #expect(akJourneyAX(demo).isEmpty)
        let payload = try await session.catalog()
        #expect(payload.catalog.songs.contains { $0.title == "Fixture Pulse" })
        #expect(context.session.firstRunSongPool.contains { $0.title == "Fixture Pulse" })
        #expect(context.session.firstRunSongPool.allSatisfy { !$0.isFirstRunPlaceholder && $0.albumArt?.isEmpty == false })
        #expect(akJourneyAX(demo).isEmpty)
    }
}
#endif
