#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Filtered player profile (#619, pattern `invalid-scores` R9)

/// A keyless loopback fixture with `fixture-player-2`'s scores changed for a 1% leeway.
private actor InvalidProfileTransport: HTTPTransport {
    let base = URLSessionHTTPTransport()
    private(set) var profileReads = 0

    /// Forward public GETs, rewriting only the viewed player's scores.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        let result = try await base.send(request)
        guard request.url?.path == "/api/player/fixture-player-2", result.status == 200 else { return result }
        profileReads += 1
        var profile = try #require(try JSONSerialization.jsonObject(with: result.data) as? [String: Any])
        var scores = try #require(profile["scores"] as? [[String: Any]])
        for index in scores.indices {
            switch (scores[index]["si"] as? String, scores[index]["ins"] as? String) {
            case ("fixture-pulse", "01"):
                scores[index]["ml"] = 2.0
                scores[index]["vs"] = [[
                    "sc": 95_000, "acc": 950, "fc": false, "st": 5, "ml": 0.5, "rt": [["l": 0.5, "r": 5]],
                ]]
            case ("fixture-orbit", "01"):
                scores[index]["ml"] = 0.0
                scores[index]["rk"] = 6
            case ("fixture-pulse", "04"):
                scores[index]["ml"] = 3.0
            default:
                break
            }
        }
        profile["scores"] = scores
        var headers: [String: String] = [:]
        for name in ["Content-Type", "ETag", "X-FST-Publication-Id"] {
            if let value = result.header(name) { headers[name] = value }
        }
        return HTTPResult(status: result.status, data: try JSONSerialization.data(withJSONObject: profile), headers: headers)
    }
}

/// Isolated selection and Settings storage; no hosted test changes the operator's defaults.
@MainActor
private struct InvalidProfileStorage {
    let settingsSuite: String
    let selectionSuite: String
    let settings: UserDefaults
    let selection: UserDefaults

    init(selected: String) throws {
        let settingsSuite = "fst.tests.profile-invalid-settings.\(UUID().uuidString)"
        let selectionSuite = "fst.tests.profile-invalid-selection.\(UUID().uuidString)"
        self.settingsSuite = settingsSuite
        self.selectionSuite = selectionSuite
        settings = try #require(UserDefaults(suiteName: settingsSuite))
        selection = try #require(UserDefaults(suiteName: selectionSuite))
        selection.set(Data(#"{"accountId":"\#(selected)","displayName":"Fixture Player"}"#.utf8),
                      forKey: SelectedPlayerIdentity.storageKey)
        settings.set(true, forKey: "fst.settings.filterInvalidScores")
        settings.set(1.0, forKey: "fst.settings.leeway")
    }

    func session(_ transport: InvalidProfileTransport) async throws -> FestivalSession {
        let origin = try await RivalsMockService.shared.baseURL()
        let client = try FestivalAPI(baseURL: origin, transport: transport)
        return FestivalSession(factory: { client }, selectionStorage: selection)
    }

    func clean() {
        settings.removePersistentDomain(forName: settingsSuite)
        selection.removePersistentDomain(forName: selectionSuite)
    }
}

private let invalidOverviewBestRank = "fst.player.stat.overview.best-rank"
private let invalidLeadBestRank = "fst.player.stat.\(Instrument.lead.rawValue).best-rank"
private let invalidDrumsEmpty = "fst.player.instrument-empty.\(Instrument.drums.rawValue)"

/// Waits for the real AppKit accessibility values, including when Settings changes in place.
@MainActor
private func settleInvalidProfileRanks(_ root: NSView, overview: String, lead: String) async throws -> [AKJourneyAXNode] {
    try await akJourneyAwait {
        let nodes = akJourneyAX(root)
        return nodes.contains { $0.id == invalidOverviewBestRank && $0.value == overview }
            && nodes.contains { $0.id == invalidLeadBestRank && $0.value == lead }
    }
    let nodes = akJourneyAX(root)
    #expect(nodes.filter { $0.id == invalidOverviewBestRank }.map(\.value) == [overview])
    #expect(nodes.filter { $0.id == invalidLeadBestRank }.map(\.value) == [lead])
    return nodes
}

/// Native AppKit regressions for R9, with a separate Settings suite for every scenario.
@MainActor
@Suite(.serialized)
struct PlayerProfileInvalidScoresTests {
    @Test func soloBoardUsesTheValidAlternateForItsFooterAndAction() async throws {
        _ = NSApplication.shared
        let storage = try InvalidProfileStorage(selected: "fixture-player-2")
        defer { storage.clean() }
        let session = try await storage.session(InvalidProfileTransport())
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        await session.refreshSelectedPlayer()
        let navigator = AKStateNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator)
        let board = AKSongLeaderboardViewController(context: context, song: song, instrument: .lead,
            page: 2, focus: false, settings: storage.settings)
        let window = akJourneyWindow(board)
        defer { window.close() }
        func footer() -> NSButton? {
            nativeHostedAccessibilityElement("fst.song-leaderboard.spotlight-footer", in: board.view) as? NSButton
        }
        try await akJourneyAwait { board.table.rows.first?.rank == 26 && footer() != nil }
        let jump = try #require(footer())
        #expect(jump.accessibilityLabel() == "Your rank, 5th. Jump to your position.")
        #expect((jump.accessibilityValue() as? String)?.contains("95,000") == true)
        jump.performClick(nil)
        try await akJourneyAwait { board.table.rows.first?.rank == 1 && footer() != nil }
        let open = try #require(footer())
        #expect(open.accessibilityLabel() == "Your rank, 5th. Open your statistics.")
        open.performClick(nil)
        #expect(navigator.pushed == [.statistics])
        storage.settings.set(0.4, forKey: "fst.settings.leeway")
        try await akJourneyAwait { board.table.rows.first?.rank == 1 && footer() == nil }
        #expect(board.table.selectionCount == 25)
    }

    /// The viewed player and Statistics share filtered ranks, and preference changes never reread the profile.
    @Test func viewedProfileShowsFilteredRanksAndUpdatesInPlace() async throws {
        for selected in ["fixture-player-1", "fixture-player-2"] {
            let transport = InvalidProfileTransport()
            let storage = try InvalidProfileStorage(selected: selected)
            defer { storage.clean() }
            let session = try await storage.session(transport)
            let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: .statistics)
            let controller = AKPlayerProfileController(context: context, accountId: "fixture-player-2", displayName: nil, settings: storage.settings)
            let window = akJourneyWindow(controller, size: CGSize(width: 900, height: 2400))
            defer { window.close() }

            let filtered = try await settleInvalidProfileRanks(controller.view, overview: "#5", lead: "#5")
            let overview = try #require(filtered.first { $0.id == invalidOverviewBestRank })
            #expect(overview.name == "Best Rank")
            #expect(overview.role == "AXStaticText")
            #expect(overview.value == "#5")
            #expect(filtered.contains { $0.id == invalidDrumsEmpty && $0.name == "No Drums scores recorded yet." })
            #expect(filtered.contains { $0.id == "fst.player.stat.\(Instrument.lead.rawValue).songs-played" && $0.value == "2" })
            #expect(akJourneyNamedControls(filtered).isEmpty)
            #expect(macAccessibilityFindings(macAccessibilityTree(controller.view)) == [], "selected: \(selected)")
            let reads = await transport.profileReads
            #expect(reads == 1)

            storage.settings.set(3.0, forKey: "fst.settings.leeway")
            let wide = try await settleInvalidProfileRanks(controller.view, overview: "#1", lead: "#2")
            #expect(!wide.contains { $0.id == invalidDrumsEmpty })
            #expect(wide.contains { $0.id == "fst.player.stat.\(Instrument.drums.rawValue).songs-played" && $0.value == "1" })

            storage.settings.set(1.0, forKey: "fst.settings.leeway")
            _ = try await settleInvalidProfileRanks(controller.view, overview: "#5", lead: "#5")
            storage.settings.set(false, forKey: "fst.settings.filterInvalidScores")
            let raw = try await settleInvalidProfileRanks(controller.view, overview: "#1", lead: "#2")
            #expect(!raw.contains { $0.id == invalidDrumsEmpty })
            #expect(await transport.profileReads == reads)

            if selected == "fixture-player-2" {
                let statistics = AKPlayerProfileController(context: context, accountId: nil, displayName: nil, statistics: true, settings: storage.settings)
                let statisticsWindow = akJourneyWindow(statistics, size: CGSize(width: 900, height: 2400))
                defer { statisticsWindow.close() }
                let statisticsRaw = try await settleInvalidProfileRanks(statistics.view, overview: "#1", lead: "#2")
                #expect(!statisticsRaw.contains { $0.id == invalidDrumsEmpty })
                let statisticsReads = await transport.profileReads
                #expect(statisticsReads == reads + 1)
                storage.settings.set(true, forKey: "fst.settings.filterInvalidScores")
                let statisticsFiltered = try await settleInvalidProfileRanks(statistics.view, overview: "#5", lead: "#5")
                #expect(statisticsFiltered.contains { $0.id == invalidDrumsEmpty })
                _ = try await settleInvalidProfileRanks(controller.view, overview: "#5", lead: "#5")
                #expect(await transport.profileReads == statisticsReads)
            }
        }
    }

    /// Alternate valid scores are chosen at their own leeway; a dropped chart stays empty until it becomes valid.
    @Test func viewedProfileUsesTheAlternateValidScoreAtItsLeeway() async throws {
        let transport = InvalidProfileTransport()
        let storage = try InvalidProfileStorage(selected: "fixture-player-1")
        defer { storage.clean() }
        let session = try await storage.session(transport)
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: .statistics)
        let controller = AKPlayerProfileController(context: context, accountId: "fixture-player-2", displayName: nil, settings: storage.settings)
        let window = akJourneyWindow(controller, size: CGSize(width: 900, height: 900))
        defer { window.close() }

        let first = try await settleInvalidProfileRanks(controller.view, overview: "#5", lead: "#5")
        #expect(first.contains { $0.id == invalidDrumsEmpty })
        #expect(!first.contains { $0.id == "fst.player.stat.\(Instrument.drums.rawValue).songs-played" })
        let reads = await transport.profileReads

        controller.scroll.contentView.scroll(to: NSPoint(x: 0, y: 120))
        controller.scroll.reflectScrolledClipView(controller.scroll.contentView)
        let position = controller.scroll.contentView.bounds.minY
        #expect(position > 0)

        storage.settings.set(0.4, forKey: "fst.settings.leeway")
        let noAlternate = try await settleInvalidProfileRanks(controller.view, overview: "#6", lead: "#6")
        #expect(noAlternate.contains { $0.id == invalidDrumsEmpty })
        #expect(noAlternate.contains { $0.id == "fst.player.stat.\(Instrument.lead.rawValue).songs-played" && $0.value == "1" })

        storage.settings.set(0.5, forKey: "fst.settings.leeway")
        _ = try await settleInvalidProfileRanks(controller.view, overview: "#5", lead: "#5")
        #expect(controller.scroll.contentView.bounds.minY == position)
        storage.settings.set(2.0, forKey: "fst.settings.leeway")
        let rawLead = try await settleInvalidProfileRanks(controller.view, overview: "#2", lead: "#2")
        #expect(rawLead.contains { $0.id == invalidDrumsEmpty })
        #expect(rawLead.contains { $0.id == "fst.player.stat.\(Instrument.lead.rawValue).songs-played" && $0.value == "2" })
        #expect(await transport.profileReads == reads)
    }
}
#endif
