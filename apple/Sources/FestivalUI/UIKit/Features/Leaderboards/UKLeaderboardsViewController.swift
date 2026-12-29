#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Tappable row

/// A card row that opens something: its content view is the one VoiceOver element, the
/// control is the touch target. The selected player's row gets the flat purple band.
final class UKCardRowControl: UIControl {
    private let band = UIView()
    /// Called when tapped.
    var onTap: (() -> Void)?

    /// Creates the row.
    ///
    /// - Parameters:
    ///   - content: The row content.
    ///   - selectedBand: Fill with the player's purple.
    ///   - onTap: The row's action; nil makes it read-only.
    init(content: UIView, selectedBand: Bool, onTap: (() -> Void)?) {
        self.onTap = onTap
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        band.backgroundColor = UKLeaderboardMetrics.playerFill
        band.isHidden = !selectedBand
        band.isUserInteractionEnabled = false
        content.isUserInteractionEnabled = false
        for view in [band, content] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: leadingAnchor), view.trailingAnchor.constraint(equalTo: trailingAnchor),
                view.topAnchor.constraint(equalTo: topAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        isUserInteractionEnabled = onTap != nil
        addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
        accessibilityElements = [content]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.55 : 1 }
    }

    /// Updates the selected band highlight and tap handler in place without replacing the row view.
    func update(selectedBand: Bool, onTap: (() -> Void)?) {
        band.isHidden = !selectedBand
        self.onTap = onTap
        isUserInteractionEnabled = onTap != nil
    }
}

// MARK: - Leaderboards

/// `/leaderboards` (ports ``LeaderboardsScreen``): top-ten cards per Settings-visible
/// instrument, then every band size, each a group card of ranking rows with the selected
/// player's own row below the top ten and a "View Full Leaderboard" button ending the card; a
/// shared Rank By page tool and Quick Links. The page shows a spinner until every card's
/// read settles, then the cards fade in.
@MainActor
final class UKLeaderboardsViewController:
    UIViewController, UKPageToolsProviding, UKPageMenuProviding, UKScrollReflowSource {
    private let context: UKContext
    private var session: FestivalSession { context.session }
    private let scroll = UKScrollView()
    private let content = UIStackView()
    private lazy var gate = UKReloadGate(
        key: "", isLoading: true, spinnerLabel: "Loading Leaderboards", spinnerIdentifier: "fst.leaderboards.loading"
    )
    private let quickLinks: UKQuickLinks
    private var instrumentStates: [Instrument: RankLoadState<RankingsPayload>] = [:]
    private var bandStates: [BandType: RankLoadState<BandRankingsPayload>] = [:]
    private var spotlightStates: [Instrument: RankLoadState<PlayerInstrumentRankingPayload>] = [:]
    private var loadedKey: String?
    private var settledKey: String?
    private var loadTask: Task<Void, Never>?
    private final class RetainedCard {
        let id: String
        let container: UIStackView
        let section: UKGroupSectionView
        var rowControls: [String: (control: UKCardRowControl, rowView: UKRankingRowView)] = [:]
        var orderedRows: [UIView] = []
        var actionButton: UKPurpleActionButton?

        init(id: String, container: UIStackView, section: UKGroupSectionView) {
            self.id = id
            self.container = container
            self.section = section
        }
    }

    private var cards: [String: UIView] = [:]
    private var retainedCards: [String: RetainedCard] = [:]
    private var cardWidthUpdates: [String: (CGFloat) -> Void] = [:]
    private let observations = UKObservationBag()
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    private var lastSelectedID: String??
    private var lastFreshness: (Int?, Int?, SyncConnectivityState)?
    private var lastLayoutKey = ""
    private var lastGateKey: String?
    private var pageTopScrollEdge: UKScrollEdge?
    private var gridGeneration = 0
    private var mountedGrid: Grid?
    private lazy var chromeGate = UKChromeRevealGate(owner: self)
    private var syncObserver: UKSyncRefreshObserver?
    private var hasDeferredBackgroundRender = false
    private lazy var profileAccess = UKLeaderboardProfileAccess(session: session) { [weak self] in
        self?.renderCards(background: true)
    }

    /// Narrowest card the two-column grid may draw at the default text size.
    private static let minimumCardWidth = LeaderboardsScreen.minimumCardWidth

    /// Creates the screen.
    ///
    /// - Parameter context: The screen's context.
    init(context: UKContext) {
        self.context = context
        quickLinks = UKQuickLinks(
            controller: QuickLinksController(), title: "Leaderboards Quick Links", sections: []
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    // MARK: Derived

    private var experimental: Bool { UKSettings.bool(ExperimentalRanks.storageKey, default: ExperimentalRanks.defaultValue) }
    private var rankBy: RankingMetric {
        PagePreferenceStore().value(PagePreferences.leaderboardsRankBy)
            .coerced(experimentalRanks: experimental)
    }
    private var visibleInstruments: [Instrument] {
        let shown = UKSettings.visibleInstruments()
        return Instrument.allCases.filter(shown.contains)
    }
    private var reloadKey: String {
        "\(rankBy.rawValue)|\(visibleInstruments.map(\.rawValue).joined(separator: ","))|\(session.selectedPlayer?.accountId ?? "")"
    }
    private var quickLinkSections: [QuickLinkSection] {
        visibleInstruments.map { LeaderboardsScreen.quickLink(for: $0) } + BandType.allCases.map { LeaderboardsScreen.quickLink(for: $0) }
    }

    private func isSelectedAccount(_ accountId: String) -> Bool {
        guard let selected = session.selectedPlayer?.accountId else { return false }
        return selected.caseInsensitiveCompare(accountId) == .orderedSame
    }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        ukSetPageTitle("Leaderboards", role: .root)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.delegate = self
        scroll.backgroundColor = .clear
        scroll.accessibilityIdentifier = "fst.leaderboards.list"
        content.axis = .vertical
        content.spacing = 24
        content.translatesAutoresizingMaskIntoConstraints = false
        content.isLayoutMarginsRelativeArrangement = true
        content.layoutMargins = UIEdgeInsets(top: 16, left: 16, bottom: BottomChromeSpacing.pageEndGap, right: 16)
        scroll.addSubview(content)
        gate.contentView.addSubview(scroll)
        gate.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(gate)
        NSLayoutConstraint.activate([
            gate.leadingAnchor.constraint(equalTo: view.leadingAnchor), gate.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            gate.topAnchor.constraint(equalTo: view.topAnchor), gate.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: gate.contentView.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: gate.contentView.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: gate.contentView.topAnchor), scroll.bottomAnchor.constraint(equalTo: gate.contentView.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self, weak refresh] _ in
            Task { @MainActor in
                await self?.loadAll()
                refresh?.endRefreshing()
            }
        }, for: .valueChanged)
        scroll.refreshControl = refresh
        scroll.ukScrollsOnlyWhenOverflowing()
        quickLinks.attach(to: scroll, rect: { [weak self] id in
            guard let self, let card = cards[id], card.window != nil else { return nil }
            return card.convert(card.bounds, to: scroll)
        }, element: { [weak self] id in self?.cards[id] })
        setContentScrollView(scroll, for: .top)
        ukRegisterScrollReflow(scroll, source: self)
        pageTopScrollEdge = UKScrollEdge(scrollView: scroll)
        quickLinks.onToolChange = { [weak self] in
            guard let self, chromeGate.isRevealed, viewIfLoaded?.window != nil else { return }
            ukPageToolsDidChange()
        }
        settingsObserver = NotificationCenter.default.addObserver(forName: UKSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keyMayHaveChanged() }
        }
        observations.observe { [weak self] in
            guard let self else { return }
            let id = session.selectedPlayer?.accountId
            guard lastSelectedID != .some(id) else { return }
            let first = lastSelectedID == nil
            lastSelectedID = .some(id)
            if !first { keyMayHaveChanged() }
        }
        observations.observe { [weak self] in
            guard let self else { return }
            let publication = session.publicationId
            let unresolved = session.unresolvedPublicationId
            _ = session.offlineDataSyncRevision
            let connectivity = session.dataRouter.connectivity
            let key = (publication, unresolved, connectivity)
            if lastFreshness?.0 != key.0 || lastFreshness?.1 != key.1 || lastFreshness?.2 != key.2 {
                let first = lastFreshness == nil
                lastFreshness = key
                if !first { renderCards(background: true) }
            }
        }
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.publication, .offlineData], view: view) { [weak self] in
            guard let self, self.loadedKey == self.reloadKey || (self.settledKey == self.reloadKey && self.anyCardLoaded) else { return false }
            self.loadTask?.cancel()
            self.loadTask = Task { @MainActor [weak self] in await self?.loadAll() }
            return true
        }
        gate.onReveal = { [weak self] in
            self?.revealChromeIfReady()
        }
        keyMayHaveChanged()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        syncObserver?.viewWillAppear()
        if chromeGate.isRevealed { quickLinks.didAppear() }
        UKRefreshCommands.shared.register(self) { [weak self] in await self?.loadAll() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        quickLinks.willDisappear()
        UKRefreshCommands.shared.unregister(self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if overviewWidth > 0 {
            let key = "\(Int(overviewWidth))|\(columnsCount)|\(traitCollection.preferredContentSizeCategory.rawValue)"
            if key != lastLayoutKey {
                lastLayoutKey = key
                if !reflowCards() { renderCards() }
            }
        }
        quickLinks.invalidateSectionFrames()
        scroll.ukScrollReflowLayoutDidFinish()
    }

    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        let sections = quickLinkSections.compactMap { section -> (String, UIView)? in
            cards[section.id].map { (section.id, $0) }
        }
        return UKScrollReflowStack.position(in: scrollView, sections: sections)
    }

    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        UKScrollReflowStack.frame(for: anchor, in: scrollView)
    }

    // MARK: Tools

    func populatePageMenu(_ state: inout PageToolMenuState) {
        state.rankBy = RankByMenuCommands(
            options: RankByMenuCommands.accountOptions(experimentalRanks: experimental), selected: rankBy.rawValue
        ) { id in
            if let metric = RankingMetric(rawValue: id) { Self.selectRankBy(metric) }
        }
    }

    private static func selectRankBy(_ metric: RankingMetric) {
        PagePreferenceStore().set(PagePreferences.leaderboardsRankBy, metric)
    }

    var ukPageTools: [UKPageTool] {
        var tools: [UKPageTool] = []
        if experimental {
            let item = UKBoardMenus.rankByItem(selection: rankBy, experimental: experimental) { metric in
                Self.selectRankBy(metric)
            }
            tools.append(UKPageTool(
                order: PageToolOrder.primary,
                item: item,
                verticalBarPlacement: .bottomRail,
                showsTitleInBottomRow: true
            ))
        }
        if chromeGate.isRevealed, let quick = quickLinks.tool { tools.append(quick) }
        return tools
    }
    var ukChromeRevealGate: UKChromeRevealGate? { chromeGate }

    // MARK: Loading

    private var lastToolsKey = ""

    private func keyMayHaveChanged() {
        let toolsKey = "\(experimental)|\(rankBy.rawValue)|\(visibleInstruments.map(\.rawValue))"
        if toolsKey != lastToolsKey {
            lastToolsKey = toolsKey
            ukPageToolsDidChange()
        }
        let key = reloadKey
        guard key != lastGateKey else { return }
        lastGateKey = key
        gate.update(key: key, isLoading: settledKey != key)
        if loadedKey == key {
            settledKey = key
            renderCards(background: true)
            prepareCardLinks()
            gate.update(key: key, isLoading: false)
            revealChromeIfReady()
            return
        }
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            await loadAll(preparesOpening: true)
            guard !Task.isCancelled, key == reloadKey else { return }
            settledKey = key
            if allCardsLoaded { loadedKey = key }
            prepareCardLinks()
            gate.update(key: key, isLoading: false)
            syncObserver?.flushIfNeeded()
            revealChromeIfReady()
        }
    }

    private func revealChromeIfReady() {
        guard anyCardLoaded, gate.showsContent else { return }
        chromeGate.revealIfReady(true)
        if viewIfLoaded?.window != nil { quickLinks.didAppear() }
    }

    private func prepareCardLinks() {
        quickLinks.controller.configure(title: "Leaderboards Quick Links", explicit: quickLinkSections)
        quickLinks.scrollViewDidScroll()
    }

    private var anyCardLoaded: Bool {
        func loaded<P>(_ state: RankLoadState<P>?) -> Bool {
            if case .loaded? = state { return true }
            return false
        }
        return visibleInstruments.contains { loaded(instrumentStates[$0]) } || BandType.allCases.contains { loaded(bandStates[$0]) }
    }

    private var allCardsLoaded: Bool {
        func loaded<P>(_ state: RankLoadState<P>?) -> Bool {
            if case .loaded? = state { return true }
            return false
        }
        return visibleInstruments.allSatisfy { loaded(instrumentStates[$0]) } && BandType.allCases.allSatisfy { loaded(bandStates[$0]) }
    }

    /// True only when the current overview has finished its load and contains ranked rows, not just card skeletons.
    var ukHasRankedOverviewContent: Bool {
        guard allCardsLoaded, settledKey == reloadKey else { return false }
        return visibleInstruments.contains {
            if case let .loaded(payload)? = instrumentStates[$0] { return !payload.rankings.entries.isEmpty }
            return false
        } || BandType.allCases.contains {
            if case let .loaded(payload)? = bandStates[$0] { return !payload.rankings.entries.isEmpty }
            return false
        }
    }

    private func loadAll(preparesOpening: Bool = false) async {
        let result = await LeaderboardsPreloader.load(
            session: session, instruments: visibleInstruments, rankBy: rankBy, bandMetric: rankBy.bandMetric
        )
        guard !Task.isCancelled else { return }
        if loadedKey == reloadKey || (settledKey == reloadKey && anyCardLoaded) {
            instrumentStates = retainingLoaded(result.instruments, previous: instrumentStates)
            bandStates = retainingLoaded(result.bands, previous: bandStates)
            spotlightStates = retainingLoaded(result.spotlights, previous: spotlightStates)
        } else {
            instrumentStates = result.instruments
            bandStates = result.bands
            spotlightStates = result.spotlights
        }
        if preparesOpening, cards.isEmpty, settledKey == nil, !lastLayoutKey.isEmpty, viewIfLoaded?.window != nil,
           let grid = startGrid() {
            let generation = gridGeneration
            let frame = UKOpeningFrame()
            for start in stride(from: 0, to: grid.count, by: grid.columns) {
                if start > 0 { await frame.next() }
                // A rotation can synchronously replace the entire covered grid while this build yields.
                guard !Task.isCancelled, generation == gridGeneration else { return }
                appendRow(startingAt: start, in: grid)
            }
            quickLinks.scrollViewDidScroll()
        } else {
            renderCards(background: loadedKey == reloadKey || (settledKey == reloadKey && anyCardLoaded))
        }
    }

    private func retainingLoaded<ID: Hashable, P>(
        _ next: [ID: RankLoadState<P>], previous: [ID: RankLoadState<P>]
    ) -> [ID: RankLoadState<P>] {
        var retained = next
        for (id, value) in next {
            if case .failed = value, case let .loaded(payload)? = previous[id] { retained[id] = .loaded(payload) }
        }
        return retained
    }

    private func loadInstrument(_ instrument: Instrument) async {
        if case .loaded = instrumentStates[instrument] {} else { instrumentStates[instrument] = .loading; renderCards() }
        do {
            let payload = try await session.rankings(instrument: instrument, rankBy: rankBy, page: 1, pageSize: 10)
            instrumentStates[instrument] = .loaded(payload)
            if let selected = session.selectedPlayer?.accountId,
               !payload.rankings.entries.contains(where: { $0.accountId.caseInsensitiveCompare(selected) == .orderedSame }) {
                await loadSpotlight(instrument)
            } else {
                spotlightStates[instrument] = nil
            }
        } catch {
            if case .loaded = instrumentStates[instrument] {} else { instrumentStates[instrument] = .failed(ServiceIssue(error)) }
        }
        renderCards()
    }

    private func loadSpotlight(_ instrument: Instrument) async {
        guard let accountId = session.selectedPlayer?.accountId else {
            spotlightStates[instrument] = nil
            return
        }
        spotlightStates[instrument] = .loading
        do {
            spotlightStates[instrument] = .loaded(try await session.playerInstrumentRanking(instrument: instrument, accountId: accountId))
        } catch {
            spotlightStates[instrument] = .failed(ServiceIssue(error))
        }
    }

    private func loadBand(_ bandType: BandType) async {
        if case .loaded = bandStates[bandType] {} else { bandStates[bandType] = .loading; renderCards() }
        do {
            bandStates[bandType] = .loaded(try await session.bandRankings(bandType: bandType, rankBy: rankBy.bandMetric, page: 1, pageSize: 10))
        } catch {
            if case .loaded = bandStates[bandType] {} else { bandStates[bandType] = .failed(ServiceIssue(error)) }
        }
        renderCards()
    }

    // MARK: Cards

    /// The scroll view fills the page. Its bounds can still be from the previous
    /// layout when UIKit resizes the page during a split transition.
    private var overviewWidth: CGFloat { view.bounds.width }

    private var columnsCount: Int {
        if ukIsNarrowedBySplit { return 1 }
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory { return 1 }
        return WideColumns.count(layout: ukLayout, width: overviewWidth)
    }

    private struct Grid {
        let instruments: [Instrument]
        let bands: [BandType]
        let columns: Int
        let cardWidth: CGFloat
        var count: Int { instruments.count + bands.count }
    }

    /// Replaces the old grid and captures one layout for all its cards.
    private func startGrid() -> Grid? {
        guard isViewLoaded, overviewWidth > 0 else { return nil }
        // The reload gate covers the first layout until the card requests settle.
        guard !instrumentStates.isEmpty || !bandStates.isEmpty else { return nil }
        let width = overviewWidth
        let columns = columnsCount
        let cardWidth = columns == 2
            ? (width - 2 * LeaderboardsScreen.pagePadding - LeaderboardsScreen.cardSpacing) / 2
            : width - 2 * LeaderboardsScreen.pagePadding
        gridGeneration += 1
        return Grid(instruments: visibleInstruments, bands: BandType.allCases, columns: columns, cardWidth: cardWidth)
    }

    /// Appends one visual row in instrument-then-band reading order.
    private func appendRow(startingAt start: Int, in grid: Grid) {
        if start == 0 { mountedGrid = grid }
        let rowCards = (start..<min(start + grid.columns, grid.count)).map { index in
            index < grid.instruments.count
                ? instrumentCard(grid.instruments[index], width: grid.cardWidth)
                : bandCard(grid.bands[index - grid.instruments.count], width: grid.cardWidth)
        }
        if grid.columns == 2 {
            let row = UKProfileColumnGrid(
                columns: .fixed(2), spacing: LeaderboardsScreen.cardSpacing
            )
            row.layoutProvider = { [weak self] in self?.ukLayout ?? .standardPhone }
            row.setCells(rowCards)
            row.prepare(width: overviewWidth - 2 * LeaderboardsScreen.pagePadding)
            content.addArrangedSubview(row)
        } else {
            content.addArrangedSubview(rowCards[0])
        }
    }

    private func renderCards(background: Bool = false) {
        let players = instrumentStates.values.flatMap { state -> [String] in
            if case let .loaded(payload) = state { return payload.rankings.entries.map(\.accountId) }
            return []
        }
        let bands = bandStates.flatMap { type, state -> [(String, BandType?, String)] in
            if case let .loaded(payload) = state { return payload.rankings.entries.map { ($0.bandId, type, $0.teamKey) } }
            return []
        }
        profileAccess.update(players: players, bands: bands)
        if background, let grid = mountedGrid, !cards.isEmpty {
            let ids = grid.instruments.map { LeaderboardsScreen.quickLink(for: $0).id }
                + grid.bands.map { LeaderboardsScreen.quickLink(for: $0).id }
            if !ids.allSatisfy({ retainedCards[$0] != nil }) {
                UIView.performWithoutAnimation {
                    for instrument in grid.instruments {
                        let id = LeaderboardsScreen.quickLink(for: instrument).id
                        if let retained = retainedCards[id] {
                            populateInstrumentCard(retained, instrument: instrument, width: grid.cardWidth)
                        }
                    }
                    for bandType in grid.bands {
                        let id = LeaderboardsScreen.quickLink(for: bandType).id
                        if let retained = retainedCards[id] {
                            populateBandCard(retained, bandType: bandType, width: grid.cardWidth)
                        }
                    }
                }
                return
            }
            if isScrollInteracting {
                hasDeferredBackgroundRender = true
                return
            }
            hasDeferredBackgroundRender = false
            guard let next = startGrid() else { return }
            keepingLeadingCard(ids) {
                for instrument in grid.instruments {
                    let id = LeaderboardsScreen.quickLink(for: instrument).id
                    if let retained = retainedCards[id] {
                        populateInstrumentCard(retained, instrument: instrument, width: next.cardWidth)
                    }
                }
                for bandType in grid.bands {
                    let id = LeaderboardsScreen.quickLink(for: bandType).id
                    if let retained = retainedCards[id] {
                        populateBandCard(retained, bandType: bandType, width: next.cardWidth)
                    }
                }
            }
            quickLinks.scrollViewDidScroll()
            return
        }
        hasDeferredBackgroundRender = false
        mountedGrid = nil
        content.arrangedSubviews.forEach { content.removeArrangedSubview($0); $0.removeFromSuperview() }
        cards.removeAll()
        retainedCards.removeAll()
        cardWidthUpdates.removeAll()
        guard let grid = startGrid() else { return }
        for start in stride(from: 0, to: grid.count, by: grid.columns) { appendRow(startingAt: start, in: grid) }
        quickLinks.scrollViewDidScroll()
    }

    /// Changes the cards without animation and holds the leading visible card where it is.
    /// Emptying the stack collapses the page's height, which sends the scroll view to its top.
    ///
    /// - Parameters:
    ///   - ids: Card identifiers in reading order.
    ///   - change: Refits or regroups the retained cards.
    private func keepingLeadingCard(_ ids: [String], change: () -> Void) {
        let visibleRect = scroll.bounds.inset(by: scroll.adjustedContentInset)
        let anchor: (view: UIView, offsetFromTop: CGFloat)? = ids
            .compactMap { id -> (UIView, CGRect)? in
                guard let card = cards[id], card.window != nil else { return nil }
                let frame = card.convert(card.bounds, to: scroll)
                guard frame.intersects(visibleRect) else { return nil }
                return (card, frame)
            }
            .min(by: { $0.1.minY < $1.1.minY })
            .map { ($0.0, $0.1.minY - scroll.contentOffset.y) }
        UIView.performWithoutAnimation {
            change()
            guard let anchor, scroll.window != nil else { return }
            view.layoutIfNeeded()
            let newMinY = anchor.view.convert(anchor.view.bounds, to: scroll).minY
            let minY = -scroll.adjustedContentInset.top
            let maxY = max(
                minY, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
            )
            let targetY = min(max(newMinY - anchor.offsetFromTop, minY), maxY)
            if abs(scroll.contentOffset.y - targetY) > 0.5 {
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: targetY), animated: false)
            }
        }
    }

    /// Re-groups retained live cards and re-fits their existing labels/rows in place.
    private func reflowCards() -> Bool {
        guard let grid = startGrid(), cards.count == grid.count else { return false }
        let identifiers = grid.instruments.map { LeaderboardsScreen.quickLink(for: $0).id }
            + grid.bands.map { LeaderboardsScreen.quickLink(for: $0).id }
        guard identifiers.allSatisfy({ cards[$0] != nil }) else { return false }
        identifiers.forEach { cardWidthUpdates[$0]?(grid.cardWidth) }
        let previous = mountedGrid
        mountedGrid = grid
        if let previous, previous.columns == grid.columns,
           previous.instruments == grid.instruments, previous.bands == grid.bands {
            // Removing even retained views momentarily collapses the stack's content height.
            return true
        }
        keepingLeadingCard(identifiers) {
            content.arrangedSubviews.forEach { content.removeArrangedSubview($0); $0.removeFromSuperview() }
            for start in stride(from: 0, to: identifiers.count, by: grid.columns) {
                let rowCards = identifiers[start..<min(start + grid.columns, identifiers.count)]
                    .compactMap { cards[$0] }
                if grid.columns == 2 {
                    let row = UKProfileColumnGrid(
                        columns: .fixed(2), spacing: LeaderboardsScreen.cardSpacing
                    )
                    row.layoutProvider = { [weak self] in self?.ukLayout ?? .standardPhone }
                    row.setCells(Array(rowCards))
                    row.prepare(width: overviewWidth - 2 * LeaderboardsScreen.pagePadding)
                    content.addArrangedSubview(row)
                } else if let card = rowCards.first {
                    content.addArrangedSubview(card)
                }
            }
        }
        quickLinks.scrollViewDidScroll()
        return true
    }

    private func cardHeader(_ title: String, instrument: Instrument?) -> UIView {
        UKInstrumentSectionHeaderView(title: title, instrument: instrument, variant: .leaderboard)
    }

    private func skeleton() -> [UIView] {
        (0..<5).map { _ in
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 10
            row.alignment = .center
            for width: CGFloat in [28, 120] {
                let capsule = UIView()
                capsule.backgroundColor = BrandUIColors.surfaceMuted
                capsule.layer.cornerRadius = 7
                capsule.translatesAutoresizingMaskIntoConstraints = false
                capsule.widthAnchor.constraint(equalToConstant: width).isActive = true
                capsule.heightAnchor.constraint(equalToConstant: 14).isActive = true
                row.addArrangedSubview(capsule)
            }
            row.addArrangedSubview(UIView())
            let last = UIView()
            last.backgroundColor = BrandUIColors.surfaceMuted
            last.layer.cornerRadius = 7
            last.translatesAutoresizingMaskIntoConstraints = false
            last.widthAnchor.constraint(equalToConstant: 56).isActive = true
            last.heightAnchor.constraint(equalToConstant: 14).isActive = true
            row.addArrangedSubview(last)
            let holder = ukPadded(row, UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14))
            holder.heightAnchor.constraint(greaterThanOrEqualToConstant: UKLeaderboardMetrics.minHeight).isActive = true
            holder.isAccessibilityElement = false
            holder.accessibilityElementsHidden = true
            return holder
        }
    }

    private func finishCard(
        id: String, containerIdentifier: String, header: UIView, section: UKGroupSectionView
    ) -> RetainedCard {
        let stack = UIStackView(arrangedSubviews: [header, section])
        stack.axis = .vertical
        stack.spacing = UKInstrumentSectionHeaderView.spacingToCard
        stack.isAccessibilityElement = false
        stack.accessibilityContainerType = .semanticGroup
        stack.accessibilityIdentifier = containerIdentifier
        let retained = RetainedCard(id: id, container: stack, section: section)
        cards[id] = stack
        retainedCards[id] = retained
        return retained
    }

    private func instrumentCard(_ instrument: Instrument, width: CGFloat) -> UIView {
        let quick = LeaderboardsScreen.quickLink(for: instrument)
        let retained = retainedCards[quick.id] ?? finishCard(
            id: quick.id, containerIdentifier: "fst.leaderboards.card.\(instrument.rawValue)",
            header: cardHeader(instrument.label, instrument: instrument),
            section: UKGroupSectionView(nil, rows: .flush(separatorInset: UKLeaderboardMetrics.horizontalPadding))
        )
        populateInstrumentCard(retained, instrument: instrument, width: width)
        return retained.container
    }

    private func populateInstrumentCard(_ retained: RetainedCard, instrument: Instrument, width: CGFloat) {
        let focused = UIAccessibility.isVoiceOverRunning
            ? (UIAccessibility.focusedElement(using: .notificationVoiceOver) as? UIView) : nil
        let hadFocusInSection = focused.map { $0.isDescendant(of: retained.section) } ?? false
        let focusedRowIndex = focused.flatMap { view in
            retained.orderedRows.firstIndex { view === $0 || view.isDescendant(of: $0) }
        }
        let focusedWasAction = focused.map { view in
            retained.actionButton.map { view === $0 || view.isDescendant(of: $0) } ?? false
        } ?? false
        let state = instrumentStates[instrument] ?? .loading
        var rows: [UIView] = []
        var action: UIView?
        var fittedContents: [UKRankingRowView] = []
        var fitUpdater: ((CGFloat) -> Void)?
        var survivingKeys = Set<String>()
        let metric = rankBy
        switch state {
        case .loading:
            rows = skeleton()
        case let .failed(issue):
            let inline = UKServiceStatusInlineView(issue, scope: "leaderboards.\(instrument.rawValue)") { [weak self] in
                Task { await self?.loadInstrument(instrument) }
            }
            rows = [ukPadded(inline, UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14))]
        case let .loaded(payload):
            let entries = payload.rankings.entries
            let boardDisclosure = RankingBoardDisclosure.resolve(isStale: payload.isStale, provenPublicationId: payload.publicationId,
                observedPublicationId: payload.observedPublicationId, sessionPublicationId: session.publicationId,
                sessionUnresolvedPublicationId: session.unresolvedPublicationId,
                isOffline: session.dataRouter.connectivity == .offline, identifier: "fst.leaderboards.card.\(instrument.rawValue).board-stale")
            if let boardDisclosure {
                rows.append(ukPadded(UKFreshnessDisclosureView(message: boardDisclosure.message, symbol: boardDisclosure.symbol,
                    identifier: "fst.leaderboards.card.\(instrument.rawValue).board-stale"), UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)))
            }
            let placement = spotlightPlacement(instrument: instrument, entries: entries)
            var footerEntry: AccountRankingEntry?
            if case let .footer(entry)? = placement { footerEntry = entry }
            let fitRows = entries + [footerEntry].compactMap { $0 }
            let columns = UKRankingRowModels.fittingSongs(
                fitRows.isEmpty ? nil : LeaderboardRowColumns.rankings(fitRows, metric: metric),
                names: fitRows.map { RankingRowName(name: AccountRankingRow.displayName($0), emphasized: isSelectedAccount($0.accountId)) },
                sectionWidth: width, rowInset: 0, pageColumns: 1, traits: traitCollection
            )
            if entries.isEmpty {
                rows.append(ukCardMessage("No ranked \(instrument.label) players yet."))
            } else {
                for entry in entries {
                    let selected = isSelectedAccount(entry.accountId)
                    let rowKey = entry.hasAccount
                        ? "entry:\(entry.accountId)"
                        : "entry:\(entry.rank):\(AccountRankingRow.displayName(entry))"
                    survivingKeys.insert(rowKey)
                    let allowed = entry.hasAccount && profileAccess.allowsPlayer(entry.accountId)
                    let model = UKRankingRowModels.account(entry: entry, metric: metric, isSelected: selected, columns: columns, allowsProfile: allowed)
                    let route = AccountRankingRow.route(entry)
                    let tap: (() -> Void)? = allowed ? { [weak self] in
                        self?.context.navigator?.selectDetail(route)
                    } : nil
                    let pair: (control: UKCardRowControl, rowView: UKRankingRowView)
                    if let existing = retained.rowControls[rowKey] {
                        existing.rowView.apply(model)
                        existing.control.update(selectedBand: selected, onTap: tap)
                        pair = existing
                    } else {
                        let row = UKRankingRowView()
                        row.apply(model)
                        let control = UKCardRowControl(content: row, selectedBand: selected, onTap: tap)
                        pair = (control, row)
                        retained.rowControls[rowKey] = pair
                    }
                    fittedContents.append(pair.rowView)
                    rows.append(pair.control)
                }
            }
            let boardPublicationId = payload.observedPublicationId > 0 ? payload.observedPublicationId : payload.publicationId
            rows += spotlightRows(instrument: instrument, placement: placement, boardPublicationId: boardPublicationId,
                columns: columns, retained: retained, survivingKeys: &survivingKeys, fittedContents: &fittedContents,
                suppressNonMismatchStale: boardDisclosure != nil)
            if !fitRows.isEmpty {
                fitUpdater = { [weak self, fitRows, fittedContents] width in
                    guard let self else { return }
                    let fitted = UKRankingRowModels.fittingSongs(
                        LeaderboardRowColumns.rankings(fitRows, metric: metric),
                        names: fitRows.map {
                            RankingRowName(
                                name: AccountRankingRow.displayName($0),
                                emphasized: self.isSelectedAccount($0.accountId)
                            )
                        },
                        sectionWidth: width, rowInset: 0, pageColumns: 1, traits: self.traitCollection
                    )
                    fittedContents.forEach { $0.applyColumns(fitted) }
                }
            }
            if !entries.isEmpty {
                let actionTitle = ViewAllCta.viewFullLeaderboard
                let detail: AppRoute = .fullRankings(instrument: instrument, rankBy: metric.rawValue)
                if let existingAction = retained.actionButton {
                    existingAction.update(title: actionTitle, card: instrument.label, detail: detail, context: context)
                    action = existingAction
                } else {
                    let button = UKPurpleActionButton(
                        title: actionTitle, card: instrument.label,
                        identifier: "fst.leaderboards.card.\(instrument.rawValue).view-all",
                        detail: detail, context: context
                    )
                    retained.actionButton = button
                    action = button
                }
            }
        }
        for stale in retained.rowControls.keys where !survivingKeys.contains(stale) {
            retained.rowControls.removeValue(forKey: stale)
        }
        if action == nil { retained.actionButton = nil }
        let previousRows = retained.orderedRows
        retained.section.setRows(rows)
        retained.section.setAction(action)
        retained.orderedRows = rows
        cardWidthUpdates[retained.id] = fitUpdater ?? { _ in }
        if hadFocusInSection, focused?.isDescendant(of: retained.section) != true {
            UIAccessibility.post(
                notification: .layoutChanged,
                argument: focusFallback(
                    focusedRowIndex: focusedRowIndex,
                    focusedWasAction: focusedWasAction,
                    previousRows: previousRows,
                    newRows: rows,
                    container: retained.container
                )
            )
        }
    }

    private func focusFallback(
        focusedRowIndex: Int?,
        focusedWasAction: Bool,
        previousRows: [UIView],
        newRows: [UIView],
        container: UIView
    ) -> Any {
        if let idx = focusedRowIndex, !newRows.isEmpty {
            let surviving = Set(newRows.map(ObjectIdentifier.init))
            let maxDelta = max(idx, previousRows.count - 1 - idx)
            if maxDelta > 0 {
                for delta in 1...maxDelta {
                    let nextIdx = idx + delta
                    if nextIdx < previousRows.count, surviving.contains(ObjectIdentifier(previousRows[nextIdx])) {
                        return previousRows[nextIdx]
                    }
                    let prevIdx = idx - delta
                    if prevIdx >= 0, surviving.contains(ObjectIdentifier(previousRows[prevIdx])) {
                        return previousRows[prevIdx]
                    }
                }
            }
            return newRows[min(idx, newRows.count - 1)]
        }
        if focusedWasAction { return newRows.last ?? container }
        return newRows.first ?? container
    }

    private func spotlightPlacement(instrument: Instrument, entries: [AccountRankingEntry]) -> RankingSpotlightPlacement? {
        guard let accountId = session.selectedPlayer?.accountId else { return nil }
        let source: RankingSpotlightSource = {
            switch spotlightStates[instrument] {
            case .none, .loading: return .notLoaded
            case let .loaded(payload): return payload.ranking.map { .available($0.entry) } ?? .unranked
            case .failed: return .notLoaded
            }
        }()
        return RankingSpotlight.placement(selectedAccountId: accountId, visibleEntries: entries, source: source)
    }

    private func spotlightRows(
        instrument: Instrument, placement: RankingSpotlightPlacement?,
        boardPublicationId: Int?,
        columns: LeaderboardRowColumns?, retained: RetainedCard,
        survivingKeys: inout Set<String>, fittedContents: inout [UKRankingRowView], suppressNonMismatchStale: Bool
    ) -> [UIView] {
        guard let placement else { return [] }
        switch placement {
        case .none, .inline:
            return []
        case .pending:
            if case let .failed(issue)? = spotlightStates[instrument] {
                let inline = UKServiceStatusInlineView(issue, scope: "leaderboards.spotlight.\(instrument.rawValue)") { [weak self] in
                    Task {
                        await self?.loadSpotlight(instrument)
                        self?.renderCards(background: true)
                    }
                }
                return [ukPadded(inline, UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14))]
            }
            return [ukSpotlightLoadingRow(identifier: "fst.leaderboards.card.\(instrument.rawValue).spotlight.loading")]
        case .unranked:
            if case let .loaded(spotlightPayload)? = spotlightStates[instrument],
               let disclosure = InstrumentStatsCard.RankProvenance.spotlightDisclosure(
                   for: spotlightPayload,
                   boardPublicationId: boardPublicationId,
                   isOffline: session.dataRouter.connectivity == .offline
               ) {
                let banner = UKFreshnessDisclosureView(message: disclosure.message, symbol: disclosure.symbol)
                banner.accessibilityIdentifier = "fst.leaderboards.card.\(instrument.rawValue).spotlight.stale"
                if disclosure.publicationMismatch {
                    return [ukPadded(banner, UIEdgeInsets(top: 6, left: 14, bottom: 8, right: 14))]
                }
                if suppressNonMismatchStale { return [ukCardMessage("Not yet ranked on \(instrument.label).", identifier: "fst.leaderboards.card.\(instrument.rawValue).spotlight.unranked")] }
                return [
                    ukCardMessage("Not yet ranked on \(instrument.label).", identifier: "fst.leaderboards.card.\(instrument.rawValue).spotlight.unranked"),
                    ukPadded(banner, UIEdgeInsets(top: 6, left: 14, bottom: 8, right: 14)),
                ]
            }
            return [ukCardMessage("Not yet ranked on \(instrument.label).", identifier: "fst.leaderboards.card.\(instrument.rawValue).spotlight.unranked")]
        case let .footer(entry):
            let rowKey = "spotlight:\(entry.accountId)"
            survivingKeys.insert(rowKey)
            let allowed = entry.hasAccount && profileAccess.allowsPlayer(entry.accountId)
            var model = UKRankingRowModels.account(entry: entry, metric: rankBy, isSelected: true, columns: columns, allowsProfile: allowed)
            model.identifier = "fst.leaderboards.card.\(instrument.rawValue).spotlight"
            let route = AccountRankingRow.route(entry)
            let tap: (() -> Void)? = allowed ? { [weak self] in
                self?.context.navigator?.selectDetail(route)
            } : nil
            let pair: (control: UKCardRowControl, rowView: UKRankingRowView)
            if let existing = retained.rowControls[rowKey] {
                existing.rowView.apply(model)
                existing.control.update(selectedBand: true, onTap: tap)
                pair = existing
            } else {
                let row = UKRankingRowView()
                row.apply(model)
                let control = UKCardRowControl(content: row, selectedBand: true, onTap: tap)
                pair = (control, row)
                retained.rowControls[rowKey] = pair
            }
            fittedContents.append(pair.rowView)
            var result: [UIView] = [pair.control]
            if case let .loaded(spotlightPayload)? = spotlightStates[instrument],
               let disclosure = InstrumentStatsCard.RankProvenance.spotlightDisclosure(
                   for: spotlightPayload,
                   boardPublicationId: boardPublicationId,
                   isOffline: session.dataRouter.connectivity == .offline
               ), disclosure.publicationMismatch || !suppressNonMismatchStale {
                let banner = UKFreshnessDisclosureView(message: disclosure.message, symbol: disclosure.symbol)
                banner.accessibilityIdentifier = "fst.leaderboards.card.\(instrument.rawValue).spotlight.stale"
                result.append(ukPadded(banner, UIEdgeInsets(top: 6, left: 14, bottom: 8, right: 14)))
            }
            return result
        }
    }

    private func bandCard(_ bandType: BandType, width: CGFloat) -> UIView {
        let id = LeaderboardsScreen.quickLink(for: bandType).id
        let retained = retainedCards[id] ?? finishCard(
            id: id, containerIdentifier: "fst.leaderboards.band-card.\(bandType.rawValue)",
            header: cardHeader(bandType.label, instrument: nil),
            section: UKGroupSectionView(nil, rows: .flush(separatorInset: UKLeaderboardMetrics.horizontalPadding))
        )
        populateBandCard(retained, bandType: bandType, width: width)
        return retained.container
    }

    private func populateBandCard(_ retained: RetainedCard, bandType: BandType, width: CGFloat) {
        let focused = UIAccessibility.isVoiceOverRunning
            ? (UIAccessibility.focusedElement(using: .notificationVoiceOver) as? UIView) : nil
        let hadFocusInSection = focused.map { $0.isDescendant(of: retained.section) } ?? false
        let focusedRowIndex = focused.flatMap { view in
            retained.orderedRows.firstIndex { view === $0 || view.isDescendant(of: $0) }
        }
        let focusedWasAction = focused.map { view in
            retained.actionButton.map { view === $0 || view.isDescendant(of: $0) } ?? false
        } ?? false
        let metric = rankBy.bandMetric
        let state = bandStates[bandType] ?? .loading
        var rows: [UIView] = []
        var action: UIView?
        var fittedContents: [UKRankingRowView] = []
        var fitUpdater: ((CGFloat) -> Void)?
        var survivingKeys = Set<String>()
        switch state {
        case .loading:
            rows = skeleton()
        case let .failed(issue):
            let inline = UKServiceStatusInlineView(issue, scope: "leaderboards.\(bandType.rawValue)") { [weak self] in
                Task { await self?.loadBand(bandType) }
            }
            rows = [ukPadded(inline, UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14))]
        case let .loaded(payload):
            let entries = payload.rankings.entries
            if let disclosure = RankingBoardDisclosure.resolve(isStale: payload.isStale, provenPublicationId: payload.publicationId,
                observedPublicationId: payload.observedPublicationId, sessionPublicationId: session.publicationId,
                sessionUnresolvedPublicationId: session.unresolvedPublicationId,
                isOffline: session.dataRouter.connectivity == .offline, identifier: "fst.leaderboards.band-card.\(bandType.rawValue).board-stale") {
                rows.append(ukPadded(UKFreshnessDisclosureView(message: disclosure.message, symbol: disclosure.symbol,
                    identifier: "fst.leaderboards.band-card.\(bandType.rawValue).board-stale"), UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)))
            }
            if entries.isEmpty {
                rows.append(ukCardMessage("No ranked \(bandType.label.lowercased()) yet."))
            } else {
                let columns = UKRankingRowModels.fittingSongs(
                    LeaderboardRowColumns.bandRankings(entries, metric: metric),
                    names: entries.map { RankingRowName(name: $0.membersLabel) },
                    sectionWidth: width, rowInset: 0, pageColumns: 1, traits: traitCollection
                )
                for entry in entries {
                    let rowKey = "band:\(bandType.rawValue):\(entry.teamKey)"
                    survivingKeys.insert(rowKey)
                    let allowed = profileAccess.allowsBand(entry.bandId, type: bandType, team: entry.teamKey)
                    let model = UKRankingRowModels.band(entry: entry, metric: metric, columns: columns, allowsBand: allowed)
                    let route = BandRankingRow.route(entry, bandType: bandType)
                    let tap: (() -> Void)? = allowed ? { [weak self] in
                        self?.context.navigator?.selectDetail(route)
                    } : nil
                    let pair: (control: UKCardRowControl, rowView: UKRankingRowView)
                    if let existing = retained.rowControls[rowKey] {
                        existing.rowView.apply(model)
                        existing.control.update(selectedBand: false, onTap: tap)
                        pair = existing
                    } else {
                        let row = UKRankingRowView()
                        row.apply(model)
                        let control = UKCardRowControl(content: row, selectedBand: false, onTap: tap)
                        pair = (control, row)
                        retained.rowControls[rowKey] = pair
                    }
                    fittedContents.append(pair.rowView)
                    rows.append(pair.control)
                }
                let actionTitle = ViewAllCta.viewFullLeaderboard
                let detail: AppRoute = .bandRankings(bandType: bandType.rawValue)
                if let existingAction = retained.actionButton {
                    existingAction.update(title: actionTitle, card: bandType.label, detail: detail, context: context)
                    action = existingAction
                } else {
                    let button = UKPurpleActionButton(
                        title: actionTitle, card: bandType.label,
                        identifier: "fst.leaderboards.band-card.\(bandType.rawValue).view-all",
                        detail: detail, context: context
                    )
                    retained.actionButton = button
                    action = button
                }
                fitUpdater = { [weak self, entries, fittedContents] width in
                    guard let self else { return }
                    let fitted = UKRankingRowModels.fittingSongs(
                        LeaderboardRowColumns.bandRankings(entries, metric: metric),
                        names: entries.map { RankingRowName(name: $0.membersLabel) },
                        sectionWidth: width, rowInset: 0, pageColumns: 1,
                        traits: self.traitCollection
                    )
                    fittedContents.forEach { $0.applyColumns(fitted) }
                }
            }
        }
        for stale in retained.rowControls.keys where !survivingKeys.contains(stale) {
            retained.rowControls.removeValue(forKey: stale)
        }
        if action == nil { retained.actionButton = nil }
        let previousRows = retained.orderedRows
        retained.section.setRows(rows)
        retained.section.setAction(action)
        retained.orderedRows = rows
        cardWidthUpdates[retained.id] = fitUpdater ?? { _ in }
        if hadFocusInSection, focused?.isDescendant(of: retained.section) != true {
            UIAccessibility.post(
                notification: .layoutChanged,
                argument: focusFallback(
                    focusedRowIndex: focusedRowIndex,
                    focusedWasAction: focusedWasAction,
                    previousRows: previousRows,
                    newRows: rows,
                    container: retained.container
                )
            )
        }
    }
}

extension UKLeaderboardsViewController: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) { quickLinks.scrollViewDidScroll() }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { flushDeferredBackgroundRender() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        flushDeferredBackgroundRender()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        flushDeferredBackgroundRender()
    }

    private var isScrollInteracting: Bool {
        let animating: Bool
        if #available(iOS 17.4, *) {
            animating = scroll.isScrollAnimating
        } else {
            animating = false
        }
        return scroll.isTracking || scroll.isDragging || scroll.isDecelerating || animating
    }

    private func flushDeferredBackgroundRender() {
        guard hasDeferredBackgroundRender, !isScrollInteracting else { return }
        renderCards(background: true)
    }
}
#endif
