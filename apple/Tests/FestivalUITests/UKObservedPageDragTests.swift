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
        let page = UIViewController(), list = UIScrollView(), row = UIView()
        page.view.addSubview(list)
        list.addSubview(row)
        list.accessibilityIdentifier = "fst.rivals.page.scroll"
        row.accessibilityIdentifier = "fst.all-rivals.title"
        #expect(!UKObservedScrollPage.allRivals.hasProof(list, in: page))
        row.accessibilityIdentifier = "fst.all-rivals.row.synthetic"
        #expect(UKObservedScrollPage.allRivals.hasProof(list, in: page))
        row.isHidden = true
        #expect(!UKObservedScrollPage.allRivals.hasProof(list, in: page))
        row.isHidden = false
        list.accessibilityIdentifier = "other"
        #expect(!UKObservedScrollPage.allRivals.hasProof(list, in: page))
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
}
#endif
