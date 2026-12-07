#if os(iOS)
import UIKit
#if FST_PERF_TOUCH_DRIVER
import OSLog
#endif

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

    /// Returns whether a released coast has all of its shared policy inputs.
    static func releaseEligible(_ context: Context) -> Bool {
        releaseDisarmReason(context) == nil
    }

    /// Resolves the shared eligibility reason for an active release preference.
    ///
    /// - Parameter context: Current platform, visibility and accessibility inputs.
    /// - Returns: The disarm reason, or `nil` while release remains eligible.
    static func releaseDisarmReason(
        _ context: Context
    ) -> UKNativeDragRateFastCoastDisarmReason? {
        guard context.attached,
              context.visible,
              context.sceneActive,
              context.physicalDevice,
              context.maximumFramesPerSecond >= 120 else {
            return .visibilityOrLifecycle
        }
        guard !context.lowPower,
              context.thermalState == .nominal,
              !context.reduceMotion else {
            return .powerThermalOrReduceMotion
        }
        return nil
    }

    /// Prefer the same display maximum while an observed fast coast is active.
    static func preferredReleaseRange(
        _ context: Context,
        active: Bool
    ) -> CAFrameRateRange? {
        guard active else { return nil }
        return eligibleRange(context)
    }

    private static func eligibleRange(_ context: Context) -> CAFrameRateRange? {
        guard releaseDisarmReason(context) == nil else { return nil }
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
    private var fastCoastExpiryTimer: DispatchWorkItem?
    private var fastCoastStartedAt: TimeInterval?
    private var fastCoastReleaseSpeed: Double?
    private var fastCoastLastOffset: CGFloat?
    private var fastCoastLastTime: TimeInterval?
    private var fastCoastSpeed1: Double = 0
    private var fastCoastSpeed2: Double = 0
    private var fastCoastSpeed3: Double = 0
    private var fastCoastSampleCount: UInt8 = 0
    private var fastCoastTrackingReleased = false
    #if FST_PERF_TOUCH_DRIVER
    private static let holdLog = OSLog(
        subsystem: "com.sfenton.fst.page-scroll",
        category: .dynamicTracing
    )
    private var fastCoastHoldSignpostID: OSSignpostID?
    private var fastCoastHoldStartedAt: TimeInterval?
    private var perfHasSettled = true
    #endif
    private var armed = false
    private var observedDrag: UKObservedPageDrag?
    private var observedCoast: UKObservedPageCoast?
    private var awaitingNativeCoast = false
    private var releaseEvidence: (velocity: Int32, rate: Int32)?
    private var pendingReleaseStartedAt: TimeInterval?
    private var pendingReleaseSpeed: Double?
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

    fileprivate static func hasPerfSettled(on scrollView: UIScrollView) -> Bool {
        owners.object(forKey: scrollView)?.perfHasSettled ?? false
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
                        self.perfHasSettled = false
                        #endif
                        self.endFastCoast(reason: .touchDown)
                        self.awaitingReleaseDecision = false
                        self.releaseWillDecelerate = nil
                        #if FST_PERF_TOUCH_DRIVER
                        self.finishObservedCoast(on: list, completed: true)
                        #else
                        self.finishObservedCoast(on: list, completed: false)
                        #endif
                        self.awaitingNativeCoast = false
                        self.releaseEvidence = nil
                        // A release UIKit never reported must not leave an open interval in the trace.
                        self.observedDrag?.finish(scrollView: list, completed: false)
                        self.observedDrag = UKObservedPageDrag.begin(scrollView: list)
                    case .ended:
                        // UIKit normally reports willEndDragging, but compositional collection
                        // pans can end without the delegate callback. The pan end still proves
                        // contact completion; retain coast as unobserved in that case.
                        if let drag = self.observedDrag {
                            DispatchQueue.main.async { [weak self, weak list] in
                                guard let self, self.observedDrag === drag else { return }
                                drag.finish(scrollView: list, completed: true)
                                self.observedDrag = nil
                            }
                        }
                        self.awaitingNativeCoast = true
                        self.beginObservedCoastIfEligible(on: list)
                        self.awaitingReleaseDecision = true
                        if list.isDecelerating || self.releaseWillDecelerate == true {
                            self.beginFastCoast(willDecelerate: true, in: list)
                            return
                        }
                        if let willDecelerate = self.releaseWillDecelerate {
                            self.beginFastCoast(willDecelerate: willDecelerate, in: list)
                            return
                        }
                        return
                    case .cancelled, .failed:
                        #if FST_PERF_TOUCH_DRIVER
                        self.perfHasSettled = true
                        #endif
                        self.endFastCoast(reason: .decelerationEnd)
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
                    #if FST_PERF_TOUCH_DRIVER
                    self.perfHasSettled = false
                    #endif
                    if scroll.panGestureRecognizer.state == .ended {
                        self.beginFastCoast(willDecelerate: true, in: scroll)
                    }
                    self.beginObservedCoastIfEligible(on: scroll)
                } else if change.newValue == false, change.oldValue != false {
                    #if FST_PERF_TOUCH_DRIVER
                    self.perfHasSettled = true
                    #endif
                    self.endFastCoast(reason: .decelerationEnd)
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
        endFastCoast(reason: .visibilityOrLifecycle)
        observedDrag?.finish(scrollView: nil, completed: false)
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
        pendingReleaseStartedAt = CACurrentMediaTime()
        let speed = Double(velocity.y) * 1_000
        pendingReleaseSpeed = speed.isFinite ? abs(speed) : 0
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

    /// Starts or rejects the fast coast from UIKit's deceleration decision.
    func didEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) {
        #if FST_PERF_TOUCH_DRIVER
        perfHasSettled = !willDecelerate
        #endif
        releaseWillDecelerate = willDecelerate
        beginFastCoast(willDecelerate: willDecelerate, in: scrollView)
    }

    /// Ends the fast coast as soon as UIKit completes native deceleration.
    func didEndDecelerating(_ scrollView: UIScrollView) {
        #if FST_PERF_TOUCH_DRIVER
        perfHasSettled = true
        #endif
        finishObservedCoast(on: scrollView, completed: true)
        awaitingNativeCoast = false
        awaitingReleaseDecision = false
        endFastCoast(reason: .decelerationEnd)
        refresh()
    }

    fileprivate func didScroll(_ scrollView: UIScrollView) {
        observedCoast?.observe(scrollView: scrollView)
    }

    fileprivate func finishPerfCoast(on scrollView: UIScrollView) {
        #if FST_PERF_TOUCH_DRIVER
        perfHasSettled = true
        #endif
        finishObservedCoast(on: scrollView, completed: true)
        awaitingNativeCoast = false
        endFastCoast(reason: .decelerationEnd)
        refresh()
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
            endFastCoast(reason: .visibilityOrLifecycle)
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
        let releaseEligible = UKPassiveNativeDragRatePolicy.releaseEligible(context)
        awaitingReleaseDecision = awaitingReleaseDecision && releaseEligible
        if fastCoastStartedAt != nil {
            if let reason = UKPassiveNativeDragRatePolicy.releaseDisarmReason(context)
                ?? fastCoastDisarmReason(in: scrollView) {
                endFastCoast(reason: reason)
            }
        }
        let range = UKPassiveNativeDragRatePolicy.preferredRange(context)
            ?? UKPassiveNativeDragRatePolicy.preferredReleaseRange(
                context,
                active: fastCoastStartedAt != nil
            ) ?? UKPassiveNativeDragRatePolicy.preferredReleaseRange(
                context,
                active: awaitingReleaseDecision
            )
        if let range {
            arm(scrollView: scrollView, range: range)
        } else {
            disarm()
        }
    }

    private func beginFastCoast(willDecelerate: Bool, in scrollView: UIScrollView) {
        awaitingReleaseDecision = false
        guard willDecelerate, let pendingReleaseStartedAt else {
            endFastCoast(reason: .decelerationEnd)
            refresh()
            return
        }
        guard fastCoastStartedAt == nil else { return }
        fastCoastStartedAt = pendingReleaseStartedAt
        fastCoastReleaseSpeed = pendingReleaseSpeed ?? 0
        fastCoastLastOffset = scrollView.contentOffset.y
        fastCoastLastTime = pendingReleaseStartedAt
        fastCoastSpeed1 = 0
        fastCoastSpeed2 = 0
        fastCoastSpeed3 = 0
        fastCoastSampleCount = 0
        fastCoastTrackingReleased = !scrollView.isTracking
        #if FST_PERF_TOUCH_DRIVER
        beginFastCoastHoldSignpost()
        #endif
        scheduleFastCoastExpiry()
        refresh()
    }

    private func endFastCoast(reason: UKNativeDragRateFastCoastDisarmReason) {
        #if FST_PERF_TOUCH_DRIVER
        endFastCoastHoldSignpost(reason: reason)
        #endif
        awaitingReleaseDecision = false
        fastCoastExpiryTimer?.cancel()
        fastCoastExpiryTimer = nil
        fastCoastStartedAt = nil
        fastCoastReleaseSpeed = nil
        fastCoastLastOffset = nil
        fastCoastLastTime = nil
        fastCoastSampleCount = 0
        fastCoastTrackingReleased = false
        pendingReleaseStartedAt = nil
        pendingReleaseSpeed = nil
    }

    private func scheduleFastCoastExpiry() {
        guard fastCoastExpiryTimer == nil, let fastCoastStartedAt else { return }
        let remaining = UKPassiveNativeDragRateFastCoastPolicy.maximumDuration
            - (CACurrentMediaTime() - fastCoastStartedAt)
        guard remaining > 0 else {
            endFastCoast(reason: .maximumDuration)
            return
        }
        let expectedStart = fastCoastStartedAt
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.fastCoastStartedAt == expectedStart else { return }
                self.fastCoastExpiryTimer = nil
                self.endFastCoast(reason: .maximumDuration)
                self.refresh()
            }
        }
        fastCoastExpiryTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
    }

    /// Resolves whether and why the current scroll state should end the active hold.
    private func fastCoastDisarmReason(
        in scrollView: UIScrollView
    ) -> UKNativeDragRateFastCoastDisarmReason? {
        guard let fastCoastStartedAt,
              let fastCoastReleaseSpeed else {
            return .decelerationEnd
        }
        let elapsed = CACurrentMediaTime() - fastCoastStartedAt
        let modeledSpeed = UKPassiveNativeDragRateFastCoastPolicy.modeledSpeed(
            releaseVelocityPointsPerSecond: fastCoastReleaseSpeed,
            elapsed: elapsed
        ) ?? 0
        let speed = fastCoastSampleSpeed ?? modeledSpeed
        let tracking = scrollView.isTracking
        fastCoastTrackingReleased = fastCoastTrackingReleased || !tracking
        return UKPassiveNativeDragRateFastCoastPolicy.disarmReason(
            .init(
                speedPointsPerSecond: speed,
                atBoundary: scrollViewIsAtContentBoundary(scrollView),
                elapsed: elapsed,
                touching: UKPassiveNativeDragRateFastCoastPolicy.isNewContact(
                    tracking: tracking,
                    trackingReleasedSinceRelease: fastCoastTrackingReleased
                )
            )
        )
    }

    private var fastCoastSampleSpeed: Double? {
        guard fastCoastSampleCount >= 2 else { return nil }
        return (fastCoastSpeed1 + fastCoastSpeed2 + fastCoastSpeed3)
            / Double(fastCoastSampleCount)
    }

    private func scrollViewIsAtContentBoundary(_ scrollView: UIScrollView) -> Bool {
        let offset = scrollView.contentOffset.y
        let inset = scrollView.adjustedContentInset
        let minimum = -inset.top
        let maximum = max(
            minimum,
            scrollView.contentSize.height - scrollView.bounds.height + inset.bottom
        )
        return !offset.isFinite
            || offset <= minimum
            || offset >= maximum
    }

    private func updateFastCoastSample() {
        guard let scrollView, fastCoastStartedAt != nil else { return }
        let now = CACurrentMediaTime()
        let offset = scrollView.contentOffset.y
        if let fastCoastLastOffset, let fastCoastLastTime {
            let elapsed = now - fastCoastLastTime
            if elapsed > 0, offset.isFinite {
                let speed = abs(Double(offset - fastCoastLastOffset) / elapsed)
                if speed.isFinite {
                    fastCoastSpeed3 = fastCoastSpeed2
                    fastCoastSpeed2 = fastCoastSpeed1
                    fastCoastSpeed1 = speed
                    fastCoastSampleCount = min(fastCoastSampleCount + 1, 3)
                }
            }
        }
        fastCoastLastOffset = offset
        fastCoastLastTime = now
        if let reason = fastCoastDisarmReason(in: scrollView) {
            endFastCoast(reason: reason)
            refresh()
            return
        }
    }

    #if FST_PERF_TOUCH_DRIVER
    // MARK: - Driver hold diagnostics

    /// Starts one diagnostic interval for the scalar fast-coast hold.
    private func beginFastCoastHoldSignpost() {
        guard fastCoastHoldSignpostID == nil else { return }
        let signpostID = OSSignpostID(log: Self.holdLog)
        fastCoastHoldSignpostID = signpostID
        fastCoastHoldStartedAt = CACurrentMediaTime()
        os_signpost(
            .begin,
            log: Self.holdLog,
            name: "NativeDragRateHold",
            signpostID: signpostID
        )
    }

    /// Ends the diagnostic interval with stable numeric reason and duration metadata.
    private func endFastCoastHoldSignpost(
        reason: UKNativeDragRateFastCoastDisarmReason
    ) {
        guard let signpostID = fastCoastHoldSignpostID,
              let startedAt = fastCoastHoldStartedAt else {
            return
        }
        let heldMilliseconds = Int32(
            clamping: Int(((CACurrentMediaTime() - startedAt) * 1_000).rounded())
        )
        os_signpost(
            .end,
            log: Self.holdLog,
            name: "NativeDragRateHold",
            signpostID: signpostID,
            "reason=%{public}d heldMs=%{public}d",
            reason.rawValue,
            heldMilliseconds
        )
        fastCoastHoldSignpostID = nil
        fastCoastHoldStartedAt = nil
    }
    #endif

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
        let link: UIUpdateLink
        if let updateLink {
            link = updateLink
        } else {
            let newLink = UIUpdateLink(view: scrollView)
            newLink.addAction { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateFastCoastSample() }
            }
            updateLink = newLink
            link = newLink
        }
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

    @available(iOS 26.0, *)
    static func hasPerfSettled(on scrollView: UIScrollView) -> Bool {
        UKPassiveNativeDragRatePreference.hasPerfSettled(on: scrollView)
    }
    #endif

    #if DEBUG
    static func boundOwner(on owner: NSObject) -> AnyObject? {
        objc_getAssociatedObject(owner, &bindingKey) as AnyObject?
    }
    #endif
}
#endif
