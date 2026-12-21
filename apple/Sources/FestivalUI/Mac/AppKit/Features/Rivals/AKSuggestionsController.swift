#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Suggestions

/// The native Mac Suggestions list, with one generated mix and live persisted filters.
@MainActor
final class AKSuggestionsController: AKRivalsListController {
    private(set) lazy var model = SuggestionsViewModel(filter: PagePreferenceStore(defaults: settings).value(PagePreferences.suggestionsFilter))
    private var modelObservation: AKObservation?
    private var continuation: Task<Void, Never>?
    private var refreshingMix = false
    private var account: String?
    private var publication: Int?
    private var lastRendered = -1
    private(set) var renderedMixGeneration = -1
    private var lastMore: Bool?
    private var renderedInstruments: [Instrument]?
    private var renderedSeason: Int?

    override var firstRunPage: FirstRunPageKey? { .suggestions }
    override var pageIdentity: String { "\(super.pageIdentity)|\(instruments)" }
    override var pageMenus: PageToolMenuState {
        var menu = PageToolMenuState()
        if showsFilter { menu.page = PageMenuCommands(filter: { [weak self] in self?.filter() }) }
        return menu
    }
    override var toolbarActions: [AKToolbarAction] {
        guard showsFilter else { return super.toolbarActions }
        return [AKToolbarAction(.init("fst.suggestions.filter-button"), title: "Filter", symbol: "line.3.horizontal.decrease.circle",
                                action: #selector(filterAction))] + super.toolbarActions
    }
    private var showsFilter: Bool { session.selectedPlayer != nil && session.playerLoadState == .available }

    override func configurePage() {
        title = "Suggestions"
        modelObservation = AKObservation(track: { [weak self] in
            guard let self else { return }
            _ = self.model.categories
            _ = self.model.loadState
            _ = self.model.isLoadingMore
            _ = self.model.hasMore
            _ = self.model.batchGeneration
            _ = self.model.mixGeneration
            _ = self.model.currentSeason
            _ = self.model.filter
        }, apply: { [weak self] in self?.render() })
    }

    override func viewDidDisappear() {
        model.cancelLookahead()
        super.viewDidDisappear()
        modelObservation?.cancel()
        modelObservation = nil
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        if modelObservation == nil {
            modelObservation = AKObservation(track: { [weak self] in
                guard let self else { return }
                _ = self.model.categories
                _ = self.model.loadState
                _ = self.model.isLoadingMore
                _ = self.model.hasMore
                _ = self.model.batchGeneration
                _ = self.model.mixGeneration
                _ = self.model.currentSeason
                _ = self.model.filter
            }, apply: { [weak self] in self?.render() })
        }
    }

    override func refresh() async {
        guard !suspended, !refreshingMix, session.selectedPlayer != nil else { return }
        if model.loadState == .loading, model.categories.isEmpty { return }
        refreshingMix = true
        defer { refreshingMix = false }
        beginNewMix()
        await model.ensureLoaded(session: session)
        guard !Task.isCancelled, !suspended else { return }
        render()
        continuationIfNearEnd()
    }

    override func cancelPendingLoads() -> Bool {
        let interrupted = super.cancelPendingLoads()
        let paging = continuation != nil
        continuation?.cancel()
        continuation = nil
        if interrupted && model.categories.isEmpty { model.invalidate() }
        return interrupted || paging
    }

    override func loadPage() {
        let identity = session.selectedPlayer?.accountId
        guard let identity else {
            account = nil
            model.invalidate()
            setState(.empty("No Profile Selected", "Select a player to see personalized suggestions."))
            showChooseProfile("No Profile Selected", message: "Select a player to see personalized suggestions.")
            return
        }
        if account != identity || publication != session.publicationRevision
            || session.playerLoadState == .syncing || session.playerLoadState.isFailure {
            account = identity
            publication = session.publicationRevision
            model.invalidate()
            lastRendered = -1
        }
        if session.playerLoadState == .syncing {
            setState(.paused("This player's scores are still being published. Check back soon."), retry: { [weak self] in
                guard let self else { return }
                self.startPageLoad { [session = self.session] in await session.refreshSelectedPlayer() }
            })
            return
        }
        if case let .failed(issue) = session.playerLoadState {
            setState(.failed(issue, "Could Not Load Player"), retry: { [weak self] in
                guard let self else { return }
                self.startPageLoad { [session = self.session] in await session.refreshSelectedPlayer() }
            })
            return
        }
        startPageLoad { [weak self, model, session] in
            await model.ensureLoaded(session: session)
            guard !Task.isCancelled, let self else { return }
            self.render()
            self.continuationIfNearEnd()
        }
        render()
    }

    private func render() {
        guard !suspended, session.selectedPlayer != nil else { return }
        if session.playerLoadState == .syncing || session.playerLoadState.isFailure { return }
        if model.candidatesPaused {
            setState(.paused("The Item Shop updated before the song list. Picks resume once Songs update."),
                     retry: { [weak self] in self?.reload() })
            return
        }
        let categories = model.visibleCategories(appVisibleInstruments: Set(instruments))
        switch model.loadState {
        case .idle: setState(.loading("Loading Suggestions"))
        case .loading where categories.isEmpty:
            setState(.loading("Loading Suggestions"))
        case let .failed(issue):
            setState(.failed(issue, "Could Not Load Suggestions"), retry: { [weak self] in self?.reload() })
        case .loaded where categories.isEmpty:
            if model.hasMore {
                setState(.loading("Loading Suggestions"))
                if !refreshingMix { continueMix() }
            } else {
                let text = model.filter.isActive() ? "No suggestions match your filters." : "Play some songs to get personalized suggestions."
                setState(.empty("No Suggestions", text))
            }
        default:
            guard !categories.isEmpty else { return }
            guard scroll.isHidden || lastRendered != model.batchGeneration || renderedMixGeneration != model.mixGeneration || model.filter != renderedFilter
                    || lastMore != model.hasMore || renderedInstruments != instruments || renderedSeason != model.currentSeason else { return }
            lastRendered = model.batchGeneration
            renderedMixGeneration = model.mixGeneration
            lastMore = model.hasMore
            renderedFilter = model.filter
            renderedInstruments = instruments
            renderedSeason = model.currentSeason
            setGroups(categories.map { category in
                AKRivalsGroup(category.key, title: category.title, subtitle: category.description,
                              items: category.songs.map { suggestionRow($0, category: category) },
                              identifier: "fst.suggestions.category.\(category.key)")
            }, footer: model.hasMore ? nil : "Start New Mix", action: model.hasMore ? nil : { [weak self] in
                guard let self else { return }
                self.beginNewMix()
                self.continueMix()
            })
        }
    }

    private var renderedFilter: SuggestionFilterSettings?

    /// - Parameters:
    ///   - item: The generated song and its own chart/score annotations.
    ///   - category: The owning category and its optional chart.
    /// - Returns: The reusable, actionable native row with independent visual and spoken metadata.
    func suggestionRow(_ item: SuggestionSongItem, category: SuggestionCategory) -> AKRivalsItem {
        let instrument = item.instrument ?? category.instrument
        let subtitle = [item.song.artist, item.song.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
        return AKRivalsItem("fst.suggestions.row.\(item.id)", title: item.song.title, subtitle: subtitle,
                            detail: metadata(item, category: category, instrument: instrument),
                            label: accessibleLabel(item, category: category, instrument: instrument, subtitle: subtitle),
                            symbol: "music.note", action: { [weak self] in self?.context.navigator?.push(.songDetail(item.song)) },
                            song: item.song, wraps: true,
                            stars: SuggestionRowLayout.showsStars(categoryKey: category.key) ? item.stars : nil)
    }

    private func metadata(_ item: SuggestionSongItem, category: SuggestionCategory, instrument: Instrument?) -> String {
        switch SuggestionRowLayout.forCategory(category.key) {
        case .hidden:
            return category.key.lowercased().hasPrefix("variety_pack") ? item.instrument?.label ?? "" : ""
        case .rival:
            var values: [String] = []
            if SuggestionRowLayout.showsRivalName(categoryKey: category.key), let rival = item.rivalName { values.append(rival) }
            if let delta = item.rivalRankDelta, delta != 0 { values.append(signedDelta(delta)) }
            if let instrument { values.append(instrument.label) }
            return values.joined(separator: " · ")
        case .unfcAccuracy:
            return unfcAccuracy(item.percent).map { "\(ScoreFormatting.accuracy($0))%" } ?? ""
        case .season:
            return season(item, instrument: instrument).map { "S\($0)" } ?? ""
        case .percentile:
            return [item.percentileDisplay, instrument?.label].compactMap { $0 }.joined(separator: " · ")
        case .singleInstrument:
            var values: [String] = []
            if category.key.lowercased().hasPrefix("near_fc") {
                if item.fullCombo == true { values.append("FC") }
                if let percent = item.percent, percent.isFinite, (0...100).contains(percent) {
                    values.append("\(ScoreFormatting.accuracy(percent * 10_000))%")
                }
            }
            if let instrument { values.append(instrument.label) }
            return values.joined(separator: " · ")
        case .instrumentChips:
            let scores = session.selectedPlayerScores[item.song.songId] ?? [:]
            let badges = SongInstrumentStatusPolicy.badges(for: item.song, visibleInstruments: Set(instruments), scores: scores)
            return badges.map(\.announcement).joined(separator: "; ")
        }
    }

    private func accessibleLabel(_ item: SuggestionSongItem, category: SuggestionCategory, instrument: Instrument?, subtitle: String) -> String {
        var values = [item.song.title, subtitle].filter { !$0.isEmpty }
        switch SuggestionRowLayout.forCategory(category.key) {
        case .rival:
            let showsRivalName = SuggestionRowLayout.showsRivalName(categoryKey: category.key)
            if showsRivalName, let rival = item.rivalName { values.append(rival) }
            if let delta = item.rivalRankDelta, delta != 0 {
                let rival = showsRivalName ? nil : item.rivalName ?? namedRival(category)
                let change = SuggestionRowLayout.rivalDeltaAccessibilityLabel(delta: delta, rivalName: rival)
                values.append(change)
            }
            if let instrument { values.append(instrument.label) }
        case .unfcAccuracy:
            if let accuracy = unfcAccuracy(item.percent) {
                let tint = try? ScoreFormatting.accuracyTint(accuracy)
                values.append(SongMetadataField.accuracy(accuracy, fullCombo: false, percentageVisible: true, tint: tint).announcement)
            }
        case .season:
            if let season = season(item, instrument: instrument) {
                values.append(SongMetadataField.season(season, current: model.currentSeason == season).announcement)
            }
        case .singleInstrument where category.key.lowercased().hasPrefix("near_fc"):
            if item.fullCombo == true { values.append("Full combo") }
            if let percent = item.percent, percent.isFinite, (0...100).contains(percent) {
                values.append("accuracy \(ScoreFormatting.accuracy(percent * 10_000)) percent")
            }
            if let instrument { values.append(instrument.label) }
        default:
            if SuggestionRowLayout.showsStars(categoryKey: category.key), let label = StarRating.scoreLabel(item.stars) {
                values.append(label)
            }
            let detail = metadata(item, category: category, instrument: instrument)
            if !detail.isEmpty { values.append(detail) }
        }
        return values.joined(separator: ", ")
    }

    /// - Parameter percent: The source's not-yet-FC score accuracy on a 0–100 scale.
    /// - Returns: Expanded accuracy with its decimal precision, below 100% when it is not an FC.
    private func unfcAccuracy(_ percent: Double?) -> Double? {
        guard let percent, percent.isFinite, percent > 0 else { return nil }
        return min(percent, 99.9) * 10_000
    }

    /// - Parameters:
    ///   - item: The song whose chart score supplied the season.
    ///   - instrument: A single chart, or nil to use the latest chart season.
    /// - Returns: The positive season, never another chart's value when this chart has none.
    private func season(_ item: SuggestionSongItem, instrument: Instrument?) -> Int? {
        let scores = session.selectedPlayerScores[item.song.songId] ?? [:]
        if let instrument { return scores[instrument]?.season.flatMap { $0 > 0 ? $0 : nil } }
        return scores.values.compactMap(\.season).filter { $0 > 0 }.max()
    }

    /// - Parameter delta: Signed player rank difference; positive means ahead.
    /// - Returns: The compact signed delta shown beside a mixed-rival name.
    private func signedDelta(_ delta: Int) -> String { delta > 0 ? "+\(delta)" : "\(delta)" }

    /// - Parameter category: A category whose native title already names its sole rival.
    /// - Returns: The headline rival when an individual row omitted its annotation.
    private func namedRival(_ category: SuggestionCategory) -> String? {
        let key = category.key.lowercased()
        let title = category.title
        let parts: (String, String)?
        if key.hasPrefix("song_rival_spotlight_") { parts = ("Rival Spotlight: ", "") }
        else if key.hasPrefix("song_rival_gap_") { parts = ("Close the Gap vs ", "") }
        else if key.hasPrefix("song_rival_protect_") { parts = ("Protect Your Lead vs ", "") }
        else if key.hasPrefix("song_rival_slipping_") { parts = ("", " is Pulling Ahead") }
        else if key.hasPrefix("song_rival_dominate_") { parts = ("Dominate ", "") }
        else if key.hasPrefix("song_rival_near_fc") { parts = ("FC These to Beat ", "!") }
        else if key.hasPrefix("song_rival_star_gains") { parts = ("Gain Stars & Beat ", "") }
        else if key.hasPrefix("song_rival_pct_push") { parts = ("Climb Past ", "") }
        else { parts = nil }
        guard let (prefix, suffix) = parts, title.hasPrefix(prefix), title.hasSuffix(suffix) else { return nil }
        let start = title.index(title.startIndex, offsetBy: prefix.count)
        let end = title.index(title.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }
        return String(title[start..<end])
    }

    /// - Returns: The same source with an explicitly fresh rendered mix.
    private func beginNewMix() {
        continuation?.cancel()
        continuation = nil
        model.startNewMix()
    }

    override func continuationIfNearEnd() {
        guard !suspended, model.hasMore, !model.isLoadingMore, model.loadState == .loaded,
              let threshold = groupRows.suffix(3).first?.index else { return }
        let visible = table.rows(in: scroll.contentView.bounds)
        guard visible.location != NSNotFound, visible.location < table.numberOfRows,
              visible.length > 0, NSMaxRange(visible) > threshold else { return }
        // End and fast scrolling can jump past the trigger heading before it has a cell.
        continueMix()
    }

    /// Continue only the current mix, including when filters hide every generated category.
    private func continueMix() {
        guard !suspended, model.hasMore, !model.isLoadingMore, model.loadState == .loaded else { return }
        continuation?.cancel()
        let generation = model.mixGeneration
        continuation = Task { [weak self, model] in
            guard !Task.isCancelled else { return }
            await model.loadMore(expectedMixGeneration: generation)
            if !Task.isCancelled { self?.continuation = nil }
        }
    }

    @objc private func filterAction() { filter() }
    private func filter() {
        guard showsFilter else { return }
        context.navigator?.presentSheet(AKRivalsRoutes.suggestionsFilter(applied: model.filter,
            instruments: instruments, context: context.with(surface: .sheet), change: { [weak self] value in self?.applyFilter(value) }))
    }

    /// Applies a Filter-sheet result and persists it in this page's Settings suite.
    /// - Parameter value: The sheet's new filter.
    func applyFilter(_ value: SuggestionFilterSettings) {
        model.filter = value
        PagePreferenceStore(defaults: settings).set(PagePreferences.suggestionsFilter, value)
        render()
    }
}

private extension SelectedPlayerLoadState {
    var isFailure: Bool { if case .failed = self { return true }; return false }
}
#endif
