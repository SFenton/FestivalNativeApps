#if DEBUG && os(iOS)
import CoreGraphics
@testable import FestivalCore
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit layout reuse", .serialized)
struct UIKitLayoutReuseTests {
    @Test("A fit label never rasterizes and an overflow reuse keeps its bitmap")
    func marqueeFitOverflowFitReuse() throws {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let label = UKMarqueeLabel(String(repeating: "A long overflowing title ", count: 8))

        label.frame = CGRect(x: 0, y: 0, width: 2_000, height: 44)
        label.debugRefresh(mayScroll: true)
        #expect(label.debugShowsStaticText)
        #expect(!label.debugShowsTrack)
        #expect(label.debugBitmap == nil)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 0)

        label.frame.size.width = 80
        label.debugRefresh(mayScroll: true)
        let bitmap = try #require(label.debugBitmap)
        #expect(!label.debugShowsStaticText)
        #expect(label.debugShowsTrack)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 1)

        label.debugRefresh(mayScroll: false)
        #expect(label.debugShowsStaticText)
        #expect(!label.debugShowsTrack)
        #expect(label.accessibilityLabel == label.text)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 1)

        label.frame.size.width = 2_000
        label.debugRefresh(mayScroll: true)
        #expect(label.debugShowsStaticText)
        #expect(!label.debugShowsTrack)
        #expect(label.accessibilityLabel == label.text)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 1)

        label.frame.size.width = 80
        label.debugRefresh(mayScroll: true)
        #expect(label.debugBitmap === bitmap)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 1)

        label.font = .boldSystemFont(ofSize: label.font.pointSize)
        label.debugRefresh(mayScroll: true)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 2)

        label.textColor = .red
        label.debugRefresh(mayScroll: true)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 3)
    }

    @Test("Equal font and color assignments keep one overflow bitmap")
    func marqueeIgnoresGenuinelyIdenticalPaintInputs() throws {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let label = UKMarqueeLabel(String(repeating: "Overflowing ", count: 20))
        label.font = try #require(UIFont(name: "Helvetica", size: 17))
        label.frame = CGRect(x: 0, y: 0, width: 80, height: 44)
        label.debugRefresh(mayScroll: true)
        let bitmap = try #require(label.debugBitmap)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 1)

        let equivalentFont = UIFont(descriptor: label.font.fontDescriptor, size: label.font.pointSize)
        let equivalentColor = UIColor(cgColor: label.textColor.cgColor)
        try #require(equivalentFont == label.font)
        try #require(equivalentColor == label.textColor)
        label.font = equivalentFont
        label.textColor = equivalentColor
        label.debugRefresh(mayScroll: true)

        #expect(label.debugBitmap === bitmap)
        #expect(UIKitLayoutCostProbe.snapshot.marqueeBitmapBuilds == 1)
    }

    @Test("Resolved appearance and scale participate in the bitmap key")
    func marqueeRenderKeyTracksDynamicAppearanceAndScale() {
        let font = UKFont.font(.body)
        let color = UIColor { traits in
            traits.userInterfaceStyle == .dark ? .white : .black
        }
        func traits(style: UIUserInterfaceStyle, scale: CGFloat) -> UITraitCollection {
            UITraitCollection { mutable in
                mutable.userInterfaceStyle = style
                mutable.displayScale = scale
                mutable.preferredContentSizeCategory = .large
            }
        }
        let light = UKMarqueeLabel.RenderKey(
            text: "A title", font: font, color: color, traits: traits(style: .light, scale: 2)
        )
        let identical = UKMarqueeLabel.RenderKey(
            text: "A title", font: font, color: color, traits: traits(style: .light, scale: 2)
        )
        let dark = UKMarqueeLabel.RenderKey(
            text: "A title", font: font, color: color, traits: traits(style: .dark, scale: 2)
        )
        let highScale = UKMarqueeLabel.RenderKey(
            text: "A title", font: font, color: color, traits: traits(style: .light, scale: 3)
        )

        #expect(light == identical)
        #expect(light != dark)
        #expect(light != highScale)
    }

    @Test("A ranking row keeps its structure while values, emphasis and widths change")
    func rankingRowReusesStructureButReappliesContentAndMetrics() throws {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let row = UKRankingRowView()
        let columns = rankingColumns(rating: "9,999")
        var model = rankingModel(columns: columns)

        row.apply(model)
        let originalRankConstraint = try #require(row.debugRankWidthConstraint)
        let originalRatingConstraint = try #require(row.debugRatingWidthConstraint)
        let regularFont = row.debugNameFont
        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 1)
        #expect(row.debugLineViews.count == 5)
        #expect(row.accessibilityLabel == "#1, Name, 10 of 20 songs, 9,999, 8.5%")
        #expect(row.accessibilityTraits.contains(.button))

        model.name = "A much longer reused name"
        model.rating = "12,345"
        model.emphasized = true
        row.apply(model)
        let reusedRankConstraint = try #require(row.debugRankWidthConstraint)
        let reusedRatingConstraint = try #require(row.debugRatingWidthConstraint)

        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 1)
        #expect(reusedRankConstraint === originalRankConstraint)
        #expect(reusedRatingConstraint === originalRatingConstraint)
        #expect(row.debugNameFont != regularFont)
        #expect(row.debugNameFont.fontDescriptor.symbolicTraits.contains(.traitBold))
        #expect(row.accessibilityLabel == "#1, A much longer reused name, 10 of 20 songs, 12,345, 8.5%")

        model.columns = rankingColumns(rating: "999,999,999")
        row.apply(model)
        let updatedRatingConstraint = try #require(row.debugRatingWidthConstraint)
        let reusedRankConstraintAgain = try #require(row.debugRankWidthConstraint)
        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 1)
        #expect(updatedRatingConstraint !== originalRatingConstraint)
        #expect(reusedRankConstraintAgain === originalRankConstraint)
    }

    @Test("A changed songs structure rebuilds once and keeps the hidden songs value")
    func rankingRowChangedStructurePreservesAccessibility() {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let row = UKRankingRowView()
        var columns = rankingColumns(rating: "9,999")
        var model = rankingModel(columns: columns)
        row.apply(model)
        #expect(row.debugLineViews.count == 5)

        columns.showsSongs = false
        model.columns = columns
        row.apply(model)

        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 2)
        #expect(row.debugLineViews.count == 4)
        #expect(row.accessibilityLabel == "#1, Name, 9,999, 8.5%")
        #expect(row.accessibilityValue == "10 of 20 songs")
        #expect(row.accessibilityTraits.contains(.button))
    }

    @Test("Accessibility text restacks the row without changing its one-element order")
    func rankingRowAccessibilityTraitRestacksInPlace() {
        UIKitLayoutCostProbe.beginTesting()
        defer { UIKitLayoutCostProbe.endTesting() }
        let child = UIViewController()
        child.traitOverrides.preferredContentSizeCategory = .large
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        window.rootViewController = child
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let row = UKRankingRowView()
        child.view.addSubview(row)
        child.updateTraitsIfNeeded()
        row.apply(rankingModel(columns: rankingColumns(rating: "9,999")))
        #expect(!row.debugIsStacked)
        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 1)

        child.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        child.updateTraitsIfNeeded()

        #expect(row.traitCollection.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge)
        #expect(row.debugIsStacked)
        #expect(row.debugLineViews.isEmpty)
        #expect(row.debugAccessibilityLineViews.count == 2)
        #expect(row.debugRankWidthConstraint == nil)
        #expect(row.debugRatingWidthConstraint == nil)
        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 2)
        #expect(row.isAccessibilityElement)
        #expect(row.accessibilityLabel == "#1, Name, 10 of 20 songs, 9,999, 8.5%")
        #expect(row.accessibilityIdentifier == "fst.test.ranking.row")

        child.traitOverrides.preferredContentSizeCategory = .large
        child.updateTraitsIfNeeded()
        #expect(row.traitCollection.preferredContentSizeCategory == .large)
        #expect(!row.debugIsStacked)
        #expect(row.debugRankWidthConstraint != nil)
        #expect(row.debugRatingWidthConstraint != nil)
        #expect(UIKitLayoutCostProbe.snapshot.rankingRowArranges == 3)
    }

    @Test("A column template reuses an equal measured constraint")
    func columnSlotReusesEqualMeasuredWidth() throws {
        let slot = UKColumnSlot(
            content: UKLabel("0", style: .body, weight: .semibold, monospacedDigit: true),
            style: .body, bold: true, minimumWidth: 40
        )
        slot.template = "#123"
        let original = try #require(slot.debugWidthConstraint)

        slot.applyTemplate()
        #expect(slot.debugWidthConstraint === original)

        slot.template = "#123,456"
        let updated = try #require(slot.debugWidthConstraint)
        #expect(updated !== original)
    }

    private func rankingModel(columns: LeaderboardRowColumns) -> UKRankingRowView.Model {
        UKRankingRowView.Model(
            rank: 1, name: "Name", songs: "10 / 20", spokenSongs: "10 of 20 songs",
            rating: "9,999", bayesian: "8.5%", showsChevron: true,
            columns: columns, identifier: "fst.test.ranking.row"
        )
    }

    private func rankingColumns(rating: String) -> LeaderboardRowColumns {
        LeaderboardRowColumns(
            surface: .rankings, showsAccuracy: false, showsSeason: false,
            showsDifficulty: false, showsStars: false, rankLabel: "#123",
            scoreLabel: nil, ratingLabel: rating, songsLabel: "999 / 999"
        )
    }
}
#endif
