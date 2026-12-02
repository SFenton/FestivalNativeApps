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
}
#endif
