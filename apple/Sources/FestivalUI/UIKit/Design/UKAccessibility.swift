#if os(iOS)
import FestivalDesign
import UIKit

// MARK: - Accessibility settings

/// The system and in-app accessibility settings the SwiftUI design code reads through
/// `@Environment` and `@AppStorage`, read for UIKit (`GlassSurface`, `RowCardSurface`,
/// `ScrollEdgeFadeModifiers`, the reduce-motion rule).
@MainActor
enum UKAccessibility {
    /// The in-app Reduce Transparency toggle (`fst.accessibility.lessTransparency`).
    static var lessTransparency: Bool { UKSettings.bool("fst.accessibility.lessTransparency", default: false) }
    /// The in-app Increase Contrast toggle (`fst.accessibility.moreContrast`).
    static var moreContrast: Bool { UKSettings.bool("fst.accessibility.moreContrast", default: false) }
    /// The in-app Reduce Motion toggle (`fst.accessibility.reduceMotion`).
    static var appReduceMotion: Bool { UKSettings.bool("fst.accessibility.reduceMotion", default: false) }

    /// System or in-app Reduce Motion, the rule every SwiftUI animation site applies.
    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled || appReduceMotion }

    /// System Reduce Transparency.
    static var systemReduceTransparency: Bool { UIAccessibility.isReduceTransparencyEnabled }

    /// Notification sink used by UIKit accessibility posting helpers. Replaceable in tests
    /// to directly observe `.announcement`, `.layoutChanged`, and `.screenChanged` posts.
    static var postNotification: (UIAccessibility.Notification, Any?) -> Void = {
        UIAccessibility.post(notification: $0, argument: $1)
    }

    /// Whether VoiceOver is currently running. Replaceable in tests so VoiceOver-gated
    /// focus-preservation and announcement paths execute on headless simulators.
    static var isVoiceOverRunning: () -> Bool = { UIAccessibility.isVoiceOverRunning }

    /// Currently focused VoiceOver element. Replaceable in tests to simulate and verify
    /// focused-element continuity across in-place transitions.
    static var focusedVoiceOverElement: () -> Any? = {
        UIAccessibility.focusedElement(using: .notificationVoiceOver)
    }

    /// Posts a UIKit accessibility notification through ``postNotification``.
    ///
    /// - Parameters:
    ///   - notification: Accessibility notification to post.
    ///   - argument: Optional focus target or announcement string.
    static func post(_ notification: UIAccessibility.Notification, argument: Any?) {
        postNotification(notification, argument)
    }

    /// Whether system Increase Contrast is on for a view's traits (`colorSchemeContrast`).
    ///
    /// - Parameter traits: The view's trait collection.
    static func systemIncreasedContrast(_ traits: UITraitCollection) -> Bool {
        traits.accessibilityContrast == .high
    }

    /// The active tint for native form controls, matching the SwiftUI form's inherited tint.
    ///
    /// - Parameter traits: The control's system accessibility traits.
    /// - Returns: The brand tint, or white when either Increase Contrast setting is on.
    static func formControlTint(_ traits: UITraitCollection) -> UIColor {
        moreContrast || systemIncreasedContrast(traits) ? BrandUIColors.textPrimary : BrandUIColors.accentBlue
    }

    /// The ``FestivalGlassSurface`` for the current settings (`FestivalGlassSettings.surface`).
    ///
    /// - Parameter traits: The view's trait collection.
    static func glassSurface(_ traits: UITraitCollection) -> FestivalGlassSurface {
        FestivalGlassSurface.resolve(
            reduceTransparency: systemReduceTransparency,
            increasedContrast: systemIncreasedContrast(traits),
            lessTransparency: lessTransparency, moreContrast: moreContrast,
            glassAvailable: FestivalGlassSurface.glassAvailable
        )
    }

    /// Whether material cards draw opaque (`FestivalCardModifier`: Reduce Transparency
    /// or the in-app toggles; system Increase Contrast only darkens the tint).
    static var cardIsOpaque: Bool {
        UKBoardMaterialPolicy.cardIsOpaque(
            systemReduceTransparency: systemReduceTransparency,
            lessTransparency: lessTransparency, moreContrast: moreContrast
        )
    }

    /// Whether a scroll-edge fade draws a hard edge (`ScrollEdgeHardEdge`).
    ///
    /// - Parameter traits: The view's trait collection.
    static func hardEdge(_ traits: UITraitCollection) -> Bool {
        ScrollEdgeHardEdge.resolve(
            reduceTransparency: systemReduceTransparency || lessTransparency,
            increaseContrast: moreContrast || systemIncreasedContrast(traits)
        )
    }

    /// Notifications that can change any of the settings above; observe these with
    /// ``UKAccessibilityObserver``.
    static let changeNotifications: [Notification.Name] = [
        UIAccessibility.reduceTransparencyStatusDidChangeNotification,
        UIAccessibility.darkerSystemColorsStatusDidChangeNotification,
        UIAccessibility.reduceMotionStatusDidChangeNotification,
        UKSettings.didChange,
    ]
}

// MARK: - Live card opacity

/// In-memory slider scrubbing for mounted cards; never broadcasts general settings changes.
@MainActor
enum UKCardOpacity {
    /// Posted only when a card's live opacity changes, not when unrelated settings change.
    static let liveDidChange = Notification.Name("fst.card-opacity.liveDidChange")
    private static var livePreview: Double?
    private static var defaultsObserver: NSObjectProtocol?

    /// The live scrub value, falling back to the normalized stored value.
    static var effective: Double {
        observeDefaults()
        return livePreview ?? CardBackgroundOpacity.normalized(
            UKSettingsStore.double(CardBackgroundOpacity.storageKey, default: CardBackgroundOpacity.defaultValue)
        )
    }

    /// Shows a drag value without writing `UserDefaults` or notifying general settings observers.
    ///
    /// - Parameter value: The slider's value.
    static func preview(_ value: Double) {
        observeDefaults()
        let next = CardBackgroundOpacity.normalized(value)
        let previous = livePreview ?? effective
        let crossedOpaque = (previous >= CardBackgroundOpacity.opaqueThreshold)
            != (next >= CardBackgroundOpacity.opaqueThreshold)
        let hitEndpoint = (next == 0 || next == 1) && next != previous
        guard crossedOpaque || hitEndpoint || (livePreview.map({ abs($0 - next) > 0.0005 }) ?? (next != effective)) else {
            return
        }
        livePreview = next
        NotificationCenter.default.post(name: liveDidChange, object: nil)
    }

    /// Clears the transient state and writes only a changed stored value.
    ///
    /// - Parameter value: The slider's final value.
    static func commit(_ value: Double) {
        observeDefaults()
        let next = CardBackgroundOpacity.normalized(value)
        let previewing = livePreview != nil
        livePreview = nil
        if UKSettingsStore.double(CardBackgroundOpacity.storageKey, default: CardBackgroundOpacity.defaultValue) != next {
            UKSettingsStore.set(next, forKey: CardBackgroundOpacity.storageKey)
        }
        if previewing { NotificationCenter.default.post(name: liveDidChange, object: nil) }
    }

    /// Clears an external reset immediately; general settings changes can also clear it.
    static func cancelPreview() {
        guard livePreview != nil else { return }
        livePreview = nil
        NotificationCenter.default.post(name: liveDidChange, object: nil)
    }

    private static func observeDefaults() {
        guard defaultsObserver == nil else { return }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UKSettings.didChange, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { cancelPreview() } }
    }
}

/// Calls a closure on the main queue whenever an accessibility setting or an app
/// setting changes. A view holds one for as long as it should follow the settings.
@MainActor
final class UKAccessibilityObserver {
    nonisolated(unsafe) private var tokens: [NSObjectProtocol] = []

    /// Starts observing.
    ///
    /// - Parameter onChange: Runs on the main actor after a settings change.
    init(_ onChange: @escaping @MainActor () -> Void) {
        tokens = UKAccessibility.changeNotifications.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { onChange() }
            }
        }
    }

    deinit { tokens.forEach { NotificationCenter.default.removeObserver($0) } }
}

#if DEBUG
/// Debug-only Darwin bridge for a UI test to exercise a live accessibility setting
/// without replacing the mounted board with the Settings controller.
@MainActor
enum UKAccessibilityTestBridge {
    static let lessTransparencyOff = "com.sfenton.festivalscoretracker.test.less-transparency-off"
    static let lessTransparencyOn = "com.sfenton.festivalscoretracker.test.less-transparency-on"
    private static var started = false

    /// Installs the bridge when `FST_UI_TEST_ACCESSIBILITY_BRIDGE=1`.
    static func startIfRequested() {
        guard ProcessInfo.processInfo.environment["FST_UI_TEST_ACCESSIBILITY_BRIDGE"] == "1",
              !started else { return }
        started = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        for name in [lessTransparencyOff, lessTransparencyOn] {
            CFNotificationCenterAddObserver(center, nil, { _, _, name, _, _ in
                let notification = name?.rawValue as String?
                Task { @MainActor in
                    guard let notification else { return }
                    let value = notification == UKAccessibilityTestBridge.lessTransparencyOn
                    UKSettingsStore.set(value, forKey: "fst.accessibility.lessTransparency")
                }
            }, name as CFString, nil, .deliverImmediately)
        }
    }
}
#endif

// MARK: - Accent colours

/// Readable accent colours for dark surfaces (``AccentText``), as `UIColor`.
enum UKAccentText {
    /// Lighter accent blue for text values and ratings.
    static let blue = UIColor(
        red: AccentText.blueRGB.red, green: AccentText.blueRGB.green, blue: AccentText.blueRGB.blue, alpha: 1
    )
    /// Fill of a prominent button behind a white label.
    static let prominentFill = UIColor(
        red: AccentText.prominentFillRGB.red, green: AccentText.prominentFillRGB.green,
        blue: AccentText.prominentFillRGB.blue, alpha: 1
    )

    /// Fill and label of a prominent button (`FestivalProminentButtonColors`).
    ///
    /// - Parameter increasedContrast: System Increase Contrast or the in-app toggle.
    /// - Returns: The button's fill and its label colour.
    @MainActor
    static func prominentColors(increasedContrast: Bool) -> (fill: UIColor, label: UIColor) {
        increasedContrast
            ? (BrandUIColors.textPrimary, BrandUIColors.appBackground)
            : (prominentFill, BrandUIColors.textPrimary)
    }
}
#endif
