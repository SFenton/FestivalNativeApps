import Foundation
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - AllRivalsScreen

/// `/rivals/all?category=&mode=&rankBy=` — full rival list for one scope.
///
/// The web's `AllRivalsPage` takes independent `category`/`mode`/`rankBy` query
/// parameters; native `AppRoute.allRivals(scope:)` carries the same information as
/// one typed, `Hashable` `RivalScope` instead (`song`, `leaderboard` or `combo`).
enum AllRivalsScreen {

    // MARK: - Scope

    /// The scope's constituent instruments, resolved from their raw values.
    ///
    /// A `.song` scope with 2+ instruments is "Common Rivals" (an intersection,
    /// not a single list); everything else names exactly one queried scope.
    ///
    /// - Parameter scope: The list's scope.
    /// - Returns: The known instruments, in scope order.
    nonisolated static func instruments(for scope: RivalScope) -> [Instrument] {
        switch scope {
        case let .song(raw): raw.compactMap(Instrument.init(rawValue:))
        case let .leaderboard(raw, _): Instrument(rawValue: raw).map { [$0] } ?? []
        case let .combo(_, raw): raw.compactMap(Instrument.init(rawValue:))
        }
    }

    /// Whether a scope is "Common Rivals": a `.song` scope naming 2+ instruments.
    ///
    /// - Parameter scope: The list's scope.
    /// - Returns: True for the intersection of several per-instrument lists.
    nonisolated static func isCommon(_ scope: RivalScope) -> Bool {
        if case let .song(raw) = scope { return raw.count > 1 }
        return false
    }

    /// The page title: the navigation title (Back menus, the Mac window, VoiceOver)
    /// and the text of the in-list and bar titles.
    ///
    /// - Parameter scope: The list's scope.
    /// - Returns: e.g. "Lead Rivals", "Lead Leaderboard Rivals", "Common Rivals".
    nonisolated static func title(for scope: RivalScope) -> String {
        let first = instruments(for: scope).first?.label ?? ""
        switch scope {
        case .leaderboard:
            return "\(first) Leaderboard Rivals"
        case .song where isCommon(scope):
            return "Common Rivals"
        case .song:
            return "\(first) Rivals"
        case let .combo(token, _):
            let label = token == RivalCombo.proDrumsToken ? "Pro Drums Family" : "Combo"
            return "\(label) Rivals"
        }
    }

    /// The instrument whose icon leads the title: only a single-instrument list (song
    /// or leaderboard rivals). Common and Combo lists have no icon, like the web
    /// `AllRivalsPage` (`InstrumentHeader iconOnly` only when `isInstrument`).
    ///
    /// - Parameter scope: The list's scope.
    /// - Returns: The scope's one instrument, or nil.
    nonisolated static func titleInstrument(for scope: RivalScope) -> Instrument? {
        switch scope {
        case .song where isCommon(scope), .combo:
            nil
        case .song, .leaderboard:
            instruments(for: scope).first
        }
    }

}

// MARK: - Direction buckets

/// The two semantic All Rivals buckets, always presented Ahead before Behind.
enum AllRivalsBucketSection: CaseIterable, Hashable, Sendable {
    case ahead
    case behind

    /// Stable Quick Links and section identifier.
    var id: String {
        switch self {
        case .ahead: "ahead"
        case .behind: "behind"
        }
    }

    /// Title Case section heading; spoken row prose remains lowercase.
    var title: String {
        switch self {
        case .ahead: "Ahead"
        case .behind: "Behind"
        }
    }

    /// The list side represented by this bucket.
    var direction: RivalDirection {
        switch self {
        case .ahead: .above
        case .behind: .below
        }
    }

    /// Native Quick Links metadata.
    var quickLink: QuickLinkSection {
        QuickLinkSection(id: id, title: title, icon: .system(symbol))
    }

    private var symbol: String {
        switch self {
        case .ahead: "arrow.up"
        case .behind: "arrow.down"
        }
    }
}

/// One non-empty semantic bucket of All Rivals rows.
struct AllRivalsBucket<Row>: Identifiable, Hashable where Row: Hashable {
    let section: AllRivalsBucketSection
    let rows: [Row]

    var id: String { section.id }

    /// Splits rows into non-empty Ahead/Behind buckets in canonical order.
    ///
    /// - Parameters:
    ///   - rows: Loaded rows in any order.
    ///   - direction: Extracts the row's wire side.
    /// - Returns: Populated buckets, Ahead then Behind.
    static func group(_ rows: [Row], direction: (Row) -> RivalDirection) -> [Self] {
        AllRivalsBucketSection.allCases.compactMap { section in
            let selected = rows.filter { direction($0) == section.direction }
            return selected.isEmpty ? nil : Self(section: section, rows: selected)
        }
    }

    /// Quick Links are inert with fewer than two semantic sections.
    static func quickLinks(_ buckets: [Self]) -> [QuickLinkSection] {
        guard buckets.count >= 2 else { return [] }
        return buckets.map(\.section.quickLink)
    }
}

/// Type-erased row so one list can render either `RivalSummary` or
/// `LeaderboardRivalSummary` rows without duplicating the screen body.
struct AllRivalsRow: Identifiable, Hashable {
    let accountId: String
    let displayName: String?
    let direction: RivalDirection

    init(_ rival: RivalSummary, direction: RivalDirection) {
        accountId = rival.accountId
        displayName = rival.displayName
        self.direction = direction
    }

    init(_ rival: LeaderboardRivalSummary, direction: RivalDirection) {
        accountId = rival.accountId
        displayName = rival.displayName
        self.direction = direction
    }

    var id: String { accountId }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.accountId == rhs.accountId && lhs.displayName == rhs.displayName
            && lhs.direction == rhs.direction
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(accountId)
        hasher.combine(displayName)
        hasher.combine(direction)
    }
}
