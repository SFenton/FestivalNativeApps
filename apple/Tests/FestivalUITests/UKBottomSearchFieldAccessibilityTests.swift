#if os(iOS)
import FestivalDesign
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit Duo bottom search field", .serialized)
struct UKBottomSearchFieldAccessibilityTests {
    @Test("The magnifier and placeholder use primary text and remain accessible")
    func primaryForeground() throws {
        let field = UKBottomSearchField(
            prompt: "Filter Songs",
            label: "Filter Songs",
            identifier: "fst.test.filter-field",
            clearIdentifier: "fst.test.filter-clear"
        )
        field.frame = CGRect(x: 0, y: 0, width: 382, height: 48)
        field.layoutIfNeeded()

        let icon = try #require(descendants(of: field).first {
            $0 is UIImageView
        } as? UIImageView)
        #expect(icon.tintColor == BrandUIColors.textPrimary)
        #expect(!icon.isAccessibilityElement)
        let placeholder = try #require(field.field.attributedPlaceholder)
        let colour = placeholder.attribute(
            .foregroundColor,
            at: 0,
            effectiveRange: nil
        ) as? UIColor
        #expect(colour == BrandUIColors.textPrimary)
        #expect(field.field.accessibilityLabel == "Filter Songs")
        #expect(field.field.accessibilityTraits.contains(.searchField))

        field.setPrompt("Search")
        field.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
        field.updateTraitsIfNeeded()
        let updated = try #require(field.field.attributedPlaceholder)
        #expect(updated.string == "Search")
        #expect(
            updated.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
                == BrandUIColors.textPrimary
        )
        #expect(
            field.field.font?.pointSize ?? 0 >= UIFont.preferredFont(
                forTextStyle: .body,
                compatibleWith: field.traitCollection
            ).pointSize
        )
    }

    private func descendants(of root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap(descendants(of:))
    }
}
#endif
