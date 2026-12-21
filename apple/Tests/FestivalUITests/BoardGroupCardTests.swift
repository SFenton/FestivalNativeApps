import Testing
@testable import FestivalUI
import FestivalDesign
#if os(macOS)
import AppKit
#endif

// MARK: - Segment rules (issue #543)

/// A full board's rows are segments of one group card per column (owner #543,
/// leaderboard-row R10): the first row carries the card's top corners, the last its
/// bottom corners.
@Suite struct BoardGroupSegmentTests {
    @Test("One column: the first row opens the card, the last closes it, a lone row does both")
    func oneColumn() {
        let segments = (0..<3).map { FestivalGroupSegment.position(index: $0, count: 3, columns: 1) }
        #expect(segments.map(\.isFirst) == [true, false, false])
        #expect(segments.map(\.isLast) == [false, false, true])
        #expect(segments.allSatisfy { !$0.fillsPair })
        let lone = FestivalGroupSegment.position(index: 0, count: 1, columns: 1)
        #expect(lone.isFirst && lone.isLast)
    }

    @Test("Wide-columns pairs: each column is its own card, a short last row closes both")
    func twoColumns() {
        // Row-major: 0 1 / 2 3 / 4 — the left column ends at 4, the right at 3.
        let segments = (0..<5).map { FestivalGroupSegment.position(index: $0, count: 5, columns: 2) }
        #expect(segments.map(\.isFirst) == [true, true, false, false, false])
        #expect(segments.map(\.isLast) == [false, false, false, true, true])
        #expect(segments.allSatisfy { $0.fillsPair })
        // A page of one row in two columns: one card in the left column only.
        let single = FestivalGroupSegment.position(index: 0, count: 1, columns: 2)
        #expect(single.isFirst && single.isLast)
    }

    @Test("A column count below one reads as one column")
    func invalidColumns() {
        #expect(FestivalGroupSegment.position(index: 1, count: 3, columns: 0)
            == FestivalGroupSegment.position(index: 1, count: 3, columns: 1))
    }

    @Test("Only the card's ends are rounded, with the group card's radius")
    @MainActor func cornerRadii() {
        let radius = FestivalGroupCardMetrics.cornerRadius
        let first = FestivalGroupSegment(isFirst: true, isLast: false).cornerRadii(radius)
        #expect(first.topLeading == 22 && first.topTrailing == 22)
        #expect(first.bottomLeading == 0 && first.bottomTrailing == 0)
        let middle = FestivalGroupSegment(isFirst: false, isLast: false).cornerRadii(radius)
        #expect([middle.topLeading, middle.topTrailing, middle.bottomLeading, middle.bottomTrailing] == [0, 0, 0, 0])
        let last = FestivalGroupSegment(isFirst: false, isLast: true).cornerRadii(radius)
        #expect(last.topLeading == 0 && last.bottomLeading == 22 && last.bottomTrailing == 22)
    }

    @Test("Segment rows are grouped rows: no card of their own, the selected row a flat band")
    func segmentRowsAreGrouped() {
        // The segment sets `festivalGroupedRow`, so rows take the grouped treatment.
        #expect(RankingRowSurface.treatment(isSelected: false, card: true, grouped: true) == .bare)
        #expect(RankingRowSurface.treatment(isSelected: true, card: true, grouped: true) == .selectedBand)
    }

    @Test("Hairlines inset to each board row's own padding")
    func separatorInsets() {
        #expect(SongLeaderboardRowCard.horizontalPadding == 14)
        #expect(RankingRowLayout.horizontalPadding == 14)
    }
}

#if os(macOS)
// MARK: - Accessibility

/// Whether a board's rows are realized and laid out as one card: the hosted settle
/// predicate, since the List can report a row's accessibility frame a pass before its
/// final position under load.
///
/// - Parameters:
///   - identifiers: The rows' accessibility identifiers, in page order.
///   - host: The hosting view.
/// - Returns: True once every row has a frame and each abuts the one above it.
@MainActor
func boardRowsAbut(_ identifiers: [String], in host: NSView) -> Bool {
    let frames = identifiers.compactMap { nativeHostedAccessibilityFrame($0, in: host) }
    guard frames.count == identifiers.count else { return false }
    return zip(frames, frames.dropFirst()).allSatisfy { upper, lower in
        let gap = lower.minY - upper.maxY
        return gap >= -0.5 && gap <= 1.5
    }
}

/// Assert that a board's rows read as entries of one card: realized, in reading order
/// top to bottom, each at least one 48 pt row tall (the hit target), the same width,
/// and abutting with only the 1 pt hairline between them, which is no element itself.
///
/// - Parameters:
///   - identifiers: The rows' accessibility identifiers, in page order.
///   - host: The hosting view.
/// - Throws: A row that is not realized.
@MainActor
func expectBoardRowsInOneCard(
    _ identifiers: [String], in host: NSView, sourceLocation: SourceLocation = #_sourceLocation
) throws {
    let frames = try identifiers.map {
        try #require(nativeHostedAccessibilityFrame($0, in: host), "\($0) not realized", sourceLocation: sourceLocation)
    }
    for frame in frames {
        #expect(frame.height >= LeaderboardRowMetrics.minHeight - 0.5, "row \(frame) under 48 pt",
                sourceLocation: sourceLocation)
        #expect(abs(frame.width - frames[0].width) < 1, "row \(frame) vs \(frames[0])",
                sourceLocation: sourceLocation)
    }
    for (upper, lower) in zip(frames, frames.dropFirst()) {
        let gap = lower.minY - upper.maxY
        #expect(gap >= -0.5 && gap <= 1.5, "rows \(upper) and \(lower) are \(gap) pt apart, not one card",
                sourceLocation: sourceLocation)
    }
    let hairline = nativeHostedAccessibilityElement(in: host) { element in
        guard let frame = nativeHostedAccessibilityFrame(of: element, in: host) else { return false }
        return frame.height <= 2 && frame.width > 100 && frames.contains { abs($0.minY - frame.maxY) < 2 }
    }
    #expect(hairline == nil, "a hairline is exposed to accessibility", sourceLocation: sourceLocation)
}

#endif
