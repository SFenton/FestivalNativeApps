#if os(iOS)
@testable import FestivalCore
import FestivalDesign
import Foundation
import Testing
import UIKit
@testable import FestivalUI

/// Holds every read until released, so a test can observe the loading state.
private actor FirstRunHeldTransport: HTTPTransport {
    private let wrapped: any HTTPTransport
    private var released = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ wrapped: any HTTPTransport) { self.wrapped = wrapped }

    func release() {
        released = true
        waiting.forEach { $0.resume() }
        waiting.removeAll()
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        if !released { await withCheckedContinuation { waiting.append($0) } }
        return try await wrapped.send(request)
    }
}

private actor FirstRunLane3Transport: HTTPTransport {
    private let catalogue: Data
    private let shop: Data

    init(catalogue: Data, shop: Data) {
        self.catalogue = catalogue
        self.shop = shop
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url,
              request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil else {
            throw FestivalAPIError.invalidResponse
        }
        switch url.path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":73,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            guard request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "73" else {
                throw FestivalAPIError.invalidPublication
            }
            return HTTPResult(
                status: 200, data: catalogue,
                headers: ["X-FST-Publication-Id": "73"]
            )
        case "/api/shop":
            guard request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "73" else {
                throw FestivalAPIError.invalidPublication
            }
            return HTTPResult(
                status: 200, data: shop,
                headers: ["X-FST-Publication-Id": "73"]
            )
        default:
            throw FestivalAPIError.invalidResource
        }
    }
}

private func firstRunLane3FixtureBytes() throws -> (catalogue: Data, shop: Data) {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let catalogue = try Data(
        contentsOf: root.appendingPathComponent("contracts/fixtures/songs-demo.json")
    )
    let shop = Data("""
    {
      "count": 1,
      "lastUpdated": "2026-12-11T00:00:00Z",
      "newSongs": [],
      "songs": [{
        "songId": "fixture-pulse",
        "title": "Fixture Pulse",
        "artist": "Synthetic Quartet",
        "year": 2026,
        "albumArt": "/__fixture__/art/pulse.png",
        "shopUrl": "https://www.fortnite.com/item-shop/jam-tracks/fixture-pulse",
        "leavingTomorrow": false,
        "isNew": false
      }]
    }
    """.utf8)
    return (catalogue, shop)
}

@MainActor
@Suite("UIKit first-run demos", .serialized)
struct FirstRunUIKitDemoTests {
    private final class Starts: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int {
            lock.withLock { count }
        }
        func increment() {
            lock.withLock { count += 1 }
        }
    }

    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    private func identified(
        _ identifier: String, in view: UIView
    ) throws -> UIView {
        try #require(descendants(in: view).first { $0.accessibilityIdentifier == identifier })
    }

    private func sessionWithoutReads(_ starts: Starts) -> FestivalSession {
        FestivalSession(factory: { [starts] in
            starts.increment()
            throw FestivalAPIError.invalidResource
        })
    }

    private func fixtureSession() throws -> FestivalSession {
        let bytes = try firstRunLane3FixtureBytes()
        let client = try FestivalAPI(
            transport: FirstRunLane3Transport(
                catalogue: bytes.catalogue, shop: bytes.shop
            )
        )
        return FestivalSession(factory: { client })
    }

    private func accessibilitySettings(
        reduceMotion: Bool, lessTransparency: Bool = false
    ) -> () -> Void {
        let defaults = UserDefaults.standard
        let keys = [
            "fst.accessibility.reduceMotion",
            "fst.accessibility.lessTransparency",
            "fst.accessibility.moreContrast",
        ]
        let saved = keys.map { defaults.object(forKey: $0) }
        defaults.set(reduceMotion, forKey: keys[0])
        defaults.set(lessTransparency, forKey: keys[1])
        defaults.set(false, forKey: keys[2])
        return {
            for (key, value) in zip(keys, saved) {
                if let value {
                    defaults.set(value, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }
    }

    private func hostCarousel(
        page: FirstRunPageKey, slideID: String,
        size: CGSize = CGSize(width: 393, height: 700)
    ) throws -> (
        window: UIWindow, carousel: UKFirstRunCarouselViewController,
        slide: UKFirstRunSlideView, stage: UKFirstRunDemoSlot
    ) {
        let definition = try #require(
            FirstRunCatalog.slides(for: page).first { $0.id == slideID }
        )
        let carousel = UKFirstRunCarouselViewController(
            page: page, slides: [definition], session: sessionWithoutReads(Starts())
        ) {}
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = carousel
        window.makeKeyAndVisible()
        carousel.view.frame = window.bounds
        carousel.view.setNeedsLayout()
        carousel.view.layoutIfNeeded()
        let slide = try #require(
            descendants(in: carousel.view).compactMap { $0 as? UKFirstRunSlideView }.first
        )
        let stage = try #require(
            descendants(in: slide).compactMap { $0 as? UKFirstRunDemoSlot }.first
        )
        return (window, carousel, slide, stage)
    }

    private func entranceItems(in carousel: UKFirstRunCarouselViewController) -> [UIView] {
        let stageItems = descendants(in: carousel.view)
            .compactMap { $0 as? UKFirstRunDemoSlot }
            .flatMap(\.entranceItems)
            .map(\.view)
        let catalogueItems = descendants(in: carousel.view)
            .compactMap { $0 as? UKFirstRunSongListPreview }
            .flatMap(\.entrances)
            .map(\.view)
        var seen = Set<ObjectIdentifier>()
        return (catalogueItems + stageItems).filter {
            seen.insert(ObjectIdentifier($0)).inserted
        }
    }

    private func narrationLabels(in slide: UKFirstRunSlideView) -> [UILabel] {
        let narration = descendants(in: slide).compactMap { $0 as? UKScrollView }.first {
            $0.accessibilityIdentifier == "fst.first-run.narration"
        }
        return narration?.subviews.compactMap { $0 as? UILabel } ?? []
    }

    private func ax5BodyStage(
        page: FirstRunPageKey, slideID: String
    ) throws -> (host: UIView, slide: UKFirstRunSlideView, stage: UIView) {
        let definition = try #require(
            FirstRunCatalog.slides(for: page).first { $0.id == slideID }
        )
        let slide = UKFirstRunSlideView(
            page: page, slide: definition,
            session: sessionWithoutReads(Starts()),
            scoreHistoryEntries: [], preview: nil, layout: { .standardPhone }
        )
        slide.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        slide.traitOverrides.horizontalSizeClass = .regular
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 488, height: 760))
        host.addSubview(slide)
        slide.apply(.init(
            arrangement: .stacked,
            footerArrangement: .inline,
            scrollMode: .body,
            stage: .init(x: 16, y: 8, width: 456, height: 300),
            narration: .init(x: 16, y: 316, width: 456, height: 300),
            footer: .init(x: 16, y: 694, width: 456, height: 66),
            leadingMargin: 16,
            trailingMargin: 16
        ))
        host.layoutIfNeeded()
        let stage = try #require(descendants(in: slide).first {
            $0.accessibilityIdentifier == "fst.first-run.stage"
        })
        #expect(abs(stage.bounds.width - 456) <= 0.5)
        return (host, slide, stage)
    }

    @Test("Mounted Songs row demos never start catalogue or Shop work")
    func rowDemosDoNotReadServices() {
        let starts = Starts()
        let session = sessionWithoutReads(starts)
        let kinds: [UKFirstRunSongsPreview.Kind] = [
            .songList, .instrumentIcons, .metadata,
            .shop(.highlights), .shop(.new), .shop(.leaving),
        ]
        for kind in kinds {
            let demo = UKFirstRunSongsPreview(session: session, kind: kind)
            demo.frame = CGRect(x: 0, y: 0, width: 360, height: 280)
            demo.firstRunDemoAvailableSizeDidChange(
                .init(size: demo.bounds.size, isSplit: true, reduceMotion: true)
            )
            demo.firstRunDemoSetActive(true, animated: false)
            demo.layoutIfNeeded()
        }
        #expect(starts.value == 0)
    }

    @Test(
        "Select and Switch P15–P16 use the circular identity showcase without a UIToolbar",
        arguments: [
            ("statistics-select-profile", ProfileIdentityAction.select.systemImage),
            ("statistics-switch-profile", ProfileIdentityAction.switchTo.systemImage),
        ]
    )
    func profileIdentitySpecimen(_ pair: (String, String)) throws {
        let hosted = try hostCarousel(page: .statistics, slideID: pair.0)
        defer { hosted.window.isHidden = true }
        let specimen = try #require(
            descendants(in: hosted.stage).compactMap { $0 as? UKFirstRunBarSpecimen }.first
        )
        #expect(descendants(in: specimen).compactMap { $0 as? UIToolbar }.isEmpty)
        let circle = try #require(descendants(in: specimen).first {
            $0.accessibilityIdentifier == "fst.first-run.demo.\(pair.0).circle"
        })
        let icon = try #require(descendants(in: circle).compactMap { $0 as? UIImageView }.first)
        #expect(icon.accessibilityIdentifier == pair.1)
        #expect(specimen.accessibilityElementsHidden)
        #expect(circle.accessibilityElementsHidden)
        #expect(hosted.slide.demoMetrics.minimumHeight == 56)
        #expect(hosted.slide.demoMetrics.preferredHeight == 68)
    }

    @Test("Icons placeholders show status chips inside the measured card", arguments: [
        CGFloat(323), 520,
    ])
    func iconsPlaceholderShowsChips(width: CGFloat) throws {
        let demo = UKFirstRunSongsPreview(
            session: sessionWithoutReads(Starts()), kind: .instrumentIcons
        )
        demo.frame = CGRect(x: 0, y: 0, width: width, height: 320)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: true, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let skeleton = try identified(
            "fst.first-run.demo.songs-icons.skeleton.0", in: demo
        )
        #expect(!skeleton.isHidden)
        skeleton.layoutIfNeeded()
        let chips = try #require(
            descendants(in: skeleton).first { $0 is UKSongStatusChipsView }
        )
        #expect(chips.bounds.height > 0)
        #expect(skeleton.bounds.insetBy(dx: -0.5, dy: -0.5).contains(chips.frame))
    }

    @Test("Songs row demos publish measured reflow metrics and sibling IDs")
    func rowFamilyUsesStageContract() throws {
        let starts = Starts()
        let demo = UKFirstRunSongsPreview(
            session: sessionWithoutReads(starts), kind: .shop(.new)
        )
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 220)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: true, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        #expect(demo.firstRunDemoMetrics.fit == .reflow)
        #expect(demo.firstRunDemoMetrics.minimumHeight == 84)
        _ = try identified("fst.first-run.demo.songs-new-in-shop.canvas", in: demo)
        _ = try identified("fst.first-run.demo.songs-new-in-shop.row.0", in: demo)
        _ = try identified("fst.first-run.demo.songs-new-in-shop.skeleton.0", in: demo)
        #expect(demo.accessibilityElementsHidden)
    }

    @Test("Every Songs row kind publishes a pure whole-row body measurement")
    func songsKindsMeasureWholeRowsWithoutMutatingTheDemo() {
        let kinds: [UKFirstRunSongsPreview.Kind] = [
            .songList, .instrumentIcons, .metadata,
            .shop(.highlights), .shop(.new), .shop(.leaving),
            .itemShopRows(nil), .itemShopRows(.new), .itemShopRows(.leavingTomorrow),
        ]
        for kind in kinds {
            let demo = UKFirstRunSongsPreview(
                session: sessionWithoutReads(Starts()), kind: kind
            )
            demo.traitOverrides.preferredContentSizeCategory =
                .accessibilityExtraExtraExtraLarge
            demo.frame = CGRect(x: 0, y: 0, width: 313, height: 169)
            let frames = descendants(in: demo).map { ($0, $0.frame, $0.isHidden) }
            let first = demo.firstRunDemoBodyHeight(width: 313)
            let second = demo.firstRunDemoBodyHeight(width: 313)
            #expect((first ?? 0) > 0, "\(kind.slideID) publishes a compact whole row")
            #expect(first == second, "\(kind.slideID) is stable across repeated measurement")
            for (view, frame, hidden) in frames {
                #expect(view.frame == frame, "\(kind.slideID) did not move \(view)")
                #expect(view.isHidden == hidden, "\(kind.slideID) did not change visibility")
            }
        }
    }

    @Test("SE landscape AX5 Songs icons resolves a split into scrollable body mode")
    func seLandscapeAX5SongsIconsEscapesNarrowSplit() async throws {
        let definition = try #require(
            FirstRunCatalog.slides(for: .songs).first { $0.id == "songs-icons" }
        )
        let carousel = UKFirstRunCarouselViewController(
            page: .songs, slides: [definition], session: sessionWithoutReads(Starts())
        ) {}
        carousel.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        carousel.traitOverrides.horizontalSizeClass = .regular
        carousel.traitOverrides.verticalSizeClass = .compact
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 667, height: 297))
        window.rootViewController = carousel
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        carousel.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
        carousel.view.layoutIfNeeded()
        carousel.presentationDidFinish(animated: false)
        carousel.view.layoutIfNeeded()

        let plan = try #require(carousel.appliedPlan)
        #expect(plan.arrangement == .stacked)
        #expect(plan.scrollMode == .body)
        let stage = try #require(descendants(in: carousel.view).first {
            $0.accessibilityIdentifier == "fst.first-run.stage"
        })
        #expect(stage.bounds.width > 600)
        let row = try #require(descendants(in: carousel.view).first {
            $0.accessibilityIdentifier == "fst.first-run.demo.songs-icons.row.0"
                && !$0.isHidden
        })
        let rowFrame = row.convert(row.bounds, to: stage)
        #expect(stage.bounds.insetBy(dx: -0.5, dy: -0.5).contains(rowFrame))
        #expect(descendants(in: carousel.view).compactMap { $0 as? UIScrollView }.contains {
            $0.isScrollEnabled && $0.contentSize.height > $0.bounds.height
        })

        carousel.view.layoutIfNeeded()
        let dirty = descendants(in: carousel.view).filter { $0.layer.needsLayout() }
        #expect(dirty.isEmpty, "layout settles immediately: \(dirty.map { type(of: $0) })")
    }

    @Test("AX5 body mode keeps whole Songs icon and metadata rows inside the stage")
    func songsRowsRemainWholeAtAX5BodyWidth() throws {
        for (slideID, rowID) in [
            ("songs-icons", "fst.first-run.demo.songs-icons.row.0"),
            ("songs-metadata", "fst.first-run.demo.songs-metadata.row.0"),
        ] {
            let mounted = try ax5BodyStage(page: .songs, slideID: slideID)
            let row = try identified(rowID, in: mounted.slide)
            let frame = row.convert(row.bounds, to: mounted.stage)
            #expect(!row.isHidden, "\(slideID) has one complete row")
            #expect(
                mounted.stage.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame),
                "\(slideID) row remains inside the body stage"
            )
            #expect(
                descendants(in: mounted.slide).first {
                    $0.accessibilityIdentifier == "fst.first-run.demo.\(slideID).canvas"
                }?.accessibilityElementsHidden == true
            )
            withExtendedLifetime(mounted.host) {}
        }
    }

    @Test("AX5 form-sheet overflow budgets a whole Songs compact sample")
    func formSheetOverflowUsesActualWidthSample() async throws {
        let definition = try #require(
            FirstRunCatalog.slides(for: .songs).first { $0.id == "songs-icons" }
        )
        let carousel = UKFirstRunCarouselViewController(
            page: .songs, slides: [definition],
            session: sessionWithoutReads(Starts())
        ) {}
        carousel.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        carousel.traitOverrides.horizontalSizeClass = .regular
        let navigation = UINavigationController(rootViewController: carousel)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 520, height: 983))
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        navigation.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
        navigation.view.layoutIfNeeded()
        carousel.presentationDidFinish(animated: false)
        carousel.view.layoutIfNeeded()

        let slide = try #require(
            descendants(in: carousel.view).compactMap { $0 as? UKFirstRunSlideView }.first
        )
        let stage = try #require(descendants(in: carousel.view).first {
            $0.accessibilityIdentifier == "fst.first-run.stage"
        })
        let row = try #require(
            descendants(in: carousel.view).first {
                $0.accessibilityIdentifier == "fst.first-run.demo.songs-icons.row.0"
            },
            "stage=\(stage.bounds.size), required=\(slide.demoBodyHeight(width: stage.bounds.width) ?? -1)"
        )
        let frame = row.convert(row.bounds, to: stage)
        #expect(!row.isHidden)
        if let scroll = stage.subviews.compactMap({ $0 as? UIScrollView }).first,
           let required = slide.demoBodyHeight(width: stage.bounds.width),
           required > stage.bounds.height + 0.5 {
            #expect(scroll.contentSize.height + 0.5 >= required)
            #expect(row.bounds.height > 0 && row.bounds.width <= stage.bounds.width + 0.5)
        } else {
            #expect(stage.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
            if let required = slide.demoBodyHeight(width: stage.bounds.width) {
                #expect(stage.bounds.height + 0.5 >= required)
            }
        }
    }

    @Test("Paths body-height measurement settles the shell layout instead of looping")
    func pathsBodyMeasurementSettlesLayout() async throws {
        let definition = try #require(
            FirstRunCatalog.slides(for: .songInfo).first { $0.id == "songinfo-paths" }
        )
        let carousel = UKFirstRunCarouselViewController(
            page: .songInfo, slides: [definition],
            session: sessionWithoutReads(Starts())
        ) {}
        let navigation = UINavigationController(rootViewController: carousel)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 440, height: 956))
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        navigation.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
        carousel.presentationDidFinish(animated: false)
        navigation.view.layoutIfNeeded()

        func dirty(_ view: UIView) -> [UIView] {
            (view.layer.needsLayout() ? [view] : []) + view.subviews.flatMap(dirty)
        }
        let pending = dirty(navigation.view)
        #expect(pending.isEmpty, "still dirty after a layout pass: \(pending.map { type(of: $0) })")
    }

    @Test("Sort lesson controls mutate only local state and remain named buttons")
    func sortLessonIsInteractive() throws {
        let starts = Starts()
        let demo = UKFirstRunSortDemo(session: sessionWithoutReads(starts))
        demo.frame = CGRect(x: 0, y: 0, width: 472, height: 330)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let artist = try #require(
            try identified("fst.first-run.demo.songs-sort.mode.artist", in: demo) as? UKRadioRow
        )
        artist.sendActions(for: .touchUpInside)
        #expect(artist.accessibilityTraits.contains(.selected))
        let ascending = try #require(
            try identified(
                "fst.first-run.demo.songs-sort.direction.ascending", in: demo
            ) as? UIControl
        )
        ascending.sendActions(for: .touchUpInside)
        #expect(ascending.accessibilityTraits.contains(.selected))
        #expect(demo.firstRunDemoMetrics.interactive)
        #expect(demo.firstRunDemoMetrics.minimumWidth == 220)
        #expect(starts.value == 0)
    }

    @Test("Sort lesson lays out and reads visible modes in catalogue order", arguments: [
        CGSize(width: 323, height: 260), CGSize(width: 472, height: 330),
    ])
    func sortLessonKeepsModeOrder(size: CGSize) throws {
        let demo = UKFirstRunSortDemo(session: sessionWithoutReads(Starts()))
        demo.frame = CGRect(origin: .zero, size: size)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: size, isSplit: true, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let rows = ["title", "artist", "year"].compactMap { mode in
            descendants(in: demo).first {
                $0.accessibilityIdentifier == "fst.first-run.demo.songs-sort.mode.\(mode)"
                    && $0.superview != nil && !$0.isHidden
            }
        }
        try #require(
            rows.count >= 2
        )
        let tops = rows.map { $0.convert($0.bounds, to: demo).minY }
        #expect(tops == tops.sorted())
        let section = try #require(
            descendants(in: demo)
                .compactMap { $0 as? UKFirstRunFormSectionView }
                .first { section in
                    guard let first = rows.first else { return false }
                    return descendants(in: section).contains { $0 === first }
                }
        )
        let order = (section.accessibilityElements ?? []).compactMap {
            ($0 as? UIView)?.accessibilityIdentifier
        }.filter {
            $0.contains(".mode.")
                && !$0.hasSuffix(".heading")
                && !$0.hasSuffix(".hint")
        }
        #expect(order == rows.compactMap(\.accessibilityIdentifier))
    }

    @Test("Filter lesson rows keep their switches and insets inside the stage", arguments: [
        CGSize(width: 323, height: 300), CGSize(width: 360, height: 420),
    ])
    func filterLessonRowsFitStage(size: CGSize) throws {
        let demo = UKFirstRunInstrumentFilterDemo(instruments: [.lead, .bass])
        demo.frame = CGRect(origin: .zero, size: size)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: size, isSplit: true, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let switches = descendants(in: demo).compactMap { $0 as? UKRowSwitch }
            .filter { $0.row?.isHidden == false }
        try #require(!switches.isEmpty)
        var previousBottom = -CGFloat.infinity
        for item in switches {
            let row = try #require(item.row)
            row.layoutIfNeeded()
            let rowFrame = row.convert(row.bounds, to: demo)
            let switchFrame = item.convert(item.bounds, to: demo)
            #expect(demo.bounds.insetBy(dx: -0.5, dy: -0.5).contains(rowFrame))
            #expect(rowFrame.insetBy(dx: -0.5, dy: -0.5).contains(switchFrame))
            #expect(rowFrame.minY >= previousBottom - 0.5)
            previousBottom = rowFrame.maxY
            for label in descendants(in: row).compactMap({ $0 as? UILabel })
                where !label.isHidden && !(label.text ?? "").isEmpty {
                let frame = label.convert(label.bounds, to: row)
                #expect(frame.minY >= 7.5 && frame.maxY <= row.bounds.height - 7.5)
                #expect(frame.maxX <= switchFrame.minX - rowFrame.minX - 11.5)
            }
        }
    }

    @Test("Filter lesson exposes chart state and switch rows through its own IDs")
    func filterLessonIsInteractive() throws {
        let demo = UKFirstRunInstrumentFilterDemo(instruments: [.lead, .bass])
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 300)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let season = try #require(
            try identified(
                "fst.first-run.demo.songs-filter.toggle.season", in: demo
            ) as? UKRowSwitch
        )
        #expect(!season.isOn)
        season.flip(animated: false)
        #expect(season.isOn)
        let selector = try #require(
            descendants(in: demo).first {
                $0.accessibilityIdentifier
                    == "fst.first-run.demo.songs-filter.instrument"
            }
        )
        #expect(selector is UKInstrumentSelectorView)
        #expect(demo.firstRunDemoMetrics.minimumWidth == 176)
        #expect(demo.firstRunDemoMetrics.interactive)
    }

    @Test("Lane 3 form demos host their controls inside modal cards")
    func lane3FormsUseModalCards() throws {
        let demos: [UIView] = [
            UKFirstRunSortDemo(session: sessionWithoutReads(Starts())),
            UKFirstRunSuggestionTypesDemo(),
            UKFirstRunInstrumentFilterDemo(
                lesson: .songs, instruments: [.lead, .bass]
            ),
        ]
        for demo in demos {
            demo.frame = CGRect(x: 0, y: 0, width: 360, height: 420)
            (demo as? any UKFirstRunDemoHosting)?
                .firstRunDemoAvailableSizeDidChange(
                    .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
                )
            demo.layoutIfNeeded()
            let card = try #require(
                descendants(in: demo).compactMap { $0 as? UKFirstRunModalCard }.first
            )
            let content = card.contentView
            #expect(content.bounds.width <= card.bounds.width - 39.5)
            #expect(!content.subviews.isEmpty)
        }
    }

    @Test("Seven instruments use the compact picker at SE 3 width and stop on first interaction")
    func instrumentRotationUsesSECompactPickerAndStops() throws {
        let demo = UKFirstRunInstrumentFilterDemo(
            lesson: .songs, instruments: Instrument.allCases
        )
        demo.frame = CGRect(x: 0, y: 0, width: 375, height: 320)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: false)
        )
        demo.layoutIfNeeded()
        let next = try #require(
            try identified(
                "fst.first-run.demo.songs-filter.instrument.next", in: demo
            ) as? UIControl
        )
        #expect(descendants(in: demo).contains {
            $0.accessibilityIdentifier
                == "fst.first-run.demo.songs-filter.instrument.previous"
        })
        demo.firstRunDemoSetActive(true, animated: false)
        next.sendActions(for: .touchUpInside)
        #expect(demo.debugRotationStoppedByUser)
    }

    @Test("Live Shop data distinguishes redacted Gate 1 from simulated Gate 2 and bag truth")
    func shopGateTruthAndBadge() async throws {
        let restore = accessibilitySettings(reduceMotion: true)
        defer { restore() }
        let session = try fixtureSession()
        _ = try await session.catalog()

        let redacted = UKFirstRunSongsPreview(
            session: session, kind: .shop(.new)
        )
        redacted.frame = CGRect(x: 0, y: 0, width: 360, height: 240)
        redacted.firstRunDemoAvailableSizeDidChange(
            .init(size: redacted.bounds.size, isSplit: false, reduceMotion: true)
        )
        redacted.firstRunDemoSetActive(true, animated: false)
        redacted.layoutIfNeeded()
        let caption = try identified(
            "fst.first-run.demo.songs-new-in-shop.caption", in: redacted
        )
        #expect(caption.isHidden)
        #expect(descendants(in: redacted).compactMap { $0 as? UKSongRowView }
            .allSatisfy { $0.isHidden && !$0.debugShowsShopBadge })

        _ = try await session.shop()
        let live = UKFirstRunSongsPreview(
            session: session, kind: .shop(.new)
        )
        live.frame = redacted.frame
        live.firstRunDemoAvailableSizeDidChange(
            .init(size: live.bounds.size, isSplit: false, reduceMotion: true)
        )
        live.firstRunDemoSetActive(true, animated: false)
        live.layoutIfNeeded()
        let liveCaption = try identified(
            "fst.first-run.demo.songs-new-in-shop.caption", in: live
        )
        #expect(!liveCaption.isHidden)
        let rows = descendants(in: live).compactMap { $0 as? UKSongRowView }
            .filter { !$0.isHidden }
        #expect(rows.contains { $0.debugShowsShopBadge })
        #expect(rows.allSatisfy { !$0.debugShowsLeavingClock })
    }

    @Test("Navigation lesson selects locally without opening a route")
    func navigationLessonIsInteractive() throws {
        let starts = Starts()
        let demo = UKFirstRunNavigationDemo(
            session: sessionWithoutReads(starts),
            layout: { .standardPhone }
        )
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 440))
        window.rootViewController = host
        host.view.addSubview(demo)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 260)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let tabBar = demo.debugTabBar
        let settings = try #require(
            tabBar.items?.first {
                $0.accessibilityIdentifier
                    == "fst.first-run.demo.songs-navigation.settings"
            }
        )
        #expect(!demo.accessibilityElementsHidden)
        #expect(demo.accessibilityElements as? [UIView] == [tabBar])
        demo.tabBar(tabBar, didSelect: settings)
        #expect(demo.debugSelectedID == "settings")
        #expect(demo.debugPlaybackStoppedByUser)
        #expect(demo.accessibilityValue == "bottom")
        #expect(demo.firstRunDemoMetrics.minimumWidth == 320)
        #expect(starts.value == 0)
    }

    @Test("Entrance rise is presentation-only, so a frame set mid-entrance stays put")
    func entranceKeepsModelFrame() {
        let view = UIView()
        UKFirstRunSlideView.enter(view, delay: 0.2, visible: false, animated: true, rise: 12)
        let target = CGRect(x: 10, y: 20, width: 100, height: 40)
        view.frame = target
        #expect(view.transform == .identity)
        #expect(view.layer.animationKeys()?.count == 2)
        view.layer.removeAllAnimations()
        #expect(view.frame == target)
        #expect(view.alpha == 1)
    }

    @Test("Navigation lesson's accessibility-size rows grow to their wrapped titles")
    func navigationLessonRowsFitAccessibilityTitles() throws {
        let demo = UKFirstRunNavigationDemo(
            session: sessionWithoutReads(Starts()),
            layout: {
                DeviceLayout(
                    pose: .standard,
                    orientation: .landscape,
                    widthClass: .regular,
                    sectionChrome: .sidebar,
                    contentArrangement: .stack,
                    overlayInsets: .init(),
                    foldFrame: nil
                )
            }
        )
        demo.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 956, height: 440))
        window.rootViewController = host
        host.view.addSubview(demo)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        demo.frame = CGRect(x: 0, y: 0, width: 300, height: 320)
        demo.updateTraitsIfNeeded()
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: true, reduceMotion: true)
        )
        demo.layoutIfNeeded()

        let controls = descendants(in: demo).compactMap { $0 as? UIControl }
            .filter { $0.accessibilityIdentifier?.hasPrefix("fst.first-run.demo.songs-navigation.") == true }
            .sorted { $0.frame.minY < $1.frame.minY }
        #expect(controls.count >= 3)
        for (upper, lower) in zip(controls, controls.dropFirst()) {
            #expect(upper.frame.maxY <= lower.frame.minY + 0.5)
        }
        for control in controls {
            control.layoutIfNeeded()
            let id = try #require(control.accessibilityIdentifier)
            let label = try #require(
                descendants(in: control).first { $0.accessibilityIdentifier == "\(id).label" }
            )
            #expect(label.frame.minY >= -0.5)
            #expect(label.frame.maxY <= control.bounds.height + 0.5)
        }
    }

    @Test("Leaderboards overview fits complete canonical rows without View All")
    func leaderboardsOverviewFitsStage() throws {
        let demo = try #require(UKFirstRunRankingsPreview(slideID: "leaderboards-overview"))
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 667, height: 375))
        window.rootViewController = host
        host.view.addSubview(demo)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        demo.frame = CGRect(x: 0, y: 0, width: 313, height: 241)
        demo.updateTraitsIfNeeded()
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: true, reduceMotion: true)
        )
        demo.layoutIfNeeded()

        let rows = (1...8).compactMap { rank in
            try? identified(
                "fst.first-run.demo.leaderboards-overview.row.\(rank)", in: demo
            )
        }
        #expect(rows.count == 8)
        #expect(rows.prefix(4).allSatisfy { !$0.isHidden })
        let remainingHidden = rows.dropFirst(4).allSatisfy { $0.isHidden }
        #expect(remainingHidden)
        let header = try identified(
            "fst.first-run.demo.leaderboards-overview.header", in: demo
        )
        let card = try #require(
            try identified(
                "fst.first-run.demo.leaderboards-overview.card", in: demo
            ) as? UKGroupSectionView
        )
        #expect(card.separator(above: rows[0]) == nil)
        #expect(card.separator(above: rows[1])?.isHidden == false)
        #expect(card.separator(above: rows[4])?.isHidden == true)
        #expect(!header.isHidden)
        #expect(demo.bounds.contains(card.frame))
        #expect(descendants(in: demo).allSatisfy {
            $0.accessibilityIdentifier != "fst.first-run.demo.leaderboards-your-rank.view-all"
        })
        // Rows enter with the separators above them.
        #expect(demo.firstRunDemoEntranceItems.count == 10)
        #expect(demo.accessibilityElementsHidden)
    }

    @Test("Your Rank keeps the player and canonical CTA inside the fitted card")
    func yourRankFitsAroundPlayer() throws {
        let demo = try #require(UKFirstRunRankingsPreview(slideID: "leaderboards-your-rank"))
        let host = UIViewController()
        host.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 667, height: 375))
        window.rootViewController = host
        host.view.addSubview(demo)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        demo.frame = CGRect(x: 0, y: 0, width: 313, height: 241)
        demo.updateTraitsIfNeeded()
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: true, reduceMotion: true)
        )
        demo.layoutIfNeeded()

        let visibleRanks = (39...45).filter { rank in
            let row = try? identified(
                "fst.first-run.demo.leaderboards-your-rank.row.\(rank)", in: demo
            )
            return row?.isHidden == false
        }
        #expect(visibleRanks == [41, 42, 43])
        let player = try identified(
            "fst.first-run.demo.leaderboards-your-rank.row.42", in: demo
        )
        let card = try identified(
            "fst.first-run.demo.leaderboards-your-rank.card", in: demo
        )
        let action = try identified(
            "fst.first-run.demo.leaderboards-your-rank.view-all", in: demo
        )
        _ = try identified(
            "fst.first-run.demo.leaderboards-your-rank.pulse", in: demo
        )
        #expect(!player.isHidden)
        #expect(demo.bounds.insetBy(dx: -0.5, dy: -0.5).contains(card.convert(card.bounds, to: demo)))
        #expect(action.convert(action.bounds, to: demo).height >= 44)
        #expect(demo.firstRunDemoEntranceItems.count == 8)
    }

    @Test("Rank By fits production radio rows, selects locally and exposes one selected stop")
    func rankByLessonUsesCanonicalRows() throws {
        let demo = UKFirstRunRankByPreview()
        demo.frame = CGRect(x: 0, y: 0, width: 472, height: 402)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()

        let metrics = FirstRunRankByRotation.metrics
        let rows = try metrics.map {
            try #require(
                try identified(
                    "fst.first-run.demo.leaderboards-experimental-metrics.\($0.rawValue)",
                    in: demo
                ) as? UKRadioRow
            )
        }
        #expect(rows.allSatisfy { !$0.isHidden && $0.frame.height >= 44 })
        #expect(rows.filter { $0.accessibilityTraits.contains(.selected) }.map(\.accessibilityIdentifier)
            == ["fst.first-run.demo.leaderboards-experimental-metrics.adjusted"])
        #expect(rows.allSatisfy { $0.accessibilityHint == "Example only. Doesn't change your leaderboards." })
        rows[1].sendActions(for: .touchUpInside)
        #expect(rows[1].accessibilityTraits.contains(.selected))
        #expect(rows.filter { $0.accessibilityTraits.contains(.selected) }.count == 1)
        #expect(demo.firstRunDemoMetrics.interactive)
        #expect(demo.firstRunDemoMetrics.minimumWidth == 240)
        #expect(demo.firstRunDemoEntranceItems.count == 1)
        let heading = try identified(
            "fst.first-run.demo.leaderboards-experimental-metrics.heading", in: demo
        )
        // Clear of the stage's 20 pt continuous corner clip.
        #expect(heading.convert(heading.bounds, to: demo).minX >= 8)
    }

    @Test("The first slide waits for the sheet presentation before its entrance")
    func firstSlideActivatesOnlyAfterPresentation() throws {
        let carousel = UKFirstRunCarouselViewController(
            page: .leaderboards, slides: FirstRunCatalog.slides(for: .leaderboards),
            session: sessionWithoutReads(Starts())
        ) {}
        carousel.loadViewIfNeeded()
        let slide = try #require(
            descendants(in: carousel.view).compactMap { $0 as? UKFirstRunSlideView }.first
        )
        #expect(!slide.isActiveSlide)
        #expect(slide.accessibilityElementsHidden)
        carousel.presentationDidFinish(animated: false)
        #expect(slide.isActiveSlide)
        #expect(!slide.accessibilityElementsHidden)
    }

    @Test("Initial layout holds the stage and rebuilt demo items behind an entrance curtain")
    func initialLayoutBeforePresentationHoldsStageAndDynamicItemsHidden() throws {
        let restore = accessibilitySettings(reduceMotion: false)
        defer { restore() }
        let cases: [(FirstRunPageKey, String, Bool)] = [
            (.songs, "songs-song-list", true),
            (.leaderboards, "leaderboards-overview", true),
            (.rivals, "rivals-overview", true),
            (.shop, "shop-overview", true),
            (.playerHistory, "playerhistory-score-list", true),
            (.suggestions, "suggestions-category-card", true),
            (.songInfo, "songinfo-top-scores", true),
            (.statistics, "statistics-top-songs", true),
            (.statistics, "statistics-drill-down", true),
            (.compete, "compete-hub", false),
            (.statistics, "statistics-select-profile", false),
        ]

        for (page, slideID, expectsItems) in cases {
            let hosted = try hostCarousel(page: page, slideID: slideID)
            defer { hosted.window.isHidden = true }
            hosted.carousel.view.layoutIfNeeded()
            hosted.window.frame.size.height = 680
            hosted.carousel.view.frame = hosted.window.bounds
            hosted.carousel.view.setNeedsLayout()
            hosted.carousel.view.layoutIfNeeded()

            let demoItems = entranceItems(in: hosted.carousel)
            if expectsItems { #expect(!demoItems.isEmpty, "\(slideID) populated entrance items") }
            #expect(hosted.slide.alpha == 0, "\(slideID) slide pending entrance")
            let pendingNarration = narrationLabels(in: hosted.slide)
            #expect(pendingNarration.count == 2)
            #expect(hosted.slide.accessibilityElementsHidden)

            hosted.carousel.presentationDidFinish(animated: true)

            #expect(hosted.slide.alpha == 1)
            #expect(hosted.stage.alpha == 1)
            #expect(!hosted.slide.accessibilityElementsHidden)
            #expect(demoItems.allSatisfy { $0.alpha == 1 })
            let enteredNarration = narrationLabels(in: hosted.slide)
            #expect(enteredNarration.count == 2)
            #expect(enteredNarration.allSatisfy { $0.alpha == 1 })
            let fade = try #require(
                hosted.slide.layer.animation(forKey: UKFirstRunSlideView.entranceFadeKey)
                    as? CABasicAnimation
            )
            #expect((fade.fromValue as? NSNumber)?.doubleValue == 0)
            #expect((fade.toValue as? NSNumber)?.doubleValue == 1)
            #expect(fade.fillMode == .backwards)
        }
    }

    @Test(
        "Reduce Motion and opaque cards settle the first slide before presentation",
        arguments: [false, true]
    )
    func reducedEntranceShowsFirstSlideAtRestBeforePresentation(opaque: Bool) throws {
        let restore = accessibilitySettings(
            reduceMotion: !opaque, lessTransparency: opaque
        )
        defer { restore() }
        for (page, slideID) in [
            (FirstRunPageKey.songs, "songs-song-list"),
            (.leaderboards, "leaderboards-overview"),
            (.rivals, "rivals-overview"),
            (.compete, "compete-hub"),
        ] {
            let hosted = try hostCarousel(page: page, slideID: slideID)
            defer { hosted.window.isHidden = true }
            #expect(hosted.stage.alpha == 1)
            let demoItems = entranceItems(in: hosted.carousel)
            #expect(demoItems.allSatisfy { $0.alpha == 1 })
            let narration = narrationLabels(in: hosted.slide)
            #expect(narration.count == 2)
            #expect(narration.allSatisfy { $0.alpha == 1 })
            #expect(hosted.stage.layer.animationKeys()?.isEmpty ?? true)

            hosted.carousel.presentationDidFinish(animated: false)

            #expect(hosted.stage.alpha == 1)
            #expect(demoItems.allSatisfy { $0.alpha == 1 })
            #expect((demoItems + narration).allSatisfy {
                $0.layer.animation(forKey: UKFirstRunSlideView.entranceFadeKey) == nil
            })
        }
    }

    @Test("Post-entrance resize preserves the stage and entrance animations")
    func postEntranceResizeAndPlaybackDoNotRehideOrStripEntrance() throws {
        let restore = accessibilitySettings(reduceMotion: false)
        defer { restore() }
        for (page, slideID) in [
            (FirstRunPageKey.songs, "songs-song-list"),
            (.playerHistory, "playerhistory-score-list"),
            (.rivals, "rivals-overview"),
        ] {
            let hosted = try hostCarousel(page: page, slideID: slideID)
            defer { hosted.window.isHidden = true }
            let items = entranceItems(in: hosted.carousel)
            #expect(!items.isEmpty)
            hosted.carousel.presentationDidFinish(animated: true)

            #expect(
                hosted.slide.layer.animation(forKey: UKFirstRunSlideView.entranceFadeKey) != nil
            )
            hosted.window.frame.size.height = 675
            hosted.carousel.view.frame = hosted.window.bounds
            hosted.carousel.view.setNeedsLayout()
            hosted.carousel.view.layoutIfNeeded()

            #expect(hosted.slide.alpha == 1)
            #expect(hosted.stage.alpha == 1)
            #expect(items.allSatisfy { $0.alpha == 1 })
            #expect(
                hosted.slide.layer.animation(forKey: UKFirstRunSlideView.entranceFadeKey) != nil
            )
        }
    }

    @Test("Navigation and Song Info score chrome participate in the entrance")
    func navigationAndSongScoresCardChromeJoinEntrance() throws {
        let navigation = UKFirstRunNavigationDemo(
            session: sessionWithoutReads(Starts()), layout: { .standardPhone }
        )
        navigation.frame = CGRect(x: 0, y: 0, width: 360, height: 260)
        navigation.firstRunDemoAvailableSizeDidChange(.init(
            size: navigation.bounds.size, isSplit: false, reduceMotion: false
        ))
        navigation.layoutIfNeeded()
        let navigationEntrance = navigation.firstRunDemoEntranceItems.map(\.view)
        #expect(navigationEntrance.count == 1)
        #expect(navigationEntrance.first is UITabBar)

        let scores = try #require(UKFirstRunSongScoresPreview(slideID: "songinfo-top-scores"))
        scores.frame = CGRect(x: 0, y: 0, width: 360, height: 300)
        scores.firstRunDemoAvailableSizeDidChange(.init(
            size: scores.bounds.size, isSplit: false, reduceMotion: false
        ))
        scores.layoutIfNeeded()
        let group = try #require(
            descendants(in: scores).compactMap { $0 as? UKGroupSectionView }.first
        )
        let scoreEntrance = scores.firstRunDemoEntranceItems.map(\.view)
        let materials = try #require(group.cardSurface?.materialEntranceViews)
        #expect(materials.allSatisfy { material in
            scoreEntrance.contains { $0 === material }
        })
        let separators = descendants(in: scores).compactMap { $0 as? UKHairlineView }
            .filter { !$0.isHidden }
        #expect(!separators.isEmpty)
        #expect(separators.allSatisfy { separator in
            scoreEntrance.contains { $0 === separator }
        })
    }

    @Test("Rank By reflows at AX5 without clipping or drawing partial rows")
    func rankByLessonReflowsAtAX5() throws {
        let demo = UKFirstRunRankByPreview()
        demo.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        demo.frame = CGRect(x: 0, y: 0, width: 294, height: 241)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: true, reduceMotion: true)
        )
        demo.updateTraitsIfNeeded()
        demo.layoutIfNeeded()

        let rows = try FirstRunRankByRotation.metrics.map {
            try identified(
                "fst.first-run.demo.leaderboards-experimental-metrics.\($0.rawValue)",
                in: demo
            )
        }
        let visible = rows.filter { !$0.isHidden }
        #expect(!visible.isEmpty)
        #expect(visible.count < 4)
        let visibleFrames = visible.map { $0.convert($0.bounds, to: demo) }
        #expect(
            visibleFrames.allSatisfy(demo.bounds.contains),
            "demo \(demo.bounds), visible rows \(visibleFrames)"
        )
        #expect(visible.filter {
            $0.accessibilityTraits.contains(.selected)
        }.count == 1)
    }
}

@MainActor
@Suite("UIKit first-run Item Shop demos")
struct FirstRunShopUIKitDemoTests {
    private final class Starts: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        var value: Int { lock.withLock { count } }

        func increment() {
            lock.withLock { count += 1 }
        }
    }

    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    private func identified(_ identifier: String, in view: UIView) throws -> UIView {
        try #require(descendants(in: view).first {
            $0.accessibilityIdentifier == identifier
        })
    }

    private func sessionWithoutReads(_ starts: Starts) -> FestivalSession {
        FestivalSession(factory: { [starts] in
            starts.increment()
            throw FestivalAPIError.invalidResource
        })
    }

    private func fixtureSession() throws -> FestivalSession {
        let bytes = try firstRunLane3FixtureBytes()
        let client = try FestivalAPI(
            transport: FirstRunLane3Transport(
                catalogue: bytes.catalogue, shop: bytes.shop
            )
        )
        return FestivalSession(factory: { client })
    }

    private func accessibilitySettings(reduceMotion: Bool) -> () -> Void {
        let defaults = UserDefaults.standard
        let key = "fst.accessibility.reduceMotion"
        let saved = defaults.object(forKey: key)
        defaults.set(reduceMotion, forKey: key)
        return {
            if let saved {
                defaults.set(saved, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
    }

    @Test("Shop row family mounts without reads and uses slide-specific metrics and cadence")
    func rowFamilyUsesShopContract() throws {
        let starts = Starts()
        let newDemo = UKFirstRunSongsPreview(
            session: sessionWithoutReads(starts), kind: .itemShopRows(.new)
        )
        newDemo.frame = CGRect(x: 0, y: 0, width: 360, height: 220)
        newDemo.firstRunDemoAvailableSizeDidChange(
            .init(size: newDemo.bounds.size, isSplit: true, reduceMotion: true)
        )
        newDemo.firstRunDemoSetActive(true, animated: false)
        newDemo.layoutIfNeeded()
        #expect(newDemo.firstRunDemoMetrics.minimumHeight == 84)
        #expect(newDemo.firstRunDemoEntranceItems.first?.delay == 0)
        #expect(newDemo.firstRunDemoEntranceItems.dropFirst().first?.delay == 0.08)
        _ = try identified("fst.first-run.demo.shop-new-items.ring.0", in: newDemo)
        let newRings = descendants(in: newDemo).filter {
            ($0.accessibilityIdentifier ?? "").hasPrefix("fst.first-run.demo.shop-new-items.ring.")
                && !$0.isHidden
        }
        #expect(newRings.count > 1)
        #expect(newRings.allSatisfy { $0.accessibilityValue == "New" })
        #expect(descendants(in: newDemo).first {
            $0.accessibilityIdentifier == "fst.first-run.demo.shop-new-items.caption"
        }?.isHidden == true)

        let leavingDemo = UKFirstRunSongsPreview(
            session: sessionWithoutReads(starts), kind: .itemShopRows(.leavingTomorrow)
        )
        #expect(leavingDemo.firstRunDemoMetrics.minimumHeight == 84)
        #expect(newDemo.accessibilityElementsHidden && leavingDemo.accessibilityElementsHidden)
        #expect(starts.value == 0)
    }

    @Test("Shop overview uses a measured reflow grid and canonical tile geometry")
    func overviewUsesStageContract() throws {
        let starts = Starts()
        let demo = UKFirstRunSongListPreview(
            session: sessionWithoutReads(starts), kind: .itemShopOverview
        )
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 285)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: true, reduceMotion: true)
        )
        demo.firstRunDemoSetActive(true, animated: false)
        demo.layoutIfNeeded()
        #expect(demo.firstRunDemoMetrics.fit == .reflow)
        #expect(demo.firstRunDemoMetrics.minimumHeight == 96)
        _ = try identified("fst.first-run.demo.shop-overview.canvas", in: demo)
        _ = try identified("fst.first-run.demo.shop-overview.grid", in: demo)
        let tiles = descendants(in: demo).filter {
            $0.accessibilityIdentifier?.hasPrefix(
                "fst.first-run.demo.shop-overview.tile."
            ) == true && !$0.isHidden
        }
        #expect(tiles.count == 15)
        for tile in tiles {
            #expect(demo.bounds.contains(tile.convert(tile.bounds, to: demo)))
            #expect(tile.layer.cornerRadius == 12)
            #expect(tile.layer.borderWidth == 1)
        }
        #expect(demo.accessibilityElementsHidden)
        #expect(starts.value == 0)
    }

    @Test("P30 warm reveal fires once and omits tile stagger under Reduce Motion")
    func overviewWarmRevealFiresOnceWithoutMotion() async throws {
        let restore = accessibilitySettings(reduceMotion: true)
        defer { restore() }
        let session = try fixtureSession()
        _ = try await session.catalog()
        let demo = UKFirstRunSongListPreview(
            session: session, kind: .itemShopOverview
        )
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 285)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.firstRunDemoSetActive(true, animated: false)
        demo.layoutIfNeeded()
        demo.firstRunDemoSetActive(false, animated: false)
        demo.firstRunDemoSetActive(true, animated: false)
        demo.layoutIfNeeded()
        #expect(demo.debugRevealCount == 1)
        #expect(demo.debugGate.showsContent)
        let tiles = descendants(in: demo).filter {
            $0.accessibilityIdentifier?.hasPrefix(
                "fst.first-run.demo.shop-overview.tile."
            ) == true && !$0.isHidden
        }
        #expect(tiles.allSatisfy { $0.layer.animationKeys()?.isEmpty != false })
        #expect(tiles.allSatisfy { $0.alpha == 1 && $0.transform == .identity })
    }

    @Test("P30 cold gate reveals once when the catalogue commits")
    func overviewColdRevealFiresFromGate() async throws {
        let restore = accessibilitySettings(reduceMotion: true)
        defer { restore() }
        // Hold the catalogue read: the gate waits only while one is in flight.
        let bytes = try firstRunLane3FixtureBytes()
        let hold = FirstRunHeldTransport(
            FirstRunLane3Transport(catalogue: bytes.catalogue, shop: bytes.shop)
        )
        let client = try FestivalAPI(transport: hold)
        let session = FestivalSession(factory: { client })
        let load = Task { try await session.catalog() }
        for _ in 0..<100 where !session.isCatalogLoading {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(session.isCatalogLoading)
        let demo = UKFirstRunSongListPreview(
            session: session, kind: .itemShopOverview
        )
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 285)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.firstRunDemoSetActive(true, animated: false)
        #expect(demo.debugRevealCount == 0)
        await hold.release()
        _ = try await load.value
        for _ in 0..<20 where demo.debugRevealCount == 0 {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(demo.debugRevealCount == 1)
    }

    @Test("Player History score list reveals immediately without a modal card")
    func playerHistoryListIsNotWrappedAsAForm() throws {
        let demo = UKFirstRunScoreListDemo(
            entries: FirstRunDemoPool.scoreHistoryDemo(
                now: FirstRunDemoPool.scoreHistoryDemoAnchor(), calendar: .current
            )
        )
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 260)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.firstRunDemoSetActive(true, animated: false)
        demo.layoutIfNeeded()
        #expect(descendants(in: demo).compactMap {
            $0 as? UKFirstRunModalCard
        }.isEmpty)
        #expect(!demo.firstRunDemoEntranceItems.isEmpty)
        #expect(demo.usesOpacityOnlyEntrance || demo.entranceItems.allSatisfy {
            !$0.isHidden
        })
    }

    @Test("Songs artwork survives a paused horizontal swipe and clears only on unmount")
    func songsArtworkSurvivesSwipe() async throws {
        let session = try fixtureSession()
        _ = try await session.catalog()
        let demo = UKFirstRunSongsPreview(
            session: session, kind: .songList
        )
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 420))
        window.rootViewController = host
        host.view.addSubview(demo)
        demo.frame = host.view.bounds
        window.makeKeyAndVisible()
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.firstRunDemoSetActive(true, animated: false)
        demo.layoutIfNeeded()
        #expect(demo.debugAllowsArtwork)
        demo.firstRunDemoPausePlayback(true)
        demo.firstRunDemoSetActive(false, animated: false)
        demo.layoutIfNeeded()
        #expect(demo.debugAllowsArtwork)
        demo.removeFromSuperview()
        #expect(!demo.debugAllowsArtwork)
        window.isHidden = true
    }

    @Test("Artwork tile's production default remains unchanged by the guide resize seam")
    func artworkResizeSeamKeepsProductionDefault() {
        let tile = UKArtworkTileView(size: 44)
        #expect(tile.intrinsicContentSize == CGSize(width: 44, height: 44))
        #expect(tile.layer.cornerRadius == 10)
        tile.setSize(68.8)
        #expect(tile.intrinsicContentSize == CGSize(width: 68.8, height: 68.8))
        #expect(tile.layer.cornerRadius == 10)
    }
}

@MainActor
@Suite("UIKit first-run Suggestions demos")
struct FirstRunSuggestionsUIKitDemoTests {
    private final class Starts: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func increment() { lock.withLock { count += 1 } }
    }

    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    private func identified(_ identifier: String, in view: UIView) throws -> UIView {
        try #require(descendants(in: view).first {
            $0.accessibilityIdentifier == identifier
        })
    }

    private func sessionWithoutReads(_ starts: Starts) -> FestivalSession {
        FestivalSession(factory: { [starts] in
            starts.increment()
            throw FestivalAPIError.invalidResource
        })
    }

    @Test("Global lesson fits canonical switches and keeps local state")
    func globalLessonIsInteractive() throws {
        let demo = UKFirstRunSuggestionTypesDemo()
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 300)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let nearFC = try #require(
            try identified(
                "fst.first-run.demo.suggestions-global-filter.toggle.nearFC", in: demo
            ) as? UKRowSwitch
        )
        #expect(nearFC.isOn)
        nearFC.flip(animated: false)
        let tail = try #require(
            try identified(
                "fst.first-run.demo.suggestions-global-filter.toggle.songRivals", in: demo
            ) as? UKRowSwitch
        )
        tail.flip(animated: false)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: CGSize(width: 294, height: 180), isSplit: true, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: CGSize(width: 472, height: 402), isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        #expect(!nearFC.isOn)
        #expect(!tail.isOn)
        #expect(demo.firstRunDemoMetrics.interactive)
        #expect(demo.firstRunDemoMetrics.minimumWidth == 240)
    }

    @Test("Instrument lesson configures all category switches")
    func instrumentLessonIsConfigured() throws {
        let demo = UKFirstRunInstrumentFilterDemo(
            lesson: .suggestions,
            instruments: Instrument.allCases
        )
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 300)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let nearFC = try #require(
            try identified(
                "fst.first-run.demo.suggestions-instrument-filter.toggle.nearFC", in: demo
            ) as? UKRowSwitch
        )
        #expect(nearFC.isOn)
        nearFC.flip(animated: false)
        let next = try #require(
            try identified(
                "fst.first-run.demo.suggestions-instrument-filter.instrument.next", in: demo
            ) as? UIControl
        )
        next.sendActions(for: .touchUpInside)
        #expect(nearFC.isOn)
        let previous = try #require(
            try identified(
                "fst.first-run.demo.suggestions-instrument-filter.instrument.previous", in: demo
            ) as? UIControl
        )
        previous.sendActions(for: .touchUpInside)
        #expect(!nearFC.isOn)
        let heading = try identified(
            "fst.first-run.demo.suggestions-instrument-filter.heading", in: demo
        )
        #expect((heading as? UILabel)?.text == "Per-Instrument Types")
        let switches = descendants(in: demo).filter {
            $0 is UKRowSwitch
                && $0.accessibilityIdentifier?.hasPrefix(
                    "fst.first-run.demo.suggestions-instrument-filter.toggle."
                ) == true
        }
        #expect(switches.count == SuggestionCategoryType.allCases.count)
    }

    @Test("Cards publish native stage IDs without service reads")
    func cardsUseStageContract() throws {
        let starts = Starts()
        let session = sessionWithoutReads(starts)
        for mode in [UKFirstRunSuggestionsPreview.Mode.category, .scrolling] {
            let demo = UKFirstRunSongsPreview(
                session: session, kind: .suggestions(mode)
            )
            demo.frame = CGRect(x: 0, y: 0, width: 472, height: 402)
            demo.firstRunDemoAvailableSizeDidChange(
                .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
            )
            demo.firstRunDemoSetActive(true, animated: false)
            demo.layoutIfNeeded()
            #expect(demo.firstRunDemoMetrics.fit == .reflow)
            #expect(demo.accessibilityElementsHidden)
        }
        let category = UKFirstRunSongsPreview(
            session: session, kind: .suggestions(.category)
        )
        category.frame = CGRect(x: 0, y: 0, width: 360, height: 300)
        category.firstRunDemoAvailableSizeDidChange(
            .init(size: category.bounds.size, isSplit: true, reduceMotion: true)
        )
        category.layoutIfNeeded()
        _ = try identified(
            "fst.first-run.demo.suggestions-category-card.card", in: category
        )
        _ = try identified(
            "fst.first-run.demo.suggestions-category-card.card.heading", in: category
        )
        _ = try identified(
            "fst.first-run.demo.suggestions-category-card.card.row.0", in: category
        )
        _ = try identified(
            "fst.first-run.demo.suggestions-category-card.card.row.0.badge", in: category
        )
        let scrolling = UKFirstRunSongsPreview(
            session: session, kind: .suggestions(.scrolling)
        )
        scrolling.frame = CGRect(x: 0, y: 0, width: 472, height: 402)
        scrolling.firstRunDemoAvailableSizeDidChange(
            .init(size: scrolling.bounds.size, isSplit: false, reduceMotion: true)
        )
        scrolling.layoutIfNeeded()
        _ = try identified(
            "fst.first-run.demo.suggestions-infinite-scroll.track-clip", in: scrolling
        )
        _ = try identified(
            "fst.first-run.demo.suggestions-infinite-scroll.card.unfc_Solo_Guitar",
            in: scrolling
        )
        #expect(starts.value == 0)
    }

    @Test("AX5 body mode keeps a Suggestions heading and whole first row")
    func categoryCardKeepsCompactSampleAtAX5BodyWidth() throws {
        let definition = try #require(
            FirstRunCatalog.slides(for: .suggestions).first {
                $0.id == "suggestions-category-card"
            }
        )
        let slide = UKFirstRunSlideView(
            page: .suggestions, slide: definition,
            session: sessionWithoutReads(Starts()),
            scoreHistoryEntries: [], preview: nil, layout: { .standardPhone }
        )
        slide.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        slide.traitOverrides.horizontalSizeClass = .regular
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 488, height: 760))
        host.addSubview(slide)
        slide.apply(.init(
            arrangement: .stacked,
            footerArrangement: .inline,
            scrollMode: .body,
            stage: .init(x: 16, y: 8, width: 456, height: 300),
            narration: .init(x: 16, y: 316, width: 456, height: 300),
            footer: .init(x: 16, y: 694, width: 456, height: 66),
            leadingMargin: 16,
            trailingMargin: 16
        ))
        host.layoutIfNeeded()
        let stage = try #require(descendants(in: slide).first {
            $0.accessibilityIdentifier == "fst.first-run.stage"
        })
        let card = try identified(
            "fst.first-run.demo.suggestions-category-card.card", in: slide
        )
        let heading = try identified(
            "fst.first-run.demo.suggestions-category-card.card.heading", in: slide
        )
        let row = try identified(
            "fst.first-run.demo.suggestions-category-card.card.row.0", in: slide
        )
        for item in [card, heading, row] {
            let frame = item.convert(item.bounds, to: stage)
            #expect(stage.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }
        #expect(
            descendants(in: slide).contains {
                $0.accessibilityIdentifier
                    == "fst.first-run.demo.suggestions-category-card"
                    && $0.accessibilityElementsHidden
            }
        )
        withExtendedLifetime(host) {}
    }

    @Test("Infinite scroll starts after activation when layout creates overflow")
    func infiniteScrollStartsAfterMeasuredOverflow() async throws {
        let demo = UKFirstRunSuggestionsPreview(
            session: sessionWithoutReads(Starts()), mode: .scrolling
        )
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 180)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: false)
        )
        demo.firstRunDemoSetActive(true, animated: false)
        demo.layoutIfNeeded()
        let track = try identified(
            "fst.first-run.demo.suggestions-infinite-scroll.track", in: demo
        )
        #expect(track.bounds.height > demo.bounds.height)
        try await Task.sleep(for: .milliseconds(350))
        #expect(track.transform.ty < -1)
    }
}

@MainActor
@Suite("UIKit first-run narration layout")
struct FirstRunNarrationLayoutUITests {
    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    @Test("Narration relayout keeps Compete and a non-Compete slide inside its clip")
    func transformedTextKeepsRestingFrames() throws {
        let cases: [(FirstRunPageKey, FirstRunSlide)] = [
            (.songs, try #require(
                FirstRunCatalog.slides(for: .songs).first {
                    $0.id == "songs-song-list"
                }
            )),
            (.compete, try #require(
                FirstRunCatalog.slides(for: .compete).first {
                    $0.id == "compete-hub"
                }
            )),
        ]
        let plan = FirstRunModalLayout.solve(.init(
            width: 520, height: 500,
            stackedNarrationHeight: 100, splitNarrationHeight: 100,
            minimumNarrationLineHeight: 30, minimumDemoHeight: 180,
            preferredDemoHeight: 300, stackedFooterHeight: 88
        ))

        for (page, definition) in cases {
            let slide = UKFirstRunSlideView(
                page: page, slide: definition,
                session: FestivalSession(factory: {
                    throw FestivalAPIError.invalidResource
                }),
                scoreHistoryEntries: [],
                preview: nil, layout: { .standardPhone }
            )
            slide.frame = CGRect(x: 0, y: 0, width: 520, height: 500)
            slide.apply(plan)
            let title = try #require(descendants(in: slide).compactMap {
                $0 as? UILabel
            }.first { $0.text == definition.title })
            let description = try #require(descendants(in: slide).compactMap {
                $0 as? UILabel
            }.first { $0.text == definition.description })
            let narration = try #require(descendants(in: slide).first {
                $0 is UKScrollView
                    && $0.accessibilityIdentifier == "fst.first-run.narration"
            })

            title.transform = CGAffineTransform(translationX: 0, y: 12)
            description.transform = CGAffineTransform(translationX: 0, y: 12)
            slide.apply(plan)
            title.transform = .identity
            description.transform = .identity

            for label in [title, description] {
                let frame = label.convert(label.bounds, to: narration)
                #expect(frame.minY >= -0.5)
                #expect(frame.maxY <= narration.bounds.maxY + 0.5)
            }
        }
    }
}
#endif
