#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Observation

// MARK: - Shared feature context

/// A renderer-independent session and shell seam for every native Mac feature.
@MainActor @Observable
final class AKContext {
    let model: MacAppModel
    var session: FestivalSession { model.session }
    @ObservationIgnored weak var navigator: (any AKNavigating)?
    let section: FestivalSection
    var visibleInstruments: Set<Instrument>
    @ObservationIgnored var surface: AKSurface

    /// - Parameters:
    ///   - model: The one process-wide Mac model.
    ///   - navigator: The active shell, retained by its window controller.
    ///   - section: The section that owns this feature.
    ///   - visibleInstruments: The charts currently enabled in Settings.
    ///   - surface: The presentation surface used by this feature.
    init(
        model: MacAppModel, navigator: (any AKNavigating)?, section: FestivalSection = .songs,
        visibleInstruments: Set<Instrument>? = nil, surface: AKSurface = .page
    ) {
        self.model = model
        self.navigator = navigator
        self.section = section
        self.visibleInstruments = visibleInstruments ?? FestivalLaunchResets.visibleInstruments(in: model.preferences)
        self.surface = surface
    }

    /// - Parameter surface: A new presentation surface.
    /// - Returns: A context sharing the same model and navigator.
    func with(surface: AKSurface) -> AKContext {
        AKContext(
            model: model, navigator: navigator, section: section,
            visibleInstruments: visibleInstruments, surface: surface
        )
    }
}

/// The native surface hosting a feature; it never changes the shared model.
enum AKSurface: Equatable {
    case page, trailingPane, sheet, popover, settingsWindow
}

/// The focus owner used to publish page commands and Quick Links.
enum AKColumn: Equatable {
    case leading, trailing
}

/// Where a native popover should be anchored; a menu remains a fallback for toolbar items.
enum AKPopoverAnchor {
    case toolbarItem(NSToolbarItem.Identifier)
    case view(NSView, NSRect)
}

/// The shell navigation and modal operations implemented once by Core.
@MainActor
protocol AKNavigating: AnyObject {
    var context: AKContext { get }
    func push(_ route: AppRoute)
    func pop()
    func select(_ section: FestivalSection)
    func replaceTop(with route: AppRoute)
    func selectDetail(_ route: AppRoute)
    @discardableResult func closeDetail() -> Bool
    func presentSheet(_ controller: NSViewController)
    func dismissSheet()
    func open(_ route: AppRoute, returningTo sheet: AKSheetsController)
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?)
    func showLicenses()
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor)
}

extension AKNavigating {
    /// - Parameters:
    ///   - route: The selected search result.
    ///   - sheet: The picker to dismiss before opening the result in the main window.
    func open(_ route: AppRoute, returningTo sheet: AKSheetsController) {
        sheet.closeSheet()
        push(route)
    }

    /// Opens Settings without changing the selected sidebar destination.
    /// - Parameter pane: The pane to show.
    func openSettings(_ pane: SettingsPane) { openSettings(pane, topic: nil) }

    /// Opens the shared search sheet.
    func openSearch() { presentSheet(AKSheets.search(context: context.with(surface: .sheet))) }

    /// Opens the shared profile selection sheet.
    func presentProfile() { presentSheet(AKSheets.profile(context: context.with(surface: .sheet))) }

    /// Opens the shared notifications sheet.
    func presentNotifications() { presentSheet(AKSheets.notifications(context: context.with(surface: .sheet))) }
}
#endif
