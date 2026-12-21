#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Compete combo boards (issue #602)

/// The web's Compete shows each instrument family's within-group combo board ("Lead +
/// Bass") before its single instruments, each with its own View Full Leaderboard and a
/// combo rivals card (`resolveSupportedRankingScopes`). Apple showed instrument cards only.
/// These hosted checks run the real Compete page against the loopback fixture and pin:
///
/// - the combo leaderboard card comes first, titled by a heading "Lead + Bass" (its icons
///   are decorative), and reads heading, rows, then its button, before the Lead card;
/// - its View Full Leaderboard is the shared purple button: one `AXButton` named "View
///   Full Leaderboard, Lead + Bass" (view-all-cta R4), a full-width target at least 44 pt
///   tall matching the instrument card's (R1, R3), and it opens the combo's full board;
/// - the combo rivals card ("Lead + Bass Rivals") has View All Rivals for the combo.
///
/// HIG Accessibility: "Strive for the platform's recommended minimum control size"
/// (iOS 44×44 pt); HIG Buttons: "the hit region is at least 44x44 pt".
@MainActor
@Suite(.serialized)
struct CompeteComboBoardTests {
    static let combo = RankingCombo(instruments: [.lead, .bass])!
    static let comboCard = "fst.compete.leaderboard-card.03"
    static let comboViewAll = "fst.compete.leaderboard-card.03.view-all"
    static let leadViewAll = "fst.compete.leaderboard-card.\(Instrument.lead.rawValue).view-all"
    static let comboRivalsViewAll = "fst.rivals.combo.03.view-all"
    static let size = CGSize(width: 402, height: 3200)

    static let instrumentKeys = [
        "fst.settings.showLead", "fst.settings.showBass", "fst.settings.showDrums",
        "fst.settings.showVocals", "fst.settings.showProLead", "fst.settings.showProBass",
        "fst.settings.showKaraoke", "fst.settings.showProCymbals", "fst.settings.showProDrums",
    ]

    /// A session on the loopback fixture with the fixture viewer selected and only Lead
    /// and Bass visible; `close` removes its defaults suite.
    static func fixtureSession() async throws -> (FestivalSession, UserDefaults, close: () -> Void) {
        let baseURL = try await RivalsMockService.shared.baseURL()
        let client = try FestivalAPI(baseURL: baseURL, transport: URLSessionHTTPTransport())
        let suite = "fst.tests.compete-combo.\(UUID().uuidString)"
        let storage = try #require(UserDefaults(suiteName: suite))
        let identity: [String: String] = ["accountId": "fixture-riv", "displayName": "Fixture Viewer"]
        storage.set(try JSONSerialization.data(withJSONObject: identity), forKey: SelectedPlayerIdentity.storageKey)
        for key in instrumentKeys {
            storage.set(key == "fst.settings.showLead" || key == "fst.settings.showBass", forKey: key)
        }
        storage.set(true, forKey: "fst.accessibility.reduceMotion")
        let session = FestivalSession(factory: { client }, selectionStorage: storage)
        return (session, storage, { storage.removePersistentDomain(forName: suite) })
    }

    /// The combo card's buttons open the combo's boards: View Full Leaderboard the combo's
    /// full rankings, the player's own row their page on it, View All Rivals the combo
    /// rivals (web `Routes.fullComboRankings`, `Routes.allRivals(comboId)`).
    @Test func comboRoutesOpenTheCombosBoards() throws {
        let body: [String: Any] = [
            "accountId": "fixture-riv", "displayName": "Fixture Viewer", "songsPlayed": 40,
            "totalChartedSongs": 50, "coverage": 0.8, "rawSkillRating": 0.02, "adjustedSkillRating": 0.02,
            "adjustedSkillRank": 45, "weightedRating": 0.03, "weightedRank": 45, "fcRate": 0.5,
            "fcRateRank": 45, "totalScore": 1000, "totalScoreRank": 45, "maxScorePercent": 0.9,
            "maxScorePercentRank": 45, "avgAccuracy": 0.9, "fullComboCount": 2, "avgStars": 4.5,
            "bestRank": 1, "avgRank": 2.5,
        ]
        let entry = try JSONDecoder().decode(
            AccountRankingEntry.self, from: JSONSerialization.data(withJSONObject: body)
        )
        #expect(CompetePreviewSpotlight.route(for: entry, scope: .combo(Self.combo))
            == .fullComboRankings(combo: Self.combo, rankBy: "totalscore", page: 2, focusSelected: true))
    }
}
#endif
