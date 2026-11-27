#if os(iOS)
import Foundation
import Testing
import UIKit
import FestivalDesign
@testable import FestivalUI

@MainActor
@Suite("UIKit card surface", .serialized)
struct UKCardViewTests {
    @Test("The shipping card is tint, content and rim without an effect view")
    func shippingStructureHasNoEffectView() {
        let card = UKCardView()
        #expect(card.subviews.count == 3)
        #expect(card.subviews.contains(card.contentView))
        #expect(card.subviews.contains { $0 is UKRimView })
        #expect(descendants(of: card).allSatisfy { !($0 is UIVisualEffectView) })
        #expect(layerCount(card.layer, includeMask: true) == 6)
    }

    @Test("The normal and system Increase Contrast surfaces keep the approved tint and rim")
    func translucentStatesKeepTintAndRim() {
        let normal = UKCardView()
        normal.applySurface(increasedContrast: true)
        expectSurface(normal, tint: UKCardView.tint(increasedContrast: true),
                      rimTop: UIColor.white.withAlphaComponent(RowCardStyle.rimTopOpacity),
                      rimBottom: UIColor.white.withAlphaComponent(RowCardStyle.rimBottomOpacity))

        let card = UKCardView(segment: FestivalGroupSegment(isFirst: false, isLast: false))
        expectSurface(card, tint: UKCardView.tint(increasedContrast: false),
                      rimTop: UIColor.white.withAlphaComponent(RowCardStyle.rimBottomOpacity),
                      rimBottom: UIColor.white.withAlphaComponent(RowCardStyle.rimBottomOpacity))
    }

    @Test("The in-app accessibility fallbacks keep the opaque card and border")
    func appAccessibilityFallbackIsOpaque() {
        let keys = ["fst.accessibility.lessTransparency", "fst.accessibility.moreContrast"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (index, key) in keys.enumerated() {
                if let value = saved[index] { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        }

        for key in keys {
            keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
            UserDefaults.standard.set(true, forKey: key)
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
            expectSurface(UKCardView(), tint: BrandUIColors.cardBackground,
                          rimTop: BrandUIColors.borderSubtle, rimBottom: BrandUIColors.borderSubtle)
        }
    }

    @Test("Primary and secondary text clear WCAG AA over the brightest dimmed artwork")
    func textClearsContrastWorstCase() throws {
        let surfaces = [
            (UKCardView.tint(increasedContrast: false), BackdropPresentation.dimming(
                appMoreContrast: false, systemIncreased: false
            )),
            (UKCardView.tint(increasedContrast: true), BackdropPresentation.dimming(
                appMoreContrast: false, systemIncreased: true
            )),
            (BrandUIColors.surfaceFrosted, BackdropPresentation.dimming(
                appMoreContrast: false, systemIncreased: false
            )),
            (BrandUIColors.surfaceFrosted, BackdropPresentation.dimming(
                appMoreContrast: false, systemIncreased: true
            )),
        ]
        for (tint, dimming) in surfaces {
            let artwork = try #require(composite(tint, over: (1 - dimming, 1 - dimming, 1 - dimming)))
            for text in [BrandUIColors.textPrimary, BrandUIColors.textSecondary] {
                let foreground = try #require(rgb(text))
                #expect(contrast(foreground, artwork) >= 4.5)
                #expect(contrast(foreground, artwork) >= 3, "The large-text threshold also clears")
            }
        }
    }

    private func expectSurface(
        _ card: UKCardView, tint: UIColor, rimTop: UIColor, rimBottom: UIColor
    ) {
        let fill = card.subviews.first { $0 !== card.contentView && !($0 is UKRimView) }
        let rim = card.subviews.compactMap { $0 as? UKRimView }.first
        let gradient = rim?.layer.sublayers?.compactMap { $0 as? CAGradientLayer }.first
        expectEqual(fill?.backgroundColor, tint)
        let top = gradient?.colors?.first.map { UIColor(cgColor: $0 as! CGColor) }
        let bottom = gradient?.colors?.last.map { UIColor(cgColor: $0 as! CGColor) }
        expectEqual(top, rimTop)
        expectEqual(bottom, rimBottom)
    }

    private func expectEqual(_ actual: UIColor?, _ expected: UIColor) {
        guard let actual else {
            #expect(actual != nil)
            return
        }
        var actualRed: CGFloat = 0, actualGreen: CGFloat = 0, actualBlue: CGFloat = 0, actualAlpha: CGFloat = 0
        var expectedRed: CGFloat = 0, expectedGreen: CGFloat = 0, expectedBlue: CGFloat = 0, expectedAlpha: CGFloat = 0
        actual.getRed(&actualRed, green: &actualGreen, blue: &actualBlue, alpha: &actualAlpha)
        expected.getRed(&expectedRed, green: &expectedGreen, blue: &expectedBlue, alpha: &expectedAlpha)
        for (left, right) in zip(
            [actualRed, actualGreen, actualBlue, actualAlpha],
            [expectedRed, expectedGreen, expectedBlue, expectedAlpha]
        ) {
            #expect(abs(left - right) < 0.002)
        }
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants(of:))
    }

    private func layerCount(_ layer: CALayer, includeMask: Bool) -> Int {
        var count = 1
        count += (layer.sublayers ?? []).reduce(0) { $0 + layerCount($1, includeMask: includeMask) }
        if includeMask, let mask = layer.mask { count += layerCount(mask, includeMask: includeMask) }
        return count
    }

    private func composite(_ foreground: UIColor, over background: (Double, Double, Double)) -> (Double, Double, Double)? {
        guard let color = rgb(foreground) else { return nil }
        var alpha: CGFloat = 1
        foreground.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        return (
            color.0 * Double(alpha) + background.0 * Double(1 - alpha),
            color.1 * Double(alpha) + background.1 * Double(1 - alpha),
            color.2 * Double(alpha) + background.2 * Double(1 - alpha)
        )
    }

    private func rgb(_ color: UIColor) -> (Double, Double, Double)? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        return (red, green, blue)
    }

    private func contrast(_ first: (Double, Double, Double), _ second: (Double, Double, Double)) -> Double {
        func luminance(_ color: (Double, Double, Double)) -> Double {
            func channel(_ value: Double) -> Double {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(color.0) + 0.7152 * channel(color.1) + 0.0722 * channel(color.2)
        }
        let firstLight = luminance(first), secondLight = luminance(second)
        return (max(firstLight, secondLight) + 0.05) / (min(firstLight, secondLight) + 0.05)
    }
}
#endif
