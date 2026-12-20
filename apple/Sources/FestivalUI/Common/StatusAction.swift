import FestivalCore

/// A canonical status action, including a direct route to Sync Settings.
enum StatusAction {
    case retry(() -> Void)
    case custom(title: String, identifier: String, handler: () -> Void)
    case none

    var title: String? {
        switch self { case .retry: "Retry"; case let .custom(title, _, _): title; case .none: nil }
    }

    var identifier: String? {
        switch self { case .retry: "fst.service-status.retry"; case let .custom(_, identifier, _): identifier; case .none: nil }
    }

    var handler: (() -> Void)? {
        switch self { case let .retry(handler), let .custom(_, _, handler): handler; case .none: nil }
    }

    /// An explicit `.none` suppresses Retry; nil preserves the normal Retry action.
    static func offline(_ issue: ServiceIssue, openSettings: @escaping (SyncSettingsFocusRequest) -> Void,
                        onViewTop: (() -> Void)?) -> StatusAction? {
        guard case let .offlineUnavailable(state) = issue else { return nil }
        switch state {
        case let .sync(availability) where availability.showsOpenSettings:
            return .custom(title: availability.ctaTitle, identifier: OfflineSyncAccessibility.settings) {
                openSettings(availability.settingsFocusRequest)
            }
        case let .beyondTopN(limit, _, _):
            guard let onViewTop else { return StatusAction.none }
            return .custom(title: "View Top \(limit)", identifier: "fst.offline.boundary.view-top", handler: onViewTop)
        case .sync, .publicationMismatchPaused, .profileDetailRequiresConnection: return StatusAction.none
        case .onlineOnly: return nil
        }
    }
}

extension StatusAction: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title && lhs.identifier == rhs.identifier
    }
}
