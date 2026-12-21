#if os(macOS)
import AppKit
import FestivalAppSupport

// MARK: - Routes

/// The native Mac Profile, Statistics and Bands route owner.
@MainActor
enum AKProfileRoutes {
    /// - Parameters:
    ///   - route: The route to open.
    ///   - context: The owning section's shared context.
    /// - Returns: A controller for a Profile-lane route, otherwise nil.
    static func make(_ route: AppRoute, context: AKContext) -> NSViewController? {
        switch route {
        case let .player(id, name):
            AKPlayerProfileController(context: context, accountId: id, displayName: name)
        case let .playerBands(id, name, group):
            AKPlayerBandsController(context: context, accountId: id, displayName: name, group: group)
        case .bands:
            AKBandsController(context: context)
        case let .band(id, name, type, key):
            AKBandDetailController(context: context, bandId: id, name: name, bandType: type, teamKey: key)
        case .statistics:
            AKPlayerProfileController(context: context, accountId: nil, displayName: nil, statistics: true)
        default:
            nil
        }
    }

    /// - Parameters:
    ///   - section: The root section.
    ///   - context: The section's shared context.
    /// - Returns: The Statistics root, or nil for other sections.
    static func root(for section: FestivalSection, context: AKContext) -> NSViewController? {
        section == .statistics ? AKPlayerProfileController(context: context, accountId: nil, displayName: nil, statistics: true) : nil
    }
}
#endif
