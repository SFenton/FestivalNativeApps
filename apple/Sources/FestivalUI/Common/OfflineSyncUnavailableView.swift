import SwiftUI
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
}

/// The shared offline outcome; never an empty state or a page-local component.
struct OfflineSyncUnavailableView: View {
    enum Placement { case page, inline }
    let availability: OfflineSyncAvailability
    var placement: Placement = .page
    @Environment(\.openSyncSettings) private var openSyncSettings

    var body: some View {
        let action: StatusAction = availability.showsOpenSettings
            ? .custom(title: availability.ctaTitle, identifier: OfflineSyncAccessibility.settings) {
                openSyncSettings?(availability.settingsFocusRequest)
            } : .none
        switch placement {
        case .page:
            ServiceStatusView(.other(message: availability.summarySentence), title: availability.title, systemImage: availability.symbolName,
                retry: {}, message: availability.summarySentence, action: action, titleIdentifier: OfflineSyncAccessibility.title,
                messageIdentifier: OfflineSyncAccessibility.message)
        case .inline:
            ServiceStatusInline(.other(message: availability.summarySentence), scope: availability.surface.rawValue,
                fallbackTitle: availability.title, retry: {}, message: availability.summarySentence, action: action,
                systemImage: availability.symbolName, titleIdentifier: OfflineSyncAccessibility.title,
                messageIdentifier: OfflineSyncAccessibility.message)
        }
    }
}
