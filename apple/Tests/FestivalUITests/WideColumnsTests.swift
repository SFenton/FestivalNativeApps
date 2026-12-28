import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import FestivalUI

// MARK: - Fixtures

/// Window layouts (points) for the wide-columns rule (`.agents/patterns/wide-columns.md`).
private enum Windows {
    static let iPhonePortrait = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 402, height: 874), widthClass: .compact
    ))
    static let largeIPhoneLandscape = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 956, height: 440), widthClass: .regular, heightClass: .compact,
        safeAreaInsets: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62)
    ))
    static let iPadLandscape = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 1194, height: 834), widthClass: .regular, usesSidebarShell: true
    ))
    static let iPadPortrait = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 834, height: 1194), widthClass: .regular, usesSidebarShell: true
    ))
    static let iPadMiniPortrait = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 744, height: 1133), widthClass: .regular, usesSidebarShell: true
    ))
    /// A Stage Manager window just too narrow for two 300 pt columns.
    static let iPadNarrowLandscape = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 600, height: 540), widthClass: .regular, usesSidebarShell: true
    ))
    static let duoFolded = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 466, height: 678), widthClass: .compact,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
        verticalBarEdge: .trailing, hinge: .closed
    ))
    static let duoInnerLandscape = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 951, height: 669), widthClass: .regular,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 84),
        verticalBarEdge: .trailing, hinge: .fullyOpen
    ))
    static let duoInnerPortrait = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .fullyOpen
    ))
    /// Book pose with an active fold off the middle.
    static let duoBook = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 951, height: 669), widthClass: .regular,
        verticalBarEdge: .trailing, hinge: .partiallyOpen,
        divisions: [CGRect(x: 460, y: 0, width: 30, height: 669)]
    ))
}

// MARK: - Column count

/// Full regular-width, regular-height windows pair in both orientations and on both devices.
@Test func wideColumnsFollowWindowShapeAndSizeClasses() {
    #expect(WideColumns.count(layout: Windows.iPadLandscape) == 2)
    #expect(WideColumns.count(layout: Windows.duoInnerLandscape) == 2)
    #expect(WideColumns.count(layout: Windows.duoBook) == 2)
    #expect(WideColumns.count(layout: Windows.iPadPortrait) == 2)
    #expect(WideColumns.count(layout: Windows.iPadMiniPortrait) == 2)
    #expect(WideColumns.count(layout: Windows.duoInnerPortrait) == 2)
    #expect(WideColumns.count(layout: Windows.duoFolded) == 1)
    #expect(WideColumns.count(layout: Windows.iPhonePortrait) == 1)
    #expect(WideColumns.count(layout: Windows.largeIPhoneLandscape) == 1)
    #expect(WideColumns.count(layout: Windows.iPadNarrowLandscape) == 1)
}

/// A measured page width narrows the decision independently of window orientation.
@Test func wideColumnsUseMeasuredWidthAndColumnSizeClasses() {
    #expect(WideColumns.count(layout: Windows.iPadLandscape, width: 1210) == 2)
    #expect(WideColumns.count(layout: Windows.iPadLandscape, width: 600) == 1)
    #expect(WideColumns.count(layout: Windows.iPadPortrait, width: 834) == 2)
    #expect(WideColumns.count(layout: Windows.iPadPortrait, width: 644) == 2)
    #expect(WideColumns.count(layout: Windows.duoInnerPortrait, width: 669) == 2)
    #expect(WideColumns.count(layout: Windows.duoInnerLandscape, width: 951) == 2)
    #expect(WideColumns.count(layout: Windows.iPadLandscape.column(width: 600)) == 1)
    #expect(WideColumns.count(layout: Windows.iPadPortrait.column(width: 412)) == 1)
    let threshold = WideColumns.minimumTwoColumnWidth + WideColumns.rowMargins
    #expect(WideColumns.fits(width: threshold))
    #expect(!WideColumns.fits(width: threshold - 1))
    #expect(threshold == 644)
    #expect(WideColumns.minimumColumnWidth == 300)
}

/// The Mac sheet splits from its own size: landscape and wide enough.
@Test func wideColumnsOnMacFollowTheSheetSize() {
    #expect(WideColumns.count(size: CGSize(width: 880, height: 560)) == 2)
    #expect(WideColumns.count(size: CGSize(width: 620, height: 600)) == 1)
    #expect(WideColumns.count(size: CGSize(width: 700, height: 900)) == 1)
    #expect(WideColumns.count(size: .zero) == 1)
}

/// The Mac Search sheet opens wide only in a landscape window with room around it.
@Test func macSearchSheetSizeFollowsTheWindow() {
    #expect(WideColumns.macSheetSize(window: CGSize(width: 1280, height: 820)) == WideColumns.macWideSheet)
    #expect(WideColumns.macSheetSize(window: CGSize(width: 760, height: 540)) == WideColumns.macNarrowSheet)
    #expect(WideColumns.macSheetSize(window: CGSize(width: 900, height: 1200)) == WideColumns.macNarrowSheet)
    #expect(WideColumns.macSheetSize(window: .zero) == WideColumns.macNarrowSheet)
}

/// Rows keep reading order; only the last may be short.
@Test func wideColumnsChunkRowMajor() {
    #expect(WideColumns.rows([1, 2, 3, 4, 5], columns: 2) == [[1, 2], [3, 4], [5]])
    #expect(WideColumns.rows([1, 2], columns: 1) == [[1], [2]])
    #expect(WideColumns.rows([1, 2], columns: 0) == [[1], [2]])
    #expect(WideColumns.rows([Int](), columns: 2).isEmpty)
}

// MARK: - Hinge

/// On a flat inner display there is no page hinge (owner #361), so two columns are
/// equal and meet at the midpoint of the free space beside the vertical bar (R3), not
/// at the window's middle.
@Test func wideColumnsMeetAtTheFreeSpaceMidpointOnTheFlatDuo() throws {
    let layout = Windows.duoInnerLandscape
    // A row inside the 16 pt list insets, left of the 84 pt vertical bar.
    let span = HorizontalSpan(minX: 16, maxX: 951 - 84 - 16)
    #expect(layout.splitHinge == nil && layout.foldFrame == nil)
    let band = HingeColumns.band(
        span: span, fold: layout.splitHinge, gutter: WideColumns.spacing, minimumSide: HingeColumns.minimumSide
    )
    #expect(band == nil)
    let cells = HingeRowLayout(spacing: WideColumns.spacing, band: band).cells(width: span.width, count: 2)
    let gutterMid = span.minX + (cells[0].x + cells[0].width + cells[1].x) / 2
    #expect(abs(gutterMid - (951 - 84) / 2) < 0.5)
    #expect(abs(cells[0].width - cells[1].width) < 0.5)
}

/// In book pose both hinges are the fold, so the columns straddle it.
@Test func wideColumnsStraddleTheFoldInBookPose() throws {
    let layout = Windows.duoBook
    let span = HorizontalSpan(minX: 16, maxX: 935)
    let band = try #require(HingeColumns.band(
        span: span, fold: layout.splitHinge, gutter: WideColumns.spacing, minimumSide: HingeColumns.minimumSide
    ))
    let cells = HingeRowLayout(spacing: WideColumns.spacing, band: band).cells(width: span.width, count: 2)
    #expect(span.minX + cells[0].x + cells[0].width <= 460)
    #expect(span.minX + cells[1].x >= 490)
}

/// Songs keeps its grid through the shared rule.
@Test func songGridPolicyDelegatesToWideColumns() {
    for layout in [Windows.iPadLandscape, Windows.iPadPortrait, Windows.duoInnerLandscape, Windows.duoFolded] {
        #expect(SongGridPolicy.columns(layout: layout) == WideColumns.count(layout: layout))
    }
    #expect(SongGridPolicy.spacing == WideColumns.spacing)
}

/// The Debug snapshot round-trips and preserves page-level parity across the two devices.
@Test func layoutParitySnapshotsEncodeDuoAndIPadPairs() throws {
    func snapshot(_ layout: DeviceLayout) -> UKLayoutParitySnapshot {
        UKLayoutParitySnapshot(
            window: .init(layout: layout),
            section: "leaderboards",
            page: "UKLeaderboardsViewController",
            split: .init(
                isSplit: false, leadingWidth: 0, trailingWidth: 0,
                dividerMidX: 0, isHinge: layout.splitHinge != nil
            ),
            safeArea: .init(
                minX: Double(layout.safeAreaInsets.leading),
                maxX: Double(layout.size.width - layout.safeAreaInsets.trailing)
            ),
            wideColumnsCount: WideColumns.count(layout: layout),
            activeColumns: 2,
            fullWidthElementIDs: ["fst.leaderboards.list"],
            pairedGridMetrics: [],
            pageToolIDs: ["fst.leaderboards.rank-by"]
        )
    }
    let portrait = [snapshot(Windows.duoInnerPortrait), snapshot(Windows.iPadPortrait)]
    let landscape = [snapshot(Windows.duoInnerLandscape), snapshot(Windows.iPadLandscape)]
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    for pair in [portrait, landscape] {
        #expect(pair.map(\.activeColumns) == [2, 2])
        #expect(pair.map(\.wideColumnsCount) == [2, 2])
        #expect(pair.map(\.fullWidthElementIDs).allSatisfy { $0 == pair[0].fullWidthElementIDs })
        #expect(pair.map(\.pageToolIDs).allSatisfy { $0 == pair[0].pageToolIDs })
        for original in pair {
            let decoded = try JSONDecoder().decode(UKLayoutParitySnapshot.self, from: encoder.encode(original))
            #expect(decoded == original)
        }
    }
    #expect(portrait.map(\.window.orientation).allSatisfy { $0 == "portrait" })
    #expect(landscape.map(\.window.orientation).allSatisfy { $0 == "landscape" })
}

// MARK: - Full boards (issue #353)

/// A split's sub-page is always one column; a full-width page follows the platform
/// rule from its own measured size.
@Test func wideColumnsKeepSplitSubPagesSingleColumn() {
    let wide = CGSize(width: 1194, height: 834)
    #expect(WideColumns.count(layout: Windows.iPadLandscape, size: wide, subPage: true) == 1)
    #expect(WideColumns.count(layout: Windows.iPadLandscape, size: .zero, subPage: true) == 1)
    #if os(macOS)
    #expect(WideColumns.count(layout: Windows.iPadPortrait, size: CGSize(width: 834, height: 1194), subPage: false) == 1)
    #else
    #expect(WideColumns.count(layout: Windows.iPadPortrait, size: CGSize(width: 834, height: 1194), subPage: false) == 2)
    #endif
    #if os(macOS)
    #expect(WideColumns.count(layout: Windows.iPadPortrait, size: wide, subPage: false) == 2)
    #expect(WideColumns.count(layout: Windows.iPadLandscape, size: CGSize(width: 600, height: 400), subPage: false) == 1)
    #else
    #expect(WideColumns.count(layout: Windows.iPadLandscape, size: wide, subPage: false) == 2)
    #expect(WideColumns.count(layout: Windows.iPadLandscape, size: .zero, subPage: false) == 2)
    #expect(WideColumns.count(layout: Windows.duoInnerLandscape, size: CGSize(width: 880, height: 669), subPage: false) == 2)
    #expect(WideColumns.count(layout: Windows.duoFolded, size: CGSize(width: 382, height: 678), subPage: false) == 1)
    #endif
}

/// A split context marks its open item, and pages pushed beside the list, as sub-pages;
/// a page pushed over a covering profile is full width again.
@Test func splitContextMarksSubPages() {
    let open = SplitPaneContext(role: .trailing, besideList: .leaderboards)
    #expect(open.isSubPage)
    #expect(open.pushedPage.isSubPage)
    let covering = SplitPaneContext(role: .trailing, besideList: nil, coversList: true)
    #expect(covering.isSubPage)
    #expect(!covering.pushedPage.isSubPage)
    #expect(!SplitPaneContext(paneWidth: 600, role: .leading).isSubPage)
}

/// One column's page-equivalent width: margins and gutter out, one column's margins
/// back, so width-driven row plans fit a column as a page of that width.
@Test func columnPageWidthSplitsTheRowsEvenly() {
    #expect(WideColumns.columnPageWidth(1200, columns: 1) == 1200)
    #expect(WideColumns.columnPageWidth(1200, columns: 2) == 610)
    #expect(WideColumns.columnPageWidth(0, columns: 2) == 0)
    // Two columns at the narrowest two-column page each lay out like a 332 pt page.
    #expect(WideColumns.columnPageWidth(644, columns: 2) == 332)
    #expect(RankingSongsFit.rowWidth(section: 1200, rowInset: 32, columns: 2) == 578)
    #expect(RankingSongsFit.rowWidth(section: 402, rowInset: 32, columns: 1) == 370)
    #expect(RankingSongsFit.rowWidth(section: 0, rowInset: 32, columns: 2) == 0)
}

private struct Ranked: Identifiable, Equatable {
    let id: Int
}

/// Board rows keep rank order row-major, remember each item's place on the page, and
/// take their first item's identity, which is where a scroll to any item lands.
@Test func indexedRowsKeepRankOrderAndScrollTargets() {
    let items = (1...5).map(Ranked.init)
    let pairs = WideColumns.indexedRows(items, columns: 2)
    #expect(pairs.map(\.id) == [1, 3, 5])
    #expect(pairs.map { $0.indexed.map(\.index) } == [[0, 1], [2, 3], [4]])
    #expect(pairs.flatMap { $0.items.map(\.id) } == [1, 2, 3, 4, 5])
    let singles = WideColumns.indexedRows(items, columns: 1)
    #expect(singles.map(\.id) == [1, 2, 3, 4, 5])
    #expect(WideColumns.rowStart(of: 3, columns: 2) == 2)
    #expect(WideColumns.rowStart(of: 4, columns: 2) == 4)
    #expect(WideColumns.rowStart(of: 3, columns: 1) == 3)
    #expect(items[WideColumns.rowStart(of: 3, columns: 2)].id == pairs[1].id)
    #expect(WideColumns.indexedRows([Ranked](), columns: 2).isEmpty)
}

// MARK: - Balanced columns (R7, #355)

/// Sections split column-major where the taller column is shortest; neither is empty.
@Test func balancedSplitEvensTheColumns() {
    // One tall section, then short ones: the tall one stands alone on the left.
    #expect(WideColumns.balancedSplit(leading: [600, 100, 100, 100], trailing: [600, 100, 100, 100], spacing: 28) == 1)
    // Equal sections split in half.
    #expect(WideColumns.balancedSplit(leading: [100, 100, 100, 100], trailing: [100, 100, 100, 100], spacing: 28) == 2)
    // Odd count of equal sections: the earlier split wins the tie of tallest columns.
    #expect(WideColumns.balancedSplit(leading: [100, 100, 100], trailing: [100, 100, 100], spacing: 28) == 1)
    // A tall last section pulls the rest to the left.
    #expect(WideColumns.balancedSplit(leading: [100, 100, 100, 500], trailing: [100, 100, 100, 500], spacing: 0) == 3)
    // Narrower right column (book pose): its heights decide its side.
    #expect(WideColumns.balancedSplit(leading: [200, 200, 200], trailing: [200, 200, 500], spacing: 0) == 2)
    // Empty sections add no gap.
    #expect(WideColumns.balancedSplit(leading: [300, 0, 0, 300], trailing: [300, 0, 0, 300], spacing: 28) == 1)
    #expect(WideColumns.balancedSplit(leading: [100], trailing: [100], spacing: 28) == 1)
    #expect(WideColumns.balancedSplit(leading: [], trailing: [], spacing: 28) == 0)
}

/// Accessibility text sizes stack Settings into one column; standard sizes keep the
/// width-based count.
@Test func readableColumnsStackAtAccessibilitySizes() {
    #expect(WideColumns.readable(2, typeSize: .large) == 2)
    #expect(WideColumns.readable(2, typeSize: .xxxLarge) == 2)
    #expect(WideColumns.readable(2, typeSize: .accessibility1) == 1)
    #expect(WideColumns.readable(2, typeSize: .accessibility5) == 1)
    #expect(WideColumns.readable(1, typeSize: .small) == 1)
    #expect(WideColumns.count(layout: Windows.iPadLandscape, width: 874) == 2)
    #expect(WideColumns.count(layout: Windows.iPadPortrait, width: 1210) == 2)
    #expect(WideColumns.count(size: CGSize(width: 860, height: 560)) == 2)
    // Settings on iPhone Duo: two columns unfolded at default text, one at AX text.
    #expect(WideColumns.readable(WideColumns.count(layout: Windows.duoInnerLandscape), typeSize: .large) == 2)
    #expect(WideColumns.readable(WideColumns.count(layout: Windows.duoInnerLandscape), typeSize: .accessibility1) == 1)
    #expect(WideColumns.readable(WideColumns.count(layout: Windows.duoInnerPortrait), typeSize: .large) == 2)
    #expect(WideColumns.readable(WideColumns.count(layout: Windows.duoFolded), typeSize: .large) == 1)
    #expect(WideColumns.readable(WideColumns.count(layout: Windows.iPhonePortrait), typeSize: .large) == 1)
}

/// Neighbouring one-item sections share a line; every longer section starts its own (R11).
@Test(arguments: [
    ([1, 1, 1, 1], [0..<2, 2..<4]),
    ([1, 2, 1, 1], [0..<1, 1..<2, 2..<4]),
    ([1, 1, 1], [0..<2, 2..<3]),
    ([2, 1, 1, 1], [0..<1, 1..<3, 3..<4]),
    ([1, 1, 2, 1], [0..<2, 2..<3, 3..<4]),
    ([1, 3, 1, 3, 1], [0..<1, 1..<2, 2..<3, 3..<4, 4..<5]),
    ([3, 4], [0..<1, 1..<2]),
    ([1], [0..<1]),
    ([], []),
] as [([Int], [Range<Int>])])
func oneItemSectionsShareALine(sizes: [Int], lines: [Range<Int>]) {
    #expect(WideColumns.sectionLines(sizes: sizes, columns: 2) == lines)
    #expect(WideColumns.sectionLines(sizes: sizes, columns: 1) == sizes.indices.map { $0..<($0 + 1) })
}

/// Two readable columns widen the cap by one column and the gutter.
@Test func readableWidthCapsEachColumn() {
    #expect(ReadableWidthContainer.maxWidth(columns: 1) == 680)
    #expect(ReadableWidthContainer.maxWidth(columns: 0) == 680)
    #expect(ReadableWidthContainer.maxWidth(columns: 2) == 680 * 2 + WideColumns.spacing)
}

/// The Mac Settings window holds two columns of at least ~400 pt.
@Test func macSettingsWindowHoldsTwoColumns() {
    #if os(macOS)
    let size = MacSettingsView.size
    #expect(WideColumns.count(size: size) == 2)
    #expect((size.width - WideColumns.rowMargins - WideColumns.spacing) / 2 >= 400)
    #endif
}
