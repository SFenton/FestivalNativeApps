#if os(iOS)
import FestivalCore
import FestivalDesign
import QuartzCore
import UIKit

// MARK: - Timeline

/// One public badge presentation, including its color opacity and native settled state.
struct UKBadgeSample: Equatable {
    let text: String?
    let backgroundAlpha: CGFloat
    let foregroundAlpha: CGFloat
    let settled: Bool
}

/// A deterministic, reversible badge timeline; it never accesses UIKit or a clock.
struct UKBadgeTimeline: Equatable {
    static let fadeOutDuration: TimeInterval = 0.20
    static let fadeInDuration: TimeInterval = 0.28
    static let dipOutDuration: TimeInterval = 0.12
    static let dipInDuration: TimeInterval = 0.14
    private static let alphaEpsilon: CGFloat = 0.001

    enum Phase: Equatable {
        case idle
        case fadingOut(start: TimeInterval, duration: TimeInterval, fromBackground: CGFloat, fromForeground: CGFloat, nextText: String?)
        case fadingIn(start: TimeInterval, duration: TimeInterval, fromBackground: CGFloat, fromForeground: CGFloat)
        case dippingOut(start: TimeInterval, duration: TimeInterval, fromForeground: CGFloat, nextText: String)
        case dippingIn(start: TimeInterval, duration: TimeInterval, fromForeground: CGFloat)
    }

    private(set) var presentedText: String?
    private(set) var targetText: String?
    private(set) var phase: Phase = .idle

    var isAnimating: Bool { phase != .idle }
    var isPresentingBadge: Bool { presentedText != nil }
    var isPresentingStaleText: Bool {
        switch phase {
        case .fadingOut, .dippingOut: true
        default: false
        }
    }

    /// Immediately settles on `text`, discarding any outgoing text or queued transition.
    mutating func snap(to text: String?) {
        presentedText = text
        targetText = text
        phase = .idle
    }

    /// Changes the target from the live sample, preserving any current opacity on reversal.
    ///
    /// - Parameters:
    ///   - newTarget: The desired badge text; `nil` removes it.
    ///   - now: The current monotonic time.
    ///   - allowStaleOut: Whether outgoing text may remain visible for assistive technology.
    /// - Returns: The current sample after retargeting.
    mutating func retarget(
        _ newTarget: String?, at now: TimeInterval, allowStaleOut: Bool = true
    ) -> UKBadgeSample {
        guard now.isFinite else {
            snap(to: newTarget)
            return settledSample
        }
        let current = sample(at: now)
        if !allowStaleOut
            && (isPresentingStaleText || newTarget == nil
                || (presentedText != nil && presentedText != newTarget)) {
            snap(to: newTarget)
            return settledSample
        }
        if newTarget == targetText && (phase != .idle || presentedText == newTarget) {
            return current
        }
        switch (presentedText, newTarget) {
        case (nil, .some(let text)):
            presentedText = text
            targetText = text
            phase = .fadingIn(start: now, duration: Self.fadeInDuration, fromBackground: 0, fromForeground: 0)
        case (.some, nil):
            if current.backgroundAlpha <= Self.alphaEpsilon && current.foregroundAlpha <= Self.alphaEpsilon {
                snap(to: nil)
            } else {
                let duration = max(0.016, Self.fadeOutDuration * Double(max(current.backgroundAlpha, current.foregroundAlpha)))
                targetText = nil
                phase = .fadingOut(
                    start: now, duration: duration, fromBackground: current.backgroundAlpha,
                    fromForeground: current.foregroundAlpha, nextText: nil
                )
            }
        case let (.some(old), .some(text)) where old == text:
            switch phase {
            case .fadingOut:
                let deficit = max(1 - current.backgroundAlpha, 1 - current.foregroundAlpha)
                targetText = text
                phase = .fadingIn(
                    start: now, duration: max(0.016, Self.fadeInDuration * Double(deficit)),
                    fromBackground: current.backgroundAlpha, fromForeground: current.foregroundAlpha
                )
            case .dippingOut:
                targetText = text
                phase = .dippingIn(
                    start: now, duration: max(0.016, Self.dipInDuration * Double(1 - current.foregroundAlpha)),
                    fromForeground: current.foregroundAlpha
                )
            default:
                break
            }
        case (.some, .some(let text)):
            switch phase {
            case let .fadingOut(start, duration, fromBackground, fromForeground, _):
                targetText = text
                phase = .fadingOut(
                    start: start, duration: duration, fromBackground: fromBackground,
                    fromForeground: fromForeground, nextText: text
                )
            case let .dippingOut(start, duration, fromForeground, _):
                targetText = text
                phase = .dippingOut(start: start, duration: duration, fromForeground: fromForeground, nextText: text)
            case .fadingIn where current.backgroundAlpha <= Self.alphaEpsilon:
                presentedText = text
                targetText = text
                phase = .fadingIn(start: now, duration: Self.fadeInDuration, fromBackground: 0, fromForeground: 0)
            case .fadingIn where current.backgroundAlpha < 0.99:
                let duration = max(0.016, Self.fadeOutDuration * Double(max(current.backgroundAlpha, current.foregroundAlpha)))
                targetText = text
                phase = .fadingOut(
                    start: now, duration: duration, fromBackground: current.backgroundAlpha,
                    fromForeground: current.foregroundAlpha, nextText: text
                )
            default:
                if current.foregroundAlpha <= Self.alphaEpsilon {
                    presentedText = text
                    targetText = text
                    phase = .dippingIn(start: now, duration: Self.dipInDuration, fromForeground: 0)
                } else {
                    targetText = text
                    phase = .dippingOut(
                        start: now, duration: max(0.016, Self.dipOutDuration * Double(current.foregroundAlpha)),
                        fromForeground: current.foregroundAlpha, nextText: text
                    )
                }
            }
        case (nil, nil):
            break
        }
        return sample(at: now)
    }

    /// Advances every completed phase so a delayed frame can reach the final target in one call.
    ///
    /// - Parameter now: The current monotonic time.
    /// - Returns: The presentation at that time, possibly already settled.
    mutating func sample(at now: TimeInterval) -> UKBadgeSample {
        guard now.isFinite else {
            snap(to: targetText)
            return settledSample
        }
        while true {
            switch phase {
            case .idle:
                return settledSample
            case let .fadingOut(start, duration, fromBackground, fromForeground, nextText):
                let t = Self.progress(now, start: start, duration: duration)
                if t >= 1 {
                    if let nextText {
                        presentedText = nextText
                        phase = .fadingIn(start: start + duration, duration: Self.fadeInDuration, fromBackground: 0, fromForeground: 0)
                    } else {
                        snap(to: nil)
                        return settledSample
                    }
                    continue
                }
                let ease = CGFloat(1 - t * t)
                return UKBadgeSample(text: presentedText, backgroundAlpha: fromBackground * ease, foregroundAlpha: fromForeground * ease, settled: false)
            case let .fadingIn(start, duration, fromBackground, fromForeground):
                let t = Self.progress(now, start: start, duration: duration)
                if t >= 1 {
                    snap(to: presentedText)
                    return settledSample
                }
                let inverse = 1 - t
                let ease = CGFloat(1 - inverse * inverse * inverse)
                return UKBadgeSample(
                    text: presentedText, backgroundAlpha: fromBackground + (1 - fromBackground) * ease,
                    foregroundAlpha: fromForeground + (1 - fromForeground) * ease, settled: false
                )
            case let .dippingOut(start, duration, fromForeground, nextText):
                let t = Self.progress(now, start: start, duration: duration)
                if t >= 1 {
                    presentedText = nextText
                    phase = .dippingIn(start: start + duration, duration: Self.dipInDuration, fromForeground: 0)
                    continue
                }
                return UKBadgeSample(
                    text: presentedText, backgroundAlpha: 1, foregroundAlpha: fromForeground * CGFloat(1 - t * t), settled: false
                )
            case let .dippingIn(start, duration, fromForeground):
                let t = Self.progress(now, start: start, duration: duration)
                if t >= 1 {
                    snap(to: presentedText)
                    return settledSample
                }
                let inverse = 1 - t
                let ease = CGFloat(1 - inverse * inverse * inverse)
                return UKBadgeSample(
                    text: presentedText, backgroundAlpha: 1, foregroundAlpha: fromForeground + (1 - fromForeground) * ease, settled: false
                )
            }
        }
    }

    private var settledSample: UKBadgeSample {
        let alpha: CGFloat = presentedText == nil ? 0 : 1
        return UKBadgeSample(text: presentedText, backgroundAlpha: alpha, foregroundAlpha: alpha, settled: true)
    }

    private static func progress(_ now: TimeInterval, start: TimeInterval, duration: TimeInterval) -> Double {
        if duration <= 0 { return 1 }
        if now <= start { return 0 }
        if now >= start + duration { return 1 }
        return min(1, max(0, (now - start) / duration))
    }
}

// MARK: - Animator

/// The sole writer for a retained account bar item's badge (native `UIBarButtonItem.Badge`
/// on separate bell layouts, or custom-rendered over the full 44 pt glassless avatar on
/// `.combinedMenu` layouts).
@MainActor
final class UKBarBadgeAnimator {
    /// How the animator renders ``UKBadgeSample`` onto its bar item.
    enum Presentation: Equatable {
        /// System `UIBarButtonItem.Badge` on a standalone bell item.
        case nativeBadge
        /// Custom-rendered top-trailing badge composited over the full 44 pt glassless avatar.
        case avatarOverlay(name: String, scale: CGFloat, metrics: RootProfileButton.MonogramMetrics)
    }

    private struct AppearanceTraits: Equatable {
        let userInterfaceStyle: UIUserInterfaceStyle
        let accessibilityContrast: UIAccessibilityContrast
        let layoutDirection: UITraitEnvironmentLayoutDirection
        let preferredContentSizeCategory: UIContentSizeCategory

        init(_ traits: UITraitCollection) {
            userInterfaceStyle = traits.userInterfaceStyle
            accessibilityContrast = traits.accessibilityContrast
            layoutDirection = traits.layoutDirection
            preferredContentSizeCategory = traits.preferredContentSizeCategory
        }
    }

    private weak var item: UIBarButtonItem?
    private weak var owner: UIViewController?
    var clock: @MainActor () -> TimeInterval = { CACurrentMediaTime() }
    var assistiveTechBlocksStaleBadge: @MainActor () -> Bool = {
        UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
    }
    var reduceMotion: @MainActor () -> Bool = { UKAccessibility.reduceMotion }
    var stillBackground: @MainActor () -> Bool = { DebugAnimationOverride.stillBackground }
    private(set) var presentation: Presentation = .nativeBadge
    private(set) var timeline = UKBadgeTimeline()
    private(set) var lastAppliedSample = UKBadgeSample(
        text: nil, backgroundAlpha: 0, foregroundAlpha: 0, settled: true
    )
    private var lastAppliedTraits: AppearanceTraits?
    nonisolated(unsafe) private var displayLink: CADisplayLink?
    private var onSettled: (() -> Void)?

    /// Creates an animator without retaining the bar item.
    init(item: UIBarButtonItem) {
        self.item = item
    }

    deinit {
        displayLink?.invalidate()
    }

    var isPresentingBadge: Bool {
        switch presentation {
        case .nativeBadge:
            guard #available(iOS 26.0, *) else { return false }
            return timeline.isPresentingBadge
        case .avatarOverlay:
            return timeline.isPresentingBadge
        }
    }

    var isAnimating: Bool { displayLink != nil && timeline.isAnimating }

    /// Switches how samples render on the bar item without disturbing an active timeline.
    func setPresentation(_ newPresentation: Presentation, owner: UIViewController? = nil) {
        if let owner { self.owner = owner }
        let presentationChanged = presentation != newPresentation
        if presentationChanged {
            presentation = newPresentation
        }
        if case .avatarOverlay = presentation {
            if #available(iOS 26.0, *), let item, item.badge != nil {
                item.badge = nil
            }
            let currentTraits = AppearanceTraits(self.owner?.traitCollection ?? UITraitCollection.current)
            if presentationChanged || (!isAnimating && currentTraits != lastAppliedTraits) {
                let sample = isAnimating ? timeline.sample(at: clock()) : lastAppliedSample
                apply(sample)
            }
        }
    }

    /// Refreshes ownership, live traits, and the optional completion action without retargeting.
    func updateOwner(_ owner: UIViewController?, onSettled: (() -> Void)? = nil) {
        self.owner = owner
        if let onSettled { self.onSettled = onSettled }
        if timeline.isPresentingStaleText && assistiveTechBlocksStaleBadge() {
            snap(to: timeline.targetText, owner: owner, invokeOnSettled: true)
            return
        }
        if case .avatarOverlay = presentation, !isAnimating {
            let currentTraits = AppearanceTraits(owner?.traitCollection ?? UITraitCollection.current)
            if currentTraits != lastAppliedTraits {
                apply(lastAppliedSample)
            }
        }
    }

    /// Requests a badge, animating only when the caller and live gates permit it.
    func setTarget(
        _ text: String?, animated: Bool, owner: UIViewController?, onSettled: (() -> Void)? = nil
    ) {
        self.owner = owner
        if case .nativeBadge = presentation {
            guard #available(iOS 26.0, *) else {
                snap(to: text, owner: owner, invokeOnSettled: false)
                return
            }
        }
        if !animated || reduceMotion() || stillBackground() {
            snap(to: text, owner: owner, invokeOnSettled: false)
            return
        }
        self.onSettled = onSettled
        let sample = timeline.retarget(text, at: clock(), allowStaleOut: !assistiveTechBlocksStaleBadge())
        apply(sample)
        if sample.settled {
            stop()
            let pending = self.onSettled
            self.onSettled = nil
            pending?()
        } else {
            start()
        }
    }

    /// Settles immediately, optionally delivering an outstanding completion.
    func snap(to text: String?, owner: UIViewController? = nil, invokeOnSettled: Bool = false) {
        if let owner { self.owner = owner }
        let pending = onSettled
        onSettled = nil
        stop()
        timeline.snap(to: text)
        let alpha: CGFloat = text == nil ? 0 : 1
        apply(UKBadgeSample(text: text, backgroundAlpha: alpha, foregroundAlpha: alpha, settled: true))
        if invokeOnSettled { pending?() }
    }

    /// Re-checks live gates and advances the timeline on a display frame.
    func tick(now: TimeInterval? = nil) {
        if item == nil || reduceMotion() || stillBackground()
            || (owner != nil && (owner?.viewIfLoaded?.window == nil || owner?.transitionCoordinator != nil))
            || (timeline.isPresentingStaleText && assistiveTechBlocksStaleBadge()) {
            snap(to: timeline.targetText, invokeOnSettled: true)
            return
        }
        let sample = timeline.sample(at: now ?? clock())
        apply(sample)
        if sample.settled {
            stop()
            let pending = onSettled
            onSettled = nil
            pending?()
        }
    }

    private func apply(_ sample: UKBadgeSample) {
        lastAppliedSample = sample
        guard let item else { return }
        switch presentation {
        case .nativeBadge:
            guard #available(iOS 26.0, *) else { return }
            if sample.settled {
                let next = sample.text.map { UIBarButtonItem.Badge.string($0) }
                if item.badge != next { item.badge = next }
            } else if let text = sample.text {
                let traits = owner?.traitCollection ?? UITraitCollection.current
                var badge = UIBarButtonItem.Badge.string(text)
                badge.backgroundColor = UIColor.systemRed.resolvedColor(with: traits).withAlphaComponent(sample.backgroundAlpha)
                badge.foregroundColor = UIColor.white.resolvedColor(with: traits).withAlphaComponent(sample.foregroundAlpha)
                if item.badge != badge { item.badge = badge }
            } else if item.badge != nil {
                item.badge = nil
            }
        case let .avatarOverlay(name, scale, metrics):
            if #available(iOS 26.0, *), item.badge != nil { item.badge = nil }
            let traits = owner?.traitCollection ?? UITraitCollection.current
            lastAppliedTraits = AppearanceTraits(traits)
            item.image = UKAvatarBadgeRenderer.image(
                name: name, metrics: metrics, scale: scale, sample: sample, traits: traits
            )
        }
    }

    private func start() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: DisplayLinkProxy(target: self), selector: #selector(DisplayLinkProxy.handleTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private final class DisplayLinkProxy: NSObject {
        weak var target: UKBarBadgeAnimator?

        init(target: UKBarBadgeAnimator) { self.target = target }

        @MainActor @objc func handleTick(_ link: CADisplayLink) {
            MainActor.assumeIsolated {
                guard let target else {
                    link.invalidate()
                    return
                }
                target.tick()
            }
        }
    }
}

// MARK: - Combined Avatar Badge Renderer

/// Renders a custom unread badge pill directly over the full 44 pt glassless avatar while
/// preserving the exact alignment rect of the unbadged monogram.
@MainActor
enum UKAvatarBadgeRenderer {
    /// Symmetric horizontal-only overhang so wide badges ("9+") clear the centered initial
    /// while height remains strictly equal to the avatar diameter (44 pt on iOS 26+) and
    /// UIKit never scales the bar item down.
    static let horizontalOutset: CGFloat = 3
    private static let alphaEpsilon: CGFloat = 0.001

    private struct CacheKey: Hashable {
        let initial: String
        let text: String
        let diameter: Int
        let scale: Int
        let outlined: Bool
        let overhang: Int
        let darkStyle: Bool
        let highContrast: Bool
        let isRTL: Bool
        let fontSizeTenths: Int
    }

    private static var cache: [CacheKey: UIImage] = [:]

    /// Renders either the cached bare monogram (when unbadged/transparent) or the full
    /// avatar with its top-trailing unread badge composited at the exact same `diameter`
    /// height and alignment rect so UIKit never scales or shifts the avatar between states.
    static func image(
        name: String,
        metrics: RootProfileButton.MonogramMetrics,
        scale: CGFloat,
        sample: UKBadgeSample,
        traits: UITraitCollection = UITraitCollection.current
    ) -> UIImage {
        guard let text = sample.text,
              sample.backgroundAlpha > alphaEpsilon || sample.foregroundAlpha > alphaEpsilon else {
            return UKMonogram.image(
                name: name, size: metrics.diameter, scale: scale,
                outlined: metrics.outlined, overhang: metrics.overhang
            )
        }
        let diameter = metrics.diameter
        let compact = diameter < 36
        let baseFontSize: CGFloat = compact ? 9.5 : 11
        let maxFontSize: CGFloat = compact ? 11 : 13
        let font = UIFontMetrics(forTextStyle: .caption2).scaledFont(
            for: .systemFont(ofSize: baseFontSize, weight: .semibold),
            maximumPointSize: maxFontSize,
            compatibleWith: traits
        )
        let isRTL = traits.layoutDirection == .rightToLeft
        let darkStyle = traits.userInterfaceStyle == .dark
        let highContrast = traits.accessibilityContrast == .high
        let initial = MonogramImageKey(
            name: name, size: metrics.diameter, scale: scale,
            outlined: metrics.outlined, overhang: metrics.overhang
        ).initial
        let cacheKey = CacheKey(
            initial: initial,
            text: text,
            diameter: Int((metrics.diameter * 10).rounded()),
            scale: Int((max(scale, 1) * 10).rounded()),
            outlined: metrics.outlined,
            overhang: Int((metrics.overhang * 10).rounded()),
            darkStyle: darkStyle,
            highContrast: highContrast,
            isRTL: isRTL,
            fontSizeTenths: Int((font.pointSize * 10).rounded())
        )
        if sample.settled, let cached = cache[cacheKey] { return cached }

        let canvasWidth = diameter + horizontalOutset * 2
        let badgeHeight = min(diameter * 0.45, ceil(font.pointSize + (compact ? 4.5 : 5)))
        let badgeHorizontalPadding: CGFloat = compact ? 3.5 : 4
        let baseAvatar = UKMonogram.image(
            name: name, size: diameter, scale: scale, outlined: metrics.outlined, overhang: 0
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(scale, 1)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: canvasWidth, height: diameter), format: format
        )
        var image = renderer.image { context in
            let cg = context.cgContext
            baseAvatar.draw(in: CGRect(x: horizontalOutset, y: 0, width: diameter, height: diameter))

            let foreground = UIColor.white.resolvedColor(with: traits)
                .withAlphaComponent(sample.foregroundAlpha)
            let attributed = NSAttributedString(
                string: text,
                attributes: [.font: font, .foregroundColor: foreground]
            )
            let textSize = attributed.size()
            let pillWidth = min(
                canvasWidth, max(badgeHeight, ceil(textSize.width) + badgeHorizontalPadding * 2)
            )
            let pillX: CGFloat = isRTL ? 0 : canvasWidth - pillWidth
            let pillRect = CGRect(x: pillX, y: 0, width: pillWidth, height: badgeHeight)

            if sample.backgroundAlpha > alphaEpsilon {
                let background = UIColor.systemRed.resolvedColor(with: traits)
                    .withAlphaComponent(sample.backgroundAlpha)
                cg.setFillColor(background.cgColor)
                UIBezierPath(roundedRect: pillRect, cornerRadius: badgeHeight / 2).fill()
            }
            if sample.foregroundAlpha > alphaEpsilon {
                let textOrigin = CGPoint(
                    x: pillRect.midX - textSize.width / 2,
                    y: pillRect.midY - textSize.height / 2
                )
                attributed.draw(at: textOrigin)
            }
        }.withRenderingMode(.alwaysOriginal)

        let horizontalInset = metrics.overhang + horizontalOutset
        if horizontalInset > 0 {
            image = image.withAlignmentRectInsets(
                UIEdgeInsets(top: 0, left: horizontalInset, bottom: 0, right: horizontalInset)
            )
        }
        if sample.settled { cache[cacheKey] = image }
        return image
    }
}
#endif
