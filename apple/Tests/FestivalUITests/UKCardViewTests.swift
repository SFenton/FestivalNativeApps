#if os(iOS)
import Foundation
import Testing
import UIKit
import FestivalCore
import FestivalDesign
@testable import FestivalUI

private actor UKArtworkPrefetchFixtureTransport: HTTPTransport {
    private let data: Data

    init(data: Data) {
        self.data = data
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        HTTPResult(
            status: 200, data: data, headers: ["Content-Type": "image/png"]
        )
    }
}

private actor UKArtworkHoldingFixtureTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        try await Task.sleep(for: .seconds(60))
        return HTTPResult(status: 200, data: Data(), headers: [:])
    }
}

private actor UKArtworkFailingFixtureTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        throw URLError(.badServerResponse)
    }
}

private actor UKArtworkRetryFixtureTransport: HTTPTransport {
    private let data: Data
    private(set) var requestCount = 0

    init(data: Data) {
        self.data = data
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        requestCount += 1
        if requestCount == 1 { throw URLError(.badServerResponse) }
        return HTTPResult(status: 200, data: data, headers: ["Content-Type": "image/png"])
    }
}

private actor UKHoldingPageTransport: HTTPTransport {
    private var pending: [CheckedContinuation<HTTPResult, Error>] = []
    private var finished = false

    func send(_ request: URLRequest) async throws -> HTTPResult {
        if request.url?.path == "/api/publication" {
            return HTTPResult(
                status: 200,
                data: Data(#"{"contractVersion":1,"publicationId":7,"publishedScrapeId":7,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8)
            )
        }
        guard !finished else { throw CancellationError() }
        return try await withCheckedThrowingContinuation { continuation in
            pending.append(continuation)
        }
    }

    /// Releases all page requests after a test's assertions.
    func finish() {
        finished = true
        let continuations = pending
        pending.removeAll()
        continuations.forEach { $0.resume(throwing: CancellationError()) }
    }
}

private actor UKFailingShopTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        if request.url?.path == "/api/publication" {
            return HTTPResult(
                status: 200,
                data: Data(#"{"contractVersion":1,"publicationId":7,"publishedScrapeId":7,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8)
            )
        }
        return HTTPResult(
            status: 503, data: Data(#"{"status":"fixture_unavailable"}"#.utf8)
        )
    }
}

@MainActor
@Suite("UIKit card surface", .serialized)
struct UKCardViewTests {
    private actor Catalogue: HTTPTransport {
        private var publication = 7
        private var available = true
        private(set) var catalogueReads: [Int] = []
        private let paged: Bool
        /// Keeps each song's ID across catalogues, as the service does, and changes its title.
        private let keepsSongIDs: Bool

        init(paged: Bool = false, keepsSongIDs: Bool = false) {
            self.paged = paged
            self.keepsSongIDs = keepsSongIDs
        }

        func serve(_ publication: Int, available: Bool) {
            self.publication = publication
            self.available = available
        }

        func send(_ request: URLRequest) async throws -> HTTPResult {
            let headers = ["X-FST-Publication-Id": "\(publication)"]
            switch request.url?.path {
            case "/api/publication":
                return HTTPResult(status: 200, data: Data(#"{"contractVersion":1,"publicationId":\#(publication),"publishedScrapeId":\#(publication),"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8))
            case "/api/player/fixture-player-1":
                return HTTPResult(status: 200, data: Data(#"{"accountId":"fixture-player-1","displayName":"Fixture Player 1","totalScores":0,"scores":[]}"#.utf8), headers: headers)
            case "/api/songs":
                catalogueReads.append(publication)
                guard available else { throw URLError(.notConnectedToInternet) }
                if paged {
                    let songs = (1...240).map { i in
                        #"{"songId":"page-\#(i)","title":"Song \#(i)","artist":"Artist \#(i % 8)","year":\#(1980 + i % 40),"difficulty":{"guitar":3,"bass":2,"drums":3,"vocals":2,"proGuitar":4,"proBass":4}}"#
                    }
                    return HTTPResult(status: 200, data: Data("{\"count\":240,\"songs\":[\(songs.joined(separator: ","))]}".utf8), headers: headers)
                }
                let prefix = keepsSongIDs ? "fixture" : "fixture-\(publication)"
                let title = keepsSongIDs ? "Edition \(publication) Song" : "Fixture"
                let songs = (1...40).map { #"{"songId":"\#(prefix)-\#($0)","title":"\#(title) \#($0)","artist":"Fixture","difficulty":{"guitar":3,"bass":2}}"# }
                return HTTPResult(status: 200, data: Data("{\"count\":40,\"songs\":[\(songs.joined(separator: ","))]}".utf8), headers: headers)
            case "/api/shop": return HTTPResult(status: 200, data: Data(#"{"count":0,"songs":[]}"#.utf8), headers: headers)
            case "/api/player/fixture-player-1/rivals/all": return HTTPResult(status: 404, data: Data())
            default: throw FestivalAPIError.invalidResource
            }
        }
    }

    @Test("Songs skips hidden catalogue revisions and resumes its live list when it returns")
    func hiddenSongsReobservesLatestPublication() async throws {
        let transport = Catalogue()
        let origin = try #require(URL(string: "http://127.0.0.1:9"))
        let api = try FestivalAPI(baseURL: origin, transport: transport)
        let session = FestivalSession(factory: { api })
        let songs = UKSongsViewController(context: UKContext(session: session))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = songs
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        func shows(_ id: Int) -> Bool { songs.visibleSongs.first?.songId.hasPrefix("fixture-\(id)-") == true }
        try #require(await FrameTicker.wait(timeout: 8) { shows(7) } != nil)
        window.rootViewController = UIViewController()
        try #require(await FrameTicker.wait(timeout: 3) { !songs.isVisible } != nil)
        var observed = session.publicationRevision
        let observer = UKObservation { observed = session.publicationRevision }
        defer { observer.cancel() }
        for id in [8, 9] {
            await transport.serve(id, available: true)
            _ = try await session.refreshPublication()
            try #require(await FrameTicker.wait(timeout: 3) { observed == session.publicationRevision } != nil)
            #expect(!songs.refreshing && shows(7))
        }
        // The session stages each new catalogue once; the hidden page adds no read of its own.
        #expect(await transport.catalogueReads.filter { $0 != 7 } == [8, 9])
        window.rootViewController = songs
        try #require(await FrameTicker.wait(timeout: 8) { shows(9) && !songs.refreshing } != nil)
        await transport.serve(10, available: true)
        _ = try await session.refreshPublication()
        #expect(await FrameTicker.wait(timeout: 8) { shows(10) && !songs.refreshing } != nil)
    }

    @Test("Only a visible replacement arc opts into display-rate motion")
    func displayRateRequestEndsWithReload() async throws {
        let gate = UKReloadGate(key: 7, isLoading: false, prefersDisplayRateOnReload: true)
        let arc = try #require(descendants(of: gate).compactMap { $0 as? UKArcView }.first)
        #expect(!arc.prefersDisplayRate)
        gate.update(key: 8, isLoading: true)
        #expect(arc.prefersDisplayRate)
        gate.update(key: 8, isLoading: false)
        #expect(await FrameTicker.wait(timeout: 4) { !arc.prefersDisplayRate && !gate.contentView.accessibilityElementsHidden } != nil)
    }

    /// Songs per fixture category that make even a filtered first batch longer than the idle
    /// runway (`SuggestionsPaginationPolicy`), so nothing is appended until a test asks.
    private static let songsPastRunway = 40

    private func suggestionsHost(
        _ transport: Catalogue, navigation: Bool = false, fixedDisplayCount: Int? = nil
    ) throws -> (FestivalSession, UKSuggestionsViewController, UIWindow) {
        let origin = try #require(URL(string: "http://127.0.0.1:9"))
        let api = try FestivalAPI(baseURL: origin, transport: transport)
        let identity = try JSONDecoder().decode(SelectedPlayerIdentity.self, from: Data(#"{"accountId":"fixture-player-1","displayName":"Fixture Player 1"}"#.utf8))
        let session = FestivalSession(factory: { api }, debugSelectedPlayer: identity)
        let page = if let fixedDisplayCount {
            UKSuggestionsViewController(
                context: UKContext(session: session), fixedDisplayCount: fixedDisplayCount
            )
        } else {
            UKSuggestionsViewController(context: UKContext(session: session))
        }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = navigation ? UINavigationController(rootViewController: page) : page
        window.makeKeyAndVisible()
        return (session, page, window)
    }

    @Test("Suggestions binds the scrolling collection to the navigation bar from mount through reveal")
    func suggestionsTopEdgeTracksLoadedRows() async throws {
        guard #available(iOS 26.0, *) else { return }
        let (_, page, window) = try suggestionsHost(Catalogue(), navigation: true)
        defer { window.isHidden = true; window.rootViewController = nil }
        let list = try #require(descendants(of: page.view).compactMap { $0 as? UICollectionView }.first)
        window.layoutIfNeeded()
        #expect(page.contentScrollView(for: .top) === list, "Navigation must attach to the list while the first load is gated")
        try #require(await FrameTicker.wait(timeout: 6) {
            !list.isHidden && list.visibleCells.contains { $0 is UKSuggestionInitialBatchCell }
        } != nil)
        try await Task.sleep(for: .seconds(1))
        #expect(page.contentScrollView(for: .top) === list)
        #expect(list.topEdgeEffect.style == .soft && !list.topEdgeEffect.isHidden)
        list.traitOverrides.accessibilityContrast = .high
        list.updateTraitsIfNeeded()
        #expect(list.topEdgeEffect.style == .hard)
    }

    @Test("Songs and Settings configure a soft navigation edge on their scrollers")
    func songsAndSettingsUseSoftTopEdges() async throws {
        guard #available(iOS 26.0, *) else { return }
        let transport = UKHoldingPageTransport()
        defer { Task { await transport.finish() } }
        let origin = try #require(URL(string: "http://127.0.0.1:9"))
        let api = try FestivalAPI(baseURL: origin, transport: transport)
        let context = UKContext(session: FestivalSession(factory: { api }))
        let pages: [(UIViewController, String)] = [
            (UKSongsViewController(context: context), "fst.songs.list"),
            (UKSettingsViewController(context: context), "fst.settings.page.scroll"),
        ]
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
        )
        for (page, identifier) in pages {
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UINavigationController(rootViewController: page)
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            window.layoutIfNeeded()
            let scroll = try #require(descendants(of: page.view).first {
                $0.accessibilityIdentifier == identifier
            } as? UIScrollView)
            #expect(scroll.topEdgeEffect.style == .soft && !scroll.topEdgeEffect.isHidden)
            scroll.traitOverrides.accessibilityContrast = .high
            scroll.updateTraitsIfNeeded()
            #expect(scroll.topEdgeEffect.style == .hard)
            window.isHidden = true
        }
    }

    @Test("Shop and Band Rankings register a soft top edge from mount")
    func shopAndBandRankingsUseSoftTopEdgesAtMount() async throws {
        guard #available(iOS 26.0, *) else { return }
        let origin = try #require(URL(string: "http://127.0.0.1:9"))
        let transport = UKHoldingPageTransport()
        defer { Task { await transport.finish() } }
        let api = try FestivalAPI(baseURL: origin, transport: transport)
        let session = FestivalSession(factory: { api })
        let context = UKContext(session: session)
        let pages: [(UIViewController, String)] = [
            (UKShopViewController(context: context, pushed: true), "fst.shop.list"),
            (
                UKBandRankingsViewController(
                    context: context, bandType: BandType.duets.rawValue,
                    rankBy: BandRankingMetric.totalscore.rawValue, page: 1
                ),
                "fst.band-rankings.rows"
            ),
        ]
        for page in pages {
            let (controller, identifier) = page
            let scene = try #require(
                UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .first { $0.activationState == .foregroundActive }
            )
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UINavigationController(rootViewController: controller)
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            let list = try #require(
                descendants(of: controller.view).first {
                    ($0 as? UICollectionView)?.accessibilityIdentifier == identifier
                } as? UICollectionView
            )
            #expect(controller.contentScrollView(for: .top) === list)
            #expect(list.topEdgeEffect.style == .soft && !list.topEdgeEffect.isHidden)
            list.traitOverrides.accessibilityContrast = .high
            list.updateTraitsIfNeeded()
            #expect(list.topEdgeEffect.style == .hard)
            window.isHidden = true
        }
        await transport.finish()
    }

    @Test("Shop moves its soft top edge to a scrolling error state")
    func shopTopEdgeTracksScrollingErrorState() async throws {
        guard #available(iOS 26.0, *) else { return }
        let origin = try #require(URL(string: "http://127.0.0.1:9"))
        let api = try FestivalAPI(baseURL: origin, transport: UKFailingShopTransport())
        let session = FestivalSession(factory: { api })
        let page = UKShopViewController(context: UKContext(session: session), pushed: true)
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
        )
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UINavigationController(rootViewController: page)
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        try #require(await FrameTicker.wait(timeout: 6) {
            descendants(of: page.view).contains { $0 is UKServiceStatusView }
        } != nil)
        let list = try #require(
            descendants(of: page.view).first {
                ($0 as? UICollectionView)?.accessibilityIdentifier == "fst.shop.list"
            } as? UICollectionView
        )
        let status = try #require(
            descendants(of: page.view).compactMap { $0 as? UKServiceStatusView }.first
        )
        let scroller = try #require(
            descendants(of: status).compactMap { $0 as? UIScrollView }.first
        )
        #expect(page.contentScrollView(for: .top) === scroller)
        #expect(page.contentScrollView(for: .top) !== list)
        #expect(scroller.topEdgeEffect.style == .soft && !scroller.topEdgeEffect.isHidden)
        scroller.traitOverrides.accessibilityContrast = .high
        scroller.updateTraitsIfNeeded()
        #expect(scroller.topEdgeEffect.style == .hard)
    }

    @Test("The system top edge softens detail scrolled behind the Suggestions title")
    func suggestionsContentSoftensBeneathNavigation() async throws {
        guard #available(iOS 26.0, *) else { return }
        let (_, page, window) = try suggestionsHost(Catalogue(), navigation: true)
        defer { window.isHidden = true; window.rootViewController = nil }
        let list = try #require(descendants(of: page.view).compactMap { $0 as? UICollectionView }.first)
        let bar = try #require(page.navigationController?.navigationBar)
        try #require(await FrameTicker.wait(timeout: 6) {
            !list.isHidden && list.contentSize.height > list.bounds.height && !list.visibleCells.isEmpty
        } != nil)
        try await Task.sleep(for: .seconds(1))
        // A known high-frequency patch is easier to distinguish from the album-art background than text.
        let size = CGSize(width: 128, height: 22)
        let marker = UIImageView(image: UIGraphicsImageRenderer(size: size).image { context in
            for x in 0..<Int(size.width) {
                (x.isMultiple(of: 2) ? UIColor.white : UIColor.black).setFill()
                context.fill(CGRect(x: CGFloat(x), y: 0, width: 1, height: size.height))
            }
        })
        list.setContentOffset(CGPoint(x: 0, y: 200), animated: false)
        window.layoutIfNeeded()
        let barFrame = bar.convert(bar.bounds, to: window)
        let target = CGRect(x: list.convert(list.bounds, to: window).minX + 16, y: barFrame.midY - 11,
                            width: size.width, height: size.height)
        let hostCell = try #require(list.visibleCells.first { $0.convert($0.bounds, to: window).contains(CGPoint(x: target.midX, y: target.midY)) })
        marker.frame = hostCell.contentView.convert(target, from: window)
        marker.isAccessibilityElement = false
        hostCell.contentView.addSubview(marker)
        func darknessChanges() throws -> Double {
            let image = try #require(UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }.cgImage)
            let scale = CGFloat(image.width) / window.bounds.width
            let roi = target.applying(CGAffineTransform(scaleX: scale, y: scale))
            let crop = try #require(image.cropping(to: roi.integral))
            var data = [UInt8](repeating: 0, count: crop.width * crop.height)
            try data.withUnsafeMutableBytes { bytes in
                let context = try #require(CGContext(data: bytes.baseAddress, width: crop.width, height: crop.height,
                    bitsPerComponent: 8, bytesPerRow: crop.width, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue))
                context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
            }
            let stride = max(1, Int(scale.rounded()))
            var sum = 0, count = 0
            for y in 0..<crop.height {
                for x in stride..<crop.width {
                    let index = y * crop.width + x
                    sum += abs(Int(data[index]) - Int(data[index - stride]))
                    count += 1
                }
            }
            return Double(sum) / Double(count)
        }
        list.topEdgeEffect.isHidden = true
        try await Task.sleep(for: .milliseconds(500))
        let unfiltered = try darknessChanges()
        list.topEdgeEffect.isHidden = false
        try await Task.sleep(for: .milliseconds(500))
        let softened = try darknessChanges()
        #expect(unfiltered > 40, "The sharp control must be visible underneath the actual navigation bar")
        #expect(softened < unfiltered * 0.8, "Showing UIKit's edge must visibly attenuate the same scrolled pixels")
    }

    @Test("An open compact Suggestions list switches to wrapping category cards at AX5 and restores compact rows")
    func compactSuggestionsAdaptsToLiveTextSize() async throws {
        let (_, page, window) = try suggestionsHost(Catalogue())
        defer { window.isHidden = true; window.rootViewController = nil }
        for (size, compact) in [(UIContentSizeCategory.large, true), (.accessibilityExtraExtraExtraLarge, false), (.large, true)] {
            page.traitOverrides.preferredContentSizeCategory = size
            page.view.setNeedsLayout()
            page.view.layoutIfNeeded()
            let settled = await FrameTicker.wait(timeout: 5) {
                guard let list = self.descendants(of: page.view).compactMap({ $0 as? UICollectionView }).first else { return false }
                return (list.collectionViewLayout is UICollectionViewFlowLayout) == compact
                    && list.numberOfSections == (compact ? 3 : 2) && list.numberOfItems(inSection: 0) > 0
            }

            #expect(settled != nil, "Missing populated layout for \(size)")
        }
    }

    @Test("Appending at the old end keeps the same accessible Suggestions row under the reader")
    func appendKeepsReadingPosition() async throws {
        guard #available(iOS 17.4, *) else { return }
        let (_, page, window) = try suggestionsHost(
            Catalogue(paged: true), fixedDisplayCount: Self.songsPastRunway
        )
        defer { window.isHidden = true; window.rootViewController = nil }
        let list = try #require(descendants(of: page.view).compactMap { $0 as? UICollectionView }.first)
        try #require(await FrameTicker.wait(timeout: 8) {
            list.numberOfSections == 3 && list.numberOfItems(inSection: 1) == 0
                && list.contentSize.height > list.bounds.height * 2 && !list.visibleCells.isEmpty && painted(list)
        } != nil)
        let height = list.contentSize.height
        list.contentOffset.y = height - list.bounds.height + list.adjustedContentInset.bottom
        list.layoutIfNeeded()
        let anchor = try #require(descendants(of: list).compactMap { $0 as? UKSuggestionSongRowView }.first {
            let frame = $0.convert($0.bounds, to: list)
            return list.bounds.insetBy(dx: 4, dy: 80).contains(CGPoint(x: frame.midX, y: frame.midY))
        })
        func painted(_ view: UIView) -> Bool {
            var ancestor: UIView? = view
            while let current = ancestor {
                if current.isHidden || current.alpha < 0.99 || current.accessibilityElementsHidden
                    || (current.layer.presentation()?.opacity ?? current.layer.opacity) < 0.99
                    || !(current.layer.animationKeys() ?? []).isEmpty { return false }
                ancestor = current.superview
            }
            return view.window === window
        }
        try #require(await FrameTicker.wait(timeout: 8) { painted(anchor) } != nil)
        let y = list.contentOffset.y
        let name = try #require(anchor.accessibilityLabel)
        let position = anchor.convert(anchor.bounds, to: window).minY
        page.requestContinuation()
        try #require(await FrameTicker.wait(timeout: 8) {
            list.numberOfItems(inSection: 1) > 0 && list.contentSize.height > height + list.bounds.height
        } != nil)
        #expect(abs(list.contentOffset.y - y) <= 1)
        let after = anchor.convert(anchor.bounds, to: window).minY
        #expect(anchor.window === window && abs(after - position) <= 1, "Song y: \(position) -> \(after); list y: \(y) -> \(list.contentOffset.y)")
        #expect(anchor.isAccessibilityElement && anchor.accessibilityTraits.contains(.button) && anchor.accessibilityLabel == name)
    }

    @Test("The next grouped card can prefetch a page only after forward scrolling settles")
    func settledGroupedCardsPrefetchBeforeNextFlick() async throws {
        let key = SuggestionFilterSettings.storageKey
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: key)
        defaults.set(try SuggestionFilterSettings.defaults().encoded(), forKey: key)
        defer { defaults.set(saved, forKey: key) }
        let (_, page, window) = try suggestionsHost(
            Catalogue(paged: true), fixedDisplayCount: Self.songsPastRunway
        )
        defer { window.isHidden = true; window.rootViewController = nil }
        let list = try #require(descendants(of: page.view).compactMap { $0 as? UICollectionView }.first)
        try #require(await FrameTicker.wait(timeout: 8) {
            list.numberOfSections == 3 && list.numberOfItems(inSection: 1) == 0
                && list.superview?.isUserInteractionEnabled == true
                && list.visibleCells.contains { ($0 as? UKSuggestionInitialBatchCell)?.cards.count == 10 }
        } != nil)
        list.layoutIfNeeded()
        let batch = try #require(list.visibleCells.compactMap { $0 as? UKSuggestionInitialBatchCell }.first)
        let target = batch.cards[6].convert(batch.cards[6].bounds, to: list)
        let landing = target.minY + 40 - list.bounds.height + list.adjustedContentInset.bottom
        let lower = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
        try #require(
            lower - landing
                > SuggestionsPaginationPolicy.runway(
                    viewportHeight: list.bounds.height, projectedCoast: 0
                )
        )
        let early = batch.cards[4].convert(batch.cards[4].bounds, to: list)
        page.scrollViewWillBeginDragging(list)
        list.contentOffset.y = early.minY + 40 - list.bounds.height + list.adjustedContentInset.bottom
        page.scrollViewDidScroll(list)
        page.scrollViewDidEndDragging(list, willDecelerate: false)
        #expect(await FrameTicker.wait(timeout: 0.3) { list.numberOfItems(inSection: 1) > 0 } == nil)
        list.contentOffset.y = landing
        page.scrollViewDidScroll(list)
        page.scrollViewDidEndDecelerating(list)
        #expect(list.numberOfItems(inSection: 1) == 0)
        page.scrollViewWillBeginDragging(list)
        list.contentOffset.y -= 8
        page.scrollViewDidScroll(list)
        page.scrollViewDidEndDragging(list, willDecelerate: false)
        #expect(await FrameTicker.wait(timeout: 0.3) { list.numberOfItems(inSection: 1) > 0 } == nil)
        page.scrollViewWillBeginDragging(list)
        list.contentOffset.y = landing
        page.scrollViewDidScroll(list)
        page.scrollViewDidEndDragging(list, willDecelerate: true)
        #expect(list.numberOfItems(inSection: 1) == 0)
        page.scrollViewDidEndDecelerating(list)
        try #require(await FrameTicker.wait(timeout: 5) { list.numberOfItems(inSection: 1) > 0 } != nil)
        #expect(abs(list.contentOffset.y - landing) <= 1)
        #expect(descendants(of: batch.cards[6]).contains {
            $0.isAccessibilityElement && $0.accessibilityTraits.contains(.button) && $0.accessibilityLabel?.isEmpty == false
        })
    }

    @Test("A filtered compact first batch keeps its accessible cards while later categories get their own rows")
    func filteredContinuationKeepsItsOriginalCards() async throws {
        let key = SuggestionFilterSettings.storageKey
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: key)
        defer { defaults.set(saved, forKey: key) }
        var filter = SuggestionFilterSettings.defaults()
        for chart in Instrument.allCases where chart != .lead && chart != .bass {
            filter.setInstrumentEnabled(chart, enabled: false)
        }
        defaults.set(try filter.encoded(), forKey: key)
        let (_, page, window) = try suggestionsHost(
            Catalogue(paged: true), fixedDisplayCount: Self.songsPastRunway
        )
        defer { window.isHidden = true; window.rootViewController = nil }
        let list = try #require(descendants(of: page.view).compactMap { $0 as? UICollectionView }.first)
        func firstBatch() -> UKSuggestionInitialBatchCell? {
            list.visibleCells.compactMap { $0 as? UKSuggestionInitialBatchCell }.first
        }
        try #require(await FrameTicker.wait(timeout: 8) {
            guard let batch = firstBatch() else { return false }
            return (2..<SuggestionsViewModel.pageSize).contains(batch.cards.count)
                && list.numberOfItems(inSection: 1) == 0
                && list.superview?.isUserInteractionEnabled == true
        } != nil)
        let initial = try #require(firstBatch()).cards
        let anchor = try #require(descendants(of: initial[0]).compactMap { $0 as? UKSuggestionSongRowView }.first)
        let name = try #require(anchor.accessibilityLabel)
        page.requestContinuation()
        try #require(await FrameTicker.wait(timeout: 6) {
            list.numberOfItems(inSection: 1) > 0
        } != nil)
        let retained = try #require(firstBatch()).cards
        #expect(retained.elementsEqual(initial, by: { $0 === $1 }))
        #expect(anchor.window === window && anchor.isAccessibilityElement && anchor.accessibilityTraits.contains(.button))
        #expect(anchor.accessibilityLabel == name)
    }

    @Test("A failed replacement catalogue keeps the current mix until the replacement is complete")
    func failedReplacementKeepsCurrentMix() async throws {
        let transport = Catalogue(keepsSongIDs: true)
        let (session, page, window) = try suggestionsHost(transport)
        defer { window.isHidden = true; window.rootViewController = nil }
        let list = try #require(descendants(of: page.view).compactMap { $0 as? UICollectionView }.first)
        func containsRows(from publication: Int) -> Bool {
            page.view.layoutIfNeeded()
            return !list.isHidden && descendants(of: list).contains {
                $0 is UKSuggestionSongRowView && $0.accessibilityLabel?.contains("Edition \(publication) Song") == true
            }
        }
        try #require(await FrameTicker.wait(timeout: 5) { containsRows(from: 7) } != nil)
        await transport.serve(8, available: false)
        _ = try await session.refreshPublication()
        #expect(await transport.catalogueReads.contains(8), "The replacement must have been tried")
        // The old catalogue and scores still belong together, so they stay; nothing mixes in.
        #expect(await FrameTicker.wait(timeout: 1) { !containsRows(from: 7) || containsRows(from: 8) } == nil)
        await transport.serve(8, available: true)
        _ = try await session.refreshPublication()
        #expect(await FrameTicker.wait(timeout: 5) { containsRows(from: 8) && !containsRows(from: 7) } != nil)
    }

    @Test("Suggestions keeps its error and Retry in the same live viewport as the list")
    func suggestionsRetryFollowsHorizontalSafeArea() async throws {
        let transport = Catalogue()
        await transport.serve(7, available: false)
        let (_, page, window) = try suggestionsHost(transport)
        defer { window.isHidden = true; window.rootViewController = nil }
        try #require(await FrameTicker.wait(timeout: 5) {
            self.descendants(of: page.view).contains { $0.accessibilityIdentifier == "fst.service-status.retry" }
        } != nil)
        let state = try #require(descendants(of: page.view).compactMap { $0 as? UKServiceStatusView }.first)
        let list = try #require(descendants(of: page.view).first { $0.accessibilityIdentifier == "fst.suggestions.list" })
        let retry = try #require(descendants(of: state).first { $0.accessibilityIdentifier == "fst.service-status.retry" })
        for insets in [UIEdgeInsets(top: 0, left: 80, bottom: 0, right: 0), .init(top: 0, left: 0, bottom: 0, right: 80)] {
            page.additionalSafeAreaInsets = insets
            page.view.layoutIfNeeded()
            let safe = page.view.safeAreaLayoutGuide.layoutFrame
            for viewport in [list, state] {
                let frame = viewport.convert(viewport.bounds, to: page.view)
                #expect(abs(frame.minX - safe.minX) <= 1 && abs(frame.maxX - safe.maxX) <= 1)
            }
            #expect(safe.contains(retry.convert(retry.bounds, to: page.view)))
        }
    }

    @Test("A continuation slot updates its song, spoken chart and metadata while retaining the row and artwork view")
    func continuationSlotRebindsItsVisibleAndSpokenSong() throws {
        let context = UKContext(session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }))
        func item(_ id: String, _ instrument: Instrument, _ pct: String) throws -> SuggestionSongItem {
            let song = try JSONDecoder().decode(Song.self, from: Data("""
            {"songId":"\(id)","title":"Title \(id)","artist":"Artist \(id)"}
            """.utf8))
            return SuggestionSongItem(song: song, instrument: instrument, percentileDisplay: pct)
        }
        let old = try item("first", .lead, "Top 1%"), new = try item("next", .bass, "Top 20%")
        let cell = UKSuggestionContinuationCell(frame: CGRect(x: 0, y: 0, width: 370, height: 118))
        func bind(_ item: SuggestionSongItem, index: Int) {
            cell.bind(item, key: "pct_push", segment: .position(index: index, count: 2, columns: 1),
                      context: context, season: 9, instruments: [.bass, .lead])
            cell.layoutIfNeeded()
        }
        bind(old, index: 0)
        let control = try #require(cell.row)
        let artwork = try #require(descendants(of: control).first { $0 is UKArtworkTileView })
        bind(new, index: 1)
        #expect(cell.row === control && artwork.isDescendant(of: control))
        #expect(control.isAccessibilityElement && control.accessibilityTraits.contains(.button))
        #expect(control.accessibilityIdentifier == "fst.suggestions.row.\(new.id)")
        #expect(control.accessibilityLabel?.contains("Title next") == true)
        #expect(control.accessibilityLabel?.contains("20%") == true)
        #expect(control.accessibilityLabel?.contains("Title first") == false)
        let paintedText = descendants(of: control).compactMap { ($0 as? UILabel)?.text }
        #expect(paintedText.contains("Top 20%"))
        #expect(control.frame.minY == FestivalLeadingHairline.height)
        #expect(control.frame.maxY == cell.contentView.bounds.height - UKSuggestionInitialBatchCell.spacing)
    }

    @Test("Individually fitted continuation rows preserve the complete card's height and reading order")
    func compactContinuationPreservesCategoryGeometry() throws {
        let context = UKContext(session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }))
        let songs = try (1...3).map { i in
            let song = try JSONDecoder().decode(Song.self, from: Data("""
            {"songId":"fixture-\(i)","title":"Fixture \(i)","artist":"Artist \(i)","year":2024,"difficulty":{"guitar":4,"bass":3}}
            """.utf8))
            return SuggestionSongItem(song: song, instrument: .lead, stars: i + 2, percent: 91, percentileDisplay: "Top \(i)%")
        }
        for key in ["unplayed_Solo_Guitar", "unfc_Solo_Guitar", "pct_push_Solo_Guitar", "star_gains", "song_rival_spotlight", "other"] {
            let category = SuggestionCategory(key: key, title: "Suggestions", description: "A measured heading that wraps on a compact page.",
                                              type: .unplayed, instrument: nil, songs: songs)
            let card = UKSuggestionCardView(category: category, context: context, currentSeason: 9, visibleInstruments: [.lead, .bass], defersArtwork: true)
            for width: CGFloat in [370, 310] {
                let expected = UKSelfSizing.fittingHeight(of: card, width: width)
                card.frame = CGRect(x: 0, y: 0, width: width, height: expected)
                card.layoutIfNeeded()
                let heading = UKSelfSizing.fittingHeight(of: UKSuggestionCardView.makeHeading(for: category), width: width - 8)
                var height = heading + 8
                let referenceRows = descendants(of: card).compactMap { $0 as? UKSuggestionSongRowView }
                #expect(referenceRows.map(\.accessibilityIdentifier) == songs.map { "fst.suggestions.row.\($0.id)" })
                for (i,song) in songs.enumerated() {
                    if i != 0 { height += FestivalLeadingHairline.height }
                    let row = UKSuggestionContinuationCell.makeRow(song, key: key, context: context, season: 9, instruments: [.lead, .bass])
                    let measured = UKSuggestionContinuationCell.fittedBody(of: row, width: width)
                    #expect(abs(measured - referenceRows[i].bounds.height) <= 1, "\(key): \(measured) vs \(referenceRows[i].bounds.height)")
                    height += measured
                }
                #expect(abs(height - expected) <= 1, "\(key) at \(width): \(height) vs \(expected)")
            }
        }
    }

    @Test("Mounting the first compact Suggestions batch preserves individual heights without demanding offscreen covers")
    func initialSuggestionsBatchDemandsOnlyTheShownCard() async throws {
        let data = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData {
            _ in UIColor.systemBlue.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let session = try fixtureSession(artwork: UKArtworkPrefetchFixtureTransport(data: data))
        func card(_ id: String) throws -> UKSuggestionCardView {
            let song = try JSONDecoder().decode(Song.self, from: Data("""
                {"songId":"\(id)","title":"Fixture \(id)","artist":"Fixture artist","albumArt":"/__fixture__/art/\(id).png"}
                """.utf8))
            let category = SuggestionCategory(key: id, title: id, description: "Fixture description", type: .unplayed,
                                              instrument: nil, songs: [SuggestionSongItem(song: song)])
            return UKSuggestionCardView(category: category, session: session, defersArtwork: true)
        }
        let top = try card("first")
        let bottom = try card("second")
        let cell = UKSuggestionInitialBatchCell(frame: CGRect(x: 0, y: 0, width: 370, height: 1))
        cell.show([top, bottom])
        let proposed = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
        proposed.size = cell.bounds.size
        let fit = cell.preferredLayoutAttributesFitting(proposed)
        cell.bounds.size = fit.size
        cell.layoutIfNeeded()
        #expect(top.frame.height == UKSelfSizing.fittingHeight(of: top, width: 370))
        #expect(bottom.frame.minY == top.frame.maxY + UKSuggestionInitialBatchCell.spacing)
        #expect(bottom.frame.maxY == fit.size.height)
        top.beginDeferredArtwork()
        let first = "/__fixture__/art/first.png", second = "/__fixture__/art/second.png"
        for _ in 0..<100 {
            if session.cachedArtwork(raw: first, maxPixels: 132) != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(session.cachedArtwork(raw: first, maxPixels: 132) != nil)
        #expect(session.cachedArtwork(raw: second, maxPixels: 132) == nil)
        let single = UKSuggestionCell()
        single.show(bottom)
        cell.prepareForReuse()
        #expect(bottom.superview === single.contentView)
        #expect(top.superview == nil)
    }

    @Test("A covered page blocks speculation but not a visible tile's own artwork load")
    func coveredPageStillLoadsVisibleTile() async throws {
        let data = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData {
            _ in UIColor.systemBlue.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let transport = UKArtworkPrefetchFixtureTransport(data: data)
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!, transport: transport
        )
        let session = FestivalSession(
            factory: { client }, artwork: ArtworkCache(transport: transport)
        )
        FestivalSheetCoverage.shared.begin()
        defer { FestivalSheetCoverage.shared.end() }
        #expect(!UKThumbnailArtworkPolicy.current(visible: true).mayLoad)

        let raw = "/__fixture__/art/visible-covered-tile.png"
        let tile = UKArtworkTileView(size: 44)
        tile.configure(raw: raw, session: session)
        for _ in 0..<100 {
            if session.cachedArtwork(raw: raw, maxPixels: 132) != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(session.cachedArtwork(raw: raw, maxPixels: 132) != nil)
        let shown = descendants(of: tile).compactMap { $0 as? UIImageView }
            .first { !$0.isHidden && $0.image != nil }
        #expect(shown != nil, "Visible artwork did not acquire the speculative policy")
    }

    @Test("A tile configured after prefetch draws immediately without an artwork spinner")
    func prefetchedTileShowsItsCachedImageWithoutSpinning() async throws {
        let data = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData {
            _ in UIColor.systemPurple.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let transport = UKArtworkPrefetchFixtureTransport(data: data)
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!, transport: transport
        )
        let session = FestivalSession(
            factory: { client }, artwork: ArtworkCache(transport: transport)
        )
        let raw = "/__fixture__/art/prefetched-tile.png"
        let policy = ArtworkPlaybackPolicy(
            activeScene: true, visiblePage: true, reduceMotion: false,
            disableAnimation: false, reduceTransparency: false, saveData: false,
            lowPower: false, artCount: 1
        )
        #expect(session.prefetchArtwork(
            raw: raw, maxPixels: 132, policy: policy, owner: UUID()
        ) != nil)
        for _ in 0..<100 {
            if session.cachedArtwork(raw: raw, maxPixels: 132) != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(session.cachedArtwork(raw: raw, maxPixels: 132) != nil)

        #if DEBUG
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        #endif
        let tile = UKArtworkTileView(size: 44)
        tile.configure(raw: raw, session: session)
        let arcs = descendants(of: tile).compactMap { $0 as? UKArcView }
        #expect(arcs.count == 1)
        let arc = try #require(arcs.first)
        let shown = descendants(of: tile).compactMap { $0 as? UIImageView }
            .first { !$0.isHidden && $0.image != nil }
        #expect(shown != nil)
        #expect(arc.isHidden)
        #expect(descendants(of: tile).allSatisfy { !($0 is UIActivityIndicatorView) })
        #if DEBUG
        #expect(UIKitLayoutCostProbe.summary.contains("artwork_spinner_starts=0"))
        #endif
        expectDecorative(tile)
    }

    @Test("An equal Songs binding retries artwork after its first load fails")
    func equalSongsBindingRetriesFailedArtwork() async throws {
        let data = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData {
            _ in UIColor.systemBlue.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let transport = UKArtworkRetryFixtureTransport(data: data)
        let session = try fixtureSession(artwork: transport)
        let song = try JSONDecoder().decode(Song.self, from: Data("""
            {
              "songId": "fixture-artwork-retry",
              "title": "Artwork Retry",
              "artist": "Fixture Artist",
              "year": 2026,
              "durationSeconds": 180,
              "albumArt": "/__fixture__/art/retry-row.png"
            }
            """.utf8))
        var input = UKSongRowInput(song: song, session: session)
        input.allowsArtwork = true
        let cell = UKSongRowCell()
        #if DEBUG
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        #endif

        cell.configure(input, width: 360)
        let tile = try #require(descendants(of: cell.row).compactMap {
            $0 as? UKArtworkTileView
        }.first)
        let arc = try #require(descendants(of: tile).compactMap { $0 as? UKArcView }.first)
        var failed = false
        for _ in 0..<100 {
            let failureVisible = descendants(of: tile).compactMap { $0 as? UIImageView }
                .contains { !$0.isHidden && $0.image != nil }
            if await transport.requestCount == 1, arc.isHidden, failureVisible {
                failed = true
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(failed)
        #if DEBUG
        #expect(UIKitLayoutCostProbe.snapshot.songRowConfigures == 1)
        #endif

        cell.prepareForReuse()
        cell.configure(input, width: 360)
        var retried = false
        for _ in 0..<100 {
            if await transport.requestCount == 2,
               session.cachedArtwork(raw: "/__fixture__/art/retry-row.png", maxPixels: 132) != nil,
               descendants(of: tile).compactMap({ $0 as? UIImageView }).contains(where: {
                   !$0.isHidden && $0.image != nil
               }) {
                retried = true
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(retried)
        #if DEBUG
        #expect(UIKitLayoutCostProbe.snapshot.songRowConfigures == 1)
        #endif
    }

    @Test("A loading tile builds one small shared arc and no system activity indicator")
    func loadingTileUsesOneDecorativeSharedArc() throws {
        let transport = UKArtworkHoldingFixtureTransport()
        let session = try fixtureSession(artwork: transport)
        let tile = UKArtworkTileView(size: 44)
        tile.configure(raw: "/__fixture__/art/held-loading.png", session: session)

        let arcs = descendants(of: tile).compactMap { $0 as? UKArcView }
        #expect(arcs.count == 1)
        let arc = try #require(arcs.first)
        #expect(!arc.isHidden)
        #expect(arc.bounds.width == FestivalArcMetrics.small.diameter)
        #expect(arc.bounds.height == FestivalArcMetrics.small.diameter)
        tile.bounds.size = CGSize(width: 72, height: 54)
        tile.setNeedsLayout()
        tile.layoutIfNeeded()
        #expect(arc.center == CGPoint(x: tile.bounds.midX, y: tile.bounds.midY))
        #expect(arc.bounds.size == CGSize(width: FestivalArcMetrics.small.diameter, height: FestivalArcMetrics.small.diameter))
        #expect(descendants(of: tile).allSatisfy { !($0 is UIActivityIndicatorView) })
        expectDecorative(tile)
    }

    @Test("Showing a loading tile twice changes no hierarchy or animation")
    func repeatedLoadingStateKeepsOneArcAndAnimation() throws {
        let transport = UKArtworkHoldingFixtureTransport()
        let session = try fixtureSession(artwork: transport)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 120, height: 120))
        let tile = UKArtworkTileView(size: 44)
        let raw = "/__fixture__/art/held-reuse.png"
        window.addSubview(tile)
        window.isHidden = false
        #if DEBUG
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        #endif
        tile.configure(raw: raw, session: session)
        window.layoutIfNeeded()
        let before = hierarchyState(of: tile)
        tile.configure(raw: raw, session: session)
        let after = hierarchyState(of: tile)
        #expect(after == before)
        #expect(tile.subviews.count == 3)
        #if DEBUG
        #expect(UIKitLayoutCostProbe.summary.contains("artwork_spinner_starts=1"))
        #endif
        let arc = try #require(descendants(of: tile).compactMap { $0 as? UKArcView }.first)
        #expect((arc.layer.sublayers ?? []).compactMap { $0.animation(forKey: "spin") }.count
            == (DebugAnimationOverride.stillBackground ? 0 : 1))
        tile.removeFromSuperview()
        #expect(spinAnimation(in: arc) == nil)
        let detached = hierarchyState(of: tile)
        #expect(detached.views == after.views && detached.sublayers == after.sublayers)
        window.addSubview(tile)
        let reattached = hierarchyState(of: tile)
        #expect(reattached.views == after.views && reattached.sublayers == after.sublayers)
        #expect((spinAnimation(in: arc) != nil) == !DebugAnimationOverride.stillBackground)
        window.isHidden = true
    }

    @Test("Tiles created at different times keep the shared wall-clock phase")
    func staggeredLoadingTilesUseTheSameArcPhase() async throws {
        let transport = UKArtworkHoldingFixtureTransport()
        let session = try fixtureSession(artwork: transport)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 160, height: 160))
        let first = UKArtworkTileView(size: 44)
        first.configure(raw: "/__fixture__/art/held-first.png", session: session)
        window.addSubview(first)
        try await Task.sleep(for: .milliseconds(170))
        let second = UKArtworkTileView(size: 44)
        second.configure(raw: "/__fixture__/art/held-second.png", session: session)
        window.addSubview(second)
        defer { window.isHidden = true; window.rootViewController = nil }

        let arcs = try [first, second].map { tile in
            try #require(descendants(of: tile).compactMap { $0 as? UKArcView }.first)
        }
        let expected = FestivalArcMetrics.angle(at: Date.timeIntervalSinceReferenceDate)
        if DebugAnimationOverride.stillBackground {
            #expect(arcs.allSatisfy { spinAnimation(in: $0) == nil })
            return
        }
        let mediaTime = CACurrentMediaTime()
        for arc in arcs {
            let animation = try #require(spinAnimation(in: arc) as? CABasicAnimation)
            let layer = try #require(arc.layer.sublayers?.first {
                $0.animation(forKey: "spin") != nil
            })
            let elapsed = layer.convertTime(mediaTime, from: nil) - animation.beginTime
            let phase = elapsed.truncatingRemainder(dividingBy: animation.duration)
                / animation.duration * 360
            #expect(animation.beginTime > 0)
            #expect(abs((phase - expected).remainder(dividingBy: 360)) < 6)
        }
    }

    @Test("A tile arc pauses for an inactive scene and restarts in phase")
    func loadingTileArcRefreshesAcrossSceneActivity() throws {
        let transport = UKArtworkHoldingFixtureTransport()
        let session = try fixtureSession(artwork: transport)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 120, height: 120))
        let tile = UKArtworkTileView(size: 44)
        tile.configure(raw: "/__fixture__/art/held-scene.png", session: session)
        window.addSubview(tile)
        let arc = try #require(descendants(of: tile).compactMap { $0 as? UKArcView }.first)
        defer { window.isHidden = true; window.rootViewController = nil }

        arc.refreshAnimation(sceneActive: false)
        #expect(spinAnimation(in: arc) == nil)
        arc.refreshAnimation(sceneActive: true)
        let resumed = spinAnimation(in: arc) as? CABasicAnimation
        #expect((resumed != nil) == !DebugAnimationOverride.stillBackground)
        if let resumed {
            let layer = try #require(arc.layer.sublayers?.first {
                $0.animation(forKey: "spin") != nil
            })
            let expected = FestivalArcMetrics.angle(at: Date.timeIntervalSinceReferenceDate)
            let elapsed = layer.convertTime(CACurrentMediaTime(), from: nil) - resumed.beginTime
            let phase = elapsed.truncatingRemainder(dividingBy: resumed.duration)
                / resumed.duration * 360
            #expect(abs((phase - expected).remainder(dividingBy: 360)) < 6)
        }
    }

    @Test("Songs' held-cover row paints the small arc in a hosted snapshot")
    func songsRowHostedSnapshotPaintsLoadingArc() throws {
        let transport = UKArtworkHoldingFixtureTransport()
        let session = try fixtureSession(artwork: transport)
        let song = try JSONDecoder().decode(Song.self, from: Data("""
            {
              "songId": "fixture-loading-song",
              "title": "Fixture Loading Song",
              "artist": "Fixture Artist",
              "year": 2026,
              "durationSeconds": 180,
              "albumArt": "/__fixture__/art/held-row.png"
            }
            """.utf8))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 180))
        let row = UKSongRowView()
        row.configure(
            UKSongRowInput(song: song, instrument: nil, session: session),
            width: 366, traits: .init(userInterfaceStyle: .dark),
            guideExample: .instrumentIcons([])
        )
        let height = row.height(forWidth: 366)
        row.frame = CGRect(x: 0, y: 0, width: 366, height: height)
        window.addSubview(row)
        row.layoutIfNeeded()
        defer { window.isHidden = true; window.rootViewController = nil }

        let tile = try #require(descendants(of: row).compactMap {
            $0 as? UKArtworkTileView
        }.first)
        let arc = try #require(descendants(of: tile).compactMap { $0 as? UKArcView }.first)
        #expect(!arc.isHidden)
        #expect(abs(arc.center.x - tile.bounds.midX) < 1)
        #expect(abs(arc.center.y - tile.bounds.midY) < 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: row.bounds, format: format).image { context in
            row.layer.render(in: context.cgContext)
        }
        let bright = brightPixels(in: image, inside: tile.convert(tile.bounds, to: row))
        #expect(bright > 20, "The Songs held-cover snapshot did not paint the white arc")
    }

    @Test("A tile stays decorative through no-art, loading and failure states")
    func everyArtworkTileStateIsDecorative() async throws {
        let unavailable = try fixtureSession(artwork: UKArtworkFailingFixtureTransport())
        let noArt = UKArtworkTileView(size: 44)
        noArt.configure(raw: nil, session: unavailable)
        expectDecorative(noArt)
        #expect(descendants(of: noArt).compactMap { $0 as? UKArcView }.first?.isHidden == true)

        let held = try fixtureSession(artwork: UKArtworkHoldingFixtureTransport())
        let loading = UKArtworkTileView(size: 44)
        loading.configure(raw: "/__fixture__/art/held-accessibility.png", session: held)
        expectDecorative(loading)

        let failed = UKArtworkTileView(size: 44)
        failed.configure(raw: "/__fixture__/art/failed-accessibility.png", session: unavailable)
        for _ in 0..<100 {
            let arc = descendants(of: failed).compactMap { $0 as? UKArcView }.first
            if arc?.isHidden == true { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(descendants(of: failed).compactMap { $0 as? UKArcView }.first?.isHidden == true)
        #expect(descendants(of: failed).compactMap { $0 as? UIImageView }.contains {
            !$0.isHidden && $0.image != nil
        })
        expectDecorative(failed)
    }

    @Test("The shipping card is tint, content and rim without an effect view")
    func shippingStructureHasNoEffectView() {
        let card = UKCardView()
        #expect(card.subviews.count == 3)
        #expect(card.subviews.contains(card.contentView))
        #expect(card.subviews.contains { $0 is UKRimView })
        #expect(descendants(of: card).allSatisfy { !($0 is UIVisualEffectView) })
        #expect(layerCount(card.layer, includeMask: true) == 5)
    }

    @Test("The normal and system Increase Contrast surfaces keep the approved tint and rim")
    func translucentStatesKeepTintAndRim() {
        let key = CardBackgroundOpacity.storageKey
        let saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        defer {
            UserDefaults.standard.set(saved, forKey: key)
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        }
        let normal = UKCardView()
        normal.applySurface(increasedContrast: true)
        expectSurface(normal, tint: UKCardView.tint(increasedContrast: true),
                      rimTop: UKCardView.rimColor, rimBottom: UKCardView.rimColor)

        let card = UKCardView(segment: FestivalGroupSegment(isFirst: false, isLast: false))
        expectSurface(card, tint: UKCardView.tint(increasedContrast: false),
                      rimTop: UKCardView.rimColor, rimBottom: UKCardView.rimColor)
    }

    @Test("The in-app accessibility fallbacks keep the opaque card and border")
    func appAccessibilityFallbackIsOpaque() {
        let keys = ["fst.accessibility.lessTransparency", "fst.accessibility.moreContrast"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (index, key) in keys.enumerated() {
                if let value = saved[index] { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        }

        for key in keys {
            keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
            UserDefaults.standard.set(true, forKey: key)
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
            expectSurface(UKCardView(), tint: BrandUIColors.cardBackground,
                          rimTop: BrandUIColors.borderSubtle, rimBottom: BrandUIColors.borderSubtle)
        }
    }

    @Test("Primary and secondary text clear WCAG AA over the brightest dimmed artwork")
    func textClearsContrastWorstCase() throws {
        let surfaces = [
            (UKCardView.tint(increasedContrast: false), BackdropPresentation.dimming(
                appMoreContrast: false, systemIncreased: false
            )),
            (UKCardView.tint(increasedContrast: true), BackdropPresentation.dimming(
                appMoreContrast: false, systemIncreased: true
            )),
            (BrandUIColors.surfaceFrosted, BackdropPresentation.dimming(
                appMoreContrast: false, systemIncreased: false
            )),
            (BrandUIColors.surfaceFrosted, BackdropPresentation.dimming(
                appMoreContrast: false, systemIncreased: true
            )),
        ]
        for (tint, dimming) in surfaces {
            let artwork = try #require(composite(tint, over: (1 - dimming, 1 - dimming, 1 - dimming)))
            for text in [BrandUIColors.textPrimary, BrandUIColors.textSecondary] {
                let foreground = try #require(rgb(text))
                #expect(contrast(foreground, artwork) >= 4.5)
                #expect(contrast(foreground, artwork) >= 3, "The large-text threshold also clears")
            }
        }
    }

    private func expectSurface(
        _ card: UKCardView, tint: UIColor, rimTop: UIColor, rimBottom: UIColor
    ) {
        let fill = card.subviews.first { $0 !== card.contentView && !($0 is UKRimView) }
        let rim = card.subviews.compactMap { $0 as? UKRimView }.first
        expectEqual(fill?.backgroundColor, tint)
        // One bordered layer in one colour: no gradient and no mask (owner, 2026-11-27).
        #expect(rimTop == rimBottom)
        #expect(rim?.layer.sublayers?.count == 1)
        #expect(rim?.layer.sublayers?.allSatisfy { !($0 is CAGradientLayer) && $0.mask == nil } == true)
        let border = rim?.layer.sublayers?.first?.borderColor.map { UIColor(cgColor: $0) }
        expectEqual(border, rimTop)
    }

    private func expectEqual(_ actual: UIColor?, _ expected: UIColor) {
        guard let actual else {
            #expect(actual != nil)
            return
        }
        var actualRed: CGFloat = 0, actualGreen: CGFloat = 0, actualBlue: CGFloat = 0, actualAlpha: CGFloat = 0
        var expectedRed: CGFloat = 0, expectedGreen: CGFloat = 0, expectedBlue: CGFloat = 0, expectedAlpha: CGFloat = 0
        actual.getRed(&actualRed, green: &actualGreen, blue: &actualBlue, alpha: &actualAlpha)
        expected.getRed(&expectedRed, green: &expectedGreen, blue: &expectedBlue, alpha: &expectedAlpha)
        for (left, right) in zip(
            [actualRed, actualGreen, actualBlue, actualAlpha],
            [expectedRed, expectedGreen, expectedBlue, expectedAlpha]
        ) {
            #expect(abs(left - right) < 0.002)
        }
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants(of:))
    }

    private func layerCount(_ layer: CALayer, includeMask: Bool) -> Int {
        var count = 1
        count += (layer.sublayers ?? []).reduce(0) { $0 + layerCount($1, includeMask: includeMask) }
        if includeMask, let mask = layer.mask { count += layerCount(mask, includeMask: includeMask) }
        return count
    }

    private func composite(_ foreground: UIColor, over background: (Double, Double, Double)) -> (Double, Double, Double)? {
        guard let color = rgb(foreground) else { return nil }
        var alpha: CGFloat = 1
        foreground.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        return (
            color.0 * Double(alpha) + background.0 * Double(1 - alpha),
            color.1 * Double(alpha) + background.1 * Double(1 - alpha),
            color.2 * Double(alpha) + background.2 * Double(1 - alpha)
        )
    }

    private func rgb(_ color: UIColor) -> (Double, Double, Double)? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        return (red, green, blue)
    }

    private func contrast(_ first: (Double, Double, Double), _ second: (Double, Double, Double)) -> Double {
        func luminance(_ color: (Double, Double, Double)) -> Double {
            func channel(_ value: Double) -> Double {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(color.0) + 0.7152 * channel(color.1) + 0.0722 * channel(color.2)
        }
        let firstLight = luminance(first), secondLight = luminance(second)
        return (max(firstLight, secondLight) + 0.05) / (min(firstLight, secondLight) + 0.05)
    }

    private func fixtureSession(artwork: any HTTPTransport) throws -> FestivalSession {
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!, transport: artwork
        )
        return FestivalSession(factory: { client }, artwork: ArtworkCache(transport: artwork))
    }

    private func expectDecorative(_ tile: UKArtworkTileView) {
        #expect(!tile.isAccessibilityElement)
        #expect(tile.accessibilityElementsHidden)
    }

    private struct HierarchyState: Equatable {
        let views: Int
        let sublayers: Int
        let animations: Int
    }

    private func hierarchyState(of view: UIView) -> HierarchyState {
        let views = [view] + descendants(of: view)
        let layers = views.map(\.layer).flatMap(descendantLayers)
        return HierarchyState(
            views: views.count,
            sublayers: layers.count - 1,
            animations: layers.reduce(0) { $0 + ($1.animationKeys()?.count ?? 0) }
        )
    }

    private func descendantLayers(of layer: CALayer) -> [CALayer] {
        [layer] + (layer.sublayers ?? []).flatMap(descendantLayers)
    }

    private func spinAnimation(in arc: UKArcView) -> CAAnimation? {
        arc.layer.sublayers?.compactMap { $0.animation(forKey: "spin") }.first
    }

    private func brightPixels(in image: UIImage, inside rect: CGRect) -> Int {
        guard let source = image.cgImage,
              let data = source.dataProvider?.data
        else { return 0 }
        let bytes = CFDataGetBytePtr(data)
        let length = CFDataGetLength(data)
        let bytesPerPixel = 4
        let rowBytes = source.bytesPerRow
        let xRange = max(0, Int(rect.minX))..<min(source.width, Int(rect.maxX.rounded(.up)))
        let yRange = max(0, Int(rect.minY))..<min(source.height, Int(rect.maxY.rounded(.up)))
        var bright = 0
        for y in yRange {
            for x in xRange {
                let offset = y * rowBytes + x * bytesPerPixel
                guard offset + 3 < length, let bytes else { continue }
                if bytes[offset] > 200, bytes[offset + 1] > 200, bytes[offset + 2] > 200 {
                    bright += 1
                }
            }
        }
        return bright
    }
}
#endif
