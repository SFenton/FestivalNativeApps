import CoreGraphics
import Testing
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
@testable import FestivalCore
@testable import FestivalUI

/// Native menus (Paths' instrument pop-up, issue #88) ignore `resizable()`, so the
/// 144 pt instrument artwork must be pre-sized for every chart and keys variant.
struct InstrumentMenuImageTests {
    /// Every instrument, with and without the keys variant, resolves to a menu-sized image.
    @Test(arguments: Instrument.allCases, [false, true])
    func menuImageIsMenuSized(_ instrument: Instrument, keyboard: Bool) throws {
        let image = try #require(InstrumentIcon.menuPlatformImage(for: instrument, keyboard: keyboard))
        #expect(image.size == CGSize(width: InstrumentIcon.menuIconSide, height: InstrumentIcon.menuIconSide))
    }

    /// Quick Links (issue #303) draws the artwork at a Dynamic Type–scaled side: every
    /// chart redraws to that side instead of the 144 pt asset.
    @Test(arguments: Instrument.allCases, [CGFloat(20), 26, 53])
    func menuImageHonoursRequestedSide(_ instrument: Instrument, side: CGFloat) throws {
        let image = try #require(InstrumentIcon.menuPlatformImage(for: instrument, keyboard: false, side: side))
        #expect(image.size == CGSize(width: side, height: side))
    }

    /// Scaled sides snap to whole points (bounding the cache to one image per text size)
    /// and never collapse to zero.
    @Test func menuSideSnapsToWholePoints() {
        #expect(InstrumentIcon.menuSide(22.35) == 22)
        #expect(InstrumentIcon.menuSide(22.5) == 23)
        #expect(InstrumentIcon.menuSide(20) == 20)
        #expect(InstrumentIcon.menuSide(0.2) == 1)
        #expect(InstrumentIcon.menuSide(-4) == 1)
    }

    /// A fractional scaled side draws at the snapped size.
    @Test func menuImageDrawsAtSnappedSide() throws {
        let image = try #require(InstrumentIcon.menuPlatformImage(for: .drums, keyboard: false, side: 23.4))
        #expect(image.size == CGSize(width: 23, height: 23))
    }

    /// Quick Links instrument icons (issue #313) are sized for visual weight, not equal
    /// geometry: 24 pt in the iOS accessory-sheet list (the Song Paths menu size), 17 pt
    /// in iOS menus and 16 pt in macOS menus, far below the 144 pt artwork that
    /// overflowed the rows (#303).
    @MainActor @Test func quickLinkInstrumentIconBaseSide() {
        #if os(macOS)
        #expect(QuickLinkLabel.instrumentIconBaseSide(.list) == 16)
        #expect(QuickLinkLabel.instrumentIconBaseSide(.menu) == 16)
        #else
        #expect(QuickLinkLabel.instrumentIconBaseSide(.list) == InstrumentIcon.menuIconSide)
        #expect(QuickLinkLabel.instrumentIconBaseSide(.menu) == 17)
        #endif
    }

    /// Only the white disc inside each artwork's black ring reads on the dark sheet and
    /// menus. At the Quick Links base side it must look as large as the adjacent SF
    /// Symbols (within 95–110 %), not smaller as with #303's 20 pt list frame.
    @MainActor @Test(arguments: Instrument.allCases, [false, true])
    func quickLinkInstrumentDiscMatchesSymbolSize(_ instrument: Instrument, keyboard: Bool) throws {
        let fraction = try #require(Self.visibleDiscFraction(instrument, keyboard: keyboard))
        let presentations: [QuickLinkLabel.Presentation]
        #if os(macOS)
        presentations = [.menu]
        #else
        presentations = [.list, .menu]
        #endif
        for presentation in presentations {
            let visible = QuickLinkLabel.instrumentIconBaseSide(presentation) * fraction
            let symbol = QuickLinkLabel.adjacentSymbolSide(presentation)
            #expect(visible >= symbol * 0.95, "\(instrument) \(presentation) disc \(visible) pt vs \(symbol) pt")
            #expect(visible <= symbol * 1.1, "\(instrument) \(presentation) disc \(visible) pt vs \(symbol) pt")
        }
    }

    /// The icon follows the list-row symbols' Dynamic Type curve: it grows with body text
    /// to xxxLarge, holds through Accessibility 3 (where body text alone would make it
    /// 1.6× the symbols), then grows with body text again. macOS menus keep one size.
    @MainActor @Test(arguments: [QuickLinkLabel.Presentation.list, .menu])
    func quickLinkInstrumentIconScalesLikeRowSymbols(_ presentation: QuickLinkLabel.Presentation) {
        let base = QuickLinkLabel.instrumentIconBaseSide(presentation)
        let side = { QuickLinkLabel.instrumentIconSide(for: $0, in: presentation) }
        #expect(side(.large) == base)
        #if os(macOS)
        for size in FestivalDynamicTypeSize.allCases { #expect(side(size) == base) }
        #else
        #expect(side(.xSmall) < base)
        #expect(side(.xLarge) > base)
        let metrics = UIFontMetrics(forTextStyle: .body)
        let expected = metrics.scaledValue(
            for: base, compatibleWith: UITraitCollection(preferredContentSizeCategory: .extraExtraExtraLarge)
        )
        #expect(side(.xxxLarge) == expected)
        #expect(side(.accessibility1) == side(.xxxLarge))
        #expect(side(.accessibility3) == side(.xxxLarge))
        #expect(side(.accessibility4) > side(.accessibility3))
        let ax3 = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraLarge)
        let ax5 = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let growth = metrics.scaledValue(for: 17, compatibleWith: ax5) / metrics.scaledValue(for: 17, compatibleWith: ax3)
        #expect(abs(side(.accessibility5) - side(.accessibility3) * growth) < 0.5)
        let ordered = FestivalDynamicTypeSize.allCases.map(side)
        #expect(ordered == ordered.sorted())
        #endif
    }

    #if os(iOS)
    /// Full Rankings' native picker grows only the artwork: the system item and menu
    /// keep their existing labels, values, identifiers and selection semantics.
    @MainActor @Test func boardInstrumentMenuEnlargesOnlyItsArtwork() throws {
        let item = UKBoardMenus.instrumentItem(
            selected: .lead, choices: [.lead, .bass],
            identifier: "fst.full-rankings.instrument-menu", onSelect: { _ in }
        )
        let image = try #require(item.image)
        #expect(image.size == CGSize(
            width: UKBoardMenus.instrumentPickerIconSide,
            height: UKBoardMenus.instrumentPickerIconSide
        ))
        #expect(UKBoardMenus.instrumentPickerIconSide == 24)
        #expect(UKBoardMenus.instrumentDropdownIconSide == 20)
        #expect(UKBoardMenus.instrumentPickerIconSide < 44)
        #expect(item.accessibilityIdentifier == "fst.full-rankings.instrument-menu")
        #expect(item.accessibilityLabel == "Instrument")
        #expect(item.accessibilityValue == "Lead")

        let children = try #require(item.menu?.children)
        let actions = children.compactMap { $0 as? UIAction }
        try #require(actions.count == children.count)
        try #require(actions.count == 2)
        #expect(actions.map(\.title) == ["Lead", "Bass"])
        #expect(actions.map(\.state) == [.on, .off])
        #expect(actions[0].accessibilityIdentifier == "fst.full-rankings.instrument.Solo_Guitar")
        #expect(actions[1].accessibilityIdentifier == "fst.full-rankings.instrument.Solo_Bass")
        for action in actions {
            let image = try #require(action.image)
            #expect(image.size == CGSize(
                width: UKBoardMenus.instrumentDropdownIconSide,
                height: UKBoardMenus.instrumentDropdownIconSide
            ))
        }
    }
    #endif

    /// Width of the artwork's light (visible on dark) pixels as a fraction of its side.
    ///
    /// - Parameters:
    ///   - instrument: Chart whose artwork to measure.
    ///   - keyboard: Use the keys variant.
    /// - Returns: The bright bounding-box width over the image width, or nil if unreadable.
    private static func visibleDiscFraction(_ instrument: Instrument, keyboard: Bool) -> CGFloat? {
        let platformImage = InstrumentIcon.menuPlatformImage(for: instrument, keyboard: keyboard, side: 144)
        #if canImport(UIKit)
        let source = platformImage?.cgImage
        #else
        let source = platformImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
        guard let image = source else { return nil }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var minX = width, maxX = -1
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let luminance = (Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2])) / 3
                if pixels[i + 3] > 128, luminance > 128 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                }
            }
        }
        guard maxX >= minX else { return nil }
        return CGFloat(maxX - minX + 1) / CGFloat(width)
    }

    /// Only Lead and Pro Lead switch to the keys artwork on a keyboard song.
    @Test func keyboardVariantOnlyForLeadCharts() {
        for instrument in Instrument.allCases {
            let plain = InstrumentIcon.assetName(for: instrument, keyboard: false)
            let keys = InstrumentIcon.assetName(for: instrument, keyboard: true)
            #expect((plain != keys) == (instrument == .lead || instrument == .proLead))
        }
    }

}
