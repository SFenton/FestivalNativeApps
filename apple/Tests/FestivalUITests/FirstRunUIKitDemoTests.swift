#if os(iOS)
import FestivalCore
import FestivalDesign
import Foundation
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit first-run demos")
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

    @Test("Navigation lesson selects locally without opening a route")
    func navigationLessonIsInteractive() throws {
        let starts = Starts()
        let demo = UKFirstRunNavigationDemo(
            session: sessionWithoutReads(starts),
            layout: { .standardPhone }
        )
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 260)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let settings = try #require(
            try identified(
                "fst.first-run.demo.songs-navigation.settings", in: demo
            ) as? UIControl
        )
        settings.sendActions(for: .touchUpInside)
        #expect(settings.accessibilityTraits.contains(.selected))
        #expect(demo.accessibilityValue == "bottom")
        #expect(demo.firstRunDemoMetrics.minimumWidth == 80)
        #expect(starts.value == 0)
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
        #expect(visible.allSatisfy {
            demo.bounds.contains($0.convert($0.bounds, to: demo))
        })
        #expect(visible.filter {
            $0.accessibilityTraits.contains(.selected)
        }.count == 1)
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
