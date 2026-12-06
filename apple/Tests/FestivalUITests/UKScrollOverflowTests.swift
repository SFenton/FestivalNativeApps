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
}
#endif
