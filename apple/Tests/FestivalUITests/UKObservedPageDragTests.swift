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
#endif
