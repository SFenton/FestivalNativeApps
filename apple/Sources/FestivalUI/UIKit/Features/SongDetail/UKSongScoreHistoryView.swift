#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// The selected player's score history on the song page (``SongScoreHistorySection``): an
/// instrument selector (graph look, shown even for one instrument), the paged accuracy and
/// score chart, the best five scores in one group card, and "View All Scores" when there
/// are more, which opens the separate Score History page.
///
/// Choosing another instrument fades the chart and list out, swaps them and fades back in
/// (`ScoreHistorySwap`), holding the card's height meanwhile; Reduce Motion swaps at once.
final class UKSongScoreHistoryView: UIView {
    /// Section identifier (Quick Links anchor).
    static let anchor = SongScoreHistorySection.anchor

    private var song: Song
    private var entries: [ScoreHistoryEntry]
    private var available: [Instrument]
    private var pool: [Instrument]
    private let context: UKContext
    private var currentSeason: Int?
    private var viewportWidth: CGFloat
    private let section: UKGroupSectionView
    private let graphRow = UIView()
    private let chartHolder = UKLayoutProbeView()
    private var selector: UKInstrumentSelectorView?
    private let selectorHolder = UKLayoutProbeView()
    private var displayed: Instrument
    private var chartWidth: CGFloat = 0
    private var swap: Task<Void, Never>?
    private var heightPin: NSLayoutConstraint?
    private var listViews: [UIView] = []
    private var listViewsByKey: [String: UIView] = [:]
    private var renderedListKeys: [String] = []
    private var actionView: UIView?
    private var renderedChartWidth: CGFloat = 0
    private var selectorAvailable: [Instrument] = []
    private var selectorKeyboard = false
    private var selectorCompact = false
    private struct AppliedSnapshot: Equatable {
        let songId: String
        let usesKeyboardIcon: Bool
        let entries: [ScoreHistoryEntry]
        let available: [Instrument]
        let displayed: Instrument
        let currentSeason: Int?
        let viewportWidth: CGFloat
        let contentSizeCategory: UIContentSizeCategory
    }
    private struct ChartSignature: Equatable {
        let songId: String
        let displayed: Instrument
        let points: [ScoreHistoryEntry]
        let currentSeason: Int?
        let renderedChartWidth: CGFloat
        let reservesPager: Bool
    }
    private struct ActionSignature: Equatable {
        let songId: String
        let displayed: Instrument
        let showsViewAll: Bool
    }
    private var lastAppliedSnapshot: AppliedSnapshot?
    private var lastChartSignature: ChartSignature?
    private var lastActionSignature: ActionSignature?
    private var pendingUpdate: (() -> Bool)?
    /// Called when Dynamic Type changes so an owning controller can route the refresh through
    /// its single `"song-detail.history"` gate and scroll-anchor wrapper with latest state.
    var onContentSizeChange: (() -> Void)?
    /// Called after an instrument swap completes so an owning controller can re-apply any
    /// latest state through its scroll-anchor wrapper.
    var onSwapFinished: (() -> Void)?
    var isSwapping: Bool { swap != nil }

    /// The instrument the selector last chose, kept by the page across rebuilds.
    private(set) var chosen: Instrument

    /// Creates the section.
    ///
    /// - Parameters:
    ///   - song: The song (the View All Scores route).
    ///   - entries: The selected player's history rows for this song.
    ///   - pool: Visible charted instruments in display order (the selector's pool).
    ///   - preferred: The instrument chosen before, if any.
    ///   - currentSeason: The catalogue's current season.
    ///   - viewportWidth: The page width (the season column from 520 pt).
    ///   - context: The page's context.
    init(
        song: Song, entries: [ScoreHistoryEntry], pool: [Instrument], preferred: Instrument?, currentSeason: Int?,
        viewportWidth: CGFloat, context: UKContext
    ) {
        self.song = song
        self.entries = entries
        self.pool = pool
        self.context = context
        self.currentSeason = currentSeason
        self.viewportWidth = viewportWidth
        available = SongScoreHistoryModel.instruments(with: entries, in: pool)
        let shown = SongScoreHistoryModel.resolvedInstrument(preferred: preferred, available: available) ?? .lead
        displayed = shown
        chosen = shown
        section = UKGroupSectionView("Score History", subtitle: "Select a bar to see more score details.", rows: .flush(separatorInset: 14))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        section.translatesAutoresizingMaskIntoConstraints = false
        addSubview(section)
        NSLayoutConstraint.activate([
            section.leadingAnchor.constraint(equalTo: leadingAnchor), section.trailingAnchor.constraint(equalTo: trailingAnchor),
            section.topAnchor.constraint(equalTo: topAnchor), section.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        chartHolder.translatesAutoresizingMaskIntoConstraints = false
        // The holders' widths arrive after this view's own layout pass (a stack lays out its
        // children later), so they report their layouts instead of being read in ours.
        selectorHolder.onLayout = { [weak self] in self?.holderLaidOut() }
        chartHolder.onLayout = { [weak self] in self?.holderLaidOut() }
        selectorHolder.translatesAutoresizingMaskIntoConstraints = false
        selectorHolder.heightAnchor.constraint(equalToConstant: InstrumentSelectorMetrics.buttonSize).isActive = true
        let column = UIStackView(arrangedSubviews: [selectorHolder, chartHolder])
        column.axis = .vertical
        column.spacing = 12
        column.translatesAutoresizingMaskIntoConstraints = false
        graphRow.addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: graphRow.leadingAnchor, constant: 14), column.trailingAnchor.constraint(equalTo: graphRow.trailingAnchor, constant: -14),
            column.topAnchor.constraint(equalTo: graphRow.topAnchor, constant: 14), column.bottomAnchor.constraint(equalTo: graphRow.bottomAnchor, constant: -14),
        ])
        accessibilityContainerType = .semanticGroup
        accessibilityIdentifier = Self.anchor
        render(for: shown)
        lastAppliedSnapshot = snapshot(for: shown)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UKSongScoreHistoryView, _) in
            if let onContentSizeChange = view.onContentSizeChange {
                onContentSizeChange()
            } else {
                view.update(song: view.song, entries: view.entries, pool: view.pool,
                            currentSeason: view.currentSeason, viewportWidth: view.viewportWidth,
                            motion: .resolve(reason: .backgroundSync, hasLoadedContent: true, reduceMotion: true,
                                             stillBackground: false, keepFades: false, fadeInEnabled: true))
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { swap?.cancel() }

    /// The heading, for Quick Links' rotor.
    var headerElement: UIView { section }

    private var holderUpdatePending = false

    /// A holder has its width: build the selector and size the chart to it, once the pass ends.
    private func holderLaidOut() {
        guard !holderUpdatePending else { return }
        holderUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.holderUpdatePending = false
            self.installSelectorIfNeeded()
            let width = self.chartHolder.bounds.width.rounded()
            if width != self.renderedChartWidth, width > 0, self.swap == nil {
                self.renderedChartWidth = width
                self.render(for: self.displayed)
            }
        }
    }

    /// Builds the selector once the row's width is known, choosing the arrow layout from it
    /// (an explicit choice, so the row never waits on the selector's own measuring pass).
    private func installSelectorIfNeeded(force: Bool = false) {
        let width = selectorHolder.bounds.width
        guard width > 0 else { return }
        let compact = InstrumentSelection(instruments: available, required: true).needsCompact(
            width: Double(width), buttonWidth: Double(InstrumentSelectorMetrics.buttonSize), gap: Double(InstrumentSelectorMetrics.gap)
        )
        if let selector, !force, selectorAvailable == available, selectorKeyboard == song.usesKeyboardIcon, selectorCompact == compact {
            if selector.selected != displayed { selector.selected = displayed }
            return
        }
        selector?.removeFromSuperview()
        selectorAvailable = available; selectorKeyboard = song.usesKeyboardIcon; selectorCompact = compact
        let view = UKInstrumentSelectorView(
            instruments: available, selected: displayed, required: true, compact: compact, look: .graph,
            keyboardIcon: song.usesKeyboardIcon, identifier: "fst.song-detail.history.instrument"
        )
        view.onSelect = { [weak self] in if let instrument = $0 { self?.choose(instrument) } }
        view.translatesAutoresizingMaskIntoConstraints = false
        selectorHolder.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: selectorHolder.leadingAnchor), view.trailingAnchor.constraint(equalTo: selectorHolder.trailingAnchor),
            view.topAnchor.constraint(equalTo: selectorHolder.topAnchor), view.bottomAnchor.constraint(equalTo: selectorHolder.bottomAnchor),
        ])
        selector = view
    }

    // MARK: Rendering

    private func snapshot(for instrument: Instrument) -> AppliedSnapshot {
        AppliedSnapshot(songId: song.songId, usesKeyboardIcon: song.usesKeyboardIcon, entries: entries, available: available,
            displayed: instrument, currentSeason: currentSeason, viewportWidth: viewportWidth.rounded(),
            contentSizeCategory: traitCollection.preferredContentSizeCategory)
    }

    /// Updates changed history values in place, retaining compatible mounted rows and chart.
    @discardableResult
    func update(song: Song, entries: [ScoreHistoryEntry], pool: [Instrument], currentSeason: Int?,
                viewportWidth: CGFloat, motion: InPlaceRefreshMotion) -> Bool {
        if swap != nil {
            pendingUpdate = { [weak self] in
                guard let self else { return false }
                return self.update(song: song, entries: entries, pool: pool, currentSeason: currentSeason, viewportWidth: viewportWidth, motion: motion)
            }
            return false
        }
        let nextAvailable = SongScoreHistoryModel.instruments(with: entries, in: pool)
        self.pool = pool
        let nextDisplayed = SongScoreHistoryModel.resolvedInstrument(preferred: chosen, available: nextAvailable) ?? .lead
        let oldAvailable = available, oldKeyboard = self.song.usesKeyboardIcon
        let snapshot = AppliedSnapshot(songId: song.songId, usesKeyboardIcon: song.usesKeyboardIcon, entries: entries,
            available: nextAvailable, displayed: nextDisplayed, currentSeason: currentSeason, viewportWidth: viewportWidth.rounded(),
            contentSizeCategory: traitCollection.preferredContentSizeCategory)
        guard snapshot != lastAppliedSnapshot else { return false }
        self.song = song; self.entries = entries; available = nextAvailable; self.currentSeason = currentSeason
        self.viewportWidth = viewportWidth; displayed = nextDisplayed; chosen = nextDisplayed; lastAppliedSnapshot = snapshot
        if oldAvailable != available || oldKeyboard != song.usesKeyboardIcon { installSelectorIfNeeded(force: true) }
        else { installSelectorIfNeeded() }
        render(for: nextDisplayed, motion: motion)
        return true
    }

    private func render(for instrument: Instrument, motion: InPlaceRefreshMotion? = nil) {
        let width = chartHolder.bounds.width.rounded()
        let rows = SongScoreHistoryModel.chronological(entries, instrument: instrument)
        let list = SongScoreHistoryModel.bestFirst(rows, limit: SongScoreHistoryModel.listLimit)
        let reservesPager = SongScoreHistoryModel.reservesPager(entries, instruments: available, chartWidth: Double(width))
        let signature = ChartSignature(songId: song.songId, displayed: instrument, points: rows, currentSeason: currentSeason,
                                       renderedChartWidth: renderedChartWidth > 0 ? renderedChartWidth : width, reservesPager: reservesPager)
        if lastChartSignature != signature {
            lastChartSignature = signature
            chartHolder.subviews.forEach { $0.removeFromSuperview() }
            let chart = UKScoreHistoryChartView(rows: rows, instrument: instrument, chartWidth: width,
                reservesPager: reservesPager, currentSeason: currentSeason)
            chartHolder.addSubview(chart)
            NSLayoutConstraint.activate([
                chart.leadingAnchor.constraint(equalTo: chartHolder.leadingAnchor), chart.trailingAnchor.constraint(equalTo: chartHolder.trailingAnchor),
                chart.topAnchor.constraint(equalTo: chartHolder.topAnchor), chart.bottomAnchor.constraint(equalTo: chartHolder.bottomAnchor),
            ])
        }
        let template = UKInPlaceRefresh.numericTemplate(LeaderboardRowColumns.scoreHistory(rows.map(\.newScore)).scoreLabel)
        let showsSeason = ScoreRowSeasonPolicy.showsColumn(.historyList, width: Double(viewportWidth))
        let focused = UKAccessibility.focusedVoiceOverElement() as? UIView
        let oldKeys = renderedListKeys
        let oldViews = listViewsByKey
        let focusedKey = oldKeys.first { key in oldViews[key].map { focused?.isDescendant(of: $0) == true } == true }
        let focusedOldView = focusedKey.flatMap { oldViews[$0] }
        var occurrences: [String: Int] = [:]
        var nextKeys: [String] = []
        var nextViewsByKey: [String: UIView] = [:]
        var nextListViews: [UIView] = []
        for (index, entry) in list.enumerated() {
            let base = "\(entry.instrument)|\(entry.scoreAchievedAt ?? entry.changedAt)"
            let occurrence = occurrences[base, default: 0]
            occurrences[base] = occurrence + 1
            let key = "\(base)#\(occurrence)"
            nextKeys.append(key)
            let row: UIView
            if let existing = oldViews[key] as? UKScoreHistoryRowView,
               existing.updateIfCompatible(entry: entry, isBest: index == 0, seasonColumn: showsSeason,
                   currentSeason: currentSeason, grouped: true, scoreTemplate: template, traits: traitCollection) {
                row = existing.identified("fst.song-detail.history.row.\(index)")
            } else {
                row = UKScoreHistoryRowView(entry: entry, isBest: index == 0, seasonColumn: showsSeason,
                    currentSeason: currentSeason, grouped: true, scoreTemplate: template, traits: traitCollection)
                    .identified("fst.song-detail.history.row.\(index)")
            }
            nextViewsByKey[key] = row
            nextListViews.append(row)
        }
        let reconcile = {
            self.listViews = nextListViews
            self.listViewsByKey = nextViewsByKey
            self.renderedListKeys = nextKeys
            self.section.setRows([self.graphRow] + self.listViews)
        }
        if let motion { UKInPlaceValueUpdater.crossfade(section, motion: motion, changes: reconcile) }
        else { reconcile() }
        if let focusedKey, let focusedOldView {
            if !nextKeys.contains(focusedKey) {
                UKInPlaceRefresh.postFocusFallbackIfDeleted(focus: focusedKey, old: oldKeys, new: nextKeys,
                    viewForItem: { self.listViewsByKey[$0] }, emptyFallbackView: { self.section })
            } else if let replacement = listViewsByKey[focusedKey], replacement !== focusedOldView,
                      UKAccessibility.isVoiceOverRunning() {
                UKAccessibility.post(.layoutChanged, argument: replacement)
            }
        }
        let actionSignature = ActionSignature(songId: song.songId, displayed: instrument, showsViewAll: rows.count > SongScoreHistoryModel.listLimit)
        if actionSignature != lastActionSignature {
            lastActionSignature = actionSignature
            if actionSignature.showsViewAll {
                if let existing = actionView as? UKPurpleActionButton {
                    existing.update(title: ViewAllCta.viewAllScores, card: "\(instrument.label) Score History",
                                    detail: .playerHistory(song, instrument), context: context)
                } else {
                    let action = UKPurpleActionButton(title: ViewAllCta.viewAllScores, card: "\(instrument.label) Score History",
                        identifier: "fst.song-detail.history.view-all", detail: .playerHistory(song, instrument), context: context)
                    actionView = action; section.setAction(action)
                }
            } else { actionView = nil; section.setAction(nil) }
        }
    }

    private var fadingViews: [UIView] { [chartHolder] + listViews + (actionView.map { [$0] } ?? []) }

    // MARK: Instrument swap

    private func choose(_ target: Instrument, reduceMotion: Bool = UKAccessibility.reduceMotion) {
        chosen = target
        switch ScoreHistorySwap.plan(displayed: displayed, target: target, reduceMotion: reduceMotion) {
        case .none:
            return
        case .settle:
            swap?.cancel()
            UIView.animate(withDuration: ScoreHistorySwap.fadeInSeconds, delay: 0, options: .curveEaseOut) { self.fadingViews.forEach { $0.alpha = 1 } }
            releasePin()
            finishSwap()
        case .instant:
            swap?.cancel()
            displayed = target
            render(for: target)
            lastAppliedSnapshot = snapshot(for: target)
            fadingViews.forEach { $0.alpha = 1 }
            releasePin()
            finishSwap()
        case .fade:
            swap?.cancel()
            pinHeight()
            swap = Task { @MainActor [weak self] in
                guard let self else { return }
                UIView.animate(withDuration: ScoreHistorySwap.fadeOutSeconds, delay: 0, options: .curveEaseIn) { self.fadingViews.forEach { $0.alpha = 0 } }
                try? await Task.sleep(for: .seconds(ScoreHistorySwap.fadeOutSeconds))
                guard !Task.isCancelled else { return }
                self.displayed = target
                self.render(for: target)
                self.lastAppliedSnapshot = self.snapshot(for: target)
                self.fadingViews.forEach { $0.alpha = 0 }
                await Task.yield()
                guard !Task.isCancelled else { return }
                UIView.animate(withDuration: ScoreHistorySwap.fadeInSeconds, delay: 0, options: .curveEaseOut) { self.fadingViews.forEach { $0.alpha = 1 } }
                try? await Task.sleep(for: .seconds(ScoreHistorySwap.fadeInSeconds))
                guard !Task.isCancelled else { return }
                UIView.animate(withDuration: ScoreHistorySwap.fadeInSeconds, delay: 0, options: .curveEaseOut) {
                    self.releasePin()
                    self.layoutIfNeeded()
                }
                self.finishSwap()
            }
        }
    }

    private func finishSwap() {
        swap = nil
        let update = pendingUpdate
        pendingUpdate = nil
        if let onSwapFinished {
            onSwapFinished()
        } else if let update {
            _ = update()
        }
    }

    #if DEBUG
    func chooseInstrumentForTesting(_ instrument: Instrument, reduceMotion: Bool = false) {
        choose(instrument, reduceMotion: reduceMotion)
    }
    #endif

    /// Holds the graph row at its current height for the swap, so the card keeps its size.
    private func pinHeight() {
        guard heightPin == nil, graphRow.bounds.height > 0 else { return }
        let pin = graphRow.heightAnchor.constraint(greaterThanOrEqualToConstant: graphRow.bounds.height)
        pin.isActive = true
        heightPin = pin
    }

    private func releasePin() {
        heightPin?.isActive = false
        heightPin = nil
    }
}
#endif
