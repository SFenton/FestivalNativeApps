#if DEBUG && os(iOS)
import FestivalAppSupport
@testable import FestivalCore
import FestivalDesign
import Foundation
import Testing
import UIKit
@testable import FestivalUI

// MARK: - Fixtures

/// Holds every request, so a started search stays pending and the page's spinner shows.
private actor UKSearchHoldingRegionTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        try await Task.sleep(for: .seconds(60))
        return HTTPResult(status: 200, data: Data(), headers: [:])
    }
}

// MARK: - Tests

/// The Search tab's hint, spinner and empty state share one region that ends at the Duo
/// bottom row's chrome edge (load-transition R15): the lifted row minus its row padding,
/// the same ``UKBottomSearchField/loadingChromeTop`` edge Songs' gate and the Search
/// spinner's policy consume. Owner recording 2026-12-27: the spinner centred between the
/// scope bar and the keyboard top, behind the lifted Search Songs row.
@MainActor
@Suite("UIKit Search spinner region", .serialized)
struct UKSearchSpinnerRegionTests {
    @Test("The Search spinner and hint centre above the lifted Duo bottom row")
    func spinnerAndHintCentreAboveLiftedBottomRow() async throws {
        let transport = UKSearchHoldingRegionTransport()
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:18937")!, transport: transport
        )
        let session = FestivalSession(factory: { client })
        let model = GlobalSearchModel(targets: .global)
        // iPhone Duo inner display with an active fold: the Search tab shows the bottom field.
        let fold = CGRect(x: 228, y: 0, width: 10, height: 678)
        let layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            verticalBarEdge: .trailing, hinge: .partiallyOpen, divisions: [fold]
        ))
        #expect(layout.pose == .partiallyFolded)
        let controller = UKGlobalSearchViewController(
            model: model, session: session, asTab: true, layout: { layout },
            open: { _ in }, dismiss: {}
        )
        let root = UINavigationController(rootViewController: controller)
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 466, height: 678)))
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        // Force the placement pass in case headless hosting skips the appearance hook.
        controller.loadViewIfNeeded()
        controller.refreshFieldPlacement()
        // A navigation controller embeds its child's view during a layout pass; a sceneless
        // headless window runs none on its own, so drive it before polling the hierarchy.
        for _ in 0..<10 {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            root.view.setNeedsLayout()
            root.view.layoutIfNeeded()
        }

        // The Duo bottom search field, then the searching spinner over a held transport.
        let fieldView = await waitFor({
            window.setNeedsLayout()
            window.layoutIfNeeded()
            return descendants(of: UKBottomSearchField.self, in: root.view).first
        })
        guard let field = fieldView else {
            let placement = GlobalSearchFieldPlacement.resolve(pose: layout.pose, asTab: true)
            Issue.record("""
                The bottom search field never installed. pose: \(layout.pose), placement: \(placement), \
                isViewLoaded: \(controller.isViewLoaded), root subviews: \
                \(root.view.subviews.map { String(describing: type(of: $0)) })
                """)
            return
        }
        model.query = "Fixture"
        let spinnerCandidate = await waitFor({
            descendants(of: UKLoadingView.self, in: root.view).first { !$0.isHidden }
        })
        let spinnerView = try #require(spinnerCandidate)

        // Emulate the keyboard lift: the row rises above the resting bottom edge. The real
        // keyboard moves the row through its bottom constraint, which dirties layout and
        // fires onTopChange; a bare transform does not, so dirty the row explicitly.
        field.transform = CGAffineTransform(translationX: 0, y: -120)
        field.setNeedsLayout()
        for _ in 0..<10 {
            field.layoutIfNeeded()
            window.setNeedsLayout()
            window.layoutIfNeeded()
            root.view.setNeedsLayout()
            root.view.layoutIfNeeded()
        }

        let fieldTop = field.convert(field.bounds, to: window).minY
        let chromeTop = fieldTop - BottomSearchFieldPlacement.rowPadding
        #expect(chromeTop < window.bounds.height, "The lifted row must sit above the window bottom")
        let spinnerFrame = spinnerView.convert(spinnerView.bounds, to: window)
        #expect(spinnerFrame.maxY <= chromeTop + 0.5,
                "The spinner region extends behind the lifted row: \(spinnerFrame) vs chrome \(chromeTop)")
        let arc = try #require(spinnerView.debugArcFrameInWindow)
        #expect(abs(arc.midY - (spinnerFrame.minY + chromeTop) / 2) < 1,
                "Spinner arc \(arc) is not centred between \(spinnerFrame.minY) and \(chromeTop)")
        #expect(arc.maxY <= chromeTop + 0.5, "The spinner overlaps the lifted Search Songs row")

        // The centred hint shares the same region as the spinner.
        model.query = ""
        let hintCandidate = await waitFor({
            descendants(of: UILabel.self, in: root.view)
                .first { $0.accessibilityIdentifier == "fst.global-search.hint" && !$0.isHidden }
        })
        let hint = try #require(hintCandidate)
        for _ in 0..<10 {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            root.view.setNeedsLayout()
            root.view.layoutIfNeeded()
        }
        let hintFrame = hint.convert(hint.bounds, to: window)
        #expect(hintFrame.maxY <= chromeTop + 0.5,
                "The hint extends behind the lifted row: \(hintFrame) vs chrome \(chromeTop)")
        #expect(abs(hintFrame.midY - (spinnerFrame.minY + chromeTop) / 2) < 1,
                "Hint \(hintFrame) is not centred in the region ending at \(chromeTop)")
    }

    /// Polls up to three seconds for a laid-out view.
    private func waitFor<T: UIView>(_ condition: @MainActor () -> T?) async -> T? {
        for _ in 0..<60 {
            if let view = condition() { return view }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    private func descendants<T: UIView>(of type: T.Type, in root: UIView) -> [T] {
        var found = (root as? T).map { [$0] } ?? []
        var pending = root.subviews
        while let view = pending.popLast() {
            if let typed = view as? T { found.append(typed) }
            pending.append(contentsOf: view.subviews)
        }
        return found
    }
}
#endif