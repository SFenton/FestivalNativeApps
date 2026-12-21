#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Settings routes

/// Native Mac Settings, topics and licenses. Settings itself is a window, not a sidebar row.
@MainActor
enum AKSettingsRoutes {
    /// - Parameters:
    ///   - route: The requested route.
    ///   - context: The one shared session and navigator.
    ///   - preferences: The Settings window's preference domain.
    /// - Returns: The Settings route, or nil for another lane.
    static func make(_ route: AppRoute, context: AKContext, preferences: UserDefaults = .standard) -> NSViewController? {
        switch route {
        case .licenses: return AKLicensesController(context: context)
        case let .settingsTopic(topic):
            if topic == .privacyPolicy { return AKPrivacyController(context: context) }
            return AKSettingsViewController(context: context, pane: pane(for: topic), topic: topic, preferences: preferences)
        default: return nil
        }
    }

    /// - Parameters:
    ///   - section: The selected section.
    ///   - context: The one shared session and navigator.
    /// - Returns: A Settings root only for `.settings`.
    static func root(for section: FestivalSection, context: AKContext) -> NSViewController? {
        guard section == .settings else { return nil }
        return AKSettingsViewController(context: context, pane: .general)
    }

    /// - Parameters:
    ///   - pane: The pane to restore or select.
    ///   - context: The shared session and navigator.
    ///   - preferences: The Settings window's preference domain.
    /// - Returns: The native pane controller.
    static func settings(_ pane: SettingsPane, context: AKContext, preferences: UserDefaults = .standard) -> NSViewController {
        AKSettingsViewController(context: context, pane: pane, preferences: preferences)
    }

    /// The explicit deep link stays in its corresponding Mac pane, rather than changing the
    /// main window's selected destination. `showLicenses()` owns the About navigation.
    static func pane(for topic: SettingsTopic) -> SettingsPane {
        switch topic {
        case .appSettings, .accessibility, .itemShop, .leaderboard: .general
        case .syncSettings: .sync
        case .songRowOrder, .instruments, .metadata: .songs
        case .scoreAndPath, .paths: .paths
        case .version, .privacyPolicy: .about
        case .serviceInfo: .service
        case .firstRun: .guides
        }
    }
}
#endif
