#if os(iOS)
import FestivalCore
import FestivalDesign
import Foundation
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit first-run Songs demos")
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
}
#endif
