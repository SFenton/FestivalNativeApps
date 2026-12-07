#if os(iOS)
import Foundation
import Testing
import UIKit
@testable import FestivalCore
@testable import FestivalUI

@MainActor
@Suite(.serialized)
struct UKLoadMoreFooterTests {
    private func makeFooter(
        width: CGFloat = 390,
        height: CGFloat = 844,
        baseInset: CGFloat = 0,
        announcements: (@MainActor @Sendable (String) -> Void)? = nil
    ) -> (UIScrollView, UKLoadMoreFooter) {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        scroll.contentInset.bottom = baseInset
        scroll.contentSize = CGSize(width: width, height: 1_800)
        let footer = UKLoadMoreFooter(
            scrollView: scroll,
            accessibilityLabel: "Loading more suggestions",
            identifier: "fst.suggestions.loading-more",
            announcer: announcements ?? { _ in }
        )
        footer.update(hasMore: true, isLoading: false, enabled: true)
        return (scroll, footer)
    }

    private func reachEnd(_ scroll: UIScrollView, _ footer: UKLoadMoreFooter) {
        footer.layoutSlot()
        scroll.contentOffset.y = max(
            0,
            scroll.contentSize.height + scroll.adjustedContentInset.bottom
                - scroll.bounds.height
        )
        footer.noteScroll()
    }

    private func loadingView(in root: UIView) -> UKLoadingView? {
        if let loading = root as? UKLoadingView { return loading }
        for child in root.subviews {
            if let loading = loadingView(in: child) { return loading }
        }
        return nil
    }

    private func activityIndicator(in root: UIView) -> UIActivityIndicatorView? {
        if let indicator = root as? UIActivityIndicatorView { return indicator }
        for child in root.subviews {
            if let indicator = activityIndicator(in: child) { return indicator }
        }
        return nil
    }

    @Test("the footer owns one 84 pt bottom-inset slot")
    func inset() async throws {
        let (scroll, footer) = makeFooter(baseInset: 12)
        reachEnd(scroll, footer)
        #expect(footer.appliedSlot == UKLoadMoreFooter.slotHeight)
        #expect(abs(scroll.contentInset.bottom - 96) < 0.001)

        footer.baseBottomInset = 28
        #expect(abs(scroll.contentInset.bottom - 112) < 0.001)
        footer.contentReady()
        try #require(await FrameTicker.wait(timeout: 2) { footer.appliedSlot == 0 } != nil)
        #expect(scroll.contentInset.bottom == 28)
    }

    @Test("episodes reuse one prebuilt arc")
    func buildsArcOnce() async throws {
        let (scroll, footer) = makeFooter()
        reachEnd(scroll, footer)
        try #require(await FrameTicker.wait(timeout: 1) {
            loadingView(in: scroll)?.alpha ?? 0 > 0
        } != nil)
        let first = try #require(loadingView(in: scroll))
        let subviewCount = scroll.subviews.count
        for _ in 0..<2 {
            footer.reset()
            reachEnd(scroll, footer)
            try #require(await FrameTicker.wait(timeout: 1) {
                loadingView(in: scroll) === first && loadingView(in: scroll)?.alpha ?? 0 > 0
            } != nil)
        }
        #expect(scroll.subviews.count == subviewCount)
        #expect(loadingView(in: scroll) === first)
    }

    @Test("the arc is centred in the usable width and avoids only a vertical fold")
    func centring() {
        for width in [CGFloat(390), 834] {
            let (scroll, footer) = makeFooter(width: width)
            reachEnd(scroll, footer)
            footer.layoutSlot()
            let spinner = loadingView(in: scroll)
            #expect(abs((spinner?.frame.midX ?? 0) - width / 2) <= 0.5)
        }

        let (verticalScroll, verticalFooter) = makeFooter(width: 820)
        verticalFooter.hingeProvider = { CGRect(x: 400, y: 0, width: 20, height: 820) }
        reachEnd(verticalScroll, verticalFooter)
        verticalFooter.layoutSlot()
        #expect(abs((loadingView(in: verticalScroll)?.frame.midX ?? 0) - 200) <= 0.5)

        let (horizontalScroll, horizontalFooter) = makeFooter(width: 820)
        horizontalFooter.hingeProvider = { CGRect(x: 0, y: 400, width: 820, height: 20) }
        reachEnd(horizontalScroll, horizontalFooter)
        horizontalFooter.layoutSlot()
        #expect(abs((loadingView(in: horizontalScroll)?.frame.midX ?? 0) - 410) <= 0.5)
    }

    @Test("reaching the end requests one continuation per episode")
    func reachRequestsOnce() {
        let (scroll, footer) = makeFooter()
        var reaches = 0
        footer.onReachEnd = { reaches += 1 }
        reachEnd(scroll, footer)
        footer.noteScroll()
        #expect(reaches == 1)
        footer.update(hasMore: false, isLoading: false, enabled: true)
        footer.reset()
        footer.noteScroll()
        #expect(reaches == 1)

        footer.update(hasMore: true, isLoading: false, enabled: false)
        footer.noteScroll()
        #expect(reaches == 1)
    }

    @Test("the named busy indicator enters and leaves the accessibility tree with the spinner")
    func accessibility() async throws {
        let (scroll, footer) = makeFooter()
        let indicator = try #require(activityIndicator(in: scroll))
        #expect(indicator.accessibilityLabel == "Loading more suggestions")
        #expect(indicator.accessibilityIdentifier == "fst.suggestions.loading-more")
        #expect(indicator.accessibilityTraits.contains(.updatesFrequently))
        #expect(indicator.isAccessibilityElement)
        reachEnd(scroll, footer)
        try #require(await FrameTicker.wait(timeout: 1) {
            let host = loadingView(in: scroll)?.superview
            return host?.isHidden == false && host?.accessibilityElementsHidden == false
        } != nil)
        footer.reset()
        let hiddenHost = try #require(loadingView(in: scroll)?.superview)
        #expect(hiddenHost.isHidden || hiddenHost.accessibilityElementsHidden)
    }

    @Test("the clipped sibling fallback keeps collection subview traversal out of the footer")
    func siblingAccessibility() async throws {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let scroll = UIScrollView(frame: host.bounds)
        host.addSubview(scroll)
        scroll.contentSize = CGSize(width: 390, height: 1_800)
        let footer = UKLoadMoreFooter(
            scrollView: scroll,
            accessibilityLabel: "Loading more suggestions",
            identifier: "fst.suggestions.loading-more"
        )
        footer.update(hasMore: true, isLoading: false, enabled: true)
        reachEnd(scroll, footer)
        let overlay = try #require(host.subviews.first { $0 !== scroll })
        #expect(!overlay.isUserInteractionEnabled && overlay.clipsToBounds)
        #expect(activityIndicator(in: scroll) == nil)
        let indicator = try #require(activityIndicator(in: overlay))
        try #require(await FrameTicker.wait(timeout: 1) {
            loadingView(in: overlay)?.alpha ?? 0 > 0
        } != nil)
        #expect(indicator.accessibilityIdentifier == "fst.suggestions.loading-more")
    }

    @Test("one spinner episode announces loading and loaded without moving focus")
    func announcements() async throws {
        var spoken: [String] = []
        let (scroll, footer) = makeFooter { spoken.append($0) }
        var handOffs = 0
        footer.onHandOff = { _, announces in
            handOffs += 1
            if announces { footer.announce("Loaded 3 more suggestions") }
        }
        reachEnd(scroll, footer)
        try #require(await FrameTicker.wait(timeout: 1) { spoken == ["Loading more suggestions"] } != nil)
        footer.contentReady()
        try #require(await FrameTicker.wait(timeout: 2) {
            handOffs == 1 && spoken == ["Loading more suggestions", "Loaded 3 more suggestions"]
        } != nil)

        footer.reset()
        spoken.removeAll()
        reachEnd(scroll, footer)
        footer.contentReady()
        try #require(await FrameTicker.wait(timeout: 1) { handOffs == 2 } != nil)
        #expect(spoken.isEmpty, "An episode that skips the spinner must not announce")
    }

    @Test("Reduce Motion removes resize animation while preserving the spinner hold")
    func reduceMotion() async throws {
        let key = "fst.accessibility.reduceMotion"
        let old = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        defer { UserDefaults.standard.set(old, forKey: key) }

        let (scroll, footer) = makeFooter()
        reachEnd(scroll, footer)
        #expect(footer.resizeSeconds == 0)
        try #require(await FrameTicker.wait(timeout: 1) {
            loadingView(in: scroll)?.alpha == 1
        } != nil)
        footer.contentReady()
        try await Task.sleep(for: .milliseconds(100))
        #expect(footer.isActive, "the minimum hold is still 400 ms")
        #expect(loadingView(in: scroll)?.layer.animationKeys()?.isEmpty ?? true)
        try #require(await FrameTicker.wait(timeout: 1) { !footer.isActive } != nil)
    }

    @Test("the footer resize matches the accordion choreography")
    func resizeMatchesAccordion() {
        let duration = LoadMoreFooterTransition.Timing.resizeDuration
        let seconds = Double(duration.components.seconds)
            + Double(duration.components.attoseconds) / 1e18
        #expect(abs(seconds - AccordionChoreography.resizeDuration) < 0.000_001)
    }
}
#endif
