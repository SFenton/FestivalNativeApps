#if DEBUG && os(iOS)
import FestivalAppSupport
@testable import FestivalCore
import FestivalDesign
import Foundation
import Testing
import UIKit
@testable import FestivalUI

private struct UKSearchRailFixtureTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/account/search":
            return HTTPResult(status: 200, data: Data("""
            {"results":[{"accountId":"fixture-rail","displayName":"Fixture Rail"},
            {"accountId":"fixture-rail-two","displayName":"Fixture Second"}]}
            """.utf8))
        default:
            return HTTPResult(status: 503, data: Data())
        }
    }
}

private actor UKSearchHoldingFixtureTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        try await Task.sleep(for: .seconds(60))
        return HTTPResult(status: 200, data: Data(), headers: [:])
    }
}

@MainActor
@Suite("UIKit Global Search result reuse", .serialized)
struct UKGlobalSearchReuseTests {
    @Test("Profiles search moves its safe-area gutters when the folded rail changes sides")
    func profileSearchTracksFoldedRail() async throws {
        let fixture = try await searchFixture(profiles: true)
        defer { fixture.window.isHidden = true }
        try await assertSearchGeometry(fixture, left: 16, right: 0)
        fixture.controller.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 84, bottom: 0, right: 0)
        fixture.layout.value = foldedLayout(leading: true)
        try await assertSearchGeometry(fixture, left: 0, right: 16)
    }

    @Test("Search tab remeasures full-width accessible rows as its safe area changes")
    func searchTabTracksSafeAreaAndAccessibilitySize() async throws {
        let fixture = try await searchFixture(profiles: false)
        defer { fixture.window.isHidden = true }
        fixture.model.scope = .players
        for right: CGFloat in [0, 84, 0] {
            fixture.controller.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: right)
            try await assertSearchGeometry(fixture, left: 16, right: 16)
        }
        fixture.controller.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        fixture.controller.updateTraitsIfNeeded()
        try await assertSearchGeometry(fixture, left: 16, right: 16)
    }

    @Test("Book-pose search columns clear the hinge and the safe area")
    func searchBookPoseClearsHinge() async throws {
        let fixture = try await searchFixture(profiles: false, size: CGSize(width: 951, height: 669))
        defer { fixture.window.isHidden = true }
        fixture.model.scope = .players
        let hinge = CGRect(x: 470, y: 0, width: 10, height: 669)
        fixture.layout.value = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            safeAreaInsets: FestivalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 84),
            hinge: .partiallyOpen, divisions: [hinge]
        ))
        let root = fixture.controller.view!
        for _ in 0..<20 {
            fixture.window.setNeedsLayout()
            fixture.window.layoutIfNeeded()
            root.setNeedsLayout()
            root.layoutIfNeeded()
            if descendants(of: UKSearchPlayerResultButton.self, in: root).count == 2 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let buttons = descendants(of: UKSearchPlayerResultButton.self, in: root)
        #expect(buttons.count == 2)
        let grid = try #require(descendants(of: UKProfileColumnGrid.self, in: root).first)
        #expect(grid.ukLayoutParityColumnCount == 2)
        let safe = root.safeAreaLayoutGuide.layoutFrame
        let hingeInRoot = root.convert(hinge, from: fixture.window)
        for button in buttons {
            let frame = button.convert(button.bounds, to: root)
            #expect(frame.minX >= safe.minX - 0.5 && frame.maxX <= safe.maxX + 0.5)
            #expect(frame.maxX <= hingeInRoot.minX + 0.5 || frame.minX >= hingeInRoot.maxX - 0.5)
        }
    }

    private final class SearchLayoutBox {
        var value: DeviceLayout = .standardPhone
    }

    private struct SearchFixture {
        let controller: UKGlobalSearchViewController
        let model: GlobalSearchModel
        let layout: SearchLayoutBox
        let window: UIWindow
    }

    private func foldedLayout(leading: Bool) -> DeviceLayout {
        DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            safeAreaInsets: FestivalEdgeInsets(top: 0, leading: leading ? 84 : 0, bottom: 0, trailing: leading ? 0 : 84),
            verticalBarEdge: leading ? .leading : .trailing, hinge: .closed
        ))
    }

    private func searchFixture(
        profiles: Bool, size: CGSize = CGSize(width: 466, height: 678)
    ) async throws -> SearchFixture {
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:18936")!, transport: UKSearchRailFixtureTransport()
        )
        let session = FestivalSession(factory: { client })
        let model = GlobalSearchModel(targets: profiles ? .profiles : .global)
        model.query = "Fixture"
        let layout = SearchLayoutBox()
        layout.value = foldedLayout(leading: false)
        let controller = UKGlobalSearchViewController(
            model: model, session: session, asTab: !profiles, layout: { layout.value },
            open: { _ in }, dismiss: {}
        )
        controller.additionalSafeAreaInsets.right = 84
        let root: UIViewController = profiles
            ? UKSheetNavigationController(root: controller, title: "Profiles", closeIdentifier: "fst.test.close")
            : UINavigationController(rootViewController: controller)
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = root
        window.makeKeyAndVisible()
        await model.search(session: session)
        return SearchFixture(controller: controller, model: model, layout: layout, window: window)
    }

    private func assertSearchGeometry(_ fixture: SearchFixture, left: CGFloat, right: CGFloat) async throws {
        let root = fixture.controller.view!
        for _ in 0..<20 {
            fixture.window.setNeedsLayout()
            fixture.window.layoutIfNeeded()
            root.setNeedsLayout()
            root.layoutIfNeeded()
            if descendants(of: UKSearchPlayerResultButton.self, in: root).first != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        fixture.window.layoutIfNeeded()
        root.layoutIfNeeded()
        let safe = root.safeAreaLayoutGuide.layoutFrame
        let scope = try #require(descendants(of: UISegmentedControl.self, in: root).first)
        let row = try #require(descendants(of: UKSearchPlayerResultButton.self, in: root)
            .first { $0.accessibilityLabel == "Fixture Rail" })
        let collection = try #require(descendants(of: UICollectionView.self, in: root).first)
        let hostFrame = collection.convert(collection.bounds, to: root)
        let scopeFrame = scope.convert(scope.bounds, to: root)
        let rowFrame = row.convert(row.bounds, to: root)
        let cardFrame = row.debugCard.convert(row.debugCard.bounds, to: root)
        #expect(abs(hostFrame.minX - safe.minX) <= 0.5 && abs(hostFrame.maxX - safe.maxX) <= 0.5)
        #expect(abs(scopeFrame.minX - safe.minX - left) <= 0.5)
        #expect(abs(scopeFrame.maxX - safe.maxX + right) <= 0.5)
        #expect(abs(rowFrame.minX - safe.minX) <= 0.5 && abs(rowFrame.maxX - safe.maxX) <= 0.5)
        #expect(abs(cardFrame.minX - safe.minX - left) <= 0.5)
        #expect(abs(cardFrame.maxX - safe.maxX + right) <= 0.5)
        #expect(rowFrame.height >= 44 && row.accessibilityTraits.contains(.button))
        #expect(row.accessibilityLabel == "Fixture Rail")
        if fixture.model.targets == .profiles {
            for (identifier, extra) in [
                ("fst.profile.section.players", CGFloat(4)),
                ("fst.profile.bands-error", CGFloat(0)),
            ] {
                let element = try #require(descendants(of: UIView.self, in: root)
                    .first { $0.accessibilityIdentifier == identifier })
                let frame = element.convert(element.bounds, to: root)
                #expect(abs(frame.minX - safe.minX - left - extra) <= 0.5)
                #expect(abs(frame.maxX - safe.maxX + right + extra) <= 0.5)
            }
        }
    }

    @Test("A recycled Songs slot keeps its hierarchy, artwork tile, AX name and fresh action")
    func songSlotRebindsWithoutRebuilding() throws {
        let transport = UKSearchHoldingFixtureTransport()
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:18936")!, transport: transport
        )
        let session = FestivalSession(
            factory: { client }, artwork: ArtworkCache(transport: transport)
        )
        let hosted = host(width: 360, textSize: .large)
        let row = hosted.row
        defer { hosted.window.isHidden = true }
        let first = try song(
            id: "fixture-search-first", title: "Fixture One",
            albumArt: "/__fixture__/art/search-first-1024.png"
        )
        var firstOpens = 0
        _ = row.configure([
            UKSearchResultCardInput(
                content: .song(first, session: session) { firstOpens += 1 },
                rowInsets: GlobalSearchResultInsets.single,
                identifier: "fst.test.search.song", label: "Fixture One, Fixture Artist"
            ),
        ], columns: 1, layout: { .standardPhone })
        row.prepare(width: 360)
        row.layoutIfNeeded()

        let original = try #require(row.debugResultViews.first as? UKSearchSongResultButton)
        let tile = original.debugArtworkTile
        let tree = viewIdentifiers(in: original)
        #expect(tile.intrinsicContentSize == CGSize(
            width: GlobalSearchResultLayout.artworkSize,
            height: GlobalSearchResultLayout.artworkSize
        ))
        #expect(original.accessibilityIdentifier == "fst.test.search.song")
        #expect(original.accessibilityLabel == "Fixture One, Fixture Artist")
        #expect(original.accessibilityTraits.contains(.button))
        #expect(original.bounds.width >= 44 && original.bounds.height >= 44)
        #expect(original.debugArtworkHasSession)

        row.prepareForReuse()
        #expect(!original.debugArtworkHasSession)
        let second = try song(
            id: "fixture-search-second", title: "Fixture Two",
            albumArt: "/__fixture__/art/search-second-1024.png"
        )
        var secondOpens = 0
        _ = row.configure([
            UKSearchResultCardInput(
                content: .song(second, session: session) { secondOpens += 1 },
                rowInsets: GlobalSearchResultInsets.single,
                identifier: "fst.test.search.song", label: "Fixture Two, Fresh Artist"
            ),
        ], columns: 1, layout: { .standardPhone })
        row.prepare(width: 360)
        row.layoutIfNeeded()

        #expect(row.debugResultViews.first === original)
        #expect(original.debugArtworkTile === tile)
        #expect(viewIdentifiers(in: original) == tree)
        #expect(original.debugArtworkHasSession)
        #expect(original.accessibilityLabel == "Fixture Two, Fresh Artist")
        #expect(descendants(of: UKRowLabel.self, in: original).contains { $0.text == "Fixture Two" })
        original.sendActions(for: .primaryActionTriggered)
        #expect(firstOpens == 0 && secondOpens == 1)
    }

    @Test("Player and band slots keep AX order and actions through dense column and text-size changes")
    func mixedSlotsRebindAcrossColumnAndDynamicTypeTransitions() throws {
        let hosted = host(width: 720, textSize: .large)
        let row = hosted.row
        defer { hosted.window.isHidden = true }
        let playerOne = try player(
            id: "fixture-player-one", name: "Fixture Player With A Name That Can Wrap"
        )
        let playerTwo = try player(
            id: "fixture-player-two", name: "Replacement Player With A Longer Search Result Name"
        )
        let bandOne = band(id: "fixture-band-one", names: ["Band One A", "Band One B"])
        let bandTwo = band(id: "fixture-band-two", names: ["Band Two A", "Band Two B"])
        var playerOneOpens = 0
        var playerTwoOpens = 0
        var bandOneOpens = 0
        var bandTwoOpens = 0

        row.configure(
            [
                UKSearchResultCardInput(
                    content: .player(playerOne) { playerOneOpens += 1 },
                    rowInsets: .zero, identifier: "fst.test.search.player.one", label: playerOne.displayName
                ),
                UKSearchResultCardInput(
                    content: .band(bandOne) { _ in bandOneOpens += 1 },
                    rowInsets: .zero, identifier: "fst.test.search.band.one",
                    label: PlayerBandRow.spokenLabel(bandOne)
                ),
            ],
            columns: 2, layout: { .standardPhone }
        )
        row.prepare(width: 720)
        row.layoutIfNeeded()
        let initial = row.debugResultViews
        let playerButton = try #require(initial[0] as? UKSearchPlayerResultButton)
        let bandButton = try #require(initial[1] as? UKPlayerBandRowView)
        let playerTree = viewIdentifiers(in: playerButton)
        let bandTree = viewIdentifiers(in: bandButton)
        #expect(initial.map(\.accessibilityLabel) == [
            playerOne.displayName, PlayerBandRow.spokenLabel(bandOne),
        ])
        #expect(initial.allSatisfy { $0.accessibilityTraits.contains(.button) })
        #expect(initial.allSatisfy { $0.bounds.width >= 44 && $0.bounds.height >= 44 })

        row.configure(
            [
                UKSearchResultCardInput(
                    content: .player(playerTwo) { playerTwoOpens += 1 },
                    rowInsets: .zero, identifier: "fst.test.search.player.two", label: playerTwo.displayName
                ),
                UKSearchResultCardInput(
                    content: .band(bandTwo) { _ in bandTwoOpens += 1 },
                    rowInsets: .zero, identifier: "fst.test.search.band.two",
                    label: PlayerBandRow.spokenLabel(bandTwo)
                ),
            ],
            columns: 2, layout: { .standardPhone }
        )
        row.prepare(width: 720)
        row.layoutIfNeeded()
        let rebound = row.debugResultViews
        #expect(rebound[0] === playerButton && rebound[1] === bandButton)
        #expect(viewIdentifiers(in: playerButton) == playerTree)
        #expect(viewIdentifiers(in: bandButton) == bandTree)
        #expect(playerButton.accessibilityIdentifier == "fst.test.search.player.two")
        #expect(playerButton.accessibilityLabel == playerTwo.displayName)
        #expect(bandButton.accessibilityLabel == PlayerBandRow.spokenLabel(bandTwo))
        #expect(bandButton.accessibilityIdentifier == "fst.test.search.band.two")
        playerButton.sendActions(for: .primaryActionTriggered)
        bandButton.sendActions(for: .touchUpInside)
        #expect(playerOneOpens == 0 && playerTwoOpens == 1)
        #expect(bandOneOpens == 0 && bandTwoOpens == 1)

        row.configure(
            [
                UKSearchResultCardInput(
                    content: .player(playerTwo) { playerTwoOpens += 1 },
                    rowInsets: GlobalSearchResultInsets.single,
                    identifier: "fst.test.search.player.two", label: playerTwo.displayName
                ),
            ],
            columns: 1, layout: { .standardPhone }
        )
        row.prepare(width: 720)
        row.layoutIfNeeded()
        #expect(row.debugResultViews.count == 1 && row.debugResultViews.first === playerButton)
        #expect(abs(playerButton.debugCard.frame.minX - GlobalSearchResultInsets.single.left) < 0.5)
        #expect(playerButton.debugCard.frame.maxX < row.bounds.width)
        let largeHeight = row.bounds.height

        let host = try #require(row.window?.rootViewController)
        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        host.updateTraitsIfNeeded()
        row.prepare(width: row.bounds.width)
        row.layoutIfNeeded()
        #expect(row.bounds.height > largeHeight)
        #expect(playerButton.accessibilityLabel == playerTwo.displayName)
        #expect(!playerButton.debugCard.bounds.isEmpty)
        playerButton.sendActions(for: .primaryActionTriggered)
        #expect(playerTwoOpens == 2)
    }

    @Test("A compatible band row keeps focus and action while its one- and two-column insets change")
    func bandSlotRebindsInsetsWithoutRebuilding() throws {
        let hosted = host(width: 720, textSize: .large)
        let row = hosted.row
        defer { hosted.window.isHidden = true }
        let first = band(id: "fixture-band-insets-one", names: ["Inset One A", "Inset One B"])
        let second = band(id: "fixture-band-insets-two", names: ["Inset Two A", "Inset Two B"])
        var firstOpens = 0
        var secondOpens = 0

        row.configure([
            UKSearchResultCardInput(
                content: .band(first) { _ in firstOpens += 1 },
                rowInsets: .zero, identifier: "fst.test.search.band.insets",
                label: PlayerBandRow.spokenLabel(first)
            ),
        ], columns: 2, layout: { .standardPhone })
        row.prepare(width: 720)
        row.layoutIfNeeded()
        let original = try #require(row.debugResultViews.first as? UKPlayerBandRowView)
        let card = try #require(descendants(of: UKCardView.self, in: original).first)
        let tree = viewIdentifiers(in: original)

        row.configure([
            UKSearchResultCardInput(
                content: .band(second) { _ in secondOpens += 1 },
                rowInsets: GlobalSearchResultInsets.single,
                identifier: "fst.test.search.band.insets",
                label: PlayerBandRow.spokenLabel(second)
            ),
        ], columns: 1, layout: { .standardPhone })
        row.prepare(width: 720)
        row.layoutIfNeeded()

        #expect(row.debugResultViews.first === original)
        #expect(descendants(of: UKCardView.self, in: original).first === card)
        #expect(viewIdentifiers(in: original) == tree)
        #expect(abs(card.frame.minX - GlobalSearchResultInsets.single.left) < 0.5)
        #expect(original.accessibilityLabel == PlayerBandRow.spokenLabel(second))
        original.sendActions(for: .touchUpInside)
        #expect(firstOpens == 0 && secondOpens == 1)
    }

    private enum GlobalSearchResultInsets {
        static let single = UIEdgeInsets(
            top: GlobalSearchResultLayout.cardVerticalInset,
            left: GlobalSearchResultLayout.cardHorizontalInset,
            bottom: GlobalSearchResultLayout.cardVerticalInset,
            right: GlobalSearchResultLayout.cardHorizontalInset
        )
    }

    private func host(
        width: CGFloat, textSize: UIContentSizeCategory
    ) -> (row: UKSearchCardsRow, window: UIWindow) {
        let controller = UIViewController()
        controller.traitOverrides.preferredContentSizeCategory = textSize
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 600))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        let row = UKSearchCardsRow()
        controller.view.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
            row.topAnchor.constraint(equalTo: controller.view.topAnchor, constant: 16),
        ])
        return (row, window)
    }

    private func song(id: String, title: String, albumArt: String?) throws -> Song {
        try JSONDecoder().decode(Song.self, from: Data("""
        {
          "songId": "\(id)",
          "title": "\(title)",
          "artist": "Fixture Artist",
          "year": 2026,
          "durationSeconds": 180,
          "albumArt": "\(albumArt ?? "")"
        }
        """.utf8))
    }

    private func player(id: String, name: String) throws -> PlayerSearchResult {
        try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
        {"accountId":"\(id)","displayName":"\(name)"}
        """.utf8))
    }

    private func band(id: String, names: [String]) -> PlayerBandEntry {
        PlayerBandEntry(
            bandId: id, teamKey: "team-\(id)", bandType: BandType.duets.rawValue,
            appearanceCount: 12,
            members: [Instrument.lead, .bass].enumerated().map { index, instrument in
                BandMember(
                    accountId: "\(id)-\(index)", displayName: names[index],
                    instruments: [instrument.rawValue], score: nil, accuracy: nil,
                    isFullCombo: nil, stars: nil, difficulty: nil, season: nil
                )
            }
        )
    }

    private func viewIdentifiers(in root: UIView) -> Set<ObjectIdentifier> {
        var result = [ObjectIdentifier(root)]
        var pending = root.subviews
        while let view = pending.popLast() {
            result.append(ObjectIdentifier(view))
            pending.append(contentsOf: view.subviews)
        }
        return Set(result)
    }

    private func descendants<T: UIView>(of type: T.Type, in root: UIView) -> [T] {
        var found = (root as? T).map { [$0] } ?? []
        var pending = root.subviews
        while let view = pending.popLast() {
            if let typed = view as? T { found.append(typed) }
            pending.append(contentsOf: view.subviews)
        }
        return found
    }
}
#endif
