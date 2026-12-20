import Foundation

/// Which visual state the reserved 24 pt navigation sync slot currently displays.
public enum SyncHeaderIndicatorMode: Equatable, Sendable {
    case hidden
    case syncing
    case offline
}

/// Debounced, persistent activity indication without a blink between domains.
public enum SyncActivityIndicatorTransition: Equatable, Sendable {
    case hidden
    case pendingReveal(since: Date)
    case visible(since: Date)
    /// The effective completion-grace start; it may precede reveal by 100 ms to enforce dwell.
    case lingering(since: Date)
    case fadingOut(since: Date)

    public static let fadeInDuration: TimeInterval = 0.15
    public static let minimumVisibleDuration: TimeInterval = 0.4
    public static let lingerDuration: TimeInterval = 0.5
    public static let fadeOutDuration: TimeInterval = 0.3

    /// Advance the state machine; the returned deadline is nil when no timer is needed.
    public func advance(isBusy: Bool, manual: Bool, forceHideImmediately: Bool,
                        reduceMotion: Bool, now: Date) -> (state: Self, nextDeadline: Date?) {
        if forceHideImmediately { return (.hidden, nil) }
        if isBusy {
            switch self {
            case .hidden: return manual ? (.visible(since: now), nil) : (.pendingReveal(since: now), now.addingTimeInterval(Self.fadeInDuration))
            case let .pendingReveal(since):
                if manual || now.timeIntervalSince(since) >= Self.fadeInDuration { return (.visible(since: now), nil) }
                return (self, since.addingTimeInterval(Self.fadeInDuration))
            case .visible: return (self, nil)
            case .lingering, .fadingOut: return (.visible(since: now), nil)
            }

        }
        switch self {
        case .hidden: return (.hidden, nil)
        case .pendingReveal: return (.hidden, nil)
        case let .visible(since):
            // The minimum dwell and completion grace overlap; a short run never adds
            // another 500 ms after its 400 ms minimum.
            let linger = max(now, since.addingTimeInterval(Self.minimumVisibleDuration - Self.lingerDuration))
            return (.lingering(since: linger), linger.addingTimeInterval(Self.lingerDuration))
        case let .lingering(since):
            let deadline = since.addingTimeInterval(Self.lingerDuration)
            if now < deadline {
                return (self, deadline)
            }
            return reduceMotion ? (.hidden, nil) : (.fadingOut(since: now), now.addingTimeInterval(Self.fadeOutDuration))
        case let .fadingOut(since):
            return reduceMotion || now.timeIntervalSince(since) >= Self.fadeOutDuration
                ? (.hidden, nil) : (self, since.addingTimeInterval(Self.fadeOutDuration))
        }
    }

    public var isVisible: Bool {
        switch self { case .hidden, .pendingReveal, .fadingOut: false; case .visible, .lingering: true }
    }
}

public typealias SyncActivityState = SyncActivityIndicatorTransition
