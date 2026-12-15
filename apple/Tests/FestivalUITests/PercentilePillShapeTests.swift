#if os(iOS)
import CoreGraphics
import Testing
import UIKit
@testable import FestivalCore
@testable import FestivalUI

@MainActor
@Suite("UIKit percentile pill shape", .serialized)
struct PercentilePillShapeTests {
    @Test(arguments: [CGFloat(20), 24, 28, 44])
    func skewedPillUsesTheSharedInsetShape(_ height: CGFloat) throws {
        let rect = CGRect(x: 0, y: 0, width: 120, height: height)
        let actual = UKPercentilePillView.path(
            in: rect, skewed: true
        )
        let expected = GoldSkewBadgeShape(skewed: true).path(in: rect)
        #expect(
            actual.cgPath.boundingBoxOfPath.contains(
                expected.cgPath.boundingBoxOfPath
            )
        )
        #expect(
            abs(actual.bounds.midX - expected.boundingRect.midX) < 0.01
        )
        #expect(actual.bounds.minX >= rect.minX - 0.01)
        #expect(actual.bounds.maxX <= rect.maxX + 0.01)

        let pill = UKPercentilePillView(topPercent: 1)
        pill.translatesAutoresizingMaskIntoConstraints = true
        pill.frame = rect
        pill.layoutIfNeeded()
        let outlines = pill.layer.sublayers?
            .compactMap { $0 as? CAShapeLayer } ?? []
        let outline = try #require(outlines.first { $0.lineWidth == 2 })
        #expect(
            outline.path?.boundingBoxOfPath.contains(
                GoldSkewBadgeShape(skewed: true)
                    .inset(by: 1)
                    .path(in: rect)
                    .cgPath
                    .boundingBoxOfPath
            ) == true
        )
    }

    @Test("AX5 label and intrinsic width clear the full skew")
    func accessibilityInsetClearsSkew() throws {
        let height: CGFloat = 44
        let pill = UKPercentilePillView(topPercent: 1)
        pill.translatesAutoresizingMaskIntoConstraints = true
        pill.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        pill.frame = CGRect(x: 0, y: 0, width: 220, height: height)
        pill.layoutIfNeeded()

        let label = try #require(pill.subviews.first as? UKLabel)
        let inset = UKPercentilePillView.horizontalInset(
            height: height, skewed: true
        )
        #expect(abs(label.frame.minX - inset) < 0.5)
        #expect(abs(pill.bounds.maxX - label.frame.maxX - inset) < 0.5)
        #expect(
            pill.intrinsicContentSize.width >=
                label.intrinsicContentSize.width + 2 * inset
        )
    }

    @Test(arguments: [
        UIContentSizeCategory.large,
        .accessibilityExtraExtraExtraLarge,
    ])
    func percentileSongRowHeightMatchesManualHost(
        _ category: UIContentSizeCategory
    ) throws {
        let traits = UITraitCollection(
            preferredContentSizeCategory: category
        )
        let model = UKPercentileSongRowContent.Model(
            title: "A sufficiently long fixture song title",
            subtitle: "Fixture Artist",
            albumArt: nil,
            percentile: "Top 1%"
        )
        let layout: UKPercentileSongRowContent.Layout =
            category.isAccessibilityCategory ? .stacked : .inline
        let width: CGFloat = 360
        let expected = UKPercentileSongRowContent.height(
            forWidth: width, model: model, layout: layout, traits: traits
        )
        let row = UKPercentileSongRowContent(
            model: model, layout: layout, traits: traits, session: nil
        )
        row.translatesAutoresizingMaskIntoConstraints = true
        row.frame = CGRect(x: 0, y: 0, width: width, height: expected)
        row.layoutIfNeeded()
        let fitted = row.systemLayoutSizeFitting(
            CGSize(
                width: width,
                height: UIView.layoutFittingCompressedSize.height
            ),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        #expect(abs(fitted - expected) < 0.5, "\(category): \(fitted) != \(expected)")
    }
}
#endif
