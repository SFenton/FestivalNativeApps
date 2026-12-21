import Foundation
import FestivalCore

// MARK: - PlayerProfileContent

/// Loading, syncing, error and available states for one player-profile read.
enum PlayerProfilePhase {
    case loading
    case syncing
    case available(PlayerProfilePayload)
    case failed(ServiceIssue)

    /// The phase that may be drawn for `accountId`.
    ///
    /// An identity that survives an account change (for example Statistics after a
    /// profile switch) must not draw the previous account's validated payload under
    /// the new identity while its replacement read is pending.
    ///
    /// - Parameter accountId: Account the view currently represents.
    /// - Returns: `self`, or `.loading` when the payload belongs to another account.
    func shown(for accountId: String) -> PlayerProfilePhase {
        if case let .available(payload) = self,
           payload.profile.accountId.caseInsensitiveCompare(accountId) != .orderedSame {
            return .loading
        }
        return self
    }
}

/// Why Select/Switch is paused for a viewed player, shown above the page content.
enum PlayerProfileIdentityNotice: Equatable {
    /// The read's publication differs from the session's current one.
    case publicationChanged

    /// The notice to show for a read, if any.
    ///
    /// - Parameters:
    ///   - isSelected: Whether the shown account is the selected player.
    ///   - payloadPublicationId: Publication proven by the profile read, if any.
    ///   - sessionPublicationId: Publication the session currently observes.
    /// - Returns: The pause reason, or nil when selection is not paused (or the
    ///   player is already selected).
    static func notice(
        isSelected: Bool, payloadPublicationId: Int?, sessionPublicationId: Int?
    ) -> PlayerProfileIdentityNotice? {
        if isSelected { return nil }
        guard let payloadPublicationId else { return nil }
        return payloadPublicationId == sessionPublicationId ? nil : .publicationChanged
    }

    /// Readable explanation of the pause.
    var message: String {
        switch self {
        case .publicationChanged: "Published scores changed. Reload this page before selecting."
        }
    }

    /// UI-test identifier of the notice text.
    var accessibilityIdentifier: String {
        switch self {
        case .publicationChanged: "fst.player.preview-changed"
        }
    }
}
