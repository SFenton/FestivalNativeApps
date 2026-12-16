#if os(iOS)
import FestivalCore
import UIKit

// MARK: - Native viewport edges

/// Styles a native bar edge without observing scroll position or masking the list.
@MainActor
final class UKScrollEdge {
    private weak var scrollView: UIScrollView?
    private var interactions: [UIInteraction] = []
    private var contrastRegistration: UITraitChangeRegistration?
    private var settingsObserver: UKAccessibilityObserver?
    private let passiveDragRate: AnyObject?
    private let isTopEdge: Bool
    private var isHidden = false

    /// Binds a navigation edge to the scroll view.
    init?(scrollView: UIScrollView) {
        guard #available(iOS 26.0, *) else { return nil }
        self.scrollView = scrollView
        isTopEdge = true
        passiveDragRate = UKNativeDragRate.acquire(scrollView)
        update()
        settingsObserver = UKAccessibilityObserver { [weak self] in self?.update() }
        contrastRegistration = scrollView.registerForTraitChanges([UITraitAccessibilityContrast.self]) {
            [weak self] (_: UIScrollView, _: UITraitCollection) in self?.update()
        }
    }

    /// Binds the navigation edge, or a custom bar overlapping the bottom of the scroll view.
    /// - Parameters:
    ///   - scrollView: The actual scrolling content beneath the bar.
    ///   - bottomOverlays: Containers of floating bottom controls. Omit for a navigation edge.
    init?(scrollView: UIScrollView, bottomOverlays: UIView...) {
        guard #available(iOS 26.0, *) else { return nil }
        self.scrollView = scrollView
        isTopEdge = bottomOverlays.isEmpty
        passiveDragRate = UKNativeDragRate.acquire(scrollView)
        for overlay in bottomOverlays {
            let interaction = UIScrollEdgeElementContainerInteraction()
            interaction.scrollView = scrollView
            interaction.edge = .bottom
            overlay.addInteraction(interaction)
            interactions.append(interaction)
        }
        update()
        settingsObserver = UKAccessibilityObserver { [weak self] in self?.update() }
        contrastRegistration = scrollView.registerForTraitChanges([UITraitAccessibilityContrast.self]) {
            [weak self] (_: UIScrollView, _: UITraitCollection) in self?.update()
        }
    }

    /// Binds a custom bar overlapping the top of the scroll view.
    ///
    /// - Parameters:
    ///   - scrollView: The actual scrolling content beneath the bar.
    ///   - topOverlays: Containers of floating top controls.
    init?(scrollView: UIScrollView, topOverlays: UIView...) {
        guard #available(iOS 26.0, *) else { return nil }
        self.scrollView = scrollView
        isTopEdge = true
        passiveDragRate = UKNativeDragRate.acquire(scrollView)
        for overlay in topOverlays {
            let interaction = UIScrollEdgeElementContainerInteraction()
            interaction.scrollView = scrollView
            interaction.edge = .top
            overlay.addInteraction(interaction)
            interactions.append(interaction)
        }
        update()
        settingsObserver = UKAccessibilityObserver { [weak self] in self?.update() }
        contrastRegistration = scrollView.registerForTraitChanges([UITraitAccessibilityContrast.self]) {
            [weak self] (_: UIScrollView, _: UITraitCollection) in self?.update()
        }
    }

    isolated deinit {
        if let contrastRegistration { scrollView?.unregisterForTraitChanges(contrastRegistration) }
        for interaction in interactions { interaction.view?.removeInteraction(interaction) }
    }

    #if DEBUG
    var debugPassiveDragRateOwner: ObjectIdentifier? {
        passiveDragRate.map(ObjectIdentifier.init)
    }

    var debugIsHidden: Bool { isHidden }
    #endif

    /// Shows or hides the native edge without changing its soft or hard accessibility style.
    ///
    /// - Parameter hidden: Whether the effect should be absent.
    func setHidden(_ hidden: Bool) {
        guard hidden != isHidden else { return }
        isHidden = hidden
        update()
    }

    private func update() {
        guard #available(iOS 26.0, *), let scrollView else { return }
        let effect = isTopEdge ? scrollView.topEdgeEffect : scrollView.bottomEdgeEffect
        let style: UIScrollEdgeEffect.Style = UKAccessibility.hardEdge(scrollView.traitCollection) ? .hard : .soft
        if effect.style != style { effect.style = style }
        if effect.isHidden != isHidden { effect.isHidden = isHidden }
    }
}

// MARK: - Gradient mask

/// A vertical alpha mask on a view's layer, built from stops in points. Mask the
/// scroll view's non-scrolling container (a mask on a `UIScrollView` itself moves with
/// its content offset). Keep it alive as long as the fade should apply.
@MainActor
final class UKEdgeFadeMask {
    /// One stop: a y offset in the masked view and the alpha there (0 hides, 1 shows).
    typealias Stop = (y: CGFloat, alpha: CGFloat)

    private var gradient: CAGradientLayer?
    private(set) weak var view: UIView?
    private var stops: [Stop] = []
    #if DEBUG
    private(set) var debugLayerWriteCount = 0
    #endif

    /// Masks `view`.
    ///
    /// - Parameter view: The container whose content fades.
    init(view: UIView) {
        self.view = view
    }

    /// Removes the mask.
    func remove() {
        guard let gradient, view?.layer.mask === gradient else { return }
        view?.layer.mask = nil
        #if DEBUG
        debugLayerWriteCount += 1
        #endif
    }

    /// Resizes the mask to the view; call from `layoutSubviews` / `viewDidLayoutSubviews`.
    func layout() {
        guard let view, let gradient, view.layer.mask === gradient,
              gradient.frame != view.bounds else { return }
        write(stops: stops, to: gradient, frame: view.bounds)
    }

    /// Sets the stops, ascending in y.
    ///
    /// - Parameter stops: Alpha stops; the last one extends to the bottom edge.
    func apply(stops: [Stop]) {
        guard let view else { return }
        let gradient = gradient ?? makeGradient()
        guard view.layer.mask !== gradient || gradient.frame != view.bounds || !sameStops(self.stops, stops) else {
            return
        }
        self.stops = stops
        write(stops: stops, to: gradient, frame: view.bounds, attaching: view.layer.mask !== gradient)
    }

    private func makeGradient() -> CAGradientLayer {
        if let gradient { return gradient }
        let made = CAGradientLayer()
        made.startPoint = CGPoint(x: 0.5, y: 0)
        made.endPoint = CGPoint(x: 0.5, y: 1)
        gradient = made
        return made
    }

    private func write(
        stops: [Stop], to gradient: CAGradientLayer, frame: CGRect, attaching: Bool = false
    ) {
        let height = max(frame.height, 1)
        var previous: CGFloat = 0
        var locations: [NSNumber] = []
        var colors: [CGColor] = []
        for stop in stops {
            let location = min(max(stop.y / height, previous), 1)
            previous = location
            locations.append(NSNumber(value: Double(location)))
            colors.append(UIColor.black.withAlphaComponent(min(max(stop.alpha, 0), 1)).cgColor)
        }
        if previous < 1, let last = stops.last {
            locations.append(1)
            colors.append(UIColor.black.withAlphaComponent(min(max(last.alpha, 0), 1)).cgColor)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = frame
        gradient.locations = locations
        gradient.colors = colors
        if attaching, let view { view.layer.mask = gradient }
        CATransaction.commit()
        #if DEBUG
        debugLayerWriteCount += 1
        #endif
    }

    private func sameStops(_ lhs: [Stop], _ rhs: [Stop]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy { $0.y == $1.y && $0.alpha == $1.alpha }
    }
}

// MARK: - Pinned header fade

/// Rows scrolling under a pinned section title or large-title bar fade in below its
/// bottom edge (``PinnedHeaderFadeMask``): clear above `edge`, a linear ramp as deep as
/// the scroll offset (up to ``PinnedHeaderEdgeFade/height``) below it, opaque after.
/// Per-row consumers are driven by ``UKPinnedRowFade``; never drive a container mask from
/// scroll offset (scroll-edge, 2026-11-25).
@MainActor
final class UKPinnedHeaderEdgeFade {
    private let mask: UKEdgeFadeMask

    /// Attaches the fade.
    ///
    /// - Parameter maskedView: The non-scrolling container that holds the list.
    init(maskedView: UIView) {
        mask = UKEdgeFadeMask(view: maskedView)
    }

    /// Recomputes the mask after layout.
    func layout() { mask.layout() }

    /// Updates the fade.
    ///
    /// - Parameters:
    ///   - edge: The pinned header's bottom edge in the masked view's coordinates; nil
    ///     draws everything.
    ///   - scrollOffset: Distance scrolled from the resting top (offset plus top inset).
    func update(edge: CGFloat?, scrollOffset: CGFloat) {
        guard let view = mask.view, let edge else {
            mask.remove()
            return
        }
        let fade = PinnedHeaderEdgeFade.height(hardEdge: UKAccessibility.hardEdge(view.traitCollection))
        let depth = PinnedHeaderEdgeFade.depth(scrollOffset: scrollOffset, fade: fade)
        mask.apply(stops: [
            (0, 0), (edge, PinnedHeaderEdgeFade.opacity(at: 0)), (edge + depth, PinnedHeaderEdgeFade.opacity(at: 1)),
        ])
    }

    /// Applies the pinned ramp to a single row, including its separator.
    func updateRow(top: CGFloat, edge: CGFloat?, depth: CGFloat) {
        guard let view = mask.view, let edge else {
            mask.remove()
            return
        }
        guard let cut = PinnedHeaderEdgeFade.cut(rowTop: top, edge: edge, depth: depth) else {
            mask.remove()
            return
        }
        let height = view.bounds.height
        guard cut < height else {
            mask.apply(stops: [(0, 0)])
            return
        }
        let end = min(cut + depth, height)
        let startAlpha = cut < 0 ? PinnedHeaderEdgeFade.opacity(at: -cut / depth) : 0
        let endAlpha = depth > 0 ? PinnedHeaderEdgeFade.opacity(at: (end - cut) / depth) : 1
        var stops: [UKEdgeFadeMask.Stop] = [(0, startAlpha)]
        if cut > 0 { stops.append((cut, 0)) }
        stops.append((end, endAlpha))
        mask.apply(stops: stops)
    }

    /// Resolves settings for isolated callers; scrolling consumers pass one `depth` per pass.
    func updateRow(top: CGFloat, edge: CGFloat?, scrollOffset: CGFloat) {
        guard let view = mask.view, let edge else {
            mask.remove()
            return
        }
        let fade = PinnedHeaderEdgeFade.height(hardEdge: UKAccessibility.hardEdge(view.traitCollection))
        updateRow(
            top: top, edge: edge,
            depth: PinnedHeaderEdgeFade.depth(scrollOffset: scrollOffset, fade: fade)
        )
    }

    /// Places a decorative system separator inside the content that receives the row mask.
    static func addSeparator(to content: UIView, leading: NSLayoutXAxisAnchor, trailing: NSLayoutXAxisAnchor) {
        let separator = UIView()
        separator.backgroundColor = .separator
        separator.isUserInteractionEnabled = false
        separator.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(separator)
        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: leading),
            separator.trailingAnchor.constraint(equalTo: trailing),
            separator.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: PinnedHeaderEdgeFade.separatorThickness),
        ])
    }

    /// Removes the fade.
    func remove() { mask.remove() }

    #if DEBUG
    /// Core Animation batches issued by this fade in a Debug build.
    var debugLayerWriteCount: Int { mask.debugLayerWriteCount }
    #endif
}
#endif
