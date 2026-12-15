#if os(iOS)
import FestivalCore
import UIKit

// MARK: - Demo contract

/// Geometry a first-run demo may lay itself out in.
public struct FirstRunStage: Equatable, Sendable {
    /// Available demo-stage size, in points and excluding modal chrome and narration.
    public let size: CGSize
    /// Whether the demo shares a side-by-side row with narration.
    public let isSplit: Bool
    /// System or in-app Reduce Motion.
    public let reduceMotion: Bool

    /// Creates a measured stage publication.
    public init(size: CGSize, isSplit: Bool, reduceMotion: Bool) {
        self.size = CGSize(width: max(0, size.width), height: max(0, size.height))
        self.isSplit = isSplit
        self.reduceMotion = reduceMotion
    }
}

/// A demo's minimum and preferred stage budgets and optional fixed-composition fit.
public struct FirstRunDemoMetrics: Equatable, Sendable {
    /// Decoration may scale-to-fit only when `interactive` is false.
    public enum Fit: Equatable, Sendable {
        /// Lay out natively at the stage's measured size.
        case reflow
        /// Uniformly fit a decorative fixed design, centered and uncropped.
        case uniform(design: CGSize, minScale: CGFloat)
    }

    public let minimumHeight: CGFloat
    public let preferredHeight: CGFloat
    /// Narrowest width at which the demo keeps native text and controls unshrunk.
    public let minimumWidth: CGFloat
    public let fit: Fit
    public let interactive: Bool

    /// Creates first-run demo metrics.
    public init(
        minimumHeight: CGFloat = 180, minimumWidth: CGFloat = 0, preferredHeight: CGFloat = 300,
        fit: Fit = .reflow, interactive: Bool = false
    ) {
        self.minimumHeight = max(0, minimumHeight)
        self.minimumWidth = max(0, minimumWidth)
        self.preferredHeight = max(minimumHeight, preferredHeight)
        self.fit = fit
        self.interactive = interactive
    }
}

/// A demo that consumes the modal's measured stage instead of rendering into a
/// guessed preview crop. Interactive demos adopt this protocol and keep native
/// hit targets; decorative fixed compositions scale only in the interim slot.
@MainActor
public protocol UKFirstRunDemoHosting: AnyObject {
    /// Metrics read once for a geometry/category pass.
    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics
    /// Metrics for this mounted demo, allowing one host type to declare per-slide values.
    var firstRunDemoMetrics: FirstRunDemoMetrics { get }
    /// The minimum whole demo sample needed at `width` in a stacked overflow plan.
    ///
    /// - Parameter width: The body-stage width after safe-area and modal insets.
    /// - Returns: A measured whole-sample height, or `nil` when the standard metrics suffice.
    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat?
    /// Applies a pixel-rounded stage. Repeated calls with the same stage are harmless.
    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage)
    /// Entrance targets owned by this demo, in visual order.
    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] { get }
    /// Rise for one entrance item, capped by the measured stage clearance.
    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat
    /// Tells a demo that the slide is current and may start or pause local work.
    func firstRunDemoSetActive(_ active: Bool, animated: Bool)
    /// Pauses local playback while the shell blocks interaction for a slide transition.
    func firstRunDemoPausePlayback(_ paused: Bool)
    /// An active description override, for demos whose narration follows the layout variant.
    var firstRunDemoNarrationDescription: String? { get }
    /// An optional extra sentence carried by the single narration stop.
    var firstRunDemoNarrationValue: String? { get }
    /// Optional demo-dependent title/description entrance delays.
    var firstRunDemoNarrationDelays: (title: TimeInterval, description: TimeInterval)? { get }
    /// Whether a horizontal pan beginning here is owned by the demo rather than the pager.
    func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool
}

public extension UKFirstRunDemoHosting {
    /// Default metrics for legacy decorative hosts.
    var firstRunDemoMetrics: FirstRunDemoMetrics { .init() }
    /// Standard stage metrics remain sufficient in body mode.
    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? { nil }
    /// Legacy demos own no additional entrance targets.
    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] { [] }
    /// Default web entrance rise.
    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        CGFloat(FirstRunMotion.entranceRise)
    }
    /// Legacy demos have no activation seam.
    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {}
    /// Legacy demos have no local playback to pause.
    func firstRunDemoPausePlayback(_ paused: Bool) {}
    /// Legacy demos use the catalogue narration unchanged.
    var firstRunDemoNarrationDescription: String? { nil }
    /// Legacy demos add no narration value.
    var firstRunDemoNarrationValue: String? { nil }
    /// Catalogue timing remains the default.
    var firstRunDemoNarrationDelays: (title: TimeInterval, description: TimeInterval)? { nil }
    /// Horizontal swipes page unless a specific control owns them.
    func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool { false }
}

/// Measured stage host that publishes a stable stage and fits legacy decorative
/// demos without clipping. Interactive demos are never transformed.
@MainActor
final class UKFirstRunDemoSlot: UIView {
    private let demo: UIView
    private let scroll = UKScrollView()
    private var lastPublication: FirstRunStage?
    private var lastTraits = ""
    private var lastScrollsVertically = false
    private var lastBodyHeight: CGFloat?
    private var interactionAllowed = true
    /// A mounted demo changed its measured body requirement.
    var geometryDidChange: (() -> Void)?
    private let fallbackMetrics = FirstRunDemoMetrics(
        fit: .uniform(design: CGSize(width: 520, height: 300), minScale: 0)
    )

    /// Current demo metrics for layout budgeting.
    var metrics: FirstRunDemoMetrics {
        guard let hosting = demo as? any UKFirstRunDemoHosting else { return fallbackMetrics }
        return hosting.firstRunDemoMetrics
    }
    /// Stacked-overflow height needed by a measured compact sample.
    func bodyHeight(width: CGFloat) -> CGFloat? {
        demo.updateTraitsIfNeeded()
        guard width > 0, let hosting = demo as? any UKFirstRunDemoHosting,
              let height = hosting.firstRunDemoBodyHeight(width: width), height.isFinite
        else { return nil }
        return ceil(max(0, height))
    }

    /// Whether the contained demo exposes native interactions and accessibility.
    var isInteractive: Bool { metrics.interactive }
    /// Root whose native controls participate in the interactive reading order.
    var accessibilityRoot: UIView { demo }
    /// Demo-owned entrance targets.
    var entranceItems: [(view: UIView, delay: TimeInterval)] {
        (demo as? any UKFirstRunDemoHosting)?.firstRunDemoEntranceItems ?? []
    }
    /// Rise assigned to one demo entrance item.
    func entranceRise(for view: UIView) -> CGFloat {
        (demo as? any UKFirstRunDemoHosting)?.firstRunDemoEntranceRise(for: view)
            ?? CGFloat(FirstRunMotion.entranceRise)
    }
    /// Demo-specific active narration.
    var narrationDescription: String? {
        (demo as? any UKFirstRunDemoHosting)?.firstRunDemoNarrationDescription
    }
    /// Demo-specific narration value.
    var narrationValue: String? {
        (demo as? any UKFirstRunDemoHosting)?.firstRunDemoNarrationValue
    }
    /// Demo-specific narration entrance timing.
    var narrationDelays: (title: TimeInterval, description: TimeInterval)? {
        (demo as? any UKFirstRunDemoHosting)?.firstRunDemoNarrationDelays
    }

    /// Creates a stage around one active slide demo.
    init(demo: UIView) {
        self.demo = demo
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        clipsToBounds = true
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        accessibilityIdentifier = "fst.first-run.stage"
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.alwaysBounceVertical = false
        addSubview(scroll)
        scroll.addSubview(demo)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: UKFirstRunDemoSlot, _) in self.updateInteractivity()
        }
        updateInteractivity()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Publishes a new stage after its pixel-rounded size changes.
    func apply(_ stage: FirstRunStage, scrollsVertically: Bool = false) {
        let scale = UIScreen.main.scale
        let rounded = CGSize(
            width: round(stage.size.width * scale) / scale,
            height: round(stage.size.height * scale) / scale
        )
        let publication = FirstRunStage(
            size: rounded, isSplit: stage.isSplit, reduceMotion: stage.reduceMotion
        )
        let traits = "\(traitCollection.preferredContentSizeCategory.rawValue)|\(Locale.current.identifier)"
        let naturalHeight = scrollsVertically ? bodyHeight(width: rounded.width) : nil
        guard publication.size.width > 0, publication.size.height > 0,
              publication != lastPublication || traits != lastTraits
                || scrollsVertically != lastScrollsVertically
                || naturalHeight != lastBodyHeight
        else { return }
        lastPublication = publication
        lastTraits = traits
        lastScrollsVertically = scrollsVertically
        lastBodyHeight = naturalHeight
        updateInteractivity()
        scroll.frame = bounds
        scroll.isScrollEnabled = scrollsVertically
        scroll.contentOffset = scrollsVertically ? scroll.contentOffset : .zero
        let publicationHeight = max(rounded.height, naturalHeight ?? rounded.height)
        let demoPublication = FirstRunStage(
            size: CGSize(width: rounded.width, height: publicationHeight),
            isSplit: stage.isSplit,
            reduceMotion: stage.reduceMotion
        )

        if let hosting = demo as? any UKFirstRunDemoHosting {
            let previousBodyHeight = bodyHeight(width: rounded.width)
            let metrics = self.metrics
            demo.transform = .identity
            demo.frame = CGRect(
                x: 0, y: 0, width: rounded.width,
                height: scrollsVertically ? publicationHeight : rounded.height
            )
            scroll.contentSize = demo.bounds.size
            hosting.firstRunDemoAvailableSizeDidChange(
                scrollsVertically ? demoPublication : publication
            )
            if !scrollsVertically, !metrics.interactive,
               case let .uniform(design, minScale) = metrics.fit {
                let scale = CGFloat(FirstRunDemoFit.scale(
                    availableWidth: publication.size.width, availableHeight: publication.size.height,
                    designWidth: design.width, designHeight: design.height
                ))
                if scale >= minScale {
                    demo.bounds = CGRect(origin: .zero, size: design)
                    demo.center = CGPoint(x: bounds.midX, y: bounds.midY)
                    demo.transform = CGAffineTransform(scaleX: scale, y: scale)
                }
            }
            if bodyHeight(width: rounded.width) != previousBodyHeight {
                geometryDidChange?()
            }
            return
        }

        let design = legacyDesignSize()
        let fit = FirstRunDemoFit.fittedRect(
            availableWidth: publication.size.width, availableHeight: publication.size.height,
            designWidth: design.width, designHeight: design.height
        )
        demo.transform = .identity
        demo.bounds = CGRect(origin: .zero, size: design)
        demo.center = CGPoint(
            x: fit.x + fit.width / 2,
            y: fit.y + fit.height / 2
        )
        let ratio = CGFloat(fit.width / design.width)
        demo.transform = CGAffineTransform(scaleX: ratio, y: ratio)
        scroll.contentSize = bounds.size
    }

    /// The 520 pt-wide legacy design, grown to the demo's measured content height so
    /// taller compositions scale down whole instead of clipping before the transform.
    private func legacyDesignSize() -> CGSize {
        let saved = demo.transform
        demo.transform = .identity
        defer { demo.transform = saved }
        let target = CGSize(width: 520, height: UIView.layoutFittingCompressedSize.height)
        // Centered compositions pin only centerY, so their direct content measures taller than the host.
        let heights = ([demo] + demo.subviews).map {
            $0.systemLayoutSizeFitting(
                target, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
            ).height
        }
        return CGSize(width: 520, height: max(300, ceil(heights.max() ?? 0)))
    }

    /// Allows the containing transition to suppress an opted-in interactive demo.
    func setInteractionAllowed(_ allowed: Bool) {
        interactionAllowed = allowed
        updateInteractivity()
    }

    /// Publishes slide activity to an opted-in demo.
    func setActive(_ active: Bool, animated: Bool) {
        (demo as? any UKFirstRunDemoHosting)?.firstRunDemoSetActive(active, animated: animated)
    }

    /// Pauses slide-owned motion without changing artwork activity or accessibility.
    func pausePlayback(_ paused: Bool) {
        (demo as? any UKFirstRunDemoHosting)?.firstRunDemoPausePlayback(paused)
    }

    /// Converts the pager's point into the mounted demo and asks whether it owns the pan.
    func claimsHorizontalPan(at point: CGPoint) -> Bool {
        guard isInteractive, let hosting = demo as? any UKFirstRunDemoHosting else { return false }
        let local = convert(point, to: demo)
        return hosting.firstRunDemoClaimsHorizontalPan(at: local)
    }

    private func updateInteractivity() {
        demo.isUserInteractionEnabled = interactionAllowed && isInteractive
        demo.isAccessibilityElement = false
        demo.accessibilityElementsHidden = !isInteractive
        accessibilityElementsHidden = !isInteractive
    }

}
#endif
