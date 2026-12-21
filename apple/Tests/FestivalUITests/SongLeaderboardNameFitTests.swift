import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Scope (issue #364)

/// Only a board in a split's trailing pane decides between one-line rows and multi-row
/// cards; full-width and iPhone boards keep the marquee, and accessibility sizes already
/// stack and wrap every row.
@Test(arguments: [
    (true, FestivalDynamicTypeSize.large, true),
    (true, .xxxLarge, true),
    (true, .accessibility1, false),
    (false, .large, false),
    (false, .accessibility3, false),
])
func songBoardFitsNamesOnlyInTheTrailingPane(subPage: Bool, size: FestivalDynamicTypeSize, expected: Bool) {
    #expect(SongLeaderboardNameFit.fitsNames(subPage: subPage, size: size) == expected)
}

/// Either renderer's widest measurement can stack the whole section; an exact fit
/// or a pane that hasn't been laid out keeps the one-line columns.
@Test(arguments: [
    (401.0, 401.0, 350.0, false),
    (401.0, 402.0, 350.0, true),
    (401.0, 380.0, 402.0, true),
    (0.0, 380.0, 402.0, false),
])
func measuredSongBoardColumnsChooseOneLayout(
    width: Double, score: Double, bands: Double, stacked: Bool
) {
    let columns = LeaderboardRowColumns.fit(.songLeaderboard, width: width, ranks: [9, 29], scores: [90_000, 10_000])
    let fitted = SongLeaderboardNameFit.fittedColumns(
        columns, rowWidth: CGFloat(width), scoreWidth: CGFloat(score), bandWidth: CGFloat(bands)
    )
    #expect(fitted.stacksName == stacked)
    #expect(fitted.rankLabel == columns.rankLabel)
    #expect(fitted.scoreLabel == columns.scoreLabel)
}

/// A stacked name wraps at every text size; a one-line name scrolls until accessibility
/// sizes.
@Test func stackedNamesWrapAtEveryTextSize() {
    #expect(LeaderboardNameText.presentation(for: .large, stacked: true) == .wrapping)
    #expect(LeaderboardNameText.presentation(for: .xSmall, stacked: true) == .wrapping)
    #expect(LeaderboardNameText.presentation(for: .large) == .marquee)
}

/// A missing or empty name reads "Unknown User", as the row draws it.
@Test func songBoardRowDisplayName() {
    func entry(_ name: String?) -> LeaderboardEntry {
        LeaderboardEntry(
            accountId: "a", displayName: name, score: 1, rank: 1, localRank: nil,
            accuracy: nil, isFullCombo: nil, stars: nil, season: nil, difficulty: nil
        )
    }
    #expect(SongLeaderboardEntryRow.displayName(entry("Ada")) == "Ada")
    #expect(SongLeaderboardEntryRow.displayName(entry("")) == "Unknown User")
    #expect(SongLeaderboardEntryRow.displayName(entry(nil)) == "Unknown User")
}

#if os(macOS)
import AppKit
import FestivalDesign

// MARK: - Fixtures

/// A name far wider than a trailing pane's one-line row.
private let longName = "GingerNINZ-IN_JPN The Extremely Long Display Name Of Doom"

/// A 25-row Lead page whose row 3 is `row3Name`.
///
/// - Parameter row3Name: Row 3's display name.
/// - Returns: A validated chart page.
private func nameFitLeaderboard(row3Name: String) throws -> LeaderboardPayload {
    let rows: [String] = (1...25).map { rank in
        let name = rank == 3 ? row3Name : "Row \(rank)"
        return #"{"accountId":"fixture-other-\#(rank)","displayName":"\#(name)","score":\#(99_000 - rank),"rank":\#(rank),"accuracy":985000,"season":8}"#
    }
    let data = Data("""
    {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":25,
     "localEntries":500,"totalEntries":500,"entries":[\(rows.joined(separator: ","))]}
    """.utf8)
    let result = try JSONDecoder().decode(LeaderboardResponse.self, from: data)
    try result.validate(songId: "fixture-pulse", instrument: .lead)
    return LeaderboardPayload(
        page: 1, leaderboard: result, publicationId: 13, observedPublicationId: 13, isStale: false
    )
}

/// The on-screen frame of the first accessibility element with each label.
///
/// - Parameter view: Hosting view to walk.
/// - Returns: Frames keyed by label, value or title.
@MainActor
private func labelFrames(_ view: NSView) -> [String: NSRect] {
    var frames: [String: NSRect] = [:]
    var seen = Set<ObjectIdentifier>()
    func read(_ object: NSObject, _ key: String) -> Any? {
        object.responds(to: NSSelectorFromString(key)) ? object.value(forKey: key) : nil
    }
    func walk(_ node: Any, depth: Int) {
        guard depth < 80, let object = node as? NSObject,
              seen.insert(ObjectIdentifier(object)).inserted else { return }
        if let frame = (read(object, "accessibilityFrame") as? NSValue)?.rectValue {
            for key in ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"] {
                if let text = read(object, key) as? String, !text.isEmpty, frames[text] == nil {
                    frames[text] = frame
                }
            }
        }
        for child in (read(object, "accessibilityChildren") as? [Any]) ?? [] {
            walk(child, depth: depth + 1)
        }
        if let view = object as? NSView {
            for subview in view.subviews { walk(subview, depth: depth + 1) }
        }
    }
    walk(view, depth: 0)
    return frames
}

// MARK: - Multi-row card geometry

/// Stacked columns draw each row as a multi-row card: the name on its own line above
/// the rank and score, rank and score on one line, and every score (the bold pinned
/// row's too) ending on the same x, so the section stays aligned (#364).

// MARK: - Board decision

/// Host the Solo board with `payload`, in the trailing pane beside Song Detail or full
/// width, and return the heights of rows 1 and 3 once settled (`stacked`: once the rows
/// have become multi-row cards).

/// In the trailing pane, one long name turns **every** row into a multi-row card (rows
/// stay one height); full width, the same board keeps one-line rows and the long name
/// scrolls (leaderboard-row R3).

/// A trailing-pane board whose names all fit keeps today's one-line rows.
// MARK: - Band board decision

/// Passes requests to the fixture service, renaming rank 3's first member on the Duos
/// band board, so one member name overflows a trailing pane's band card.
private struct LongMemberTransport: HTTPTransport {
    let base = URLSessionHTTPTransport()
    /// Rank 3's new first-member name; nil leaves the fixture names (all fit).
    let longMember: String?

    /// Send a request, rewriting the Duos band board's rank 3 member name.
    ///
    /// - Parameter request: Public GET to the fixture service.
    /// - Returns: The fixture service's response, renamed where asked.
    /// - Throws: Transport failures from the fixture service.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        let result = try await base.send(request)
        guard let longMember, request.url?.path.hasSuffix("/bands/Band_Duets") == true,
              let text = String(data: result.data, encoding: .utf8) else { return result }
        let renamed = text.replacingOccurrences(of: "Band 3 Member A", with: longMember)
        // The headers the client reads; the rest don't affect a band board read.
        let headers = ["Content-Type", "ETag", "X-FST-Publication-Id", "Retry-After"]
            .reduce(into: [String: String]()) { kept, name in kept[name] = result.header(name) }
        return HTTPResult(status: result.status, data: Data(renamed.utf8), headers: headers)
    }
}

/// Host the Duos band board, in the trailing pane beside Song Detail or full width,
/// and return the heights of band cards 1 and 3 once settled (`grown`: once card 3 has
/// grown past card 1).

/// In the trailing pane, a band member name that would scroll wraps in full, so its
/// card grows (leaderboard-row R3 variant, #364); full width, the same name scrolls
/// and every card keeps its height (base R3).

/// A trailing-pane band board whose member names all fit keeps today's cards.

/// The section's required width is the wider probe; a section with neither keeps one
/// line.
@Test func sectionRequiredWidthTakesTheWiderProbe() {
    #expect(SongLeaderboardNameFit.requiredWidth(rows: 300, bands: 420) == 420)
    #expect(SongLeaderboardNameFit.requiredWidth(rows: 500, bands: nil) == 500)
    #expect(SongLeaderboardNameFit.requiredWidth(rows: nil, bands: nil) == 0)
}
#endif
