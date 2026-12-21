import Foundation

// MARK: - Choreography

/// The one accordion motion every expand/collapse in the app shares (pattern `accordion`,
/// issue #561): opening grows the container first and then fades its content in; closing
/// fades the content out first and then collapses the container.
///
/// Timings are the web's `QUICK_FADE_MS` (150 ms) for each half, the same height duration
/// as the web `Accordion` and, together, the web `CollapseOnExit` 300 ms exit. Under Reduce
/// Motion the container opens and closes without animation and only the content fade
/// remains (HIG Accessibility: "replacing axis transitions with fades").
///
/// Every step is planned from the current phase, so a new tap mid-sequence reverses from
/// where the motion is instead of waiting for it to finish (HIG Motion: "let people cancel
/// animations rather than wait for completion").
enum AccordionChoreography {
    /// Container grow/shrink duration (web `QUICK_FADE_MS`).
    static let resizeDuration: TimeInterval = 0.15
    /// Content fade duration (web `QUICK_FADE_MS`).
    static let fadeDuration: TimeInterval = 0.15
    /// Under Reduce Motion, the pause between opening the container without animation and
    /// starting the fade, so the fade starts from transparent content already in place.
    static let reducedMotionSettle: TimeInterval = 0.02

    /// Where an accordion is: whether its container is open and whether its content shows.
    struct Phase: Equatable, Sendable {
        /// The container is open (rows inserted, disclosure expanded).
        var isOpen: Bool
        /// The content is opaque.
        var showsContent: Bool

        /// A settled phase.
        ///
        /// - Parameter expanded: Fully open with content shown, or fully closed.
        /// - Returns: The resting phase.
        static func settled(_ expanded: Bool) -> Phase {
            Phase(isOpen: expanded, showsContent: expanded)
        }

        /// The phase after one change.
        ///
        /// - Parameter change: The step being applied.
        /// - Returns: The new phase.
        func applying(_ change: Change) -> Phase {
            var next = self
            switch change {
            case .open: next.isOpen = true
            case .close: next.isOpen = false; next.showsContent = false
            case .showContent: next.showsContent = true
            case .hideContent: next.showsContent = false
            }
            return next
        }
    }

    /// One state change of the sequence.
    enum Change: Equatable, Sendable {
        case open, close, showContent, hideContent
    }

    /// A change and how long to wait after the previous one before applying it.
    struct Step: Equatable, Sendable {
        let delay: TimeInterval
        let change: Change
    }

    /// The steps that move an accordion from its current phase to open or closed.
    ///
    /// - Parameters:
    ///   - expanded: Whether the person asked for it open.
    ///   - phase: Where it is now (possibly mid-sequence).
    ///   - reduceMotion: System or in-app Reduce Motion.
    /// - Returns: Steps in order; empty when it is already there.
    static func plan(expanded: Bool, from phase: Phase, reduceMotion: Bool) -> [Step] {
        if expanded {
            if !phase.isOpen {
                return [
                    Step(delay: 0, change: .open),
                    Step(delay: reduceMotion ? reducedMotionSettle : resizeDuration, change: .showContent),
                ]
            }
            return phase.showsContent ? [] : [Step(delay: 0, change: .showContent)]
        }
        if phase.showsContent {
            return [Step(delay: 0, change: .hideContent), Step(delay: fadeDuration, change: .close)]
        }
        return phase.isOpen ? [Step(delay: 0, change: .close)] : []
    }

    /// The animation for one change.
    ///
    /// - Parameters:
    ///   - change: The step being applied.
    ///   - reduceMotion: System or in-app Reduce Motion.
    /// - Returns: The duration of an ease-in-out curve, or nil for the container under Reduce Motion.
    static func animation(for change: Change, reduceMotion: Bool) -> TimeInterval? {
        switch change {
        case .open, .close: reduceMotion ? nil : resizeDuration
        case .showContent, .hideContent: fadeDuration
        }
    }

    /// Apply a plan: zero-delay leading steps at once (so the tap answers in the same
    /// frame), the rest after their delays. Cancel the returned task to interrupt.
    ///
    /// - Parameters:
    ///   - steps: From ``plan(expanded:from:reduceMotion:)``.
    ///   - reduceMotion: System or in-app Reduce Motion.
    ///   - apply: Applies one change to the view's state.
    /// - Returns: The task running the delayed steps, or nil when none remain.
    @MainActor
    static func run(
        _ steps: [Step], reduceMotion: Bool, apply: @escaping @MainActor (Change) -> Void
    ) -> Task<Void, Never>? {
        var remaining = steps[...]
        while let step = remaining.first, step.delay == 0 {
            apply(step.change)
            remaining = remaining.dropFirst()
        }
        guard !remaining.isEmpty else { return nil }
        let delayed = Array(remaining)
        return Task { @MainActor in
            for step in delayed {
                try? await Task.sleep(for: .seconds(step.delay))
                guard !Task.isCancelled else { return }
                apply(step.change)
            }
        }
    }
}

// MARK: - State

/// One accordion's state, owned by the screen so the revealed content, a
/// header shown while open and the driver all read the same phase.
///
/// `target` is what the person asked for; `shown` is the value whose content is laid out
/// (nil while the container is closed) and `showsContent` whether that content is opaque.
/// For a plain open/closed accordion use `Value == Bool` (``init(expanded:)``).
struct FestivalAccordionState<Value: Equatable>: Equatable {
    /// The value the person asked for; nil means closed.
    private(set) var target: Value?
    /// The value whose content is laid out; nil while the container is closed.
    private(set) var shown: Value?
    /// Whether the laid-out content is opaque.
    private(set) var showsContent: Bool

    /// A settled state.
    ///
    /// - Parameter value: Open on this value, or closed when nil.
    init(_ value: Value?) {
        target = value
        shown = value
        showsContent = value != nil
    }

    /// Where the container and content are now.
    var phase: AccordionChoreography.Phase {
        AccordionChoreography.Phase(isOpen: shown != nil, showsContent: showsContent)
    }

    /// Ask for a new value. Swapping between two values while open changes the content in
    /// place; opening or closing is left to the planned steps.
    ///
    /// - Parameter value: The new target.
    mutating func request(_ value: Value?) {
        target = value
        if let value, shown != nil { shown = value }
    }

    /// Apply one planned change.
    ///
    /// - Parameter change: The step.
    mutating func apply(_ change: AccordionChoreography.Change) {
        switch change {
        case .open: shown = target
        case .close: shown = nil; showsContent = false
        case .showContent: showsContent = true
        case .hideContent: showsContent = false
        }
    }

}

extension FestivalAccordionState where Value == Bool {
    /// A settled open/closed accordion.
    ///
    /// - Parameter expanded: Starts open.
    init(expanded: Bool) {
        self.init(expanded ? true : nil)
    }

    /// Whether the person asked for it open (the disclosure state VoiceOver reports).
    var isExpanded: Bool { target != nil }
}

// MARK: - Accessibility

/// The disclosure state an accordion header speaks (pattern `accordion` R4).
enum FestivalAccordionAccessibility {
    /// "Expanded" or "Collapsed" for the state the person asked for.
    ///
    /// iOS leaves UIKit's `accessibilityExpandedStatus` unsupported for a system
    /// disclosure group (probed on iOS 26.5), so headers speak it as their value.
    ///
    /// - Parameter isExpanded: The requested state (``FestivalAccordionState/isExpanded``).
    /// - Returns: The accessibility value.
    static func value(isExpanded: Bool) -> String {
        isExpanded ? "Expanded" : "Collapsed"
    }
}
