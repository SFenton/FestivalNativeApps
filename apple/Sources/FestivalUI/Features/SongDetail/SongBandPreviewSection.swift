import CoreGraphics
import Foundation
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Load state

/// Song Detail's one band read (`/api/leaderboard/{songId}/bands/all`), shared by the
/// Duos, Trios and Quads sections.
enum SongBandPreviewState {
    case loading
    case loaded(SongBandLeaderboardsResponse)
    case failed(ServiceIssue)
}

// MARK: - Loader

/// Reads the band previews for Song Detail's load gate and Retry.
@MainActor
enum SongBandPreviewLoader {
    /// Read every band size's top ten (and the selected player's best band).
    ///
    /// - Parameters:
    ///   - session: Shared app session.
    ///   - songId: Song being shown.
    ///   - accountId: Selected player, sent only as the `accountId` query.
    /// - Returns: The sections' state, or nil when the read was cancelled.
    static func load(session: FestivalSession, songId: String, accountId: String?) async -> SongBandPreviewState? {
        do {
            let payload = try await session.songBandLeaderboards(songId: songId, accountId: accountId)
            try Task.checkCancellation()
            return .loaded(payload.response)
        } catch is CancellationError {
            return nil
        } catch let error as URLError where error.code == .cancelled {
            return nil
        } catch {
            return Task.isCancelled ? nil : .failed(ServiceIssue(error))
        }
    }
}

// MARK: - Width probe (#364)

/// One band card's member names for the section's width probe, bold for the selected
/// band, as the card draws them.
struct SongBandNameRow: Equatable {
    let members: [BandMember]
    let emphasized: Bool
}

// MARK: - Navigation

/// Where a band score card goes: the web's `PlayerBandCard` link to the band page, or,
/// for the selected band's row appended after Song Detail's top ten, the full board at
/// the page containing its rank with the row highlighted and brought into view, the
/// same rule as the solo spotlight row (``SelectedRowAction``, issue #307).
enum SongBandRowNavigation {
    /// Rows per page of the full band board.
    static let pageSize = 25

    /// The band's own page.
    ///
    /// - Parameter entry: Band score row.
    /// - Returns: Band Detail for that band, carrying its size and roster key.
    static func bandRoute(_ entry: SongBandLeaderboardEntry) -> AppRoute {
        .band(
            bandId: entry.bandId, name: entry.membersLabel,
            bandType: entry.bandType, teamKey: entry.teamKey
        )
    }

    /// Where a Song Detail band preview row goes.
    ///
    /// - Parameters:
    ///   - entry: Band score row.
    ///   - song: Song being shown.
    ///   - bandType: Previewed band size.
    ///   - isAppended: The row is the selected band's, appended after the top rows.
    /// - Returns: The full board at the row's page for an appended row with a rank,
    ///   otherwise the band's page.
    static func previewRoute(
        for entry: SongBandLeaderboardEntry, song: Song, bandType: BandType, isAppended: Bool
    ) -> AppRoute {
        switch SelectedRowAction.preview(rank: entry.rank, isAppended: isAppended, pageSize: pageSize) {
        case let .jump(page):
            .songBandLeaderboard(
                song, bandType: bandType.rawValue, page: page, focus: SongBandRowFocus(entry)
            )
        case .openProfile:
            bandRoute(entry)
        }
    }

    /// Spoken hint naming where a band card goes.
    ///
    /// - Parameter route: The card's route.
    /// - Returns: "Opens band", or the jump to the band's position.
    static func hint(for route: AppRoute) -> String {
        if case .songBandLeaderboard = route {
            return "Jumps to your band's position in the full leaderboard"
        }
        return "Opens band"
    }

    // MARK: - Full-board footer

    /// What the full band board's pinned selected-band footer does: the Solo chart's
    /// footer rule (issue #307). While the band's row is on the shown page it opens the
    /// Band page; otherwise it jumps to the page containing the band's rank, focused on it.
    ///
    /// - Parameters:
    ///   - entry: The selected band's row (the response's `selectedEntry`).
    ///   - pageEntries: Rows of the page on screen.
    /// - Returns: The footer's action.
    static func footerAction(
        for entry: SongBandLeaderboardEntry, pageEntries: [SongBandLeaderboardEntry]
    ) -> SelectedRowAction {
        let focus = SongBandRowFocus(entry)
        return SelectedRowAction.footer(
            rank: entry.rank, isVisible: pageEntries.contains(where: focus.matches), pageSize: pageSize
        )
    }
}

// MARK: - Spoken text

/// VoiceOver wording for band preview rows (web `bandList.viewBand` +
/// `songDetail.bandScoreFooter`).
enum SongBandPreviewText {
    /// One combined label: rank, members, score, stars and accuracy.
    ///
    /// - Parameters:
    ///   - entry: Band score row.
    ///   - selected: Whether it is the selected player's band.
    /// - Returns: A spoken label such as "Rank 1, A + B, score 1,234, 5 stars, full combo, accuracy 100%".
    static func spokenLabel(_ entry: SongBandLeaderboardEntry, selected: Bool) -> String {
        var parts = [
            "Rank \(entry.rank.formatted())",
            entry.membersLabel.isEmpty ? "Band" : entry.membersLabel,
            "score \(entry.score.formatted())",
        ]
        if entry.stars >= 6 {
            parts.append("5 gold stars")
        } else if entry.stars > 0 {
            parts.append("\(entry.stars) \(entry.stars == 1 ? "star" : "stars")")
        }
        let accuracy = "accuracy \(ScoreFormatting.accuracy(Double(entry.accuracy)))%"
        parts.append(entry.isFullCombo ? "full combo, \(accuracy)" : accuracy)
        if selected { parts.insert("Your band", at: 0) }
        return parts.joined(separator: ", ")
    }
}
