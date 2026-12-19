#if DEBUG && os(iOS)
import Testing
import UIKit
import Foundation
@testable import FestivalCore
@testable import FestivalUI

@Suite("UIKit in-place refresh")
@MainActor
struct UKInPlaceRefreshTests {
    private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    private func row(_ id: String, score: Int = 0) -> (id: String, row: UKLeaderboardRow) {
        (id, UKLeaderboardRow(kind: .song, make: { UKSongScoreRowView() }, apply: { _ in },
                               bindingSignature: "\(id):\(score)"))
    }

    @Test func boardDiffsLogicalIDsAndEarlierChangesBeforeTailAppend() {
        let board = UKBoardView(gateKey: 0, isLoading: false, spinnerLabel: "Loading", spinnerIdentifier: nil,
                                retainsFrame: false, shell: nil)
        board.setContent(headViews: [], rowItems: [row("a"), row("b")], refreshReason: .initialLoad)
        board.setContent(headViews: [], rowItems: [row("a", score: 2), row("b"), row("c")], refreshReason: .backgroundSync)
        #expect(board.rowIDs == ["a", "b", "c"])
        let old = (0..<100).map(String.init)
        let new = old + ["tail"]
        #expect(UKBoardView.changedBlocks(old: old, new: new, changed: ["1"], size: 4) == Array(0..<25))
        #expect(UKBoardView.changedBlocks(old: old, new: Array(old.dropLast()), changed: [], size: 4) == [24])
        #expect(UKBoardView.changedBlocks(old: old, new: Array(old.dropLast(4)), changed: [], size: 4).isEmpty)
        #expect(UKBoardView.changedBlocks(old: ["a", "b"], new: [], changed: [], size: 4).isEmpty)
        #expect(UKBoardView.changedBlocks(old: old, new: new, changed: [], size: 4) == [])
    }

    @Test func stackReusesSurvivorsDetachesRemovalsAndInsertsNew() {
        let stack = UIStackView()
        let reconciler = UKInPlaceStackReconciler<String>()
        let instant = InPlaceRefreshMotion.resolve(reason: .backgroundSync, hasLoadedContent: true,
            reduceMotion: true, stillBackground: false, keepFades: false, fadeInEnabled: true)
        reconciler.reconcile(["a", "b"], in: stack, make: { _ in UIView() }, update: { _, _ in }, motion: instant)
        let a = reconciler.view(for: "a"), b = reconciler.view(for: "b")
        reconciler.reconcile(["b", "c"], in: stack, make: { _ in UIView() }, update: { _, _ in }, motion: instant)
        #expect(reconciler.view(for: "b") === b)
        #expect(a?.superview == nil)
        #expect(reconciler.view(for: "c")?.superview === stack)
        #expect(stack.arrangedSubviews == [b!, reconciler.view(for: "c")!])

        let animated = InPlaceRefreshMotion.resolve(reason: .backgroundSync, hasLoadedContent: true,
            reduceMotion: false, stillBackground: false, keepFades: false, fadeInEnabled: true)
        reconciler.reconcile(["b"], in: stack, make: { _ in UIView() }, update: { _, _ in }, motion: animated)
        reconciler.reconcile(["b", "c"], in: stack, make: { _ in UIView() }, update: { _, _ in }, motion: animated)
        #expect(stack.arrangedSubviews.count == 2)
        #expect(stack.arrangedSubviews.contains(where: { $0 === reconciler.view(for: "c") }))
    }

    @Test func settleFlushesNewestPendingSnapshotAndAnchorDriftIsBounded() {
        let coordinator = UKDiffableRefreshCoordinator<Int, String, String>()
        let layout = UICollectionViewFlowLayout()
        let collection = UICollectionView(frame: CGRect(x: 0, y: 0, width: 320, height: 500), collectionViewLayout: layout)
        collection.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "test")
        let source = UICollectionViewDiffableDataSource<Int, String>(collectionView: collection) { collection, index, _ in
            collection.dequeueReusableCell(withReuseIdentifier: "test", for: index)
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(["a"], toSection: 0)
        coordinator.apply(snapshot, to: source, collectionView: collection, old: [], new: ["a"], visible: [],
                          anchor: nil, changedItems: [], reason: .backgroundSync, isUserInteracting: true, anchorY: { _ in nil })
        snapshot.appendItems(["b"], toSection: 0)
        coordinator.apply(snapshot, to: source, collectionView: collection, old: ["a"], new: ["a", "b"], visible: [],
                          anchor: nil, changedItems: [], reason: .backgroundSync, isUserInteracting: true, anchorY: { _ in nil })
        coordinator.scrollInteractionDidSettle()
        #expect(source.snapshot().itemIdentifiers == ["a", "b"])
        let plan = InPlaceDiffPlan(old: ["a", "b"], new: ["a", "b"], visible: ["a"], anchor: "a", reconfigured: [])
        let target = plan.clampedTargetOffset(capturedViewportY: 12, currentViewportY: 12.4, currentOffset: 40,
                                             minOffset: 0, maxOffset: 100, wasAtTop: false)
        #expect(abs(target - 40.4) <= 0.5)
    }

    @Test func voiceOverNormalRefreshIsSilentAndDeletedFocusUsesNearestSibling() {
        var posts = 0
        let coordinator = UKDiffableRefreshCoordinator<Int, String, String>(accessibilityPost: { _ in posts += 1 })
        let layout = UICollectionViewFlowLayout()
        let collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "test")
        let source = UICollectionViewDiffableDataSource<Int, String>(collectionView: collection) { collection, index, _ in
            collection.dequeueReusableCell(withReuseIdentifier: "test", for: index)
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0]); snapshot.appendItems(["a", "b"], toSection: 0)
        coordinator.apply(snapshot, to: source, collectionView: collection, old: ["a", "b"], new: ["a", "b"],
                          visible: ["a"], anchor: "a", changedItems: [], reason: .backgroundSync, anchorY: { _ in nil },
                          focus: "a", focusView: { _ in UIView() })
        #expect(posts == 0)
        #expect(UKDiffableRefreshCoordinator<Int, String, String>.nearestSibling(to: "b", old: ["a", "b", "c"], new: ["a", "c"]) == "c")
        #expect(UKDiffableRefreshCoordinator<Int, String, String>.nearestSibling(to: "b", old: ["a", "b", "c"], new: ["a"]) == "a")
        let board = UKBoardView(gateKey: 0, isLoading: false, spinnerLabel: "Loading", spinnerIdentifier: nil,
                                retainsFrame: false, shell: nil)
        board.setContent(headViews: [], rowItems: [row("a"), row("b")], refreshReason: .initialLoad)
        board.setFocusedRow("b")
        board.setAccessibilityPost { _ in posts += 1 }
        board.setVoiceOverForTest(true) { _ in UIView() }
        board.setContent(headViews: [], rowItems: [row("a"), row("b", score: 2)], refreshReason: .backgroundSync)
        #expect(posts == 0)
        board.setContent(headViews: [], rowItems: [row("a")], refreshReason: .backgroundSync)
        #expect(posts == 1)
    }

    @Test func loadedRankHistoryRetainsItsChartThroughLoadingAndFailure() throws {
        let snapshot = try JSONDecoder().decode(PlayerRankHistorySnapshot.self, from: Data("""
        {"snapshotDate":"2026-09-27","adjustedSkillRank":4,"weightedRank":4,"fcRateRank":4,
         "totalScoreRank":4,"maxScorePercentRank":4,"totalScore":89500000,"rankedAccountCount":502}
        """.utf8))
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let card = UKPlayerRankHistoryCardView(session: session, accountId: "fixture", instrument: .lead,
                                              preloaded: .loaded([snapshot]))
        let host = card.subviews.first
        let section = host?.subviews.first
        card.update(.loading)
        card.update(.failed(.offline))
        #expect(card.showsChart)
        #expect(host?.subviews.first === section)
        card.update(.loaded([snapshot]))
        #expect(host?.subviews.first === section)
    }

    @Test func songBandPreviewRetainsItsSectionAndSurvivingRows() throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture","title":"Fixture","artist":"Fixture"}
        """.utf8))
        let response = try JSONDecoder().decode(SongBandLeaderboardsResponse.self, from: Data("""
        {"songId":"fixture","bands":[{"bandType":"Band_Duets","count":2,"totalEntries":2,"entries":[
          {"bandId":"a","bandType":"Band_Duets","teamKey":"a","members":[],"score":100,"rank":1,"accuracy":900,
           "isFullCombo":false,"stars":5,"season":1,"difficulty":0,"percentile":1},
          {"bandId":"b","bandType":"Band_Duets","teamKey":"b","members":[],"score":90,"rank":2,"accuracy":900,
           "isFullCombo":false,"stars":5,"season":1,"difficulty":0,"percentile":2}]}]}
        """.utf8))
        let payload = SongBandLeaderboardsPayload(response: response, publicationId: 1, observedPublicationId: 1, isStale: false)
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let preview = UKSongBandPreviewView(song: song, bandType: .duets, state: .loaded(payload),
                                            context: UKContext(session: session), onRetry: {})
        let body = preview.currentBody
        let rows = body.map { descendants($0).compactMap { $0 as? UKSongBandRowView } } ?? []
        #expect(rows.count == 2)
        preview.state = .loading
        preview.state = .failed(.offline)
        #expect(preview.currentBody === body)
        preview.state = .loaded(payload)
        #expect(preview.currentBody === body)
        let after = body.map { descendants($0).compactMap { $0 as? UKSongBandRowView } } ?? []
        #expect(after.count == 2)
        #expect(after.first === rows.first)
        #expect(after.last === rows.last)
        let onlyB = try JSONDecoder().decode(SongBandLeaderboardsResponse.self, from: Data("""
        {"songId":"fixture","bands":[{"bandType":"Band_Duets","count":1,"totalEntries":1,"entries":[
          {"bandId":"b","bandType":"Band_Duets","teamKey":"b","members":[],"score":95,"rank":1,"accuracy":900,
           "isFullCombo":false,"stars":5,"season":1,"difficulty":0,"percentile":1}]}]}
        """.utf8))
        preview.state = .loaded(.init(response: onlyB, publicationId: 1, observedPublicationId: 1, isStale: false))
        #expect(preview.currentBody === body)
        #expect(rows.first?.superview == nil)
        #expect(body.map { descendants($0).compactMap { $0 as? UKSongBandRowView }.first === rows.last } == true)
    }
}
#endif
