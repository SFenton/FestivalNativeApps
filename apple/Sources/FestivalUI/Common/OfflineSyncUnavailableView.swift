import SwiftUI
import FestivalCore

/// The shared offline outcome; never an empty state or a page-local component.
struct OfflineSyncUnavailableView: View {
    enum Placement { case page, inline }
    let availability: OfflineSyncAvailability
    var placement: Placement = .page
    @Environment(\.openSyncSettings) private var openSyncSettings

    var body: some View {
        switch placement {
        case .page:
            ServiceStatusView(.offlineUnavailable(.sync(availability)), title: availability.title, retry: {})
        case .inline:
            ServiceStatusInline(.offlineUnavailable(.sync(availability)), scope: availability.surface.rawValue, retry: {})
        }
    }
}
