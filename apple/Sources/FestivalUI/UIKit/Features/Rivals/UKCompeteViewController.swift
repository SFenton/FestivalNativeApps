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

    override var columnInsets: (top: CGFloat, bottom: CGFloat) { (12, 12) }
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

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        prepareCardGrids()
    }

    private func loadSettled() {
        guard let key, let gate else { return }
        let loading = model.isLoading(for: key)
        guard !loading, !revealed, model.fullPageIssue(for: key) == nil, !key.scopes.isEmpty else {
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
    }

    private func retry() {
        guard let key else { return }
        let model = model
        let session = session
        runTask { await model.load(key, session: session) }
    }

    // MARK: Render

    private func render() {
        guard let key else { return }
        clearScrollReflowAnchors()
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        cardGrids = []
        clearQuickLinks()
        if let issue = model.fullPageIssue(for: key) {
            // Web: every leaderboard failing shows one page-wide error.
            scrollView.isHidden = true
            let status = UKServiceStatusView(issue, title: "Compete unavailable", scope: "compete") { [weak self] in self?.retry() }
            status.translatesAutoresizingMaskIntoConstraints = false
            gate?.contentView.addSubview(status)
            status.ukPin(to: gate!.contentView)
            return
        }
        scrollView.isHidden = false
        needsInitialOffset = true
        let leaderboards = leaderboardsSection(key)
        let rivals = rivalsSection(key)
        add(leaderboards)
        add(rivals)
        if preparing { initialLinks = (leaderboards, rivals) } else { publishSections(leaderboards, rivals) }
        prepareCardGrids()
    }

    private func publishSections(_ leaderboards: UIView, _ rivals: UIView) {
        registerQuickLink(QuickLinkSection(id: "leaderboards", title: "Leaderboards", icon: .system("trophy.fill")), view: leaderboards)
        registerQuickLink(QuickLinkSection(id: "rivals", title: "Rivals", icon: .system("person.2.fill")), view: rivals)
    }

    private func enter(_ view: UIView, index: Int) {
        if preparing { entrances.append((view, index)) } else { UKFadeIn.fadeIn(view, staggerIndex: index) }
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
                let slot = UIView()
                pendingCards.append { [weak self] in
                    guard let self else { return }
                    slot.ukPin(self.leaderboardCard(scope: scope, index: 1 + index))
                }
                return slot
            }
            views.append(cardGrid(cards))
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
                    guard let self, let card = UKRivalCards.songCard(
                        scope: scope, state: self.model.rivals[scope] ?? .loading,
                        emptyMessage: "No rivals found for \(scope.label) yet.", context: self.context,
                        viewAllSelectsDetail: true, retry: { [weak self] in self?.retry() }
                    ) else { return nil }
                    let identifier = "fst.compete.rival-card.\(scope.id)"
                    card.ukContain(identifier: identifier)
                    self.registerScrollReflowAnchor(identifier, view: card)
                    self.enter(card, index: header + 1 + offset)
                    return card
                }
                guard preparing else { return make() }
                let slot = UIView()
                pendingCards.append { if let card = make() { slot.ukPin(card) } }
                return slot
            }
            views.append(cardGrid(cards))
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
        let stack = UIStackView(arrangedSubviews: [header, body])
        stack.axis = .vertical
        stack.spacing = 8
        let padded = stack.ukPadded()
        let identifier = "fst.compete.leaderboard-card.\(scope.id)"
        padded.ukContain(identifier: identifier)
        registerScrollReflowAnchor(identifier, view: padded)
        enter(padded, index: index)
        return padded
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
#endif
