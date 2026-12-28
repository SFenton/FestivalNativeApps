#if DEBUG && os(iOS)
@testable import FestivalAppSupport
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import FestivalCore
@testable import FestivalUI

/// One-song Songs sections side by side in two columns (pattern `wide-columns` R11), on the
/// real controller, shell and compositional layout.
@MainActor
@Suite("UIKit Songs section lines", .serialized)
struct UKSongsSectionLinesTests {
    private static let iPad = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 1194, height: 834), widthClass: .regular, usesSidebarShell: true
    ))
    private static let duoInner = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 951, height: 669), widthClass: .regular,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 84),
        verticalBarEdge: .trailing, hinge: .fullyOpen
    ))
    private static let duoBook = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 951, height: 669), widthClass: .regular,
        verticalBarEdge: .trailing, hinge: .partiallyOpen,
        divisions: [CGRect(x: 460, y: 0, width: 30, height: 669)]
    ))
    private static let folded = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 466, height: 678), widthClass: .compact,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
        verticalBarEdge: .trailing, hinge: .closed
    ))

    /// A mounted Songs page.
    @MainActor private struct Host {
        let window: UIWindow
        let root: UKRootViewController
        let songs: UKSongsViewController

        /// The visible lines as "C|F" (two titled cards) or "F2" (one title, two songs).
        func lines() -> [String] {
            songs.dataSource.snapshot().sectionIdentifiers.enumerated().compactMap { section, id in
                guard id != .notices else { return nil }
                let count = songs.collectionView.numberOfItems(inSection: section)
                let titles = UKSongsSectionHeaderView.kinds.compactMap {
                    songs.collectionView.supplementaryView(forElementKind: $0, at: IndexPath(item: 0, section: section))?
                        .accessibilityLabel
                }
                return titles.count == 2 ? titles.joined(separator: "|") : "\(titles.first ?? "-")\(count)"
            }
        }

        func show(_ layout: DeviceLayout) async throws {
            root.layoutOverride = layout
            root.layout = layout
            window.frame = CGRect(origin: .zero, size: layout.size)
            songs.view.setNeedsLayout()
            songs.ukSectionStack?.layoutDidChange()
            window.layoutIfNeeded()
            try #require(await FrameTicker.wait(timeout: 4) {
                window.layoutIfNeeded()
                return songs.gate.showsContent && songs.collectionView.visibleCells.count > 1
                    && songs.sectionLineColumns == songs.songColumns
            } != nil)
            songs.collectionView.layoutIfNeeded()
        }
    }

    /// - Parameter letters: One title per song, by first letter ("CFFL").
    private func withSongs(
        _ letters: String, layout: DeviceLayout, _ body: (Host) async throws -> Void
    ) async throws {
        let fades = UKFadeIn.isEnabled
        UKFadeIn.isEnabled = false
        defer { UKFadeIn.isEnabled = fades }
        let rows = letters.enumerated().map { index, letter in
            ["songId": "song-\(index)", "title": "\(letter) Song \(index)", "artist": "Artist"]
        }
        let songs = try rows.map {
            try JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: $0))
        }
        let suite = "fst.tests.section-lines.\(UUID().uuidString)"
        let storage = try #require(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource }, selectionStorage: storage)
        session.setPublicationForTesting(publicationId: 7)
        let payload = CatalogPayload(
            catalog: SongsResponse(count: songs.count, currentSeason: 1, songs: songs),
            publicationId: 7, observedPublicationId: 7, isStale: false
        )
        session.committedCatalog = payload
        let root = UKRootViewController()
        root.deviceIsPhoneOverride = false
        root.layoutOverride = layout
        root.layout = layout
        let window = UIWindow(frame: CGRect(origin: .zero, size: layout.size))
        window.rootViewController = root
        window.makeKeyAndVisible()
        root.loadViewIfNeeded()
        root.selected = .songs
        var context = UKContext(session: session)
        context.shell = root.shellState
        let page = UKSongsViewController(context: context)
        page.settings = SongsSettings()
        let stack = UKSectionStack(section: .songs, root: page, host: root)
        root.stacks[.songs] = stack
        root.tabs.setViewControllers([stack], animated: false)
        defer {
            page.cancelTasks()
            root.tabs.setViewControllers([], animated: false)
            window.rootViewController = nil
            window.isHidden = true
        }
        stack.layoutDidChange()
        window.layoutIfNeeded()
        page.isVisible = true
        page.state = .loaded(payload)
        page.recompute()
        let host = Host(window: window, root: root, songs: page)
        try await host.show(layout)
        try await body(host)
    }

    @Test("Only neighbouring one-song sections share a line", arguments: [
        ("CFLT", ["C|F", "L|T"]),
        ("CFFLT", ["C1", "F2", "L|T"]),
        ("CFL", ["C|F", "L1"]),
        ("CCFLT", ["C2", "F|L", "T1"]),
        ("CFLLT", ["C|F", "L2", "T1"]),
        ("CFFFL", ["C1", "F3", "L1"]),
    ])
    func linesFollowSectionSizes(letters: String, lines: [String]) async throws {
        try await withSongs(letters, layout: Self.iPad) { #expect($0.lines() == lines) }
        try await withSongs(letters, layout: Self.duoInner) { #expect($0.lines() == lines) }
    }

    @Test("Each title sits over its own card, flat and around a book fold")
    func titlesAlignWithCards() async throws {
        for layout in [Self.iPad, Self.duoInner, Self.duoBook] {
            try await withSongs("CFLT", layout: layout) { host in
                let list = host.songs.collectionView
                let insets = host.songs.ukContentColumn
                #expect(host.lines() == ["C|F", "L|T"])
                for (item, kind) in UKSongsSectionHeaderView.kinds.enumerated() {
                    let header = try #require(list.layoutAttributesForSupplementaryElement(
                        ofKind: kind, at: IndexPath(item: 0, section: 0)
                    )).frame
                    let card = try #require(list.layoutAttributesForItem(at: IndexPath(item: item, section: 0))).frame
                    #expect(abs(header.minX + insets.leading - card.minX) <= 1, "\(layout.pose) \(kind)")
                    #expect(header.maxY <= card.minY + 1)
                    #expect(card.minY - header.maxY < 8)
                }
                let cards = try (0..<2).map {
                    try #require(list.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))).frame
                }
                #expect(abs(cards[0].minY - cards[1].minY) <= 0.5)
                #expect(cards[0].maxX < cards[1].minX)
                if let fold = layout.splitHinge {
                    #expect(list.convert(cards[0], to: nil).maxX <= fold.minX + 1)
                    #expect(list.convert(cards[1], to: nil).minX >= fold.maxX - 1)
                }
            }
        }
    }

    @Test("A column change re-pairs sections without changing songs or their order")
    func columnChangeRegroups() async throws {
        try await withSongs("CFLT", layout: Self.duoInner) { host in
            let songs = host.songs.dataSource.snapshot().itemIdentifiers
            try await host.show(Self.folded)
            #expect(host.songs.dataSource.snapshot().numberOfSections == 4)
            #expect(host.lines().first == "C1")
            #expect(host.songs.dataSource.snapshot().itemIdentifiers == songs)
            try await host.show(Self.duoInner)
            #expect(host.lines() == ["C|F", "L|T"])
            #expect(host.songs.dataSource.snapshot().itemIdentifiers == songs)
        }
    }

    @Test("Both titles are headings, cards name their section, and a jump finds either")
    func sharedLineAccessibilityAndJumps() async throws {
        try await withSongs("CFLLT", layout: Self.iPad) { host in
            let list = host.songs.collectionView
            for (kind, name) in zip(UKSongsSectionHeaderView.kinds, ["C", "F"]) {
                let header = try #require(list.supplementaryView(forElementKind: kind, at: IndexPath(item: 0, section: 0)))
                #expect(header.isAccessibilityElement)
                #expect(header.accessibilityLabel == name)
                #expect(header.accessibilityTraits.contains(.header))
            }
            func section(_ item: Int, _ line: Int) -> String? {
                (list.cellForItem(at: IndexPath(item: item, section: line)) as? UKSongRowCell)?.sectionName
            }
            #expect(section(0, 0) == "In C")
            #expect(section(1, 0) == "In F")
            #expect(section(0, 1) == nil)
            #expect(host.songs.navigationHeaderFrame(forGroup: 0) == host.songs.navigationHeaderFrame(forGroup: 1))
            let next = try #require(host.songs.navigationHeaderFrame(forGroup: 2))
            #expect(next.minY > (host.songs.navigationHeaderFrame(forGroup: 1)?.maxY ?? .infinity))
        }
    }

    @Test("Shared titles pin and push out together")
    func sharedTitlesPinTogether() async throws {
        try await withSongs("ABCDEFGHIJKLMNOPQRSTUVWXYZ", layout: Self.duoInner) { host in
            let list = host.songs.collectionView
            for step in 0..<24 {
                list.contentOffset.y = -list.adjustedContentInset.top + 40 + CGFloat(step) * 9
                list.layoutIfNeeded()
                host.songs.updateScrollChrome()
                for path in list.indexPathsForVisibleSupplementaryElements(ofKind: UKSongsSectionHeaderView.kind) {
                    let leading = try #require(list.layoutAttributesForSupplementaryElement(
                        ofKind: UKSongsSectionHeaderView.kind, at: path
                    )).frame
                    let trailing = try #require(list.layoutAttributesForSupplementaryElement(
                        ofKind: UKSongsSectionHeaderView.trailingKind, at: path
                    )).frame
                    #expect(abs(leading.minY - trailing.minY) <= 0.5)
                    #expect(abs(leading.height - trailing.height) <= 0.5)
                }
            }
            // Titles that have left the pin line no longer paint under the page title.
            let top = list.contentOffset.y + list.adjustedContentInset.top
            for kind in UKSongsSectionHeaderView.kinds {
                for header in list.visibleSupplementaryViews(ofKind: kind) where header.frame.maxY <= top {
                    #expect(header.alpha == 0)
                    #expect(!header.isAccessibilityElement)
                }
            }
            let pinned = UKSongsSectionHeaderView.kinds.flatMap {
                list.visibleSupplementaryViews(ofKind: $0).compactMap(\.accessibilityIdentifier)
            }.filter { $0.hasPrefix("fst.songs.section-bar") }
            #expect(pinned == ["fst.songs.section-bar", "fst.songs.section-bar.trailing"])
        }
    }
}
#endif
