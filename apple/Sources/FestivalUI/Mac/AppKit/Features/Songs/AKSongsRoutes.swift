#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Songs routes

/// The native Mac Songs and Item Shop feature factory.
@MainActor
enum AKSongsRoutes {
    /// - Parameters:
    ///   - route: The requested pushed route.
    ///   - context: The owning section's shared session.
    /// - Returns: The Item Shop controller, or nil for another feature.
    static func make(_ route: AppRoute, context: AKContext) -> NSViewController? {
        if case .shop = route { return root(for: .shop, context: context) }
        return nil
    }

    /// - Parameters:
    ///   - section: The selected root section.
    ///   - context: The owning section's shared session.
    /// - Returns: The Songs or Item Shop root, or nil for another feature.
    static func root(for section: FestivalSection, context: AKContext) -> NSViewController? {
        switch section {
        case .songs: AKSongsViewController(context: context, preferences: PagePreferenceStore(defaults: context.model.preferences))
        case .shop: AKShopViewController(context: context, preferences: PagePreferenceStore(defaults: context.model.preferences))
        default: nil
        }
    }
}
#endif
