#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Fixtures

/// Keyless fixture transport for one scrolling Notifications feed: publication, the
/// catalogue song its rows name and the account's notifications. Rejects the privileged
/// key, selected-profile headers, writes and any other route.
actor ScrollingNotificationsTransport: HTTPTransport {
    private let generation = 7
    let accountId: String
    let notificationsBody: Data

    init(accountId: String, notificationsBody: Data) {
        self.accountId = accountId
        self.notificationsBody = notificationsBody
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        let pinned = ["X-FST-Publication-Id": String(generation)]
        switch url.path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(generation),"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            guard request.value(forHTTPHeaderField: "X-FST-Publication-Id") == String(generation) else {
                throw FestivalAPIError.invalidPublication
            }
            return HTTPResult(status: 200, data: Data("""
            {"count":1,"currentSeason":40,"songs":[
              {"songId":"fixture-song","title":"Fixture Anthem","artist":"The Fixtures",
               "album":null,"year":2024,"durationSeconds":180,"albumArt":null,
               "difficulty":null,"pathArtifactGenerationId":null}
            ]}
            """.utf8), headers: pinned)
        case "/api/player/\(accountId)/notifications":
            guard request.value(forHTTPHeaderField: "X-FST-Publication-Id") == String(generation) else {
                throw FestivalAPIError.invalidPublication
            }
            return HTTPResult(status: 200, data: notificationsBody, headers: pinned)
        default:
            throw FestivalAPIError.httpStatus(404)
        }
    }
}

/// A loaded Notifications feed long enough to scroll: `newCount` unread rows ("New")
/// followed by `olderCount` rows already marked seen ("Older").
///
/// The account is unique per call: the seen store lives in the process's standard
/// defaults, keeps 200 IDs per account and is filled by every sheet that disappears.
/// Call ``forgetScrollingAccount(_:)`` when done.
@MainActor
func scrollingNotificationsSession(
    newCount: Int, olderCount: Int
) async -> (session: FestivalSession, accountId: String) {
    let accountId = "scroll\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
    let instruments = ["Solo_Guitar", "Solo_Bass", "Solo_Drums", "Solo_Vocals"]
    let items = (0..<(newCount + olderCount)).map { index in
        """
        {"eventId":\(index + 1),"notificationGuid":"\(accountId)-\(index)","accountId":"\(accountId)",
         "eventKind":"player_song_rank_improved","songId":"fixture-song",
         "instrument":"\(instruments[index % instruments.count])","oldRank":\(500 + index),"newRank":\(index + 1),
         "detectedAt":"2024-01-05T00:00:00Z","expiresAt":"2024-02-05T00:00:00Z"}
        """
    }
    let transport = ScrollingNotificationsTransport(accountId: accountId, notificationsBody: Data("""
    {"generatedAt":"2024-01-05T00:00:00Z","expiresAfterHours":72,"sourceRunId":1,
     "sourceCompletedAt":"2024-01-05T00:00:00Z","notificationsGenerated":true,"items":[
    \(items.joined(separator: ",\n"))
    ]}
    """.utf8))
    let current = (0..<(newCount + olderCount)).map { "\(accountId)-\($0)" }
    NotificationSeenStore.markSeen(
        (newCount..<(newCount + olderCount)).map { "\(accountId)-\($0)" },
        current: current,
        accountId: accountId
    )
    let client = try! FestivalAPI(baseURL: URL(string: "http://localhost")!, transport: transport)
    let defaults = UserDefaults(suiteName: "fst.tests.notifications-scroll.\(accountId)")!
    defaults.set(
        Data(#"{"accountId":"\#(accountId)","displayName":"Fixture Player"}"#.utf8),
        forKey: SelectedPlayerIdentity.storageKey
    )
    let session = FestivalSession(factory: { client }, selectionStorage: defaults)
    await session.notificationsCenter.refresh(session: session)
    #expect(session.notificationsCenter.state == .loaded)
    #expect(session.notificationsCenter.unreadCount == newCount)
    return (session, accountId)
}

/// Drop a scrolling fixture account's seen IDs and selection suite.
@MainActor
func forgetScrollingAccount(_ accountId: String) {
    let key = "fst.notifications.seen"
    if var store = UserDefaults.standard.dictionary(forKey: key) {
        store[accountId] = nil
        UserDefaults.standard.set(store, forKey: key)
    }
    UserDefaults.standard.removePersistentDomain(forName: "fst.tests.notifications-scroll.\(accountId)")
}

// MARK: - Geometry helpers

/// The List's own scroll view: the deepest scroll view whose document is a table.
@MainActor
func listScrollView(in view: NSView) -> NSScrollView? {
    for subview in view.subviews {
        if let found = listScrollView(in: subview) { return found }
    }
    if let scroll = view as? NSScrollView, scroll.documentView is NSTableView { return scroll }
    return nil
}

/// The native selected-account sheet keeps New/Older in row order and scrolls to older rows.
@MainActor
@Test func nativeNotificationsScrollThroughOrderedFixtureGroups() async throws {
    let fixture = await scrollingNotificationsSession(newCount: 3, olderCount: 20)
    defer { forgetScrollingAccount(fixture.accountId) }
    let context = AKContext(model: MacAppModel(session: fixture.session, storage: nil),
                            navigator: nil, surface: .sheet)
    let sheet = AKNotificationsSheetController(context: context)
    let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
    defer { window.close() }
    let scroll = try #require(listScrollView(in: sheet.view))
    let table = try #require(scroll.documentView as? NSTableView)
    #expect(table.numberOfRows == 25)
    let headings = akJourneyAX(sheet.view).filter { $0.isElement && $0.role == "AXHeading" && $0.id.hasPrefix("fst.notifications.") }
    #expect(headings.filter { $0.name == "New" || $0.name == "Older" }.map(\.id) == ["fst.notifications.new", "fst.notifications.older"])
    table.scrollRowToVisible(24)
    #expect(NSLocationInRange(24, table.rows(in: scroll.contentView.bounds)))
}
#endif
