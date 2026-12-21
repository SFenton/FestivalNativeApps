#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

/// Minimal keyless fixture transport for `PlayerHistoryScreen`/`NotificationsSheet`
/// hosted renders: publication, songs (for title/art resolution) and the two new
/// personal-data endpoints. Rejects the privileged key and selected-profile headers
/// like the service safety rules require of every fixture, matching the pattern in
/// `ShopScreenRenderTests.swift`.
actor HostedHistoryTransport: HTTPTransport {
    private let generation = 7
    var historyStatus = 200
    /// Extra Lead scores after the three fixture rows (six or more shows View All Scores).
    var extraLeadScores: [Int] = []
    var notificationsBody = Data("""
    {"generatedAt":"2024-01-05T00:00:00Z","expiresAfterHours":72,"sourceRunId":1,
     "sourceCompletedAt":"2024-01-05T00:00:00Z","notificationsGenerated":true,"items":[
       {"eventId":1,"notificationGuid":"guid-1","accountId":"fixture-1",
        "eventKind":"player_song_rank_improved","songId":"fixture-song",
        "instrument":"Solo_Guitar","oldRank":42,"newRank":10,
        "detectedAt":"2024-01-05T00:00:00Z","expiresAt":"2024-02-05T00:00:00Z"},
       {"eventId":2,"notificationGuid":"guid-2","accountId":"fixture-1",
        "eventKind":"player_fc_achieved","songId":"fixture-song",
        "instrument":"Solo_Bass",
        "detectedAt":"2024-01-04T00:00:00Z","expiresAt":"2024-02-04T00:00:00Z"},
       {"eventId":3,"notificationGuid":"guid-3","accountId":"fixture-1",
        "eventKind":"player_first_score","songId":"fixture-song","instrument":"Solo_Drums",
        "detectedAt":"2024-01-03T00:00:00Z","expiresAt":"2024-02-03T00:00:00Z",
        "payload":{"coalescedInstruments":["Solo_Drums","Solo_Vocals"],"coalescedEvents":[
          {"eventKind":"player_first_score","instrument":"Solo_Drums","newNumeric":250000},
          {"eventKind":"player_stars_improved","instrument":"Solo_Vocals","oldNumeric":4,"newNumeric":5}]}}
    ]}
    """.utf8)

    /// Replace the fixture `/api/player/{id}/notifications` response body.
    ///
    /// - Parameter body: Raw JSON envelope bytes to serve for subsequent requests.
    func setNotificationsBody(_ body: Data) {
        notificationsBody = body
    }

    /// Serve `/api/player/fixture-1/history` with this status (200 or 202).
    ///
    /// - Parameter status: HTTP status for subsequent history reads.
    func setHistoryStatus(_ status: Int) {
        historyStatus = status
    }

    /// Add Lead scores (dated before the fixture rows) to the history response.
    ///
    /// - Parameter scores: Extra `newScore` values.
    func setExtraLeadScores(_ scores: [Int]) {
        extraLeadScores = scores
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        if url.path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(generation),"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        guard request.value(forHTTPHeaderField: "X-FST-Publication-Id")
                == String(generation) else {
            throw FestivalAPIError.invalidPublication
        }
        if url.path == "/api/songs" {
            return HTTPResult(
                status: 200,
                data: Data("""
                {"count":1,"currentSeason":40,"songs":[
                  {"songId":"fixture-song","title":"Fixture Anthem","artist":"The Fixtures",
                   "album":null,"year":2024,"durationSeconds":180,"albumArt":null,
                   "difficulty":null,"pathArtifactGenerationId":null}
                ]}
                """.utf8),
                headers: ["X-FST-Publication-Id": String(generation)]
            )
        }
        if url.path == "/api/player/fixture-1/history" {
            if historyStatus == 202 {
                return HTTPResult(status: 202, data: Data("""
                {"accountId":"fixture-1","status":"syncing","notYetPublished":true,
                 "count":0,"history":[]}
                """.utf8))
            }
            let extra = extraLeadScores.enumerated().map { index, score in
                """
                ,{"songId":"fixture-song","instrument":"Solo_Guitar","newScore":\(score),
                  "newRank":20,"accuracy":880000,"isFullCombo":false,"season":38,
                  "scoreAchievedAt":"2023-11-\(String(format: "%02d", index + 1))T00:00:00Z",
                  "changedAt":"2023-11-\(String(format: "%02d", index + 1))T00:00:00Z"}
                """
            }.joined()
            return HTTPResult(
                status: 200,
                data: Data("""
                {"accountId":"fixture-1","count":\(3 + extraLeadScores.count),"history":[
                  {"songId":"fixture-song","instrument":"Solo_Guitar","newScore":850000,
                   "newRank":4,"accuracy":991200,"isFullCombo":true,"season":40,
                   "scoreAchievedAt":"2024-01-05T00:00:00Z","changedAt":"2024-01-05T00:00:00Z"},
                  {"songId":"fixture-song","instrument":"Solo_Guitar","newScore":700000,
                   "newRank":9,"accuracy":954500,"isFullCombo":false,"season":39,
                   "scoreAchievedAt":"2024-01-01T00:00:00Z","changedAt":"2024-01-01T00:00:00Z"},
                  {"songId":"fixture-song","instrument":"Solo_Guitar","newScore":600000,
                   "newRank":15,"accuracy":901000,"isFullCombo":false,"season":39,
                   "scoreAchievedAt":"2023-12-20T00:00:00Z","changedAt":"2023-12-20T00:00:00Z"}
                  \(extra)
                ]}
                """.utf8),
                headers: ["X-FST-Publication-Id": String(generation)]
            )
        }
        if url.path == "/api/player/fixture-1/notifications" {
            return HTTPResult(
                status: 200, data: notificationsBody,
                headers: ["X-FST-Publication-Id": String(generation)]
            )
        }
        throw FestivalAPIError.httpStatus(404)
    }
}

/// Build a session with a stored selected profile against the fixture transport.
///
/// - Parameters:
///   - transport: Fixture transport.
///   - accountId: Selected player; nil selects nobody. Accounts other than
///     `fixture-1` get the service's 404 (unregistered).
/// - Returns: The session.
@MainActor
private func hostedHistorySession(
    transport: HostedHistoryTransport, accountId: String? = "fixture-1"
) -> FestivalSession {
    let client = try! FestivalAPI(
        baseURL: URL(string: "http://localhost")!, transport: transport
    )
    let suite = "fst.tests.history.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    if let accountId {
        defaults.set(
            Data("""
            {"accountId":"\(accountId)","displayName":"Fixture Player"}
            """.utf8),
            forKey: SelectedPlayerIdentity.storageKey
        )
    }
    return FestivalSession(factory: { client }, selectionStorage: defaults)
}

/// Build a selected-profile session whose notification feed is already loaded.
///
/// The sheet can then revalidate the feed without first clearing its rows.
///
/// - Parameter transport: Fixture transport serving the feed.
/// - Returns: Session whose `notificationsCenter` is `.loaded`.
@MainActor
private func preloadedNotificationsSession(
    transport: HostedHistoryTransport
) async -> FestivalSession {
    let session = hostedHistorySession(transport: transport)
    await session.notificationsCenter.refresh(session: session)
    #expect(session.notificationsCenter.state == .loaded)
    return session
}

private let fixtureSong = Song(
    songId: "fixture-song", title: "Fixture Anthem", artist: "The Fixtures", album: nil,
    year: 2024, durationSeconds: 180, albumArt: nil, difficulty: nil,
    pathArtifactGenerationId: nil, sig: nil, maxScores: nil, doubleBassSupported: nil
)

/// The real Notifications sheet retains grouped, named native rows for a selected account.
@MainActor
@Test func nativeNotificationsRenderSelectedAccountFixtureRows() async throws {
    NotificationSeenStore.prune(current: [], accountId: "fixture-1")
    defer { NotificationSeenStore.prune(current: [], accountId: "fixture-1") }
    let transport = HostedHistoryTransport()
    let session = await preloadedNotificationsSession(transport: transport)
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, surface: .sheet)
    let sheet = AKNotificationsSheetController(context: context)
    let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
    defer { window.close() }
    let table = try #require(sheet.view.subviews.lazy.flatMap { $0.subviews }.compactMap { $0 as? AKSheetsTable }.first)
    let column = try #require(table.table.tableColumns.first)
    #expect(table.numberOfRows(in: table.table) == 4)
    let headings = akJourneyAX(sheet.view).filter { $0.id == "fst.notifications.new" && $0.isElement }
    #expect(headings.map(\.name) == ["New"])
    #expect(headings.first?.role == "AXHeading")
    let row = try #require(table.tableView(table.table, viewFor: column, row: 1))
    #expect(row.accessibilityIdentifier() == "fst.notifications.row.guid-1")
    #expect(row.accessibilityLabel()?.contains("Fixture Anthem") == true)
    #expect(row.accessibilityRole() == .button)
}
#endif
