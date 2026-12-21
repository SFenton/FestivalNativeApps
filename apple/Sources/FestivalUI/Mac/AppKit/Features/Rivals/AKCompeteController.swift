#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Compete

/// The native Mac Compete hub, reusing the one renderer-independent Top-5 and rivals model.
@MainActor
final class AKCompeteController: AKRivalsListController {
    private var model = CompeteHubModel()
    private var modelObservation: AKObservation?
    private var measuredWidth: CGFloat = 0
    private var songsFits: [RankingScope: Bool] = [:]

    override var firstRunPage: FirstRunPageKey? { .compete }
    override func configurePage() {
        title = "Compete"
        observeModel()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let width = max(0, table.bounds.width)
        guard width > 0, width != measuredWidth else { return }
        measuredWidth = width
        guard let key = model.key, !model.isLoading(for: key), !scroll.isHidden else { return }
        let fits = songsFits(for: key, width: width)
        guard fits != songsFits else { return }
        songsFits = fits
        table.enumerateAvailableRowViews { row, _ in
            guard let cell = row.view(atColumn: 0) as? AKRivalsCell,
                  let item = self.rankingItem(identifier: cell.accessibilityIdentifier()) else { return }
            cell.configure(item)
            self.configureRankingAccessibility(cell, item: item)
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        modelObservation?.cancel()
        modelObservation = nil
    }

    override func viewWillAppear() {
        // The observation applies immediately. Subscribe while still suspended so the
        // previous failure can't replace the retry spinner installed by the superclass.
        if modelObservation == nil { observeModel() }
        super.viewWillAppear()
    }

    override func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let view = super.tableView(tableView, viewFor: tableColumn, row: row)
        view?.setAccessibilityValue(nil)
        if let cell = view as? AKRivalsCell, let item = rankingItem(identifier: cell.accessibilityIdentifier()) {
            cell.configure(item)
            configureRankingAccessibility(cell, item: item)
        }
        return view
    }

    private func observeModel() {
        modelObservation?.cancel()
        modelObservation = AKObservation(track: { [weak self] in
            guard let self else { return }
            _ = self.model.key
            _ = self.model.boards
            _ = self.model.rivals
            _ = self.model.spotlights
        }, apply: { [weak self] in
            guard let self, !self.suspended, let key = self.model.key, !self.model.isLoading(for: key) else { return }
            self.render(key)
        })
    }

    override func cancelPendingLoads() -> Bool {
        guard super.cancelPendingLoads() else { return false }
        if let key = model.key, model.progress(for: key).isSettled { return false }
        // A cancelled task group may still be draining its in-flight keys on a fast return.
        model = CompeteHubModel()
        if !suspended { observeModel() }
        return true
    }

    override func needsReloadOnReturn() -> Bool {
        guard let key = model.key else { return false }
        let progress = model.progress(for: key)
        return progress.isSettled && !progress.isComplete
    }

    override func loadPage() {
        guard session.selectedPlayer != nil else { showChooseProfile(); return }
        let key = CompetePageLoadKey(instruments: instruments, session: session)
        setState(.loading("Loading Compete"))
        startPageLoad { [weak self, model, session] in
            await model.load(key, session: session)
            guard !Task.isCancelled, let self else { return }
            self.render(key)
        }
    }

    private func render(_ key: CompetePageLoadKey) {
        if let issue = model.fullPageIssue(for: key) {
            setState(.failed(issue, "Compete unavailable"), retry: { [weak self] in self?.reload() })
            return
        }
        measuredWidth = max(0, table.bounds.width)
        songsFits = songsFits(for: key, width: measuredWidth)
        if key.scopes.isEmpty {
            setGroups([
                AKRivalsGroup("leaderboards", title: "Leaderboards", items: [
                    AKRivalsItem("fst.compete.no-instruments", title: "Enable at least one instrument in Settings to see leaderboards.")
                ]),
                AKRivalsGroup("rivals", title: "Rivals", items: [
                    AKRivalsItem("fst.compete.no-rivals", title: "Enable at least one instrument in Settings to see rivals.")
                ]),
            ])
            return
        }
        var groups = [AKRivalsGroup("leaderboards", title: "Leaderboards")]
        var rivalGroups = [AKRivalsGroup("rivals", title: "Rivals")]
        for scope in key.scopes {
            let board = model.boards[scope] ?? .loading
            let rivals = model.rivals[scope] ?? .loading
            let title = scope.label
            let route: AppRoute = switch scope {
            case let .instrument(instrument): .fullRankings(instrument: instrument, rankBy: CompetePreviewSpotlight.metric.rawValue)
            case let .combo(combo): .fullComboRankings(combo: combo, rankBy: CompetePreviewSpotlight.metric.rawValue)
            }
            var boardItems: [AKRivalsItem] = []
            switch board {
            case .loading: boardItems.append(AKRivalsItem("fst.compete.loading", title: "Loading"))
            case let .failed(issue): boardItems.append(error(issue))
            case let .loaded(payload) where payload.rankings.entries.isEmpty:
                boardItems.append(AKRivalsItem("fst.compete.empty.\(scope.id)", title: "No ranked \(title) players yet."))
            case let .loaded(payload):
                boardItems = payload.rankings.entries.map { entry in
                    let selected = entry.accountId.caseInsensitiveCompare(session.selectedPlayer?.accountId ?? "") == .orderedSame
                    return rankingItem(entry, scope: scope, selected: selected, showsSongs: songsFits[scope] ?? true)
                }
                if let spotlight = model.spotlights[scope] {
                    boardItems.append(rankingItem(spotlight, scope: scope, selected: true, spotlight: true,
                                                  showsSongs: songsFits[scope] ?? true))
                }
            }
            let boardAction = AKRivalsItem("fst.compete.leaderboard-card.\(scope.id).view-all", title: ViewAllCta.viewFullLeaderboard,
                                           label: ViewAllCta.name(label: ViewAllCta.viewFullLeaderboard, card: title), action: { [weak self] in self?.context.navigator?.push(route) })
            if case .loaded = board, !payloadIsEmpty(board) {
                groups.append(AKRivalsGroup("board.\(scope.id)", title: title, items: boardItems, action: boardAction))
            } else {
                groups.append(AKRivalsGroup("board.\(scope.id)", title: title, items: boardItems))
            }
            let rivalScope: RivalScope = switch scope {
            case let .instrument(instrument): .song(instruments: [instrument.rawValue])
            case let .combo(combo): .combo(token: combo.comboId, instruments: combo.instruments.map(\.rawValue))
            }
            let rivalItems: [AKRivalsItem]
            switch rivals {
            case .loading: rivalItems = [AKRivalsItem("fst.compete.rivals.loading", title: "Loading")]
            case let .failed(issue): rivalItems = [error(issue)]
            case let .loaded(response) where response.isEmpty:
                rivalItems = [AKRivalsItem("fst.compete.rivals.empty.\(scope.id)", title: "No rivals found for \(title) yet.")]
            case let .loaded(response):
                rivalItems = AKRivalsRow.rows(response, limit: 3).map { $0.item(scope: rivalScope, navigator: context.navigator, split: true) }
            }
            let rivalAction = AKRivalsItem("fst.compete.rivals.\(scope.id).view-all", title: ViewAllCta.viewAllRivals,
                                           label: ViewAllCta.name(label: ViewAllCta.viewAllRivals, card: title),
                                           action: { [weak self] in self?.context.navigator?.push(.allRivals(scope: rivalScope)) })
            if case let .loaded(response) = rivals, !response.isEmpty {
                rivalGroups.append(AKRivalsGroup("rivals.\(scope.id)", title: "\(title) Rivals", items: rivalItems, action: rivalAction))
            } else {
                rivalGroups.append(AKRivalsGroup("rivals.\(scope.id)", title: "\(title) Rivals", items: rivalItems))
            }
        }
        setGroups(groups + rivalGroups)
    }

    /// - Parameters:
    ///   - key: The loaded page and its ranking scopes.
    ///   - width: The table's measured section width; every card is one full-width section.
    /// - Returns: Whether each section's widest row fits with its songs shown.
    private func songsFits(for key: CompetePageLoadKey, width: CGFloat) -> [RankingScope: Bool] {
        var fits: [RankingScope: Bool] = [:]
        for scope in key.scopes {
            guard case let .loaded(payload) = model.boards[scope] else { continue }
            let rows = payload.rankings.entries + (model.spotlights[scope].map { [$0] } ?? [])
            fits[scope] = Self.rankingSongsFit(rows, sectionWidth: width, textScale: textScale)
        }
        return fits
    }

    /// Rebinds the real row for a section-width change without reloading the native table.
    private func rankingItem(identifier: String) -> AKRivalsItem? {
        guard let key = model.key else { return nil }
        for scope in key.scopes {
            if identifier == "fst.compete.leaderboard-card.\(scope.id).spotlight", let entry = model.spotlights[scope] {
                return rankingItem(entry, scope: scope, selected: true, spotlight: true, showsSongs: songsFits[scope] ?? true)
            }
            let prefix = "fst.compete.ranking.\(scope.id)."
            guard identifier.hasPrefix(prefix), case let .loaded(payload) = model.boards[scope] else { continue }
            let account = String(identifier.dropFirst(prefix.count))
            if let entry = payload.rankings.entries.first(where: { $0.accountId == account }) {
                let selected = account.caseInsensitiveCompare(session.selectedPlayer?.accountId ?? "") == .orderedSame
                return rankingItem(entry, scope: scope, selected: selected, showsSongs: songsFits[scope] ?? true)
            }
        }
        return nil
    }

    /// The spotlight keeps its action as its name and exposes its data as a native AX value.
    private func configureRankingAccessibility(_ cell: AKRivalsCell, item: AKRivalsItem) {
        guard let key = model.key, let scope = key.scopes.first(where: {
            item.id == "fst.compete.leaderboard-card.\($0.id).spotlight"
        }), let entry = model.spotlights[scope] else { return }
        let songs = RankingsCountText.spokenSongs(entry.songsLabel(for: CompetePreviewSpotlight.metric))
        cell.setAccessibilityValue([entry.displayName, songs, entry.totalScore.formatted()].compactMap { $0 }.joined(separator: ", "))
    }

    /// The native Rivals table's 14 pt side padding is outside each ranking row's content.
    static let rankingRowInset: CGFloat = 28

    /// Measures the real row's widest name and numeric columns at the native fonts.
    ///
    /// - Parameters:
    ///   - entries: Every preview row, followed by its separate spotlight when present.
    ///   - sectionWidth: The measured width of the native section.
    ///   - textScale: The table's native accessibility text scale.
    /// - Returns: The shared songs-column decision for all rows of this section.
    static func rankingSongsFit(_ entries: [AccountRankingEntry], sectionWidth: CGFloat, textScale: CGFloat) -> Bool {
        let columns = LeaderboardRowColumns.rankings(entries, metric: CompetePreviewSpotlight.metric)
        let body = AKRivalsListController.font(.body, scale: textScale)
        let numeric = NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize * textScale,
                                                       weight: .semibold)
        let names = entries.map { $0.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown Player" }
        let nameWidth = names.map { ($0 as NSString).size(withAttributes: [.font: body]).width }.max() ?? 0
        let columnWidth = [columns.rankLabel, columns.songsLabel, columns.ratingLabel].compactMap { $0 }.reduce(CGFloat.zero) {
            $0 + ceil(($1 as NSString).size(withAttributes: [.font: $1 == columns.rankLabel ? body : numeric]).width)
        }
        let separator = ceil((" · " as NSString).size(withAttributes: [.font: numeric]).width)
        let required = AKRivalsCell.artworkSize + 10 + columnWidth + ceil(nameWidth) + separator + RankingRowLayout.columnSpacing * 3
        let available = RankingSongsFit.rowWidth(section: sectionWidth, rowInset: rankingRowInset, columns: 1)
        return columns.fittingSongs(availableWidth: Double(available), requiredWidth: Double(required)).showsSongs
    }

    private func rankingItem(_ entry: AccountRankingEntry, scope: RankingScope, selected: Bool,
                             spotlight: Bool = false, showsSongs: Bool) -> AKRivalsItem {
        let name = entry.displayName ?? "Unknown Player"
        let rawRank = entry.rank(for: CompetePreviewSpotlight.metric)
        let rank = rawRank > 0 ? rawRank : nil
        let rankText = rank.map { "#\($0) " } ?? ""
        let songs = entry.songsLabel(for: CompetePreviewSpotlight.metric)
        let spokenSongs = RankingsCountText.spokenSongs(songs)
        let score = entry.totalScore.formatted()
        let detail = showsSongs ? "\(songs) · \(score)" : score
        let label = spotlight ? CompetePreviewSpotlight.action(for: entry).footerLabel(for: .player, rank: rawRank)
            : [rank.map(String.init), name, selected ? "you" : nil, spokenSongs, score].compactMap { $0 }.joined(separator: ", ")
        return AKRivalsItem(spotlight ? "fst.compete.leaderboard-card.\(scope.id).spotlight" : "fst.compete.ranking.\(scope.id).\(entry.accountId)",
                            title: "\(rankText)\(name)", detail: detail, label: label, symbol: "trophy",
                            action: { [weak self] in
                                guard let self else { return }
                                self.context.navigator?.push(spotlight ? CompetePreviewSpotlight.route(for: entry, scope: scope)
                                    : .player(accountId: entry.accountId, displayName: entry.displayName))
                            },
                            contextMenu: !spotlight && entry.hasAccount ? .player(accountId: entry.accountId, displayName: entry.displayName) : nil,
                            wraps: true)
    }

    private func payloadIsEmpty(_ board: RankLoadState<RankingsPayload>) -> Bool {
        if case let .loaded(payload) = board { return payload.rankings.entries.isEmpty }
        return true
    }

    private func error(_ issue: ServiceIssue) -> AKRivalsItem {
        AKRivalsItem("fst.compete.error", title: issue.title ?? "Compete unavailable", subtitle: issue.message,
                     detail: "Retry", action: { [weak self] in self?.reload() })
    }
}
#endif
