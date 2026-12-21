#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Score History

/// `/songs/:songId/:instrument/history` (ports ``PlayerHistoryScreen``): every tracked
/// score of the selected player on one song and instrument under the song header, sortable
/// through the Sort page tool; the best score purple wherever the sort puts it.
@MainActor
final class UKPlayerHistoryViewController: UKSongBoardViewController {
    private let instrument: Instrument
    private var state: PlayerHistoryScreen.LoadState = .loading
    private var sortMode: PlayerScoreSortMode
    private var sortAscending: Bool
    private var loadTask: Task<Void, Never>?
    private var lastKey: String?
    private var syncObserver: UKSyncRefreshObserver?
    private let observations = UKObservationBag()

    /// Creates the page.
    ///
    /// - Parameters:
    ///   - context: The screen's context.
    ///   - song: Song whose history to show.
    ///   - instrument: Chart whose history to show.
    init(context: UKContext, song: Song, instrument: Instrument) {
        self.instrument = instrument
        let sort = PagePreferenceStore().value(PagePreferences.scoreHistorySort)
        sortMode = sort.mode
        sortAscending = sort.ascending
        super.init(
            context: context, song: song, idPrefix: "fst.history", spinnerLabel: "Loading Score History",
            spinnerIdentifier: "fst.history.gate", initiallyLoading: false
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var rowInset: CGFloat { PlayerHistoryScreen.rowVerticalInset }
    override var captionText: String? { caption }
    override var captionTitle: String { instrument.label }
    override var captionInstrument: Instrument? { instrument }
    override var boardSubtitle: String? { "Score History" }
    private var caption: String { "\(instrument.label) · Score History" }

    private var requestKey: String? {
        session.selectedPlayer.map(\.accountId)
    }

    private var entries: [ScoreHistoryEntry]? {
        guard session.selectedPlayer != nil, case let .loaded(payload) = state, payload.state == .available else { return nil }
        return payload.entries(songId: song.songId, instrument: instrument)
    }

    private var sortAvailable: Bool { !(entries ?? []).isEmpty }

    // MARK: Lifecycle

    override func boardDidLoad() {
        boardView.separateCards = true
        boardView.rowSpacing = 2 * rowInset
        boardView.rowsInsets = NSDirectionalEdgeInsets(top: rowInset, leading: 16, bottom: BottomChromeSpacing.pageEndGap, trailing: 16)
        boardView.columnsProvider = { [weak self, weak boardView] width in
            guard let self else { return 1 }
            if traitCollection.preferredContentSizeCategory.isAccessibilityCategory { return 1 }
            return WideColumns.count(
                layout: ukLayout,
                size: CGSize(width: width, height: boardView?.bounds.height ?? 0),
                subPage: ukIsSplitSubPage
            )
        }
        boardView.gate.update(key: 0, isLoading: false)
        boardView.collectionView.accessibilityIdentifier = idPrefix
        updatePinnedTitle()
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.publication, .selectedPlayerScores, .offlineData], view: view) { [weak self] in
            self?.startLoad(background: true)
        }
        observations.observe { [weak self] in
            guard let self else { return }
            let key = requestKey
            if isViewLoaded, key != lastKey {
                lastKey = key
                if key != nil { startLoad() } else { state = .loading; render() }
            }
        }
        lastKey = requestKey
        if requestKey != nil { startLoad() } else { render() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncObserver?.viewWillAppear()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        syncObserver?.viewDidAppear()
    }

    override func layoutKeyChanged() { render() }

    override var ukPageTools: [UKPageTool] {
        guard sortAvailable else { return [] }
        let item = UIBarButtonItem(title: "Sort", image: UIImage(systemName: "arrow.up.arrow.down"), primaryAction: UIAction { [weak self] _ in
            self?.presentSort()
        })
        item.accessibilityIdentifier = "fst.history.sort.open"
        item.accessibilityLabel = "Sort"
        item.accessibilityValue = PlayerScoreHistorySort.spokenValue(mode: sortMode, ascending: sortAscending)
        UKPageToolAppearance.apply(
            active: PlayerScoreHistorySort.isCustomized(mode: sortMode, ascending: sortAscending),
            to: item
        )
        return [UKPageTool(
            order: PageToolOrder.primary,
            item: item,
            verticalBarPlacement: .bottomRail,
            showsTitleInBottomRow: true
        )]
    }

    // MARK: Sort

    private func presentSort() {
        let sheet = UKPlayerHistorySortViewController(mode: sortMode, ascending: sortAscending) { [weak self] mode, ascending in
            guard let self else { return }
            sortMode = mode
            sortAscending = ascending
            PagePreferenceStore().set(
                PagePreferences.scoreHistorySort,
                PlayerHistorySortPreference(mode: mode, ascending: ascending)
            )
            ukPageToolsDidChange()
            render()
            boardView.scrollToTop(animated: !UKAccessibility.reduceMotion)
        }
        UKSheet.present(sheet, from: self, title: "Sort Player Scores", closeIdentifier: "fst.history.sort.close", size: .compact)
    }

    // MARK: Loading

    private func startLoad(background: Bool = false) {
        guard let accountId = session.selectedPlayer?.accountId else { return }
        loadTask?.cancel()
        let requested = requestKey
        if !background { state = .loading }
        render()
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let payload = try await session.songHistory(accountId: accountId, songId: song.songId)
                try Task.checkCancellation()
                guard requested == requestKey else { return }
                state = .loaded(payload)
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard requested == requestKey else { return }
                if !background { state = .failed(ServiceIssue(error)) } else if case .loaded = state {} else { state = .failed(ServiceIssue(error)) }
            }
            ukPageToolsDidChange()
            render(refreshReason: background ? .backgroundSync : .userIntentChange)
        }
    }

    // MARK: Render

    private func button(_ title: String, identifier: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.filled()
        let colors = UKAccentText.prominentColors(increasedContrast: UKAccessibility.moreContrast)
        configuration.title = title
        configuration.baseBackgroundColor = colors.fill
        configuration.baseForegroundColor = colors.label
        let button = UIButton(configuration: configuration)
        button.accessibilityIdentifier = identifier
        button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    private func message() -> UIView {
        if session.selectedPlayer == nil {
            return UKEmptyStateView(
                "No Profile Selected", systemImage: "person.crop.circle", subtitle: "Select a player to view score history.",
                identifier: "fst.history.no-player",
                actions: [button("Choose Profile", identifier: "fst.history.choose-profile") { [weak self] in self?.context.navigator?.presentProfile() }]
            )
        }
        switch state {
        case .loading:
            let loading = UKLoadingView(accessibilityLabel: "Loading Score History", placement: .fill)
            loading.accessibilityIdentifier = "fst.history.loading"
            return loading
        case let .failed(issue):
            let status = UKServiceStatusView(issue, title: "History Unavailable") { [weak self] in self?.startLoad() }
            status.accessibilityIdentifier = "fst.history.error"
            return status
        case let .loaded(payload):
            switch payload.state {
            case .unregistered:
                // Unavailable, not empty: keeps its failure title and Retry (R1, R8).
                let status = UKServiceStatusView(
                    .other(message: "Score history is only available for registered users."), title: "History Unavailable",
                    systemImage: "clock.badge.xmark"
                ) { [weak self] in self?.startLoad() }
                status.accessibilityIdentifier = "fst.history.unregistered"
                return status
            case .syncing:
                let status = UKServiceStatusView(
                    .other(message: "Score history is still syncing for this player. Check back soon."), title: "History Is Syncing"
                ) { [weak self] in self?.startLoad() }
                status.accessibilityIdentifier = "fst.history.syncing"
                return status
            case .available:
                return UKEmptyStateView(
                    "No Score History", systemImage: "clock.arrow.circlepath", subtitle: "No score history for this instrument.",
                    identifier: "fst.history.empty"
                )
            }
        }
    }

    private func render(refreshReason: InPlaceRefreshReason = .userIntentChange) {
        guard isViewLoaded else { return }
        updatePinnedTitle()
        var heads: [(id: String, view: UIView)] = []
        var rows: [(id: String, row: UKLeaderboardRow)] = []
        if let header = makeHeader(
            instrument: instrument,
            text: caption,
            identifier: "fst.history.header"
        ) {
            heads.append(("header", header))
        }
        if let entries, !entries.isEmpty {
            let sorted = PlayerScoreHistorySort.sorted(entries, mode: sortMode, ascending: sortAscending)
            let best = PlayerScoreHistorySort.highScoreIndex(in: sorted)
            let seasonColumn = ScoreRowSeasonPolicy.showsColumn(.historyList, width: Double(boardView.bounds.width))
            let columns = LeaderboardRowColumns.scoreHistory(entries.map(\.newScore))
            var occurrences: [String: Int] = [:]
            for (index, entry) in sorted.enumerated() {
                let model = UKBoardScoreHistoryRowView.Model(
                    entry: entry, isBest: index == best, seasonColumn: seasonColumn, currentSeason: session.catalogCurrentSeason,
                    columns: columns, identifier: "fst.history.row.\(index)"
                )
                let base = "\(entry.songId)|\(entry.instrument)|\(entry.season ?? -1)|\(entry.changedAt)|\(entry.newScore)"
                let occurrence = occurrences[base, default: 0]
                occurrences[base] = occurrence + 1
                rows.append(("\(base)|\(occurrence)", UKLeaderboardRow(
                    kind: .history, make: { UKBoardScoreHistoryRowView() }, apply: { ($0 as? UKBoardScoreHistoryRowView)?.apply(model) },
                    isSelectedBand: false, bare: true, onTap: nil, bindingSignature: String(reflecting: entry)
                )))
            }
        } else {
            let holder = UIView()
            holder.translatesAutoresizingMaskIntoConstraints = false
            let content = message()
            content.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: holder.leadingAnchor), content.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
                content.topAnchor.constraint(equalTo: holder.topAnchor), content.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
                holder.heightAnchor.constraint(greaterThanOrEqualToConstant: max(1, boardView.bounds.height - 200)),
            ])
            heads.append(("message", holder))
        }
        boardView.setContent(headViews: heads, rowItems: rows, refreshReason: refreshReason)
        boardView.chrome.arrangedSubviews.forEach { boardView.chrome.removeArrangedSubview($0); $0.removeFromSuperview() }
    }
}

// MARK: - Sort sheet

/// Score History's sort choices (``PlayerHistorySortSheet``): Date, Score, Accuracy or
/// Season, ascending or descending, applied as they are made, with a red reset.
final class UKPlayerHistorySortViewController: UKModalListViewController {
    private var mode: PlayerScoreSortMode
    private var ascending: Bool
    private let onApply: (PlayerScoreSortMode, Bool) -> Void

    /// Creates the sheet.
    ///
    /// - Parameters:
    ///   - mode: Applied sort key.
    ///   - ascending: Applied direction.
    ///   - onApply: Called on every change.
    init(mode: PlayerScoreSortMode, ascending: Bool, onApply: @escaping (PlayerScoreSortMode, Bool) -> Void) {
        self.mode = mode
        self.ascending = ascending
        self.onApply = onApply
        super.init(nibName: nil, bundle: nil)
        listIdentifier = "fst.history.sort.form"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func build() {
        let modes = PlayerScoreSortMode.allCases.map { choice in
            radioRow(choice.label, identifier: "fst.history.sort.mode.\(choice.rawValue)", selected: { [unowned self] in
                mode == choice
            }) { [unowned self] in
                mode = choice
                onApply(mode, ascending)
            }
        }
        addSection(
            "Mode", identifier: "fst.history.sort.mode", rows: modes,
            footer: "Choose which property to sort your score history by."
        )
        let direction = UKSortDirectionControl(
            ascending: ascending, identifier: "fst.history.sort.direction",
            ascendingDetail: "Oldest first, low to high", descendingDetail: "Newest first, high to low"
        )
        direction.onChange = { [unowned self] value in
            ascending = value
            onApply(mode, ascending)
        }
        addSection("Sort Direction", rows: [customRow(direction)])
        addResetSection(
            title: "Reset Sort Settings",
            hint: "Restore sort mode and direction to their defaults.",
            identifier: "fst.history.sort.reset"
        ) { [unowned self] in
            mode = PlayerScoreHistorySort.defaultMode
            ascending = PlayerScoreHistorySort.defaultAscending
            direction.ascending = ascending
            onApply(mode, ascending)
        }
    }
}
#endif
