import Testing
@testable import FestivalUI

// MARK: - Arc spinner metrics (#635)

/// ``FestivalLoadingView`` draws the web `ArcSpinner` (`@festival/theme` `Spinner`
/// tokens) instead of the system spokes indicator; these pin the tokens it uses.
struct ArcSpinnerMetricsTests {
    @Test func sizesMirrorTheWebSpinnerTokens() {
        #expect(FestivalArcMetrics.small == .init(diameter: 24, lineWidth: 3))
        #expect(FestivalArcMetrics.medium == .init(diameter: 36, lineWidth: 3))
        #expect(FestivalArcMetrics.large == .init(diameter: 48, lineWidth: 4))
        #expect(FestivalArcMetrics.period == 0.8)
        #expect(FestivalArcMetrics.sweep == 0.25)
    }

    @Test func trackIsTenPercentWhiteAndBrighterUnderIncreaseContrast() {
        #expect(FestivalArcMetrics.trackOpacity(increasedContrast: false) == 0.10)
        #expect(FestivalArcMetrics.trackOpacity(increasedContrast: true) == 0.25)
    }

    /// Every spinner reads the same wall clock, so two on screen turn in phase.
    @Test func angleFollowsTheWallClockAndWraps() {
        #expect(FestivalArcMetrics.angle(at: 0) == 0)
        #expect(abs(FestivalArcMetrics.angle(at: 0.2) - 90) < 1e-9)
        #expect(abs(FestivalArcMetrics.angle(at: 0.6) - 270) < 1e-9)
        #expect(abs(FestivalArcMetrics.angle(at: 0.8)) < 1e-9 || abs(FestivalArcMetrics.angle(at: 0.8) - 360) < 1e-9)
        #expect(abs(FestivalArcMetrics.angle(at: -0.2) - 270) < 1e-9)
        let now = 812_345_678.123
        #expect(abs(FestivalArcMetrics.angle(at: now) - FestivalArcMetrics.angle(at: now + FestivalArcMetrics.period * 1_000)) < 1e-3)
        #expect((0..<360).contains(FestivalArcMetrics.angle(at: now)))
    }

    /// The arc holds still only under the Debug UI-test still override, so XCUITest can
    /// idle during a slow load (#690); otherwise it turns, Reduce Motion included (#635).
    @Test func turnsUnlessTheUITestStillOverrideIsOn() {
        #expect(FestivalArcMetrics.turns(still: false))
        #expect(!FestivalArcMetrics.turns(still: true))
    }

    @Test func loadingRegionIntersectsSafeAreaBeforeChoosingAFoldSide() {
        let viewport = CGRect(x: 100, y: 80, width: 800, height: 600)
        let usable = CGRect(x: 132, y: 130, width: 736, height: 470)
        let fold = CGRect(x: 500, y: 0, width: 24, height: 760)
        let region = LoadingRegionPolicy.region(viewport: viewport, usable: usable, fold: fold)
        #expect(region == CGRect(x: 32, y: 50, width: 368, height: 470))
        #expect(!region.intersects(fold.offsetBy(dx: -viewport.minX, dy: -viewport.minY)))
    }

    @Test func loadingRegionKeepsFlatAndClippedPanesWhole() {
        let page = CGRect(x: 0, y: 100, width: 860, height: 530)
        let flat = CGRect(x: 0, y: 120, width: 860, height: 480)
        #expect(LoadingRegionPolicy.region(viewport: page, usable: flat, fold: nil)
            == CGRect(x: 0, y: 20, width: 860, height: 480))

        let pane = CGRect(x: 540, y: 100, width: 352, height: 530)
        let fold = CGRect(x: 500, y: 0, width: 24, height: 760)
        #expect(LoadingRegionPolicy.region(viewport: pane, fold: fold)
            == CGRect(origin: .zero, size: pane.size), "A pane already beside the fold stays centred in its own viewport")
    }

    @Test func loadingRegionChoosesTheLowerSideOfAHorizontalFold() {
        let viewport = CGRect(x: 0, y: 40, width: 760, height: 820)
        let fold = CGRect(x: 0, y: 360, width: 760, height: 24)
        #expect(LoadingRegionPolicy.region(viewport: viewport, fold: fold)
            == CGRect(x: 0, y: 344, width: 760, height: 476))
    }
}

#if os(iOS)
import UIKit
@testable import FestivalCore

// MARK: - UIKit spinner motion

@MainActor
@Suite(.serialized)
struct UIKitArcSpinnerTests {
    @Test func controlSizeChoosesTheWebSize() {
        #expect(UKLoadingView.Size.micro.metrics == FestivalArcMetrics.inlineSubtitle)
        #expect(UKLoadingView.Size.small.metrics == FestivalArcMetrics.small)
        #expect(UKLoadingView.Size.medium.metrics == FestivalArcMetrics.medium)
        #expect(UKLoadingView.Size.large.metrics == FestivalArcMetrics.large)
    }

    /// Adding another spinner while the first is running must not restart the rotation phase.
    @Test func staggeredSpinnersUseTheSameWallClockPhase() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 120, height: 120))
        let first = UKArcView(size: .large)
        window.addSubview(first)
        try await Task.sleep(for: .milliseconds(170))
        let second = UKArcView(size: .large)
        window.addSubview(second)
        defer { window.isHidden = true }

        let wallTime = Date.timeIntervalSinceReferenceDate
        let mediaTime = CACurrentMediaTime()
        let expected = FestivalArcMetrics.angle(at: wallTime)
        for spinner in [first, second] {
            let layer = try #require(spinner.layer.sublayers?.first { $0.animation(forKey: "spin") != nil })
            let animation = try #require(layer.animation(forKey: "spin") as? CABasicAnimation)
            let elapsed = layer.convertTime(mediaTime, from: nil) - animation.beginTime
            let phase = elapsed.truncatingRemainder(dividingBy: animation.duration) / animation.duration * 360
            let error = abs((phase - expected).remainder(dividingBy: 360))
            #expect(animation.beginTime > 0, "Core Animation must not start a new phase at attachment")
            #expect(error < 6, "The spinner should stay within one 60 Hz frame of the shared phase")
        }
    }

    /// A raw, full-page UIKit wrapper uses the safe-area intersection and places the
    /// accessibility identifier on the actual arc's indicator.
    @Test func fillingSpinnerUsesTheSafeViewportAndActualBusyFrame() throws {
        let windowFrame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let window = UIWindow(frame: windowFrame)
        let controller = UIViewController()
        controller.view.frame = windowFrame
        controller.additionalSafeAreaInsets = UIEdgeInsets(top: 96, left: 24, bottom: 72, right: 8)
        let loading = UKLoadingView(
            accessibilityLabel: "Loading song", placement: .fill, identifier: "fst.loading-test.uikit"
        )
        controller.view.addSubview(loading)
        NSLayoutConstraint.activate([
            loading.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
            loading.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
            loading.topAnchor.constraint(equalTo: controller.view.topAnchor),
            loading.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor),
        ])
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        controller.view.layoutIfNeeded()
        loading.layoutIfNeeded()

        let indicator = try #require(Self.indicators(in: loading).first)
        #expect(indicator.accessibilityIdentifier == "fst.loading-test.uikit")
        #expect(loading.accessibilityIdentifier == nil, "The wrapper is not the AX busy element")
        let actual = indicator.convert(indicator.bounds, to: window)
        let viewport = loading.convert(loading.bounds, to: window)
        let usable = loading.convert(loading.safeAreaLayoutGuide.layoutFrame, to: window)
        let expected = LoadingRegionPolicy.region(viewport: viewport, usable: usable, fold: nil)
        #expect(abs(actual.midX - (viewport.minX + expected.midX)) < 1)
        #expect(abs(actual.midY - (viewport.minY + expected.midY)) < 1)
    }

    /// A reload gate and the direct Song Detail form share the same raw-host region
    /// contract and emit only one named activity indicator.
    @Test func gateAndDirectSpinnerShareOneRegionContract() throws {
        let frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let window = UIWindow(frame: frame)
        let controller = UIViewController()
        controller.view.frame = frame
        controller.additionalSafeAreaInsets = UIEdgeInsets(top: 110, left: 0, bottom: 64, right: 0)
        let gate = UKReloadGate(
            key: 0, isLoading: true, spinnerLabel: "Loading songs", spinnerIdentifier: "fst.loading-test.gate"
        )
        controller.view.addSubview(gate)
        gate.ukPin(to: controller.view)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        controller.view.layoutIfNeeded()
        gate.layoutIfNeeded()

        let indicators = Self.indicators(in: gate)
        #expect(indicators.count == 1)
        let indicator = try #require(indicators.first)
        #expect(indicator.accessibilityIdentifier == "fst.loading-test.gate")
        let actual = indicator.convert(indicator.bounds, to: window)
        let expectedViewport = gate.convert(gate.bounds, to: window)
        let usable = gate.convert(gate.safeAreaLayoutGuide.layoutFrame, to: window)
        let expected = LoadingRegionPolicy.region(viewport: expectedViewport, usable: usable, fold: nil)
        #expect(abs(actual.midX - (expectedViewport.minX + expected.midX)) < 1)
        #expect(abs(actual.midY - (expectedViewport.minY + expected.midY)) < 1)
    }

    /// Full Rankings bounds the loading gate above retained chrome, then returns it to
    /// the full page. Both the folded cover and a split trailing pane centre in one guide.
    @Test func boardSpinnerUsesTheUsablePageAndChromeRegionOnce() throws {
        let cases: [(name: String, size: CGSize, top: CGFloat, bottom: CGFloat)] = [
            ("folded Duo", CGSize(width: 382, height: 678), 82, 34),
            ("split trailing", CGSize(width: 517, height: 669), 82, 21),
        ]
        for test in cases {
            let frame = CGRect(origin: .zero, size: test.size)
            let window = UIWindow(frame: frame)
            let controller = UIViewController()
            controller.view.frame = frame
            controller.additionalSafeAreaInsets = UIEdgeInsets(top: test.top, left: 0, bottom: test.bottom, right: 0)
            let board = UKBoardView(
                gateKey: "rankings", isLoading: true, spinnerLabel: "Loading rankings",
                spinnerIdentifier: "fst.loading-test.rankings", retainsFrame: false, shell: nil
            )
            board.translatesAutoresizingMaskIntoConstraints = false
            let chrome = UIView()
            chrome.translatesAutoresizingMaskIntoConstraints = false
            chrome.heightAnchor.constraint(equalToConstant: 62).isActive = true
            board.chrome.addArrangedSubview(chrome)
            controller.view.addSubview(board)
            NSLayoutConstraint.activate([
                board.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
                board.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
                board.topAnchor.constraint(equalTo: controller.view.topAnchor),
                board.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor),
            ])
            window.rootViewController = controller
            window.makeKeyAndVisible()
            controller.view.layoutIfNeeded()
            board.layoutIfNeeded()
            board.reserveChromeForLoading()
            controller.view.layoutIfNeeded()

            let indicator = try #require(Self.indicators(in: board.gate).first, "\(test.name)")
            let actual = indicator.convert(indicator.bounds, to: window)
            let safe = board.convert(board.safeAreaLayoutGuide.layoutFrame, to: window)
            let chromeTop = board.chrome.convert(board.chrome.bounds, to: window).minY
            let result = CGRect(
                x: safe.minX, y: safe.minY, width: safe.width,
                height: max(0, min(safe.maxY, chromeTop) - safe.minY)
            )
            #expect(abs(board.gate.convert(board.gate.bounds, to: window).maxY - chromeTop) < 1,
                    "\(test.name): the loading gate stops at retained chrome")
            #expect(abs(board.collectionView.contentInset.bottom - board.chrome.bounds.height) < 1,
                    "\(test.name): the result scroller reserves chrome once for content")
            #expect(abs(actual.midX - result.midX) < 1, "\(test.name): spinner x \(actual) vs \(result)")
            #expect(abs(actual.midY - result.midY) < 1, "\(test.name): spinner y \(actual) vs \(result)")

            board.chrome.removeArrangedSubview(chrome)
            chrome.removeFromSuperview()
            controller.view.layoutIfNeeded()
            board.layoutIfNeeded()
            let noChromeActual = indicator.convert(indicator.bounds, to: window)
            let fullGate = board.gate.convert(board.gate.bounds, to: window)
            #expect(abs(fullGate.maxY - board.convert(board.bounds, to: window).maxY) < 1,
                    "\(test.name): instrument reload releases the chrome bound")
            #expect(abs(noChromeActual.midY - safe.midY) < 1, "\(test.name): no-chrome spinner uses the page guide")
            window.isHidden = true
        }
    }

    /// The board's initial gate reveal performs the same visible-cell entrance as later
    /// Full Rankings reloads, rather than exposing a fully opaque first result.
    @Test func boardGateRevealStartsItsContentEntrance() async throws {
        let oldFades = UKFadeIn.isEnabled
        let defaults = UserDefaults.standard
        let oldReduceMotion = defaults.object(forKey: "fst.accessibility.reduceMotion")
        UKFadeIn.isEnabled = true
        defaults.set(false, forKey: "fst.accessibility.reduceMotion")
        defer {
            UKFadeIn.isEnabled = oldFades
            if let oldReduceMotion {
                defaults.set(oldReduceMotion, forKey: "fst.accessibility.reduceMotion")
            } else {
                defaults.removeObject(forKey: "fst.accessibility.reduceMotion")
            }
        }

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let frame = window.bounds
        let controller = UIViewController()
        controller.view.frame = frame
        controller.additionalSafeAreaInsets = UIEdgeInsets(top: 82, left: 0, bottom: 34, right: 0)
        let board = UKBoardView(
            gateKey: "rankings", isLoading: true, spinnerLabel: "Loading rankings",
            spinnerIdentifier: nil, retainsFrame: false, shell: nil
        )
        board.translatesAutoresizingMaskIntoConstraints = false
        board.fadeContentOnReveal()
        let heading = UIView()
        heading.heightAnchor.constraint(equalToConstant: 48).isActive = true
        board.setContent(headViews: [("title", heading)], rowItems: [])
        controller.view.addSubview(board)
        NSLayoutConstraint.activate([
            board.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
            board.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
            board.topAnchor.constraint(equalTo: controller.view.topAnchor),
            board.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor),
        ])
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        board.layoutIfNeeded()
        board.gate.update(key: "rankings", isLoading: false)

        var alphas: [CGFloat] = []
        let clock = ContinuousClock()
        let start = clock.now
        while clock.now - start < .seconds(3) {
            controller.view.layoutIfNeeded()
            if board.gate.showsContent, !board.gate.contentView.isHidden,
               let cell = board.collectionView.visibleCells.first {
                // UIViewPropertyAnimator sets the model alpha to its destination immediately.
                alphas.append(CGFloat(cell.layer.presentation()?.opacity ?? cell.layer.opacity))
            }
            if let last = alphas.last, last > 0.99, alphas.contains(where: { $0 < 0.1 }) { break }
            try await Task.sleep(for: .milliseconds(8))
        }
        defer { window.isHidden = true }
        #expect(alphas.contains(where: { $0 < 0.1 }), "the revealed board began transparent: \(alphas.prefix(20))")
        #expect(alphas.last.map { $0 > 0.99 } == true, "the board finished its 400 ms entrance: \(alphas.suffix(20))")
    }

    /// A non-scrolling accessibility holder is not the page scroller; its collection is.
    @Test func pageScrollViewportFindsTheNestedCollection() {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let holder = UIScrollView(frame: host.bounds)
        holder.isScrollEnabled = false
        let collection = UICollectionView(
            frame: holder.bounds,
            collectionViewLayout: UICollectionViewFlowLayout()
        )
        host.addSubview(holder)
        holder.addSubview(collection)
        #expect(UKPageScrollViewport.scrollingDescendant(in: host) === collection)
    }

    /// The content stack's 16 pt margin is the only gap after a newly registered
    /// scroller accounts for the navigation bar's adjusted inset.
    @Test func pageScrollStartsAtAdjustedTopInsteadOfAddingABlankInset() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        let controller = UIViewController()
        controller.view.frame = window.bounds
        let scrollView = UIScrollView(frame: window.bounds)
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.contentInset = UIEdgeInsets(top: 94, left: 0, bottom: 44, right: 0)
        scrollView.contentOffset = .zero
        controller.view.addSubview(scrollView)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        #expect(UKPageScrollViewport.placeAtInitialTop(scrollView))
        #expect(scrollView.contentOffset.y == -94)
    }

    /// Song Detail adds artist/year to the existing bar title without changing board
    /// captions, the combined spoken name or the Large Content Viewer string.
    @Test func songBarTitleKeepsCombinedDetailAndBoardIdentities() throws {
        let client = try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:9")!)
        let session = FestivalSession(factory: { client })
        func song(year: Int?) -> Song {
            Song(
                songId: "fixture-song", title: "Fixture Pulse", artist: "Synthetic Quartet",
                album: nil, year: year, durationSeconds: 180, albumArt: nil, difficulty: nil,
                pathArtifactGenerationId: nil, sig: nil, maxScores: nil, doubleBassSupported: nil
            )
        }
        let withYear = song(year: 2026)
        let detail = UKSongBarTitleView(
            song: withYear, session: session,
            caption: UKSongBarTitleView.detailCaption(for: withYear), identifier: "fst.test.detail-title"
        )
        #expect(detail.accessibilityLabel == "Fixture Pulse, Synthetic Quartet · 2026")
        #expect(detail.largeContentTitle == detail.accessibilityLabel)

        let noYear = song(year: nil)
        #expect(UKSongBarTitleView.detailCaption(for: noYear) == "Synthetic Quartet")
        let board = UKSongBarTitleView(song: withYear, session: session, caption: "Lead · 42 entries")
        #expect(board.accessibilityLabel == "Fixture Pulse, Lead · 42 entries")
        #expect(board.largeContentTitle == board.accessibilityLabel)
    }

    private static func indicators(in view: UIView) -> [UIActivityIndicatorView] {
        var found = view.subviews.compactMap { $0 as? UIActivityIndicatorView }
        for subview in view.subviews { found += indicators(in: subview) }
        return found
    }
}
#endif

#if os(macOS)
import AppKit

// MARK: - Arc spinner drawing and accessibility (#635)

/// The native Mac loading state names its busy indicator and its status once.
@MainActor
@Test func nativeLoadingStateNamesItsSpinner() throws {
    let state = AKStateView(.loading("Loading song"))
    state.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
    state.layoutSubtreeIfNeeded()
    let stack = try #require(state.subviews.compactMap { $0 as? NSStackView }.first)
    let spinner = try #require(stack.arrangedSubviews.compactMap { $0 as? NSProgressIndicator }.first)
    #expect(spinner.style == .spinning && spinner.controlSize == .regular)
    #expect(!spinner.isHidden && spinner.frame.width == 28 && spinner.frame.height == 28)
    #expect(state.accessibilityIdentifier() == "fst.status")
    #expect(state.accessibilityLabel() == "Loading song")
}
#endif
