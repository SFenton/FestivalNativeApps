#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

@Suite(.serialized)
struct AKSongsSearchBackParityTests {
    /// Opens the fixture Pulse row through its native accessibility action and uses the toolbar Back action.
    @MainActor
    @Test func baselinePulseDetailAndBack() async throws {
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: [])
        defer { fixture.terminate() }
        let session = try akJourneySession(origin: origin, account: ("fixture-player-1", "Fixture Player 1"))
        let model = MacAppModel(session: session, storage: nil, initial: .songs)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        window.setContentSize(NSSize(width: 1100, height: 700))
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        let pulseID = "fst.songs.row.fixture-pulse"
        let orbitID = "fst.songs.row.fixture-orbit"
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(root)
            return nodes.contains { $0.id == pulseID && $0.role == "AXButton" && $0.name.contains("Fixture Pulse") }
                && nodes.contains { $0.id == orbitID && $0.role == "AXButton" && $0.name.contains("Fixture Orbit") }
        }
        let initial = akJourneyReachableAX(root)
        let initialRows = initial.filter { $0.id == pulseID || $0.id == orbitID }
        #expect(initialRows.map(\.id) == [orbitID, pulseID])
        #expect(initialRows.allSatisfy { $0.enabled })
        let pulse = try #require(views(root).first { $0.accessibilityIdentifier() == pulseID })
        try #require(pulse.isAccessibilityElement())
        let beforeImage = try akJourneyBitmap(window, name: "songs-baseline-before", reachableOnly: true)
        #expect(nativeHostedContent(beforeImage).inkFraction > 0.0003)
        print("SONGS_BASELINE before rows=\(initialRows) window=\(window.frame)")

        try #require(pulse.accessibilityPerformPress())
        try await akJourneyAwait {
            akJourneyReachableAX(root).contains {
                $0.id == "fst.song-detail.hero-title" && $0.name == "Fixture Pulse"
            }
        }
        guard case let .songDetail(song)? = model.navigation.paths[.songs]?.last else {
            Issue.record("Pulse action did not open Song Detail")
            return
        }
        #expect(song.songId == "fixture-pulse")
        let detailAX = akJourneyReachableAX(root)
        let hero = try #require(detailAX.first { $0.id == "fst.song-detail.hero-title" })
        if #available(macOS 26, *) {
            #expect(hero.role == "AXHeading")
        } else {
            #expect(hero.role == "AXStaticText")
        }
        #expect(hero.name == "Fixture Pulse")
        let heroView = try #require(views(root).first { $0.accessibilityIdentifier() == "fst.song-detail.hero-title" })
        #expect(heroView.accessibilityRoleDescription() == "heading")
        let detailImage = try akJourneyBitmap(window, name: "songs-baseline-detail", reachableOnly: true)
        #expect(nativeHostedContent(detailImage).inkFraction > 0.0003)
        print("SONGS_BASELINE opened id=\(song.songId) hero=\(hero)")

        let back = try #require(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "fst.toolbar.back" })
        try #require(back.isEnabled)
        try #require(NSApplication.shared.sendAction(try #require(back.action), to: back.target, from: back))
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(root)
            return (model.navigation.paths[.songs]?.isEmpty ?? true)
                && nodes.contains { $0.id == pulseID && $0.role == "AXButton" }
                && nodes.contains { $0.id == orbitID && $0.role == "AXButton" }
        }
        let returnedRows = akJourneyReachableAX(root).filter { $0.id == pulseID || $0.id == orbitID }
        #expect(returnedRows.map(\.id) == [orbitID, pulseID])
        #expect(returnedRows.allSatisfy { $0.enabled })
        #expect(returnedRows.contains { $0.id == pulseID && $0.name.contains("Fixture Pulse") })
        #expect(returnedRows.contains { $0.id == orbitID && $0.name.contains("Fixture Orbit") })
        let returnImage = try akJourneyBitmap(window, name: "songs-baseline-return", reachableOnly: true)
        #expect(nativeHostedContent(returnImage).inkFraction > 0.0003)
        print("SONGS_BASELINE back rows=\(returnedRows) focus=\(String(describing: window.firstResponder))")
    }

    /// Drives the retained Songs page through a filtered, scrolled keyboard selection and Back.
    @MainActor
    @Test func filteredSelectionReturnsToItsReadingPosition() async throws {
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: ["--large-catalogue"])
        defer { fixture.terminate() }
        let session = try akJourneySession(origin: origin, account: ("fixture-player-1", "Fixture Player 1"))
        let model = MacAppModel(session: session, storage: nil, initial: .songs)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        window.setContentSize(NSSize(width: 900, height: 520))
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        try await akJourneyAwait {
            views(root).compactMap { $0 as? NSCollectionView }.contains { collection in
                collection.accessibilityIdentifier() == "fst.songs.list"
                    && (0..<collection.numberOfSections).reduce(0, { $0 + collection.numberOfItems(inSection: $1) }) > 100
            }
        }
        let field = try #require(views(root).compactMap { $0 as? NSSearchField }
            .first { $0.accessibilityIdentifier() == "fst.songs.search" })
        let songs = try #require(views(root).compactMap { $0 as? AKSongsList }.first)
        let list = try #require(songs.scrollView.documentView as? NSCollectionView)
        try #require(window.makeFirstResponder(field))
        field.stringValue = "Theory"
        let delegate = try #require(field.delegate)
        delegate.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        try await akJourneyAwait {
            songs.selectionCount == 26 && views(root).compactMap { $0 as? NSTextField }
                .contains { $0.accessibilityIdentifier() == "fst.songs.subtitle" && $0.stringValue == "26 Filtered Songs · 110 Total Songs" }
        }
        try #require(window.makeFirstResponder(list))
        for _ in 0..<13 { try key(window, "down") }
        root.layoutSubtreeIfNeeded()
        try #require(songs.copyText == "Mirage Theory")
        let selected = try #require(list.selectionIndexPaths.first)
        let layout = try #require(list.collectionViewLayout)
        let selectedFrame = try #require(layout.layoutAttributesForItem(at: selected)?.frame)
        let scroll = songs.scrollView
        scroll.contentView.scroll(to: NSPoint(x: 0, y: selectedFrame.minY + 13))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await akJourneyAwait {
            root.layoutSubtreeIfNeeded()
            return list.item(at: selected) != nil && scroll.contentView.bounds.minY > 0
        }
        let selectedView = try #require(list.item(at: selected)?.view)
        let selectedID = selectedView.accessibilityIdentifier()
        #expect(selectedID == "fst.songs.row.fixture-song-53")
        #expect(selectedView.isAccessibilitySelected())
        #expect(window.firstResponder === list)
        let beforeOffset = scroll.contentView.bounds.minY
        try #require(beforeOffset > 0)
        let visibleBefore = visibleRows(list)
        try #require(visibleBefore.contains(selectedID))
        let beforeAX = akJourneyReachableAX(root)
        #expect(beforeAX.contains { $0.id == "fst.songs.search" && $0.role == "AXSearchField" && $0.name == "Filter Songs" && $0.value == "Theory" })
        #expect(beforeAX.contains { $0.id == selectedID && $0.role == "AXButton" && $0.name.contains("Mirage Theory") && $0.selected })
        _ = try akJourneyBitmap(window, name: "songs-search-before", reachableOnly: true)
        print("SONGS_SEARCH_BACK before query=Theory selected=\(selectedID) offset=\(beforeOffset) visible=\(visibleBefore)")

        try key(window, "return")
        try await akJourneyAwait {
            akJourneyReachableAX(root).contains { $0.id == "fst.song-detail.hero-title" && $0.name == "Mirage Theory" }
        }
        guard case let .songDetail(song)? = model.navigation.paths[.songs]?.last else {
            Issue.record("Return did not open Song Detail")
            return
        }
        #expect(song.songId == "fixture-song-53")
        _ = try akJourneyBitmap(window, name: "songs-search-detail", reachableOnly: true)
        let back = try #require(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "fst.toolbar.back" })
        try #require(back.isEnabled)
        try #require(NSApplication.shared.sendAction(try #require(back.action), to: back.target, from: back))
        try await akJourneyAwait {
            (model.navigation.paths[.songs]?.isEmpty ?? true)
                && field.window === window && !field.isHiddenOrHasHiddenAncestor
        }
        root.layoutSubtreeIfNeeded()
        let afterAX = akJourneyReachableAX(root)
        let visibleAfter = visibleRows(list)
        print("SONGS_SEARCH_BACK after query=\(field.stringValue) selected=\(list.selectionIndexPaths) offset=\(scroll.contentView.bounds.minY) visible=\(visibleAfter) focus=\(String(describing: window.firstResponder))")
        #expect(field.stringValue == "Theory")
        #expect(songs.selectionCount == 26)
        #expect(songs.copyText == "Mirage Theory")
        #expect(list.selectionIndexPaths == [selected])
        #expect(abs(scroll.contentView.bounds.minY - beforeOffset) <= 1)
        #expect(visibleAfter == visibleBefore)
        #expect(window.firstResponder === list)
        #expect(afterAX.contains { $0.id == "fst.songs.search" && $0.role == "AXSearchField" && $0.value == "Theory" })
        #expect(afterAX.contains { $0.id == selectedID && $0.role == "AXButton" && $0.name.contains("Mirage Theory") && $0.selected })
        _ = try akJourneyBitmap(window, name: "songs-search-after", reachableOnly: true)
    }

    @MainActor
    private func views(_ root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap(views)
    }

    @MainActor
    private func visibleRows(_ list: NSCollectionView) -> [String] {
        list.indexPathsForVisibleItems().sorted {
            ($0.section, $0.item) < ($1.section, $1.item)
        }.compactMap { list.item(at: $0)?.view.accessibilityIdentifier() }
    }

    @MainActor
    private func key(_ window: NSWindow, _ name: String) throws {
        let key = try #require(MacDebugHooks.keyEvent(named: name))
        let modifiers: NSEvent.ModifierFlags = key.keyCode >= 115 && key.keyCode <= 126 ? [.function, .numericPad] : []
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: key.characters, charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.keyCode))
            window.sendEvent(event)
        }
    }
}
#endif
