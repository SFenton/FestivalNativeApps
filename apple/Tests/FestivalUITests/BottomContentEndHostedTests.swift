#if os(iOS)
import FestivalCore
import SwiftUI
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalUI

// MARK: - In-memory fixture transport

/// Self-contained keyless GET transport serving deterministic fixture JSON for every
/// scrolling page swept in ``BottomContentEndHostedTests`` (zero network calls).
private actor BottomEndFixtureTransport: HTTPTransport {
    private let publicationId = 7
    private let songsJSON: Data

    init(songsJSON: Data) {
        self.songsJSON = songsJSON
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        let headers = ["X-FST-Publication-Id": String(publicationId)]
        let path = url.path
        if path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(publicationId),"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        if path == "/api/songs" {
            return HTTPResult(status: 200, data: songsJSON, headers: headers)
        }
        if path == "/api/shop" {
            return HTTPResult(status: 200, data: Data("""
            {"songs":[]}
            """.utf8), headers: headers)
        }
        if path.hasPrefix("/api/leaderboard/") && path.hasSuffix("/bands/all") {
            let parts = url.pathComponents
            let songId = parts.count >= 4 ? parts[3] : "scroll-0"
            let bandEntries: [[String: Any]] = (1...3).map { rank in
                [
                    "rank": rank, "score": 900_000 - rank * 10_000, "accuracy": 99,
                    "isFullCombo": rank == 1, "stars": 6, "season": 9,
                    "teamKey": "team-\(rank)",
                    "members": [
                        ["accountId": "member-\(rank)a", "displayName": "Member \(rank)A", "instruments": ["Solo_Guitar"]],
                        ["accountId": "member-\(rank)b", "displayName": "Member \(rank)B", "instruments": ["Solo_Bass"]],
                    ],
                ]
            }
            let body: [String: Any] = [
                "songId": songId,
                "showLeaderboardEntryTotals": true,
                "bands": [
                    "Band_Duets": ["bandType": "Band_Duets", "totalEntries": 50, "entries": bandEntries],
                    "Band_Trios": ["bandType": "Band_Trios", "totalEntries": 40, "entries": bandEntries],
                    "Band_Quad": ["bandType": "Band_Quad", "totalEntries": 30, "entries": bandEntries],
                ],
            ]
            return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
        }
        if path.hasPrefix("/api/leaderboard/") {
            let parts = url.pathComponents
            let songId = parts.count >= 4 ? parts[3] : "scroll-0"
            let instrument = parts.count >= 5 ? parts[4] : "Solo_Guitar"
            let entries: [[String: Any]] = (1...10).map { rank in
                [
                    "accountId": "player-\(rank)", "displayName": "Player \(rank)",
                    "score": 250_000 - rank * 1000, "rank": rank, "accuracy": 99.5,
                    "isFullCombo": rank <= 3, "stars": 6, "season": 9,
                ]
            }
            let body: [String: Any] = [
                "songId": songId, "instrument": instrument,
                "showLeaderboardEntryTotals": true,
                "count": entries.count, "totalEntries": 500, "localEntries": 500,
                "entries": entries,
            ]
            return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
        }
        if path.hasPrefix("/api/rankings/bands/") {
            let bandType = url.lastPathComponent
            let entries: [[String: Any]] = (1...5).map { rank in
                [
                    "bandId": "band-\(rank)", "teamKey": "team-\(rank)",
                    "teamMembers": [
                        ["accountId": "m-\(rank)a", "displayName": "Member \(rank)A"],
                        ["accountId": "m-\(rank)b", "displayName": "Member \(rank)B"],
                    ],
                    "songsPlayed": 30, "totalChartedSongs": 50, "coverage": 0.6,
                    "rawSkillRating": 0.02, "adjustedSkillRating": 0.02, "adjustedSkillRank": rank,
                    "weightedRating": 0.03, "weightedRank": rank, "fcRate": 0.5, "fcRateRank": rank,
                    "totalScore": 60_000_000 - rank * 1000, "totalScoreRank": rank,
                    "avgAccuracy": 0.98, "fullComboCount": 12, "avgStars": 5.0,
                    "bestRank": 1, "avgRank": 2.0,
                ]
            }
            let body: [String: Any] = [
                "bandType": bandType, "rankBy": "totalscore", "page": 1, "pageSize": 10,
                "totalTeams": 50, "entries": entries,
            ]
            return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
        }
        if path.hasPrefix("/api/rankings/combo") {
            let parts = url.pathComponents
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let comboId = query.first(where: { $0.name == "combo" })?.value ?? "0f"
            if parts.count == 5 {
                let accountId = parts[4]
                let body: [String: Any] = [
                    "rank": 25, "accountId": accountId, "displayName": "Fixture Viewer",
                    "adjustedRating": 0.02, "weightedRating": 0.03, "fcRate": 0.5,
                    "totalScore": 40_000_000, "maxScorePercent": 0.92,
                    "songsPlayed": 30, "totalChartedSongs": 100, "fullComboCount": 10,
                    "totalAccounts": 500, "comboId": comboId, "rankBy": "totalscore",
                ]
                return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
            }
            let entries: [[String: Any]] = (1...5).map { rank in
                [
                    "rank": rank, "accountId": "combo-\(rank)", "displayName": "Combo \(rank)",
                    "adjustedRating": 0.02, "weightedRating": 0.03, "fcRate": 0.5,
                    "totalScore": 90_000_000 - rank * 1000, "maxScorePercent": 0.97,
                    "songsPlayed": 40, "totalChartedSongs": 100, "fullComboCount": 20,
                ]
            }
            let body: [String: Any] = [
                "comboId": comboId, "rankBy": "totalscore", "page": 1, "pageSize": 10,
                "totalAccounts": 500, "entries": entries,
            ]
            return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
        }
        if path.hasPrefix("/api/rankings/") {
            let parts = url.pathComponents
            if parts.count == 5 {
                // Single-account spotlight `/api/rankings/{instrument}/{accountId}`
                let instrument = parts[3]
                let accountId = parts[4]
                let body: [String: Any] = [
                    "accountId": accountId, "displayName": "Fixture Viewer",
                    "instrument": instrument, "totalRankedAccounts": 500,
                    "songsPlayed": 30, "totalChartedSongs": 50, "coverage": 0.6,
                    "rawSkillRating": 0.02, "adjustedSkillRating": 0.02, "adjustedSkillRank": 25,
                    "weightedRating": 0.03, "weightedRank": 25, "fcRate": 0.5, "fcRateRank": 25,
                    "totalScore": 40_000_000, "totalScoreRank": 25,
                    "maxScorePercent": 0.92, "maxScorePercentRank": 25, "avgAccuracy": 0.96,
                    "fullComboCount": 10, "avgStars": 4.8, "bestRank": 10, "avgRank": 25.0,
                ]
                return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
            }
            let instrument = url.lastPathComponent
            let entries: [[String: Any]] = (1...5).map { rank in
                [
                    "accountId": "rank-\(rank)", "displayName": "Ranked \(rank)",
                    "songsPlayed": 40, "totalChartedSongs": 50, "coverage": 0.8,
                    "rawSkillRating": 0.02, "adjustedSkillRating": 0.02, "adjustedSkillRank": rank,
                    "weightedRating": 0.03, "weightedRank": rank, "fcRate": 0.5, "fcRateRank": rank,
                    "totalScore": 90_000_000 - rank * 1000, "totalScoreRank": rank,
                    "maxScorePercent": 0.97, "maxScorePercentRank": rank, "avgAccuracy": 0.98,
                    "fullComboCount": 20, "avgStars": 5.0, "bestRank": 1, "avgRank": 2.0,
                ]
            }
            let body: [String: Any] = [
                "instrument": instrument, "rankBy": "totalscore", "page": 1, "pageSize": 10,
                "totalAccounts": 500, "entries": entries,
            ]
            return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
        }
        if path.contains("/rivals/") {
            let scope = url.lastPathComponent
            if scope == "all" {
                let body: [String: Any] = ["accountId": "fixtureviewer1", "combos": []]
                return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
            }
            let above: [[String: Any]] = (1...3).map { i in
                [
                    "accountId": "rivalabove\(i)", "displayName": "Rival Above \(i)",
                    "rivalScore": 0.8, "sharedSongCount": 25,
                    "aheadCount": 10, "behindCount": 15, "avgSignedDelta": -500.0,
                ]
            }
            let below: [[String: Any]] = (1...3).map { i in
                [
                    "accountId": "rivalbelow\(i)", "displayName": "Rival Below \(i)",
                    "rivalScore": 0.7, "sharedSongCount": 25,
                    "aheadCount": 15, "behindCount": 10, "avgSignedDelta": 500.0,
                ]
            }
            let body: [String: Any] = ["combo": scope, "above": above, "below": below]
            return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
        }
        if path.hasSuffix("/rivals") {
            let body: [String: Any] = [
                "accountId": "fixtureviewer1",
                "combos": [
                    ["combo": "Solo_Guitar", "aboveCount": 3, "belowCount": 3],
                    ["combo": "Solo_Bass", "aboveCount": 3, "belowCount": 3],
                ],
            ]
            return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
        }
        if path.contains("/leaderboard-rivals/") {
            let instrument = url.lastPathComponent
            let body: [String: Any] = [
                "instrument": instrument, "rankBy": "totalscore", "userRank": 25,
                "above": [], "below": [],
            ]
            return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
        }
        return HTTPResult(status: 404, data: Data(#"{"error":"not_found"}"#.utf8), headers: headers)
    }
}

// MARK: - Hosted page ends

@MainActor
@Suite("UIKit bottom content ends", .serialized)
struct BottomContentEndHostedTests {
    private static let folded = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 466, height: 678), widthClass: .compact,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
        verticalBarEdge: .trailing, hinge: .closed
    ))

    @Test("Real shell-hosted Songs, Song Info, Compete, Leaderboards, Search and Settings end at the shared gap with accessible bottom controls", arguments: [
        UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge
    ])
    func scrollingPagesEndAtSharedGap(category: UIContentSizeCategory) async throws {
        let oldFades = UKFadeIn.isEnabled
        UKFadeIn.isEnabled = false
        defer { UKFadeIn.isEnabled = oldFades }

        let (songsJSON, payload) = try fixture()
        for page in Page.allCases {
            let suite = "fst.tests.bottom-end.\(UUID().uuidString)"
            let storage = try #require(UserDefaults(suiteName: suite))
            defer { storage.removePersistentDomain(forName: suite) }
            if page == .compete {
                let identity = try JSONSerialization.data(withJSONObject: [
                    "accountId": "fixtureviewer1", "displayName": "Fixture Viewer",
                ])
                storage.set(identity, forKey: SelectedPlayerIdentity.storageKey)
            }
            let transport = BottomEndFixtureTransport(songsJSON: songsJSON)
            let client = try FestivalAPI(baseURL: URL(string: "http://127.0.0.1")!, transport: transport)
            let session = FestivalSession(factory: { client }, selectionStorage: storage)
            session.setPublicationForTesting(publicationId: 7)
            session.committedCatalog = payload
            if page == .search { session.dataRouter.updateConnectivity(.offline) }

            // Host every page inside a real UKRootViewController + UKSectionStack so the shell's
            // actual floatingTools, additionalSafeAreaInsets.bottom and layout hooks run end-to-end.
            let root = UKRootViewController()
            root.deviceIsPhoneOverride = false
            root.layoutOverride = Self.folded
            root.layout = Self.folded

            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
            window.rootViewController = root
            window.makeKeyAndVisible()
            root.loadViewIfNeeded()
            root.additionalSafeAreaInsets.bottom = 34
            window.layoutIfNeeded()
            root.selected = page.section

            var context = UKContext(session: session)
            context.shell = root.shellState
            let controller: UIViewController
            let model = GlobalSearchModel()
            switch page {
            case .songs:
                let songs = UKSongsViewController(context: context)
                songs.settings = SongsSettings()
                controller = songs
            case .songInfo:
                controller = UKSongDetailViewController(
                    song: try #require(payload.catalog.songs.first), context: context
                )
            case .compete:
                controller = UKCompeteViewController(context: context)
            case .leaderboards:
                controller = UKLeaderboardsViewController(context: context)
            case .search:
                model.scope = .songs
                model.query = "Song"
                controller = UKGlobalSearchViewController(
                    model: model, session: session, asTab: true,
                    layout: { Self.folded }, open: { _ in }, dismiss: {}
                )
            case .settings:
                controller = UKSettingsViewController(context: context)
            }

            let stack = UKSectionStack(section: page.section, root: controller, host: root)
            root.stacks[page.section] = stack
            root.tabs.setViewControllers([stack], animated: false)
            if #available(iOS 18.0, *) { root.tabs.setTabBarHidden(true, animated: false) } else { root.tabs.tabBar.isHidden = true }
            stack.traitOverrides.preferredContentSizeCategory = category
            stack.updateTraitsIfNeeded()
            defer {
                root.tabs.setViewControllers([], animated: false)
                window.rootViewController = nil
                window.isHidden = true
            }
            stack.layoutDidChange()
            window.layoutIfNeeded()
            root.updateFloatingTools()

            // Wait for each real page's fixture load and chrome reveal to settle naturally.
            switch page {
            case .songs:
                let songs = try #require(controller as? UKSongsViewController)
                songs.isVisible = true
                songs.installFilterPlacement()
                songs.state = .loaded(payload)
                songs.recompute()
                try #require(await FrameTicker.wait(timeout: 4) {
                    window.layoutIfNeeded()
                    return songs.gate.showsContent
                        && (songs.bottomField?.bounds.height ?? 0) >= 44
                        && songs.bottomField?.accessibilityElementsHidden == false
                        && songs.bottomFilterActions?.accessibilityElementsHidden == false
                } != nil)
            case .search:
                await model.search(session: session)
                try #require(await FrameTicker.wait(timeout: 4) {
                    window.layoutIfNeeded()
                    let collection = descendants(of: controller.view).compactMap { $0 as? UICollectionView }.first
                    return (collection?.visibleCells.isEmpty == false)
                } != nil)
            case .songInfo:
                try #require(await FrameTicker.wait(timeout: 6) {
                    window.layoutIfNeeded()
                    root.updateFloatingTools()
                    let scroll = descendants(of: controller.view).first { $0.accessibilityIdentifier == "fst.song-detail.scroll" }
                    return scroll?.isHidden == false && !root.floatingTools.isHidden && root.floatingTools.bounds.height > 0
                } != nil)
            case .compete:
                let competeReady = await FrameTicker.wait(timeout: 6) {
                    window.layoutIfNeeded()
                    root.updateFloatingTools()
                    let scroll = descendants(of: controller.view).first { $0.accessibilityIdentifier == "fst.rivals.page.scroll" }
                    let column = (controller as? UKCompeteViewController)?.column
                    return scroll?.isHidden == false && (column?.arrangedSubviews.isEmpty == false)
                        && !root.floatingTools.isHidden && root.floatingTools.bounds.height > 0
                }
                let competeScroll = descendants(of: controller.view).first { $0.accessibilityIdentifier == "fst.rivals.page.scroll" }
                let competeCol = (controller as? UKCompeteViewController)?.column
                let labels = descendants(of: controller.view).compactMap { ($0 as? UILabel)?.text }
                try #require(
                    competeReady != nil,
                    "compete scrollHidden=\(String(describing: competeScroll?.isHidden)), colCount=\(competeCol?.arrangedSubviews.count ?? -1), toolsHidden=\(root.floatingTools.isHidden), toolsH=\(root.floatingTools.bounds.height), labels=\(labels.prefix(6))"
                )
            case .leaderboards:
                try #require(await FrameTicker.wait(timeout: 6) {
                    window.layoutIfNeeded()
                    root.updateFloatingTools()
                    let scroll = descendants(of: controller.view).first { $0.accessibilityIdentifier == "fst.leaderboards.list" }
                    let stackView = scroll?.subviews.compactMap { $0 as? UIStackView }.first
                    return scroll?.isHidden == false && (stackView?.arrangedSubviews.isEmpty == false)
                        && !root.floatingTools.isHidden && root.floatingTools.bounds.height > 0
                } != nil)
            case .settings:
                try #require(await FrameTicker.wait(timeout: 4) {
                    window.layoutIfNeeded()
                    return (controller as? UKSettingsViewController)?.column.arrangedSubviews.isEmpty == false
                } != nil)
            }

            let scroll = try #require(descendants(of: controller.view).compactMap { $0 as? UIScrollView }.first {
                switch page {
                case .songs: $0 is UICollectionView
                case .songInfo: $0.accessibilityIdentifier == "fst.song-detail.scroll"
                case .compete: $0.accessibilityIdentifier == "fst.rivals.page.scroll"
                case .leaderboards: $0.accessibilityIdentifier == "fst.leaderboards.list"
                case .search: $0 is UICollectionView
                case .settings: $0.accessibilityIdentifier == "fst.settings.page.scroll"
                }
            })

            for _ in 0..<4 {
                window.layoutIfNeeded()
                scroll.layoutIfNeeded()
            }
            for _ in 0..<6 {
                let end = max(
                    -scroll.adjustedContentInset.top,
                    scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
                )
                scroll.setContentOffset(CGPoint(x: 0, y: end), animated: false)
                scroll.layoutIfNeeded()
            }
            if page == .search, let collection = scroll as? UICollectionView {
                let lastLabel = model.songs.last?.title
                try #require(await FrameTicker.wait(timeout: 4) {
                    let end = max(
                        -scroll.adjustedContentInset.top,
                        scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
                    )
                    scroll.setContentOffset(CGPoint(x: 0, y: end), animated: false)
                    window.layoutIfNeeded()
                    scroll.layoutIfNeeded()
                    let labels = collection.visibleCells.flatMap { descendants(of: $0) }
                        .compactMap { $0 as? UKSearchResultButton }.compactMap(\.accessibilityLabel)
                    return lastLabel.map { target in labels.contains { $0.hasPrefix(target) } } == true
                        && abs(scroll.contentOffset.y - end) <= 1
                } != nil)
            }

            // Determine the real bottom boundary and verify bottom-row accessibility targets + traversal order.
            let bottomBoundaryY: CGFloat
            let bottomAccessibilityNodes: [NSObject]
            switch page {
            case .songs:
                let songs = try #require(controller as? UKSongsViewController)
                let field = try #require(songs.bottomField)
                let actions = try #require(songs.bottomFilterActions)
                let fieldFrame = field.convert(field.bounds, to: window)
                #expect(fieldFrame.height >= 44 && fieldFrame.width >= 44)
                #expect(field.field.accessibilityLabel == "Filter Songs")
                #expect(field.field.accessibilityTraits.contains(.searchField))
                let controls = actions.orderedAccessibilityElements.filter { !$0.isHidden }
                #expect(!controls.isEmpty)
                var previousMinX = fieldFrame.minX
                for control in controls {
                    let controlFrame = control.convert(control.bounds, to: window)
                    #expect(controlFrame.width >= 44 && controlFrame.height >= 44)
                    #expect(control.accessibilityLabel?.isEmpty == false)
                    #expect(control.accessibilityTraits.contains(.button))
                    #expect(controlFrame.minX >= previousMinX, "Songs bottom row must read leading-to-trailing")
                    previousMinX = controlFrame.minX
                }
                bottomBoundaryY = fieldFrame.minY
                bottomAccessibilityNodes = [field.field] + controls
            case .songInfo, .compete, .leaderboards:
                #expect(!root.floatingTools.isHidden)
                #expect(!root.floatingTools.accessibilityElementsHidden)
                #expect(root.floatingTools.shouldGroupAccessibilityChildren)
                #expect(stack.additionalSafeAreaInsets.bottom == 38)
                let toolLeaves = accessibleLeaves(in: root.floatingTools)
                let buttons = toolLeaves.compactMap { $0 as? UIButton }
                #expect(!buttons.isEmpty)
                #expect(buttons.count == toolLeaves.count, "\(page) floatingTools should expose only interactive tool buttons")
                var previousMinX: CGFloat = -.greatestFiniteMagnitude
                for button in buttons {
                    let buttonFrame = button.convert(button.bounds, to: window)
                    #expect(buttonFrame.width >= 44 && buttonFrame.height >= 44)
                    #expect(button.accessibilityLabel?.isEmpty == false)
                    #expect(button.accessibilityTraits.contains(.button))
                    #expect(buttonFrame.minX >= previousMinX, "\(page) floatingTools must read leading-to-trailing in accessibility traversal")
                    previousMinX = buttonFrame.minX
                }
                let buttonTop = try #require(buttons.map { $0.convert($0.bounds, to: window).minY }.min())
                #expect(abs(buttonTop - (window.bounds.maxY - 72)) <= 1)
                bottomBoundaryY = buttonTop
                bottomAccessibilityNodes = buttons
            case .search:
                let bottomInset = scroll.adjustedContentInset.bottom - scroll.contentInset.bottom
                bottomBoundaryY = scroll.convert(
                    CGRect(x: 0, y: scroll.bounds.maxY - bottomInset, width: 1, height: 0),
                    to: window
                ).minY
                bottomAccessibilityNodes = []
            case .settings:
                #expect(root.floatingTools.isHidden)
                #expect(stack.additionalSafeAreaInsets.bottom == 0)
                bottomBoundaryY = controller.view.convert(
                    controller.view.safeAreaLayoutGuide.layoutFrame, to: window
                ).maxY
                bottomAccessibilityNodes = []
            }

            // Measure the real last content element against the real bottom boundary and
            // verify it precedes the bottom-row controls in actual VoiceOver traversal order.
            let lastElementView: UIView
            let lastElementMaxY: CGFloat
            switch page {
            case .songs:
                let songs = try #require(controller as? UKSongsViewController)
                let snapshot = songs.dataSource.snapshot()
                let item = try #require(snapshot.itemIdentifiers.last { if case .song = $0 { true } else { false } })
                let index = try #require(songs.dataSource.indexPath(for: item))
                let lastCell = try #require(songs.collectionView.cellForItem(at: index) as? UKSongRowCell)
                lastElementView = lastCell
                lastElementMaxY = lastCell.convert(lastCell.bounds, to: window).maxY
            case .search:
                let collection = try #require(scroll as? UICollectionView)
                let cards = collection.visibleCells.flatMap { descendants(of: $0) }
                    .compactMap { $0 as? UKSearchResultCardSlot }
                let last = try #require(cards.max {
                    $0.convert($0.bounds, to: scroll).maxY < $1.convert($1.bounds, to: scroll).maxY
                })
                let button = try #require(descendants(of: last).compactMap { $0 as? UKSearchResultButton }.first)
                lastElementView = button
                lastElementMaxY = button.debugCard.convert(button.debugCard.bounds, to: window).maxY
            case .songInfo, .compete, .leaderboards, .settings:
                let contentStack: UIStackView? = switch controller {
                case let compete as UKCompeteViewController: compete.column
                case let settings as UKSettingsViewController: settings.column
                default: scroll.subviews.compactMap { $0 as? UIStackView }.first
                }
                let stackView = try #require(contentStack)
                let last = try #require(stackView.arrangedSubviews.last { !$0.isHidden })
                lastElementView = last
                lastElementMaxY = last.convert(last.bounds, to: window).maxY
            }

            let stackViewRoot = try #require(stack.view)
            let pageOrder = accessibleLeaves(in: stackViewRoot)
            let contentLeaves = accessibleLeaves(in: lastElementView)
            let lastContentIndex = try #require(contentLeaves.compactMap { leaf in
                pageOrder.firstIndex(where: { $0 === leaf })
            }.max(), "\(page): last content element must appear in VoiceOver traversal")
            if !bottomAccessibilityNodes.isEmpty {
                var previousBottomIndex = lastContentIndex
                for bottomNode in bottomAccessibilityNodes {
                    let index = try #require(
                        pageOrder.firstIndex(where: { $0 === bottomNode }),
                        "\(page): bottom control \(bottomNode) must appear in VoiceOver traversal"
                    )
                    #expect(
                        index > previousBottomIndex,
                        "\(page): bottom control must follow page content and earlier controls in VoiceOver order"
                    )
                    previousBottomIndex = index
                }
            } else {
                // Search (system-search mode) and Settings have no shell bottom-row buttons:
                // verify floatingTools is excluded from VoiceOver traversal and the last content
                // element stays reachable at the end of the scrolling content traversal.
                #expect(accessibleLeaves(in: root.floatingTools).isEmpty, "\(page): hidden floatingTools must expose no VoiceOver elements")
                let controllerOrder = accessibleLeaves(in: try #require(controller.view))
                let controllerLastIndex = try #require(contentLeaves.compactMap { leaf in
                    controllerOrder.firstIndex(where: { $0 === leaf })
                }.max(), "\(page): last content element must appear in controller VoiceOver traversal")
                if page == .settings {
                    let settingsColumn = try #require((controller as? UKSettingsViewController)?.column)
                    let firstVisible = try #require(settingsColumn.arrangedSubviews.first { !$0.isHidden })
                    let firstLeaves = accessibleLeaves(in: firstVisible)
                    if let firstIndex = firstLeaves.compactMap({ leaf in controllerOrder.firstIndex(where: { $0 === leaf }) }).min() {
                        #expect(firstIndex <= controllerLastIndex, "Settings must traverse top-to-bottom through its final section")
                    }
                    #expect(controllerLastIndex == controllerOrder.count - 1, "Settings' last content element must end page VoiceOver traversal")
                } else if page == .search {
                    if let searchField = descendants(of: controller.view).compactMap({ $0 as? UKBottomSearchField }).first(where: { !$0.isHidden }) {
                        let fieldFrame = searchField.convert(searchField.bounds, to: window)
                        #expect(fieldFrame.width >= 44 && fieldFrame.height >= 44)
                        let fieldIndex = try #require(controllerOrder.firstIndex(where: { $0 === searchField.field }))
                        #expect(fieldIndex > controllerLastIndex, "Search bottom field must follow search results in VoiceOver order")
                    } else {
                        #expect(controllerLastIndex == controllerOrder.count - 1, "Search's last result card must end page VoiceOver traversal when no bottom field is mounted")
                    }
                }
            }

            #expect(
                abs((bottomBoundaryY - lastElementMaxY) - BottomChromeSpacing.pageEndGap) <= 1.0,
                "\(page) (\(category.rawValue)): boundary=\(bottomBoundaryY), lastMaxY=\(lastElementMaxY), gap=\(bottomBoundaryY - lastElementMaxY)"
            )
        }
    }

    private enum Page: CaseIterable {
        case songs, songInfo, compete, leaderboards, search, settings

        var section: FestivalSection {
            switch self {
            case .songs, .songInfo, .search: .songs
            case .compete: .rivals
            case .leaderboards: .leaderboards
            case .settings: .settings
            }
        }
    }

    private func fixture() throws -> (Data, CatalogPayload) {
        let rows = (0..<24).map {
            """
            {"songId":"scroll-\($0)","title":"Song \(String(format: "%02d", $0))",
             "artist":"Artist","year":2000,
             "difficulty":{"guitar":4,"bass":3,"drums":5,"vocals":2}}
            """
        }.joined(separator: ",")
        let data = Data("{\"count\":24,\"currentSeason\":9,\"songs\":[\(rows)]}".utf8)
        let catalogue = try JSONDecoder().decode(SongsResponse.self, from: data)
        return (data, CatalogPayload(catalog: catalogue, publicationId: 7, observedPublicationId: 7, isStale: false))
    }

    private func descendants(of root: UIView) -> [UIView] {
        var result = [UIView]()
        func walk(_ view: UIView) {
            for child in view.subviews {
                result.append(child)
                walk(child)
            }
        }
        walk(root)
        return result
    }

    /// Walks the UIKit accessibility tree in VoiceOver traversal order, honoring
    /// `accessibilityElements`, `isAccessibilityElement`, `accessibilityElementsHidden`,
    /// and view visibility.
    ///
    /// Note: In unit-test hosts where `UIKitAccessibility.axbundle` is not loaded, native
    /// `UIButton` and `UITextField` report `isAccessibilityElement == false` by default even
    /// when VoiceOver exposes them. Those native controls are treated as accessible leaves
    /// only when they are interactive (`isUserInteractionEnabled`), not hidden from
    /// accessibility, carry a non-empty `accessibilityLabel`, and advertise their expected
    /// interactive trait (`.button` or `.searchField`) — excluding decorative button
    /// subclasses such as `UKPageToolPlate`.
    private func accessibleLeaves(in root: Any) -> [NSObject] {
        var result: [NSObject] = []
        func isLiveNativeControlLeaf(_ view: UIView) -> Bool {
            guard view.isUserInteractionEnabled,
                  let label = view.accessibilityLabel, !label.isEmpty else {
                return false
            }
            if view is UIButton { return view.accessibilityTraits.contains(.button) }
            if view is UITextField { return view.accessibilityTraits.contains(.searchField) }
            return false
        }
        func walk(_ node: Any) {
            if let view = node as? UIView {
                guard !view.isHidden, view.alpha > 0.01, !view.accessibilityElementsHidden else { return }
                if view.isAccessibilityElement || isLiveNativeControlLeaf(view) {
                    result.append(view)
                    return
                }
                if let explicit = view.accessibilityElements, !explicit.isEmpty {
                    for element in explicit { walk(element) }
                    return
                }
                let count = view.accessibilityElementCount()
                if count != NSNotFound, count > 0 {
                    for index in 0..<count {
                        if let element = view.accessibilityElement(at: index) { walk(element) }
                    }
                    return
                }
                for subview in view.subviews { walk(subview) }
            } else if let object = node as? NSObject {
                guard !object.accessibilityElementsHidden else { return }
                if object.isAccessibilityElement {
                    result.append(object)
                    return
                }
                if let explicit = object.accessibilityElements, !explicit.isEmpty {
                    for element in explicit { walk(element) }
                }
            }
        }
        walk(root)
        return result
    }
}
#endif
