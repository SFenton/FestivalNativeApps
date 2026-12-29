#if os(iOS)
@testable import FestivalCore
import FestivalDesign
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit first-run chrome", .serialized)
struct UKFirstRunChromeTests {
    private final class Starts: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        func increment() {
            lock.withLock { count += 1 }
        }
    }

    private static let rail = DeviceLayout(
        pose: .folded,
        orientation: .portrait,
        widthClass: .compact,
        sectionChrome: .verticalBar(.leading),
        contentArrangement: .stack,
        overlayInsets: EdgeInsets(),
        foldFrame: nil
    )

    private func sessionWithoutReads() -> FestivalSession {
        let starts = Starts()
        return FestivalSession(factory: { [starts] in
            starts.increment()
            throw FestivalAPIError.invalidResource
        })
    }

    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    private func identified(_ identifier: String, in view: UIView) throws -> UIView {
        try #require(descendants(in: view).first {
            $0.accessibilityIdentifier == identifier
        })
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

    private func host(
        slides: [FirstRunSlide],
        layout: @escaping () -> DeviceLayout,
        sheet: Bool = false,
        size: CGSize = CGSize(width: 393, height: 700)
    ) -> (UIWindow, UKFirstRunCarouselViewController) {
        let carousel = UKFirstRunCarouselViewController(
            page: .songs, slides: slides, session: sessionWithoutReads(),
            layout: layout
        ) {}
        let root: UIViewController = sheet
            ? UKSheet.make(
                carousel, title: "Songs Guide",
                closeIdentifier: "fst.first-run.close"
            )
            : carousel
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = root
        window.makeKeyAndVisible()
        root.view.frame = window.bounds
        root.view.layoutIfNeeded()
        carousel.view.frame = root is UINavigationController
            ? CGRect(origin: .zero, size: size) : root.view.bounds
        carousel.view.layoutIfNeeded()
        carousel.viewIsAppearing(false)
        return (window, carousel)
    }

    @Test func horizontalLastPageRemovesForwardKeepsDots() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(
            slides: slides, layout: { .standardPhone }
        )
        defer { window.isHidden = true; window.rootViewController = nil }
        carousel.presentationDidFinish(animated: false)
        let dots = try #require(
            identified("fst.first-run.dots", in: carousel.view) as? UKFirstRunDots
        )
        let back = try #require(
            identified("fst.first-run.back", in: carousel.view) as? UIButton
        )
        let next = try #require(
            identified("fst.first-run.next", in: carousel.view) as? UIButton
        )
        let dotsFrame = dots.frame
        let backCenter = back.center
        let backSize = back.bounds.size
        let nextFrame = next.frame
        #expect(back.isHidden && back.alpha == 0 && back.accessibilityElementsHidden)
        #expect(!next.isHidden && next.alpha == 1 && !next.accessibilityElementsHidden)

        next.sendActions(for: .touchUpInside)
        carousel.view.layoutIfNeeded()

        #expect(!back.isHidden && back.alpha == 1 && !back.accessibilityElementsHidden)
        #expect(back.center == backCenter && back.bounds.size == backSize)
        #expect(next.isHidden && next.alpha == 0)
        #expect(next.accessibilityElementsHidden)
        #expect(dots.frame == dotsFrame)
        #expect(next.center == CGPoint(x: nextFrame.midX, y: nextFrame.midY))
        #expect(next.bounds.size == nextFrame.size)
        #expect(descendants(in: carousel.view).allSatisfy {
            $0.accessibilityIdentifier != "fst.first-run.done"
        })

        back.sendActions(for: .touchUpInside)
        carousel.view.layoutIfNeeded()
        #expect(back.isHidden && back.alpha == 0 && back.accessibilityElementsHidden)
        #expect(!next.isHidden && next.alpha == 1)
        #expect(!next.accessibilityElementsHidden)
        #expect(next.frame == nextFrame)
        #expect(dots.frame == dotsFrame)
    }

    @Test func verticalRailInstallsSeparateRightBarItemsUnderClose() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(3))
        let (window, carousel) = host(
            slides: slides, layout: { Self.rail }, sheet: true
        )
        defer { window.isHidden = true; window.rootViewController = nil }
        carousel.presentationDidFinish(animated: false)

        // `rightBarButtonItems` lays out bottom-to-top on the vertical rail, so
        // `[next, close]` puts Close at the top and Next below it (Back omitted on page 0).
        let page0 = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(carousel.navigationItem.trailingItemGroups.isEmpty)
        #expect(page0.map(\.accessibilityIdentifier) == [
            "fst.first-run.next", "fst.first-run.close",
        ])
        if #available(iOS 26.0, *) {
            #expect(page0.allSatisfy { !$0.sharesBackground })
        }

        let forward = try #require(
            identified("fst.first-run.next", in: carousel.view) as? UIButton
        )
        forward.sendActions(for: .touchUpInside)
        carousel.view.layoutIfNeeded()
        let page1 = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(page1.map(\.accessibilityIdentifier) == [
            "fst.first-run.next", "fst.first-run.back", "fst.first-run.close",
        ])
        if #available(iOS 26.0, *) {
            #expect(page1.allSatisfy { !$0.sharesBackground })
        }
    }

    @Test func verticalRailDirectHostHasNoClose() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(
            slides: slides, layout: { Self.rail }
        )
        defer { window.isHidden = true; window.rootViewController = nil }
        carousel.presentationDidFinish(animated: false)

        #expect(carousel.navigationItem.trailingItemGroups.isEmpty)
        #expect((carousel.navigationItem.rightBarButtonItems ?? []).map(\.accessibilityIdentifier) == [
            "fst.first-run.next",
        ])
    }

    @Test func railEdgeTransitionsSwapRightBarItemsWithStableIdentity() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(3))
        let (window, carousel) = host(
            slides: slides, layout: { Self.rail }, sheet: true
        )
        defer { window.isHidden = true; window.rootViewController = nil }
        carousel.presentationDidFinish(animated: false)

        let page0 = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(page0.map(\.accessibilityIdentifier) == [
            "fst.first-run.next", "fst.first-run.close",
        ])
        let nextItem = page0[0]
        let closeItem = page0[1]

        let forward = try #require(
            identified("fst.first-run.next", in: carousel.view) as? UIButton
        )
        forward.sendActions(for: .touchUpInside)
        carousel.view.layoutIfNeeded()

        let page1 = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(page1.map(\.accessibilityIdentifier) == [
            "fst.first-run.next", "fst.first-run.back", "fst.first-run.close",
        ])
        let backItem = page1[1]
        #expect(page1[0] === nextItem && page1[2] === closeItem)

        forward.sendActions(for: .touchUpInside)
        carousel.view.layoutIfNeeded()

        let page2 = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(page2.map(\.accessibilityIdentifier) == [
            "fst.first-run.back", "fst.first-run.close",
        ])
        #expect(page2[0] === backItem && page2[1] === closeItem)

        let back = try #require(
            identified("fst.first-run.back", in: carousel.view) as? UIButton
        )
        back.sendActions(for: .touchUpInside)
        carousel.view.layoutIfNeeded()
        let returned = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(returned.map(\.accessibilityIdentifier) == [
            "fst.first-run.next", "fst.first-run.back", "fst.first-run.close",
        ])
        #expect(returned[0] === nextItem && returned[1] === backItem && returned[2] === closeItem)
    }

    @Test func singleSlideRailContainsOnlyClose() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slide = try #require(FirstRunCatalog.slides(for: .songs).first)
        let (window, carousel) = host(
            slides: [slide], layout: { Self.rail }, sheet: true
        )
        defer { window.isHidden = true; window.rootViewController = nil }
        carousel.presentationDidFinish(animated: false)

        #expect(carousel.navigationItem.trailingItemGroups.isEmpty)
        #expect((carousel.navigationItem.rightBarButtonItems ?? []).map(\.accessibilityIdentifier) == [
            "fst.first-run.close",
        ])
    }

    @Test func axisChangeReinstallsCloseWithoutSharedItemTheft() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        var layout = DeviceLayout.standardPhone
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(
            slides: slides, layout: { layout }, sheet: true
        )
        defer { window.isHidden = true; window.rootViewController = nil }
        carousel.presentationDidFinish(animated: false)
        let close = try #require(carousel.navigationItem.rightBarButtonItem)

        layout = Self.rail
        carousel.view.setNeedsLayout()
        carousel.view.layoutIfNeeded()
        let verticalItems = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(carousel.navigationItem.trailingItemGroups.isEmpty)
        #expect(verticalItems.last === close)
        #expect(verticalItems.map(\.accessibilityIdentifier) == [
            "fst.first-run.next", "fst.first-run.close",
        ])

        layout = .standardPhone
        carousel.view.setNeedsLayout()
        carousel.view.layoutIfNeeded()
        #expect(carousel.navigationItem.trailingItemGroups.isEmpty)
        #expect(carousel.navigationItem.rightBarButtonItems?.count == 1)
        #expect(carousel.navigationItem.rightBarButtonItem === close)
    }

    @Test func hiddenForwardLeavesHorizontalReadingOrder() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(
            slides: slides, layout: { .standardPhone }
        )
        defer { window.isHidden = true; window.rootViewController = nil }
        carousel.presentationDidFinish(animated: false)
        let body = try identified("fst.first-run.body", in: carousel.view)
        let firstElements = body.accessibilityElements as? [UIView]
        #expect(firstElements?.count == 3)
        #expect(firstElements?[0] === carousel.mounted[0])
        #expect(firstElements?.dropFirst().map(\.accessibilityIdentifier) == [
            "fst.first-run.dots", "fst.first-run.next",
        ])

        let next = try #require(
            identified("fst.first-run.next", in: carousel.view) as? UIButton
        )
        next.sendActions(for: .touchUpInside)

        let elements = body.accessibilityElements as? [UIView]
        #expect(elements?.count == 3)
        #expect(elements?[0] === carousel.mounted[1])
        #expect(elements?.dropFirst().map(\.accessibilityIdentifier) == [
            "fst.first-run.back", "fst.first-run.dots",
        ])
        #expect(next.accessibilityElementsHidden)
    }

    @Test func unfoldedDuoLandscapeKeepsCloseAloneInHorizontalTopBar() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let unfoldedLandscape = DeviceLayout(
            pose: .unfolded,
            orientation: .landscape,
            widthClass: .regular,
            sectionChrome: .verticalBar(.leading),
            contentArrangement: .listDetail,
            overlayInsets: EdgeInsets(),
            foldFrame: nil
        )
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(3))
        let (window, carousel) = host(
            slides: slides, layout: { unfoldedLandscape }, sheet: true,
            size: CGSize(width: 720, height: 640)
        )
        defer { window.isHidden = true; window.rootViewController = nil }
        carousel.presentationDidFinish(animated: false)

        #expect(carousel.navigationItem.trailingItemGroups.isEmpty)
        #expect(carousel.navigationItem.rightBarButtonItem?.accessibilityIdentifier == "fst.first-run.close")
        let back = try #require(
            identified("fst.first-run.back", in: carousel.view) as? UIButton
        )
        let next = try #require(
            identified("fst.first-run.next", in: carousel.view) as? UIButton
        )
        #expect(back.isHidden && !next.isHidden)
        next.sendActions(for: .touchUpInside)
        carousel.view.layoutIfNeeded()
        #expect(!back.isHidden && !next.isHidden)
    }

    @Test("Horizontal footer chevrons animate immediately on page change without dimming early")
    func horizontalFooterChevronsAnimateImmediatelyOnPageChange() async throws {
        let restore = setReduceMotion(false)
        defer { restore() }
        guard !UKAccessibility.reduceMotion && !DebugAnimationOverride.stillBackground else { return }
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let carousel = UKFirstRunCarouselViewController(
            page: .songs, slides: slides, session: sessionWithoutReads(),
            layout: { .standardPhone }
        ) {}
        let sheet = UKSheet.make(
            carousel, title: "Songs Guide", closeIdentifier: "fst.first-run.close"
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 700)
        window.rootViewController = sheet
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        sheet.view.layoutIfNeeded()
        carousel.view.layoutIfNeeded()
        carousel.viewIsAppearing(false)
        carousel.presentationDidFinish(animated: false)

        let back = try #require(identified("fst.first-run.back", in: carousel.view) as? UIButton)
        let next = try #require(identified("fst.first-run.next", in: carousel.view) as? UIButton)
        #expect(back.isHidden && !next.isHidden)

        // Programmatic Next triggers both show (Back) and hide (Next) animations immediately.
        next.sendActions(for: .touchUpInside)
        #expect(!back.isHidden)
        #expect(back.isEnabled && back.isUserInteractionEnabled)
        #expect(next.isEnabled && !next.isUserInteractionEnabled)
        let backKeys = Set(back.layer.animationKeys() ?? [])
        let nextKeys = Set(next.layer.animationKeys() ?? [])
        #expect(backKeys.contains("opacity") && backKeys.contains("transform"))
        #expect(nextKeys.contains("opacity") && nextKeys.contains("transform"))

        try await Task.sleep(for: .milliseconds(550))
        #expect(!back.isHidden && back.alpha == 1 && back.transform == .identity)
        #expect(next.isHidden && !next.isEnabled && !next.isUserInteractionEnabled)
    }

    @Test("Folded Duo rail chevrons animate via setRightBarButtonItems with stable item identity")
    func verticalRailChevronsAnimateRightBarItemTransitions() async throws {
        let restore = setReduceMotion(false)
        defer { restore() }
        guard !UKAccessibility.reduceMotion && !DebugAnimationOverride.stillBackground else { return }
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let keyRoot = try #require(scene.keyWindow?.rootViewController)
        let presenter = keyRoot.presentedViewController ?? keyRoot
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(3))
        let carousel = UKFirstRunCarouselViewController(
            page: .songs, slides: slides, session: sessionWithoutReads(),
            layout: { Self.rail }
        ) {}
        let sheet = UKSheet.make(
            carousel, title: "Songs Guide", closeIdentifier: "fst.first-run.close",
            size: .large, sizing: .automatic, regularWidth: false
        )
        await withCheckedContinuation { continuation in
            presenter.present(sheet, animated: false) { continuation.resume() }
        }
        defer { sheet.dismiss(animated: false) }
        carousel.presentationDidFinish(animated: false)
        try await Task.sleep(for: .milliseconds(100))

        let page0 = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(page0.map(\.accessibilityIdentifier) == [
            "fst.first-run.next", "fst.first-run.close",
        ])
        let nextItem = page0[0]
        let closeItem = page0[1]

        func hasChromeAnimation(in layer: CALayer, excluding excluded: CALayer) -> Bool {
            if layer === excluded { return false }
            if let keys = layer.animationKeys(), !keys.isEmpty { return true }
            return (layer.sublayers ?? []).contains {
                hasChromeAnimation(in: $0, excluding: excluded)
            }
        }

        let hostLayer = try #require(sheet.view.window?.layer)
        // Page 0 -> 1: Back joins rightBarButtonItems between Next and Close with bar animation.
        nextItem.primaryAction?.performWithSender(nextItem, target: nil)
        let page1 = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(page1.map(\.accessibilityIdentifier) == [
            "fst.first-run.next", "fst.first-run.back", "fst.first-run.close",
        ])
        #expect(page1[0] === nextItem && page1[2] === closeItem)
        let backItem = page1[1]
        #expect(hasChromeAnimation(in: hostLayer, excluding: carousel.view.layer))

        // Wait for settle, then page 1 -> 2: Next leaves rightBarButtonItems with bar animation.
        try await Task.sleep(for: .milliseconds(500))
        nextItem.primaryAction?.performWithSender(nextItem, target: nil)
        let page2 = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(page2.map(\.accessibilityIdentifier) == [
            "fst.first-run.back", "fst.first-run.close",
        ])
        #expect(page2[0] === backItem && page2[1] === closeItem)
        #expect(hasChromeAnimation(in: hostLayer, excluding: carousel.view.layer))
    }
}
#endif
