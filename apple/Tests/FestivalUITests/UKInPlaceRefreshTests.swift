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

    private func arrangedDescendants(_ view: UIView) -> [UIView] {
        let children = (view as? UIStackView)?.arrangedSubviews ?? view.subviews
        return [view] + children.flatMap { arrangedDescendants($0) }
    }

    private func row(_ id: String, score: Int = 0) -> (id: String, row: UKLeaderboardRow) {
        (id, UKLeaderboardRow(kind: .song, make: { UKSongScoreRowView() }, apply: { _ in },
                               bindingSignature: "\(id):\(score)"))
    }

    private final class ReflowSource: UKScrollReflowSource {
        func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
            UKScrollReflowPosition(anchor: UKScrollReflowAnchor(identifier: "anchor"), viewportY: 10)
        }

        func ukScrollReflowFrame(for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView) -> CGRect? {
            CGRect(x: 0, y: 10, width: 320, height: 44)
        }
    }

    private actor PreviewTransport: HTTPTransport {
        private var requests = 0
        private var score = 100

        func setScore(_ score: Int) { self.score = score }
        func requestCount() -> Int { requests }

        func send(_ request: URLRequest) async throws -> HTTPResult {
            guard let url = request.url else { throw FestivalAPIError.invalidResource }
            if url.path == "/api/publication" {
                return HTTPResult(status: 200, data: Data("""
                {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
                 "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
                """.utf8))
            }
            guard url.path == "/api/leaderboard/fixture-pulse/Solo_Guitar" else { throw FestivalAPIError.invalidResource }
            requests += 1
            let response = """
            {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":4,"totalEntries":4,"entries":[
             {"accountId":"duplicate","displayName":"Duplicate A","rank":1,"score":\(score)},
             {"accountId":"duplicate","displayName":"Duplicate B","rank":2,"score":90},
             {"accountId":"","displayName":"Anonymous A","rank":3,"score":80},
             {"accountId":"","displayName":"Anonymous B","rank":4,"score":70}]}
            """
            return HTTPResult(status: 200, data: Data(response.utf8), headers: ["X-FST-Publication-Id": "7"])
        }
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

    @Test func gateCoalescesInOrderAndCancelsIndividualKeys() {
        let gate = UKInPlaceRefreshGate()
        gate.setUserInteracting(true)
        var order: [String] = []
        gate.perform("a") { order.append("old") }
        gate.perform("b") { order.append("b") }
        gate.perform("a") { order.append("new") }
        gate.perform("c") { order.append("c") }
        gate.cancel(key: "c")
        #expect(order.isEmpty)
        gate.setUserInteracting(false)
        #expect(order == ["new", "b"])
        gate.setUserInteracting(true)
        gate.perform("a") { order.append("cancelled") }
        gate.cancel()
        gate.setUserInteracting(false)
        #expect(order == ["new", "b"])
    }

    @Test func scrollReflowSettleFiresAllHandlersAndTokenReleaseIsIndependent() async {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let owner = UIViewController()
        window.rootViewController = owner
        window.isHidden = false
        let scroller = UIScrollView(frame: owner.view.bounds)
        owner.view.addSubview(scroller)
        scroller.contentSize = CGSize(width: 320, height: 1000)
        let coordinator = UKScrollReflowCoordinator()
        let source = ReflowSource()
        coordinator.register(scroller, owner: owner, source: source)
        let size = CGSize(width: 951, height: 669)
        let flat = DeviceLayout.resolve(LayoutSignals(
            size: size, widthClass: .regular, verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        let book = DeviceLayout.resolve(LayoutSignals(
            size: size, widthClass: .regular, verticalBarEdge: .trailing, hinge: .partiallyOpen,
            divisions: [CGRect(x: 455, y: 0, width: 41, height: 669)]
        ))
        var calls = 0
        let retained = scroller.ukScrollReflowOnSettle { calls += 1 }
        var released = scroller.ukScrollReflowOnSettle { calls += 10 }
        #expect(retained != nil && released != nil)
        coordinator.begin(visiblePages: [owner], from: flat, to: book, revision: { 0 })
        #expect(scroller.ukScrollReflowIsActive)
        coordinator.layoutDidFinish(for: owner, scrollView: scroller)
        coordinator.layoutDidFinish(for: owner, scrollView: scroller)
        await Task.yield()
        #expect(calls == 11)
        released = nil
        coordinator.begin(visiblePages: [owner], from: book, to: flat, revision: { 0 })
        coordinator.layoutDidFinish(for: owner, scrollView: scroller)
        await Task.yield()
        #expect(calls == 12)
        withExtendedLifetime(retained) {}
    }

    @Test func gateDrainsOnceNativeRefreshEndsAfterTheGesture() async {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let owner = UIViewController()
        window.rootViewController = owner
        window.isHidden = false
        let scroller = UICollectionView(frame: owner.view.bounds, collectionViewLayout: UICollectionViewFlowLayout())
        owner.view.addSubview(scroller)
        let refresh = UIRefreshControl()
        scroller.refreshControl = refresh
        refresh.beginRefreshing()
        #expect(refresh.isRefreshing)
        let gate = UKInPlaceRefreshGate()
        gate.attach(to: scroller)
        gate.setUserInteracting(true)
        var calls = 0
        gate.perform("refresh") { calls += 1 }
        gate.setUserInteracting(false)
        #expect(calls == 0)
        refresh.endRefreshing()
        for _ in 0..<8 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(calls == 1)
    }

    @Test func syncObserverTracksOnlyDomainsAndCancelsQueuedWork() async {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        window.isHidden = false
        let host = UIView()
        window.addSubview(host)
        let gate = UKInPlaceRefreshGate()
        gate.setUserInteracting(true)
        var calls = 0
        let observer = UKSyncRefreshObserver(session: session, domains: [.publication], view: host, gate: gate) {
            calls += 1
            return true
        }
        session.bumpSyncRevisions([.songs])
        await Task.yield()
        #expect(calls == 0)
        session.bumpSyncRevisions([.publication])
        for _ in 0..<8 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(calls == 0)
        gate.setUserInteracting(false)
        #expect(calls == 1)
        gate.setUserInteracting(true)
        session.bumpSyncRevisions([.publication])
        for _ in 0..<8 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        observer.cancel()
        gate.setUserInteracting(false)
        #expect(calls == 1)
        let detached = UIView()
        let noWindow = UKSyncRefreshObserver(session: session, domains: [.publication], view: detached) { calls += 1 }
        session.bumpSyncRevisions([.publication])
        await Task.yield()
        #expect(calls == 1)
        noWindow.cancel()
    }

    @Test func historyEqualUpdatesAreSilentAndChangedRowsStayMounted() throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture","title":"Fixture","artist":"Fixture"}
        """.utf8))
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let entry = ScoreHistoryEntry(songId: "fixture", instrument: Instrument.lead.rawValue, newScore: 100,
                                      changedAt: "2026-01-01T00:00:00Z")
        let history = UKSongScoreHistoryView(song: song, entries: [entry], pool: [.lead], preferred: .lead,
                                             currentSeason: 1, viewportWidth: 320, context: UKContext(session: session))
        let motion = InPlaceRefreshMotion.resolve(reason: .backgroundSync, hasLoadedContent: true, reduceMotion: true,
                                                  stillBackground: false, keepFades: false, fadeInEnabled: true)
        let section = history.subviews.first
        let row = descendants(history).first { $0 is UKScoreHistoryRowView }
        #expect(!history.update(song: song, entries: [entry], pool: [.lead], currentSeason: 1, viewportWidth: 320, motion: motion))
        let changed = ScoreHistoryEntry(songId: "fixture", instrument: Instrument.lead.rawValue, newScore: 120,
                                        changedAt: "2026-01-01T00:00:00Z")
        #expect(history.update(song: song, entries: [changed], pool: [.lead], currentSeason: 1, viewportWidth: 320, motion: motion))
        #expect(history.subviews.first === section)
        #expect(descendants(history).first { $0 is UKScoreHistoryRowView } === row)
        #expect(row?.alpha == 1)
        #expect(row?.transform == .identity)
        #expect(history.chosen == .lead)
    }

    @Test func bandIgnoresIdenticalStateAndDifferentBandPreviews() throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture","title":"Fixture","artist":"Fixture"}
        """.utf8))
        let response = try JSONDecoder().decode(SongBandLeaderboardsResponse.self, from: Data("""
        {"songId":"fixture","bands":[{"bandType":"Band_Duets","count":1,"totalEntries":1,"entries":[
          {"bandId":"a","bandType":"Band_Duets","teamKey":"a","members":[],"score":100,"rank":1,"accuracy":900,
           "isFullCombo":false,"stars":5,"season":1,"difficulty":0,"percentile":1}]}]}
        """.utf8))
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let payload = SongBandLeaderboardsPayload(response: response, publicationId: 1, observedPublicationId: 1, isStale: false)
        let band = UKSongBandPreviewView(song: song, bandType: .duets, state: .loaded(payload),
                                         context: UKContext(session: session), onRetry: {})
        let section = band.currentBody
        band.state = .loaded(payload)
        #expect(band.currentBody === section)
        let changed = SongBandLeaderboardsResponse(songId: "fixture", showLeaderboardEntryTotals: true, bands: response.bands)
        band.state = .loaded(.init(response: changed, publicationId: 1, observedPublicationId: 1, isStale: false))
        #expect(band.currentBody === section)
        let other = try JSONDecoder().decode(SongBandLeaderboardsResponse.self, from: Data("""
        {"songId":"fixture","showLeaderboardEntryTotals":true,"bands":[{"bandType":"Band_Duets","count":1,"totalEntries":1,"entries":[
          {"bandId":"a","bandType":"Band_Duets","teamKey":"a","members":[],"score":100,"rank":1,"accuracy":900,
           "isFullCombo":false,"stars":5,"season":1,"difficulty":0,"percentile":1}]},
          {"bandType":"Band_Quad","count":0,"totalEntries":12,"entries":[]}]}
        """.utf8))
        band.state = .loaded(.init(response: other, publicationId: 1, observedPublicationId: 1, isStale: false))
        #expect(band.currentBody === section)
        #expect(band.currentBody.map { descendants($0).compactMap { $0 as? UKSongBandRowView }.count } == 1)
    }

    @Test func soloPreviewReconcilesDuplicatesAndDefersFetchedPayloadWithoutBandReload() async throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture","artist":"Fixture"}
        """.utf8))
        let transport = PreviewTransport()
        let client = try FestivalAPI(baseURL: URL(string: "http://localhost")!, transport: transport)
        let session = FestivalSession(factory: { client })
        session.setPublicationForTesting(publicationId: 7)
        let original = try await client.leaderboard(songId: song.songId, instrument: .lead, page: 1, top: 10)
        let gate = UKInPlaceRefreshGate()
        let card = UKSongScorePreviewView(song: song, instrument: .lead, context: UKContext(session: session),
                                          preloaded: .loaded(original), refreshGate: gate)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let owner = UIViewController()
        window.rootViewController = owner
        window.isHidden = false
        owner.view.addSubview(card)
        card.frame = CGRect(x: 0, y: 0, width: 320, height: 350)
        let section = card.currentBody
        let rows = descendants(card).compactMap { $0 as? UKSongLeaderboardEntryRowView }
        #expect(rows.count == 4)
        #expect(section?.alpha == 1)
        let initial = await transport.requestCount()
        session.bumpSyncRevisions([.selectedBandScores])
        for _ in 0..<3 { await Task.yield() }
        #expect(await transport.requestCount() == initial)
        await transport.setScore(120)
        gate.setUserInteracting(true)
        session.bumpSyncRevisions([.publication])
        for _ in 0..<30 where await transport.requestCount() == initial {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(await transport.requestCount() == initial + 1)
        session.bumpSyncRevisions([.selectedPlayerScores])
        await Task.yield()
        #expect(card.currentBody === section)
        #expect(descendants(card).compactMap { $0 as? UKSongLeaderboardEntryRowView }.first === rows.first)
        gate.setUserInteracting(false)
        for _ in 0..<8 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(card.currentBody === section)
        #expect(section?.alpha == 1)
        #expect(descendants(card).compactMap { $0 as? UKSongLeaderboardEntryRowView }.first === rows.first)
        #expect(descendants(card).compactMap { $0 as? UILabel }.contains { $0.text == "120" })
    }

    @Test func purpleCardActionReceivesTouchesThroughItsDecorativeLabel() {
        var taps = 0
        let button = UKPurpleActionButton(title: "View Full Leaderboard", card: "Lead", identifier: "test.action") {
            taps += 1
        }
        button.frame = CGRect(x: 0, y: 0, width: 320, height: 48)
        button.layoutIfNeeded()
        let center = CGPoint(x: button.bounds.midX, y: button.bounds.midY)
        #expect(button.hitTest(center, with: nil) === button)
        button.sendActions(for: .touchUpInside)
        #expect(taps == 1)
    }

    private actor SongDetailScrollTransport: HTTPTransport {
        private var historyReads = 0
        private var bandReads = 0
        private var historyScore = 100
        private var bandScore = 100
        private var leaderboardScore = 100
        private var historyCount = 1
        private var includeBassHistory = false
        private var failHistory = false
        private var pendingSuspendedHistoryScores: [Int] = []
        private var suspendedHistoryContinuations: [CheckedContinuation<Void, Never>] = []
        private var pendingSuspendedBandScores: [Int] = []
        private var suspendedBandContinuations: [CheckedContinuation<Void, Never>] = []
        private var pendingSuspendedLeadScores: [Int] = []
        private var suspendedLeadContinuations: [CheckedContinuation<Void, Never>] = []

        func setHistoryScore(_ score: Int) { historyScore = score }
        func setBandScore(_ score: Int) { bandScore = score }
        func setLeaderboardScore(_ score: Int) { leaderboardScore = score }
        func setHistoryCount(_ count: Int) { historyCount = count }
        func setIncludeBassHistory(_ include: Bool) { includeBassHistory = include }
        func setFailHistory(_ fail: Bool) { failHistory = fail }
        func suspendNextHistoryRead(returning score: Int) {
            pendingSuspendedHistoryScores.append(score)
        }
        func hasSuspendedHistoryRead() -> Bool { !suspendedHistoryContinuations.isEmpty }
        func suspendedHistoryReadCount() -> Int { suspendedHistoryContinuations.count }
        func releaseSuspendedHistoryRead() {
            let continuations = suspendedHistoryContinuations
            suspendedHistoryContinuations.removeAll()
            for continuation in continuations { continuation.resume() }
        }
        func suspendNextBandRead(returning score: Int) {
            pendingSuspendedBandScores.append(score)
        }
        func suspendedBandReadCount() -> Int { suspendedBandContinuations.count }
        func releaseSuspendedBandRead() {
            let continuations = suspendedBandContinuations
            suspendedBandContinuations.removeAll()
            for continuation in continuations { continuation.resume() }
        }
        func suspendNextLeadRead(returning score: Int) {
            pendingSuspendedLeadScores.append(score)
        }
        func suspendedLeadReadCount() -> Int { suspendedLeadContinuations.count }
        func releaseSuspendedLeadRead() {
            let continuations = suspendedLeadContinuations
            suspendedLeadContinuations.removeAll()
            for continuation in continuations { continuation.resume() }
        }
        func counts() -> (history: Int, bands: Int) { (historyReads, bandReads) }

        func send(_ request: URLRequest) async throws -> HTTPResult {
            guard let url = request.url else { throw FestivalAPIError.invalidResource }
            if url.path == "/api/publication" {
                return HTTPResult(status: 200, data: Data("""
                {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
                 "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
                """.utf8))
            }
            if url.path.hasSuffix("/history") {
                historyReads += 1
                if failHistory { throw FestivalAPIError.httpStatus(500) }
                let responseScore: Int
                if !pendingSuspendedHistoryScores.isEmpty {
                    responseScore = pendingSuspendedHistoryScores.removeFirst()
                    await withCheckedContinuation { continuation in
                        suspendedHistoryContinuations.append(continuation)
                    }
                } else {
                    responseScore = historyScore
                }
                var rows = (0..<historyCount).map { index in
                    let score = responseScore + index * 10
                    let day = String(format: "%02d", index + 1)
                    return """
                    {"songId":"fixture-pulse","instrument":"Solo_Guitar","newScore":\(score),"newRank":1,
                     "changedAt":"2026-01-\(day)T00:00:00Z","season":1}
                    """
                }
                if includeBassHistory {
                    rows += (0..<historyCount).map { index in
                        let score = responseScore + 50 + index * 10
                        let day = String(format: "%02d", index + 1)
                        return """
                        {"songId":"fixture-pulse","instrument":"Solo_Bass","newScore":\(score),"newRank":1,
                         "changedAt":"2026-01-\(day)T00:00:00Z","season":1}
                        """
                    }
                }
                let body = """
                {"accountId":"11111111111111111111111111111111","count":\(rows.count),"history":[\(rows.joined(separator: ","))]}
                """
                return HTTPResult(status: 200, data: Data(body.utf8), headers: ["X-FST-Publication-Id": "7"])
            }
            if url.path.hasSuffix("/bands/all") {
                bandReads += 1
                let responseScore: Int
                if !pendingSuspendedBandScores.isEmpty {
                    responseScore = pendingSuspendedBandScores.removeFirst()
                    await withCheckedContinuation { continuation in
                        suspendedBandContinuations.append(continuation)
                    }
                } else {
                    responseScore = bandScore
                }
                let body = """
                {"songId":"fixture-pulse","bands":[{"bandType":"Band_Duets","count":1,"totalEntries":1,"entries":[
                  {"bandId":"a","bandType":"Band_Duets","teamKey":"a","members":[],"score":\(responseScore),"rank":1,
                   "accuracy":900,"isFullCombo":false,"stars":5,"season":1,"difficulty":0,"percentile":1}]}]}
                """
                return HTTPResult(status: 200, data: Data(body.utf8), headers: ["X-FST-Publication-Id": "7"])
            }
            if url.path.contains("/api/leaderboard/fixture-pulse/") {
                let instrument = url.lastPathComponent
                let responseScore: Int
                if instrument == Instrument.lead.rawValue, !pendingSuspendedLeadScores.isEmpty {
                    responseScore = pendingSuspendedLeadScores.removeFirst()
                    await withCheckedContinuation { continuation in
                        suspendedLeadContinuations.append(continuation)
                    }
                } else {
                    responseScore = leaderboardScore
                }
                let body = """
                {"songId":"fixture-pulse","instrument":"\(instrument)","count":1,"totalEntries":1,"entries":[
                  {"accountId":"11111111111111111111111111111111","displayName":"Fixture Player","rank":1,"score":\(responseScore)}]}
                """
                return HTTPResult(status: 200, data: Data(body.utf8), headers: ["X-FST-Publication-Id": "7"])
            }
            if url.path == "/api/shop" {
                return HTTPResult(status: 200, data: Data("""
                {"publicationId":7,"songs":[]}
                """.utf8), headers: ["X-FST-Publication-Id": "7"])
            }
            throw FestivalAPIError.invalidResource
        }
    }

    private func makeSelectedPlayerSession(transport: HTTPTransport) throws -> FestivalSession {
        let client = try FestivalAPI(baseURL: URL(string: "http://localhost")!, transport: transport)
        let session = FestivalSession(factory: { client })
        session.setPublicationForTesting(publicationId: 7)
        let player = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
        {"accountId":"11111111111111111111111111111111","displayName":"Fixture Player"}
        """.utf8))
        let profile = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data("""
        {"accountId":"11111111111111111111111111111111","displayName":"Fixture Player","totalScores":0,"scores":[]}
        """.utf8))
        try session.selectPlayer(player, from: PlayerProfilePayload(
            profile: profile, state: .available, publicationId: 7, observedPublicationId: 7, isStale: false
        ))
        return session
    }

    private func hostSongDetail(_ page: UKSongDetailViewController) throws -> (UIWindow, UINavigationController) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let nav = UINavigationController(rootViewController: page)
        window.rootViewController = nav
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return (window, nav)
    }

    @Test func songDetailCrossesQuickLinksBoundariesWithoutRebuildingOrRefetching() async throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
         "difficulty":{"guitar":4,"bass":3,"vocals":2,"drums":5}}
        """.utf8))
        let transport = SongDetailScrollTransport()
        let session = try makeSelectedPlayerSession(transport: transport)
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session))
        let (window, _) = try hostSongDetail(page)
        defer { window.isHidden = true }

        let deadline = ContinuousClock.now + .seconds(5)
        while (descendants(page.view).first(where: { $0 is UKSongScoreHistoryView }) == nil
               || page.ukPageTools.first(where: { $0.item.accessibilityIdentifier == "fst.quick-links.open" }) == nil)
                && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        window.layoutIfNeeded()
        let history = try #require(descendants(page.view).first { $0 is UKSongScoreHistoryView } as? UKSongScoreHistoryView)
        let scroll = try #require(descendants(page.view).first { $0 is UIScrollView } as? UIScrollView)
        let quickLinksItem = try #require(page.ukPageTools.first { $0.item.accessibilityIdentifier == "fst.quick-links.open" }?.item)
        let beforeCounts = await transport.counts()

        let maxY = max(0, scroll.contentSize.height - scroll.bounds.height)
        let targets: [CGFloat] = [0, min(maxY, 260), min(maxY, 540), min(maxY, 900), min(maxY, 1300)]
        for step in 0..<20 {
            let y = targets[step % targets.count]
            scroll.contentOffset = CGPoint(x: 0, y: y)
            page.scrollViewDidScroll(scroll)
            await Task.yield()
            #expect(descendants(page.view).first { $0 is UKSongScoreHistoryView } === history)
            #expect(history.alpha == 1)
            #expect(history.transform == .identity)
            #expect(abs(scroll.contentOffset.y - y) <= 0.5)
        }
        try await Task.sleep(for: .milliseconds(50))
        let afterCounts = await transport.counts()
        #expect(afterCounts.history == beforeCounts.history)
        #expect(afterCounts.bands == beforeCounts.bands)
        #expect(!(quickLinksItem.accessibilityValue ?? "").isEmpty)
    }

    @Test func songDetailDefersBackgroundSyncDuringDragAndRetainsHistoryOnFailure() async throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
         "difficulty":{"guitar":4,"bass":3,"vocals":2,"drums":5}}
        """.utf8))
        let transport = SongDetailScrollTransport()
        let session = try makeSelectedPlayerSession(transport: transport)
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session))
        let (window, _) = try hostSongDetail(page)
        defer { window.isHidden = true }

        let deadline = ContinuousClock.now + .seconds(5)
        while descendants(page.view).first(where: { $0 is UKSongScoreHistoryView }) == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        window.layoutIfNeeded()
        let history = try #require(descendants(page.view).first { $0 is UKSongScoreHistoryView } as? UKSongScoreHistoryView)
        let row = try #require(descendants(history).first { $0 is UKScoreHistoryRowView })
        let scroll = try #require(descendants(page.view).first { $0 is UIScrollView } as? UIScrollView)
        let anchorY: CGFloat = min(220, max(0, scroll.contentSize.height - scroll.bounds.height))
        scroll.contentOffset = CGPoint(x: 0, y: anchorY)
        page.scrollViewDidScroll(scroll)

        await transport.setHistoryScore(245)
        let seasonTwoCatalog = try JSONDecoder().decode(SongsResponse.self, from: Data("""
        {"count":1,"currentSeason":2,"songs":[{"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist"}]}
        """.utf8))
        page.scrollViewWillBeginDragging(scroll)
        session.applyCatalogPresentation(CatalogPayload(
            catalog: seasonTwoCatalog, publicationId: 7, observedPublicationId: 7, isStale: false
        ))
        session.bumpSyncRevisions([.selectedPlayerScores, .publication])
        try await Task.sleep(for: .milliseconds(60))
        #expect(!descendants(history).compactMap { $0 as? UILabel }.contains { $0.text == "245" })
        #expect(descendants(page.view).first { $0 is UKSongScoreHistoryView } === history)

        page.scrollViewDidEndDragging(scroll, willDecelerate: false)
        let flushDeadline = ContinuousClock.now + .seconds(3)
        while !descendants(history).compactMap({ $0 as? UILabel }).contains(where: { $0.text == "245" })
                && ContinuousClock.now < flushDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(descendants(page.view).first { $0 is UKSongScoreHistoryView } === history)
        #expect(descendants(history).first { $0 is UKScoreHistoryRowView } === row)
        #expect(history.alpha == 1)
        #expect(abs(scroll.contentOffset.y - anchorY) <= 0.5)
        #expect(descendants(history).compactMap { $0 as? UILabel }.contains { $0.text == "245" })
        #expect(session.catalogCurrentSeason == 2)

        await transport.setFailHistory(true)
        let countBeforeFail = (await transport.counts()).history
        session.bumpSyncRevisions([.selectedPlayerScores])
        let failDeadline = ContinuousClock.now + .seconds(3)
        while (await transport.counts()).history == countBeforeFail && ContinuousClock.now < failDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(40))
        #expect(descendants(page.view).first { $0 is UKSongScoreHistoryView } === history)
        #expect(descendants(history).compactMap { $0 as? UILabel }.contains { $0.text == "245" })
    }

    @Test func historyDrainsPendingUpdateAcrossSwapAndRespectsAX5Accessibility() async throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture","title":"Fixture","artist":"Fixture"}
        """.utf8))
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let entries = [
            ScoreHistoryEntry(songId: "fixture", instrument: Instrument.lead.rawValue, newScore: 100, changedAt: "2026-01-01T00:00:00Z"),
            ScoreHistoryEntry(songId: "fixture", instrument: Instrument.lead.rawValue, newScore: 95, changedAt: "2026-01-01T00:01:00Z"),
            ScoreHistoryEntry(songId: "fixture", instrument: Instrument.lead.rawValue, newScore: 90, changedAt: "2026-01-01T00:02:00Z"),
            ScoreHistoryEntry(songId: "fixture", instrument: Instrument.lead.rawValue, newScore: 85, changedAt: "2026-01-01T00:03:00Z"),
            ScoreHistoryEntry(songId: "fixture", instrument: Instrument.bass.rawValue, newScore: 200, changedAt: "2026-01-02T00:00:00Z"),
        ]
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let owner = UIViewController()
        owner.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        window.rootViewController = owner
        window.isHidden = false
        let history = UKSongScoreHistoryView(song: song, entries: entries, pool: [.lead, .bass], preferred: .lead,
                                             currentSeason: 1, viewportWidth: 393, context: UKContext(session: session))
        owner.view.addSubview(history)
        history.frame = CGRect(x: 0, y: 0, width: 393, height: 500)
        history.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
        history.layoutIfNeeded()

        let bassButton = try #require(descendants(history).compactMap { $0 as? UIControl }.first {
            $0.accessibilityIdentifier?.contains("Solo_Bass") == true
        })
        bassButton.sendActions(for: .touchUpInside)
        let updated = entries.map { entry in
            entry.instrument == Instrument.bass.rawValue
                ? ScoreHistoryEntry(songId: "fixture", instrument: Instrument.bass.rawValue, newScore: 333, changedAt: entry.changedAt)
                : entry
        }
        let motion = InPlaceRefreshMotion.resolve(reason: .backgroundSync, hasLoadedContent: true, reduceMotion: true,
                                                  stillBackground: false, keepFades: false, fadeInEnabled: true)
        _ = history.update(song: song, entries: updated, pool: [.lead, .bass], currentSeason: 1, viewportWidth: 393, motion: motion)
        let deadline = ContinuousClock.now + .seconds(2)
        while !descendants(history).compactMap({ $0 as? UILabel }).contains(where: { $0.text == "333" })
                && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(history.chosen == .bass)
        #expect(descendants(history).compactMap { $0 as? UILabel }.contains { $0.text == "333" })
        let row = try #require(descendants(history).first { $0 is UKScoreHistoryRowView })
        #expect(!(row.accessibilityLabel ?? "").isEmpty)
        let size = row.systemLayoutSizeFitting(CGSize(width: 393, height: UIView.layoutFittingCompressedSize.height),
                                               withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        #expect(size.height >= 44)
    }

    @Test func bandPreviewDefersOffscreenRenderUntilWindowAttach() async throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture","title":"Fixture","artist":"Fixture"}
        """.utf8))
        let response = try JSONDecoder().decode(SongBandLeaderboardsResponse.self, from: Data("""
        {"songId":"fixture","bands":[{"bandType":"Band_Duets","count":1,"totalEntries":1,"entries":[
          {"bandId":"a","bandType":"Band_Duets","teamKey":"a","members":[],"score":100,"rank":1,"accuracy":900,
           "isFullCombo":false,"stars":5,"season":1,"difficulty":0,"percentile":1}]}]}
        """.utf8))
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let payload = SongBandLeaderboardsPayload(response: response, publicationId: 1, observedPublicationId: 1, isStale: false)
        let band = UKSongBandPreviewView(song: song, bandType: .duets, state: .loaded(payload),
                                         context: UKContext(session: session), onRetry: {})
        session.setPublicationForTesting(publicationId: 2)
        session.bumpSyncRevisions([.publication])
        await Task.yield()
        #expect(descendants(band).first { $0.accessibilityIdentifier == "fst.song-detail.band-stale.Band_Duets" } == nil)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        window.isHidden = false
        window.addSubview(band)
        await Task.yield()
        #expect(descendants(band).first { $0.accessibilityIdentifier == "fst.song-detail.band-stale.Band_Duets" } != nil)
    }

    private actor LeewayTransport: HTTPTransport {
        private var count = 2
        private var holdSecond = false
        private var continuation: CheckedContinuation<Void, Never>?

        func setCount(_ count: Int, hold: Bool = false) { self.count = count; self.holdSecond = hold }
        func releaseHeld() { continuation?.resume(); continuation = nil }

        func send(_ request: URLRequest) async throws -> HTTPResult {
            guard let url = request.url else { throw FestivalAPIError.invalidResource }
            if url.path == "/api/publication" {
                return HTTPResult(status: 200, data: Data("""
                {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
                 "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
                """.utf8))
            }
            if holdSecond {
                holdSecond = false
                await withCheckedContinuation { continuation = $0 }
            }
            let entries = (1...count).map { index in
                """
                {"accountId":"p\(index)","displayName":"Player \(index)","rank":\(index),"score":\(200 - index)}
                """
            }.joined(separator: ",")
            let body = """
            {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":\(count),"totalEntries":10,"entries":[\(entries)]}
            """
            return HTTPResult(status: 200, data: Data(body.utf8), headers: ["X-FST-Publication-Id": "7"])
        }
    }

    @Test func soloPreviewUpdatesLeewayNoteInPlaceAndRejectsStaleGeneration() async throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture","artist":"Fixture"}
        """.utf8))
        let transport = LeewayTransport()
        let client = try FestivalAPI(baseURL: URL(string: "http://localhost")!, transport: transport)
        let session = FestivalSession(factory: { client })
        session.setPublicationForTesting(publicationId: 7)
        let first = try await client.leaderboard(songId: song.songId, instrument: .lead, page: 1, top: 10)
        let truncatedFirst = LeaderboardPayload(page: 1, leaderboard: first.leaderboard, publicationId: 7, observedPublicationId: 7,
                                                isStale: false, isLeewayTruncated: true)
        let gate = UKInPlaceRefreshGate()
        let card = UKSongScorePreviewView(song: song, instrument: .lead, context: UKContext(session: session),
                                          preloaded: .loaded(truncatedFirst), refreshGate: gate)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.isHidden = false
        window.addSubview(card)
        let note = try #require(descendants(card).first { $0.accessibilityIdentifier == "fst.song-detail.leeway-note.Solo_Guitar" } as? UILabel)
        #expect(note.text?.contains("Showing 2 valid scores") == true)

        await transport.setCount(4, hold: false)
        let fourth = try await client.leaderboard(songId: song.songId, instrument: .lead, page: 1, top: 10)
        let truncatedFourth = LeaderboardPayload(page: 1, leaderboard: fourth.leaderboard, publicationId: 7, observedPublicationId: 7,
                                                 isStale: false, isLeewayTruncated: true)
        card.applyPayloadForTesting(truncatedFourth, reason: .backgroundSync)
        let updatedNote = try #require(descendants(card).first { $0.accessibilityIdentifier == "fst.song-detail.leeway-note.Solo_Guitar" } as? UILabel)
        #expect(updatedNote === note)
        #expect(updatedNote.text?.contains("Showing 4 valid scores") == true)

        await transport.setCount(3, hold: true)
        session.bumpSyncRevisions([.publication])
        try await Task.sleep(for: .milliseconds(30))
        await transport.setCount(5, hold: false)
        session.bumpSyncRevisions([.publication])
        let deadline = ContinuousClock.now + .seconds(2)
        while descendants(card).compactMap({ $0 as? UKSongLeaderboardEntryRowView }).count != 5
                && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(descendants(card).compactMap { $0 as? UKSongLeaderboardEntryRowView }.count == 5)
        await transport.releaseHeld()
        try await Task.sleep(for: .milliseconds(40))
        #expect(descendants(card).compactMap { $0 as? UKSongLeaderboardEntryRowView }.count == 5)
    }

    private final class MockDeferringScrollView: UIScrollView {
        var mockDecelerating = false
        override var isDecelerating: Bool { mockDecelerating }
    }

    @Test func refreshGatePreventsStaleQueuedWorkFromOverwritingNewerWorkAndIgnoresCancelledDrain() async throws {
        let scroll = MockDeferringScrollView()
        let gate = UKInPlaceRefreshGate()
        gate.attach(to: scroll)

        var value = 0
        scroll.mockDecelerating = true
        gate.perform("card") { value = 1 }
        #expect(value == 0)

        // Native deceleration settles before the async drain task wakes up.
        scroll.mockDecelerating = false
        gate.perform("card") { value = 2 }
        #expect(value == 2)
        try await Task.sleep(for: .milliseconds(90))
        #expect(value == 2)

        // A cancelled earlier drain task must not clear or disrupt a replacement drain task.
        var drained = 0
        scroll.mockDecelerating = true
        gate.perform("replacement") { drained += 1 }
        gate.setUserInteracting(true)
        gate.setUserInteracting(false)
        scroll.mockDecelerating = false
        let deadline = ContinuousClock.now + .seconds(1)
        while drained == 0 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(drained == 1)
    }

    private actor FailingPreviewTransport: HTTPTransport {
        var requests = 0
        var shouldFail = false

        func setShouldFail(_ fail: Bool) { shouldFail = fail }
        func requestCount() -> Int { requests }

        func send(_ request: URLRequest) async throws -> HTTPResult {
            guard let url = request.url else { throw FestivalAPIError.invalidResource }
            if url.path == "/api/publication" {
                return HTTPResult(status: 200, data: Data("""
                {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
                 "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
                """.utf8))
            }
            if url.path == "/api/leaderboard/fixture-pulse/Solo_Guitar" {
                requests += 1
                if shouldFail { throw FestivalAPIError.httpStatus(500) }
                let body = """
                {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":2,"totalEntries":2,"entries":[
                  {"accountId":"11111111111111111111111111111111","displayName":"Player One","rank":1,"score":500,"season":1},
                  {"accountId":"22222222222222222222222222222222","displayName":"Player Two","rank":2,"score":450,"season":1}]}
                """
                return HTTPResult(status: 200, data: Data(body.utf8), headers: ["X-FST-Publication-Id": "7"])
            }
            throw FestivalAPIError.invalidResource
        }
    }

    @Test func soloPreviewPreservesPendingRenderInputChangeWhenBackgroundReloadFails() async throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture","artist":"Fixture"}
        """.utf8))
        let transport = FailingPreviewTransport()
        let client = try FestivalAPI(baseURL: URL(string: "http://localhost")!, transport: transport)
        let session = FestivalSession(factory: { client })
        session.setPublicationForTesting(publicationId: 7)
        let initial = try await client.leaderboard(songId: song.songId, instrument: .lead, page: 1, top: 10)
        let gate = UKInPlaceRefreshGate()
        let card = UKSongScorePreviewView(song: song, instrument: .lead, context: UKContext(session: session),
                                          preloaded: .loaded(initial), refreshGate: gate)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.isHidden = false
        window.addSubview(card)
        card.frame = CGRect(x: 0, y: 0, width: 393, height: 400)
        card.layoutIfNeeded()
        let section = card.currentBody
        #expect(descendants(card).first { $0.accessibilityIdentifier == "fst.song-detail.spotlight.Solo_Guitar" } == nil)

        // Next background leaderboard reload fails, while a selected-player change arrives concurrently.
        await transport.setShouldFail(true)
        let countBefore = await transport.requestCount()
        let selected = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
        {"accountId":"33333333333333333333333333333333","displayName":"Spotlight Player"}
        """.utf8))
        let profile = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data("""
        {"accountId":"33333333333333333333333333333333","displayName":"Spotlight Player","totalScores":1,"scores":[
          {"si":"fixture-pulse","ins":"01","sc":300,"rk":15,"acc":990,"st":5,"sn":1}]}
        """.utf8))
        try session.selectPlayer(selected, from: PlayerProfilePayload(
            profile: profile, state: .available, publicationId: 7, observedPublicationId: 7, isStale: false
        ))
        session.bumpSyncRevisions([.publication])
        let deadline = ContinuousClock.now + .seconds(2)
        while (await transport.requestCount() == countBefore
               || descendants(card).first(where: { $0.accessibilityIdentifier == "fst.song-detail.spotlight.Solo_Guitar" }) == nil)
                && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(await transport.requestCount() == countBefore + 1)
        #expect(card.currentBody === section)
        #expect(descendants(card).first { $0.accessibilityIdentifier == "fst.song-detail.spotlight.Solo_Guitar" } != nil)
    }

    @Test func historyReconcilesByLogicalIdentityAndPostsVoiceOverFallbackOnDeleteOrReplace() throws {
        let oldVO = UKAccessibility.isVoiceOverRunning
        let oldFocused = UKAccessibility.focusedVoiceOverElement
        let oldPost = UKAccessibility.postNotification
        defer {
            UKAccessibility.isVoiceOverRunning = oldVO
            UKAccessibility.focusedVoiceOverElement = oldFocused
            UKAccessibility.postNotification = oldPost
        }
        var posted: [(UIAccessibility.Notification, Any?)] = []
        UKAccessibility.isVoiceOverRunning = { true }
        UKAccessibility.postNotification = { notification, argument in posted.append((notification, argument)) }

        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture","title":"Fixture","artist":"Fixture"}
        """.utf8))
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let e1 = ScoreHistoryEntry(songId: "fixture", instrument: Instrument.lead.rawValue, newScore: 300, season: 1, changedAt: "2026-01-01T00:00:00Z")
        let e2 = ScoreHistoryEntry(songId: "fixture", instrument: Instrument.lead.rawValue, newScore: 200, season: 1, changedAt: "2026-01-02T00:00:00Z")
        let e3 = ScoreHistoryEntry(songId: "fixture", instrument: Instrument.lead.rawValue, newScore: 100, season: 1, changedAt: "2026-01-03T00:00:00Z")
        let history = UKSongScoreHistoryView(song: song, entries: [e1, e2, e3], pool: [.lead], preferred: .lead,
                                             currentSeason: 1, viewportWidth: 320, context: UKContext(session: session))
        let motion = InPlaceRefreshMotion.resolve(reason: .backgroundSync, hasLoadedContent: true, reduceMotion: true,
                                                  stillBackground: false, keepFades: false, fadeInEnabled: true)
        let initialRows = arrangedDescendants(history).compactMap { $0 as? UKScoreHistoryRowView }
        #expect(initialRows.count == 3)
        let row2 = initialRows[1], row3 = initialRows[2]

        // Inserting a new top entry shifts e2 from index 1 to index 2 (both non-best); logical identity must reuse row2 silently.
        let e0 = ScoreHistoryEntry(songId: "fixture", instrument: Instrument.lead.rawValue, newScore: 400, season: 1, changedAt: "2026-01-04T00:00:00Z")
        UKAccessibility.focusedVoiceOverElement = { row2 }
        _ = history.update(song: song, entries: [e0, e1, e2, e3], pool: [.lead], currentSeason: 1, viewportWidth: 320, motion: motion)
        let afterInsert = arrangedDescendants(history).compactMap { $0 as? UKScoreHistoryRowView }
        #expect(afterInsert.count == 4)
        #expect(afterInsert[2] === row2)
        #expect(posted.isEmpty)

        // Deleting focused e2 posts .layoutChanged targeting nearest surviving sibling (row3).
        UKAccessibility.focusedVoiceOverElement = { row2 }
        _ = history.update(song: song, entries: [e0, e1, e3], pool: [.lead], currentSeason: 1, viewportWidth: 320, motion: motion)
        #expect(posted.count == 1)
        #expect(posted.last?.0 == .layoutChanged)
        #expect((posted.last?.1 as? UIView) === row3)

        // Incompatible replacement at the same logical key (season column toggled on via wider viewport) posts .layoutChanged to the replacement.
        posted.removeAll()
        let focusedRowBeforeWide = arrangedDescendants(history).compactMap { $0 as? UKScoreHistoryRowView }[1]
        UKAccessibility.focusedVoiceOverElement = { focusedRowBeforeWide }
        _ = history.update(song: song, entries: [e0, e1, e3], pool: [.lead], currentSeason: 1, viewportWidth: 640, motion: motion)
        let afterWide = arrangedDescendants(history).compactMap { $0 as? UKScoreHistoryRowView }
        #expect(afterWide[1] !== focusedRowBeforeWide)
        #expect(posted.count == 1)
        #expect(posted.last?.0 == .layoutChanged)
        #expect((posted.last?.1 as? UIView) === afterWide[1])
    }

    @Test func soloPreviewPostsVoiceOverFallbackOnDeleteAndIncompatibleRowReplace() throws {
        let oldVO = UKAccessibility.isVoiceOverRunning
        let oldFocused = UKAccessibility.focusedVoiceOverElement
        let oldPost = UKAccessibility.postNotification
        defer {
            UKAccessibility.isVoiceOverRunning = oldVO
            UKAccessibility.focusedVoiceOverElement = oldFocused
            UKAccessibility.postNotification = oldPost
        }
        var posted: [(UIAccessibility.Notification, Any?)] = []
        UKAccessibility.isVoiceOverRunning = { true }
        UKAccessibility.postNotification = { notification, argument in posted.append((notification, argument)) }

        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture","artist":"Fixture"}
        """.utf8))
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        session.setPublicationForTesting(publicationId: 7)
        func makePayload(_ entriesJSON: String) throws -> LeaderboardPayload {
            let response = try JSONDecoder().decode(LeaderboardResponse.self, from: Data("""
            {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":3,"totalEntries":3,"entries":[\(entriesJSON)]}
            """.utf8))
            return LeaderboardPayload(page: 1, leaderboard: response, publicationId: 7, observedPublicationId: 7, isStale: false)
        }
        let first = try makePayload("""
        {"accountId":"p1","displayName":"Player 1","rank":1,"score":300,"stars":5},
        {"accountId":"p2","displayName":"Player 2","rank":2,"score":200,"stars":5},
        {"accountId":"p3","displayName":"Player 3","rank":3,"score":100,"stars":5}
        """)
        let card = UKSongScorePreviewView(song: song, instrument: .lead, context: UKContext(session: session),
                                          preloaded: .loaded(first), refreshGate: UKInPlaceRefreshGate())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.isHidden = false
        window.addSubview(card)
        card.frame = CGRect(x: 0, y: 0, width: 393, height: 400)
        let rows = arrangedDescendants(card).compactMap { $0 as? UKSongLeaderboardEntryRowView }
        #expect(rows.count == 3)
        let row1 = rows[0], row2 = rows[1], row3 = rows[2]

        // Deleting focused row p2 posts .layoutChanged targeting nearest surviving sibling (row3).
        UKAccessibility.focusedVoiceOverElement = { row2 }
        let deleted = try makePayload("""
        {"accountId":"p1","displayName":"Player 1","rank":1,"score":300,"stars":5},
        {"accountId":"p3","displayName":"Player 3","rank":2,"score":100,"stars":5}
        """)
        card.applyPayloadForTesting(deleted, reason: .backgroundSync)
        #expect(posted.count == 1)
        #expect(posted.last?.0 == .layoutChanged)
        #expect((posted.last?.1 as? UIView) === row3)

        // Incompatible replacement of focused row p1 (gaining accuracy badge changes row layout) posts .layoutChanged to the replacement.
        posted.removeAll()
        UKAccessibility.focusedVoiceOverElement = { row1 }
        let incompatible = try makePayload("""
        {"accountId":"p1","displayName":"Player 1","rank":1,"score":300,"stars":5,"accuracy":990},
        {"accountId":"p3","displayName":"Player 3","rank":2,"score":100,"stars":5}
        """)
        card.applyPayloadForTesting(incompatible, reason: .backgroundSync)
        let afterReplace = arrangedDescendants(card).compactMap { $0 as? UKSongLeaderboardEntryRowView }
        #expect(afterReplace[0] !== row1)
        #expect(posted.count == 1)
        #expect(posted.last?.0 == .layoutChanged)
        #expect((posted.last?.1 as? UIView) === afterReplace[0])
    }

    private actor TogglingEmptyPreviewTransport: HTTPTransport {
        var empty = false
        var requests = 0

        func setEmpty(_ empty: Bool) { self.empty = empty }
        func requestCount() -> Int { requests }

        func send(_ request: URLRequest) async throws -> HTTPResult {
            guard let url = request.url else { throw FestivalAPIError.invalidResource }
            if url.path == "/api/publication" {
                return HTTPResult(status: 200, data: Data("""
                {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
                 "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
                """.utf8))
            }
            if url.path == "/api/leaderboard/fixture-pulse/Solo_Guitar" {
                requests += 1
                let body = empty
                    ? """
                    {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":0,"totalEntries":0,"entries":[]}
                    """
                    : """
                    {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":2,"totalEntries":2,"entries":[
                      {"accountId":"p1","displayName":"Player 1","rank":1,"score":300,"stars":5},
                      {"accountId":"p2","displayName":"Player 2","rank":2,"score":200,"stars":5}]}
                    """
                return HTTPResult(status: 200, data: Data(body.utf8), headers: ["X-FST-Publication-Id": "7"])
            }
            throw FestivalAPIError.invalidResource
        }
    }

    @Test func soloPreviewRecoversAfterNonEmptyToEmptyToOriginalAndPostsVoiceOverFallbackOnEmpty() async throws {
        let oldVO = UKAccessibility.isVoiceOverRunning
        let oldFocused = UKAccessibility.focusedVoiceOverElement
        let oldPost = UKAccessibility.postNotification
        defer {
            UKAccessibility.isVoiceOverRunning = oldVO
            UKAccessibility.focusedVoiceOverElement = oldFocused
            UKAccessibility.postNotification = oldPost
        }
        var posted: [(UIAccessibility.Notification, Any?)] = []
        UKAccessibility.isVoiceOverRunning = { true }
        UKAccessibility.postNotification = { notification, argument in posted.append((notification, argument)) }

        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture","artist":"Fixture"}
        """.utf8))
        let transport = TogglingEmptyPreviewTransport()
        let client = try FestivalAPI(baseURL: URL(string: "http://localhost")!, transport: transport)
        let session = FestivalSession(factory: { client })
        session.setPublicationForTesting(publicationId: 7)
        let initial = try await client.leaderboard(songId: song.songId, instrument: .lead, page: 1, top: 10)
        let card = UKSongScorePreviewView(song: song, instrument: .lead, context: UKContext(session: session),
                                          preloaded: .loaded(initial), refreshGate: UKInPlaceRefreshGate())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.isHidden = false
        window.addSubview(card)
        card.frame = CGRect(x: 0, y: 0, width: 393, height: 400)
        let initialRows = arrangedDescendants(card).compactMap { $0 as? UKSongLeaderboardEntryRowView }
        #expect(initialRows.count == 2)
        let header = try #require(descendants(card).first { $0.accessibilityIdentifier == "fst.song-detail.card-header.Solo_Guitar" })

        // Transition nonempty -> empty via background sync while focused on a row.
        UKAccessibility.focusedVoiceOverElement = { initialRows[0] }
        await transport.setEmpty(true)
        session.bumpSyncRevisions([.publication])
        let emptyDeadline = ContinuousClock.now + .seconds(2)
        while !arrangedDescendants(card).compactMap({ $0 as? UKSongLeaderboardEntryRowView }).isEmpty
                && ContinuousClock.now < emptyDeadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(arrangedDescendants(card).compactMap { $0 as? UKSongLeaderboardEntryRowView }.isEmpty)
        #expect(posted.count == 1)
        #expect(posted.last?.0 == .layoutChanged)
        #expect((posted.last?.1 as? UIView) === header)

        // Transition empty -> original nonempty payload via background sync must re-render rows.
        await transport.setEmpty(false)
        session.bumpSyncRevisions([.publication])
        let restoreDeadline = ContinuousClock.now + .seconds(2)
        while arrangedDescendants(card).compactMap({ $0 as? UKSongLeaderboardEntryRowView }).count != 2
                && ContinuousClock.now < restoreDeadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(arrangedDescendants(card).compactMap { $0 as? UKSongLeaderboardEntryRowView }.count == 2)
    }

    @Test func songDetailCancelsQueuedMetadataOnRevertedChangeDuringDrag() async throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
         "difficulty":{"guitar":4,"bass":3,"vocals":2,"drums":5}}
        """.utf8))
        let transport = SongDetailScrollTransport()
        let session = try makeSelectedPlayerSession(transport: transport)
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session))
        let (window, _) = try hostSongDetail(page)
        defer { window.isHidden = true }

        let deadline = ContinuousClock.now + .seconds(5)
        while descendants(page.view).first(where: { $0 is UKSongScoreHistoryView }) == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        window.layoutIfNeeded()
        let scroll = try #require(descendants(page.view).first { $0 is UIScrollView } as? UIScrollView)
        let catalogB = try JSONDecoder().decode(SongsResponse.self, from: Data("""
        {"count":1,"currentSeason":1,"songs":[{"songId":"fixture-pulse","title":"Stale Title B","artist":"Fixture Artist",
         "difficulty":{"guitar":4,"bass":3,"vocals":2,"drums":5}}]}
        """.utf8))
        let catalogA = try JSONDecoder().decode(SongsResponse.self, from: Data("""
        {"count":1,"currentSeason":1,"songs":[{"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
         "difficulty":{"guitar":4,"bass":3,"vocals":2,"drums":5}}]}
        """.utf8))

        // Dragging: A -> B -> A must not leave B queued and apply stale metadata after settling.
        page.scrollViewWillBeginDragging(scroll)
        session.applyCatalogPresentation(CatalogPayload(catalog: catalogB, publicationId: 7, observedPublicationId: 7, isStale: false))
        session.bumpSyncRevisions([.songs])
        await Task.yield()
        session.applyCatalogPresentation(CatalogPayload(catalog: catalogA, publicationId: 7, observedPublicationId: 7, isStale: false))
        session.bumpSyncRevisions([.songs])
        await Task.yield()
        page.scrollViewDidEndDragging(scroll, willDecelerate: false)
        try await Task.sleep(for: .milliseconds(90))
        #expect(!descendants(page.view).compactMap { $0 as? UILabel }.contains { $0.text == "Stale Title B" })
        #expect(descendants(page.view).compactMap { $0 as? UILabel }.contains { $0.text == "Fixture Pulse" })
    }

    @Test func songDetailPreservesScrollAnchorWhenExistingHistoryHeightChanges() async throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
         "difficulty":{"guitar":4,"bass":3,"vocals":2,"drums":5}}
        """.utf8))
        let transport = SongDetailScrollTransport()
        let session = try makeSelectedPlayerSession(transport: transport)
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session))
        let (window, _) = try hostSongDetail(page)
        defer { window.isHidden = true }

        let deadline = ContinuousClock.now + .seconds(5)
        while descendants(page.view).first(where: { $0 is UKSongScoreHistoryView }) == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        window.layoutIfNeeded()
        let history = try #require(descendants(page.view).first { $0 is UKSongScoreHistoryView } as? UKSongScoreHistoryView)
        let scroll = try #require(descendants(page.view).first { $0 is UIScrollView } as? UIScrollView)
        let leadCard = try #require(descendants(page.view).first { $0.accessibilityIdentifier == "fst.song-detail.card.Solo_Guitar" })
        let initialHistoryHeight = history.bounds.height
        let initialOffset = min(500, max(120, leadCard.convert(leadCard.bounds, to: scroll).minY - 120))
        scroll.contentOffset = CGPoint(x: 0, y: initialOffset)
        page.scrollViewDidScroll(scroll)
        let capturedViewportY = leadCard.convert(leadCard.bounds, to: scroll).minY - scroll.contentOffset.y

        await transport.setHistoryCount(5)
        session.bumpSyncRevisions([.selectedPlayerScores])
        let growDeadline = ContinuousClock.now + .seconds(3)
        while arrangedDescendants(history).compactMap({ $0 as? UKScoreHistoryRowView }).count != 5
                && ContinuousClock.now < growDeadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        window.layoutIfNeeded()
        #expect(descendants(page.view).first { $0 is UKSongScoreHistoryView } === history)
        #expect(history.bounds.height > initialHistoryHeight + 80)
        #expect(scroll.contentOffset.y > initialOffset + 80)
        let postViewportY = leadCard.convert(leadCard.bounds, to: scroll).minY - scroll.contentOffset.y
        #expect(abs(postViewportY - capturedViewportY) <= 0.5)
    }

    @Test func songDetailPreservesScrollAnchorWhenHistoryUpdateDefersDuringInstrumentSwap() async throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
         "difficulty":{"guitar":4,"bass":3,"vocals":2,"drums":5}}
        """.utf8))
        let transport = SongDetailScrollTransport()
        await transport.setIncludeBassHistory(true)
        let session = try makeSelectedPlayerSession(transport: transport)
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session))
        let (window, _) = try hostSongDetail(page)
        defer { window.isHidden = true }

        let deadline = ContinuousClock.now + .seconds(5)
        while descendants(page.view).first(where: { $0 is UKSongScoreHistoryView }) == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        window.layoutIfNeeded()
        let history = try #require(descendants(page.view).first { $0 is UKSongScoreHistoryView } as? UKSongScoreHistoryView)
        let scroll = try #require(descendants(page.view).first { $0 is UIScrollView } as? UIScrollView)
        let leadCard = try #require(descendants(page.view).first { $0.accessibilityIdentifier == "fst.song-detail.card.Solo_Guitar" })
        let initialHistoryHeight = history.bounds.height
        let initialOffset = min(500, max(120, leadCard.convert(leadCard.bounds, to: scroll).minY - 120))
        scroll.contentOffset = CGPoint(x: 0, y: initialOffset)
        page.scrollViewDidScroll(scroll)
        let capturedViewportY = leadCard.convert(leadCard.bounds, to: scroll).minY - scroll.contentOffset.y

        // Begin animated instrument swap from .lead -> .bass, then deliver a 5-row history growth mid-swap.
        let fetchesBefore = await transport.counts().history
        history.chooseInstrumentForTesting(.bass)
        #expect(history.isSwapping)
        await transport.setHistoryCount(5)
        session.bumpSyncRevisions([.selectedPlayerScores])

        // Wait until the controller actually receives and defers the update while the swap is still active.
        let deferDeadline = ContinuousClock.now + .milliseconds(350)
        var fetchesNow = await transport.counts().history
        while (!page.hasDeferredSwapHistoryUpdateForTesting || fetchesNow <= fetchesBefore)
                && ContinuousClock.now < deferDeadline {
            try await Task.sleep(for: .milliseconds(5))
            fetchesNow = await transport.counts().history
        }
        #expect(fetchesNow > fetchesBefore)
        #expect(history.isSwapping)
        #expect(page.hasDeferredSwapHistoryUpdateForTesting)
        #expect(arrangedDescendants(history).compactMap { $0 as? UKScoreHistoryRowView }.count == 1)

        let growDeadline = ContinuousClock.now + .seconds(3)
        while (history.isSwapping
               || page.hasDeferredSwapHistoryUpdateForTesting
               || arrangedDescendants(history).compactMap({ $0 as? UKScoreHistoryRowView }).count != 5)
                && ContinuousClock.now < growDeadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        window.layoutIfNeeded()
        #expect(!history.isSwapping)
        #expect(!page.hasDeferredSwapHistoryUpdateForTesting)
        #expect(arrangedDescendants(history).compactMap { $0 as? UKScoreHistoryRowView }.count == 5)
        #expect(history.bounds.height > initialHistoryHeight + 80)
        let postViewportY = leadCard.convert(leadCard.bounds, to: scroll).minY - scroll.contentOffset.y
        #expect(abs(postViewportY - capturedViewportY) <= 0.5)
    }

    @Test func songDetailGateChangeCancelsInFlightBackgroundHistoryRefresh() async throws {
        let defaults = UserDefaults.standard
        let oldFilter = defaults.object(forKey: "fst.settings.filterInvalidScores")
        let oldLeeway = defaults.object(forKey: "fst.settings.leeway")
        defer {
            if let oldFilter { defaults.set(oldFilter, forKey: "fst.settings.filterInvalidScores") }
            else { defaults.removeObject(forKey: "fst.settings.filterInvalidScores") }
            if let oldLeeway { defaults.set(oldLeeway, forKey: "fst.settings.leeway") }
            else { defaults.removeObject(forKey: "fst.settings.leeway") }
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        }
        defaults.set(false, forKey: "fst.settings.filterInvalidScores")
        defaults.set(1.0, forKey: "fst.settings.leeway")

        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
         "difficulty":{"guitar":4,"bass":3,"vocals":2,"drums":5}}
        """.utf8))
        let transport = SongDetailScrollTransport()
        let session = try makeSelectedPlayerSession(transport: transport)
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session))
        let (window, _) = try hostSongDetail(page)
        defer { window.isHidden = true }

        let deadline = ContinuousClock.now + .seconds(5)
        while descendants(page.view).first(where: { $0 is UKSongScoreHistoryView }) == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let history = try #require(descendants(page.view).first { $0 is UKSongScoreHistoryView } as? UKSongScoreHistoryView)

        // Start a slow background history refresh returning stale score 111.
        await transport.suspendNextHistoryRead(returning: 111)
        session.bumpSyncRevisions([.selectedPlayerScores])
        let suspendDeadline = ContinuousClock.now + .seconds(2)
        while !(await transport.hasSuspendedHistoryRead()) && ContinuousClock.now < suspendDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await transport.hasSuspendedHistoryRead())

        // Trigger a gate change that loads fresh score 777.
        await transport.setHistoryScore(777)
        defaults.set(true, forKey: "fst.settings.filterInvalidScores")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        let gateDeadline = ContinuousClock.now + .seconds(3)
        while !descendants(history).compactMap({ $0 as? UILabel }).contains(where: { $0.text == "777" })
                && ContinuousClock.now < gateDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(descendants(history).compactMap { $0 as? UILabel }.contains { $0.text == "777" })

        // Release the older background response (111); it must be ignored and must not overwrite 777.
        await transport.releaseSuspendedHistoryRead()
        try await Task.sleep(for: .milliseconds(80))
        #expect(descendants(history).compactMap { $0 as? UILabel }.contains { $0.text == "777" })
        #expect(!descendants(history).compactMap { $0 as? UILabel }.contains { $0.text == "111" })
    }

    @Test func songDetailPreservesScrollAnchorWhenBackgroundHistoryFollowsUserIntentDuringSwap() async throws {
        let defaults = UserDefaults.standard
        let oldFilter = defaults.object(forKey: "fst.settings.filterInvalidScores")
        let oldLeeway = defaults.object(forKey: "fst.settings.leeway")
        defer {
            if let oldFilter { defaults.set(oldFilter, forKey: "fst.settings.filterInvalidScores") }
            else { defaults.removeObject(forKey: "fst.settings.filterInvalidScores") }
            if let oldLeeway { defaults.set(oldLeeway, forKey: "fst.settings.leeway") }
            else { defaults.removeObject(forKey: "fst.settings.leeway") }
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        }
        defaults.set(false, forKey: "fst.settings.filterInvalidScores")
        defaults.set(1.0, forKey: "fst.settings.leeway")

        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
         "difficulty":{"guitar":4,"bass":3,"vocals":2,"drums":5}}
        """.utf8))
        let transport = SongDetailScrollTransport()
        await transport.setIncludeBassHistory(true)
        let session = try makeSelectedPlayerSession(transport: transport)
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session))
        let (window, _) = try hostSongDetail(page)
        defer { window.isHidden = true }

        let deadline = ContinuousClock.now + .seconds(5)
        while descendants(page.view).first(where: { $0 is UKSongScoreHistoryView }) == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        window.layoutIfNeeded()
        let history = try #require(descendants(page.view).first { $0 is UKSongScoreHistoryView } as? UKSongScoreHistoryView)
        let scroll = try #require(descendants(page.view).first { $0 is UIScrollView } as? UIScrollView)
        let leadCard = try #require(descendants(page.view).first { $0.accessibilityIdentifier == "fst.song-detail.card.Solo_Guitar" })
        let initialOffset = min(500, max(120, leadCard.convert(leadCard.bounds, to: scroll).minY - 120))
        scroll.contentOffset = CGPoint(x: 0, y: initialOffset)
        page.scrollViewDidScroll(scroll)
        let capturedViewportY = leadCard.convert(leadCard.bounds, to: scroll).minY - scroll.contentOffset.y

        // Begin swap, first trigger a user-intent gate load (1 row), then a background sync (5 rows) during the same swap.
        history.chooseInstrumentForTesting(.bass)
        #expect(history.isSwapping)
        let fetchesBefore = await transport.counts().history
        defaults.set(true, forKey: "fst.settings.filterInvalidScores")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        let userIntentDeadline = ContinuousClock.now + .milliseconds(250)
        var fetchesNow = await transport.counts().history
        while (page.deferredSwapHistoryReasonForTesting != .userIntentChange || fetchesNow <= fetchesBefore)
                && ContinuousClock.now < userIntentDeadline {
            try await Task.sleep(for: .milliseconds(5))
            fetchesNow = await transport.counts().history
        }
        #expect(history.isSwapping)
        #expect(page.deferredSwapHistoryReasonForTesting == .userIntentChange)

        let afterGateFetches = fetchesNow
        await transport.setHistoryCount(5)
        session.bumpSyncRevisions([.selectedPlayerScores])
        let bgDeadline = ContinuousClock.now + .milliseconds(250)
        var bgFetches = await transport.counts().history
        while (page.deferredSwapHistoryReasonForTesting != .backgroundSync || bgFetches <= afterGateFetches)
                && ContinuousClock.now < bgDeadline {
            try await Task.sleep(for: .milliseconds(5))
            bgFetches = await transport.counts().history
        }
        #expect(bgFetches > afterGateFetches)
        #expect(history.isSwapping)
        #expect(page.deferredSwapHistoryReasonForTesting == .backgroundSync)
        #expect(arrangedDescendants(history).compactMap { $0 as? UKScoreHistoryRowView }.count == 1)

        let growDeadline = ContinuousClock.now + .seconds(3)
        while (history.isSwapping
               || page.hasDeferredSwapHistoryUpdateForTesting
               || arrangedDescendants(history).compactMap({ $0 as? UKScoreHistoryRowView }).count != 5)
                && ContinuousClock.now < growDeadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        window.layoutIfNeeded()
        #expect(!history.isSwapping)
        #expect(page.deferredSwapHistoryReasonForTesting == nil)
        #expect(arrangedDescendants(history).compactMap { $0 as? UKScoreHistoryRowView }.count == 5)
        let postViewportY = leadCard.convert(leadCard.bounds, to: scroll).minY - scroll.contentOffset.y
        #expect(abs(postViewportY - capturedViewportY) <= 0.5)
    }

    @Test func songDetailRevertedGateChangeRetriesCancelledBackgroundHistoryRefresh() async throws {
        let defaults = UserDefaults.standard
        let oldFilter = defaults.object(forKey: "fst.settings.filterInvalidScores")
        let oldLeeway = defaults.object(forKey: "fst.settings.leeway")
        defer {
            if let oldFilter { defaults.set(oldFilter, forKey: "fst.settings.filterInvalidScores") }
            else { defaults.removeObject(forKey: "fst.settings.filterInvalidScores") }
            if let oldLeeway { defaults.set(oldLeeway, forKey: "fst.settings.leeway") }
            else { defaults.removeObject(forKey: "fst.settings.leeway") }
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        }
        defaults.set(false, forKey: "fst.settings.filterInvalidScores")
        defaults.set(1.0, forKey: "fst.settings.leeway")

        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
         "difficulty":{"guitar":4,"bass":3,"vocals":2,"drums":5}}
        """.utf8))
        let transport = SongDetailScrollTransport()
        let session = try makeSelectedPlayerSession(transport: transport)
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session))
        let (window, _) = try hostSongDetail(page)
        defer { window.isHidden = true }

        let deadline = ContinuousClock.now + .seconds(5)
        while descendants(page.view).first(where: { $0 is UKSongScoreHistoryView }) == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let history = try #require(descendants(page.view).first { $0 is UKSongScoreHistoryView } as? UKSongScoreHistoryView)

        // Start a background history refresh at gate A and suspend it mid-flight.
        await transport.suspendNextHistoryRead(returning: 333)
        session.bumpSyncRevisions([.selectedPlayerScores])
        let bgSuspendDeadline = ContinuousClock.now + .seconds(2)
        while (await transport.suspendedHistoryReadCount()) < 1 && ContinuousClock.now < bgSuspendDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await transport.suspendedHistoryReadCount() == 1)

        // Switch gate A -> B (cancelling the in-flight background refresh) and suspend B's gate load too.
        await transport.suspendNextHistoryRead(returning: 999)
        defaults.set(true, forKey: "fst.settings.filterInvalidScores")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        let gateBSuspendDeadline = ContinuousClock.now + .seconds(2)
        while (await transport.suspendedHistoryReadCount()) < 2 && ContinuousClock.now < gateBSuspendDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await transport.suspendedHistoryReadCount() == 2)

        // Revert B -> A before B finishes; A must retry the cancelled background refresh and adopt 444.
        await transport.setHistoryScore(444)
        defaults.set(false, forKey: "fst.settings.filterInvalidScores")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        let retryDeadline = ContinuousClock.now + .seconds(3)
        while !descendants(history).compactMap({ $0 as? UILabel }).contains(where: { $0.text == "444" })
                && ContinuousClock.now < retryDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(descendants(history).compactMap { $0 as? UILabel }.contains { $0.text == "444" })

        // Release the two cancelled reads (333 and 999); neither may overwrite 444.
        await transport.releaseSuspendedHistoryRead()
        try await Task.sleep(for: .milliseconds(80))
        #expect(descendants(history).compactMap { $0 as? UILabel }.contains { $0.text == "444" })
        #expect(!descendants(history).compactMap { $0 as? UILabel }.contains { $0.text == "333" })
        #expect(!descendants(history).compactMap { $0 as? UILabel }.contains { $0.text == "999" })
    }

    @Test func songDetailLeewayGateChangeRetriesCancelledBackgroundBandRefresh() async throws {
        let defaults = UserDefaults.standard
        let oldFilter = defaults.object(forKey: "fst.settings.filterInvalidScores")
        let oldLeeway = defaults.object(forKey: "fst.settings.leeway")
        defer {
            if let oldFilter { defaults.set(oldFilter, forKey: "fst.settings.filterInvalidScores") }
            else { defaults.removeObject(forKey: "fst.settings.filterInvalidScores") }
            if let oldLeeway { defaults.set(oldLeeway, forKey: "fst.settings.leeway") }
            else { defaults.removeObject(forKey: "fst.settings.leeway") }
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        }
        defaults.set(false, forKey: "fst.settings.filterInvalidScores")
        defaults.set(1.0, forKey: "fst.settings.leeway")

        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
         "difficulty":{"guitar":4,"bass":3,"vocals":2,"drums":5}}
        """.utf8))
        let transport = SongDetailScrollTransport()
        let session = try makeSelectedPlayerSession(transport: transport)
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session))
        let (window, _) = try hostSongDetail(page)
        defer { window.isHidden = true }

        let deadline = ContinuousClock.now + .seconds(5)
        while descendants(page.view).first(where: { $0 is UKSongBandPreviewView }) == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let bandCard = try #require(descendants(page.view).first { $0 is UKSongBandPreviewView } as? UKSongBandPreviewView)

        // Start a background band refresh returning 222 and suspend it mid-flight.
        await transport.suspendNextBandRead(returning: 222)
        session.bumpSyncRevisions([.selectedBandScores])
        let suspendDeadline = ContinuousClock.now + .seconds(2)
        while (await transport.suspendedBandReadCount()) < 1 && ContinuousClock.now < suspendDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await transport.suspendedBandReadCount() == 1)

        // Trigger a leeway-only gate change (bandKey unchanged, so loadBandsIfNeeded skips its fetch).
        // After loadGate completes, finalizeGateSyncTokensIfReady must retry the cancelled band refresh (888).
        await transport.setBandScore(888)
        defaults.set(true, forKey: "fst.settings.filterInvalidScores")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        let retryDeadline = ContinuousClock.now + .seconds(3)
        while !descendants(bandCard).compactMap({ $0 as? UILabel }).contains(where: { $0.text == "888" })
                && ContinuousClock.now < retryDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(descendants(bandCard).compactMap { $0 as? UILabel }.contains { $0.text == "888" })

        // Release the cancelled band read (222); it must not overwrite 888.
        await transport.releaseSuspendedBandRead()
        try await Task.sleep(for: .milliseconds(80))
        #expect(descendants(bandCard).compactMap { $0 as? UILabel }.contains { $0.text == "888" })
        #expect(!descendants(bandCard).compactMap { $0 as? UILabel }.contains { $0.text == "222" })
    }

    @Test func replacedScorePreviewCardDoesNotOverwriteReplacementQueuedGateUpdate() async throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist"}
        """.utf8))
        let transport = LeewayTransport()
        let client = try FestivalAPI(baseURL: URL(string: "http://localhost")!, transport: transport)
        let session = FestivalSession(factory: { client })
        session.setPublicationForTesting(publicationId: 7)
        let initial = try await client.leaderboard(songId: song.songId, instrument: .lead, page: 1, top: 10)
        let gate = UKInPlaceRefreshGate()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.isHidden = false
        defer { window.isHidden = true }

        let oldCard = UKSongScorePreviewView(song: song, instrument: .lead, context: UKContext(session: session),
                                             preloaded: .loaded(initial), refreshGate: gate)
        window.addSubview(oldCard)
        #expect(descendants(oldCard).compactMap { $0 as? UKSongLeaderboardEntryRowView }.count == 2)

        // Defer gate updates as if the user is scrolling, and start an in-flight background fetch on oldCard.
        gate.setUserInteracting(true)
        await transport.setCount(3, hold: true)
        session.bumpSyncRevisions([.publication])
        try await Task.sleep(for: .milliseconds(30))

        // Replace oldCard with newCard for the same instrument on the same shared refreshGate.
        oldCard.teardown()
        oldCard.removeFromSuperview()
        let newCard = UKSongScorePreviewView(song: song, instrument: .lead, context: UKContext(session: session),
                                             preloaded: .loaded(initial), refreshGate: gate)
        window.addSubview(newCard)

        // Queue a 5-row background update on newCard while still deferring, then release oldCard's held fetch.
        await transport.setCount(5, hold: false)
        session.bumpSyncRevisions([.publication])
        try await Task.sleep(for: .milliseconds(40))
        await transport.releaseHeld()
        try await Task.sleep(for: .milliseconds(40))

        // Still deferred until user interaction ends; once flushed, newCard must apply its 5 rows cleanly.
        #expect(descendants(newCard).compactMap { $0 as? UKSongLeaderboardEntryRowView }.count == 2)
        gate.setUserInteracting(false)
        let deadline = ContinuousClock.now + .seconds(2)
        while descendants(newCard).compactMap({ $0 as? UKSongLeaderboardEntryRowView }).count != 5
                && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(descendants(newCard).compactMap { $0 as? UKSongLeaderboardEntryRowView }.count == 5)
    }

    @Test func songDetailSettingsRebuildFetchesFreshScoresWithoutAnotherSync() async throws {
        let defaults = UserDefaults.standard
        let oldShowDrums = defaults.object(forKey: "fst.settings.showDrums")
        defer {
            if let oldShowDrums { defaults.set(oldShowDrums, forKey: "fst.settings.showDrums") }
            else { defaults.removeObject(forKey: "fst.settings.showDrums") }
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        }
        defaults.set(true, forKey: "fst.settings.showDrums")

        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
         "difficulty":{"guitar":4,"bass":3,"vocals":2,"drums":5}}
        """.utf8))
        let transport = SongDetailScrollTransport()
        let session = try makeSelectedPlayerSession(transport: transport)
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session))
        let (window, _) = try hostSongDetail(page)
        defer { window.isHidden = true }

        let deadline = ContinuousClock.now + .seconds(5)
        while descendants(page.view).first(where: { $0.accessibilityIdentifier == "fst.song-detail.card.Solo_Guitar" }) == nil
                && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let initialLeadCard = try #require(
            descendants(page.view).first { $0.accessibilityIdentifier == "fst.song-detail.card.Solo_Guitar" }
        )
        #expect(descendants(initialLeadCard).compactMap { $0 as? UILabel }.contains { $0.text == "100" })

        // Start a background score refresh on the Lead card (suspended returning 222).
        await transport.suspendNextLeadRead(returning: 222)
        session.bumpSyncRevisions([.publication])
        let suspendDeadline = ContinuousClock.now + .seconds(2)
        while (await transport.suspendedLeadReadCount()) < 1 && ContinuousClock.now < suspendDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await transport.suspendedLeadReadCount() == 1)

        // Toggle visible instruments in Settings without triggering any further sync.
        // The rebuilt Lead card must fetch fresh score 555 instead of resurrecting stale preload 100.
        await transport.setLeaderboardScore(555)
        defaults.set(false, forKey: "fst.settings.showDrums")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        let rebuildDeadline = ContinuousClock.now + .seconds(3)
        var rebuiltLeadCard: UIView?
        while ContinuousClock.now < rebuildDeadline {
            if let card = descendants(page.view).first(where: { $0.accessibilityIdentifier == "fst.song-detail.card.Solo_Guitar" }),
               card !== initialLeadCard,
               descendants(card).compactMap({ $0 as? UILabel }).contains(where: { $0.text == "555" }) {
                rebuiltLeadCard = card
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let freshLeadCard = try #require(rebuiltLeadCard)
        #expect(descendants(freshLeadCard).compactMap { $0 as? UILabel }.contains { $0.text == "555" })

        // Release the cancelled old-card fetch (222); it must not overwrite 555.
        await transport.releaseSuspendedLeadRead()
        try await Task.sleep(for: .milliseconds(80))
        #expect(descendants(freshLeadCard).compactMap { $0 as? UILabel }.contains { $0.text == "555" })
        #expect(!descendants(freshLeadCard).compactMap { $0 as? UILabel }.contains { $0.text == "222" })
        #expect(!descendants(freshLeadCard).compactMap { $0 as? UILabel }.contains { $0.text == "100" })
    }
}
#endif
