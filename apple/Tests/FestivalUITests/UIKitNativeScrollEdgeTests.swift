#if os(iOS)
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("Native UIKit scroll edges")
struct UIKitNativeScrollEdgeTests {
    @Test("An edgeless pane shares a single scroller preference and releases it on replacement")
    func edgelessViewportOwnership() throws {
        guard #available(iOS 26.0, *) else { return }
        let list = UIScrollView(), pane = UIView()
        weak var bound: AnyObject?
        try autoreleasepool {
            UKNativeDragRate.bind(list, to: pane)
            bound = UKNativeDragRate.boundOwner(on: pane)
            try #require(bound != nil)
            let edge = try #require(UKScrollEdge(scrollView: list))
            withExtendedLifetime(edge) {
                #expect(edge.debugPassiveDragRateOwner == bound.map(ObjectIdentifier.init))
                UKNativeDragRate.bind(nil, to: pane)
                #expect(UKNativeDragRate.boundOwner(on: pane) == nil)
                #expect(bound != nil)
            }
        }
        #expect(bound == nil)
    }

    @Test("Top and bottom owners share one passive native-drag preference")
    func passivePreferenceIsDeduplicated() throws {
        guard #available(iOS 26.0, *) else { return }
        let list = UIScrollView()
        let top = try #require(UKScrollEdge(scrollView: list))
        let bottom = try #require(UKScrollEdge(scrollView: list, bottomOverlays: UIView()))
        withExtendedLifetime((top, bottom)) {
            #expect(top.debugPassiveDragRateOwner != nil)
            #expect(top.debugPassiveDragRateOwner == bottom.debugPassiveDragRateOwner)
        }
    }

    @Test("A native edge hides and restores without changing its style")
    func hiddenEdgeTracksItsState() throws {
        guard #available(iOS 26.0, *) else { return }
        let list = UIScrollView()
        let edge = try #require(UKScrollEdge(scrollView: list))
        list.traitOverrides.accessibilityContrast = .high
        list.updateTraitsIfNeeded()

        edge.setHidden(true)
        #expect(edge.debugIsHidden)
        #expect(list.topEdgeEffect.isHidden)
        #expect(list.topEdgeEffect.style == .hard)

        edge.setHidden(false)
        #expect(!edge.debugIsHidden)
        #expect(!list.topEdgeEffect.isHidden)
        #expect(list.topEdgeEffect.style == .hard)
    }

    @Test("A top overlay styles and shares the navigation edge and releases its interaction")
    func topOverlayBinding() throws {
        guard #available(iOS 26.0, *) else { return }
        let list = UIScrollView(), overlay = UIView()
        let navigationEdge = try #require(UKScrollEdge(scrollView: list))
        var topEdge = UKScrollEdge(scrollView: list, topOverlays: overlay)
        try #require(topEdge != nil)
        let interaction = try #require(overlay.interactions
            .compactMap { $0 as? UIScrollEdgeElementContainerInteraction }.first)
        #expect(interaction.edge == .top)
        #expect(interaction.scrollView === list)
        #expect(navigationEdge.debugPassiveDragRateOwner != nil)
        #expect(topEdge?.debugPassiveDragRateOwner == navigationEdge.debugPassiveDragRateOwner)
        list.traitOverrides.accessibilityContrast = .normal
        list.updateTraitsIfNeeded()
        #expect(list.topEdgeEffect.style == .soft)
        list.traitOverrides.accessibilityContrast = .high
        list.updateTraitsIfNeeded()
        #expect(list.topEdgeEffect.style == .hard)
        topEdge = nil
        #expect(!overlay.interactions.contains { $0 === interaction })
        withExtendedLifetime(navigationEdge) {}
    }

    @Test("ProMotion drag preference is adaptive and targets the display maximum")
    func passivePreferenceRangeIsAdaptive() throws {
        let context = passiveContext()
        guard let range = UKPassiveNativeDragRatePolicy.preferredRange(context) else {
            Issue.record("Expected the eligible physical gesture to request a range.")
            return
        }
        let preferred = try #require(range.preferred)
        #expect(range.minimum == 60)
        #expect(range.minimum < preferred)
        #expect(preferred == 120)
        #expect(range.maximum == 120)
    }

    @Test("A decelerating release keeps the same preferred range while active")
    func passivePreferenceReleaseGrace() throws {
        let contactRange = try #require(
            UKPassiveNativeDragRatePolicy.preferredRange(passiveContext())
        )
        let releaseRange = try #require(
            UKPassiveNativeDragRatePolicy.preferredReleaseRange(
                passiveContext(gestureState: .ended, tracking: false),
                active: true
            )
        )

        #expect(releaseRange.minimum == contactRange.minimum)
        #expect(releaseRange.preferred == contactRange.preferred)
        #expect(releaseRange.maximum == contactRange.maximum)
        #expect(UKPassiveNativeDragRatePolicy.preferredReleaseRange(
            passiveContext(gestureState: .ended, tracking: false),
            active: false
        ) == nil)
    }

    @Test("Lifecycle and power policy changes block the release preference")
    func passivePreferenceReleaseGuards() {
        for context in [
            passiveContext(
                physicalDevice: false,
                gestureState: .ended,
                tracking: false
            ),
            passiveContext(
                maximumFramesPerSecond: 60,
                gestureState: .ended,
                tracking: false
            ),
            passiveContext(gestureState: .ended, tracking: false, attached: false),
            passiveContext(gestureState: .ended, tracking: false, visible: false),
            passiveContext(gestureState: .ended, tracking: false, sceneActive: false),
            passiveContext(gestureState: .ended, tracking: false, lowPower: true),
            passiveContext(
                gestureState: .ended,
                tracking: false,
                thermalState: .serious
            ),
            passiveContext(gestureState: .ended, tracking: false, reduceMotion: true),
        ] {
            let eligible = UKPassiveNativeDragRatePolicy.releaseEligible(context)
            #expect(!eligible)
            #expect(UKPassiveNativeDragRatePolicy.preferredReleaseRange(
                context,
                active: eligible
            ) == nil)
        }
    }

    @Test("Power, thermal, motion and lifecycle constraints block the passive preference")
    func passivePreferenceGuards() {
        #expect(passivePreferenceBlocked {
            passiveContext(physicalDevice: false)
        })
        #expect(passivePreferenceBlocked {
            passiveContext(maximumFramesPerSecond: 60)
        })
        #expect(passivePreferenceBlocked {
            passiveContext(tracking: false)
        })
        #expect(passivePreferenceBlocked {
            passiveContext(gestureState: .ended)
        })
        #expect(passivePreferenceBlocked {
            passiveContext(attached: false)
        })
        #expect(passivePreferenceBlocked {
            passiveContext(visible: false)
        })
        #expect(passivePreferenceBlocked {
            passiveContext(sceneActive: false)
        })
        #expect(passivePreferenceBlocked {
            passiveContext(lowPower: true)
        })
        #expect(passivePreferenceBlocked {
            passiveContext(thermalState: .serious)
        })
        #expect(passivePreferenceBlocked {
            passiveContext(reduceMotion: true)
        })
    }

    @Test("The Rankings pager owns the system edge, not a mask on the list")
    func pagerOwnsNativeBottomEdge() throws {
        guard #available(iOS 26.0, *) else { return }
        let board = UKBoardView(
            gateKey: "rankings", isLoading: false, spinnerLabel: "Loading rankings",
            spinnerIdentifier: nil, retainsFrame: false, shell: nil
        )
        let viewport = try #require(board.collectionView.superview)
        #expect(viewport.layer.mask == nil)
        let interactions = board.chrome.interactions.compactMap { $0 as? UIScrollEdgeElementContainerInteraction }
        let native = try #require(interactions.first)
        #expect(interactions.count == 1)
        #expect(native.edge == .bottom)
        #expect(native.scrollView === board.collectionView)
    }

    @Test("Increased contrast selects the hard edge without a mask or an extra accessibility element")
    func contrastStylesNativeEdges() throws {
        guard #available(iOS 26.0, *) else { return }
        let list = UIScrollView()
        let bar = UIView()
        let button = UIButton(type: .system)
        bar.addSubview(button)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let page = UIViewController()
        window.rootViewController = page
        page.view.addSubview(list)
        page.view.addSubview(bar)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let top = try #require(UKScrollEdge(scrollView: list))
        let bottom = try #require(UKScrollEdge(scrollView: list, bottomOverlays: bar))
        list.traitOverrides.accessibilityContrast = .high
        list.updateTraitsIfNeeded()
        try #require(list.traitCollection.accessibilityContrast == .high)
        withExtendedLifetime((top, bottom)) {
            #expect(list.topEdgeEffect.style == .hard)
            #expect(list.bottomEdgeEffect.style == .hard)
            #expect(list.layer.mask == nil)
            #expect(bar.subviews == [button])
        }
    }

    @Test("Switching away from a split bottom field releases both overlay registrations")
    func releasesSearchFieldAndActions() throws {
        guard #available(iOS 26.0, *) else { return }
        let list = UIScrollView()
        let field = UITextField(), actions = UIStackView()
        var edge = UKScrollEdge(scrollView: list, bottomOverlays: field, actions)
        let registered = { (view: UIView) in
            view.interactions.compactMap { $0 as? UIScrollEdgeElementContainerInteraction }
                .contains { $0.scrollView === list }
        }
        try #require(edge != nil)
        #expect(registered(field) && registered(actions))
        edge = nil
        #expect(!registered(field) && !registered(actions))
    }

    private func passiveContext(
        physicalDevice: Bool = true,
        maximumFramesPerSecond: Int = 120,
        gestureState: UIGestureRecognizer.State = .began,
        tracking: Bool = true,
        attached: Bool = true,
        visible: Bool = true,
        sceneActive: Bool = true,
        lowPower: Bool = false,
        thermalState: ProcessInfo.ThermalState = .nominal,
        reduceMotion: Bool = false
    ) -> UKPassiveNativeDragRatePolicy.Context {
        UKPassiveNativeDragRatePolicy.Context(
            physicalDevice: physicalDevice,
            maximumFramesPerSecond: maximumFramesPerSecond,
            gestureState: gestureState,
            tracking: tracking,
            attached: attached,
            visible: visible,
            sceneActive: sceneActive,
            lowPower: lowPower,
            thermalState: thermalState,
            reduceMotion: reduceMotion
        )
    }

    private func passivePreferenceBlocked(
        _ makeContext: () -> UKPassiveNativeDragRatePolicy.Context
    ) -> Bool {
        UKPassiveNativeDragRatePolicy.preferredRange(makeContext()) == nil
    }
}
#endif
