#if os(macOS)
import AppKit
import FestivalCore
import QuartzCore

// MARK: - Reload gate

/// The native Mac spinner/content swap driven by the shared ``ReloadTransition``.
/// Keep selectors outside this view; mount their result in ``contentView``.
@MainActor
final class AKReloadGate: NSView {
    /// The mounted result; it stays in place while hidden between reveals.
    let contentView = NSView()
    /// Called just before a new result reveals.
    var onReveal: (() -> Void)?
    /// Called when a retained frame's result exposure changes.
    var onRevealChange: ((FestivalReloadReveal) -> Void)?
    /// Whether the current result is exposed to input and accessibility.
    var showsContent: Bool { transition.showsContent }

    private var transition: ReloadTransition
    private var shownKey: AnyHashable
    private let spinnerLabel: String
    private let spinnerIdentifier: String?
    private let retainsFrame: Bool
    private let reduceMotion: @MainActor () -> Bool
    private var spinner: AKStateView?
    private var timer: Task<Void, Never>?
    private var lastReveal: FestivalReloadReveal?
    private var animateContent = false

    /// - Parameters:
    ///   - key: The current selection; changing it restarts a settled swap.
    ///   - isLoading: Whether the initial result is still being read.
    ///   - spinnerLabel: The native busy indicator's spoken name.
    ///   - spinnerIdentifier: An optional stable identifier for the loading state.
    ///   - retainsFrame: Keep the result laid out after its first reveal.
    ///   - reduceMotion: The native or explicit accessibility motion preference.
    init(key: AnyHashable, isLoading: Bool, spinnerLabel: String = "Loading", spinnerIdentifier: String? = nil,
         retainsFrame: Bool = false, reduceMotion: @escaping @MainActor () -> Bool = { AKLayout.reduceMotion }) {
        transition = ReloadTransition(isLoading: isLoading)
        shownKey = key
        self.spinnerLabel = spinnerLabel
        self.spinnerIdentifier = spinnerIdentifier
        self.retainsFrame = retainsFrame
        self.reduceMotion = reduceMotion
        super.init(frame: .zero)
        contentView.wantsLayer = true
        contentView.setAccessibilityElement(false)
        AKLayout.pin(contentView, in: self)
        render(animation: nil)
        scheduleWait()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    isolated deinit { timer?.cancel() }

    /// - Parameters:
    ///   - key: The selection that owns the result.
    ///   - isLoading: Whether that selection still needs data.
    func update(key: AnyHashable, isLoading: Bool) {
        if shownKey != key {
            shownKey = key
            apply { $0.reload() }
        }
        apply { $0.setLoading(isLoading) }
        if timer == nil { scheduleWait() }
    }

    /// Wait for the current spinner hold and exit before committing externally hosted rows.
    /// - Throws: Cancellation if the owner superseded this result.
    func finishLoading() async throws {
        try Task.checkCancellation()
        apply { $0.setLoading(false) }
        while let wait = timer {
            await wait.value
            try Task.checkCancellation()
        }
    }

    /// Ends a pending swap immediately, exposing the current result if it was already shown.
    /// Call when the owner disappears or a separate load takes over; later updates can start anew.
    func cancel() {
        timer?.cancel(); timer = nil
        guard !transition.showsContent else { return }
        let previous = transition.phase
        if transition.hasShownContent {
            transition.setLoading(false)
            if transition.phase == .spinner { transition.timerFired(.minimumSpinner) }
            if transition.phase == .spinnerOut { transition.timerFired(.spinnerOut) }
        } else {
            transition = ReloadTransition(isLoading: transition.isLoading)
        }
        if transition.showsContent {
            if previous != .content { onReveal?() }
            render(animation: nil)
        } else {
            render(animation: nil)
        }
    }

    /// Runs the reveal on an externally mounted surface that must remain a direct child of its owner.
    /// - Parameter view: The current result, already exposed by the owner.
    func revealContent(_ view: NSView) {
        view.wantsLayer = true
        fade(view, from: animateContent ? 0 : 1, to: 1,
             duration: animateContent ? .seconds(FestivalFadeIn.duration) : .zero, out: false, content: true)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard showsContent, !contentView.subviews.isEmpty else { return nil }
        return super.hitTest(point)
    }

    private func apply(_ change: (inout ReloadTransition) -> Void) {
        var next = transition
        change(&next)
        guard next != transition else { return }
        let previous = transition
        transition = next
        if next.showsContent && !previous.showsContent { onReveal?() }
        render(animation: next.phase == previous.phase ? nil : next.phase)
        if next.pendingWait != previous.pendingWait { scheduleWait() }
    }

    private func render(animation: ReloadTransition.Phase?) {
        let shown = transition.showsContent
        let hasContent = transition.hasShownContent
        animateContent = shown && animation == .content && !reduceMotion()
        contentView.isHidden = !shown
        contentView.setAccessibilityChildren(shown ? nil : [])
        contentView.setAccessibilityChildrenInNavigationOrder(shown ? nil : [])
        if retainsFrame && hasContent { contentView.layoutSubtreeIfNeeded() }
        switch transition.phase {
        case .spinner, .spinnerOut:
            let view = spinner ?? makeSpinner()
            let fadeOut = transition.phase == .spinnerOut
            view.isHidden = false
            view.setAccessibilityChildren(nil)
            view.setAccessibilityChildrenInNavigationOrder(nil)
            if animation != nil {
                let timing = ReloadTransition.Timing.standard(reduceMotion: reduceMotion())
                fade(view, from: fadeOut ? 1 : 0, to: fadeOut ? 0 : 1,
                     duration: fadeOut ? timing.spinnerOut : timing.spinnerIn, out: fadeOut)
            } else if animation == nil && !fadeOut {
                fade(view, from: 1, to: 1, duration: .zero, out: false)
            }
        case .content:
            spinner?.removeFromSuperview()
            spinner = nil
            revealContent(contentView)
        }
        if !shown { fade(contentView, from: 0, to: 0, duration: .zero, out: false) }
        if retainsFrame {
            let reveal = FestivalReloadReveal(showsResult: shown, generation: transition.generation)
            if reveal != lastReveal {
                lastReveal = reveal
                onRevealChange?(reveal)
            }
        }
    }

    private func makeSpinner() -> AKStateView {
        let view = AKStateView(.loading(spinnerLabel))
        if let indicator = indicator(in: view) {
            indicator.setAccessibilityRole(.progressIndicator)
            indicator.setAccessibilityElement(true)
            if let spinnerIdentifier { indicator.setAccessibilityIdentifier(spinnerIdentifier) }
        }
        view.wantsLayer = true
        AKLayout.pin(view, in: self)
        spinner = view
        return view
    }

    private func indicator(in view: NSView) -> NSProgressIndicator? {
        if let indicator = view as? NSProgressIndicator { return indicator }
        return view.subviews.lazy.compactMap { self.indicator(in: $0) }.first
    }

    private func scheduleWait() {
        timer?.cancel(); timer = nil
        guard let wait = transition.pendingWait else { return }
        let duration = ReloadTransition.Timing.standard(reduceMotion: reduceMotion()).duration(of: wait)
        timer = Task { @MainActor [weak self] in
            if duration > .zero { try? await Task.sleep(for: duration) }
            guard !Task.isCancelled, let self else { return }
            self.apply { $0.timerFired(wait) }
        }
    }

    private func fade(_ view: NSView, from: CGFloat, to: CGFloat, duration: Duration, out: Bool, content: Bool = false) {
        let key = "fst.reload.fade"
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.layer?.removeAnimation(forKey: key)
        view.alphaValue = to
        CATransaction.commit()
        guard duration > .zero, let layer = view.layer else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        animation.timingFunction = CAMediaTimingFunction(name: out ? .easeOut : .easeIn)
        if content {
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0, 0, 0.58, 1)
        }
        layer.add(animation, forKey: key)
    }
}
#endif
