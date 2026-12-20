#if os(iOS)
import FestivalCore
import FestivalDesign
import Foundation
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalUI

// MARK: - UIKit opacity

@MainActor
@Suite("UIKit card opacity", .serialized)
struct UKCardOpacityTests {
    private let key = CardBackgroundOpacity.storageKey
    private let accessibilityKeys = ["fst.accessibility.lessTransparency", "fst.accessibility.moreContrast"]

    @Test("Mounted cards preview only their fill and rim without defaults, masks, alpha or layout")
    func mountedCardsScrubWithoutGeneralSettingsOrLayout() throws {
        let saved = save()
        defer { restore(saved) }
        clear()
        let card = UKCardView()
        let host = host([card])
        defer { (host as? UIWindow)?.isHidden = true }
        let tint = try #require(card.subviews.first { $0 !== card.contentView && !($0 is UKRimView) })
        let rim = try #require(card.subviews.compactMap { $0 as? UKRimView }.first)
        host.layoutIfNeeded()
        let before = card.surfaceLayoutCount
        let alpha = (card.alpha, tint.alpha, rim.alpha)
        let layers = (card.layer.shouldRasterize, tint.layer.shouldRasterize, rim.layer.shouldRasterize)
        let masks = (card.layer.mask, tint.layer.mask, rim.layer.mask)
        let hierarchy = descendants(card).count
        let initial = tint.backgroundColor
        var broadcasts = 0
        let observer = NotificationCenter.default.addObserver(
            forName: UKSettings.didChange, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { broadcasts += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }
        UKCardOpacity.preview(0.5)
        #expect(tint.backgroundColor != initial)
        #expect(alphaValue(tint.backgroundColor) > alphaValue(initial))
        #expect(card.alpha == alpha.0 && tint.alpha == alpha.1 && rim.alpha == alpha.2)
        #expect(card.layer.shouldRasterize == layers.0 && tint.layer.shouldRasterize == layers.1 && rim.layer.shouldRasterize == layers.2)
        #expect(card.layer.mask === masks.0 && tint.layer.mask === masks.1 && rim.layer.mask === masks.2)
        #expect(descendants(card).count == hierarchy)
        #expect(!descendants(card).contains { $0 is UIVisualEffectView })
        #expect(card.surfaceLayoutCount == before)
        #expect(broadcasts == 0)
        #expect(UserDefaults.standard.object(forKey: key) == nil)
        let old = tint.backgroundColor
        UKCardOpacity.preview(0.5001)
        #expect(tint.backgroundColor == old)
        UKCardOpacity.preview(0.9993)
        #expect(tint.backgroundColor != BrandUIColors.cardBackground)
        // Crossing the opaque threshold must never be suppressed by the 0.0005 preview throttle.
        UKCardOpacity.preview(0.9997)
        #expect(tint.backgroundColor == BrandUIColors.cardBackground)
        #expect(rim.layer.sublayers?.first?.borderColor == BrandUIColors.borderSubtle.cgColor)
        UKCardOpacity.preview(0.9993)
        #expect(tint.backgroundColor != BrandUIColors.cardBackground)
        UKCardOpacity.preview(1)
        #expect(tint.backgroundColor == BrandUIColors.cardBackground)
        #expect(card.surfaceLayoutCount == before)
        #expect(broadcasts == 0)
        #expect(UserDefaults.standard.object(forKey: key) == nil)
        UKCardOpacity.cancelPreview()
    }

    @Test("120 mounted cards scrub 60 times with no general broadcast, masks, blurs or layout")
    func scrubStressHasNoMaterialOrLayoutRegression() {
        let saved = save()
        defer { restore(saved) }
        clear()
        let cards = (0..<120).map { _ in UKCardView() }
        let window = host(cards)
        defer { (window as? UIWindow)?.isHidden = true }
        window.layoutIfNeeded()
        let layouts = cards.map(\.surfaceLayoutCount)
        let hierarchy = cards.map { descendants($0).count }
        var broadcasts = 0
        let observer = NotificationCenter.default.addObserver(
            forName: UKSettings.didChange, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { broadcasts += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }
        let start = ProcessInfo.processInfo.systemUptime
        for step in 0..<60 { UKCardOpacity.preview(Double(step) / 60) }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        #expect(elapsed < 1, "60 × 120 previews took \(elapsed)s")
        #expect(broadcasts == 0)
        #expect(cards.map(\.surfaceLayoutCount) == layouts)
        #expect(cards.map { descendants($0).count } == hierarchy)
        #expect(cards.allSatisfy { card in
            !descendants(card).contains { $0 is UIVisualEffectView }
                && card.layer.mask == nil && !card.layer.shouldRasterize
        })
        #expect(UserDefaults.standard.object(forKey: key) == nil)
        UKCardOpacity.cancelPreview()
    }

    @Test("Slider previews without a write, commits touch-up and VoiceOver changes, and resets")
    func sliderTrackingCommitAndReset() throws {
        let saved = save()
        defer { restore(saved) }
        clear()
        let page = UKSettingsViewController(
            context: UKContext(session: FestivalSession(factory: { throw FestivalAPIError.invalidResource })),
            topic: .appSettings
        )
        page.loadViewIfNeeded()
        let block = try #require(descendants(page.view).compactMap { $0 as? UKSettingsCardOpacityBlock }.first)
        let slider = try #require(descendants(block).compactMap { $0 as? UISlider }.first)
        #expect(slider.accessibilityIdentifier == "fst.settings.card-background-opacity")
        #expect(slider.accessibilityLabel == "Card Background Opacity")
        #expect(slider.accessibilityValue == "Default")
        #expect(slider.minimumValue == 0 && slider.maximumValue == 1 && slider.isContinuous)
        #expect(slider.isEnabled)
        slider.value = 0.5
        block.sliderChanged(isTracking: true)
        #expect(UKCardOpacity.effective == 0.5)
        #expect(UserDefaults.standard.object(forKey: key) == nil)
        #expect(slider.accessibilityValue == "50%")
        slider.sendActions(for: .touchUpInside)
        #expect(UserDefaults.standard.double(forKey: key) == 0.5)
        #expect(slider.accessibilityValue == "50%")
        slider.value = 0.75
        slider.sendActions(for: .valueChanged)
        #expect(UserDefaults.standard.double(forKey: key) == 0.75)
        #expect(slider.accessibilityValue == "75%")
        slider.value = 1
        slider.sendActions(for: .touchCancel)
        #expect(UserDefaults.standard.double(forKey: key) == 1)
        page.resetAppSettings()
        #expect(slider.value == 0 && slider.accessibilityValue == "Default")
        #expect(UserDefaults.standard.double(forKey: key) == 0)
        slider.value = 0.3
        block.sliderChanged(isTracking: true)
        NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        #expect(UKCardOpacity.effective == 0)
        #expect(slider.value == 0)
    }

    @Test("AX5 stacks and wraps while accessibility locks the slider and contrast whitens its track")
    func ax5AndAccessibilityStates() throws {
        let saved = save()
        defer { restore(saved) }
        clear()
        let block = UKSettingsCardOpacityBlock()
        let host = host([block], width: 320)
        defer { (host as? UIWindow)?.isHidden = true }
        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        host.setNeedsLayout()
        host.layoutIfNeeded()
        let title = try #require(descendants(block).compactMap { $0 as? UILabel }.first { $0.text == "Card Background Opacity" })
        let value = try #require(descendants(block).compactMap { $0 as? UILabel }.first { $0.text == "Default" && $0.isAccessibilityElement == false && $0.font.pointSize > 20 })
        let subtitle = try #require(descendants(block).compactMap { $0 as? UILabel }.first { $0.text == "Adjusts card transparency over artwork." })
        let slider = try #require(descendants(block).compactMap { $0 as? UISlider }.first)
        #expect(slider.bounds.height >= 44)
        #expect(block.bounds.width >= 319)
        #expect(slider.bounds.width >= 319)
        #expect(title.frame.maxY <= value.frame.minY && title.numberOfLines == 0)
        #expect(subtitle.numberOfLines == 0)
        #expect(block.bounds.width <= 320 && title.frame.maxX <= block.bounds.maxX + 1)
        #expect(value.frame.maxX <= block.bounds.maxX + 1)
        #expect(subtitle.frame.maxX <= block.bounds.maxX + 1)
        for key in accessibilityKeys {
            UserDefaults.standard.set(true, forKey: key)
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
            #expect(!slider.isEnabled && slider.value == 1)
            #expect(slider.accessibilityTraits.contains(.notEnabled))
            #expect(slider.accessibilityValue == "Opaque, managed by accessibility settings")
            #expect(value.text == "Opaque")
            #expect(subtitle.text == "Locked to opaque while Reduce Transparency or Increase Contrast is on.")
            if key == "fst.accessibility.moreContrast" {
                #expect(slider.minimumTrackTintColor == BrandUIColors.textPrimary)
            }
            UserDefaults.standard.removeObject(forKey: key)
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
            #expect(slider.isEnabled)
            #expect(!slider.accessibilityTraits.contains(.notEnabled))
        }
        host.traitOverrides.accessibilityContrast = .high
        host.setNeedsLayout()
        host.layoutIfNeeded()
        #expect(slider.minimumTrackTintColor == BrandUIColors.textPrimary)
        #expect(slider.isEnabled)
    }

    @Test("Settings scroll keeps slider touches but still cancels ordinary controls for scrolling")
    func scrollKeepsNativeSliderTracking() {
        let scroll = UKControlScrollView()
        let slider = UISlider()
        let thumb = UIView()
        let button = UIButton()
        slider.addSubview(thumb)
        scroll.addSubview(slider)
        scroll.addSubview(button)
        #expect(!scroll.touchesShouldCancel(in: slider))
        #expect(!scroll.touchesShouldCancel(in: thumb))
        #expect(scroll.touchesShouldCancel(in: button))
    }

    private func save() -> [(String, Any?)] {
        ([key] + accessibilityKeys).map { ($0, UserDefaults.standard.object(forKey: $0)) }
    }

    private func clear() {
        UKCardOpacity.cancelPreview()
        ([key] + accessibilityKeys).forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    private func restore(_ saved: [(String, Any?)]) {
        UKCardOpacity.cancelPreview()
        for (key, value) in saved {
            if let value { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    private func host(_ views: [UIView], width: CGFloat = 390) -> UIView {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        let window = scene.map(UIWindow.init(windowScene:))
        let host: UIView
        if let window {
            let controller = UIViewController()
            window.rootViewController = controller
            window.frame = CGRect(x: 0, y: 0, width: width, height: 1000)
            window.makeKeyAndVisible()
            host = controller.view
        } else {
            host = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 1000))
        }
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(stack)
        for view in views where view is UKCardView {
            view.heightAnchor.constraint(equalToConstant: 6).isActive = true
        }
        let fill = stack.widthAnchor.constraint(equalTo: host.widthAnchor)
        fill.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            fill,
            stack.topAnchor.constraint(equalTo: host.topAnchor),
        ])
        host.layoutIfNeeded()
        return window.map { $0 as UIView } ?? host
    }

    private func descendants(_ view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants)
    }

    private func alphaValue(_ color: UIColor?) -> CGFloat {
        var alpha: CGFloat = 0
        color?.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        return alpha
    }
}
#endif
