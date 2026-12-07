import Foundation

// MARK: - Load-more footer transition

/// Choreographs a reusable pagination footer without coupling it to a list implementation.
///
/// The view owns the visual slot and applies every returned effect in order. Content remains
/// deferred while the slot grows, the spinner runs and the spinner fades out.
public struct LoadMoreFooterTransition: Sendable, Equatable {
    /// The visible phase of one load-more episode.
    public enum Phase: Sendable, Equatable {
        case collapsed
        case growing
        case spinning(minimumElapsed: Bool)
        case spinnerOut
        case shrinking
    }

    /// A timed step in the footer choreography.
    public enum Wait: Sendable, Equatable {
        case grow
        case minimumSpinner
        case spinnerOut
        case shrink
    }

    /// A visual side effect to apply in the order returned.
    public enum Effect: Sendable, Equatable {
        case growSlot
        case shrinkSlot
        case collapseSlot
        case showSpinner(fade: Duration)
        case hideSpinner(fade: Duration)
        case announceLoading
        case release(fades: Bool, announces: Bool)
        case schedule(Wait)
    }

    /// Shared resize and spinner timing for one footer episode.
    public struct Timing: Sendable, Equatable {
        public let resize: Duration
        public let spinner: ReloadTransition.Timing

        /// Standard inset resize duration (web `QUICK_FADE_MS`).
        public static let resizeDuration: Duration = .milliseconds(150)

        /// Creates footer timing.
        ///
        /// - Parameters:
        ///   - resize: Slot grow and shrink duration.
        ///   - spinner: Spinner in, hold and out timing.
        public init(resize: Duration, spinner: ReloadTransition.Timing) {
            self.resize = resize
            self.spinner = spinner
        }

        /// The app-standard footer timing.
        ///
        /// - Parameter reduceMotion: Whether motion is disabled.
        /// - Returns: Instant resize/fades with the minimum spinner hold preserved when reduced.
        public static func standard(reduceMotion: Bool) -> Timing {
            Timing(
                resize: reduceMotion ? .zero : resizeDuration,
                spinner: ReloadTransition.Timing.standard(reduceMotion: reduceMotion)
            )
        }

        /// Resolves one pending wait to a duration.
        ///
        /// - Parameter wait: The pending step.
        /// - Returns: How long the view should wait.
        public func duration(of wait: Wait) -> Duration {
            switch wait {
            case .grow, .shrink: resize
            case .minimumSpinner: spinner.minimumSpinner
            case .spinnerOut: spinner.spinnerOut
            }
        }
    }

    private let timing: Timing
    private var ready = false
    private var spinnerWasShown = false
    private var pendingReach = false
    private var footerVisible = false

    /// The current visible phase.
    public private(set) var phase: Phase = .collapsed

    /// The one timed step the view should schedule.
    public var pendingWait: Wait? {
        switch phase {
        case .collapsed: nil
        case .growing: .grow
        case let .spinning(minimumElapsed): minimumElapsed ? nil : .minimumSpinner
        case .spinnerOut: .spinnerOut
        case .shrinking: .shrink
        }
    }

    /// Whether a newly generated page must wait for the footer hand-off.
    public var defersContent: Bool {
        switch phase {
        case .growing, .spinning, .spinnerOut: true
        case .collapsed, .shrinking: false
        }
    }

    /// Whether a load-more episode is in progress.
    public var isActive: Bool { phase != .collapsed }

    /// Starts an episode.
    ///
    /// - Parameter timing: Timing captured when the episode begins.
    public init(timing: Timing) {
        self.timing = timing
    }

    /// Reaches the scroll boundary.
    ///
    /// - Returns: Effects for opening the slot, or none for an already-open footer.
    public mutating func reachEnd() -> [Effect] {
        switch phase {
        case .collapsed:
            phase = .growing
            clearFlags(footerVisible: true)
            return [.growSlot, .schedule(.grow)]
        case .shrinking:
            pendingReach = true
            footerVisible = true
            return []
        case .growing, .spinning, .spinnerOut:
            return []
        }
    }

    /// Marks generated content, or the end of the feed, ready for hand-off.
    ///
    /// - Returns: Effects for the next hand-off step.
    public mutating func contentReady() -> [Effect] {
        guard phase != .collapsed else {
            return [.release(fades: false, announces: false)]
        }
        ready = true
        guard footerVisible else {
            phase = .collapsed
            clearFlags()
            return [
                .hideSpinner(fade: .zero),
                .collapseSlot,
                .release(fades: false, announces: false),
            ]
        }
        switch phase {
        case .growing, .spinning(false), .spinnerOut:
            return []
        case .spinning(true):
            phase = .spinnerOut
            return [.hideSpinner(fade: timing.spinner.spinnerOut), .schedule(.spinnerOut)]
        case .collapsed, .shrinking:
            return []
        }
    }

    /// Records whether the footer slot intersects the visible scroll viewport.
    ///
    /// - Parameter visible: Whether the slot is visible.
    /// - Returns: Effects for an instant offscreen hand-off, when ready.
    public mutating func setFooterVisible(_ visible: Bool) -> [Effect] {
        guard phase != .shrinking, phase != .collapsed else { return [] }
        footerVisible = visible
        guard !visible, ready else { return [] }
        phase = .collapsed
        clearFlags()
        return [
            .hideSpinner(fade: .zero),
            .collapseSlot,
            .release(fades: false, announces: false),
        ]
    }

    /// Advances a timed footer step.
    ///
    /// - Parameter wait: The wait that finished.
    /// - Returns: Effects for the next visible state, or none for a stale wait.
    public mutating func timerFired(_ wait: Wait) -> [Effect] {
        guard wait == pendingWait else { return [] }
        switch (wait, phase) {
        case (.grow, .growing):
            guard ready else {
                phase = .spinning(minimumElapsed: false)
                spinnerWasShown = true
                return [
                    .showSpinner(fade: timing.spinner.spinnerIn),
                    .announceLoading,
                    .schedule(.minimumSpinner),
                ]
            }
            phase = .shrinking
            clearFlags()
            return [
                .release(fades: true, announces: false),
                .shrinkSlot,
                .schedule(.shrink),
            ]
        case (.minimumSpinner, .spinning(false)):
            guard ready else {
                phase = .spinning(minimumElapsed: true)
                return []
            }
            phase = .spinnerOut
            return [.hideSpinner(fade: timing.spinner.spinnerOut), .schedule(.spinnerOut)]
        case (.spinnerOut, .spinnerOut):
            let announces = spinnerWasShown
            phase = .shrinking
            clearFlags()
            return [
                .release(fades: true, announces: announces),
                .shrinkSlot,
                .schedule(.shrink),
            ]
        case (.shrink, .shrinking):
            if pendingReach {
                clearFlags(footerVisible: true)
                phase = .growing
                return [.growSlot, .schedule(.grow)]
            }
            clearFlags()
            phase = .collapsed
            return []
        default:
            return []
        }
    }

    /// Cancels the active choreography and closes the slot.
    ///
    /// - Returns: Effects needed to hide the footer and release any waiting content.
    public mutating func reset() -> [Effect] {
        guard phase != .collapsed else { return [] }
        let releases = ready
        phase = .collapsed
        clearFlags()
        var effects: [Effect] = [.hideSpinner(fade: .zero), .collapseSlot]
        if releases {
            effects.append(.release(fades: false, announces: false))
        }
        return effects
    }

    private mutating func clearFlags(footerVisible: Bool = false) {
        ready = false
        spinnerWasShown = false
        pendingReach = false
        self.footerVisible = footerVisible
    }
}
