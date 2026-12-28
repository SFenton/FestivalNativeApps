#if DEBUG && os(iOS)
import CoreGraphics
@testable import FestivalCore
import SwiftUI
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("Profile page body", .serialized)
struct ProfilePageBodyHostedTests {
    private final class Page: UKProfileScrollViewController {
        var currentLayout: DeviceLayout

        init(layout: DeviceLayout) {
            currentLayout = layout
            let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
            super.init(context: UKContext(session: session))
        }

        override var layout: DeviceLayout { currentLayout }
    }

    private struct Host {
        let page: Page
        let window: UIWindow

        func close() { window.isHidden = true }
    }

    private func flat(size: CGSize = CGSize(width: 951, height: 669)) -> DeviceLayout {
        DeviceLayout.resolve(LayoutSignals(
            size: size, widthClass: .regular, heightClass: .regular,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 21, trailing: 71),
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
    }

    private var book: DeviceLayout {
        DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            heightClass: .regular, verticalBarEdge: .trailing, hinge: .partiallyOpen,
            divisions: [CGRect(x: 455, y: 0, width: 41, height: 669)]
        ))
    }

    private func folded() -> DeviceLayout {
        DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            heightClass: .regular, safeAreaInsets: EdgeInsets(
                top: 0, leading: 0, bottom: 0, trailing: 71
            ), verticalBarEdge: .trailing
        ))
    }

    private func portrait() -> DeviceLayout {
        DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular,
            heightClass: .regular, hinge: .fullyOpen
        ))
    }

    private func iPadPortrait() -> DeviceLayout {
        DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 834, height: 1194), widthClass: .regular,
            heightClass: .regular, usesSidebarShell: true
        ))
    }

    private func host(layout: DeviceLayout) -> Host {
        let page = Page(layout: layout)
        let window = UIWindow(frame: CGRect(origin: .zero, size: layout.size))
        let safe = layout.safeAreaInsets
        page.additionalSafeAreaInsets = UIEdgeInsets(
            top: safe.top, left: safe.leading, bottom: safe.bottom, right: safe.trailing
        )
        window.rootViewController = page
        window.makeKeyAndVisible()
        page.view.frame = window.bounds
        page.view.layoutIfNeeded()
        return Host(page: page, window: window)
    }

    private func cards(height: CGFloat = 120) -> [UIControl] {
        (0..<6).map { index in
            let card = UIControl()
            card.isAccessibilityElement = true
            card.accessibilityIdentifier = "fst.profile-body.card.\(index)"
            card.accessibilityLabel = "Card \(index)"
            card.accessibilityTraits = .button
            card.heightAnchor.constraint(equalToConstant: height).isActive = true
            return card
        }
    }

    private func install(
        _ cards: [UIView], in page: Page, fits: @escaping (Int, CGFloat, UITraitCollection) -> Bool = { _, _, _ in true }
    ) -> UKProfileColumnGrid {
        let grid = page.setProfileBody(UKProfilePageBody(
            header: [],
            cards: cards,
            cardFits: fits
        ), fadeIn: false)
        page.view.setNeedsLayout()
        page.view.layoutIfNeeded()
        grid.setNeedsLayout()
        grid.layoutIfNeeded()
        return grid
    }

    private func frame(_ view: UIView, in window: UIWindow) -> CGRect {
        view.convert(view.bounds, to: window)
    }

    @Test("A six-card body pairs across Duo and iPad portrait and landscape")
    func bodyPairsCardsAtRegularSizes() {
        let flatHost = host(layout: flat())
        defer { flatHost.close() }
        let flatCards = cards()
        let flatGrid = install(flatCards, in: flatHost.page)
        let flatFrames = flatCards.map { frame($0, in: flatHost.window) }
        #expect(flatGrid.cellViews.count == 6)
        #expect(abs(flatFrames[0].minY - flatFrames[1].minY) <= 0.5)
        #expect(flatFrames[1].minX > flatFrames[0].maxX)
        #expect(abs(flatFrames[0].width - flatFrames[1].width) <= 1)

        for layout in [portrait(), iPadPortrait()] {
            let narrowHost = host(layout: layout)
            defer { narrowHost.close() }
            let narrowCards = cards()
            let grid = install(narrowCards, in: narrowHost.page)
            let frames = narrowCards.map { frame($0, in: narrowHost.window) }
            #expect(abs(frames[0].minY - frames[1].minY) <= 0.5)
            #expect(frames[1].minX > frames[0].maxX)
            let expected = (grid.bounds.width - UKProfileMetrics.sectionSpacing) / 2
            #expect(abs(frames[0].width - expected) <= 0.5)
        }

        let foldedHost = host(layout: folded())
        defer { foldedHost.close() }
        let foldedCards = cards()
        let foldedGrid = install(foldedCards, in: foldedHost.page)
        let foldedFrames = foldedCards.map { frame($0, in: foldedHost.window) }
        #expect(foldedFrames.allSatisfy { abs($0.minX - foldedFrames[0].minX) <= 0.5 })
        #expect(foldedFrames.allSatisfy { abs($0.width - foldedGrid.bounds.width) <= 0.5 })
    }

    @Test("Two-bar rank history fits the Duo and iPad portrait readable pairs")
    func rankHistoryFitsPortraitColumnWidths() {
        let points = [
            RankHistoryCharts.Point(
                id: "2026-12-12", index: 0, label: "Dec 12", rank: 12,
                value: 1_234_567, rankedAccountCount: 8_000
            ),
            RankHistoryCharts.Point(
                id: "2026-12-13", index: 1, label: "Dec 13", rank: 11,
                value: 1_345_678, rankedAccountCount: 8_000
            ),
        ]
        let chart = UKRankHistoryChartView(
            points: points, valueKind: .playerTotalScore,
            title: "Lead rank history", identifierPrefix: "fst.test.rank-history"
        )
        let traits = UITraitCollection(preferredContentSizeCategory: .large)
        #expect(chart.fitsColumn(cardWidth: 308.5, traits: traits))
        #expect(chart.fitsColumn(cardWidth: 391, traits: traits))
    }

    /// The bars a chart shows, read from its pager's accessible range label ("Dec 9 – Dec 10").
    private func visibleBars(_ chart: UIView, labels: [String]) -> Int? {
        func texts(_ view: UIView) -> [String] {
            ((view as? UILabel)?.accessibilityLabel.map { [$0] } ?? []) + view.subviews.flatMap(texts)
        }
        guard let text = texts(chart).first(where: { $0.hasPrefix("Showing ") })?.dropFirst("Showing ".count) else { return nil }
        let ends = text.components(separatedBy: " – ").compactMap(labels.firstIndex(of:))
        guard let first = ends.first, let last = ends.last else { return nil }
        return last - first + 1
    }

    @Test("Rank history pages by its current width and keeps two bars on each side of a Duo")
    func rankHistoryBarsFollowTheCurrentWidth() {
        let points = (0..<10).map { index in
            RankHistoryCharts.Point(
                id: "2026-12-\(index + 10)", index: index, label: "Dec \(index + 10)", rank: 12,
                value: 1_234_567, rankedAccountCount: 8_000
            )
        }
        let labels = points.map(\.label)
        var layout = DeviceLayout.standardPhone
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        let owner = UIViewController()
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let chart = UKRankHistoryChartView(
            points: points, valueKind: .playerTotalScore, title: "Lead rank history",
            identifierPrefix: "fst.test.rank-history", layoutProvider: { layout }
        )
        owner.view.addSubview(chart)
        let width = chart.widthAnchor.constraint(equalToConstant: 600)
        NSLayoutConstraint.activate([
            width, chart.leadingAnchor.constraint(equalTo: owner.view.leadingAnchor),
            chart.topAnchor.constraint(equalTo: owner.view.topAnchor),
        ])
        func bars(_ value: CGFloat, prepares: Bool) -> Int? {
            width.constant = value
            if prepares { chart.prepare(cardWidth: value) }
            // One pass only: a second would hide a count taken from the previous width.
            chart.setNeedsLayout()
            owner.view.layoutIfNeeded()
            return visibleBars(chart, labels: labels)
        }
        // Without a limit, each width gives the same count whatever the width before it was.
        for prepares in [true, false] {
            let wide = bars(600, prepares: prepares)
            #expect((wide ?? 0) > 2)
            #expect(bars(355, prepares: prepares) == 2)
            #expect(bars(600, prepares: prepares) == wide)
        }
        for (pose, widths) in [(flat(), [408]), (book, [440, 355]), (flat(), [408])] as [(DeviceLayout, [CGFloat])] {
            layout = pose
            for value in widths { #expect(bars(value, prepares: true) == 2) }
        }
        // The plot stays one adjustable element, and its pager buttons keep their target size.
        func elements(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(elements) }
        let buttons = elements(chart).compactMap { $0 as? UKRoundGlyphButton }
        #expect(buttons.count == 4)
        #expect(buttons.allSatisfy { $0.accessibilityLabel?.isEmpty == false && $0.bounds.width >= 44 && $0.bounds.height >= 44 })
    }

    @Test("The rank history card pads its first and last rows, with or without a pager, at every text size",
          arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge], [1, 12])
    func rankHistoryPadsItsCardVertically(category: UIContentSizeCategory, count: Int) throws {
        let chart = UKRankHistoryChartView(
            points: (0..<count).map {
                RankHistoryCharts.Point(
                    id: "\($0)", index: $0, label: "12/\($0 + 1)/26", rank: 4,
                    value: 114_274_102, rankedAccountCount: 976_075
                )
            },
            valueKind: .playerTotalScore, title: "Lead rank history", identifierPrefix: "fst.test.rank-history",
            initialCardWidth: 370
        )
        let section = UKGroupSectionView("Rank History", rows: .flush(separatorInset: 0))
        section.setRows([chart])
        let host = host(layout: book)
        defer { host.close() }
        host.window.traitOverrides.preferredContentSizeCategory = category
        host.page.view.addSubview(section)
        NSLayoutConstraint.activate([
            section.topAnchor.constraint(equalTo: host.page.view.topAnchor),
            section.leadingAnchor.constraint(equalTo: host.page.view.leadingAnchor),
            section.widthAnchor.constraint(equalToConstant: 370),
        ])
        host.window.layoutIfNeeded()

        func elements(_ view: UIView) -> [UIView] {
            if view.isHidden { return [] }
            // Without an assistive client a plain label reports false, but it is still a spoken row.
            return view.isAccessibilityElement || view is UILabel ? [view] : view.subviews.flatMap(elements)
        }
        let spoken = elements(chart)
        let summary = try #require(spoken.first)
        #expect(summary.accessibilityLabel?.hasPrefix("Latest") == true)
        let buttons = spoken.filter { $0.accessibilityIdentifier?.hasSuffix("-page") == true }
        #expect(buttons.isEmpty == (count == 1))
        let frames = spoken.map { $0.convert($0.bounds, to: chart) }
        let top = try #require(frames.map(\.minY).min())
        let bottom = try #require(frames.map(\.maxY).max())
        let label = try #require(spoken.compactMap { $0 as? UILabel }.first ?? (count == 1 ? UILabel() : nil))
        #expect(count == 1 || label.accessibilityLabel?.hasPrefix("Showing") == true)
        #expect(abs(top - UKRankHistoryChartView.verticalInset) <= 0.5)
        #expect(abs(chart.bounds.height - bottom - UKRankHistoryChartView.verticalInset) <= 0.5)
    }

    @Test("Every score and rank tick fits whole between the plot and the chart's edge",
          arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
    func rankHistoryAxisLabelsFit(category: UIContentSizeCategory) throws {
        let host = host(layout: book)
        defer { host.close() }
        host.window.traitOverrides.preferredContentSizeCategory = category
        let plot = UKRankHistoryPlotView(identifier: "fst.test.rank-history.chart")
        plot.setSeries((0..<3).map {
            RankHistoryCharts.Point(
                id: "\($0)", index: $0, label: "12/\($0 + 1)/26", rank: 4 + 1_000 * $0,
                value: 114_274_102, rankedAccountCount: 976_075
            )
        }, valueKind: .playerTotalScore, title: "Lead rank history")
        host.page.view.addSubview(plot)
        NSLayoutConstraint.activate([
            plot.topAnchor.constraint(equalTo: host.page.view.topAnchor),
            plot.leadingAnchor.constraint(equalTo: host.page.view.leadingAnchor),
            plot.widthAnchor.constraint(equalToConstant: 330),
        ])
        host.window.layoutIfNeeded()

        let chart = try #require(plot.accessibilityElements?.first as? UKRankHistoryChartElement)
        let area = chart.accessibilityFrameInContainerSpace
        let labels = plot.axisLabels
        #expect(labels.contains { $0.text == "100M" })
        #expect(labels.contains { $0.text.hasPrefix("#") && $0.text.count > 1 })
        for label in labels {
            #expect(label.frame.width >= UKHistoryChartViewport.labelWidth(label.text, font: plot.axisFont))
            #expect(label.frame.minX >= -0.01 && label.frame.maxX <= plot.bounds.width + 0.01, "\(label.text)")
            #expect(label.frame.maxX <= area.minX || label.frame.minX >= area.maxX, "\(label.text)")
        }
    }

    @Test("Book-pose columns end and begin outside the reserved fold")
    func bookPoseColumnsMeetTheFold() throws {
        let host = host(layout: book)
        defer { host.close() }
        let cards = cards()
        let fold = try #require(book.splitHinge)
        _ = install(cards, in: host.page)
        let frames = cards.map { frame($0, in: host.window) }
        #expect(frames[0].maxX <= fold.minX + 0.5)
        #expect(frames[1].minX >= fold.maxX - 0.5)
        #expect(frames.allSatisfy { !$0.intersects(fold) })
    }

    @Test("One unfit chart stacks every card and pairs again without replacing them")
    func failedFitStacksEveryCard() {
        let host = host(layout: book)
        defer { host.close() }
        let cards = cards()
        var historyFits = false
        let grid = install(cards, in: host.page) { index, _, _ in
            index == 3 ? historyFits : true
        }
        let original = cards.map(ObjectIdentifier.init)
        let stacked = cards.map { frame($0, in: host.window) }
        #expect(stacked.allSatisfy { abs($0.minX - stacked[0].minX) <= 0.5 })

        historyFits = true
        grid.invalidateContentFit()
        host.page.view.layoutIfNeeded()
        grid.layoutIfNeeded()
        let paired = cards.map { frame($0, in: host.window) }
        #expect(paired[1].minX > paired[0].maxX)
        #expect(zip(original, grid.cellViews.map(ObjectIdentifier.init)).allSatisfy { $0 == $1 })
    }

    @Test("Cards read and draw in row-major input order in flat and book poses")
    func readingOrderIsRowMajor() {
        for layout in [flat(), book] {
            let host = host(layout: layout)
            defer { host.close() }
            let cards = cards()
            _ = install(cards, in: host.page)
            let ordered = cards
                .filter(\.isAccessibilityElement)
                .sorted {
                    let first = frame($0, in: host.window)
                    let second = frame($1, in: host.window)
                    return abs(first.minY - second.minY) < 0.5
                        ? first.minX < second.minX
                        : first.minY < second.minY
                }
                .compactMap(\.accessibilityIdentifier)
            #expect(ordered == cards.compactMap(\.accessibilityIdentifier))
        }
    }

    @Test("Fold reflow keeps the first visible card as the stack anchor")
    func reflowAnchorIsTheVisibleCard() throws {
        let host = host(layout: flat())
        defer { host.close() }
        host.page.scrollView.contentInsetAdjustmentBehavior = .never
        let cards = cards(height: 180)
        let grid = install(cards, in: host.page)
        let third = try #require(cards[safe: 2])
        let target = third.convert(third.bounds, to: host.page.scrollView)
        host.page.scrollView.setContentOffset(CGPoint(x: 0, y: max(0, target.minY - 12)), animated: false)
        let before = try #require(host.page.ukScrollReflowPosition(in: host.page.scrollView))
        #expect(before.anchor.identifier == third.accessibilityIdentifier)

        host.page.currentLayout = book
        grid.prepare(width: grid.bounds.width)
        host.page.view.setNeedsLayout()
        host.page.view.layoutIfNeeded()
        grid.layoutIfNeeded()
        let after = try #require(host.page.ukScrollReflowPosition(in: host.page.scrollView))
        #expect(after.anchor.identifier == before.anchor.identifier)
        #expect(abs(after.viewportY - before.viewportY) <= 1)
    }

    @Test("A capped profile-family column stays clear of a book fold")
    func cappedColumnKeepsToLeadingPaneInBook() throws {
        let flatHost = host(layout: flat())
        defer { flatHost.close() }
        flatHost.page.readableWidth = ReadableWidthContainer.columnWidth
        _ = install([cards()[0]], in: flatHost.page)
        let flatColumn = flatHost.page.column.convert(flatHost.page.column.bounds, to: flatHost.window)
        #expect(abs(flatColumn.width - ReadableWidthContainer.columnWidth) <= 0.5)
        #expect(abs(flatColumn.midX - 440) <= 1)

        let bookHost = host(layout: book)
        defer { bookHost.close() }
        bookHost.page.readableWidth = ReadableWidthContainer.columnWidth
        _ = install([cards()[0]], in: bookHost.page)
        let fold = try #require(book.splitHinge)
        let column = bookHost.page.column.convert(bookHost.page.column.bounds, to: bookHost.window)
        #expect(column.maxX <= fold.minX - HingeColumns.titleClearance + 0.5)
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
#endif
