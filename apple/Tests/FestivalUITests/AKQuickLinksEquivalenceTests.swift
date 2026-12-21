#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Native Quick Links equivalence

@MainActor
private func akQuickContext(_ session: FestivalSession, section: FestivalSection = .songs,
                            instruments: Set<Instrument> = Set(Instrument.allCases)) -> AKContext {
    AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
              section: section, visibleInstruments: instruments)
}

@MainActor
private func akQuickGroups(_ titles: [String], rows: Int = 14) -> [AKRivalsGroup] {
    titles.map { title in
        AKRivalsGroup(title, title: title, items: (0..<rows).map {
            AKRivalsItem("\(title)-\($0)", title: "\(title) row \($0)")
        })
    }
}

@MainActor
private func akQuickMenu(_ page: AKPageController) throws -> NSMenu {
    let menu = NSMenu(title: "Quick Links")
    AKMainMenu.populateQuickLinks(menu, links: page.quickLinks, target: page,
                                  action: #selector(AKPageController.chooseQuickLink(_:)))
    return menu
}

@MainActor
private func akQuickRotor(_ view: NSView) -> NSAccessibilityCustomRotor? {
    var seen = Set<ObjectIdentifier>()
    func find(_ object: NSObject) -> NSAccessibilityCustomRotor? {
        guard seen.insert(ObjectIdentifier(object)).inserted else { return nil }
        let key = "accessibilityCustomRotors"
        if object.responds(to: NSSelectorFromString(key)),
           let rotors = object.value(forKey: key) as? [NSAccessibilityCustomRotor],
           let rotor = rotors.first(where: { $0.label == "Quick Links" }) { return rotor }
        let childrenKey = "accessibilityChildren"
        let children = object.responds(to: NSSelectorFromString(childrenKey)) ? object.value(forKey: childrenKey) as? [Any] : nil
        for child in children ?? [] {
            if let child = child as? NSObject, let rotor = find(child) { return rotor }
        }
        if let view = object as? NSView {
            for child in view.subviews {
                if let rotor = find(child) { return rotor }
            }
        }
        return nil
    }
    return find(view)
}

/// Finds real heading text in the native Settings view hierarchy.
@MainActor
private func akQuickHeading(_ view: NSView, _ title: String) -> NSTextField? {
    if let field = view as? NSTextField, field.stringValue == title { return field }
    return view.subviews.lazy.compactMap { akQuickHeading($0, title) }.first
}

/// Expresses native view geometry in the same top-left coordinates as accessibility.
@MainActor
private func akQuickFrame(_ view: NSView, in host: NSView) -> CGRect {
    let frame = view.convert(view.bounds, to: host)
    return host.isFlipped ? frame : CGRect(x: frame.minX, y: host.bounds.height - frame.maxY,
                                           width: frame.width, height: frame.height)
}

@MainActor
@Suite(.serialized)
struct AKQuickLinksEquivalenceTests {

    /// A native chooser keeps identifiers, nesting metadata and exactly one selected action.
    @MainActor
    @Test(.serialized, arguments: [nil, "rank-history:Solo_Guitar", "percentiles:Solo_Guitar"])
    func akQuickLinksNativeMenuPreservesNestedOrderAndSelection(_ active: String?) async throws {
        let page = AKRivalsListController(context: akQuickContext(try await akJourneySession()))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 440))
        defer { window.close() }
        let sections = [
            QuickLinkSection(id: "global", title: "Global Statistics", icon: .system("chart.bar.fill")),
            QuickLinkSection(id: "instrument:Solo_Guitar", title: "Lead", icon: .instrument(.lead)),
            QuickLinkSection(id: "rank-history:Solo_Guitar", title: "Rank History", icon: .system("chart.line.uptrend.xyaxis"),
                             depth: 1, spokenTitle: "Lead Rank History"),
            QuickLinkSection(id: "percentiles:Solo_Guitar", title: "Percentiles", icon: .system("chart.bar.xaxis"),
                             depth: 1, spokenTitle: "Lead Percentiles"),
            QuickLinkSection(id: "bands", title: "Bands", icon: .system("person.3.fill")),
        ]
        page.setGroups(sections.map { section in AKRivalsGroup(section.id, title: section.title, items: (0..<12).map {
            AKRivalsItem("\(section.id)-\($0)", title: "Rival \($0)")
        }) })
        let links = try #require(page.quickLinks)
        links.configure(title: "Quick Links", explicit: sections)
        page.view.layoutSubtreeIfNeeded()
        if let active { links.jump(to: active) }
        let menu = try akQuickMenu(page)
        #expect(menu.title == "Quick Links")
        #expect(menu.items.map { $0.identifier?.rawValue ?? "" } == sections.map(\.id))
        #expect(menu.items.map(\.title) == sections.map(\.accessibilityTitle))
        #expect(menu.items.map(\.indentationLevel) == [0, 0, 1, 1, 0])
        #expect(menu.items.filter { $0.state == .on }.map { $0.identifier?.rawValue ?? "" } == [active ?? "global"])
        #expect(menu.items.allSatisfy { $0.isEnabled && $0.view == nil && $0.action == #selector(AKPageController.chooseQuickLink(_:)) })
        #expect(links.sections.map(\.accessibilityTitle) == ["Global Statistics", "Lead", "Lead Rank History", "Lead Percentiles", "Bands"])
        if let active {
            menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.identifier?.rawValue == active }))
            try await akJourneyAwait { links.jumpTarget == active && links.activeID == active }
        }
    }

    /// The native chooser exposes the actual section names and checked state as AppKit menu items.
    @MainActor
    @Test(.serialized, arguments: [false, true])
    func akQuickLinksNativeChooserExposesNamesAndSelection(_ nested: Bool) async throws {
        let page = AKRivalsListController(context: akQuickContext(try await akJourneySession()))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 440))
        defer { window.close() }
        let ids = ["global", "instrument:Solo_Guitar", "rank-history:Solo_Guitar", "bands"]
        let titles = ["Global Statistics", "Lead", "Rank History", "Bands"]
        page.setGroups(ids.enumerated().map { index, id in
            AKRivalsGroup(id, title: titles[index], items: (0..<14).map { AKRivalsItem("\(id)-\($0)", title: "Rival \($0)") })
        })
        let links = try #require(page.quickLinks)
        links.configure(title: "Quick Links", explicit: ids.enumerated().map { index, id in
            QuickLinkSection(id: id, title: titles[index], icon: index == 1 ? .instrument(.lead) : .system("chart.bar.fill"),
                             depth: index == 2 ? 1 : 0, spokenTitle: index == 2 ? "Lead Rank History" : nil)
        })
        page.view.layoutSubtreeIfNeeded()
        if nested { links.jump(to: ids[2]) }
        let menu = try akQuickMenu(page)
        let current = nested ? 2 : 0
        #expect(menu.items.map(\.title) == ["Global Statistics", "Lead", "Lead Rank History", "Bands"])
        #expect(menu.items.map { $0.identifier?.rawValue ?? "" } == ids)
        #expect(menu.items.enumerated().filter { $0.element.state == .on }.map(\.offset) == [current])
        #expect(menu.items.map { $0.accessibilityLabel() ?? $0.accessibilityTitle() ?? $0.title }
                == ["Global Statistics", "Lead", "Lead Rank History", "Bands"])
        #expect(menu.items.allSatisfy { $0.view == nil && $0.image != nil && $0.isAccessibilityElement() })
        #expect(menu.items.allSatisfy { $0.image?.accessibilityDescription?.isEmpty != false })
        menu.performActionForItem(at: 3)
        try await akJourneyAwait { links.jumpTarget == "bands" && links.activeID == "bands" }
    }

    /// A real one-section page has no toolbar action and its native menu is inert.
    @MainActor
    @Test func akQuickLinksNativeOneSectionIsInert() async throws {
        let page = AKRivalsListController(context: akQuickContext(try await akJourneySession()))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 440))
        defer { window.close() }
        page.setGroups(akQuickGroups(["Only"], rows: 3))
        let links = try #require(page.quickLinks)
        #expect(!links.isAvailable && links.sections.isEmpty)
        #expect(page.table.numberOfRows == 4)
        let heading = try #require(page.table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        #expect(heading.accessibilityRoleDescription() == "heading" && heading.accessibilityLabel() == "Only")
        #expect(page.toolbarActions.allSatisfy { $0.action != #selector(AKPageController.showQuickLinks(_:)) })
        let menu = try akQuickMenu(page)
        #expect(menu.items.map(\.title) == ["No Sections"])
        #expect(menu.items.first?.isEnabled == false && menu.items.first?.action == nil)
        #expect(akQuickRotor(page.view) == nil)
        page.setGroups(akQuickGroups(["A", "B"], rows: 3))
        #expect(links.isAvailable)
        let available = try akQuickMenu(page)
        #expect(available.items.map(\.title) == ["A", "B"])
        #expect(available.items.allSatisfy { $0.isEnabled && $0.action != nil })
        page.setGroups(akQuickGroups(["Only"], rows: 3))
        #expect(!links.isAvailable)
    }

    /// Compete's real top headings precede their native content in the same order as its links.
    @MainActor
    @Test func akQuickLinksNativeCompeteTopSections() async throws {
        let page = AKCompeteController(context: akQuickContext(try await akJourneySession(player: true), section: .compete))
        let window = akJourneyWindow(page, size: CGSize(width: 760, height: 620))
        defer { window.close() }
        try await akJourneyAwait { page.quickLinks?.sections.contains { $0.id == "rivals" } == true }
        let links = try #require(page.quickLinks)
        #expect(links.sections.filter { ["leaderboards", "rivals"].contains($0.id) }.map(\.title) == ["Leaderboards", "Rivals"])
        let menu = try akQuickMenu(page)
        #expect(menu.items.filter { ["leaderboards", "rivals"].contains($0.identifier?.rawValue ?? "") }.map(\.title) == ["Leaderboards", "Rivals"])
        let headings = akJourneyAX(page.view).filter { $0.role == "AXHeading" && ["Leaderboards", "Rivals"].contains($0.name) }
        #expect(headings.first?.name == "Leaderboards")
        if let rival = headings.firstIndex(where: { $0.name == "Rivals" }) { #expect(rival > 0) }
    }

    /// Song Detail publishes the displayed chart and band order in its native chooser.
    @MainActor
    @Test func akQuickLinksNativeSongDetailOrderAndToolbar() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let instruments: Set<Instrument> = [.lead, .bass, .drums, .vocals]
        let page = AKSongDetailPage(song: song, context: akQuickContext(session, instruments: instruments))
        let window = akJourneyWindow(page, size: CGSize(width: 800, height: 650))
        defer { window.close() }
        try await akJourneyAwait { page.quickLinks?.sections.contains { $0.id == "score-history" } == true }
        let links = try #require(page.quickLinks)
        let expected = ["Intensity", "Score History"] + SongDetailPlan.previewInstruments(song, visible: instruments).map(\.label)
            + BandType.allCases.map(\.label)
        #expect(links.sections.map(\.title) == expected)
        let menu = try akQuickMenu(page)
        #expect(menu.items.map(\.title) == expected)
        #expect(menu.items.map { $0.identifier?.rawValue ?? "" } == links.sections.map(\.id))
        #expect(menu.items.filter { $0.state == .on }.map(\.title) == ["Intensity"])
        #expect(page.toolbarActions.contains { $0.identifier.rawValue == "fst.quick-links.open" && $0.title == "Quick Links"
            && $0.action == #selector(AKPageController.showQuickLinks(_:)) })
        let heading = akJourneyAX(page.view).first { $0.id == "fst.song-detail.intensity.heading" }
        #expect(heading?.role == "AXHeading" && heading?.name == "Intensity")
    }

    /// A real Profile retains instrument-qualified nested names and jumps to the selected native section.
    @MainActor
    @Test func akQuickLinksNativeProfileNestedSectionsAndActions() async throws {
        let session = try await akJourneySession(player: true)
        let context = akQuickContext(session, section: .statistics, instruments: [.lead, .bass])
        let page = AKPlayerProfileController(context: context, accountId: "fixture-player-1", displayName: "Fixture Player 1")
        let window = akJourneyWindow(page, size: CGSize(width: 800, height: 680))
        defer { window.close() }
        try await akJourneyAwait { page.quickLinks?.sections.contains { $0.id == "bands" } == true }
        let links = try #require(page.quickLinks)
        #expect(links.sections.map(\.id) == [
            "global", "instrument:Solo_Guitar", "rank-history:Solo_Guitar", "percentiles:Solo_Guitar",
            "instrument:Solo_Bass", "bands",
        ])
        #expect(links.sections.filter { $0.id.hasPrefix("rank-history:") || $0.id.hasPrefix("percentiles:") }.map(\.accessibilityTitle)
            == ["Lead Rank History", "Lead Percentiles"])
        let menu = try akQuickMenu(page)
        #expect(menu.items.map { $0.identifier?.rawValue ?? "" } == links.sections.map(\.id))
        #expect(menu.items.filter { $0.state == .on }.map { $0.identifier?.rawValue ?? "" } == ["global"])
        #expect(menu.items.filter { $0.indentationLevel > 0 }.map(\.title) == ["Lead Rank History", "Lead Percentiles"])
        menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.identifier?.rawValue == "rank-history:Solo_Guitar" }))
        try await akJourneyAwait { links.activeID == "rank-history:Solo_Guitar" }
        let updated = try akQuickMenu(page)
        #expect(updated.items.filter { $0.state == .on }.map { $0.identifier?.rawValue ?? "" } == ["rank-history:Solo_Guitar"])
        #expect(links.activeSection?.accessibilityTitle == "Lead Rank History")
        #expect(akJourneyAX(page.view).contains { $0.role == "AXHeading" && $0.name == "Rank History" })
    }

    /// The canonical categories have distinct symbols and a real Rival Detail keeps their native names and order.
    @MainActor
    @Test func akQuickLinksNativeRivalCategoryNamesAndSymbols() async throws {
        let songs = [1, 2, 3, -1, -2, -30, -40, 5, 10, 20, 40, 60, 80].enumerated().map { index, delta in
            RivalSongComparison(songId: "s\(index)", title: "Song \(index)", artist: nil, instrument: "Solo_Guitar",
                                userRank: 1, rivalRank: 1, rankDelta: delta)
        }
        let categories = RivalCategorization.categorize(songs)
        let sections = categories.map(\.quickLinkSection)
        #expect(sections.map(\.id) == RivalCategorization.keys.map { "rival-category:\($0)" })
        let symbols = sections.compactMap { section -> String? in
            if case let .system(name) = section.icon { return name }
            return nil
        }
        #expect(symbols.count == sections.count && Set(symbols).count == sections.count)
        #expect(symbols.allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
        let page = AKRivalDetailController(context: akQuickContext(try await akJourneySession()), rivalId: "rival",
                                           name: "Rival", scope: nil)
        let window = akJourneyWindow(page, size: CGSize(width: 680, height: 580))
        defer { window.close() }
        page.render(RivalDetailResponse(rival: RivalIdentity(accountId: "rival", displayName: "Rival"), combo: nil,
            instrument: "Solo_Guitar", rankBy: nil, source: nil, totalSongs: songs.count, offset: nil, limit: nil,
            sort: "rankDelta", songs: songs, songsToCompete: nil, yourExclusiveSongs: nil))
        page.view.layoutSubtreeIfNeeded()
        let menu = try akQuickMenu(page)
        #expect(menu.items.map(\.title) == sections.map(\.title))
        #expect(menu.items.map(\.title) == categories.map(\.title))
        #expect(menu.items.allSatisfy { $0.view == nil && $0.isAccessibilityElement() })
    }

    /// AppKit owns menu row geometry and the full title, while the shared policy preserves instrument identity.
    @MainActor
    @Test(.serialized, arguments: [false, true])
    func akQuickLinksNativeInstrumentMenuRetainsFullTitles(_ narrow: Bool) async throws {
        let page = AKRivalsListController(context: akQuickContext(try await akJourneySession()))
        let window = akJourneyWindow(page, size: CGSize(width: narrow ? 340 : 760, height: 480))
        defer { window.close() }
        let sections = [
            QuickLinkSection(id: "global", title: "Global Statistics", icon: .system("chart.bar.fill")),
            QuickLinkSection(id: "lead", title: "Lead", icon: .instrument(.lead)),
            QuickLinkSection(id: "bass", title: "Bass", icon: .instrument(.bass)),
            QuickLinkSection(id: "long", title: "Pro Cymbals Expert Plus", icon: .instrument(.proCymbals)),
            QuickLinkSection(id: "nested", title: "Rank History", icon: .system("chart.line.uptrend.xyaxis"),
                             depth: 1, spokenTitle: "Pro Cymbals Rank History"),
        ]
        page.setGroups(akQuickGroups(sections.map(\.id), rows: 3))
        page.links.configure(title: "Quick Links", explicit: sections)
        let menu = try akQuickMenu(page)
        #expect(menu.items.map(\.title) == sections.map(\.accessibilityTitle))
        #expect(menu.items.allSatisfy { $0.view == nil && $0.isAccessibilityElement() })
        #expect(menu.items.dropFirst(3).first?.title == "Pro Cymbals Expert Plus")
        #expect(menu.items.dropFirst(4).first?.title == "Pro Cymbals Rank History")
        #expect(menu.items.dropFirst(4).first?.indentationLevel == 1)
        #expect(sections[4].accessibilityTitle == "Pro Cymbals Rank History")
        #expect(sections[1].icon == .instrument(.lead) && sections[2].icon == .instrument(.bass))
    }

    /// Each native Settings pane retains its ordered named sections without a Quick Links entry or rotor.
    @MainActor
    @Test(.serialized, arguments: SettingsPane.allCases)
    func akQuickLinksNativeSettingsSectionsAndAbsence(_ pane: SettingsPane) async throws {
        let session = try await akJourneySession()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                                section: .settings, surface: .settingsWindow)
        let page = AKSettingsViewController(context: context, pane: pane, hasLicenses: true)
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 650))
        defer { window.close() }
        let expected: [SettingsPane: [String]] = [
            .general: ["Accessibility", "Item Shop", "Leaderboards", "Reset Settings"],
            .sync: ["Sync", "Network Settings", "Manage Storage", "Clear Synced Data"],
            .songs: ["Song Rows", "Show Instruments", "Show Instrument Metadata"],
            .paths: ["CHOpt Paths", "Invalid Scores"],
            .guides: ["First Run Guides"],
            .service: [ServiceInfoText.title],
            .about: ["Festival Score Tracker Version", "Information"],
        ]
        let nodes = akJourneyAX(page.view)
        let names = try #require(expected[pane])
        let indices = try names.map { name in try #require(nodes.firstIndex { $0.name == name }, "\(pane): \(name)") }
        #expect(indices == indices.sorted(), "\(pane): \(nodes)")
        #expect(names.allSatisfy { name in nodes.contains { $0.name == name && $0.role == "AXHeading" } })
        #expect(page.quickLinks == nil && page.toolbarActions.isEmpty)
        #expect(!nodes.contains { $0.id == "fst.quick-links.open" || $0.name == "Quick Links" })
        #expect(akQuickRotor(page.view) == nil)

        let columns: [SettingsPane: [[String]]] = [
            .general: [["Accessibility", "Item Shop", "Leaderboards"], ["Reset Settings"]],
            .songs: [["Song Rows", "Show Instruments"], ["Show Instrument Metadata"]],
            .paths: [["CHOpt Paths"], ["Invalid Scores"]],
        ]
        if let columns = columns[pane] {
            let page = AKSettingsViewController(context: context, pane: pane, hasLicenses: true)
            let wideWindow = akJourneyWindow(page, size: CGSize(width: 1100, height: 720))
            defer { wideWindow.close() }
            try #require(page.view.bounds.width >= 760)
            let frames = try columns.map { column in
                try column.map { name in
                    let heading = try #require(akQuickHeading(page.view, name), "\(pane): \(name)")
                    let frame = akQuickFrame(heading, in: page.view)
                    #expect(frame.width > 0 && frame.height > 0, "\(pane): \(name) \(frame)")
                    #expect(akJourneyAX(page.view).contains { $0.name == name && $0.role == "AXHeading" })
                    return frame
                }
            }
            for column in frames {
                #expect(column.indices.dropFirst().allSatisfy {
                    abs(column[$0].minX - column[$0 - 1].minX) <= 1 && column[$0].minY > column[$0 - 1].minY
                })
            }
            let left = try #require(frames.first?.first), right = try #require(frames.last?.first)
            #expect(right.minX > left.minX && abs(right.minY - left.minY) <= 1, "\(pane): \(frames)")
        }
    }

    /// The real Rivals toolbar chrome is included in the native landing and its heading remains semantic.
    @MainActor
    @Test func akQuickLinksNativeLandingClearsRivalsChrome() async throws {
        let page = AKRivalsController(context: akQuickContext(try await akJourneySession(), section: .rivals))
        let window = akJourneyWindow(page, size: CGSize(width: 680, height: 520))
        defer { window.close() }
        page.setGroups(akQuickGroups(["A", "B", "C", "D"], rows: 14))
        page.view.layoutSubtreeIfNeeded()
        let tab = try #require(page.view.subviews.compactMap { $0 as? NSSegmentedControl }.first)
        #expect(!tab.isHiddenOrHasHiddenAncestor && tab.accessibilityLabel() == "View")
        let menu = try akQuickMenu(page)
        menu.performActionForItem(at: 2)
        try await akJourneyAwait { page.links.isLanded("C") }
        let frame = try #require(page.links.currentFrame(for: "C"))
        #expect(abs(frame.minY - QuickLinks.defaultActivationOffset) <= 1.5)
        let row = 2 * (14 + 1)
        let heading = try #require(page.table.view(atColumn: 0, row: row, makeIfNecessary: true))
        #expect(heading.accessibilityRoleDescription() == "heading")
        #expect(heading.accessibilityLabel() == "C")
        let chrome = akQuickFrame(tab, in: page.view)
        let title = akQuickFrame(heading, in: page.view)
        let clip = akQuickFrame(page.scroll.contentView, in: page.view)
        #expect(title.minY >= chrome.maxY - 1 && title.maxY <= clip.maxY)
        #expect(title.minY - clip.minY >= QuickLinks.defaultActivationOffset - 1.5)
        #expect(page.table.rect(ofRow: row).minY - page.scroll.contentView.bounds.minY
                >= page.scroll.contentInsets.top + QuickLinks.defaultActivationOffset - 1.5)
    }

    /// The real native list lands headings below chrome, releases an old target, and keeps successive jumps on the last target.
    @MainActor
    @Test(.serialized, arguments: [false, true])
    func akQuickLinksNativeSuccessiveLandingsStayAtTheLastHeading(_ narrow: Bool) async throws {
        let page = AKRivalsListController(context: akQuickContext(try await akJourneySession()))
        let window = akJourneyWindow(page, size: CGSize(width: narrow ? 340 : 760, height: 460))
        defer { window.close() }
        let titles = ["A", "B", "C", "D", "E", "F", "G"]
        page.setGroups(akQuickGroups(titles, rows: narrow ? 20 : 14))
        page.view.layoutSubtreeIfNeeded()
        let links = try #require(page.quickLinks)
        let menu = try akQuickMenu(page)
        let viewport = page.scroll.contentView.bounds.height
        let probeSerials = AKQuickLandingSerials()
        let probe = AKObservation(track: { _ = links.jumpSerial }, apply: { probeSerials.append(links.jumpSerial) })
        defer { probe.cancel() }
        for title in ["C", "B", "D", "E"] {
            let row = try #require(page.table.numberOfRows > 0 ? (titles.firstIndex(of: title).map { $0 * (narrow ? 21 : 15) }) : nil)
            menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.identifier?.rawValue == title }))
            try await akJourneyAwait {
                page.view.layoutSubtreeIfNeeded()
                return links.activeID == title && links.currentFrame(for: title).map {
                    abs($0.minY - QuickLinks.defaultActivationOffset) <= 1.5
                } == true
            }
            let frame = page.table.rect(ofRow: row)
            let top = frame.minY - page.scroll.contentView.bounds.minY
            #expect(abs(top - QuickLinks.defaultActivationOffset) <= 1.5)
            #expect(frame.height >= 44 && top + frame.height <= viewport)
            let heading = try #require(page.table.view(atColumn: 0, row: row, makeIfNecessary: true))
            #expect(heading.accessibilityRoleDescription() == "heading" && heading.accessibilityLabel() == title)
            let visible = akQuickFrame(heading, in: page.view)
            let clip = akQuickFrame(page.scroll.contentView, in: page.view)
            #expect(abs(visible.minY - clip.minY - QuickLinks.defaultActivationOffset) <= 1.5)
            #expect(visible.height >= 44 && visible.maxY <= clip.maxY)
        }
        #expect(links.activeID == "E" && links.activeSection?.title == "E")
        #expect(links.jumpTarget == "E" && links.isLanded("E"))
        let frame = try #require(links.currentFrame(for: "E"))
        let origin = page.scroll.contentView.bounds.minY
        page.view.layoutSubtreeIfNeeded()
        #expect(page.scroll.contentView.bounds.minY == origin && links.currentFrame(for: "E") == frame)
        #expect(links.activeID == "E")

        let before = links.jumpSerial
        let overlapping = ["C", "B", "D", "E", "F"]
        for title in overlapping {
            menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.identifier?.rawValue == title }))
        }
        let finalSerial = links.jumpSerial
        #expect(finalSerial - before == overlapping.count)
        #expect(links.activeID == "F")
        try await akJourneyAwait { probeSerials.values.contains(finalSerial) && links.isLanded("F") }
        let finalRow = try #require(titles.firstIndex(of: "F").map { $0 * (narrow ? 21 : 15) })
        let finalFrame = try #require(links.currentFrame(for: "F"))
        let finalOrigin = page.scroll.contentView.bounds.minY
        let finalHeading = try #require(page.table.view(atColumn: 0, row: finalRow, makeIfNecessary: true))
        let nativeFinalFrame = finalHeading.convert(finalHeading.bounds, to: page.table)
        #expect(finalHeading.accessibilityRoleDescription() == "heading")
        #expect(finalHeading.accessibilityLabel() == "F")
        #expect(links.activeSection?.title == "F")
        #expect(links.jumpTarget == "F")
        #expect(abs(finalFrame.minY - QuickLinks.defaultActivationOffset) <= 1.5)
        #expect(finalFrame.minY >= 0 && finalFrame.maxY <= viewport)
        #expect(abs(nativeFinalFrame.minY - finalOrigin - QuickLinks.defaultActivationOffset) <= 1.5)
        #expect(nativeFinalFrame.maxY - finalOrigin <= viewport)
        let checked = page.quickLinksMenu().items.filter { $0.state == .on }.compactMap { $0.identifier?.rawValue }
        #expect(checked == ["F"])
        for _ in 0..<3 {
            await withCheckedContinuation { continuation in
                RunLoop.main.perform { continuation.resume() }
            }
            page.view.layoutSubtreeIfNeeded()
            let current = links.currentFrame(for: "F")
            let scrollOrigin = page.scroll.contentView.bounds.minY
            #expect(current == finalFrame && abs(scrollOrigin - finalOrigin) <= 1.5)
            #expect(links.activeID == "F" && links.jumpTarget == "F")
        }
        let settled = page.quickLinksMenu().items.filter { $0.state == .on }.compactMap { $0.identifier?.rawValue }
        #expect(settled == ["F"])
    }
}

/// Collects deferred native jump observations without introducing a timing sleep.
@MainActor
private final class AKQuickLandingSerials {
    private(set) var values: [Int] = []
    func append(_ value: Int) { values.append(value) }
}
#endif
