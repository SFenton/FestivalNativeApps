import Foundation

/// Monotonic release-grace state shared by the passive UIKit rate owner.
@MainActor
struct UKPassiveNativeDragRateReleaseGrace {
    static let releaseGrace: TimeInterval = 0.1

    enum Event {
        case release(willDecelerate: Bool)
        case newContact
        case decelerationEnded
        case policy(allowsRelease: Bool)
    }

    private var expiresAt: TimeInterval?

    /// Applies a release, contact, deceleration or policy transition at a monotonic time.
    /// - Returns: Whether the release grace remains active after the transition.
    @discardableResult
    mutating func transition(_ event: Event, at now: TimeInterval) -> Bool {
        switch event {
        case let .release(willDecelerate):
            guard willDecelerate else {
                expiresAt = nil
                return false
            }
            if expiresAt.map({ now < $0 }) != true {
                expiresAt = now + Self.releaseGrace
            }
        case .newContact, .decelerationEnded:
            expiresAt = nil
        case let .policy(allowsRelease):
            if !allowsRelease { expiresAt = nil }
        }
        guard let expiresAt, now < expiresAt else {
            self.expiresAt = nil
            return false
        }
        return true
    }

    /// Returns the remaining grace duration for scheduling its cancellable expiry.
    func remaining(at now: TimeInterval) -> TimeInterval? {
        guard let expiresAt, now < expiresAt else { return nil }
        return expiresAt - now
    }
}
