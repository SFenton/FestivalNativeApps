#if DEBUG && os(iOS)
@testable import FestivalCore
import Testing
import UIKit
@testable import FestivalUI

// MARK: - Fixtures

private actor UKAdaptationTransport: HTTPTransport {
    private let bands: Data?
    private let paths: (image: Data, text: Data)?
    private let shop: (offers: Data, catalogue: Data)?
    private var holdingShop: Bool
    private var shopWaiters: [CheckedContinuation<Void, Never>] = []
    private var shopReads = 0
    private var requests: [String] = []

    init(
        bands: Data? = nil, paths: (image: Data, text: Data)? = nil,
        shop: (offers: Data, catalogue: Data)? = nil, holdsShop: Bool = false
    ) {
        self.bands = bands
        self.paths = paths
        self.shop = shop
        holdingShop = holdsShop
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true, let url = request.url else { throw FestivalAPIError.invalidResource }
        if url.path != "/api/publication" { requests.append(url.path) }
        let data: Data
        switch url.path {
        case "/api/publication":
            data = Data(#"{"contractVersion":1,"publicationId":1,"publishedScrapeId":1,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8)
        case "/api/shop":
            shopReads += 1
            if holdingShop {
                await withCheckedContinuation { shopWaiters.append($0) }
            }
            data = shop?.offers ?? Data(#"{"count":0,"songs":[]}"#.utf8)
        case "/api/songs":
            guard let shop else { throw FestivalAPIError.invalidResource }
            data = shop.catalogue
        case "/api/leaderboard/adaptation/bands/all":
            data = bands ?? Data(#"{"songId":"adaptation","bands":[]}"#.utf8)
        case "/api/paths/adaptation/Solo_Guitar/expert":
            guard let paths else { throw FestivalAPIError.invalidResource }
            data = paths.image
        case "/api/paths/adaptation/Solo_Guitar/expert/data":
            guard let paths else { throw FestivalAPIError.invalidResource }
            data = paths.text
        default:
            guard url.path.hasPrefix("/api/leaderboard/adaptation/"),
                  let instrument = Instrument(rawValue: url.lastPathComponent) else {
                throw FestivalAPIError.invalidResource
            }
            data = Data(#"{"songId":"adaptation","instrument":"\#(instrument.rawValue)","count":0,"totalEntries":0,"entries":[]}"#.utf8)
        }
        return HTTPResult(status: 200, data: data, headers: ["X-FST-Publication-Id": "1"])
    }

    func heldShopReads() -> Int { shopReads }

    func recordedRequests() -> [String] { requests }

    func releaseShop() {
        holdingShop = false
        let pending = shopWaiters
        shopWaiters.removeAll()
        pending.forEach { $0.resume() }
    }
}

// MARK: - Native UIKit adaptation

@MainActor
@Suite("UIKit native adaptation regressions", .serialized)
struct UKAdaptationRegressionTests {
    private let landscape = CGSize(width: 951, height: 669)
    private let portrait = CGSize(width: 669, height: 951)
    private let verticalFold = CGRect(x: 455, y: 0, width: 40, height: 669)
    private let horizontalFold = CGRect(x: 0, y: 465, width: 669, height: 20)

    @Test("T1634: mounted Shop list rows meet at the book fold, not flat, without refetching")
    func shopListColumnsMeetAtTheHingeOnlyInBookPose() async throws {
        let (window, owner) = host(landscape)
        defer { window.isHidden = true }
        let shell = UKRootViewController()
        shell.layout = flat(landscape)
        shell.layoutOverride = shell.layout
        shell.shellState.layout = shell.layout
        shell.view = UIView(frame: owner.view.bounds)
        owner.addChild(shell)
        owner.view.addSubview(shell.view)
        shell.didMove(toParent: owner)
        let transport = UKAdaptationTransport(shop: shopFixture())
        let api = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:9")), transport: transport)
        let context = UKContext(session: FestivalSession(factory: { api })).with { $0.shell = shell.shellState }
        let page = UKShopViewController(context: context, pushed: false)
        // Compact traits select the real native List without writing the process-wide saved preference.
        // The shell still publishes the regular Duo layout that owns the two-column decision.
        page.traitOverrides.horizontalSizeClass = .compact
        shell.addChild(page)
        shell.view.addSubview(page.view)
        page.view.frame = shell.view.bounds
        page.didMove(toParent: shell)
        page.viewWillAppear(false)
        page.view.layoutIfNeeded()
        defer {
            page.viewWillDisappear(false)
            page.willMove(toParent: nil)
            page.view.removeFromSuperview()
            page.removeFromParent()
        }
        let identifiers = ["fst.shop.song.fixture-orbit", "fst.shop.song.fixture-pulse"]
        let collection = try #require(find(UICollectionView.self, in: page.view).first {
            $0.accessibilityIdentifier == "fst.shop.list"
        })
        func rows() -> [UKSongRowCell] {
            return collection.visibleCells.compactMap { cell -> (IndexPath, UKSongRowCell)? in
                guard let row = cell as? UKSongRowCell, let path = collection.indexPath(for: cell) else { return nil }
                return (path, row)
            }.sorted { $0.0.item < $1.0.item }.map(\.1)
        }
        func loadedRows() -> Bool {
            let mounted = rows()
            return mounted.count == 2 && identifiers.allSatisfy { identifier in
                mounted.contains { self.identified(identifier, in: $0) != nil }
            }
        }
        try await waitUntil { loadedRows() } layout: { page.view.layoutIfNeeded() }
        let mounted = rows()
        let leading = try #require(mounted.first)
        let trailing = try #require(mounted.last)
        let identities = [ObjectIdentifier(leading), ObjectIdentifier(trailing)]
        let reads = await transport.recordedRequests()
        #expect(reads.contains("/api/shop") && reads.contains("/api/songs"))
        #expect(leading !== trailing)
        #expect(find(UKShopGridCell.self, in: page.view).isEmpty)
        #expect(identified(identifiers[0], in: leading)?.accessibilityTraits.contains(.button) == true)
        #expect(identified(identifiers[1], in: trailing)?.accessibilityTraits.contains(.button) == true)
        func gutter() -> CGFloat {
            (leading.convert(leading.bounds, to: window).maxX
                + trailing.convert(trailing.bounds, to: window).minX) / 2
        }
        #expect(abs(gutter() - landscape.width / 2) < 1.5)
        #expect(abs(leading.frame.minY - trailing.frame.minY) < 1)
        #expect(abs(leading.frame.width - trailing.frame.width) < 1.5)
        let fold = CGRect(x: 420, y: 0, width: 30, height: landscape.height)
        let book = DeviceLayout.resolve(LayoutSignals(
            size: landscape, widthClass: .regular, hinge: .partiallyOpen, divisions: [fold], hinges: [fold]
        ))
        shell.layout = book
        shell.layoutOverride = book
        shell.shellState.layout = book
        page.view.setNeedsLayout()
        page.view.layoutIfNeeded()
        (collection as? UKScrollReflowCollectionView)?.ukCancelHorizontalScrollReflow()
        let settled = await FrameTicker.wait(timeout: 5) {
            collection.layoutIfNeeded()
            return abs(gutter() - fold.midX) < 1.5
        }
        try #require(settled != nil)
        #expect(abs(leading.convert(leading.bounds, to: window).maxX - fold.minX) < 1.5)
        #expect(abs(trailing.convert(trailing.bounds, to: window).minX - fold.maxX) < 1.5)
        #expect(abs(leading.frame.minY - trailing.frame.minY) < 1)
        #expect(rows().map(ObjectIdentifier.init) == identities)
        #expect(await transport.recordedRequests() == reads)
        shell.layout = flat(landscape)
        shell.layoutOverride = shell.layout
        shell.shellState.layout = shell.layout
        page.view.setNeedsLayout()
        page.view.layoutIfNeeded()
        (collection as? UKScrollReflowCollectionView)?.ukCancelHorizontalScrollReflow()
        let restored = await FrameTicker.wait(timeout: 5) {
            collection.layoutIfNeeded()
            return abs(gutter() - self.landscape.width / 2) < 1.5
        }
        try #require(restored != nil)
        #expect(rows().map(ObjectIdentifier.init) == identities)
        #expect(await transport.recordedRequests() == reads)
    }

    @Test("T1020: a mounted grid and its heading retain identity across every hinge path")
    func gridAndHeadingRetainIdentityAcrossHingePaths() throws {
        let (window, owner) = host(landscape)
        defer { window.isHidden = true }
        var layout = flat(landscape)
        let header = UKSectionHeaderView("A heading that stays to the leading side of the fold", identifier: "fst.test.adaptation.heading",
                                         hingeProvider: { layout.splitHinge })
        header.frame = CGRect(x: 16, y: 20, width: 835, height: 60)
        header.translatesAutoresizingMaskIntoConstraints = true
        owner.view.addSubview(header)
        let grid = UKProfileColumnGrid(columns: .fixed(2), spacing: 12, rowSpacing: 20)
        grid.layoutProvider = { layout }
        let cells = (0..<3).map { card($0, height: $0 == 1 ? 90 : 60) }
        mount(grid, cells: cells, in: owner, width: 835)
        let heading = try #require(find(UILabel.self, in: header).first { $0.text?.hasPrefix("A heading") == true })
        let text = try #require(header.subviews.compactMap { $0 as? UIStackView }.first)
        let rows = cells.map(\.superview)
        let identities = cells.map(ObjectIdentifier.init)
        for (index, state) in [flat(landscape), reported(landscape), synthesized(landscape), flat(landscape), unreported(landscape)].enumerated() {
            layout = state
            header.prepare(width: 835)
            header.setNeedsLayout()
            header.layoutIfNeeded()
            refit(grid, width: 835)
            #expect(cells.map(ObjectIdentifier.init) == identities)
            #expect(zip(rows, cells.map(\.superview)).allSatisfy { $0 === $1 })
            #expect(heading.accessibilityTraits.contains(.header))
            #expect(heading.accessibilityIdentifier == "fst.test.adaptation.heading")
            #expect(header.bounds.width == 835)
            #expect(cells[0].frame.minY == cells[1].frame.minY)
            #expect(cells[2].convert(cells[2].bounds, to: grid).minY
                    >= cells[1].convert(cells[1].bounds, to: grid).maxY + 19)
            if index == 1 {
                expectFrames(cells, widths: [439, 356], offsets: [0, 479])
                #expect(abs(text.frame.maxX - (verticalFold.minX - 16)) <= 0.5)
            } else if index == 2 {
                let middle = landscape.width / 2
                expectFrames(cells, widths: [middle - 22, 835 - (middle - 22) - 12], offsets: [0, middle - 10])
                #expect(abs(text.frame.maxX - (middle - 32)) <= 0.5)
            } else {
                expectFrames(cells, widths: [411.5, 411.5], offsets: [0, 423.5])
                #expect(text.frame.maxX == 835)
            }
        }
    }

    @Test("T1021/T1022: real Song Detail cards split in place at standard size and in a forced AX grid")
    func songCardsRetainReportedFoldGeometryAtStandardAndAXSizes() async throws {
        for size in [UIContentSizeCategory.large, .accessibilityExtraLarge, .accessibilityExtraExtraExtraLarge] {
            try await songCards(at: size, synthesized: false)
        }
    }

    @Test("T1023: real Song Detail cards split in place at a synthesized fold in standard and AX grids")
    func songCardsRetainSynthesizedFoldGeometryAtStandardAndAXSizes() async throws {
        for size in [UIContentSizeCategory.large, .accessibilityExtraLarge, .accessibilityExtraExtraExtraLarge] {
            try await songCards(at: size, synthesized: true)
        }
    }

    @Test("T1021/T1023: Song Detail's actual page keeps AX cards in one readable column")
    func songPageUsesItsNativeAccessibilityFallback() async throws {
        let api = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:9")), transport: UKAdaptationTransport())
        let session = FestivalSession(factory: { api })
        let song = try fixtureSong()
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session))
        page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
        let (window, _) = host(landscape)
        defer { window.isHidden = true }
        window.rootViewController = page
        page.view.setNeedsLayout()
        page.view.layoutIfNeeded()
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while find(UKSongScorePreviewView.self, in: page.view).count < 2 && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            page.view.layoutIfNeeded()
        }
        let cards = find(UKSongScorePreviewView.self, in: page.view)
        #expect(cards.count >= 2)
        let first = try #require(cards.first)
        let second = try #require(cards.dropFirst().first)
        let grid = try #require(first.superview?.superview?.superview as? UKProfileColumnGrid)
        #expect(first.accessibilityIdentifier != nil && second.accessibilityIdentifier != nil)
        #expect(first.accessibilityContainerType == .semanticGroup)
        #expect(abs(first.frame.minX - second.frame.minX) <= 0.5)
        #expect(second.convert(second.bounds, to: grid).minY >= first.convert(first.bounds, to: grid).maxY + 19)
        #expect(abs(first.frame.width - second.frame.width) <= 0.5)
    }

    @Test("T1024: mounted page rows follow reported and synthesized folds, but not the flat rail hinge")
    func mountedPageRowsFollowOnlyAnActiveFold() throws {
        let (window, owner) = host(landscape)
        defer { window.isHidden = true }
        var layout = flat(landscape)
        let pair = UKHingeColumnsView()
        pair.spacing = 8
        pair.layoutProvider = { layout }
        pair.frame = CGRect(x: 16, y: 20, width: 835, height: 44)
        owner.view.addSubview(pair)
        let leading = card(0, height: 44)
        let trailing = card(1, height: 44)
        pair.leadingContent.ukPin(leading)
        pair.trailingContent.ukPin(trailing)
        let identities = [ObjectIdentifier(leading), ObjectIdentifier(trailing)]
        for (index, state) in [flat(landscape), reported(landscape), synthesized(landscape), unreported(landscape)].enumerated() {
            layout = state
            pair.setNeedsLayout()
            pair.layoutIfNeeded()
            let group = UKHinge.rowGroup(in: pair, layout: state, columns: 2, contentFrame: pair.bounds, estimatedHeight: 44, spacing: 8)
            #expect(group.subitems.count == 2)
            #expect([ObjectIdentifier(pair.leadingContent.subviews[0]), ObjectIdentifier(pair.trailingContent.subviews[0])] == identities)
            #expect(pair.leadingContent.frame.minY == pair.trailingContent.frame.minY)
            #expect(pair.leadingContent.frame.height == 44 && pair.trailingContent.frame.height == 44)
            if index == 1 {
                #expect(abs(pair.leadingContent.frame.width - 439) <= 0.5)
                #expect(abs(pair.trailingContent.frame.minX - 479) <= 0.5)
                #expect(abs(pair.trailingContent.frame.width - 356) <= 0.5)
                #expect(group.subitems.map(\.layoutSize.widthDimension.dimension) == [439, 356])
            } else if index == 2 {
                #expect(abs(pair.leadingContent.frame.width - 455.5) <= 0.5)
                #expect(abs(pair.trailingContent.frame.minX - 463.5) <= 0.5)
                #expect(abs(pair.trailingContent.frame.width - 371.5) <= 0.5)
                #expect(group.subitems.map(\.layoutSize.widthDimension.dimension) == [455.5, 371.5])
            } else {
                #expect(pair.leadingContent.frame.width == 413.5)
                #expect(pair.trailingContent.frame.minX == 421.5)
                #expect(pair.trailingContent.frame.width == 413.5)
                #expect(group.subitems.map(\.layoutSize.widthDimension.dimension) == [0.5, 0.5])
            }
        }
    }

    @Test("T1034: a mounted fixed grid discards a stale measured band and restores it on the same cells")
    func fixedGridDiscardsAStaleBandAndRestoresIt() throws {
        let (window, owner) = host(landscape)
        defer { window.isHidden = true }
        var layout = reported(landscape)
        let grid = UKProfileColumnGrid(columns: .fixed(2), spacing: 12)
        grid.layoutProvider = { layout }
        let cells = [card(0, height: 60), card(1, height: 60)]
        mount(grid, cells: cells, in: owner, width: 835)
        let row = try #require(cells[0].superview)
        expectFrames(cells, widths: [439, 356], offsets: [0, 479])
        refit(grid, width: 500)
        #expect(cells[0].superview === row && cells[1].superview === row)
        expectFrames(cells, widths: [244, 244], offsets: [0, 256])
        refit(grid, width: 835)
        #expect(cells[0].superview === row && cells[1].superview === row)
        expectFrames(cells, widths: [439, 356], offsets: [0, 479])
        layout = flat(landscape)
        refit(grid, width: 835)
        expectFrames(cells, widths: [411.5, 411.5], offsets: [0, 423.5])
    }

    @Test("T1035: unequal native grid cards stay top-aligned unless explicitly stretched; a singleton fills its pane")
    func unequalCardsKeepNaturalHeightUnlessAskedToFill() throws {
        for stretches in [false, true] {
            let (window, owner) = host(landscape)
            defer { window.isHidden = true }
            let grid = UKProfileColumnGrid(columns: .fixed(2), spacing: 12, stretchesCells: stretches)
            let cells = [card(0, height: 45), card(1, height: 100)]
            mount(grid, cells: cells, in: owner, width: 835)
            #expect(cells[0].frame.minY == cells[1].frame.minY)
            #expect(cells[1].frame.height == 100)
            #expect(cells[0].frame.height == (stretches ? 100 : 45))
            #expect(cells[0].accessibilityIdentifier == "fst.test.adaptation.0")
        }
        let (window, owner) = host(landscape)
        defer { window.isHidden = true }
        let pair = UKHingeColumnsView()
        pair.frame = CGRect(x: 16, y: 20, width: 835, height: 130)
        owner.view.addSubview(pair)
        let leading = card(0)
        pair.leadingContent.ukPin(leading)
        pair.showsTrailingContent = false
        pair.layoutIfNeeded()
        #expect(pair.leadingContent.frame == pair.bounds)
        #expect(leading.frame == pair.leadingContent.bounds)
        #expect(pair.trailingContent.isHidden)
    }

    @Test("T1038: an adaptive mounted grid retains cells through flat, stale and one-column widths")
    func adaptiveGridRetainsCellsAcrossWidthBoundaries() throws {
        let (window, owner) = host(landscape)
        defer { window.isHidden = true }
        var layout = flat(landscape)
        let grid = UKProfileColumnGrid(columns: .adaptive(minimum: 360), spacing: 12)
        grid.layoutProvider = { layout }
        let cells = (0..<3).map { card($0, height: 60) }
        mount(grid, cells: cells, in: owner, width: 835)
        let identities = cells.map(ObjectIdentifier.init)
        expectFrames(cells, widths: [411.5, 411.5], offsets: [0, 423.5])
        layout = reported(landscape)
        refit(grid, width: 835)
        expectFrames(cells, widths: [439, 356], offsets: [0, 479])
        refit(grid, width: 700)
        #expect(cells.map(ObjectIdentifier.init) == identities)
        #expect(cells.allSatisfy { $0.frame.width == 700 && $0.frame.minX == 0 })
        #expect(cells[1].convert(cells[1].bounds, to: grid).minY
                >= cells[0].convert(cells[0].bounds, to: grid).maxY + 11)
        #expect(cells[2].convert(cells[2].bounds, to: grid).minY
                >= cells[1].convert(cells[1].bounds, to: grid).maxY + 11)
        refit(grid, width: 835)
        #expect(cells.map(ObjectIdentifier.init) == identities)
        expectFrames(cells, widths: [439, 356], offsets: [0, 479])
        layout = flat(landscape)
        refit(grid, width: 835)
        expectFrames(cells, widths: [411.5, 411.5], offsets: [0, 423.5])
    }

    @Test("T1040: native paired panes stack above and below a horizontal fold")
    func nativePanesStackAcrossAHorizontalFold() {
        let (window, owner) = host(portrait)
        defer { window.isHidden = true }
        let layout = DeviceLayout.resolve(LayoutSignals(
            size: portrait, widthClass: .regular, hinge: .partiallyOpen, divisions: [horizontalFold]
        ))
        let pair = UKHingeColumnsView()
        pair.spacing = 16
        pair.stacksAcrossHorizontalFold = true
        pair.layoutProvider = { layout }
        pair.frame = CGRect(x: 16, y: 60, width: 637, height: 840)
        owner.view.addSubview(pair)
        let leading = card(0)
        let trailing = card(1)
        pair.leadingContent.ukPin(leading)
        pair.trailingContent.ukPin(trailing)
        pair.layoutIfNeeded()
        #expect(pair.leadingContent.frame == CGRect(x: 0, y: 0, width: 637, height: 405))
        #expect(pair.trailingContent.frame == CGRect(x: 0, y: 425, width: 637, height: 415))
        #expect(leading.frame == pair.leadingContent.bounds && trailing.frame == pair.trailingContent.bounds)
        #expect(pair.subviews == [pair.leadingContent, pair.trailingContent])
        #expect([leading, trailing].allSatisfy { $0.isAccessibilityElement && $0.accessibilityTraits.contains(.button) })
        #expect([leading, trailing].allSatisfy { !$0.convert($0.bounds, to: window).intersects(horizontalFold) })
        pair.layoutProvider = { self.flat(self.portrait) }
        pair.layoutIfNeeded()
        #expect(pair.leadingContent.frame.maxX + pair.spacing == pair.trailingContent.frame.minX)
        #expect(pair.leadingContent.frame.height == pair.bounds.height)
    }

    @Test("T1041: stale paired-pane measurements fall back to equal mounted frames, then recover")
    func stalePairedPaneFallsBackToEqualFrames() throws {
        let (window, owner) = host(landscape)
        defer { window.isHidden = true }
        var layout = reported(landscape)
        let pair = UKHingeColumnsView()
        pair.spacing = 12
        pair.layoutProvider = { layout }
        pair.frame = CGRect(x: 16, y: 20, width: 835, height: 500)
        owner.view.addSubview(pair)
        let leading = pair.leadingContent
        let trailing = pair.trailingContent
        pair.layoutIfNeeded()
        #expect(leading.frame.width == 439 && trailing.frame.width == 356)
        pair.frame.size.width = 500
        pair.setNeedsLayout()
        pair.layoutIfNeeded()
        #expect(leading.frame.width == 244 && trailing.frame.width == 244)
        #expect(trailing.frame.minX == 256)
        layout = flat(landscape)
        pair.frame.size.width = 835
        pair.setNeedsLayout()
        pair.layoutIfNeeded()
        #expect(pair.leadingContent === leading && pair.trailingContent === trailing)
        #expect(leading.frame.width == 411.5 && trailing.frame.width == 411.5)
        layout = reported(landscape)
        pair.setNeedsLayout()
        pair.layoutIfNeeded()
        #expect(leading.frame.width == 439 && trailing.frame.width == 356)
    }

    @Test("T2144: a mounted flat Duo row centres in the measured free span beside the rail")
    func flatDuoRowCentresInTheMeasuredRailSpan() throws {
        let (window, owner) = host(landscape)
        defer { window.isHidden = true }
        owner.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 84)
        owner.view.layoutIfNeeded()
        let guide = owner.view.safeAreaLayoutGuide.layoutFrame
        let layout = DeviceLayout.resolve(LayoutSignals(
            size: landscape, widthClass: .regular, safeAreaInsets: FestivalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 84),
            verticalBarEdge: .trailing, hinge: .fullyOpen, hinges: [CGRect(x: 455, y: 0, width: 40, height: 669)]
        ))
        let pair = UKHingeColumnsView()
        pair.spacing = 12
        pair.layoutProvider = { layout }
        pair.frame = CGRect(x: guide.minX, y: 20, width: guide.width, height: 80)
        owner.view.addSubview(pair)
        pair.layoutIfNeeded()
        let measured = try #require(layout.freeSpan())
        #expect(measured == 0...867)
        #expect(guide.minX == measured.lowerBound && guide.maxX == measured.upperBound)
        let midpoint = (measured.lowerBound + measured.upperBound) / 2
        #expect(layout.screenDivide()?.midX == midpoint)
        #expect(abs(pair.leadingContent.frame.maxX + pair.spacing / 2 - midpoint) <= 0.5)
        #expect(abs(pair.trailingContent.frame.minX - pair.spacing / 2 - midpoint) <= 0.5)
        #expect(pair.leadingContent.frame.width == pair.trailingContent.frame.width)
        #expect(midpoint != 475)
    }

    @Test("T0913: the same mounted busy indicator keeps unique AX and a centred fold-safe frame repeatedly")
    func sameMountedBusyIndicatorRemainsUniqueAndCentred() throws {
        let (window, owner) = host(landscape)
        defer { window.isHidden = true }
        owner.additionalSafeAreaInsets = UIEdgeInsets(top: 86, left: 12, bottom: 34, right: 24)
        var layout = flat(landscape)
        let loading = UKLoadingView(accessibilityLabel: "Loading adaptation", placement: .fill, identifier: "fst.test.adaptation.loading")
        loading.hingeProvider = { layout.splitHinge }
        owner.view.ukPin(loading)
        owner.view.layoutIfNeeded()
        loading.layoutIfNeeded()
        let initial = try #require(find(UIActivityIndicatorView.self, in: loading).first)
        let states = [flat(landscape), reported(landscape), synthesized(landscape), flat(landscape),
                      reported(landscape), flat(landscape)]
        var positions: [CGFloat] = []
        for state in states {
            layout = state
            loading.setNeedsLayout()
            loading.layoutIfNeeded()
            let indicators = find(UIActivityIndicatorView.self, in: loading)
            #expect(indicators.count == 1)
            #expect(indicators.first === initial)
            #expect(initial.accessibilityIdentifier == "fst.test.adaptation.loading")
            #expect(initial.accessibilityLabel == "Loading adaptation")
            #expect(initial.accessibilityTraits.contains(.updatesFrequently))
            #expect(loading.accessibilityIdentifier == nil)
            let viewport = loading.convert(loading.bounds, to: window)
            let safe = loading.convert(loading.safeAreaLayoutGuide.layoutFrame, to: window)
            let expected = LoadingRegionPolicy.region(viewport: viewport, usable: safe, fold: state.splitHinge)
            let actual = initial.convert(initial.bounds, to: window)
            #expect(abs(actual.midX - (viewport.minX + expected.midX)) <= 0.5)
            #expect(abs(actual.midY - (viewport.minY + expected.midY)) <= 0.5)
            positions.append(actual.midX)
        }
        #expect(positions[0] == positions[3] && positions[3] == positions[5])
        #expect(positions[1] == positions[4] && positions[1] < positions[0])
        #expect(positions[2] < positions[0] && positions[2] != positions[1])
    }

    @Test("T0649: a mounted phone-width AX5 band preview reads selected and empty sections without clipping")
    func phoneAX5BandPreviewsKeepSelectedAndEmptyStatesReadable() throws {
        let (window, owner) = host(CGSize(width: 402, height: 1400))
        defer { window.isHidden = true }
        owner.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        let response = try bandFixture()
        let cards = try bandCards(response)
        let stack = UIStackView(arrangedSubviews: cards)
        stack.axis = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        owner.view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: owner.view.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: owner.view.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: owner.view.trailingAnchor, constant: -16),
        ])
        owner.view.layoutIfNeeded()
        let duos = try #require(cards.first)
        let trios = try #require(cards.dropFirst().first)
        let quads = try #require(cards.last)
        let selected = try #require(identified("fst.song-detail.band-selected.Band_Duets", in: duos))
        let row = try #require(identified("fst.song-detail.band-row.Band_Duets.0", in: duos))
        let action = try #require(identified("fst.song-detail.band-leaderboard.Band_Duets", in: duos))
        let empty = try #require(identified("fst.song-detail.band-empty.Band_Trios", in: trios))
        let emptyText = try #require(find(UILabel.self, in: empty).first { $0.text?.contains("When Trios") == true })
        #expect(duos.accessibilityContainerType == .semanticGroup)
        #expect(selected.accessibilityLabel?.contains("Your band, Rank 14") == true)
        #expect(selected.accessibilityTraits.contains(.button))
        #expect(selected.accessibilityHint?.contains("full leaderboard") == true)
        #expect(row.accessibilityLabel?.contains("Fixture Rank One") == true)
        #expect(action.accessibilityLabel?.contains("Duos") == true)
        #expect(action.accessibilityTraits.contains(.button))
        #expect(find(UIView.self, in: stack).compactMap(\.accessibilityIdentifier).filter {
            $0.hasPrefix("fst.song-detail.band-header.") || $0.hasPrefix("fst.song-detail.band-selected.")
                || $0.hasPrefix("fst.song-detail.band-empty.") || $0.hasPrefix("fst.song-detail.band-leaderboard.")
        } == ["fst.song-detail.band-header.Band_Duets", "fst.song-detail.band-selected.Band_Duets",
              "fst.song-detail.band-leaderboard.Band_Duets", "fst.song-detail.band-header.Band_Trios",
              "fst.song-detail.band-empty.Band_Trios", "fst.song-detail.band-header.Band_Quad",
              "fst.song-detail.band-empty.Band_Quad"])
        #expect(identified("fst.song-detail.band-leaderboard.Band_Trios", in: trios) == nil)
        #expect(identified("fst.song-detail.band-empty.Band_Quad", in: quads) != nil)
        #expect(emptyText.numberOfLines == 0 && emptyText.bounds.width > 200)
        #expect(emptyText.font.pointSize > 28)
        #expect(emptyText.bounds.height >= emptyText.font.lineHeight * 2)
        #expect(selected.bounds.width >= 44 && selected.bounds.height >= 44)
        #expect(action.bounds.width >= 44 && action.bounds.height >= 44)
        #expect(trios.frame.minY >= duos.frame.maxY + 19)
        #expect(quads.frame.minY >= trios.frame.maxY + 19)
    }

    @Test("T1666: mounted native band cards and their targets stay on their book-pose sides")
    func bookBandCardsKeepTargetsOffTheReportedFold() throws {
        let (window, owner) = host(landscape)
        defer { window.isHidden = true }
        let cards = try bandCards(try bandFixture())
        let grid = UKProfileColumnGrid(columns: .fixed(2), spacing: SongDetailCardColumns.spacing,
                                       rowSpacing: SongDetailCardColumns.rowSpacing)
        grid.layoutProvider = { self.reported(self.landscape) }
        mount(grid, cells: cards, in: owner, width: 835)
        let duos = try #require(cards.first)
        let trios = try #require(cards.dropFirst().first)
        let quads = try #require(cards.last)
        #expect(duos.convert(duos.bounds, to: window).maxX <= verticalFold.minX)
        #expect(trios.convert(trios.bounds, to: window).minX >= verticalFold.maxX)
        #expect(quads.convert(quads.bounds, to: window).maxX <= verticalFold.minX)
        #expect(quads.convert(quads.bounds, to: grid).minY >= duos.convert(duos.bounds, to: grid).maxY + 19)
        let identifiers = [
            "fst.song-detail.band-header.Band_Duets", "fst.song-detail.band-row.Band_Duets.0",
            "fst.song-detail.band-row.Band_Duets.1", "fst.song-detail.band-selected.Band_Duets",
            "fst.song-detail.band-leaderboard.Band_Duets", "fst.song-detail.band-header.Band_Trios",
            "fst.song-detail.band-empty.Band_Trios", "fst.song-detail.band-header.Band_Quad",
            "fst.song-detail.band-empty.Band_Quad",
        ]
        for (index, identifier) in identifiers.enumerated() {
            let view = try #require(identified(identifier, in: grid))
            let frame = view.convert(view.bounds, to: window)
            #expect(frame.maxX <= verticalFold.minX || frame.minX >= verticalFold.maxX, "\(identifier): \(frame)")
            if index < 5 || index >= 7 {
                #expect(frame.maxX <= verticalFold.minX, "\(identifier): \(frame)")
            } else {
                #expect(frame.minX >= verticalFold.maxX, "\(identifier): \(frame)")
            }
            if identifier.contains("band-row") || identifier.contains("band-selected") || identifier.contains("band-leaderboard") {
                #expect(view.accessibilityTraits.contains(.button))
                #expect(frame.width >= 44 && frame.height >= 44)
            }
        }
        #expect(identified("fst.song-detail.band-header.Band_Duets", in: grid)?.accessibilityTraits.contains(.header) == true)
        #expect(identified("fst.song-detail.band-header.Band_Trios", in: grid)?.accessibilityTraits.contains(.header) == true)
        #expect(grid.cellViews.map(ObjectIdentifier.init) == cards.map(ObjectIdentifier.init))
    }

    @Test("T1666: real Song Detail AX5 band targets keep the native single-column fallback and fit a fold-safe detail pane")
    func songDetailAX5BandTargetsFitTheNativeFallback() async throws {
        for width in [CGFloat(919), 439] {
            let (window, root) = host(landscape)
            let owner = UKRootViewController()
            owner.layout = reported(landscape)
            owner.layoutOverride = owner.layout
            owner.shellState.layout = owner.layout
            owner.view = UIView(frame: root.view.bounds)
            root.addChild(owner)
            root.view.addSubview(owner.view)
            owner.didMove(toParent: root)
            let transport = UKAdaptationTransport(bands: bandData())
            let api = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:9")), transport: transport)
            let context = UKContext(session: FestivalSession(factory: { api })).with { $0.shell = owner.shellState }
            let page = UKSongDetailViewController(song: try fixtureSong(), context: context)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            owner.addChild(page)
            owner.view.addSubview(page.view)
            page.view.frame = CGRect(x: 16, y: 0, width: width, height: landscape.height)
            page.didMove(toParent: owner)
            #expect(page.ukWindowLayout.splitHinge == verticalFold)
            page.view.layoutIfNeeded()
            defer {
                page.willMove(toParent: nil)
                page.view.removeFromSuperview()
                page.removeFromParent()
                window.isHidden = true
            }
            try await waitUntil {
                self.identified("fst.song-detail.band-selected.Band_Duets", in: page.view) != nil
                    && self.identified("fst.song-detail.band-empty.Band_Trios", in: page.view) != nil
            } layout: { page.view.layoutIfNeeded() }
            let duos = try #require(find(UKSongBandPreviewView.self, in: page.view).first)
            let trios = try #require(find(UKSongBandPreviewView.self, in: page.view).dropFirst().first)
            let grid = try #require(duos.superview?.superview?.superview as? UKProfileColumnGrid)
            #expect(grid.columns == .fixed(1))
            #expect(abs(duos.frame.minX - trios.frame.minX) <= 0.5)
            #expect(abs(duos.frame.width - trios.frame.width) <= 0.5)
            #expect(trios.convert(trios.bounds, to: grid).minY >= duos.convert(duos.bounds, to: grid).maxY + 19)
            for identifier in ["fst.song-detail.band-header.Band_Duets", "fst.song-detail.band-row.Band_Duets.0",
                               "fst.song-detail.band-selected.Band_Duets", "fst.song-detail.band-leaderboard.Band_Duets"] {
                let target = try #require(identified(identifier, in: page.view))
                let frame = target.convert(target.bounds, to: window)
                #expect(frame.minX >= 16 && frame.maxX <= landscape.width - 16, "\(identifier): \(frame)")
                #expect(frame.maxX <= verticalFold.minX || frame.minX >= verticalFold.maxX, "\(identifier): \(frame)")
                if identifier != "fst.song-detail.band-header.Band_Duets" {
                    #expect(target.accessibilityTraits.contains(.button))
                    #expect(frame.width >= 44 && frame.height >= 44)
                }
            }
        }
    }

    @Test("T1670: the actual held Song Detail controller centres its single named spinner in a mounted detail region")
    func heldSongDetailSpinnerUsesTheMountedDetailRegion() async throws {
        for size in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let (window, owner) = host(landscape)
            owner.traitOverrides.preferredContentSizeCategory = size
            let transport = UKAdaptationTransport(holdsShop: true)
            let api = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:9")), transport: transport)
            let session = FestivalSession(factory: { api })
            let page = UKSongDetailViewController(song: try fixtureSong(), context: UKContext(session: session))
            page.traitOverrides.preferredContentSizeCategory = size
            page.additionalSafeAreaInsets = UIEdgeInsets(top: 24, left: 8, bottom: 20, right: 84)
            owner.addChild(page)
            owner.view.addSubview(page.view)
            page.view.frame = CGRect(x: 120, y: 70, width: 720, height: 520)
            page.didMove(toParent: owner)
            page.view.layoutIfNeeded()
            defer {
                page.willMove(toParent: nil)
                page.view.removeFromSuperview()
                page.removeFromParent()
                window.isHidden = true
                Task { await transport.releaseShop() }
            }
            let loading = try #require(find(UKLoadingView.self, in: page.view).first)
            #expect(loading.hingeProvider != nil)
            #expect(loading.hingeProvider?() == nil)
            try await waitUntil {
                await transport.heldShopReads() > 0
            } layout: { page.view.layoutIfNeeded() }
            let arc = try #require(identified("fst.song-detail.loading", in: loading))
            #expect(arc is UIActivityIndicatorView)
            #expect(arc.accessibilityLabel == "Loading Adaptation fixture")
            #expect(arc.accessibilityTraits.contains(.updatesFrequently))
            #expect(find(UIActivityIndicatorView.self, in: page.view).count == 1)
            #expect(find(UKSongScorePreviewView.self, in: page.view).isEmpty)
            #expect(find(UKSongBandPreviewView.self, in: page.view).isEmpty)
            let safe = page.view.safeAreaLayoutGuide.layoutFrame
            let viewport = loading.convert(loading.bounds, to: window)
            let usable = page.view.convert(safe, to: window)
            #expect(usable.minX >= viewport.minX + 8 && usable.minY >= viewport.minY + 24)
            #expect(usable.maxX <= viewport.maxX - 84 && usable.maxY <= viewport.maxY - 20)
            let flat = LoadingRegionPolicy.region(viewport: viewport, usable: usable, fold: nil)
            #expect(abs(arc.convert(arc.bounds, to: window).midX - (viewport.minX + flat.midX)) <= 0.5)
            #expect(abs(arc.convert(arc.bounds, to: window).midY - (viewport.minY + flat.midY)) <= 0.5)
            for fold in [CGRect(x: 455, y: 0, width: 40, height: 669), CGRect(x: 0, y: 300, width: 951, height: 24)] {
                loading.hingeProvider = { fold }
                loading.setNeedsLayout()
                page.view.layoutIfNeeded()
                loading.layoutIfNeeded()
                arc.superview?.layoutIfNeeded()
                let region = LoadingRegionPolicy.region(viewport: viewport, usable: usable, fold: fold)
                let frame = arc.convert(arc.bounds, to: window)
                #expect(abs(frame.midX - (viewport.minX + region.midX)) <= 0.5)
                #expect(abs(frame.midY - (viewport.minY + region.midY)) <= 0.5)
                #expect(!frame.intersects(fold))
                #expect(loading.accessibilityIdentifier == nil)
            }
        }
    }

    @Test("T1749: real Paths panes load image and text on opposite sides of a reported Duo book fold")
    func realPathsLoadsImageAndTextOnOppositeBookFoldSides() async throws {
        let (window, _) = host(landscape)
        defer { window.isHidden = true }
        let transport = UKAdaptationTransport(paths: (try pathPNG(), pathText()))
        let api = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:9")), transport: transport)
        let shell = UKShellState()
        shell.layout = reported(landscape)
        let context = UKContext(session: FestivalSession(factory: { api })).with { $0.shell = shell }
        let page = UKSongPathsViewController(
            song: try fixtureSong(), context: context, instruments: [.lead, .drums], firstInstrument: .lead,
            defaultDisplay: .image, warnAboutKaraoke: false, coverage: .fullScreen, viewMode: .sideBySide
        )
        window.rootViewController = page
        page.view.layoutIfNeeded()
        try await waitUntil {
            let image = self.identified("fst.paths.image", in: page.view) as? UIImageView
            let text = self.identified("fst.paths.text.Solo_Guitar.expert", in: page.view)
            return image?.image != nil && text != nil
        } layout: { page.view.layoutIfNeeded() }
        let image = try #require(identified("fst.paths.image", in: page.view) as? UIImageView)
        let text = try #require(identified("fst.paths.text.Solo_Guitar.expert", in: page.view))
        let columns = try #require(find(UKHingeColumnsView.self, in: page.view).first { $0.stacksAcrossHorizontalFold })
        #expect(columns.stacksAcrossHorizontalFold)
        #expect(columns.leadingContent.convert(columns.leadingContent.bounds, to: window).maxX <= verticalFold.minX)
        #expect(columns.trailingContent.convert(columns.trailingContent.bounds, to: window).minX >= verticalFold.maxX)
        #expect(image.convert(image.bounds, to: window).maxX <= verticalFold.minX)
        #expect(text.convert(text.bounds, to: window).minX >= verticalFold.maxX)
        #expect(image.accessibilityTraits.contains(.image))
        #expect(image.accessibilityLabel == "Lead Expert CHOpt path")
        #expect(image.image?.size == CGSize(width: 120, height: 100))
        let activations = find(UKPathActivationCardView.self, in: text)
        #expect(activations.map(\.accessibilityIdentifier) == ["fst.paths.activation.1", "fst.paths.activation.2"])
        #expect(activations.first?.accessibilityLabel == "Activation 1")
        #expect(activations.first?.accessibilityValue?.contains("beat 5.5") == true)
        #expect(activations.allSatisfy { $0.accessibilityTraits.contains(.staticText) })
        #expect(activations.allSatisfy { $0.convert($0.bounds, to: window).minX >= self.verticalFold.maxX })
        #expect(identified("fst.paths.display", in: page.view) == nil)
    }

    // MARK: - Native mounted helpers

    /// - Parameters:
    ///   - size: Window size.
    /// - Returns: The visible test window and its root controller.
    private func host(_ size: CGSize) -> (UIWindow, UIViewController) {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        let owner = UIViewController()
        window.rootViewController = owner
        window.makeKeyAndVisible()
        return (window, owner)
    }

    /// - Parameter size: The measured Duo window.
    /// - Returns: A flat Duo layout with an inactive hinge and a trailing rail.
    private func flat(_ size: CGSize) -> DeviceLayout {
        DeviceLayout.resolve(LayoutSignals(
            size: size, widthClass: .regular, verticalBarEdge: size.width > size.height ? .trailing : nil,
            hinge: .fullyOpen, hinges: [CGRect(x: 455, y: 0, width: 40, height: size.height)]
        ))
    }

    /// - Parameter size: The measured Duo window.
    /// - Returns: A book layout with the reported 40 pt fold.
    private func reported(_ size: CGSize) -> DeviceLayout {
        DeviceLayout.resolve(LayoutSignals(
            size: size, widthClass: .regular, verticalBarEdge: .trailing, hinge: .partiallyOpen,
            divisions: [CGRect(x: 455, y: 0, width: 40, height: size.height)]
        ))
    }

    /// - Parameter size: The measured Duo window.
    /// - Returns: A book layout without a reported division, so the inner-display midpoint is synthesized.
    private func synthesized(_ size: CGSize) -> DeviceLayout {
        DeviceLayout.resolve(LayoutSignals(size: size, widthClass: .regular, verticalBarEdge: .trailing, hinge: .partiallyOpen))
    }

    /// - Parameter size: The measured Duo window.
    /// - Returns: An unreported hinge: the rail still identifies the flat Duo.
    private func unreported(_ size: CGSize) -> DeviceLayout {
        DeviceLayout.resolve(LayoutSignals(size: size, widthClass: .regular, verticalBarEdge: .trailing))
    }

    /// - Parameters:
    ///   - index: Stable accessibility suffix.
    ///   - height: The natural card height.
    /// - Returns: An identifiable, button-like native control.
    private func card(_ index: Int, height: CGFloat? = nil) -> UIControl {
        let view = UIControl()
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "fst.test.adaptation.\(index)"
        view.accessibilityLabel = "Card \(index)"
        view.accessibilityTraits = .button
        if let height {
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: height).isActive = true
            let hug = view.heightAnchor.constraint(equalToConstant: height)
            hug.priority = .defaultLow
            hug.isActive = true
        }
        return view
    }

    /// - Parameters:
    ///   - grid: The native grid.
    ///   - cells: Cells in reading order.
    ///   - owner: The attached controller.
    ///   - width: The mounted width.
    private func mount(_ grid: UKProfileColumnGrid, cells: [UIView], in owner: UIViewController, width: CGFloat) {
        owner.view.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: owner.view.leadingAnchor, constant: 16),
            grid.topAnchor.constraint(equalTo: owner.view.topAnchor, constant: 100),
            grid.widthAnchor.constraint(equalToConstant: width),
        ])
        grid.setCells(cells)
        refit(grid, width: width)
    }

    /// - Parameters:
    ///   - grid: The native grid.
    ///   - width: The new measured width.
    private func refit(_ grid: UKProfileColumnGrid, width: CGFloat) {
        grid.constraints.first { $0.firstAttribute == .width && $0.secondItem == nil }?.constant = width
        grid.prepare(width: width)
        grid.setNeedsLayout()
        grid.superview?.layoutIfNeeded()
        grid.layoutIfNeeded()
    }

    /// - Parameters:
    ///   - cells: Mounted cards.
    ///   - widths: Expected card widths.
    ///   - offsets: Expected leading offsets in the grid.
    private func expectFrames(_ cells: [UIView], widths: [CGFloat], offsets: [CGFloat]) {
        for (index, cell) in cells.prefix(2).enumerated() {
            #expect(abs(cell.frame.minX - offsets[index]) <= 0.5)
            #expect(abs(cell.frame.width - widths[index]) <= 0.5)
        }
    }

    /// - Parameters:
    ///   - type: The type to find.
    ///   - root: The mounted subtree.
    /// - Returns: Every matching descendant, in native view order.
    private func find<T: UIView>(_ type: T.Type, in root: UIView) -> [T] {
        root.subviews.flatMap { child -> [T] in
            var matches = (child as? T).map { [$0] } ?? []
            matches += find(type, in: child)
            return matches
        }
    }

    /// - Parameters:
    ///   - identifier: The native accessibility identifier.
    ///   - root: The mounted subtree.
    /// - Returns: The identified view, including the root itself.
    private func identified(_ identifier: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        return root.subviews.lazy.compactMap { identified(identifier, in: $0) }.first
    }

    /// - Parameters:
    ///   - condition: The native state the test is waiting for.
    ///   - layout: Re-lays the mounted controller while waiting.
    /// - Throws: A timeout if the state does not settle.
    private func waitUntil(_ condition: @MainActor () async -> Bool, layout: @MainActor () -> Void) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while await !condition(), ContinuousClock.now < deadline {
            layout()
            try await Task.sleep(for: .milliseconds(10))
        }
        layout()
        #expect(await condition())
    }

    /// - Returns: A selected Duo band plus empty Trios and Quads, with the public wire shape.
    /// - Throws: Invalid fixture JSON.
    private func bandFixture() throws -> SongBandLeaderboardsResponse {
        try JSONDecoder().decode(SongBandLeaderboardsResponse.self, from: bandData())
    }

    /// - Returns: One selected band in the public previews response.
    private func bandData() -> Data {
        let member = #"{"accountId":"fixture-player-1","displayName":"Fixture Rank One","instruments":["Solo_Guitar"],"score":1000,"accuracy":990000,"isFullCombo":true,"stars":5,"difficulty":3,"season":9}"#
        let second = #"{"accountId":"fixture-rank-2","displayName":"Fixture Rank Two","instruments":["Solo_Bass"],"score":900,"accuracy":980000,"isFullCombo":true,"stars":5,"difficulty":3,"season":9}"#
        func entry(_ rank: Int, _ key: String) -> String {
            #"{"bandId":"\#(key)","bandType":"Band_Duets","teamKey":"\#(key)","members":[\#(member),\#(second)],"score":1900,"rank":\#(rank),"accuracy":990000,"isFullCombo":true,"stars":5,"season":9,"difficulty":3,"percentile":0.1}"#
        }
        let json = #"{"songId":"adaptation","showLeaderboardEntryTotals":true,"bands":[{"bandType":"Band_Duets","count":2,"totalEntries":26,"entries":[\#(entry(1, "top")),\#(entry(2, "second"))],"selectedPlayerEntry":\#(entry(14, "selected"))},{"bandType":"Band_Trios","count":0,"totalEntries":0,"entries":[]},{"bandType":"Band_Quad","count":0,"totalEntries":0,"entries":[]}]}"#
        return Data(json.utf8)
    }

    /// - Parameter response: The native band preview state.
    /// - Returns: The three real band cards in page order.
    /// - Throws: Invalid song fixture.
    private func bandCards(_ response: SongBandLeaderboardsResponse) throws -> [UKSongBandPreviewView] {
        let context = UKContext(session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }))
        let song = try fixtureSong()
        return BandType.allCases.map { type in
            UKSongBandPreviewView(song: song, bandType: type, state: .loaded(response), context: context) {}
        }
    }

    /// - Returns: Two real public Shop offers and matching catalogue songs, without artwork requests.
    private func shopFixture() -> (offers: Data, catalogue: Data) {
        let offers = Data(#"{"count":2,"songs":[{"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Synthetic Quartet","shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/fixture-pulse","leavingTomorrow":false,"isNew":true},{"songId":"fixture-orbit","title":"Fixture Orbit","artist":"Synthetic Quartet","shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/fixture-orbit","leavingTomorrow":true,"isNew":false}]}"#.utf8)
        let catalogue = Data(#"{"count":2,"songs":[{"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Synthetic Quartet"},{"songId":"fixture-orbit","title":"Fixture Orbit","artist":"Synthetic Quartet"}]}"#.utf8)
        return (offers, catalogue)
    }

    /// - Returns: Two typed activations for the real Paths text pane.
    private func pathText() -> Data {
        Data(#"{"schemaVersion":2,"songName":"Adaptation fixture","artist":"Fixture Artist","charter":"Fixture","difficulty":"expert","totalScore":9000,"pathSummary":"Two activations","activations":[{"startBeat":5,"endBeat":7,"activationBeat":5.5,"activationSeconds":2.75,"anchorBeat":5,"odAtActivation":0.75,"scoreBeforeActivation":123},{"startBeat":11,"endBeat":15,"activationBeat":11.5,"activationSeconds":6.25,"anchorBeat":11,"odAtActivation":0.3,"scoreBeforeActivation":700}],"notes":[{"beat":5,"seconds":2.5,"isSpNote":true,"frets":{"green":0.1,"red":0.2}},{"beat":11,"seconds":6,"isSpNote":false,"frets":{"open":0.5}}]}"#.utf8)
    }

    /// - Returns: A validated PNG for the real Paths image pane.
    private func pathPNG() throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 100), format: format)
        return renderer.pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 100))
        }
    }

    /// - Returns: A song with the three native chart fixtures used by this suite.
    /// - Throws: Invalid fixture JSON.
    private func fixtureSong() throws -> Song {
        try JSONDecoder().decode(Song.self, from: Data("""
            {"songId":"adaptation","title":"Adaptation fixture","artist":"Fixture Artist",
             "difficulty":{"guitar":4,"bass":4,"drums":4}}
            """.utf8))
    }

    /// - Parameters:
    ///   - instrument: The chart.
    ///   - count: The number of real preview rows.
    ///   - song: The fixture song.
    /// - Returns: The preloaded native card's state.
    /// - Throws: Invalid fixture JSON.
    private func payload(_ instrument: Instrument, count: Int, song: Song) throws -> UKSongScorePreviewView.LoadState {
        let entries = (0..<count).map { index in
            #"{"accountId":"fixture-\#(index)","displayName":"Fixture \#(index)","score":1000,"rank":\#(index + 1)}"#
        }.joined(separator: ",")
        let response = try JSONDecoder().decode(LeaderboardResponse.self, from: Data("""
            {"songId":"\(song.songId)","instrument":"\(instrument.rawValue)","count":\(count),
             "totalEntries":\(count),"entries":[\(entries)]}
            """.utf8))
        return .loaded(LeaderboardPayload(page: 1, leaderboard: response, publicationId: 1, observedPublicationId: 1, isStale: false))
    }

    /// - Parameters:
    ///   - size: The mounted text size.
    ///   - synthesized: Whether the book fold comes from the synthesized midpoint.
    /// - Throws: Missing native fixture views.
    private func songCards(at size: UIContentSizeCategory, synthesized: Bool) async throws {
        let (window, owner) = host(landscape)
        defer { window.isHidden = true }
        owner.traitOverrides.preferredContentSizeCategory = size
        let song = try fixtureSong()
        let context = UKContext(session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }))
        let instruments: [Instrument] = [.lead, .bass, .drums]
        let cards = try instruments.enumerated().map { index, instrument in
            UKSongScorePreviewView(song: song, instrument: instrument, context: context,
                                   preloaded: try payload(instrument, count: index == 1 ? 3 : 1, song: song))
        }
        var layout = flat(landscape)
        let grid = UKProfileColumnGrid(columns: .fixed(2), spacing: SongDetailCardColumns.spacing,
                                       rowSpacing: SongDetailCardColumns.rowSpacing)
        grid.layoutProvider = { layout }
        mount(grid, cells: cards, in: owner, width: 835)
        let first = try #require(cards.first)
        let second = try #require(cards.dropFirst().first)
        let third = try #require(cards.last)
        let row = try #require(first.superview)
        let identities = cards.map(ObjectIdentifier.init)
        let flatHeight = first.frame.height
        #expect(second.frame.height > flatHeight)
        #expect(first.accessibilityIdentifier == "fst.song-detail.card.Solo_Guitar")
        #expect(second.accessibilityContainerType == .semanticGroup)
        layout = synthesized ? self.synthesized(landscape) : reported(landscape)
        refit(grid, width: 835)
        #expect(cards.map(ObjectIdentifier.init) == identities)
        #expect(first.superview === row && second.superview === row)
        #expect(first.frame.minY == second.frame.minY)
        #expect(second.frame.height > first.frame.height)
        #expect(third.convert(third.bounds, to: grid).minY
                >= max(first.convert(first.bounds, to: grid).maxY, second.convert(second.bounds, to: grid).maxY) + 19)
        if synthesized {
            let middle = landscape.width / 2
            expectFrames(cards, widths: [middle - 22, 835 - (middle - 22) - 12], offsets: [0, middle - 10])
        } else {
            expectFrames(cards, widths: [439, 356], offsets: [0, 479])
            #expect(first.convert(first.bounds, to: window).maxX <= verticalFold.minX)
            #expect(second.convert(second.bounds, to: window).minX >= verticalFold.maxX)
        }
        layout = flat(landscape)
        refit(grid, width: 835)
        #expect(cards.map(ObjectIdentifier.init) == identities)
        #expect(first.superview === row && second.superview === row)
        expectFrames(cards, widths: [411.5, 411.5], offsets: [0, 423.5])
        #expect(first.frame.minY == second.frame.minY)
        #expect(third.convert(third.bounds, to: grid).minY
                >= max(first.convert(first.bounds, to: grid).maxY, second.convert(second.bounds, to: grid).maxY) + 19)
    }
}
#endif
