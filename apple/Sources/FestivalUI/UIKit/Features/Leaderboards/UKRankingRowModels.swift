#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// Visible leaderboard profile capability lookups, refreshed by the offline-data token.
@MainActor
final class UKLeaderboardProfileAccess {
    private let session: FestivalSession
    private let changed: () -> Void
    private var players: [String: Bool] = [:]
    private var bands: [String: Bool] = [:]
    private var token: SyncRefreshToken?
    private var task: Task<Void, Never>?
    private var playerIDs = Set<String>()
    private var bandIDs: [(String, BandType?, String)] = []

    init(session: FestivalSession, changed: @escaping () -> Void) { self.session = session; self.changed = changed }

    func allowsPlayer(_ id: String) -> Bool {
        session.dataRouter.connectivity != .offline || players[id] == true
    }

    func allowsBand(_ id: String, type: BandType?, team: String) -> Bool {
        session.dataRouter.connectivity != .offline || bands[Self.bandKey(id, type: type, team: team)] == true
    }

    private static func bandKey(_ id: String, type: BandType?, team: String) -> String { "\(type?.rawValue ?? ""):\(id.isEmpty ? team : id)" }

    func update(players: [String] = [], bands: [(String, BandType?, String)] = []) {
        let next = session.syncToken(for: [.offlineData])
        let players = Set(players).filter { !$0.isEmpty }
        if !players.isEmpty { playerIDs.formUnion(players) }
        if !bands.isEmpty { bandIDs += bands.filter { incoming in !bandIDs.contains { $0.0 == incoming.0 && $0.1 == incoming.1 && $0.2 == incoming.2 } } }
        if token == next, players.allSatisfy({ self.players[$0] != nil }),
           bands.allSatisfy({ self.bands[Self.bandKey($0.0, type: $0.1, team: $0.2)] != nil }) { return }
        if token != next { self.players.removeAll(); self.bands.removeAll() }
        token = next
        task?.cancel()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            var playerValues = self.players
            var bandValues = self.bands
            for id in self.playerIDs { playerValues[id] = await session.dataRouter.allowsProfile(id) }
            for (id, type, team) in self.bandIDs {
                let resolved: String?
                if !id.isEmpty { resolved = id }
                else if let type { resolved = await session.dataRouter.bandId(bandType: type, teamKey: team) }
                else { resolved = nil }
                let key = Self.bandKey(id, type: type, team: team)
                if let resolved { bandValues[key] = await session.dataRouter.allowsBand(resolved) }
                else { bandValues[key] = session.dataRouter.connectivity != .offline }
            }
            guard !Task.isCancelled else { return }
            if self.players != playerValues || self.bands != bandValues {
                self.players = playerValues; self.bands = bandValues
                self.changed()
            }
        }
    }
}

// MARK: - Ranking row models

/// Builds the values of an account or band rankings row from a rankings entry: the same
/// strings and spoken labels the SwiftUI ``AccountRankingRow`` and ``BandRankingRow`` draw.
@MainActor
enum UKRankingRowModels {
    /// An account row.
    ///
    /// - Parameters:
    ///   - entry: The rankings row.
    ///   - metric: The board's metric.
    ///   - isSelected: The selected player's own row (bold, "Your rank …" spoken).
    ///   - columns: The section's fitted columns.
    ///   - opensProfile: The row is its own link (false for the pinned footer, whose button is the action).
    /// - Returns: The row's model.
    static func account(
        entry: AccountRankingEntry, metric: RankingMetric, isSelected: Bool, columns: LeaderboardRowColumns?,
        opensProfile: Bool = true, allowsProfile: Bool = true
    ) -> UKRankingRowView.Model {
        let songs = entry.songsLabel(for: metric)
        let name = AccountRankingRow.displayName(entry)
        let rank = entry.rank(for: metric)
        return UKRankingRowView.Model(
            rank: rank, name: name, songs: songs,
            spokenSongs: RankingsCountText.spokenSongs(songs, fullCombos: metric == .fcrate),
            rating: RankingFormatting.rating(entry.ratingValue(for: metric), metric: metric),
            bayesian: entry.bayesianValue(for: metric).map(RankingFormatting.bayesian),
            emphasized: isSelected, showsChevron: entry.hasAccount && allowsProfile, columns: columns,
            identifier: opensProfile ? "fst.rankings.row.\(entry.id)" : "fst.rankings.footer-row.\(entry.id)",
            opensSomething: opensProfile && entry.hasAccount && allowsProfile,
            hint: opensProfile && (!entry.hasAccount || !allowsProfile) ? "Profile unavailable" : nil,
            spokenOverride: isSelected ? "Your rank, \(RankingFormatting.ordinal(rank)). \(name)." : nil
        )
    }

    /// A band row.
    ///
    /// - Parameters:
    ///   - entry: The band rankings row.
    ///   - metric: The board's band metric.
    ///   - columns: The section's fitted columns.
    /// - Returns: The row's model.
    static func band(entry: BandRankingEntry, metric: BandRankingMetric, columns: LeaderboardRowColumns?, allowsBand: Bool = true) -> UKRankingRowView.Model {
        let songs = entry.songsLabel(for: metric)
        return UKRankingRowView.Model(
            rank: entry.rank(for: metric), name: entry.membersLabel, songs: songs,
            spokenSongs: RankingsCountText.spokenSongs(songs, fullCombos: metric == .fcrate),
            rating: RankingFormatting.rating(entry.ratingValue(for: metric), metric: metric.asRankingMetric),
            bayesian: entry.bayesianValue(for: metric).map(RankingFormatting.bayesian),
            emphasized: false, showsChevron: allowsBand, columns: columns,
            identifier: "fst.band-rankings.row.\(entry.teamKey)", opensSomething: allowsBand
        )
    }

    /// The row wrapper for an account entry.
    ///
    /// - Parameters:
    ///   - model: The row's values.
    ///   - selectedBand: Draw the purple band.
    ///   - onTap: Opens the profile, or nil.
    static func row(_ model: UKRankingRowView.Model, selectedBand: Bool, onTap: (() -> Void)?) -> UKLeaderboardRow {
        UKLeaderboardRow(
            kind: .ranking, make: { UKRankingRowView() },
            apply: { ($0 as? UKRankingRowView)?.apply(model) },
            isSelectedBand: selectedBand, onTap: onTap
        )
    }

    // MARK: Songs column fit (#38)

    /// The width a section's widest rankings row needs with its songs column shown: the
    /// same columns, fonts, spacing and padding as ``UKRankingRowView`` with every name on
    /// one line (the SwiftUI `RankingRowWidthProbe`).
    ///
    /// - Parameters:
    ///   - columns: The section's fitted columns.
    ///   - names: Every row's name, bold for the selected player's.
    ///   - traits: The board's trait collection (text size).
    /// - Returns: The required width in points.
    static func requiredRowWidth(columns: LeaderboardRowColumns, names: [RankingRowName], traits: UITraitCollection) -> CGFloat {
        func width(_ text: String?, _ style: UIFont.TextStyle, bold: Bool, monospaced: Bool) -> CGFloat {
            guard let text else { return 0 }
            let font = UKFont.font(style, weight: bold ? .bold : nil, monospacedDigit: monospaced)
            return ceil((text as NSString).size(withAttributes: [.font: font]).width)
        }
        let nameWidth = names.map { width($0.name, .body, bold: $0.emphasized, monospaced: false) }.max() ?? 0
        let columnsWidth = width(columns.rankLabel, .body, bold: true, monospaced: true)
            + width(columns.songsLabel, .subheadline, bold: false, monospaced: true)
            + width(columns.ratingLabel, .body, bold: true, monospaced: true)
        let chevron: CGFloat = 13
        return UKLeaderboardMetrics.horizontalPadding * 2 + columnsWidth + nameWidth + chevron + UKLeaderboardMetrics.columnSpacing * 4
    }

    /// The columns with the songs column hidden when showing it would truncate a name.
    ///
    /// - Parameters:
    ///   - base: The section's fitted columns, nil while it has no rows.
    ///   - names: Every row's name.
    ///   - sectionWidth: The section's measured width.
    ///   - rowInset: Horizontal padding around each row.
    ///   - pageColumns: Columns of rows across the section.
    ///   - traits: The board's trait collection.
    static func fittingSongs(
        _ base: LeaderboardRowColumns?, names: [RankingRowName], sectionWidth: CGFloat, rowInset: CGFloat,
        pageColumns: Int, traits: UITraitCollection
    ) -> LeaderboardRowColumns? {
        guard let base else { return nil }
        let available = RankingSongsFit.rowWidth(section: sectionWidth, rowInset: rowInset, columns: pageColumns)
        let required = requiredRowWidth(columns: base, names: names, traits: traits)
        return base.fittingSongs(availableWidth: Double(available), requiredWidth: Double(required))
    }
}
#endif
