#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Rival comparison base

/// What Rival Detail and Rivalry share (``RivalDetailScreen``, ``RivalryScreen``): the rival,
/// the scope (coerced while Experimental Ranks is off), the rival-detail read with the
/// catalogue lookup that lets a song row open its song, the song rows and the View Profile tool.
class UKRivalComparisonViewController: UKRivalsPageViewController, UKPageMenuProviding {
    /// The rival's account id.
    let rivalId: String
    /// The rival's name from the route.
    let routeName: String?
    private let routeScope: RivalScope?
    /// The loaded detail, once read.
    private(set) var detail: RivalDetailResponse?
    lazy var chromeGate = UKChromeRevealGate(owner: self)
    private var songsById: [String: Song] = [:]
    private let profileIdentifier: String
    private var syncObserver: UKSyncRefreshObserver?
    private var loadTask: Task<Void, Never>?
    private var loadGeneration = 0
    private var renderedDetail = false
    private let cards = UKInPlaceStackReconciler<String>()
    var cardGrid: UKProfileColumnGrid?
    private var mountedIDs: [String] = []
    private var allowsProfile = true
    private var profileAccessTask: Task<Void, Never>?

    /// Reuses surviving comparison cards while updating their contents in place.
    func reconcileCards(_ ids: [String], make: (String) -> UIView, update: (String, UIView) -> Void) {
        let motion = InPlaceRefreshMotion.resolve(reason: .backgroundSync, hasLoadedContent: true,
            reduceMotion: UKAccessibility.reduceMotion, stillBackground: DebugAnimationOverride.stillBackground,
            keepFades: DebugAnimationOverride.keepFades, fadeInEnabled: UKFadeIn.isEnabled)
        if let grid = cardGrid {
            for (id, view) in zip(mountedIDs, grid.cellViews) where cards.view(for: id) == nil { cards.remember(id, view: view) }
            cards.reconcile(ids, in: grid.reconcileStack, make: make, update: update, motion: motion)
            grid.setCells(ids.compactMap { cards.view(for: $0) })
        } else {
            let grid = pairedCardGrid(ids.map(make))
            for (id, view) in zip(ids, grid.cellViews) { cards.remember(id, view: view) }
            add(grid)
            cardGrid = grid
        }
        mountedIDs = ids
    }

    /// Whether a comparison already played its entrance.
    var isMountedComparison: Bool { renderedDetail }
    func markComparisonMounted() { renderedDetail = true }
    func mountedCard(_ id: String) -> UIView? { cards.view(for: id) }

    /// Updates a mounted song row in place without rebuilding the view.
    func updateSongRow(
        _ row: UKRivalSongRowView,
        song: RivalSongComparison,
        rivalName: String,
        pillBenchmark: RivalPillWidthBenchmark
    ) {
        let match = songsById[song.songId] ?? songsById[song.songId.lowercased()]
        row.update(
            song: song.hydrated(with: match), albumArt: match?.albumArt, session: session,
            playerName: session.selectedPlayer?.displayName ?? "You",
            rivalName: rivalName, opensSong: match != nil,
            pillBenchmark: pillBenchmark
        )
        if let match {
            row.onSelect = { [weak navigator = context.navigator] in navigator?.push(.songDetail(match)) }
        } else {
            row.onSelect = nil
        }
    }

    /// Creates a new mounted song row.
    func makeSongRow(
        _ song: RivalSongComparison,
        rivalName: String,
        pillBenchmark: RivalPillWidthBenchmark
    ) -> UKRivalSongRowView {
        let match = songsById[song.songId] ?? songsById[song.songId.lowercased()]
        let row = UKRivalSongRowView(
            song: song.hydrated(with: match), albumArt: match?.albumArt, session: session,
            playerName: session.selectedPlayer?.displayName ?? "You",
            rivalName: rivalName, opensSong: match != nil,
            pillBenchmark: pillBenchmark
        )
        if let match {
            row.onSelect = { [weak navigator = context.navigator] in navigator?.push(.songDetail(match)) }
        }
        return row
    }

    /// Creates the page.
    ///
    /// - Parameters:
    ///   - context: The context it was created in.
    ///   - rivalId: Rival account id.
    ///   - name: Rival display name, if known.
    ///   - scope: Scope that produced the tapped row, or nil.
    ///   - profileIdentifier: Identifier of the View Profile tool.
    init(context: UKContext, rivalId: String, name: String?, scope: RivalScope?, profileIdentifier: String) {
        self.rivalId = rivalId
        self.routeName = name
        self.routeScope = scope
        self.profileIdentifier = profileIdentifier
        super.init(context: context)
        chromeGate.onChange = { [weak self] _ in self?.refreshSheetTools() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var experimentalRanks: Bool { UKSettings.bool(ExperimentalRanks.storageKey, default: ExperimentalRanks.defaultValue) }
    override var settingsSignature: AnyHashable { experimentalRanks }
    override var ukChromeRevealGate: UKChromeRevealGate? { chromeGate }

    /// The scope in effect.
    var scope: RivalScope? { routeScope?.coerced(experimentalRanks: experimentalRanks) }

    /// The rival's name: the loaded one, else the route's.
    var displayName: String? { detail?.rival.displayName ?? routeName }

    override var pageTools: [UKPageTool] {
        var tool = Self.tool(title: "View Profile", symbol: "person.crop.circle", identifier: profileIdentifier) { [weak self] in
            self?.viewProfile()
        }
        tool.item.isEnabled = allowsProfile
        tool.verticalBarPlacement = .bottomRail
        tool.showsTitleInBottomRow = true
        return [tool]
    }

    func populatePageMenu(_ state: inout PageToolMenuState) {
        state.profile = ProfilePageMenuCommands(viewRivalProfile: { [weak self] in self?.viewProfile() })
    }

    private func viewProfile() {
        if allowsProfile { context.navigator?.push(.player(accountId: rivalId, displayName: displayName)) }
    }

    private func refreshProfileAccess() {
        profileAccessTask?.cancel()
        profileAccessTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let allowed = await self.session.dataRouter.allowsProfile(self.rivalId)
            guard !Task.isCancelled, self.allowsProfile != allowed else { return }
            self.allowsProfile = allowed
            self.refreshSheetTools()
        }
    }

    /// Drops every retained card view and resets the grid when leaving or emptying the list.
    func clearComparisonCards() {
        cards.removeAll()
        cardGrid = nil
        mountedIDs = []
        renderedDetail = false
    }

    override func reloadPage() {
        loadTask?.cancel()
        loadTask = nil
        loadGeneration += 1
        chromeGate.reset()
        clearComparisonCards()
        super.reloadPage()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncObserver?.viewWillAppear()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        syncObserver?.viewDidAppear()
    }

    /// Reads the rival detail and the catalogue lookup, then calls ``didLoad(_:)``.
    ///
    /// - Parameters:
    ///   - loadingLabel: Spoken label of the spinner.
    func loadDetail(loadingLabel: String) {
        if syncObserver == nil {
            syncObserver = UKSyncRefreshObserver(session: session, domains: [.publication, .selectedPlayerScores, .selectedBandScores, .offlineData], view: view) { [weak self] in
                guard let self else { return false }
                self.refreshProfileAccess()
                self.loadDetail(loadingLabel: loadingLabel)
                return true
            }
        }
        refreshProfileAccess()
        if detail == nil {
            chromeGate.reset()
            showLoading(loadingLabel)
        }
        let scope = scope
        let visible = UKRivalsInstruments.visible()
        loadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let response = try await self.session.rivalDetail(forScope: scope, rivalId: self.rivalId, visibleInstruments: visible)
                if let payload = try? await self.session.catalog() {
                    guard !Task.isCancelled, self.loadGeneration == generation else { return }
                    self.songsById = Dictionary(
                        payload.catalog.songs.map { ($0.songId.lowercased(), $0) }, uniquingKeysWith: { first, _ in first }
                    )
                }
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                self.detail = response
                self.didLoad(response)
                self.chromeGate.revealIfReady(self.detail != nil)
                self.syncObserver?.flushIfNeeded()
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                guard self.detail == nil else { return }
                self.showStatus(ServiceIssue(error), title: "Rivals Unavailable") { [weak self] in self?.loadDetail(loadingLabel: loadingLabel) }
            }
        }
        loadTask = task
        tasks.append(task)
    }

    /// Builds the loaded page. Subclasses override.
    func didLoad(_ detail: RivalDetailResponse) {}
}

// MARK: - Rival Detail

/// `/rivals/:rivalId`: a themed breakdown of every shared song against one rival
/// (``RivalDetailScreen``): the rival's name over the list they belong to, then one card per
/// category (up to five songs, ending in View All), each with its own Quick Links entry.
final class UKRivalDetailViewController: UKRivalComparisonViewController {
    @MainActor
    private final class MountedCategoryCard {
        let group: UKGroupSectionView
        let padded: UIView
        private var rows: [String: UKRivalSongRowView] = [:]
        private var orderedKeys: [String] = []
        private var actionKey: String?

        init(title: String, subtitle: String) {
            let group = UKGroupSectionView(title, subtitle: subtitle)
            self.group = group
            padded = group.ukPadded()
        }

        func update(
            songs: [RivalSongComparison],
            owner: UKRivalDetailViewController,
            rivalName: String,
            pillBenchmark: RivalPillWidthBenchmark,
            actionKey: String,
            makeAction: () -> UIView
        ) {
            let nextKeys = songs.map { "\($0.songId)|\($0.instrument)" }
            let activeSet = Set(nextKeys)
            for key in rows.keys where !activeSet.contains(key) {
                rows.removeValue(forKey: key)
            }
            let orderedViews = songs.map { song -> UKRivalSongRowView in
                let rowKey = "\(song.songId)|\(song.instrument)"
                if let existing = rows[rowKey] {
                    owner.updateSongRow(existing, song: song, rivalName: rivalName, pillBenchmark: pillBenchmark)
                    return existing
                }
                let created = owner.makeSongRow(song, rivalName: rivalName, pillBenchmark: pillBenchmark)
                rows[rowKey] = created
                return created
            }
            if orderedKeys != nextKeys {
                group.setRows(orderedViews)
                orderedKeys = nextKeys
            }
            if self.actionKey != actionKey {
                group.setAction(makeAction())
                self.actionKey = actionKey
            }
        }
    }

    private var mountedCategoryCards: [String: MountedCategoryCard] = [:]

    /// Creates the page.
    ///
    /// - Parameters:
    ///   - context: The context it was created in.
    ///   - rivalId: Rival account id.
    ///   - name: Rival display name, if known.
    ///   - scope: Scope that produced the tapped row, or nil.
    init(context: UKContext, rivalId: String, name: String?, scope: RivalScope?) {
        super.init(
            context: context, rivalId: rivalId, name: name, scope: scope, profileIdentifier: "fst.rival-detail.view-profile"
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var columnInsets: (top: CGFloat, bottom: CGFloat) { (12, BottomChromeSpacing.pageEndGap) }

    private var pageTitle: String { displayName ?? "Rival" }

    override func reloadPage() {
        mountedCategoryCards.removeAll()
        super.reloadPage()
    }

    override func build() {
        ukSetPageTitle(
            pageTitle,
            mode: .inline,
            titleIcon: RivalDetailScreen.subtitleInstrument(for: scope),
            titleSubtitle: RivalDetailScreen.subtitle(for: scope),
            titleIdentifier: "fst.rival-detail.title"
        )
        guard session.selectedPlayer != nil else {
            showChooseProfile()
            return
        }
        makeQuickLinks()
        loadDetail(loadingLabel: "Loading rival detail")
    }

    override func didLoad(_ detail: RivalDetailResponse) {
        let categories = RivalCategorization.categorize(detail.songs)
        guard !categories.isEmpty else {
            mountedCategoryCards.removeAll()
            clearComparisonCards()
            showEmpty("No Shared Songs", systemImage: "music.note.list", subtitle: "You and this rival don't share any scored songs yet.")
            chromeGate.revealIfReady(self.detail != nil)
            return
        }
        showScroll()
        clearQuickLinks()
        column.spacing = 12
        ukSetPageTitle(
            pageTitle,
            mode: .inline,
            titleIcon: RivalDetailScreen.subtitleInstrument(for: scope),
            titleSubtitle: RivalDetailScreen.subtitle(for: scope),
            titleIdentifier: "fst.rival-detail.title"
        )
        let scope = scope
        let rivalName = detail.rival.displayName ?? routeName ?? "Rival"
        let playerName = session.selectedPlayer?.displayName ?? "You"
        let pillBenchmark = RivalPillWidthBenchmark(
            playerName: playerName,
            rivalName: rivalName,
            songs: categories.flatMap { Array($0.songs.prefix(5)) }
        )
        let activeKeys = Set(categories.map(\.key))
        for key in mountedCategoryCards.keys where !activeKeys.contains(key) {
            mountedCategoryCards.removeValue(forKey: key)
        }
        let categoriesByKey = Dictionary(uniqueKeysWithValues: categories.map { ($0.key, $0) })
        let indexByKey = Dictionary(uniqueKeysWithValues: categories.enumerated().map { ($0.element.key, $0.offset) })
        let configureCard: (String, MountedCategoryCard) -> Void = { [weak self] key, card in
            guard let self, let category = categoriesByKey[key] else { return }
            let actionName = detail.rival.displayName ?? self.routeName ?? ""
            let actionKey = "\(category.key)|\(category.title)|\(actionName)|\(String(describing: scope))"
            card.update(
                songs: Array(category.songs.prefix(5)),
                owner: self,
                rivalName: rivalName,
                pillBenchmark: pillBenchmark,
                actionKey: actionKey
            ) { [weak self] in
                UKPurpleActionButton(
                    title: ViewAllCta.viewAll, card: category.title,
                    identifier: "fst.rival-detail.category.\(category.key).view-all"
                ) { [weak self] in
                    guard let self else { return }
                    self.context.navigator?.push(.rivalry(rivalId: self.rivalId, mode: category.key, name: detail.rival.displayName ?? self.routeName, scope: scope))
                }
            }
        }
        reconcileCards(categories.map(\.key), make: { key in
            let category = categoriesByKey[key]!
            let card = MountedCategoryCard(title: category.title, subtitle: category.subtitle)
            configureCard(key, card)
            mountedCategoryCards[key] = card
            if !isMountedComparison, let index = indexByKey[key] {
                UKFadeIn.fadeIn(card.padded, staggerIndex: index)
            }
            return card.padded
        }, update: { key, _ in
            guard let card = mountedCategoryCards[key] else { return }
            configureCard(key, card)
        })
        for category in categories {
            if let host = mountedCard(category.key) { registerQuickLink(category.quickLinkSection, view: host) }
        }
        markComparisonMounted()
        chromeGate.revealIfReady(self.detail != nil)
    }
}

// MARK: - Rivalry

/// `/rivals/:rivalId/rivalry`: the full song list of one category (``RivalryScreen``), led by
/// the section name over the rival's name. One flat list, so no Quick Links.
final class UKRivalryViewController: UKRivalComparisonViewController {
    @MainActor
    private final class MountedSongCard {
        let row: UKRivalSongRowView
        let view: UIView

        init(row: UKRivalSongRowView) {
            self.row = row
            view = UKRivalCards.section(rows: [row])
        }
    }

    private let mode: String
    private var mountedSongCards: [String: MountedSongCard] = [:]

    /// Creates the page.
    ///
    /// - Parameters:
    ///   - context: The context it was created in.
    ///   - rivalId: Rival account id.
    ///   - mode: The category key.
    ///   - name: Rival display name, if known.
    ///   - scope: Scope forwarded from Rival Detail.
    init(context: UKContext, rivalId: String, mode: String, name: String?, scope: RivalScope?) {
        self.mode = mode
        super.init(context: context, rivalId: rivalId, name: name, scope: scope, profileIdentifier: "fst.rivalry.view-profile")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var columnInsets: (top: CGFloat, bottom: CGFloat) { (12, BottomChromeSpacing.pageEndGap) }

    private var pageTitle: String { RivalryScreen.title(for: mode) }
    private var subtitle: String { RivalryScreen.subtitle(rivalName: displayName) }

    override func reloadPage() {
        mountedSongCards.removeAll()
        super.reloadPage()
    }

    override func build() {
        ukSetPageTitle(
            pageTitle,
            mode: .inline,
            titleSubtitle: subtitle,
            titleIdentifier: "fst.rivalry.title"
        )
        guard session.selectedPlayer != nil else {
            showChooseProfile()
            return
        }
        loadDetail(loadingLabel: "Loading rivalry")
    }

    override func didLoad(_ detail: RivalDetailResponse) {
        guard let category = RivalCategorization.categorize(detail.songs).first(where: { $0.key == mode }), !category.songs.isEmpty else {
            mountedSongCards.removeAll()
            clearComparisonCards()
            showEmpty("No Songs", systemImage: "music.note.list", subtitle: "There are no songs in this category.")
            chromeGate.revealIfReady(self.detail != nil)
            return
        }
        showScroll()
        column.spacing = 12
        ukSetPageTitle(
            pageTitle,
            mode: .inline,
            titleSubtitle: subtitle,
            titleIdentifier: "fst.rivalry.title"
        )
        let rivalName = detail.rival.displayName ?? routeName ?? "Rival"
        let playerName = session.selectedPlayer?.displayName ?? "You"
        let pillBenchmark = RivalPillWidthBenchmark(
            playerName: playerName,
            rivalName: rivalName,
            songs: category.songs
        )
        let ids = category.songs.map { "\($0.songId)|\($0.instrument)" }
        let songsByKey = Dictionary(zip(ids, category.songs), uniquingKeysWith: { first, _ in first })
        let activeSet = Set(ids)
        for key in mountedSongCards.keys where !activeSet.contains(key) {
            mountedSongCards.removeValue(forKey: key)
        }
        reconcileCards(ids, make: { key in
            guard let song = songsByKey[key] else { return UIView() }
            let row = makeSongRow(song, rivalName: rivalName, pillBenchmark: pillBenchmark)
            row.accessibilityIdentifier = "fst.rivalry.song.\(song.songId)"
            let card = MountedSongCard(row: row)
            mountedSongCards[key] = card
            return card.view
        }, update: { key, _ in
            guard let song = songsByKey[key], let card = mountedSongCards[key] else { return }
            updateSongRow(card.row, song: song, rivalName: rivalName, pillBenchmark: pillBenchmark)
            card.row.accessibilityIdentifier = "fst.rivalry.song.\(song.songId)"
        })
        if !isMountedComparison { UKFadeIn.fadeIn(cardGrid ?? UIView()); markComparisonMounted() }
        chromeGate.revealIfReady(self.detail != nil)
    }
}
#endif
