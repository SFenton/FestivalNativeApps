#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

// MARK: - Native Quick Links closure

@MainActor
private func akClosureContext(_ session: FestivalSession, section: FestivalSection = .rivals,
                              instruments: Set<Instrument> = [.lead, .bass]) -> AKContext {
    AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
              section: section, visibleInstruments: instruments)
}

@MainActor
private func akClosureRotor(_ page: AKPageController) throws -> NSAccessibilityCustomRotor {
    let rotors = page.view.value(forKey: "accessibilityCustomRotors") as? [NSAccessibilityCustomRotor]
    return try #require(rotors?.first { $0.label == "Quick Links" })
}

@MainActor
private func akClosureEntries(_ rotor: NSAccessibilityCustomRotor, previous: Bool = false) throws -> [String] {
    let search = try #require(rotor.itemSearchDelegate)
    var result: [String] = []
    var current: NSAccessibilityCustomRotor.ItemResult?
    for _ in 0..<30 {
        let parameters = NSAccessibilityCustomRotor.SearchParameters()
        parameters.currentItem = current
        parameters.searchDirection = previous ? .previous : .next
        guard let next = search.rotor(rotor, resultFor: parameters) else { break }
        result.append(try #require(next.customLabel))
        current = next
    }
    return result
}

@MainActor
private func akClosureGroups(_ sections: [QuickLinkSection]) -> [AKRivalsGroup] {
    sections.map { section in
        AKRivalsGroup(section.id, title: section.title, items: (0..<14).map {
            AKRivalsItem("\(section.id)-\($0)", title: "Rival \($0)")
        })
    }
}

@MainActor
private func akClosureHeading(_ root: NSView, _ title: String) -> NSView? {
    if root.accessibilityRoleDescription() == "heading",
       (root.accessibilityLabel() ?? (root as? NSTextField)?.stringValue) == title { return root }
    for child in root.subviews { if let match = akClosureHeading(child, title) { return match } }
    return nil
}

@MainActor
@Suite(.serialized)
struct AKQuickLinksClosureTests {
    @Test func nativeRotorUsesSpokenNestedOrderAndLoadsRealHeadings() async throws {
        let page = AKRivalsListController(context: akClosureContext(try await akJourneySession()))
        let window = akJourneyWindow(page, size: CGSize(width: 680, height: 520))
        defer { window.close() }
        let sections = [
            QuickLinkSection(id: "global", title: "Global Statistics"),
            QuickLinkSection(id: "lead", title: "Lead", icon: .instrument(.lead)),
            QuickLinkSection(id: "history", title: "Rank History", depth: 1, spokenTitle: "Lead Rank History"),
            QuickLinkSection(id: "percentiles", title: "Percentiles", depth: 1, spokenTitle: "Lead Percentiles"),
            QuickLinkSection(id: "bands", title: "Bands"),
        ]
        page.setGroups(akClosureGroups(sections))
        page.links.configure(title: "Quick Links", explicit: sections)
        page.pageToolsDidChange()
        let rotor = try akClosureRotor(page)
        #expect(try akClosureEntries(rotor) == ["Global Statistics", "Lead", "Lead Rank History", "Lead Percentiles", "Bands"])
        #expect(try akClosureEntries(rotor, previous: true) == ["Bands", "Lead Percentiles", "Lead Rank History", "Lead", "Global Statistics"])
        let search = try #require(rotor.itemSearchDelegate)
        let loader = try #require(rotor.itemLoadingDelegate)
        var current: NSAccessibilityCustomRotor.ItemResult?
        for _ in 0..<3 {
            let parameters = NSAccessibilityCustomRotor.SearchParameters()
            parameters.searchDirection = .next
            parameters.currentItem = current
            current = search.rotor(rotor, resultFor: parameters)
        }
        let entry = try #require(current)
        #expect(entry.customLabel == "Lead Rank History")
        let token = try #require(entry.itemLoadingToken)
        let target = try #require(loader.accessibilityElement(withToken: token) as? NSView)
        #expect(target.accessibilityRoleDescription() == "heading" && target.accessibilityLabel() == "Rank History")
        try await akJourneyAwait { page.links.activeID == "history" && page.links.isLanded("history") }
        let menu = page.quickLinksMenu()
        #expect(menu.items.map(\.title) == ["Global Statistics", "Lead", "Lead Rank History", "Lead Percentiles", "Bands"])
        #expect(menu.items.filter { $0.state == .on }.map { $0.identifier?.rawValue } == ["history"])
        #expect(menu.items[2].accessibilityLabel() == "Lead Rank History")
        #expect(menu.items[2].accessibilityIdentifier() == "fst.quick-links.item.history")
        #expect(menu.items[2].isAccessibilitySelected())
        #expect(menu.items[2].indentationLevel == 1)
        #expect(menu.items.filter { $0.isAccessibilitySelected() }.count == 1)
        page.setGroups([AKRivalsGroup("only", title: "Only", items: [])])
        #expect(try akClosureEntries(rotor).isEmpty)
    }

    @Test func nativeCompeteRotorKeepsOnlyTheTwoTopSections() async throws {
        let page = AKCompeteController(context: akClosureContext(try await akJourneySession(player: true), section: .compete))
        let window = akJourneyWindow(page, size: CGSize(width: 760, height: 620))
        defer { window.close() }
        try await akJourneyAwait { page.quickLinks?.sections.contains { $0.id == "rivals" } == true }
        let rotor = try akClosureRotor(page)
        #expect(try akClosureEntries(rotor) == ["Leaderboards", "Rivals"])
        #expect(page.quickLinksMenu().items.map(\.title) == ["Leaderboards", "Rivals"])
        #expect(page.toolbarActions.contains { $0.action == #selector(AKPageController.showQuickLinks(_:)) })
    }

    @Test func nativeSongDetailRotorIncludesRealChartAndBandOrder() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let page = AKSongDetailPage(song: song, context: akClosureContext(session, section: .songs, instruments: [.lead, .bass, .drums, .vocals]))
        let window = akJourneyWindow(page, size: CGSize(width: 800, height: 650))
        defer { window.close() }
        try await akJourneyAwait { page.quickLinks?.sections.contains { $0.id == "score-history" } == true }
        let rotor = try akClosureRotor(page)
        let links = try #require(page.quickLinks)
        #expect(try akClosureEntries(rotor) == links.sections.map(\.accessibilityTitle))
        #expect(Array(try akClosureEntries(rotor).prefix(2)) == ["Intensity", "Score History"])
        #expect(Array(try akClosureEntries(rotor).suffix(3)) == BandType.allCases.map(\.label))
        let toolbar = try #require(page.toolbarActions.first { $0.action == #selector(AKPageController.showQuickLinks(_:)) })
        #expect(toolbar.title == "Quick Links")
    }

    @Test func nativeProfileNestedMenuAndHeadingFollowTheInstrument() async throws {
        let session = try await akJourneySession(player: true)
        let page = AKPlayerProfileController(context: akClosureContext(session, section: .statistics),
                                             accountId: "fixture-player-1", displayName: "Fixture Player 1")
        let window = akJourneyWindow(page, size: CGSize(width: 800, height: 680))
        defer { window.close() }
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            return page.quickLinks?.sections.contains { $0.id == "bands" } == true
                && qzNativeControl("fst.player.rank-history.Solo_Guitar", in: page.view) != nil
                && qzNativeControl("fst.player.bands.group.quads", in: page.view) != nil
                && !akJourneyAX(page.view).contains { $0.role == "AXBusyIndicator" }
                && akClosureHeading(page.view, "Rank History") != nil
        }
        let links = try #require(page.quickLinks)
        let rotor = try akClosureRotor(page)
        #expect(try akClosureEntries(rotor) == ["Global Statistics", "Lead", "Lead Rank History", "Lead Percentiles", "Bass", "Bands"])
        let menu = page.quickLinksMenu()
        #expect(menu.items.filter { $0.indentationLevel > 0 }.map(\.title) == ["Lead Rank History", "Lead Percentiles"])
        let search = try #require(rotor.itemSearchDelegate)
        let parameters = NSAccessibilityCustomRotor.SearchParameters()
        parameters.searchDirection = .next
        let global = try #require(search.rotor(rotor, resultFor: parameters))
        parameters.currentItem = global
        let lead = try #require(search.rotor(rotor, resultFor: parameters))
        parameters.currentItem = lead
        let history = try #require(search.rotor(rotor, resultFor: parameters))
        let token = try #require(history.itemLoadingToken)
        let target = try #require(rotor.itemLoadingDelegate?.accessibilityElement(withToken: token) as? NSView)
        #expect(target.accessibilityRoleDescription() == "heading")
        #expect(target.accessibilityLabel() == "Rank History")
        #expect(akClosureHeading(page.view, "Rank History") === target)
        let scroll = try #require(page.activeScrollView)
        let document = try #require(scroll.documentView)
        let chart = try #require(qzNativeControl("fst.player.rank-history.Solo_Guitar", in: page.view))
        #expect(target.superview === chart.superview)
        func landed() -> Bool {
            page.view.layoutSubtreeIfNeeded()
            let frame = target.convert(target.bounds, to: document)
            let desired = frame.minY - QuickLinks.defaultActivationOffset
            let limit = max(0, document.bounds.height - document.visibleRect.height)
            return abs(document.visibleRect.minY - min(limit, max(0, desired))) <= 1.5
                && document.visibleRect.contains(frame)
        }
        try await akJourneyAwait { links.activeID == "rank-history:Solo_Guitar" && landed() }
        #expect(page.quickLinksMenu().items.filter { $0.state == .on }.map(\.title) == ["Lead Rank History"])
        let frame = target.convert(target.bounds, to: document)
        let desired = frame.minY - QuickLinks.defaultActivationOffset
        let limit = max(0, document.bounds.height - document.visibleRect.height)
        #expect(abs(document.visibleRect.minY - min(limit, max(0, desired))) <= 1.5,
                "heading \(frame), viewport \(document.visibleRect), end \(limit)")
        #expect(document.visibleRect.contains(frame))
    }

    @Test(.serialized, arguments: [1.0, 1.75])
    func nativeOversizedAndLastHeadingsStayWholeAtTheLandingLine(_ scale: CGFloat) async throws {
        let page = AKRivalsListController(context: akClosureContext(try await akJourneySession()))
        page.textScale = scale
        let window = akJourneyWindow(page, size: CGSize(width: 340, height: 460))
        defer { window.close() }
        let sections = [
            ("first", "App Settings", 7), ("second", "Accessibility", 4), ("third", "Item Shop", 2),
            ("fourth", "Show Instruments", 14), ("fifth", "Show Instrument Metadata", 8),
            ("sixth", "Service Info", 2), ("seventh", "First Run Guides", 9), ("eighth", "Reset Settings", 1),
        ]
        page.setGroups(sections.map { id, title, count in
            AKRivalsGroup(id, title: title, items: (0..<count).map { index in
                let title = id == "fourth" ? String(repeating: "An enlarged native option with wrapping text. ", count: 3) : "\(title) option \(index)"
                return AKRivalsItem("\(id)-\(index)", title: title, wraps: id == "fourth")
            })
        })
        page.view.layoutSubtreeIfNeeded()
        let viewport = page.scroll.contentView.bounds.height
        let fourth = try #require(page.groupRows.first { $0.id == "fourth" })
        let fifth = try #require(page.groupRows.first { $0.id == "fifth" })
        let fourthExtent = page.table.rect(ofRow: fifth.index).minY - page.table.rect(ofRow: fourth.index).minY
        if scale > 1 { #expect(fourthExtent > viewport) }
        for id in ["third", "second", "fourth", "sixth", "eighth"] {
            let section = try #require(sections.first { $0.0 == id })
            let group = try #require(page.groupRows.first { $0.id == id })
            let menu = page.quickLinksMenu()
            let item = try #require(menu.items.firstIndex { $0.identifier?.rawValue == id })
            menu.performActionForItem(at: item)
            let last = id == sections.last?.0
            func landed() -> Bool {
                page.view.layoutSubtreeIfNeeded()
                let origin = page.scroll.contentView.bounds.minY
                let frame = page.table.rect(ofRow: group.index)
                let end = max(0, page.table.bounds.height - viewport)
                let expected = min(end, max(0, frame.minY - QuickLinks.defaultActivationOffset))
                return page.links.activeID == id && abs(origin - expected) <= 1.5
                    && frame.minY - origin >= QuickLinks.defaultActivationOffset - 1.5
                    && frame.maxY - origin <= viewport
            }
            try await akJourneyAwait { landed() }
            let heading = try #require(page.table.view(atColumn: 0, row: group.index, makeIfNecessary: true))
            let frame = page.table.rect(ofRow: group.index)
            let origin = page.scroll.contentView.bounds.minY
            let top = frame.minY - origin
            let end = max(0, page.table.bounds.height - viewport)
            let selected = page.quickLinksMenu().items.filter { $0.state == .on }.compactMap { $0.identifier?.rawValue }
            let nativeFrame = heading.convert(heading.bounds, to: page.table)
            let nodes = akJourneyAX(page.view)
            #expect(selected == [id])
            #expect(page.links.activeSection?.title == section.1)
            #expect(heading.accessibilityRoleDescription() == "heading")
            #expect(heading.accessibilityLabel() == section.1)
            #expect(heading.isAccessibilityElement())
            #expect(nodes.contains { $0.id == "fst.rivals.section.\(id)" && $0.name == section.1 && $0.role == "AXHeading" })
            #expect(frame.height >= 44 && top + frame.height <= viewport)
            #expect(abs(nativeFrame.minY - frame.minY) <= 1.5 && nativeFrame.maxY - origin <= viewport)
            if last {
                #expect(abs(origin - end) <= 1.5)
                #expect(top > QuickLinks.defaultActivationOffset + 1.5)
            } else {
                #expect(abs(top - QuickLinks.defaultActivationOffset) <= 1.5)
            }
        }
    }

    @Test func nativeRivalCategoriesKeepDecorativeDistinctImages() async throws {
        let page = AKRivalsListController(context: akClosureContext(try await akJourneySession()))
        let window = akJourneyWindow(page, size: CGSize(width: 680, height: 520))
        defer { window.close() }
        page.setGroups(RivalCategorization.keys.map { AKRivalsGroup($0, title: $0, items: []) })
        let menu = page.quickLinksMenu()
        #expect(menu.items.count == RivalCategorization.keys.count)
        #expect(menu.items.compactMap(\.image).count == RivalCategorization.keys.count)
        for item in menu.items {
            #expect(item.image?.accessibilityDescription?.isEmpty != false)
            #expect(item.view == nil)
            #expect(item.isAccessibilityElement())
        }
        #expect(Set(menu.items.compactMap { $0.image?.tiffRepresentation }).count == RivalCategorization.keys.count)
        #expect(menu.items.map { $0.identifier?.rawValue } == RivalCategorization.keys)
        #expect(menu.items.map { $0.accessibilityIdentifier() } == RivalCategorization.keys.map { "fst.quick-links.item.rival-category:\($0)" })
    }

    @Test func nativeToolbarAndGoExposeTheSameActiveSection() async throws {
        let model = MacAppModel(session: try await akJourneySession(player: true), storage: nil, initial: .compete)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.orderOut(nil)
        defer { withExtendedLifetime(owner) { window.close() } }
        let bar = AKMainMenu.build(owner: owner)
        let go = try #require(bar.items.first { $0.title == "Go" }?.submenu)
        let entry = try #require(go.items.first { $0.identifier?.rawValue == "fst.quick-links.menu" })
        try await akJourneyAwait { owner.publishedQuickLinks?.sections.map(\.id) == ["leaderboards", "rivals"] }
        let links = try #require(owner.publishedQuickLinks)
        links.jump(to: "rivals")
        owner.menuDelegate?.menuNeedsUpdate(go)
        #expect(entry.accessibilityLabel() == "Quick Links")
        #expect(entry.accessibilityHelp() == "Jumps to a section of this page")
        #expect(entry.accessibilityValue() as? String == "Rivals")
        let item = try #require(window.toolbar?.items.first { $0.action == #selector(AKPageController.showQuickLinks(_:)) })
        let button = try #require(item.view as? NSButton)
        #expect(button.accessibilityIdentifier() == "fst.quick-links.open")
        #expect(button.accessibilityRole() == .menuButton)
        #expect(button.accessibilityLabel() == "Quick Links")
        #expect(button.accessibilityHelp() == "Jumps to a section of this page")
        try await akJourneyAwait { button.accessibilityValue() as? String == "Rivals" }
        #expect(item.toolTip == "Jumps to a section of this page")
        let submenu = try #require(entry.submenu)
        owner.menuDelegate?.menuNeedsUpdate(submenu)
        #expect(submenu.items.filter { $0.state == .on }.map { $0.identifier?.rawValue } == ["rivals"])
        #expect(submenu.items.filter { $0.isAccessibilitySelected() }.map { $0.identifier?.rawValue } == ["rivals"])
        submenu.performActionForItem(at: try #require(submenu.items.firstIndex { $0.identifier?.rawValue == "leaderboards" }))
        try await akJourneyAwait { button.accessibilityValue() as? String == "Leaderboards" }
    }

    @Test func nativeSettingsKeepSemanticHeadingsWithoutQuickLinks() async throws {
        let session = try await akJourneySession()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                                section: .settings, surface: .settingsWindow)
        let page = AKSettingsViewController(context: context, pane: .general)
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 650))
        defer { window.close() }
        page.view.layoutSubtreeIfNeeded()
        for title in ["Accessibility", "Item Shop", "Leaderboards", "Reset Settings"] {
            let heading = try #require(akClosureHeading(page.view, title))
            #expect(heading.isAccessibilityElement())
        }
        #expect(page.quickLinks == nil && page.toolbarActions.isEmpty)
        let rotor = page.view.value(forKey: "accessibilityCustomRotors") as? [NSAccessibilityCustomRotor]
        #expect(rotor?.isEmpty != false)
        let wide = AKSettingsViewController(context: context, pane: .general)
        let wideWindow = akJourneyWindow(wide, size: CGSize(width: 1100, height: 720))
        defer { wideWindow.close() }
        wide.view.layoutSubtreeIfNeeded()
        let nodes = akJourneyAX(wide.view)
        let names = ["Accessibility", "Item Shop", "Leaderboards", "Reset Settings"]
        #expect(nodes.filter { $0.role == "AXHeading" && names.contains($0.name) }.map(\.name) == names)
    }
}
#endif
