#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Player score history

/// The selected player's sortable score history for a single chart.
@MainActor
final class AKPlayerHistoryViewController: AKRankingsPage {
    private var song: Song
    private let instrument: Instrument
    private let preferences: PagePreferenceStore
    private var state: PlayerHistoryScreen.LoadState = .loading
    private var mode: PlayerScoreSortMode
    private var ascending: Bool
    private var task: Task<Void, Never>?
    private var generation = 0
    private var account: String?
    private var interrupted = false
    private let choose = NSButton(title: "Choose Profile", target: nil, action: nil)

    /// - Parameters:
    ///   - context: The owning context.
    ///   - song: The history's song.
    ///   - instrument: The history's chart.
    ///   - preferences: The owning window's history sort domain.
    ///   - textScale: Scale the board typography together with the history heading.
    init(context: AKContext, song: Song, instrument: Instrument, preferences: PagePreferenceStore = PagePreferenceStore(),
         textScale: CGFloat = 1) {
        self.song = song
        self.instrument = instrument
        self.preferences = preferences
        let sort = preferences.value(PagePreferences.scoreHistorySort)
        mode = sort.mode
        ascending = sort.ascending
        super.init(context: context, identifier: "fst.history.rows", title: song.title, textScale: textScale)
    }

    private var entries: [ScoreHistoryEntry] {
        guard case let .loaded(payload) = state, payload.state == .available else { return [] }
        return payload.entries(songId: song.songId, instrument: instrument)
    }

    override var pageMenus: PageToolMenuState {
        var state = PageToolMenuState()
        if !entries.isEmpty { state.page = PageMenuCommands(sort: { [weak self] in self?.presentSort() }) }
        return state
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.setAccessibilityIdentifier("fst.history")
        view.setAccessibilityRole(.group)
        view.setAccessibilityElement(false)
        songHeader(song, board: instrument.label, instrument: instrument, identifier: "fst.history.header", history: true)
        choose.target = self
        choose.action = #selector(chooseProfile)
        choose.setAccessibilityIdentifier("fst.history.choose-profile")
        choose.isHidden = true
        add(choose)
        refreshAction = { [weak self] in self?.load() }
        load()
    }

    override func rankingsPublicationDidChange() {
        generation += 1
        task?.cancel()
        task = nil
        interrupted = false
        state = .loading
        choose.isHidden = true
        resolveSong(song.songId, prefix: "fst.history") { [weak self] resolved in
            guard let self else { return }
            song = resolved
            updateSongHeading(resolved, board: instrument.label)
            load()
        }
    }

    override func inputsChanged(accountChanged: Bool, publicationChanged: Bool) {
        if accountChanged && !publicationChanged { load() }
        super.inputsChanged(accountChanged: accountChanged, publicationChanged: publicationChanged)
    }

    override func rankingsDidDisappear() {
        interrupted = interrupted || task != nil
        task?.cancel(); task = nil; generation += 1
    }

    override func rankingsDidReturn() {
        if interrupted { load() }
        else if case .failed = state { load() }
    }

    private func load() {
        guard rankingsVisible else { interrupted = true; return }
        guard songReady else { return }
        interrupted = false
        task?.cancel()
        task = nil
        generation += 1
        let requested = generation
        let revision = context.session.publicationRevision
        account = context.session.selectedPlayer?.accountId
        guard let account else {
            state = .loading
            show(.empty("No Profile Selected", "Select a player to view score history."), identifier: "fst.history.no-player")
            choose.isHidden = false
            table.setRows([])
            return
        }
        choose.isHidden = true
        state = .loading
        show(.loading("Loading Score History"), identifier: "fst.history.loading")
        task = Task { [weak self, session = context.session, songID = song.songId] in
            do {
                let payload = try await session.songHistory(accountId: account, songId: songID)
                guard !Task.isCancelled, let self, rankingsVisible, generation == requested, self.account == account,
                      revision == session.publicationRevision else { return }
                try await finishBoardReload()
                guard !Task.isCancelled, rankingsVisible, generation == requested, self.account == account,
                      revision == session.publicationRevision else { return }
                task = nil
                state = .loaded(payload)
            } catch is CancellationError { return }
            catch let error as URLError where error.code == .cancelled { return }
            catch {
                guard !Task.isCancelled, let self, rankingsVisible, generation == requested, self.account == account,
                      revision == session.publicationRevision else { return }
                task = nil
                state = .failed(ServiceIssue(error))
            }
            self?.render()
            self?.pageToolsDidChange()
        }
    }

    private func render() {
        switch state {
        case .loading:
            break
        case let .failed(issue):
            show(.failed(issue, "History Unavailable"), retry: { [weak self] in self?.load() }, identifier: "fst.history.error")
        case let .loaded(payload):
            switch payload.state {
            case .unregistered:
                show(.failed(.other(message: "Score history is only available for registered users."), "History Unavailable"), retry: { [weak self] in self?.load() }, identifier: "fst.history.unregistered")
            case .syncing:
                show(.failed(.other(message: "Score history is still syncing for this player. Check back soon."), "History Is Syncing"), retry: { [weak self] in self?.load() }, identifier: "fst.history.syncing")
            case .available:
                if entries.isEmpty {
                    show(.empty("No Score History", "No score history for this instrument."), identifier: "fst.history.empty")
                } else {
                    show(nil)
                }
            }
        }
        let sorted = PlayerScoreHistorySort.sorted(entries, mode: mode, ascending: ascending)
        let best = PlayerScoreHistorySort.highScoreIndex(in: sorted)
        table.setRows(sorted.enumerated().map { index, entry in
            AKRankingRow.history(entry, index: index, best: index == best, currentSeason: context.session.catalogCurrentSeason)
        })
    }

    private func presentSort() {
        let controller = AKHistorySortController(mode: mode, ascending: ascending) { [weak self] mode, ascending in
            guard let self else { return }
            self.mode = mode
            self.ascending = ascending
            self.preferences.set(PagePreferences.scoreHistorySort, PlayerHistorySortPreference(mode: mode, ascending: ascending))
            render()
            scroll.contentView.scroll(to: .zero)
            pageToolsDidChange()
        }
        context.navigator?.presentPopover(controller, from: .view(view, NSRect(x: view.bounds.maxX - 32, y: view.bounds.maxY - 32, width: 28, height: 28)))
    }

    @objc private func chooseProfile() { context.navigator?.presentProfile() }

    isolated deinit { task?.cancel() }
}

/// The native sort popover uses the same typed sort preference as the shared history page.
@MainActor
private final class AKHistorySortController: NSViewController {
    private var mode: PlayerScoreSortMode
    private var ascending: Bool
    private let apply: (PlayerScoreSortMode, Bool) -> Void
    private let modeControl = NSPopUpButton(frame: .zero, pullsDown: false)
    private let direction = NSSegmentedControl(labels: ["Ascending", "Descending"], trackingMode: .selectOne, target: nil, action: nil)
    private let summary = NSTextField(labelWithString: "")

    init(mode: PlayerScoreSortMode, ascending: Bool, apply: @escaping (PlayerScoreSortMode, Bool) -> Void) {
        self.mode = mode
        self.ascending = ascending
        self.apply = apply
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 208))
        preferredContentSize = view.frame.size
        modeControl.addItems(withTitles: PlayerScoreSortMode.allCases.map(\.label))
        modeControl.selectItem(at: PlayerScoreSortMode.allCases.firstIndex(of: mode) ?? 0)
        modeControl.target = self
        modeControl.action = #selector(changed)
        modeControl.setAccessibilityIdentifier("fst.history.sort.mode")
        modeControl.setAccessibilityLabel("Sort By")
        direction.selectedSegment = ascending ? 0 : 1
        direction.target = self
        direction.action = #selector(changed)
        direction.setAccessibilityIdentifier("fst.history.sort.direction")
        direction.setAccessibilityLabel("Sort Direction")
        let heading = NSTextField(labelWithString: "Sort Direction")
        AKLayout.heading(heading)
        summary.font = .preferredFont(forTextStyle: .footnote)
        summary.textColor = .secondaryLabelColor
        updateSummary()
        let reset = NSButton(title: "Reset Sort Settings", target: self, action: #selector(resetSort))
        reset.setAccessibilityIdentifier("fst.history.sort.reset")
        let stack = NSStackView(views: [modeControl, heading, direction, summary, reset])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        AKLayout.pin(stack, in: view)
    }

    private func updateSummary() {
        summary.stringValue = ascending ? "Oldest first, low to high" : "Newest first, high to low"
        direction.setAccessibilityHelp(summary.stringValue)
    }

    @objc private func changed() {
        let index = modeControl.indexOfSelectedItem
        guard PlayerScoreSortMode.allCases.indices.contains(index) else { return }
        mode = PlayerScoreSortMode.allCases[index]
        ascending = direction.selectedSegment == 0
        updateSummary()
        apply(mode, ascending)
    }

    @objc private func resetSort() {
        mode = PlayerScoreHistorySort.defaultMode
        ascending = PlayerScoreHistorySort.defaultAscending
        modeControl.selectItem(at: PlayerScoreSortMode.allCases.firstIndex(of: mode) ?? 0)
        direction.selectedSegment = ascending ? 0 : 1
        updateSummary()
        apply(mode, ascending)
    }
}
#endif
