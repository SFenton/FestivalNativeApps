#if os(iOS)
@testable import FestivalCore
import FestivalDesign
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit first-run shell", .serialized)
struct UKFirstRunShellTests {
    private final class Starts: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        var value: Int { lock.withLock { count } }

        func increment() {
            lock.withLock { count += 1 }
        }
    }

    private func sessionWithoutReads(_ starts: Starts) -> FestivalSession {
        FestivalSession(factory: { [starts] in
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
        layout: (() -> DeviceLayout)? = nil,
        size: CGSize = CGSize(width: 393, height: 700)
    ) -> (UIWindow, UKFirstRunCarouselViewController) {
        let carousel = UKFirstRunCarouselViewController(
            page: .songs, slides: slides, session: sessionWithoutReads(Starts()),
            layout: layout
        ) {}
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = carousel
        window.makeKeyAndVisible()
        carousel.view.frame = window.bounds
        carousel.view.layoutIfNeeded()
        return (window, carousel)
    }

    @Test("Whole slide waits behind the curtain and reveals in one 0.2 second fade")
    func curtainAndImmediateReveal() throws {
        let restore = setReduceMotion(false)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(slides: slides)
        defer { window.isHidden = true }
        let slide = try #require(
            descendants(in: carousel.view).compactMap {
                $0 as? UKFirstRunSlideView
            }.first
        )
        #expect(slide.alpha == 0 && !slide.isActiveSlide)

        carousel.presentationDidFinish(animated: true)

        let fade = try #require(
            slide.layer.animation(
                forKey: UKFirstRunSlideView.entranceFadeKey
            ) as? CABasicAnimation
        )
        #expect(fade.duration == 0.2)
        #expect(slide.alpha == 1 && slide.isActiveSlide)
    }

    @Test("Footer geometry and position dots do not move when Forward disappears")
    func footerIsInvariantAcrossAdvance() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(slides: slides)
        defer { window.isHidden = true }
        carousel.presentationDidFinish(animated: false)

        let plan = try #require(carousel.appliedPlan)
        let previous = try #require(
            identified("fst.first-run.back", in: carousel.view) as? UIButton
        )
        let next = try #require(
            identified("fst.first-run.next", in: carousel.view) as? UIButton
        )
        let dots = try #require(
            identified("fst.first-run.dots", in: carousel.view) as? UKFirstRunDots
        )
        let previousCenter = previous.center
        let previousSize = previous.bounds.size
        let nextFrame = next.frame
        let dotsFrame = dots.frame
        #expect(previous.isHidden && previous.alpha == 0 && !previous.isEnabled)
        #expect(nextFrame.width == 44 && nextFrame.height == 44)
        #expect(plan.footer.height == 60)

        next.sendActions(for: .touchUpInside)
        carousel.view.layoutIfNeeded()

        #expect(carousel.appliedPlan == plan)
        #expect(!previous.isHidden && previous.alpha == 1 && previous.isEnabled)
        #expect(next.isHidden && next.alpha == 0)
        #expect(descendants(in: carousel.view).allSatisfy {
            $0.accessibilityIdentifier != "fst.first-run.done"
        })
        #expect(previous.center == previousCenter && previous.bounds.size == previousSize)
        #expect(next.center == CGPoint(x: nextFrame.midX, y: nextFrame.midY))
        #expect(next.bounds.size == nextFrame.size)
        #expect(dots.frame == dotsFrame)
    }

    @Test("Duo rail mutates stable items in place across advance")
    func duoRailItemIdentityIsStable() throws {
        let restore = setReduceMotion(true)
        defer { restore() }
        let rail = DeviceLayout(
            pose: .folded,
            orientation: .portrait,
            widthClass: .compact,
            sectionChrome: .verticalBar(.leading),
            contentArrangement: .stack,
            overlayInsets: EdgeInsets(),
            foldFrame: nil
        )
        let slides = Array(FirstRunCatalog.slides(for: .songs).prefix(2))
        let (window, carousel) = host(
            slides: slides, layout: { rail }
        )
        defer { window.isHidden = true }
        carousel.presentationDidFinish(animated: false)

        #expect(carousel.navigationItem.trailingItemGroups.isEmpty)
        let page0 = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(page0.count == 1)
        let next = page0[0]
        #expect(next.isEnabled && next.accessibilityIdentifier == "fst.first-run.next")

        let forward = try #require(
            identified("fst.first-run.next", in: carousel.view) as? UIButton
        )
        forward.sendActions(for: .touchUpInside)
        carousel.view.layoutIfNeeded()

        let page1 = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(page1.count == 1)
        let previous = page1[0]
        #expect(previous.isEnabled && previous.accessibilityIdentifier == "fst.first-run.back")
        #expect(!next.isEnabled)

        let back = try #require(
            identified("fst.first-run.back", in: carousel.view) as? UIButton
        )
        back.sendActions(for: .touchUpInside)
        carousel.view.layoutIfNeeded()
        let returned = carousel.navigationItem.rightBarButtonItems ?? []
        #expect(returned.count == 1 && returned[0] === next)
        #expect(!previous.isEnabled && next.isEnabled)
        #expect(
            try identified("fst.first-run.back", in: carousel.view).isHidden
        )
    }

    @Test("Bar specimens render circular icon showcases without a toolbar")
    func barSpecimensUseProductionItems() throws {
        let specimen = try #require(
            UKFirstRunBarSpecimen(
                slideID: "statistics-switch-profile", layout: { .standardPhone }
            )
        )
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 360, height: 240))
        host.addSubview(specimen)
        specimen.frame = host.bounds
        specimen.firstRunDemoAvailableSizeDidChange(
            FirstRunStage(size: CGSize(width: 360, height: 240), isSplit: false, reduceMotion: false)
        )
        specimen.layoutIfNeeded()
        #expect(descendants(in: specimen).compactMap { $0 as? UIToolbar }.isEmpty)
        let circle = try identified("fst.first-run.demo.statistics-switch-profile.circle", in: specimen)
        #expect(abs(circle.bounds.width - 68) < 0.5)
        #expect(abs(circle.bounds.height - 68) < 0.5)
        let icon = try #require(descendants(in: circle).compactMap { $0 as? UIImageView }.first)
        #expect(icon.accessibilityIdentifier == "arrow.left.arrow.right")

        specimen.firstRunDemoAvailableSizeDidChange(
            FirstRunStage(size: CGSize(width: 360, height: 180), isSplit: false, reduceMotion: false)
        )
        specimen.layoutIfNeeded()
        #expect(abs(circle.bounds.width - 56) < 0.5)
        #expect(abs(circle.bounds.height - 56) < 0.5)

        let shopSpecimen = try #require(
            UKFirstRunBarSpecimen(
                slideID: "songinfo-new-in-shop", layout: { .standardPhone }
            )
        )
        host.addSubview(shopSpecimen)
        shopSpecimen.frame = host.bounds
        shopSpecimen.layoutIfNeeded()
        let glyph = try #require(
            descendants(in: shopSpecimen).compactMap { $0 as? UKShopBreathingGlyphView }.first
        )
        #expect(glyph.allowsMotion)
        shopSpecimen.firstRunDemoSetActive(false, animated: false)
        #expect(glyph.allowsMotion)
        shopSpecimen.firstRunDemoSetActive(true, animated: false)
        #expect(glyph.allowsMotion)
    }

    @Test("AX5 reflow stage scrolls internally without changing the fixed plan")
    func ax5StageScrollsInternally() throws {
        let slideDefinition = try #require(
            FirstRunCatalog.slides(for: .songInfo).first {
                $0.id == "songinfo-bar-select"
            }
        )
        let slide = UKFirstRunSlideView(
            page: .songInfo, slide: slideDefinition,
            session: sessionWithoutReads(Starts()), scoreHistoryEntries: [],
            preview: nil, layout: { .standardPhone }
        )
        slide.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        let host = UIView(frame: CGRect(
            x: 0, y: 0, width: 393, height: 600
        ))
        host.addSubview(slide)
        slide.apply(.init(
            arrangement: .stacked,
            footerArrangement: .inline,
            scrollMode: .none,
            stage: .init(x: 16, y: 8, width: 361, height: 180),
            narration: .init(x: 16, y: 196, width: 361, height: 300),
            footer: .init(x: 16, y: 540, width: 361, height: 60),
            leadingMargin: 16,
            trailingMargin: 16
        ))
        host.layoutIfNeeded()

        let stage = try #require(
            identified("fst.first-run.stage", in: slide) as? UKFirstRunDemoSlot
        )
        let scroll = try #require(stage.subviews.first as? UKScrollView)
        #expect(stage.metrics.fit == .reflow)
        #expect((stage.bodyHeight(width: stage.bounds.width) ?? 0) > 180)
        #expect(scroll.isScrollEnabled)
        #expect(scroll.contentSize.height > stage.bounds.height)
        #expect(FirstRunDemoMetricsTable.minimumDemoHeight == 180)
    }
}
#endif
