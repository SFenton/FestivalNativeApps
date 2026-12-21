import CoreGraphics
import Testing
@testable import FestivalDesign

@Test func brandColorPreservesSRGBAndAlpha() {
    let color = BrandColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 0.125)
    #expect(color == BrandColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 0.125))
    #expect(color != BrandColor(red: 0.25, green: 0.5, blue: 0.75))
    #expect(color.cgColor.alpha == 0.125)
    #expect(color.cgColor.components == [0.25, 0.5, 0.75, 0.125])
    #expect(Set([color, color]).count == 1)
    #expect(BrandTokens.surfaceFrosted.alpha == 199.0 / 255)
}

#if os(macOS)
import AppKit
@Test func brandColorBridgesToAppKitWithoutChangingChannels() {
    let color = BrandColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 0.125)
    let native = color.nsColor.usingColorSpace(.sRGB)!
    #expect(native.redComponent == 0.25)
    #expect(native.greenComponent == 0.5)
    #expect(native.blueComponent == 0.75)
    #expect(native.alphaComponent == 0.125)
}
#endif
