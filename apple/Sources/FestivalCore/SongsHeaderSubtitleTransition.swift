import Foundation

// MARK: - Songs header subtitle transition

/// A pure, clock-independent state machine for the Songs navigation subtitle.
///
/// Call ``advance(now:)`` after an animation boundary or a scheduled hold and apply
/// ``Phase`` to the renderer. The text exposed by ``displayedSubtitle`` is frozen
/// throughout ``Phase/subtitleOut`` so it cannot change halfway through a fade.
public struct SongsHeaderSubtitleTransition: Equatable, Sendable {
    public enum Phase: String, Equatable, Sendable {
        case hidden
        case subtitle
        case subtitleOut
        case spinner
        case spinnerOut
    }

    public enum Status: Int, Equatable, Sendable {
        /// The catalogue is loading for the first time or retrying after a failure.
        case loading = 0
        case filtering = 1
        case updating = 2
        case refreshing = 3

        public var text: String {
            switch self {
            case .loading: "Loading Songs…"
            case .filtering: "Filtering Songs…"
            case .updating: "Updating Songs…"
            case .refreshing: "Refreshing Songs…"
            }
        }
    }

    public static let subtitleOutMilliseconds = 150
    public static let spinnerInMilliseconds = 150
    public static let minimumSpinnerMilliseconds = 400
    public static let subtitleInMilliseconds = 250
    public static let firstRevealMilliseconds = 400
    public static let standaloneSpinnerOutMilliseconds = 200
    public static let publicationSpinnerOutMilliseconds = 500

    public private(set) var phase: Phase
    public private(set) var displayedSubtitle: String?
    public private(set) var pendingSubtitle: String?
    public private(set) var status: Status?
    public private(set) var isWorkPending = false
    /// Monotonically incremented only when work begins, cancels, hides, or first reveals.
    public private(set) var revision: Int = 0
    /// Monotonically incremented on every state change (including timed phase advances) for UI observers.
    public private(set) var stateVersion: Int = 0
    public private(set) var subtitleFadeMilliseconds: Int = 0
    public private(set) var spinnerOutMilliseconds: Int = Self.standaloneSpinnerOutMilliseconds

    private var phaseStartedAt: Duration = .zero
    private var spinnerStartedAt: Duration?
    private var revealReady = false
    private var hidesAtEnd = false

    public init() {
        phase = .hidden
    }

    /// Publishes the first loaded subtitle without showing a header spinner.
    public mutating func revealFirst(
        _ subtitle: String,
        now: Duration = .zero,
        cold: Bool = true
    ) {
        guard phase == .hidden else { return }
        phase = .subtitle
        displayedSubtitle = subtitle
        pendingSubtitle = subtitle
        status = nil
        isWorkPending = false
        revealReady = false
        hidesAtEnd = false
        subtitleFadeMilliseconds = cold ? Self.firstRevealMilliseconds : Self.subtitleInMilliseconds
        phaseStartedAt = now
        revision += 1
        stateVersion += 1
    }

    /// Starts or updates work, retaining the currently drawn subtitle while it fades.
    @discardableResult
    public mutating func begin(
        _ newStatus: Status,
        pendingSubtitle: String?,
        isWorkPending: Bool = true,
        now: Duration = .zero,
        spinnerOutMilliseconds: Int = Self.standaloneSpinnerOutMilliseconds
    ) -> Int {
        revision += 1
        stateVersion += 1
        self.pendingSubtitle = pendingSubtitle
        self.isWorkPending = isWorkPending
        if let status, status.rawValue > newStatus.rawValue {
            // A lower-priority continuation must not erase refresh/publication context.
        } else {
            status = newStatus
        }
        self.spinnerOutMilliseconds = max(0, spinnerOutMilliseconds)
        hidesAtEnd = pendingSubtitle == nil
        revealReady = false

        switch phase {
        case .hidden:
            // Nothing is drawn yet, so show the status spinner immediately. This also
            // keeps work that starts while hidden (publication rollover) from locking
            // the header out until the next first reveal.
            phase = .spinner
            displayedSubtitle = nil
            phaseStartedAt = now
            spinnerStartedAt = now
        case .subtitle:
            phase = .subtitleOut
            phaseStartedAt = now
            subtitleFadeMilliseconds = Self.subtitleOutMilliseconds
        case .spinnerOut:
            phase = .spinner
            phaseStartedAt = now
            spinnerStartedAt = now
        case .subtitleOut, .spinner:
            break
        }
        return revision
    }

    /// Hides the subtitle cleanly (e.g. on error or invalid saved filter) without showing a spinner.
    public mutating func hide(now: Duration = .zero) {
        guard phase != .hidden else { return }
        revision += 1
        stateVersion += 1
        pendingSubtitle = nil
        isWorkPending = false
        revealReady = true
        hidesAtEnd = true
        switch phase {
        case .hidden:
            break
        case .subtitle:
            status = nil
            phase = .subtitleOut
            phaseStartedAt = now
            subtitleFadeMilliseconds = Self.subtitleOutMilliseconds
        case .subtitleOut:
            status = nil
        case .spinner:
            phase = .spinnerOut
            phaseStartedAt = now
        case .spinnerOut:
            break
        }
    }

    /// Cancels work that has not reached the spinner yet, avoiding a one-frame spinner.
    public mutating func cancel(_ settledSubtitle: String?, now: Duration = .zero) {
        guard phase == .subtitleOut || phase == .spinner else { return }
        if phase == .spinner {
            finishWork(settledSubtitle, revealReady: true, now: now)
            return
        }
        revision += 1
        stateVersion += 1
        isWorkPending = false
        revealReady = false
        hidesAtEnd = false
        status = nil
        pendingSubtitle = settledSubtitle
        displayedSubtitle = settledSubtitle
        phase = settledSubtitle == nil ? .hidden : .subtitle
        subtitleFadeMilliseconds = Self.subtitleInMilliseconds
        phaseStartedAt = now
    }

    /// Finishes work for a revision, optionally waiting for the list reveal gate.
    public mutating func finishWork(
        _ settledSubtitle: String?,
        revision expectedRevision: Int? = nil,
        revealReady: Bool = true,
        now: Duration = .zero
    ) {
        if let expectedRevision, expectedRevision != revision { return }
        pendingSubtitle = settledSubtitle
        isWorkPending = false
        hidesAtEnd = settledSubtitle == nil
        self.revealReady = revealReady
        stateVersion += 1
        advance(now: now)
    }

    /// Remaining milliseconds until the next scheduled transition, or `nil` when idle/waiting on work.
    public func nextDelayMilliseconds(now: Duration, reduceMotion: Bool = false) -> Int? {
        func remaining(since start: Duration, targetMs: Int) -> Int {
            let elapsed = now - start
            let target = Duration.milliseconds(targetMs)
            guard elapsed < target else { return 0 }
            let diff = target - elapsed
            let ms = Int(diff.components.seconds) * 1000
                + Int((diff.components.attoseconds + 999_999_999_999_999) / 1_000_000_000_000_000)
            return max(0, ms)
        }
        switch phase {
        case .hidden, .subtitle:
            return nil
        case .subtitleOut:
            return remaining(since: phaseStartedAt, targetMs: reduceMotion ? 0 : Self.subtitleOutMilliseconds)
        case .spinner:
            guard !isWorkPending, revealReady, let spinnerStartedAt else { return nil }
            return remaining(since: spinnerStartedAt, targetMs: Self.minimumSpinnerMilliseconds)
        case .spinnerOut:
            return remaining(since: phaseStartedAt, targetMs: reduceMotion ? 0 : spinnerOutMilliseconds)
        }
    }

    /// Advances completed fades and the minimum spinner hold.
    public mutating func advance(now: Duration, reduceMotion: Bool = false) {
        let fade: (Int) -> Duration = { .milliseconds(reduceMotion ? 0 : $0) }
        switch phase {
        case .hidden:
            return
        case .subtitleOut:
            guard now - phaseStartedAt >= fade(Self.subtitleOutMilliseconds) else { return }
            if hidesAtEnd && status == nil {
                phase = .hidden
                displayedSubtitle = nil
                pendingSubtitle = nil
                subtitleFadeMilliseconds = 0
                hidesAtEnd = false
            } else {
                phase = .spinner
                spinnerStartedAt = now
            }
            phaseStartedAt = now
        case .spinner:
            guard !isWorkPending, revealReady, let spinnerStartedAt,
                  now - spinnerStartedAt >= .milliseconds(Self.minimumSpinnerMilliseconds) else { return }
            phase = .spinnerOut
            phaseStartedAt = now
        case .spinnerOut:
            guard now - phaseStartedAt >= fade(spinnerOutMilliseconds) else { return }
            status = nil
            displayedSubtitle = pendingSubtitle
            if let pendingSubtitle {
                phase = .subtitle
                displayedSubtitle = pendingSubtitle
                subtitleFadeMilliseconds = Self.subtitleInMilliseconds
            } else {
                phase = .hidden
                displayedSubtitle = nil
                subtitleFadeMilliseconds = 0
            }
            phaseStartedAt = now
            hidesAtEnd = false
        case .subtitle:
            return
        }
        stateVersion += 1
    }
}
