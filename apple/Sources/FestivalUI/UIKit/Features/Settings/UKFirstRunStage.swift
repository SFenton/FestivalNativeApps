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
    public let fit: Fit
    public let interactive: Bool

    /// Creates first-run demo metrics.
    public init(
        minimumHeight: CGFloat = 180, preferredHeight: CGFloat = 300,
        fit: Fit = .reflow, interactive: Bool = false
    ) {
        self.minimumHeight = max(0, minimumHeight)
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
    /// Applies a pixel-rounded stage. Repeated calls with the same stage are harmless.
    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage)
}

/// Measured stage host that publishes a stable stage and fits legacy decorative
/// demos without clipping. Interactive demos are never transformed.
@MainActor
final class UKFirstRunDemoSlot: UIView {
    private let demo: UIView
    private var lastPublication: FirstRunStage?
    private var interactionAllowed = true
    private let fallbackMetrics = FirstRunDemoMetrics(
        fit: .uniform(design: CGSize(width: 520, height: 300), minScale: 0)
    )

    /// Current demo metrics for layout budgeting.
    var metrics: FirstRunDemoMetrics {
        guard let hosting = demo as? any UKFirstRunDemoHosting else { return fallbackMetrics }
        return type(of: hosting).firstRunDemoMetrics(for: traitCollection)
    }

    /// Whether the contained demo exposes native interactions and accessibility.
    var isInteractive: Bool { metrics.interactive }

    /// Creates a stage around one active slide demo.
    init(demo: UIView) {
        self.demo = demo
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        clipsToBounds = true
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        accessibilityIdentifier = "fst.first-run.stage"
        addSubview(demo)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: UKFirstRunDemoSlot, _) in self.updateInteractivity()
        }
        updateInteractivity()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Publishes a new stage after its pixel-rounded size changes.
    func apply(_ stage: FirstRunStage) {
        let scale = UIScreen.main.scale
        let rounded = CGSize(
            width: round(stage.size.width * scale) / scale,
            height: round(stage.size.height * scale) / scale
        )
        let publication = FirstRunStage(
            size: rounded, isSplit: stage.isSplit, reduceMotion: stage.reduceMotion
        )
        guard publication.size.width > 0, publication.size.height > 0,
              publication != lastPublication
        else { return }
        lastPublication = publication
        updateInteractivity()

        if let hosting = demo as? any UKFirstRunDemoHosting {
            let metrics = self.metrics
            demo.transform = .identity
            demo.frame = bounds
            hosting.firstRunDemoAvailableSizeDidChange(publication)
            if !metrics.interactive,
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

    private func updateInteractivity() {
        demo.isUserInteractionEnabled = interactionAllowed && isInteractive
        demo.isAccessibilityElement = false
        demo.accessibilityElementsHidden = !isInteractive
        accessibilityElementsHidden = !isInteractive
    }

}
#endif
