#if DEBUG && os(iOS)
import Testing
import UIKit
@testable import FestivalUI

// MARK: - Fill spinner centring

/// The shared fill spinner is centred by its **first** layout pass (load-transition R13).
///
/// A pushed page can show its loader after one pass and replace it before another, so
/// nothing here forces a second layout before measuring: the regression left the arc at the
/// host's origin until some unrelated relayout moved it.
@MainActor
@Suite("UIKit fill spinner centring", .serialized)
struct UKFillSpinnerCentringTests {
    /// One window shape a page's loader can first appear in.
    struct Form: CustomTestStringConvertible, Sendable {
        let name: String
        let size: CGSize
        var insets = UIEdgeInsets.zero
        var fold: CGRect?
        var testDescription: String { name }
    }

    /// Every supported form factor and orientation (iPhone is portrait only), with asymmetric chrome insets.
    nonisolated static let forms: [Form] = [
        Form(name: "iPhone portrait", size: CGSize(width: 402, height: 874),
             insets: UIEdgeInsets(top: 116, left: 0, bottom: 83, right: 0)),
        Form(name: "iPad portrait", size: CGSize(width: 834, height: 1210),
             insets: UIEdgeInsets(top: 86, left: 0, bottom: 20, right: 0)),
        Form(name: "iPad landscape", size: CGSize(width: 1210, height: 834),
             insets: UIEdgeInsets(top: 86, left: 260, bottom: 20, right: 0)),
        Form(name: "iPad narrow window", size: CGSize(width: 375, height: 834),
             insets: UIEdgeInsets(top: 86, left: 0, bottom: 83, right: 0)),
        Form(name: "Duo cover", size: CGSize(width: 466, height: 678),
             insets: UIEdgeInsets(top: 20, left: 0, bottom: 34, right: 84)),
        Form(name: "Duo unfolded landscape", size: CGSize(width: 951, height: 669),
             insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)),
        Form(name: "Duo unfolded portrait", size: CGSize(width: 669, height: 951),
             insets: UIEdgeInsets(top: 60, left: 0, bottom: 34, right: 84)),
        Form(name: "Duo book", size: CGSize(width: 951, height: 669),
             insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
             fold: CGRect(x: 463, y: 0, width: 25, height: 669)),
        Form(name: "Duo laptop", size: CGSize(width: 669, height: 951),
             insets: UIEdgeInsets(top: 60, left: 0, bottom: 34, right: 84),
             fold: CGRect(x: 0, y: 463, width: 669, height: 25)),
    ]

    @Test("A page spinner is centred after one layout pass", arguments: forms)
    func pageSpinnerCentresOnFirstPass(form: Form) throws {
        let loading = UKLoadingView(accessibilityLabel: "Loading Fixture", placement: .fill, identifier: "fst.fixture.loading")
        try assertCentred(loading, mounting: loading, form: form)
    }

    @Test("A reload gate's spinner is centred after one layout pass", arguments: forms)
    func reloadGateSpinnerCentresOnFirstPass(form: Form) throws {
        let gate = UKReloadGate(key: 0, isLoading: true)
        let loading = try #require(gate.subviews.compactMap { $0 as? UKLoadingView }.first)
        try assertCentred(loading, mounting: gate, form: form)
    }

    /// The Paths viewer supplies its own region, through the page state host.
    @Test("A viewer-region spinner is centred after one layout pass")
    func viewerSpinnerCentresOnFirstPass() throws {
        let state = UKPageStateHost()
        let loading = UKLoadingView(placement: .fill, size: .medium, usesPageRegion: false)
        state.setState(loading)
        let host = UIViewController()
        let window = present(host, size: CGSize(width: 951, height: 669))
        defer { window.isHidden = true }
        host.view.addSubview(state)
        state.ukPin(to: host.view)
        window.layoutIfNeeded()
        let arc = try #require(loading.debugArcFrameInWindow)
        let region = loading.convert(loading.bounds, to: window)
        #expect(arc.size == CGSize(width: 36, height: 36))
        #expect(abs(arc.midX - region.midX) < 0.5 && abs(arc.midY - region.midY) < 0.5, "\(arc) in \(region)")
    }

    /// A real push, as when a song is opened from Songs: the arc is centred in its page in
    /// every frame, and clear of the fold when the push settles.
    @Test("The spinner stays centred through a navigation push", arguments: [false, true])
    func spinnerStaysCentredThroughPush(folded: Bool) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let navigation = UINavigationController(rootViewController: UIViewController())
        let window = UIWindow(windowScene: scene)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        let fold = folded
            ? CGRect(x: window.bounds.midX - 10, y: 0, width: 20, height: window.bounds.height) : nil
        let page = UIViewController()
        let loading = UKLoadingView(placement: .fill)
        loading.hingeProvider = { fold }
        page.view.addSubview(loading)
        loading.ukPin(to: page.view)
        navigation.pushViewController(page, animated: true)

        var frames: [String] = []
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(16))
            guard loading.window != nil, !loading.bounds.isEmpty, let arc = loading.subviews.first else { continue }
            frames.append("\(arc.frame)")
            #expect(arc.frame.minX > 0 && arc.frame.minY > 0, "The arc is in the page's corner: \(arc.frame)")
        }
        #expect(!frames.isEmpty, "The pushed page never laid out")
        let settled = try #require(loading.debugArcFrameInWindow)
        let safe = loading.convert(loading.safeAreaLayoutGuide.layoutFrame, to: window)
        let expected = LoadingRegionPolicy.region(viewport: loading.convert(loading.bounds, to: window), usable: safe, fold: fold)
        #expect(abs(settled.midX - expected.midX) < 0.5 && abs(settled.midY - expected.midY) < 0.5,
                "\(settled) is not centred in \(expected); frames \(frames)")
    }

    /// Rotation and fold changes move the arc with the page, still in one pass each.
    @Test("The spinner re-centres when the window changes shape")
    func spinnerFollowsWindowShape() throws {
        let host = UIViewController()
        let window = present(host, size: CGSize(width: 951, height: 669))
        defer { window.isHidden = true }
        let loading = UKLoadingView(placement: .fill)
        host.view.addSubview(loading)
        loading.ukPin(to: host.view)
        for size in [CGSize(width: 951, height: 669), CGSize(width: 669, height: 951), CGSize(width: 466, height: 678)] {
            window.frame.size = size
            window.layoutIfNeeded()
            let arc = try #require(loading.debugArcFrameInWindow)
            let safe = loading.convert(loading.safeAreaLayoutGuide.layoutFrame, to: window)
            #expect(abs(arc.midX - safe.midX) < 0.5 && abs(arc.midY - safe.midY) < 0.5, "\(arc) in \(safe)")
        }
    }

    // MARK: - Accessibility

    /// VoiceOver's cursor sits on the visible arc: one named busy indicator with its frame.
    @Test("The named busy indicator covers the centred arc", arguments: forms)
    func busyIndicatorFollowsTheArc(form: Form) throws {
        let loading = UKLoadingView(accessibilityLabel: "Loading Fixture", placement: .fill, identifier: "fst.fixture.loading")
        let window = try assertCentred(loading, mounting: loading, form: form)
        let indicators = descendants(of: loading).filter(\.isAccessibilityElement)
        #expect(indicators.count == 1)
        let indicator = try #require(indicators.first)
        #expect(indicator is UIActivityIndicatorView)
        #expect(indicator.accessibilityLabel == "Loading Fixture")
        #expect(indicator.accessibilityIdentifier == "fst.fixture.loading")
        #expect(indicator.accessibilityTraits.contains(.updatesFrequently))
        window.layoutIfNeeded()
        #expect(indicator.convert(indicator.bounds, to: window) == loading.debugArcFrameInWindow)
    }

    // MARK: - Helpers

    private func present(_ host: UIViewController, size: CGSize) -> UIWindow {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }

    /// Mounts `view` edge to edge, runs one layout pass and checks the arc's centre.
    @discardableResult
    private func assertCentred(_ loading: UKLoadingView, mounting view: UIView, form: Form) throws -> UIWindow {
        let host = UIViewController()
        host.additionalSafeAreaInsets = form.insets
        let window = present(host, size: form.size)
        defer { window.isHidden = true }
        loading.hingeProvider = { form.fold }
        host.view.addSubview(view)
        view.ukPin(to: host.view)
        window.layoutIfNeeded()

        let arc = try #require(loading.debugArcFrameInWindow)
        let safe = host.view.convert(host.view.safeAreaLayoutGuide.layoutFrame, to: window)
        let expected = LoadingRegionPolicy.region(viewport: host.view.bounds, usable: safe, fold: form.fold)
        #expect(arc.size == CGSize(width: 48, height: 48))
        #expect(abs(arc.midX - expected.midX) < 0.5 && abs(arc.midY - expected.midY) < 0.5,
                "\(form.name): \(arc) is not centred in \(expected)")
        if let fold = form.fold { #expect(!arc.intersects(fold), "The arc crosses the fold") }
        return window
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
#endif
