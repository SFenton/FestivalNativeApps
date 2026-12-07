#if os(iOS)
import FestivalDesign
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit page-tool appearance", .serialized)
struct UKPageToolAppearanceTests {
    @Test("Row metrics share Search only on a vertical bar")
    func rowStyle() {
        let vertical = UKPageToolAppearance.rowStyle(for: .verticalBar(.trailing))
        #expect(vertical.metrics.controlHeight == 48)
        #expect(vertical.metrics.spacing == 8)
        #expect(vertical.metrics.sharesSearchRow)
        #expect(vertical.surface == .bottomRow)

        let horizontal = UKPageToolAppearance.rowStyle(for: .tabBar)
        #expect(horizontal.metrics.controlHeight == 44)
        #expect(horizontal.metrics.spacing == 10)
        #expect(!horizontal.metrics.sharesSearchRow)
        #expect(horizontal.surface == .floating)
    }

    @Test("Default bar tools are neutral and non-default tools are prominent")
    func barState() {
        let item = UIBarButtonItem()
        UKPageToolAppearance.apply(active: false, to: item)
        #expect(item.tintColor == nil)
        #expect(item.style == .plain)
        #expect(!UKPageToolAppearance.isActive(item))

        UKPageToolAppearance.apply(active: true, to: item)
        if #available(iOS 26.0, *) {
            #expect(item.style == .prominent)
            #expect(item.tintColor == UKAccentText.prominentFill)
        }
        #expect(UKPageToolAppearance.isActive(item))
    }

    @Test("App-drawn active tools keep a white glyph over the accent fill")
    func activeConfiguration() {
        let configuration = UKPageToolAppearance.configuration(
            active: true, surface: .floating, title: nil,
            image: UIImage(systemName: "line.3.horizontal.decrease"),
            symbolConfiguration: nil, traits: UITraitCollection()
        )
        #expect(configuration.baseBackgroundColor == UKAccentText.prominentFill)
        #expect(configuration.baseForegroundColor == BrandUIColors.textPrimary)

        let neutral = UKPageToolAppearance.configuration(
            active: false, surface: .floating, title: nil,
            image: UIImage(systemName: "line.3.horizontal.decrease"),
            symbolConfiguration: nil, traits: UITraitCollection()
        )
        #expect(neutral.baseForegroundColor == BrandUIColors.textPrimary)
        #expect(neutral.baseBackgroundColor != UKAccentText.prominentFill)
    }

    @Test("High-contrast tools use the opaque bordered fallback")
    func highContrastConfiguration() {
        let view = UIView()
        view.traitOverrides.accessibilityContrast = .high
        view.updateTraitsIfNeeded()
        let configuration = UKPageToolAppearance.configuration(
            active: true, surface: .floating, title: nil,
            image: UIImage(systemName: "line.3.horizontal.decrease"),
            symbolConfiguration: nil, traits: view.traitCollection
        )
        #expect(configuration.baseBackgroundColor == UKAccentText.prominentFill)
        #expect(configuration.background.strokeWidth == 1)
        #expect(configuration.background.strokeColor == BrandUIColors.borderSubtle)
    }

    @Test("Disabled tools use the shared disabled foreground")
    func disabledConfiguration() {
        let configuration = UKPageToolAppearance.configuration(
            active: false, surface: .floating, title: nil,
            image: UIImage(systemName: PageToolSymbols.filter),
            symbolConfiguration: nil, traits: UITraitCollection(), enabled: false
        )
        #expect(configuration.baseForegroundColor == BrandUIColors.textDisabled)
    }

    @Test("The non-interactive plate follows opaque accessibility settings")
    func plateAccessibilityFallback() {
        let key = "fst.accessibility.lessTransparency"
        let previous = UserDefaults.standard.object(forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        UserDefaults.standard.set(true, forKey: key)
        let plate = UKPageToolPlate(surface: .floating)
        #expect(!plate.isUserInteractionEnabled)
        #expect(!plate.isAccessibilityElement)
        #expect(plate.accessibilityElementsHidden)
        #expect(plate.configuration?.baseBackgroundColor == BrandUIColors.cardBackground)
        #expect(plate.configuration?.background.strokeColor == BrandUIColors.borderSubtle)
        #expect(plate.configuration?.background.strokeWidth == 1)
    }

    @Test("A floating tool updates active state without replacing its button")
    func floatingStateKeepsIdentity() throws {
        let item = UIBarButtonItem(image: UIImage(systemName: "line.3.horizontal.decrease"))
        item.accessibilityIdentifier = "fst.test.page-tool"
        item.accessibilityLabel = "Filter"
        let tool = UKPageTool(order: PageToolOrder.primary, item: item)
        let row = UKFloatingPageToolsView()
        UKPageToolAppearance.apply(active: true, to: item)
        row.update(tools: [tool], scope: nil, covered: false)
        let original = try #require(button(identifier: item.accessibilityIdentifier, in: row))
        #expect(original.isSelected)
        #expect(original.accessibilityTraits.contains(.selected))

        UKPageToolAppearance.apply(active: false, to: item)
        row.update(tools: [tool], scope: nil, covered: false)
        let updated = try #require(button(identifier: item.accessibilityIdentifier, in: row))
        #expect(updated === original)
        #expect(!updated.isSelected)
        #expect(!updated.accessibilityTraits.contains(.selected))
    }

    private func button(identifier: String?, in root: UIView) -> UIButton? {
        if let button = root as? UIButton, button.accessibilityIdentifier == identifier {
            return button
        }
        for subview in root.subviews {
            if let match = button(identifier: identifier, in: subview) { return match }
        }
        return nil
    }
}
#endif
