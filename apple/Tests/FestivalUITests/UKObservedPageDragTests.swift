#if os(iOS)
@testable import FestivalAppSupport
import FestivalCore
import Testing
import UIKit
@testable import FestivalUI

@MainActor
struct UKObservedPageDragTests {
    @Test func sharedControllersCannotCertifyAnotherRoute() {
        let board = UKFullRankingsViewController.self
        #expect(UKObservedScrollPage.resolve(board, route: nil) == nil)
        #expect(UKObservedScrollPage.resolve(board, route: .fullRankings(instrument: .lead, rankBy: "totalscore", page: 1)) == .fullRankings)
        #expect(UKObservedScrollPage.resolve(UKStatisticsViewController.self, route: .statistics) == .statistics)
        #expect(UKObservedScrollPage.resolve(UKSettingsViewController.self, route: .licenses) == nil)
        #expect(UKObservedScrollPage.resolve(UKPlayerProfileViewController.self, route: nil) == nil)
    }

    @Test func primaryViewportRequiresVisibleContentProof() {
        let page = UIViewController()
        let list = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        let row = UIView()
        list.contentSize = CGSize(width: 320, height: 900)
        page.view.addSubview(list)
        list.addSubview(row)
        list.accessibilityIdentifier = "fst.rivals.page.scroll"
        row.accessibilityIdentifier = "fst.all-rivals.title"
        #expect(!UKObservedScrollPage.allRivals.hasProof(list, in: page))
        row.accessibilityIdentifier = "fst.all-rivals.row.synthetic"
        #expect(UKObservedScrollPage.allRivals.hasProof(list, in: page))
        list.contentSize.height = 199
        #expect(!UKObservedScrollPage.allRivals.hasProof(list, in: page))
        list.contentSize.height = 900
        row.isHidden = true
        #expect(!UKObservedScrollPage.allRivals.hasProof(list, in: page))
        row.isHidden = false
        list.accessibilityIdentifier = "other"
        #expect(!UKObservedScrollPage.allRivals.hasProof(list, in: page))
    }

    @Test func rivalPagesRequireContentRatherThanNavigationTitles() {
        let page = UIViewController()
        let list = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        list.contentSize = CGSize(width: 320, height: 900)
        list.accessibilityIdentifier = "fst.rivals.page.scroll"
        let row = UIView()
        page.view.addSubview(list)
        list.addSubview(row)

        for (route, title, content) in [
            (UKObservedScrollPage.rivalDetail, "fst.rival-detail.title", "fst.rival-detail.category.closest_battles"),
            (UKObservedScrollPage.rivalry, "fst.rivalry.title", "fst.rivalry.song.fixture")
        ] {
            row.accessibilityIdentifier = title
            #expect(!route.hasProof(list, in: page))
            row.accessibilityIdentifier = content
            #expect(route.hasProof(list, in: page))
            row.isHidden = true
            #expect(!route.hasProof(list, in: page))
            row.isHidden = false
        }
    }

    @Test func deepModalProofRemainsBoundedForPreflowStackRows() {
        let page = UIViewController()
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 500))
        scroll.contentSize = CGSize(width: 320, height: 900)
        scroll.accessibilityIdentifier = "fst.songs.filter.form"
        page.view.addSubview(scroll)
        var parent = scroll as UIView
        for _ in 0..<12 {
            let nested = UIView()
            parent.addSubview(nested)
            parent = nested
        }
        let proof = UIView()
        proof.accessibilityIdentifier = "fst.songs.filter.year"
        parent.addSubview(proof)

        #expect(UKObservedScrollPage.songsFilter.hasProof(scroll, in: page))
    }

    @Test func songBoardProvesVisibleChunkedRowsWithoutGenericTreeDepth() throws {
        let song = try JSONDecoder().decode(Song.self, from: Data(
            """
            {"songId":"fixture-song","title":"Fixture Song","artist":"Fixture Artist"}
            """.utf8
        ))
        let page = UKSongBoardProofController(song: song)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 700))
        window.rootViewController = page
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        page.view.layoutIfNeeded()

        let rows = (0..<25).map { index in
            (
                "row-\(index)",
                UKLeaderboardRow(kind: .song, make: {
                    let card = UIView()
                    let nested = UIView()
                    let entry = UIView()
                    entry.accessibilityIdentifier = "fst.song-leaderboard.row.\(index)"
                    entry.translatesAutoresizingMaskIntoConstraints = false
                    nested.addSubview(entry)
                    nested.translatesAutoresizingMaskIntoConstraints = false
                    card.addSubview(nested)
                    NSLayoutConstraint.activate([
                        entry.leadingAnchor.constraint(equalTo: nested.leadingAnchor),
                        entry.trailingAnchor.constraint(equalTo: nested.trailingAnchor),
                        entry.topAnchor.constraint(equalTo: nested.topAnchor),
                        entry.bottomAnchor.constraint(equalTo: nested.bottomAnchor),
                        nested.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                        nested.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                        nested.topAnchor.constraint(equalTo: card.topAnchor),
                        nested.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                        card.heightAnchor.constraint(equalToConstant: 44),
                    ])
                    return card
                }, apply: { _ in })
            )
        }
        page.boardView.setContent(headViews: [], rowItems: rows)
        page.boardView.collectionView.layoutIfNeeded()
        let list = page.boardView.collectionView

        #expect(page.boardView.rowIDs.count == 25)
        #expect(list.numberOfItems(inSection: 1) < page.boardView.rowIDs.count)
        #expect(!list.visibleCells.isEmpty)
        #expect(page.ukDisplaysBoardRows(in: list))
        #expect(UKObservedScrollPage.songLeaderboard.hasProof(list, in: page))

        page.boardView.setContent(headViews: [], rowItems: [])
        page.boardView.collectionView.layoutIfNeeded()
        #expect(!page.ukDisplaysBoardRows(in: list))
        #expect(!UKObservedScrollPage.songLeaderboard.hasProof(list, in: page))
    }

    @Test func smallOffscreenEstimateChangesAreNotConfusedWithMovementOrClamping() {
        let original: ClosedRange<CGFloat> = -116...6400
        #expect(UKObservedPageDrag.provesTravel(from: -116, to: 526, was: original, now: -116...6392))
        #expect(!UKObservedPageDrag.provesTravel(from: 6399, to: 6300, was: original, now: -116...6392))
        #expect(!UKObservedPageDrag.provesTravel(from: 50, to: 62, was: original, now: -116...6392))
        #expect(!UKObservedPageDrag.provesTravel(from: 20, to: 660, was: original, now: -10...6400))
    }

    @Test func coastMovementUsesBoundedSignedIntegerPoints() {
        let original: ClosedRange<CGFloat> = -116...6400
        let forward = UKObservedPageCoast.movement(from: 100, to: 640, was: original, now: -116...6400)
        #expect(forward?.direction == 1 && forward?.travel == 540)
        let reverse = UKObservedPageCoast.movement(from: 640, to: 105.4, was: original, now: -116...6400)
        #expect(reverse?.direction == -1 && reverse?.travel == -535)
        #expect(UKObservedPageCoast.movement(from: 100, to: 104, was: original, now: -116...6400) == nil)
    }

    @Test func suggestionsHasAStaticRouteInTheSharedWitness() {
        #expect(UKObservedScrollPage.resolve(UKSuggestionsViewController.self, route: .suggestions) == .suggestions)
    }

    @Test func modalSheetsReserveStableObservedCodesAndControllers() {
        #expect(UKObservedScrollPage.songsFilter.rawValue == 26)
        #expect(UKObservedScrollPage.songsSort.rawValue == 27)
        #expect(UKObservedScrollPage.suggestionsFilter.rawValue == 28)
        #expect(UKObservedScrollPage.songsFilterSub.rawValue == 29)
        #expect(UKObservedScrollPage.resolve(UKSongsFilterSheetController.self, route: nil) == .songsFilter)
        #expect(UKObservedScrollPage.resolve(UKSongsSortSheetController.self, route: nil) == .songsSort)
        #expect(UKObservedScrollPage.resolve(UKSuggestionsFilterViewController.self, route: nil) == .suggestionsFilter)
        #expect(UKObservedScrollPage.resolve(UKModalSubpage.self, route: nil) == .songsFilterSub)
    }

    @Test func songsFilterSubpageProofRequiresThePushedTopController() {
        let root = UKSongsFilterSheetController(.init(
            appliedGeneral: SongGeneralFilter(),
            showShop: true,
            shopAvailable: false,
            availableDecades: [2020],
            availableDurations: [120],
            appliedPlayerFilter: SongPlayerScoreFilter(),
            appliedInstrument: nil,
            visibleInstruments: [.lead],
            selectedPlayer: false,
            scoreAvailable: false,
            invalidScoreFilteringEnabled: false,
            availableSeasons: []
        )) { _, _, _ in }
        let subpage = UKModalSubpage { _ in }
        let navigation = UINavigationController(rootViewController: root)

        #expect(!UKObservedScrollPage.isTopmostSongsFilterSubpage(root))
        #expect(!UKObservedScrollPage.isTopmostSongsFilterSubpage(subpage))

        navigation.pushViewController(subpage, animated: false)
        #expect(UKObservedScrollPage.isTopmostSongsFilterSubpage(subpage))
        #expect(!UKObservedScrollPage.isTopmostSongsFilterSubpage(root))

        navigation.popViewController(animated: false)
        #expect(!UKObservedScrollPage.isTopmostSongsFilterSubpage(subpage))
    }

    @Test func modalSheetProofUsesItsOwningScrollAndRenderedRow() {
        let controller = UIViewController()
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 500))
        let row = UIView()
        controller.view.addSubview(scroll)
        scroll.addSubview(row)
        scroll.contentSize = CGSize(width: 320, height: 1_000)
        for (page, identifier, proof) in [
            (UKObservedScrollPage.songsFilter, "fst.songs.filter.form", "fst.songs.filter.year"),
            (UKObservedScrollPage.songsSort, "fst.songs.sort.form", "fst.songs.sort.mode"),
            (UKObservedScrollPage.suggestionsFilter, "fst.suggestions.filter.form", "fst.suggestions.filter.type.near_fc")
        ] {
            scroll.accessibilityIdentifier = identifier
            row.accessibilityIdentifier = proof
            #expect(page.hasProof(scroll, in: controller))
        }
        row.removeFromSuperview()
        scroll.accessibilityIdentifier = "fst.songs.filter.form"
        #expect(UKObservedScrollPage.songsFilter.hasProof(
            scroll, in: controller, requireScrollable: true
        ))
        scroll.contentSize = CGSize(width: 320, height: 500)
        scroll.accessibilityIdentifier = "fst.songs.sort.form"
        row.accessibilityIdentifier = "fst.songs.sort.mode"
        #expect(!UKObservedScrollPage.songsSort.hasProof(scroll, in: controller))
        #expect(UKObservedScrollPage.songsSort.hasProof(
            scroll, in: controller, requireScrollable: false
        ))
        scroll.accessibilityIdentifier = nil
        #expect(UKObservedScrollPage.songsSort.hasProof(
            scroll, in: controller, requireScrollable: false
        ))
    }

    @Test func coastReleaseEvidenceUsesUIKitVelocityUnitsAndBoundedRate() {
        let normal = UKObservedPageCoast.releaseEvidence(
            velocityPointsPerMillisecond: CGPoint(x: 0, y: 1.25),
            decelerationRate: .normal
        )
        #expect(normal?.velocity == 1_250 && normal?.rate == 998_000)
        let reverse = UKObservedPageCoast.releaseEvidence(
            velocityPointsPerMillisecond: CGPoint(x: 0, y: -0.42),
            decelerationRate: .fast
        )
        #expect(reverse?.velocity == -420 && reverse?.rate == 990_000)
    }

    @Test func coastBoundaryOnlyLeavesTheEligibilityRange() {
        let range: ClosedRange<CGFloat> = -116...6400
        #expect(!UKObservedPageCoast.isOutsideRange(-116, range))
        #expect(!UKObservedPageCoast.isOutsideRange(6400, range))
        #expect(UKObservedPageCoast.isOutsideRange(-116.25, range))
        #expect(UKObservedPageCoast.isOutsideRange(6400.25, range))
        #expect(!UKObservedPageCoast.isOutsideRange(.nan, range))
    }

    @Test func sharedScrollEdgePreservesReleaseDelegateBehavior() {
        guard #available(iOS 26.0, *) else { return }
        let list = UIScrollView()
        let delegate = ScrollDelegateProbe()
        list.delegate = delegate
        var edge = UKScrollEdge(scrollView: list)
        var target = CGPoint(x: 10, y: 20)

        list.delegate?.scrollViewWillEndDragging?(
            list,
            withVelocity: CGPoint(x: 0, y: 1.2),
            targetContentOffset: &target
        )
        list.delegate?.scrollViewDidScroll?(list)

        #expect(edge != nil && delegate.calls == 1 && delegate.scrollCalls == 1)
        #expect(delegate.velocity == CGPoint(x: 0, y: 1.2))
        #expect(target.y == 900)
        edge = nil
        #expect(list.delegate === delegate)
    }
}

private final class ScrollDelegateProbe: NSObject, UIScrollViewDelegate {
    var calls = 0
    var scrollCalls = 0
    var velocity = CGPoint.zero

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        calls += 1
        self.velocity = velocity
        targetContentOffset.pointee.y = 900
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        scrollCalls += 1
    }
}

@MainActor
private final class UKSongBoardProofController: UKSongBoardViewController {
    init(song: Song) {
        super.init(
            context: UKContext(
                session: FestivalSession(factory: { throw FestivalAPIError.invalidResource })
            ),
            song: song,
            idPrefix: "fst.song-leaderboard",
            spinnerLabel: "Loading leaderboard",
            spinnerIdentifier: "fst.song-leaderboard.loading",
            initiallyLoading: false
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func boardDidLoad() {}
}
#endif
