import CoreGraphics
import Foundation
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - BandDetailScreen

/// `/bands/:bandId` — one band's page, matching the web client's `BandPage`
/// (`FortniteFestivalWeb/src/pages/band/BandPage.tsx`): the member names as the large
/// navigation title with a "type • N appearances" line under it (web `PageHeader`),
/// then Members cards, Band Summary and Band Statistics stat cards, the Band Rank
/// History chart, and Five Best / Five Worst Songs (#555).
///
/// Every read here is the same pure `GET /api/rankings/bands/{bandType}` board
/// `BandRankingsScreen` uses, filtered to one `teamKey` — never
/// `/api/bands/{bandId}`, whose handler has a write side effect from a GET (see
/// `BandDetail`'s documentation in `Bands.swift`). Because a bare `bandId` cannot
/// be resolved to a `bandType`/`teamKey` by any safe endpoint, this screen needs
/// both carried from the row that linked here; without them it shows an explicit
/// "open from a band list" state rather than guessing or calling the unsafe route.
///
/// There is no "Select Band Profile" action: `FestivalSession` has no user-facing
/// selected-band identity (only a debug one), so the web's Songs Played / Full Combos
/// band-filter links are plain tiles here; adding that identity is a cross-cutting
/// session change out of this screen's scope.
enum BandDetailScreen {

    // MARK: Summary

    /// Band Detail's stat-tile identifier prefix (`fst.band.stat.<scope>.<tile>`).
    static let statIdentifierPrefix = "fst.band.stat"

    /// Web `BandSummarySection` tiles.
    ///
    /// - Parameters:
    ///   - detail: The band's ranking row.
    ///   - bandType: The band's size.
    /// - Returns: Type, Appearances and Members tiles.
    static func summaryTiles(_ detail: BandDetail, bandType: BandType?) -> [StatTile] {
        [
            StatTile(id: "type", label: "Type", value: bandType?.label ?? "—"),
            StatTile(id: "appearances", label: "Appearances", value: detail.songsPlayed.formatted()),
            StatTile(id: "members", label: "Members", value: detail.members.count.formatted()),
        ]
    }

    // MARK: Statistics

    /// Web `BandStatisticsSection` tiles, in its order. The Adjusted, Weighted and FC
    /// Rate rank tiles appear only with Settings › Experimental Ranks on (web
    /// `experimentalRanksEnabled`, pattern `experimental-ranks` R1/R4).
    ///
    /// - Parameters:
    ///   - detail: The band's ranking row.
    ///   - bandType: The band's size (rank links need it).
    ///   - bestSongId: Five Best Songs' first song, for the Best Song Rank link.
    ///   - experimentalRanks: The Settings switch.
    ///   - linkFilter: Drops links that cannot be followed here (no navigator).
    /// - Returns: The statistics tiles.
    static func statisticsTiles(
        _ detail: BandDetail, bandType: BandType?, bestSongId: String?, experimentalRanks: Bool,
        linkFilter: (PlayerStatLink?) -> PlayerStatLink? = { $0 }
    ) -> [StatTile] {
        func rankLink(_ rank: Int, _ metric: BandRankingMetric) -> PlayerStatLink? {
            guard let bandType else { return nil }
            return linkFilter(PlayerStatLinks.bandRank(
                rank, metric: metric.coerced(experimentalRanks: experimentalRanks), bandType: bandType
            ))
        }
        let total = detail.totalChartedSongs
        let experimental = !experimentalRanks ? [] : [
            StatTile(
                id: "adjusted-rank", label: "Adjusted Percentile Rank",
                value: BandPageFormatting.rank(detail.adjustedSkillRank),
                link: rankLink(detail.adjustedSkillRank, .adjusted)
            ),
            StatTile(
                id: "weighted-rank", label: "Weighted Percentile Rank",
                value: BandPageFormatting.rank(detail.weightedRank),
                link: rankLink(detail.weightedRank, .weighted)
            ),
            StatTile(
                id: "fc-rate-rank", label: "FC Rate Rank",
                value: BandPageFormatting.rank(detail.fcRateRank),
                link: rankLink(detail.fcRateRank, .fcrate)
            ),
        ]
        return experimental + [
            StatTile(
                id: "total-score-rank", label: "Total Score Rank",
                value: BandPageFormatting.rank(detail.totalScoreRank),
                link: rankLink(detail.totalScoreRank, .totalscore)
            ),
            StatTile(
                id: "songs-played", label: "Songs Played",
                value: BandPageFormatting.ofTotal(detail.songsPlayed, total)
            ),
            StatTile(
                id: "full-combos", label: "Full Combos",
                value: BandPageFormatting.ofTotal(detail.fullComboCount, total),
                tint: total > 0 && detail.fullComboCount >= total ? BrandTokens.gold : nil
            ),
            StatTile(id: "total-score", label: "Total Score", value: detail.totalScore.formatted()),
            StatTile(id: "fc-rate", label: "FC Rate", value: BandPageFormatting.fcRate(detail.fcRate)),
            StatTile(id: "avg-accuracy", label: "Avg Accuracy", value: BandPageFormatting.accuracy(detail.avgAccuracy)),
            StatTile(
                id: "avg-stars", label: "Avg Stars", value: BandPageFormatting.stars(detail.avgStars),
                goldStars: BandPageFormatting.isGoldStars(detail.avgStars)
            ),
            StatTile(
                id: "best-song-rank", label: "Best Song Rank",
                value: BandPageFormatting.rank(detail.bestRank),
                link: linkFilter(PlayerStatLinks.bandBestSong(bestRank: detail.bestRank, songId: bestSongId))
            ),
            StatTile(id: "avg-rank", label: "Avg Rank", value: BandPageFormatting.averageRank(detail.avgRank)),
        ]
    }

}

// MARK: - BandMemberCard

/// Web `BandMemberCard`: the member's name over their instrument icons (32 pt) and a
/// chevron, on the shared band-row surface (``PlayerBandRow``), opening their profile.
enum BandMemberCard {
    /// Narrowest card before the grid drops a column (web `autoFitDetailCards`).
    static let minimumWidth: CGFloat = 240

    /// Web `aria-label` "View {name}", plus the instruments the card shows.
    ///
    /// - Parameter member: Band member.
    /// - Returns: For example "View SFentonX, Lead, Drums".
    static func spokenLabel(_ member: BandMember) -> String {
        ([ "View \(member.resolvedName)" ] + member.chartedInstruments.map(\.label)).joined(separator: ", ")
    }
}

// MARK: - BandSongRow

/// Web `PlayerSongRow` in `BandSongsSection`: album art, title, "artist · year" and the
/// percentile pill on its own Song row card (owner #381: song rows stay separate
/// cards), opening Song Detail. The pill drops under the song on a compact width or at
/// accessibility sizes, like the web's narrow two-row layout.
enum BandSongRow {

    /// Web `band.unknownSong` when the catalogue has no such song.
    ///
    /// - Parameter song: Catalogue song, if known.
    /// - Returns: The row title.
    static func title(_ song: Song?) -> String { song?.title ?? "Unknown Song" }

    /// Web `SongInfo` subtitle: "artist · year".
    ///
    /// - Parameter song: Catalogue song, if known.
    /// - Returns: The subtitle, or nil without a song.
    static func subtitle(_ song: Song?) -> String? {
        guard let song else { return nil }
        let text = [song.artist, song.year.map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: " \u{00B7} ")
        return text.isEmpty ? nil : text
    }

    /// The pill's "Top N%" bucket (web `formatPercentileBucket`), from the row's rank in
    /// the song's band board. The service's `percentile` is a 0–1 fraction, which the
    /// web clamps to "Top 1%" for every row; rank over entries gives the true bucket
    /// (agent decision, #555), falling back to the fraction when the board size is unknown.
    ///
    /// - Parameter entry: Band song performance.
    /// - Returns: For example "Top 5%", or nil when neither is usable.
    static func percentileDisplay(_ entry: BandSongPerformanceEntry) -> String? {
        ScoreFormatting.percentileBucket(rank: entry.rank, totalEntries: entry.totalEntries)
            ?? ScoreFormatting.percentileBucket(percentile: entry.percentile * 100)
    }

    /// One spoken label: title, percentile and rank.
    ///
    /// - Parameters:
    ///   - entry: Band song performance.
    ///   - song: Catalogue song, if known.
    /// - Returns: For example "Song A, Top 5%, rank 12 of 340".
    static func spokenLabel(_ entry: BandSongPerformanceEntry, song: Song?) -> String {
        var parts = [title(song)]
        if let display = percentileDisplay(entry) { parts.append(display) }
        if entry.rank > 0 {
            let field = entry.totalEntries > 0 ? " of \(entry.totalEntries.formatted())" : ""
            parts.append("rank \(entry.rank.formatted())\(field)")
        }
        return parts.joined(separator: ", ")
    }
}
