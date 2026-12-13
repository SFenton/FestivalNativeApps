#if os(iOS)
@testable import FestivalCore
import Foundation
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit first-run narration centring", .serialized)
struct UKFirstRunNarrationCentringTests {
    private final class Starts: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        func increment() {
            lock.withLock { count += 1 }
        }
    }

    private func sessionWithoutReads() -> FestivalSession {
        let starts = Starts()
        return FestivalSession(factory: { [starts] in
            starts.increment()
            throw FestivalAPIError.invalidResource
        })
    }

    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    private func slide(
        definition: FirstRunSlide,
        layout: DeviceLayout = .standardPhone
    ) -> UKFirstRunSlideView {
        UKFirstRunSlideView(
            page: .leaderboards, slide: definition, session: sessionWithoutReads(),
            scoreHistoryEntries: [], preview: nil, layout: { layout }
        )
    }

    private func plan(
        narrationHeight: CGFloat, scrollMode: FirstRunModalLayout.ScrollMode
    ) -> FirstRunModalLayout {
        .init(
            arrangement: .stacked,
            footerArrangement: .inline,
            scrollMode: scrollMode,
            stage: .init(x: 16, y: 8, width: 361, height: 260),
            narration: .init(
                x: 16, y: 284, width: 361, height: narrationHeight
            ),
            footer: .init(
                x: 16, y: 284 + narrationHeight, width: 361, height: 60
            ),
            leadingMargin: 16,
            trailingMargin: 16
        )
    }

    private func narration(in slide: UKFirstRunSlideView) throws -> UKScrollView {
        try #require(descendants(in: slide).compactMap {
            $0 as? UKScrollView
        }.first {
            $0.accessibilityIdentifier == "fst.first-run.narration"
        })
    }

    private func labels(in narration: UKScrollView) throws -> [UKLabel] {
        let labels = narration.subviews.compactMap { $0 as? UKLabel }
        try #require(labels.count == 2)
        return labels
    }

    @Test func shortNarrationIsCentredInBand() throws {
        let definition = try #require(
            FirstRunCatalog.slides(for: .leaderboards).first
        )
        let mounted = slide(definition: definition)
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 700))
        host.addSubview(mounted)
        mounted.apply(plan(narrationHeight: 260, scrollMode: .none))
        let narration = try self.narration(in: mounted)
        let labels = try self.labels(in: narration)
        let content = labels[0].bounds.height + 10 + labels[1].bounds.height
        let scale = max(1, mounted.traitCollection.displayScale)
        let expected = floor((narration.bounds.height - content) / 2 * scale) / scale

        #expect(abs(labels[0].frame.minY - expected) <= 1 / scale)
        #expect(labels[1].frame.minY == labels[0].frame.maxY + 10)
        #expect(narration.contentOffset == .zero)
    }

    @Test func splitNarrationUsesTheSameBandCentre() throws {
        let definition = try #require(
            FirstRunCatalog.slides(for: .leaderboards).last
        )
        let mounted = slide(definition: definition)
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 667, height: 330))
        host.addSubview(mounted)
        mounted.apply(.init(
            arrangement: .split,
            footerArrangement: .inline,
            scrollMode: .none,
            stage: .init(x: 24, y: 8, width: 300, height: 220),
            narration: .init(x: 340, y: 8, width: 303, height: 220),
            footer: .init(x: 24, y: 268, width: 619, height: 60),
            leadingMargin: 24,
            trailingMargin: 24
        ))
        let narration = try self.narration(in: mounted)
        let labels = try self.labels(in: narration)
        let content = labels[0].bounds.height + 10 + labels[1].bounds.height
        let scale = max(1, mounted.traitCollection.displayScale)
        let expected = floor((narration.bounds.height - content) / 2 * scale) / scale

        #expect(abs(labels[0].frame.minY - expected) <= 1 / scale)
    }

    @Test func ax5NarrationTopAnchorsAndScrolls() throws {
        let definition = try #require(
            FirstRunCatalog.slides(for: .leaderboards).first
        )
        let mounted = slide(definition: definition)
        mounted.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 410))
        host.addSubview(mounted)
        mounted.updateTraitsIfNeeded()
        mounted.apply(plan(narrationHeight: 80, scrollMode: .narration))
        let narration = try self.narration(in: mounted)
        let labels = try self.labels(in: narration)

        #expect(labels[0].frame.minY == 0)
        #expect(narration.isScrollEnabled)
        #expect(narration.contentSize.height > narration.bounds.height)
    }

    @Test func narrationAccessibilityNamesTheCentredTextInOrder() throws {
        let definition = try #require(
            FirstRunCatalog.slides(for: .leaderboards).first
        )
        let mounted = slide(definition: definition)
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 700))
        host.addSubview(mounted)
        mounted.apply(plan(narrationHeight: 240, scrollMode: .none))
        let narration = try self.narration(in: mounted)

        #expect(mounted.accessibilityLabel == "\(definition.title). \(definition.description)")
        #expect(narration.accessibilityLabel == mounted.accessibilityLabel)
        #expect(
            narration.frame.maxY <= host.bounds.height,
            "Narration remains inside the fixed page band"
        )
    }
}
#endif
