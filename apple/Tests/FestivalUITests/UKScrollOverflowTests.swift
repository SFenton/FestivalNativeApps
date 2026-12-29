#if os(iOS)
import FestivalCore
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalUI

@MainActor
@Suite("UIKit overflow-only scrolling")
struct UKScrollOverflowTests {
    @Test(arguments: [
        (false, false, false),
        (true, false, true),
        (false, true, true),
        (true, true, true),
    ])
    func bouncePolicy(hasRefresh: Bool, keepsPull: Bool, expected: Bool) {
        #expect(UKScrollOverflow.forcesBounce(
            hasRefreshControl: hasRefresh,
            keepsPullGesture: keepsPull
        ) == expected)
    }

    @Test("Fitting and overflowing content use UIKit's overflow rule")
    func fittingAndOverflowingContent() {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        scroll.contentSize = CGSize(width: 320, height: 240)
        scroll.adjustedContentInsetDidChange()
        scroll.ukScrollsOnlyWhenOverflowing()
        #expect(!scroll.alwaysBounceVertical)

        scroll.contentSize = CGSize(width: 320, height: 1_200)
        scroll.adjustedContentInsetDidChange()
        #expect(scroll.contentSize.height + scroll.adjustedContentInset.top
                + scroll.adjustedContentInset.bottom > scroll.bounds.height)
        #expect(!scroll.alwaysBounceVertical)
    }

    @Test("Settings bounds and adjusted insets determine scrollability")
    func settingsScrollHostUsesOverflow() {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let page = UKSettingsScrollPage(context: UKContext(session: session))
        page.loadViewIfNeeded()
        page.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let short = UIView()
        short.translatesAutoresizingMaskIntoConstraints = false
        short.heightAnchor.constraint(equalToConstant: 120).isActive = true
        page.column.addArrangedSubview(short)
        page.view.layoutIfNeeded()

        #expect(!page.scrollView.alwaysBounceVertical)
        #expect(page.scrollView.contentSize.height
                + page.scrollView.adjustedContentInset.top
                + page.scrollView.adjustedContentInset.bottom <= page.scrollView.bounds.height)

        page.scrollView.contentInset.bottom = 900
        #expect(page.scrollView.contentSize.height
                + page.scrollView.adjustedContentInset.top
                + page.scrollView.adjustedContentInset.bottom > page.scrollView.bounds.height)
        #expect(!page.scrollView.alwaysBounceVertical)
    }

    @Test("A refresh control enables pull bounce only while installed")
    func refreshControlOwnsForcedBounce() {
        let scroll = UIScrollView(frame: .zero)
        scroll.ukScrollsOnlyWhenOverflowing()
        #expect(!scroll.alwaysBounceVertical)

        scroll.refreshControl = UIRefreshControl()
        scroll.ukScrollsOnlyWhenOverflowing()
        #expect(scroll.alwaysBounceVertical)

        scroll.refreshControl = nil
        scroll.ukScrollsOnlyWhenOverflowing()
        #expect(!scroll.alwaysBounceVertical)
    }

    @Test("A pull-to-dismiss owner preserves bounce on fitting content")
    func pullGestureOwnsForcedBounce() {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        scroll.contentSize = CGSize(width: 320, height: 200)
        scroll.ukScrollsOnlyWhenOverflowing(keepsPullGesture: true)
        #expect(scroll.alwaysBounceVertical)
    }

    @Test("The reveal inset policy only reclaims non-split Duo song pages")
    func scrollRevealInsetPolicyOnlyReclaimsNonSplitDuoSongPages() {
        #expect(UKScrollRevealHeaderTopInset.reclaimsEmptyTopBar(
            sectionChrome: .verticalBar(.trailing), hidesBarTitleAtRest: true, isBesidePane: false
        ))
        #expect(!UKScrollRevealHeaderTopInset.reclaimsEmptyTopBar(
            sectionChrome: .tabBar, hidesBarTitleAtRest: true, isBesidePane: false
        ))
        #expect(!UKScrollRevealHeaderTopInset.reclaimsEmptyTopBar(
            sectionChrome: .verticalBar(.trailing), hidesBarTitleAtRest: false, isBesidePane: false
        ))
        #expect(!UKScrollRevealHeaderTopInset.reclaimsEmptyTopBar(
            sectionChrome: .verticalBar(.trailing), hidesBarTitleAtRest: true, isBesidePane: true
        ))
        #expect(UKScrollRevealHeaderTopInset.reclaimedInset(
            sectionChrome: .verticalBar(.trailing), hidesBarTitleAtRest: true, isBesidePane: false,
            pageSafeAreaTop: 82, containerSafeAreaTop: 0
        ) == 82)
        #expect(UKScrollRevealHeaderTopInset.reclaimedInset(
            sectionChrome: .verticalBar(.trailing), hidesBarTitleAtRest: true, isBesidePane: false,
            pageSafeAreaTop: 20, containerSafeAreaTop: 32
        ) == 0)
        #expect(UKScrollRevealHeaderTopInset.scrolledBarTopInset(
            reclaimed: 82, pageSafeAreaTop: 82, adjustedContentInsetTop: 0
        ) == 82)
        #expect(UKScrollRevealHeaderTopInset.scrolledBarTopInset(
            reclaimed: 0, pageSafeAreaTop: 82, adjustedContentInsetTop: 82
        ) == 82)
    }

    @Test("A reclaimed inset restores the resting offset and preserves the other edges")
    func reclaimedScrollInsetRestoresTheRestingOffsetAndAllOtherEdges() {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentInset = UIEdgeInsets(top: 0, left: 7, bottom: 23, right: 11)
        scroll.contentOffset = .zero

        #expect(UKPageScrollViewport.applyReclaimedTopInset(82, to: scroll))
        #expect(scroll.contentInset == UIEdgeInsets(top: -82, left: 7, bottom: 23, right: 11))
        #expect(scroll.contentOffset.y == 82)
        #expect(!UKPageScrollViewport.applyReclaimedTopInset(82, to: scroll))

        #expect(UKPageScrollViewport.applyReclaimedTopInset(0, to: scroll))
        #expect(scroll.contentInset == UIEdgeInsets(top: 0, left: 7, bottom: 23, right: 11))
        #expect(scroll.contentOffset.y == 0)
    }

    @Test("A reclaimed inset leaves a mid-content position unchanged")
    func reclaimedScrollInsetDoesNotMoveMidContentPosition() {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentSize = CGSize(width: 320, height: 1_200)
        scroll.contentOffset = CGPoint(x: 0, y: 120)

        UKPageScrollViewport.applyReclaimedTopInset(82, to: scroll)

        #expect(scroll.contentOffset.y == 120)
    }

    @Test("A reclaimed board lands the first row at the bar or returns to a clean top")
    func reclaimedBoardLandingClearsThePinnedTitle() throws {
        func makeBoard(rowsInsetTop: CGFloat) -> (UIViewController, UIWindow, UKBoardView) {
            let host = UIViewController()
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 500))
            window.rootViewController = host
            let board = UKBoardView(
                gateKey: 0, isLoading: false, spinnerLabel: "Scores",
                spinnerIdentifier: nil, retainsFrame: true, shell: nil
            )
            board.separateCards = true
            board.headInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
            board.rowsInsets = NSDirectionalEdgeInsets(
                top: rowsInsetTop, leading: 0, bottom: 0, trailing: 0
            )
            host.view.ukPin(board)
            window.makeKeyAndVisible()
            host.view.layoutIfNeeded()
            let header = UIView()
            header.heightAnchor.constraint(equalToConstant: 80).isActive = true
            let rows = (0..<20).map { index in
                ("row\(index)", UKLeaderboardRow(kind: .song, make: {
                    let label = UKLabel(style: .body)
                    label.heightAnchor.constraint(equalToConstant: 48).isActive = true
                    return label
                }, apply: { view in
                    (view as? UKLabel)?.text = "Row \(index)"
                }, onTap: {}))
            }
            board.setContent(headViews: [("header", header)], rowItems: rows)
            board.collectionView.layoutIfNeeded()
            return (host, window, board)
        }

        let compact = makeBoard(rowsInsetTop: 4)
        defer { compact.1.isHidden = true }
        compact.2.scrollToRow(
            "row0", animated: false, position: .top,
            scrolledBarTopInset: 82, clearingHeader: "header"
        )
        #expect(compact.2.collectionView.contentOffset.y == -compact.2.collectionView.adjustedContentInset.top)

        let clear = makeBoard(rowsInsetTop: 90)
        defer { clear.1.isHidden = true }
        clear.2.collectionView.contentInsetAdjustmentBehavior = .never
        clear.2.collectionView.contentInset.top = 10
        clear.2.scrollToRow(
            "row0", animated: false, position: .top,
            scrolledBarTopInset: 82, clearingHeader: "header"
        )
        let row = try #require(clear.2.rowFrame("row0"))
        let visibleTop = row.minY - clear.2.collectionView.contentOffset.y
        #expect(abs(visibleTop - 82) <= 1)
    }

    @Test("Quick Links lands below a reclaimed page's revealed bar")
    func quickLinksLandingClearsReclaimedBar() async throws {
        let sections = [
            QuickLinkSection(id: "first", title: "First"),
            QuickLinkSection(id: "second", title: "Second"),
        ]
        let controller = QuickLinksController()
        let binding = UKQuickLinks(controller: controller, title: "Sections", sections: sections)
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 402, height: 300))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentSize = CGSize(width: 402, height: 2000)
        binding.attach(
            to: scroll,
            rect: { id in id == "second" ? CGRect(x: 0, y: 500, width: 402, height: 44) : .zero },
            viewportTopInset: { 82 }
        )

        controller.jump(to: "second")
        let deadline = ContinuousClock.now + .seconds(2)
        while abs(scroll.contentOffset.y - 386) > 1, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(abs(scroll.contentOffset.y - 386) <= 1)
    }
}
#endif
