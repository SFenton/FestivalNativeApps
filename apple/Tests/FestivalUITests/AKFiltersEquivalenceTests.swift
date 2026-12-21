#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Fixtures

/// Finds the native control, not an AX proxy or a view that only repeats its label.
@MainActor
private func akFiltersView(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akFiltersView($0, id) }.first
}

/// Finds one identified native button in the real form.
@MainActor
private func akFiltersButton(_ root: NSView, _ id: String) throws -> NSButton {
    try #require(akFiltersView(root, id) as? NSButton, "\(id) is not a native button")
}

/// Returns an AX node for an exact stable identifier.
@MainActor
private func akFiltersNode(_ root: NSView, _ id: String) -> AKJourneyAXNode? {
    akJourneyAX(root).first { $0.id == id }
}

/// Creates a real filter; the supplied storage stays separate from application defaults.
@MainActor
private func akFiltersForm(
    general: SongGeneralFilter = SongGeneralFilter(), player: SongPlayerScoreFilter = SongPlayerScoreFilter(),
    instrument: Instrument? = nil, visible: Set<Instrument> = [.lead, .drums],
    showShop: Bool = true, shopAvailable: Bool = true, selected: Bool = false,
    scoreAvailable: Bool = true, invalid: Bool = false, seasons: [Int] = [0],
    change: @escaping (SongGeneralFilter, SongPlayerScoreFilter, Instrument?) throws -> Void = { _, _, _ in }
) throws -> AKSongsFilterController {
    let songs = try JSONDecoder().decode([Song].self, from: Data("""
    [{"songId":"older","title":"Older","artist":"Fixture Artist","year":1994,"durationSeconds":180},
     {"songId":"newer","title":"Newer","artist":"Fixture Artist","year":2024,"durationSeconds":620}]
    """.utf8))
    return AKSongsFilterController(
        general: general, player: player, instrument: instrument, visible: visible, songs: songs,
        showShop: showShop, shopAvailable: shopAvailable, selectedPlayer: selected,
        scoreAvailable: scoreAvailable, invalid: invalid, seasons: seasons,
        apply: { general, player, instrument in try change(general, player, instrument) }
    )
}

/// Selects a native control through its accessibility action, then updates layout.
@MainActor
private func akFiltersPress(_ root: NSView, _ id: String) throws {
    let button = try akFiltersButton(root, id)
    try akJourneyPress(button)
    root.layoutSubtreeIfNeeded()
}

/// Creates isolated storage that is never `.standard`.
private func akFiltersStorage() throws -> (String, UserDefaults) {
    let suite = "fst.tests.ak-filters.\(UUID().uuidString)"
    return (suite, try #require(UserDefaults(suiteName: suite)))
}

/// Captures the real page's sheet without depending on another window's preferences.
@MainActor
private final class AKFiltersNavigator: AKNavigating {
    let context: AKContext
    var sheet: NSViewController?

    init(_ session: FestivalSession) {
        context = AKContext(model: MacAppModel(session: session, storage: nil, initial: .songs),
                            navigator: nil, visibleInstruments: [.lead, .drums])
        context.navigator = self
    }

    func push(_ route: AppRoute) {}
    func pop() {}
    func select(_ section: FestivalSection) {}
    func replaceTop(with route: AppRoute) {}
    func selectDetail(_ route: AppRoute) {}
    func closeDetail() -> Bool { false }
    func presentSheet(_ controller: NSViewController) { sheet = controller }
    func dismissSheet() { sheet = nil }
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) {}
    func showLicenses() {}
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) {}
}

/// The filter reconstructs native controls; a focused identifier must survive the replacement.
@MainActor
private func akFiltersFocus(_ window: NSWindow, _ root: NSView, _ id: String) throws {
    let button = try akFiltersButton(root, id)
    try #require(window.makeFirstResponder(button), "\(id) could not take focus")
    #expect(window.firstResponder === button)
}

/// Waits for an expanded accordion to expose its real native controls to the key loop.
@MainActor
private func akFiltersOpen(_ filter: AKSongsFilterController, _ key: String, first: String) async throws {
    let id = "fst.songs.filter.\(key)"
    let button = try akFiltersButton(filter.view, id)
    if button.state == .off { try akFiltersPress(filter.view, id) }
    try await akJourneyAwait { button.nextKeyView?.accessibilityIdentifier() == "fst.songs.filter.\(first)" }
    #expect(akFiltersNode(filter.view, id)?.value == "Expanded")
}

// MARK: - Sort and public filters

@MainActor
@Test func akFiltersSortOffersPlayerModesAndPreservesNativeSavedChoices() throws {
    let scenarios: [(SongSortMode, Bool, [SongSortMode], [SongSortMode])] = [
        (.title, true, SongSortMode.catalogueModes, []),
        (.lastPlayed, false, SongsPipeline.catalogueSortModes(hasPlayer: true), []),
        (.title, true, SongsPipeline.catalogueSortModes(hasPlayer: true), SongSortMode.singleChartModes),
        (.maxScoreDiff, false, SongsPipeline.catalogueSortModes(hasPlayer: true), SongSortMode.singleChartModes),
        (.score, true, SongsPipeline.catalogueSortModes(hasPlayer: true), [.score]),
    ]
    for (mode, ascending, modes, chartModes) in scenarios {
        var applied: (SongSortMode, Bool)?
        let sort = AKSongsSortController(mode: mode, ascending: ascending, modes: modes,
                                         instrumentModes: chartModes, shopAvailable: true,
                                         identifier: "fst.songs.sort") { applied = ($0, $1) }
        let window = akJourneyWindow(sort, size: CGSize(width: 340, height: 470))
        defer { window.close() }
        let nodes = akJourneyAX(sort.view)
        for choice in SongSortMode.playerModes {
            let id = "fst.songs.sort.mode.\(choice.rawValue)"
            #expect(nodes.contains { $0.id == id } == modes.contains(choice), "\(mode) \(choice)")
            if modes.contains(choice) {
                let button = try akFiltersButton(sort.view, id)
                #expect(button.title == choice.label && button.state == (choice == mode ? .on : .off))
                #expect(akFiltersNode(sort.view, id)?.name == choice.label)
            }
        }
        #expect(nodes.contains { $0.id == "fst.songs.sort.player-mode" } == !chartModes.isEmpty)
        for choice in chartModes {
            let id = "fst.songs.sort.player-mode.\(choice.rawValue)"
            let button = try akFiltersButton(sort.view, id)
            #expect(button.title == choice.label && button.state == (choice == mode ? .on : .off))
            #expect(akFiltersNode(sort.view, id)?.name == choice.label)
        }
        #expect(akFiltersNode(sort.view, "fst.songs.sort.direction.\(ascending ? "ascending" : "descending")")?.selected == true)
        try akFiltersPress(sort.view, "fst.songs.sort.reset")
        #expect(applied?.0 == .title && applied?.1 == true)
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }
}

@MainActor
@Test func akFiltersSortShopVisibilityAvailabilityAndSavedDirection() throws {
    for width in [340, 560] {
        for (shown, available) in [(false, false), (true, false), (true, true), (false, true)] {
            let modes = SongSortMode.catalogueModes.filter { $0 != .shop || shown }
            let sort = AKSongsSortController(mode: .shop, ascending: false, modes: modes, instrumentModes: [],
                                             shopAvailable: available, identifier: "fst.songs.sort") { _, _ in }
            let window = akJourneyWindow(sort, size: CGSize(width: width, height: 470))
            defer { window.close() }
            let button = akFiltersView(sort.view, "fst.songs.sort.mode.shop") as? NSButton
            #expect((button != nil) == shown)
            if let button {
                #expect(button.title == "Item Shop" && button.state == .on && button.isEnabled == available)
                #expect(button.bounds.width > 100 && button.bounds.height >= 20)
                #expect(akFiltersNode(sort.view, "fst.songs.sort.mode.shop")?.enabled == available)
            }
            #expect(akFiltersNode(sort.view, "fst.songs.sort.direction.descending")?.selected == true)
            #expect(akFiltersNode(sort.view, "fst.songs.sort.direction.ascending")?.selected == false)
        }
    }
}

@MainActor
@Test(arguments: [true, false])
func akFiltersAnonymousGeneralAXOrderAndShopVisibility(showShop: Bool) throws {
    let filter = try akFiltersForm(showShop: showShop)
    let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 640))
    defer { window.close() }
    let ids = ["general", "year", "duration"] + (showShop ? ["shop"] : []) + ["double-bass", "reset"]
    let expected = ids.map { "fst.songs.filter.\($0)" }
    let reachable = akJourneyReachableAX(filter.view)
    let nodes = reachable.filter { expected.contains($0.id) }
    #expect(nodes.map(\.id) == expected)
    #expect(nodes.first?.role == "AXHeading")
    let spoken = reachable.map(\.name)
    let general = try #require(spoken.firstIndex(of: "General"))
    let detail = try #require(spoken.firstIndex(of: "General filters that apply to all songs."))
    let year = try #require(spoken.firstIndex(of: "Year"))
    #expect(general < detail && detail < year)
    for node in nodes.dropFirst().dropLast() {
        #expect(node.role == "AXDisclosureTriangle" && node.value == "Collapsed" && node.enabled)
    }
    #expect(nodes.last?.name == "Reset Filters")
    #expect(!reachable.contains { $0.id.contains(".score") || $0.id.contains(".instrument") })
    #expect(akJourneyNamedControls(reachable).isEmpty)
}

@MainActor
@Test func akFiltersRestrictedGeneralOptionsReadWithStateAndAXPressApplies() throws {
    let general = SongGeneralFilter(excludedDecades: [1990], excludedDurations: [10],
                                    shop: .availableOnly, doubleBassUnsupported: false)
    var saved = general
    let filter = try akFiltersForm(general: general, shopAvailable: false) { value, _, _ in saved = value }
    let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 840))
    defer { window.close() }
    let ids = ["year", "year.1990", "year.2020", "duration", "duration.2", "duration.3",
               "duration.10", "shop", "shop-available", "shop-unavailable",
               "double-bass", "double-bass.supported", "double-bass.unsupported", "reset"]
        .map { "fst.songs.filter.\($0)" }
    let nodes = akJourneyAX(filter.view).filter { ids.contains($0.id) }
    #expect(nodes.map(\.id) == ids)
    let frames = try ids.map { id in
        let button = try akFiltersButton(filter.view, id)
        return button.convert(button.bounds, to: filter.view)
    }
    #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.maxY > $1.maxY })
    for key in ["year", "duration"] {
        #expect(akFiltersNode(filter.view, "fst.songs.filter.\(key).all")?.name == "Select All, \(key.capitalized)")
        #expect(akFiltersNode(filter.view, "fst.songs.filter.\(key).none")?.name == "Clear All, \(key.capitalized)")
    }
    for id in ["year", "duration", "shop", "double-bass"] {
        let button = try akFiltersButton(filter.view, "fst.songs.filter.\(id)")
        #expect(button.state == .on && button.accessibilityValue() as? String == "Expanded")
        #expect(button.accessibilityHelp()?.isEmpty == false)
    }
    for (id, state) in [("year.1990", false), ("year.2020", true), ("duration.2", true),
                        ("duration.3", true), ("duration.10", false), ("shop-available", true),
                        ("shop-unavailable", false), ("double-bass.supported", true),
                        ("double-bass.unsupported", false)] {
        let button = try akFiltersButton(filter.view, "fst.songs.filter.\(id)")
        #expect(button.state == (state ? .on : .off))
        #expect(akFiltersNode(filter.view, "fst.songs.filter.\(id)")?.value == (state ? "1" : "0"))
    }
    #expect(akJourneyAX(filter.view).contains {
        $0.name == "Item Shop filters need matching public Songs and Shop data."
    })
    try akFiltersPress(filter.view, "fst.songs.filter.double-bass.unsupported")
    #expect(saved.doubleBassUnsupported && saved.doubleBassSupported)
    #expect(try akFiltersButton(filter.view, "fst.songs.filter.double-bass.unsupported").state == .on)
    try akFiltersPress(filter.view, "fst.songs.filter.year.none")
    #expect(saved.excludedDecades == [1990, 2020])
    try akFiltersPress(filter.view, "fst.songs.filter.year.all")
    #expect(saved.excludedDecades.isEmpty)
    try akFiltersPress(filter.view, "fst.songs.filter.reset")
    #expect(saved == SongGeneralFilter())
    #expect(akJourneyNamedControls(akJourneyAX(filter.view)).isEmpty)
}

@MainActor
@Test func akFiltersSavedShopChoicesRemainDistinctFromFeedAvailability() throws {
    for (show, feed, available, unavailable) in [
        (true, true, true, false), (true, true, false, true),
        (true, false, true, false), (false, true, true, false),
    ] {
        let general = SongGeneralFilter(shop: SongShopFilter(available: available, unavailable: unavailable))
        let filter = try akFiltersForm(general: general, showShop: show, shopAvailable: feed)
        let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 640))
        defer { window.close() }
        #expect((akFiltersNode(filter.view, "fst.songs.filter.shop") != nil) == show)
        if show {
            #expect(try akFiltersButton(filter.view, "fst.songs.filter.shop-available").state == (available ? .on : .off))
            #expect(try akFiltersButton(filter.view, "fst.songs.filter.shop-unavailable").state == (unavailable ? .on : .off))
        }
        #expect(akJourneyAX(filter.view).contains {
            $0.name == "Item Shop filters need matching public Songs and Shop data."
        } == (show && !feed))
    }
}

@MainActor
@Test func akFiltersAXPressOpensDoubleBassAndReportsTheAppliedCheck() async throws {
    var saved = SongGeneralFilter()
    let filter = try akFiltersForm { general, _, _ in saved = general }
    let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 640))
    defer { window.close() }
    let group = "fst.songs.filter.double-bass"
    #expect(akFiltersView(filter.view, "\(group).unsupported") == nil)
    try akFiltersPress(filter.view, group)
    try await akJourneyAwait { akFiltersView(filter.view, group)?.nextKeyView?.accessibilityIdentifier() == "\(group).supported" }
    #expect(akFiltersNode(filter.view, group)?.value == "Expanded")
    let option = try akFiltersButton(filter.view, "\(group).unsupported")
    #expect(option.accessibilityLabel() == "No Double Bass Support" && option.state == .on)
    try akFiltersPress(filter.view, "\(group).unsupported")
    #expect(!saved.doubleBassUnsupported && saved.doubleBassSupported)
    #expect(akFiltersNode(filter.view, "\(group).unsupported")?.value == "0")
    try akFiltersPress(filter.view, "fst.songs.filter.reset")
    #expect(saved == SongGeneralFilter())
    #expect(akFiltersNode(filter.view, "\(group).unsupported")?.value == "1")
}

@MainActor
@Test func akFiltersNativeHintRemainsReadableAtNarrowAndWideSizes() throws {
    var heights: [CGFloat] = []
    for width in [260, 600] {
        let filter = try akFiltersForm()
        let window = akJourneyWindow(filter, size: CGSize(width: width, height: 640))
        defer { window.close() }
        let group = try akFiltersButton(filter.view, "fst.songs.filter.double-bass")
        #expect(group.accessibilityLabel() == "Double Bass")
        #expect(group.accessibilityHelp() == "Filter songs that have or don't have double bass charts for Pro Drums.")
        let frame = group.convert(group.bounds, to: filter.view)
        #expect(frame.width >= group.fittingSize.width && frame.height >= 28)
        #expect(frame.minX >= 0 && frame.maxX <= CGFloat(width) + 0.5)
        let hint = try #require(akFiltersView(filter.view, "fst.songs.filter.double-bass.hint") as? NSTextField)
        let rect = hint.convert(hint.bounds, to: filter.view)
        #expect(rect.width >= CGFloat(width) - 60, "\(frame) and \(rect) inside \(filter.view.bounds)")
        #expect(hint.stringValue == group.accessibilityHelp())
        #expect(rect.minX >= 0 && rect.maxX <= CGFloat(width) && rect.maxY <= frame.minY)
        heights.append(rect.height)
        #expect(akJourneyNamedControls(akJourneyAX(filter.view)).isEmpty)
    }
    #expect(heights[0] > heights[1] * 1.3)
}

// MARK: - Selected-player filters

@MainActor
@Test func akFiltersPlayerAXOrderAndSavedChartBuckets() async throws {
    let saved = SongPlayerScoreFilter().showingOnlyStars(6).settingPercentile(0, included: false)
    for instrument in [Instrument?.none, .lead] {
        let filter = try akFiltersForm(player: saved, instrument: instrument, selected: true)
        let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 840))
        defer { window.close() }
        let general = ["general", "year", "duration", "shop", "double-bass", "score-sections"]
            .map { "fst.songs.filter.\($0)" }
        let nodes = akJourneyAX(filter.view).filter { general.contains($0.id) }
        #expect(nodes.map(\.id) == general)
        #expect(akJourneyAX(filter.view).filter { $0.id.hasPrefix("fst.songs.filter.") }.last?.id == "fst.songs.filter.done")
        #expect(akFiltersNode(filter.view, "fst.songs.filter.reset") != nil)
        let order = akJourneyAX(filter.view).map(\.id)
        let score = try #require(order.firstIndex(of: "fst.songs.filter.score-sections"))
        let reset = try #require(order.firstIndex(of: "fst.songs.filter.reset"))
        #expect(score < reset)
        #expect((akFiltersNode(filter.view, "fst.songs.filter.stars") != nil) == (instrument != nil))
        #expect((akFiltersNode(filter.view, "fst.songs.filter.percentile") != nil) == (instrument != nil))
        guard instrument != nil else { continue }
        for key in ["stars", "percentile"] {
            let id = "fst.songs.filter.\(key)"
            #expect(akFiltersNode(filter.view, id)?.value == "Expanded")
            try akFiltersPress(filter.view, id)
            #expect(akFiltersNode(filter.view, id)?.value == "Collapsed")
            try akFiltersPress(filter.view, id)
            try await akJourneyAwait { akFiltersView(filter.view, id)?.nextKeyView?.accessibilityIdentifier() == "\(id).all" }
        }
        for (id, state) in [("stars.6", true), ("stars.5", false), ("percentile.0", false), ("percentile.1", true)] {
            let button = try akFiltersButton(filter.view, "fst.songs.filter.\(id)")
            #expect(button.state == (state ? .on : .off))
            #expect(akFiltersNode(filter.view, "fst.songs.filter.\(id)")?.value == (state ? "1" : "0"))
        }
    }
}

@MainActor
@Test(arguments: [true, false])
func akFiltersPlayerScoreAXOrderSavedValuesAndAvailability(available: Bool) async throws {
    let saved = SongPlayerScoreFilter(hasScores: [.lead, .drums])
        .settingOverThreshold(.lead, enabled: true)
    let filter = try akFiltersForm(player: saved, selected: true, scoreAvailable: available, invalid: true)
    let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 840))
    defer { window.close() }
    let kinds = ["missingScores", "hasScores", "missingFCs", "hasFCs", "overThreshold"]
    let ids = kinds.map { "fst.songs.filter.score.global.\($0)" }
    let nodes = akJourneyAX(filter.view).filter { ids.contains($0.id) }
    #expect(nodes.map(\.id) == ids)
    #expect(nodes.map(\.name) == ["Missing Scores", "Has Scores", "Missing FCs", "Has FCs", "Over CHOpt Threshold"])
    #expect(nodes.allSatisfy { $0.role == "AXCheckBox" && $0.enabled == available })
    #expect(nodes.map(\.value) == ["0", "1", "0", "0", "0"])
    if !available {
        #expect(akJourneyAX(filter.view).contains {
            $0.name == "Score filters need published player scores from the current Songs catalogue."
        })
    }
    try akFiltersPress(filter.view, "fst.songs.filter.score.instrument.Solo_Guitar")
    let chart = try akFiltersButton(filter.view, "fst.songs.filter.score.chart.Solo_Guitar.overThreshold")
    let body = try #require(chart.superview?.superview as? AKAccordionView)
    try await akJourneyAwait { body.interactive }
    #expect(chart.state == .on && chart.isEnabled == available)
    #expect(chart.accessibilityLabel() == "Lead Over CHOpt Threshold")
    if available {
        let global = "fst.songs.filter.score.global.hasScores"
        let lead = "fst.songs.filter.score.chart.Solo_Guitar.hasScores"
        try akFiltersPress(filter.view, lead)
        #expect(akFiltersNode(filter.view, global)?.value == "0")
        try akFiltersPress(filter.view, global)
        #expect(akFiltersNode(filter.view, lead)?.value == "1")
    }
}

@MainActor
@Test(arguments: [true, false])
func akFiltersThresholdIsConditionalAndFollowsHasFCs(invalid: Bool) throws {
    let filter = try akFiltersForm(player: SongPlayerScoreFilter(hasScores: [.lead]),
                                  selected: true, invalid: invalid)
    let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 840))
    defer { window.close() }
    let nodes = akJourneyAX(filter.view).filter { $0.id.hasPrefix("fst.songs.filter.score.global.") }
    #expect(nodes.map(\.name) == ["Missing Scores", "Has Scores", "Missing FCs", "Has FCs"]
        + (invalid ? ["Over CHOpt Threshold"] : []))
    let threshold = akFiltersNode(filter.view, "fst.songs.filter.score.global.overThreshold")
    #expect((threshold != nil) == invalid)
    if let threshold { #expect(threshold.role == "AXCheckBox" && threshold.enabled) }
}

@MainActor
@Test func akFiltersGlobalAndPerChartChoicesRebuildTheFocusedControlAndKeepHiddenCharts() async throws {
    let hidden = SongPlayerScoreFilter(missingScores: [.bass], hasScores: [.bass],
        missingFCs: [.bass], hasFCs: [.bass], overThreshold: [.bass])
    var saved = hidden
    let filter = try akFiltersForm(player: hidden, selected: true, invalid: true) { _, value, _ in saved = value }
    let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 840))
    defer { window.close() }
    let prefix = "fst.songs.filter.score"
    try await akFiltersOpen(filter, "score-sections", first: "score.global.missingScores")
    #expect(akFiltersView(filter.view, "\(prefix).instrument.Solo_Bass") == nil)
    let kinds: [(String, SongScoreFilterKind?)] =
        SongScoreFilterKind.allCases.map { ($0.rawValue, Optional($0)) } + [("overThreshold", nil)]
    for (index, item) in kinds.enumerated() {
        let (raw, kind) = item
        let global = "\(prefix).global.\(raw)"
        let lead = "\(prefix).chart.Solo_Guitar.\(raw)"
        let drums = "\(prefix).chart.Solo_Drums.\(raw)"
        let nextGlobal = index + 1 < kinds.count ? "\(prefix).global.\(kinds[index + 1].0)"
            : "\(prefix).instrument.Solo_Guitar"
        let nextChart = index + 1 < kinds.count ? "\(prefix).chart.Solo_Guitar.\(kinds[index + 1].0)"
            : "\(prefix).instrument.Solo_Drums"
        func choice(_ chart: Instrument) -> Bool {
            if let kind { return saved.contains(kind, for: chart) }
            return saved.containsOverThreshold(chart)
        }
        func state(_ id: String) -> Bool { akFiltersNode(filter.view, id)?.value == "1" }
        #expect(!state(global) && choice(.bass))
        try akFiltersFocus(window, filter.view, global)
        try akFiltersPress(filter.view, global)
        #expect(choice(.lead) && choice(.drums) && choice(.bass))
        #expect(state(global))
        #expect(akFiltersNode(filter.view, global)?.role == "AXCheckBox")
        #expect(window.firstResponder === akFiltersView(filter.view, global))
        #expect(try akFiltersButton(filter.view, global).nextKeyView?.accessibilityIdentifier() == nextGlobal)
        try await akFiltersOpen(filter, "score.instrument.Solo_Guitar", first: "score.chart.Solo_Guitar.missingScores")
        try await akFiltersOpen(filter, "score.instrument.Solo_Drums", first: "score.chart.Solo_Drums.missingScores")
        #expect(state(lead) && state(drums))
        #expect(akFiltersNode(filter.view, lead)?.name == (raw == "overThreshold" ? "Lead Over CHOpt Threshold" : kind?.label(for: .lead)))
        #expect(akFiltersNode(filter.view, drums)?.name == (raw == "overThreshold" ? "Drums Over CHOpt Threshold" : kind?.label(for: .drums)))
        let previous = try akFiltersButton(filter.view, lead)
        try akFiltersFocus(window, filter.view, lead)
        try akFiltersPress(filter.view, lead)
        #expect(!choice(.lead) && choice(.drums) && choice(.bass))
        #expect(!state(global) && !state(lead) && state(drums))
        #expect(previous !== akFiltersView(filter.view, lead))
        #expect(window.firstResponder === akFiltersView(filter.view, lead))
        #expect(akFiltersNode(filter.view, lead)?.enabled == true)
        #expect(try akFiltersButton(filter.view, lead).nextKeyView?.accessibilityIdentifier() == nextChart)
        try akFiltersFocus(window, filter.view, drums)
        try akFiltersPress(filter.view, drums)
        #expect(!choice(.lead) && !choice(.drums) && choice(.bass))
        #expect(!state(global) && !state(lead) && !state(drums))
        #expect(window.firstResponder === akFiltersView(filter.view, drums))
        try akFiltersFocus(window, filter.view, global)
        try akFiltersPress(filter.view, global)
        #expect(state(global) && state(lead) && state(drums) && choice(.bass))
        try akFiltersPress(filter.view, global)
        #expect(!state(global) && !state(lead) && !state(drums) && choice(.bass))
    }
    let leadGroup = "\(prefix).instrument.Solo_Guitar"
    try akFiltersFocus(window, filter.view, leadGroup)
    try akFiltersPress(filter.view, leadGroup)
    try await akJourneyAwait { akFiltersView(filter.view, leadGroup)?.nextKeyView?.accessibilityIdentifier() == "\(prefix).instrument.Solo_Drums" }
    #expect(window.firstResponder === akFiltersView(filter.view, leadGroup))
    #expect(akFiltersNode(filter.view, leadGroup)?.value == "Collapsed")
    try await akFiltersOpen(filter, "score.instrument.Solo_Guitar", first: "score.chart.Solo_Guitar.missingScores")
    #expect(window.firstResponder === akFiltersView(filter.view, leadGroup))
    #expect(saved == hidden)
    #expect(akJourneyNamedControls(akJourneyAX(filter.view)).isEmpty)
}

@MainActor
@Test func akFiltersSelectedChartBucketsApplyBulkChoicesAndRestoreFocus() async throws {
    var saved = SongPlayerScoreFilter()
    var selected: Instrument?
    let filter = try akFiltersForm(selected: true, seasons: [1, 2, 0]) { _, player, instrument in
        saved = player; selected = instrument
    }
    let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 840))
    defer { window.close() }
    #expect(akFiltersNode(filter.view, "fst.songs.filter.instrument.all")?.value == "1")
    #expect(akFiltersView(filter.view, "fst.songs.filter.stars") == nil)
    let instrument = "fst.songs.filter.instrument.Solo_Guitar"
    try akFiltersFocus(window, filter.view, instrument)
    try akFiltersPress(filter.view, instrument)
    #expect(selected == .lead && window.firstResponder === akFiltersView(filter.view, instrument))
    #expect(akFiltersNode(filter.view, instrument)?.value == "1")
    #expect(akFiltersNode(filter.view, "fst.songs.filter.instrument.all")?.value == "0")
    let buckets: [(SongBucketKind, [Int], Int)] = [
        (.season, [1, 2, 0], 2), (.percentile, SongPercentileBucket.keys, 10),
        (.stars, SongStarsBucket.keys, 6), (.intensity, SongIntensityBucket.keys, 7),
    ]
    for (kind, keys, choice) in buckets {
        let group = kind.rawValue
        try await akFiltersOpen(filter, group, first: "\(group).all")
        let ids = ["\(group).all", "\(group).none"] + keys.map { "\(group).\($0)" }
        let native = akJourneyAX(filter.view).filter { node in ids.contains { node.id == "fst.songs.filter.\($0)" } }
        #expect(native.map(\.id) == ids.map { "fst.songs.filter.\($0)" })
        #expect(native.first?.name == "Select All, \(group.capitalized)")
        #expect(native.dropFirst().first?.name == "Clear All, \(group.capitalized)")
        #expect(native.dropFirst(2).allSatisfy { $0.role == "AXCheckBox" && $0.enabled && $0.value == "1" })
        try akFiltersPress(filter.view, "fst.songs.filter.\(group).\(choice)")
        #expect(saved.excluded(kind) == [choice])
        #expect(akFiltersNode(filter.view, "fst.songs.filter.\(group).\(choice)")?.value == "0")
        let clear = "fst.songs.filter.\(group).none"
        try akFiltersFocus(window, filter.view, clear)
        let previous = try akFiltersButton(filter.view, clear)
        try akFiltersPress(filter.view, clear)
        #expect(saved.excluded(kind) == Set(keys))
        #expect(previous !== akFiltersView(filter.view, clear))
        #expect(window.firstResponder === akFiltersView(filter.view, clear))
        #expect(keys.allSatisfy { akFiltersNode(filter.view, "fst.songs.filter.\(group).\($0)")?.value == "0" })
        let all = "fst.songs.filter.\(group).all"
        try akFiltersFocus(window, filter.view, all)
        try akFiltersPress(filter.view, all)
        #expect(saved.excluded(kind).isEmpty)
        #expect(window.firstResponder === akFiltersView(filter.view, all))
        #expect(keys.allSatisfy { akFiltersNode(filter.view, "fst.songs.filter.\(group).\($0)")?.value == "1" })
    }
    try akFiltersPress(filter.view, "fst.songs.filter.stars.6")
    #expect(saved.excludedStars == [6])
    let drums = "fst.songs.filter.instrument.Solo_Drums"
    try akFiltersFocus(window, filter.view, drums)
    try akFiltersPress(filter.view, drums)
    #expect(selected == .drums && saved.excludedStars == [6])
    #expect(window.firstResponder === akFiltersView(filter.view, drums))
    #expect(akFiltersNode(filter.view, "fst.songs.filter.stars.6")?.value == "0")
    try akFiltersPress(filter.view, "fst.songs.filter.instrument.all")
    #expect(selected == nil && saved.excludedStars == [6])
    #expect(akFiltersView(filter.view, "fst.songs.filter.stars") == nil)
    let reset = "fst.songs.filter.reset"
    try akFiltersFocus(window, filter.view, reset)
    try akFiltersPress(filter.view, reset)
    #expect(saved == SongPlayerScoreFilter() && selected == nil)
    #expect(window.firstResponder === akFiltersView(filter.view, reset))
    #expect(akJourneyNamedControls(akJourneyAX(filter.view)).isEmpty)
}

@MainActor
@Test func akFiltersUnavailableBucketsStayNamedDisabledAndDoNotApply() async throws {
    let player = SongPlayerScoreFilter(excludedStars: [6], excludedSeasons: [2])
    var commits = 0
    let filter = try akFiltersForm(player: player, instrument: .lead, selected: true,
                                   scoreAvailable: false, seasons: [1, 2, 0]) { _, _, _ in commits += 1 }
    let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 840))
    defer { window.close() }
    let keys = ["season", "percentile", "stars", "intensity"]
    for key in keys {
        let button = try akFiltersButton(filter.view, "fst.songs.filter.\(key)")
        if button.state == .off { try akFiltersPress(filter.view, "fst.songs.filter.\(key)") }
        try await akJourneyAwait { button.state == .on && akFiltersView(filter.view, "fst.songs.filter.\(key).all") != nil }
        let bulk = try akFiltersButton(filter.view, "fst.songs.filter.\(key).all")
        let body = try #require(bulk.superview?.superview as? AKAccordionView)
        try await akJourneyAwait { body.interactive }
        for action in ["all", "none"] {
            let id = "fst.songs.filter.\(key).\(action)"
            #expect(try akFiltersButton(filter.view, id).isEnabled == false)
            #expect(akFiltersNode(filter.view, id)?.enabled == false)
        }
        let id = "fst.songs.filter.\(key).\(["season": 2, "percentile": 0, "stars": 6, "intensity": 1][key] ?? 0)"
        #expect(try akFiltersButton(filter.view, id).isEnabled == false)
        #expect(akFiltersNode(filter.view, id)?.role == "AXCheckBox")
        #expect(akFiltersNode(filter.view, id)?.enabled == false)
        #expect(akFiltersNode(filter.view, id)?.value == (key == "season" || key == "stars" ? "0" : "1"))
    }
    #expect(commits == 0)
    #expect(akJourneyAX(filter.view).contains {
        $0.name == "Score filters need published player scores from the current Songs catalogue."
    })
}

@MainActor
@Test func akFiltersToolbarAppliesPersistsReopensAndResetsTheNativeSheet() async throws {
    let (suite, storage) = try akFiltersStorage()
    defer { storage.removePersistentDomain(forName: suite) }
    let preferences = PagePreferenceStore(defaults: storage)
    let session = try await akJourneySession(player: true)
    let navigator = AKFiltersNavigator(session)
    let page = AKSongsViewController(context: navigator.context, preferences: preferences)
    let pageWindow = akJourneyWindow(page, size: CGSize(width: 760, height: 620))
    defer { pageWindow.close() }
    try await akJourneyAwait {
        session.playerLoadState == .available
            && page.toolbarActions.contains { $0.identifier.rawValue == "fst.songs.filter" && $0.isEnabled }
            && akJourneyAX(page.view).contains { $0.id == "fst.songs.row.fixture-pulse" }
    }
    func present() throws -> AKSongsFilterController {
        let action = try #require(page.toolbarActions.first { $0.identifier.rawValue == "fst.songs.filter" })
        #expect(action.title == "Filter" && action.isEnabled)
        #expect(NSApplication.shared.sendAction(action.action, to: page, from: nil))
        return try #require(navigator.sheet as? AKSongsFilterController)
    }
    let first = try present()
    let window = akJourneyWindow(first, size: CGSize(width: 560, height: 840))
    defer { window.close() }
    try akFiltersPress(first.view, "fst.songs.filter.instrument.Solo_Guitar")
    #expect(preferences.value(PagePreferences.songsInstrument) == .lead)
    try await akFiltersOpen(first, "score-sections", first: "score.global.missingScores")
    try akFiltersPress(first.view, "fst.songs.filter.score.global.hasFCs")
    #expect(try SongPlayerScoreFilter.decodeSaved(preferences.value(PagePreferences.songsPlayerScoreFilter)).hasFCs == [.lead, .drums])
    try await akFiltersOpen(first, "stars", first: "stars.all")
    try akFiltersPress(first.view, "fst.songs.filter.stars.6")
    #expect(try SongPlayerScoreFilter.decodeSaved(preferences.value(PagePreferences.songsPlayerScoreFilter)).excludedStars == [6])
    try await akFiltersOpen(first, "year", first: "year.all")
    try akFiltersPress(first.view, "fst.songs.filter.year.2020")
    #expect(try SongGeneralFilter.decodeSaved(preferences.value(PagePreferences.songsGeneralFilter)).excludedDecades == [2020])
    #expect(page.toolbarActions.first { $0.identifier.rawValue == "fst.songs.filter" }?.accessibilityValue?.contains("Year filter") == true)
    #expect(akJourneyAX(first.view).contains { $0.id == "fst.songs.filter.done" && $0.role == "AXButton" })
    window.close()
    navigator.dismissSheet()

    let reopened = try present()
    let second = akJourneyWindow(reopened, size: CGSize(width: 560, height: 840))
    defer { second.close() }
    #expect(akFiltersNode(reopened.view, "fst.songs.filter.instrument.Solo_Guitar")?.value == "1")
    #expect(akFiltersNode(reopened.view, "fst.songs.filter.score.global.hasFCs")?.value == "1")
    #expect(akFiltersNode(reopened.view, "fst.songs.filter.stars.6")?.value == "0")
    #expect(akFiltersNode(reopened.view, "fst.songs.filter.year.2020")?.value == "0")
    #expect(akFiltersNode(reopened.view, "fst.songs.filter.score-sections")?.value == "Expanded")
    #expect(akFiltersNode(reopened.view, "fst.songs.filter.stars")?.value == "Expanded")
    try akFiltersPress(reopened.view, "fst.songs.filter.reset")
    #expect(try SongPlayerScoreFilter.decodeSaved(preferences.value(PagePreferences.songsPlayerScoreFilter)) == SongPlayerScoreFilter())
    #expect(try SongGeneralFilter.decodeSaved(preferences.value(PagePreferences.songsGeneralFilter)) == SongGeneralFilter())
    #expect(preferences.value(PagePreferences.songsInstrument) == nil)
    #expect(akFiltersNode(reopened.view, "fst.songs.filter.instrument.all")?.value == "1")
    #expect(akFiltersNode(reopened.view, "fst.songs.filter.score.global.hasFCs")?.value == "0")
    #expect(akFiltersView(reopened.view, "fst.songs.filter.stars") == nil)
    #expect(page.toolbarActions.first { $0.identifier.rawValue == "fst.songs.filter" }?.accessibilityValue == "No filters")
}

@MainActor
@Test func akFiltersSaveFailureRemainsExplicitUntilTheNextApply() async throws {
    var failure = true
    var saved = SongPlayerScoreFilter()
    let filter = try akFiltersForm(selected: true) { _, player, _ in
        if failure { throw FestivalAPIError.invalidResource }
        saved = player
    }
    let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 840))
    defer { window.close() }
    try await akFiltersOpen(filter, "score-sections", first: "score.global.missingScores")
    try akFiltersPress(filter.view, "fst.songs.filter.score.global.hasScores")
    let error = try #require(akFiltersView(filter.view, "fst.songs.filter.save-error") as? NSTextField)
    #expect(!error.isHidden && error.stringValue == "Could not save: \(FestivalAPIError.invalidResource.localizedDescription)")
    #expect(akFiltersNode(filter.view, "fst.songs.filter.save-error")?.name == error.stringValue)
    #expect(saved == SongPlayerScoreFilter())
    #expect(akFiltersNode(filter.view, "fst.songs.filter.score.global.hasScores")?.value == "1")
    failure = false
    try akFiltersPress(filter.view, "fst.songs.filter.score.global.hasFCs")
    #expect(error.isHidden && error.stringValue.isEmpty)
    #expect(akFiltersNode(filter.view, "fst.songs.filter.save-error") == nil)
    #expect(saved.hasScores == [.lead, .drums] && saved.hasFCs == [.lead, .drums])
    try akFiltersPress(filter.view, "fst.songs.filter.reset")
    #expect(saved == SongPlayerScoreFilter())
}

@MainActor
@Test func akFiltersSiblingFormsKeepUniqueRowsAndActionableReset() throws {
    var shop = ShopOfferFilter()
    let shopForm = AKShopFilterController(filter: shop) { shop = $0 }
    let shopWindow = akJourneyWindow(shopForm, size: CGSize(width: 420, height: 360))
    defer { shopWindow.close() }
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    var suggestions = SuggestionFilterSettings.defaults()
    let suggestionsForm = AKSuggestionsFilterController(applied: suggestions, instruments: [.lead, .bass],
        context: AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil)) { suggestions = $0 }
    let suggestionsWindow = akJourneyWindow(suggestionsForm, size: CGSize(width: 560, height: 640))
    defer { suggestionsWindow.close() }
    for (form, prefix) in [(shopForm.view, "fst.shop.filter."), (suggestionsForm.view, "fst.suggestions.filter.")] {
        let nodes = akJourneyAX(form).filter { $0.id.hasPrefix(prefix) }
        let ids = nodes.map(\.id)
        #expect(ids.filter { $0 == prefix + "form" }.count == 1, "\(ids)")
        #expect(Set(ids).count == ids.count && Set(ids).count > 3, "\(ids)")
        #expect(akFiltersNode(form, prefix + "reset")?.role == "AXButton")
        #expect(akFiltersNode(form, prefix + "reset")?.name == "Reset Filters")
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }
    try akFiltersPress(shopForm.view, "fst.shop.filter.new")
    #expect(!shop.new)
    try akFiltersPress(shopForm.view, "fst.shop.filter.reset")
    #expect(shop == ShopOfferFilter())
    try akFiltersPress(suggestionsForm.view, "fst.suggestions.filter.reset")
    #expect(!suggestions.isActive())
}

@MainActor
@Test func akFiltersNativeDeselectRestoresToolbarAndOpensAnonymousSheet() async throws {
    let (suite, storage) = try akFiltersStorage()
    defer { storage.removePersistentDomain(forName: suite) }
    let client = try FestivalAPI(baseURL: try await RivalsMockService.shared.baseURL(), transport: URLSessionHTTPTransport())
    storage.set(Data(#"{"accountId":"fixture-player-1","displayName":"Fixture Player 1"}"#.utf8),
                forKey: SelectedPlayerIdentity.storageKey)
    let session = FestivalSession(factory: { client }, selectionStorage: storage)
    let preferences = PagePreferenceStore(defaults: storage)
    preferences.set(PagePreferences.songsPlayerScoreFilter, try SongPlayerScoreFilter(hasScores: [.lead]).encoded())
    let model = MacAppModel(session: session, storage: nil, initial: .songs)
    let owner = AKMainWindowController(model: model, rootFactory: { section, context in
        if section == .songs { return AKSongsViewController(context: context, preferences: preferences) }
        return AKRouteDestination.root(for: section, context: context)
    })
    let window = try #require(owner.window)
    defer { withExtendedLifetime(owner) { window.close() } }
    let root = try #require(window.contentView)
    window.setContentSize(NSSize(width: 760, height: 620))
    root.layoutSubtreeIfNeeded()
    try await akJourneyAwait {
        guard let toolbar = window.toolbar else { return false }
        return session.playerLoadState == .available
            && toolbar.items.contains { $0.itemIdentifier.rawValue == "fst.songs.filter" && $0.isEnabled }
            && akJourneyAX(root).contains { $0.id == "fst.songs.row.fixture-pulse" }
    }
    #expect(session.selectedPlayer != nil)
    let toolbar = try #require(window.toolbar)
    let sort = try #require(toolbar.items.first { $0.itemIdentifier.rawValue == "fst.songs.sort" }?.view as? NSButton)
    let filter = try #require(toolbar.items.first { $0.itemIdentifier.rawValue == "fst.songs.filter" }?.view as? NSButton)
    #expect(sort.accessibilityLabel() == "Sort" && filter.accessibilityLabel() == "Filter")
    #expect(filter.accessibilityValue() as? String == "1 player score check")
    session.deselectPlayer()
    try await akJourneyAwait {
        session.selectedPlayer == nil && sort.accessibilityValue() as? String == "Title, ascending"
            && filter.accessibilityValue() as? String == "No filters"
    }
    #expect(sort.isEnabled && filter.isEnabled)
    #expect(akJourneyAX(sort).first?.role == "AXButton" && akJourneyAX(filter).first?.role == "AXButton")
    let rows = akJourneyAX(root).filter { $0.id.hasPrefix("fst.songs.row.") && $0.role == "AXButton" }
    #expect(rows.allSatisfy { $0.isElement && $0.enabled && !$0.name.isEmpty })
    #expect(rows.map(\.id) == [
        "fst.songs.row.fixture-orbit", "fst.songs.row.fixture-pulse",
    ], "\(rows)")
    let orbit = try #require(akFiltersView(root, "fst.songs.row.fixture-orbit"))
    let pulse = try #require(akFiltersView(root, "fst.songs.row.fixture-pulse"))
    #expect(orbit.convert(orbit.bounds, to: root).maxY > pulse.convert(pulse.bounds, to: root).maxY)
    #expect(!akJourneyAX(root).contains {
        $0.name.localizedCaseInsensitiveContains("paused") || $0.id.hasSuffix("paused")
    })
    try akJourneyPress(filter)
    try await akJourneyAwait { window.attachedSheet?.contentViewController is AKSongsFilterController }
    let sheet = try #require(window.attachedSheet)
    defer { if window.attachedSheet === sheet { window.endSheet(sheet) } }
    let content = try #require(sheet.contentView)
    let groups = ["year", "duration", "shop", "double-bass"].map { "fst.songs.filter.\($0)" }
    #expect(akJourneyAX(content).filter { groups.contains($0.id) }.map(\.id) == groups)
    #expect(groups.allSatisfy { akFiltersNode(content, $0)?.value == "Collapsed" })
    #expect(!akJourneyAX(content).contains { $0.id.contains(".score") || $0.id == "fst.songs.filter.instrument" })
    let actions = akJourneyAX(content).filter { $0.id.hasPrefix("fst.songs.filter.") }
    #expect(actions.filter { $0.id != "fst.songs.filter.done" }.last?.id == "fst.songs.filter.reset")
}

@MainActor
@Test func akFiltersDeselectClearsIsolatedSavedPlayerChoicesAndInstrument() async throws {
    let (suite, storage) = try akFiltersStorage()
    defer { storage.removePersistentDomain(forName: suite) }
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: URLSessionHTTPTransport())
    let session = FestivalSession(factory: { client }, selectionStorage: storage)
    _ = try await session.catalog()
    let identity = PlayerSearchResult(accountId: "fixture-player-1", displayName: "Fixture Player 1")
    try session.selectPlayer(identity, from: try await session.viewPlayer(identity))
    let preferences = PagePreferenceStore(defaults: storage)
    preferences.set(PagePreferences.songsSort, SongsSortPreference(mode: .score, ascending: false))
    preferences.set(PagePreferences.songsInstrument, .lead)
    let saved = SongPlayerScoreFilter(hasScores: [.lead], excludedIntensities: [6])
    preferences.set(PagePreferences.songsPlayerScoreFilter, try saved.encoded())
    preferences.set(PagePreferences.songsGeneralFilter, try SongGeneralFilter(shop: .availableOnly).encoded())
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil)
    let page = AKSongsViewController(context: context, preferences: preferences)
    let window = akJourneyWindow(page)
    defer { window.close() }
    func rows() -> [String] {
        page.view.layoutSubtreeIfNeeded()
        return akJourneyAX(page.view).filter { $0.role == "AXButton" && $0.id.hasPrefix("fst.songs.row.") }.map(\.id)
    }
    try await akJourneyAwait { rows() == ["fst.songs.row.fixture-pulse"] }
    session.deselectPlayer()
    try await akJourneyAwait { rows() == ["fst.songs.row.fixture-orbit", "fst.songs.row.fixture-pulse"] }
    #expect(!akJourneyAX(page.view).contains { $0.name.localizedCaseInsensitiveContains("paused") })
    #expect(session.songSettingsResetRevision == 1)
    #expect(preferences.value(PagePreferences.songsSort) == SongsSortPreference())
    #expect(preferences.value(PagePreferences.songsInstrument) == nil)
    #expect(try SongPlayerScoreFilter.decodeSaved(preferences.value(PagePreferences.songsPlayerScoreFilter)) == SongPlayerScoreFilter())
    #expect(try SongGeneralFilter.decodeSaved(preferences.value(PagePreferences.songsGeneralFilter)) == SongGeneralFilter())
}
#endif
