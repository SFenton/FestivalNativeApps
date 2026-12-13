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
        defer { window.isHidden = true }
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

    @Test func verticalRailInstallsSeparateGroupsUnderClose() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(3))
        let (window, carousel) = host(
            slides: slides, layout: { Self.rail }, sheet: true
        )
        defer { window.isHidden = true }
        carousel.presentationDidFinish(animated: false)

        let groups = carousel.navigationItem.trailingItemGroups
        #expect(groups.map { $0.barButtonItems.first?.accessibilityIdentifier } == [
            "fst.first-run.close", "fst.first-run.back", "fst.first-run.next",
        ])
        #expect(groups.allSatisfy { $0.barButtonItems.count == 1 })
        #expect((carousel.navigationItem.rightBarButtonItems ?? []).isEmpty)
        if #available(iOS 26.0, *) {
            #expect(groups.flatMap(\.barButtonItems).allSatisfy {
                !$0.sharesBackground
            })
        }
    }

    @Test func verticalRailDirectHostHasNoClose() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(
            slides: slides, layout: { Self.rail }
        )
        defer { window.isHidden = true }
        carousel.presentationDidFinish(animated: false)

        #expect(carousel.navigationItem.trailingItemGroups.map {
            $0.barButtonItems.first?.accessibilityIdentifier
        } == ["fst.first-run.back", "fst.first-run.next"])
    }

    @Test func railLastPageHidesNextItemAtRungA() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(
            slides: slides, layout: { Self.rail }, sheet: true
        )
        defer { window.isHidden = true }
        carousel.presentationDidFinish(animated: false)

        let original = carousel.navigationItem.trailingItemGroups
        let backGroup = original[1]
        let backItem = try #require(backGroup.barButtonItems.first)
        let nextGroup = try #require(original.last)
        let nextItem = try #require(nextGroup.barButtonItems.first)
        #expect(backItem.isHidden && !backGroup.isHidden)
        #expect(!nextItem.isHidden)

        let forward = try #require(
            identified("fst.first-run.next", in: carousel.view) as? UIButton
        )
        forward.sendActions(for: .touchUpInside)
        carousel.view.layoutIfNeeded()

        #expect(!backItem.isHidden)
        #expect(nextItem.isHidden)
        #expect(!nextGroup.isHidden)
        #expect(carousel.navigationItem.trailingItemGroups[1] === backGroup)
        #expect(carousel.navigationItem.trailingItemGroups[2] === nextGroup)

        let back = try #require(
            identified("fst.first-run.back", in: carousel.view) as? UIButton
        )
        back.sendActions(for: .touchUpInside)
        carousel.view.layoutIfNeeded()
        #expect(backItem.isHidden)
        #expect(!nextItem.isHidden)
    }

    @Test func singleSlideRailContainsOnlyClose() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slide = try #require(FirstRunCatalog.slides(for: .songs).first)
        let (window, carousel) = host(
            slides: [slide], layout: { Self.rail }, sheet: true
        )
        defer { window.isHidden = true }
        carousel.presentationDidFinish(animated: false)

        #expect(carousel.navigationItem.trailingItemGroups.map {
            $0.barButtonItems.first?.accessibilityIdentifier
        } == ["fst.first-run.close"])
    }

    @Test func axisChangeReinstallsCloseWithoutSharedItemTheft() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        var layout = DeviceLayout.standardPhone
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(
            slides: slides, layout: { layout }, sheet: true
        )
        defer { window.isHidden = true }
        carousel.presentationDidFinish(animated: false)
        let close = try #require(carousel.navigationItem.rightBarButtonItem)

        layout = Self.rail
        carousel.view.setNeedsLayout()
        carousel.view.layoutIfNeeded()
        let verticalClose = try #require(
            carousel.navigationItem.trailingItemGroups.first?.barButtonItems.first
        )
        #expect(verticalClose === close)
        #expect((carousel.navigationItem.rightBarButtonItems ?? []).isEmpty)

        layout = .standardPhone
        carousel.view.setNeedsLayout()
        carousel.view.layoutIfNeeded()
        #expect(carousel.navigationItem.trailingItemGroups.isEmpty)
        #expect(carousel.navigationItem.rightBarButtonItem === close)
    }

    @Test func hiddenForwardLeavesHorizontalReadingOrder() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(
            slides: slides, layout: { .standardPhone }
        )
        defer { window.isHidden = true }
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
        defer { window.isHidden = true }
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
}
#endif
