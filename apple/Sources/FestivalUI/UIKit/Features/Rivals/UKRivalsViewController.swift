#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Rivals hub

/// `/rivals`: the selected player's Song Rivals and Leaderboard Rivals hub
/// (``RivalsScreen``). One page-level gate waits for every eligible initial read, then
/// full-width section headings lead their hinge-aware card grids. Common Rivals derives
/// from the per-instrument song reads, so no extra service request is needed.
final class UKRivalsViewController: UKRivalsPageViewController, UKPageMenuProviding {
    /// A people/rival affordance distinct from the shell's global Search magnifier.
    static let findRivalSymbol = "person.crop.circle.badge.questionmark"

    private let model = UKRivalsHubModel()
    private var gate: UKReloadGate?
    private var key: UKRivalsHubLoadKey?
    private var loadingObservation: UKObservation?
    private var revealed = false
    private var selectedRankBy: RivalRankMetric = .totalscore
    private var songCardCount = 0

    private struct SettingsSnapshot: Hashable {
        let instruments: [Instrument]
        let experimentalRanks: Bool
    }

    override init(context: UKContext) {
        super.init(context: context)
        ukSetPageTitle("Rivals")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var columnInsets: (top: CGFloat, bottom: CGFloat) { (12, 12) }
    override var columnSpacing: CGFloat { 24 }

    override var settingsSignature: AnyHashable { settingsSnapshot() }

    private func settingsSnapshot() -> SettingsSnapshot {
        SettingsSnapshot(
            instruments: UKRivalsInstruments.visible(),
            experimentalRanks: UKSettings.bool(ExperimentalRanks.storageKey, default: ExperimentalRanks.defaultValue)
        )
    }

    private var experimentalRanks: Bool { settingsSnapshot().experimentalRanks }
    private var rankBy: RivalRankMetric { selectedRankBy.coerced(experimentalRanks: experimentalRanks) }

    // MARK: Tools

    func populatePageMenu(_ state: inout PageToolMenuState) {
        state.page = PageMenuCommands(findRival: { [weak self] in self?.presentFindRival() })
    }

    override var pageTools: [UKPageTool] {
        [Self.tool(
            title: "Find Rival", symbol: Self.findRivalSymbol,
            identifier: "fst.rivals.findRival"
        ) { [weak self] in self?.presentFindRival() }]
    }

    private func presentFindRival() {
        let sheet = UKFindRivalViewController(context: context.with { $0.surface = .sheet })
        UKSheet.present(
            sheet, from: self, title: "Find Rival",
            closeIdentifier: "fst.rivals.findRival.close"
        )
    }

    // MARK: Build

    override func build() {
        loadingObservation?.cancel()
        loadingObservation = nil
        guard session.selectedPlayer != nil else {
            key = nil
            gate = nil
            revealed = false
            showChooseProfile()
            return
        }
        makeQuickLinks()
        let key = UKRivalsHubLoadKey(
            instruments: UKRivalsInstruments.visible(), rankBy: rankBy, session: session
        )
        self.key = key
        revealed = false
        let gate = UKReloadGate(
            key: key, isLoading: model.isLoading(for: key),
            spinnerLabel: "Loading Rivals", spinnerIdentifier: "fst.rivals.loading"
        )
        gate.spinnerHingeProvider = { [weak self] in self?.ukLayout.splitHinge }
        gate.onReveal = { [weak self] in self?.revealPage() }
        self.gate = gate
        showFill(gate, edgeToEdge: true)
        scrollView.isHidden = true
        placeScrollView(in: gate.contentView)
        let model = model
        let session = session
        runTask { [weak self] in
            await model.load(key, session: session)
            self?.loadSettled()
        }
        loadingObservation = UKObservation(
            track: { _ = model.isLoading(for: key) },
            apply: { [weak self] in self?.loadSettled() }
        )
        if !model.isLoading(for: key) {
            revealPage()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        prepareCardGrids()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard revealed, let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.load(key, session: session)
            self?.loadSettled()
        }
    }

    private func loadSettled() {
        guard let key else { return }
        gate?.update(key: key, isLoading: model.isLoading(for: key))
    }

    private func revealPage() {
        revealed = true
        render()
    }

    // MARK: Render

    private func render() {
        guard let key else { return }
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        songCardCount = 0
        clearQuickLinks()
        scrollView.isHidden = false
        needsInitialOffset = true
        guard !key.instruments.isEmpty else {
            let note = UKFootnoteLabel(
                "Enable at least one instrument in Settings to see rivals."
            ).ukPadded()
            add(note, fadeIndex: 0)
            return
        }

        let song = songSection(key)
        add(song)
        registerQuickLink(
            QuickLinkSection(id: "song-rivals", title: "Song Rivals", icon: .system("music.note")),
            view: song
        )

        let leaderboard = leaderboardSection(key)
        add(leaderboard)
        registerQuickLink(
            QuickLinkSection(
                id: "leaderboard-rivals", title: "Leaderboard Rivals",
                icon: .system("chart.bar.fill")
            ),
            view: leaderboard
        )
        prepareCardGrids()
    }

    private func songSection(_ key: UKRivalsHubLoadKey) -> UIView {
        var cards: [UIView] = []
        if key.instruments.count >= 2, let card = commonCard(key) { cards.append(card) }
        if let card = comboCard(key) { cards.append(card) }
        let detailScope = RivalDetailScopes.hubScope(visible: key.instruments)
        for instrument in key.instruments {
            if let card = songCard(instrument, detailScope: detailScope) {
                cards.append(card)
            }
        }
        songCardCount = max(1, cards.count)
        return section(
            title: "Song Rivals", cards: cards, fadeIndex: 0,
            emptyMessage: "No song rivals found yet."
        )
    }

    private func leaderboardSection(_ key: UKRivalsHubLoadKey) -> UIView {
        var cards: [UIView] = []
        for instrument in key.instruments {
            if let card = leaderboardCard(instrument, key: key) { cards.append(card) }
        }
        let headerIndex = songCardCount + 1
        var leading: [UIView] = []
        if experimentalRanks { leading.append(rankByMenu()) }
        return section(
            title: "Leaderboard Rivals", cards: cards, fadeIndex: headerIndex,
            leading: leading, emptyMessage: "No leaderboard rivals found yet."
        )
    }

    private func section(
        title: String,
        cards: [UIView],
        fadeIndex: Int,
        leading: [UIView] = [],
        emptyMessage: String
    ) -> UIView {
        let header = sectionHeader(title, index: fadeIndex)
        var views = [header]
        for (offset, control) in leading.enumerated() {
            UKFadeIn.fadeIn(control, staggerIndex: fadeIndex + 1 + offset)
            views.append(control)
        }
        let contentIndex = fadeIndex + 1 + leading.count
        if cards.isEmpty {
            let empty = UKFootnoteLabel(emptyMessage).ukPadded()
            UKFadeIn.fadeIn(empty, staggerIndex: contentIndex)
            views.append(empty)
        } else {
            for (offset, card) in cards.enumerated() {
                UKFadeIn.fadeIn(card, staggerIndex: contentIndex + offset)
            }
            views.append(cardGrid(cards))
        }
        return UKProfileSection(views, spacing: 12)
    }

    private func sectionHeader(_ title: String, index: Int) -> UIView {
        let header = UKSectionHeaderView(
            title, hingeProvider: { [weak self] in self?.ukLayout.splitHinge }
        )
        let padded = UKProfileInset(header, horizontal: 16)
        UKFadeIn.fadeIn(padded, staggerIndex: index)
        return padded
    }

    private func cardGrid(_ cards: [UIView]) -> UKProfileColumnGrid {
        let grid = UKProfileColumnGrid(columns: .readablePair, spacing: WideColumns.spacing, rowSpacing: 12)
        grid.cellFits = { _, _, traits in
            !traits.preferredContentSizeCategory.isAccessibilityCategory
        }
        grid.layoutProvider = { [weak self] in self?.ukLayout ?? .standardPhone }
        grid.setCells(cards)
        return grid
    }

    private func prepareCardGrids() {
        let width = column.bounds.width
        guard width > 0 else { return }
        column.arrangedSubviews.forEach { $0.ukPrepare(width: width) }
    }

    // MARK: Cards

    private func commonCard(
        _ key: UKRivalsHubLoadKey
    ) -> UIView? {
        let state = model.commonState(for: key) ?? .loading
        let scope = RivalScope.song(instruments: key.instruments.map(\.rawValue))
        switch state {
        case .loading:
            return nil
        case let .failed(issue):
            let card = UKRivalCards.section(
                title: "Common Rivals",
                rows: [UKRivalCards.failureRow(issue, scope: "rivals.common") { [weak self] in
                    self?.retryCommon()
                }]
            )
            card.ukContain(identifier: "fst.rivals.song-card.common")
            return card
        case let .loaded(result) where result.above.isEmpty && result.below.isEmpty:
            return nil
        case let .loaded(result):
            let rows = UKRivalCards.preview(above: result.above, below: result.below).map {
                UKRivalCards.rivalRow(
                    $0.rival, direction: $0.direction, scope: scope,
                    identifier: "fst.rivals.row.\($0.rival.accountId)", context: context
                )
            }
            let card = UKRivalCards.section(
                title: "Common Rivals", rows: rows,
                action: UKRivalCards.viewAll(
                    route: .allRivals(scope: scope), identifier: "fst.rivals.common.view-all",
                    card: "Common Rivals", context: context
                )
            )
            card.ukContain(identifier: "fst.rivals.song-card.common")
            return card
        }
    }

    private func comboCard(_ key: UKRivalsHubLoadKey) -> UIView? {
        guard let comboScope = RivalCombo.deriveScope(visible: key.instruments) else { return nil }
        let state = model.combo ?? .loading
        let scope = RivalScope.combo(
            token: comboScope.token, instruments: comboScope.instruments.map(\.rawValue)
        )
        let title = "\(comboScope.label) Rivals"
        switch state {
        case .loading:
            return nil
        case let .failed(issue):
            let card = UKRivalCards.section(
                title: title,
                rows: [UKRivalCards.failureRow(issue, scope: "rivals.combo.\(comboScope.token)") { [weak self] in
                    self?.retryCombo()
                }]
            )
            card.ukContain(identifier: "fst.rivals.song-card.combo")
            return card
        case let .loaded(response) where response.isEmpty:
            return nil
        case let .loaded(response):
            let rows = UKRivalCards.preview(above: response.above, below: response.below).map {
                UKRivalCards.rivalRow(
                    $0.rival, direction: $0.direction, scope: scope,
                    identifier: "fst.rivals.row.\($0.rival.accountId)", context: context
                )
            }
            let card = UKRivalCards.section(
                title: title, rows: rows,
                action: UKRivalCards.viewAll(
                    route: .allRivals(scope: scope), identifier: "fst.rivals.combo.view-all",
                    card: title, context: context
                )
            )
            card.ukContain(identifier: "fst.rivals.song-card.combo")
            return card
        }
    }

    private func songCard(_ instrument: Instrument, detailScope: RivalScope?) -> UIView? {
        let card = UKRivalCards.songCard(
            scope: .instrument(instrument), state: model.songs[instrument] ?? .loading,
            detailScope: detailScope, context: context
        ) { [weak self] in self?.retrySong(instrument) }
        card?.ukContain(identifier: "fst.rivals.song-card.\(instrument.rawValue)")
        return card
    }

    private func leaderboardCard(_ instrument: Instrument, key: UKRivalsHubLoadKey) -> UIView? {
        let title = "\(instrument.label) Rivals"
        let scope = RivalScope.leaderboard(instrument: instrument.rawValue, rankBy: key.rankBy)
        let state = model.leaderboards[instrument] ?? .loading
        let header = UKInstrumentSectionHeaderView(scope: .instrument(instrument), title: title)
        switch state {
        case .loading:
            return nil
        case let .failed(issue):
            let card = UKRivalCards.section(
                header: header,
                rows: [UKRivalCards.failureRow(issue, scope: "rivals.leaderboard.\(instrument.rawValue)") { [weak self] in
                    self?.retryLeaderboard(instrument)
                }]
            )
            card.ukContain(identifier: "fst.rivals.leaderboard-card.\(instrument.rawValue)")
            return card
        case let .loaded(response) where response.isEmpty:
            return nil
        case let .loaded(response):
            let rows = UKRivalCards.preview(above: response.above, below: response.below).map {
                UKRivalCards.rivalRow(
                    $0.rival, direction: $0.direction, scope: scope,
                    identifier: "fst.rivals.row.\($0.rival.accountId)", context: context
                )
            }
            let card = UKRivalCards.section(
                header: header, rows: rows,
                action: UKRivalCards.viewAll(
                    route: .allRivals(scope: scope),
                    identifier: "fst.rivals.leaderboard.\(instrument.rawValue).view-all",
                    card: title, context: context
                )
            )
            card.ukContain(identifier: "fst.rivals.leaderboard-card.\(instrument.rawValue)")
            return card
        }
    }

    // MARK: Retry

    private func retryCommon() {
        guard let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.retryCommon(key, session: session)
            self?.loadSettled()
        }
    }

    private func retrySong(_ instrument: Instrument) {
        guard let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.retrySong(instrument, key: key, session: session)
            self?.loadSettled()
        }
    }

    private func retryCombo() {
        guard let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.retryCombo(key, session: session)
            self?.loadSettled()
        }
    }

    private func retryLeaderboard(_ instrument: Instrument) {
        guard let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.retryLeaderboard(instrument, key: key, session: session)
            self?.loadSettled()
        }
    }

    // MARK: Rank By

    /// The Leaderboard Rivals section's Rank By menu, shown only with experimental ranks.
    private func rankByMenu() -> UIView {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "arrow.up.arrow.down")
        configuration.imagePadding = 6
        configuration.baseForegroundColor = BrandUIColors.textPrimary
        var title = AttributedString(rankBy.label)
        title.font = UKFont.font(.footnote, weight: .semibold)
        configuration.attributedTitle = title
        let button = UIButton(configuration: configuration)
        button.menu = UIMenu(children: RivalRankMetric.enabled(
            experimentalRanks: experimentalRanks
        ).map { metric in
            UIAction(title: metric.label, state: metric == rankBy ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.selectedRankBy = metric
                self.reloadPage()
            }
        })
        button.showsMenuAsPrimaryAction = true
        button.accessibilityIdentifier = "fst.rivals.rankBy"
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        let holder = UIView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(button)
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
            button.topAnchor.constraint(equalTo: holder.topAnchor),
            button.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            button.leadingAnchor.constraint(greaterThanOrEqualTo: holder.leadingAnchor),
        ])
        return holder.ukPadded()
    }
}
#endif
