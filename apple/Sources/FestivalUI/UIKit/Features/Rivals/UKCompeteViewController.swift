#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Compete

/// `/compete`: the hub combining Leaderboards and Rivals (``CompeteScreen``). The whole page
/// loads behind one spinner (``CompeteHubModel``), then its headers and cards fade in on one
/// stagger: a Leaderboards section (a Top 5 preview per ranking scope, the player's own row
/// under it when they rank lower) and a Rivals section (one rivals card per scope). Wide
/// landscape windows pair each section's cards row-major below a full-width heading; the
/// shared hinge-aware grid splits at an active Duo fold and at the free midpoint when flat.
///
/// The Duo dual-source layout (``CompeteDualSource``) is shelved with ``DualSourcePolicy``, so
/// this page only draws the stacked and side-by-side hubs.
final class UKCompeteViewController: UKRivalsPageViewController {
    private let model = CompeteHubModel()
    private var gate: UKReloadGate?
    private var key: CompetePageLoadKey?
    private var revealed = false
    private var preparing = false
    private var prepared = false
    private var pendingCards: [() -> Void] = []
    private var entrances: [(UIView, Int)] = []
    private var initialLinks: (UIView, UIView)?
    private var cardGrids: [UKProfileColumnGrid] = []
    private var syncObserver: UKSyncRefreshObserver?
    private var sections = UKInPlaceStackReconciler<String>()
    private var leaderboardCards = UKInPlaceStackReconciler<RankingScope>()
    private var rivalCards = UKInPlaceStackReconciler<RankingScope>()
    private var leaderboardGrid: UKProfileColumnGrid?
    private var rivalGrid: UKProfileColumnGrid?
    private var mounted = false
    private var lastRenderedKey: CompetePageLoadKey?
    private weak var failureStatus: UIView?

    override var columnInsets: (top: CGFloat, bottom: CGFloat) { (12, BottomChromeSpacing.pageEndGap) }
    override var columnSpacing: CGFloat { 24 }

    /// Creates the page.
    ///
    /// - Parameter context: The context it was created in.
    override init(context: UKContext) {
        super.init(context: context)
        ukSetPageTitle("Compete", role: .root)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var settingsSignature: AnyHashable { UKRivalsInstruments.visible() }

    override func build() {
        mounted = false
        leaderboardGrid = nil
        rivalGrid = nil
        lastRenderedKey = nil
        sections = UKInPlaceStackReconciler()
        leaderboardCards = UKInPlaceStackReconciler()
        rivalCards = UKInPlaceStackReconciler()
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.publication, .selectedPlayerScores, .selectedBandScores, .offlineData], view: view) { [weak self] in
            guard let self, let key = self.key else { return false }
            if !self.revealed {
                guard let issue = self.model.fullPageIssue(for: key), issue == .offline || issue.isOfflineUnavailable else { return false }
            }
            self.runTask { [weak self] in
                guard let self else { return }
                await self.model.refreshInPlace(session: self.session)
                self.render(background: true)
                if self.model.fullPageIssue(for: key) == nil { self.loadSettled() }
            }
            return true
        }
        guard session.selectedPlayer != nil else {
            gate = nil
            showChooseProfile()
            return
        }

        makeQuickLinks()
        let key = CompetePageLoadKey(instruments: UKRivalsInstruments.visible(), session: session)
        self.key = key
        revealed = false
        preparing = false
        prepared = false
        entrances = []
        pendingCards = []
        initialLinks = nil
        let gate = UKReloadGate(
            key: key, isLoading: true, spinnerLabel: "Loading Compete", spinnerIdentifier: "fst.compete.loading"
        )
        self.gate = gate
        gate.onReveal = { [weak self] in self?.revealPage() }
        showFill(gate, edgeToEdge: true)
        scrollView.isHidden = true
        placeScrollView(in: gate.contentView)
        let model = model
        let session = session
        runTask { [weak self] in
            await model.load(key, session: session)
            guard !Task.isCancelled, self?.gate === gate else { return }
            self?.loadSettled()
        }
        var observed: CompeteLoadProgress?
        observations.observe { [weak self, weak gate] in
            guard let self, let gate, self.gate === gate else { return }
            let progress = self.model.progress(for: key)
            guard observed != progress else { return }
            observed = progress
            let loading = !progress.isReady
            if self.revealed {
                gate.update(key: key, isLoading: loading)
                if !loading { self.render() }
            } else {
                self.loadSettled()
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncObserver?.viewWillAppear()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        prepareCardGrids()
    }

    private func loadSettled() {
        guard let key, let gate else { return }
        let loading = model.isLoading(for: key)
        if !loading, model.fullPageIssue(for: key) != nil {
            render()
            gate.update(key: key, isLoading: false)
            return
        }
        guard !loading, !revealed, !key.scopes.isEmpty else {
            gate.update(key: key, isLoading: loading)
            return
        }
        guard !preparing, !prepared else { return }
        preparing = true
        runTask { [weak self] in
            let frame = UKOpeningFrame()
            await frame.next()
            guard let self, self.gate === gate, !Task.isCancelled else { return }
            render()
            let cards = pendingCards
            pendingCards = []
            for card in cards {
                await frame.next()
                guard !Task.isCancelled, self.gate === gate else { return }
                card()
            }
            preparing = false
            prepared = true
            gate.update(key: key, isLoading: false)
        }
    }

    private func revealPage() {
        revealed = true
        if prepared, let initialLinks {
            prepared = false
            self.initialLinks = nil
            publishSections(initialLinks.0, initialLinks.1)
            for (view, index) in entrances { UKFadeIn.fadeIn(view, staggerIndex: index) }
            entrances.removeAll()
        } else {
            render()
        }
        syncObserver?.flushIfNeeded()
    }

    private func retry() {
        guard let key else { return }
        let model = model
        let session = session
        runTask { await model.load(key, session: session) }
    }

    // MARK: Render

    private func render(background: Bool = false) {
        guard let key else { return }
        let reconcile = background && mounted && lastRenderedKey == key
        if !reconcile {
            clearScrollReflowAnchors()
            cardGrids = []
            clearQuickLinks()
        }
        if let issue = model.fullPageIssue(for: key) {
            guard !background || !mounted else { return }
            // Web: every leaderboard failing shows one page-wide error.
            scrollView.isHidden = true
            failureStatus?.removeFromSuperview()
            let status = UKServiceStatusView(issue, title: "Compete unavailable", scope: "compete", retry: { [weak self] in self?.retry() }, navigator: context.navigator)
            status.translatesAutoresizingMaskIntoConstraints = false
            gate?.contentView.addSubview(status)
            status.ukPin(to: gate!.contentView)
            failureStatus = status
            return
        }
        failureStatus?.removeFromSuperview()
        failureStatus = nil
        scrollView.isHidden = false
        needsInitialOffset = !revealed && !mounted
        if reconcile {
            updateSectionCards(key)
            return
        }
        let leaderboards = leaderboardsSection(key)
        let rivals = rivalsSection(key)
        sections.reconcile(["leaderboards", "rivals"], in: column, make: { $0 == "leaderboards" ? leaderboards : rivals },
                           update: { _, _ in }, motion: .resolve(reason: .initialLoad, hasLoadedContent: false, reduceMotion: true,
                               stillBackground: false, keepFades: false, fadeInEnabled: false))
        mounted = true
        lastRenderedKey = key
        if preparing { initialLinks = (leaderboards, rivals) } else { publishSections(leaderboards, rivals) }
        prepareCardGrids()
    }

    private func updateSectionCards(_ key: CompetePageLoadKey) {
        let motion = InPlaceRefreshMotion.resolve(reason: .backgroundSync, hasLoadedContent: true,
            reduceMotion: UKAccessibility.reduceMotion, stillBackground: DebugAnimationOverride.stillBackground,
            keepFades: DebugAnimationOverride.keepFades, fadeInEnabled: UKFadeIn.isEnabled)
        if let grid = leaderboardGrid {
            for (scope, view) in zip(key.scopes, grid.cellViews) where leaderboardCards.view(for: scope) == nil {
                leaderboardCards.remember(scope, view: view)
            }
            leaderboardCards.reconcile(key.scopes, in: grid.reconcileStack, make: { scope in
                self.leaderboardCard(scope: scope, index: 0)
            }, update: { scope, view in
                guard let host = view as? UKCompeteLeaderboardHost else { return }
                host.update(self.leaderboardBody(scope: scope))
            }, motion: motion)
            grid.setCells(key.scopes.compactMap { leaderboardCards.view(for: $0) })
        }
        if let grid = rivalGrid {
            for (scope, view) in zip(key.scopes, grid.cellViews) where rivalCards.view(for: scope) == nil {
                rivalCards.remember(scope, view: view)
            }
            rivalCards.reconcile(key.scopes, in: grid.reconcileStack, make: { scope in
                self.rivalCard(scope: scope, index: 0)
            }, update: { scope, view in
                guard let card = view as? UKCompeteRivalHost else { return }
                card.update(scope: scope, state: self.model.rivals[scope] ?? .loading, context: self.context)
            }, motion: motion)
            grid.setCells(key.scopes.compactMap { rivalCards.view(for: $0) })
        }
    }

    private func publishSections(_ leaderboards: UIView, _ rivals: UIView) {
        registerQuickLink(QuickLinkSection(id: "leaderboards", title: "Leaderboards", icon: .system("trophy.fill")), view: leaderboards)
        registerQuickLink(QuickLinkSection(id: "rivals", title: "Rivals", icon: .system("person.2.fill")), view: rivals)
    }

    private func enter(_ view: UIView, index: Int) {
        if preparing { entrances.append((view, index)) } else if !revealed { UKFadeIn.fadeIn(view, staggerIndex: index) }
    }

    private func sectionHeader(_ title: String, index: Int) -> UIView {
        let header = UKSectionHeaderView(title, hingeProvider: { [weak self] in self?.ukLayout.splitHinge })
        let padded = UKProfileInset(header, horizontal: 16)
        enter(padded, index: index)
        return padded
    }

    private func leaderboardsSection(_ key: CompetePageLoadKey) -> UIView {
        var views = [sectionHeader("Leaderboards", index: 0)]
        if key.instruments.isEmpty {
            let note = UKFootnoteLabel("Enable at least one instrument in Settings to see leaderboards.").ukPadded()
            views.append(note)
            UKFadeIn.fadeIn(note, staggerIndex: 1)
        } else {
            let cards = key.scopes.enumerated().map { index, scope -> UIView in
                guard preparing else { return leaderboardCard(scope: scope, index: 1 + index) }
                let slot = leaderboardCard(scope: scope, index: 1 + index)
                pendingCards.append { [weak self] in
                    guard let self, let host = slot as? UKCompeteLeaderboardHost else { return }
                    host.update(self.leaderboardBody(scope: scope))
                }
                return slot
            }
            let grid = cardGrid(cards)
            leaderboardGrid = grid
            views.append(grid)
        }
        return UKProfileSection(views, spacing: 12)
    }

    private func rivalsSection(_ key: CompetePageLoadKey) -> UIView {
        let header = key.scopes.count + 1
        var views = [sectionHeader("Rivals", index: header)]
        if key.instruments.isEmpty {
            let note = UKFootnoteLabel("Enable at least one instrument in Settings to see rivals.").ukPadded()
            views.append(note)
            UKFadeIn.fadeIn(note, staggerIndex: header + 1)
        } else {
            let cards = key.scopes.enumerated().compactMap { offset, scope -> UIView? in
                let make = { [weak self] () -> UIView? in
                    guard let self else { return nil }
                    return self.rivalCard(scope: scope, index: header + 1 + offset)
                }
                guard preparing else { return make() }
                return make()
            }
            let grid = cardGrid(cards)
            rivalGrid = grid
            views.append(grid)
        }
        return UKProfileSection(views, spacing: 12)
    }

    private func cardGrid(_ cards: [UIView]) -> UKProfileColumnGrid {
        let grid = UKProfileColumnGrid(columns: .fixed(1), spacing: WideColumns.spacing, rowSpacing: 12)
        grid.layoutProvider = { [weak self] in self?.ukLayout ?? .standardPhone }
        grid.setCells(cards)
        cardGrids.append(grid)
        return grid
    }

    private func rivalCard(scope: RankingScope, index: Int) -> UIView {
        let card = UKCompeteRivalHost(scope: scope, state: model.rivals[scope] ?? .loading, context: context) { [weak self] in self?.retry() }
        let identifier = "fst.compete.rival-card.\(scope.id)"
        card.ukContain(identifier: identifier)
        registerScrollReflowAnchor(identifier, view: card)
        enter(card, index: index)
        return card
    }

    private func prepareCardGrids() {
        let width = pageColumnWidth
        guard width > 0 else { return }
        let accessibilitySize = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let columns = accessibilitySize || ukIsNarrowedBySplit
            ? 1
            : WideColumns.count(layout: ukLayout, width: width)
        for grid in cardGrids where grid.columns != .fixed(columns) {
            grid.columns = .fixed(columns)
        }
        column.arrangedSubviews.forEach { $0.ukPrepare(width: width) }
    }

    // MARK: Leaderboard preview card

    private func isSelected(_ accountId: String) -> Bool {
        guard let selected = session.selectedPlayer?.accountId else { return false }
        return selected.caseInsensitiveCompare(accountId) == .orderedSame
    }

    private func fullBoardRoute(_ scope: RankingScope) -> AppRoute {
        switch scope {
        case let .instrument(instrument): .fullRankings(instrument: instrument, rankBy: CompetePreviewSpotlight.metric.rawValue)
        case let .combo(combo): .fullComboRankings(combo: combo, rankBy: CompetePreviewSpotlight.metric.rawValue)
        }
    }

    private func leaderboardCard(scope: RankingScope, index: Int) -> UIView {
        let header = UKInstrumentSectionHeaderView(scope: scope)
        let body = leaderboardBody(scope: scope)
        let padded = UKCompeteLeaderboardHost(header: header, body: body)
        let identifier = "fst.compete.leaderboard-card.\(scope.id)"
        padded.ukContain(identifier: identifier)
        registerScrollReflowAnchor(identifier, view: padded)
        enter(padded, index: index)
        return padded
    }

    private func leaderboardBody(scope: RankingScope) -> UIView {
        let state = model.boards[scope] ?? .loading
        let body: UIView
        switch state {
        case .loading:
            // Not reached: the page gate shows one spinner until every read settles.
            body = UIView()
        case let .failed(issue):
            body = noteCard(UKServiceStatusInlineView(issue, scope: "compete.\(scope.id)") { [weak self] in self?.retry() })
        case let .loaded(payload) where payload.rankings.entries.isEmpty:
            body = noteCard(UKFootnoteLabel("No ranked \(scope.label) players yet."))
        case let .loaded(payload):
            body = boardCard(scope: scope, payload: payload)
        }
        return body
    }

    private func noteCard(_ content: UIView) -> UIView {
        let card = UKCardView(cornerRadius: 12)
        card.embed(content, insets: UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14))
        return card
    }

    private func boardCard(scope: RankingScope, payload: RankingsPayload) -> UIView {
        let spotlight = model.spotlights[scope]
        let entries = payload.rankings.entries
        let cardRows = entries + (spotlight.map { [$0] } ?? [])
        let metric = CompetePreviewSpotlight.metric
        let columns = LeaderboardRowColumns.rankings(cardRows, metric: metric)
        let names = cardRows.map { RankingRowName(name: AccountRankingRow.displayName($0), emphasized: isSelected($0.accountId)) }
        let group = UKGroupSectionView(rows: .flush(separatorInset: UKLeaderboardMetrics.horizontalPadding))
        var contents: [UKRankingRowView] = []
        func makeContent(_ model: UKRankingRowView.Model) -> UKRankingRowView {
            let content = UKRankingRowView()
            content.apply(model)
            contents.append(content)
            return content
        }
        var rows: [UIView] = entries.map { entry in
            let selected = isSelected(entry.accountId)
            let content = makeContent(UKRankingRowModels.account(entry: entry, metric: metric, isSelected: selected, columns: columns))
            return UKCardRowControl(content: content, selectedBand: selected, onTap: entry.hasAccount ? { [weak navigator = context.navigator] in
                navigator?.selectDetail(AccountRankingRow.route(entry))
            } : nil)
        }
        if let spotlight {
            var spotlightModel = UKRankingRowModels.account(entry: spotlight, metric: metric, isSelected: true, columns: columns, opensProfile: false)
            spotlightModel.identifier = "fst.compete.leaderboard-card.\(scope.id).spotlight"
            spotlightModel.opensSomething = true
            spotlightModel.spokenOverride = CompetePreviewSpotlight.action(for: spotlight)
                .footerLabel(for: .player, rank: spotlight.rank(for: metric))
            let content = makeContent(spotlightModel)
            rows.append(UKCardRowControl(content: content, selectedBand: true, onTap: { [weak navigator = context.navigator] in
                navigator?.selectDetail(CompetePreviewSpotlight.route(for: spotlight, scope: scope))
            }))
        }
        group.setRows(rows)
        group.observeWidth { [contents] width, traits in
            let fitted = UKRankingRowModels.fittingSongs(
                columns, names: names, sectionWidth: width, rowInset: 0, pageColumns: 1, traits: traits
            )
            contents.forEach { $0.applyColumns(fitted) }
        }
        group.setAction(UKPurpleActionButton(
            title: ViewAllCta.viewFullLeaderboard, card: scope.label,
            identifier: "fst.compete.leaderboard-card.\(scope.id).view-all"
        ) { [weak navigator = context.navigator, route = fullBoardRoute(scope)] in navigator?.selectDetail(route) })
        return group
    }
}

/// A retained leaderboard card; only its data body changes on a silent refresh.
private final class UKCompeteLeaderboardHost: UIView {
    private let stack = UIStackView()
    init(header: UIView, body: UIView) {
        super.init(frame: .zero)
        stack.axis = .vertical
        stack.spacing = 8
        stack.addArrangedSubview(header)
        stack.addArrangedSubview(body)
        ukPin(stack, insets: UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func update(_ body: UIView) {
        guard let old = stack.arrangedSubviews.last else { return }
        stack.removeArrangedSubview(old); old.removeFromSuperview(); stack.addArrangedSubview(body)
    }
}

/// A retained rivals card and its stable header, with a replaceable data body.
private final class UKCompeteRivalHost: UIView {
    private enum Key: Equatable {
        case loading(RankingScope)
        case failed(RankingScope, String)
        case loaded(RankingScope, RivalsListResponse)
    }
    private var current: UIView?
    private var key: Key?
    private let retry: () -> Void
    init(scope: RankingScope, state: RivalsLoadState<RivalsListResponse>, context: UKContext, retry: @escaping () -> Void) {
        self.retry = retry
        super.init(frame: .zero)
        update(scope: scope, state: state, context: context)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func update(scope: RankingScope, state: RivalsLoadState<RivalsListResponse>, context: UKContext) {
        let signature: Key
        switch state {
        case .loading: signature = .loading(scope)
        case let .failed(issue): signature = .failed(scope, String(describing: issue))
        case let .loaded(response): signature = .loaded(scope, response)
        }
        guard signature != key else { return }
        key = signature
        let next = UKRivalCards.songCard(scope: scope, state: state, emptyMessage: "No rivals found for \(scope.label) yet.",
            context: context, viewAllSelectsDetail: true, retry: retry) ?? UIView()
        current?.removeFromSuperview()
        ukPin(next)
        current = next
    }
}
#endif
