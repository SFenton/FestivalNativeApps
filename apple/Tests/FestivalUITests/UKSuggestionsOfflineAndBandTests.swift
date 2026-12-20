#if DEBUG && os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

@MainActor
private func songTop10FixtureSong() throws -> Song {
    try JSONDecoder().decode(Song.self, from: Data(#"{"songId":"s1","title":"Song 1","artist":"Artist 1","difficulty":{"guitar":4,"bass":4,"drums":4,"vocals":4}}"#.utf8))
}

private func songTop10BandEntry(accuracy: Int = -1) -> SongBandLeaderboardEntry {
    SongBandLeaderboardEntry(bandId: "11111111-1111-1111-1111-111111111111", bandType: BandType.duets.rawValue,
        teamKey: "a:b", comboId: nil, members: [BandMember(accountId: "a", displayName: "Alice", instruments: [], score: nil, accuracy: nil, isFullCombo: nil, stars: nil, difficulty: nil, season: nil)],
        score: 1234, rank: 14, accuracy: accuracy, isFullCombo: true, stars: 5, season: 1, difficulty: -1,
        percentile: 10, endTime: nil)
}

@Suite("Song score preview offline CTA", .serialized)
@MainActor
struct UKSongScorePreviewTests {
    @Test func offlineCTAIsOpaqueDisabledNamedAndHasAnIcon() throws {
        let button = UKPurpleActionButton(title: ViewAllCta.viewFullLeaderboard, card: Instrument.lead.label, identifier: "song-preview")
        button.setOfflineDisabled(true, title: ViewAllCta.fullLeaderboardAvailableOnline, card: Instrument.lead.label, hint: "Reconnect to view scores beyond the Top 10.")
        #expect(!button.isEnabled)
        #expect(button.alpha == 1)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #expect(button.backgroundColor?.getRed(&r, green: &g, blue: &b, alpha: &a) == true)
        #expect(abs(r - 0x4B / 255.0) < 0.01 && abs(g - 0x2E / 255.0) < 0.01 && abs(b - 0x7A / 255.0) < 0.01 && a == 1)
        let label = try #require(wsViews(button).compactMap { $0 as? UILabel }.first)
        var lr: CGFloat = 0, lg: CGFloat = 0, lb: CGFloat = 0, la: CGFloat = 0
        #expect(label.textColor.getRed(&lr, green: &lg, blue: &lb, alpha: &la) == true)
        #expect(lr == 1 && lg == 1 && lb == 1 && la == 1 && label.alpha == 1)
        #expect(button.accessibilityTraits.contains(.notEnabled))
        #expect(button.accessibilityLabel == "Full Leaderboard Available Online, Lead")
        #expect(button.accessibilityHint == "Reconnect to view scores beyond the Top 10.")
        #expect(wsViews(button).contains { ($0 as? UIImageView)?.image != nil && !$0.isHidden })
        button.setOfflineDisabled(false, title: ViewAllCta.viewFullLeaderboard, card: Instrument.lead.label, hint: nil)
        #expect(button.isEnabled)
        #expect(!button.accessibilityTraits.contains(.notEnabled))
        #expect(button.accessibilityLabel == "View Full Leaderboard, Lead")
    }

    @Test func offlineRoutingErrorMapsToUnavailableWithDisabledCTA() async throws {
        let (session, _, root) = try await WS8SuggestionsFixture.session(band: false, subjectPublication: 7)
        defer { try? FileManager.default.removeItem(at: root) }
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        let song = try songTop10FixtureSong()
        let navigator = WSSuggestionsNavigator()
        let view = UKSongScorePreviewView(song: song, instrument: .lead, context: .init(session: session, navigator: navigator), preloaded: nil)
        let host = UIViewController()
        host.view.addSubview(view)
        let window = wsMount(host)
        defer { window.isHidden = true }
        try await wsWait {
            wsViews(view).contains { $0 is UKServiceStatusInlineView }
                && (wsView("fst.song-detail.leaderboard.\(Instrument.lead.rawValue)", view) as? UKPurpleActionButton)?.isEnabled == false
        }
        let cta = try #require(wsView("fst.song-detail.leaderboard.\(Instrument.lead.rawValue)", view) as? UKPurpleActionButton)
        #expect(cta.accessibilityLabel == "Full Leaderboard Available Online, Lead")
        #expect(cta.accessibilityTraits.contains(.notEnabled))
    }

    @Test func emptyLeewayTruncatedPreviewShowsUpdatedFootnoteAndDisabledCTA() async throws {
        let (session, _, root) = try await WS8SuggestionsFixture.session(band: false, subjectPublication: 7)
        defer { try? FileManager.default.removeItem(at: root) }
        let song = try songTop10FixtureSong()
        let emptyPayload = LeaderboardPayload(
            page: 1,
            leaderboard: LeaderboardResponse(songId: song.songId, instrument: Instrument.lead.rawValue, showLeaderboardEntryTotals: true, count: 0, totalEntries: 25, localEntries: 0, entries: []),
            publicationId: 7, observedPublicationId: 7, isStale: false, isLeewayTruncated: true
        )
        let navigator = WSSuggestionsNavigator()
        let view = UKSongScorePreviewView(song: song, instrument: .lead, context: .init(session: session, navigator: navigator), preloaded: .loaded(emptyPayload))
        let labels = wsViews(view).compactMap { ($0 as? UILabel)?.text }
        #expect(labels.contains("25 entries"))
        let empty = try #require(wsView("fst.song-detail.filtered-empty.\(Instrument.lead.rawValue)", view) as? UILabel)
        #expect(empty.text == "No valid Lead scores match the current invalid-score filter.")
        let note = try #require(wsView("fst.song-detail.leeway-note.\(Instrument.lead.rawValue)", view) as? UILabel)
        #expect(note.text == "Showing 0 valid scores from offline Top 10. Reconnect for more filtered scores.")
        #expect(!labels.contains { $0.contains("No scores recorded yet") || $0.contains("When scores are submitted") })
        let cta = try #require(wsView("fst.song-detail.leaderboard.\(Instrument.lead.rawValue)", view) as? UKPurpleActionButton)
        #expect(!cta.isEnabled)
        #expect(cta.accessibilityLabel == "Full Leaderboard Available Online, Lead")
    }

    @Test func onlineTimeoutFallbackStillShowsLeewayFootnoteWhenTruncated() async throws {
        let (session, _, root) = try await WS8SuggestionsFixture.session(band: false, subjectPublication: 7, online: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let song = try songTop10FixtureSong()
        let entry = try JSONDecoder().decode(LeaderboardEntry.self, from: Data(#"{"accountId":"p1","displayName":"Player 1","rank":1,"score":100000,"accuracy":100000,"isFullCombo":true,"stars":5,"season":1,"difficulty":4,"percentile":100}"#.utf8))
        let staleTruncated = LeaderboardPayload(
            page: 1,
            leaderboard: LeaderboardResponse(songId: song.songId, instrument: Instrument.lead.rawValue, showLeaderboardEntryTotals: true, count: 1, totalEntries: 25, localEntries: 1, entries: [entry]),
            publicationId: 7, observedPublicationId: 7, isStale: true, isLeewayTruncated: true
        )
        let navigator = WSSuggestionsNavigator()
        let view = UKSongScorePreviewView(song: song, instrument: .lead, context: .init(session: session, navigator: navigator), preloaded: .loaded(staleTruncated))
        #expect(session.dataRouter.connectivity == .online)
        let note = try #require(wsView("fst.song-detail.leeway-note.\(Instrument.lead.rawValue)", view) as? UILabel)
        #expect(note.text == "Showing 1 valid scores from offline Top 10. Reconnect for more filtered scores.")
    }
}

@Suite("Song band preview offline CTA", .serialized)
@MainActor
struct UKSongBandPreviewTests {
    @Test func missingAccuracyOmitsBadgeAndVoiceOverButKeepsFullCombo() {
        let entry = songTop10BandEntry()
        let footer = UKSongBandScoreFooterView(entry: entry, highlighted: true, layout: .inline)
        #expect(!wsViews(footer).contains { $0 is UKAccuracyBadgeView })
        #expect(SongBandPreviewText.spokenLabel(entry, selected: true).contains("full combo"))
        #expect(!SongBandPreviewText.spokenLabel(entry, selected: true).contains("accuracy"))
        #expect(wsViews(UKSongBandScoreFooterView(entry: songTop10BandEntry(accuracy: 99_000), highlighted: true, layout: .inline)).contains { $0 is UKAccuracyBadgeView })
    }

    @Test func retainedPreviewRecomputesCTAAndOfflineFootnoteDuringLoadingAndFailure() async throws {
        let (session, _, root) = try await WS8SuggestionsFixture.session(band: false, subjectPublication: 7, online: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let song = try songTop10FixtureSong()
        let preview = SongBandLeaderboardPreview(bandType: BandType.duets.rawValue, totalEntries: 12, entries: [songTop10BandEntry(accuracy: 99_000)])
        let payload = SongBandLeaderboardsPayload(response: .init(songId: song.songId, showLeaderboardEntryTotals: true, bands: [preview]), publicationId: 7, observedPublicationId: 7, isStale: false)
        let navigator = WSSuggestionsNavigator()
        let view = UKSongBandPreviewView(song: song, bandType: .duets, state: .loaded(payload, playerBandTypes: [.duets]), context: .init(session: session, navigator: navigator), onRetry: {})
        #expect(wsView("fst.song-detail.band-offline-note.Band_Duets", view) == nil)
        let onlineCTA = try #require(wsView("fst.song-detail.band-leaderboard.Band_Duets", view) as? UKPurpleActionButton)
        #expect(onlineCTA.isEnabled)

        // Transition into .loading while offline: retained preview must add the offline footnote and disable CTA.
        session.dataRouter.updateConnectivity(.offline)
        view.state = .loading
        #expect(wsView("fst.song-detail.band-offline-note.Band_Duets", view) != nil)
        let offlineCTA = try #require(wsView("fst.song-detail.band-leaderboard.Band_Duets", view) as? UKPurpleActionButton)
        #expect(!offlineCTA.isEnabled)
        #expect(offlineCTA.accessibilityLabel == "Full Leaderboard Available Online, Duos")

        // Transition back online during .failed while retaining the payload: footnote clears and CTA re-enables.
        session.dataRouter.updateConnectivity(.online)
        try await wsWait { session.dataRouter.connectivity == .online }
        view.state = .failed(ServiceIssue(stringLiteral: "Temporary failure"))
        #expect(wsView("fst.song-detail.band-offline-note.Band_Duets", view) == nil)
        let restoredCTA = try #require(wsView("fst.song-detail.band-leaderboard.Band_Duets", view) as? UKPurpleActionButton)
        #expect(restoredCTA.isEnabled)
        #expect(restoredCTA.accessibilityLabel == "View Full Leaderboard, Duos")
    }

    @Test func emptyLoadedOfflinePreviewShowsDisabledCTA() async throws {
        let (session, _, root) = try await WS8SuggestionsFixture.session(band: false, subjectPublication: 7)
        defer { try? FileManager.default.removeItem(at: root) }
        let song = try songTop10FixtureSong()
        let preview = SongBandLeaderboardPreview(bandType: BandType.duets.rawValue, totalEntries: 0, entries: [])
        let payload = SongBandLeaderboardsPayload(response: .init(songId: song.songId, showLeaderboardEntryTotals: true, bands: [preview]), publicationId: 7, observedPublicationId: 7, isStale: false)
        let navigator = WSSuggestionsNavigator()
        let view = UKSongBandPreviewView(song: song, bandType: .duets, state: .loaded(payload, playerBandTypes: []), context: .init(session: session, navigator: navigator), onRetry: {})
        let cta = try #require(wsView("fst.song-detail.band-leaderboard.Band_Duets", view) as? UKPurpleActionButton)
        #expect(!cta.isEnabled)
        #expect(cta.accessibilityLabel == "Full Leaderboard Available Online, Duos")
    }

    @Test func retainedPreviewDropsStaleSelectedBandFooterOnSelectionChange() async throws {
        let transport = UKLiveBoardStubTransport()
        let client = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let oldBand = SelectedBandIdentity(bandType: .duets, teamKey: "a:b", displayName: "Old Band")
        let song = try songTop10FixtureSong()
        let topEntry = SongBandLeaderboardEntry(
            bandId: "22222222-2222-2222-2222-222222222222", bandType: BandType.duets.rawValue,
            teamKey: "x:y", comboId: nil, members: songTop10BandEntry().members,
            score: 5000, rank: 1, accuracy: 99_500, isFullCombo: true, stars: 5, season: 1, difficulty: 4,
            percentile: 1, endTime: nil
        )
        let preview = SongBandLeaderboardPreview(
            bandType: BandType.duets.rawValue, totalEntries: 25,
            entries: [topEntry], selectedBandEntry: songTop10BandEntry(accuracy: 99_000)
        )
        let payload = SongBandLeaderboardsPayload(
            response: .init(songId: song.songId, showLeaderboardEntryTotals: true, bands: [preview]),
            publicationId: 7, observedPublicationId: 7, isStale: false
        )
        let navigator = WSSuggestionsNavigator()
        let selectedID = "fst.song-detail.band-selected.Band_Duets"

        // Provenance invalidation: same band stays selected, but band scores advance to pub 8
        // while payload retains pub 7 -> drop footer.
        let provTransport = UKLiveBoardStubTransport()
        let provClient = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: provTransport)
        let provSession = FestivalSession(factory: { provClient }, debugSelectedBand: oldBand)
        provSession.dataRouter.updateConnectivity(.online)
        await provSession.refreshSelectedBand()
        #expect(provSession.hasCurrentBandScores(forCatalogue: 7))
        let provView = UKSongBandPreviewView(song: song, bandType: .duets, state: .loaded(payload, playerBandTypes: []), context: .init(session: provSession, navigator: navigator), onRetry: {})
        #expect(wsView(selectedID, provView) != nil)
        provTransport.publicationId = 8
        await provSession.refreshSelectedBand()
        await provSession.awaitPublicationStaging()
        #expect(!provSession.hasCurrentBandScores(forCatalogue: 7))
        provView.state = .failed(ServiceIssue(stringLiteral: "Temporary failure"))
        try await wsWait { wsView(selectedID, provView) == nil }
        #expect(wsView(selectedID, provView) == nil)

        // Switching selection while a refresh fails and retains the old payload must drop the old band footer.
        let session = FestivalSession(factory: { client }, debugSelectedBand: oldBand)
        session.dataRouter.updateConnectivity(.online)
        await session.refreshSelectedBand()
        let view = UKSongBandPreviewView(song: song, bandType: .duets, state: .loaded(payload, playerBandTypes: []), context: .init(session: session, navigator: navigator), onRetry: {})
        #expect(wsView(selectedID, view) != nil)

        let profile = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data(#"{"accountId":"p1","displayName":"Player 1","totalScores":0,"scores":[]}"#.utf8))
        let profilePayload = PlayerProfilePayload(profile: profile, state: .available, publicationId: 7, observedPublicationId: 7, isStale: false)
        try session.selectPlayer(PlayerSearchResult(accountId: "p1", displayName: "Player 1"), from: profilePayload)
        view.state = .failed(ServiceIssue(stringLiteral: "Temporary failure"))
        try await wsWait { wsView(selectedID, view) == nil }
        #expect(wsView(selectedID, view) == nil)

        // A different selected band must not display the prior band's synthesized footer either.
        let otherSession = FestivalSession(
            factory: { client },
            debugSelectedBand: SelectedBandIdentity(bandType: .duets, teamKey: "c:d", displayName: "New Band")
        )
        let otherView = UKSongBandPreviewView(song: song, bandType: .duets, state: .loaded(payload, playerBandTypes: []), context: .init(session: otherSession, navigator: navigator), onRetry: {})
        #expect(wsView(selectedID, otherView) == nil)
    }
}

private final class UKLiveBoardStubTransport: HTTPTransport, @unchecked Sendable {
    nonisolated(unsafe) var publicationId = 7

    func send(_ request: URLRequest) async throws -> HTTPResult {
        let path = request.url?.path ?? ""
        let pub = publicationId
        if !path.hasSuffix("/api/publication"),
           let pinned = request.value(forHTTPHeaderField: "X-FST-Publication-Id"),
           pinned != "\(pub)" {
            return HTTPResult(status: 409, data: Data(#"{"status":"publication_changed"}"#.utf8), headers: [:])
        }
        let body: String
        if path.hasSuffix("/api/publication") {
            body = #"{"contractVersion":1,"publicationId":\#(pub),"publishedScrapeId":\#(pub),"pinningEnabled":true,"readyForPinning":true,"unreadySurfaces":[]}"#
        } else if path.hasSuffix("/api/songs") {
            body = #"{"count":1,"songs":[{"songId":"s1","title":"Song 1","artist":"Artist","duration":180,"difficulties":{"Solo_Guitar":4}}]}"#
        } else if path.hasSuffix("/api/shop") {
            body = #"{"count":0,"songs":[]}"#
        } else if path.hasSuffix("/song-rows") {
            body = #"{"bandType":"Band_Duets","teamKey":"a:b","comboId":null,"count":1,"entries":[{"songId":"s1","comboId":null,"rank":14,"totalEntries":25,"percentile":56,"score":1234,"accuracy":99000,"isFullCombo":true,"stars":5,"season":1,"endTime":"2026-01-01T00:00:00Z"}]}"#
        } else if path.contains("/bands/") {
            body = #"{"songId":"s1","bandType":"Band_Duets","showLeaderboardEntryTotals":true,"count":1,"totalEntries":12,"localEntries":1,"entries":[{"bandId":"11111111-1111-1111-1111-111111111111","bandType":"Band_Duets","teamKey":"a:b","members":[{"accountId":"a","displayName":"Alice","instruments":[]}],"score":1234,"rank":1,"accuracy":99000,"isFullCombo":true,"stars":5,"season":1,"difficulty":4,"percentile":1}]}"#
        } else {
            body = #"{"songId":"s1","instrument":"Solo_Guitar","showLeaderboardEntryTotals":true,"count":1,"totalEntries":12,"localEntries":1,"entries":[{"accountId":"p1","displayName":"Player 1","rank":1,"score":100000,"accuracy":100000,"isFullCombo":true,"stars":5,"season":1,"difficulty":4,"percentile":100}]}"#
        }
        return HTTPResult(status: 200, data: Data(body.utf8), headers: ["X-FST-Publication-Id": "\(pub)"])
    }
}

@Suite("Song board offline routing", .serialized)
@MainActor
struct UKSongBoardViewControllerTests {
    @Test func fullBoardsAreUnavailableWithoutAViewTopAction() async throws {
        let solo = OfflineReadRequest.songSoloBoard(songId: "s", instrument: .lead, page: 1, pageSize: 25, leeway: nil)
        let band = OfflineReadRequest.songBandBoard(songId: "s", bandType: .duets, page: 1, pageSize: 25)
        #expect(OfflineRoutingPolicy.route(solo, .init(connectivity: .offline)) == .unavailable(.profileDetailRequiresConnection(.soloSongLeaderboard)))
        #expect(OfflineRoutingPolicy.route(band, .init(connectivity: .offline)) == .unavailable(.profileDetailRequiresConnection(.bandSongLeaderboard)))
        #expect(OfflineUnavailability.profileDetailRequiresConnection(.soloSongLeaderboard).title == "Full Leaderboard Available Online")

        let (session, _, root) = try await WS8SuggestionsFixture.session(band: false, subjectPublication: 7)
        defer { try? FileManager.default.removeItem(at: root) }
        let song = try songTop10FixtureSong()
        let navigator = WSSuggestionsNavigator()
        let soloTitleID = try #require(OfflineUnavailability.profileDetailRequiresConnection(.soloSongLeaderboard).identifier)
        let soloVC = UKSongLeaderboardViewController(context: .init(session: session, navigator: navigator), song: song, instrument: .lead, page: 1, focusSelected: false)
        let soloWindow = wsMount(soloVC)
        defer { soloWindow.isHidden = true }
        try await wsWait { (wsView(soloTitleID, soloVC.view) as? UILabel)?.text == "Full Leaderboard Available Online" }
        let soloRetry = try #require(wsView("fst.service-status.retry", soloVC.view) as? UIButton)
        #expect(!soloRetry.isHidden && soloRetry.isEnabled && soloRetry.configuration?.title == "Retry")
        #expect(!wsViews(soloVC.view).compactMap { ($0 as? UIButton)?.configuration?.title ?? ($0 as? UILabel)?.text }.contains { $0.hasPrefix("View Top") })

        let bandTitleID = try #require(OfflineUnavailability.profileDetailRequiresConnection(.bandSongLeaderboard).identifier)
        let bandVC = UKSongBandLeaderboardViewController(context: .init(session: session, navigator: navigator), song: song, bandType: BandType.duets.rawValue, page: 1, focus: nil)
        let bandWindow = wsMount(bandVC)
        defer { bandWindow.isHidden = true }
        try await wsWait { (wsView(bandTitleID, bandVC.view) as? UILabel)?.text == "Full Leaderboard Available Online" }
        let bandRetry = try #require(wsView("fst.service-status.retry", bandVC.view) as? UIButton)
        #expect(!bandRetry.isHidden && bandRetry.isEnabled && bandRetry.configuration?.title == "Retry")
        #expect(!wsViews(bandVC.view).compactMap { ($0 as? UIButton)?.configuration?.title ?? ($0 as? UILabel)?.text }.contains { $0.hasPrefix("View Top") })

        // Cold full-board Retry must clear a transport-offline latch and load live rows.
        let liveClient = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: UKLiveBoardStubTransport())
        let latchedSession = FestivalSession(factory: { liveClient })
        latchedSession.dataRouter.updateConnectivity(.online)
        latchedSession.dataRouter.transportFailed(URLError(.notConnectedToInternet))
        #expect(latchedSession.dataRouter.connectivity == .offline)

        let latchedSoloVC = UKSongLeaderboardViewController(context: .init(session: latchedSession, navigator: navigator), song: song, instrument: .lead, page: 1, focusSelected: false)
        let latchedSoloWindow = wsMount(latchedSoloVC)
        defer { latchedSoloWindow.isHidden = true }
        try await wsWait { (wsView(soloTitleID, latchedSoloVC.view) as? UILabel)?.text == "Full Leaderboard Available Online" }
        let latchedSoloRetry = try #require(wsView("fst.service-status.retry", latchedSoloVC.view) as? UIButton)
        #expect(!latchedSoloRetry.isHidden && latchedSoloRetry.isEnabled)
        latchedSoloRetry.sendActions(for: .primaryActionTriggered)
        try await wsWait { latchedSession.dataRouter.connectivity == .online && !latchedSoloVC.boardView.rowIDs.isEmpty }
        #expect(latchedSession.dataRouter.connectivity == .online)
        #expect(!latchedSoloVC.boardView.rowIDs.isEmpty)

        latchedSession.dataRouter.transportFailed(URLError(.notConnectedToInternet))
        #expect(latchedSession.dataRouter.connectivity == .offline)
        let latchedBandVC = UKSongBandLeaderboardViewController(context: .init(session: latchedSession, navigator: navigator), song: song, bandType: BandType.duets.rawValue, page: 1, focus: nil)
        let latchedBandWindow = wsMount(latchedBandVC)
        defer { latchedBandWindow.isHidden = true }
        try await wsWait { (wsView(bandTitleID, latchedBandVC.view) as? UILabel)?.text == "Full Leaderboard Available Online" }
        let latchedBandRetry = try #require(wsView("fst.service-status.retry", latchedBandVC.view) as? UIButton)
        #expect(!latchedBandRetry.isHidden && latchedBandRetry.isEnabled)
        latchedBandRetry.sendActions(for: .primaryActionTriggered)
        try await wsWait { latchedSession.dataRouter.connectivity == .online && !latchedBandVC.boardView.rowIDs.isEmpty }
        #expect(latchedSession.dataRouter.connectivity == .online)
        #expect(!latchedBandVC.boardView.rowIDs.isEmpty)
    }

    @Test func liveFullBoardsClearRowsAndShowUnavailableWhenGoingOffline() async throws {
        let client = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: UKLiveBoardStubTransport())
        let session = FestivalSession(factory: { client })
        session.dataRouter.updateConnectivity(.online)
        let song = try songTop10FixtureSong()
        let navigator = WSSuggestionsNavigator()

        let soloTitleID = try #require(OfflineUnavailability.profileDetailRequiresConnection(.soloSongLeaderboard).identifier)
        let soloVC = UKSongLeaderboardViewController(context: .init(session: session, navigator: navigator), song: song, instrument: .lead, page: 1, focusSelected: false)
        let soloWindow = wsMount(soloVC)
        defer { soloWindow.isHidden = true }
        try await wsWait { !soloVC.boardView.rowIDs.isEmpty }
        session.dataRouter.transportFailed(URLError(.notConnectedToInternet))
        try await wsWait {
            soloVC.boardView.rowIDs.isEmpty
                && (wsView(soloTitleID, soloVC.view) as? UILabel)?.text == "Full Leaderboard Available Online"
        }
        #expect(soloVC.boardView.rowIDs.isEmpty)
        let soloRetry = try #require(wsView("fst.service-status.retry", soloVC.view) as? UIButton)
        #expect(!soloRetry.isHidden && soloRetry.isEnabled && soloRetry.configuration?.title == "Retry")
        #expect(!wsViews(soloVC.view).compactMap { ($0 as? UIButton)?.configuration?.title ?? ($0 as? UILabel)?.text }.contains { $0.hasPrefix("View Top") })
        soloRetry.sendActions(for: .primaryActionTriggered)
        try await wsWait { session.dataRouter.connectivity == .online && !soloVC.boardView.rowIDs.isEmpty }
        #expect(session.dataRouter.connectivity == .online)
        #expect(!soloVC.boardView.rowIDs.isEmpty)

        let bandTitleID = try #require(OfflineUnavailability.profileDetailRequiresConnection(.bandSongLeaderboard).identifier)
        let bandVC = UKSongBandLeaderboardViewController(context: .init(session: session, navigator: navigator), song: song, bandType: BandType.duets.rawValue, page: 1, focus: nil)
        let bandWindow = wsMount(bandVC)
        defer { bandWindow.isHidden = true }
        try await wsWait { !bandVC.boardView.rowIDs.isEmpty }
        session.dataRouter.transportFailed(URLError(.notConnectedToInternet))
        try await wsWait {
            bandVC.boardView.rowIDs.isEmpty
                && (wsView(bandTitleID, bandVC.view) as? UILabel)?.text == "Full Leaderboard Available Online"
        }
        #expect(bandVC.boardView.rowIDs.isEmpty)
        let bandRetry = try #require(wsView("fst.service-status.retry", bandVC.view) as? UIButton)
        #expect(!bandRetry.isHidden && bandRetry.isEnabled && bandRetry.configuration?.title == "Retry")
        #expect(!wsViews(bandVC.view).compactMap { ($0 as? UIButton)?.configuration?.title ?? ($0 as? UILabel)?.text }.contains { $0.hasPrefix("View Top") })
        bandRetry.sendActions(for: .primaryActionTriggered)
        try await wsWait { session.dataRouter.connectivity == .online && !bandVC.boardView.rowIDs.isEmpty }
        #expect(session.dataRouter.connectivity == .online)
        #expect(!bandVC.boardView.rowIDs.isEmpty)
    }
}

@Suite("Offline routing policy", .serialized)
@MainActor
struct OfflineRoutingPolicyTests {
    @Test func fullBoardsAreLiveOnlineAndUnavailableOffline() {
        let request = OfflineReadRequest.songSoloBoard(songId: "s", instrument: .lead, page: 1, pageSize: 25, leeway: nil)
        #expect(OfflineRoutingPolicy.route(request, .init(connectivity: .online)) == .live(fallback: .none))
        #expect(OfflineRoutingPolicy.route(request, .init(connectivity: .offline)) == .unavailable(.profileDetailRequiresConnection(.soloSongLeaderboard)))
    }
}

@MainActor
private final class WSSuggestionsNavigator: UKNavigating {
    var routes: [AppRoute] = []
    var focus: [SyncSettingsFocusRequest?] = []
    var sheets: [UIViewController] = []
    func push(_ route: AppRoute) { routes.append(route) }
    func pop() {}
    func replaceTop(with route: AppRoute) {}
    func select(_ section: FestivalSection) {}
    func openDrawer() {}
    func presentProfile() {}
    func presentSheet(_ controller: UIViewController, detents: [UISheetPresentationController.Detent]?) { sheets.append(controller) }
    func openSyncSettings(focusRequest: SyncSettingsFocusRequest?) { focus.append(focusRequest) }
}

@MainActor
private func wsViews(_ root: UIView) -> [UIView] { [root] + root.subviews.flatMap(wsViews) }

@MainActor
private func wsVisibleViews(_ root: UIView) -> [UIView] {
    guard !root.isHidden else { return [] }
    return [root] + root.subviews.flatMap(wsVisibleViews)
}

@MainActor
private func wsView(_ id: String, _ root: UIView) -> UIView? {
    wsVisibleViews(root).first { $0.accessibilityIdentifier == id }
}

@MainActor
private func wsMount(_ vc: UIViewController) -> UIWindow {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        .first { $0.activationState == .foregroundActive }
        ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    let window = scene.map(UIWindow.init(windowScene:))
        ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
    window.rootViewController = UINavigationController(rootViewController: vc)
    window.makeKeyAndVisible()
    window.layoutIfNeeded()
    return window
}

@MainActor
private func wsWait(
    _ condition: @MainActor () -> Bool,
    detail: @MainActor () -> String = { "" },
    sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    let deadline = ContinuousClock.now + .seconds(8)
    while ContinuousClock.now < deadline {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(30))
    }
    let extra = detail()
    Issue.record(
        extra.isEmpty ? "Suggestions UIKit state did not settle" : "Suggestions UIKit state did not settle (\(extra))",
        sourceLocation: sourceLocation
    )
}

@Suite("UIKit Suggestions offline and band", .serialized)
@MainActor
struct UKSuggestionsOfflineAndBandTests {
    @Test func unavailableCTAUsesCrossDomainFocusAndRecoversWithoutLeavingPage() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(band: true, subjectPublication: 7)
        defer { try? FileManager.default.removeItem(at: root) }
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        let navigator = WSSuggestionsNavigator()
        let page = UKSuggestionsViewController(context: .init(session: session, navigator: navigator), fixedDisplayCount: 2)
        let window = wsMount(page)
        defer { window.isHidden = true }
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        #expect((wsView(OfflineSyncAccessibility.title, page.view) as? UILabel)?.text == "Suggestions Unavailable Offline")
        let cta = try #require(wsView(OfflineSyncAccessibility.settings, page.view) as? UIButton)
        #expect(cta.accessibilityTraits.contains(.button))
        #expect((cta.accessibilityLabel ?? cta.configuration?.title ?? "") == "Open Sync Settings")
        #expect(cta.constraints.contains { $0.firstAttribute == .height && $0.constant >= 44 })
        cta.sendActions(for: .touchUpInside)
        #expect(navigator.focus == [.init(domain: .offlineSuggestions)])
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) == nil && wsView("fst.suggestions.list", page.view) != nil }
        #expect(transport.requests == 0)
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        let scoreCTA = try #require(wsView(OfflineSyncAccessibility.settings, page.view) as? UIButton)
        scoreCTA.sendActions(for: .touchUpInside)
        #expect(navigator.focus.last == .some(.init(domain: .selectedProfileScores)))
        #expect(transport.requests == 0)
    }

    @Test func coldBandListFilterSubjectSwitchAndSongNavigation() async throws {
        let previousFilter = PagePreferenceStore().value(PagePreferences.suggestionsFilter)
        defer { PagePreferenceStore().set(PagePreferences.suggestionsFilter, previousFilter) }
        PagePreferenceStore().set(PagePreferences.suggestionsFilter, .defaults())

        let (session, transport, root) = try await WS8SuggestionsFixture.session(
            band: true,
            subjectPublication: nil,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90),
            songCount: 180
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await WS8SuggestionsFixture.seedBoth(
            session.offlineStore,
            publication: 7,
            rivals: true,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90)
        )
        let navigator = WSSuggestionsNavigator()
        let page = UKSuggestionsViewController(context: .init(session: session, navigator: navigator), fixedDisplayCount: 2)
        let window = wsMount(page)
        defer { window.isHidden = true }
        try await wsWait {
            wsView("fst.suggestions.list", page.view) != nil
                && !page.pageTools.isEmpty
                && wsViews(page.view).contains { $0 is UKSuggestionSongRowView }
        }

        // Verify real cold offline band pagination in UIKit: page 1 mounts compact batch (section 0),
        // and UIKit continuation populates page 2 band categories into section 1 (.continuations) with 0 HTTP.
        let collection = try #require(wsView("fst.suggestions.list", page.view) as? UICollectionView)
        #expect(collection.numberOfItems(inSection: 0) == 1)
        page.requestContinuation(reason: .scroll)
        try await wsWait {
            collection.numberOfSections > 1 && collection.numberOfItems(inSection: 1) >= 6
        }
        #expect(transport.requests == 0)

        // Real rendered song row tap inside page.view pushes .songDetail.
        let renderedRow = try #require(wsViews(page.view).compactMap { $0 as? UKSuggestionSongRowView }.first)
        #expect(renderedRow.accessibilityTraits.contains(.button))
        #expect(renderedRow.frame.height >= 44)
        #expect(!(renderedRow.accessibilityLabel ?? "").contains(", ,"))
        renderedRow.sendActions(for: .touchUpInside)
        #expect(navigator.routes.count == 1)
        if case .songDetail = navigator.routes.first {} else {
            Issue.record("Expected .songDetail route from real rendered suggestion row tap, got \(String(describing: navigator.routes))")
        }

        // Real Filter button tap presents UKSuggestionsFilterViewController, toggles a band switch, and updates active tool tint.
        let filterTool = try #require(page.pageTools.first?.item)
        #expect(filterTool.accessibilityIdentifier == "fst.suggestions.filter-button")
        #expect(filterTool.tintColor == nil)
        filterTool.primaryAction?.performWithSender(filterTool, target: nil)
        try await wsWait { page.presentedViewController != nil }
        let presented = try #require(page.presentedViewController)
        presented.view.layoutIfNeeded()
        let types = SuggestionCategoryType.bandCases
        #expect(types.count == 6)
        for type in types {
            #expect(wsView("fst.suggestions.filter.type.\(type.rawValue)", presented.view) != nil)
        }
        #expect(wsView("fst.suggestions.filter.reset", presented.view) != nil)
        #expect(wsView("fst.suggestions.filter.instrument.Solo_Guitar", presented.view) == nil)
        #expect(wsView("fst.suggestions.filter.instrument-picker", presented.view) == nil)
        #expect(wsView("fst.suggestions.filter.type.songRivals", presented.view) == nil)

        let nearFCRow = try #require(wsView("fst.suggestions.filter.type.nearFC", presented.view))
        let toggle = try #require((nearFCRow as? UISwitch) ?? wsViews(nearFCRow).compactMap { $0 as? UISwitch }.first)
        #expect(toggle.isOn)
        toggle.setOn(false, animated: false)
        toggle.sendActions(for: .valueChanged)
        try await wsWait { page.pageTools.first?.item.tintColor != nil }

        let resetView = try #require(wsView("fst.suggestions.filter.reset", presented.view))
        let resetControl = try #require(
            (resetView as? UIControl) ?? wsViews(resetView).compactMap { $0 as? UIControl }.first
        )
        resetControl.sendActions(for: .touchUpInside)
        try await wsWait { page.pageTools.first?.item.tintColor == nil && toggle.isOn }
        page.dismiss(animated: false)
        try await wsWait { page.presentedViewController == nil }

        // Real AX5 dynamic-type non-truncation & badge accessibility labels.
        let song = try #require(session.committedCatalogPayload?.catalog.songs.first { $0.songId == "s1" })
        let axRow = UKSuggestionSongRowView(
            item: .init(song: song, instrument: nil, stars: 5, percent: 95, fullCombo: false, percentileDisplay: "Top 5%"),
            session: session, categoryKey: "band_near_fc", categoryInstrument: nil, currentSeason: 2, visibleInstruments: []
        )
        #expect(axRow.accessibilityLabel?.contains("Song 1") == true)
        #expect(axRow.accessibilityLabel?.contains("Accuracy 95 percent") == true)
        #expect(!(axRow.accessibilityLabel ?? "").contains(", ,"))
        let axHost = UIView(frame: CGRect(x: 0, y: 0, width: 361, height: 600))
        window.addSubview(axHost)
        defer { axHost.removeFromSuperview() }
        axRow.translatesAutoresizingMaskIntoConstraints = false
        axHost.addSubview(axRow)
        NSLayoutConstraint.activate([
            axRow.topAnchor.constraint(equalTo: axHost.topAnchor),
            axRow.leadingAnchor.constraint(equalTo: axHost.leadingAnchor),
            axRow.trailingAnchor.constraint(equalTo: axHost.trailingAnchor),
        ])
        axHost.traitOverrides.preferredContentSizeCategory = .large
        axHost.updateTraitsIfNeeded()
        axRow.updateTraitsIfNeeded()
        axHost.layoutIfNeeded()
        let standardSize = axRow.systemLayoutSizeFitting(
            CGSize(width: 361, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        axHost.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        axHost.updateTraitsIfNeeded()
        axRow.updateTraitsIfNeeded()
        axHost.setNeedsLayout()
        axHost.layoutIfNeeded()
        let ax5Size = axRow.systemLayoutSizeFitting(
            CGSize(width: 361, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        #expect(axRow.traitCollection.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge)
        #expect(ax5Size.height > standardSize.height)
        #expect(ax5Size.height >= 44)
        #expect(axRow.bounds.height >= ax5Size.height - 1)
        for label in wsViews(axRow).compactMap({ $0 as? UILabel }) where !label.isHidden && !(label.text ?? "").isEmpty {
            let labelFrameInRow = label.convert(label.bounds, to: axRow)
            #expect(labelFrameInRow.minY >= -1 && labelFrameInRow.maxY <= axRow.bounds.height + 1)
            #expect(labelFrameInRow.minX >= -1 && labelFrameInRow.maxX <= axRow.bounds.width + 1)
            let needed = label.sizeThatFits(CGSize(width: max(label.bounds.width, 1), height: .greatestFiniteMagnitude))
            #expect(needed.height <= label.bounds.height + 2)
            #expect(label.numberOfLines == 0 || needed.width <= label.bounds.width + 2)
        }

        let percentile = UKSuggestionSongRowView(item: .init(song: song, instrument: nil, percentileDisplay: "Top 5%"),
            session: session, categoryKey: "band_pct_push", categoryInstrument: nil, currentSeason: 2, visibleInstruments: [])
        #expect(percentile.accessibilityLabel?.contains("Top 5%") == true)
        let stale = UKSuggestionSongRowView(item: .init(song: song, instrument: nil), session: session,
            categoryKey: "band_stale", categoryInstrument: nil, currentSeason: 2, visibleInstruments: [],
            scoresBySong: ["s1": [.lead: try JSONDecoder().decode(PlayerScore.self, from: Data(#"{"si":"s1","ins":"01","sc":100,"sn":1}"#.utf8))]])
        #expect(stale.accessibilityLabel?.contains("Season 1") == true)

        // Subject transitions: band -> clear -> band -> player (band -> player) -> unsynced band, all 0 HTTP.
        session.dispatchPublication(.clearSelectedBand)
        try await wsWait { wsView("fst.suggestions.empty", page.view) != nil }
        session.dispatchPublication(.selectDebugBand(WS8SuggestionsFixture.band))
        try await wsWait { wsView("fst.suggestions.empty", page.view) == nil && wsView("fst.suggestions.list", page.view) != nil }
        session.dispatchPublication(.clearSelectedBand)
        session.dispatchPublication(.restoreSelectedPlayer(try WS8SuggestionsFixture.player()))
        try await wsWait {
            session.selectedBand == nil && session.selectedPlayer != nil
                && wsView("fst.suggestions.list", page.view) != nil
                && !page.pageTools.isEmpty
        }
        session.dispatchPublication(.deselectPlayer)
        session.dispatchPublication(.selectDebugBand(.init(bandType: .trios, teamKey: "other-team", displayName: "Other Band")))
        try await wsWait { session.selectedBand?.teamKey == "other-team" && wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        #expect(transport.requests == 0)
    }

    @Test func rootShellExposesSuggestionsForBandAndHidesStatisticsRivalsCompete() async throws {
        let root = UKRootViewController()
        root.session.dataRouter.updateConnectivity(.offline)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        root.loadViewIfNeeded()
        window.layoutIfNeeded()

        root.session.dispatchPublication(.deselectPlayer)
        root.session.dispatchPublication(.selectDebugBand(WS8SuggestionsFixture.band))
        try await wsWait { root.sections.contains(.suggestions) && !root.sections.contains(.statistics) }
        #expect(root.sections.contains(.suggestions))
        #expect(!root.sections.contains(.statistics))
        #expect(!root.sections.contains(.rivals))
        #expect(!root.sections.contains(.compete))
        let bandDrawer = DrawerMenu.browse(profile: .band, visibleSections: root.sections, hideShop: false)
        #expect(bandDrawer.contains { $0.intent == .select(.suggestions) })
        #expect(!bandDrawer.contains { $0.id == FestivalSection.statistics.rawValue })
        #expect(!bandDrawer.contains { $0.id == FestivalSection.rivals.rawValue })
        #expect(!bandDrawer.contains { $0.id == FestivalSection.compete.rawValue })

        // Attempting to open player-only Statistics route in band mode is rejected by root navigation.
        let navsBefore = (root.tabs.viewControllers ?? []).compactMap { $0 as? UINavigationController }.map(\.viewControllers.count)
        root.openRoute(.statistics, animated: false)
        let navsAfter = (root.tabs.viewControllers ?? []).compactMap { $0 as? UINavigationController }.map(\.viewControllers.count)
        #expect(navsAfter == navsBefore)
        #expect(!(root.tabs.viewControllers ?? []).compactMap { $0 as? UINavigationController }
            .flatMap(\.viewControllers).contains { $0 is UKStatisticsViewController })

        root.session.dispatchPublication(.clearSelectedBand)
        root.session.dispatchPublication(.restoreSelectedPlayer(try WS8SuggestionsFixture.player()))
        try await wsWait { root.sections.contains(.compete) }
        #expect(root.sections.contains(.suggestions))
        #expect(root.sections.contains(.compete))
        let playerDrawer = DrawerMenu.browse(profile: .player, visibleSections: root.sections, hideShop: false)
        #expect(playerDrawer.contains { $0.id == FestivalSection.rivals.rawValue })
    }

    @Test func coldOfflineUIKitPaginationInitialBatchAndPullToRefresh() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(
            band: false, rivals: true, subjectPublication: 7, songCount: 240, multiPage: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 10)
        let window = wsMount(page)
        defer { window.isHidden = true }
        try await wsWait {
            guard let collection = wsView("fst.suggestions.list", page.view) as? UICollectionView else { return false }
            return collection.visibleCells.contains { $0 is UKSuggestionInitialBatchCell }
                && collection.numberOfSections > 1
                && collection.numberOfItems(inSection: 1) == 0
        }
        let collection = try #require(wsView("fst.suggestions.list", page.view) as? UICollectionView)
        let initialItems = (0..<collection.numberOfSections).reduce(0) { $0 + collection.numberOfItems(inSection: $1) }
        #expect(initialItems == 1)

        try await wsWait {
            if collection.numberOfItems(inSection: 1) > 0 { return true }
            page.requestContinuation(reason: .scroll)
            return false
        }
        let afterItems = (0..<collection.numberOfSections).reduce(0) { $0 + collection.numberOfItems(inSection: $1) }
        #expect(afterItems > initialItems)

        let refreshControl = try #require(collection.refreshControl)
        refreshControl.beginRefreshing()
        refreshControl.sendActions(for: .valueChanged)
        try await wsWait { !refreshControl.isRefreshing && wsView("fst.suggestions.list", page.view) != nil }
        #expect(wsViews(page.view).contains { $0 is UKSuggestionCardView })
        #expect(transport.requests == 0)
    }

    @Test func reconnectingOnlineExitsUnavailableWithoutLeavingPage() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(band: true, subjectPublication: 7)
        defer { try? FileManager.default.removeItem(at: root) }
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
        let window = wsMount(page)
        defer { window.isHidden = true }
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        transport.goOnline()
        let fresh = try #require(try await session.songsStore.catalogPayload())
        session.setPublicationForTesting(publicationId: 7)
        session.committedCatalog = fresh
        session.dataRouter.updateConnectivity(.online)
        session.bumpSyncRevisions([.publication, .songs, .offlineData])
        try await Task.sleep(for: .seconds(1))
        #expect(session.dataRouter.connectivity == .online)
        #expect(session.bandLoadState == .available)
        let allowed = ["/api/publication", "/api/songs", "/api/rankings/bands/Band_Duets/\(WS8SuggestionsFixture.team)/song-rows"]
        #expect(transport.requestedPaths.allSatisfy { allowed.contains($0) })
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) == nil && !page.pageTools.isEmpty }
        #expect(wsView("fst.suggestions.list", page.view) != nil)
    }

    @Test func publicationMismatchShowsPausedAndRecoversAfterMatchingSubject() async throws {
        // Case 1: Startup mismatch shows full paused state and recovers once matching publication arrives.
        let (session, _, root) = try await WS8SuggestionsFixture.session(band: true, subjectPublication: 6)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
        let window = wsMount(page)
        defer { window.isHidden = true }
        try await wsWait { wsView("fst.suggestions.paused", page.view) != nil }
        #expect(page.pageTools.isEmpty)
        try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 7, band: true)
        session.bumpSyncRevisions([.selectedBandScores, .offlineData])
        try await wsWait {
            wsView("fst.suggestions.paused", page.view) == nil
                && !page.pageTools.isEmpty
                && wsViews(page.view).contains { $0 is UKSuggestionSongRowView }
        }

        // Case 2: Mounted loaded mix rolls catalogue to pub 8 while band scores stay at pub 7 ->
        // paused banner appears ABOVE retained cards, Filter is hidden, and matching pub 8 clears the banner.
        try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8)
        session.bumpSyncRevisions([.songs, .publication])
        try await wsWait {
            wsView("fst.suggestions.paused", page.view) != nil
                && wsView("fst.suggestions.list", page.view) != nil
                && wsViews(page.view).contains { $0 is UKSuggestionSongRowView }
        }
        #expect(page.pageTools.isEmpty)

        try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: true, includeBandSummary: true)
        await session.refreshSelectedBand()
        session.bumpSyncRevisions([.selectedBandScores, .offlineData])
        try await wsWait {
            wsView("fst.suggestions.paused", page.view) == nil
                && !page.pageTools.isEmpty
                && wsViews(page.view).contains { $0 is UKSuggestionSongRowView }
        }
    }

    @Test func accessibilityFocusNotificationsAcrossUnavailablePausedAndRecoveryTransitions() async throws {
        var focusedElement: Any?
        var focusPosts: [(UIAccessibility.Notification, Any?)] = []
        let installHooks: (UKSuggestionsViewController) -> Void = { controller in
            controller.debugVoiceOverRunning = { true }
            controller.debugFocusedVoiceOverElement = { focusedElement }
            controller.debugPostAccessibilityNotification = { notification, argument in
                if notification == .layoutChanged || notification == .screenChanged {
                    focusPosts.append((notification, argument))
                    if let target = argument as? UIView {
                        focusedElement = target
                    }
                }
            }
        }

        // 1. Loaded collection -> Offline Unavailable -> Loaded Recovery.
        let (session, _, root) = try await WS8SuggestionsFixture.session(
            band: true, subjectPublication: 7,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90), songCount: 180
        )
        defer { try? FileManager.default.removeItem(at: root) }
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
        installHooks(page)
        let window = wsMount(page)
        defer { window.isHidden = true }
        try await wsWait {
            wsView("fst.suggestions.list", page.view) != nil
                && wsViews(page.view).contains { $0 is UKSuggestionSongRowView }
        }
        let collection = try #require(wsView("fst.suggestions.list", page.view) as? UICollectionView)
        let initialRow = try #require(wsViews(page.view).compactMap { $0 as? UKSuggestionSongRowView }.first)
        focusedElement = initialRow
        focusPosts.removeAll()

        // Loaded -> Offline Unavailable: moves focus cleanly to the mounted unavailable overlay.
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        let unavailableOverlay = try #require(wsView("fst.suggestions.offline-unavailable", page.view))
        #expect(focusPosts.last?.0 == .layoutChanged)
        let unavailableTarget = try #require(focusPosts.last?.1 as? UIView)
        #expect(unavailableTarget === unavailableOverlay || unavailableTarget.isDescendant(of: unavailableOverlay))
        #expect(unavailableTarget.window != nil)

        // Offline Unavailable (focus on CTA button) -> Loaded Recovery: moves focus off removed overlay onto mounted list.
        let cta = try #require(wsView(OfflineSyncAccessibility.settings, page.view))
        focusedElement = cta
        focusPosts.removeAll()
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait {
            wsView("fst.suggestions.offline-unavailable", page.view) == nil
                && wsView("fst.suggestions.list", page.view) != nil
                && !collection.isHidden
        }
        #expect(focusPosts.last?.0 == .layoutChanged)
        let recoveredTarget = try #require(focusPosts.last?.1 as? UIView)
        #expect(recoveredTarget === collection || recoveredTarget.isDescendant(of: collection))
        #expect(recoveredTarget.window != nil)

        // 2. Loaded -> Retained Pause Banner -> Banner-focused Recovery.
        let mountedRow = try #require(wsViews(collection).compactMap { $0 as? UKSuggestionSongRowView }.first)
        focusedElement = mountedRow
        focusPosts.removeAll()
        try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 180)
        session.bumpSyncRevisions([.songs, .publication])
        try await wsWait {
            wsView("fst.suggestions.paused", page.view) != nil
                && !collection.isHidden
        }
        #expect(focusPosts.contains { $0.0 == .layoutChanged })
        #expect(mountedRow.window != nil)

        let pauseBanner = try #require(wsView("fst.suggestions.paused", collection))
        focusedElement = pauseBanner
        focusPosts.removeAll()
        try await WS8SuggestionsFixture.seed(
            session.offlineStore, publication: 8, band: true,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90), includeBandSummary: true
        )
        await session.refreshSelectedBand()
        session.bumpSyncRevisions([.selectedBandScores, .offlineData])
        try await wsWait { wsView("fst.suggestions.paused", page.view) == nil }
        #expect(focusPosts.last?.0 == .layoutChanged)
        let postBannerTarget = try #require(focusPosts.last?.1 as? UIView)
        #expect(postBannerTarget === collection || postBannerTarget.isDescendant(of: collection))
        #expect(postBannerTarget.window != nil)

        // 3. Cold Paused Overlay -> Loaded Recovery moves focus cleanly onto mounted list.
        let (pausedSession, _, pausedRoot) = try await WS8SuggestionsFixture.session(band: true, subjectPublication: 6)
        defer { try? FileManager.default.removeItem(at: pausedRoot) }
        let pausedPage = UKSuggestionsViewController(context: .init(session: pausedSession), fixedDisplayCount: 2)
        installHooks(pausedPage)
        let pausedWindow = wsMount(pausedPage)
        defer { pausedWindow.isHidden = true }
        try await wsWait { wsView("fst.suggestions.paused", pausedPage.view) != nil }
        let pausedOverlay = try #require(wsView("fst.suggestions.paused", pausedPage.view))
        focusedElement = pausedOverlay
        focusPosts.removeAll()
        try await WS8SuggestionsFixture.seed(pausedSession.offlineStore, publication: 7, band: true)
        pausedSession.bumpSyncRevisions([.selectedBandScores, .offlineData])
        try await wsWait {
            wsView("fst.suggestions.paused", pausedPage.view) == nil
                && wsView("fst.suggestions.list", pausedPage.view) != nil
        }
        let pausedCollection = try #require(wsView("fst.suggestions.list", pausedPage.view) as? UICollectionView)
        #expect(focusPosts.last?.0 == .layoutChanged)
        let recoveredPausedTarget = try #require(focusPosts.last?.1 as? UIView)
        #expect(recoveredPausedTarget === pausedCollection || recoveredPausedTarget.isDescendant(of: pausedCollection))
        #expect(recoveredPausedTarget.window != nil)
    }

    @Test func voiceOverFocusGuardsPreventExternalFocusStealingAndInactiveTransitions() async throws {
        var voiceOverOn = true
        var focusedElement: Any?
        var focusPosts: [(UIAccessibility.Notification, Any?)] = []

        let (session, _, root) = try await WS8SuggestionsFixture.session(
            band: true, subjectPublication: 7,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90), songCount: 180
        )
        defer { try? FileManager.default.removeItem(at: root) }
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
        page.debugVoiceOverRunning = { voiceOverOn }
        page.debugFocusedVoiceOverElement = { focusedElement }
        page.debugPostAccessibilityNotification = { notification, argument in
            if notification == .layoutChanged || notification == .screenChanged {
                focusPosts.append((notification, argument))
            }
        }
        let window = wsMount(page)
        defer { window.isHidden = true }
        let externalToolbarButton = UIButton(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        window.addSubview(externalToolbarButton)
        defer { externalToolbarButton.removeFromSuperview() }
        let externalA11yElement = UIAccessibilityElement(accessibilityContainer: externalToolbarButton)

        // A. External UIView focus (e.g. nav/toolbar control) is NOT stolen on delayed recovery.
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        focusedElement = externalToolbarButton
        focusPosts.removeAll()
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) == nil && wsView("fst.suggestions.list", page.view) != nil }
        #expect(focusPosts.isEmpty)

        // B. External non-UIView UIAccessibilityElement focus is NOT stolen on retained-pause banner insertion.
        focusedElement = externalA11yElement
        focusPosts.removeAll()
        try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 180)
        session.bumpSyncRevisions([.songs, .publication])
        try await wsWait { wsView("fst.suggestions.paused", page.view) != nil }
        #expect(focusPosts.isEmpty)

        // C. External non-UIView focus is NOT stolen when paused banner clears or when a modal sheet is presented.
        let modal = UIViewController()
        page.present(modal, animated: false)
        try await wsWait { page.presentedViewController === modal }
        focusedElement = wsView("fst.suggestions.paused", page.view)
        focusPosts.removeAll()
        try await WS8SuggestionsFixture.seed(
            session.offlineStore, publication: 8, band: true,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90), includeBandSummary: true
        )
        await session.refreshSelectedBand()
        session.bumpSyncRevisions([.selectedBandScores, .offlineData])
        try await wsWait { wsView("fst.suggestions.paused", page.view) == nil }
        #expect(focusPosts.isEmpty)
        page.dismiss(animated: false)
        try await wsWait { page.presentedViewController == nil }

        // D. VoiceOver turned off during recovery posts nothing.
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        focusedElement = wsView(OfflineSyncAccessibility.settings, page.view)
        voiceOverOn = false
        focusPosts.removeAll()
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) == nil && wsView("fst.suggestions.list", page.view) != nil }
        #expect(focusPosts.isEmpty)

        // E. Leaving the page (viewWillDisappear) cancels pending focus transfer even if VoiceOver is on.
        voiceOverOn = true
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) != nil }
        focusedElement = wsView(OfflineSyncAccessibility.settings, page.view)
        focusPosts.removeAll()
        page.viewWillDisappear(false)
        // Push a covering VC on the nav controller so view is no longer active when recovery finishes.
        let pushed = UIViewController()
        page.navigationController?.pushViewController(pushed, animated: false)
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        try await wsWait { wsView("fst.suggestions.offline-unavailable", page.view) == nil }
        #expect(focusPosts.isEmpty)
    }

    @Test func filteredEmptyMixStillDisclosesRetainedPauseInUIKitForExhaustedAndNonExhaustedMixes() async throws {
        let hideAll = SuggestionFilterSettings(globalTypeOff: Set(SuggestionCategoryType.allCases.map(\.rawValue)))

        // 1. Non-exhausted filtered-empty mix (hasMore == true, underlying categories non-empty, visibleList empty).
        do {
            let (session, transport, root) = try await WS8SuggestionsFixture.session(
                publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 180, multiPage: true
            )
            defer { try? FileManager.default.removeItem(at: root) }
            PagePreferenceStore(defaults: session.syncSettingsStorage).set(PagePreferences.suggestionsFilter, hideAll)
            let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
            let window = wsMount(page)
            defer { window.isHidden = true }
            try await wsWait {
                wsView("fst.suggestions.no-results", page.view) != nil
                    && page.debugMixState.categoriesCount > 0
                    && page.debugMixState.visibleCount == 0
            }
            #expect(page.debugMixState.hasMore)

            // Same-subject publication rollover: must replace "No Suggestions" with the canonical paused disclosure.
            try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 180)
            session.bumpSyncRevisions([.songs, .publication])
            try await wsWait {
                wsView("fst.suggestions.paused", page.view) != nil
                    && wsView("fst.suggestions.no-results", page.view) == nil
                    && page.debugMixState.hasRetainedPause
            }

            // Matching publication 8 scores clear the paused overlay.
            try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: false, rivals: false)
            await session.refreshSelectedPlayer()
            session.bumpSyncRevisions([.selectedPlayerScores, .offlineData])
            try await wsWait {
                wsView("fst.suggestions.paused", page.view) == nil
                    && wsView("fst.suggestions.no-results", page.view) != nil
                    && !page.debugMixState.hasRetainedPause
            }
            #expect(transport.requests == 0)
        }

        // 2. Exhausted filtered-empty mix (hasMore == false, underlying categories non-empty, visibleList empty).
        do {
            let (session, transport, root) = try await WS8SuggestionsFixture.session(
                publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 10, multiPage: false
            )
            defer { try? FileManager.default.removeItem(at: root) }
            PagePreferenceStore(defaults: session.syncSettingsStorage).set(PagePreferences.suggestionsFilter, hideAll)
            let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
            let window = wsMount(page)
            defer { window.isHidden = true }
            try await wsWait {
                wsView("fst.suggestions.no-results", page.view) != nil
                    && page.debugMixState.categoriesCount > 0
                    && page.debugMixState.visibleCount == 0
                    && !page.debugMixState.hasMore
            }

            // Same-subject publication rollover: must disclose the paused state instead of "No Suggestions".
            try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 10)
            session.bumpSyncRevisions([.songs, .publication])
            try await wsWait {
                wsView("fst.suggestions.paused", page.view) != nil
                    && wsView("fst.suggestions.no-results", page.view) == nil
                    && page.debugMixState.hasRetainedPause
            }

            // Matching publication 8 scores clear the paused overlay.
            try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: false, rivals: false)
            await session.refreshSelectedPlayer()
            session.bumpSyncRevisions([.selectedPlayerScores, .offlineData])
            try await wsWait {
                wsView("fst.suggestions.paused", page.view) == nil
                    && wsView("fst.suggestions.no-results", page.view) != nil
                    && !page.debugMixState.hasRetainedPause
            }
            #expect(transport.requests == 0)
        }
    }

    @Test func exhaustedVisibleUIKitMixHidesStartNewMixFooterDuringRetainedPauseAndRestoresOnRecovery() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(
            publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 3, multiPage: false
        )
        defer { try? FileManager.default.removeItem(at: root) }

        let page = UKSuggestionsViewController(context: .init(session: session), fixedDisplayCount: 2)
        let window = wsMount(page)
        defer { window.isHidden = true }

        try await wsWait {
            wsView("fst.suggestions.list", page.view) != nil && page.debugMixState.visibleCount > 0
        }

        // Exhaust the finite visible mix via UIKit continuation so the "Start New Mix" footer appears.
        let deadline = ContinuousClock.now + .seconds(8)
        while page.debugMixState.hasMore && ContinuousClock.now < deadline {
            page.requestContinuation(reason: .boundary)
            try await Task.sleep(for: .milliseconds(30))
        }
        try await wsWait {
            !page.debugMixState.hasMore && page.debugHasExhaustedFooter && !page.debugMixState.hasRetainedPause
        }

        let collection = try #require(wsView("fst.suggestions.list", page.view) as? UICollectionView)
        collection.layoutIfNeeded()
        let footerSection = collection.numberOfSections - 1
        collection.scrollToItem(at: IndexPath(item: 0, section: footerSection), at: .bottom, animated: false)
        collection.layoutIfNeeded()
        try await wsWait {
            wsView("fst.suggestions.start-new-mix", page.view) != nil
        }

        // Same-subject publication rollover retains visible cards, discloses the pause banner, and hides Start New Mix.
        try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 3)
        session.bumpSyncRevisions([.songs, .publication])
        try await wsWait {
            page.debugMixState.hasRetainedPause
                && page.debugMixState.visibleCount > 0
                && !page.debugHasExhaustedFooter
        }
        collection.scrollToItem(at: IndexPath(item: 0, section: 0), at: .top, animated: false)
        collection.layoutIfNeeded()
        try await wsWait {
            wsView("fst.suggestions.paused", page.view) != nil
        }
        let pausedBottomY = max(
            -collection.adjustedContentInset.top,
            collection.contentSize.height - collection.bounds.height + collection.adjustedContentInset.bottom
        )
        collection.setContentOffset(CGPoint(x: 0, y: pausedBottomY), animated: false)
        collection.layoutIfNeeded()
        #expect(wsView("fst.suggestions.start-new-mix", page.view) == nil)

        // Matching publication 8 scores clear the pause banner and restore the exhausted Start New Mix footer.
        try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: false, rivals: false)
        await session.refreshSelectedPlayer()
        session.bumpSyncRevisions([.selectedPlayerScores, .offlineData])
        try await wsWait {
            !page.debugMixState.hasRetainedPause
                && page.debugMixState.visibleCount > 0
                && !page.debugMixState.hasMore
                && page.debugHasExhaustedFooter
        }
        collection.setContentOffset(CGPoint(x: 0, y: -collection.adjustedContentInset.top), animated: false)
        collection.layoutIfNeeded()
        try await wsWait {
            wsView("fst.suggestions.paused", page.view) == nil
        }
        let recoveredFooterSection = collection.numberOfSections - 1
        collection.scrollToItem(at: IndexPath(item: 0, section: recoveredFooterSection), at: .bottom, animated: false)
        collection.layoutIfNeeded()
        try await wsWait {
            wsView("fst.suggestions.start-new-mix", page.view) != nil
        }
        #expect(transport.requests == 0)
    }

    @Test func duoCarouselPaneDisclosesRetainedPauseIncludingFilteredEmptyAndIsolatesPlayerSwitch() async throws {
        let hideAll = SuggestionFilterSettings(globalTypeOff: Set(SuggestionCategoryType.allCases.map(\.rawValue)))

        // 1. Non-empty Duo carousel: retained pause banner, paging/end-card suppression, recovery, and mismatched player switch isolation.
        do {
            let (session, transport, root) = try await WS8SuggestionsFixture.session(
                publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 60
            )
            defer { try? FileManager.default.removeItem(at: root) }
            try await WS8SuggestionsFixture.seedPlayer(session.offlineStore, accountId: WS8SuggestionsFixture.playerB_ID, publication: 6)

            let appStorageSuite = "ws8.dual.ios.nonempty.\(UUID().uuidString)"
            let appStorage = UserDefaults(suiteName: appStorageSuite)!
            defer { appStorage.removePersistentDomain(forName: appStorageSuite) }
            appStorage.set(true, forKey: "fst.accessibility.reduceMotion")

            var latestProbe: SuggestionsCarouselPane.DebugProbe?
            let host = UIHostingController(
                rootView: NavigationStack {
                    SuggestionsCarouselPane(session: session, source: .all) { probe in
                        latestProbe = probe
                    }
                }
                .defaultAppStorage(appStorage)
            )
            let window = wsMount(host)
            defer { window.isHidden = true }

            try await wsWait({
                if case let .loadedCarousel(ids, pause, _, _) = latestProbe?.displayState {
                    return !ids.isEmpty && pause == nil
                }
                return false
            }, detail: { "b1-load: \(String(describing: latestProbe))" })

            // Same-subject publication rollover -> retained pause shown inline alongside retained cards; paging & end card blocked.
            try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 60)
            session.bumpSyncRevisions([.songs, .publication])
            try await wsWait({
                if case let .loadedCarousel(ids, pause, hasMore, showsEndCard) = latestProbe?.displayState {
                    return !ids.isEmpty && pause != nil && !hasMore && !showsEndCard
                }
                return false
            }, detail: { "b1-pause: \(String(describing: latestProbe))" })

            // Matching pub 8 scores clear retained pause.
            try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: false, rivals: false)
            await session.refreshSelectedPlayer()
            session.bumpSyncRevisions([.selectedPlayerScores, .offlineData])
            try await wsWait({
                if case let .loadedCarousel(ids, pause, _, _) = latestProbe?.displayState {
                    return !ids.isEmpty && pause == nil
                }
                return false
            }, detail: { "b1-recover: \(String(describing: latestProbe))" })

            // Switching offline to Player B (mismatched pub 6) must NOT retain Player A's carousel and must pause.
            try await WS8SuggestionsFixture.seedPlayer(session.offlineStore, accountId: WS8SuggestionsFixture.playerB_ID, publication: 6)
            session.dispatchPublication(.restoreSelectedPlayer(try WS8SuggestionsFixture.playerB()))
            try await wsWait({
                if case .paused = latestProbe?.displayState { return true }
                return false
            }, detail: { "b1-switch: \(String(describing: latestProbe))" })
            #expect(transport.requests == 0)
        }

        // 2. Filtered-empty + non-exhausted (hasMore == true) Duo carousel must disclose retained pause instead of loading spinner.
        do {
            let (session, transport, root) = try await WS8SuggestionsFixture.session(
                publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 180, multiPage: true
            )
            defer { try? FileManager.default.removeItem(at: root) }
            PagePreferenceStore(defaults: session.syncSettingsStorage).set(PagePreferences.suggestionsFilter, hideAll)

            let appStorageSuite = "ws8.dual.ios.filtered.nonexhausted.\(UUID().uuidString)"
            let appStorage = UserDefaults(suiteName: appStorageSuite)!
            defer { appStorage.removePersistentDomain(forName: appStorageSuite) }

            var latestProbe: SuggestionsCarouselPane.DebugProbe?
            let host = UIHostingController(
                rootView: NavigationStack {
                    SuggestionsCarouselPane(session: session, source: .all) { probe in
                        latestProbe = probe
                    }
                }
                .defaultAppStorage(appStorage)
            )
            let window = wsMount(host)
            defer { window.isHidden = true }

            // Wait deterministically for loaded mix with non-empty underlying categories, empty visible list, and hasMore == true.
            try await wsWait({
                guard let probe = latestProbe else { return false }
                return probe.displayState == .loading && probe.categoriesCount > 0 && probe.hasMore && !probe.hasRetainedPause
            }, detail: { "b2-load: \(String(describing: latestProbe))" })

            try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 180)
            session.bumpSyncRevisions([.songs, .publication])
            try await wsWait({
                guard let probe = latestProbe, case .paused = probe.displayState else { return false }
                return probe.categoriesCount > 0 && probe.hasRetainedPause
            }, detail: { "b2-pause: \(String(describing: latestProbe))" })
            #expect(transport.requests == 0)
        }

        // 3. Filtered-empty + exhausted (hasMore == false) Duo carousel must disclose retained pause instead of "No Suggestions".
        do {
            let (session, transport, root) = try await WS8SuggestionsFixture.session(
                publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 3, multiPage: false
            )
            defer { try? FileManager.default.removeItem(at: root) }

            let appStorageSuite = "ws8.dual.ios.filtered.exhausted.\(UUID().uuidString)"
            let appStorage = UserDefaults(suiteName: appStorageSuite)!
            defer { appStorage.removePersistentDomain(forName: appStorageSuite) }

            var latestProbe: SuggestionsCarouselPane.DebugProbe?
            let vm3 = SuggestionsViewModel(filter: PagePreferenceStore(defaults: session.syncSettingsStorage).value(PagePreferences.suggestionsFilter))
            let host = UIHostingController(
                rootView: NavigationStack {
                    SuggestionsCarouselPane(session: session, source: .all, viewModel: vm3) { probe in
                        latestProbe = probe
                    }
                }
                .defaultAppStorage(appStorage)
            )
            let window = wsMount(host)
            defer { window.isHidden = true }

            try await wsWait({
                if case let .loadedCarousel(ids, pause, _, _) = latestProbe?.displayState {
                    return !ids.isEmpty && pause == nil
                }
                return false
            }, detail: { "b3-init: \(String(describing: latestProbe))" })

            // Exhaust the finite mix via loadMore, then apply the filter hiding all categories.
            while vm3.hasMore {
                await vm3.loadMore()
            }
            PagePreferenceStore(defaults: session.syncSettingsStorage).set(PagePreferences.suggestionsFilter, hideAll)
            if let encoded = try? JSONEncoder().encode(hideAll) {
                appStorage.set(encoded, forKey: PagePreferences.suggestionsFilter.primaryKey)
            }

            try await wsWait({
                guard let probe = latestProbe else { return false }
                return probe.displayState == .loadedEmpty && probe.categoriesCount > 0 && !probe.hasMore && !probe.hasRetainedPause
            }, detail: { "b3-load: \(String(describing: latestProbe))" })

            try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 3)
            session.bumpSyncRevisions([.songs, .publication])
            try await wsWait({
                guard let probe = latestProbe, case .paused = probe.displayState else { return false }
                return probe.categoriesCount > 0 && probe.hasRetainedPause
            }, detail: { "b3-pause: \(String(describing: latestProbe))" })

            // Matching publication 8 scores clear the retained pause back to loadedEmpty.
            try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: false, rivals: false)
            await session.refreshSelectedPlayer()
            session.bumpSyncRevisions([.selectedPlayerScores, .offlineData])
            try await wsWait({
                guard let probe = latestProbe else { return false }
                return probe.displayState == .loadedEmpty && !probe.hasRetainedPause
            }, detail: { "b3-recover: \(String(describing: latestProbe))" })
            #expect(transport.requests == 0)
        }
    }
}
#endif
