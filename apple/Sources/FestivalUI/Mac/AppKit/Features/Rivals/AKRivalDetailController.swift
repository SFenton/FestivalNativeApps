#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - All Rivals

/// The native full list for one scope, grouped into Ahead and Behind.
@MainActor
final class AKAllRivalsController: AKRivalsListController {
    private let routeScope: RivalScope
    private var scope: RivalScope { routeScope.coerced(experimentalRanks: experimentalRanks) }

    /// - Parameters:
    ///   - context: The one shared model and navigator.
    ///   - scope: The scope that produced the originating list.
    init(context: AKContext, scope: RivalScope) {
        routeScope = scope
        super.init(context: context)
    }

    override var pageIdentity: String { "\(super.pageIdentity)|\(scope.debugToken)|\(experimentalRanks)" }
    override func configurePage() { title = AllRivalsScreen.title(for: scope) }
    override var pageHeading: AKRivalsGroup? {
        AKRivalsGroup("page-title", title: AllRivalsScreen.title(for: scope), identifier: "fst.all-rivals.title")
    }

    override func loadPage() {
        guard session.selectedPlayer != nil else { showChooseProfile(); return }
        let scope = scope
        let instruments = AKRivalsSettings.instruments(for: scope)
        guard !instruments.isEmpty else {
            setState(.empty("Unknown Category", "This rivals list could not be identified."))
            return
        }
        setState(.loading("Loading rivals"))
        startPageLoad { [weak self, session] in
            do {
                let rows: [AKRivalsRow]
                switch scope {
                case .song where instruments.count > 1:
                    var lists: [RivalsListResponse] = []
                    for instrument in instruments {
                        try Task.checkCancellation()
                        lists.append(try await session.rivalsList(instrument: instrument))
                    }
                    let common = RivalCommonRivals.intersect(lists)
                    rows = AKRivalsRow.rows(above: common.above, below: common.below, limit: nil)
                case .song:
                    rows = AKRivalsRow.rows(try await session.rivalsList(instrument: instruments[0]))
                case let .leaderboard(_, rank):
                    rows = AKRivalsRow.rows(try await session.leaderboardRivals(instrument: instruments[0], rankBy: rank))
                case let .combo(token, _):
                    rows = AKRivalsRow.rows(try await session.rivalsComboList(token: token))
                }
                guard !Task.isCancelled, let self else { return }
                if rows.isEmpty {
                    self.setState(.empty("No Rivals Yet", "No rivals have been found for this scope yet."))
                } else {
                    let buckets = AllRivalsBucket.group(rows, direction: \.direction)
                    self.setGroups(buckets.map { bucket in
                        AKRivalsGroup(bucket.section.id, title: bucket.section.title, items: bucket.rows.map {
                            $0.item(scope: scope, navigator: self.context.navigator, split: true)
                        })
                    })
                }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.setState(.failed(ServiceIssue(error), "Rivals Unavailable"), retry: { [weak self] in self?.reload() })
            }
        }
    }
}

// MARK: - Rival comparison

/// Shared native detail loading, song lookup and toolbar action for Rival Detail and Rivalry.
@MainActor
class AKRivalComparisonController: AKRivalsListController {
    let rivalId: String
    let routeName: String?
    let routeScope: RivalScope?
    private var response: RivalDetailResponse?
    private var songs: [String: Song] = [:]
    private var profileIdentifier = "fst.rival-detail.view-profile"
    private var catalogueTask: Task<Void, Never>?
    private var catalogueSettled = false
    private var generation = 0

    /// - Parameters:
    ///   - context: The section's shared model and navigator.
    ///   - rivalId: Rival account ID.
    ///   - name: Known display name.
    ///   - scope: The originating scope, if known.
    ///   - identifier: The page's stable View Profile action ID.
    init(context: AKContext, rivalId: String, name: String?, scope: RivalScope?, identifier: String) {
        self.rivalId = rivalId
        routeName = name
        routeScope = scope
        self.profileIdentifier = identifier
        super.init(context: context)
    }

    var scope: RivalScope? { routeScope?.coerced(experimentalRanks: experimentalRanks) }
    var displayName: String? { response?.rival.displayName ?? routeName }
    override var pageIdentity: String { "\(super.pageIdentity)|\(rivalId)|\(scope?.debugToken ?? "")|\(experimentalRanks)" }
    override var pageMenus: PageToolMenuState {
        var menu = PageToolMenuState()
        menu.profile = ProfilePageMenuCommands(viewRivalProfile: { [weak self] in self?.viewProfile() })
        return menu
    }
    override var toolbarActions: [AKToolbarAction] {
        [AKToolbarAction(.init(profileIdentifier), title: "View Profile", symbol: "person.crop.circle", action: #selector(profileAction))] + super.toolbarActions
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        if response != nil, !catalogueSettled, catalogueTask == nil { loadCatalogue() }
    }

    override func cancelPendingLoads() -> Bool {
        let interrupted = super.cancelPendingLoads()
        catalogueTask?.cancel()
        catalogueTask = nil
        generation &+= 1
        return interrupted
    }

    override func loadPage() {
        response = nil
        songs = [:]
        catalogueSettled = false
        guard session.selectedPlayer != nil else { showChooseProfile(); return }
        setState(.loading(loadingLabel))
        let rivalId = rivalId
        let scope = scope
        let visible = instruments
        let generation = generation
        loadCatalogue()
        startPageLoad { [weak self, session] in
            do {
                let detail = try await session.rivalDetail(forScope: scope, rivalId: rivalId, visibleInstruments: visible)
                guard !Task.isCancelled, let self, self.generation == generation else { return }
                self.response = detail
                self.render(detail)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, let self, self.generation == generation else { return }
                self.setState(.failed(ServiceIssue(error), "Rivals Unavailable"), retry: { [weak self] in self?.reload() })
            }
        }
    }

    /// Resolves only real catalogue songs; a held or failed lookup cannot block the comparison.
    private func loadCatalogue() {
        guard !suspended, catalogueTask == nil, !catalogueSettled, let account = session.selectedPlayer?.accountId else { return }
        let generation = generation
        let publication = session.publicationRevision
        catalogueTask = Task { @MainActor [weak self, session] in
            defer { if self?.generation == generation { self?.catalogueTask = nil } }
            do {
                let catalogue = try await session.catalog()
                guard !Task.isCancelled, let self, self.generation == generation,
                      self.session.selectedPlayer?.accountId == account, self.session.publicationRevision == publication else { return }
                self.songs = Dictionary(catalogue.catalog.songs.map { ($0.songId, $0) }, uniquingKeysWith: { first, _ in first })
                self.catalogueSettled = true
                if let response = self.response { self.render(response) }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, let self, self.generation == generation else { return }
            }
        }
    }

    /// The loading text for this comparison page.
    var loadingLabel: String { "Loading rival detail" }
    /// - Parameter response: A matching, fully loaded comparison.
    func render(_ response: RivalDetailResponse) {}

    /// - Parameters:
    ///   - song: The compared song.
    ///   - rival: The rival's resolved name.
    /// - Returns: A single native row with canonical spoken copy and the catalogue navigation.
    func songItem(_ song: RivalSongComparison, rival: String) -> AKRivalsItem {
        let match = songs[song.songId]
        let delta = abs(song.rankDelta)
        let badge = song.rankDelta > 0 ? "▲ \(delta)" : song.rankDelta < 0 ? "▼ \(delta)" : "= 0"
        let player = session.selectedPlayer?.displayName ?? "You"
        let detail = "#\(song.userRank) \(player)   #\(song.rivalRank) \(rival)   \(badge)"
        let benchmark = RivalPillWidthBenchmark(playerName: player, rivalName: rival, songs: response?.songs ?? [song])
        return AKRivalsItem("fst.rivalry.song.\(song.id)", title: song.title ?? match?.title ?? song.songId,
                            subtitle: song.artist ?? match?.artist ?? "", detail: detail,
                            label: RivalSongRowContent.accessibilityLabel(for: song, rivalName: rival),
                            symbol: "music.note", action: match.map { song in { [weak self] in self?.context.navigator?.push(.songDetail(song)) } },
                            song: match, status: song.rankDelta, instrument: Instrument(rawValue: song.instrument), wraps: true,
                            pills: [.init(title: "#\(song.userRank) \(player)", status: song.rankDelta),
                                    .init(title: "#\(song.rivalRank) \(rival)", status: -song.rankDelta)],
                            pillSamples: [benchmark.playerSample, benchmark.rivalSample], badge: badge)
    }

    @objc private func profileAction() { viewProfile() }
    private func viewProfile() { context.navigator?.push(.player(accountId: rivalId, displayName: displayName)) }
}

/// A rival's themed song categories, with up to five songs and a View All action in each.
@MainActor
final class AKRivalDetailController: AKRivalComparisonController {
    /// - Parameters:
    ///   - context: The section's shared model and navigator.
    ///   - rivalId: Rival account ID.
    ///   - name: Known display name.
    ///   - scope: The originating scope, if known.
    init(context: AKContext, rivalId: String, name: String?, scope: RivalScope?) {
        super.init(context: context, rivalId: rivalId, name: name, scope: scope, identifier: "fst.rival-detail.view-profile")
    }

    override func configurePage() { title = routeName ?? "Rival" }
    override var pageHeading: AKRivalsGroup? {
        AKRivalsGroup("page-title", title: displayName ?? routeName ?? "Rival", subtitle: RivalDetailScreen.subtitle(for: scope),
                      identifier: "fst.rival-detail.title")
    }
    override func render(_ response: RivalDetailResponse) {
        title = response.rival.displayName ?? routeName ?? "Rival"
        let categories = RivalCategorization.categorize(response.songs)
        guard !categories.isEmpty else {
            setState(.empty("No Shared Songs", "You and this rival don't share any scored songs yet."))
            return
        }
        let name = response.rival.displayName ?? routeName ?? "Rival"
        let scope = scope
        setGroups(categories.map { category in
            AKRivalsGroup(category.key, title: category.title, subtitle: category.subtitle,
                          items: category.songs.prefix(5).map { songItem($0, rival: name) },
                          action: AKRivalsItem("fst.rival-detail.category.\(category.key).view-all", title: ViewAllCta.viewAll,
                                               label: ViewAllCta.name(label: ViewAllCta.viewAll, card: category.title), action: { [weak self] in
                guard let self else { return }
                self.context.navigator?.push(.rivalry(rivalId: self.rivalId, mode: category.key, name: name, scope: scope))
            }))
        })
    }
}

/// The full flat song list for one rival category.
@MainActor
final class AKRivalryController: AKRivalComparisonController {
    private let mode: String

    /// - Parameters:
    ///   - context: The section's shared model and navigator.
    ///   - rivalId: Rival account ID.
    ///   - mode: The category key.
    ///   - name: Known display name.
    ///   - scope: The originating scope, if known.
    init(context: AKContext, rivalId: String, mode: String, name: String?, scope: RivalScope?) {
        self.mode = mode
        super.init(context: context, rivalId: rivalId, name: name, scope: scope, identifier: "fst.rivalry.view-profile")
    }

    override var loadingLabel: String { "Loading rivalry" }
    override func configurePage() { title = RivalryScreen.title(for: mode) }
    override var pageHeading: AKRivalsGroup? {
        AKRivalsGroup("page-title", title: RivalryScreen.title(for: mode), subtitle: RivalryScreen.subtitle(rivalName: displayName),
                      identifier: "fst.rivalry.title")
    }
    override func render(_ response: RivalDetailResponse) {
        guard let category = RivalCategorization.categorize(response.songs).first(where: { $0.key == mode }),
              !category.songs.isEmpty else {
            setState(.empty("No Songs", "There are no songs in this category."))
            return
        }
        let name = response.rival.displayName ?? routeName ?? "Rival"
        setGroups([AKRivalsGroup(mode, title: "", items: category.songs.map { songItem($0, rival: name) })])
    }
}
#endif
