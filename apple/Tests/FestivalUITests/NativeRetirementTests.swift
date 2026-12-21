#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

// MARK: - Native AppKit replacement evidence

/// The board's real rows retain their 48 pt minimum and the selected row's spoken identity.
@MainActor
@Test func nativeRankingRowsKeepMinimumHeightAndSelectedIdentity() throws {
    let table = AKRankingTable(identifier: "fst.test.rows", title: "Rankings")
    var activated = 0
    let rows = [9, 10, 1_234].map { rank in
        AKRankingRow(id: "\(rank)", rank: rank, name: "Name \(rank)", songs: "4 songs",
                     value: "\(rank * 100)", detail: nil, selected: rank == 1_234) { activated += 1 }
    }
    table.setRows(rows)
    for index in rows.indices {
        #expect(table.tableView(table, heightOfRow: index) >= LeaderboardRowMetrics.minHeight)
        let cell = try #require(table.tableView(table, viewFor: nil, row: index))
        #expect(cell.accessibilityRole() == .button)
        #expect(cell.accessibilityLabel()?.contains(rows[index].name) == true)
    }
    let selected = try #require(table.tableView(table, viewFor: nil, row: 2))
    #expect(selected.accessibilityLabel()?.contains("Your rank") == true)
    #expect(selected.accessibilityPerformPress())
    #expect(activated == 1)
}

/// The real native split keeps one visible pane in push mode and two at desktop width.
@MainActor
@Test func nativeSplitPanesKeepGeometryAndSelection() async throws {
    let model = MacAppModel(session: try await akJourneySession(player: true), storage: nil)
    let context = AKContext(model: model, navigator: nil, section: .rivals)
    let stack = AKSectionStack(section: .rivals, context: context)
    let window = akJourneyWindow(stack, size: CGSize(width: 1_100, height: 720))
    defer { window.close() }
    model.navigation.paths[.rivals] = [
        .allRivals(scope: .song(instruments: ["Solo_Guitar"])),
        .rivalDetail(rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", name: "uwphe", scope: nil),
    ]
    stack.apply(width: 1_100)
    try await akJourneyAwait { stack.hasDetailPane }
    let panes = stack.columnViews
    let leading = try #require(panes.leading)
    let trailing = try #require(panes.trailing)
    #expect(abs(leading.frame.midX - 275) < 1)
    #expect(abs(trailing.convert(trailing.bounds, to: stack.view).midX - 825) < 1)
    #expect(akJourneyAX(stack.view).contains { $0.id == "fst.split.trailing" })
    let bitmap = try akJourneyBitmap(window, name: "native-split")
    #expect(nativeHostedContent(bitmap).nonBackgroundFraction > 0)
    stack.apply(width: 600)
    #expect(!stack.hasDetailPane)
    #expect(stack.columnViews.trailing == nil)
    #expect(model.navigation.paths[.rivals]?.count == 2)
}

/// Fitting columns retain the rank and score widths independent of a renderer host.
@Test func nativeRankingColumnsFitPhoneAndWideSections() {
    for width in [390.0, 820.0] {
        let columns = LeaderboardRowColumns.fit(.songLeaderboard, width: width,
            ranks: [9, 10, 1_234], scores: [99_800, 1_234_567, 708_315])
        #expect(columns.referenceRankWidth >= LeaderboardRowColumns.fit(.songLeaderboard, width: width,
            ranks: [9], scores: [99_800]).referenceRankWidth)
        #expect(columns.scoreCharacters >= LeaderboardRowColumns.fit(.songLeaderboard, width: width,
            ranks: [9], scores: [99_800]).scoreCharacters)
    }
    #expect(LeaderboardRowColumns.rankLabel(1_234) == "#1,234")
    #expect(LeaderboardRowColumns.scoreLabel(1_234_567) == "1,234,567")
}
#endif

#if os(iOS)
import CoreGraphics
import Testing
import UIKit
@testable import FestivalCore
@testable import FestivalUI

/// The UIKit marquee and path values keep their native accessibility-size fallback.
@MainActor
struct UKRetirementLayoutTests {
    @Test func nativeMarqueeWrapsAtAccessibilitySizes() throws {
        let text = "Synthetic Quartet and the Very Long Artist Name"
        let label = UKMarqueeLabel(text)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.addSubview(label)
        defer { label.removeFromSuperview() }
        label.frame = CGRect(x: 0, y: 0, width: 120, height: 140)
        label.traitOverrides.preferredContentSizeCategory = .extraExtraExtraLarge
        label.updateTraitsIfNeeded()
        label.setNeedsLayout()
        label.layoutIfNeeded()
        let staticLabel = try #require(label.subviews.compactMap { $0 as? UILabel }.first)
        #expect(staticLabel.numberOfLines == 1)
        label.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        label.updateTraitsIfNeeded()
        label.setNeedsLayout()
        label.layoutIfNeeded()
        #expect(staticLabel.numberOfLines == 0)
        #expect(label.accessibilityLabel == text)
        #expect(staticLabel.sizeThatFits(CGSize(width: 120, height: 500)).height > 40)
        label.wrapsAtAccessibilitySizes = false
        label.setNeedsLayout()
        label.layoutIfNeeded()
        #expect(staticLabel.numberOfLines == 1)
    }

    @Test func nativePathValuesStackRatherThanSqueeze() throws {
        let columns = [40, 120, 40].map { width -> UIView in
            let column = UIView()
            let natural = column.widthAnchor.constraint(equalToConstant: CGFloat(width))
            natural.priority = .defaultHigh
            natural.isActive = true
            return column
        }
        let values = UKPathValuesView(columns: columns)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 430, height: 844))
        window.addSubview(values)
        defer { values.removeFromSuperview() }
        let stack = try #require(values.subviews.compactMap { $0 as? UIStackView }.first)
        let width = values.widthAnchor.constraint(equalToConstant: 400)
        NSLayoutConstraint.activate([
            width, values.heightAnchor.constraint(equalToConstant: 100),
            values.leadingAnchor.constraint(equalTo: window.leadingAnchor),
            values.topAnchor.constraint(equalTo: window.topAnchor),
        ])
        func layout(_ points: CGFloat, _ category: UIContentSizeCategory) {
            width.constant = points
            values.traitOverrides.preferredContentSizeCategory = category
            values.updateTraitsIfNeeded()
            values.setNeedsLayout()
            window.layoutIfNeeded()
            #expect(values.bounds.width == points)
            #expect(values.traitCollection.preferredContentSizeCategory == category)
        }
        layout(400, .large)
        #expect(stack.axis == .horizontal)
        layout(300, .large)
        #expect(stack.axis == .vertical)
        #expect(stack.spacing == PathActivationValuesLayout.stackSpacing)
        layout(400, .large)
        #expect(stack.axis == .horizontal)
        layout(400, .accessibilityExtraExtraExtraLarge)
        #expect(stack.axis == .vertical)
    }
}
#endif
