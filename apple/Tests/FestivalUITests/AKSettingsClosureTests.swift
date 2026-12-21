#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Native Settings closure

@MainActor
private final class AKSettingsClosureNavigator: AKNavigating {
    let context: AKContext
    var settings: [(SettingsPane, SettingsTopic?)] = []
    var popped = 0

    init(_ session: FestivalSession) {
        context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                            section: .settings, surface: .settingsWindow)
        context.navigator = self
    }

    func push(_ route: AppRoute) {}
    func pop() { popped += 1 }
    func select(_ section: FestivalSection) {}
    func replaceTop(with route: AppRoute) {}
    func selectDetail(_ route: AppRoute) {}
    func closeDetail() -> Bool { false }
    func presentSheet(_ controller: NSViewController) {}
    func dismissSheet() {}
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) { settings.append((pane, topic)) }
    func showLicenses() {}
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) {}
}

@MainActor
private struct AKSettingsClosureHost {
    let suite: String
    let preferences: UserDefaults
    let navigator: AKSettingsClosureNavigator

    init(selected: Bool = false) throws {
        suite = "fst.tests.ak-settings-closure.\(UUID().uuidString)"
        preferences = try #require(UserDefaults(suiteName: suite))
        if selected {
            preferences.set(Data(#"{"accountId":"fixture-player-1","displayName":"Fixture Player 1"}"#.utf8),
                             forKey: SelectedPlayerIdentity.storageKey)
        }
        let session = FestivalSession(factory: { throw URLError(.unsupportedURL) }, selectionStorage: preferences)
        navigator = AKSettingsClosureNavigator(session)
    }

    func remove() { preferences.removePersistentDomain(forName: suite) }

    func pane(_ pane: SettingsPane, topic: SettingsTopic? = nil, surface: AKSurface = .settingsWindow,
              size: CGSize = CGSize(width: 860, height: 720), buildInfo: [String: Any]? = nil) -> (AKSettingsViewController, NSWindow) {
        let controller = AKSettingsViewController(context: navigator.context.with(surface: surface), pane: pane, topic: topic,
                                                  preferences: preferences, buildInfo: buildInfo)
        return (controller, akJourneyWindow(controller, size: size))
    }
}

@MainActor
private func akSettingsClosureView(_ id: String, _ root: NSView) throws -> NSView {
    try #require(AKSettingsControls.find(id, in: root), "\(id)")
}

@MainActor
private func akSettingsClosureValue(_ id: String, _ root: NSView) throws -> Bool {
    let value = try #require(try akSettingsClosureView(id, root).accessibilityValue() as? NSNumber)
    return value.boolValue
}

@MainActor
private func akSettingsClosurePress(_ id: String, _ root: NSView) throws {
    #expect(try akSettingsClosureView(id, root).accessibilityPerformPress())
}

@MainActor
private func akSettingsClosureFields(_ root: NSView) -> [NSTextField] {
    ((root as? NSTextField).map { [$0] } ?? []) + root.subviews.flatMap(akSettingsClosureFields)
}

@MainActor
private func akSettingsClosureButtons(_ root: NSView) -> [NSButton] {
    ((root as? NSButton).map { [$0] } ?? []) + root.subviews.flatMap(akSettingsClosureButtons)
}

@MainActor
private func akSettingsClosureMove(_ field: MetadataField, _ action: String, _ root: NSView) throws {
    let row = try akSettingsClosureView("fst.settings.song-row-order.\(field.rawValue)", root)
    let move = try #require(row.accessibilityCustomActions()?.first { $0.name == action })
    #expect(move.handler?() == true)
}

@MainActor
private func akSettingsClosureOrder(_ store: UserDefaults) -> [MetadataField] {
    MetadataField.savedSongRowOrder(store.string(forKey: "fst.settings.songRowVisualOrder") ?? "")
}

@MainActor
@Suite(.serialized)
struct AKSettingsClosureTests {
    @Test func ranksAreLiveAfterPathsAndPersistWithoutMutatingStandard() throws {
        let host = try AKSettingsClosureHost()
        defer { host.remove() }
        let (paths, pathsWindow) = host.pane(.paths)
        defer { pathsWindow.close() }
        let filter = try akSettingsClosureView("fst.settings.filter-invalid-scores", paths.view)
        let link = try akSettingsClosureView("fst.settings.experimental-ranks.from-paths", paths.view)
        let nodes = akJourneyAX(paths.view)
        let filterIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.filter-invalid-scores" })
        let linkIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.experimental-ranks.from-paths" })
        #expect(filterIndex < linkIndex)
        #expect(link.accessibilityRole() == .button && link.accessibilityLabel() == "Leaderboard Ranks")
        #expect(link.convert(link.bounds, to: paths.view).maxY < filter.convert(filter.bounds, to: paths.view).minY)
        #expect(link.accessibilityPerformPress())
        #expect(host.navigator.settings.count == 1)
        #expect(host.navigator.settings.first?.0 == .general && host.navigator.settings.first?.1 == .leaderboard)
        let (general, generalWindow) = host.pane(.general)
        defer { generalWindow.close() }
        let switchRow = try akSettingsClosureView("fst.settings.experimental-ranks", general.view)
        #expect(switchRow.accessibilityRole() == .checkBox && switchRow.accessibilityLabel() == "Enable Experimental Leaderboard Ranks")
        #expect(switchRow.isAccessibilityEnabled())
        #expect(try akSettingsClosureValue("fst.settings.experimental-ranks", general.view) == false)
        try akSettingsClosurePress("fst.settings.experimental-ranks", general.view)
        #expect(host.preferences.bool(forKey: ExperimentalRanks.storageKey))
        #expect(try akSettingsClosureValue("fst.settings.experimental-ranks", general.view))
        let (reopened, reopenedWindow) = host.pane(.general, topic: .leaderboard)
        defer { reopenedWindow.close() }
        #expect(try akSettingsClosureValue("fst.settings.experimental-ranks", reopened.view))
        try akSettingsClosurePress("fst.settings.experimental-ranks", reopened.view)
        #expect(!host.preferences.bool(forKey: ExperimentalRanks.storageKey))
        #expect(try akSettingsClosureValue("fst.settings.experimental-ranks", reopened.view) == false)
    }

    @Test(arguments: [false, true])
    func iconSwitchPersistsAndBothMotionSettingsKeepTheRevealedOrderReachable(reduceMotion: Bool) throws {
        let host = try AKSettingsClosureHost(selected: true)
        defer { host.remove() }
        host.preferences.set(false, forKey: "fst.accessibility.reduceMotion")
        let (songs, window) = host.pane(.songs)
        defer { window.close() }
        #expect(try akSettingsClosureValue("fst.settings.show-instrument-icons", songs.view))
        try akSettingsClosurePress("fst.settings.show-instrument-icons", songs.view)
        #expect(!host.preferences.bool(forKey: "fst.settings.showInstrumentIcons"))
        #expect(try akSettingsClosureValue("fst.settings.show-instrument-icons", songs.view) == false)
        let list = try #require(akSettingsClosureView("fst.settings.song-row-order", songs.view) as? AKSettingsReorder)
        #expect(list.isHiddenOrHasHiddenAncestor)
        let (general, generalWindow) = host.pane(.general)
        defer { generalWindow.close() }
        #expect(try akSettingsClosureValue("fst.settings.reduce-motion", general.view) == false)
        if reduceMotion { try akSettingsClosurePress("fst.settings.reduce-motion", general.view) }
        #expect(host.preferences.bool(forKey: "fst.accessibility.reduceMotion") == reduceMotion)
        #expect(try akSettingsClosureValue("fst.settings.reduce-motion", general.view) == reduceMotion)
        for (key, id) in [("fst.accessibility.disableAnimatedArtwork", "fst.settings.disable-artwork-animation"),
                          ("fst.accessibility.moreContrast", "fst.settings.more-contrast"),
                          ("fst.accessibility.lessTransparency", "fst.settings.less-transparency")] {
            try akSettingsClosurePress(id, general.view)
            #expect(host.preferences.bool(forKey: key))
            #expect(try akSettingsClosureValue(id, general.view))
        }
        try akSettingsClosurePress("fst.settings.enable-visual-order", songs.view)
        #expect(host.preferences.bool(forKey: "fst.settings.enableVisualOrder"))
        #expect(!list.isHiddenOrHasHiddenAncestor)
        let nodes = akJourneyAX(songs.view)
        let switchIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.enable-visual-order" })
        let headingIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.song-row-order.section" })
        let rowIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.song-row-order.score" })
        #expect(switchIndex < headingIndex && headingIndex < rowIndex)
        let rowIDs = MetadataField.defaultSongRowOrder.map { "fst.settings.song-row-order.\($0.rawValue)" }
        #expect(nodes.filter { rowIDs.contains($0.id) }.map(\.id) == rowIDs)
        #expect(nodes.filter { rowIDs.contains($0.id) }.map(\.name) == MetadataField.defaultSongRowOrder.map(\.reorderLabel))
        #expect(nodes.filter { rowIDs.contains($0.id) }.allSatisfy { $0.role == "AXStaticText" && $0.isElement })
        #expect(nodes.filter { $0.id == "fst.settings.song-row-order.section" }.count == 1)
        #expect(try akSettingsClosureValue("fst.settings.enable-visual-order", songs.view))
        if reduceMotion { #expect(list.layer?.animationKeys()?.isEmpty != false) }
        let (reopened, reopenedWindow) = host.pane(.songs)
        defer { reopenedWindow.close() }
        #expect(try akSettingsClosureValue("fst.settings.enable-visual-order", reopened.view))
        #expect(try akSettingsClosureValue("fst.settings.show-instrument-icons", reopened.view) == false)
        #expect(try akSettingsClosureValue("fst.settings.reduce-motion", general.view) == reduceMotion)
    }

    @Test func shopAndLastInstrumentGuardUseIsolatedPreferences() throws {
        let host = try AKSettingsClosureHost(selected: true)
        defer { host.remove() }
        let (general, generalWindow) = host.pane(.general)
        defer { generalWindow.close() }
        let highlights = try akSettingsClosureView("fst.settings.shop-highlights", general.view)
        #expect(highlights.isAccessibilityEnabled())
        try akSettingsClosurePress("fst.settings.hide-shop", general.view)
        #expect(host.preferences.bool(forKey: "fst.settings.hideShop"))
        #expect(!highlights.isAccessibilityEnabled())
        #expect(!host.preferences.bool(forKey: "fst.settings.disableShopHighlighting"))
        #expect(!highlights.accessibilityPerformPress())
        #expect(!host.preferences.bool(forKey: "fst.settings.disableShopHighlighting"))
        try akSettingsClosurePress("fst.settings.hide-shop", general.view)
        #expect(highlights.isAccessibilityEnabled())
        let (songs, songsWindow) = host.pane(.songs)
        defer { songsWindow.close() }
        for instrument in Instrument.allCases where instrument != .lead {
            try akSettingsClosurePress("fst.settings.instrument.\(instrument.rawValue)", songs.view)
        }
        let last = try akSettingsClosureView("fst.settings.instrument.Solo_Guitar", songs.view)
        #expect(last.accessibilityRole() == .checkBox && !last.isAccessibilityEnabled())
        #expect(try akSettingsClosureValue("fst.settings.instrument.Solo_Guitar", songs.view))
        #expect(!last.accessibilityPerformPress())
        #expect(SettingsRegistry.value(for: "fst.settings.showLead", in: host.preferences) == .bool(true))
        #expect(host.preferences.object(forKey: "fst.settings.showLead") == nil)
        #expect(try akSettingsClosureValue("fst.settings.instrument.Solo_Guitar", songs.view))
        #expect(["Bass", "Drums", "Vocals", "ProLead", "ProBass", "Karaoke", "ProCymbals", "ProDrums"]
            .allSatisfy { host.preferences.object(forKey: "fst.settings.show\($0)") as? Bool == false })
    }

    @Test func reorderActionsPersistVisiblePositionsAndRetainHiddenFieldsInTheTopic() async throws {
        let host = try AKSettingsClosureHost(selected: true)
        defer { host.remove() }
        host.preferences.set(true, forKey: "fst.settings.enableVisualOrder")
        let (songs, window) = host.pane(.songs, size: CGSize(width: 1100, height: 720))
        defer { window.close() }
        let list = try #require(akSettingsClosureView("fst.settings.song-row-order", songs.view) as? AKSettingsReorder)
        let first = try #require(list.arrangedSubviews.first)
        #expect(first.accessibilityCustomActions()?.map(\.name) == ["Move Down"])
        try akSettingsClosureMove(.score, "Move Down", songs.view)
        #expect(Array(akSettingsClosureOrder(host.preferences).prefix(2)) == [.percentage, .score])
        songs.view.layoutSubtreeIfNeeded()
        #expect(list.arrangedSubviews[1] === first)
        #expect(first.frame.width >= 200 && first.frame.width == list.frame.width)
        let up = try #require(akSettingsClosureButtons(first).first { $0.title == "Move Up" })
        #expect(up.isEnabled && up.bounds.height >= AKSettingsControls.minimumTarget)
        try akJourneyPress(up)
        #expect(akSettingsClosureOrder(host.preferences) == MetadataField.defaultSongRowOrder)
        songs.view.layoutSubtreeIfNeeded()
        #expect(list.arrangedSubviews.first === first && first.frame.width >= 200)
        try akSettingsClosurePress("fst.settings.metadata.season", songs.view)
        #expect(!list.arrangedSubviews.contains { $0.accessibilityIdentifier() == "fst.settings.song-row-order.season" })
        try akSettingsClosureMove(.score, "Move Down", songs.view)
        #expect(Array(akSettingsClosureOrder(host.preferences).prefix(2)) == [.percentage, .score])
        #expect(akSettingsClosureOrder(host.preferences).last == .season)
        #expect(list.arrangedSubviews.map { $0.accessibilityValue() as? String } == (1...7).map { "\($0) of 7" })
        let (topic, topicWindow) = host.pane(.songs, topic: .songRowOrder, surface: .page)
        defer { topicWindow.close() }
        let topicScore = try akSettingsClosureView("fst.settings.song-row-order.score", topic.view)
        try akSettingsClosureMove(.percentage, "Move Down", topic.view)
        #expect(Array(akSettingsClosureOrder(host.preferences).prefix(2)) == [.score, .percentage])
        #expect(akSettingsClosureOrder(host.preferences).last == .season)
        let rows = try #require(akSettingsClosureView("fst.settings.song-row-order", topic.view) as? AKSettingsReorder).arrangedSubviews
        topic.view.layoutSubtreeIfNeeded()
        #expect(rows.first === topicScore)
        #expect(rows.map { $0.accessibilityValue() as? String } == (1...7).map { "\($0) of 7" })
        #expect(rows.allSatisfy { $0.frame.height >= 44 && $0.frame.width >= 200 })
    }

    @Test func disabledTopicReadsANoteAndNoActiveReorderRows() throws {
        let host = try AKSettingsClosureHost()
        defer { host.remove() }
        let (topic, window) = host.pane(.songs, topic: .songRowOrder, surface: .page)
        defer { window.close() }
        let note = try akSettingsClosureView("fst.settings.song-row-order.disabled", topic.view)
        #expect(!note.isHiddenOrHasHiddenAncestor && note.accessibilityRole() == .staticText)
        #expect(note.accessibilityLabel() == "Enable Independent Song Row Visual Order to reorder these fields.")
        let list = try #require(akSettingsClosureView("fst.settings.song-row-order", topic.view) as? AKSettingsReorder)
        #expect(list.isHiddenOrHasHiddenAncestor)
        #expect(!akJourneyAX(topic.view).contains { $0.id == "fst.settings.song-row-order.score" })
    }

    @Test func reorderLabelsWrapAtNarrowWidthWithoutClippingActions() throws {
        let host = try AKSettingsClosureHost(selected: true)
        defer { host.remove() }
        host.preferences.set(true, forKey: "fst.settings.enableVisualOrder")
        let (songs, window) = host.pane(.songs, size: CGSize(width: 220, height: 900))
        defer { window.close() }
        let list = try #require(akSettingsClosureView("fst.settings.song-row-order", songs.view) as? AKSettingsReorder)
        let season = try #require(akSettingsClosureFields(akSettingsClosureView("fst.settings.song-row-order.season", songs.view)).first)
        let font = NSFont.systemFont(ofSize: 28)
        season.font = font
        songs.view.layoutSubtreeIfNeeded()
        #expect(season.frame.height > font.pointSize * 1.5)
        #expect(season.frame.width < season.stringValue.size(withAttributes: [.font: font]).width)
        for row in list.arrangedSubviews {
            let text = try #require(akSettingsClosureFields(row).first)
            let buttons = akSettingsClosureButtons(row)
            #expect(text.maximumNumberOfLines == 0 && text.lineBreakMode == .byWordWrapping)
            #expect(row.frame.height >= 44 && row.frame.width == list.frame.width)
            let parent = try #require(text.superview)
            let textFrame = parent.convert(text.alignmentRect(forFrame: text.frame), to: row)
            #expect(textFrame.maxX <= row.bounds.maxX + 1 && textFrame.minX >= 0)
            #expect(buttons.allSatisfy {
                let frame = $0.convert($0.bounds, to: row)
                return frame.minX >= 0 && frame.maxX <= row.bounds.maxX + 1
            })
            #expect(row.accessibilityLabel()?.isEmpty == false)
        }
        let intensity = try akSettingsClosureView("fst.settings.song-row-order.intensity", songs.view)
        #expect(intensity.accessibilityLabel() == "Song Intensity")
        #expect(intensity.accessibilityCustomActions()?.map(\.name) == ["Move Up", "Move Down"])
    }

    @Test func pathsAndVersionWrapAndReadTheirFullNativeValues() throws {
        let host = try AKSettingsClosureHost()
        defer { host.remove() }
        host.preferences.set(true, forKey: "fst.settings.filterInvalidScores")
        host.preferences.set(true, forKey: "fst.settings.enableVisualOrder")
        let (paths, pathsWindow) = host.pane(.paths, size: CGSize(width: 320, height: 900))
        defer { pathsWindow.close() }
        let slider = try #require(akSettingsClosureView("fst.settings.leeway", paths.view) as? NSSlider)
        #expect(!slider.isHidden && slider.accessibilityRole() == .slider)
        #expect(slider.doubleValue == 1 && slider.accessibilityValue() as? String == "+1.0%")
        #expect(try akSettingsClosureValue("fst.settings.filter-invalid-scores", paths.view))
        #expect(AKSettingsControls.find("fst.settings.path-column-order", in: paths.view) != nil)
        #expect(AKSettingsControls.find("fst.settings.check-publication", in: paths.view) == nil)
        let (songs, songsWindow) = host.pane(.songs)
        defer { songsWindow.close() }
        #expect(!(try akSettingsClosureView("fst.settings.song-row-order", songs.view).isHiddenOrHasHiddenAncestor))
        let info = ["CFBundleShortVersionString": "2610.08.01", "CFBundleVersion": "42",
                    AppBuildInfo.gitSHAKey: "42edc57a1b2c3d4e5f60718293a4b5c6d7e8f901"]
        let (about, aboutWindow) = host.pane(.about, size: CGSize(width: 220, height: 900), buildInfo: info)
        defer { aboutWindow.close() }
        let version = try akSettingsClosureView("fst.settings.app-version", about.view)
        let fields = akSettingsClosureFields(version)
        let title = try #require(fields.first)
        let value = try #require(fields.last)
        #expect(value.stringValue == "2610.08.01 (42) · 42edc57")
        #expect(value.maximumNumberOfLines == 0 && value.lineBreakMode == .byWordWrapping)
        #expect(version.accessibilityValue() as? String == "2610.08.01, build 42, commit 42edc57")
        #expect(version.accessibilityRole() == .staticText && version.accessibilityChildren()?.isEmpty == true)
        #expect(title.convert(title.bounds, to: version).minY > value.convert(value.bounds, to: version).maxY)
        #expect(value.alignmentRect(forFrame: value.frame).maxX <= version.bounds.maxX + 1)
        let (service, serviceWindow) = host.pane(.service, size: CGSize(width: 320, height: 900))
        defer { serviceWindow.close() }
        service.renderService(try serviceInfoDiscoverySnapshot())
        service.view.layoutSubtreeIfNeeded()
        let phase = try akSettingsClosureView("fst.settings.service-info.phase", service.view)
        let phaseText = try #require(akSettingsClosureFields(phase).last)
        #expect(phaseText.maximumNumberOfLines == 0 && phaseText.lineBreakMode == .byWordWrapping)
        #expect(phaseText.stringValue.hasSuffix("1,240 of 5,000 completed"))
        #expect(phase.accessibilityValue() as? String == phaseText.stringValue)
        #expect(phaseText.alignmentRect(forFrame: phaseText.frame).maxX <= phase.bounds.maxX + 1 && phaseText.frame.height > 14)
    }

    @Test func licensesSpeakVersionAndBadgeWithThePackage() throws {
        let host = try AKSettingsClosureHost()
        defer { host.remove() }
        let entry = SoftwareLicense(id: "fixture", name: "Fixture Dependency", versionOrRole: "SwiftPM · 1.2.3",
                                    licenseType: "MIT", licenseText: "Fixture license", url: nil)
        let licenses = AKLicensesController(context: host.navigator.context, entries: [entry])
        let window = akJourneyWindow(licenses)
        defer { window.close() }
        let row = try akSettingsClosureView("fst.licenses.fixture", licenses.view)
        #expect(row.accessibilityRole() == .button && row.accessibilityLabel() == entry.name)
        #expect(row.accessibilityValue() as? String == "SwiftPM · 1.2.3, MIT")
        #expect(row.accessibilityHelp() == "Shows the full license text")
        #expect(akSettingsClosureFields(row).map(\.stringValue) == [entry.name, entry.versionOrRole, entry.licenseType])
    }

    @Test func syncOffKeepsClearAllAndResetConfirmationRestoresOnlyAppPreferences() async throws {
        let host = try AKSettingsClosureHost(selected: true)
        defer { host.remove() }
        host.preferences.set(false, forKey: "fst.settings.syncEnabled")
        let (sync, syncWindow) = host.pane(.sync)
        defer { syncWindow.close() }
        let clear = try akSettingsClosureView("fst.settings.sync.clear-all", sync.view)
        #expect(try akSettingsClosureValue("fst.settings.sync", sync.view) == false)
        #expect(clear.isAccessibilityEnabled())
        let (general, window) = host.pane(.general)
        defer { window.close() }
        for (key, value) in SettingsRegistry.defaults {
            switch value {
            case let .bool(flag): host.preferences.set(!flag, forKey: key)
            case .double: host.preferences.set(3.5, forKey: key)
            case .string: host.preferences.set("fixture", forKey: key)
            case .data: host.preferences.set(Data([1, 2, 3]), forKey: key)
            }
        }
        host.preferences.set("keep", forKey: "fixture.unrelated")
        let reset = try akSettingsClosureView("fst.settings.reset", general.view)
        #expect(reset.accessibilityPerformPress())
        let alert = try #require(window.attachedSheet)
        defer { if window.attachedSheet === alert { window.endSheet(alert) } }
        let confirm = try #require(akSettingsClosureButtons(alert.contentView ?? NSView()).first { $0.title == "Reset App Settings" })
        confirm.performClick(nil)
        try await akJourneyAwait { SettingsRegistry.value(for: "fst.settings.enableVisualOrder", in: host.preferences) == .bool(false) }
        for (key, value) in SettingsRegistry.defaults {
            #expect(SettingsRegistry.value(for: key, in: host.preferences) == value, "\(key)")
        }
        #expect(host.preferences.string(forKey: "fixture.unrelated") == "keep")
        #expect(host.navigator.context.session.selectedPlayer?.accountId == "fixture-player-1")
        #expect(try akSettingsClosureValue("fst.settings.experimental-ranks", general.view) == false)
    }

    @Test func settingsBreakpointKeepsTheFocusedSwitchAndOneAccessibleControl() throws {
        let host = try AKSettingsClosureHost()
        defer { host.remove() }
        let owner = AKSettingsWindowController(model: host.navigator.context.model,
                                               navigator: host.navigator, preferences: host.preferences)
        let window = try #require(owner.window)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        owner.show(.general)
        defer { withExtendedLifetime(owner) { window.close() } }
        let page = try #require(window.contentViewController?.children.first as? AKSettingsViewController)
        let id = "fst.settings.experimental-ranks"
        let toggle = try akSettingsClosureView(id, page.view)
        AKSettingsControls.focus(id, in: page.view)
        let knob = try #require(window.firstResponder as? NSSwitch)
        for width in [CGFloat(620), 860] {
            window.setContentSize(NSSize(width: width, height: 620))
            window.layoutIfNeeded()
            page.view.layoutSubtreeIfNeeded()
            #expect(page.view.bounds.width == width)
            #expect(try akSettingsClosureView(id, page.view) === toggle)
            #expect(window.firstResponder === knob)
            #expect(akJourneyAX(page.view).filter { $0.id == id && $0.isElement }.count == 1)
        }
    }

    @Test func wideLandscapeOnlySplitsSettingsPanesAndKeepsVisualReadingOrder() throws {
        for pane in [SettingsPane.general, .songs, .paths] {
            for (width, height, columns) in [(860.0, 620.0, 2), (860.0, 2600.0, 1), (680.0, 1500.0, 1)] {
                let host = try AKSettingsClosureHost()
                defer { host.remove() }
                let (controller, window) = host.pane(pane, size: CGSize(width: width, height: height))
                defer { window.close() }
                let content = try #require(akSettingsClosureView("fst.settings.pane.\(pane.rawValue).content", controller.view) as? NSStackView)
                let first = try #require(content.arrangedSubviews.first as? NSStackView)
                #expect(first.orientation == (columns == 2 ? .horizontal : .vertical))
                if columns == 2 {
                    let left = try #require(first.arrangedSubviews.first)
                    let right = try #require(first.arrangedSubviews.last)
                    #expect(left.frame.maxX < right.frame.minX)
                } else {
                    #expect(content.arrangedSubviews.count > 1)
                }
                if pane == .general, columns == 1 {
                    let motion = try akSettingsClosureView("fst.settings.reduce-motion", controller.view)
                    let reset = try akSettingsClosureView("fst.settings.reset", controller.view)
                    let motionFrame = motion.convert(motion.bounds, to: controller.view)
                    let resetFrame = reset.convert(reset.bounds, to: controller.view)
                    #expect(abs(motionFrame.minX - resetFrame.minX) < 1)
                    #expect(resetFrame.maxY < motionFrame.minY)
                    let nodes = akJourneyAX(controller.view)
                    let motionIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.reduce-motion" })
                    let resetIndex = try #require(nodes.firstIndex { $0.id == "fst.settings.reset" })
                    #expect(motionIndex < resetIndex)
                }
            }
        }
    }
}
#endif
