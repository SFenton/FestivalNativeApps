#if os(iOS)
import FestivalCore
import UIKit

// MARK: - Passive native-drag rate

@MainActor
enum UKPassiveNativeDragRatePolicy {
    struct Context {
        let physicalDevice: Bool
        let maximumFramesPerSecond: Int
        let gestureState: UIGestureRecognizer.State
        let tracking: Bool
        let attached: Bool
        let visible: Bool
        let sceneActive: Bool
        let lowPower: Bool
        let thermalState: ProcessInfo.ThermalState
        let reduceMotion: Bool
    }

    /// Prefer the display maximum only for visible, unconstrained, direct manipulation.
    static func preferredRange(_ context: Context) -> CAFrameRateRange? {
        guard context.attached, context.visible, context.sceneActive,
              context.physicalDevice, context.maximumFramesPerSecond >= 120,
              !context.lowPower, context.thermalState == .nominal, !context.reduceMotion,
              context.tracking,
              context.gestureState == .began || context.gestureState == .changed else {
            return nil
        }
        let maximum = Float(context.maximumFramesPerSecond)
        return CAFrameRateRange(minimum: 60, maximum: maximum, preferred: maximum)
    }
}

/// A passive, view-bound hint for UIKit's own scrolling. No update actions or additional frames are generated.
@MainActor
@available(iOS 26.0, *)
private final class UKPassiveNativeDragRatePreference {
    private static let owners = NSMapTable<UIScrollView, UKPassiveNativeDragRatePreference>
        .weakToWeakObjects()

    private weak var scrollView: UIScrollView?
    private var delegateProxy: UKObservedScrollDelegateProxy?
    private var delegateObservation: NSKeyValueObservation?
    private var updateLink: UIUpdateLink?
    private var panObservation: NSKeyValueObservation?
    private var decelerationObservation: NSKeyValueObservation?
    private var hierarchyObservations: [NSKeyValueObservation] = []
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var accessibilityObserver: UKAccessibilityObserver?
    private var armed = false
    private var observedDrag: UKObservedPageDrag?
    private var observedCoast: UKObservedPageCoast?
    private var awaitingNativeCoast = false
    private var releaseEvidence: (velocity: Int32, rate: Int32)?

    /// Share the preference when the same viewport owns both a top and a bottom edge.
    static func acquire(scrollView: UIScrollView) -> UKPassiveNativeDragRatePreference {
        if let existing = owners.object(forKey: scrollView) { return existing }
        let owner = UKPassiveNativeDragRatePreference(scrollView: scrollView)
        owners.setObject(owner, forKey: scrollView)
        return owner
    }

    #if FST_PERF_TOUCH_DRIVER
    fileprivate static func finishPerfCoast(on scrollView: UIScrollView) {
        owners.object(forKey: scrollView)?.finishPerfCoast(on: scrollView)
    }
    #endif

    private init(scrollView: UIScrollView) {
        self.scrollView = scrollView
        installDelegateProxy(on: scrollView)
        delegateObservation = scrollView.observe(\.delegate, options: [.new]) {
            [weak self] scroll, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.installDelegateProxy(on: scroll)
            }
        }
        observeHierarchy()
        panObservation = scrollView.panGestureRecognizer.observe(\.state, options: [.new]) { [weak self] pan, _ in
            MainActor.assumeIsolated {
                guard let self, !(self.armed && pan.state == .changed) else { return }
                if let list = self.scrollView {
                    switch pan.state {
                    case .began:
                        #if FST_PERF_TOUCH_DRIVER
                        self.finishObservedCoast(on: list, completed: true)
                        #else
                        self.finishObservedCoast(on: list, completed: false)
                        #endif
                        self.awaitingNativeCoast = false
                        self.releaseEvidence = nil
                        self.observedDrag = UKObservedPageDrag.begin(scrollView: list)
                    case .ended:
                        self.awaitingNativeCoast = true
                        self.beginObservedCoastIfEligible(on: list)
                    case .cancelled, .failed:
                        self.observedDrag?.finish(scrollView: list, completed: false)
                        self.observedDrag = nil
                        self.awaitingNativeCoast = false
                        self.releaseEvidence = nil
                        self.finishObservedCoast(on: list, completed: false)
                    default: break
                    }
                }
                self.refresh()
            }
        }
        decelerationObservation = scrollView.observe(\.isDecelerating, options: [.old, .new]) {
            [weak self] scroll, change in
            MainActor.assumeIsolated {
                guard let self else { return }
                if change.newValue == true, change.oldValue != true {
                    self.beginObservedCoastIfEligible(on: scroll)
                } else if change.newValue == false, change.oldValue != false {
                    self.finishObservedCoast(on: scroll, completed: true)
                    self.awaitingNativeCoast = false
                }
            }
        }
        let names: [Notification.Name] = [
            UIScene.didActivateNotification,
            UIScene.willDeactivateNotification,
            UIScene.didEnterBackgroundNotification,
            UIWindow.didBecomeVisibleNotification,
            UIWindow.didBecomeHiddenNotification,
            .NSProcessInfoPowerStateDidChange,
            Notification.Name("NSProcessInfoThermalStateDidChangeNotification"),
        ]
        lifecycleObservers = names.map { name in
            NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in self?.refresh() }
        refresh()
    }

    isolated deinit {
        lifecycleObservers.forEach(NotificationCenter.default.removeObserver)
        observedCoast?.finish(scrollView: nil, completed: false)
        delegateObservation?.invalidate()
        if scrollView?.delegate === delegateProxy {
            scrollView?.delegate = delegateProxy?.originalDelegate
        }
        disarm()
    }

    /// Capture release metadata from UIKit before preserving the original delegate's behavior.
    func willEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        observedDrag?.finish(scrollView: scrollView, completed: true)
        observedDrag = nil
        releaseEvidence = UKObservedPageCoast.releaseEvidence(
            velocityPointsPerMillisecond: velocity,
            decelerationRate: scrollView.decelerationRate
        )
        awaitingNativeCoast = releaseEvidence != nil
        beginObservedCoastIfEligible(on: scrollView)
        #if FST_PERF_TOUCH_DRIVER
        DispatchQueue.main.async { [weak self, weak scrollView] in
            guard let self, let scrollView else { return }
            self.beginObservedCoastIfEligible(on: scrollView)
        }
        #endif
    }

    private func beginObservedCoastIfEligible(on scrollView: UIScrollView) {
        guard awaitingNativeCoast, scrollView.isDecelerating, let releaseEvidence else { return }
        awaitingNativeCoast = false
        guard observedCoast == nil else { return }
        observedCoast = UKObservedPageCoast.begin(
            scrollView: scrollView,
            releaseVelocityPointsPerSecond: releaseEvidence.velocity,
            decelerationRatePerMillion: releaseEvidence.rate
        )
    }

    private func finishObservedCoast(on scrollView: UIScrollView, completed: Bool) {
        observedCoast?.finish(scrollView: scrollView, completed: completed)
        observedCoast = nil
        releaseEvidence = nil
    }

    fileprivate func willBeginDecelerating(_ scrollView: UIScrollView) {
        beginObservedCoastIfEligible(on: scrollView)
    }

    fileprivate func didEndDecelerating(_ scrollView: UIScrollView) {
        finishObservedCoast(on: scrollView, completed: true)
        awaitingNativeCoast = false
    }

    fileprivate func didScroll(_ scrollView: UIScrollView) {
        observedCoast?.observe(scrollView: scrollView)
    }

    fileprivate func finishPerfCoast(on scrollView: UIScrollView) {
        finishObservedCoast(on: scrollView, completed: true)
        awaitingNativeCoast = false
    }

    private func installDelegateProxy(on scrollView: UIScrollView) {
        if scrollView.delegate === delegateProxy { return }
        let proxy = UKObservedScrollDelegateProxy(
            original: scrollView.delegate,
            observer: self
        )
        delegateProxy = proxy
        scrollView.delegate = proxy
    }

    private func observeHierarchy() {
        hierarchyObservations.removeAll()
        var next: [NSKeyValueObservation] = []
        var candidate: UIView? = scrollView
        while let view = candidate {
            next.append(view.observe(\.isHidden, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
            next.append(view.observe(\.superview, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    self?.observeHierarchy()
                    self?.refresh()
                }
            })
            candidate = view.superview
        }
        hierarchyObservations = next
    }

    private func refresh() {
        guard let scrollView else {
            disarm()
            return
        }
        let pan = scrollView.panGestureRecognizer
        guard pan.state == .began || pan.state == .changed else {
            disarm()
            return
        }
        let context = UKPassiveNativeDragRatePolicy.Context(
            physicalDevice: {
                #if targetEnvironment(simulator)
                false
                #else
                true
                #endif
            }(),
            maximumFramesPerSecond: scrollView.window?.screen.maximumFramesPerSecond ?? 0,
            gestureState: scrollView.panGestureRecognizer.state,
            tracking: scrollView.isTracking,
            attached: scrollView.window != nil,
            visible: hierarchyVisible(scrollView),
            sceneActive: scrollView.window?.windowScene?.activationState == .foregroundActive,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: ProcessInfo.processInfo.thermalState,
            reduceMotion: UKAccessibility.reduceMotion
        )
        if let range = UKPassiveNativeDragRatePolicy.preferredRange(context) {
            arm(scrollView: scrollView, range: range)
        } else {
            disarm()
        }
    }

    private func hierarchyVisible(_ scrollView: UIScrollView) -> Bool {
        var candidate: UIView? = scrollView
        while let view = candidate {
            if view.isHidden || view.alpha <= 0 || view.bounds.isEmpty { return false }
            candidate = view.superview
        }
        return scrollView.window?.isHidden == false
    }

    private func arm(scrollView: UIScrollView, range: CAFrameRateRange) {
        guard !armed else { return }
        let link = updateLink ?? UIUpdateLink(view: scrollView)
        updateLink = link
        // Keep requiresContinuousUpdates at its passive default. iOS 27 traps on the setter without a phase action.
        link.preferredFrameRateRange = range
        armed = true
        link.isEnabled = true
    }

    private func disarm() {
        guard armed, let updateLink else { return }
        armed = false
        updateLink.isEnabled = false
        updateLink.preferredFrameRateRange = .default
    }
}

/// Transparently forwards UIScrollView/UICollectionView delegate calls around the release witness.
@MainActor
@available(iOS 26.0, *)
private final class UKObservedScrollDelegateProxy: NSObject, UIScrollViewDelegate {
    nonisolated(unsafe) private weak var original: NSObject?
    private weak var observer: UKPassiveNativeDragRatePreference?

    var originalDelegate: (any UIScrollViewDelegate)? {
        original as? any UIScrollViewDelegate
    }

    init(original: (any UIScrollViewDelegate)?, observer: UKPassiveNativeDragRatePreference) {
        self.original = original as? NSObject
        self.observer = observer
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        observer?.willEndDragging(
            scrollView,
            withVelocity: velocity,
            targetContentOffset: targetContentOffset
        )
        (original as? any UIScrollViewDelegate)?.scrollViewWillEndDragging?(
            scrollView,
            withVelocity: velocity,
            targetContentOffset: targetContentOffset
        )
    }

    func scrollViewWillBeginDecelerating(_ scrollView: UIScrollView) {
        observer?.willBeginDecelerating(scrollView)
        (original as? any UIScrollViewDelegate)?.scrollViewWillBeginDecelerating?(scrollView)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        observer?.didScroll(scrollView)
        (original as? any UIScrollViewDelegate)?.scrollViewDidScroll?(scrollView)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        observer?.didEndDecelerating(scrollView)
        (original as? any UIScrollViewDelegate)?.scrollViewDidEndDecelerating?(scrollView)
    }

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || original?.responds(to: aSelector) == true
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        original
    }
}

// MARK: - Native viewport edges

/// Binds the same passive preference to a page or pane with no visual edge. Rebinding releases its previous scroller.
@MainActor
enum UKNativeDragRate {
    private static var bindingKey: UInt8 = 0

    static func bind(_ scrollView: UIScrollView?, to owner: NSObject) {
        guard #available(iOS 26.0, *) else { return }
        objc_setAssociatedObject(owner, &bindingKey, scrollView.map { UKPassiveNativeDragRatePreference.acquire(scrollView: $0) },
                                 .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    #if FST_PERF_TOUCH_DRIVER
    @available(iOS 26.0, *)
    static func finishPerfCoast(on scrollView: UIScrollView) {
        UKPassiveNativeDragRatePreference.finishPerfCoast(on: scrollView)
    }
    #endif

    #if DEBUG
    static func boundOwner(on owner: NSObject) -> AnyObject? {
        objc_getAssociatedObject(owner, &bindingKey) as AnyObject?
    }
    #endif
}

/// Styles a native bar edge without observing scroll position or masking the list.
@MainActor
final class UKScrollEdge {
    private weak var scrollView: UIScrollView?
    private var interactions: [UIInteraction] = []
    private var contrastRegistration: UITraitChangeRegistration?
    private var settingsObserver: UKAccessibilityObserver?
    private let passiveDragRate: AnyObject?

    /// Binds the navigation edge, or a custom bar overlapping the bottom of the scroll view.
    /// - Parameters:
    ///   - scrollView: The actual scrolling content beneath the bar.
    ///   - bottomOverlays: Containers of floating bottom controls. Omit for a navigation edge.
    init?(scrollView: UIScrollView, bottomOverlays: UIView...) {
        guard #available(iOS 26.0, *) else { return nil }
        self.scrollView = scrollView
        passiveDragRate = UKPassiveNativeDragRatePreference.acquire(scrollView: scrollView)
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

    isolated deinit {
        if let contrastRegistration { scrollView?.unregisterForTraitChanges(contrastRegistration) }
        for interaction in interactions { interaction.view?.removeInteraction(interaction) }
    }

    #if DEBUG
    var debugPassiveDragRateOwner: ObjectIdentifier? {
        passiveDragRate.map(ObjectIdentifier.init)
    }
    #endif

    private func update() {
        guard #available(iOS 26.0, *), let scrollView else { return }
        let effect = interactions.isEmpty ? scrollView.topEdgeEffect : scrollView.bottomEdgeEffect
        let style: UIScrollEdgeEffect.Style = UKAccessibility.hardEdge(scrollView.traitCollection) ? .hard : .soft
        if effect.style != style { effect.style = style }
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
