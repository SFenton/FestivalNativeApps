#if os(iOS)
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
        guard context.tracking,
              context.gestureState == .began || context.gestureState == .changed else {
            return nil
        }
        return eligibleRange(context)
    }

    /// Returns whether the release grace has all of its shared policy inputs.
    static func releaseGraceEligible(_ context: Context) -> Bool {
        eligibleRange(context) != nil
    }

    /// Prefer the same display maximum while an observed release grace is active.
    static func preferredReleaseGraceRange(
        _ context: Context,
        active: Bool
    ) -> CAFrameRateRange? {
        guard active else { return nil }
        return eligibleRange(context)
    }

    private static func eligibleRange(_ context: Context) -> CAFrameRateRange? {
        guard context.attached, context.visible, context.sceneActive,
              context.physicalDevice, context.maximumFramesPerSecond >= 120,
              !context.lowPower, context.thermalState == .nominal, !context.reduceMotion else {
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
    private var releaseGraceTimer: DispatchWorkItem?
    private var releaseGrace = UKPassiveNativeDragRateReleaseGrace()
    private var armed = false
    private var observedDrag: UKObservedPageDrag?
    private var observedCoast: UKObservedPageCoast?
    private var awaitingNativeCoast = false
    private var releaseEvidence: (velocity: Int32, rate: Int32)?
    private var releaseWillDecelerate: Bool?
    private var awaitingReleaseDecision = false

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
                        self.cancelReleaseGrace(for: .newContact)
                        self.awaitingReleaseDecision = false
                        self.releaseWillDecelerate = nil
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
                        self.awaitingReleaseDecision = true
                        if list.isDecelerating || self.releaseWillDecelerate == true {
                            self.beginReleaseGrace(willDecelerate: true)
                            return
                        }
                        if let willDecelerate = self.releaseWillDecelerate {
                            self.beginReleaseGrace(willDecelerate: willDecelerate)
                            return
                        }
                        return
                    case .cancelled, .failed:
                        self.cancelReleaseGrace(for: .decelerationEnded)
                        self.awaitingReleaseDecision = false
                        self.releaseWillDecelerate = nil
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
                    if scroll.panGestureRecognizer.state == .ended {
                        self.beginReleaseGrace(willDecelerate: true)
                    }
                    self.beginObservedCoastIfEligible(on: scroll)
                } else if change.newValue == false, change.oldValue != false {
                    self.cancelReleaseGrace(for: .decelerationEnded)
                    self.finishObservedCoast(on: scroll, completed: true)
                    self.awaitingNativeCoast = false
                    self.refresh()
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
        releaseGraceTimer?.cancel()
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
        awaitingReleaseDecision = false
        releaseWillDecelerate = nil
        awaitingNativeCoast = releaseEvidence != nil
        beginObservedCoastIfEligible(on: scrollView)
        #if FST_PERF_TOUCH_DRIVER
        DispatchQueue.main.async { [weak self, weak scrollView] in
            guard let self, let scrollView else { return }
            self.beginObservedCoastIfEligible(on: scrollView)
        }
        #endif
    }

    fileprivate func willBeginDecelerating(_ scrollView: UIScrollView) {
        beginObservedCoastIfEligible(on: scrollView)
    }

    /// Starts or rejects the release grace from UIKit's deceleration decision.
    func didEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) {
        releaseWillDecelerate = willDecelerate
        beginReleaseGrace(willDecelerate: willDecelerate)
    }

    /// Ends the release grace as soon as UIKit completes its native coast.
    func didEndDecelerating(_ scrollView: UIScrollView) {
        finishObservedCoast(on: scrollView, completed: true)
        awaitingNativeCoast = false
        awaitingReleaseDecision = false
        cancelReleaseGrace(for: .decelerationEnded)
        refresh()
    }

    fileprivate func finishPerfCoast(on scrollView: UIScrollView) {
        finishObservedCoast(on: scrollView, completed: true)
        awaitingNativeCoast = false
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
            cancelReleaseGrace(for: .policy(allowsRelease: false))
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
        let releaseGraceEligible = UKPassiveNativeDragRatePolicy.releaseGraceEligible(context)
        awaitingReleaseDecision = awaitingReleaseDecision && releaseGraceEligible
        let graceActive = releaseGrace.transition(
            .policy(allowsRelease: releaseGraceEligible),
            at: CACurrentMediaTime()
        )
        if graceActive {
            scheduleReleaseGraceExpiry()
        } else {
            releaseGraceTimer?.cancel()
            releaseGraceTimer = nil
        }
        let range = UKPassiveNativeDragRatePolicy.preferredRange(context)
            ?? UKPassiveNativeDragRatePolicy.preferredReleaseGraceRange(
                context,
                active: graceActive
            ) ?? UKPassiveNativeDragRatePolicy.preferredReleaseGraceRange(
                context,
                active: awaitingReleaseDecision
            )
        if let range {
            arm(scrollView: scrollView, range: range)
        } else {
            disarm()
        }
    }

    private func beginReleaseGrace(willDecelerate: Bool) {
        awaitingReleaseDecision = false
        releaseGrace.transition(.release(willDecelerate: willDecelerate), at: CACurrentMediaTime())
        if !willDecelerate {
            releaseGraceTimer?.cancel()
            releaseGraceTimer = nil
        }
        refresh()
    }

    private func cancelReleaseGrace(for event: UKPassiveNativeDragRateReleaseGrace.Event) {
        awaitingReleaseDecision = false
        releaseGrace.transition(event, at: CACurrentMediaTime())
        releaseGraceTimer?.cancel()
        releaseGraceTimer = nil
    }

    private func scheduleReleaseGraceExpiry() {
        guard releaseGraceTimer == nil,
              let remaining = releaseGrace.remaining(at: CACurrentMediaTime()) else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.releaseGraceTimer = nil
                self.refresh()
            }
        }
        releaseGraceTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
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

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        observer?.didEndDragging(scrollView, willDecelerate: decelerate)
        (original as? any UIScrollViewDelegate)?.scrollViewDidEndDragging?(
            scrollView,
            willDecelerate: decelerate
        )
    }

    func scrollViewWillBeginDecelerating(_ scrollView: UIScrollView) {
        observer?.willBeginDecelerating(scrollView)
        (original as? any UIScrollViewDelegate)?.scrollViewWillBeginDecelerating?(scrollView)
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

// MARK: - Native viewport rate binding

/// Binds the same passive preference to a page or pane with no visual edge. Rebinding releases its previous scroller.
@MainActor
enum UKNativeDragRate {
    private static var bindingKey: UInt8 = 0

    static func bind(_ scrollView: UIScrollView?, to owner: NSObject) {
        guard #available(iOS 26.0, *) else { return }
        objc_setAssociatedObject(owner, &bindingKey, scrollView.map { acquire($0) },
                                 .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    @available(iOS 26.0, *)
    static func acquire(_ scrollView: UIScrollView) -> AnyObject {
        UKPassiveNativeDragRatePreference.acquire(scrollView: scrollView)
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
#endif
