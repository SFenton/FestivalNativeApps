#if os(iOS)
@testable import FestivalCore
import Foundation
import Testing
import UIKit
@testable import FestivalUI

/// Test-only alias for the still-shared iOS policy suite outside this lane.
@available(*, deprecated, message: "Use FirstRunPagerState")
typealias FirstRunCarouselState = FirstRunPagerState

extension FirstRunPagerState {
    /// Runs the former fade-era request spelling in the shared iOS policy test.
    @discardableResult
    mutating func request(_ target: Int) -> Bool { requestPage(target) }

    /// Runs the former fade-era commit spelling in the shared iOS policy test.
    @discardableResult
    mutating func commitFade() -> Int? {
        guard case let .settling(target) = phase else { return nil }
        return settle(at: target)
    }

    /// Runs the former fade-era cancellation spelling in the shared iOS policy test.
    @discardableResult
    mutating func cancelFade() -> Bool {
        guard case .settling = phase else { return false }
        _ = settle(at: index)
        return true
    }
}

extension FirstRunMotion {
    /// Test-only value used by the out-of-lane legacy constant assertion.
    static let swipeThreshold: Double = 50
}

@MainActor
@Suite("UIKit first-run pager", .serialized)
struct UKFirstRunPagerTests {
    private final class Starts: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        var value: Int { lock.withLock { count } }

        func increment() {
            lock.withLock { count += 1 }
        }
    }

    private final class ClaimingDemo: UIView, UKFirstRunDemoHosting {
        var lastClaimedPoint: CGPoint?

        static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
            FirstRunDemoMetrics(interactive: true)
        }

        var firstRunDemoMetrics: FirstRunDemoMetrics {
            FirstRunDemoMetrics(interactive: true)
        }

        func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {}

        func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool {
            lastClaimedPoint = point
            return true
        }
    }

    private func sessionWithoutReads() -> FestivalSession {
        let starts = Starts()
        return FestivalSession(factory: { [starts] in
            starts.increment()
            throw FestivalAPIError.invalidResource
        })
    }

    private func host(
        slides: [FirstRunSlide], size: CGSize = CGSize(width: 393, height: 700),
        layout: DeviceLayout = .standardPhone, rtl: Bool = false
    ) -> (UIWindow, UKFirstRunCarouselViewController) {
        let carousel = UKFirstRunCarouselViewController(
            page: .songs, slides: slides, session: sessionWithoutReads(),
            layout: { layout }
        ) {}
        carousel.view.semanticContentAttribute = rtl
            ? .forceRightToLeft : .forceLeftToRight
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = carousel
        window.makeKeyAndVisible()
        carousel.view.frame = window.bounds
        carousel.view.layoutIfNeeded()
        return (window, carousel)
    }

    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    private func identified(_ identifier: String, in view: UIView) -> UIView? {
        descendants(in: view).first {
            $0.accessibilityIdentifier == identifier
        }
    }

    private func setReduceMotion(_ enabled: Bool) -> () -> Void {
        let defaults = UserDefaults.standard
        let key = "fst.accessibility.reduceMotion"
        let saved = defaults.object(forKey: key)
        defaults.set(enabled, forKey: key)
        return {
            if let saved {
                defaults.set(saved, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
    }

    @Test func pagerFollowsOffsetAndSettlesOnRelease() async throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(4))
        let (window, carousel) = host(slides: slides)
        defer { window.isHidden = true }
        carousel.presentationDidFinish(animated: false)
        await Task.yield()

        let pager = carousel.pager
        let dots = try #require(
            identified("fst.first-run.dots", in: carousel.view) as? UKFirstRunDots
        )
        carousel.scrollViewWillBeginDragging(pager)
        pager.programmaticTarget = CGPoint(x: pager.bounds.width, y: 0)
        pager.setContentOffset(
            CGPoint(x: pager.bounds.width * 0.6, y: 0), animated: false
        )
        carousel.scrollViewDidScroll(pager)
        #expect(dots.index == 1)
        pager.programmaticTarget = nil
        carousel.scrollViewDidEndDecelerating(pager)

        #expect(carousel.state.index == 1)
        #expect(carousel.mounted[0]?.isActiveSlide == false)
        #expect(carousel.mounted[1]?.isActiveSlide == true)
        #expect(carousel.viewedSlides.count == 2)
    }

    @Test func deactivatedNeighbourAndNewMountStayDrawn() async throws {
        let restore = setReduceMotion(false)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(3))
        let (window, carousel) = host(slides: slides)
        defer { window.isHidden = true }

        let initial = try #require(carousel.mounted[0])
        #expect(initial.alpha == 0)
        carousel.presentationDidFinish(animated: false)
        for _ in 0..<5 where carousel.mounted[1] == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let neighbour = try #require(carousel.mounted[1])
        #expect(neighbour.alpha == 1)

        let next = try #require(
            identified("fst.first-run.next", in: carousel.view) as? UIButton
        )
        next.sendActions(for: .touchUpInside)
        try await Task.sleep(for: .milliseconds(400))
        if carousel.state.phase == .settling(target: 1) {
            carousel.scrollViewDidEndScrollingAnimation(carousel.pager)
        }

        #expect(carousel.state.index == 1)
        #expect(initial.alpha == 1)
        #expect(initial.accessibilityElementsHidden)
        #expect(!initial.allowsInteraction)
    }

    @Test func cancelledSwipeKeepsPageAndControls() {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(slides: slides)
        defer { window.isHidden = true }
        carousel.presentationDidFinish(animated: false)

        carousel.scrollViewWillBeginDragging(carousel.pager)
        carousel.pager.setContentOffset(
            CGPoint(x: carousel.pager.bounds.width * 0.2, y: 0), animated: false
        )
        carousel.scrollViewDidEndDecelerating(carousel.pager)

        #expect(carousel.state.index == 0)
        #expect(carousel.mounted[0]?.isActiveSlide == true)
        #expect(carousel.viewedSlides.count == 1)
    }

    @Test func switchesAndTheirDescendantsKeepTheirDrag() {
        let pager = UKFirstRunPagerScrollView()
        let toggle = UISwitch()
        let internalView = UIView()
        toggle.addSubview(internalView)
        let button = UIButton()

        #expect(!pager.touchesShouldCancel(in: toggle))
        #expect(!pager.touchesShouldCancel(in: internalView))
        #expect(pager.touchesShouldCancel(in: button))
    }

    @Test func demoPanClaimUsesDemoLocalPoint() {
        let demo = ClaimingDemo()
        let slot = UKFirstRunDemoSlot(demo: demo)
        let slide = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        slide.addSubview(slot)
        slot.frame = CGRect(x: 40, y: 60, width: 200, height: 100)
        slot.apply(.init(
            size: slot.bounds.size, isSplit: false, reduceMotion: false
        ))

        let claimed = UKFirstRunSlideView.interactiveDemoClaimsPan(
            at: CGPoint(x: 130, y: 100), from: slide, demoSlot: slot
        )
        #expect(claimed)
        #expect(demo.lastClaimedPoint == CGPoint(x: 90, y: 40))
        #expect(!UKFirstRunSlideView.interactiveDemoClaimsPan(
            at: CGPoint(x: 20, y: 100), from: slide, demoSlot: slot
        ))
    }

    @Test func accessibilityScrollStopsAtBoundaries() {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(slides: slides)
        defer { window.isHidden = true }
        carousel.presentationDidFinish(animated: false)

        #expect(!carousel.accessibilityPage(.previous))
        #expect(carousel.accessibilityPage(.next))
        #expect(carousel.state.index == 1)
        #expect(!carousel.accessibilityPage(.next))
    }

    @Test func rtlMirrorsPageHostsAndDirectionalPaging() {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(slides: slides, rtl: true)
        defer { window.isHidden = true }
        carousel.presentationDidFinish(animated: false)

        let pages = descendants(in: carousel.view)
            .filter { ($0.accessibilityIdentifier ?? "").hasPrefix("fst.first-run.page.") }
        let page0 = pages.first { $0.accessibilityIdentifier == "fst.first-run.page.0" }
        let page1 = pages.first { $0.accessibilityIdentifier == "fst.first-run.page.1" }
        #expect((page0?.frame.minX ?? 0) > (page1?.frame.minX ?? 0))
        #expect(!carousel.accessibilityPage(.left))
        #expect(carousel.accessibilityPage(.right))
        #expect(carousel.state.index == 1)
    }

    @Test func singleSlideGuideHasNoPaging() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slide = try #require(FirstRunCatalog.slides(for: .songs).first)
        let (window, carousel) = host(slides: [slide])
        defer { window.isHidden = true }
        carousel.presentationDidFinish(animated: false)

        let back = identified("fst.first-run.back", in: carousel.view)
        let next = identified("fst.first-run.next", in: carousel.view)
        let dots = identified("fst.first-run.dots", in: carousel.view)
        #expect(!carousel.pager.isScrollEnabled)
        #expect(back?.isHidden == true)
        #expect(next?.isHidden == true)
        #expect(dots?.isHidden == true)
        #expect(carousel.navigationItem.trailingItemGroups.isEmpty)
    }
}
#endif
