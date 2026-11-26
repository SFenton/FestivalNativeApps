#if os(iOS)
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("Native UIKit scroll edges")
struct UIKitNativeScrollEdgeTests {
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
}
#endif
