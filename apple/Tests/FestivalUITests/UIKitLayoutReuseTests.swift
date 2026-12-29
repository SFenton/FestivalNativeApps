#if DEBUG && os(iOS)
import CoreGraphics
@testable import FestivalCore
import SwiftUI
import Testing
import UIKit
@testable import FestivalUI

private actor NotificationFlingTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        let headers = ["X-FST-Publication-Id": "7"]
        switch url.path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            return HTTPResult(status: 200, data: Data("""
            {"count":1,"currentSeason":40,"songs":[
              {"songId":"fixture-pulse","title":"A Very Long Fixture Pulse Notification Title That Keeps Going",
               "artist":"The Fixture Artists","album":null,"year":2024,
               "durationSeconds":180,"albumArt":"fixture-cover","difficulty":null,
               "pathArtifactGenerationId":null}
            ]}
            """.utf8), headers: headers)
        case "/api/player/fixture-fling/notifications":
            return HTTPResult(status: 200, data: Data("""
            {"generatedAt":"2024-01-05T00:00:00Z","expiresAfterHours":72,
             "sourceRunId":1,"sourceCompletedAt":"2024-01-05T00:00:00Z",
             "notificationsGenerated":true,"items":[
               \(notificationFlingItems())
             ]}
            """.utf8), headers: headers)
        default:
            throw FestivalAPIError.httpStatus(404)
        }
    }
}

/// Serves one publication-matched synthetic score, including an invalid-score fallback.
private actor SongChipLayoutTransport: HTTPTransport {
    /// - Parameter request: Public fixture GET.
    /// - Returns: The publication or selected player's score envelope.
    /// - Throws: An unexpected or privileged request.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else { throw FestivalAPIError.invalidResponse }
        if request.url?.path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        guard request.url?.path == "/api/player/fixture-player-1",
              request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "7" else {
            throw FestivalAPIError.invalidResource
        }
        return HTTPResult(status: 200, data: Data("""
        {"accountId":"fixture-player-1","displayName":"Fixture Player 1","totalScores":1,
         "scores":[{"si":"fixture-pulse","ins":"01","sc":99900,"acc":979,"fc":false,
          "st":5,"sn":9,"pct":0.04,"rk":1,"te":26,"ml":2.0,
          "vs":[{"sc":95000,"acc":950,"fc":false,"st":5,"ml":0.5,
                 "rt":[{"l":0.5,"r":3}]}]}]}
        """.utf8), headers: ["X-FST-Publication-Id": "7"])
    }
}

private func notificationFlingItems() -> String {
    (0..<50).map { index in
        let common = """
        "eventId":\(index + 1),"notificationGuid":"fixture-fling-\(index)",
        "accountId":"fixture-fling","detectedAt":"2024-01-05T00:00:00Z",
        "expiresAt":"2024-02-05T00:00:00Z"
        """
        switch index % 4 {
        case 0:
            return """
            {\(common),"eventKind":"player_first_score","songId":"fixture-pulse",
             "instrument":"Solo_Guitar","newNumeric":123450,"newRank":15,
             "payload":{"coalescedEvents":[
               {"eventKind":"player_first_score","instrument":"Solo_Guitar","newNumeric":123450,"newRank":15,"newStars":6},
               {"eventKind":"player_fc_achieved","instrument":"Solo_Bass","newNumeric":104230,"newRank":21,"newFullCombo":true},
               {"eventKind":"player_gold_stars_achieved","instrument":"Solo_Drums","newNumeric":141550,"newRank":12,"newStars":6},
               {"eventKind":"player_difficulty_bumped","instrument":"Solo_Vocals","oldNumeric":3,"newNumeric":5}
             ]}}
            """
        case 1:
            return """
            {\(common),"eventKind":"player_total_score_improved",
             "oldNumeric":\(1_000 + index * 10),"newNumeric":\(1_200 + index * 10)}
            """
        case 2:
            return """
            {\(common),"eventKind":"player_fc_achieved","songId":"fixture-pulse",
             "instrument":"Solo_Bass","newStars":6}
            """
        default:
            return """
            {\(common),"eventKind":"player_song_rank_improved","songId":"fixture-pulse",
             "instrument":"Solo_Drums","oldRank":\(500 + index),"newRank":\(index + 1)}
            """
        }
    }.joined(separator: ",")
}

@MainActor
@Suite("UIKit layout reuse", .serialized)
struct UIKitLayoutReuseTests {
    private enum NotificationRailReuseFixture: CaseIterable {
        case solo, song, grid
    }

    @MainActor
    private final class RailActions: UKChromeActions {
        let chromeSession = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        var chromeLayout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 21, trailing: 71),
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        let chromeFloatsPageTools = false

        func chromeOpenDrawer() {}
        func chromeOpenNotifications() {}
        func chromePressProfile() {}
    }

    @MainActor
    private final class PageState {
        var page = 1
        var applications = 0
    }

    @MainActor
    private final class StackReflowSource: UKScrollReflowSource {
        let candidates: [(String, UIView)]
        init(_ candidates: [(String, UIView)]) { self.candidates = candidates }

        func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
            UKScrollReflowStack.position(in: scrollView, sections: candidates)
        }

        func ukScrollReflowFrame(
            for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
        ) -> CGRect? {
            UKScrollReflowStack.frame(for: anchor, in: scrollView)
        }
    }

    @Test("A readable pair uses distinct one-column and paired row gaps")
    func readablePairUsesStackedRowSpacing() {
        var layout = RailActions().chromeLayout
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let grid = UKProfileColumnGrid(
            columns: .readablePair, spacing: 20, stackedRowSpacing: 12
        )
        grid.layoutProvider = { layout }
        grid.frame = CGRect(x: 16, y: 20, width: 835, height: 400)
        grid.translatesAutoresizingMaskIntoConstraints = true
        owner.view.addSubview(grid)
        let cells = (0..<4).map { index -> UIView in
            let cell = UIView()
            cell.accessibilityIdentifier = "fst.test.profile-spacing.\(index)"
            cell.heightAnchor.constraint(equalToConstant: 80).isActive = true
            return cell
        }
        grid.setCells(cells)
        grid.prepare(width: grid.bounds.width)
        owner.view.layoutIfNeeded()
        grid.layoutIfNeeded()
        let rows = try? #require(grid.subviews.first as? UIStackView)
        #expect(rows?.spacing == 20)

        // Too narrow for two readable columns (`WideColumns`), whatever the orientation.
        layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            heightClass: .compact, hinge: .closed
        ))
        grid.frame.size.width = 350
        grid.prepare(width: grid.bounds.width)
        owner.view.layoutIfNeeded()
        grid.layoutIfNeeded()
        #expect(rows?.spacing == 12)
    }

    @Test("The shared row group keeps equal flat slots and fold-sized book slots, including RTL")
    func rowGroupKeepsFlatBookAndRTLWidths() throws {
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let flat = RailActions().chromeLayout
        let frame = CGRect(x: 16, y: 0, width: 919, height: 300)
        let flatGroup = UKHinge.rowGroup(
            in: owner.view, layout: flat, columns: 2, contentFrame: frame, estimatedHeight: 80
        )
        let flatWidths = flatGroup.subitems.map(\.layoutSize.widthDimension.dimension)
        #expect(flatWidths.count == 2)
        #expect(zip(flatWidths, [0.5, 0.5]).allSatisfy { abs($0 - $1) < 0.001 })

        let book = DeviceLayout.resolve(LayoutSignals(
            size: flat.size, widthClass: .regular, verticalBarEdge: .trailing,
            hinge: .partiallyOpen, divisions: [CGRect(x: 455, y: 0, width: 41, height: 669)]
        ))
        let expected = try #require(UKHinge.band(
            in: owner.view, layout: book, gutter: WideColumns.spacing, contentFrame: frame
        ))
        func widths() -> [CGFloat] {
            UKHinge.rowGroup(
                in: owner.view, layout: book, columns: 2, contentFrame: frame, estimatedHeight: 80
            ).subitems.map(\.layoutSize.widthDimension.dimension)
        }
        let ltr = widths()
        #expect(abs(ltr[0] - expected.leadingWidth) <= 0.5)
        #expect(abs(ltr[1] - expected.trailingWidth) <= 0.5)

        owner.view.semanticContentAttribute = .forceRightToLeft
        let rtl = widths()
        #expect(abs(rtl[0] - expected.trailingWidth) <= 0.5)
        #expect(abs(rtl[1] - expected.leadingWidth) <= 0.5)
    }

    @Test("Two native boards recover independent recycled rows after their offsets clamp")
    func twoBoardsRecoverRecycledReflowAnchors() throws {
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 330))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let coordinator = UKScrollReflowCoordinator()
        let rows = (0..<80).map { i in
            ("score-\(i)", UKLeaderboardRow(kind: .song, make: {
                let label = UKLabel(style: .body)
                label.heightAnchor.constraint(equalToConstant: 48).isActive = true
                return label
            }, apply: { ($0 as? UKLabel)?.text = "Score \(i)" }, onTap: {}))
        }
        var panes: [(owner: UIViewController, board: UKBoardView, anchor: UKScrollReflowPosition)] = []
        for (index, row) in [24, 58].enumerated() {
            let owner = UIViewController()
            host.addChild(owner)
            host.view.addSubview(owner.view)
            owner.didMove(toParent: host)
            owner.view.frame = CGRect(x: CGFloat(index * 320), y: 0, width: 320, height: 300)
            let board = UKBoardView(gateKey: 0, isLoading: false, spinnerLabel: "Scores",
                                    spinnerIdentifier: nil, retainsFrame: true, shell: nil)
            board.separateCards = true
            owner.view.ukPin(board)
            owner.view.layoutIfNeeded()
            board.setContent(headViews: [], rowItems: rows)
            board.collectionView.layoutIfNeeded()
            board.scrollToRow("score-\(row)", animated: false)
            board.collectionView.layoutIfNeeded()
            let anchor = try #require(board.ukScrollReflowPosition(in: board.collectionView))
            #expect(board.collectionView.contentOffset.y > 500)
            coordinator.register(board.collectionView, owner: owner, source: board)
            panes.append((owner, board, anchor))
        }
        #expect(panes[0].anchor.anchor.identifier != panes[1].anchor.anchor.identifier)
        let flat = RailActions().chromeLayout
        let book = DeviceLayout.resolve(LayoutSignals(
            size: flat.size, widthClass: .regular, verticalBarEdge: .trailing,
            hinge: .partiallyOpen, divisions: [CGRect(x: 455, y: 0, width: 41, height: 669)]
        ))
        coordinator.begin(visiblePages: panes.map(\.owner), from: flat, to: book, revision: { 1 })
        for (owner, board, expected) in panes.reversed() {
            let list = board.collectionView
            let token = try #require(coordinator.layoutTransitionWillBegin(for: list))
            owner.view.frame.size.width += 24
            // Reproduce a collection's temporary clamp into the first screen while it refits.
            list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: false)
            owner.view.setNeedsLayout()
            owner.view.layoutIfNeeded()
            list.setNeedsLayout()
            list.layoutIfNeeded()
            let actual = try #require(board.ukScrollReflowPosition(in: list))
            #expect(actual.anchor.identifier == expected.anchor.identifier)
            #expect(abs(actual.viewportY - expected.viewportY) <= 1)
            let firstCorrection = list.contentOffset.y
            list.setContentOffset(
                CGPoint(x: 0, y: list.contentOffset.y - 37), animated: false
            )
            coordinator.layoutDidFinish(for: owner, scrollView: list)
            let repeated = try #require(board.ukScrollReflowPosition(in: list))
            #expect(repeated.anchor.identifier == expected.anchor.identifier)
            #expect(abs(repeated.viewportY - expected.viewportY) <= 1)
            #expect(abs(list.contentOffset.y - firstCorrection) <= 1)
            coordinator.layoutTransitionDidFinish(token, for: owner, scrollView: list)
        }
    }

    @Test("A board resting at its end above pinned chrome keeps its last row clear of it through a fold", arguments: [true, false])
    func boardWithPinnedChromeKeepsItsEndThroughAReflow(keepsEnd: Bool) throws {
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let rows = (0..<40).map { i in
            ("score-\(i)", UKLeaderboardRow(kind: .song, make: {
                let label = UKLabel(style: .body)
                label.heightAnchor.constraint(equalToConstant: 48).isActive = true
                return label
            }, apply: { ($0 as? UKLabel)?.text = "Score \(i)" }, onTap: {}))
        }
        let board = UKBoardView(gateKey: 0, isLoading: false, spinnerLabel: "Scores",
                                spinnerIdentifier: nil, retainsFrame: true, shell: nil)
        board.separateCards = true
        host.view.ukPin(board)
        host.view.layoutIfNeeded()
        board.setContent(headViews: [], rowItems: rows)
        let list = board.collectionView
        list.layoutIfNeeded()
        list.keepsRestingEnd = keepsEnd
        func end() -> CGFloat {
            list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom
        }
        // The estimated size settles as the last rows are measured.
        for _ in 0..<4 {
            list.setContentOffset(CGPoint(x: 0, y: end()), animated: false)
            list.layoutIfNeeded()
        }
        try #require(abs(list.contentOffset.y - end()) <= 1)

        let coordinator = UKScrollReflowCoordinator()
        coordinator.register(list, owner: host, source: board)
        let flat = RailActions().chromeLayout
        let book = DeviceLayout.resolve(LayoutSignals(
            size: flat.size, widthClass: .regular, verticalBarEdge: .trailing,
            hinge: .partiallyOpen, divisions: [CGRect(x: 455, y: 0, width: 41, height: 669)]
        ))
        coordinator.begin(visiblePages: [host], from: flat, to: book, revision: { 1 })
        let token = try #require(coordinator.layoutTransitionWillBegin(for: list))
        // A shorter pose moves the end down; holding the leading row would leave the last row below.
        window.frame.size.height = 220
        host.view.frame.size.height = 220
        host.view.layoutIfNeeded()
        list.layoutIfNeeded()
        coordinator.layoutTransitionDidFinish(token, for: host, scrollView: list)
        if keepsEnd {
            #expect(abs(list.contentOffset.y - end()) <= 1)
        } else {
            #expect(end() - list.contentOffset.y > 40)
        }
    }

    @Test("A board parked at the end of a short layout returns to the reader's row", arguments: [true, false])
    func boardParkedByAShortLayoutReturnsToItsRow(readerMoves: Bool) throws {
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentSize = CGSize(width: 320, height: 2000)
        host.view.addSubview(scroll)
        let rows = (0..<20).map { index in
            let row = UIView(frame: CGRect(x: 0, y: CGFloat(index) * 100, width: 320, height: 100))
            scroll.addSubview(row)
            return row
        }
        let source = StackReflowSource(rows.enumerated().map { ("row-\($0.offset)", $0.element) })
        let coordinator = UKScrollReflowCoordinator()
        coordinator.register(scroll, owner: host, source: source)
        scroll.contentOffset.y = 800
        let flat = RailActions().chromeLayout
        let book = DeviceLayout.resolve(LayoutSignals(
            size: flat.size, widthClass: .regular, verticalBarEdge: .trailing,
            hinge: .partiallyOpen, divisions: [CGRect(x: 455, y: 0, width: 41, height: 669)]
        ))
        func reflow(from: DeviceLayout, to: DeviceLayout, rowHeight: CGFloat) throws {
            coordinator.begin(visiblePages: [host], from: from, to: to, revision: { 1 })
            let token = try #require(coordinator.layoutTransitionWillBegin(for: scroll))
            for (index, row) in rows.enumerated() {
                row.frame = CGRect(x: 0, y: CGFloat(index) * rowHeight, width: 320, height: rowHeight)
            }
            scroll.contentSize.height = rowHeight * CGFloat(rows.count)
            coordinator.layoutTransitionDidFinish(token, for: host, scrollView: scroll)
        }

        // Row 8 cannot reach the top of a 400 pt page, which parks at its 100 pt end.
        try reflow(from: flat, to: book, rowHeight: 20)
        #expect(abs(scroll.contentOffset.y - 100) <= 0.5)
        if readerMoves {
            scroll.contentOffset.y = 40
            coordinator.layoutDidFinish(for: host, scrollView: scroll)
        }
        // A closing split re-hosts the page at another width between passes, and UIKit picks
        // an offset of its own there.
        scroll.frame.size.width = 200
        scroll.contentOffset.y = readerMoves ? 40 : 0
        coordinator.layoutDidFinish(for: host, scrollView: scroll)
        #expect(abs(scroll.contentOffset.y - (readerMoves ? 40 : 100)) <= 0.5)
        try reflow(from: book, to: flat, rowHeight: 100)
        let place = try #require(source.ukScrollReflowPosition(in: scroll))
        #expect(place.anchor.identifier == (readerMoves ? "row-2" : "row-8"))
        #expect(abs(scroll.contentOffset.y - (readerMoves ? 200 : 800)) <= 0.5)
    }

    @Test("A retained Duo grid paints intermediate X frames without vertical flight or AX replacement")
    func retainedGridReflowsHorizontallyWithStableAccessibility() async throws {
        let reduceMotion = UserDefaults.standard.object(forKey: "fst.accessibility.reduceMotion")
        UserDefaults.standard.set(false, forKey: "fst.accessibility.reduceMotion")
        defer {
            if let reduceMotion {
                UserDefaults.standard.set(reduceMotion, forKey: "fst.accessibility.reduceMotion")
            } else {
                UserDefaults.standard.removeObject(forKey: "fst.accessibility.reduceMotion")
            }
        }
        let flat = RailActions().chromeLayout
        var layout = flat
        let owner = UIViewController()
        let window = try reflowWindow()
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let grid = UKProfileColumnGrid(
            columns: .fixed(2), spacing: WideColumns.spacing, rowSpacing: 12
        )
        grid.layoutProvider = { layout }
        grid.frame = CGRect(x: 16, y: 80, width: 835, height: 160)
        grid.translatesAutoresizingMaskIntoConstraints = true
        owner.view.addSubview(grid)
        let cards = (0..<2).map { index in
            let card = UIControl()
            card.isAccessibilityElement = true
            card.accessibilityIdentifier = "fst.test.reflow.card.\(index)"
            card.accessibilityLabel = "Card \(index)"
            card.accessibilityTraits = .button
            card.heightAnchor.constraint(equalToConstant: 72).isActive = true
            return card
        }
        let label = UILabel()
        label.text = "Score"
        label.translatesAutoresizingMaskIntoConstraints = false
        let leadingCard = try #require(cards.first)
        leadingCard.addSubview(label)
        NSLayoutConstraint.activate([
            label.trailingAnchor.constraint(equalTo: leadingCard.trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: leadingCard.centerYAnchor),
        ])
        grid.setCells(cards)
        grid.prepare(width: grid.bounds.width)
        grid.setNeedsLayout()
        grid.layoutIfNeeded()
        let initialRows = cards.map(\.superview)
        let ready = await FrameTicker.wait(timeout: 2) {
            cards.last?.layer.presentation() != nil && window.layer.presentation() != nil
        }
        _ = try #require(ready, "The fixture must have been presented before starting motion")
        let before = try #require(cards.last.flatMap { card in
            card.window.map { card.convert(card.bounds, to: $0) }
        })
        let oldLabel = label.convert(label.bounds, to: window)
        layout = DeviceLayout.resolve(LayoutSignals(
            size: flat.size, widthClass: .regular, verticalBarEdge: .trailing,
            hinge: .partiallyOpen, divisions: [CGRect(x: 455, y: 0, width: 41, height: 669)]
        ))
        grid.prepare(width: grid.bounds.width)
        grid.setNeedsLayout()
        grid.layoutIfNeeded()
        #expect(zip(initialRows, cards.map(\.superview)).allSatisfy { $0 === $1 })
        let after = try #require(cards.last.flatMap { card in
            card.window.map { card.convert(card.bounds, to: $0) }
        })
        #expect(abs(before.minX - after.minX) > 10)
        #expect(abs(before.minY - after.minY) <= 0.5)

        let animated = try #require(cards.last)
        let presentation = try #require(animated.layer.presentation())
        let paintedWindow = try #require(window.layer.presentation())
        let newLabel = label.convert(label.bounds, to: window)
        #expect(abs(newLabel.maxX - oldLabel.maxX) > 10)
        var labelFrames = [CGRect]()
        var xSamples = [Double(presentation.convert(presentation.bounds, to: paintedWindow).minX)]
        var ySamples = [Double(presentation.convert(presentation.bounds, to: paintedWindow).minY)]
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(20))
            guard let presented = animated.layer.presentation(),
                  let paintedWindow = window.layer.presentation() else { continue }
            let frame = presented.convert(presented.bounds, to: paintedWindow)
            xSamples.append(Double(frame.minX))
            ySamples.append(Double(frame.minY))
            if let paintedLabel = label.layer.presentation() {
                labelFrames.append(paintedLabel.convert(paintedLabel.bounds, to: paintedWindow))
            }
        }
        let lowX = Double(min(before.minX, after.minX)) + 0.5
        let highX = Double(max(before.minX, after.minX)) - 0.5
        #expect(xSamples.contains { $0 > lowX && $0 < highX })
        #expect(xSamples.allSatisfy { $0 >= lowX - 1 && $0 <= highX + 1 })
        #expect(ySamples.allSatisfy { abs($0 - Double(after.minY)) <= 0.5 })
        let inside = labelFrames.map(\.maxX).filter {
            $0 > min(oldLabel.maxX, newLabel.maxX) + 0.5 && $0 < max(oldLabel.maxX, newLabel.maxX) - 0.5
        }
        #expect(Set(inside.map { Int($0.rounded()) }).count >= 2,
                "Trailing label edge: \(oldLabel.maxX) → \(labelFrames.map(\.maxX)) → \(newLabel.maxX)")
        #expect(!labelFrames.isEmpty && labelFrames.allSatisfy {
            $0.maxX >= min(oldLabel.maxX, newLabel.maxX) - 0.5 &&
                $0.maxX <= max(oldLabel.maxX, newLabel.maxX) + 0.5 &&
                abs($0.midY - oldLabel.midY) <= 0.5 && abs($0.width - oldLabel.width) <= 0.5
        })
        #expect(animated.accessibilityIdentifier == "fst.test.reflow.card.1")
        #expect(animated.accessibilityLabel == "Card 1")
        #expect(animated.accessibilityTraits.contains(.button))
    }

    @Test("The Songs filter glass and editor follow both width changes without moving vertically")
    func songsBottomFieldReflowsInBothDirections() async throws {
        let preference = "fst.accessibility.reduceMotion"
        let saved = UserDefaults.standard.object(forKey: preference)
        UserDefaults.standard.set(false, forKey: preference)
        defer { UserDefaults.standard.set(saved, forKey: preference) }
        let window = try reflowWindow()
        let owner = UIViewController()
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let flat = RailActions().chromeLayout
        let book = DeviceLayout.resolve(LayoutSignals(
            size: flat.size, widthClass: .regular, verticalBarEdge: .trailing,
            hinge: .partiallyOpen, divisions: [CGRect(x: 455, y: 0, width: 41, height: 669)]
        ))
        var layout = flat
        let field = UKBottomSearchField(prompt: "Search Songs", label: "Search Songs",
                                        identifier: "fst.songs.filter-field", clearIdentifier: "fst.songs.filter-clear")
        field.bookActionMinimumWidth = UKSongsFilterActions.minimumBookWidth(controlHeight: 48)
        field.trailingActionWidth = 160
        field.install(in: owner, layout: { layout })
        field.text = "Fixture"
        owner.view.layoutIfNeeded()
        let editor = field.field
        let caret = try #require(editor.position(from: editor.beginningOfDocument, offset: 2))
        editor.selectedTextRange = editor.textRange(from: caret, to: caret)
        let surface = try #require(descendants(of: UIVisualEffectView.self, in: field).first)
        let clear = try #require(descendants(of: UIButton.self, in: field).first { $0.accessibilityLabel == "Clear Search" })
        let subjects: [UIView] = [surface, field.field, clear]
        func paintedFrames() -> [CGRect] {
            guard let viewport = window.layer.presentation() else { return [] }
            return subjects.compactMap { view in
                view.layer.presentation().map { $0.convert($0.bounds, to: viewport) }
            }
        }
        _ = try #require(await FrameTicker.wait(timeout: 2) { paintedFrames().count == subjects.count })
        for (next, reduced) in [(book, false), (flat, false), (book, true)] {
            UserDefaults.standard.set(reduced, forKey: preference)
            let starts = paintedFrames()
            _ = try #require(starts.count == subjects.count)
            layout = next
            field.refreshPlacement()
            owner.view.layoutIfNeeded()
            let ends = subjects.map { $0.convert($0.bounds, to: window) }
            let clock = ContinuousClock()
            let deadline = clock.now + .milliseconds(430)
            var interior = Array(repeating: Set<Int>(), count: subjects.count)
            while clock.now < deadline {
                try await Task.sleep(for: .milliseconds(16))
                let frames = paintedFrames()
                _ = try #require(frames.count == subjects.count)
                for i in subjects.indices {
                    let edge = frames[i].maxX
                    let lo = min(starts[i].maxX, ends[i].maxX), hi = max(starts[i].maxX, ends[i].maxX)
                    #expect(edge >= lo - 1 && edge <= hi + 1)
                    #expect(abs(frames[i].midY - starts[i].midY) <= 1)
                    if edge > lo + 1, edge < hi - 1 { interior[i].insert(Int(edge.rounded())) }
                }
            }
            for i in subjects.indices {
                #expect(abs(ends[i].maxX - starts[i].maxX) > 10)
                #expect(reduced ? interior[i].isEmpty : interior[i].count >= 2)
            }
            #expect(field.field === editor)
            let range = try #require(editor.selectedTextRange)
            #expect(editor.offset(from: editor.beginningOfDocument, to: range.start) == 2)
        }
    }

    @Test("The Songs row actions take the companion field's Search-button height")
    func songsBottomActionsMatchTheFieldHeight() throws {
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let vertical = RailActions().chromeLayout
        var layout = vertical
        let field = UKBottomSearchField(
            prompt: "Search Songs", label: "Search Songs",
            identifier: "fst.songs.filter-field", clearIdentifier: "fst.songs.filter-clear"
        )
        let actions = UKSongsFilterActions()
        field.onControlHeightChange = { actions.setControlHeight($0) }
        field.install(in: owner, layout: { layout })
        actions.install(beside: field, in: owner.view, split: false)
        for candidate in [
            vertical,
            DeviceLayout.resolve(LayoutSignals(
                size: CGSize(width: 669, height: 951), widthClass: .regular,
                heightClass: .regular, hinge: .fullyOpen
            )),
        ] {
            layout = candidate
            field.refreshPlacement()
            owner.view.layoutIfNeeded()
            let buttons = actions.orderedAccessibilityElements
            #expect(abs(actions.bounds.height - field.bounds.height) <= 0.5)
            #expect(buttons.allSatisfy { abs($0.bounds.height - field.bounds.height) <= 0.5 })
            #expect(buttons.allSatisfy { abs($0.bounds.width - $0.bounds.height) <= 0.5 })
            #expect(buttons.allSatisfy { $0.bounds.height >= PageToolMetrics.minimumTarget })
        }
        actions.update(
            showLabels: false,
            canFilter: true,
            sortValue: "Title, descending",
            filterValue: "No filters",
            sortActive: true,
            filterActive: false
        )
        owner.traitOverrides.accessibilityContrast = .high
        owner.updateTraitsIfNeeded()
        owner.view.layoutIfNeeded()
        for button in actions.orderedAccessibilityElements.compactMap({ $0 as? UIButton }) {
            #expect(abs(button.bounds.width - button.bounds.height) <= 0.5)
            #expect(button.configuration?.background.strokeWidth == 1)
        }
        actions.update(
            showLabels: true,
            canFilter: true,
            sortValue: "Title, ascending",
            filterValue: "No filters",
            sortActive: false,
            filterActive: false
        )
        owner.view.layoutIfNeeded()
        #expect(actions.orderedAccessibilityElements.allSatisfy {
            $0.bounds.width > $0.bounds.height
        })
    }

    @Test("A Compete-shaped stack keeps its visible retained card through child-grid reflow")
    func competeStackReflowsFromVisibleCardWhileHeaderIsOffscreen() async throws {
        let flat = RailActions().chromeLayout
        var layout = flat
        let owner = UIViewController()
        let window = try reflowWindow()
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let scroll = UIScrollView(frame: owner.view.bounds)
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentSize = CGSize(width: 951, height: 1800)
        scroll.accessibilityIdentifier = "fst.compete.test.scroll"
        owner.view.addSubview(scroll)
        owner.view.layoutIfNeeded()

        let header = UIView(frame: CGRect(x: 0, y: 0, width: 835, height: 120))
        header.isAccessibilityElement = true
        header.accessibilityIdentifier = "fst.compete.test.header"
        scroll.addSubview(header)
        let grid = UKProfileColumnGrid(
            columns: .fixed(2), spacing: WideColumns.spacing, rowSpacing: 12
        )
        grid.layoutProvider = { layout }
        grid.frame = CGRect(x: 16, y: 300, width: 835, height: 356)
        grid.translatesAutoresizingMaskIntoConstraints = true
        scroll.addSubview(grid)
        let cards = (0..<2).map { index in
            let card = UIControl()
            card.isAccessibilityElement = true
            card.accessibilityIdentifier =
                index == 0 ? "fst.compete.leaderboard-card.Solo_Bass"
                : "fst.compete.leaderboard-card.Solo_Drums"
            card.accessibilityLabel = "Compete card \(index)"
            card.accessibilityTraits = .button
            card.heightAnchor.constraint(equalToConstant: 356).isActive = true
            return card
        }
        grid.setCells(cards)
        grid.prepare(width: grid.bounds.width)
        grid.setNeedsLayout()
        grid.layoutIfNeeded()
        scroll.setContentOffset(CGPoint(x: 0, y: 250), animated: false)
        let ready = await FrameTicker.wait(timeout: 2) {
            cards.last?.layer.presentation() != nil && window.layer.presentation() != nil
        }
        _ = try #require(ready)

        let source = StackReflowSource([
            ("leaderboards", header),
            ("Solo_Bass", try #require(cards.first)),
            ("Solo_Drums", try #require(cards.last)),
        ])
        let coordinator = UKScrollReflowCoordinator()
        coordinator.register(scroll, owner: owner, source: source)
        let before = try #require(source.ukScrollReflowPosition(in: scroll))
        #expect(before.anchor.identifier == "Solo_Bass")
        #expect(abs(before.viewportY - 50) <= 1)

        let book = DeviceLayout.resolve(LayoutSignals(
            size: flat.size, widthClass: .regular, verticalBarEdge: .trailing,
            hinge: .partiallyOpen, divisions: [CGRect(x: 455, y: 0, width: 41, height: 669)]
        ))
        coordinator.begin(visiblePages: [owner], from: flat, to: book, revision: { 1 })
        layout = book
        grid.prepare(width: grid.bounds.width)
        grid.setNeedsLayout()
        grid.layoutIfNeeded()
        #expect(scroll.ukScrollReflowIsActive)
        let movedBook = DeviceLayout.resolve(LayoutSignals(
            size: flat.size, widthClass: .regular, verticalBarEdge: .trailing,
            hinge: .partiallyOpen, divisions: [CGRect(x: 457, y: 0, width: 38, height: 669)]
        ))
        coordinator.begin(
            visiblePages: [owner], from: book, to: movedBook, revision: { 1 }
        )
        layout = movedBook
        grid.prepare(width: grid.bounds.width)
        grid.setNeedsLayout()
        grid.layoutIfNeeded()

        for _ in 0..<2 {
            scroll.setContentOffset(.zero, animated: false)
            coordinator.layoutDidFinish(for: owner, scrollView: scroll)
            let current = try #require(source.ukScrollReflowPosition(in: scroll))
            #expect(current.anchor.identifier == "Solo_Bass")
            #expect(abs(current.viewportY - before.viewportY) <= 1)
            #expect(abs(scroll.contentOffset.y - 250) <= 1)
        }

        let retained = try #require(cards.first)
        #expect(retained.accessibilityIdentifier == "fst.compete.leaderboard-card.Solo_Bass")
        #expect(retained.accessibilityLabel == "Compete card 0")
        #expect(retained.accessibilityTraits.contains(.button))
        _ = await FrameTicker.wait(timeout: 1) { !scroll.ukScrollReflowIsActive }
        #expect(!scroll.ukScrollReflowIsActive)
    }

    /// Host motion fixtures in an actual foreground scene so they have painted layers.
    private func reflowWindow() throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
        return window
    }

    @Test("A split-forwarded page action retains the installed rail item")
    func splitForwardingKeepsPageActionIdentity() throws {
        let controller = UIViewController()
        let actions = RailActions()
        let direct = UIBarButtonItem(title: "Lead", style: .plain, target: nil, action: nil)
        direct.accessibilityIdentifier = "fst.full-rankings.instrument-menu"
        UKRootChrome.install(
            on: controller, actions: actions, drawer: false, pageItems: [direct]
        )
        let initial = try #require(controller.navigationItem.trailingItemGroups.last)
        let refreshed = UIBarButtonItem(title: "Bass", style: .plain, target: nil, action: nil)
        refreshed.accessibilityIdentifier = direct.accessibilityIdentifier

        UKRootChrome.install(
            on: controller, actions: actions, drawer: false,
            pageItems: [refreshed], forwardsPageItems: true
        )

        let forwarded = try #require(controller.navigationItem.trailingItemGroups.last)
        #expect(forwarded === initial)
        #expect(forwarded.barButtonItems.first === direct)
        #expect(direct.title == "Bass")
    }

    @Test("The rail owner survives animated close but not an instant shape change")
    func splitRailOwnershipTiming() {
        #expect(UKSplitRailTransition.resolve(
            animated: true, hadTrailingPane: true, hasTrailingPane: false
        ) == UKSplitRailTransition(
            owner: .trailing, retainsOutgoingOwner: true, trailingAlpha: 0
        ))
        #expect(UKSplitRailTransition.resolve(
            animated: false, hadTrailingPane: true, hasTrailingPane: false
        ) == UKSplitRailTransition(
            owner: .automatic, retainsOutgoingOwner: false, trailingAlpha: 0
        ))
        #expect(UKSplitRailTransition.resolve(
            animated: true, hadTrailingPane: false, hasTrailingPane: true
        ) == UKSplitRailTransition(
            owner: .leading, retainsOutgoingOwner: false, trailingAlpha: 1
        ))
        #expect(UKSplitRailTransition.resolve(
            animated: true, hadTrailingPane: true, hasTrailingPane: false,
            currentOwner: .leading
        ) == UKSplitRailTransition(
            owner: .leading, retainsOutgoingOwner: true, trailingAlpha: 0
        ))
        #expect(UKSplitRailTransition.resolve(
            animated: true, hadTrailingPane: true, hasTrailingPane: true,
            currentOwner: .trailing
        ) == UKSplitRailTransition(
            owner: .trailing, retainsOutgoingOwner: false, trailingAlpha: 1
        ))
    }

    @Test("A root split restores its flyout after an interrupted opening close")
    func rootSplitRestoresFlyoutAndReleasesDetail() async throws {
        let harness = UKSectionStackLifecycleHarness(.unfoldedRoot)
        let window = harness.mount(size: CGSize(width: 951, height: 669))
        defer { harness.unmount(window) }
        #expect(harness.rootBackIdentifier == "fst.shell.drawer.open")
        #expect(harness.ownsRootWithoutAllocation)
        #expect(!harness.hasTrailingNavigationResource)

        harness.openRootDetail()
        #expect(harness.hasTrailingNavigationResource)
        #expect(harness.railOwnerIsRoot)
        #expect(harness.rootBackIdentifier == "fst.split.close")
        #expect(harness.splitBackItemCount == 1)

        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.closeDetail())
        for _ in 0..<30 where harness.hasTrailingPane {
            try await Task.sleep(for: .milliseconds(50))
        }

        #expect(harness.railOwnerIsRoot)
        #expect(!harness.hasTrailingPane)
        #expect(!harness.hasTrailingNavigationResource)
        #expect(harness.rootBackIdentifier == "fst.shell.drawer.open")
        #expect(!harness.rootHidesBack)
        #expect(harness.splitBackItemCount == 0)
        #expect(harness.listBackItemCount == 0)
        #expect(harness.detailControllerWasReleased)
    }

    @Test("Folding an unfolded detail clears the stale inset on the revealed root")
    func foldAfterUnfoldedDetailClearsStaleInsetOnRevealedRoot() async throws {
        let harness = UKSectionStackLifecycleHarness(.unfoldedRoot)
        let window = harness.mount(size: CGSize(width: 951, height: 669))
        defer { harness.unmount(window) }
        harness.openRootDetail()
        try await Task.sleep(for: .milliseconds(450))
        #expect(harness.pageAdditionalInsets(at: 0, pane: .leading).right == -71)

        harness.foldUnfolded()
        harness.pop()
        try await Task.sleep(for: .milliseconds(450))

        #expect(harness.pageAdditionalInsets(at: 0, pane: .leading).right == 0)
        #expect(abs(harness.pageSafeAreaInsets(at: 0, pane: .leading).right - 84) < 0.5)
    }

    @Test("Every page in a split pane shares its divider correction")
    func everyPageInPaneGetsCorrection() async throws {
        let harness = UKSectionStackLifecycleHarness(.unfoldedPushedList)
        let window = harness.mount(size: CGSize(width: 951, height: 669))
        defer { harness.unmount(window) }
        harness.pushList()
        harness.openListDetail()
        try await Task.sleep(for: .milliseconds(450))

        let correction = harness.pageAdditionalInsets(at: 1, pane: .leading).right
        var stale = harness.pageAdditionalInsets(at: 0, pane: .leading)
        stale.right = -71
        harness.setPageAdditionalInsets(stale, at: 0, pane: .leading)
        harness.refreshPageSafeAreas()

        #expect(harness.pageAdditionalInsets(at: 0, pane: .leading).right == correction)
        #expect(harness.pageAdditionalInsets(at: 1, pane: .leading).right == correction)
    }

    @Test("A vertical-bar split keeps one rail Back and restores native Back on close")
    func pushedListSplitRestoresNativeBackAndReleasesDetail() async throws {
        let harness = UKSectionStackLifecycleHarness(.unfoldedPushedList)
        let window = harness.mount(size: CGSize(width: 951, height: 669))
        defer { harness.unmount(window) }
        harness.pushList()
        #expect(harness.listBackIdentifier == nil)
        #expect(!harness.listHidesBack)
        #expect(harness.ownsRootWithoutAllocation)
        #expect(!harness.hasTrailingNavigationResource)

        harness.openListDetail()
        #expect(harness.hasTrailingNavigationResource)
        #expect(harness.animatedPageGroups.last == ["fst.rival-detail.view-profile", "fst.quick-links.open"])
        // The leading item owns the vertical rail while the detail slides in.
        #expect(harness.listBackIdentifier == "fst.split.close")
        #expect(harness.listHidesBack)
        #expect(harness.splitBackItemCount == 1)
        try await Task.sleep(for: .milliseconds(450))
        #expect(harness.railOwnerIsDetail)
        #expect(harness.detailBackIdentifier == "fst.split.close")
        #expect(harness.listBackIdentifier == nil)
        #expect(harness.listHidesBack)
        #expect(harness.detailDiffersFromList)
        #expect(harness.splitBackItemCount == 1)
        #expect(harness.listBackItemCount == 0)

        harness.closeDetail()
        #expect(harness.outgoingPaneHasValidSize)
        #expect(harness.animatedPageGroups.last == ["fst.quick-links.open"])
        #expect(harness.splitBackItemCount == 1)
        try await Task.sleep(for: .milliseconds(450))
        #expect(!harness.hasTrailingPane)
        #expect(!harness.hasTrailingNavigationResource)
        #expect(harness.listBackIdentifier == nil)
        #expect(!harness.listHidesBack)
        #expect(harness.splitBackItemCount == 0)
        #expect(harness.listBackItemCount == 0)
        #expect(harness.detailControllerWasReleased)
    }

    @Test("A regular horizontal split keeps its pane-local list Back")
    func regularPushedListKeepsItsListBack() async throws {
        let harness = UKSectionStackLifecycleHarness(.regularPushedList)
        let window = harness.mount(size: CGSize(width: 951, height: 669))
        defer { harness.unmount(window) }
        harness.pushList()
        harness.openListDetail()
        try await Task.sleep(for: .milliseconds(450))
        #expect(harness.detailBackIdentifier == "fst.split.close")
        #expect(harness.listBackIdentifier == "fst.split.list-back")
        #expect(harness.listHidesBack)
        #expect(harness.listBackItemCount == 1)

        harness.closeDetail()
        try await Task.sleep(for: .milliseconds(450))
        #expect(harness.listBackIdentifier == nil)
        #expect(!harness.listHidesBack)
    }

    @Test("Folded Full Rankings unfolds with chrome only on the rail owner")
    func foldedPushThenUnfoldClearsLeadingChrome() async throws {
        let harness = UKSectionStackLifecycleHarness(.foldedFullRankings)
        let window = harness.mount(size: CGSize(width: 466, height: 678))
        defer { harness.unmount(window) }
        harness.unfoldFoldedFullRankings()
        for _ in 0..<20 where !harness.railOwnerIsDetail {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(harness.railOwnerIsDetail)
        #expect(harness.detailBackIdentifier == "fst.split.close")
        #expect(harness.listBackIdentifier == nil)
        #expect(harness.listHidesBack)
        #expect(harness.leadingChromeIdentifiers.allSatisfy {
            !["fst.shell.notifications", "fst.shell.profile", "fst.shell.drawer.open"]
                .contains($0)
        })
    }

    @Test("Ordinary phone navigation never allocates the split stack or changes Back")
    func ordinaryPhoneKeepsNativeNavigationOnly() async throws {
        let harness = UKSectionStackLifecycleHarness(.ordinaryPhone)
        let window = harness.mount(size: CGSize(width: 402, height: 874))
        defer { harness.unmount(window) }
        #expect(!harness.hasTrailingNavigationResource)

        harness.pushList()
        #expect(harness.leadingPageDiffersFromRoot)
        #expect(harness.listBackIdentifier == nil)
        #expect(!harness.listHidesBack)
        #expect(!harness.hasTrailingNavigationResource)
        #expect(harness.splitBackItemCount == 0)
        #expect(harness.listBackItemCount == 0)
        for _ in 0..<30 where harness.leadingTransitionIsActive {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!harness.leadingTransitionIsActive)

        harness.pop()
        for _ in 0..<20 where !harness.railOwnerIsRoot {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(harness.railOwnerIsRoot)
        #expect(!harness.hasTrailingNavigationResource)
    }

    @Test("Side-panel Leaderboards and Rivals replace Compete's root directly without loading Compete")
    func competeHostedDestinationsReplaceRootDirectly() async throws {
        let harness = UKSectionStackLifecycleHarness(.phoneCompeteHosted)
        harness.openHostedLeaderboards()
        let window = harness.mount(size: CGSize(width: 402, height: 874))
        defer { harness.unmount(window) }

        #expect(!harness.canonicalRootViewLoaded)
        #expect(harness.leadingCount == 1)
        #expect(harness.leadingPageDiffersFromRoot)
        #expect(harness.isAtRoot)
        #expect(harness.showsDrawer)
        #expect(harness.listBackIdentifier == "fst.shell.drawer.open")
        #expect(harness.topRouteName == "Leaderboards")

        // Back/pop at a root-replaced destination never reveals Compete.
        harness.pop()
        #expect(harness.leadingCount == 1)
        #expect(!harness.canonicalRootViewLoaded)
        #expect(harness.topRouteName == "Leaderboards")

        // Pushing a child from Leaderboards and popping returns to Leaderboards, not Compete.
        harness.openRootDetail()
        #expect(harness.leadingCount == 2)
        #expect(!harness.isAtRoot)
        for _ in 0..<30 where harness.leadingTransitionIsActive {
            try await Task.sleep(for: .milliseconds(50))
        }
        harness.pop()
        for _ in 0..<30 where harness.leadingCount != 1 || harness.leadingTransitionIsActive {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(harness.leadingCount == 1)
        #expect(harness.isAtRoot)
        #expect(harness.showsDrawer)
        #expect(harness.listBackIdentifier == "fst.shell.drawer.open")
        #expect(!harness.canonicalRootViewLoaded)
        #expect(harness.topRouteName == "Leaderboards")

        // Switching directly to Rivals also avoids loading Compete.
        harness.openHostedRivals()
        #expect(harness.leadingCount == 1)
        #expect(!harness.canonicalRootViewLoaded)
        #expect(harness.showsDrawer)
        #expect(harness.listBackIdentifier == "fst.shell.drawer.open")
        #expect(harness.topRouteName == "Rivals")

        // Re-tapping the Compete tab restores the Compete hub cleanly.
        harness.popToRoot()
        #expect(harness.leadingCount == 1)
        #expect(harness.railOwnerIsRoot)
        #expect(harness.showsDrawer)
        #expect(harness.rootBackIdentifier == "fst.shell.drawer.open")
        #expect(harness.topRouteName == nil)
    }

    @Test("Unfolding a root-replaced Leaderboards split keeps no leading Back and restores drawer on close")
    func unfoldedRootReplacedLeaderboardsSplitKeepsRootChrome() async throws {
        let harness = UKSectionStackLifecycleHarness(.phoneCompeteHosted)
        harness.openHostedLeaderboards()
        let window = harness.mount(size: CGSize(width: 402, height: 874))
        defer { harness.unmount(window) }
        harness.openRootDetail()
        for _ in 0..<30 where harness.leadingTransitionIsActive {
            try await Task.sleep(for: .milliseconds(50))
        }

        harness.unfoldToSplit()
        for _ in 0..<20 where !harness.railOwnerIsDetail {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!harness.canonicalRootViewLoaded)
        #expect(harness.leadingCount == 1)
        #expect(harness.railOwnerIsDetail)
        #expect(harness.detailBackIdentifier == "fst.split.close")
        #expect(harness.listBackItemCount == 0)
        #expect(harness.splitBackItemCount == 1)

        #expect(harness.closeDetail())
        for _ in 0..<30 where harness.hasTrailingPane {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!harness.canonicalRootViewLoaded)
        #expect(harness.leadingCount == 1)
        #expect(harness.isAtRoot)
        #expect(harness.showsDrawer)
        #expect(harness.listBackIdentifier == "fst.shell.drawer.open")
        #expect(harness.topRouteName == "Leaderboards")
    }

    @Test("Cross-tab Song Detail replaces Songs' root directly without loading Songs and Back returns to opener")
    func crossTabSongDetailReplacesSongsRootAndReturnsToOrigin() async throws {
        let harness = UKSectionStackLifecycleHarness(.phoneSongsCrossTab)
        try harness.openCrossTabSongDetail()
        let window = harness.mount(size: CGSize(width: 402, height: 874))
        defer { harness.unmount(window) }

        #expect(!harness.canonicalRootViewLoaded)
        #expect(harness.leadingCount == 1)
        #expect(harness.leadingPageDiffersFromRoot)
        #expect(!harness.isAtRoot)
        #expect(!harness.showsDrawer)
        #expect(harness.listBackIdentifier == "fst.nav.return-back")
        #expect(harness.topRouteName == "Fixture Pulse")

        // Pushing a leaderboard on top and popping returns to Song Detail, never Songs.
        try harness.pushSongLeaderboard()
        #expect(harness.leadingCount == 2)
        for _ in 0..<30 where harness.leadingTransitionIsActive {
            try await Task.sleep(for: .milliseconds(50))
        }
        harness.pop()
        for _ in 0..<30 where harness.leadingCount != 1 || harness.leadingTransitionIsActive {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(harness.leadingCount == 1)
        #expect(!harness.canonicalRootViewLoaded)
        #expect(harness.listBackIdentifier == "fst.nav.return-back")
        #expect(harness.returnedToOriginName == nil)

        // Popping from cross-tab Song Detail notifies the shell to return to Suggestions.
        harness.pop()
        #expect(harness.returnedToOriginName == "suggestions")
        #expect(!harness.canonicalRootViewLoaded)

        // Re-tapping the Songs tab restores the Songs catalogue root cleanly.
        harness.popToRoot()
        #expect(harness.leadingCount == 1)
        #expect(harness.railOwnerIsRoot)
        #expect(harness.showsDrawer)
        #expect(harness.rootBackIdentifier == "fst.shell.drawer.open")
        #expect(harness.topRouteName == nil)
    }

    @Test("A fold refits the existing split without publishing a navigation or Back change")
    func foldRefitsButDoesNotNavigate() async throws {
        let harness = UKSectionStackLifecycleHarness(.unfoldedRoot)
        let window = harness.mount(size: CGSize(width: 951, height: 669))
        defer { harness.unmount(window) }
        harness.openRootDetail()
        try await Task.sleep(for: .milliseconds(450))
        let flat = try #require(harness.trailingPaneWidth)
        let changes = harness.pathNotifications
        harness.moveInnerFold(toBook: true)
        let book = try #require(harness.trailingPaneWidth)
        #expect(abs(book - flat) > 10)
        harness.moveInnerFold(toBook: false)
        try await Task.sleep(for: .milliseconds(450))
        #expect(harness.trailingPaneWidth == flat)
        #expect(harness.railOwnerIsDetail && harness.splitBackItemCount == 1)
        #expect(harness.pathNotifications == changes)
    }

    @Test("An already-paired content host glides its real horizontal edge without a vertical detour")
    func pairedHostGlidesItsHorizontalEdge() async throws {
        let host = UIViewController()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: .zero)
        window.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
        window.rootViewController = host
        let pair = UKHingeColumnsView()
        host.view.addSubview(pair)
        let content = UILabel()
        content.text = "Activation 1"
        pair.trailingContent.ukPin(content)
        pair.frame = CGRect(x: 16, y: 94, width: 835, height: 400)
        var layout = RailActions().chromeLayout
        pair.layoutProvider = { layout }
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        pair.layoutIfNeeded()
        let flat = pair.trailingContent.frame
        let fixedEdge = content.convert(content.bounds, to: window).maxX
        try await Task.sleep(for: .milliseconds(50))
        layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular, verticalBarEdge: .trailing,
            hinge: .partiallyOpen, divisions: [CGRect(x: 455, y: 0, width: 41, height: 669)]
        ))
        pair.setNeedsLayout()
        pair.layoutIfNeeded()
        let book = pair.trailingContent.frame
        #expect(book.minX > flat.minX + 10)
        var intermediate: [CGFloat] = []
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(650)
        while clock.now < deadline {
            if let frame = pair.trailingContent.layer.presentation()?.frame {
                #expect(abs(frame.minY - flat.minY) <= 1)
                let layer = try #require(content.layer.presentation())
                let viewport = try #require(window.layer.presentation())
                #expect(abs(layer.convert(layer.bounds, to: viewport).maxX - fixedEdge) <= 1)
                if frame.minX > flat.minX + 1, frame.minX < book.minX - 1,
                   intermediate.allSatisfy({ abs($0 - frame.minX) > 0.75 }) {
                    intermediate.append(frame.minX)
                }
            }
            try await Task.sleep(for: .milliseconds(16))
        }
        #expect(intermediate.count >= 2)
    }

    private actor DensePreviewTransport: HTTPTransport {
        private(set) var chartReads = 0

        func send(_ request: URLRequest) async throws -> HTTPResult {
            let body: String
            switch request.url?.path {
            case "/api/publication":
                body = #"{"contractVersion":1,"publicationId":1,"publishedScrapeId":1,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#
            case "/api/shop": body = #"{"count":0,"songs":[]}"#
            case "/api/leaderboard/dense/bands/all": body = #"{"songId":"dense","bands":[]}"#
            default:
                guard let url = request.url, url.path.hasPrefix("/api/leaderboard/dense/"),
                      let instrument = Instrument(rawValue: url.lastPathComponent) else { throw FestivalAPIError.invalidResource }
                chartReads += 1
                let entries = (1...10).map { #"{"accountId":"fixture-\#($0)","score":100,"rank":\#($0)}"# }
                body = #"{"songId":"dense","instrument":"\#(instrument.rawValue)","count":10,"totalEntries":10,"entries":[\#(entries.joined(separator: ","))]}"#
            }
            return HTTPResult(status: 200, data: Data(body.utf8), headers: ["X-FST-Publication-Id": "1"])
        }
    }

    @Test("An interrupted dense song opening resumes with all its current charts and tools")
    func densePreviewMountSurvivesNavigationAndSettings() async throws {
        let transport = DensePreviewTransport()
        let api = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:9")), transport: transport)
        let session = FestivalSession(factory: { api })
        let song = try JSONDecoder().decode(Song.self, from: Data("""
            {"songId":"dense","title":"Fixture","artist":"Fixture","difficulty":{"guitar":4,"bass":4,"drums":4,"vocals":4,
            "proGuitar":4,"proBass":4,"proVocals":4,"proCymbals":4,"proDrums":4}}
            """.utf8))
        let bassKey = "fst.settings.showBass"
        let saved = UserDefaults.standard.object(forKey: bassKey)
        UserDefaults.standard.set(true, forKey: bassKey)
        defer { UserDefaults.standard.set(saved, forKey: bassKey) }
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let nav = UINavigationController(rootViewController: page)
        window.rootViewController = nav
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        func wait(_ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            while !condition() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
            try #require(condition())
        }
        func mounting() -> Bool {
            page.ukPageTools.isEmpty && !descendants(of: UKSongScorePreviewView.self, in: page.view).isEmpty
        }
        try await wait(mounting)
        let reads = await transport.chartReads
        nav.pushViewController(UIViewController(), animated: false)
        nav.popViewController(animated: false)
        try await wait(mounting)
        #expect(await transport.chartReads == reads)

        UserDefaults.standard.set(false, forKey: bassKey)
        NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        try await wait { !page.ukPageTools.isEmpty }
        let cards = descendants(of: UKSongScorePreviewView.self, in: page.view)
        #expect(!cards.contains { $0.accessibilityIdentifier == "fst.song-detail.card.Solo_Bass" })
        #expect(cards.count == SongDetailPlan.previewInstruments(song, visible: UKSettings.visibleInstruments()).count)
        #expect(descendants(of: UKSongBandPreviewView.self, in: page.view).count == BandType.allCases.count)
        let list = try #require(descendants(of: UIScrollView.self, in: page.view).first { $0.accessibilityIdentifier == "fst.song-detail.scroll" })
        #expect(list.isUserInteractionEnabled && !list.accessibilityElementsHidden && list.alpha == 1)
    }

    @Test("Song Detail retains score controls across compatible widths and restores the season at its real breakpoint")
    func songDetailPreviewOnlyRebuildsForChangedColumns() async throws {
        let song = try songsReuseFixture(id: "fixture-width", title: "Width fixture")
        let wire = Data("""
            {"songId":"fixture-width","instrument":"Solo_Guitar","count":1,"totalEntries":1,
             "entries":[{"accountId":"fixture-person","displayName":"Fixture Person","score":123456,"rank":1,"season":4}]}
            """.utf8)
        let response = try JSONDecoder().decode(LeaderboardResponse.self, from: wire)
        let payload = LeaderboardPayload(page: 1, leaderboard: response, publicationId: 1, observedPublicationId: 1, isStale: false)
        let context = UKContext(session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }))
        let card = UKSongScorePreviewView(song: song, instrument: .lead, context: context, preloaded: .loaded(payload))
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 650, height: 600))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.addSubview(card)
        let proposedWidth = card.widthAnchor.constraint(equalToConstant: 370)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: host.view.leadingAnchor), card.topAnchor.constraint(equalTo: host.view.topAnchor),
            proposedWidth,
        ])
        func at(_ width: CGFloat) async throws -> UKSongLeaderboardEntryRowView {
            proposedWidth.constant = width
            host.view.layoutIfNeeded()
            card.layoutIfNeeded()
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
            host.view.layoutIfNeeded()
            #expect(abs(card.bounds.width - width) < 0.1)
            return try #require(descendants(of: UKSongLeaderboardEntryRowView.self, in: card).first)
        }
        let initial = try await at(370)
        let narrow = try await at(519)
        #expect(narrow === initial)
        #expect(descendants(of: UKSeasonPillView.self, in: narrow).isEmpty)
        let wide = try await at(520)
        #expect(wide !== narrow)
        #expect(descendants(of: UKSeasonPillView.self, in: wide).count == 1)
        #expect(wide.accessibilityLabel?.contains("Fixture Person") == true)
        let wider = try await at(580)
        #expect(wider === wide)
        let compactAgain = try await at(402)
        #expect(descendants(of: UKSeasonPillView.self, in: compactAgain).isEmpty)
    }

    @Test("The score chart keeps all three legend keys readable as the text size changes")
    func scoreChartLegendReflowsWithDynamicType() throws {
        let rows = [
            historyReuseEntry(score: 100, accuracy: 980_000, fullCombo: false, season: nil, changedAt: "2026-01-01"),
            historyReuseEntry(score: 120, accuracy: 1_000_000, fullCombo: true, season: nil, changedAt: "2026-01-02"),
        ]
        let chart = UKScoreHistoryChartView(rows: rows, instrument: .lead, chartWidth: 342, reservesPager: false, currentSeason: nil)
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.addSubview(chart)
        NSLayoutConstraint.activate([
            chart.topAnchor.constraint(equalTo: host.view.topAnchor), chart.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            chart.widthAnchor.constraint(equalToConstant: 342),
        ])
        let titles = ["Accuracy", "Accuracy (FC)", "Score"]
        func frames(_ size: UIContentSizeCategory) throws -> [CGRect] {
            host.traitOverrides.preferredContentSizeCategory = size
            host.updateTraitsIfNeeded()
            host.view.layoutIfNeeded()
            return try titles.map { title in
                let label = try #require(descendants(of: UKLabel.self, in: chart).first { $0.text == title })
                let frame = label.convert(label.bounds, to: chart)
                #expect(frame.width > 0 && frame.minX >= -0.5 && frame.maxX <= chart.bounds.width + 0.5, "\(title), \(size): \(frame) in \(chart.bounds)")
                let required = label.sizeThatFits(CGSize(width: frame.width, height: .greatestFiniteMagnitude))
                #expect(frame.height >= required.height - 0.5)
                return frame
            }
        }
        let regular = try frames(.large)
        #expect(abs(regular[0].midY - regular[2].midY) < 1)
        let accessible = try frames(.accessibilityExtraExtraExtraLarge)
        #expect(accessible[0].maxY <= accessible[1].minY && accessible[1].maxY <= accessible[2].minY)
        let restored = try frames(.large)
        #expect(abs(restored[0].midY - restored[2].midY) < 1)
    }

    @Test("Pinned metadata borrows the cover's width without painting over it in either reading direction")
    func pinnedMetadataFitsBelowArtwork() throws {
        let song = try songsReuseFixture(id: "fixture-caption", title: "Short")
        let caption = "Fixture Artist and Ensemble · 2026"
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        for direction in [UISemanticContentAttribute.forceLeftToRight, .forceRightToLeft] {
            let bar = UKSongBarTitleView(song: song, session: session, caption: caption)
            let host = UIViewController()
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
            window.semanticContentAttribute = direction
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            host.view.addSubview(bar)
            let label = try #require(descendants(of: UKLabel.self, in: bar).first { $0.text == caption })
            let art = try #require(descendants(of: UKArtworkTileView.self, in: bar).first)
            NSLayoutConstraint.activate([
                bar.widthAnchor.constraint(equalToConstant: ceil(label.intrinsicContentSize.width) + 2),
                bar.leadingAnchor.constraint(equalTo: host.view.leadingAnchor), bar.centerYAnchor.constraint(equalTo: host.view.centerYAnchor),
            ])
            host.view.layoutIfNeeded()
            bar.setNeedsLayout()
            bar.layoutIfNeeded()
            let text = label.convert(label.bounds, to: bar)
            let cover = art.convert(art.bounds, to: bar)
            #expect(text.width >= label.intrinsicContentSize.width - 0.5)
            #expect(text.height >= label.intrinsicContentSize.height - 0.5)
            #expect(cover.maxY <= text.minY + 0.5, "\(cover) overlaps \(text)")
            #expect(bar.largeContentTitle == "Short, \(caption)")
        }
    }

    @Test("An offscreen compact score scrolls to the score, not its surrounding block")
    func compactScoreBlockKeepsIndividualLanding() throws {
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 330))
        window.rootViewController = host
        let board = UKBoardView(gateKey: 0, isLoading: false, spinnerLabel: "Scores", spinnerIdentifier: nil,
                                retainsFrame: true, shell: nil)
        host.view.ukPin(board)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        var createdRows = 0
        let rows = (0..<25).map { index in
            ("row\(index)", UKLeaderboardRow(kind: .song, make: {
                createdRows += 1
                let label = UKLabel(style: .body)
                label.heightAnchor.constraint(equalToConstant: 48).isActive = true
                return label
            }, apply: { view in
                (view as? UKLabel)?.text = "Rank \(index + 1)"
            }, onTap: {}))
        }
        board.setContent(headViews: [], rowItems: rows)
        let list = board.collectionView
        list.layoutIfNeeded()
        #expect(list.numberOfItems(inSection: 1) == 7)
        let before = try #require(board.rowFrame("row15"))
        #expect(before.minY > list.bounds.maxY)
        board.scrollToRow("row15", animated: false)
        list.layoutIfNeeded()
        let after = try #require(board.rowFrame("row15"))
        let inset = list.adjustedContentInset
        let center = list.bounds.midY + (inset.top - inset.bottom) / 2
        #expect(abs(after.midY - center) <= 1)
        let beforeCapture = createdRows
        let anchor = try #require(board.ukScrollReflowPosition(in: list))
        #expect(anchor.anchor.identifier != "row:row0")
        #expect(createdRows == beforeCapture, "Capturing a mounted row must not fit offscreen score blocks")

        board.scrollToRow("row24", animated: false, position: .bottom)
        let last = try #require(list.cellForItem(at: IndexPath(item: 6, section: 1)))
        let visible = descendants(of: UKCardRowControl.self, in: last).filter { !$0.isHidden }
        #expect(visible.count == 1)
        #expect(visible.first.flatMap { descendants(of: UKLabel.self, in: $0).first?.text } == "Rank 25")
        board.setColumns(2)
        #expect(list.numberOfItems(inSection: 1) == rows.count)
        board.setColumns(1)
        #expect(list.numberOfItems(inSection: 1) == 7)
        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        host.updateTraitsIfNeeded()
        board.reconfigureRows()
        list.layoutIfNeeded()
        #expect(list.numberOfItems(inSection: 1) == rows.count)
    }

    @Test("A moved Suggestions card stays in its current cell and refits for width and text size")
    func suggestionsCardFitsItsCurrentHost() throws {
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let previous = UKSuggestionCell()
        let current = UKSuggestionCell()
        host.view.addSubview(previous)
        host.view.addSubview(current)
        let song = try songsReuseFixture(id: "fixture-suggestion-fit", title: "Test song")
        let category = SuggestionCategory(
            key: "unplayed", title: "Unplayed songs", description: String(repeating: "A measured category description. ", count: 6),
            type: .unplayed, instrument: nil, songs: [SuggestionSongItem(song: song)]
        )
        let card = UKSuggestionCardView(category: category, session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }))
        previous.show(card)
        current.show(card)
        previous.prepareForReuse()
        #expect(card.superview === current.contentView)
        func height(at width: CGFloat) -> CGFloat {
            let proposed = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
            proposed.size = CGSize(width: width, height: 1)
            return current.preferredLayoutAttributesFitting(proposed).size.height
        }
        let wide = height(at: 385)
        let narrow = height(at: 220)
        #expect(narrow > wide)
        #expect(height(at: 385) == wide)
        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        host.view.layoutIfNeeded()
        #expect(height(at: 385) > wide)
    }

    @Test("Player Bands rebinds member names, count and destination without keeping the old band")
    func playerBandReuseUpdatesValuesAndNavigation() throws {
        func entry(_ id: String, count: Int, firstInstrument: Instrument) -> PlayerBandEntry {
            let members = [firstInstrument, .bass].enumerated().map { index, instrument in
                BandMember(accountId: "\(id)-\(index)", displayName: "\(id) \(index)", instruments: [instrument.rawValue],
                           score: nil, accuracy: nil, isFullCombo: nil, stars: nil, difficulty: nil, season: nil)
            }
            return PlayerBandEntry(bandId: id, teamKey: "team-\(id)", bandType: "Band_Duets", appearanceCount: count, members: members)
        }
        let cell = UKPlayerBandCell()
        var oldActionCalled = false
        let first = entry("first", count: 2, firstInstrument: .lead)
        cell.configure(entry: first) { _ in oldActionCalled = true }
        let row = try #require(descendants(of: UKPlayerBandRowView.self, in: cell).first)
        let tree = viewTreeIdentifiers(row)

        var opened: AnyHashable?
        let second = entry("second", count: 9, firstInstrument: .lead)
        var expected: AnyHashable?
        let fresh = UKPlayerBandRowView(entry: second, grouped: false) { expected = AnyHashable($0) }
        fresh.sendActions(for: .touchUpInside)
        let expectedRoute = try #require(expected)
        cell.prepareForReuse()
        cell.configure(entry: second) { opened = AnyHashable($0) }
        #expect(descendants(of: UKPlayerBandRowView.self, in: cell).first === row)
        #expect(viewTreeIdentifiers(row) == tree)
        #expect(row.accessibilityIdentifier == "fst.player-bands.row.second")
        #expect(row.accessibilityLabel == "second 0 + second 1, 9 songs together")
        #expect(descendants(of: UKRowLabel.self, in: row).contains { $0.text == "second 0" })
        #expect(descendants(of: UKLabel.self, in: row).contains { $0.text == "9 songs together" })
        row.sendActions(for: .touchUpInside)
        #expect(!oldActionCalled && opened == expectedRoute)

        let changed = entry("third", count: 3, firstInstrument: .drums)
        let extra = BandMember(accountId: "third-2", displayName: "Third Member", instruments: [Instrument.vocals.rawValue],
                               score: nil, accuracy: nil, isFullCombo: nil, stars: nil, difficulty: nil, season: nil)
        let trio = PlayerBandEntry(bandId: "third", teamKey: "trio", bandType: "Band_Trios", appearanceCount: 3,
                                   members: changed.members + [extra])
        let freshTrio = UKPlayerBandRowView(entry: trio, grouped: false) { expected = AnyHashable($0) }
        freshTrio.sendActions(for: .touchUpInside)
        let trioRoute = try #require(expected)
        #expect(trioRoute != expectedRoute)
        cell.configure(entry: trio) { opened = AnyHashable($0) }
        #expect(descendants(of: UKPlayerBandRowView.self, in: cell).first === row)
        func icons(nextTo member: String) throws -> [Instrument] {
            let name = try #require(descendants(of: UKRowLabel.self, in: row).first { $0.text == member })
            let line = try #require(name.superview as? UIStackView)
            let icons = try #require(line.arrangedSubviews.last as? UIStackView)
            return icons.arrangedSubviews.compactMap { ($0 as? UKInstrumentIconView)?.instrument }
        }
        #expect(try icons(nextTo: "third 0") == [.drums])
        #expect(try icons(nextTo: "third 1") == [.bass])
        #expect(try icons(nextTo: "Third Member") == [.vocals])
        #expect(row.accessibilityLabel == PlayerBandRow.spokenLabel(trio))
        row.sendActions(for: .touchUpInside)
        #expect(opened == trioRoute)
        cell.configure(entry: second) { _ in }
        #expect(try icons(nextTo: "second 0") == [.lead])
        #expect(try icons(nextTo: "second 1") == [.bass])
        #expect(!descendants(of: UKRowLabel.self, in: row).contains { $0.text == "Third Member" })

        cell.configure([first, trio], spacing: 8) { opened = AnyHashable($0) }
        let attrs = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
        attrs.size = CGSize(width: 350, height: 1)
        cell.bounds.size = cell.preferredLayoutAttributesFitting(attrs).size
        cell.layoutIfNeeded()
        let last = try #require(cell.cards.last)
        #expect(cell.cards.count == 2 && cell.cards[0] === row)
        #expect(last.frame.minY == row.frame.maxY + 8)
        #expect(last.frame.maxY == cell.bounds.height)
        #expect(last.accessibilityLabel == PlayerBandRow.spokenLabel(trio))
        last.sendActions(for: .touchUpInside)
        #expect(opened == trioRoute)
        cell.configure([second], spacing: 8) { opened = AnyHashable($0) }
        #expect(cell.cards.count == 1 && last.superview == nil)
        row.sendActions(for: .touchUpInside)
        #expect(opened == expectedRoute)
    }

    @Test("Song band cards rebind compatible contents without rebuilding and keep AX values current")
    func songBandCardReuseKeepsHierarchyValuesAndAction() throws {
        let child = UIViewController()
        child.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 600))
        window.rootViewController = child
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let card = UKSongBandCardView()
        child.view.addSubview(card)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: child.view.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: child.view.trailingAnchor, constant: -16),
            card.topAnchor.constraint(equalTo: child.view.topAnchor, constant: 16),
        ])
        let first = songBandEntry(
            id: "first", names: ["First Member", "Second Member"],
            instruments: [[.lead], [.bass, .drums]], rank: 1, score: 123_456,
            accuracy: 980_000, fullCombo: false, stars: 3
        )
        let preview = UKSongBandRowView(entry: first, highlighted: false)
        var previewTapped = false
        preview.onTap = { previewTapped = true }
        preview.sendActions(for: .touchUpInside)
        #expect(previewTapped)
        #expect(descendants(of: UKSongBandCardContentsView.self, in: preview).count == 1)
        #expect(preview.accessibilityLabel == SongBandPreviewText.spokenLabel(first, selected: false))
        #expect(preview.accessibilityHint == "Opens band")

        card.apply(UKSongBandCardView.Model(
            entry: first, highlighted: false, identifier: "fst.test.band.first",
            route: SongBandRowNavigation.bandRoute(first), footerLayout: .inline
        ))
        child.view.layoutIfNeeded()
        let contents = try #require(descendants(of: UKSongBandCardContentsView.self, in: card).first)
        let footer = try #require(descendants(of: UKSongBandScoreFooterView.self, in: card).first)
        let names = descendants(of: UKLeaderboardNameView.self, in: card)
        let stars = try #require(descendants(of: UKStarRatingView.self, in: card).first)
        let accuracy = try #require(descendants(of: UKAccuracyBadgeView.self, in: card).first)
        let tree = viewTreeIdentifiers(card)
        let song = try songsReuseFixture(id: "fixture-jump", title: "Fixture Jump")
        let second = songBandEntry(
            id: "second", names: ["Replacement One", "Replacement Two"],
            instruments: [[.lead], [.bass, .drums]], rank: 12, score: 654_321,
            accuracy: 990_000, fullCombo: true, stars: 3
        )
        let jump = SongBandRowNavigation.previewRoute(
            for: second, song: song, bandType: .duets, isAppended: true
        )
        card.apply(UKSongBandCardView.Model(
            entry: second, highlighted: true, identifier: "fst.test.band.second",
            route: jump, footerLayout: .inline
        ))
        child.view.layoutIfNeeded()

        #expect(descendants(of: UKSongBandCardContentsView.self, in: card).first === contents)
        #expect(descendants(of: UKSongBandScoreFooterView.self, in: card).first === footer)
        #expect(Set(descendants(of: UKLeaderboardNameView.self, in: card).map(ObjectIdentifier.init)) == Set(names.map(ObjectIdentifier.init)))
        #expect(descendants(of: UKStarRatingView.self, in: card).first === stars)
        #expect(descendants(of: UKAccuracyBadgeView.self, in: card).first === accuracy)
        #expect(viewTreeIdentifiers(card) == tree)
        #expect(card.accessibilityIdentifier == "fst.test.band.second")
        #expect(card.accessibilityLabel == SongBandPreviewText.spokenLabel(second, selected: true))
        #expect(card.accessibilityHint == "Jumps to your band's position in the full leaderboard")
        #expect(card.accessibilityTraits.contains(.button))
        #expect(descendants(of: UKLabel.self, in: card).contains { $0.text == "#12" })
        #expect(descendants(of: UKLabel.self, in: card).contains { $0.text == "654,321" })
        #expect(descendants(of: UKRowLabel.self, in: card).contains {
            $0.text == "Replacement One" && $0.accessibilityLabel == "Replacement One"
        })
        #expect(accuracy.accessibilityLabel == "99%" && accuracy.isAccessibilityElement == false)

        let iconRows = descendants(of: UKInstrumentIconRow.self, in: card)
        let firstSlots = try iconRows.map { try #require($0.arrangedSubviews.first as? UKInstrumentIconView) }
        let third = songBandEntry(
            id: "third", names: ["Gold One", "Gold Two"],
            instruments: [[.drums], [.vocals]], rank: 20, score: 765_432,
            accuracy: 1_000_000, fullCombo: true, stars: 6
        )
        card.apply(UKSongBandCardView.Model(
            entry: third, highlighted: false, identifier: "fst.test.band.third",
            route: SongBandRowNavigation.bandRoute(third), footerLayout: .inline
        ))
        child.view.layoutIfNeeded()
        #expect(descendants(of: UKLeaderboardNameView.self, in: card).map(ObjectIdentifier.init) == names.map(ObjectIdentifier.init))
        #expect(descendants(of: UKInstrumentIconRow.self, in: card).map(ObjectIdentifier.init) == iconRows.map(ObjectIdentifier.init))
        for (row, slot) in zip(iconRows, firstSlots) {
            #expect(row.arrangedSubviews.count == 1 && row.arrangedSubviews.first === slot)
            #expect(slot.image === UKInstrumentIconView.image(for: slot.instrument))
            #expect(slot.accessibilityLabel == slot.instrument.label && !slot.isAccessibilityElement)
        }
        #expect(descendants(of: UKLeaderboardNameView.self, in: card).allSatisfy {
            $0.accessibilityLabel?.contains("Replacement") != true
        })
        #expect(descendants(of: UKInstrumentIconView.self, in: card).map(\.instrument).contains(.drums))
        #expect(descendants(of: UKInstrumentIconView.self, in: card).map(\.instrument).contains(.vocals))
        #expect(descendants(of: UKStarRatingView.self, in: card).first?.accessibilityLabel == "5 gold stars")
        #expect(card.accessibilityLabel == SongBandPreviewText.spokenLabel(third, selected: false))
        #expect(card.accessibilityHint == "Opens band")

        let standardHeight = card.bounds.height
        child.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        child.updateTraitsIfNeeded()
        card.apply(UKSongBandCardView.Model(
            entry: third, highlighted: false, identifier: "fst.test.band.third",
            route: SongBandRowNavigation.bandRoute(third),
            footerLayout: .accessibility
        ))
        child.view.setNeedsLayout()
        child.view.layoutIfNeeded()
        #expect(try #require(descendants(of: UKSongBandScoreFooterView.self, in: card).first).axis == .vertical)
        let wrappingNames = descendants(of: UKLabel.self, in: card).filter {
            ["Gold One", "Gold Two"].contains($0.text ?? "")
        }
        #expect(wrappingNames.count == 2)
        #expect(wrappingNames.allSatisfy { $0.numberOfLines == 0 })
        #expect(card.bounds.height > standardHeight)
        #expect(card.accessibilityLabel == SongBandPreviewText.spokenLabel(third, selected: false))
    }

    @Test("Leaderboards waits for card results behind its accessible loading indicator")
    func leaderboardInitialLayoutDefersCoveredCards() async throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let page = UKLeaderboardsViewController(context: UKContext(session: session))
        page.loadViewIfNeeded()
        page.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        page.view.layoutIfNeeded()
        func views() -> [UIView] { descendants(of: UIView.self, in: page.view) }
        let loading = try #require(views().first { $0.accessibilityIdentifier == "fst.leaderboards.loading" })
        #expect(loading.accessibilityLabel == "Loading Leaderboards")
        #expect(!views().contains { $0.accessibilityIdentifier?.hasPrefix("fst.leaderboards.band-card.") == true })

        let bandID = "fst.leaderboards.band-card.Band_Duets"
        let deadline = ContinuousClock.now + .seconds(3)
        while !views().contains(where: { $0.accessibilityIdentifier == bandID }), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(views().contains { $0.accessibilityIdentifier == bandID })
    }

    @Test("Quick Links keeps its menu while the active section and spoken selection change")
    func quickLinksMenuSurvivesSelectionChanges() async throws {
        let sections = [
            QuickLinkSection(id: "first", title: "First"),
            QuickLinkSection(id: "second", title: "Second", spokenTitle: "Second section"),
        ]
        let controller = QuickLinksController()
        let binding = UKQuickLinks(controller: controller, title: "Sections", sections: sections)
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        binding.attach(to: scroll, rect: { _ in .zero })
        #expect(controller.activeID == "first")
        let item = try #require(binding.tool?.item)
        let menu = try #require(item.menu)
        controller.jump(to: "second")
        let deadline = ContinuousClock.now + .seconds(2)
        while item.accessibilityValue != "Second", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(item.accessibilityValue == "Second")
        #expect(item.menu === menu)
        let actions = binding.menuActions()
        #expect(actions.map(\.accessibilityIdentifier) == ["fst.quick-links.item.first", "fst.quick-links.item.second"])
        #expect(actions.map(\.title) == ["First", "Second section"])
        #expect(actions.map(\.state) == [.off, .on])
        controller.configure(title: "Sections", explicit: sections.reversed())
        #expect(binding.menuActions().map(\.title) == ["Second section", "First"])
        #expect(binding.tool?.sheet?.choices().first?.isSelected == true)
    }

    @Test("Notification rows reuse equal chips and replace changed groups or text sizes")
    func notificationFlagsTrackRenderedContent() throws {
        func notification(_ id: String, flags: [NotificationFlagKind], groups: [NotificationFlagGroup] = []) -> AppNotification {
            AppNotification(id: id, eventId: 1, eventKind: "fixture", detectedAt: nil, title: id, message: "",
                            messageParts: [], flags: flags, flagGroups: groups, accessibilityLabel: id,
                            media: .soloInstrument(.lead), songId: nil, instrument: nil, destination: nil)
        }
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        let view = UKNotificationFlagsView()
        host.view.addSubview(view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        view.availableWidth = 160
        view.configure(
            notification: notification("first", flags: [.rankUp]),
            traits: host.traitCollection
        )
        let first = try #require(view.arrangedSubviews.first)
        view.configure(
            notification: notification("different-event", flags: [.rankUp]),
            traits: host.traitCollection
        )
        #expect(view.arrangedSubviews.first === first)

        let group = NotificationFlagGroup(instrument: .bass, label: "Bass", flags: [.fullCombo])
        let grouped = notification("grouped", flags: [.rankUp], groups: [group])
        view.configure(notification: grouped, traits: host.traitCollection)
        let line = try #require(view.arrangedSubviews.first)
        #expect(line !== first)
        #expect(descendants(of: UKInstrumentIconView.self, in: line).map(\.instrument) == [.bass])
        #expect(descendants(of: UKLabel.self, in: line).map(\.text) == ["Full Combo"])
        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        host.updateTraitsIfNeeded()
        view.updateTraitsIfNeeded()
        view.configure(notification: grouped, traits: host.traitCollection)
        #expect(view.arrangedSubviews.first !== line)
        view.configure(
            notification: notification("empty", flags: []),
            traits: host.traitCollection
        )
        #expect(view.isHidden && view.arrangedSubviews.isEmpty)
    }

    @Test("Notification identity dequeue returns a row to the same prepared cell")
    func notificationIdentityReuseReturnsTheSameCell() throws {
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 600))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: 402, height: 72)
        layout.minimumLineSpacing = 0
        let collection = UICollectionView(frame: host.view.bounds, collectionViewLayout: layout)
        host.view.addSubview(collection)
        var pool = UKIdentityReusePool<String>(
            identifierPrefix: "UKNotificationCell", capacity: 60
        )
        pool.allIdentifiers.forEach {
            collection.register(UKNotificationCell.self, forCellWithReuseIdentifier: $0)
        }
        let ids = (0..<pool.capacity).map { "row-\($0)" }
        ids.forEach { _ = pool.identifier(for: $0) }
        let dataSource = UICollectionViewDiffableDataSource<Int, String>(
            collectionView: collection
        ) { collection, indexPath, id in
            collection.dequeueReusableCell(
                withReuseIdentifier: pool.identifier(for: id),
                for: indexPath
            )
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(ids)
        dataSource.apply(snapshot, animatingDifferences: false)
        collection.layoutIfNeeded()
        let initial = try #require(collection.cellForItem(at: IndexPath(item: 0, section: 0)))

        collection.setContentOffset(
            CGPoint(x: 0, y: collection.contentSize.height - collection.bounds.height),
            animated: false
        )
        collection.layoutIfNeeded()
        #expect(collection.cellForItem(at: IndexPath(item: 0, section: 0)) == nil)
        collection.setContentOffset(.zero, animated: false)
        collection.layoutIfNeeded()
        let returned = try #require(collection.cellForItem(at: IndexPath(item: 0, section: 0)))
        #expect(returned === initial)
        #expect(dataSource.indexPath(for: ids[0]) == IndexPath(item: 0, section: 0))
    }

    @Test("Notification row no-op rebinding preserves layout and refreshes unread state and Dynamic Type")
    func notificationRowRebindsOnlyForRenderedChanges() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let cell = UKNotificationCell(frame: CGRect(x: 0, y: 0, width: 402, height: 1))
        host.view.addSubview(cell)
        let notification = notificationReuseFixture(
            id: "same-row",
            title: "A notification with enough title text to truncate at standard size",
            kind: .grid,
            previous: false
        )
        var oldAction = false
        var newAction = false
        var unreadAction = false
        var traitAction = false
        cell.configure(notification: notification, isUnread: true, session: session) { oldAction = true }
        let standardHeight = fitNotificationCell(cell, width: 402)
        let proxy = try #require(descendants(of: UKRowAccessibilityView.self, in: cell).first)
        let rail = try #require(cell.debugRailContent)
        let standardLabel = proxy.accessibilityLabel
        let standardFrame = proxy.frame

        cell.prepareForReuse()
        cell.configure(notification: notification, isUnread: true, session: session) { newAction = true }
        #expect(cell.debugFullConfigureCount == 1)
        #expect(cell.debugRailReplacementCount == 1)
        #expect(cell.debugRailContent === rail)
        #expect(fitNotificationCell(cell, width: 402) == standardHeight)
        #expect(proxy.accessibilityLabel == standardLabel)
        #expect(proxy.frame == standardFrame)
        #expect(proxy.accessibilityIdentifier == "fst.notifications.row.same-row")
        #expect(proxy.accessibilityTraits.contains(.button) && proxy.isAccessibilityElement)
        #expect(cell.accessibilityElements?.count == 1)
        #expect(proxy.accessibilityActivate())
        #expect(!oldAction && newAction)

        cell.configure(notification: notification, isUnread: false, session: session) { unreadAction = true }
        #expect(cell.debugFullConfigureCount == 2)
        #expect(cell.debugRailReplacementCount == 1)
        #expect(cell.debugUnreadDotIsHidden)
        #expect(cell.debugRailContent === rail)
        newAction = false
        #expect(proxy.accessibilityActivate())
        #expect(unreadAction && !newAction)

        unreadAction = false
        cell.configure(notification: notification, isUnread: false, session: session) { traitAction = true }
        #expect(cell.debugFullConfigureCount == 2)
        #expect(cell.debugRailReplacementCount == 1)
        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        host.updateTraitsIfNeeded()
        cell.updateTraitsIfNeeded()
        #expect(cell.debugFullConfigureCount == 3)
        let accessibilityHeight = fitNotificationCell(cell, width: 402)
        #expect(cell.debugRailReplacementCount == 1)
        #expect(accessibilityHeight > standardHeight)
        #expect(cell.traitCollection.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge)
        #expect(cell.debugUnreadDotIsHidden)
        #expect(proxy.accessibilityActivate())
        #expect(traitAction && !unreadAction)

        cell.configure(notification: notification, isUnread: false, session: session) { traitAction = true }
        #expect(cell.debugFullConfigureCount == 3)
    }

    @Test("Notification fitting always follows P4's direct super measurement")
    func notificationFittingDoesNotCacheHeight() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let cell = UKNotificationCell(frame: CGRect(x: 0, y: 0, width: 402, height: 1))
        cell.configure(
            notification: notificationReuseFixture(
                id: "fitting-p4", title: "P4 Fitting", kind: .grid, previous: false
            ),
            isUnread: true,
            session: session
        ) {}
        let before = cell.debugSelfSizingFitCount

        let first = fitNotificationCell(cell, width: 402)
        let second = fitNotificationCell(cell, width: 402)

        #expect(first == second)
        #expect(cell.debugSelfSizingFitCount - before == 2)
    }

    @Test("Notification chips stay inside their measured row")
    func notificationChipFramesStayInsideTheirFlow() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        for width in [CGFloat(320), 375, 402, 440, 834] {
            for trailingVisible in [false, true] {
                for safeAreaLeading in [CGFloat(0), 44] {
                    for grouped in [false, true] {
                        for chipCount in 1...8 {
                            let host = UIViewController()
                            host.additionalSafeAreaInsets.left = safeAreaLeading
                            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: max(402, width), height: 1200))
                            window.rootViewController = host
                            window.makeKeyAndVisible()
                            let cell = UKNotificationCell(
                                frame: CGRect(x: 0, y: 0, width: width, height: 1)
                            )
                            host.view.addSubview(cell)
                            host.updateTraitsIfNeeded()
                            cell.configure(
                                notification: notificationChipFixture(
                                    chipCount: chipCount, grouped: grouped
                                ),
                                isUnread: trailingVisible,
                                session: session
                            ) {}
                            fitNotificationCell(cell, width: width)
                            let textColumn = cell.debugTextColumn
                            let expected = UKNotificationCell.textColumnWidth(
                                cellWidth: width,
                                safeAreaInsets: cell.contentView.safeAreaInsets,
                                trailingVisible: trailingVisible
                            )
                            #expect(abs(expected - textColumn.bounds.width) <= 0.5)
                            for flow in descendants(
                                of: UKNotificationFlagsView.self, in: cell
                            ).flatMap(\.debugFlows) {
                                let frames = flow.debugChipFrames
                                #expect(!frames.isEmpty)
                                for frame in frames {
                                    #expect(frame.minX >= -0.5)
                                    #expect(frame.minY >= -0.5)
                                    #expect(frame.maxX <= flow.bounds.width + 0.5)
                                    #expect(
                                        frame.maxY <= flow.bounds.height + 0.5,
                                        "width=\(width) safe=\(safeAreaLeading) trailing=\(trailingVisible) grouped=\(grouped) chips=\(chipCount) flow=\(flow.bounds.size) available=\(flow.availableWidth) intrinsic=\(flow.intrinsicContentSize)"
                                    )
                                }
                                for (index, frame) in frames.enumerated() {
                                    for other in frames.dropFirst(index + 1) {
                                        #expect(!frame.intersects(other))
                                    }
                                }
                            }
                            let textFrame = textColumn.convert(textColumn.bounds, to: cell.contentView)
                            #expect(textFrame.maxY <= cell.contentView.bounds.maxY - 21 + 0.5)
                            cell.removeFromSuperview()
                            window.isHidden = true
                        }
                    }
                }
            }
        }
    }

    @Test("Notification chips reflow after a width change and a new fit")
    func notificationChipsFollowAWidthChangeWithoutRefit() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let cell = UKNotificationCell(frame: CGRect(x: 0, y: 0, width: 402, height: 1))
        cell.configure(
            notification: notificationChipFixture(chipCount: 8, grouped: false),
            isUnread: true,
            session: session
        ) {}
        let fittedHeight = fitNotificationCell(cell, width: 402)
        let flow = try #require(
            descendants(of: UKNotificationFlagsView.self, in: cell).first?.debugFlows.first
        )
        let wideHeight = flow.intrinsicContentSize.height

        cell.frame.size = CGSize(width: 320, height: fittedHeight)
        cell.bounds.size = cell.frame.size
        cell.setNeedsLayout()
        cell.layoutIfNeeded()

        #expect(flow.intrinsicContentSize.height > wideHeight)
        // A collection row already assigned this fitted height cannot grow during a width-only
        // layout pass. A real width invalidation asks the cell for a new self-sized height.
        let narrowHeight = fitNotificationCell(cell, width: 320)
        #expect(narrowHeight > fittedHeight)
        for frame in flow.debugChipFrames {
            #expect(frame.minX >= -0.5)
            #expect(frame.minY >= -0.5)
            #expect(frame.maxX <= flow.bounds.width + 0.5)
            #expect(frame.maxY <= flow.bounds.height + 0.5)
        }
    }

    @Test("Notification trailing-column changes refit chip flow")
    func notificationTrailingToggleRefitsChips() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let cell = UKNotificationCell(frame: CGRect(x: 0, y: 0, width: 320, height: 1))
        let notification = notificationChipFixture(chipCount: 6, grouped: false)
        cell.configure(notification: notification, isUnread: true, session: session) {}
        fitNotificationCell(cell, width: 320)

        cell.configure(notification: notification, isUnread: false, session: session) {}
        fitNotificationCell(cell, width: 320)

        let flow = try #require(
            descendants(of: UKNotificationFlagsView.self, in: cell).first?.debugFlows.first
        )
        for frame in flow.debugChipFrames {
            #expect(frame.minX >= -0.5)
            #expect(frame.maxX <= flow.bounds.width + 0.5)
            #expect(frame.maxY <= flow.bounds.height + 0.5)
        }
    }

    @Test("Notification title keeps one line in a short row")
    func notificationTitleKeepsItsLineWhenTheCellIsShort() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let cell = UKNotificationCell(frame: CGRect(x: 0, y: 0, width: 320, height: 1))
        cell.configure(
            notification: notificationChipFixture(chipCount: 6, grouped: false),
            isUnread: true,
            session: session
        ) {}
        let fittedHeight = fitNotificationCell(cell, width: 320)
        let title = try #require(descendants(of: UKRowLabel.self, in: cell).first)

        cell.frame.size.height = fittedHeight - 20
        cell.bounds.size.height = fittedHeight - 20
        cell.setNeedsLayout()
        cell.layoutIfNeeded()

        #expect(title.bounds.height + 0.5 >= title.font.lineHeight)
        #expect(title.contentCompressionResistancePriority(for: .vertical) == .required)
    }

    @Test("Row-label line behavior is idempotent during layout")
    func rowLabelLineBehaviorIsIdempotent() {
        let label = UKRowLabel("A title")
        label.bounds.size = CGSize(width: 200, height: 24)
        label.layoutIfNeeded()
        let writes = label.debugLineBehaviorWriteCount

        label.setNeedsLayout()
        label.layoutIfNeeded()
        label.setNeedsLayout()
        label.layoutIfNeeded()

        #expect(label.debugLineBehaviorWriteCount == writes)
    }

    @Test("A fresh notification row keeps its collection binding after fit")
    func notificationFreshCellIsNotRebuiltAfterFit() throws {
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let cell = UKNotificationCell(frame: CGRect(x: 0, y: 0, width: 402, height: 1))
        cell.configure(
            notification: notificationReuseFixture(
                id: "fresh-traits", title: "Fresh Traits", kind: .grid, previous: false
            ),
            isUnread: true,
            session: session,
            traits: host.traitCollection
        ) {}
        fitNotificationCell(cell, width: 402)
        #expect(cell.debugFullConfigureCount == 1)

        host.view.addSubview(cell)
        host.updateTraitsIfNeeded()
        cell.updateTraitsIfNeeded()
        cell.layoutIfNeeded()

        #expect(cell.debugFullConfigureCount == 1)
    }

    @Test("Notification fast scroll keeps visible rows consistent")
    func notificationFastScrollKeepsRowsConsistent() async throws {
        NotificationSeenStore.reset()
        defer { NotificationSeenStore.reset() }
        let client = try FestivalAPI(
            baseURL: URL(string: "http://localhost")!,
            transport: NotificationFlingTransport()
        )
        let defaults = try #require(
            UserDefaults(suiteName: "fst.tests.notifications-fling.\(UUID().uuidString)")
        )
        defaults.set(
            Data(#"{"accountId":"fixture-fling","displayName":"Fixture Flinger"}"#.utf8),
            forKey: SelectedPlayerIdentity.storageKey
        )
        let session = FestivalSession(factory: { client }, selectionStorage: defaults)
        await session.notificationsCenter.refresh(session: session)
        let host = UKNotificationsViewController(session: session) { _, _ in }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.loadViewIfNeeded()
        let collection = try #require(
            descendants(of: UICollectionView.self, in: host.view).first
        )
        for _ in 0..<200 where collection.visibleCells.isEmpty {
            host.view.layoutIfNeeded()
            await Task.yield()
        }
        #expect(collection.visibleCells.isEmpty == false)
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }

        func verifyVisibleRows() {
            let frames = collection.visibleCells.map(\.frame).sorted { $0.minY < $1.minY }
            for (previous, next) in zip(frames, frames.dropFirst()) {
                #expect(previous.maxY <= next.minY + 0.5)
            }
            for case let cell as UKNotificationCell in collection.visibleCells {
                let title = descendants(of: UKRowLabel.self, in: cell).first
                #expect(title?.text?.isEmpty == false)
                if let title {
                    #expect(title.bounds.height + 0.5 >= title.font.lineHeight)
                }
                for flow in descendants(of: UKNotificationFlagsView.self, in: cell)
                    .flatMap(\.debugFlows) {
                    for (index, frame) in flow.debugChipFrames.enumerated() {
                        #expect(frame.minX >= -0.5)
                        #expect(frame.minY >= -0.5)
                        #expect(frame.maxX <= flow.bounds.width + 0.5)
                        #expect(frame.maxY <= flow.bounds.height + 0.5)
                        for other in flow.debugChipFrames.dropFirst(index + 1) {
                            #expect(!frame.intersects(other))
                        }
                    }
                }
            }
        }

        let forwardStep: CGFloat = 32
        let minimum = -collection.adjustedContentInset.top
        var offset = collection.contentOffset.y
        while offset < collection.contentSize.height - collection.bounds.height {
            offset = min(
                offset + forwardStep,
                collection.contentSize.height - collection.bounds.height
            )
            collection.setContentOffset(
                CGPoint(x: collection.contentOffset.x, y: max(minimum, offset)),
                animated: false
            )
            collection.layoutIfNeeded()
            await Task.yield()
            verifyVisibleRows()
        }
        while offset > minimum {
            offset = max(offset - forwardStep, minimum)
            collection.setContentOffset(
                CGPoint(x: collection.contentOffset.x, y: offset),
                animated: false
            )
            collection.layoutIfNeeded()
            await Task.yield()
            verifyVisibleRows()
        }

        let probe = UIKitLayoutCostProbe.snapshot
        #expect(probe.notificationChipWidthMismatches == 0)
        #expect(probe.notificationContentOverflows == 0)
        #expect(probe.notificationPostFitRebinds == 0)
    }

    @Test("Notification overflow probe ignores pre-fit rows and catches a committed row")
    func notificationOverflowProbeCountsCommittedRows() async throws {
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let cell = UKNotificationCell(frame: CGRect(x: 0, y: 0, width: 320, height: 1))
        host.view.addSubview(cell)
        cell.configure(
            notification: notificationChipFixture(chipCount: 6, grouped: true),
            isUnread: true,
            session: FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        ) {}
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }

        cell.layoutIfNeeded()
        #expect(UIKitLayoutCostProbe.snapshot.notificationContentOverflows == 0)
        _ = fitNotificationCell(cell, width: 320)
        await Task.yield()
        #expect(UIKitLayoutCostProbe.snapshot.notificationContentOverflows == 0)

        let title = try #require(descendants(of: UKRowLabel.self, in: cell).first)
        title.setContentCompressionResistancePriority(.fittingSizeLevel, for: .vertical)
        let blocker = UIView()
        let blockerHeight = cell.debugTextColumn.bounds.height
        blocker.translatesAutoresizingMaskIntoConstraints = false
        blocker.setContentCompressionResistancePriority(.required, for: .vertical)
        cell.debugTextColumn.insertArrangedSubview(blocker, at: 0)
        blocker.heightAnchor.constraint(equalToConstant: blockerHeight).isActive = true
        cell.setNeedsLayout()
        cell.layoutIfNeeded()
        await Task.yield()

        #expect(UIKitLayoutCostProbe.snapshot.notificationContentOverflows > 0)
    }

    @Test("Notification pool collisions match fresh layout, rail, chips and accessibility")
    func notificationReuseCollisionsMatchFreshCells() throws {
        var pool = UKIdentityReusePool<String>(identifierPrefix: "UKNotificationCell", capacity: 60)
        let ids = (0...pool.capacity).map { "collision-\($0)" }
        let identifiers = ids.map { pool.identifier(for: $0) }
        let previousID = ids[pool.capacity - 1]
        let nextID = ids[pool.capacity]
        #expect(identifiers[pool.capacity - 1] == identifiers[pool.capacity])

        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            host.traitOverrides.preferredContentSizeCategory = category
            for direction in [UITraitEnvironmentLayoutDirection.leftToRight, .rightToLeft] {
                host.traitOverrides.layoutDirection = direction
                host.updateTraitsIfNeeded()
                for previousKind in NotificationRailReuseFixture.allCases {
                    for nextKind in NotificationRailReuseFixture.allCases {
                        let previous = notificationReuseFixture(
                            id: previousID, title: "Previous \(previousKind)", kind: previousKind, previous: true
                        )
                        let next = notificationReuseFixture(
                            id: nextID, title: "Next \(nextKind)", kind: nextKind, previous: false
                        )
                        let reused = UKNotificationCell(frame: CGRect(x: 0, y: 0, width: 402, height: 1))
                        let fresh = UKNotificationCell(frame: CGRect(x: 0, y: 0, width: 402, height: 1))
                        host.view.addSubview(reused)
                        host.view.addSubview(fresh)
                        reused.configure(notification: previous, isUnread: true, session: session) {}
                        reused.prepareForReuse()
                        reused.configure(notification: next, isUnread: false, session: session) {}
                        fresh.configure(notification: next, isUnread: false, session: session) {}
                        #expect(reused.debugFullConfigureCount == 2)
                        #expect(reused.debugRailReplacementCount == 2)
                        #expect(fitNotificationCell(reused, width: 402)
                            == fitNotificationCell(fresh, width: 402))

                        let reusedProxy = try #require(
                            descendants(of: UKRowAccessibilityView.self, in: reused).first
                        )
                        let freshProxy = try #require(
                            descendants(of: UKRowAccessibilityView.self, in: fresh).first
                        )
                        #expect(reusedProxy.accessibilityIdentifier == freshProxy.accessibilityIdentifier)
                        #expect(reusedProxy.accessibilityIdentifier == "fst.notifications.row.\(nextID)")
                        #expect(reusedProxy.accessibilityLabel == freshProxy.accessibilityLabel)
                        #expect(reusedProxy.accessibilityLabel == NotificationRow.accessibilityLabel(next))
                        #expect(reusedProxy.accessibilityTraits == freshProxy.accessibilityTraits)
                        #expect(reusedProxy.frame == freshProxy.frame)
                        #expect(reusedProxy.isAccessibilityElement && freshProxy.isAccessibilityElement)

                        let reusedRail = try #require(reused.debugRailContent)
                        let freshRail = try #require(fresh.debugRailContent)
                        let reusedIcons = notificationRailInstruments(reusedRail, in: reused)
                        let freshIcons = notificationRailInstruments(freshRail, in: fresh)
                        #expect(reusedIcons == freshIcons)
                        let expectedIcons: [Instrument] = {
                            switch nextKind {
                            case .solo: [.drums]
                            case .song: []
                            case .grid: [.lead, .bass]
                            }
                        }()
                        #expect(Set(reusedIcons) == Set(expectedIcons) && reusedIcons.count == expectedIcons.count)
                        #expect(descendants(of: UKArtworkTileView.self, in: reusedRail).count
                            == descendants(of: UKArtworkTileView.self, in: freshRail).count)

                        let reusedChips = notificationChipLayout(in: reused, relativeTo: reused)
                        let freshChips = notificationChipLayout(in: fresh, relativeTo: fresh)
                        #expect(reusedChips.map(\.text) == freshChips.map(\.text))
                        #expect(reusedChips.map(\.frame) == freshChips.map(\.frame))
                        #expect(Set(reusedChips.map(\.text)).count == reusedChips.count)
                        #expect(!reusedChips.isEmpty)
                        #expect(reused.debugUnreadDotIsHidden && fresh.debugUnreadDotIsHidden)
                        reused.removeFromSuperview()
                        fresh.removeFromSuperview()
                    }
                }
            }
        }
    }

    @Test("Songs overflow uses a static truncating row label and wraps at AX5")
    func songsOverflowUsesStaticRowLabels() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let title = String(repeating: "A deliberately overflowing synthetic song title ", count: 5)
        let song = try songsReuseFixture(id: "fixture-row-label", title: title)
        var input = UKSongRowInput(song: song, session: session)
        input.allowsArtwork = false
        let row = UKSongRowView(frame: CGRect(x: 0, y: 0, width: 280, height: 180))
        let large = UITraitCollection { mutable in
            mutable.preferredContentSizeCategory = .large
            mutable.displayScale = 3
        }

        row.configure(input, width: 280, traits: large)
        row.setNeedsLayout()
        row.layoutIfNeeded()

        #expect(descendants(of: UKMarqueeLabel.self, in: row).isEmpty)
        #expect(!hasRunningAnimation(in: row))
        let labels = row.debugInfoLabels
        #expect(labels.count == 2)
        for (label, expected) in zip(labels, [title, input.presentation.subtitle]) {
            #expect(label.numberOfLines == 1)
            #expect(label.lineBreakMode == .byTruncatingTail)
            #expect(label.allowsDefaultTighteningForTruncation)
            #expect(!label.adjustsFontSizeToFitWidth)
            #expect(label.accessibilityLabel == expected)
        }

        let ax5 = UITraitCollection { mutable in
            mutable.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            mutable.displayScale = 3
        }
        row.configure(input, width: 280, traits: ax5)
        row.setNeedsLayout()
        row.layoutIfNeeded()

        #expect(row.debugInfoLabels.allSatisfy { $0.numberOfLines == 0 })
        #expect(row.debugInfoLabels.allSatisfy { $0.lineBreakMode == .byWordWrapping })
        #expect(row.debugInfoLabels.allSatisfy { $0.bounds.height > $0.font.lineHeight })
    }

    @Test("Rankings overflow uses a static truncating name and keeps the full announcement")
    func rankingOverflowUsesStaticRowLabel() {
        let name = String(repeating: "A very long synthetic player name ", count: 5)
        let row = UKRankingRowView(frame: CGRect(x: 0, y: 0, width: 220, height: 56))
        var model = rankingModel(columns: rankingColumns(rating: "9,999"))
        model.name = name
        row.apply(model)
        row.setNeedsLayout()
        row.layoutIfNeeded()

        #expect(descendants(of: UKMarqueeLabel.self, in: row).isEmpty)
        #expect(!hasRunningAnimation(in: row))
        #expect(row.debugNameLabel.numberOfLines == 1)
        #expect(row.debugNameLabel.lineBreakMode == .byTruncatingTail)
        #expect(row.debugNameLabel.allowsDefaultTighteningForTruncation)
        #expect(!row.debugNameLabel.adjustsFontSizeToFitWidth)
        #expect(row.debugNameLabel.accessibilityLabel == name)
        #expect(row.accessibilityLabel?.contains(name) == true)

        let child = UIViewController()
        child.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 220, height: 240))
        window.rootViewController = child
        child.view.addSubview(row)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        child.updateTraitsIfNeeded()
        row.apply(model)
        row.setNeedsLayout()
        row.layoutIfNeeded()

        #expect(row.debugIsStacked)
        #expect(row.debugWrappingNameLabel.numberOfLines == 0)
        #expect(row.debugWrappingNameLabel.lineBreakMode == .byWordWrapping)
    }

    @Test("Guide ranking rows omit songs and chevron space in both arrangements")
    func guideRankingRowsOmitSongsColumn() {
        let row = UKRankingRowView(frame: CGRect(x: 0, y: 0, width: 360, height: 56))
        var model = rankingModel(columns: rankingColumns(rating: "9,999"))
        model.showsSongsColumn = false
        row.apply(model)
        row.layoutIfNeeded()

        #expect(!row.debugSongsSlotIsMounted)
        #expect(!row.debugLineViews.contains(row.debugChevron))
        #expect(row.accessibilityLabel?.contains("10 of 20 songs") == false)
        #expect(row.accessibilityValue == nil)

        let child = UIViewController()
        child.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 294, height: 320))
        window.rootViewController = child
        child.view.addSubview(row)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        child.updateTraitsIfNeeded()
        row.frame = CGRect(x: 0, y: 0, width: 294, height: 180)
        row.apply(model)
        row.layoutIfNeeded()

        #expect(row.debugIsStacked)
        #expect(!row.debugSongsSlotIsMounted)
        #expect(row.accessibilityLabel?.contains("10 of 20 songs") == false)
        #expect(row.debugWrappingNameLabel.numberOfLines == 0)
    }

    @Test("The song header still owns overflowing marquees")
    func songHeaderKeepsMarquee() throws {
        let title = String(repeating: "A long synthetic song identity ", count: 5)
        let header = UKSongHeaderTextView(
            title: title, artist: "Synthetic Artist with a Long Name",
            titleFont: UKFont.font(.title3, weight: .bold), spacing: 4
        )

        let marquees = descendants(of: UKMarqueeLabel.self, in: header)
        #expect(marquees.count == 2)
        #expect(marquees.contains { $0.text == title })
        #expect(marquees.allSatisfy { $0.accessibilityLabel == $0.text })

        let song = try songsReuseFixture(id: "fixture-header-label", title: title)
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let pinned = UKSongBarTitleView(song: song, session: session)
        let pinnedMarquees = descendants(of: UKMarqueeLabel.self, in: pinned)
        #expect(pinnedMarquees.count == 1)
        #expect(pinnedMarquees[0].text == title)
    }

    @Test("A fit label never rasterizes and an overflow reuse keeps its bitmap")
    func marqueeFitOverflowFitReuse() throws {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let label = UKMarqueeLabel(String(repeating: "A long overflowing title ", count: 8))

        label.frame = CGRect(x: 0, y: 0, width: 2_000, height: 44)
        label.debugRefresh(mayScroll: true)
        #expect(label.debugShowsStaticText)
        #expect(!label.debugShowsTrack)
        #expect(label.debugBitmap == nil)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 0)

        label.frame.size.width = 80
        label.debugRefresh(mayScroll: true)
        let bitmap = try #require(label.debugBitmap)
        #expect(!label.debugShowsStaticText)
        #expect(label.debugShowsTrack)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 1)

        label.debugRefresh(mayScroll: false)
        #expect(label.debugShowsStaticText)
        #expect(!label.debugShowsTrack)
        #expect(label.accessibilityLabel == label.text)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 1)

        label.frame.size.width = 2_000
        label.debugRefresh(mayScroll: true)
        #expect(label.debugShowsStaticText)
        #expect(!label.debugShowsTrack)
        #expect(label.accessibilityLabel == label.text)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 1)

        label.frame.size.width = 120
        label.debugRefresh(mayScroll: true)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 2)

        label.frame.size.width = 80
        label.debugRefresh(mayScroll: true)
        #expect(label.debugBitmap !== bitmap)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 3)

        label.font = .boldSystemFont(ofSize: label.font.pointSize)
        label.debugRefresh(mayScroll: true)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 4)

        label.textColor = .red
        label.debugRefresh(mayScroll: true)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 5)

        label.text = String(repeating: "Changed overflow ", count: 12)
        label.debugRefresh(mayScroll: true)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 6)
    }

    @Test("Reduce Motion keeps an overflowing name static")
    func marqueeReduceMotionStaysStatic() {
        let key = "fst.accessibility.reduceMotion"
        let oldValue = UserDefaults.standard.object(forKey: key)
        defer {
            if let oldValue {
                UserDefaults.standard.set(oldValue, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        UserDefaults.standard.set(true, forKey: key)
        let label = UKMarqueeLabel(String(repeating: "Overflowing ", count: 20))
        label.frame = CGRect(x: 0, y: 0, width: 80, height: 44)
        label.debugRefresh(mayScroll: true)

        #expect(label.debugShowsStaticText)
        #expect(!label.debugShowsTrack)
        #expect(label.debugBitmap == nil)
    }

    @Test("Equal font and color assignments keep one overflow bitmap")
    func marqueeIgnoresGenuinelyIdenticalPaintInputs() throws {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let label = UKMarqueeLabel(String(repeating: "Overflowing ", count: 20))
        label.font = try #require(UIFont(name: "Helvetica", size: 17))
        label.frame = CGRect(x: 0, y: 0, width: 80, height: 44)
        label.debugRefresh(mayScroll: true)
        let bitmap = try #require(label.debugBitmap)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 1)

        let equivalentFont = UIFont(descriptor: label.font.fontDescriptor, size: label.font.pointSize)
        let equivalentColor = UIColor(cgColor: label.textColor.cgColor)
        try #require(equivalentFont == label.font)
        try #require(equivalentColor == label.textColor)
        label.font = equivalentFont
        label.textColor = equivalentColor
        label.debugRefresh(mayScroll: true)

        #expect(label.debugBitmap === bitmap)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 1)
    }

    @Test("Resolved appearance and scale participate in the bitmap key")
    func marqueeRenderKeyTracksDynamicAppearanceAndScale() {
        let font = UKFont.font(.body)
        let color = UIColor { traits in
            traits.userInterfaceStyle == .dark ? .white : .black
        }
        func traits(style: UIUserInterfaceStyle, scale: CGFloat) -> UITraitCollection {
            UITraitCollection { mutable in
                mutable.userInterfaceStyle = style
                mutable.displayScale = scale
                mutable.preferredContentSizeCategory = .large
            }
        }
        let light = UKMarqueeLabel.RenderKey(
            text: "A title", font: font, color: color, width: 180, traits: traits(style: .light, scale: 2)
        )
        let identical = UKMarqueeLabel.RenderKey(
            text: "A title", font: font, color: color, width: 180, traits: traits(style: .light, scale: 2)
        )
        let dark = UKMarqueeLabel.RenderKey(
            text: "A title", font: font, color: color, width: 180, traits: traits(style: .dark, scale: 2)
        )
        let highScale = UKMarqueeLabel.RenderKey(
            text: "A title", font: font, color: color, width: 180, traits: traits(style: .light, scale: 3)
        )
        let wider = UKMarqueeLabel.RenderKey(
            text: "A title", font: font, color: color, width: 240, traits: traits(style: .light, scale: 2)
        )

        #expect(light == identical)
        #expect(light != dark)
        #expect(light != highScale)
        #expect(light != wider)
    }

    @Test("A ranking row keeps its structure while values, emphasis and widths change")
    func rankingRowReusesStructureButReappliesContentAndMetrics() throws {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let row = UKRankingRowView()
        let columns = rankingColumns(rating: "9,999")
        var model = rankingModel(columns: columns)

        row.apply(model)
        let originalRankConstraint = try #require(row.debugRankWidthConstraint)
        let originalRatingConstraint = try #require(row.debugRatingWidthConstraint)
        let regularFont = row.debugNameFont
        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 1)
        #expect(row.debugLineViews.count == 5)
        #expect(row.accessibilityLabel == "#1, Name, 10 of 20 songs, 9,999, 8.5%")
        #expect(row.accessibilityTraits.contains(.button))

        model.name = "A much longer reused name"
        model.rating = "12,345"
        model.emphasized = true
        row.apply(model)
        let reusedRankConstraint = try #require(row.debugRankWidthConstraint)
        let reusedRatingConstraint = try #require(row.debugRatingWidthConstraint)

        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 1)
        #expect(reusedRankConstraint === originalRankConstraint)
        #expect(reusedRatingConstraint === originalRatingConstraint)
        #expect(row.debugNameFont != regularFont)
        #expect(row.debugNameFont.fontDescriptor.symbolicTraits.contains(.traitBold))
        #expect(row.accessibilityLabel == "#1, A much longer reused name, 10 of 20 songs, 12,345, 8.5%")

        model.columns = rankingColumns(rating: "999,999,999")
        row.apply(model)
        let updatedRatingConstraint = try #require(row.debugRatingWidthConstraint)
        let reusedRankConstraintAgain = try #require(row.debugRankWidthConstraint)
        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 1)
        #expect(updatedRatingConstraint !== originalRatingConstraint)
        #expect(reusedRankConstraintAgain === originalRankConstraint)
    }

    @Test("Anonymous ranking rows reserve an invisible chevron slot")
    func anonymousRankingRowKeepsColumnsAlignedAndReadOnly() {
        let frame = CGRect(x: 0, y: 0, width: 360, height: 56)
        let linked = UKRankingRowView(frame: frame)
        let anonymous = UKRankingRowView(frame: frame)
        let columns = rankingColumns(rating: "9,999")
        let entry = AccountRankingEntry(
            accountId: "", displayName: nil, songsPlayed: 10, totalChartedSongs: 20,
            coverage: 0.5, rawSkillRating: 9_999, adjustedSkillRating: 9_999,
            adjustedSkillRank: 1, weightedRating: 9_999, weightedRank: 1,
            fcRate: 0.5, fcRateRank: 1, totalScore: 9_999, totalScoreRank: 1,
            maxScorePercent: 0.9, maxScorePercentRank: 1, avgAccuracy: 990_000,
            fullComboCount: 4, avgStars: 5, bestRank: 1, avgRank: 1,
            rawMaxScorePercent: nil, rawWeightedRating: nil
        )
        let anonymousModel = UKRankingRowModels.account(
            entry: entry, metric: .totalscore, isSelected: false, columns: columns
        )
        var linkedModel = anonymousModel
        linkedModel.showsChevron = true
        linkedModel.opensSomething = true
        linked.apply(linkedModel)
        anonymous.apply(anonymousModel)
        linked.layoutIfNeeded()
        anonymous.layoutIfNeeded()

        #expect(abs(
            linked.debugSongsLabel.convert(linked.debugSongsLabel.bounds, to: linked).maxX
                - anonymous.debugSongsLabel.convert(anonymous.debugSongsLabel.bounds, to: anonymous).maxX
        ) <= 0.5)
        #expect(abs(
            linked.debugRatingLabel.convert(linked.debugRatingLabel.bounds, to: linked).maxX
                - anonymous.debugRatingLabel.convert(anonymous.debugRatingLabel.bounds, to: anonymous).maxX
        ) <= 0.5)
        #expect(anonymous.debugChevron.superview === anonymous.debugLineViews.last?.superview)
        #expect(anonymous.debugChevron.alpha == 0)
        #expect(!anonymous.debugChevron.isHidden)
        #expect(!anonymous.accessibilityTraits.contains(.button))
        #expect(anonymous.accessibilityTraits.contains(.staticText))
        #expect(anonymous.accessibilityHint == "Profile unavailable")
    }

    @Test("A changed songs structure rebuilds once and keeps the hidden songs value")
    func rankingRowChangedStructurePreservesAccessibility() {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let row = UKRankingRowView()
        var columns = rankingColumns(rating: "9,999")
        var model = rankingModel(columns: columns)
        row.apply(model)
        #expect(row.debugLineViews.count == 5)

        columns.showsSongs = false
        model.columns = columns
        row.apply(model)

        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 2)
        #expect(row.debugLineViews.count == 4)
        #expect(row.accessibilityLabel == "#1, Name, 9,999, 8.5%")
        #expect(row.accessibilityValue == "10 of 20 songs")
        #expect(row.accessibilityTraits.contains(.button))
    }

    @Test("Accessibility text restacks the row without changing its one-element order")
    func rankingRowAccessibilityTraitRestacksInPlace() {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let child = UIViewController()
        child.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        window.rootViewController = child
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let row = UKRankingRowView()
        child.view.addSubview(row)
        child.updateTraitsIfNeeded()
        row.apply(rankingModel(columns: rankingColumns(rating: "9,999")))
        #expect(!row.debugIsStacked)
        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 1)

        child.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        child.updateTraitsIfNeeded()

        #expect(row.traitCollection.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge)
        #expect(row.debugIsStacked)
        #expect(row.debugLineViews.isEmpty)
        #expect(row.debugAccessibilityLineViews.count == 2)
        #expect(row.debugRankWidthConstraint == nil)
        #expect(row.debugRatingWidthConstraint == nil)
        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 2)
        #expect(row.isAccessibilityElement)
        #expect(row.accessibilityLabel == "#1, Name, 10 of 20 songs, 9,999, 8.5%")
        #expect(row.accessibilityIdentifier == "fst.test.ranking.row")

        child.traitOverrides.preferredContentSizeCategory = .large
        child.updateTraitsIfNeeded()
        #expect(row.traitCollection.preferredContentSizeCategory == .large)
        #expect(!row.debugIsStacked)
        #expect(row.debugRankWidthConstraint != nil)
        #expect(row.debugRatingWidthConstraint != nil)
        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 3)
    }

    @Test("A column template reuses an equal measured constraint")
    func columnSlotReusesEqualMeasuredWidth() throws {
        let slot = UKColumnSlot(
            content: UKLabel("0", style: .body, weight: .semibold, monospacedDigit: true),
            style: .body, bold: true, minimumWidth: 40
        )
        slot.template = "#123"
        let original = try #require(slot.debugWidthConstraint)

        slot.applyTemplate()
        #expect(slot.debugWidthConstraint === original)

        slot.template = "#123,456"
        let updated = try #require(slot.debugWidthConstraint)
        #expect(updated !== original)
    }

    @Test("A same-shape reused cell updates page paint, segment and pressed state without layout replacement")
    func leaderboardCellKeepsLayoutAcrossSegmentAndPageChanges() throws {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let cell = UKLeaderboardRowCell()
        let state = PageState()
        let row = UKLeaderboardRow(
            kind: .ranking,
            make: {
                let label = UILabel()
                label.translatesAutoresizingMaskIntoConstraints = false
                return label
            },
            apply: {
                let label = $0 as! UILabel
                label.text = "Page \(state.page)"
                label.accessibilityLabel = label.text
                state.applications += 1
            },
            isSelectedBand: true
        )
        let first = FestivalGroupSegment(isFirst: true, isLast: false)
        cell.configure(row, segment: first, grouped: true)
        let constraints = cell.debugLayoutConstraints
        let content = try #require(cell.debugContent as? UILabel)
        #expect(constraints.count == 11)
        #expect(cell.debugContainer === cell.contentView)
        #expect(cell.debugMaterial == nil)
        #expect(cell.debugHairlineIsHidden)
        #expect(!cell.debugBandIsHidden)
        #expect(cell.debugContentTop?.constant == 0)
        #expect(cell.debugBandTop?.constant == 0)
        #expect(cell.debugBandMaskedCorners == [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        #expect(UIKitLayoutCostProbe.snapshot.leaderboardCellLayoutBuilds == 1)

        state.page = 2
        let unselected = UKLeaderboardRow(
            kind: row.kind, make: row.make, apply: row.apply, isSelectedBand: false
        )
        cell.isHighlighted = true
        let segments: [(FestivalGroupSegment, Bool, CACornerMask)] = [
            (
                FestivalGroupSegment(isFirst: false, isLast: false), false, []
            ),
            (
                FestivalGroupSegment(isFirst: false, isLast: true), false,
                [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            ),
            (
                FestivalGroupSegment(isFirst: true, isLast: true), true,
                [
                    .layerMinXMinYCorner, .layerMaxXMinYCorner,
                    .layerMinXMaxYCorner, .layerMaxXMaxYCorner,
                ]
            ),
        ]
        for (segment, hidesHairline, corners) in segments {
            cell.configure(unselected, segment: segment, grouped: true)
            #expect(cell.debugContent === content)
            #expect(cell.debugLayoutConstraints.count == constraints.count)
            for (before, after) in zip(constraints, cell.debugLayoutConstraints) {
                #expect(before === after)
            }
            #expect(cell.debugHairlineIsHidden == hidesHairline)
            #expect(cell.debugBandIsHidden)
            #expect(cell.debugBandMaskedCorners == corners)
            let separator = hidesHairline ? 0 : FestivalLeadingHairline.height
            #expect(cell.debugContentTop?.constant == separator)
            #expect(cell.debugBandTop?.constant == separator)
            #expect(content.text == "Page 2")
            #expect(abs(content.alpha - 0.55) < 0.001)
        }
        cell.isHighlighted = false
        #expect(content.alpha == 1)
        #expect(state.applications == 4)
        #expect(UIKitLayoutCostProbe.snapshot.leaderboardCellConfigures == 4)
        #expect(UIKitLayoutCostProbe.snapshot.leaderboardCellLayoutBuilds == 1)
    }

    @Test("A compatible song-board row updates values and accessibility without rebuilding its hierarchy")
    func songBoardRowReusesCompatibleHierarchy() throws {
        let row = UKSongScoreRowView()
        let columns = LeaderboardRowColumns(
            surface: .songLeaderboard, showsAccuracy: true, showsSeason: false,
            showsDifficulty: false, showsStars: false, rankLabel: "#999",
            scoreLabel: "999,999", ratingLabel: nil
        )
        let first = LeaderboardEntry(
            accountId: "fixture-first", displayName: "Fixture One", score: 100_000, rank: 3,
            localRank: nil, accuracy: 980_000, isFullCombo: false, stars: nil, season: nil,
            difficulty: nil
        )
        row.apply(UKSongScoreRowView.Model(
            entry: first, columns: columns, identifier: "fst.test.song-row.first"
        ))
        let original = try #require(descendants(of: UKSongLeaderboardEntryRowView.self, in: row).first)
        let originalTree = viewTreeIdentifiers(original)
        let originalBadge = try #require(descendants(of: UKAccuracyBadgeView.self, in: original).first)

        let second = LeaderboardEntry(
            accountId: "fixture-second", displayName: "Fixture Two", score: 222_222, rank: 12,
            localRank: nil, accuracy: 1_000_000, isFullCombo: true, stars: nil, season: nil,
            difficulty: nil
        )
        row.apply(UKSongScoreRowView.Model(
            entry: second, isPlayer: true, columns: columns,
            identifier: "fst.test.song-row.second", hint: "Open player"
        ))

        let reused = try #require(descendants(of: UKSongLeaderboardEntryRowView.self, in: row).first)
        #expect(reused === original)
        #expect(viewTreeIdentifiers(reused) == originalTree)
        #expect(descendants(of: UKAccuracyBadgeView.self, in: reused).first === originalBadge)
        #expect(reused.accessibilityContainerType == .semanticGroup)
        #expect(reused.accessibilityIdentifier == "fst.test.song-row.second")
        #expect(originalBadge.accessibilityIdentifier == "fst.score.accuracy.fixture-second")
        #expect(originalBadge.accessibilityLabel == "Full combo, accuracy 100%")
        let labels = descendants(of: UILabel.self, in: reused)
        #expect(labels.contains { $0.text == "#12" && $0.accessibilityLabel == "Your rank, 12th" })
        #expect(labels.contains { $0.text == "Fixture Two" && $0.accessibilityLabel == "Fixture Two" })
        #expect(labels.contains { $0.text == "222,222" })
        #expect(!reused.isAccessibilityElement)
    }

    @Test("A song-board row rebuilds for changed columns or text traits")
    func songBoardRowInvalidatesIncompatibleHierarchy() throws {
        let child = UIViewController()
        child.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 500))
        window.rootViewController = child
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let row = UKSongScoreRowView()
        child.view.addSubview(row)
        let entry = LeaderboardEntry(
            accountId: "fixture-row", displayName: "Fixture Row", score: 123_456, rank: 7,
            localRank: nil, accuracy: 970_000, isFullCombo: false, stars: nil, season: 9,
            difficulty: nil
        )
        var model = UKSongScoreRowView.Model(
            entry: entry, currentSeason: 9, columns: LeaderboardRowColumns(
                surface: .songLeaderboard, showsAccuracy: true, showsSeason: false,
                showsDifficulty: false, showsStars: false, rankLabel: "#999",
                scoreLabel: "999,999", ratingLabel: nil
            ),
            identifier: "fst.test.song-row.invalidated"
        )
        row.apply(model)
        let original = try #require(descendants(of: UKSongLeaderboardEntryRowView.self, in: row).first)

        model.columns?.showsSeason = true
        row.apply(model)
        let newColumns = try #require(descendants(of: UKSongLeaderboardEntryRowView.self, in: row).first)
        #expect(newColumns !== original)
        #expect(descendants(of: UKSeasonPillView.self, in: newColumns).count == 1)

        child.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        child.updateTraitsIfNeeded()
        let accessibility = try #require(descendants(of: UKSongLeaderboardEntryRowView.self, in: row).first)
        #expect(accessibility !== newColumns)
        #expect(accessibility.accessibilityIdentifier == "fst.test.song-row.invalidated")
        let badge = try #require(descendants(of: UKAccuracyBadgeView.self, in: accessibility).first)
        #expect(badge.accessibilityLabel == "Accuracy 97%")
    }

    @Test("Score History board rows rebind compatible values without replacing the shared row")
    func scoreHistoryBoardRowsReuseCompatibleHierarchy() throws {
        let child = UIViewController()
        child.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 420, height: 500))
        window.rootViewController = child
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let host = UKBoardScoreHistoryRowView()
        child.view.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: child.view.leadingAnchor, constant: 12),
            host.trailingAnchor.constraint(equalTo: child.view.trailingAnchor, constant: -12),
            host.topAnchor.constraint(equalTo: child.view.topAnchor, constant: 12),
        ])
        let first = historyReuseEntry(
            score: 123_456, accuracy: 980_000, fullCombo: false,
            season: 8, changedAt: "2026-02-08T12:00:00Z"
        )
        let second = historyReuseEntry(
            score: 654_321, accuracy: 1_100_000, fullCombo: false,
            season: 9, changedAt: "2026-03-09T12:00:00Z"
        )
        let columns = LeaderboardRowColumns.scoreHistory([first.newScore, second.newScore])
        var model = UKBoardScoreHistoryRowView.Model(
            entry: first, isBest: false, seasonColumn: true, currentSeason: 8,
            columns: columns, identifier: "fst.test.history.first"
        )
        host.apply(model)
        child.view.layoutIfNeeded()
        let original = try #require(descendants(of: UKScoreHistoryRowView.self, in: host).first)
        let originalTree = viewTreeIdentifiers(original)
        let badge = try #require(descendants(of: UKAccuracyBadgeView.self, in: original).first)
        let season = try #require(descendants(of: UKSeasonPillView.self, in: original).first)
        let card = try #require(descendants(of: UKCardView.self, in: original).first)

        model.entry = second
        model.currentSeason = 9
        model.identifier = "fst.test.history.second"
        host.apply(model)
        child.view.layoutIfNeeded()

        let reused = try #require(descendants(of: UKScoreHistoryRowView.self, in: host).first)
        #expect(reused === original)
        #expect(viewTreeIdentifiers(reused) == originalTree)
        #expect(descendants(of: UKAccuracyBadgeView.self, in: reused).first === badge)
        #expect(descendants(of: UKSeasonPillView.self, in: reused).first === season)
        #expect(descendants(of: UKCardView.self, in: reused).first === card)
        #expect(reused.accessibilityIdentifier == "fst.test.history.second")
        #expect(reused.isAccessibilityElement)
        #expect(reused.accessibilityTraits.contains(.staticText))
        #expect(season.accessibilityLabel == "Current season 9")
        let labels = descendants(of: UILabel.self, in: reused)
        let secondDate = try #require(second.displayDate)
            .formatted(.dateTime.month(.abbreviated).day().year())
        #expect(labels.contains { $0.text == secondDate })
        #expect(labels.contains { $0.text == "654,321" })
        #expect(labels.contains { $0.text == "110%" })
        #expect(!labels.contains { $0.text == "S8" })
        #expect(badge.constraints.contains {
            $0.firstAttribute == .width && $0.constant == 76
        })
        #expect(badge.constraints.contains {
            $0.firstAttribute == .height && $0.constant == 24
        })
        #expect(reused.accessibilityLabel == SongScoreHistoryChartMath.spokenRow(
            dateText: secondDate, season: 9, currentSeason: 9, entry: second, isBest: false
        ))
    }

    @Test("Score History rows rebuild for nil accuracy, best styling and score templates")
    func scoreHistoryBoardRowsInvalidateIncompatibleShapes() throws {
        let child = UIViewController()
        child.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 420, height: 500))
        window.rootViewController = child
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let host = UKBoardScoreHistoryRowView()
        child.view.addSubview(host)
        var model = UKBoardScoreHistoryRowView.Model(
            entry: historyReuseEntry(
                score: 123_456, accuracy: 970_000, fullCombo: false,
                season: 9, changedAt: "2026-02-08T12:00:00Z"
            ),
            isBest: false, seasonColumn: true, currentSeason: 9,
            columns: LeaderboardRowColumns.scoreHistory([123_456]),
            identifier: "fst.test.history.shape"
        )
        host.apply(model)
        let withAccuracy = try #require(descendants(of: UKScoreHistoryRowView.self, in: host).first)
        #expect(descendants(of: UKAccuracyBadgeView.self, in: withAccuracy).count == 1)

        model.entry = historyReuseEntry(
            score: 123_456, accuracy: nil, fullCombo: false,
            season: 9, changedAt: "2026-02-08T12:00:00Z"
        )
        host.apply(model)
        let withoutAccuracy = try #require(descendants(of: UKScoreHistoryRowView.self, in: host).first)
        #expect(withoutAccuracy !== withAccuracy)
        #expect(descendants(of: UKAccuracyBadgeView.self, in: withoutAccuracy).isEmpty)
        let withoutAccuracyLabel = try #require(withoutAccuracy.accessibilityLabel)
        #expect(!withoutAccuracyLabel.contains("accuracy"))
        #expect(descendants(of: UKCardView.self, in: withoutAccuracy).count == 1)

        model.isBest = true
        host.apply(model)
        let best = try #require(descendants(of: UKScoreHistoryRowView.self, in: host).first)
        #expect(best !== withoutAccuracy)
        #expect(descendants(of: UKCardView.self, in: best).isEmpty)
        #expect(best.layer.borderWidth == 1)
        #expect(best.accessibilityLabel?.hasSuffix(", best score") == true)

        model.columns = LeaderboardRowColumns.scoreHistory([9_876_543])
        host.apply(model)
        let widerTemplate = try #require(descendants(of: UKScoreHistoryRowView.self, in: host).first)
        #expect(widerTemplate !== best)
        #expect(widerTemplate.layer.borderWidth == 1)
    }

    @Test("Score History rebuilds into AX5's stacked shared row and restores the compact shape")
    func scoreHistoryBoardRowsPreserveDynamicType() throws {
        let child = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 600))
        window.rootViewController = child
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let entry = historyReuseEntry(
            score: 123_456, accuracy: nil, fullCombo: false,
            season: 9, changedAt: "2026-02-08T12:00:00Z"
        )
        let template = LeaderboardRowColumns.scoreHistory([entry.newScore]).scoreLabel
        func row(_ category: UIContentSizeCategory) -> UKScoreHistoryRowView {
            UKScoreHistoryRowView(
                entry: entry, isBest: false, seasonColumn: true, currentSeason: 9,
                grouped: false, scoreTemplate: template,
                traits: UITraitCollection(preferredContentSizeCategory: category)
            )
        }
        let compact = row(.large)
        child.view.addSubview(compact)
        compact.accessibilityIdentifier = "fst.test.history.dynamic-type"
        #expect(descendants(of: UKSeasonPillView.self, in: compact).count == 1)
        #expect(descendants(of: UIStackView.self, in: compact).contains { $0.axis == .horizontal })
        let board = UKBoardScoreHistoryRowView()
        child.view.addSubview(board)
        let model = UKBoardScoreHistoryRowView.Model(
            entry: entry, isBest: false, seasonColumn: true, currentSeason: 9,
            columns: .scoreHistory([entry.newScore]), identifier: "fst.test.history.resize"
        )
        func seasonWidth(_ category: UIContentSizeCategory) throws -> CGFloat {
            child.traitOverrides.preferredContentSizeCategory = category
            child.updateTraitsIfNeeded()
            #expect(board.traitCollection.preferredContentSizeCategory == category)
            board.apply(model)
            let pill = try #require(descendants(of: UKSeasonPillView.self, in: board).first)
            return pill.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        }
        let originalWidth = try seasonWidth(.large)
        #expect(try seasonWidth(.extraExtraExtraLarge) > originalWidth)
        #expect(try seasonWidth(.large) == originalWidth)

        let accessibility = row(.accessibilityExtraExtraExtraLarge)
        child.view.addSubview(accessibility)
        accessibility.accessibilityIdentifier = "fst.test.history.dynamic-type"
        #expect(accessibility !== compact)
        #expect(descendants(of: UIStackView.self, in: accessibility).contains { $0.axis == .vertical })
        #expect(descendants(of: UKLeaderboardColumnSlot.self, in: accessibility).isEmpty)
        #expect(descendants(of: UKAccuracyBadgeView.self, in: accessibility).isEmpty)
        #expect(descendants(of: UKSeasonPillView.self, in: accessibility).count == 1)
        #expect(descendants(of: UILabel.self, in: accessibility).contains { $0.text == "Season 9" })
        #expect(accessibility.accessibilityIdentifier == "fst.test.history.dynamic-type")

        let restored = row(.large)
        child.view.addSubview(restored)
        #expect(restored !== accessibility)
        #expect(descendants(of: UIStackView.self, in: restored).contains { $0.axis == .horizontal })
        #expect(descendants(of: UKLeaderboardColumnSlot.self, in: restored).count == 1)
        #expect(descendants(of: UILabel.self, in: restored).contains { $0.text == "S9" })
    }

    @Test("Song Detail's grouped Score History row keeps its hierarchy when best changes")
    func scoreHistoryGroupedCanonicalRowRebindsBestState() throws {
        let child = UIViewController()
        child.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 500))
        window.rootViewController = child
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let first = historyReuseEntry(
            score: 100_000, accuracy: 1_000_000, fullCombo: true,
            season: 8, changedAt: "2026-02-08T12:00:00Z"
        )
        let second = historyReuseEntry(
            score: 200_000, accuracy: 990_000, fullCombo: false,
            season: 9, changedAt: "2026-03-09T12:00:00Z"
        )
        let template = LeaderboardRowColumns.scoreHistory([first.newScore, second.newScore]).scoreLabel
        let row = UKScoreHistoryRowView(
            entry: first, isBest: false, seasonColumn: true, currentSeason: 9,
            grouped: true, scoreTemplate: template
        )
        child.view.addSubview(row)
        let tree = viewTreeIdentifiers(row)
        let badge = try #require(descendants(of: UKAccuracyBadgeView.self, in: row).first)

        #expect(row.updateIfCompatible(
            entry: second, isBest: true, seasonColumn: true, currentSeason: 9,
            grouped: true, scoreTemplate: template
        ))
        #expect(viewTreeIdentifiers(row) == tree)
        #expect(descendants(of: UKAccuracyBadgeView.self, in: row).first === badge)
        let secondDate = try #require(second.displayDate)
            .formatted(.dateTime.month(.abbreviated).day().year())
        #expect(descendants(of: UILabel.self, in: row).contains {
            $0.text == "200,000"
        })
        #expect(descendants(of: UKLabel.self, in: row).contains {
            $0.text == secondDate && $0.font.fontDescriptor.symbolicTraits.contains(.traitBold)
        })
        #expect(row.layer.borderWidth == 0)
        #expect(row.accessibilityLabel?.hasSuffix(", best score") == true)
    }

    /// Verify compact chip geometry, centering and reading order across Shop states.
    @Test("Compact Songs chips stay full-width beneath Shop accessories")
    func compactSongChipLayoutIgnoresShopAccessories() async throws {
        let session = try await songChipLayoutSession()
        let song = try songChipLayoutFixture()
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 900))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        for width in [CGFloat(356), 744] {
            var input = UKSongRowInput(song: song, session: session)
            input.catalogueObservation = 7
            input.allowsArtwork = false
            let plain = try songChipLayoutRow(input, width: width, host: host)
            let plainChips = try #require(descendants(of: UKSongStatusChipsView.self, in: plain).first)
            let art = try #require(descendants(of: UKArtworkTileView.self, in: plain).first)
            let info = try #require(descendants(of: UKSongInfoView.self, in: plain).first)
            #expect(plainChips.frame.minX == UKSongRowView.padH)
            #expect(plainChips.frame.width == width - 2 * UKSongRowView.padH)
            #expect(plainChips.frame.minY >= max(art.frame.maxY, info.frame.maxY) + 8 - 0.01)

            for highlight: ShopHighlight? in [nil, .leavingTomorrow] {
                input.inShop = true
                input.shopHighlight = highlight
                let shop = try songChipLayoutRow(input, width: width, host: host)
                let chips = try #require(descendants(of: UKSongStatusChipsView.self, in: shop).first)
                let shopArt = try #require(descendants(of: UKArtworkTileView.self, in: shop).first)
                let children = shop.childElements(songId: song.songId)
                let bag = try #require(children.first { $0.id == "fst.songs.shop-bag.fixture-pulse" })
                let chartIndex = try #require(children.firstIndex { $0.id == "fst.songs.instrument-status.fixture-pulse" })
                let bagIndex = try #require(children.firstIndex { $0.id == bag.id })
                #expect(chips.frame == plainChips.frame)
                #expect(chips.subviews.map(\.frame) == plainChips.subviews.map(\.frame))
                #expect(abs(bag.frame.midY - shopArt.frame.midY) < 0.01)
                #expect(chips.frame.minY >= shopArt.frame.maxY + 8 - 0.01)
                #expect(chartIndex < bagIndex)
                #expect(shop.spokenParts.first == song.title)
                #expect(shop.spokenParts[2].contains("Lead"))
                #expect(shop.spokenParts[3] == "In the Item Shop")
                if highlight == .leavingTomorrow {
                    #expect(children.contains { $0.id == "fst.songs.shop-badge.fixture-pulse" })
                }
                shop.removeFromSuperview()
            }
            plain.removeFromSuperview()
        }
    }

    /// Verify panel chip geometry below the Shop and invalid-score accessories.
    @Test("Wide profile-panel chips ignore Shop and invalid-score accessories")
    func panelSongChipLayoutIgnoresAccessories() async throws {
        let session = try await songChipLayoutSession()
        let song = try songChipLayoutFixture()
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1000, height: 900))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        var input = UKSongRowInput(song: song, session: session)
        input.catalogueObservation = 7
        input.allowsArtwork = false
        input.allowsProfilePanel = true
        let plain = try songChipLayoutRow(input, width: 900, host: host)
        #expect(!plain.panelCards.isEmpty)
        let plainChips = try #require(descendants(of: UKSongStatusChipsView.self, in: plain).first)
        let info = try #require(descendants(of: UKSongInfoView.self, in: plain).first)
        #expect(plainChips.frame.minX == info.frame.minX)

        let cases: [(Bool, ShopHighlight?, Bool)] = [
            (true, nil, false), (true, .leavingTomorrow, false),
            (false, nil, true), (true, .leavingTomorrow, true),
        ]
        for (inShop, highlight, invalid) in cases {
            input.inShop = inShop
            input.shopHighlight = highlight
            input.invalidScoreLeeway = invalid ? 1 : nil
            let row = try songChipLayoutRow(input, width: 900, host: host)
            #expect(!row.panelCards.isEmpty)
            let chips = try #require(descendants(of: UKSongStatusChipsView.self, in: row).first)
            #expect(chips.frame.minX == plainChips.frame.minX)
            #expect(chips.frame.width == plainChips.frame.width)
            #expect(chips.subviews.map(\.frame) == plainChips.subviews.map(\.frame))
            let rowInfo = try #require(descendants(of: UKSongInfoView.self, in: row).first)
            #expect(chips.frame.minY >= rowInfo.frame.maxY + 4 - 0.01)
            if invalid {
                let glyph = try #require(row.invalidGlyphFrame)
                #expect(chips.frame.minY >= glyph.maxY + 4 - 0.01)
            }
            if inShop {
                let children = row.childElements(songId: song.songId)
                let bag = try #require(children.first {
                    $0.id == "fst.songs.shop-bag.fixture-pulse"
                })
                #expect(chips.frame.minY >= bag.frame.maxY + 4 - 0.01)
                if highlight == .leavingTomorrow {
                    let clock = try #require(children.first {
                        $0.id == "fst.songs.shop-badge.fixture-pulse"
                    })
                    #expect(chips.frame.minY >= clock.frame.maxY + 4 - 0.01)
                }
            }
            row.removeFromSuperview()
        }
    }

    @Test("A same-shape Songs reuse keeps its paint tree and preferred height")
    func songsCellReusesItsRowHierarchy() throws {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let firstSong = try songsReuseFixture(id: "fixture-first", title: "Fixture One")
        let secondSong = try songsReuseFixture(id: "fixture-second", title: "Fixture Two")
        let traits = UITraitCollection { mutable in
            mutable.preferredContentSizeCategory = .large
            mutable.displayScale = 3
        }
        var input = UKSongRowInput(song: firstSong, session: session)
        input.inShop = true
        input.allowsArtwork = false
        let cell = UKSongRowCell()
        let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
        attributes.size = CGSize(width: 360, height: 72)

        cell.configure(input, width: 360, traits: traits)
        let firstHeight = cell.preferredLayoutAttributesFitting(attributes).size.height
        let firstTree = viewTreeIdentifiers(cell)
        let beforeAdds = UIKitLayoutCostProbe.snapshot.songRowSubviewAdds
        let beforeRemoves = UIKitLayoutCostProbe.snapshot.songRowSubviewRemoves

        cell.prepareForReuse()
        input.song = secondSong
        cell.configure(input, width: 360, traits: traits)
        attributes.size.height = firstHeight
        let secondHeight = cell.preferredLayoutAttributesFitting(attributes).size.height

        #expect(secondHeight == firstHeight)
        #expect(viewTreeIdentifiers(cell) == firstTree)
        #expect(UIKitLayoutCostProbe.snapshot.songRowSubviewAdds == beforeAdds)
        #expect(UIKitLayoutCostProbe.snapshot.songRowSubviewRemoves == beforeRemoves)
        #expect(UIKitLayoutCostProbe.snapshot.songRowLayoutBuilds == 1)
        #expect(UIKitLayoutCostProbe.snapshot.songPreferredHeightMatches >= 1)
    }

    @Test("An equal Songs binding skips row work and refreshes the accessible action")
    func songsCellEqualBindingEarlyOutPreservesAccessibility() throws {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let song = try songsReuseFixture(id: "fixture-equal-binding", title: "Equal Binding")
        var input = UKSongRowInput(song: song, session: session)
        input.allowsArtwork = false
        let traits = UITraitCollection { mutable in
            mutable.preferredContentSizeCategory = .large
            mutable.displayScale = 3
        }
        let cell = UKSongRowCell()
        var firstAction = false
        var secondAction = false
        cell.configure(input, width: 360, traits: traits)
        cell.onOpen = { firstAction = true }
        #expect(UIKitLayoutCostProbe.snapshot.songRowConfigures == 1)

        cell.prepareForReuse()
        cell.configure(input, width: 360, traits: traits)
        cell.onOpen = { secondAction = true }
        #expect(UIKitLayoutCostProbe.snapshot.songRowConfigures == 1)

        let proxy = try #require(descendants(of: UKRowAccessibilityView.self, in: cell).first)
        #expect(proxy.accessibilityIdentifier == "fst.songs.row.fixture-equal-binding")
        #expect(proxy.accessibilityTraits.contains(.button))
        #expect(proxy.accessibilityActivate())
        #expect(!firstAction && secondAction)
    }

    @Test("Unchanged Songs Shop accessibility setters do not rebuild the tree")
    func songsAccessibilitySettersAvoidUnchangedRebuilds() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let song = try songsReuseFixture(id: "fixture-a11y-noop", title: "Accessibility No-op")
        var input = UKSongRowInput(song: song, session: session)
        input.allowsArtwork = false
        let cell = UKSongRowCell()
        cell.configure(input, width: 360)
        cell.shopLink = UKSongRowCell.ShopLink(
            label: "Fixture Offer, Open Official Item Shop",
            identifier: "fst.shop.external.fixture-a11y-noop", action: {}, below: true
        )
        cell.rowIdentifierOverride = "fst.shop.song.fixture-a11y-noop"
        cell.rowOpens = false
        let proxy = try #require(descendants(of: UKRowAccessibilityView.self, in: cell).first {
            $0.accessibilityIdentifier == "fst.shop.song.fixture-a11y-noop"
        })
        let link = try #require(descendants(of: UIButton.self, in: cell).first {
            $0.accessibilityIdentifier == "fst.shop.external.fixture-a11y-noop"
        })
        let before = (
            cell.debugAccessibilityRebuildCount,
            proxy.accessibilityLabel,
            proxy.accessibilityIdentifier,
            proxy.accessibilityTraits,
            link.accessibilityLabel,
            link.accessibilityIdentifier,
            link.accessibilityTraits
        )

        cell.shopLink = UKSongRowCell.ShopLink(
            label: "Fixture Offer, Open Official Item Shop",
            identifier: "fst.shop.external.fixture-a11y-noop", action: {}, below: true
        )
        cell.rowIdentifierOverride = "fst.shop.song.fixture-a11y-noop"
        cell.rowOpens = false

        #expect(cell.debugAccessibilityRebuildCount == before.0)
        #expect(proxy.accessibilityLabel == before.1)
        #expect(proxy.accessibilityIdentifier == before.2)
        #expect(proxy.accessibilityTraits == before.3)
        #expect(link.accessibilityLabel == before.4)
        #expect(link.accessibilityIdentifier == before.5)
        #expect(link.accessibilityTraits == before.6)
    }

    @Test("Suggestions clamps stale logical indices before protecting cards")
    func suggestionsProtectedCardIDsClampStaleIndices() {
        #expect(UKSuggestionsViewController.protectedCardIDs(
            visibleIDs: ["first", "second", "third"],
            visibleIndices: [12, 15],
            radius: 1
        ) == Set(["third"]))
        #expect(UKSuggestionsViewController.protectedCardIDs(
            visibleIDs: [],
            visibleIndices: [12, 15],
            radius: 1
        ).isEmpty)
    }

    @Test("An equal Shop grid binding skips content work and refreshes activation")
    func shopGridEqualBindingEarlyOutPreservesAccessibility() throws {
        let offer = try JSONDecoder().decode(ShopSong.self, from: Data(
            """
            {
              "songId": "fixture-shop-reuse",
              "title": "Fixture Offer",
              "artist": "Fixture Artist",
              "year": 2026,
              "albumArt": null,
              "shopUrl": "https://example.com/item",
              "leavingTomorrow": false,
              "isNew": true
            }
            """.utf8
        ))
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let host = UIViewController()
        let cell = UKShopGridCell(frame: CGRect(x: 0, y: 0, width: 180, height: 180))
        host.view.addSubview(cell)
        var firstAction = false
        var secondAction = false
        cell.configure(offer: offer, highlight: .new, session: session)
        cell.onOpen = { firstAction = true }
        #expect(cell.debugFullConfigureCount == 1)

        cell.prepareForReuse()
        cell.configure(offer: offer, highlight: .new, session: session)
        cell.onOpen = { secondAction = true }
        #expect(cell.debugFullConfigureCount == 1)

        let proxy = try #require(descendants(of: UKRowAccessibilityView.self, in: cell).first {
            $0.accessibilityIdentifier == "fst.shop.external.fixture-shop-reuse"
        })
        #expect(proxy.accessibilityLabel == "Fixture Offer, Fixture Artist, New, Open Official Item Shop")
        #expect(proxy.accessibilityTraits.contains(.link))
        #expect(proxy.accessibilityActivate())
        #expect(!firstAction && secondAction)
    }

    @Test("Songs estimates retain AX5 wrapping and the below-card Shop link")
    func songsEstimateIncludesWrappedShopLinkHeight() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let song = try songsReuseFixture(
            id: "fixture-wrapping-shop",
            title: "A deliberately long fixture title that wraps for accessibility"
        )
        let traits = UITraitCollection { mutable in
            mutable.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            mutable.displayScale = 3
        }
        var input = UKSongRowInput(song: song, session: session)
        input.shopOffer = SongRowShopOffer(highlight: .new, navigable: true, reservesBag: false)
        input.allowsArtwork = false
        let measurer = UKSongRowHeightMeasurer()
        let estimated = measurer.height(
            input: input, width: 280, traits: traits, shopLinkBelow: true
        )
        let cell = UKSongRowCell()
        cell.configure(input, width: 280, traits: traits)
        cell.shopLink = UKSongRowCell.ShopLink(
            label: "Fixture Shop", identifier: "fst.test.shop", action: {}, below: true
        )
        let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
        attributes.size = CGSize(width: 280, height: estimated)

        #expect(cell.preferredLayoutAttributesFitting(attributes).size.height == estimated)
        #expect(estimated > UKSongRowCell.shopLinkBelowHeight)
    }

    @Test("A leaderboard cell rebuilds only for a new kind, content or material container")
    func leaderboardCellRebuildsWhenItsLayoutInputsChange() throws {
        let cell = UKLeaderboardRowCell()
        func row(_ kind: UKLeaderboardRow.Kind, bare: Bool = false) -> UKLeaderboardRow {
            UKLeaderboardRow(kind: kind, make: { UIView() }, apply: { _ in }, bare: bare)
        }
        let middle = FestivalGroupSegment(isFirst: false, isLast: false)

        cell.configure(row(.ranking), segment: middle, grouped: true)
        let groupedContent = try #require(cell.debugContent)
        let groupedConstraints = cell.debugLayoutConstraints
        #expect(!cell.ownsMaterial)

        cell.configure(row(.ranking), segment: middle, grouped: false)
        let separateContent = try #require(cell.debugContent)
        let separateConstraints = cell.debugLayoutConstraints
        let material = try #require(cell.debugMaterial)
        #expect(cell.ownsMaterial)
        #expect(separateContent !== groupedContent)
        #expect(separateConstraints[0] !== groupedConstraints[0])
        #expect(cell.debugContainer === material.contentView)

        cell.configure(row(.ranking), segment: middle, grouped: false)
        #expect(cell.debugContent === separateContent)
        for (before, after) in zip(separateConstraints, cell.debugLayoutConstraints) {
            #expect(before === after)
        }

        for (index, kind) in [UKLeaderboardRow.Kind.song, .songBand, .history].enumerated() {
            let previous = try #require(cell.debugContent)
            let constraints = cell.debugLayoutConstraints
            cell.configure(row(kind), segment: middle, grouped: true)
            let replacement = try #require(cell.debugContent)
            #expect(replacement !== previous, "kind \(index)")
            #expect(cell.debugLayoutConstraints[0] !== constraints[0], "kind \(index)")
            #expect(!cell.ownsMaterial, "kind \(index)")
        }

        cell.configure(row(.history), segment: middle, grouped: false)
        let cardedContent = try #require(cell.debugContent)
        let cardedConstraints = cell.debugLayoutConstraints
        #expect(cell.ownsMaterial)

        cell.configure(row(.history, bare: true), segment: middle, grouped: false)
        #expect(cell.debugContent !== cardedContent)
        #expect(cell.debugLayoutConstraints[0] !== cardedConstraints[0])
        #expect(cell.debugHairlineIsHidden)
        #expect(!cell.ownsMaterial)

        let retained = try #require(cell.debugContent)
        let retainedConstraints = cell.debugLayoutConstraints
        retained.removeFromSuperview()
        cell.configure(row(.history, bare: true), segment: middle, grouped: false)
        #expect(cell.debugContent !== retained)
        #expect(cell.debugLayoutConstraints[0] !== retainedConstraints[0])
    }

    @Test("A reused cell measures Large, AX5 and Large again as its row width changes")
    func leaderboardCellRetainsLayoutAcrossDynamicTypeAndWidthChanges() throws {
        let child = UIViewController()
        child.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 500))
        window.rootViewController = child
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let cell = UKLeaderboardRowCell()
        child.view.addSubview(cell)
        let model = UKRankingRowView.Model(
            rank: 123, name: "A name that wraps into the row's full available width",
            songs: "10 / 20", spokenSongs: "10 of 20 songs", rating: "999,999",
            bayesian: "99.9%", showsChevron: true, columns: rankingColumns(rating: "999,999"),
            identifier: "fst.test.ranking.reused"
        )
        let row = UKLeaderboardRow(
            kind: .ranking,
            make: { UKRankingRowView() },
            apply: { ($0 as? UKRankingRowView)?.apply(model) }
        )
        child.updateTraitsIfNeeded()

        func height(_ width: CGFloat) -> CGFloat {
            let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
            attributes.size = CGSize(width: width, height: 48)
            return cell.preferredLayoutAttributesFitting(attributes).size.height
        }

        cell.configure(row, segment: FestivalGroupSegment(isFirst: true, isLast: true), grouped: true)
        let constraints = cell.debugLayoutConstraints
        let content = try #require(cell.debugContent as? UKRankingRowView)
        let largeWide = height(360)
        let largeNarrow = height(220)
        #expect(largeNarrow >= largeWide)
        #expect(!content.debugIsStacked)

        child.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        child.updateTraitsIfNeeded()
        cell.configure(row, segment: FestivalGroupSegment(isFirst: true, isLast: true), grouped: true)
        let ax5Wide = height(360)
        let ax5Narrow = height(220)
        #expect(content.debugIsStacked)
        #expect(ax5Wide > largeWide)
        #expect(ax5Narrow >= ax5Wide)

        child.traitOverrides.preferredContentSizeCategory = .large
        child.updateTraitsIfNeeded()
        cell.configure(row, segment: FestivalGroupSegment(isFirst: true, isLast: true), grouped: true)
        #expect(!content.debugIsStacked)
        #expect(height(360) == largeWide)
        #expect(content.accessibilityLabel?.contains("A name that wraps") == true)
        #expect(content.accessibilityTraits.contains(.button))
        #expect(cell.debugContent === content)
        for (before, after) in zip(constraints, cell.debugLayoutConstraints) {
            #expect(before === after)
        }
    }

    @Test("Accessibility text and width changes replace column constraints in place")
    func columnSlotTracksDynamicTypeAndWidthPlan() throws {
        let child = UIViewController()
        child.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        window.rootViewController = child
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let slot = UKColumnSlot(
            content: UKLabel("0", style: .body, weight: .semibold, monospacedDigit: true),
            style: .body, bold: true, minimumWidth: 40
        )
        child.view.addSubview(slot)
        slot.template = "#123"
        child.updateTraitsIfNeeded()
        let large = try #require(slot.debugWidthConstraint)

        child.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        child.updateTraitsIfNeeded()
        #expect(slot.debugWidthConstraint == nil)

        child.traitOverrides.preferredContentSizeCategory = .large
        child.updateTraitsIfNeeded()
        let restored = try #require(slot.debugWidthConstraint)
        #expect(restored !== large)

        slot.template = "#123,456"
        #expect(slot.debugWidthConstraint !== restored)
    }

    private func rankingModel(columns: LeaderboardRowColumns) -> UKRankingRowView.Model {
        UKRankingRowView.Model(
            rank: 1, name: "Name", songs: "10 / 20", spokenSongs: "10 of 20 songs",
            rating: "9,999", bayesian: "8.5%", showsChevron: true,
            columns: columns, identifier: "fst.test.ranking.row"
        )
    }

    private func songsReuseFixture(id: String, title: String) throws -> Song {
        try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"\(id)","title":"\(title)","artist":"Fixture Artist","year":2026,"durationSeconds":180}
        """.utf8))
    }

    /// - Returns: A synthetic song with a chart matching the selected score.
    /// - Throws: Invalid fixture JSON.
    private func songChipLayoutFixture() throws -> Song {
        try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
         "year":2026,"difficulty":{"guitar":2,"bass":3,"drums":4,"vocals":1}}
        """.utf8))
    }

    /// - Returns: A selected player with publication-matched synthetic scores.
    /// - Throws: Invalid fixture data or player selection.
    private func songChipLayoutSession() async throws -> FestivalSession {
        let client = try FestivalAPI(transport: SongChipLayoutTransport())
        let suite = "fst-chip-layout-\(UUID().uuidString)"
        let storage = try #require(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let session = FestivalSession(factory: { client }, selectionStorage: storage)
        let player = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
        {"accountId":"fixture-player-1","displayName":"Fixture Player 1"}
        """.utf8))
        try session.selectPlayer(player, from: await session.viewPlayer(player))
        #expect(session.playerLoadState == .available)
        #expect(session.selectedPlayerScoreObservation == 7)
        return session
    }

    /// - Parameters:
    ///   - input: The song, selected session and accessory state.
    ///   - width: Card width in points.
    ///   - host: Attached controller for realistic UIKit layout.
    /// - Returns: A fully laid out row.
    /// - Throws: The row did not produce status chips.
    private func songChipLayoutRow(
        _ input: UKSongRowInput, width: CGFloat, host: UIViewController
    ) throws -> UKSongRowView {
        let traits = UITraitCollection { mutable in
            mutable.preferredContentSizeCategory = .large
            mutable.displayScale = 3
        }
        let row = UKSongRowView()
        host.view.addSubview(row)
        row.configure(input, width: width, traits: traits)
        row.frame = CGRect(x: 0, y: 0, width: width, height: row.height(forWidth: width))
        row.layoutIfNeeded()
        try #require(descendants(of: UKSongStatusChipsView.self, in: row).first).layoutIfNeeded()
        return row
    }

    private func historyReuseEntry(
        score: Int, accuracy: Double?, fullCombo: Bool, season: Int?, changedAt: String
    ) -> ScoreHistoryEntry {
        ScoreHistoryEntry(
            songId: "fixture-history", instrument: Instrument.lead.rawValue,
            newScore: score, newRank: 1, accuracy: accuracy, isFullCombo: fullCombo,
            season: season, changedAt: changedAt
        )
    }

    private func viewTreeIdentifiers(_ root: UIView) -> Set<ObjectIdentifier> {
        var result = [ObjectIdentifier(root)]
        var pending = root.subviews
        while let view = pending.popLast() {
            result.append(ObjectIdentifier(view))
            pending.append(contentsOf: view.subviews)
        }
        return Set(result)
    }

    private func rankingColumns(rating: String) -> LeaderboardRowColumns {
        LeaderboardRowColumns(
            surface: .rankings, showsAccuracy: false, showsSeason: false,
            showsDifficulty: false, showsStars: false, rankLabel: "#123",
            scoreLabel: nil, ratingLabel: rating, songsLabel: "999 / 999"
        )
    }

    private func songBandEntry(
        id: String, names: [String], instruments: [[Instrument]], rank: Int, score: Int,
        accuracy: Int, fullCombo: Bool, stars: Int
    ) -> SongBandLeaderboardEntry {
        SongBandLeaderboardEntry(
            bandId: id,
            bandType: BandType.duets.rawValue,
            teamKey: "team-\(id)",
            comboId: nil,
            members: zip(names, instruments).enumerated().map { index, pair in
                BandMember(
                    accountId: "\(id)-\(index)",
                    displayName: pair.0,
                    instruments: pair.1.map(\.rawValue),
                    score: score / max(1, names.count),
                    accuracy: accuracy,
                    isFullCombo: fullCombo,
                    stars: stars,
                    difficulty: 1,
                    season: 12
                )
            },
            score: score,
            rank: rank,
            accuracy: accuracy,
            isFullCombo: fullCombo,
            stars: stars,
            season: 12,
            difficulty: 1,
            percentile: 0.5,
            endTime: nil
        )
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

    private func notificationReuseFixture(
        id: String, title: String, kind: NotificationRailReuseFixture, previous: Bool
    ) -> AppNotification {
        let rail: NotificationMedia
        let flags: [NotificationFlagKind]
        let groups: [NotificationFlagGroup]
        switch kind {
        case .solo:
            rail = .soloInstrument(previous ? .lead : .drums)
            flags = [.improvement]
            groups = []
        case .song:
            rail = .song(albumArt: previous ? "previous-cover" : "next-cover")
            flags = [.newHighScore, .goldStars]
            groups = []
        case .grid:
            rail = .songInstrumentGrid(
                albumArt: previous ? "previous-grid" : "next-grid",
                instruments: previous ? [.lead, .lead] : [.lead, .bass]
            )
            flags = [.fullCombo]
            groups = previous
                ? [NotificationFlagGroup(instrument: .lead, label: "Lead", flags: [.improvement])]
                : [
                    NotificationFlagGroup(instrument: .lead, label: "Lead", flags: [.fullCombo]),
                    NotificationFlagGroup(instrument: .bass, label: "Bass", flags: [.rankUp]),
                ]
        }
        return AppNotification(
            id: id,
            eventId: 1,
            eventKind: "fixture",
            detectedAt: nil,
            title: title,
            message: "A complete \(title.lowercased()) message.",
            messageParts: [NotificationMessagePart("A complete ", emphasis: false),
                           NotificationMessagePart(title.lowercased(), emphasis: true)],
            flags: flags,
            flagGroups: groups,
            accessibilityLabel: "\(title). A complete \(title.lowercased()) message.",
            media: rail,
            songId: kind == .grid ? id : nil,
            instrument: kind == .solo ? .drums : nil,
            destination: nil
        )
    }

    private func notificationChipFixture(
        chipCount: Int, grouped: Bool
    ) -> AppNotification {
        let flags = Array(NotificationFlagKind.allCases.prefix(chipCount))
        let groups: [NotificationFlagGroup]
        let media: NotificationMedia
        if grouped {
            let instruments: [Instrument] = [.lead, .bass, .drums, .vocals]
            let selected = instruments.prefix(max(2, min(4, (chipCount % 3) + 2)))
            groups = selected.map {
                NotificationFlagGroup(instrument: $0, label: $0.label, flags: flags)
            }
            media = .songInstrumentGrid(albumArt: "chip-grid", instruments: Array(selected))
        } else {
            groups = []
            media = .soloInstrument(.lead)
        }
        return AppNotification(
            id: "chip-\(chipCount)-\(grouped)",
            eventId: chipCount,
            eventKind: "fixture",
            detectedAt: nil,
            title: "Notification with \(chipCount) layout chips",
            message: "A deliberately wrapped message for chip flow measurement.",
            messageParts: [
                NotificationMessagePart(
                    "A deliberately wrapped message for chip flow measurement."
                )
            ],
            flags: flags,
            flagGroups: groups,
            accessibilityLabel: "Notification with \(chipCount) layout chips.",
            media: media,
            songId: nil,
            instrument: .lead,
            destination: nil
        )
    }

    @discardableResult
    private func fitNotificationCell(_ cell: UKNotificationCell, width: CGFloat) -> CGFloat {
        let attributes = UICollectionViewLayoutAttributes(
            forCellWith: IndexPath(item: 0, section: 0)
        )
        attributes.size = CGSize(width: width, height: 1)
        let fitted = cell.preferredLayoutAttributesFitting(attributes).size
        cell.bounds.size = fitted
        cell.frame.size = fitted
        cell.setNeedsLayout()
        cell.layoutIfNeeded()
        return fitted.height
    }

    private func notificationRailInstruments(_ rail: UIView, in cell: UKNotificationCell) -> [Instrument] {
        descendants(of: UKInstrumentIconView.self, in: rail)
            .sorted {
                let lhs = $0.convert($0.bounds, to: cell)
                let rhs = $1.convert($1.bounds, to: cell)
                if abs(lhs.minY - rhs.minY) > 0.5 { return lhs.minY < rhs.minY }
                return lhs.minX < rhs.minX
            }
            .map(\.instrument)
    }

    private func notificationChipLayout(
        in root: UIView, relativeTo reference: UIView
    ) -> [(text: String, frame: CGRect)] {
        descendants(of: UKNotificationFlagsView.self, in: root).flatMap {
            descendants(of: UKLabel.self, in: $0).compactMap { label in
                label.text.map { ($0, label.convert(label.bounds, to: reference)) }
            }
        }.sorted {
            if abs($0.frame.minY - $1.frame.minY) > 0.5 { return $0.frame.minY < $1.frame.minY }
            if abs($0.frame.minX - $1.frame.minX) > 0.5 { return $0.frame.minX < $1.frame.minX }
            return $0.text < $1.text
        }
    }

    @Test("Quick Links batches reports and caches static scroll section frames until invalidated")
    func quickLinksCachesContentFramesAndBatchesActiveSection() {
        let sections = [
            QuickLinkSection(id: "first", title: "First"),
            QuickLinkSection(id: "second", title: "Second"),
            QuickLinkSection(id: "third", title: "Third"),
        ]
        let batch = QuickLinksController()
        let single = QuickLinksController()
        batch.configure(title: "Sections", explicit: sections)
        single.configure(title: "Sections", explicit: sections)
        batch.reportBatch(viewportHeight: 600, offsetY: 500, topInset: 0, contentFrames: [
            (id: "first", minY: 0, height: 300),
            (id: "second", minY: 320, height: 400),
            (id: "third", minY: 740, height: 400),
        ])
        single.reportViewport(height: 600)
        single.report("first", frame: QuickLinkFrame(minY: -500, maxY: -200))
        single.report("second", frame: QuickLinkFrame(minY: -180, maxY: 220))
        single.report("third", frame: QuickLinkFrame(minY: 240, maxY: 640))
        #expect(batch.activeID == single.activeID)
        #expect(batch.activeID == "second")

        let controller = QuickLinksController()
        let binding = UKQuickLinks(controller: controller, title: "Sections", sections: sections)
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 402, height: 600))
        scroll.contentSize = CGSize(width: 402, height: 1_800)
        let rects: [String: CGRect] = [
            "first": CGRect(x: 0, y: 0, width: 402, height: 400),
            "second": CGRect(x: 0, y: 420, width: 402, height: 400),
            "third": CGRect(x: 0, y: 840, width: 402, height: 500),
        ]
        binding.attach(to: scroll, rect: { rects[$0] })
        #expect(binding.debugMeasurePassCount == 1)
        #expect(controller.activeID == "first")

        scroll.contentOffset.y = 480
        binding.scrollViewDidScroll()
        #expect(binding.debugMeasurePassCount == 1)
        #expect(controller.activeID == "second")

        scroll.contentOffset.y = 900
        binding.scrollViewDidScroll()
        #expect(binding.debugMeasurePassCount == 1)
        #expect(controller.activeID == "third")

        binding.invalidateSectionFrames()
        #expect(binding.debugMeasurePassCount == 2)

        scroll.contentSize = CGSize(width: 402, height: 2_100)
        scroll.contentOffset.y = 100
        binding.scrollViewDidScroll()
        #expect(binding.debugMeasurePassCount == 3)
        #expect(controller.activeID == "first")

        let collectionController = QuickLinksController()
        let collectionBinding = UKQuickLinks(controller: collectionController, title: "Sections", sections: sections)
        let collection = UICollectionView(
            frame: CGRect(x: 0, y: 0, width: 402, height: 600),
            collectionViewLayout: UICollectionViewFlowLayout()
        )
        collection.contentSize = CGSize(width: 402, height: 1_800)
        collectionBinding.attach(to: collection, rect: { rects[$0] })
        #expect(collectionBinding.debugMeasurePassCount == 1)
        collection.contentOffset.y = 500
        collectionBinding.scrollViewDidScroll()
        #expect(collectionBinding.debugMeasurePassCount == 2)
    }

    @Test("Pinned title slot reuses one bar view and pauses its marquee while hidden")
    func pinnedTitleSlotReusesOneTitleAndPausesHiddenMarquee() throws {
        let item = UINavigationItem()
        let slot = UKPinnedTitleSlot(item: item)
        let song = try songsReuseFixture(id: "fixture-slot", title: String(repeating: "Long Title ", count: 6))
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let title = UKSongBarTitleView(song: song, session: session, caption: "Fixture Artist")
        slot.setTitle(title)

        #expect(item.titleView === title)
        #expect(title.isHidden)
        #expect(title.accessibilityElementsHidden)
        #expect(!title.marqueeEnabled)

        slot.setShown(true, animated: false)
        #expect(item.titleView === title)
        #expect(!title.isHidden)
        #expect(!title.accessibilityElementsHidden)
        #expect(title.marqueeEnabled)

        item.titleView = nil
        slot.ensureAttached()
        #expect(item.titleView === title)

        slot.setShown(false, animated: false)
        #expect(item.titleView === title)
        #expect(title.isHidden)
        #expect(title.accessibilityElementsHidden)
        #expect(!title.marqueeEnabled)
    }

    @Test("Accuracy badges skip shape layers for non-skewed pills and toggle cleanly on rebind")
    func accuracyBadgeSkipsShapeLayersForPlainAndAccessibilityPills() throws {
        func shapeCount(_ badge: UKAccuracyBadgeView) -> Int {
            (badge.layer.sublayers ?? []).filter { $0 is CAShapeLayer }.count
        }
        let plain = try #require(UKAccuracyBadgeView.make(
            accuracy: 980_000, fullCombo: false, accessibilitySize: false, identifier: "fst.test.acc"
        ))
        plain.bounds = CGRect(x: 0, y: 0, width: 72, height: 24)
        plain.layoutSubviews()
        #expect(shapeCount(plain) == 0)
        #expect(plain.layer.cornerRadius == 8)
        #expect(plain.layer.backgroundColor != nil)
        #expect(plain.layer.borderWidth == 0)
        #expect(plain.accessibilityLabel == "Accuracy 98%")
        #expect(plain.accessibilityIdentifier == "fst.test.acc")

        #expect(plain.apply(
            accuracy: 1_000_000, fullCombo: true, accessibilitySize: false, identifier: "fst.test.acc.fc"
        ))
        plain.layoutSubviews()
        #expect(shapeCount(plain) == 1)
        #expect(plain.layer.backgroundColor == nil)
        #expect(plain.accessibilityLabel == "Full combo, accuracy 100%")
        #expect(plain.accessibilityIdentifier == "fst.test.acc.fc")

        #expect(plain.apply(
            accuracy: 950_000, fullCombo: false, accessibilitySize: false, identifier: "fst.test.acc.back"
        ))
        plain.layoutSubviews()
        #expect(shapeCount(plain) == 0)
        #expect(plain.layer.cornerRadius == 8)
        #expect(plain.layer.backgroundColor != nil)
        #expect(plain.accessibilityLabel == "Accuracy 95%")

        let accessibleFC = try #require(UKAccuracyBadgeView.make(
            accuracy: 1_000_000, fullCombo: true, accessibilitySize: true, identifier: "fst.test.acc.ax"
        ))
        accessibleFC.bounds = CGRect(x: 0, y: 0, width: 120, height: 34)
        accessibleFC.layoutSubviews()
        #expect(shapeCount(accessibleFC) == 0)
        #expect(accessibleFC.layer.cornerRadius == 8)
        #expect(accessibleFC.layer.borderWidth == 2)
    }

    private func hasRunningAnimation(in root: UIView) -> Bool {
        var pending = [root.layer]
        while let layer = pending.popLast() {
            if layer.animationKeys()?.isEmpty == false { return true }
            pending.append(contentsOf: layer.sublayers ?? [])
        }
        return false
    }
}
#endif
