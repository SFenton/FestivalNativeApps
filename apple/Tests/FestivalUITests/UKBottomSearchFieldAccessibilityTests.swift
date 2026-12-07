#if os(iOS)
import FestivalCore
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

    @Test("Songs' native search field uses the same primary placeholder and remains accessible")
    func songsNativePrimaryForeground() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let songs = UKSongsViewController(context: UKContext(session: session))
        songs.loadViewIfNeeded()
        let field = songs.searchController.searchBar.searchTextField
        let placeholder = try #require(field.attributedPlaceholder)
        #expect(placeholder.string == "Filter Songs")
        #expect(placeholder.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor == BrandUIColors.textPrimary)
        let textColor = try #require(field.textColor?.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
        var white: CGFloat = 0
        var alpha: CGFloat = 0
        #expect(textColor.getWhite(&white, alpha: &alpha))
        #expect(white == 1 && alpha == 1)
        #expect(field.leftView?.tintColor == BrandUIColors.textPrimary)
        #expect(field.accessibilityLabel == "Filter Songs")
    }

    private func descendants(of root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap(descendants(of:))
    }
}
#endif
