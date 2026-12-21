#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import Foundation
import QuartzCore
import Testing
@testable import FestivalUI

// MARK: - Native Settings equivalence

@MainActor
private func akSettingsContext(_ player: Bool = false) throws -> AKContext {
    let suite = "fst.tests.ak-settings.\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suite))
    if player {
        storage.set(Data(#"{"accountId":"fixture-player-1","displayName":"Fixture Player 1"}"#.utf8),
                    forKey: SelectedPlayerIdentity.storageKey)
    }
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource }, selectionStorage: storage)
    return AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                     section: .settings, surface: .settingsWindow)
}

@MainActor
private func akSettingsPane(_ pane: SettingsPane, context: AKContext? = nil, width: CGFloat = 860,
                            hasLicenses: Bool = true) throws -> (AKSettingsViewController, NSWindow) {
    let controller = AKSettingsViewController(context: try context ?? akSettingsContext(), pane: pane, hasLicenses: hasLicenses)
    controller.view.frame = CGRect(origin: .zero, size: CGSize(width: width, height: 720))
    let window = nativeHostedWindow(controller.view, size: CGSize(width: width, height: 720))
    return (controller, window)
}

@MainActor
private func akSettingsFind(_ id: String, _ root: NSView) throws -> NSView {
    try #require(AKSettingsControls.find(id, in: root), "\(id)")
}

@MainActor
private func akSettingsFields(_ root: NSView) -> [NSTextField] {
    let own = (root as? NSTextField).map { [$0] } ?? []
    return own + root.subviews.flatMap(akSettingsFields)
}

@MainActor
private func akSettingsButtons(_ root: NSView) -> [NSButton] {
    let own = (root as? NSButton).map { [$0] } ?? []
    return own + root.subviews.flatMap(akSettingsButtons)
}

@MainActor
private func akSettingsNames(_ root: NSView) -> [String] {
    akSettingsFields(root).filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.stringValue)
}

@MainActor
private func akSettingsNode(_ id: String, _ root: NSView) throws -> AKJourneyAXNode {
    let matches = akJourneyAX(root).filter { $0.id == id }
    #expect(matches.count == 1, "\(id): \(matches)")
    return try #require(matches.first)
}

@MainActor
private func akSettingsValue(_ id: String, _ root: NSView) throws -> String {
    try #require(akSettingsFind(id, root).accessibilityValue() as? String)
}

@MainActor
private func akSettingsCheck(_ id: String, _ root: NSView) throws -> Bool {
    let value = try #require(try akSettingsFind(id, root).accessibilityValue() as? NSNumber)
    return value.boolValue
}

@MainActor
private func akSettingsPreferences(_ key: String) throws -> Bool {
    let value = try #require(SettingsRegistry.value(for: key, in: .standard))
    guard case let .bool(flag) = value else { Issue.record("Non-boolean setting \(key)"); return false }
    return flag
}

@MainActor
@Suite(.serialized)
struct AKSettingsEquivalenceTests {
    @Test(arguments: [false, true])
    func licensesKeepManifestAndPrivacyVisible(hasLicenses: Bool) throws {
        let context = try akSettingsContext()
        let (settings, settingsWindow) = try akSettingsPane(.about, context: context, hasLicenses: hasLicenses)
        defer { settingsWindow.close() }
        #expect((AKSettingsControls.find("fst.settings.licenses", in: settings.view) != nil) == hasLicenses)
        let privacy = try akSettingsFind("fst.settings.privacy-policy", settings.view)
        #expect(privacy.accessibilityRole() == .button && privacy.accessibilityLabel() == "Privacy Policy")
        #expect(akSettingsNames(settings.view).contains("Privacy Policy"))
        let manifest = LicenseManifest.thirdPartySoftware
        #expect(LicenseManifest.hasThirdPartyLicenses == !manifest.isEmpty)
        let licenses = AKLicensesController(context: context, entries: manifest)
        let window = nativeHostedWindow(licenses.view, size: CGSize(width: 620, height: 560))
        defer { window.close() }
        if manifest.isEmpty {
            let empty = try akSettingsFind("fst.licenses.empty", licenses.view)
            let text = try #require(empty.accessibilityLabel())
            #expect(text.contains("no external Swift package dependencies"))
            #expect(akSettingsNames(licenses.view).contains(text))
            #expect(akSettingsNames(licenses.view).contains("Third-Party Software"))
            #expect(!akSettingsNames(licenses.view).contains { $0.contains("Bundled Assets") || $0.contains("Iconography") })
        } else {
            #expect(AKSettingsControls.find("fst.licenses.empty", in: licenses.view) == nil)
            for entry in manifest {
                #expect(AKSettingsControls.find("fst.licenses.\(entry.id)", in: licenses.view) != nil)
            }
        }
    }

    @Test func injectedLicenseReadsVersionBadgeAndOnlyOneDismissControl() throws {
        let context = try akSettingsContext()
        let entry = SoftwareLicense(id: "fixture-license", name: "Fixture Dependency", versionOrRole: "SwiftPM · 1.2.3",
                                    licenseType: "MIT", licenseText: "Fixture license text\nSecond line", url: nil)
        let licenses = AKLicensesController(context: context, entries: [entry])
        let window = nativeHostedWindow(licenses.view, size: CGSize(width: 620, height: 560))
        defer { window.close() }
        let row = try akSettingsFind("fst.licenses.fixture-license", licenses.view)
        #expect(row.accessibilityRole() == .button && row.accessibilityLabel() == entry.name)
        #expect(akSettingsNames(row).contains(entry.versionOrRole))
        #expect(akSettingsNames(row).contains(entry.licenseType))
        #expect(AKSettingsControls.find("fst.licenses.empty", in: licenses.view) == nil)
        let detail = AKLicenseDetailController(entry: entry, context: context)
        let detailWindow = nativeHostedWindow(detail.view, size: CGSize(width: 620, height: 560))
        defer { detailWindow.close() }
        let close = try akSettingsFind("fst.licenses.close", detail.view)
        let buttons = akSettingsButtons(detail.view)
        #expect(buttons.map(\.title) == ["Close"])
        #expect(buttons.filter { $0.title == "Done" || $0.title == "Close" }.count == 1)
        #expect(!buttons.contains { $0.title == "Done" })
        #expect(akSettingsNames(detail.view).contains { $0 == "Done" } == false)
        let text = try #require(detail.view.subviews.lazy.compactMap { $0 as? NSScrollView }.first?.documentView as? NSTextView)
        #expect(text.string == entry.licenseText && text.isSelectable && !text.isEditable)
        #expect(close.convert(close.bounds, to: detail.view).minY > text.convert(text.bounds, to: detail.view).minY)
    }

    @Test func guidesAndServiceShowTheirHeadingsAndPathsUseTheCurrentNativePopup() throws {
        for (pane, title) in [(SettingsPane.guides, "First Run Guides"), (.service, ServiceInfoText.title)] {
            let (controller, window) = try akSettingsPane(pane)
            defer { window.close() }
            #expect(akSettingsNames(controller.view).contains(title))
            #expect(!akSettingsNames(controller.view).contains("Show Instruments"))
        }
        let (paths, window) = try akSettingsPane(.paths)
        defer { window.close() }
        let popup = try #require(akSettingsFind("fst.settings.path-default-view", paths.view) as? NSPopUpButton)
        let mode = PathDisplayMode(rawValue: UserDefaults.standard.string(forKey: "fst.settings.pathDefaultView") ?? "") ?? .image
        #expect(popup.accessibilityRole() == .popUpButton)
        #expect(popup.titleOfSelectedItem == mode.label)
        #expect(popup.accessibilityValue() as? String == mode.label)
        #expect(popup.itemTitles == PathDisplayMode.allCases.map(\.label))
        #expect(!popup.pullsDown)
        #expect(!akSettingsNames(paths.view).contains { $0 == "Collapsed" || $0 == "Expanded" })
        let text = AKSettingsControls.choice("CHOpt Path Default View", detail: "Choose a view.",
                                             identifier: "fixture.path-choice", options: PathDisplayMode.allCases.map(\.label),
                                             selected: 1) { _ in }
        let choice = try #require(akSettingsFind("fixture.path-choice", text) as? NSPopUpButton)
        #expect(choice.accessibilityRole() == .popUpButton && choice.titleOfSelectedItem == "Text")
        #expect(choice.accessibilityValue() as? String == "Text")
    }

    @Test(arguments: [false, true])
    func settingsRenderCurrentAnonymousAndSelectedMetadataStates(selected: Bool) throws {
        let context = try akSettingsContext(selected)
        #expect((context.session.selectedPlayer != nil) == selected)
        let (songs, songsWindow) = try akSettingsPane(.songs, context: context)
        defer { songsWindow.close() }
        songs.viewDidAppear()
        defer { songs.viewDidDisappear() }
        let score = try akSettingsFind("fst.settings.metadata.score", songs.view)
        let intensity = try akSettingsFind("fst.settings.metadata.intensity", songs.view)
        #expect(score.accessibilityRole() == .checkBox)
        #expect(score.isAccessibilityEnabled() == selected)
        #expect(intensity.isAccessibilityEnabled())
        #expect(score.accessibilityHelp() == SettingsCopy.metadataHint(for: .score, hasPlayer: selected))
        #expect(intensity.accessibilityHelp() == SettingsCopy.metadataHint(for: .intensity, hasPlayer: selected))
        let subtitle = SettingsCopy.metadataSubtitle(hasPlayer: selected, showInstrumentIcons: true)
        let alternative = SettingsCopy.metadataSubtitle(hasPlayer: selected, showInstrumentIcons: false)
        #expect(akSettingsNames(songs.view).contains { $0 == subtitle || $0 == alternative })
        #expect(try akSettingsCheck("fst.settings.show-instrument-icons", songs.view)
                == akSettingsPreferences("fst.settings.showInstrumentIcons"))
        #expect(try akSettingsCheck("fst.settings.enable-visual-order", songs.view)
                == akSettingsPreferences("fst.settings.enableVisualOrder"))
        let (general, generalWindow) = try akSettingsPane(.general, context: context)
        defer { generalWindow.close() }
        #expect(try akSettingsCheck("fst.settings.hide-shop", general.view)
                == akSettingsPreferences("fst.settings.hideShop"))
        #expect(try akSettingsCheck("fst.settings.shop-highlights", general.view)
                != akSettingsPreferences("fst.settings.disableShopHighlighting"))
        let reset = try akSettingsFind("fst.settings.reset", general.view)
        #expect(reset.accessibilityLabel() == "Reset App Settings" && reset.accessibilityRole() == .button)
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.ak-settings-defaults.\(UUID().uuidString)"))
        #expect(SettingsRegistry.value(for: "fst.settings.showInstrumentIcons", in: defaults) == .bool(true))
        #expect(SettingsRegistry.value(for: "fst.settings.enableVisualOrder", in: defaults) == .bool(false))
        #expect(SettingsRegistry.value(for: "fst.settings.hideShop", in: defaults) == .bool(false))
    }

    @Test func nativeDependenciesExposeTheirCurrentStatesAndDisabledControlsGuardActions() throws {
        let (general, generalWindow) = try akSettingsPane(.general)
        defer { generalWindow.close() }
        let hideShop = try akSettingsCheck("fst.settings.hide-shop", general.view)
        let highlights = try akSettingsFind("fst.settings.shop-highlights", general.view)
        #expect(highlights.isAccessibilityEnabled() == !hideShop)
        for (identifier, key) in [
            ("fst.settings.reduce-motion", "fst.accessibility.reduceMotion"),
            ("fst.settings.disable-artwork-animation", "fst.accessibility.disableAnimatedArtwork"),
            ("fst.settings.more-contrast", "fst.accessibility.moreContrast"),
            ("fst.settings.less-transparency", "fst.accessibility.lessTransparency"),
        ] {
            #expect(try akSettingsCheck(identifier, general.view) == akSettingsPreferences(key))
        }
        let (songs, songsWindow) = try akSettingsPane(.songs)
        defer { songsWindow.close() }
        for instrument in Instrument.allCases {
            let row = try akSettingsFind("fst.settings.instrument.\(instrument.rawValue)", songs.view)
            #expect(row.accessibilityRole() == .checkBox)
            #expect(row.isAccessibilityElement())
        }
        let icons = try akSettingsNode("fst.settings.show-instrument-icons", songs.view)
        let order = try akSettingsNode("fst.settings.enable-visual-order", songs.view)
        #expect(icons.role == "AXCheckBox" && order.role == "AXCheckBox")
        #expect(icons.name == "Show Instrument Icons" && order.name == "Enable Independent Song Row Visual Order")
        #expect(try akSettingsFind("fst.settings.show-instrument-icons", songs.view).accessibilityHelp()?.contains("full combo") == true)
        let ids = akJourneyAX(songs.view).map(\.id)
        let iconsIndex = try #require(ids.firstIndex(of: icons.id))
        let orderIndex = try #require(ids.firstIndex(of: order.id))
        #expect(iconsIndex < orderIndex)
        var changed = false
        let disabled = AKSettingsControls.toggle("Lead", identifier: "fixture.disabled", value: true, enabled: false) { _ in changed = true }
        #expect(!disabled.isAccessibilityEnabled())
        #expect(!disabled.accessibilityPerformPress())
        #expect(!changed)
        #expect(disabled.accessibilityValue() as? NSNumber == NSNumber(value: true))
    }

    @Test func disabledNativeToggleDimsTitleAndDescriptionWithoutLosingItsSingleAXTarget() throws {
        let row = AKSettingsControls.toggle("Fixture toggle", detail: "Fixture description", identifier: "fixture.disabled-label",
                                            hint: "Enabled hint", value: true) { _ in }
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 80))
        host.addSubview(row)
        AKLayout.pin(row, in: host)
        let window = nativeHostedWindow(host, size: host.bounds.size)
        defer { window.close() }
        let fields = akSettingsFields(row)
        let title = try #require(fields.first)
        let detail = try #require(fields.dropFirst().first)
        let control = try #require(row.subviews.first?.subviews.compactMap { $0 as? NSSwitch }.first)
        func brightness(_ field: NSTextField) throws -> CGFloat {
            field.window?.contentView?.layoutSubtreeIfNeeded()
            field.window?.contentView?.displayIfNeeded()
            let rect = field.convert(field.bounds, to: host)
            let image = try nativeHostedCache(host, in: rect)
            let pixels = NativeHostedPixels(image)
            return pixels.withBytes { bytes in
                var brightest: UInt8 = 0
                for index in stride(from: 0, to: bytes.count, by: 4) {
                    brightest = max(brightest, bytes[index], bytes[index + 1], bytes[index + 2])
                }
                return CGFloat(brightest) / 255
            }
        }
        let titleEnabled = try brightness(title)
        let detailEnabled = try brightness(detail)
        #expect(title.textColor == .labelColor && detail.textColor == .secondaryLabelColor)
        #expect(row.accessibilityHelp() == "Enabled hint")
        #expect(try akSettingsNode("fixture.disabled-label", host).enabled)
        row.set(true, enabled: false, disabledReason: "Unavailable for this fixture.")
        #expect(!title.isEnabled && !detail.isEnabled && !control.isEnabled)
        #expect(title.textColor == .disabledControlTextColor && detail.textColor == .disabledControlTextColor)
        #expect(try brightness(title) + 0.15 < titleEnabled)
        #expect(try brightness(detail) + 0.15 < detailEnabled)
        #expect(row.accessibilityHelp() == "Unavailable for this fixture.")
        #expect(!row.isAccessibilityEnabled() && row.accessibilityValue() as? NSNumber == NSNumber(value: true))
        #expect(akJourneyAX(host).filter { $0.id == "fixture.disabled-label" }.map(\.role) == ["AXCheckBox"])
        #expect(!control.isAccessibilityElement())
        row.set(false)
        #expect(title.isEnabled && detail.isEnabled && control.isEnabled)
        #expect(title.textColor == .labelColor && detail.textColor == .secondaryLabelColor)
        #expect(row.accessibilityHelp() == "Enabled hint")
        #expect(row.accessibilityValue() as? NSNumber == NSNumber(value: false))
    }

    @Test func nativeExpandedPreferencesFollowTheirCurrentState() throws {
        let (paths, window) = try akSettingsPane(.paths)
        defer { window.close() }
        let invalid = try akSettingsFind("fst.settings.filter-invalid-scores", paths.view)
        let slider = try #require(akSettingsFind("fst.settings.leeway", paths.view) as? NSSlider)
        let explanation = try akSettingsFind("fst.settings.leeway.explanation", paths.view)
        let enabled = try akSettingsPreferences("fst.settings.filterInvalidScores")
        #expect(try akSettingsCheck("fst.settings.filter-invalid-scores", paths.view) == enabled)
        #expect(invalid.accessibilityRole() == .checkBox)
        #expect(slider.isHidden == !enabled && explanation.isHidden == !enabled)
        #expect(slider.accessibilityRole() == .slider)
        #expect(slider.accessibilityValue() as? String == ScoreFormatting.leeway(slider.doubleValue))
        #expect(AKSettingsControls.find("fst.settings.path-column-order", in: paths.view) != nil)
        #expect(AKSettingsControls.find("fst.settings.check-publication", in: paths.view) == nil)
    }

    @Test func nativePathOrderMountsEveryStoredColumnWithoutMovingIt() throws {
        let key = "fst.settings.pathColumnOrder"
        let before = UserDefaults.standard.string(forKey: key)
        let (paths, window) = try akSettingsPane(.paths)
        defer { window.close() }
        let list = try #require(akSettingsFind("fst.settings.path-column-order", paths.view) as? AKSettingsReorder)
        let order: [PathColumnKey] = SettingsOrder.decode(before ?? "")
        #expect(list.arrangedSubviews.map { $0.accessibilityLabel() ?? "" } == order.map(\.label))
        #expect(list.arrangedSubviews.map { $0.accessibilityIdentifier() } == order.map { "fst.settings.path-column-order.\($0.rawValue)" })
        #expect(list.arrangedSubviews.map { $0.accessibilityValue() as? String ?? "" } == order.indices.map { "\($0 + 1) of \(order.count)" })
        #expect(list.arrangedSubviews.first?.accessibilityCustomActions()?.map(\.name) == ["Move Down"])
        #expect(list.arrangedSubviews.last?.accessibilityCustomActions()?.map(\.name) == ["Move Up"])
        #expect(UserDefaults.standard.string(forKey: key) == before)
    }

    @Test func nativeSongOrderListsRealFieldsAndKeepsItsHiddenRowsOutOfAX() throws {
        let (songs, window) = try akSettingsPane(.songs)
        defer { window.close() }
        let list = try #require(akSettingsFind("fst.settings.song-row-order", songs.view) as? AKSettingsReorder)
        let stored = MetadataField.savedSongRowOrder(UserDefaults.standard.string(forKey: "fst.settings.songRowVisualOrder") ?? "")
        let visible = stored.filter { field in
            let key = "fst.settings.metadata\(field == .lastPlayed ? "LastPlayed" : field.rawValue.prefix(1).uppercased() + field.rawValue.dropFirst())"
            return (SettingsRegistry.value(for: key, in: .standard) == .bool(true))
        }
        #expect(list.arrangedSubviews.map { $0.accessibilityIdentifier() }
                == visible.map { "fst.settings.song-row-order.\($0.rawValue)" })
        #expect(list.arrangedSubviews.map { $0.accessibilityLabel() ?? "" } == visible.map(\.reorderLabel))
        #expect(list.arrangedSubviews.map { $0.accessibilityValue() as? String ?? "" } == visible.indices.map { "\($0 + 1) of \(visible.count)" })
        var previous: NSView?
        for (index, row) in list.arrangedSubviews.enumerated() {
            #expect(row.accessibilityRole() == .staticText)
            #expect(row.accessibilityHelp() == "Use Move Up or Move Down to reorder.")
            let names = row.accessibilityCustomActions()?.map(\.name) ?? []
            #expect(names.contains("Move Up") == (index > 0))
            #expect(names.contains("Move Down") == (index + 1 < visible.count))
            #expect(!row.subviews.contains { $0.accessibilityRole() == .image })
            if !row.isHiddenOrHasHiddenAncestor {
                #expect(row.frame.height >= AKSettingsControls.minimumTarget)
                #expect(abs(row.frame.width - list.frame.width) < 1)
                if let previous { #expect(previous.frame.minY > row.frame.maxY) }
                previous = row
            }
        }
        if let section = AKSettingsControls.find("fst.settings.song-row-order.section", in: songs.view) {
            #expect(section.isHidden == (SettingsRegistry.value(for: "fst.settings.enableVisualOrder", in: .standard) == .bool(false)))
            if section.isHidden { #expect(!akJourneyAX(songs.view).contains { $0.id.hasPrefix("fst.settings.song-row-order.") }) }
        }
    }

    @Test func nativeSongOrderCustomActionsMoveTheActualReorderControlBothWays() throws {
        let values = MetadataField.defaultSongRowOrder
        var order = values
        let list = AKSettingsReorder(identifier: "fst.settings.song-row-order", values: values.map(\.rawValue),
                                     titles: values.map(\.reorderLabel)) { from, to in
            order = SettingsReorder.moved(order, from: from, to: to)
        }
        let first = try #require(list.arrangedSubviews.first)
        let last = try #require(list.arrangedSubviews.last)
        #expect(first.accessibilityCustomActions()?.map(\.name) == ["Move Down"])
        #expect(last.accessibilityCustomActions()?.map(\.name) == ["Move Up"])
        #expect(first.accessibilityCustomActions()?.first?.handler?() == true)
        #expect(order.prefix(2).map(\.rawValue) == ["percentage", "score"])
        list.update(values: order.map(\.rawValue), titles: order.map(\.reorderLabel))
        let moved = try #require(list.arrangedSubviews.dropFirst().first)
        #expect(moved.accessibilityValue() as? String == "2 of 8")
        #expect(moved.accessibilityCustomActions()?.first?.handler?() == true)
        #expect(order == values)
    }

    @Test func nativeSongOrderTopicStillRoutesIndependentlyOfTheSettingsPane() throws {
        let context = try akSettingsContext()
        let controller = try #require(AKSettingsRoutes.make(.settingsTopic(.songRowOrder), context: context.with(surface: .page))
                                      as? AKSettingsViewController)
        let window = nativeHostedWindow(controller.view, size: CGSize(width: 620, height: 720))
        defer { window.close() }
        #expect(controller.title == "Song Row Visual Order")
        #expect(AKSettingsControls.find("fst.settings.song-row-order", in: controller.view) != nil)
        #expect(AKSettingsControls.find("fst.settings.enable-visual-order", in: controller.view) == nil)
    }

    @Test(arguments: [false, true])
    func serviceLoadingAndFailureExposeOnlyTheirNamedNativeState(loading: Bool) throws {
        let (controller, window) = try akSettingsPane(.service)
        defer { window.close() }
        controller.renderService(loading ? .loading : .failed)
        controller.view.layoutSubtreeIfNeeded()
        let root = controller.view
        let row = try akSettingsFind("fst.settings.service-info.state", root)
        let description = loading ? "Loading" : "Failed to load"
        #expect(row.accessibilityRole() == .staticText)
        #expect(row.accessibilityLabel() == "Leaderboard Service State, \(description)")
        #expect(try akSettingsValue("fst.settings.service-info.state", root) == (loading ? ServiceProcessState.loading : .stopped).label)
        #expect(row.accessibilityChildren()?.isEmpty == true)
        #expect(akJourneyAX(root).filter { $0.id == "fst.settings.service-info.state" }.count == 1)
        #expect(AKSettingsControls.find("fst.settings.service-info.phase", in: root) == nil)
        #expect(AKSettingsControls.find("fst.settings.service-info.last-published", in: root) == nil)
        #expect(AKSettingsControls.find("fst.settings.service-info.progress", in: root) == nil)
    }

    @Test func serviceDiscoveryReadsNativeRowsOnceInOrderWithAttemptsAndPublication() throws {
        let (controller, window) = try akSettingsPane(.service)
        defer { window.close() }
        let phase = try serviceInfoDiscoverySnapshot()
        controller.renderService(phase)
        controller.view.layoutSubtreeIfNeeded()
        let root = controller.view
        let nodes = akJourneyAX(root)
        let ids = ["fst.settings.service-info.state", "fst.settings.service-info.phase", "fst.settings.service-info.last-published"]
        #expect(nodes.filter { ids.contains($0.id) }.map(\.id) == ids)
        for id in ids {
            let node = try akSettingsNode(id, root)
            #expect(node.role == "AXStaticText")
            #expect(try akSettingsFind(id, root).accessibilityChildren()?.isEmpty == true)
        }
        let rows = ServiceInfoRows.make(phase)
        #expect(try akSettingsNode(ids[0], root).name == "Leaderboard Service State, Registered Player Band Discovery")
        #expect(try akSettingsNode(ids[1], root).name == "Registered Player Band Discovery")
        #expect(try akSettingsNode(ids[2], root).name == "Last Successful Publication")
        #expect(try akSettingsValue(ids[1], root) == [rows.progressText, rows.unitsText, rows.attemptText].compactMap { $0 }.joined(separator: ". "))
        #expect(try akSettingsValue(ids[1], root).hasSuffix("1,310 attempted this pass · 70 temporarily unavailable · 1,240 of 5,000 completed"))
        #expect(try akSettingsValue(ids[2], root) == rows.lastPublished)
        #expect(nodes.filter { $0.name == "Registered Player Band Discovery" && $0.id == ids[1] }.count == 1)
        #expect(nodes.filter { $0.name == "Last Successful Publication" && $0.id == ids[2] }.count == 1)
        #expect(nodes.filter { $0.id.isEmpty && $0.name.hasPrefix("1,310 attempted this pass") }.isEmpty)
        #expect(!nodes.contains { $0.id == "fst.settings.service-info.progress" })
        let title = try #require(akSettingsFields(root).first { $0.stringValue == ServiceInfoText.title })
        let state = try akSettingsFind(ids[0], root)
        let spoken = nodes.filter { $0.isElement && !$0.name.isEmpty }
        let headingIndex = try #require(spoken.firstIndex { $0.name == ServiceInfoText.title })
        let stateIndex = try #require(spoken.firstIndex { $0.id == ids[0] })
        #expect(spoken.filter { $0.name == ServiceInfoText.title }.count == 1)
        #expect(spoken[headingIndex].role == "AXStaticText")
        #expect(headingIndex < stateIndex)
        #expect(title.convert(title.bounds, to: root).minY > state.convert(state.bounds, to: root).minY)
    }

    @Test func serviceReducedMotionKeepsTheNativeTrackPaintedAndStill() throws {
        let (controller, window) = try akSettingsPane(.service)
        defer { window.close() }
        controller.renderService(try serviceInfoIndeterminateSnapshot())
        controller.view.layoutSubtreeIfNeeded()
        let bar = try #require(akSettingsFind("fst.settings.service-info.progress", controller.view) as? AKServiceProgressBar)
        bar.updateMotion(active: true, reduceMotion: true, still: false)
        #expect(bar.subviews.isEmpty)
        #expect(bar.layer?.backgroundColor == BrandTokens.surfaceMuted.cgColor)
        let rect = bar.convert(bar.bounds, to: controller.view)
        controller.view.displayIfNeeded()
        let first = try nativeHostedCache(controller.view, in: rect)
        bar.updateMotion(active: true, reduceMotion: true, still: false)
        let second = try nativeHostedCache(controller.view, in: rect)
        #expect(first.width > 100 && first.height > 0)
        #expect(nativeHostedSignature(first) == nativeHostedSignature(second))
        var track = 0
        nativeHostedForEachSample(first) { red, green, blue in
            if abs(red * 255 - 34) < 12, abs(green * 255 - 48) < 12, abs(blue * 255 - 71) < 12 { track += 1 }
        }
        #expect(track > 0)
        #expect(try akSettingsValue("fst.settings.service-info.phase", controller.view) == ServiceInfoText.progressIndeterminate)
    }

    @Test func serviceDeterminateProgressSpeaksExactPercentAndUnitsAndRemovesTheSweep() throws {
        let (controller, window) = try akSettingsPane(.service)
        defer { window.close() }
        controller.renderService(try serviceInfoIndeterminateSnapshot())
        controller.view.layoutSubtreeIfNeeded()
        let bar = try #require(akSettingsFind("fst.settings.service-info.progress", controller.view) as? AKServiceProgressBar)
        bar.updateMotion(active: true, reduceMotion: false, still: false)
        let sweep = try #require(bar.subviews.first as? ServiceProgressSweepView)
        sweep.layoutSubtreeIfNeeded()
        let first = try #require(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey))
        controller.renderService(try serviceInfoUpdatingSnapshot())
        controller.view.layoutSubtreeIfNeeded()
        #expect(try akSettingsValue("fst.settings.service-info.phase", controller.view) == "42.0%. 420 of 1,000 leaderboards completed")
        #expect(try akSettingsNode("fst.settings.service-info.phase", controller.view).name == "Scraping Leaderboard Scores · Fetching Leaderboards")
        #expect(!bar.subviews.contains { $0 === sweep })
        #expect(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey) == nil)
        #expect(!bar.isAccessibilityElement())
        controller.renderService(try serviceInfoIndeterminateSnapshot())
        controller.view.layoutSubtreeIfNeeded()
        bar.updateMotion(active: true, reduceMotion: false, still: false)
        sweep.layoutSubtreeIfNeeded()
        let restarted = try #require(sweep.segmentLayer.animation(forKey: ServiceProgressSweepView.animationKey))
        #expect(restarted !== first)
        #expect(restarted.repeatCount == .infinity)
    }

    @Test func serviceDiscoveryNarrowColumnRetainsTheWholeSpokenAttempt() throws {
        let (controller, window) = try akSettingsPane(.service, width: 320)
        defer { window.close() }
        controller.renderService(try serviceInfoDiscoverySnapshot())
        controller.view.layoutSubtreeIfNeeded()
        let row = try akSettingsFind("fst.settings.service-info.phase", controller.view)
        let field = try #require((row.subviews.first as? NSStackView)?.arrangedSubviews.last as? NSTextField)
        #expect(try akSettingsValue("fst.settings.service-info.phase", controller.view)
                .hasSuffix("1,310 attempted this pass · 70 temporarily unavailable · 1,240 of 5,000 completed"))
        #expect(field.stringValue.hasSuffix("1,240 of 5,000 completed"))
        #expect(try akSettingsNode("fst.settings.service-info.phase", controller.view).role == "AXStaticText")
        #expect(!field.isHiddenOrHasHiddenAncestor && field.bounds.width > 0)
    }

    @Test func nativeVersionRowsUseTheBundleIdentityAndAreReadOnceInOrder() throws {
        let (controller, window) = try akSettingsPane(.about, width: 860)
        defer { window.close() }
        let ids = ["fst.settings.app-version", "fst.settings.build", "fst.settings.service-version", "fst.settings.whats-new"]
        let nodes = akJourneyAX(controller.view)
        #expect(nodes.filter { ids.contains($0.id) }.map(\.id) == ids)
        for id in ids.prefix(3) {
            let node = try akSettingsNode(id, controller.view)
            #expect(node.role == "AXStaticText" && node.isElement)
            #expect(try akSettingsFind(id, controller.view).accessibilityChildren()?.isEmpty == true)
        }
        let whatsNew = try akSettingsNode(ids[3], controller.view)
        #expect(whatsNew.role == "AXButton" && whatsNew.name == "What's New" && whatsNew.isElement)
        let service = try akSettingsFind(ids[2], controller.view)
        let action = try akSettingsFind(ids[3], controller.view)
        #expect(service.convert(service.bounds, to: controller.view).minY > action.convert(action.bounds, to: controller.view).maxY)
        #expect(action.accessibilityChildren()?.isEmpty == true)
        let version = try akSettingsNode(ids[0], controller.view)
        #expect(version.name == "App Version")
        #expect(version.value == AppBuildInfo.spokenVersionText(Bundle.main.infoDictionary))
        #expect(try akSettingsValue(ids[1], controller.view) == SettingsCopy.buildConfigurationText)
        #expect(try akSettingsValue(ids[2], controller.view) == "Loading")
        if AppBuildInfo.shortCommit(Bundle.main.infoDictionary?[AppBuildInfo.gitSHAKey] as? String) == nil {
            #expect(!version.value.contains("commit"))
        }
        let row = try akSettingsFind(ids[0], controller.view)
        let fields = akSettingsFields(row)
        #expect(fields.count == 2)
        #expect(fields.first?.stringValue == "App Version")
        #expect(fields.last?.stringValue == AppBuildInfo.versionText(Bundle.main.infoDictionary))
        if let title = fields.first, let value = fields.last {
            let titleFrame = title.convert(title.bounds, to: row)
            let valueFrame = value.convert(value.bounds, to: row)
            #expect(abs(titleFrame.midY - valueFrame.midY) < 1)
            #expect(titleFrame.maxX < valueFrame.minX)
        }
    }

    @Test func nativeVersionValueFactoryNamesStampedBuildAndCommitWithoutPunctuation() throws {
        let info: [String: Any] = [
            "CFBundleShortVersionString": "2610.08.01", "CFBundleVersion": "42",
            AppBuildInfo.gitSHAKey: "42edc57a1b2c3d4e5f60718293a4b5c6d7e8f901",
        ]
        let row = AKSettingsControls.value("App Version", value: AppBuildInfo.versionText(info),
                                           identifier: "fst.settings.app-version", spoken: AppBuildInfo.spokenVersionText(info))
        #expect(row.accessibilityRole() == .staticText && row.accessibilityLabel() == "App Version")
        #expect(row.accessibilityValue() as? String == "2610.08.01, build 42, commit 42edc57")
        #expect(row.accessibilityChildren()?.isEmpty == true)
        #expect(akSettingsNames(row).contains("2610.08.01 (42) · 42edc57"))
        let unstamped = AKSettingsControls.value("App Version", value: AppBuildInfo.versionText([
            "CFBundleShortVersionString": "2610.08.01", "CFBundleVersion": "42", AppBuildInfo.gitSHAKey: "dev",
        ]), identifier: "fst.settings.app-version", spoken: AppBuildInfo.spokenVersionText([
            "CFBundleShortVersionString": "2610.08.01", "CFBundleVersion": "42", AppBuildInfo.gitSHAKey: "dev",
        ]))
        #expect(unstamped.accessibilityValue() as? String == "2610.08.01, build 42")
    }

    @Test func syncStorageReadsThePopulatedCountAndBytesAndClearRemainsReachable() throws {
        let context = try akSettingsContext()
        context.session.syncStorage.publishNow(.init(bytes: 48_000, count: 2, generation: 1))
        let (controller, window) = try akSettingsPane(.sync, context: context)
        defer { window.close() }
        let row = try akSettingsFind("fst.settings.sync-storage", controller.view)
        let clear = try akSettingsFind("fst.settings.sync-storage.clear", controller.view)
        let clearAll = try akSettingsFind("fst.settings.sync.clear-all", controller.view)
        #expect(row.accessibilityRole() == .staticText)
        #expect(row.accessibilityLabel() == "Album Art Storage, 2 covers")
        #expect(try akSettingsValue("fst.settings.sync-storage", controller.view) == context.session.syncStorage.formatted)
        #expect(try akSettingsValue("fst.settings.sync-storage", controller.view).contains("KB"))
        #expect(clear.accessibilityRole() == .button && clear.accessibilityLabel() == "Clear Album Art")
        #expect(clear.bounds.width >= 28 && clear.bounds.height >= 28)
        #expect(clearAll.accessibilityRole() == .button && clearAll.isAccessibilityEnabled())
        let ids = ["fst.settings.sync", "fst.settings.sync-on-cellular", "fst.settings.image-art-on-cellular",
                   "fst.settings.sync-storage", "fst.settings.sync-storage.clear", "fst.settings.sync.clear-all"]
        #expect(akJourneyAX(controller.view).filter { ids.contains($0.id) }.map(\.id) == ids)
    }
}
#endif
