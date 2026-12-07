#if os(iOS) && FST_PERF_TOUCH_DRIVER
import CoreFoundation
import Darwin
import FestivalAppSupport
import FestivalCore
import ObjectiveC
import OSLog
import QuartzCore
import UIKit

// MARK: - Driver activation

/// Perf-build-only activation seam for an in-process UIKit gesture plan.
@MainActor
enum UKPerfTouchDriver {
    private static var active: UKPerfTouchRun?

    /// Starts the explicitly requested driver once the UIKit root has been created.
    ///
    /// - Parameter root: The normal app's root controller.
    static func startIfRequested(on root: UKRootViewController) {
        let arguments = ProcessInfo.processInfo.arguments
        let activated = arguments.contains("-FSTPerfTouchPlan")
            || arguments.contains("-FSTPerfTouchPage")
        guard activated, active == nil else { return }
        do {
            let pageValue = Self.argument("-FSTPerfTouchPage", in: arguments)
            let planValue = Self.argument("-FSTPerfTouchPlan", in: arguments)
            guard let pageValue, let planValue,
                  let page = UKPerfTouchPage.named(pageValue)
            else {
                throw UKPerfTouchError("activation requires a registered -FSTPerfTouchPage and -FSTPerfTouchPlan")
            }
            let plan = try UKPerfTouchPlan.decode(Self.planData(planValue))
            let run = try UKPerfTouchRun(root: root, page: page, plan: plan)
            active = run
            // Synthetic touches don't reset Auto-Lock; a locked device ends the capture.
            UIApplication.shared.isIdleTimerDisabled = true
            run.start()
        } catch {
            UKPerfTouchTrace.fail("activation \(error)")
            exit(EX_USAGE)
        }
    }

    private static func argument(_ name: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    private static func planData(_ value: String) throws -> Data {
        if let data = Data(base64Encoded: value, options: .ignoreUnknownCharacters) {
            return data
        }
        let url = URL(fileURLWithPath: value)
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw UKPerfTouchError("plan is neither base64 JSON nor a readable app-container path")
        }
        return try Data(contentsOf: url)
    }
}

// MARK: - Page registry

/// Perf-only content-extension signal exposed by a native page's scroll owner.
@MainActor
protocol UKPerfTouchContentExtending: AnyObject {
    /// Whether another continuation can still grow the owner's scroll range.
    var ukPerfCanExtendContent: Bool { get }
}

/// Fixed route contracts that can be added without changing touch injection.
@MainActor
struct UKPerfTouchPage {
    enum Sheet {
        case songsFilter
        case songsSort
        case suggestionsFilter
        case songsFilterSubpage(String)
    }

    enum Destination {
        case section(FestivalSection)
        case route(AppRoute)
        case selectedPlayer
        case search
        case notifications
        case songDetail
        case songLeaderboard
        case sheet(Sheet)
    }

    let name: String
    let observedPage: UKObservedScrollPage
    let scrollIdentifier: String?
    let destination: Destination
    let primesSelfSizingRange: Bool

    private var isPresentationHosted: Bool {
        switch destination {
        case .notifications, .sheet: true
        default: false
        }
    }

    /// Whether a gesture plan may finish as not applicable when this sheet fits.
    var reportsDefaultSizeSheetFit: Bool {
        if case .sheet = destination {
            return true
        }
        return false
    }

    init(
        name: String,
        observedPage: UKObservedScrollPage,
        scrollIdentifier: String?,
        destination: Destination,
        primesSelfSizingRange: Bool = false
    ) {
        self.name = name
        self.observedPage = observedPage
        self.scrollIdentifier = scrollIdentifier
        self.destination = destination
        self.primesSelfSizingRange = primesSelfSizingRange
    }

    static let all: [Self] = [
        .init(
            name: "songs", observedPage: .songs, scrollIdentifier: "fst.songs.list",
            destination: .section(.songs)
        ),
        .init(
            name: "suggestions", observedPage: .suggestions, scrollIdentifier: "fst.suggestions.list",
            destination: .route(.suggestions)
        ),
        .init(
            name: "leaderboards", observedPage: .leaderboards, scrollIdentifier: "fst.leaderboards.list",
            destination: .route(.leaderboards)
        ),
        .init(
            name: "rivals", observedPage: .rivals, scrollIdentifier: "fst.rivals.page.scroll",
            destination: .route(.rivals)
        ),
        .init(
            name: "compete", observedPage: .compete, scrollIdentifier: "fst.rivals.page.scroll",
            destination: .route(.compete)
        ),
        .init(
            name: "shop", observedPage: .shop, scrollIdentifier: "fst.shop.list",
            destination: .route(.shop)
        ),
        .init(
            name: "global-search", observedPage: .globalSearch, scrollIdentifier: nil,
            destination: .search, primesSelfSizingRange: true
        ),
        .init(
            name: "search", observedPage: .globalSearch, scrollIdentifier: nil,
            destination: .search, primesSelfSizingRange: true
        ),
        .init(
            name: "settings", observedPage: .settings, scrollIdentifier: "fst.settings.page.scroll",
            destination: .section(.settings)
        ),
        .init(
            name: "song-detail", observedPage: .songDetail,
            scrollIdentifier: "fst.song-detail.scroll", destination: .songDetail
        ),
        .init(
            name: "song-leaderboard", observedPage: .songLeaderboard,
            scrollIdentifier: "fst.song-leaderboard.rows", destination: .songLeaderboard,
            primesSelfSizingRange: true
        ),
        .init(
            name: "player-profile", observedPage: .playerProfile,
            scrollIdentifier: "fst.player.available", destination: .selectedPlayer
        ),
        .init(
            name: "notifications", observedPage: .notifications,
            scrollIdentifier: "fst.notifications.list", destination: .notifications
        ),
        .init(
            name: "songs-filter", observedPage: .songsFilter,
            scrollIdentifier: "fst.songs.filter.form", destination: .sheet(.songsFilter)
        ),
        .init(
            name: "songs-sort", observedPage: .songsSort,
            scrollIdentifier: "fst.songs.sort.form", destination: .sheet(.songsSort)
        ),
        .init(
            name: "suggestions-filter", observedPage: .suggestionsFilter,
            scrollIdentifier: "fst.suggestions.filter.form", destination: .sheet(.suggestionsFilter)
        ),
    ]

    static let songsFilterSubpageIdentifiers: Set<String> = [
        "year", "duration", "shop", "double-bass",
        "score.global", "score.individual",
        "season", "percentile", "stars", "intensity",
    ]

    /// Resolves a fixed page or a validated `songs-filter-sub:<row suffix>` page.
    ///
    /// - Parameter rawName: Driver launch argument.
    /// - Returns: A registered page contract, or `nil` for an unknown name.
    static func named(_ rawName: String) -> Self? {
        let name = rawName.lowercased()
        if let page = all.first(where: { $0.name == name }) { return page }
        let prefix = "songs-filter-sub:"
        guard name.hasPrefix(prefix) else { return nil }
        let identifier = String(name.dropFirst(prefix.count))
        guard songsFilterSubpageIdentifiers.contains(identifier) else { return nil }
        return .init(
            name: name,
            observedPage: .songsFilterSub,
            scrollIdentifier: "fst.songs.filter.form",
            destination: .sheet(.songsFilterSubpage(identifier))
        )
    }

    func open(on root: UKRootViewController) async throws {
        root.dismiss(animated: false)
        switch destination {
        case let .section(section):
            root.select(section)
        case let .route(route):
            root.openRoute(route)
        case .selectedPlayer:
            guard let player = root.session.selectedPlayer else {
                throw UKPerfTouchError("player-profile requires the app's existing selected player")
            }
            root.openRoute(.player(accountId: player.accountId, displayName: player.displayName))
        case .search:
            root.openSearch()
            root.searchController?.ukPerfPopulateSongResults()
        case .notifications:
            root.presentNotifications()
        case .songDetail:
            let song = try await Self.perfCatalogueSong(in: root)
            root.openRoute(.songDetail(song))
        case .songLeaderboard:
            let song = try await Self.perfCatalogueSong(in: root)
            root.openRoute(.songLeaderboard(song, .lead, 1))
        case let .sheet(sheet):
            try await openSheet(sheet, on: root)
        }
    }

    func prepare(_ sheet: Sheet, on root: UKRootViewController) async throws {
        switch sheet {
        case .songsFilter, .songsFilterSubpage:
            root.select(.songs)
            try await waitForHost(
                observedPage: .songs, scrollIdentifier: "fst.songs.list", on: root
            )
        case .songsSort:
            root.select(.songs)
            try await waitForHost(
                observedPage: .songs, scrollIdentifier: "fst.songs.list", on: root
            )
        case .suggestionsFilter:
            root.openRoute(.suggestions)
            try await waitForHost(
                observedPage: .suggestions, scrollIdentifier: "fst.suggestions.list", on: root
            )
        }
    }

    func openSheet(_ sheet: Sheet, on root: UKRootViewController) async throws {
        try await prepare(sheet, on: root)
        switch sheet {
        case .songsFilter, .songsFilterSubpage:
            guard let songs = root.frontPage as? UKSongsViewController else {
                throw UKPerfTouchError("songs-filter could not resolve the Songs host")
            }
            songs.presentFilter()
            if case let .songsFilterSubpage(identifier) = sheet {
                _ = try await waitForScroll(
                    observedPage: .songsFilter,
                    scrollIdentifier: "fst.songs.filter.form",
                    on: root,
                    requireScrollable: false
                )
                try pushSongsFilterSubpage(identifier, on: root)
            }
        case .songsSort:
            guard let songs = root.frontPage as? UKSongsViewController else {
                throw UKPerfTouchError("songs-sort could not resolve the Songs host")
            }
            songs.presentSort()
        case .suggestionsFilter:
            guard let suggestions = root.frontPage as? UKSuggestionsViewController else {
                throw UKPerfTouchError("suggestions-filter could not resolve the Suggestions host")
            }
            suggestions.ukPerfPresentFilter()
        }
    }

    /// Opens the root Filter Songs sheet once before a push/pop cycle plan.
    ///
    /// - Parameter root: Active UIKit root.
    /// - Throws: `UKPerfTouchError` if the Songs filter cannot be populated.
    func prepareSubpageCycle(on root: UKRootViewController) async throws {
        guard case .sheet(.songsFilterSubpage) = destination else {
            throw UKPerfTouchError("subpage-cycle requires songs-filter-sub:<id>")
        }
        try await prepare(.songsFilterSubpage(""), on: root)
        guard let songs = root.frontPage as? UKSongsViewController else {
            throw UKPerfTouchError("subpage-cycle could not resolve the Songs host")
        }
        songs.presentFilter()
        _ = try await waitForScroll(
            observedPage: .songsFilter,
            scrollIdentifier: "fst.songs.filter.form",
            on: root,
            requireScrollable: false
        )
    }

    /// Activates the requested Filter Songs navigation row in the presented sheet.
    ///
    /// - Parameters:
    ///   - identifier: Sub-page suffix after `fst.songs.filter.`.
    ///   - root: Active UIKit root.
    /// - Throws: `UKPerfTouchError` if the row or Songs Filter root is unavailable.
    func pushSongsFilterSubpage(
        _ identifier: String, on root: UKRootViewController
    ) throws {
        guard let navigation = root.presentedViewController as? UINavigationController,
              navigation.viewControllers.count == 1,
              navigation.topViewController === navigation.viewControllers.first,
              let filter = navigation.viewControllers.first
                as? UKSongsFilterSheetController,
              filter.ukPerfActivateNavigationRow(
                  identifier: "fst.songs.filter.\(identifier)"
              ) else {
            throw UKPerfTouchError(
                "songs-filter-sub could not activate fst.songs.filter.\(identifier)"
            )
        }
    }

    private func waitForHost(
        observedPage: UKObservedScrollPage,
        scrollIdentifier: String,
        on root: UKRootViewController
    ) async throws {
        let host = UKPerfTouchPage(
            name: name,
            observedPage: observedPage,
            scrollIdentifier: scrollIdentifier,
            destination: .section(.songs)
        )
        _ = try await host.readyScroll(
            on: root,
            allowsNonScrollable: false
        )
    }

    private func waitForScroll(
        observedPage: UKObservedScrollPage,
        scrollIdentifier: String,
        on root: UKRootViewController,
        requireScrollable: Bool
    ) async throws -> UIScrollView {
        let page = UKPerfTouchPage(
            name: name,
            observedPage: observedPage,
            scrollIdentifier: scrollIdentifier,
            destination: destination
        )
        return try await page.readyScroll(
            on: root,
            allowsNonScrollable: !requireScrollable
        )
    }

    private static func perfCatalogueSong(in root: UKRootViewController) async throws -> Song {
        root.select(.songs)
        let songs = try await root.session.catalog().catalog.songs
        guard let song = UKPerfTouchPageDefaults.catalogueSong(in: songs) else {
            throw UKPerfTouchError("the production catalogue did not contain a lead-chartable song")
        }
        return song
    }

    func scroll(in window: UIWindow, requireScrollable: Bool = true) -> UIScrollView? {
        guard let scroll = candidateScroll(in: window),
              let controller = Self.controller(owning: scroll),
              observedPage.hasProof(
                  scroll, in: controller, requireScrollable: requireScrollable
              ) else {
            return nil
        }
        return scroll
    }

    private func candidateScroll(in window: UIWindow) -> UIScrollView? {
        var pending = [window as UIView]
        var index = 0
        while index < pending.count, pending.count < 4_096 {
            let view = pending[index]
            index += 1
            guard !view.isHidden, view.alpha > 0.01 else { continue }
            if let scroll = view as? UIScrollView,
               scrollIdentifier.map({
                   scroll.accessibilityIdentifier == $0
                       || (scroll.accessibilityIdentifier == nil
                           && Self.isStaticSheetPage(observedPage))
               }) ?? true,
               let controller = Self.controller(owning: scroll),
               UKObservedScrollPage.resolve(
                   type(of: controller), route: controller.ukRoute
               ) == observedPage {
                return scroll
            }
            pending.append(contentsOf: view.subviews)
        }
        return nil
    }

    private static func isStaticSheetPage(_ page: UKObservedScrollPage) -> Bool {
        page == .songsFilter || page == .songsSort
            || page == .suggestionsFilter || page == .songsFilterSub
    }

    /// Waits for the complete presented page, layout, initial rows and scroll range.
    ///
    /// - Parameters:
    ///   - root: Active UIKit root.
    ///   - allowsNonScrollable: Whether a populated transition-only sheet may have no vertical range.
    /// - Returns: The stable, target-owned scroll view.
    /// - Throws: `UKPerfTouchError` after emitting a named readiness timeout marker.
    func readyScroll(
        on root: UKRootViewController,
        allowsNonScrollable: Bool
    ) async throws -> UIScrollView {
        let started = CACurrentMediaTime()
        var policy = UKPerfTouchReadinessPolicy(
            allowsNonScrollable: allowsNonScrollable
        )
        var lastStage = UKPerfTouchReadinessPolicy.Stage.presentation

        repeat {
            let presentationComplete: Bool
            if isPresentationHosted {
                if let presented = root.presentedViewController {
                    presentationComplete = presented.viewIfLoaded?.window != nil
                        && !presented.isBeingPresented
                        && !presented.isBeingDismissed
                        && presented.transitionCoordinator == nil
                        && (
                            (presented as? UKSheetNavigationController)?
                                .ukPerfHasAppeared ?? true
                        )
                } else {
                    presentationComplete = false
                }
            } else {
                presentationComplete = true
            }

            let keyWindow = UIApplication.shared.windows.first(where: \.isKeyWindow)
            let scroll = keyWindow.flatMap(candidateScroll)
            if let scroll {
                scroll.window?.layoutIfNeeded()
                scroll.superview?.layoutIfNeeded()
                scroll.layoutIfNeeded()
            }
            let controller = scroll.flatMap(Self.controller)
            let navigation = controller?.navigationController
            let targetIsTopmost = controller.map { owner in
                navigation.map { $0.topViewController === owner } ?? true
            } ?? false
            let targetTransitionComplete = controller?.transitionCoordinator == nil
                && navigation?.transitionCoordinator == nil
            let targetLaidOut = scroll.map {
                !$0.bounds.isEmpty
                    && $0.bounds.width > 0
                    && $0.bounds.height > 0
                    && $0.contentSize.width.isFinite
                    && $0.contentSize.height.isFinite
            } ?? false
            let firstContentPresent = scroll.flatMap { scroll in
                controller.map {
                    observedPage.hasProof(
                        scroll,
                        in: $0,
                        requireScrollable: false
                    )
                }
            } ?? false
            let range = scroll.map { scrollOffsetReadinessRange($0) }
            let state = UKPerfTouchReadinessPolicy.State(
                presentationComplete: presentationComplete,
                targetInWindow: scroll?.window === keyWindow
                    && scroll?.window?.isKeyWindow == true,
                targetIsTopmost: targetIsTopmost && targetTransitionComplete,
                targetLaidOut: targetLaidOut,
                firstContentPresent: firstContentPresent,
                scrollable: range.map { $0.maximum > $0.minimum + 1 } ?? false
            )

            switch policy.observe(state) {
            case let .ready(scrollable):
                guard let scroll else {
                    preconditionFailure("ready target had no scroll view")
                }
                UKPerfTouchTrace.readinessSatisfied(
                    page: observedPage.rawValue,
                    waitedMilliseconds: Int(
                        ((CACurrentMediaTime() - started) * 1_000).rounded()
                    ),
                    scrollable: scrollable
                )
                return scroll
            case let .waiting(stage):
                lastStage = stage
            }
            if UKPerfTouchReadinessPolicy.timedOut(
                startedAt: started,
                now: CACurrentMediaTime()
            ) {
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        } while true

        let waitedMilliseconds = Int(
            ((CACurrentMediaTime() - started) * 1_000).rounded()
        )
        UKPerfTouchTrace.readinessTimedOut(
            page: observedPage.rawValue,
            stage: lastStage,
            waitedMilliseconds: waitedMilliseconds
        )
        throw UKPerfTouchError(
            "readiness-timeout page=\(name) stage=\(lastStage.name) "
                + "waited_ms=\(waitedMilliseconds)"
        )
    }

    private func scrollOffsetReadinessRange(
        _ scroll: UIScrollView
    ) -> (minimum: CGFloat, maximum: CGFloat) {
        let inset = scroll.adjustedContentInset
        let minimum = -inset.top
        let maximum = scroll.contentSize.height - scroll.bounds.height + inset.bottom
        return (minimum, maximum)
    }

    func canExtendContent(for scroll: UIScrollView) -> Bool {
        guard let owner = Self.controller(owning: scroll)
            as? any UKPerfTouchContentExtending else { return false }
        return owner.ukPerfCanExtendContent
    }

    static func controller(owning view: UIView) -> UIViewController? {
        var responder: UIResponder? = view
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }
}

// MARK: - Plan execution

@MainActor
private final class UKPerfTouchRun {
    private weak var root: UKRootViewController?
    private let page: UKPerfTouchPage
    private let plan: UKPerfTouchPlan
    private let injector: UKPerfTouchInjector
    private var gestureRunner: UKPerfTouchGestureRunner?

    init(root: UKRootViewController, page: UKPerfTouchPage, plan: UKPerfTouchPlan) throws {
        self.root = root
        self.page = page
        self.plan = plan
        injector = try UKPerfTouchInjector()
    }

    func start() {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await execute()
            } catch let outcome as UKPerfTouchNotApplicable {
                UKPerfTouchTrace.notApplicable(
                    page: outcome.page,
                    reason: outcome.reason
                )
                await holdForInstrumentsCapture()
            } catch {
                UKPerfTouchTrace.fail("\(error)")
                await holdForInstrumentsCapture()
            }
        }
    }

    private func execute() async throws {
        let root = try await readyRoot(timeout: 10)
        try await Task.sleep(for: .milliseconds(100))
        if root.presentedViewController != nil {
            root.dismiss(animated: false)
            try await Task.sleep(for: .milliseconds(250))
        }
        if plan.workload == .subpageCycle,
           case .sheet(.songsFilterSubpage) = page.destination {
            // Validated below by prepareSubpageCycle.
        } else if plan.workload == .subpageCycle {
            throw UKPerfTouchError("subpage-cycle requires a songs-filter-sub:<id> page")
        } else if case .sheet(.songsFilterSubpage) = page.destination,
                  plan.workload == .sheetCycle {
            throw UKPerfTouchError(
                "a Songs Filter sub-page supports subpage-cycle or toggle-cycle, not sheet-cycle"
            )
        }
        if plan.workload.isTransition {
            UKPerfTouchTrace.event(
                "PerfReady",
                line: "FST_PERF_READY page=\(page.name)"
            )
            try await runTransitionPlan(on: root)
            await holdForInstrumentsCapture()
            return
        }
        try await page.open(on: root)
        let scroll = try await readyScroll()
        if page.primesSelfSizingRange {
            primeSelfSizingRange(on: scroll)
        }
        UKPerfTouchTrace.event("PerfReady", line: "FST_PERF_READY page=\(page.name)")
        try await Task.sleep(for: .seconds(2))

        var gestures: [UKPerfTouchGestureEvidence] = []
        var conditions: [UKPerfTouchCondition] = []
        var previousGestureHitBoundary = false
        for (offset, step) in plan.gestures.enumerated() {
            guard let window = scroll.window,
                  let activeScroll = page.scroll(in: window) else {
                throw UKPerfTouchError("page \(page.name) disappeared before gesture \(gestures.count + 1)")
            }
            let index = gestures.count + 1
            if previousGestureHitBoundary {
                _ = await waitForScrollSettlement(index: index, on: activeScroll)
            }
            try await prepareRange(
                step,
                index: index,
                on: activeScroll,
                allowBoundaryReset: !(plan.workload.isDeep && page.name == "suggestions")
            )
            let runner = UKPerfTouchGestureRunner(injector: injector)
            gestureRunner = runner
            let condition = UKPerfTouchCondition.current(in: root)
            conditions.append(condition)
            let evidence = try await runner.run(
                step,
                dwellDuration: plan.dwellDuration,
                index: index,
                condition: condition,
                in: activeScroll
            )
            gestures.append(evidence)
            gestureRunner = nil
            let isLast = offset == plan.gestures.count - 1
            if !isLast, let gap = step.gapAfter {
                let hitBoundaryDuringGap = await observeBoundaryDuringGap(
                    gap,
                    direction: step.direction,
                    on: activeScroll
                )
                previousGestureHitBoundary =
                    runner.hitContentBoundary || hitBoundaryDuringGap
            } else {
                let hitBoundaryDuringCoast = try await waitForNativeCoast(
                    activeScroll,
                    direction: step.direction,
                    timeout: 120
                )
                previousGestureHitBoundary =
                    runner.hitContentBoundary || hitBoundaryDuringCoast
                if !isLast { try await Task.sleep(for: .milliseconds(250)) }
            }
            if previousGestureHitBoundary,
               step.direction == .forward,
               page.name == "suggestions",
               page.canExtendContent(for: activeScroll) {
                UKPerfTouchTrace.suggestionsBoundaryWithMore(index: index)
            }
        }
        let receipt = UKPerfTouchReceipt(
            page: page.name, gestures: gestures, conditions: conditions
        )
        UKPerfTouchTrace.receipt(receipt)
        UKPerfTouchTrace.event(
            "PerfPlanComplete",
            line: "FST_PERF_PLAN_COMPLETE perf-plan-complete page=\(page.name) gestures=\(gestures.count)"
        )
        await holdForInstrumentsCapture()
    }

    private func runTransitionPlan(on root: UKRootViewController) async throws {
        if plan.workload == .subpageCycle {
            try await page.prepareSubpageCycle(on: root)
        } else if case let .sheet(sheet) = page.destination {
            try await page.prepare(sheet, on: root)
        }
        var toggleControls: [UIControl] = []
        if plan.workload == .toggleCycle {
            try await page.open(on: root)
            let scroll = try await readyScroll()
            guard let identifier = plan.control else {
                throw UKPerfTouchError("toggle-cycle requires a control identifier")
            }
            var control = Self.findControl(identifier, in: scroll.window)
            if control == nil, identifier.hasSuffix("-available") {
                let disclosureIdentifier = String(identifier.dropLast("-available".count))
                Self.findControl(disclosureIdentifier, in: scroll.window)?
                    .sendActions(for: .touchUpInside)
                try await Task.sleep(for: .seconds(plan.settleDuration))
                control = Self.findControl(identifier, in: scroll.window)
            }
            guard let control, control.isEnabled else {
                throw UKPerfTouchError(
                    "toggle-cycle could not find control \(identifier)"
                )
            }
            toggleControls = [control]
            if identifier.hasSuffix(".descending") {
                let ascending = String(identifier.dropLast(".descending".count))
                    + ".ascending"
                if let alternate = Self.findControl(ascending, in: scroll.window),
                   alternate !== control, alternate.isEnabled {
                    toggleControls.append(alternate)
                }
            }
        }
        var conditions: [UKPerfTouchCondition] = []
        var transitionIndex = 0
        for _ in 1...plan.actionCount {
            switch plan.workload {
            case .sheetCycle:
                transitionIndex += 1
                try await performTransition(
                    index: transitionIndex, on: root, conditions: &conditions
                ) {
                    try await page.open(on: root)
                    let scroll = try await readyScroll()
                    try await settlePresentationTransition(of: scroll, on: root)
                }
                try await Task.sleep(for: .seconds(plan.settleDuration))
                transitionIndex += 1
                try await performTransition(
                    index: transitionIndex, on: root, conditions: &conditions
                ) {
                    try await dismissPresentation(on: root)
                }
            case .subpageCycle:
                transitionIndex += 1
                try await performTransition(
                    index: transitionIndex, on: root, conditions: &conditions
                ) {
                    guard case let .sheet(.songsFilterSubpage(identifier)) = page.destination
                    else {
                        preconditionFailure(
                            "subpage-cycle requires a named Songs Filter sub-page"
                        )
                    }
                    try page.pushSongsFilterSubpage(identifier, on: root)
                    let scroll = try await readyScroll()
                    try await settleSubpageTransition(of: scroll)
                }
                try await Task.sleep(for: .seconds(plan.settleDuration))
                transitionIndex += 1
                try await performTransition(
                    index: transitionIndex, on: root, conditions: &conditions
                ) {
                    try await popSubpage(on: root)
                }
            case .toggleCycle:
                transitionIndex += 1
                try await performTransition(
                    index: transitionIndex, on: root, conditions: &conditions
                ) {
                    guard let toggleControl = toggleControls.first else {
                        preconditionFailure("toggle-cycle did not resolve its control")
                    }
                    if let toggle = toggleControl as? UISwitch {
                        toggle.setOn(!toggle.isOn, animated: true)
                        toggle.sendActions(for: .valueChanged)
                    } else {
                        let nextIndex = UKPerfTouchTogglePolicy.nextIndex(
                            selected: toggleControls.map {
                                $0.accessibilityTraits.contains(.selected)
                            }
                        )
                        let next = toggleControls[nextIndex]
                        next.sendActions(for: .primaryActionTriggered)
                    }
                    try await Task.sleep(for: .seconds(plan.settleDuration))
                }
            case .flicks, .sustainedDrags, .deepFlicks, .deepDrags:
                preconditionFailure("transition branch received a gesture workload")
            }
            if plan.workload != .toggleCycle {
                try await Task.sleep(for: .seconds(plan.settleDuration))
            }
        }
        precondition(
            transitionIndex == plan.actionCount * plan.workload.transitionWindowsPerAction
        )
        if plan.workload == .toggleCycle || plan.workload == .subpageCycle {
            root.presentedViewController?.dismiss(animated: true)
        }
        let receipt = UKPerfTouchReceipt(
            page: page.name, gestures: [], conditions: conditions
        )
        UKPerfTouchTrace.receipt(receipt)
        UKPerfTouchTrace.event(
            "PerfPlanComplete",
            line: "FST_PERF_PLAN_COMPLETE perf-plan-complete page=\(page.name) actions=\(plan.actionCount)"
        )
    }

    private func performTransition(
        index: Int,
        on root: UKRootViewController,
        conditions: inout [UKPerfTouchCondition],
        action: () async throws -> Void
    ) async throws {
        let condition = UKPerfTouchCondition.current(in: root)
        conditions.append(condition)
        UKPerfTouchTrace.transitionBegan(
            kind: plan.workload.rawValue, index: index, condition: condition
        )
        do {
            try await action()
            await UKPerfNextFrame.wait()
            UKPerfTouchTrace.transitionEnded(
                kind: plan.workload.rawValue, index: index
            )
        } catch {
            UKPerfTouchTrace.transitionEnded(
                kind: plan.workload.rawValue, index: index
            )
            throw error
        }
    }

    private func settlePresentationTransition(
        of scroll: UIScrollView, on root: UKRootViewController
    ) async throws {
        if let coordinator = root.presentedViewController?.transitionCoordinator {
            await withCheckedContinuation { continuation in
                coordinator.animate(alongsideTransition: nil) { _ in
                    continuation.resume()
                }
            }
        }
        scroll.layoutIfNeeded()
    }

    private func dismissPresentation(on root: UKRootViewController) async throws {
        guard root.presentedViewController != nil else {
            throw UKPerfTouchError("sheet-cycle had no presented sheet to dismiss")
        }
        await withCheckedContinuation { continuation in
            root.dismiss(animated: true) {
                continuation.resume()
            }
        }
    }

    private func settleSubpageTransition(of scroll: UIScrollView) async throws {
        guard let owner = UKPerfTouchPage.controller(owning: scroll),
              let coordinator = owner.transitionCoordinator else {
            throw UKPerfTouchError("subpage-cycle push had no transition coordinator")
        }
        await withCheckedContinuation { continuation in
            coordinator.animate(alongsideTransition: nil) { _ in
                continuation.resume()
            }
        }
        scroll.layoutIfNeeded()
    }

    private func popSubpage(on root: UKRootViewController) async throws {
        guard let navigation = root.presentedViewController as? UINavigationController,
              navigation.viewControllers.count > 1,
              let popped = navigation.topViewController as? UKModalSubpage,
              navigation.viewControllers.first is UKSongsFilterSheetController else {
            throw UKPerfTouchError("subpage-cycle did not reach a pushed Songs Filter sub-page")
        }
        _ = navigation.popViewController(animated: true)
        guard let coordinator = popped.transitionCoordinator
            ?? navigation.transitionCoordinator else {
            throw UKPerfTouchError("subpage-cycle pop had no transition coordinator")
        }
        await withCheckedContinuation { continuation in
            coordinator.animate(alongsideTransition: nil) { _ in
                continuation.resume()
            }
        }
        guard UKObservedScrollPage.isTopmostSongsFilterSubpage(popped) == false,
              navigation.topViewController is UKSongsFilterSheetController else {
            throw UKPerfTouchError("subpage-cycle did not return to the Songs Filter root")
        }
    }

    private static func findControl(_ identifier: String, in window: UIWindow?) -> UIControl? {
        guard let window else { return nil }
        var pending = [window as UIView]
        var index = 0
        while index < pending.count, pending.count < 4_096 {
            let view = pending[index]
            index += 1
            guard !view.isHidden, view.alpha > 0.01 else { continue }
            if let control = view as? UIControl,
               control.accessibilityIdentifier == identifier {
                return control
            }
            pending.append(contentsOf: view.subviews)
        }
        return nil
    }

    private func primeSelfSizingRange(on scroll: UIScrollView) {
        let before = scrollOffsetRange(scroll).maximum
        var policy = UKPerfTouchRangePrimePolicy(maximumOffset: before)
        var after = before
        repeat {
            let maximum = scrollOffsetRange(scroll).maximum
            scroll.setContentOffset(
                CGPoint(x: scroll.contentOffset.x, y: maximum),
                animated: false
            )
            scroll.layoutIfNeeded()
            after = scrollOffsetRange(scroll).maximum
        } while !policy.isComplete(after: after)

        let minimum = scrollOffsetRange(scroll).minimum
        scroll.setContentOffset(
            CGPoint(x: scroll.contentOffset.x, y: minimum),
            animated: false
        )
        scroll.layoutIfNeeded()
        UKPerfTouchTrace.rangePrimed(index: 0, beforeMaximum: before, afterMaximum: after)
    }

    private func prepareRange(
        _ gesture: UKPerfTouchGesture,
        index: Int,
        on scroll: UIScrollView,
        allowBoundaryReset: Bool
    ) async throws {
        let waitStarted = CACurrentMediaTime()
        let deadline = CACurrentMediaTime() + (plan.workload.reservesModeledCoast ? 8 : 5)
        var range = scrollOffsetRange(scroll)
        let contactTravel = abs(gesture.endY - gesture.startY) * scroll.bounds.height
        let modeledCoastDistance = plan.workload.reservesModeledCoast
            ? gesture.modeledFastCoastDistance(
                distancePoints: contactTravel,
                decelerationRatePerMillisecond: UIScrollView.DecelerationRate.normal.rawValue
            )
            : nil
        let required = plan.workload.isDeep
            ? UKPerfTouchRangePolicy.requiredTravel(
                contactTravel: contactTravel,
                viewportHeight: scroll.bounds.height,
                modeledCoastDistance: modeledCoastDistance
            )
            : contactTravel
        if plan.workload.isDeep,
           !page.canExtendContent(for: scroll),
           !UKPerfTouchRangePolicy.supportsDeepPlan(
               minimumOffset: range.minimum,
               maximumOffset: range.maximum,
               requiredTravel: required
           ) {
            throw UKPerfTouchNotApplicable(
                page: page.observedPage.rawValue,
                reason: .deepFlickRangeInsufficient
            )
        }
        var offset = scroll.contentOffset.y
        var needsReset = UKPerfTouchRangePolicy.remaining(
            offset: offset,
            minimumOffset: range.minimum,
            maximumOffset: range.maximum,
            direction: gesture.direction
        ) < required
        let decision = UKPerfTouchRangeWaitPolicy.decision(
            needsRange: needsReset,
            workload: plan.workload,
            direction: gesture.direction,
            canExtendContent: page.canExtendContent(for: scroll)
        )
        let shouldWait = decision == .waitForContent
        let resetFinitePage = decision == .resetFinitePage
        if resetFinitePage {
            let available = UKPerfTouchRangePolicy.remaining(
                offset: offset,
                minimumOffset: range.minimum,
                maximumOffset: range.maximum,
                direction: gesture.direction
            )
            UKPerfTouchTrace.rangeWaitSkipped(
                index: index,
                requiredPoints: required,
                availablePoints: max(0, available)
            )
        }
        while needsReset, (shouldWait || (!allowBoundaryReset && !resetFinitePage)),
              CACurrentMediaTime() < deadline {
            try await Task.sleep(for: .milliseconds(50))
            range = scrollOffsetRange(scroll)
            offset = scroll.contentOffset.y
            needsReset = UKPerfTouchRangePolicy.remaining(
                offset: offset,
                minimumOffset: range.minimum,
                maximumOffset: range.maximum,
                direction: gesture.direction
            ) < required
        }
        if needsReset, shouldWait {
            let available = UKPerfTouchRangePolicy.remaining(
                offset: offset,
                minimumOffset: range.minimum,
                maximumOffset: range.maximum,
                direction: gesture.direction
            )
            UKPerfTouchTrace.rangeWaitTimedOut(
                index: index,
                requiredPoints: required,
                availablePoints: max(0, available)
            )
            return
        }
        if !needsReset, shouldWait {
            let waited = Int(((CACurrentMediaTime() - waitStarted) * 1_000).rounded())
            if waited > 0 {
                UKPerfTouchTrace.rangeWaitSatisfied(
                    index: index, waitedMilliseconds: waited, requiredPoints: required
                )
            }
        }
        guard needsReset else { return }
        guard allowBoundaryReset || resetFinitePage else {
            let available = UKPerfTouchRangePolicy.remaining(
                offset: offset,
                minimumOffset: range.minimum,
                maximumOffset: range.maximum,
                direction: gesture.direction
            )
            throw UKPerfTouchError(
                "page \(page.name) exhausted deep \(gesture.direction.rawValue) range: "
                    + "\(Int(available.rounded())) of \(Int(required.rounded())) pt"
            )
        }
        let settlement = await waitForScrollSettlement(index: index, on: scroll)
        let fromOffset = scroll.contentOffset.y
        let targetRange = scrollOffsetRange(scroll)
        let target = UKPerfTouchRangePolicy.resetTarget(
            minimumOffset: targetRange.minimum,
            maximumOffset: targetRange.maximum,
            direction: gesture.direction
        )
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: target), animated: false)
        scroll.layoutIfNeeded()
        UKPerfTouchTrace.driverReset(
            index: index,
            fromOffset: fromOffset,
            toOffset: scroll.contentOffset.y,
            waitedMilliseconds: settlement.waitedMilliseconds,
            timedOut: settlement.timedOut
        )
        try await Task.sleep(for: .milliseconds(100))
    }

    private func waitForScrollSettlement(
        index: Int,
        on scroll: UIScrollView
    ) async -> UKPerfTouchScrollSettlePolicy.Outcome {
        let started = CACurrentMediaTime()
        var rest = UKPerfTouchScrollRest()
        func sample() -> Bool {
            let range = self.scrollOffsetRange(scroll)
            return rest.observe(
                offset: scroll.contentOffset.y,
                minimumOffset: range.minimum,
                maximumOffset: range.maximum,
                isTracking: scroll.isTracking,
                isDragging: scroll.isDragging,
                isDecelerating: scroll.isDecelerating,
                settledSignal: {
                    if #available(iOS 26.0, *) {
                        return UKNativeDragRate.hasPerfSettled(on: scroll)
                    }
                    return false
                }()
            )
        }
        let alreadySettled: Bool
        if #available(iOS 26.0, *) {
            alreadySettled = UKNativeDragRate.hasPerfSettled(on: scroll)
        } else {
            alreadySettled = false
        }
        let settledAt: CFTimeInterval?
        if alreadySettled {
            settledAt = started
        } else {
            settledAt = await FrameTicker.wait(
                timeout: UKPerfTouchScrollSettlePolicy.timeout
            ) {
                sample()
            }
        }
        let outcome = UKPerfTouchScrollSettlePolicy.outcome(
            startedAt: started,
            settledAt: settledAt,
            finishedAt: CACurrentMediaTime()
        )
        if outcome.timedOut {
            UKPerfTouchTrace.driverResetWaitTimedOut(
                index: index,
                waitedMilliseconds: outcome.waitedMilliseconds
            )
        }
        return outcome
    }

    private func observeBoundaryDuringGap(
        _ duration: TimeInterval,
        direction: UKPerfTouchDirection,
        on scroll: UIScrollView
    ) async -> Bool {
        func reachedBoundary() -> Bool {
            let range = scrollOffsetRange(scroll)
            return UKPerfTouchScrollRest.reachedBoundary(
                offset: scroll.contentOffset.y,
                minimumOffset: range.minimum,
                maximumOffset: range.maximum,
                direction: direction,
                isMoving: scroll.isDecelerating
            )
        }

        var hitBoundary = reachedBoundary()
        guard duration > 0 else { return hitBoundary }
        let deadline = CACurrentMediaTime() + duration
        _ = await FrameTicker.wait(timeout: duration) {
            hitBoundary = hitBoundary || reachedBoundary()
            return CACurrentMediaTime() >= deadline
        }
        return hitBoundary
    }

    private func scrollOffsetRange(
        _ scroll: UIScrollView
    ) -> (minimum: CGFloat, maximum: CGFloat) {
        let inset = scroll.adjustedContentInset
        let minimum = -inset.top
        let maximum = max(
            minimum,
            scroll.contentSize.height - scroll.bounds.height + inset.bottom
        )
        return (minimum, maximum)
    }

    private func readyScroll() async throws -> UIScrollView {
        let reportsDefaultSizeFit = (
            page.reportsDefaultSizeSheetFit && !plan.workload.isTransition
        )
        let scroll = try await page.readyScroll(
            on: try rootValue(),
            allowsNonScrollable: plan.workload.isTransition || reportsDefaultSizeFit
        )
        let range = scrollOffsetRange(scroll)
        if reportsDefaultSizeFit, range.maximum <= range.minimum + 1 {
            throw UKPerfTouchNotApplicable(
                page: page.observedPage.rawValue,
                reason: .sheetFitsNoScrollRange
            )
        }
        return scroll
    }

    private func rootValue() throws -> UKRootViewController {
        guard let root else {
            throw UKPerfTouchError("root disappeared during readiness")
        }
        return root
    }

    private func holdForInstrumentsCapture() async {
        while true {
            try? await Task.sleep(for: .seconds(60))
        }
    }

    private func readyRoot(timeout: TimeInterval) async throws -> UKRootViewController {
        let deadline = CACurrentMediaTime() + timeout
        repeat {
            if let root, root.viewIfLoaded?.window != nil { return root }
            try await Task.sleep(for: .milliseconds(50))
        } while CACurrentMediaTime() < deadline
        throw UKPerfTouchError("root window never became available")
    }

    private func waitForNativeCoast(
        _ original: UIScrollView,
        direction: UKPerfTouchDirection,
        timeout: TimeInterval
    ) async throws -> Bool {
        let deadline = CACurrentMediaTime() + timeout
        var sawDeceleration = false
        var hitBoundary = false
        var settledSince: CFTimeInterval?
        var previousOffset = original.contentOffset.y
        repeat {
            let scroll = original
            if scroll.isDecelerating { sawDeceleration = true }
            let range = scrollOffsetRange(scroll)
            hitBoundary = hitBoundary || UKPerfTouchScrollRest.reachedBoundary(
                offset: scroll.contentOffset.y,
                minimumOffset: range.minimum,
                maximumOffset: range.maximum,
                direction: direction,
                isMoving: scroll.isDecelerating
            )
            let offset = scroll.contentOffset.y
            let stationary = abs(offset - previousOffset) < 0.5
            if sawDeceleration && stationary && !scroll.isDragging && !scroll.isTracking {
                settledSince = settledSince ?? CACurrentMediaTime()
                if CACurrentMediaTime() - (settledSince ?? 0) >= 0.5 {
                    if #available(iOS 26.0, *) {
                        UKNativeDragRate.finishPerfCoast(on: scroll)
                    }
                    return hitBoundary
                }
            } else {
                settledSince = nil
            }
            previousOffset = offset
            try await Task.sleep(for: .milliseconds(16))
        } while CACurrentMediaTime() < deadline
        throw UKPerfTouchError(
            sawDeceleration
                ? "native deceleration did not settle"
                : "synthetic release did not start native deceleration"
        )
    }
}

// MARK: - Frame-driven touch stream

@MainActor
private final class UKPerfTouchGestureRunner {
    private let injector: UKPerfTouchInjector
    private var displayLink: CADisplayLink?
    private var touch: UITouch?
    private var window: UIWindow?
    private var startPoint: CGPoint = .zero
    private var endPoint: CGPoint = .zero
    private var step: UKPerfTouchGesture?
    private var moveStarted: CFTimeInterval = 0
    private var moveStartPolicy = UKPerfTouchMoveStartPolicy()
    private var moveDuration: TimeInterval = 0
    private var finalMoveSent = false
    private var finalMoveAt: CFTimeInterval = 0
    private var lastTimestamp = CACurrentMediaTime()
    private var startMach: UInt64 = 0
    private var completion: CheckedContinuation<UKPerfTouchGestureEvidence, Error>?
    private var firstFrame: CheckedContinuation<Void, Never>?
    private var gestureIndex = 0
    private weak var scroll: UIScrollView?
    private(set) var hitContentBoundary = false

    init(injector: UKPerfTouchInjector) {
        self.injector = injector
    }

    func run(
        _ step: UKPerfTouchGesture,
        dwellDuration: TimeInterval,
        index: Int,
        condition: UKPerfTouchCondition,
        in scroll: UIScrollView
    ) async throws -> UKPerfTouchGestureEvidence {
        guard let window = scroll.window, window.isKeyWindow else {
            throw UKPerfTouchError("scroll view is not in the key window")
        }
        let frame = scroll.convert(scroll.bounds, to: window)
        guard let start = hittablePoint(
                normalizedY: step.startY, horizontalFraction: step.horizontalFraction,
                frame: frame, scroll: scroll, window: window
              ),
              let end = hittablePoint(
                normalizedY: step.endY, horizontalFraction: step.horizontalFraction,
                frame: frame, scroll: scroll, window: window
              ),
              !frame.isEmpty
        else {
            throw UKPerfTouchError("gesture coordinates fall outside the scroll viewport")
        }
        self.window = window
        self.scroll = scroll
        startPoint = start
        endPoint = end
        self.step = step
        moveDuration = step.movingDuration(distancePoints: hypot(end.x - start.x, end.y - start.y))
        guard moveDuration.isFinite, moveDuration > 0 else {
            throw UKPerfTouchError("gesture duration is invalid")
        }
        let touch = UITouch()
        self.touch = touch
        gestureIndex = index
        let link = CADisplayLink(target: self, selector: #selector(displayFrame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        displayLink = link
        await withCheckedContinuation { continuation in
            firstFrame = continuation
            link.add(to: .main, forMode: .common)
        }
        let now = CACurrentMediaTime()
        lastTimestamp = now
        moveStarted = now + step.pressDuration + dwellDuration
        startMach = mach_absolute_time()
        UKPerfTouchTrace.gestureBegan(
            index: index, direction: step.direction, startMach: startMach, condition: condition
        )
        do {
            try injector.send(.began, touch: touch, point: start, in: window, timestamp: now)
        } catch {
            link.invalidate()
            displayLink = nil
            throw error
        }
        return try await withCheckedThrowingContinuation { continuation in
            completion = continuation
        }
    }

    @objc private func displayFrame(_ link: CADisplayLink) {
        if let firstFrame {
            self.firstFrame = nil
            firstFrame.resume()
            return
        }
        do {
            guard let touch, let window, let step else {
                throw UKPerfTouchError("gesture state was released during display callbacks")
            }
            if let scroll {
                observeContentBoundary(on: scroll, direction: step.direction)
            }
            let now = max(CACurrentMediaTime(), lastTimestamp + .ulpOfOne)
            lastTimestamp = now
            if now < moveStarted {
                try injector.send(.moved, touch: touch, point: startPoint, in: window, timestamp: now)
                return
            }
            if moveStartPolicy.shouldEmit(now: now, moveStarted: moveStarted) {
                UKPerfTouchTrace.moveStarted(index: gestureIndex)
            }
            let elapsed = now - moveStarted
            let progress = min(1, elapsed / moveDuration)
            let sample = step.point(
                from: (Double(startPoint.x), Double(startPoint.y)),
                to: (Double(endPoint.x), Double(endPoint.y)),
                elapsed: elapsed, duration: moveDuration
            )
            let point = CGPoint(x: sample.x, y: sample.y)
            guard progress >= 1 else {
                try injector.send(.moved, touch: touch, point: point, in: window, timestamp: now)
                return
            }
            if !finalMoveSent {
                try injector.send(.moved, touch: touch, point: endPoint, in: window, timestamp: now)
                finalMoveSent = true
                finalMoveAt = now
                return
            }
            if now - finalMoveAt < step.holdDuration {
                try injector.send(.moved, touch: touch, point: endPoint, in: window, timestamp: now)
                return
            }
            try injector.send(.ended, touch: touch, point: endPoint, in: window, timestamp: max(now, lastTimestamp))
            let endMach = mach_absolute_time()
            UKPerfTouchTrace.gestureEnded(index: gestureIndex, endMach: endMach)
            displayLink?.invalidate()
            displayLink = nil
            let direction = step.direction
            let result = UKPerfTouchGestureEvidence(
                index: gestureIndex,
                direction: direction.rawValue,
                startMach: startMach,
                endMach: endMach,
                moved: true
            )
            completion?.resume(returning: result)
            completion = nil
        } catch {
            displayLink?.invalidate()
            displayLink = nil
            completion?.resume(throwing: error)
            completion = nil
        }
    }

    private func observeContentBoundary(
        on scroll: UIScrollView,
        direction: UKPerfTouchDirection
    ) {
        guard !hitContentBoundary, scroll.isDragging || scroll.isDecelerating else { return }
        let inset = scroll.adjustedContentInset
        let minimumOffset = -inset.top
        let maximumOffset = max(
            minimumOffset,
            scroll.contentSize.height - scroll.bounds.height + inset.bottom
        )
        hitContentBoundary = UKPerfTouchScrollRest.reachedBoundary(
            offset: scroll.contentOffset.y,
            minimumOffset: minimumOffset,
            maximumOffset: maximumOffset,
            direction: direction,
            isMoving: true
        )
    }

    private func hittablePoint(
        normalizedY: Double,
        horizontalFraction: Double,
        frame: CGRect,
        scroll: UIScrollView,
        window: UIWindow
    ) -> CGPoint? {
        let x = frame.minX + frame.width * horizontalFraction
        let center: Double = 0.5
        for offset in 0...45 {
            let amount = min(1, Double(offset) / 45)
            let fraction = normalizedY + (center - normalizedY) * amount
            let point = CGPoint(x: x, y: frame.minY + frame.height * fraction)
            guard frame.contains(point),
                  let hit = window.hitTest(point, with: nil),
                  hit === scroll || hit.isDescendant(of: scroll)
            else { continue }
            return point
        }
        return nil
    }
}

// MARK: - Private UIKit/IOKit bridge

/// Resolves every private symbol at runtime; there is no linked IOKit or UIKit-private declaration.
@MainActor
private final class UKPerfTouchInjector {
    private typealias PointBool = @convention(c) (AnyObject, Selector, CGPoint, ObjCBool) -> Void
    private typealias Phase = @convention(c) (AnyObject, Selector, Int) -> Void
    private typealias Timestamp = @convention(c) (AnyObject, Selector, TimeInterval) -> Void
    private typealias Object = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
    private typealias BoolValue = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
    private typealias HidEvent = @convention(c) (AnyObject, Selector, OpaquePointer?) -> Void
    private typealias AddTouch = @convention(c) (AnyObject, Selector, AnyObject, ObjCBool) -> Void
    private typealias FingerEventFactory = @convention(c) (
        CFAllocator?, UInt64, UInt32, UInt32, UInt32,
        Float, Float, Float, Float, Float, UInt32, UInt32, UInt32
    ) -> OpaquePointer?

    private let locationSelector = NSSelectorFromString("_setLocationInWindow:resetPrevious:")
    private let phaseSelector = NSSelectorFromString("setPhase:")
    private let timestampSelector = NSSelectorFromString("setTimestamp:")
    private let windowSelector = NSSelectorFromString("setWindow:")
    private let viewSelector = NSSelectorFromString("setView:")
    private let firstTouchSelector = NSSelectorFromString("_setIsFirstTouchForView:")
    private var hidSelector = NSSelectorFromString("_setHIDEvent:")
    private let touchesEventSelector = NSSelectorFromString("_touchesEvent")
    private let touchesEventForWindowSelector = NSSelectorFromString("_touchesEventForWindow:")
    private let clearTouchesSelector = NSSelectorFromString("_clearTouches")
    private let addTouchSelector = NSSelectorFromString("_addTouch:forDelayedDelivery:")
    private let eventTimestampSelectors: [Selector] = [
        NSSelectorFromString("setTimestamp:"),
        NSSelectorFromString("_setTimestamp:"),
    ]
    private let fingerEventFactory: FingerEventFactory

    init() throws {
        let probe = UITouch()
        let hidSelectors: [Selector] = [
            NSSelectorFromString("_setHIDEvent:"),
            NSSelectorFromString("_setHidEvent:"),
        ]
        guard let resolvedHIDSelector = hidSelectors.first(where: { probe.responds(to: $0) }) else {
            throw UKPerfTouchError(
                "private UITouch selector unavailable: _setHIDEvent:/_setHidEvent:; runtime candidates: "
                    + Self.runtimeSelectors(on: probe)
            )
        }
        hidSelector = resolvedHIDSelector
        let selectorNames = [
            locationSelector: "_setLocationInWindow:resetPrevious:",
            phaseSelector: "setPhase:",
            timestampSelector: "setTimestamp:",
            windowSelector: "setWindow:",
            viewSelector: "setView:",
            firstTouchSelector: "_setIsFirstTouchForView:",
            hidSelector: NSStringFromSelector(hidSelector),
        ]
        for (selector, name) in selectorNames where !probe.responds(to: selector) {
            throw UKPerfTouchError(
                "private UITouch selector unavailable: \(name); runtime candidates: "
                    + Self.runtimeSelectors(on: probe)
            )
        }
        guard UIApplication.shared.responds(to: touchesEventSelector)
                || UIApplication.shared.responds(to: touchesEventForWindowSelector) else {
            throw UKPerfTouchError(
                "private UIApplication selector unavailable: "
                    + "_touchesEvent / _touchesEventForWindow:; runtime candidates: "
                    + Self.runtimeSelectors(on: UIApplication.shared)
            )
        }
        let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
        guard let symbol = dlsym(
            handle ?? UnsafeMutableRawPointer(bitPattern: -2),
            "IOHIDEventCreateDigitizerFingerEvent"
        ) else {
            throw UKPerfTouchError(
                "dlsym unavailable: IOHIDEventCreateDigitizerFingerEvent; "
                    + (String(cString: dlerror()) )
            )
        }
        fingerEventFactory = unsafeBitCast(symbol, to: FingerEventFactory.self)
    }

    func send(_ phase: UITouch.Phase, touch: UITouch, point: CGPoint, in window: UIWindow,
              timestamp: TimeInterval) throws {
        let eventValue = UIApplication.shared
            .perform(touchesEventSelector)?.takeUnretainedValue()
            ?? UIApplication.shared
                .perform(touchesEventForWindowSelector, with: window)?.takeUnretainedValue()
        guard let event = eventValue as? UIEvent else {
            throw UKPerfTouchError(
                "UIApplication._touchesEvent / _touchesEventForWindow: returned no UIEvent"
            )
        }
        guard event.responds(to: clearTouchesSelector), event.responds(to: addTouchSelector) else {
            throw UKPerfTouchError(
                "private UIEvent selector unavailable: _clearTouches / "
                    + "_addTouch:forDelayedDelivery:; runtime candidates: "
                    + Self.runtimeSelectors(on: event)
            )
        }
        _ = event.perform(clearTouchesSelector)
        guard let eventTimestampSelector = eventTimestampSelectors.first(
            where: { event.responds(to: $0) }
        ) else {
            throw UKPerfTouchError(
                "private UIEvent selector unavailable: setTimestamp: / _setTimestamp:; "
                    + "runtime candidates: \(Self.runtimeSelectors(on: event))"
            )
        }
        call(event, eventTimestampSelector, timestamp, as: Timestamp.self)
        let reset = phase == .began ? ObjCBool(true) : ObjCBool(false)
        call(touch, locationSelector, point, reset, as: PointBool.self)
        call(touch, timestampSelector, timestamp, as: Timestamp.self)
        call(touch, phaseSelector, phase.rawValue, as: Phase.self)
        call(touch, windowSelector, window, as: Object.self)
        if phase == .began {
            let view = window.hitTest(point, with: event) ?? window
            call(touch, viewSelector, view, as: Object.self)
        }
        call(touch, firstTouchSelector, ObjCBool(phase == .began), as: BoolValue.self)

        let bounds = window.screen.bounds
        let hidEvent = fingerEventFactory(
            kCFAllocatorDefault,
            mach_absolute_time(),
            0,
            1,
            0b111,
            Float(point.x / bounds.width),
            Float(point.y / bounds.height),
            0,
            phase == .ended ? 0 : 1,
            0,
            phase == .ended ? 0 : 1,
            phase == .ended ? 0 : 1,
            0
        )
        guard let hidEvent else {
            throw UKPerfTouchError("IOHIDEventCreateDigitizerFingerEvent returned null")
        }
        call(touch, hidSelector, hidEvent, as: HidEvent.self)
        call(event, addTouchSelector, touch, ObjCBool(false), as: AddTouch.self)
        UIApplication.shared.sendEvent(event)
        Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(hidEvent)).release()
        if phase == .ended {
            _ = event.perform(clearTouchesSelector)
        }
    }

    private func call<T>(_ object: AnyObject, _ selector: Selector, _ argument: AnyObject?,
                         as type: T.Type) {
        let function = unsafeBitCast(object.method(for: selector), to: T.self)
        let body = unsafeBitCast(function, to: Object.self)
        body(object, selector, argument)
    }

    private func call<T>(_ object: AnyObject, _ selector: Selector, _ first: Any,
                         _ second: Any, as type: T.Type) {
        let function = unsafeBitCast(object.method(for: selector), to: T.self)
        let body = unsafeBitCast(function, to: PointBool.self)
        body(object, selector, unsafeBitCast(first, to: CGPoint.self), unsafeBitCast(second, to: ObjCBool.self))
    }

    private func call<T>(_ object: AnyObject, _ selector: Selector, _ argument: Int, as type: T.Type) {
        let function = unsafeBitCast(object.method(for: selector), to: T.self)
        let body = unsafeBitCast(function, to: Phase.self)
        body(object, selector, argument)
    }

    private func call<T>(_ object: AnyObject, _ selector: Selector, _ argument: TimeInterval, as type: T.Type) {
        let function = unsafeBitCast(object.method(for: selector), to: T.self)
        let body = unsafeBitCast(function, to: Timestamp.self)
        body(object, selector, argument)
    }

    private func call<T>(_ object: AnyObject, _ selector: Selector, _ argument: ObjCBool, as type: T.Type) {
        let function = unsafeBitCast(object.method(for: selector), to: T.self)
        let body = unsafeBitCast(function, to: BoolValue.self)
        body(object, selector, argument)
    }

    private func call<T>(_ object: AnyObject, _ selector: Selector, _ argument: OpaquePointer, as type: T.Type) {
        let function = unsafeBitCast(object.method(for: selector), to: T.self)
        let body = unsafeBitCast(function, to: HidEvent.self)
        body(object, selector, argument)
    }

    private func call<T>(
        _ object: AnyObject, _ selector: Selector, _ touch: AnyObject, _ delayed: ObjCBool, as type: T.Type
    ) {
        let function = unsafeBitCast(object.method(for: selector), to: T.self)
        let body = unsafeBitCast(function, to: AddTouch.self)
        body(object, selector, touch, delayed)
    }

    private static func runtimeSelectors(on object: AnyObject) -> String {
        var current = object_getClass(object)
        var values: [String] = []
        while let type = current, values.count < 80 {
            var count: UInt32 = 0
            if let methods = class_copyMethodList(type, &count) {
                values.append(contentsOf: (0..<Int(count)).map {
                    String(cString: sel_getName(method_getName(methods[$0])))
                }.filter {
                    let value = $0.lowercased()
                    return value.contains("hid") || value.contains("event")
                        || value.contains("location") || value.contains("touch")
                        || value.contains("phase") || value.contains("timestamp")
                })
                free(methods)
            }
            current = class_getSuperclass(type)
        }
        return values.sorted().joined(separator: ",")
    }

}

// MARK: - Receipts and diagnostics

struct UKPerfTouchGestureEvidence: Encodable {
    let index: Int
    let direction: String
    let startMach: UInt64
    let endMach: UInt64
    let moved: Bool

    enum CodingKeys: String, CodingKey {
        case index, direction, moved
        case startMach = "start_mach"
        case endMach = "end_mach"
    }
}

struct UKPerfTouchCondition: Encodable {
    let thermal: Int
    let lowPower: Bool
    let maximumFramesPerSecond: Int
    let duoPose: String

    var perfPoseCode: Int32 {
        switch duoPose {
        case "folded": 1
        case "unfolded": 2
        case "partiallyFolded": 3
        default: 0
        }
    }

    @MainActor static func current(in root: UKRootViewController) -> Self {
        Self(
            thermal: ProcessInfo.processInfo.thermalState.rawValue,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            maximumFramesPerSecond: root.view.window?.screen.maximumFramesPerSecond ?? 0,
            duoPose: String(describing: root.layout.pose)
        )
    }

    enum CodingKeys: String, CodingKey {
        case thermal
        case lowPower = "low_power"
        case maximumFramesPerSecond = "maximum_frames_per_second"
        case duoPose = "duo_pose"
    }
}

struct UKPerfTouchReceipt: Encodable {
    let version = 2
    let page: String
    let gestures: [UKPerfTouchGestureEvidence]
    let conditions: [UKPerfTouchCondition]
}

enum UKPerfTouchTrace {
    private static let log = OSLog(
        subsystem: "com.sfenton.fst.page-scroll", category: .dynamicTracing
    )

    @MainActor
    static func event(_ name: StaticString, line: String) {
        os_signpost(.event, log: log, name: name)
        write(line)
    }

    @MainActor
    static func transitionBegan(
        kind: String,
        index: Int,
        condition: UKPerfTouchCondition
    ) {
        os_signpost(
            .begin, log: log, name: "PerfTransition",
            "kind=%{public}d index=%{public}d thermal=%{public}d low_power=%{public}d maximum_fps=%{public}d pose=%{public}d",
            Self.transitionKindCode(kind),
            Int32(index),
            Int32(condition.thermal),
            condition.lowPower ? Int32(1) : Int32(0),
            Int32(condition.maximumFramesPerSecond),
            condition.perfPoseCode
        )
    }

    @MainActor
    static func transitionEnded(kind: String, index: Int) {
        os_signpost(
            .end, log: log, name: "PerfTransition",
            "kind=%{public}d index=%{public}d",
            Self.transitionKindCode(kind), Int32(index)
        )
    }

    private static func transitionKindCode(_ kind: String) -> Int32 {
        switch kind {
        case "sheet-cycle": 1
        case "toggle-cycle": 2
        case "subpage-cycle": 3
        default: 0
        }
    }

    @MainActor
    static func suggestionsBatchAppend(
        addedHeight: CGFloat,
        remainingHeight: CGFloat,
        releaseVelocityPointsPerSecond: CGFloat
    ) {
        os_signpost(
            .event, log: log, name: "PerfSuggestionsBatchAppend",
            "added_height=%{public}d remaining=%{public}d velocity=%{public}d",
            Int32(addedHeight.rounded()),
            Int32(remainingHeight.rounded()),
            Int32(releaseVelocityPointsPerSecond.rounded())
        )
        write(
            "FST_PERF_SUGGESTIONS_BATCH_APPEND perf-batch-append "
                + "added_height=\(Int(addedHeight.rounded())) "
                + "remaining=\(Int(remainingHeight.rounded())) "
                + "velocity=\(Int(releaseVelocityPointsPerSecond.rounded()))"
        )
    }

    @MainActor
    static func suggestionsClaim(reason: String, remainingHeight: CGFloat, runway: CGFloat) {
        suggestionsClaim(
            reason: reason,
            reasonCode: 0,
            remainingHeight: remainingHeight,
            runway: runway
        )
    }

    @MainActor
    static func suggestionsClaim(
        reason: String,
        reasonCode: Int32,
        remainingHeight: CGFloat,
        runway: CGFloat
    ) {
        os_signpost(
            .event, log: log, name: "PerfSuggestionsClaim",
            "reason=%{public}d remaining=%{public}d runway=%{public}d",
            reasonCode,
            Int32(remainingHeight.rounded()),
            Int32(runway.rounded())
        )
        write(
            "FST_PERF_SUGGESTIONS_CLAIM perf-suggestions-claim reason=\(reason) "
                + "remaining=\(Int(remainingHeight.rounded())) runway=\(Int(runway.rounded()))"
        )
    }

    @MainActor
    static func suggestionsBoundaryWithMore(index: Int) {
        os_signpost(
            .event, log: log, name: "PerfSuggestionsBoundaryWithMore",
            "index=%{public}d", Int32(index)
        )
    }

    @MainActor
    static func suggestionsLoadMoreFooter() {
        os_signpost(.event, log: log, name: "PerfSuggestionsLoadMoreFooter")
    }

    @MainActor
    static func rangeWaitSatisfied(
        index: Int,
        waitedMilliseconds: Int,
        requiredPoints: Double
    ) {
        os_signpost(
            .event, log: log, name: "PerfDeepForwardRangeWaitSatisfied",
            "index=%{public}d waited_ms=%{public}d required=%{public}d",
            Int32(index),
            Int32(clamping: waitedMilliseconds),
            Int32(requiredPoints.rounded())
        )
        write(
            "FST_PERF_RANGE_WAIT_SATISFIED index=\(index) "
                + "waited_ms=\(waitedMilliseconds) required=\(Int(requiredPoints.rounded()))"
        )
    }

    @MainActor
    static func rangeWaitTimedOut(index: Int, requiredPoints: Double, availablePoints: Double) {
        os_signpost(
            .event, log: log, name: "PerfDeepForwardRangeWaitTimeout",
            "index=%{public}d required=%{public}d available=%{public}d",
            Int32(index),
            Int32(requiredPoints.rounded()),
            Int32(availablePoints.rounded())
        )
        write(
            "FST_PERF_RANGE_WAIT_TIMEOUT index=\(index) "
                + "required=\(Int(requiredPoints.rounded())) "
                + "available=\(Int(availablePoints.rounded()))"
        )
    }

    @MainActor
    static func rangeWaitSkipped(index: Int, requiredPoints: Double, availablePoints: Double) {
        os_signpost(
            .event, log: log, name: "PerfDeepForwardRangeWaitSkipped",
            "index=%{public}d required=%{public}d available=%{public}d",
            Int32(index),
            Int32(requiredPoints.rounded()),
            Int32(availablePoints.rounded())
        )
        write(
            "FST_PERF_RANGE_WAIT_SKIPPED index=\(index) "
                + "required=\(Int(requiredPoints.rounded())) "
                + "available=\(Int(availablePoints.rounded()))"
        )
    }

    @MainActor
    static func rangePrimed(index: Int, beforeMaximum: CGFloat, afterMaximum: CGFloat) {
        let before = Int32(clamping: Int(beforeMaximum.rounded()))
        let after = Int32(clamping: Int(afterMaximum.rounded()))
        os_signpost(
            .event, log: log, name: "PerfRangePrimed",
            "index=%{public}d before=%{public}d after=%{public}d",
            Int32(index),
            before,
            after
        )
        write(
            "FST_PERF_RANGE_PRIMED perf-range-primed index=\(index) "
                + "before=\(before) after=\(after)"
        )
    }

    @MainActor
    static func readinessSatisfied(
        page: Int32,
        waitedMilliseconds: Int,
        scrollable: Bool
    ) {
        let waited = Int32(clamping: waitedMilliseconds)
        os_signpost(
            .event, log: log, name: "PerfDriverReadinessSatisfied",
            "page=%{public}d waited_ms=%{public}d scrollable=%{public}d",
            page,
            waited,
            scrollable ? Int32(1) : Int32(0)
        )
        write(
            "FST_PERF_DRIVER_READINESS_SATISFIED page=\(page) "
                + "waited_ms=\(waitedMilliseconds) scrollable=\(scrollable ? 1 : 0)"
        )
    }

    @MainActor
    static func readinessTimedOut(
        page: Int32,
        stage: UKPerfTouchReadinessPolicy.Stage,
        waitedMilliseconds: Int
    ) {
        let waited = Int32(clamping: waitedMilliseconds)
        os_signpost(
            .event, log: log, name: "PerfDriverReadinessTimeout",
            "page=%{public}d stage=%{public}d waited_ms=%{public}d",
            page,
            Int32(stage.rawValue),
            waited
        )
        write(
            "FST_PERF_DRIVER_READINESS_TIMEOUT page=\(page) "
                + "stage=\(stage.name) waited_ms=\(waitedMilliseconds)"
        )
    }

    @MainActor
    fileprivate static func notApplicable(
        page: Int32,
        reason: UKPerfTouchNotApplicable.Reason
    ) {
        os_signpost(
            .event, log: log, name: "PerfDriverNotApplicable",
            "page=%{public}d reason=%{public}d guidance=%{public}d",
            page, reason.rawValue, reason.guidanceCode
        )
        write(
            "FST_PERF_DRIVER_NOT_APPLICABLE page=\(page) "
                + "reason=\(reason.name) "
                + "guidance=\(reason.guidance)"
        )
    }

    @MainActor
    static func driverResetWaitTimedOut(index: Int, waitedMilliseconds: Int) {
        let waited = Int32(clamping: waitedMilliseconds)
        os_signpost(
            .event, log: log, name: "PerfDriverResetWaitTimeout",
            "index=%{public}d waited_ms=%{public}d",
            Int32(index),
            waited
        )
        write(
            "FST_PERF_DRIVER_RESET_WAIT_TIMEOUT "
                + "perf-driver-reset-wait-timeout index=\(index) waited_ms=\(waitedMilliseconds)"
        )
    }

    @MainActor
    static func driverReset(
        index: Int,
        fromOffset: CGFloat,
        toOffset: CGFloat,
        waitedMilliseconds: Int,
        timedOut: Bool
    ) {
        let from = Int32(clamping: Int(fromOffset.rounded()))
        let to = Int32(clamping: Int(toOffset.rounded()))
        let waited = Int32(clamping: waitedMilliseconds)
        os_signpost(
            .event, log: log, name: "PerfDriverReset",
            "index=%{public}d from_offset=%{public}d to_offset=%{public}d waited_ms=%{public}d timed_out=%{public}d",
            Int32(index),
            from,
            to,
            waited,
            timedOut ? Int32(1) : Int32(0)
        )
        write(
            "FST_PERF_DRIVER_RESET perf-driver-reset index=\(index) "
                + "from_offset=\(from) to_offset=\(to) waited_ms=\(waitedMilliseconds) "
                + "timed_out=\(timedOut ? 1 : 0)"
        )
    }

    @MainActor
    static func receipt(_ receipt: UKPerfTouchReceipt) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(receipt), let json = String(data: data, encoding: .utf8) else {
            fail("receipt encoding failed")
            exit(EX_SOFTWARE)
        }
        write("FST_PERF_RECEIPT \(json)")
    }

    @MainActor
    static func gestureBegan(
        index: Int,
        direction: UKPerfTouchDirection,
        startMach: UInt64,
        condition: UKPerfTouchCondition
    ) {
        os_signpost(
            .event, log: log, name: "PerfTouchGestureBegan",
            "index=%{public}d direction=%{public}d start_mach=%{public}llu thermal=%{public}d low_power=%{public}d maximum_fps=%{public}d pose=%{public}d",
            Int32(index),
            direction == .forward ? Int32(1) : Int32(-1),
            startMach,
            Int32(condition.thermal),
            condition.lowPower ? 1 : 0,
            Int32(condition.maximumFramesPerSecond),
            condition.perfPoseCode
        )
    }

    @MainActor
    static func gestureEnded(index: Int, endMach: UInt64) {
        os_signpost(
            .event, log: log, name: "PerfTouchGestureEnded",
            "index=%{public}d end_mach=%{public}llu", Int32(index), endMach
        )
    }

    @MainActor
    static func moveStarted(index: Int) {
        os_signpost(
            .event, log: log, name: "PerfTouchMoveStarted",
            "index=%{public}d", Int32(index)
        )
    }

    @MainActor
    fileprivate static func fail(_ message: String) {
        let normalized = String(
            message.replacingOccurrences(of: "\n", with: " ").prefix(512)
        )
        normalized.withCString { pointer in
            os_signpost(
                .event, log: log, name: "PerfFailed",
                "message=%{public}s", pointer
            )
        }
        write("FST_PERF_DRIVER_ERROR \(normalized)")
    }

    @MainActor
    private static func write(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
        fflush(stdout)
    }
}

@MainActor
private final class UKPerfNextFrame: NSObject {
    private var link: CADisplayLink?
    private var continuation: CheckedContinuation<Void, Never>?

    static func wait() async {
        await withCheckedContinuation { continuation in
            let waiter = UKPerfNextFrame(continuation)
            waiter.link?.isPaused = false
        }
    }

    private init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(fired))
        link.add(to: .main, forMode: .common)
        link.isPaused = false
        self.link = link
    }

    @objc private func fired() {
        link?.invalidate()
        link = nil
        continuation?.resume()
        continuation = nil
    }
}

private struct UKPerfTouchError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private struct UKPerfTouchNotApplicable: Error {
    enum Reason: Int32 {
        case sheetFitsNoScrollRange = 1
        case deepFlickRangeInsufficient = 2

        var name: String {
            switch self {
            case .sheetFitsNoScrollRange: "sheet-fits-no-scroll-range"
            case .deepFlickRangeInsufficient: "deep-flicks-range-insufficient"
            }
        }

        var guidance: String {
            switch self {
            case .sheetFitsNoScrollRange:
                "measure-at-ax3-and-gate-transitions-at-default-size"
            case .deepFlickRangeInsufficient:
                "use-sized-scroll-plan-or-transition-workload"
            }
        }

        var guidanceCode: Int32 {
            rawValue
        }
    }

    let page: Int32
    let reason: Reason
}
#endif
