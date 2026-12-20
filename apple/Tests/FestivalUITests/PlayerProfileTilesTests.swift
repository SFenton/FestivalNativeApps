import FestivalCore
import Observation
import Testing
@testable import FestivalUI

/// The shared profile rules the SwiftUI page and the UIKit port both call.
@MainActor
struct PlayerProfileTilesTests {
    @Test func formatsFullComboAndRank() {
        #expect(PlayerProfileTiles.fullComboText(count: 0, percent: 0) == "0")
        #expect(PlayerProfileTiles.fullComboText(count: 5, percent: 100) == "5")
        #expect(PlayerProfileTiles.fullComboText(count: 2, percent: 66.6) == "2 (66.6%)")
        #expect(PlayerProfileTiles.rankText(nil) == "\u{2014}")
        #expect(PlayerProfileTiles.rankText(12) == "#12")
    }

    @Test func identityRules() {
        #expect(PlayerProfileTiles.identity(isSelected: true, payloadPublicationId: nil, sessionPublicationId: 1, hasSelectedPlayer: true) == .deselect)
        #expect(PlayerProfileTiles.identity(isSelected: false, payloadPublicationId: 1, sessionPublicationId: 1, hasSelectedPlayer: false) == .select)
        #expect(PlayerProfileTiles.identity(isSelected: false, payloadPublicationId: 1, sessionPublicationId: 1, hasSelectedPlayer: true) == .switchTo)
        #expect(PlayerProfileTiles.identity(isSelected: false, payloadPublicationId: 2, sessionPublicationId: 1, hasSelectedPlayer: true) == nil)
    }

    @Test func linkDecisions() {
        let songs = PlayerStatLink.songs(.overall(.hasScores, visible: [.lead]))
        let rank = PlayerStatLink.fullRankings(.lead, rankBy: "totalscore")
        #expect(PlayerProfileTiles.decision(for: songs, isSelected: true, identity: nil) == .navigate)
        #expect(PlayerProfileTiles.decision(for: songs, isSelected: false, identity: .select) == .selectThenNavigate)
        #expect(PlayerProfileTiles.decision(for: songs, isSelected: false, identity: .switchTo) == .confirmSwitch)
        #expect(PlayerProfileTiles.decision(for: songs, isSelected: false, identity: nil) == .ignore)
        #expect(PlayerProfileTiles.decision(for: rank, isSelected: false, identity: nil) == .navigate)
    }

    @Test func offlineIdentityNeverSwitchesAndGatingKeepsLink() {
        let songs = PlayerStatLink.songs(.overall(.hasScores, visible: [.lead]))
        let rank = PlayerStatLink.fullRankings(.lead, rankBy: "totalscore")
        #expect(PlayerProfileTiles.decision(for: .enabled(songs), isSelected: false, identity: .switchTo, connectivity: .offline) == .ignore)
        #expect(PlayerProfileTiles.decision(for: .enabled(rank), isSelected: false, identity: .switchTo, connectivity: .offline) == .navigate)
        #expect(PlayerProfileTiles.decision(for: .gated(rank, .rankingsNotSynced), isSelected: true, identity: nil, connectivity: .offline) == .ignore)
        #expect(TileLinkState.gated(songs, .scoresOnlineOnly).link == songs)
    }

    @Test func tileLinkNeedsNavigatorAndSelection() {
        let songs = PlayerStatLink.songs(.overall(.hasScores, visible: [.lead]))
        #expect(PlayerProfileTiles.tileLink(songs, hasNavigator: false, isSelected: true, hasIdentity: true) == nil)
        #expect(PlayerProfileTiles.tileLink(songs, hasNavigator: true, isSelected: false, hasIdentity: false) == nil)
        #expect(PlayerProfileTiles.tileLink(songs, hasNavigator: true, isSelected: false, hasIdentity: true) == songs)
    }

    @Test func summaryTilesRetainTheirProductionIdentifiersAndRankLink() {
        let summary = PlayerProfileSummary(accountId: "a", ranks: [.lead: 2], scores: [.lead: 1234], percentiles: [.lead: 50_000])
        let tiles = PlayerProfileTiles.summary(summary, instrument: .lead) { $0 }
        #expect(tiles.map(\.id) == ["global-rank", "total-score", "percentile"])
        #expect(tiles.first?.link == .fullRankings(.lead, rankBy: "totalscore"))
        #expect(tiles[1].value == "1,234")
        #expect(tiles[2].value == "Top 5%")
        #expect(PlayerProfileSummary.identifier(scope: "lead", tile: tiles[0].id) == "fst.player.stat.lead.global-rank")
    }

    @Test func sessionObserverKeepsCompositionOutsideItsTrackingScope() async {
        let source = ProfileSessionSource()
        let composition = ProfileCompositionSource()
        var applied: [PlayerProfileSessionInput] = []
        let observer = PlayerProfileSessionObserver { input in
            applied.append(input)
            _ = composition.activeSection
            composition.rebuildCount += 1
        }
        let invalidated = ProfileObservationFlag()
        withObservationTracking {
            observer.receive(PlayerProfileSessionInput(
                fixedAccountId: "fixture-player-1", statistics: false,
                selectedPlayer: nil, publicationId: source.publicationId,
                sync: SyncRefreshToken(values: [source.publicationRevision])
            ))
        } onChange: {
            invalidated.value = true
        }

        await observer.settle()
        #expect(applied.count == 1)
        #expect(composition.rebuildCount == 1)
        #expect(!invalidated.value)

        composition.activeSection = "percentiles:lead"
        #expect(!invalidated.value, "Profile composition cannot invalidate the session observation")
        source.publicationRevision += 1
        #expect(invalidated.value, "business session inputs still invalidate")
    }

    @Test func sessionObserverCoalescesEquivalentPendingInputs() async {
        let input = PlayerProfileSessionInput(
            fixedAccountId: "fixture-player-1", statistics: false,
            selectedPlayer: nil, publicationId: 7, sync: SyncRefreshToken(values: [2])
        )
        var applied: [PlayerProfileSessionInput] = []
        let observer = PlayerProfileSessionObserver { applied.append($0) }
        observer.receive(input)
        observer.receive(input)
        await observer.settle()
        observer.receive(input)
        await observer.settle()
        #expect(applied == [input])
    }

    @Test func percentileRowsKeepEquivalentLinkStateStable() {
        let buckets = [
            PlayerPercentileBucket(topPercent: 1, count: 3),
            PlayerPercentileBucket(topPercent: 5, count: 8),
        ]
        let linked = PlayerPercentileTableRows.resolve(
            buckets: buckets, instrument: .lead
        ) { $0 }
        #expect(linked.map(\.bucket) == buckets)
        #expect(linked.allSatisfy { $0.link != nil })
        #expect(PlayerPercentileTableRows.resolve(
            buckets: buckets, instrument: .lead
        ) { $0 } == linked)
        let paused = PlayerPercentileTableRows.resolve(
            buckets: buckets, instrument: .lead
        ) { _ in nil }
        #expect(paused.allSatisfy { $0.link == nil })
        #expect(paused != linked)
    }
}

@MainActor
@Observable
private final class ProfileSessionSource {
    var publicationId: Int? = 7
    var publicationRevision = 2
}

@MainActor
@Observable
private final class ProfileCompositionSource {
    var activeSection: String?
    var rebuildCount = 0
}

private final class ProfileObservationFlag: @unchecked Sendable {
    var value = false
}
