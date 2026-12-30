#if os(iOS)
import FestivalCore
import UIKit

// MARK: - Opening work

/// Lets UIKit commit a frame between batches of main-thread content construction.
/// Does not request a refresh rate or drive the scroll view.
@MainActor
final class UKOpeningFrame: NSObject {
    private var link: CADisplayLink?
    private var continuation: CheckedContinuation<Void, Never>?

    /// Waits for the next display update or for the owning load to be cancelled.
    func next() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(); return }
                self.continuation = continuation
                let link = CADisplayLink(target: self, selector: #selector(frameArrived(_:)))
                self.link = link
                link.add(to: .main, forMode: .common)
            }
        } onCancel: { Task { @MainActor in self.finish() } }
    }

    @objc private func frameArrived(_ sender: CADisplayLink) { finish() }

    private func finish() {
        link?.invalidate()
        link = nil
        continuation?.resume()
        continuation = nil
    }
}

// MARK: - Fade in

/// The app-wide "new content fades in as it loads" rule (``FestivalFadeIn``): opacity 0
/// to 1 while rising 12 pt over 400 ms on the web `ease-out` curve, items staggered by
/// 125 ms up to the first screenful. Nothing animates under Reduce Motion (system or
/// in-app) or while ``isEnabled`` is off.
@MainActor
enum UKFadeIn {
    /// Whether fades run (`festivalFadeInEnabled`; UI tests that freeze animations turn
    /// it off).
    static var isEnabled = true

    /// The web `ease-out` curve, 400 ms.
    ///
    /// - Parameter duration: Seconds; the shared fade length by default.
    /// - Returns: An animator for it, not yet started.
    static func animator(duration: TimeInterval = FestivalFadeIn.duration) -> UIViewPropertyAnimator {
        UIViewPropertyAnimator(duration: duration, controlPoint1: CGPoint(x: 0, y: 0), controlPoint2: CGPoint(x: 0.58, y: 1))
    }

    /// Fades a whole view in (``View/festivalFadeIn(staggerIndex:)``). UIKit
    /// content-card surfaces are plain tint + rim views, so callers need no separate
    /// effect/tint/rim reveal path.
    ///
    /// - Parameters:
    ///   - view: The view; set to transparent and shifted down first.
    ///   - staggerIndex: Its place in a staggered list; nil fades it at once; negative
    ///     shows it without a fade (a row rebuilt after the first reveal).
    ///   - stagger: How the list's first screenful staggers.
    ///   - rises: Whether it also rises 12 pt (`fadeInUp`).
    static func fadeIn(
        _ view: UIView, staggerIndex: Int? = nil, stagger: FestivalStagger = .standard, rises: Bool = true
    ) {
        let start: FestivalFadeInStart = staggerIndex.map { stagger.start(forIndex: $0) } ?? .after(0)
        let delay: TimeInterval
        switch start {
        case .never:
            view.alpha = 1
            view.transform = .identity
            return
        case let .after(seconds), let .card(seconds):
            delay = seconds
        case .pastFirstScreen:
            delay = stagger.tailDelay
        }
        guard isEnabled, !UKAccessibility.reduceMotion else {
            view.alpha = 1
            view.transform = .identity
            return
        }
        prepareEntrance(view, rises: rises)
        startEntrance(view, after: delay)
    }

    /// Schedules a reusable view's entrance through the shared scroll rush window.
    ///
    /// - Parameters:
    ///   - view: The content to fade and rise.
    ///   - index: The item's original position in the result set.
    ///   - scope: The entrance window shared by the contents of the scroll view.
    /// - Returns: A waiting task the caller cancels when discarding the content, if needed.
    static func scopedEntrance(_ view: UIView, index: Int, scope: FestivalFadeInScope) -> Task<Void, Never>? {
        let start = scope.stagger.start(forIndex: index)
        guard isEnabled, !UKAccessibility.reduceMotion, let delay = scope.scheduleFade(start) else { return nil }
        prepareEntrance(view, rises: true)
        return Task { @MainActor [weak view] in
            await scope.waitToStart(after: delay, start: start)
            guard let view, !Task.isCancelled else { return }
            guard isEnabled, !UKAccessibility.reduceMotion else {
                view.alpha = 1
                view.transform = .identity
                return
            }
            startEntrance(view, after: 0)
        }
    }

    /// Fades in content after a load-more footer finishes resizing its slot.
    ///
    /// - Parameters:
    ///   - view: The newly installed rows.
    ///   - delay: Footer resize time before the entrance starts.
    /// - Returns: A waiting task the caller cancels when the view is reused.
    static func handOffEntrance(_ view: UIView, after delay: TimeInterval) -> Task<Void, Never>? {
        guard isEnabled, !UKAccessibility.reduceMotion else { return nil }
        prepareEntrance(view, rises: true)
        return Task { @MainActor [weak view] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let view, !Task.isCancelled else { return }
            guard isEnabled, !UKAccessibility.reduceMotion else {
                view.alpha = 1
                view.transform = .identity
                return
            }
            startEntrance(view, after: 0)
        }
    }

    private static func prepareEntrance(_ view: UIView, rises: Bool) {
        view.alpha = 0
        view.transform = rises ? CGAffineTransform(translationX: 0, y: FestivalFadeIn.riseDistance) : .identity
    }

    private static func startEntrance(_ view: UIView, after delay: TimeInterval) {
        let animator = animator()
        animator.addAnimations {
            view.alpha = 1
            view.transform = .identity
        }
        animator.startAnimation(afterDelay: delay)
    }
}

// MARK: - Reload gate

/// What the content under a ``UKReloadGate`` is told on each change (``FestivalReloadReveal``).
typealias UKReloadReveal = FestivalReloadReveal

/// The spinner-to-content transition for a reloading region (``FestivalReloadGate``): a
/// spinner fades in (150 ms), holds at least 400 ms, fades out (500 ms), then the content
/// fades in (400 ms). A first load shows no spinner for its first 600 ms, and content ready by then appears at once
/// (load-transition R20). Driven by the shared ``ReloadTransition`` state machine. A new `key`
/// restarts it. With `retainsFrame` the content stays laid out after its first reveal and
/// is told whether it shows its result (``onRevealChange``), so a list keeps its frame
/// while it reloads.
@MainActor
final class UKReloadGate: UIView {
    /// The content the gate reveals.
    let contentView = UIView()
    private let spinner: UKLoadingView
    private var transition: ReloadTransition
    private var shownKey: AnyHashable?
    private var keyPending = false
    private var timer: Task<Void, Never>?
    private let retainsFrame: Bool
    private let prefersDisplayRateOnReload: Bool
    private var renderVersion: UInt = 0
    private var lastReveal: UKReloadReveal?

    /// Called just before the content is revealed (``FestivalReloadGate`` `onReveal`).
    var onReveal: (() -> Void)?
    /// Called after ``onReveal`` while ``showsContent`` is already true.
    var onChromeReveal: (() -> Void)?
    /// Called when a first load outlives its grace period and its spinner appears.
    var onFirstSpinner: (() -> Void)?
    /// Retaining mode: called whenever the content's reveal state changes.
    var onRevealChange: ((UKReloadReveal) -> Void)?
    /// Whether a first load is still in its time without a spinner.
    var isInSpinnerGrace: Bool { transition.isInSpinnerGrace }
    /// Whether the gate is currently displaying its revealed content.
    var showsContent: Bool { transition.showsContent && !keyPending }

    /// The active fold in window coordinates, when the gate can span more than one pane.
    var spinnerHingeProvider: (() -> CGRect?)? {
        get { spinner.hingeProvider }
        set { spinner.hingeProvider = newValue }
    }

    /// The top of visible bottom chrome in window coordinates, or nil when there is none.
    var spinnerBottomChromeTopProvider: (() -> CGFloat?)? {
        get { spinner.bottomChromeTopProvider }
        set { spinner.bottomChromeTopProvider = newValue }
    }

    /// Creates a gate.
    ///
    /// - Parameters:
    ///   - key: What the content depends on; changing it reloads.
    ///   - isLoading: Whether a load is in flight.
    ///   - spinnerLabel: Spoken label of the spinner.
    ///   - spinnerIdentifier: Spinner identifier.
    ///   - retainsFrame: Keep the content laid out after its first reveal.
    ///   - prefersDisplayRateOnReload: Let the visible arc match a scrolling result's cadence during replacement.
    init(key: AnyHashable, isLoading: Bool, spinnerLabel: String = "Loading", spinnerIdentifier: String? = nil,
         retainsFrame: Bool = false, prefersDisplayRateOnReload: Bool = false) {
        transition = ReloadTransition(isLoading: isLoading, hasSpinnerGrace: true)
        shownKey = key
        self.retainsFrame = retainsFrame
        self.prefersDisplayRateOnReload = prefersDisplayRateOnReload
        spinner = UKLoadingView(accessibilityLabel: spinnerLabel, placement: .fill, identifier: spinnerIdentifier)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        contentView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentView)
        addSubview(spinner)
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentView.topAnchor.constraint(equalTo: topAnchor),
            contentView.bottomAnchor.constraint(equalTo: bottomAnchor),
            spinner.leadingAnchor.constraint(equalTo: leadingAnchor),
            spinner.trailingAnchor.constraint(equalTo: trailingAnchor),
            spinner.topAnchor.constraint(equalTo: topAnchor),
            spinner.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        spinner.isUserInteractionEnabled = !retainsFrame
        render(animation: nil)
        scheduleWait()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        spinner.setNeedsLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { timer?.cancel() }

    // MARK: Inputs

    /// Adopt a corrected key without firing a redundant content reload.
    func syncKeyWithoutReload(_ key: AnyHashable) { shownKey = key }

    /// Updates the gate; call whenever the key or the loading flag changes.
    ///
    /// - Parameters:
    ///   - key: What the content depends on.
    ///   - isLoading: Whether a load is in flight.
    func update(key: AnyHashable, isLoading: Bool) {
        if key != shownKey {
            shownKey = key
            apply { $0.reload() }
        }
        apply { $0.setLoading(isLoading) }
    }

    private var timing: ReloadTransition.Timing {
        ReloadTransition.Timing.standard(reduceMotion: UKAccessibility.reduceMotion)
    }

    private var animates: Bool { UKFadeIn.isEnabled && !UKAccessibility.reduceMotion }

    private func apply(_ change: (inout ReloadTransition) -> Void) {
        var next = transition
        change(&next)
        guard next != transition else { return }
        let reveals = next.phase == .content && transition.phase != .content
        let phaseChanged = next.phase != transition.phase
        let waitChanged = next.pendingWait != transition.pendingWait
        let previous = transition.phase
        let graceEnded = transition.isInSpinnerGrace && next.showsSpinner
        transition = next
        if reveals {
            LaunchTimeline.mark("reveal \(LaunchSwitchProbe.owner(of: self))")
            onReveal?()
            onChromeReveal?()
        }
        if graceEnded { onFirstSpinner?() }
        let fades = (phaseChanged && !next.revealedInGrace) || graceEnded
        render(animation: fades ? animation(from: previous, to: next.phase) : nil)
        if waitChanged { scheduleWait() }
    }

    private enum FadeKind {
        case spinnerIn, spinnerOut, content
    }

    private func animation(from old: ReloadTransition.Phase, to new: ReloadTransition.Phase) -> (FadeKind, TimeInterval)? {
        guard animates else { return nil }
        switch new {
        case .spinner: return (.spinnerIn, seconds(timing.spinnerIn))
        case .spinnerOut: return (.spinnerOut, seconds(timing.spinnerOut))
        case .content: return (.content, FestivalFadeIn.duration)
        }
    }

    private func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    // MARK: Render

    private func render(animation: (FadeKind, TimeInterval)?) {
        renderVersion &+= 1
        let version = renderVersion
        let hasContent = transition.hasShownContent
        let showsResult = transition.showsContent && !keyPending
        let spinnerAlpha: CGFloat = transition.showsSpinner || keyPending ? 1 : 0
        if prefersDisplayRateOnReload { spinner.prefersDisplayRate = hasContent && !showsResult }
        let contentAlpha: CGFloat = retainsFrame ? (hasContent ? 1 : 0) : (showsResult ? 1 : 0)
        let apply = { [self] in
            spinner.alpha = spinnerAlpha
            contentView.alpha = contentAlpha
        }
        contentView.isHidden = retainsFrame ? !hasContent : !showsResult && contentView.alpha == 0 && animation == nil
        contentView.isUserInteractionEnabled = retainsFrame || showsResult
        contentView.accessibilityElementsHidden = retainsFrame ? !hasContent : !showsResult
        spinner.isHidden = false
        if let (kind, duration) = animation, duration > 0 {
            contentView.isHidden = false
            let animator: UIViewPropertyAnimator
            switch kind {
            case .spinnerIn: animator = UIViewPropertyAnimator(duration: duration, curve: .easeIn)
            case .spinnerOut: animator = UIViewPropertyAnimator(duration: duration, curve: .easeOut)
            case .content: animator = UKFadeIn.animator(duration: duration)
            }
            animator.addAnimations(apply)
            animator.addCompletion { [weak self] _ in
                // A spinner-out completion can arrive after the next render has started revealing the result.
                guard let self, renderVersion == version else { return }
                contentView.isHidden = !(retainsFrame ? hasContent : showsResult)
            }
            animator.startAnimation()
        } else {
            apply()
        }
        if retainsFrame {
            let reveal = UKReloadReveal(showsResult: showsResult, generation: transition.generation)
            if reveal != lastReveal {
                lastReveal = reveal
                onRevealChange?(reveal)
            }
        }
    }

    private func scheduleWait() {
        timer?.cancel()
        guard let wait = transition.pendingWait else { return }
        let duration = timing.duration(of: wait)
        timer = Task { @MainActor [weak self] in
            if duration > .zero { try? await Task.sleep(for: duration) }
            guard !Task.isCancelled, let self else { return }
            self.apply { $0.timerFired(wait) }
        }
    }
}

// MARK: - Chrome reveal gate

/// Latches page chrome and managed overlays open with the first ready content reveal.
///
/// A page that keeps controls outside ``UKReloadGate`` registers those overlays here so
/// their interaction, accessibility and first-load fade stay synchronized with the
/// content. Once revealed, later reloads keep the chrome available.
@MainActor
final class UKChromeRevealGate {
    /// Whether the page's gated chrome has revealed.
    private(set) var isRevealed = false
    /// Called after the reveal state changes.
    var onChange: ((Bool) -> Void)?
    /// The active first-reveal fade, if any.
    private(set) var animator: UIViewPropertyAnimator?
    /// Whether the first-reveal fade is currently running.
    var hasRunningRevealAnimator: Bool { animator?.isRunning == true }

    private final class ManagedOverlay {
        weak var view: UIView?
        weak var textField: UITextField?

        init(view: UIView, textField: UITextField?) {
            self.view = view
            self.textField = textField
        }
    }

    private weak var owner: UIViewController?
    private var overlays: [ManagedOverlay] = []

    /// Creates a gate that updates the owning page's shell chrome when its state changes.
    ///
    /// - Parameter owner: The page whose shell and menu state this gate controls.
    init(owner: UIViewController) {
        self.owner = owner
    }

    /// Registers an overlay to follow the gate's visibility and accessibility state.
    ///
    /// - Parameters:
    ///   - view: The overlay to manage.
    ///   - textField: The overlay's text field, if it has one.
    func manage(_ view: UIView, textField: UITextField? = nil) {
        pruneOverlays()
        if let existing = overlays.first(where: { $0.view === view }) {
            existing.textField = textField
        } else {
            overlays.append(ManagedOverlay(view: view, textField: textField))
            if isRevealed && hasRunningRevealAnimator { view.alpha = 1 }
        }
        applyVisibility(to: view, textField: textField)
    }

    /// Stops managing an overlay.
    ///
    /// - Parameter view: The overlay to release.
    func unmanage(_ view: UIView) {
        overlays.removeAll { $0.view == nil || $0.view === view }
        stopAnimatorIfNoOverlays()
    }

    /// Reapplies the current visibility, interaction and accessibility state.
    func applyOverlayVisibility() {
        pruneOverlays()
        for overlay in overlays {
            guard let view = overlay.view else { continue }
            applyVisibility(to: view, textField: overlay.textField)
        }
    }

    /// Reveals chrome once the page's first content is ready.
    ///
    /// - Parameters:
    ///   - ready: Whether the current content may reveal page chrome.
    ///   - animated: Whether managed overlays should fade into place.
    func revealIfReady(
        _ ready: Bool,
        animated: Bool = UKFadeIn.isEnabled && !UKAccessibility.reduceMotion
    ) {
        guard !isRevealed, ready else { return }
        isRevealed = true
        applyOverlayVisibility()
        notifyShellAndMenus()
        revealOverlays(animated: animated)
    }

    /// Hides page chrome again for an account or context rebuild.
    func reset() {
        stopAnimator()
        let changed = isRevealed
        isRevealed = false
        applyOverlayVisibility()
        if changed { notifyShellAndMenus() }
    }

    // MARK: Visibility

    private func applyVisibility(to view: UIView, textField: UITextField?) {
        let keepsRunningReveal = isRevealed && hasRunningRevealAnimator
        if !keepsRunningReveal {
            view.alpha = isRevealed ? 1 : 0
        }
        view.isUserInteractionEnabled = isRevealed
        view.accessibilityElementsHidden = !isRevealed
        textField?.isEnabled = isRevealed
        if !isRevealed { textField?.resignFirstResponder() }
    }

    private func revealOverlays(animated: Bool) {
        pruneOverlays()
        let views = overlays.compactMap(\.view)
        guard animated, !views.isEmpty else {
            views.forEach { $0.alpha = 1 }
            return
        }
        views.forEach { $0.alpha = 0 }
        let animator = UKFadeIn.animator(duration: FestivalFadeIn.duration)
        animator.addAnimations {
            views.forEach { $0.alpha = 1 }
        }
        animator.addCompletion { [weak self] _ in
            guard let self, self.animator === animator else { return }
            self.animator = nil
        }
        self.animator = animator
        animator.startAnimation()
    }

    // MARK: Shell

    private func notifyShellAndMenus() {
        UIMenuSystem.main.setNeedsRebuild()
        owner?.ukPageToolsDidChange()
        onChange?(isRevealed)
    }

    private func pruneOverlays() {
        overlays.removeAll { $0.view == nil }
    }

    private func stopAnimator() {
        if animator?.state == .active { animator?.stopAnimation(true) }
        animator = nil
    }

    private func stopAnimatorIfNoOverlays() {
        pruneOverlays()
        if overlays.isEmpty { stopAnimator() }
    }
}

// MARK: - Load-more footer

/// A reusable, fold-safe pagination footer for any scroll view.
///
/// The footer lives in scroll-content coordinates and owns only `contentInset.bottom`.
/// ``LoadMoreFooterTransition`` supplies the ordering; consumers apply pages through
/// ``onHandOff`` after the slot has reserved or released its space.
@MainActor
final class UKLoadMoreFooter {
    /// One 36 pt medium arc plus 24 pt of padding above and below.
    static let slotHeight: CGFloat = 84

    private let scrollView: UIScrollView
    private let overlay: UIView?
    private weak var overlayParent: UIView?
    private var originalAccessibilityElements: [Any]?
    private let slot = UIView()
    private let spinner: UKLoadingView
    private let accessibilityLabel: String
    private let announcer: @MainActor @Sendable (String) -> Void
    private var transition: LoadMoreFooterTransition
    private var transitionTiming: LoadMoreFooterTransition.Timing
    private var timer: Task<Void, Never>?
    private var contentSizeObservation: NSKeyValueObservation?
    private var spinnerAnimationVersion: UInt = 0
    private var hasMore = true
    private var enabled = true

    /// The page-owned inset below the footer's slot.
    var baseBottomInset: CGFloat {
        didSet { applyBottomInset() }
    }

    /// The active fold in window coordinates.
    var hingeProvider: (() -> CGRect?)?
    /// Called once the reader reaches the end and the footer episode should request a page.
    var onReachEnd: (() -> Void)?
    /// Called when ready content may replace the footer.
    var onHandOff: ((_ fades: Bool, _ announces: Bool) -> Void)?

    /// The footer slot currently included in `contentInset.bottom`.
    private(set) var appliedSlot: CGFloat = 0
    /// Whether the page should hold a newly ready append.
    var defersContent: Bool { transition.defersContent }
    /// Whether a load-more episode is active.
    var isActive: Bool { transition.isActive }
    /// The current episode's slot resize duration.
    var resizeSeconds: TimeInterval { seconds(transitionTiming.resize) }

    /// Creates a footer that owns the bottom inset of `scrollView`.
    ///
    /// - Parameters:
    ///   - scrollView: The paginated scroll view.
    ///   - accessibilityLabel: Spoken name for the busy indicator.
    ///   - identifier: Stable accessibility identifier for the busy indicator.
    ///   - announcer: Queued announcement implementation, injectable in tests.
    init(
        scrollView: UIScrollView,
        accessibilityLabel: String,
        identifier: String,
        announcer: @escaping @MainActor @Sendable (String) -> Void = UKLoadMoreFooter.postAnnouncement
    ) {
        self.scrollView = scrollView
        self.accessibilityLabel = accessibilityLabel
        self.announcer = announcer
        baseBottomInset = scrollView.contentInset.bottom
        let timing = LoadMoreFooterTransition.Timing.standard(
            reduceMotion: UKAccessibility.reduceMotion
        )
        transitionTiming = timing
        transition = LoadMoreFooterTransition(timing: timing)
        spinner = UKLoadingView(
            accessibilityLabel: accessibilityLabel,
            placement: .inline,
            identifier: identifier,
            size: .medium
        )
        slot.isHidden = true
        slot.isUserInteractionEnabled = false
        slot.accessibilityElementsHidden = true
        slot.addSubview(spinner)
        spinner.translatesAutoresizingMaskIntoConstraints = true
        spinner.frame = CGRect(x: 0, y: 24, width: 36, height: 36)
        spinner.alpha = 0
        if let parent = scrollView.superview {
            let overlay = UIView()
            overlayParent = parent
            originalAccessibilityElements = parent.accessibilityElements
            overlay.translatesAutoresizingMaskIntoConstraints = false
            overlay.isUserInteractionEnabled = false
            overlay.clipsToBounds = true
            parent.insertSubview(overlay, aboveSubview: scrollView)
            NSLayoutConstraint.activate([
                overlay.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
                overlay.topAnchor.constraint(equalTo: scrollView.topAnchor),
                overlay.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            ])
            overlay.addSubview(slot)
            self.overlay = overlay
            updateAccessibilityOrder(enabled: enabled)
        } else {
            overlay = nil
            scrollView.addSubview(slot)
        }
        contentSizeObservation = scrollView.observe(\.contentSize, options: [.new]) {
            [weak self] _, _ in
            MainActor.assumeIsolated { self?.layoutSlot() }
        }
        layoutSlot()
        applyBottomInset()
    }

    isolated deinit {
        timer?.cancel()
        overlayParent?.accessibilityElements = originalAccessibilityElements
    }

    /// Updates the source-of-truth feed state.
    ///
    /// - Parameters:
    ///   - hasMore: Whether another page is available.
    ///   - isLoading: Whether a continuation is in flight.
    ///   - enabled: Whether the paginated list is the visible result.
    func update(hasMore: Bool, isLoading: Bool, enabled: Bool) {
        self.hasMore = hasMore
        self.enabled = enabled
        _ = isLoading
        updateAccessibilityOrder(enabled: enabled)
        if !enabled {
            reset()
        } else if isActive, !hasMore {
            contentReady()
        }
    }

    /// Checks the current offset without invalidating collection layout.
    func noteScroll() {
        layoutSlot()
        let visibleBottom = scrollView.contentOffset.y + scrollView.bounds.height
            - (scrollView.adjustedContentInset.bottom - appliedSlot)
        let atEnd = scrollView.contentSize.height > 0
            && visibleBottom >= scrollView.contentSize.height - 0.5
        if enabled, hasMore, atEnd,
           transition.phase == .collapsed || transition.phase == .shrinking {
            if transition.phase == .collapsed {
                transitionTiming = .standard(reduceMotion: UKAccessibility.reduceMotion)
                transition = LoadMoreFooterTransition(timing: transitionTiming)
            }
            apply(transition.reachEnd())
            onReachEnd?()
        }
        if transition.isActive {
            apply(transition.setFooterVisible(visibleBottom > scrollView.contentSize.height - 0.5))
        }
    }

    /// Settles a partly visible open slot beneath the reader's final scroll position.
    func noteSettled() {
        guard appliedSlot > 0, !scrollView.isTracking else { return }
        let maximum = maximumOffset
        let visibleBottom = scrollView.contentOffset.y + scrollView.bounds.height
            - (scrollView.adjustedContentInset.bottom - appliedSlot)
        guard visibleBottom > scrollView.contentSize.height - 0.5,
              scrollView.contentOffset.y < maximum - 0.5 else { return }
        animateOffset(to: maximum)
    }

    /// Marks the pending page or feed end ready for hand-off.
    func contentReady() {
        apply(transition.contentReady())
    }

    /// Cancels the footer and restores the page-owned inset.
    func reset() {
        timer?.cancel()
        timer = nil
        apply(transition.reset())
    }

    /// Repositions the prebuilt slot and arc without touching layout.
    func layoutSlot() {
        let width = scrollView.bounds.width
        if overlay != nil {
            slot.frame = CGRect(
                x: 0,
                y: scrollView.contentSize.height - scrollView.contentOffset.y,
                width: width,
                height: Self.slotHeight
            )
        } else {
            slot.frame = CGRect(
                x: 0,
                y: scrollView.contentSize.height,
                width: width,
                height: Self.slotHeight
            )
        }
        guard width > 0 else { return }
        let safe = slot.bounds.inset(
            by: UIEdgeInsets(
                top: 0,
                left: scrollView.safeAreaInsets.left,
                bottom: 0,
                right: scrollView.safeAreaInsets.right
            )
        )
        let container = slot.convert(safe, to: nil)
        let suppliedHinge = hingeProvider?()
        let verticalHinge = suppliedHinge.flatMap {
            $0.height > $0.width ? $0 : nil
        }
        let region = FoldAvoidingPlacement.region(container: container, fold: verticalHinge)
        spinner.frame = CGRect(
            x: safe.minX + region.midX - 18,
            y: 24,
            width: 36,
            height: 36
        )
    }

    /// Queues a loading or loaded announcement without moving focus.
    ///
    /// - Parameter text: Spoken announcement.
    func announce(_ text: String) {
        announcer(text)
    }

    /// Posts one queued VoiceOver announcement.
    ///
    /// - Parameter text: Spoken announcement.
    static func postAnnouncement(_ text: String) {
        guard UKAccessibility.isVoiceOverRunning() else { return }
        UKAccessibility.post(
            .announcement,
            argument: NSAttributedString(
                string: text,
                attributes: [.accessibilitySpeechQueueAnnouncement: true]
            )
        )
    }

    private func apply(_ effects: [LoadMoreFooterTransition.Effect]) {
        for effect in effects {
            switch effect {
            case .growSlot:
                growSlot()
            case .shrinkSlot:
                shrinkSlot()
            case .collapseSlot:
                collapseSlot()
            case let .showSpinner(fade):
                showSpinner(fade: seconds(fade))
            case let .hideSpinner(fade):
                hideSpinner(fade: seconds(fade))
            case .announceLoading:
                announce(accessibilityLabel)
            case let .release(fades, announces):
                onHandOff?(fades, announces)
            case let .schedule(wait):
                schedule(wait)
            }
        }
    }

    private func growSlot() {
        let oldMaximum = maximumOffset
        let pinned = scrollView.contentOffset.y >= oldMaximum - 1
            && !scrollView.isTracking && !scrollView.isDecelerating
        appliedSlot = Self.slotHeight
        slot.isHidden = false
        slot.accessibilityElementsHidden = true
        applyBottomInset()
        layoutSlot()
        if pinned { animateOffset(to: scrollView.contentOffset.y + Self.slotHeight) }
    }

    private func shrinkSlot() {
        appliedSlot = 0
        slot.isHidden = true
        slot.accessibilityElementsHidden = true
        applyBottomInset()
        layoutSlot()
        let maximum = maximumOffset
        if scrollView.contentOffset.y > maximum, !scrollView.isTracking {
            animateOffset(to: maximum)
        }
    }

    private func collapseSlot() {
        timer?.cancel()
        timer = nil
        appliedSlot = 0
        slot.isHidden = true
        slot.accessibilityElementsHidden = true
        spinner.alpha = 0
        applyBottomInset()
        let maximum = maximumOffset
        if scrollView.contentOffset.y > maximum {
            scrollView.setContentOffset(
                CGPoint(x: scrollView.contentOffset.x, y: maximum),
                animated: false
            )
        }
        layoutSlot()
    }

    private func showSpinner(fade: TimeInterval) {
        spinnerAnimationVersion &+= 1
        slot.isHidden = false
        slot.accessibilityElementsHidden = false
        spinner.alpha = 0
        #if FST_PERF_TOUCH_DRIVER
        UKPerfTouchTrace.suggestionsLoadMoreFooter()
        #endif
        if fade > 0, UKFadeIn.isEnabled {
            UIView.animate(
                withDuration: fade, delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState]
            ) {
                self.spinner.alpha = 1
            }
        } else {
            spinner.alpha = 1
        }
    }

    private func hideSpinner(fade: TimeInterval) {
        spinnerAnimationVersion &+= 1
        let version = spinnerAnimationVersion
        let completion = { [weak self] in
            guard let self, spinnerAnimationVersion == version else { return }
            spinner.alpha = 0
            slot.accessibilityElementsHidden = true
            if transition.phase == .collapsed { slot.isHidden = true }
        }
        if fade > 0, UKFadeIn.isEnabled {
            UIView.animate(
                withDuration: fade, delay: 0,
                options: [.curveEaseIn, .beginFromCurrentState],
                animations: { self.spinner.alpha = 0 },
                completion: { _ in completion() }
            )
        } else {
            completion()
        }
    }

    private func schedule(_ wait: LoadMoreFooterTransition.Wait) {
        timer?.cancel()
        let duration = transitionTiming.duration(of: wait)
        timer = Task { @MainActor [weak self] in
            if duration > .zero { try? await Task.sleep(for: duration) }
            guard let self, !Task.isCancelled else { return }
            timer = nil
            apply(transition.timerFired(wait))
        }
    }

    private func applyBottomInset() {
        var inset = scrollView.contentInset
        inset.bottom = baseBottomInset + appliedSlot
        scrollView.contentInset = inset
    }

    private func updateAccessibilityOrder(enabled: Bool) {
        guard let overlay, let parent = overlayParent else { return }
        guard enabled else {
            parent.accessibilityElements = originalAccessibilityElements
            return
        }
        var siblings = (originalAccessibilityElements
            ?? parent.subviews.map { $0 as Any })
            .filter { ($0 as AnyObject) !== scrollView && ($0 as AnyObject) !== overlay }
        siblings.insert(scrollView, at: 0)
        siblings.append(overlay)
        parent.accessibilityElements = siblings
    }

    private var maximumOffset: CGFloat {
        max(
            -scrollView.adjustedContentInset.top,
            scrollView.contentSize.height + scrollView.adjustedContentInset.bottom
                - scrollView.bounds.height
        )
    }

    private func animateOffset(to offset: CGFloat) {
        if resizeSeconds > 0, UKFadeIn.isEnabled {
            let animator = UKFadeIn.animator(duration: resizeSeconds)
            animator.addAnimations {
                self.scrollView.setContentOffset(
                    CGPoint(x: self.scrollView.contentOffset.x, y: offset),
                    animated: false
                )
            }
            animator.startAnimation()
        } else {
            scrollView.setContentOffset(
                CGPoint(x: scrollView.contentOffset.x, y: offset),
                animated: false
            )
        }
    }

    private func seconds(_ duration: Duration) -> TimeInterval {
        TimeInterval(duration.components.seconds)
            + TimeInterval(duration.components.attoseconds) / 1e18
    }
}

// MARK: - List jump

/// A far jump in a long list (A-Z scrubber, "jump to me"): fade out 70 ms, scroll with no
/// animation, scroll again after 50 ms to correct estimated row heights, fade in 160 ms
/// (``ListJump``). Near jumps scroll normally.
@MainActor
enum UKListJump {
    /// Whether a jump of `rowDistance` rows is far for a viewport (more than a screenful).
    ///
    /// - Parameters:
    ///   - rowDistance: Rows between the current position and the target.
    ///   - viewportHeight: Height of the list.
    static func isFar(rowDistance: Int, viewportHeight: CGFloat) -> Bool {
        ListJump.isFar(rowDistance: rowDistance, viewportHeight: viewportHeight)
    }

    /// Runs the teleport on a list view.
    ///
    /// - Parameters:
    ///   - view: The list (or its container); its alpha is animated.
    ///   - scroll: Scrolls to the target without animation; called twice.
    static func teleport(_ view: UIView, scroll: @escaping @MainActor () -> Void) async {
        UIView.animate(withDuration: ListJump.fadeOut, delay: 0, options: .curveEaseOut) { view.alpha = 0 }
        try? await Task.sleep(for: .seconds(ListJump.fadeOut))
        UIView.performWithoutAnimation { scroll() }
        try? await Task.sleep(for: ListJump.correction)
        UIView.performWithoutAnimation { scroll() }
        UIView.animate(withDuration: ListJump.fadeIn, delay: 0, options: .curveEaseIn) { view.alpha = 1 }
    }
}
#endif
