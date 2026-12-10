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
        try #require(rows.count >= 2)
        let tops = rows.map { $0.convert($0.bounds, to: demo).minY }
        #expect(tops == tops.sorted())
        let group = try #require(rows.first?.superview)
        let order = (group.accessibilityElements ?? []).compactMap {
            ($0 as? UIView)?.accessibilityIdentifier
        }.filter { $0.contains(".mode.") && !$0.hasSuffix(".heading") }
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
#endif
