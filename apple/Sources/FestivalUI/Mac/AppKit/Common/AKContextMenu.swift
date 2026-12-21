#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Row context menus

/// The typed actions shared by native song and player rows. A menu never activates its row.
enum AKContextMenu: Equatable {
    case song(Song, chart: Instrument?, hasPlayer: Bool)
    case player(accountId: String, displayName: String?)
    case shop(song: Song?, url: URL)

    /// One menu command, separate from rendering and from the row's primary action.
    enum Action: Equatable {
        case openSong(Song)
        case copyTitle(String)
        case leaderboard(Song, Instrument)
        case history(Song, Instrument)
        case profile(String, String?)
        case bands(String, String?)
        case copyName(String)
        case shopSong(Song)
        case openShop(URL)

        var title: String {
            switch self {
            case .openSong: "Open Song"
            case .copyTitle: "Copy Title"
            case let .leaderboard(_, chart): "\(chart.label) Leaderboard"
            case let .history(_, chart): "\(chart.label) Score History"
            case .profile: "View Profile"
            case .bands: "View Bands"
            case .copyName: "Copy Name"
            case .shopSong: "View Song Details"
            case .openShop: "Open Official Item Shop"
            }
        }

        var identifier: String {
            switch self {
            case .openSong: "fst.context-menu.song.open"
            case .copyTitle: "fst.context-menu.song.copy"
            case .leaderboard: "fst.context-menu.song.leaderboard"
            case .history: "fst.context-menu.song.history"
            case .profile: "fst.context-menu.player.profile"
            case .bands: "fst.context-menu.player.bands"
            case .copyName: "fst.context-menu.player.copy"
            case .shopSong: "fst.context-menu.shop.song"
            case .openShop: "fst.context-menu.shop.open"
            }
        }

        /// - Parameters:
        ///   - navigator: The active shell; list-detail routes fall back to a push when ineligible.
        ///   - copy: The text writer (the general pasteboard in the application).
        ///   - openURL: The official Shop URL handler.
        @MainActor
        func perform(navigator: (any AKNavigating)?, copy: (String) -> Void, openURL: (URL) -> Void) {
            switch self {
            case let .openSong(song): navigator?.selectDetail(.songDetail(song))
            case let .copyTitle(text), let .copyName(text): copy(text)
            case let .leaderboard(song, chart): navigator?.selectDetail(.songLeaderboard(song, chart, 1))
            case let .history(song, chart): navigator?.selectDetail(.playerHistory(song, chart))
            case let .profile(account, name): navigator?.selectDetail(.player(accountId: account, displayName: name))
            case let .bands(account, name): navigator?.push(.playerBands(accountId: account, displayName: name))
            case let .shopSong(song): navigator?.push(.songDetail(song))
            case let .openShop(url): openURL(url)
            }
        }
    }

    /// The ordered native menu groups; an absent chart, player or name omits its actions.
    var groups: [[Action]] {
        switch self {
        case let .song(song, chart, hasPlayer):
            var groups: [[Action]] = [[.openSong(song), .copyTitle(song.title)]]
            if let chart {
                var actions: [Action] = [.leaderboard(song, chart)]
                if hasPlayer { actions.append(.history(song, chart)) }
                groups.append(actions)
            }
            return groups
        case let .player(account, name):
            var actions: [Action] = [.profile(account, name), .bands(account, name)]
            if let name, !name.isEmpty { actions.append(.copyName(name)) }
            return [actions]
        case let .shop(song, url):
            return [(song.map { [Action.shopSong($0)] } ?? []) + [.openShop(url)]]
        }
    }

    /// - Parameters:
    ///   - navigator: The shell that owns routing, not retained by the menu.
    ///   - copy: The clipboard writer.
    ///   - openURL: The official URL opener.
    /// - Returns: A native menu with typed, target-owned commands.
    @MainActor
    func menu(navigator: (any AKNavigating)?, copy: @escaping (String) -> Void = { MacCopyPolicy.copy($0) },
              openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (index, group) in groups.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            for action in group { menu.addItem(AKContextMenuItem(action, navigator: navigator, copy: copy, openURL: openURL)) }
        }
        return menu
    }

    /// - Parameters:
    ///   - menu: The menu for this target.
    ///   - view: The native target view.
    ///   - event: The originating mouse event, if any.
    @MainActor
    static func present(_ menu: NSMenu, on view: NSView, event: NSEvent? = nil) {
        if let event { NSMenu.popUpContextMenu(menu, with: event, for: view) }
        else { menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.minX, y: view.bounds.minY), in: view) }
    }
}

/// The item retains its action; AppKit's menu item target is not the owner of a separate closure object.
@MainActor
private final class AKContextMenuItem: NSMenuItem {
    private let command: AKContextMenu.Action
    private weak var navigator: (any AKNavigating)?
    private let copy: (String) -> Void
    private let openURL: (URL) -> Void

    init(_ command: AKContextMenu.Action, navigator: (any AKNavigating)?,
         copy: @escaping (String) -> Void, openURL: @escaping (URL) -> Void) {
        self.command = command
        self.navigator = navigator
        self.copy = copy
        self.openURL = openURL
        super.init(title: command.title, action: #selector(invoke), keyEquivalent: "")
        target = self
        identifier = NSUserInterfaceItemIdentifier(command.identifier)
        setAccessibilityIdentifier(command.identifier)
        setAccessibilityLabel(command.title)
        isEnabled = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @objc private func invoke() { command.perform(navigator: navigator, copy: copy, openURL: openURL) }
}
#endif
