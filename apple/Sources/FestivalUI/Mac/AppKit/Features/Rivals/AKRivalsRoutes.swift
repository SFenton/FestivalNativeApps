#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Native routes

/// The Rivals, Compete and Suggestions native Mac route family.
@MainActor
enum AKRivalsRoutes {
    /// - Parameters:
    ///   - route: The requested route.
    ///   - context: The one shared model and navigator.
    /// - Returns: The native controller, or nil for another lane.
    static func make(_ route: AppRoute, context: AKContext) -> NSViewController? {
        switch route {
        case .rivals: AKRivalsController(context: context)
        case let .allRivals(scope): AKAllRivalsController(context: context, scope: scope)
        case let .rivalDetail(rivalId, name, scope): AKRivalDetailController(context: context, rivalId: rivalId, name: name, scope: scope)
        case let .rivalry(rivalId, mode, name, scope): AKRivalryController(context: context, rivalId: rivalId, mode: mode, name: name, scope: scope)
        case .compete: AKCompeteController(context: context)
        case .suggestions: AKSuggestionsController(context: context)
        default: nil
        }
    }

    /// - Parameters:
    ///   - section: The selected sidebar section.
    ///   - context: The section's shared context.
    /// - Returns: The native root for a section this lane owns.
    static func root(for section: FestivalSection, context: AKContext) -> NSViewController? {
        switch section {
        case .rivals: AKRivalsController(context: context)
        case .compete: AKCompeteController(context: context)
        case .suggestions: AKSuggestionsController(context: context)
        default: nil
        }
    }

    /// - Parameter context: The presenting page's context.
    /// - Returns: The native Find Rival sheet.
    static func findRival(context: AKContext) -> NSViewController { AKFindRivalController(context: context) }

    /// - Parameters:
    ///   - applied: The saved filter.
    ///   - instruments: The charts currently enabled in Settings.
    ///   - context: The active shell and shared session.
    ///   - change: Saves each live change.
    /// - Returns: A native Suggestions filter sheet.
    static func suggestionsFilter(applied: SuggestionFilterSettings, instruments: [Instrument],
                                  context: AKContext, change: @escaping (SuggestionFilterSettings) -> Void) -> NSViewController {
        AKSuggestionsFilterController(applied: applied, instruments: instruments, context: context, change: change)
    }
}

/// The data adapter for shared-song and leaderboard rival rows.
struct AKRivalsRow: Hashable {
    let accountId: String
    let name: String?
    let ahead: Int
    let behind: Int
    let direction: RivalDirection

    /// - Parameters:
    ///   - rival: A wire row from either rival list endpoint.
    ///   - direction: The wire list this row came from.
    init(_ rival: any RivalRowDisplayable, direction: RivalDirection) {
        accountId = rival.accountId
        name = rival.displayName
        ahead = rival.behindCount
        behind = rival.aheadCount
        self.direction = direction
    }

    /// - Parameter limit: The preview count; nil returns the entire list.
    /// - Returns: The two semantic lists, in web order.
    static func rows(_ response: RivalsListResponse, limit: Int? = nil) -> [AKRivalsRow] {
        rows(above: response.above, below: response.below, limit: limit)
    }

    /// - Parameter limit: The preview count; nil returns the entire list.
    /// - Returns: The two semantic lists, in web order.
    static func rows(_ response: LeaderboardRivalsListResponse, limit: Int? = nil) -> [AKRivalsRow] {
        rows(above: response.above, below: response.below, limit: limit)
    }

    /// - Parameters:
    ///   - above: The service's above list.
    ///   - below: The service's below list.
    ///   - limit: Optional preview count per direction.
    /// - Returns: The rows in their native reading order.
    static func rows<R: RivalRowDisplayable>(above: [R], below: [R], limit: Int? = nil) -> [AKRivalsRow] {
        let above = limit.map { Array(above.prefix($0)) } ?? above
        let below = limit.map { Array(below.prefix($0)) } ?? below
        return above.map { Self($0, direction: .above) } + below.map { Self($0, direction: .below) }
    }

    /// - Parameters:
    ///   - scope: The scope that produced the row.
    ///   - navigator: The navigator receiving a detail selection.
    ///   - split: Whether to select a detail in the on-demand trailing pane.
    /// - Returns: The native row, with the one canonical spoken label.
    @MainActor
    func item(scope: RivalScope, navigator: (any AKNavigating)?, split: Bool) -> AKRivalsItem {
        let copy = RivalRowCopy(name: name, behindCount: ahead, aheadCount: behind)
        let route = AppRoute.rivalDetail(rivalId: accountId, name: name, scope: scope)
        return AKRivalsItem("fst.rivals.row.\(accountId)", title: copy.name,
                            detail: "\(copy.aheadPill)   \(copy.behindPill)", label: copy.accessibilityLabel,
                            symbol: "person.crop.circle", action: { [weak navigator] in
                                if split { navigator?.selectDetail(route) } else { navigator?.push(route) }
                            }, status: direction == .above ? -1 : 1, selectionRoute: split ? route : nil, wraps: true,
                            pills: [.init(title: copy.aheadPill, status: 1), .init(title: copy.behindPill, status: -1)])
    }
}

/// Native Mac instrument order and the same saved chart switches as the renderer-independent settings.
enum AKRivalsSettings {
    /// - Parameter settings: The Settings suite owning the visible-chart switches.
    /// - Returns: The Settings-visible charts in source order.
    static func instruments(in settings: UserDefaults) -> [Instrument] {
        let enabled = FestivalLaunchResets.visibleInstruments(in: settings)
        return Instrument.allCases.filter(enabled.contains)
    }

    /// - Returns: Whether experimental ranking metrics are enabled.
    static var experimentalRanks: Bool { experimentalRanks(in: .standard) }

    /// - Parameter settings: The Settings suite owning the experimental gate.
    /// - Returns: Whether experimental ranking metrics are enabled.
    static func experimentalRanks(in settings: UserDefaults) -> Bool {
        settings.object(forKey: ExperimentalRanks.storageKey) as? Bool ?? ExperimentalRanks.defaultValue
    }

    /// - Parameters:
    ///   - scope: The route's scope.
    /// - Returns: The actual instrument set used by a comparison.
    static func instruments(for scope: RivalScope) -> [Instrument] {
        switch scope {
        case let .song(raw), let .combo(_, raw): raw.compactMap(Instrument.init(rawValue:))
        case let .leaderboard(raw, _): Instrument(rawValue: raw).map { [$0] } ?? []
        }
    }
}
#endif
