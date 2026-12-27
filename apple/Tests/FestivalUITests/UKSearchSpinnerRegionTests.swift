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

/// Answers both searches after a short hold, so the spinner is up when the results land.
private struct UKSearchDelayedTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        try await Task.sleep(for: .milliseconds(500))
        guard request.url?.path == "/api/account/search" else {
            return HTTPResult(status: 200, data: Data(#"{"results":[],"totalCount":0}"#.utf8))
        }
        return HTTPResult(status: 200, data: Data("""
        {"results":[{"accountId":"fixture-fade","displayName":"Fixture Fade"}]}
        """.utf8))
    }
}

/// Answers band search with one three-member band.
private struct UKSearchBandTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard request.url?.path == "/api/bands/search" else {
            return HTTPResult(status: 200, data: Data(#"{"results":[]}"#.utf8))
        }
        return HTTPResult(status: 200, data: Data(#"""
        {"query": "Syncing", "normalizedQuery": "syncing", "bandType": null, "comboId": null, "rankBy": "adjusted", "page": 1, "pageSize": 10, "totalCount": 1, "isAmbiguous": false, "needsDisambiguation": false, "interpretations": [], "results": [{"bandId": "fixture-band-2", "teamKey": "fixture-team-2", "bandType": "Band_Trios", "appearanceCount": 4, "members": [{"accountId": "fixture-player-1", "displayName": "Fixture Player 1", "instruments": ["Solo_Drums"]}, {"accountId": "fixture-syncing", "displayName": "Syncing Player", "instruments": ["Solo_Vocals"]}, {"accountId": "fixture-empty", "displayName": "Empty Player", "instruments": ["Solo_Guitar"]}], "ranking": null, "matchedInterpretationIds": [], "matchedAccountIds": []}]}
        """#.utf8))
    }
}

// MARK: - Tests

/// The Search tab's hint, spinner and empty state share one region that ends at the Duo
/// bottom row's chrome edge (load-transition R15): the lifted row minus its row padding,
/// the same `ukLoadingChromeTop` edge Songs' gate consumes. The system field of iPhone and
/// the folded Duo needs a real keyboard: `GlobalSearchJourneyTests` covers it.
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

        // Lift the row as the keyboard does, through its bottom constraint. A headless window
        // has no keyboard to move the guide, so pin the row to the view instead.
        let restingTop = field.convert(field.bounds, to: window).minY
        let guideBottom = try #require(controller.view.constraints.first {
            $0.firstItem === field && $0.firstAttribute == .bottom && $0.secondItem is UILayoutGuide
        })
        guideBottom.isActive = false
        field.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor, constant: -144).isActive = true
        for _ in 0..<10 {
            field.layoutIfNeeded()
            window.setNeedsLayout()
            window.layoutIfNeeded()
            root.view.setNeedsLayout()
            root.view.layoutIfNeeded()
        }

        let fieldTop = field.convert(field.bounds, to: window).minY
        let chromeTop = fieldTop - BottomSearchFieldPlacement.rowPadding
        #expect(fieldTop < restingTop - 60, "The row did not lift: \(restingTop) to \(fieldTop)")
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

    @Test("The Profiles sheet's Duo field sits at the sheet's bottom, sharing the scope bar's column")
    func profilesSheetShowsBottomField() async throws {
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:18937")!, transport: UKSearchHoldingRegionTransport()
        )
        let size = CGSize(width: 466, height: 678)
        let layout = DeviceLayout.resolve(LayoutSignals(
            size: size, widthClass: .compact, verticalBarEdge: .trailing, hinge: .closed
        ))
        #expect(layout.pose == .folded)
        let sheet = UKProfileSelection.make(
            session: FestivalSession(factory: { client }), layout: { layout }, open: { _ in }
        )
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = sheet
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let controller = try #require(sheet.viewControllers.first as? UKGlobalSearchViewController)
        for _ in 0..<10 {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
        }
        let field = try #require(descendants(of: UKBottomSearchField.self, in: controller.view).first)
        let scope = try #require(descendants(of: UISegmentedControl.self, in: controller.view).first)
        #expect(controller.navigationItem.searchController == nil, "The system field and its X are still shown")
        #expect(abs(field.frame.height - BottomSearchFieldPlacement.railSearchButtonSize) < 0.5)
        #expect(abs(controller.view.bounds.maxY - field.frame.maxY
                    - BottomSearchFieldPlacement.railSearchButtonBottomInset) <= 1)
        #expect(abs(field.frame.minX - scope.frame.minX) < 0.5 && abs(field.frame.maxX - scope.frame.maxX) < 0.5)
        #expect(field.field.accessibilityLabel == "Search players or bands")
        #expect(field.field.accessibilityTraits.contains(.searchField))

        // Results run under the field, fade there and end the shared page-end gap above it.
        let results = try #require(descendants(of: UICollectionView.self, in: controller.view).first)
        let resultsFrame = results.convert(results.bounds, to: controller.view)
        #expect(resultsFrame.maxY >= controller.view.bounds.maxY - 0.5)
        #expect(results.contentInset.bottom + controller.view.safeAreaInsets.bottom
                >= controller.view.bounds.maxY - field.frame.minY)
        if #available(iOS 26.0, *) {
            #expect(field.interactions.contains { $0 is UIScrollEdgeElementContainerInteraction })
        }
    }

    @Test("A band result and its heading grow to the largest text size and keep every line")
    func bandResultWrapsWithoutLosingText() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:18937")!, transport: UKSearchBandTransport()
        )
        let model = GlobalSearchModel(targets: .profiles)
        let controller = UKGlobalSearchViewController(
            model: model, session: FestivalSession(factory: { client }), asTab: false,
            layout: { .standardPhone }, open: { _ in }, dismiss: {}
        )
        let window = UIWindow(windowScene: scene)
        // Tall enough to realize the whole card, as narrow as the folded Duo's column.
        window.frame = CGRect(x: 0, y: 0, width: 382, height: 1400)
        window.traitOverrides.preferredContentSizeCategory = .large
        window.rootViewController = UINavigationController(rootViewController: controller)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        model.query = "Syncing"
        let candidate = await waitFor({
            descendants(of: UKPlayerBandRowView.self, in: controller.view).first { $0.window != nil }
        })
        let row = try #require(candidate)
        let results = try #require(descendants(of: UICollectionView.self, in: controller.view).first)
        let standard = Dictionary(descendants(of: UILabel.self, in: results).map { ($0.text ?? "", $0.font.pointSize) },
                                  uniquingKeysWith: { first, _ in first })
        #expect(standard["Bands"] != nil)

        // The text size changes under the open sheet, as in Control Center.
        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        try await Task.sleep(for: .milliseconds(600))
        window.layoutIfNeeded()
        for label in descendants(of: UILabel.self, in: results) {
            let before = try #require(standard[label.text ?? ""])
            #expect(label.font.pointSize > before * 1.35, "\(label.text ?? "") does not scale")
        }
        let labels = descendants(of: UILabel.self, in: row)
        #expect(labels.contains { $0.text == "4 songs together" })
        for label in labels {
            let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
            #expect(label.bounds.height >= needed - 1, "\(label.text ?? "") is cut: \(label.bounds) needs \(needed)")
        }
    }

    @Test("The Search spinner fades out before each result set fades in")
    func spinnerFadesOutBeforeResultsEnter() async throws {
        try #require(UKFadeIn.isEnabled && !UKAccessibility.reduceMotion)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:18937")!, transport: UKSearchDelayedTransport()
        )
        let model = GlobalSearchModel(targets: .profiles)
        let controller = UKGlobalSearchViewController(
            model: model, session: FestivalSession(factory: { client }), asTab: false,
            layout: { .standardPhone }, open: { _ in }, dismiss: {}
        )
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UINavigationController(rootViewController: controller)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        let gate = try #require(descendants(of: UKReloadGate.self, in: controller.view).first)
        let spinner = try #require(descendants(of: UKLoadingView.self, in: gate).first)

        // A first search, then a rerun that returns the same result.
        model.query = "Fixture"
        for pass in ["first search", "same results again"] {
            var fading = 0
            var sawSpinner = false
            var card: UKSearchPlayerResultButton?
            let deadline = ContinuousClock.now.advanced(by: .seconds(6))
            while card == nil, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(8))
                let alpha = spinner.layer.presentation()?.opacity ?? 0
                if !gate.showsContent {
                    sawSpinner = sawSpinner || alpha > 0.95
                    #expect(gate.contentView.accessibilityElementsHidden, "Old content is readable under the spinner")
                    if sawSpinner, !model.isSearching, alpha > 0.05, alpha < 0.95 { fading += 1 }
                } else if sawSpinner {
                    card = descendants(of: UKSearchPlayerResultButton.self, in: controller.view).first { $0.window != nil }
                    if card != nil {
                        #expect(alpha < 0.05, "\(pass): results arrived with the spinner at \(alpha)")
                    }
                }
            }
            let shown = try #require(card, "\(pass): results never arrived")
            #expect(fading >= 5, "\(pass): the spinner cut out (\(fading) partly faded samples)")
            #expect(shown.alpha < 1 || shown.layer.animation(forKey: "opacity") != nil,
                    "\(pass): the result appeared without its entrance")
            try await Task.sleep(for: .milliseconds(900))
            #expect(shown.layer.presentation()?.opacity ?? 0 > 0.99)

            // The gate lies under the list: it neither takes the card's touches nor its reading.
            let point = shown.convert(CGPoint(x: shown.bounds.midX, y: shown.bounds.midY), to: window)
            #expect(window.hitTest(point, with: nil)?.isDescendant(of: shown) == true)
            #expect(shown.accessibilityLabel == "Fixture Fade" && shown.accessibilityTraits.contains(.button))
            #expect(spinner.alpha == 0, "The faded spinner is still exposed to VoiceOver")
            model.retry()
        }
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