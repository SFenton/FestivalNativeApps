#if os(iOS)
import Testing
import UIKit
import FestivalDesign
@testable import FestivalUI

@MainActor
@Suite("UIKit Songs section header paint")
struct UKSongsSectionHeaderPaintTests {
    struct AccessibilityPaint: CustomTestStringConvertible, Sendable {
        let systemReduceTransparency: Bool
        let systemIncreasedContrast: Bool
        let lessTransparency: Bool
        let moreContrast: Bool
        let testDescription: String
    }

    private static let group = SongsListGroup(
        id: "A",
        label: "A",
        spokenLabel: "A",
        accessibilityID: "fst.songs.section.1",
        quickLink: nil,
        songs: []
    )

    @Test("The decorated pinned heading leaves the artwork visible")
    func decoratedHeadingStaysTransparentAndAccessible() {
        let header = UKSongsSectionHeaderView(frame: CGRect(x: 0, y: 0, width: 320, height: 32))
        header.configure(group: Self.group)
        header.applyPaint(
            systemReduceTransparency: false,
            systemIncreasedContrast: false,
            lessTransparency: false,
            moreContrast: false,
            glassAvailable: true
        )
        header.setPinned(true)

        #expect(header.backgroundColor == .clear)
        #expect(header.clipsToBounds, "outgoing glyph paint stays inside the live heading")
        #expect(header.isAccessibilityElement)
        #expect(header.accessibilityTraits.contains(.header))
        #expect(header.accessibilityIdentifier == "fst.songs.section-bar")
        #expect(header.accessibilityLabel == "A")
    }

    @Test(
        "Accessibility settings make the backing opaque",
        arguments: [
            AccessibilityPaint(
                systemReduceTransparency: true, systemIncreasedContrast: false,
                lessTransparency: false, moreContrast: false,
                testDescription: "system Reduce Transparency"
            ),
            AccessibilityPaint(
                systemReduceTransparency: false, systemIncreasedContrast: true,
                lessTransparency: false, moreContrast: false,
                testDescription: "system Increase Contrast"
            ),
            AccessibilityPaint(
                systemReduceTransparency: false, systemIncreasedContrast: false,
                lessTransparency: true, moreContrast: false,
                testDescription: "app Reduce Transparency"
            ),
            AccessibilityPaint(
                systemReduceTransparency: false, systemIncreasedContrast: false,
                lessTransparency: false, moreContrast: true,
                testDescription: "app Increase Contrast"
            ),
        ]
    )
    func accessibilityHeadingUsesOpaquePagePaint(_ paint: AccessibilityPaint) {
        let header = UKSongsSectionHeaderView(frame: CGRect(x: 0, y: 0, width: 320, height: 32))
        header.configure(group: Self.group)
        header.applyPaint(
            systemReduceTransparency: paint.systemReduceTransparency,
            systemIncreasedContrast: paint.systemIncreasedContrast,
            lessTransparency: paint.lessTransparency,
            moreContrast: paint.moreContrast,
            glassAvailable: true
        )
        header.setPinned(true)

        #expect(header.backgroundColor == BrandUIColors.appBackground)
        #expect(header.isAccessibilityElement)
        #expect(header.accessibilityTraits.contains(.header))
    }

    @Test("The pre-26 pinned heading keeps its opaque fallback")
    func legacyHeadingStaysOpaque() {
        let header = UKSongsSectionHeaderView(frame: CGRect(x: 0, y: 0, width: 320, height: 32))
        header.configure(group: Self.group)
        header.applyPaint(
            systemReduceTransparency: false,
            systemIncreasedContrast: false,
            lessTransparency: false,
            moreContrast: false,
            glassAvailable: false
        )

        #expect(header.backgroundColor == BrandUIColors.appBackground)
    }

    @Test("A fully outgoing heading paints and exposes no stale letter")
    func obscuredOutgoingHeadingIsRemoved() {
        let header = UKSongsSectionHeaderView(frame: CGRect(x: 0, y: 0, width: 320, height: 32))
        header.configure(group: Self.group)
        header.setPinned(true)
        header.setPinned(false, obscured: true)

        #expect(header.alpha == 0)
        #expect(!header.isAccessibilityElement)
        #expect(header.accessibilityElementsHidden)

        header.setPinned(false)
        #expect(header.alpha == 1)
        #expect(header.isAccessibilityElement)
        #expect(!header.accessibilityElementsHidden)
        #expect(header.accessibilityIdentifier == "fst.songs.section.1")
    }
}
#endif
