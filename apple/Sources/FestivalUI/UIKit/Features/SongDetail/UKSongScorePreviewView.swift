#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Shared instrument heading

/// Song Detail's instrument heading, also reused by the inert first-run sample.
final class UKSongInstrumentHeaderView: UIView {
    private let titleLabel: UKLabel
    private let subtitleLabel = UKLabel(style: .subheadline)
    private let instrument: Instrument

    /// Creates the production Song Detail heading.
    ///
    /// - Parameters:
    ///   - instrument: Instrument named by the card.
    ///   - subtitle: Optional supporting entry count.
    ///   - keyboardIcon: Whether Lead uses the keyboard-controller glyph.
    ///   - identifier: Accessibility identifier, or nil for an inert guide example.
    init(
        instrument: Instrument, subtitle: String? = nil, keyboardIcon: Bool = false,
        identifier: String? = nil
    ) {
        self.instrument = instrument
        titleLabel = UKLabel(instrument.label, style: .title3, weight: .bold)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let icon = UKInstrumentIconView(
            instrument, keyboard: keyboardIcon && (instrument == .lead || instrument == .proLead),
            size: UKFont.scaled(48, relativeTo: .title3), hidesFromAccessibility: true
        )
        let texts = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        texts.axis = .vertical
        texts.spacing = 2
        let row = UIStackView(arrangedSubviews: [icon, texts])
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = identifier != nil
        accessibilityTraits = .header
        accessibilityIdentifier = identifier
        applySubtitle(subtitle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates the optional production entry-count subtitle.
    func applySubtitle(_ subtitle: String?) {
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = subtitle == nil
        accessibilityLabel = [instrument.label, subtitle].compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - Instrument card

/// One instrument's leaderboard preview on Song Detail (``SongScorePreview``): a large
/// instrument icon, the name and entry total above a group card holding the top ten, the
/// selected player's own row after them (when they rank below the top ten) and "View Full
/// Leaderboard" at the card's foot.
///
/// The page reads every chart before it appears and hands the result in as `preloaded`; the
/// card adopts it once and thereafter reloads itself only for a new publication, Filter
/// Invalid Scores / leeway change or Retry, keeping loaded rows when it reappears.
final class UKSongScorePreviewView: UIView, UKSongPreviewCard {
    typealias LoadState = SongScorePreview.LoadState

    private struct RequestKey: Equatable {

        let leeway: Double?
    }

    private let song: Song
    private let instrument: Instrument
    private let context: UKContext
    private let hasPreload: Bool
    private let header: UKSongInstrumentHeaderView
    private let body = UKLayoutProbeView()
    private let observations = UKObservationBag()
    private var state: LoadState
    private var loadedKey: RequestKey?
    private var adoptedPreload = false
    private var task: Task<Void, Never>?
    private struct RowLayout: Equatable {
        let showsSeason: Bool
        let textSize: UIContentSizeCategory
    }
    private var renderedLayout: RowLayout?
    private var layoutRenderPending = false
    private(set) var currentBody: UIView?
    private var started = false
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    private var loadingKey: RequestKey?
    private let refreshGate: UKInPlaceRefreshGate?
    private var loadGeneration = 0
    private struct ObservedInputs: Equatable {
        let reloadToken: SyncRefreshToken
        let selectedAccountId: String?
        let selectedDisplayName: String?
        let playerScore: PlayerScore?
        let playerScoresRevision: Int
        let playerScoreObservation: Int?
        let hasCurrentPlayerScores: Bool
        let catalogCurrentSeason: Int?
        let connectivity: SyncConnectivityState
        let publicationId: Int?
    }
    private struct LoadedPayloadSignature: Equatable {
        let publicationId: Int?
        let observedPublicationId: Int
        let isStale: Bool
        let showLeaderboardEntryTotals: Bool?
        let totalEntries: Int
        let isLeewayTruncated: Bool
        let entries: [LeaderboardEntry]
    }
    private var lastObservedInputs: ObservedInputs?
    private var pendingObservedInputs: ObservedInputs?
    private var lastRenderedPayloadSignature: LoadedPayloadSignature?
    private var hasPendingRenderInputChange = false
    private var isTornDown = false
    private var pendingBackgroundPayload: (payload: LeaderboardPayload, generation: Int, requestKey: RequestKey)?
    private var loadedSection: UKGroupSectionView?
    private var rowViewsByKey: [String: UIView] = [:]
    private var renderedRowKeys: [String] = []
    private var viewFullActionButton: UKPurpleActionButton?
    private var loadedPayload: LeaderboardPayload? { if case let .loaded(payload) = state { return payload }; return nil }

    /// Creates the card.
    ///
    /// - Parameters:
    ///   - song: The song.
    ///   - instrument: The chart.
    ///   - context: The page's context (session and navigator).
    ///   - preloaded: The page's finished read for this chart, if any.
    init(song: Song, instrument: Instrument, context: UKContext, preloaded: LoadState?, refreshGate: UKInPlaceRefreshGate? = nil) {
        self.song = song
        self.instrument = instrument
        self.context = context
        self.refreshGate = refreshGate
        state = preloaded ?? .loading
        if case .loading? = preloaded { hasPreload = false } else { hasPreload = preloaded != nil }
        header = UKSongInstrumentHeaderView(
            instrument: instrument, keyboardIcon: song.usesKeyboardIcon,
            identifier: "fst.song-detail.card-header.\(instrument.rawValue)"
        )
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView(arrangedSubviews: [header, body])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        body.onLayout = { [weak self] in self?.bodyLaidOut() }
        accessibilityContainerType = .semanticGroup
        accessibilityIdentifier = "fst.song-detail.card.\(instrument.rawValue)"
        observations.observe(
            track: { [weak self] in
                guard let self else { return }
                let session = self.context.session
                self.pendingObservedInputs = ObservedInputs(
                    reloadToken: session.syncToken(for: [.publication, .offlineData]),
                    selectedAccountId: session.selectedPlayer?.accountId, selectedDisplayName: session.selectedPlayer?.displayName,
                    playerScore: session.selectedPlayerScores[self.song.songId]?[self.instrument],
                    playerScoresRevision: session.selectedPlayerScoresSyncRevision, playerScoreObservation: session.selectedPlayerScoreObservation,
                    hasCurrentPlayerScores: session.hasCurrentPlayerScores(forCatalogue: self.loadedPayload?.observedPublicationId),
                    catalogCurrentSeason: session.catalogCurrentSeason, connectivity: session.dataRouter.connectivity, publicationId: session.publicationId)
            },
            apply: { [weak self] in self?.applyObservedInputs() }
        )
        settingsObserver = NotificationCenter.default.addObserver(forName: UKSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        }
        render(reason: .initialLoad)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        task?.cancel()
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    /// Cancels in-flight loads, observers, and queued gate work when a rebuild replaces this card.
    func teardown() {
        isTornDown = true
        task?.cancel()
        task = nil
        loadingKey = nil
        pendingBackgroundPayload = nil
        hasPendingRenderInputChange = false
        refreshGate?.cancel(key: ObjectIdentifier(self))
        observations.removeAll()
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
            self.settingsObserver = nil
        }
    }

    // MARK: Keys

    private var requestKey: RequestKey {
        let filter = UKSettings.bool("fst.settings.filterInvalidScores", default: false)
        let leeway = UserDefaults.standard.object(forKey: "fst.settings.leeway") as? Double ?? 1.0
        return RequestKey(
            leeway: filter ? (leeway * 10).rounded() / 10 : nil
        )
    }

    private func applyObservedInputs() {
        guard let current = pendingObservedInputs else { return }
        guard let previous = lastObservedInputs else { lastObservedInputs = current; return }
        let reloadChanged = current.reloadToken != previous.reloadToken
        let renderChanged = current != previous && (current.selectedAccountId != previous.selectedAccountId
            || current.selectedDisplayName != previous.selectedDisplayName || current.playerScore != previous.playerScore
            || current.playerScoresRevision != previous.playerScoresRevision || current.playerScoreObservation != previous.playerScoreObservation
            || current.hasCurrentPlayerScores != previous.hasCurrentPlayerScores || current.catalogCurrentSeason != previous.catalogCurrentSeason
            || current.connectivity != previous.connectivity || current.publicationId != previous.publicationId)
        guard reloadChanged || renderChanged else { return }
        lastObservedInputs = current
        guard started else { return }
        if reloadChanged {
            hasPendingRenderInputChange = hasPendingRenderInputChange || renderChanged
            reload(reason: .backgroundSync)
        } else if renderChanged {
            if loadedPayload != nil {
                hasPendingRenderInputChange = true
                scheduleDeferredBackgroundUpdate()
            } else { evaluate(); render(reason: .initialLoad) }
        }
    }

    private func scheduleDeferredBackgroundUpdate() {
        guard !isTornDown else { return }
        if let refreshGate { refreshGate.perform(ObjectIdentifier(self)) { [weak self] in self?.flushPendingBackgroundUpdate() } }
        else { flushPendingBackgroundUpdate() }
    }

    private func flushPendingBackgroundUpdate() {
        guard !isTornDown else { return }
        if let pending = pendingBackgroundPayload {
            pendingBackgroundPayload = nil
            if pending.requestKey == requestKey, pending.generation == loadGeneration { state = .loaded(pending.payload) }
        }
        hasPendingRenderInputChange = false
        render(reason: .backgroundSync)
    }

    // MARK: Loading

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard !isTornDown, window != nil, !started else { return }
        started = true
        evaluate()
    }

    /// The `.task(id: requestKey)` rule: keep rows already loaded for this key, adopt the
    /// page's preload once, otherwise read.
    private func evaluate() {
        let key = requestKey
        if case .loaded = state, loadedKey == key { return }
        if hasPreload, loadedKey == nil, !adoptedPreload {
            adoptedPreload = true
            if case .loaded = state { loadedKey = key }
            return
        }
        if task != nil, loadingKey == key { return }
        reload(reason: .initialLoad)
    }

    private func reload(reason: InPlaceRefreshReason = .userIntentChange) {
        task?.cancel()
        loadingKey = requestKey
        task = Task { [weak self] in await self?.load(reason: reason) }
    }

    private func load(reason: InPlaceRefreshReason) async {
        loadGeneration &+= 1
        pendingBackgroundPayload = nil
        let generation = loadGeneration
        let requested = requestKey
        let wasLoaded = loadedPayload != nil
        if !wasLoaded { state = .loading; render(reason: reason) }
        do {
            let payload = try await context.session.leaderboard(
                songId: song.songId, instrument: instrument, page: 1, top: 10, leeway: requested.leeway, purpose: .preview
            )
            try Task.checkCancellation()
            guard !isTornDown, requested == requestKey, generation == loadGeneration else { return }
            loadedKey = requested
            if wasLoaded, reason == .backgroundSync {
                if signature(payload) == lastRenderedPayloadSignature, !hasPendingRenderInputChange {
                    task = nil; loadingKey = nil
                    return
                }
                pendingBackgroundPayload = (payload, generation, requested)
                task = nil; loadingKey = nil
                scheduleDeferredBackgroundUpdate()
                return
            }
            state = .loaded(payload)
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !isTornDown, !Task.isCancelled, requested == requestKey, generation == loadGeneration else { return }
            if wasLoaded, reason == .backgroundSync {
                task = nil; loadingKey = nil
                if hasPendingRenderInputChange { scheduleDeferredBackgroundUpdate() }
                return
            }
            if case .loaded = state {} else if let error = error as? OfflineRoutingError { state = .unavailable(.offlineUnavailable(error.unavailability)) }
            else { state = .failed(error.localizedDescription) }
        }
        task = nil
        loadingKey = nil
        render(reason: reason)
        if !wasLoaded { UKFadeIn.fadeIn(body, rises: false) }
    }

    private func signature(_ payload: LeaderboardPayload) -> LoadedPayloadSignature {
        .init(publicationId: payload.publicationId, observedPublicationId: payload.observedPublicationId, isStale: payload.isStale,
              showLeaderboardEntryTotals: payload.leaderboard.showLeaderboardEntryTotals, totalEntries: payload.leaderboard.totalEntries,
              isLeewayTruncated: payload.isLeewayTruncated, entries: payload.leaderboard.entries)
    }

    // MARK: Rendering

    /// The native rows stretch with their card. Rebuild only when the width changes the
    /// enabled columns, or when Dynamic Type changes the row hierarchy.
    private func bodyLaidOut() {
        guard case .loaded = state, rowLayout != renderedLayout, !layoutRenderPending else { return }
        layoutRenderPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.layoutRenderPending = false
            guard case .loaded = self.state, self.rowLayout != self.renderedLayout else { return }
            self.resetLoadedViews()
            self.render(reason: .backgroundSync)
        }
    }

    private var bodyWidth: CGFloat { body.bounds.width.rounded() }
    private var rowLayout: RowLayout {
        RowLayout(showsSeason: ScoreRowSeasonPolicy.showsColumn(.topScores, width: Double(bodyWidth)),
                  textSize: traitCollection.preferredContentSizeCategory)
    }

    private var showsViewFull: Bool {
        switch state {
        case .loading: false
        case .failed, .unavailable: true
        case let .loaded(payload):
            !payload.leaderboard.entries.isEmpty || payload.isLeewayTruncated || context.session.dataRouter.connectivity == .offline
        }
    }

    private func render(reason: InPlaceRefreshReason) {
        if case .loaded = state {} else { resetLoadedViews() }
        var subtitle: String?
        if case let .loaded(payload) = state {
            if payload.isLeewayTruncated {
                if payload.leaderboard.showLeaderboardEntryTotals == true {
                    let total = payload.leaderboard.totalEntries
                    subtitle = "\(total.formatted()) \(total == 1 ? "entry" : "entries")"
                }
            } else {
                subtitle = SongDetailPlan.entriesSubtitle(payload)
            }
        }
        header.applySubtitle(subtitle)
        renderedLayout = rowLayout
        let next: UIView
        switch state {
        case .loading:
            let loading = UKLoadingView(accessibilityLabel: "Loading \(instrument.label) scores")
            loading.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            let holder = UIView()
            holder.translatesAutoresizingMaskIntoConstraints = false
            loading.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(loading)
            NSLayoutConstraint.activate([
                loading.leadingAnchor.constraint(equalTo: holder.leadingAnchor), loading.topAnchor.constraint(equalTo: holder.topAnchor),
                loading.bottomAnchor.constraint(equalTo: holder.bottomAnchor), loading.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor),
            ])
            next = holder
        case let .failed(message):
            next = failedBody(message)
        case let .unavailable(issue):
            let section = UKGroupSectionView(rows: .padded)
            let status = UKServiceStatusInlineView(
                issue, scope: "song-detail.\(instrument.rawValue)",
                retry: { [weak self] in self?.reload() },
                navigator: context.navigator
            )
            section.setRows([status])
            section.setAction(viewFullButton())
            next = section
        case let .loaded(payload):
            next = loadedBody(payload, reason: reason)
        }
        if currentBody !== next { swapBody(to: next) }
    }

    private func resetLoadedViews() {
        loadedSection = nil; rowViewsByKey.removeAll(); renderedRowKeys = []; viewFullActionButton = nil
        lastRenderedPayloadSignature = nil
    }

    private func swapBody(to view: UIView) {
        currentBody?.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: body.leadingAnchor), view.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            view.topAnchor.constraint(equalTo: body.topAnchor), view.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])
        currentBody = view
    }

    private func viewFullButton() -> UIView? {
        guard context.session.dataRouter.connectivity != .offline else { viewFullActionButton = nil; return nil }
        if let button = viewFullActionButton {
            button.update(title: ViewAllCta.viewFullLeaderboard, card: instrument.label,
                          detail: .songLeaderboard(song, instrument, 1), context: context)
            return button
        }
        let button = UKPurpleActionButton(
            title: ViewAllCta.viewFullLeaderboard, card: instrument.label,
            identifier: "fst.song-detail.leaderboard.\(instrument.rawValue)",
            detail: .songLeaderboard(song, instrument, 1), context: context
        )
        viewFullActionButton = button
        return button
    }

    private func failedBody(_ message: String) -> UIView {
        let section = UKGroupSectionView(rows: .padded)
        let text = UKLabel("Scores unavailable: \(message)")
        var configuration = UIButton.Configuration.plain()
        configuration.title = "Retry \(instrument.label) scores"
        configuration.baseForegroundColor = UKAccentText.blue
        configuration.contentInsets = .zero
        configuration.titleAlignment = .leading
        let retry = UIButton(configuration: configuration)
        retry.contentHorizontalAlignment = .leading
        retry.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        retry.addAction(UIAction { [weak self] _ in self?.reload() }, for: .primaryActionTriggered)
        let column = UIStackView(arrangedSubviews: [text, retry])
        column.axis = .vertical
        column.spacing = 8
        column.alignment = .fill
        section.setRows([column])
        section.setAction(viewFullButton())
        return section
    }

    private func loadedBody(_ payload: LeaderboardPayload, reason: InPlaceRefreshReason) -> UIView {
        let session = context.session
        let displayed = Array(payload.leaderboard.entries.prefix(10))
        let key = requestKey
        let raw = session.hasCurrentPlayerScores(forCatalogue: payload.observedPublicationId)
            ? session.selectedPlayerScores[song.songId]?[instrument] : nil
        let spotlight = SongPreviewSpotlightPolicy.footerEntry(
            selected: session.selectedPlayer,
            score: key.leeway.map { leeway in
                raw.flatMap { InvalidScorePolicy.filtered($0, song: song, leeway: leeway) }
            } ?? raw,
            displayed: displayed
        )
        let content: UIView
        if displayed.isEmpty && spotlight == nil {
            let focused = UKAccessibility.focusedVoiceOverElement() as? UIView
            let oldKeys = renderedRowKeys
            let oldViews = rowViewsByKey
            let focusedKey = oldKeys.first { key in oldViews[key].map { focused?.isDescendant(of: $0) == true } == true }
            resetLoadedViews()
            if payload.isLeewayTruncated {
                let empty = UKLabel("No valid \(instrument.label) scores match the current invalid-score filter.")
                empty.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
                empty.accessibilityIdentifier = "fst.song-detail.filtered-empty.\(instrument.rawValue)"
                let section = UKGroupSectionView(rows: .padded)
                section.setRows([empty, leewayNote(displayed.count)])
                section.setAction(viewFullButton())
                content = section
            } else {
                let text = UKLabel("When scores are submitted for \(instrument.label), they will show up here on the next leaderboard update.")
                text.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
                let card = UKCardView(cornerRadius: 12)
                card.embed(text, insets: UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14))
                content = card
            }
            lastRenderedPayloadSignature = signature(payload)
            if let focusedKey {
                UKInPlaceRefresh.postFocusFallbackIfDeleted(focus: focusedKey, old: oldKeys, new: [],
                    viewForItem: { _ in nil }, emptyFallbackView: { self.header })
            }
        } else {
            let all = displayed + [spotlight].compactMap { $0 }
            var columns = LeaderboardRowColumns.fit(
                .topScores, width: Double(bodyWidth), ranks: all.map(\.rank), scores: all.map(\.score)
            )
            columns.rankLabel = UKInPlaceRefresh.numericTemplate(columns.rankLabel)
            columns.scoreLabel = UKInPlaceRefresh.numericTemplate(columns.scoreLabel)
            let section = loadedSection ?? UKGroupSectionView(rows: .flush(separatorInset: 12))
            loadedSection = section
            let focused = UKAccessibility.focusedVoiceOverElement() as? UIView
            let oldKeys = renderedRowKeys
            let oldViews = rowViewsByKey
            let focusedKey = oldKeys.first { key in oldViews[key].map { focused?.isDescendant(of: $0) == true } == true }
            let focusedOldView = focusedKey.flatMap { oldViews[$0] }
            var occurrences: [String: Int] = [:]
            var rows: [UIView] = []
            var keys: [String] = []
            var nextViews: [String: UIView] = [:]
            for (index, entry) in displayed.enumerated() {
                let key: String
                if entry.accountId.isEmpty { key = "top:anon:\(index)" }
                else {
                    let occurrence = occurrences[entry.accountId, default: 0]
                    occurrences[entry.accountId] = occurrence + 1
                    key = "top:\(entry.accountId)#\(occurrence)"
                }
                keys.append(key)
                let view = reconciledRow(existing: oldViews[key], entry: entry,
                    highlighted: SongPreviewSpotlightPolicy.isSelected(entry, selected: session.selectedPlayer), isFooter: false, columns: columns)
                    .identified("fst.song-detail.preview-row.\(instrument.rawValue).\(entry.accountId)")
                nextViews[key] = view
                rows.append(view)
            }
            if let spotlight {
                let key = "spotlight:\(spotlight.accountId)"
                keys.append(key)
                let view = reconciledRow(existing: oldViews[key], entry: spotlight, highlighted: true, isFooter: true, columns: columns)
                    .identified("fst.song-detail.spotlight.\(instrument.rawValue)")
                nextViews[key] = view
                rows.append(view)
            }
            if payload.isLeewayTruncated {
                keys.append("leeway-note")
                if let note = oldViews["leeway-note"] as? UKLabel {
                    note.text = leewayMessage(displayed.count)
                    nextViews["leeway-note"] = note
                    rows.append(note)
                } else {
                    let note = leewayNote(displayed.count)
                    nextViews["leeway-note"] = note
                    rows.append(note)
                }
            }
            let motion = UKInPlaceRefresh.motion(for: nil, isUserInteracting: false, reason: reason, hasLoadedContent: true)
            switch motion {
            case let .instant(value), let .animated(value):
                UKInPlaceValueUpdater.crossfade(section, motion: value) { section.setRows(rows) }
            case .deferred: break
            }
            rowViewsByKey = nextViews
            renderedRowKeys = keys
            if let focusedKey, let focusedOldView {
                if !keys.contains(focusedKey) {
                    UKInPlaceRefresh.postFocusFallbackIfDeleted(focus: focusedKey, old: oldKeys, new: keys,
                        viewForItem: { self.rowViewsByKey[$0] }, emptyFallbackView: { self.header })
                } else if let replacement = rowViewsByKey[focusedKey], replacement !== focusedOldView,
                          UKAccessibility.isVoiceOverRunning() {
                    UKAccessibility.post(.layoutChanged, argument: replacement)
                }
            }
            section.setAction(showsViewFull ? viewFullButton() : nil)
            lastRenderedPayloadSignature = signature(payload)
            content = section
        }
        return content
    }

    private func reconciledRow(existing: UIView?, entry: LeaderboardEntry, highlighted: Bool, isFooter: Bool, columns: LeaderboardRowColumns) -> UIView {
        let session = context.session
        let route = isFooter && session.dataRouter.connectivity == .offline ? nil : SongPreviewSpotlightPolicy.route(
            for: entry, selected: session.selectedPlayer, song: song, instrument: instrument, isFooter: isFooter)
        let hint = route.map(SongPreviewSpotlightPolicy.hint(for:))
        let chevron = route != nil
        if let existing = existing as? UKSongLeaderboardEntryRowView,
           existing.updateIfCompatible(entry: entry, isPlayer: highlighted, columns: columns, currentSeason: session.catalogCurrentSeason,
                                       chevron: chevron, hint: hint) {
            existing.onTap = route.map { route in { [weak self] in
                guard let navigator = self?.context.navigator else { return }
                if case .songLeaderboard = route { navigator.selectDetail(route) } else { navigator.push(route) }
            } }
            return existing
        }
        return row(entry, highlighted: highlighted, isFooter: isFooter, columns: columns)
    }

    private func row(_ entry: LeaderboardEntry, highlighted: Bool, isFooter: Bool, columns: LeaderboardRowColumns) -> UIView {
        let session = context.session
        let route = isFooter && session.dataRouter.connectivity == .offline ? nil : SongPreviewSpotlightPolicy.route(
            for: entry, selected: session.selectedPlayer, song: song, instrument: instrument, isFooter: isFooter
        )
        let view = UKSongLeaderboardEntryRowView(
            entry: entry, isPlayer: highlighted, columns: columns, currentSeason: session.catalogCurrentSeason,
            chevron: route == nil ? false : true, hint: route.map(SongPreviewSpotlightPolicy.hint(for:))
        )
        if let route {
            view.onTap = { [weak self] in
                guard let navigator = self?.context.navigator else { return }
                if case .songLeaderboard = route { navigator.selectDetail(route) } else { navigator.push(route) }
            }
        }
        return view
    }

    private func leewayNote(_ count: Int) -> UIView {
        let note = UKLabel(leewayMessage(count), style: .footnote)
        note.accessibilityIdentifier = "fst.song-detail.leeway-note.\(instrument.rawValue)"
        return note
    }

    private func leewayMessage(_ count: Int) -> String {
        "Showing \(count) valid scores from offline Top 10. Reconnect for more filtered scores."
    }

#if DEBUG
    func applyPayloadForTesting(_ payload: LeaderboardPayload, reason: InPlaceRefreshReason = .backgroundSync) {
        state = .loaded(payload)
        render(reason: reason)
    }
#endif
}

extension UIView {
    /// Sets the accessibility identifier and returns the view, for building row lists.
    func identified(_ identifier: String) -> Self {
        accessibilityIdentifier = identifier
        return self
    }
}
#endif
