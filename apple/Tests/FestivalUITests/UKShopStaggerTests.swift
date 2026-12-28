#if DEBUG && os(iOS)
@testable import FestivalCore
import Foundation
import Testing
import UIKit
@testable import FestivalUI

/// Serves a Shop with more offers than any window shows, and no other public read.
private struct UKShopStaggerTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        let headers = ["X-FST-Publication-Id": "7"]
        switch request.url?.path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/shop":
            let songs = (10..<70).map { id in
                """
                {"songId":"offer-\(id)","title":"Offer \(id)","artist":"Fixture",
                 "shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/offer-\(id)",
                 "leavingTomorrow":false,"isNew":false}
                """
            }
            return HTTPResult(
                status: 200, data: Data("{\"count\":60,\"songs\":[\(songs.joined(separator: ","))]}".utf8),
                headers: headers
            )
        default:
            return HTTPResult(status: 404, data: Data(), headers: headers)
        }
    }
}

/// The Item Shop's entrance covers the whole window, not the first eight rows
/// (load-transition R19).
@MainActor
@Suite("UIKit Shop stagger", .serialized)
struct UKShopStaggerTests {
    /// Tall enough for more than eight list rows on any simulator.
    private static let size = CGSize(width: 402, height: 1100)

    @Test("Every visible row enters after the row above it")
    func visibleRowsEnterOneByOne() async throws {
        try #require(!UKAccessibility.reduceMotion && UKFadeIn.isEnabled)
        let (window, collection) = try await makeShop()
        defer { window.isHidden = true }
        var started: [Int: ContinuousClock.Instant] = [:]
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        // Cells laid out behind the spinner are opaque until the reveal arms their entrance.
        var armed = false
        while clock.now < deadline {
            let paths = offerPaths(collection)
            armed = armed || (paths.count > 8 && paths.allSatisfy { collection.cellForItem(at: $0)?.contentView.alpha == 0 })
            guard armed else { try await Task.sleep(for: .milliseconds(8)); continue }
            let now = clock.now
            for path in paths where started[path.item] == nil {
                if let cell = collection.cellForItem(at: path), cell.contentView.alpha > 0 { started[path.item] = now }
            }
            if paths.count > 8, paths.allSatisfy({ started[$0.item] != nil }) { break }
            try await Task.sleep(for: .milliseconds(8))
        }
        let shown = offerPaths(collection).map(\.item)
        try #require(shown.count > 10, "The window shows more than one phone screenful: \(shown.count) \(labels(in: collection.window))")
        let times = try shown.map { try #require(started[$0], "row \($0) never entered") }
        // The bug: every row past the eighth started in the same frame.
        let gaps = zip(times, times.dropFirst()).map { $0.duration(to: $1) }
        #expect(gaps.allSatisfy { $0 > .milliseconds(20) }, "rows entered together: \(gaps)")
    }

    @Test("All rows are readable in order once the entrance ends")
    func rowsAreAccessibleAfterTheEntrance() async throws {
        let (window, collection) = try await makeShop()
        defer { window.isHidden = true }
        for _ in 0..<120 {
            let cells = collection.visibleCells
            if cells.count > 8, cells.allSatisfy({ $0.contentView.alpha == 1 }) { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let paths = offerPaths(collection)
        try #require(paths.count > 8)
        #expect(paths.map(\.item) == Array(0..<paths.count))
        for path in paths {
            let cell = try #require(collection.cellForItem(at: path))
            #expect(cell.contentView.alpha == 1)
            #expect(cell.contentView.transform == .identity)
            #expect(cell.bounds.height >= 44)
        }
    }

    @Test("Reduce Motion shows every row at once")
    func reduceMotionSkipsTheStagger() async throws {
        let key = "fst.accessibility.reduceMotion"
        let saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        let (window, collection) = try await makeShop()
        defer { window.isHidden = true }
        for _ in 0..<100 where collection.visibleCells.count <= 8 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(collection.visibleCells.count > 8)
        #expect(collection.visibleCells.allSatisfy { $0.contentView.alpha == 1 && $0.contentView.transform == .identity })
    }

    /// Hosts a compact (list) Shop over the fixture feed and returns its collection.
    private func makeShop() async throws -> (UIWindow, UICollectionView) {
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:18941")!, transport: UKShopStaggerTransport()
        )
        let session = FestivalSession(factory: { client })
        session.setPublicationForTesting(publicationId: 7)
        let controller = UKShopViewController(context: UKContext(session: session), pushed: false)
        let window = UIWindow(frame: CGRect(origin: .zero, size: Self.size))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.frame = CGRect(origin: .zero, size: Self.size)
        window.traitOverrides.horizontalSizeClass = .compact
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        let collection = try #require(find(in: controller.view))
        return (window, collection)
    }

    /// Visible offers in reading order; a notice section above them never staggers.
    private func offerPaths(_ collection: UICollectionView) -> [IndexPath] {
        collection.indexPathsForVisibleItems.filter { $0.section == collection.numberOfSections - 1 }.sorted()
    }

    /// Text on screen, for a failure message.
    private func labels(in root: UIView?) -> [String] {
        guard let root else { return [] }
        return ((root as? UILabel)?.text.map { [$0] } ?? []) + root.subviews.flatMap { labels(in: $0) }
    }

    private func find(in root: UIView) -> UICollectionView? {
        if let found = root as? UICollectionView, found.accessibilityIdentifier == "fst.shop.list" { return found }
        for view in root.subviews { if let found = find(in: view) { return found } }
        return nil
    }
}
#endif
