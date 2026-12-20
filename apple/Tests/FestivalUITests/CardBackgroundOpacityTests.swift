import Foundation
import Testing
@testable import FestivalUI

// MARK: - Card opacity

@Suite("Card background opacity")
struct CardBackgroundOpacityTests {
    @Test("Normalizes finite values and invalid inputs")
    func normalization() {
        #expect(CardBackgroundOpacity.normalized(-0.5) == 0)
        #expect(CardBackgroundOpacity.normalized(1.5) == 1)
        #expect(CardBackgroundOpacity.normalized(.nan) == 0)
        #expect(CardBackgroundOpacity.normalized(.infinity) == 0)
        #expect(CardBackgroundOpacity.normalized(-.infinity) == 0)
        #expect(CardBackgroundOpacity.normalized(0.5) == 0.5)
    }

    @Test("Formats default, percent and opaque without a floating-point rounding error")
    func formatting() {
        #expect(CardBackgroundOpacity.formattedValue(0) == "Default")
        #expect(CardBackgroundOpacity.formattedValue(0.005) == "Default")
        #expect(CardBackgroundOpacity.formattedValue(0.006) == "1%")
        #expect(CardBackgroundOpacity.formattedValue(0.5) == "50%")
        #expect(CardBackgroundOpacity.formattedValue(0.994) == "99%")
        #expect(CardBackgroundOpacity.formattedValue(0.995) == "Opaque")
        #expect(CardBackgroundOpacity.formattedValue(1) == "Opaque")
        #expect(CardBackgroundOpacity.formattedValue(.nan) == "Default")
    }

    @Test("Resolves both platform defaults, interpolation and the system contrast floor")
    func translucentSurfaces() {
        for glass in [true, false] {
            let minimum = glass ? 0.68 : 199.0 / 255.0
            let zero = resolve(0, glass: glass)
            #expect(abs(zero.alpha - minimum) < 0.000001)
            #expect(zero.fill == (glass ? .glassTint : .surfaceFrosted))
            #expect(zero.rim == (glass ? .card : .glassBorder))
            #expect(!zero.isOpaque && !zero.isOverriddenByAccessibility)
            #expect(abs(resolve(0.5, glass: glass).alpha - (minimum + (1 - minimum) / 2)) < 0.000001)
            #expect(abs(resolve(0.99, glass: glass).alpha - (minimum + 0.99 * (1 - minimum))) < 0.000001)
            #expect(resolve(0, contrast: true, glass: glass).alpha == 0.88)
            #expect(resolve(0.5, contrast: true, glass: glass).alpha >= 0.88)
            #expect(resolve(0.99, contrast: true, glass: glass).alpha == resolve(0.99, glass: glass).alpha)
        }
    }

    @Test("User opaque and accessibility opaque choose the same solid card and rim")
    func opaqueSurfaces() {
        for glass in [true, false] {
            for value in [0.9995, 1.0, 1.5] {
                let opaque = resolve(value, glass: glass)
                #expect(opaque.fill == .cardBackground && opaque.rim == .borderSubtle)
                #expect(opaque.alpha == 1 && opaque.isOpaque && !opaque.isOverriddenByAccessibility)
            }
            for (system, less, more) in [(true, false, false), (false, true, false), (false, false, true)] {
                let opaque = resolve(0.4, contrast: true, glass: glass, system: system, less: less, more: more)
                #expect(opaque.fill == .cardBackground && opaque.rim == .borderSubtle)
                #expect(opaque.alpha == 1 && opaque.isOpaque && opaque.isOverriddenByAccessibility)
            }
        }
    }

    @MainActor
    @Test("Reset and launch visuals restore the registered opacity without touching another setting")
    func resetAndLaunchVisuals() throws {
        let key = CardBackgroundOpacity.storageKey
        let suite = "fst.tests.card-opacity.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(SettingsRegistry.defaults.first { $0.key == key }?.value == .double(0))
        let index = try #require(SettingsRegistry.defaults.firstIndex { $0.key == key })
        #expect(SettingsRegistry.defaults[index - 1].key == "fst.settings.showInstrumentIcons")
        defaults.set(0.7, forKey: key)
        SettingsRegistry.resetAll(in: defaults)
        #expect(defaults.double(forKey: key) == 0)
        #expect(SettingsRegistry.value(for: key, in: defaults) == .double(0))

        #if DEBUG
        defaults.set(0.8, forKey: key)
        defaults.set(true, forKey: "fst.tests.unrelated")
        FestivalLaunchResets.resetVisuals(in: defaults)
        #expect(defaults.object(forKey: key) == nil)
        #expect(defaults.bool(forKey: "fst.tests.unrelated"))
        if ProcessInfo.processInfo.environment["FST_UI_TEST_RESET_VISUALS"] == "1" {
            let standard = UserDefaults.standard
            let previous = standard.object(forKey: key)
            let unrelated = "fst.tests.card-opacity.unrelated"
            defer {
                if let previous { standard.set(previous, forKey: key) } else { standard.removeObject(forKey: key) }
                standard.removeObject(forKey: unrelated)
            }
            standard.set(0.8, forKey: key)
            standard.set(true, forKey: unrelated)
            FestivalLaunchResets.applyIfRequested()
            #expect(standard.object(forKey: key) == nil)
            #expect(standard.bool(forKey: unrelated))
        }
        #endif
    }

    private func resolve(
        _ value: Double, contrast: Bool = false, glass: Bool, system: Bool = false, less: Bool = false, more: Bool = false
    ) -> CardBackgroundOpacity.Surface {
        CardBackgroundOpacity.resolve(
            normalized: value, systemReduceTransparency: system, lessTransparency: less,
            moreContrast: more, systemIncreasedContrast: contrast, glassAvailable: glass
        )
    }
}
