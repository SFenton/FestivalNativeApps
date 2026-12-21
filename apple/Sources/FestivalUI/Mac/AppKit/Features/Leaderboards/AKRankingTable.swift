#if os(macOS)
import AppKit
import CoreGraphics
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import QuartzCore

// MARK: - Reusable board list

/// A native, stable-ID ranking row. The same model drives its display and complete AX label.
@MainActor
struct AKRankingRow {
    let id: String
    let rank: Int?
    let name: String
    let songs: String?
    let value: String
    let detail: String?
    let selected: Bool
    let action: (() -> Void)?
    var identifierOverride: String? = nil
    var songsDisplay: String? = nil
    var contextMenu: AKContextMenu? = nil
    var selectedPrefix: String? = nil
    var bestScore = false
    var history = false
    var scoreMetadata = false
    var bandMetadata = false
    var fullCombo: Bool? = nil
    var stars: Int? = nil
    var season: Int? = nil
    var currentSeason: Int? = nil
    var accuracy: Double? = nil
    var members: [BandMember] = []
    var identifier: String { identifierOverride ?? "fst.rankings.row.\(id)" }
    var fields: [String] { fields(showSeason: true) }

    /// - Returns: The earned rating for the current section, independent of the spoken label.
    func visibleStars(wide: Bool) -> Int? {
        guard bandMetadata || history || (scoreMetadata && wide), let stars, stars > 0 else { return nil }
        return stars
    }

    var seasonLabel: String? {
        season.flatMap { $0 > 0 ? ScoreSeasonPill.spokenLabel(season: $0, current: $0 == currentSeason) : nil }
    }

    private var accuracySpoken: String? {
        if let accuracy, (try? ScoreFormatting.accuracyTint(accuracy)) != nil {
            let percent = "\(ScoreFormatting.accuracy(accuracy))%"
            return fullCombo == true ? "Full combo, accuracy \(percent)" : "\(percent) accuracy"
        }
        return fullCombo == true ? "Full combo; accuracy unavailable" : nil
    }

    private var accuracyField: String? {
        if let accuracy, (try? ScoreFormatting.accuracyTint(accuracy)) != nil {
            return "\(ScoreFormatting.accuracy(accuracy))% accuracy"
        }
        return fullCombo == true ? "FC" : nil
    }

    private var accuracyDisplay: String? {
        guard !history, let accuracy, (try? ScoreFormatting.accuracyTint(accuracy)) != nil else { return accuracyField }
        return "\(ScoreFormatting.accuracy(accuracy))%"
    }

    /// - Parameter showSeason: Whether the section's measured width exposes the season.
    /// - Returns: The visible text fields, separate from the star artwork and spoken metadata.
    func fields(showSeason: Bool) -> [String] {
        var metadata = detail ?? ""
        if scoreMetadata || history {
            metadata = [fullCombo == true && bandMetadata ? "FC" : nil,
                        showSeason ? seasonLabel : nil].compactMap { $0 }.joined(separator: ", ")
        }
        return [rank.map(LeaderboardRowColumns.rankLabel) ?? "", name,
                scoreMetadata || history ? accuracyDisplay ?? "" : songsDisplay ?? songs ?? "", value, metadata]
    }

    var accessibilityLabel: String { spokenLabel(includingMemberScores: true, fallbackSelectedPrefix: "Your rank") }

    /// The footer keeps member instruments but never exposes individual scores.
    /// - Returns: The selected-band value with each displayed name spoken once.
    func footerAccessibilityLabel() -> String {
        spokenLabel(includingMemberScores: false, fallbackSelectedPrefix: "Your band")
    }

    private func spokenLabel(includingMemberScores: Bool, fallbackSelectedPrefix: String) -> String {
        var parts: [String] = []
        if selected, !bestScore { parts.append(selectedPrefix ?? fallbackSelectedPrefix) }
        if let rank { parts.append(RankingFormatting.ordinal(rank)) }
        if !members.isEmpty {
            if includingMemberScores {
                parts.append(members.map { member in
                    let instruments = member.chartedInstruments.map(\.label)
                    let score = member.score.map { ["score \($0.formatted())"] } ?? []
                    return ([member.resolvedName] + instruments + score).joined(separator: ", ")
                }.joined(separator: " + "))
            } else {
                var roster: [(name: String, instruments: [String])] = []
                for member in members {
                    let name = member.resolvedName
                    let index = roster.firstIndex(where: { $0.name == name }) ?? roster.count
                    if index == roster.count { roster.append((name, [])) }
                    for instrument in member.chartedInstruments.map(\.label) where !roster[index].instruments.contains(instrument) {
                        roster[index].instruments.append(instrument)
                    }
                }
                parts.append(roster.map { ([$0.name] + $0.instruments).joined(separator: ", ") }.joined(separator: " + "))
            }
        } else {
            parts.append(name)
        }
        if scoreMetadata || history {
            if let accuracySpoken { parts.append(accuracySpoken) }
        } else if let songs { parts.append(songs) }
        parts.append(history ? "score \(value)" : value)
        if let detail {
            let spoken = detail.split(separator: ", ").map(String.init).filter { $0 != "FC" || fullCombo != true || accuracySpoken == nil }
            if !spoken.isEmpty { parts.append(spoken.joined(separator: ", ")) }
        }
        if bestScore { parts.append("best score") }
        return parts.joined(separator: ", ")
    }

    /// - Parameters:
    ///   - entry: An account board row.
    ///   - metric: Its displayed metric.
    ///   - selected: Whether it is the selected account.
    ///   - action: The row's navigation action.
    /// - Returns: The native row model.
    static func account(_ entry: AccountRankingEntry, metric: RankingMetric, selected: Bool, action: (() -> Void)?) -> Self {
        let songs = entry.songsLabel(for: metric)
        return Self(
            id: entry.id, rank: entry.rank(for: metric), name: AccountRankingRow.displayName(entry),
            songs: RankingsCountText.spokenSongs(songs, fullCombos: metric == .fcrate),
            value: RankingFormatting.rating(entry.ratingValue(for: metric), metric: metric),
            detail: entry.bayesianValue(for: metric).map(RankingFormatting.bayesian), selected: selected, action: action,
            songsDisplay: songs,
            contextMenu: entry.hasAccount && action != nil ? .player(accountId: entry.accountId, displayName: entry.displayName) : nil
        )
    }

    /// - Parameters:
    ///   - entry: A band board row.
    ///   - metric: Its displayed metric.
    ///   - action: The row's navigation action.
    /// - Returns: The native row model.
    static func band(_ entry: BandRankingEntry, metric: BandRankingMetric, action: @escaping () -> Void) -> Self {
        let songs = entry.songsLabel(for: metric)
        return Self(
            id: entry.teamKey, rank: entry.rank(for: metric), name: entry.membersLabel,
            songs: RankingsCountText.spokenSongs(songs, fullCombos: metric == .fcrate),
            value: RankingFormatting.rating(entry.ratingValue(for: metric), metric: metric.asRankingMetric),
            detail: entry.bayesianValue(for: metric).map(RankingFormatting.bayesian), selected: false, action: action,
            identifierOverride: "fst.band-rankings.row.\(entry.teamKey)", songsDisplay: songs
        )
    }

    /// - Parameters:
    ///   - entry: A song score row.
    ///   - selected: Whether it is the selected account.
    ///   - currentSeason: The catalogue's current season, when known.
    ///   - action: The row's navigation action.
    /// - Returns: The native row model.
    static func score(_ entry: LeaderboardEntry, selected: Bool, currentSeason: Int? = nil, action: @escaping () -> Void) -> Self {
        let name = entry.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown User"
        let season = entry.season.flatMap { $0 > 0 ? $0 : nil }
        let seasonLabel = season.map { ScoreSeasonPill.spokenLabel(season: $0, current: $0 == currentSeason) }
        let detail = [entry.isFullCombo == true ? "FC" : nil, StarRating.scoreLabel(entry.stars), seasonLabel]
            .compactMap { $0 }.joined(separator: ", ")
        return Self(id: entry.accountId, rank: entry.rank, name: name, songs: entry.accuracy.map { "\(ScoreFormatting.accuracy($0))% accuracy" },
                    value: RankingsCountText.grouped(entry.score), detail: detail.isEmpty ? nil : detail, selected: selected, action: action,
                    identifierOverride: "fst.song-leaderboard.row.\(entry.accountId)", scoreMetadata: true,
                    fullCombo: entry.isFullCombo, stars: entry.stars, season: season, currentSeason: currentSeason, accuracy: entry.accuracy)
    }

    /// - Parameters:
    ///   - entry: A song band score row.
    ///   - selected: Whether it is the selected band.
    ///   - currentSeason: The catalogue's current season, when known.
    ///   - action: The row's navigation action.
    /// - Returns: The native row model.
    static func songBand(_ entry: SongBandLeaderboardEntry, selected: Bool, currentSeason: Int? = nil, action: @escaping () -> Void) -> Self {
        let season = entry.season > 0 ? entry.season : nil
        let detail = [entry.isFullCombo ? "FC" : nil, StarRating.scoreLabel(entry.stars),
                      season.map { ScoreSeasonPill.spokenLabel(season: $0, current: $0 == currentSeason) }]
            .compactMap { $0 }.joined(separator: ", ")
        return Self(id: entry.id, rank: entry.rank, name: entry.membersLabel, songs: "\(ScoreFormatting.accuracy(Double(entry.accuracy)))% accuracy",
                    value: RankingsCountText.grouped(entry.score), detail: detail, selected: selected, action: action,
                    identifierOverride: "fst.song-band-leaderboard.row.\(entry.teamKey)", selectedPrefix: "Your band",
                    scoreMetadata: true, bandMetadata: true, fullCombo: entry.isFullCombo, stars: entry.stars,
                    season: season, currentSeason: currentSeason, accuracy: Double(entry.accuracy), members: entry.members)
    }

    /// - Parameters:
    ///   - entry: A history row.
    ///   - index: Stable index in the chosen sort order.
    ///   - best: Whether this is the best currently shown score.
    ///   - currentSeason: The catalogue's current season, when known.
    /// - Returns: The native row model.
    static func history(_ entry: ScoreHistoryEntry, index: Int, best: Bool, currentSeason: Int? = nil) -> Self {
        let date = entry.displayDate.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? entry.changedAt
        let season = entry.season.flatMap { $0 > 0 ? $0 : nil }
        let detail = [entry.isFullCombo == true ? "FC" : nil, StarRating.scoreLabel(entry.stars),
                      season.map { ScoreSeasonPill.spokenLabel(season: $0, current: $0 == currentSeason) }]
            .compactMap { $0 }.joined(separator: ", ")
        let identity = "\(entry.changedAt)|\(entry.scoreAchievedAt ?? "")|\(entry.newScore)|\(entry.newRank)"
        return Self(id: identity, rank: entry.newRank > 0 ? entry.newRank : nil, name: date,
                    songs: entry.accuracy.map { "\(ScoreFormatting.accuracy($0))% accuracy" },
                    value: RankingsCountText.grouped(entry.newScore), detail: detail.isEmpty ? nil : detail, selected: best, action: nil,
                    identifierOverride: "fst.history.row.\(index)", bestScore: best, history: true, fullCombo: entry.isFullCombo,
                    stars: entry.stars, season: season, currentSeason: currentSeason, accuracy: entry.accuracy)
    }
}

/// A view-based table that keeps row identities while replacing only the supplied data.
@MainActor
final class AKRankingTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate, AKListNavigable {
    private(set) var rows: [AKRankingRow] = []
    private var columns = AKRankingColumns()
    private var measuredWidth: CGFloat = 0
    private var measuredHeight: CGFloat = 0
    private weak var pinned: AKRankingCell?
    private var pinnedHeight: NSLayoutConstraint?
    private var pinnedColumns = AKRankingColumns()
    private let textScale: CGFloat
    private var ids: [String] = []
    private var height: NSLayoutConstraint?
    private var selectedID: String?
    private let reduceMotion: () -> Bool
    private let scope = FestivalFadeInScope()
    private let entranceCells = NSHashTable<AKRankingCell>.weakObjects()
    private var entranceRows = Set<String>()
    private var scrollObserver: (any NSObjectProtocol)?
    private weak var observedScroll: NSScrollView?
    private var surfaceSettingsObserver: (any NSObjectProtocol)?
    private var surfaceWorkspaceObserver: (any NSObjectProtocol)?
    private var revealTask: Task<Void, Never>?
    private var revealID: String?
    private var revealToken: UUID?
    private var columnCount = 1
    private let reflow = AKReflow()
    private var selectedLogicalIndex: Int?
    private var widePreference: Bool?
    /// Opts a full board in or out of wide layout; split panes must opt out explicitly.
    var usesWideColumns: Bool? {
        get { widePreference }
        set { widePreference = newValue; fitColumns() }
    }
    var onSelection: (() -> Void)?
    /// Overview cards share one keyboard order across their tables and View All buttons.
    var overviewKey: ((NSEvent) -> Bool)?
    weak var navigator: (any AKNavigating)?
    var menuPresenter: ((NSMenu, NSView, NSEvent?) -> Void) = { AKContextMenu.present($0, on: $1, event: $2) }
    /// The same live material settings as the native card; injectable without changing global settings.
    var surfaceSettings: () -> (systemTransparency: Bool, systemContrast: Bool, lessTransparency: Bool, moreContrast: Bool) = { AKLayout.cardSurface } {
        didSet { refreshSurface() }
    }

    /// - Parameters:
    ///   - identifier: The stable table identifier.
    ///   - title: The accessible group name.
    ///   - textScale: Multiplier for exercising the same layout at larger text sizes.
    ///   - reduceMotion: The system or explicit motion preference; injectable for native evidence.
    init(identifier: String, title: String, textScale: CGFloat = 1, reduceMotion: @escaping () -> Bool = { AKLayout.reduceMotion }) {
        self.textScale = textScale
        self.reduceMotion = reduceMotion
        super.init(frame: .zero)
        reflow.reduceMotion = reduceMotion
        translatesAutoresizingMaskIntoConstraints = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ranking"))
        column.resizingMask = []
        addTableColumn(column)
        // The board is inset inside a scroll document, not the full width of the clip.
        columnAutoresizingStyle = .noColumnAutoresizing
        headerView = nil
        style = .plain
        intercellSpacing = NSSize(width: 0, height: 0)
        rowHeight = 48
        selectionHighlightStyle = .regular
        allowsEmptySelection = true
        allowsMultipleSelection = false
        usesAlternatingRowBackgroundColors = false
        dataSource = self
        delegate = self
        setAccessibilityIdentifier(identifier)
        setAccessibilityLabel(title)
        setAccessibilityRole(.table)
        setAccessibilityElement(true)
        let height = heightAnchor.constraint(equalToConstant: 0)
        self.height = height
        height.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    isolated deinit {
        revealTask?.cancel()
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        if let surfaceSettingsObserver { NotificationCenter.default.removeObserver(surfaceSettingsObserver) }
        if let surfaceWorkspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(surfaceWorkspaceObserver) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeScroll()
        observeSurface()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        observeScroll()
    }

    private func observeSurface() {
        if let surfaceSettingsObserver { NotificationCenter.default.removeObserver(surfaceSettingsObserver) }
        if let surfaceWorkspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(surfaceWorkspaceObserver) }
        surfaceSettingsObserver = nil
        surfaceWorkspaceObserver = nil
        guard window != nil else { return }
        surfaceSettingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSurface() }
        }
        surfaceWorkspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSurface() }
        }
        refreshSurface()
    }

    private func refreshSurface() {
        enumerateAvailableRowViews { row, _ in
            for column in 0..<columnCount {
                guard let cell = row.view(atColumn: column) as? AKRankingCell else { continue }
                cell.surfaceSettings = surfaceSettings
                cell.needsDisplay = true
            }
        }
        pinned?.surfaceSettings = surfaceSettings
        pinned?.needsDisplay = true
    }

    private func observeScroll() {
        let scroll = enclosingScrollView
        guard scroll !== observedScroll else { return }
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        observedScroll = scroll
        scrollObserver = nil
        guard let scroll else { return }
        scroll.contentView.postsBoundsChangedNotifications = true
        scope.noteContentOffset(scroll.contentView.bounds.minY)
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrollChanged() }
        }
    }

    private func scrollChanged() {
        guard let scroll = observedScroll else { return }
        let offset = scroll.contentView.bounds.minY
        let wasRushed = scope.isRushed
        scope.noteContentOffset(offset)
        revealVisibleRow()
        if revealTask != nil, scope.hasScrolled, revealID != nil, !automaticScroll {
            cancelReveal()
        }
        if !wasRushed, scope.isRushed { rushRows() }
    }

    /// - Parameters:
    ///   - rows: The new board data in reading order.
    ///   - preserveSelection: Whether the prior stable selection should survive.
    func setRows(_ rows: [AKRankingRow], preserveSelection: Bool = true) {
        let prior = preserveSelection ? selectedID : nil
        let nextIDs = rows.map(\.id)
        let changed = ids != nextIDs
        if changed {
            reflow.settle()
            cancelReveal()
            entranceRows = []
            for cell in entranceCells.allObjects {
                cell.entranceTask?.cancel()
                cell.entranceTask = nil
                cell.entranceID = nil
            }
            scope.arm(for: AnyHashable(nextIDs))
        }
        self.rows = rows
        ids = nextIDs
        // Do not shift the pinned score between columns while a page-only read is pending.
        let columnsChanged: Bool
        if rows.isEmpty, pinned != nil {
            height?.constant = 0
            columnsChanged = false
        } else {
            columnsChanged = fitColumns(allowReflow: !changed)
        }
        if changed, !columnsChanged { reloadData() }
        if let prior, let index = ids.firstIndex(of: prior) {
            selectLogical(index)
            selectedID = prior
        } else {
            // AppKit can silently drop the selection during reload without sending its delegate callback.
            selectedID = nil
            selectedLogicalIndex = nil
            if selectedRow >= 0 { deselectAll(nil) }
        }
    }

    override func layout() {
        let surfaceHeight = enclosingScrollView?.contentView.bounds.height ?? window?.contentView?.bounds.height ?? 0
        if bounds.width > 0, measuredWidth != floor(bounds.width) || measuredHeight != floor(surfaceHeight) {
            fitColumns()
        }
        super.layout()
        if reflow.hasCapture { reflow.play(realizedRows(), in: self) }
    }

    /// Only realized cells participate; a page change is a load rather than a reflow.
    private func realizedRows() -> [AKReflow.Item] {
        var items: [AKReflow.Item] = []
        enumerateAvailableRowViews { view, _ in
            for column in 0..<self.columnCount {
                if let cell = view.view(atColumn: column) as? AKRankingCell, let row = cell.model {
                    items.append(AKReflow.Item(cell, id: row.id))
                }
            }
        }
        return items
    }

    /// Draw the pinned row inside the native action button, sharing a section plan only when compatible.
    /// - Parameters:
    ///   - row: The current selected rank or score, or nil when unavailable.
    ///   - button: The sole accessible action owning the pinned presentation.
    func pin(_ row: AKRankingRow?, in button: NSButton?) {
        if let row { pinnedColumns = planForPinned(row) }
        if let row, let button, let pinned, pinned.superview === button {
            pinned.apply(row, columns: pinnedColumns)
            fitColumns()
            return
        }
        pinned?.removeFromSuperview()
        pinnedHeight?.isActive = false
        pinnedHeight = nil
        pinned = nil
        if let row, let button {
            let cell = AKRankingCell(identifier: .init("pinned-ranking"))
            cell.surfaceSettings = surfaceSettings
            cell.frame = button.bounds
            cell.autoresizingMask = [.width, .height]
            button.addSubview(cell)
            cell.apply(row, columns: pinnedColumns)
            cell.setAccessibilityElement(false)
            button.setAccessibilityChildren([])
            pinned = cell
            pinnedHeight = button.heightAnchor.constraint(equalToConstant: pinnedColumns.height)
            pinnedHeight?.isActive = true
        }
        fitColumns()
    }

    /// - Parameter row: The model rendered in the pinned action.
    /// - Returns: Whether the band footer presents its joined team rather than individual member lines.
    private func isBandFooter(_ row: AKRankingRow) -> Bool {
        row.bandMetadata || (accessibilityIdentifier() == "fst.song-band-leaderboard.rows" && row.scoreMetadata)
    }

    /// - Parameter row: The model rendered in the pinned action.
    /// - Returns: Whether it needs its own full-width plan instead of the normal row section.
    private func separatesPinnedColumns(_ row: AKRankingRow) -> Bool {
        if columnCount == 2 || isBandFooter(row) { return true }
        return rows.contains {
            $0.bandMetadata != row.bandMetadata || $0.members.isEmpty != row.members.isEmpty
                || $0.scoreMetadata != row.scoreMetadata || $0.history != row.history
        }
    }

    /// - Parameter row: The model rendered in the pinned action.
    /// - Returns: The section plan or a separate plan at the full table width.
    private func planForPinned(_ row: AKRankingRow) -> AKRankingColumns {
        guard separatesPinnedColumns(row) else { return columns }
        let bandFooter = isBandFooter(row)
        return AKRankingColumns(rows: [row], width: measuredWidth, scale: textScale,
                                grouped: groupedBoard && !bandFooter, singleLineBand: bandFooter)
    }

    @discardableResult
    private func fitColumns(allowReflow: Bool = true) -> Bool {
        // AppKit can report the old physical row as a new selection while removing a column.
        let priorSelection = selectedID
        measuredWidth = floor(bounds.width)
        let surfaceHeight = enclosingScrollView?.contentView.bounds.height ?? window?.contentView?.bounds.height ?? 0
        measuredHeight = floor(surfaceHeight)
        let autoWide = rows.isEmpty ? columnCount == 2 : rows.count > 2
        let wide = groupedBoard && autoWide && widePreference != false
            && WideColumns.count(size: CGSize(width: measuredWidth, height: surfaceHeight)) == 2
        let nextColumns = wide ? 2 : 1
        let changed = nextColumns != columnCount
        if changed {
            if allowReflow { reflow.capture(realizedRows(), in: self) }
            columnCount = nextColumns
            if columnCount == 2 {
                let trailing = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ranking-right"))
                trailing.resizingMask = []
                addTableColumn(trailing)
            } else if tableColumns.count > 1 {
                removeTableColumn(tableColumns[1])
            }
            intercellSpacing = NSSize(width: columnCount == 2 ? WideColumns.spacing : 0, height: columnCount == 2 ? 6 : 0)
            selectionHighlightStyle = columnCount == 2 ? .none : .regular
        }
        let pinnedRow = pinned?.model
        let separate = pinnedRow.map(separatesPinnedColumns) ?? false
        let section = separate ? rows : rows + [pinnedRow].compactMap { $0 }
        let previousHeight = columns.height
        // NSTableView reserves half a gap on each side of every column, including the outside edges.
        columns = AKRankingColumns(rows: section, width: cellWidth, scale: textScale, grouped: groupedBoard)
        if cellWidth > 0 {
            for column in tableColumns where column.width != cellWidth { column.width = cellWidth }
        }
        height?.constant = CGFloat(physicalRows) * columns.height + CGFloat(max(0, physicalRows - 1)) * intercellSpacing.height
        if previousHeight != columns.height {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                rowHeight = columns.height
                noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<numberOfRows))
            }
        }
        if changed { reloadData() }
        enumerateAvailableRowViews { rowView, index in
            for column in 0..<columnCount {
                let logical = index * columnCount + column
                guard rows.indices.contains(logical) else { continue }
                let cell = rowView.view(atColumn: column) as? AKRankingCell
                configure(cell, index: logical)
            }
        }
        pinnedColumns = pinnedRow.map(planForPinned) ?? columns
        if let pinnedHeight, pinnedHeight.constant != pinnedColumns.height {
            pinnedHeight.constant = pinnedColumns.height
            if let button = pinned?.superview {
                // The owning page also decides whether an oversized action stays pinned.
                var ancestor: NSView? = button
                while let view = ancestor {
                    view.needsLayout = true
                    ancestor = view.superview
                }
            }
        }
        if let pinnedRow { pinned?.apply(pinnedRow, columns: pinnedColumns) }
        if let priorSelection, let index = ids.firstIndex(of: priorSelection) { selectLogical(index) }
        return changed
    }

    var selectionCount: Int { rows.count }
    var selectedIndex: Int? {
        get {
            if columnCount == 2 { return selectedLogicalIndex.flatMap { rows.indices.contains($0) ? $0 : nil } }
            return rows.indices.contains(selectedRow) ? selectedRow : nil
        }
        set {
            guard let newValue, rows.indices.contains(newValue) else {
                selectedLogicalIndex = nil
                selectedID = nil
                deselectAll(nil)
                enumerateAvailableRowViews { row, _ in
                    for column in 0..<columnCount {
                        let cell = row.view(atColumn: column) as? AKRankingCell
                        cell?.setAccessibilitySelected(false)
                        cell?.isCurrent = false
                    }
                }
                return
            }
            selectLogical(newValue)
            if rows[newValue].selected, selectedID != rows[newValue].id || revealID != rows[newValue].id {
                revealSelection(newValue)
            } else if !rows[newValue].selected {
                scrollSelectionToVisible()
            }
            onSelection?()
        }
    }

    private var physicalRows: Int { (rows.count + columnCount - 1) / columnCount }
    private var cellWidth: CGFloat { max(0, measuredWidth / CGFloat(columnCount) - intercellSpacing.width) }

    /// AppKit recycles rows in attachment order. VoiceOver follows logical ranks instead.
    override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? {
        var visible: [(Int, NSView)] = []
        enumerateAvailableRowViews { row, index in
            guard index >= 0, index < self.physicalRows, row.frame.intersects(self.visibleRect) else { return }
            for column in 0..<self.columnCount {
                let rank = index * self.columnCount + column
                if self.rows.indices.contains(rank), let cell = row.view(atColumn: column) as? AKRankingCell,
                   cell.isAccessibilityElement(), cell.model?.id == self.rows[rank].id {
                    visible.append((rank, cell))
                }
            }
        }
        return visible.sorted { $0.0 < $1.0 }.map(\.1)
    }

    private func selectLogical(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        selectedLogicalIndex = index
        selectedID = rows[index].id
        selectRowIndexes(IndexSet(integer: index / columnCount), byExtendingSelection: false)
        if columnCount == 2 { selectColumnIndexes(IndexSet(integer: index % columnCount), byExtendingSelection: false) }
        enumerateAvailableRowViews { rowView, physical in
            for column in 0..<columnCount {
                let logical = physical * columnCount + column
                guard rows.indices.contains(logical) else { continue }
                let cell = rowView.view(atColumn: column) as? AKRankingCell
                cell?.setAccessibilitySelected(logical == index)
                if columnCount == 2 { cell?.isCurrent = logical == index }
            }
        }
    }

    /// - Parameters:
    ///   - column: The requested native column (zero for the logical row API).
    ///   - row: A logical board index.
    ///   - makeIfNecessary: Whether a recycled native cell should be created.
    /// - Returns: The cell belonging to that logical rank.
    override func view(atColumn column: Int, row: Int, makeIfNecessary: Bool) -> NSView? {
        guard columnCount == 2 else { return super.view(atColumn: column, row: row, makeIfNecessary: makeIfNecessary) }
        if column != 0 {
            guard tableColumns.indices.contains(column), row >= 0, row < physicalRows else { return nil }
            return super.view(atColumn: column, row: row, makeIfNecessary: makeIfNecessary)
        }
        guard rows.indices.contains(row) else { return nil }
        let physical = row / columnCount
        let nativeColumn = row % columnCount
        if let view = rowView(atRow: physical, makeIfNecessary: makeIfNecessary)?.view(atColumn: nativeColumn) as? NSView {
            return view
        }
        return super.view(atColumn: nativeColumn, row: physical, makeIfNecessary: makeIfNecessary)
    }

    /// - Parameter row: A logical board index.
    /// - Returns: That rank's rectangle within the table.
    func rectForRank(at row: Int) -> NSRect {
        guard columnCount == 2, rows.indices.contains(row) else { return super.rect(ofRow: row) }
        return frameOfCell(atColumn: row % columnCount, row: row / columnCount)
    }

    /// - Parameter row: A logical board index to scroll into view.
    override func scrollRowToVisible(_ row: Int) {
        guard columnCount == 2, rows.indices.contains(row) else { super.scrollRowToVisible(row); return }
        super.scrollRowToVisible(row / columnCount)
    }

    private func logicalRow(at point: NSPoint) -> Int {
        let physical = row(at: point)
        guard columnCount == 2, physical >= 0, bounds.width > 0 else { return physical }
        let gutter = (bounds.width - intercellSpacing.width) / 2
        if point.x >= gutter, point.x < gutter + intercellSpacing.width { return -1 }
        let logical = physical * columnCount + (point.x >= bounds.midX ? 1 : 0)
        return rows.indices.contains(logical) ? logical : -1
    }

    private var cardEntrance: Bool {
        let identifier: String? = accessibilityIdentifier()
        guard let identifier else { return false }
        return ["fst.full-rankings.rows", "fst.song-leaderboard.rows", "fst.song-band-leaderboard.rows",
                "fst.band-rankings.rows"].contains(identifier)
    }

    private var groupedBoard: Bool { cardEntrance }

    private var animates: Bool { !reduceMotion() && SelectedRowReveal.loadFadesPlay }
    private var automaticScroll = false

    private func entranceStart(_ row: Int) -> FestivalFadeInStart {
        if cardEntrance {
            if row >= FestivalFadeIn.maxStaggeredItems, scope.holds(.pastFirstScreen) { return .pastFirstScreen }
            return .card(FestivalFadeIn.delay(forIndex: BoardCardEntrance.index) ?? 0)
        }
        return FestivalFadeIn.start(forIndex: row)
    }

    private func revealSelection(_ row: Int) {
        revealTask?.cancel()
        scope.endAutomaticScrollExpectation(revealToken)
        revealToken = nil
        let id = rows[row].id
        revealID = id
        guard !scope.hasScrolled else { return }
        guard animates else {
            scrollToSelection(row, animated: false)
            revealID = nil
            return
        }
        let token = scope.expectAutomaticScroll()
        revealToken = token
        if cardEntrance, row >= FestivalFadeIn.maxStaggeredItems,
           let scroll = enclosingScrollView,
           let document = scroll.documentView,
           !scroll.contentView.documentVisibleRect.intersects(convert(rectForRank(at: row), to: document)),
           let cell = view(atColumn: 0, row: row, makeIfNecessary: false) as? AKRankingCell,
           let layer = cell.layer {
            AKNativeEntrance.apply(to: layer, delay: scope.scheduleFade(.pastFirstScreen))
        }
        let wait = SelectedRowReveal.wait(staggerIndex: cardEntrance ? BoardCardEntrance.index : row, animates: animates)
        revealTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, self.revealID == id, self.selectedIndex == row,
                  !self.scope.hasScrolled else {
                self.scope.endAutomaticScrollExpectation(token)
                if self.revealToken == token { self.revealToken = nil }
                return
            }
            self.scope.prepareForAutomaticScroll(lasting: SelectedRowReveal.scrollDuration)
            self.rushRows()
            // A prewarmed offscreen cell can be recycled as the clip moves. Start
            // the reveal on the destination cell, not on its previous occupant.
            self.pendingEntrance = id
            self.scrollToSelection(row, animated: true)
            self.revealVisibleRow()
            self.revealTask = nil
            self.revealID = nil
            self.revealToken = nil
        }
    }

    /// Retire pending automatic motion without disturbing the reader's selection or offset.
    func cancelReveal() {
        pendingEntrance = nil
        revealTask?.cancel()
        revealTask = nil
        revealID = nil
        scope.endAutomaticScrollExpectation(revealToken)
        revealToken = nil
    }

    private var pendingEntrance: String?

    private func revealVisibleRow(_ rowView: NSTableRowView? = nil) {
        guard let id = pendingEntrance, let index = selectedIndex, rows.indices.contains(index), rows[index].id == id,
              visibleRect.intersects(rectForRank(at: index)) else { return }
        let existing = rowView ?? self.rowView(atRow: index / columnCount, makeIfNecessary: false)
        guard let cell = existing?.view(atColumn: index % columnCount) as? AKRankingCell,
              let layer = cell.layer else { return }
        pendingEntrance = nil
        let held = cell.heldEntrance
        cell.revealAccessibility()
        if !held { AKNativeEntrance.apply(to: layer, delay: animates ? 0 : nil) }
    }

    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        if let index = selectedIndex, row == index / columnCount { revealVisibleRow(rowView) }
    }

    private func rushRows() {
        for cell in entranceCells.allObjects {
            guard let row = cell.entranceRow, rows.indices.contains(row), cell.entranceID == rows[row].id else { continue }
            if cell.heldEntrance { cell.revealAccessibility(); continue }
            guard let animation = cell.layer?.animation(forKey: AKNativeEntrance.key),
                  animation.beginTime > (cell.layer?.convertTime(CACurrentMediaTime(), from: nil) ?? 0) else { continue }
            cell.revealAccessibility()
            if let layer = cell.layer { AKNativeEntrance.apply(to: layer, delay: 0) }
        }
    }

    private func scrollToSelection(_ row: Int, animated: Bool) {
        guard let scroll = enclosingScrollView else { scrollRowToVisible(row); return }
        let clip = scroll.contentView
        let frame = convert(rectForRank(at: row), to: clip.documentView)
        let height = clip.documentView?.bounds.height ?? clip.bounds.height
        let target = NSPoint(x: clip.bounds.minX, y: max(0, min(frame.midY - clip.bounds.height / 2, height - clip.bounds.height)))
        guard abs(target.y - clip.bounds.minY) > 1 else { return }
        automaticScroll = true
        defer { automaticScroll = false }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = SelectedRowReveal.scrollDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                clip.animator().setBoundsOrigin(target)
            } completionHandler: { [weak scroll] in
                MainActor.assumeIsolated {
                    guard let scroll else { return }
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
            }
        } else {
            clip.scroll(to: target)
            scroll.reflectScrolledClipView(clip)
        }
    }

    /// The linked player's or band's name; anonymous and history rows name no copyable entity.
    var copyText: String? {
        guard let index = selectedIndex, rows.indices.contains(index), rows[index].action != nil else { return nil }
        let name = rows[index].name
        return name.isEmpty ? nil : name
    }
    /// Activates only the currently highlighted row.
    func activateSelection() {
        guard let selectedIndex, rows.indices.contains(selectedIndex) else { return }
        rows[selectedIndex].action?()
    }
    /// Scrolls to the native selection without changing it.
    func scrollSelectionToVisible() {
        guard let selectedIndex else { return }
        scrollToSelection(selectedIndex, animated: false)
    }
    /// Moves between available section boundaries, without opening the row.
    func nextSection(_ forward: Bool) {
        guard !rows.isEmpty else { return }
        selectedIndex = forward ? min(rows.count - 1, (selectedIndex ?? -1) + 1) : max(0, (selectedIndex ?? rows.count) - 1)
    }
    /// Copies only the selected name, never arbitrary table text.
    func copySelection() {
        guard let copyText else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(copyText, forType: .string)
    }

    /// - Parameter row: A native row index.
    /// - Returns: The account's menu, never an anonymous or band row's menu.
    func menu(for row: Int) -> NSMenu? {
        guard rows.indices.contains(row) else { return nil }
        return rows[row].contextMenu?.menu(navigator: navigator)
    }

    /// - Returns: The highlighted account's menu for keyboard and accessibility invocation.
    func menuForSelection() -> NSMenu? { selectedIndex.flatMap(menu(for:)) }

    override func menu(for event: NSEvent) -> NSMenu? {
        menu(for: logicalRow(at: convert(event.locationInWindow, from: nil)))
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = logicalRow(at: point)
        guard let menu = menu(for: index) else { super.rightMouseDown(with: event); return }
        selectLogical(index)
        window?.makeFirstResponder(self)
        menuPresenter(menu, self, event)
    }

    override func keyDown(with event: NSEvent) {
        if overviewKey?(event) == true { return }
        if event.keyCode == 110 || (event.keyCode == 109 && event.modifierFlags.contains(.shift))
            || (event.keyCode == 36 && event.modifierFlags.contains(.control)) {
            if let menu = menuForSelection() { menuPresenter(menu, self, nil); return }
            super.keyDown(with: event); return
        }
        switch event.keyCode {
        case 36, 76: activateSelection()
        case 53: deselectAll(nil)
        case 115, 119:
            guard !rows.isEmpty else { return }
            selectLogical(event.keyCode == 115 ? 0 : rows.count - 1)
            scrollSelectionToVisible()
        case 123, 124, 125, 126:
            guard columnCount == 2 else { super.keyDown(with: event); return }
            let current = selectedIndex
            let next: Int
            if let current {
                switch event.keyCode {
                case 123: next = current % columnCount == 0 ? current : current - 1
                case 124: next = current % columnCount == 1 ? current : current + 1
                case 125: next = current + columnCount
                default: next = current - columnCount
                }
            } else {
                next = event.keyCode == 126 ? rows.count - 1 : 0
            }
            if rows.indices.contains(next) { selectedIndex = next }
        default: super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = logicalRow(at: point)
        guard rows.indices.contains(index) else { super.mouseDown(with: event); return }
        selectLogical(index)
        window?.makeFirstResponder(self)
        rows[index].action?()
    }

    override var acceptsFirstResponder: Bool { true }
    func numberOfRows(in tableView: NSTableView) -> Int { physicalRows }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        columns.height
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 else { return nil }
        if tableColumn == nil, columnCount == 2 {
            guard rows.indices.contains(row) else { return nil }
            return makeCell(tableView, index: row)
        }
        let index = tableColumn?.identifier.rawValue == "ranking-right" ? row * columnCount + 1 : row * columnCount
        guard rows.indices.contains(index) else { return nil }
        return makeCell(tableView, index: index)
    }

    private func makeCell(_ tableView: NSTableView, index: Int) -> AKRankingCell {
        let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("ranking"), owner: self) as? AKRankingCell
            ?? AKRankingCell(identifier: NSUserInterfaceItemIdentifier("ranking"))
        configure(cell, index: index)
        entranceCells.add(cell)
        if cell.entranceID != rows[index].id || cell.entranceRow != index {
            cell.entranceTask?.cancel()
            cell.entranceTask = nil
            cell.entranceID = rows[index].id
            cell.entranceRow = index
            cell.heldEntrance = false
            let start = entranceStart(index)
            let delay = animates && entranceRows.insert(rows[index].id).inserted ? scope.scheduleFade(start) : nil
            let id = rows[index].id
            if let delay, window != nil, delay > 0 || scope.holds(start) {
                cell.waitForAccessibility()
                cell.entranceTask = Task { @MainActor [weak self, weak cell] in
                    guard let self, let cell else { return }
                    await self.scope.waitToStart(after: delay, start: start)
                    guard !Task.isCancelled, cell.entranceID == id else { return }
                    cell.revealAccessibility()
                }
            } else { cell.revealAccessibility() }
            if let layer = cell.layer {
                if let delay, delay == 0, scope.holds(start) {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    layer.removeAnimation(forKey: AKNativeEntrance.key)
                    layer.opacity = 0
                    CATransaction.commit()
                    cell.heldEntrance = true
                } else {
                    cell.heldEntrance = false
                    AKNativeEntrance.apply(to: layer, delay: delay)
                }
            }
        }
        cell.menuProvider = { [weak self] in self?.menu(for: index) }
        cell.onMenu = { [weak self, weak cell] event in
            guard let self, let cell, let menu = self.menu(for: index) else { return }
            if event != nil { self.selectLogical(index) }
            self.menuPresenter(menu, cell, event)
        }
        return cell
    }

    private func configure(_ cell: AKRankingCell?, index: Int) {
        guard let cell, rows.indices.contains(index) else { return }
        cell.groupSegment = groupedBoard && columnCount == 1
            ? FestivalGroupSegment.position(index: index, count: rows.count, columns: 1) : nil
        cell.standaloneCard = groupedBoard && columnCount == 2
        cell.surfaceSettings = surfaceSettings
        cell.apply(rows[index], columns: columns)
        if cellWidth > 0 { cell.frame.size = NSSize(width: cellWidth, height: columns.height) }
        cell.setAccessibilitySelected(index == selectedIndex)
        if columnCount == 2 { cell.isCurrent = index == selectedIndex }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if columnCount == 1 {
            selectedLogicalIndex = rows.indices.contains(selectedRow) ? selectedRow : nil
            selectedID = selectedLogicalIndex.map { rows[$0].id }
        } else if selectedRow >= 0, selectedRow < physicalRows {
            let logical = selectedLogicalIndex.map { $0 / columnCount == selectedRow ? $0 : selectedRow * columnCount + min(1, max(0, selectedColumn)) }
                ?? selectedRow * columnCount + min(1, max(0, selectedColumn))
            if rows.indices.contains(logical) { selectedLogicalIndex = logical; selectedID = rows[logical].id }
            else { selectedLogicalIndex = nil; selectedID = nil }
        } else { selectedLogicalIndex = nil; selectedID = nil }
        enumerateAvailableRowViews { view, physical in
            for column in 0..<columnCount {
                let logical = physical * columnCount + column
                guard rows.indices.contains(logical) else { continue }
                let cell = view.view(atColumn: column) as? AKRankingCell
                cell?.setAccessibilitySelected(logical == selectedIndex)
                if columnCount == 2 { cell?.isCurrent = logical == selectedIndex }
            }
        }
        onSelection?()
    }
}

/// Measured once per board section or for a separate pinned action. A width change reflows that section together.
@MainActor
private struct AKRankingColumns {
    let fonts: [NSFont]
    let emphasized: NSFont
    var frames = Array(repeating: NSRect.zero, count: 5)
    var height = LeaderboardRowMetrics.minHeight
    var stacked = false
    var compactMetadata = false
    var showsSeason = false
    var showsStars = false
    var starFrame = NSRect.zero
    var seasonPrefixWidth: CGFloat = 0
    var seasonWidth: CGFloat = 0
    var seasonHeight: CGFloat = 0
    let textScale: CGFloat
    let singleLineBand: Bool
    var accessibilitySize = false

    /// - Parameters:
    ///   - rows: The models sharing this plan, including a compatible pinned row when present.
    ///   - width: Width available to a single row in this pane.
    ///   - scale: Text scale applied before measuring the native fonts.
    ///   - grouped: Whether this is a full board rather than an individual row.
    ///   - singleLineBand: Whether the pinned band uses its joined name instead of member lines.
    init(rows: [AKRankingRow] = [], width: CGFloat = 0, scale: CGFloat = 1, grouped: Bool = false, singleLineBand: Bool = false) {
        func scaled(_ style: NSFont.TextStyle) -> NSFont {
            let font = NSFont.preferredFont(forTextStyle: style)
            return NSFontManager.shared.convert(font, toSize: font.pointSize * scale)
        }
        textScale = scale
        self.singleLineBand = singleLineBand
        let body = scaled(.body)
        let numeric = NSFont.monospacedDigitSystemFont(ofSize: body.pointSize, weight: .semibold)
        let seasonFont = NSFont.systemFont(ofSize: body.pointSize, weight: .semibold)
        fonts = [numeric, body, scaled(.subheadline), numeric,
                 rows.contains(where: { $0.scoreMetadata || $0.history }) ? seasonFont : scaled(.caption1)]
        emphasized = .boldSystemFont(ofSize: body.pointSize)
        accessibilitySize = scale > 1
        guard !rows.isEmpty else { return }
        let inset: CGFloat = width < 160 && rows.allSatisfy(\.history) ? 8 : 14
        let available = max(1, width - 2 * inset)
        let gap: CGFloat = 10
        let season = LeaderboardRowColumns.fit(.songLeaderboard, width: Double(width))
        showsSeason = season.showsSeason
        showsStars = season.showsStars
        let fields = rows.map { $0.fields(showSeason: showsSeason) }
        if showsSeason {
            for (row, values) in zip(rows, fields) {
                guard let number = row.season, number > 0, let spoken = row.seasonLabel,
                      let range = values[4].range(of: spoken) else { continue }
                let prefix = String(values[4][..<range.lowerBound])
                seasonPrefixWidth = max(seasonPrefixWidth, ceil((prefix as NSString).size(withAttributes: [.font: seasonFont]).width))
                seasonWidth = max(seasonWidth, AKRankingBadge.width(for: number, font: seasonFont, accessibility: accessibilitySize))
            }
            seasonHeight = seasonWidth > 0 ? AKRankingBadge.height(font: seasonFont, scale: scale) : 0
        }
        let starWidth = AKStarRating.width(for: rows.compactMap { $0.visibleStars(wide: showsStars) }.max() ?? 0)
        var widths: [CGFloat] = [38, 0, 0, 0, 0]
        for (row, values) in zip(rows, fields) {
            for (i, text) in values.enumerated() where !text.isEmpty {
                let font = i == 1 && row.selected ? emphasized : fonts[i]
                if i == 1, !singleLineBand, !row.members.isEmpty {
                    for member in row.members {
                        widths[i] = max(widths[i], AKBandMemberLines.inlineWidth(member, font: font))
                    }
                } else if i == 4, seasonWidth > 0, let spoken = row.seasonLabel, text.contains(spoken) {
                    widths[i] = max(widths[i], seasonPrefixWidth + seasonWidth + 6)
                } else {
                    widths[i] = max(widths[i], ceil((text as NSString).size(withAttributes: [.font: font]).width) + 6)
                }
            }
        }
        if seasonWidth > 0 { widths[4] = max(widths[4], seasonPrefixWidth + seasonWidth + 6) }
        let starSlot = starWidth > 0 && widths[4] > 0 ? starWidth + 6 : starWidth
        widths[4] += starSlot
        let present = widths.indices.filter { widths[$0] > 0 }
        let required = widths.reduce(0, +) + gap * CGFloat(present.count - 1)
        let score = rows.contains { $0.scoreMetadata }
        let band = rows.contains { $0.bandMetadata }
        let nameBudget = available - widths[0] - widths[2] - widths[3] - 3 * gap
        let namesFit = widths[1] <= nameBudget
        if scale <= 1, score, width < 520, nameBudget >= 36, (!grouped || namesFit) {
            compactMetadata = widths[4] > 0
        }
        if scale > 1 || grouped {
            stacked = SongLeaderboardNameFit.fittedColumns(
                .unconstrained, rowWidth: available, scoreWidth: required, bandWidth: nil
            ).stacksName
        } else if width > 0, available - widths[0] - widths[2] - widths[3] - widths[4] - 4 * gap < 36 {
            stacked = true
        }
        if compactMetadata { stacked = false }
        if band, scale <= 1, namesFit, compactMetadata || required <= available { stacked = false }
        if singleLineBand, scale <= 1 { stacked = false }
        var lines = [present]
        if stacked {
            lines = [[1]]
            for pair in [[0, 3], [2, 4]] {
                let active = pair.filter { widths[$0] > 0 }
                if active.isEmpty { continue }
                if active.count == 2 && widths[pair[0]] + gap + widths[pair[1]] > available {
                    lines += active.map { [$0] }
                } else {
                    lines.append(active)
                }
            }
        }
        if compactMetadata {
            lines = [[0, 1, 2, 3]]
            widths[2] = max(widths[2], widths[4])
        }
        let compactBand = band && !singleLineBand && !stacked && rows.contains(where: { !$0.members.isEmpty })
        var y: CGFloat = compactBand ? 0 : 6
        for line in lines {
            var x = inset
            var lineHeight: CGFloat = 0
            let extra = available - line.reduce(0) { $0 + widths[$1] } - gap * CGFloat(line.count - 1)
            for i in line {
                let nameRemaining = available - line.filter { $0 != 1 }.reduce(0) { $0 + widths[$1] } - gap * CGFloat(line.count - 1)
                let w: CGFloat
                if i == 1, line.count > 1, !stacked {
                    w = max(1, singleLineBand ? nameRemaining : min(widths[i], nameRemaining))
                } else {
                    w = max(1, min(available, widths[i] + (i == 1 ? max(0, extra) : 0)))
                }
                let font = i == 1 ? emphasized : fonts[i]
                let textHeight = ceil(font.ascender - font.descender + font.leading) + 4
                var h = i == 4 ? max(textHeight, seasonHeight) : textHeight
                if i == 1, band, !singleLineBand, rows.contains(where: { !$0.members.isEmpty }) {
                    for row in rows {
                        h = max(h, AKBandMemberLines.height(row.members, width: w, scale: scale,
                                                            showsScores: true, emphasized: row.selected))
                    }
                } else if widths[i] > w && width > 28 && (i != 1 || stacked || scale > 1) && !(i == 4 && seasonWidth > 0) {
                    let style = NSMutableParagraphStyle()
                    style.lineBreakMode = .byCharWrapping
                    for values in fields {
                        let rect = (values[i] as NSString).boundingRect(
                            with: NSSize(width: max(1, w - 6), height: .greatestFiniteMagnitude),
                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                            attributes: [.font: font, .paragraphStyle: style])
                        h = max(h, ceil(rect.height) + 6)
                    }
                }
                lineHeight = max(lineHeight, h)
                if i == 3 && stacked { x = inset + available - w }
                frames[i] = NSRect(x: x, y: y, width: w, height: h)
                x += w + gap
            }
            for i in line { frames[i].origin.y += floor((lineHeight - frames[i].height) / 2) }
            y += lineHeight + (compactBand ? 0 : 3)
        }
        let requiredHeight = y + (compactBand ? 0 : 3)
        height = max(height, requiredHeight)
        for i in present { frames[i].origin.y += floor((height - requiredHeight) / 2) }
        if compactMetadata {
            let secondary = fonts[4]
            let h = max(StarRating.Style.inline.defaultSize, ceil(secondary.ascender - secondary.descender + secondary.leading) + 2)
            frames[4] = NSRect(x: frames[2].minX, y: height - h - 3, width: frames[2].width, height: h)
            frames[2].size.height = min(frames[2].height, height - h - 6)
            frames[2].origin.y = 3
        }
        if starWidth > 0 {
            let side = StarRating.Style.inline.defaultSize
            starFrame = NSRect(x: frames[4].minX, y: floor(frames[4].midY - side / 2), width: starWidth, height: side)
            frames[4].origin.x += starSlot
            frames[4].size.width = max(0, frames[4].width - starSlot)
        }
    }

    /// The section's common badge frame, including the FC prefix when any row needs it.
    func seasonFrame(in metadata: NSRect) -> NSRect {
        NSRect(x: metadata.minX + seasonPrefixWidth, y: floor(metadata.midY - seasonHeight / 2),
               width: seasonWidth, height: seasonHeight)
    }
}

/// Decorative native score treatments; the row owns the complete spoken metadata.
@MainActor
private final class AKRankingBadge: NSView {
    enum Kind {
        case accuracy(fullCombo: Bool, tint: ScoreAccuracyTint?)
        case season(Int, current: Bool, accessibility: Bool)
    }

    private let label = NSTextField(labelWithString: "")
    private var kind: Kind?

    /// - Returns: The one-line season text shown by the native badge.
    private static func seasonText(_ season: Int, accessibility: Bool) -> String {
        accessibility ? "Season \(season)" : "S\(season)"
    }

    /// - Returns: The badge width, including six points of padding on each side.
    static func width(for season: Int, font: NSFont, accessibility: Bool) -> CGFloat {
        let text = seasonText(season, accessibility: accessibility) as NSString
        return max(48, ceil(text.size(withAttributes: [.font: font]).width) + 12)
    }

    /// - Returns: The minimum or scaled height with room for the native text.
    static func height(font: NSFont, scale: CGFloat) -> CGFloat {
        max(24 * scale, ceil(font.ascender - font.descender + font.leading) + 6)
    }

    init() {
        super.init(frame: .zero)
        label.alignment = .center
        label.lineBreakMode = .byClipping
        label.maximumNumberOfLines = 1
        label.setAccessibilityElement(false)
        label.setAccessibilityChildren([])
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    func apply(_ kind: Kind, font: NSFont) {
        self.kind = kind
        switch kind {
        case .accuracy:
            label.isHidden = true
        case let .season(season, current, accessibility):
            label.isHidden = false
            label.stringValue = Self.seasonText(season, accessibility: accessibility)
            label.font = font
            label.textColor = current ? BrandTokens.surfaceSubtle.nsColor : BrandTokens.textSecondary.nsColor
        }
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        guard let font = label.font else { return }
        let height = ceil(font.ascender - font.descender + font.leading) + 2
        label.frame = NSRect(x: 6, y: floor((bounds.height - height) / 2), width: max(0, bounds.width - 12), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let kind else { return }
        let box = bounds.insetBy(dx: 1, dy: 1)
        switch kind {
        case let .accuracy(fullCombo, tint):
            if fullCombo {
                let path = NSBezierPath(cgPath: GoldSkewBadgeShape(skewed: true).inset(by: 1).path(in: bounds).cgPath)
                BrandTokens.goldStroke.nsColor.setStroke()
                path.lineWidth = 2
                path.stroke()
            } else if let tint {
                NSColor(srgbRed: CGFloat(tint.red) / 255, green: CGFloat(tint.green) / 255,
                        blue: CGFloat(tint.blue) / 255, alpha: 0.25).setFill()
                NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8).fill()
            }
        case let .season(_, current, _):
            let path = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
            (current ? BrandTokens.textSecondary.nsColor : BrandTokens.surfaceSubtle.nsColor).setFill()
            path.fill()
            (current ? BrandTokens.surfaceSubtle.nsColor : BrandTokens.borderSubtle.nsColor).setStroke()
            path.lineWidth = 2
            path.stroke()
        }
    }
}

/// An AppKit ranking cell. Its entire content is one accessible button or static row.
@MainActor
private final class AKRankingCell: AKRowView {
    override var isFlipped: Bool { true }
    private let labels = (0..<5).map { _ in NSTextField(wrappingLabelWithString: "") }
    private let accuracyBadge = AKRankingBadge()
    private let seasonBadge = AKRankingBadge()
    private var rating: AKStarRating?
    private var members: AKBandMemberLines?
    private var memberScale: CGFloat?
    private(set) var model: AKRankingRow?
    var entranceID: String?
    var entranceRow: Int?
    var entranceTask: Task<Void, Never>?
    var heldEntrance = false
    var groupSegment: FestivalGroupSegment? { didSet { needsDisplay = true } }
    var standaloneCard = false { didSet { needsDisplay = true } }
    var surfaceSettings: () -> (systemTransparency: Bool, systemContrast: Bool, lessTransparency: Bool, moreContrast: Bool) = { AKLayout.cardSurface }
    private var accessibilityReady = true
    var menuProvider: (() -> NSMenu?)?
    var onMenu: ((NSEvent?) -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        wantsLayer = true
        for label in labels {
            label.textColor = .labelColor
            label.lineBreakMode = .byCharWrapping
            label.maximumNumberOfLines = 0
            label.setAccessibilityElement(false)
            label.cell?.setAccessibilityElement(false)
            label.setAccessibilityChildren([])
            addSubview(label)
        }
        for decoration in [accuracyBadge, seasonBadge] {
            decoration.setAccessibilityElement(false)
            decoration.setAccessibilityChildren([])
            addSubview(decoration, positioned: .below, relativeTo: labels[0])
        }
        labels[3].alignment = .right
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    isolated deinit { entranceTask?.cancel() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        superview is NSButton ? nil : super.hitTest(point)
    }

    override func accessibilityFrame() -> NSRect {
        guard let window else { return super.accessibilityFrame() }
        var frame = convert(bounds, to: nil)
        if let scroll = enclosingScrollView {
            let clip = scroll.contentView.convert(scroll.contentView.bounds, to: nil)
            let minX = max(frame.minX, clip.minX)
            let maxX = min(frame.maxX, clip.maxX)
            if minX < maxX { frame = NSRect(x: minX, y: frame.minY, width: maxX - minX, height: frame.height) }
        }
        return window.convertToScreen(frame)
    }

    func apply(_ row: AKRankingRow, columns: AKRankingColumns) {
        if model?.id != row.id {
            layer?.removeAnimation(forKey: AKReflow.key)
            setAccessibilitySelected(false)
            isCurrent = false
            hovered = false
            pressed = false
        }
        let rebindMembers = model?.members != row.members || model?.identifier != row.identifier
            || model?.selected != row.selected || memberScale != columns.textScale
        model = row
        let ordinaryColor: NSColor = row.selected && (groupSegment != nil || standaloneCard) ? .white : .labelColor
        for (i, text) in row.fields(showSeason: columns.showsSeason).enumerated() {
            let label = labels[i]
            label.font = i == 1 && row.selected ? columns.emphasized : columns.fonts[i]
            label.textColor = ordinaryColor
            label.stringValue = text
            label.isHidden = text.isEmpty
            label.frame = columns.frames[i]
            if i == 1 {
                let wraps = columns.stacked
                label.maximumNumberOfLines = wraps ? 0 : 1
                label.lineBreakMode = wraps ? .byCharWrapping : .byTruncatingTail
                if !row.members.isEmpty, !columns.singleLineBand { label.isHidden = true }
            } else if i == 4 {
                let pill = columns.seasonWidth > 0 && row.seasonLabel != nil
                label.maximumNumberOfLines = pill ? 1 : 0
                label.lineBreakMode = pill ? .byClipping : .byCharWrapping
            }
        }
        applyBadges(row, columns: columns, color: ordinaryColor)
        if columns.singleLineBand {
            members?.removeFromSuperview()
            members = nil
        } else if rebindMembers, members?.rebind(row.members, identifier: row.identifier,
                                                  font: row.selected ? columns.emphasized : columns.fonts[1],
                                                  color: ordinaryColor) != true {
            members?.removeFromSuperview()
            members = nil
            memberScale = columns.textScale
            if !row.members.isEmpty {
                let roster = AKBandMemberLines(row.members, scale: columns.textScale, showsScores: true,
                                               identifier: row.identifier, emphasized: row.selected, color: ordinaryColor)
                roster.translatesAutoresizingMaskIntoConstraints = true
                addSubview(roster)
                members = roster
            }
        }
        members?.frame = columns.frames[1]
        isCurrent = false
        if let button = superview as? NSButton {
            if columns.singleLineBand {
                button.setAccessibilityValue(row.footerAccessibilityLabel())
            }
            setAccessibilityIdentifier(nil)
            setAccessibilityLabel(nil)
            setAccessibilityRole(.unknown)
            setAccessibilitySelected(false)
            setAccessibilityEnabled(false)
            setAccessibilityElement(false)
            return
        }
        setAccessibilityIdentifier(row.identifier)
        setAccessibilityLabel(row.accessibilityLabel)
        setAccessibilityRole(row.action == nil ? .staticText : .button)
        setAccessibilityEnabled(true)
        if accessibilityReady { exposeAccessibility() } else { waitForAccessibility() }
    }

    private func applyBadges(_ row: AKRankingRow, columns: AKRankingColumns, color: NSColor) {
        let footer = superview is NSButton && columns.singleLineBand
        let identifier = footer ? nil : row.identifier
        let stars = row.visibleStars(wide: columns.showsStars)
        if rating?.stars != stars {
            rating?.removeFromSuperview()
            rating = AKStarRating(stars: stars, identifier: identifier.map { "\($0).stars" } ?? "")
            if let rating { addSubview(rating) }
        }
        if let rating {
            rating.setAccessibilityIdentifier(identifier.map { "\($0).stars" })
            var frame = columns.starFrame
            frame.size.width = AKStarRating.width(for: rating.stars)
            rating.frame = frame
        }
        let field = labels[2]
        let tint = row.accuracy.flatMap { try? ScoreFormatting.accuracyTint($0) }
        let hasAccuracy = (row.scoreMetadata || row.history) && (tint != nil || row.fullCombo == true)
        accuracyBadge.setAccessibilityIdentifier(identifier.map { "\($0).accuracy" })
        accuracyBadge.isHidden = !hasAccuracy
        if hasAccuracy {
            accuracyBadge.apply(.accuracy(fullCombo: row.fullCombo == true, tint: tint), font: field.font ?? columns.fonts[2])
            accuracyBadge.frame = field.frame.insetBy(dx: 0, dy: -1)
            if row.fullCombo == true {
                field.font = NSFontManager.shared.convert(field.font ?? columns.fonts[2], toHaveTrait: [.boldFontMask, .italicFontMask])
                field.textColor = BrandTokens.gold.nsColor
            }
        }
        let metadata = labels[4]
        let season = columns.showsSeason ? row.season.flatMap({ $0 > 0 ? $0 : nil }) : nil
        seasonBadge.setAccessibilityIdentifier(identifier.map { "\($0).season" })
        seasonBadge.isHidden = season == nil
        if let season {
            let label = ScoreSeasonPill.spokenLabel(season: season, current: season == row.currentSeason)
            let text = metadata.stringValue
            if let range = text.range(of: label) {
                let font = metadata.font ?? columns.fonts[4]
                let value = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
                value.addAttribute(.foregroundColor, value: NSColor.clear, range: NSRange(range, in: text))
                metadata.attributedStringValue = value
                seasonBadge.apply(.season(season, current: season == row.currentSeason, accessibility: columns.accessibilitySize), font: font)
                seasonBadge.frame = columns.seasonFrame(in: metadata.frame)
            } else { seasonBadge.isHidden = true }
        }
    }

    /// Holds only a row whose scheduled opacity entrance has not started.
    func waitForAccessibility() {
        accessibilityReady = false
        setAccessibilityElement(false)
    }

    /// Releases a waiting row without hiding the view or its interactive action.
    func revealAccessibility() {
        accessibilityReady = true
        guard !(superview is NSButton) else { return }
        if heldEntrance {
            heldEntrance = false
            if let layer { AKNativeEntrance.apply(to: layer, delay: 0) }
        }
        exposeAccessibility()
    }

    private func exposeAccessibility() {
        guard let model else { return }
        setAccessibilityIdentifier(model.identifier)
        setAccessibilityLabel(model.accessibilityLabel)
        setAccessibilityRole(model.action == nil ? .staticText : .button)
        setAccessibilityEnabled(true)
        setAccessibilityElement(true)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let action = model?.action else { return false }
        action()
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard menuProvider?() != nil else { return false }
        onMenu?(nil)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let settings = surfaceSettings()
        let opaque = settings.systemTransparency || settings.lessTransparency || settings.moreContrast
        let surface = settings.systemContrast ? 0.94 : 0.88
        if standaloneCard {
            (opaque ? BrandTokens.cardBackground.nsColor : NSColor.controlBackgroundColor.withAlphaComponent(surface)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        }
        if let groupSegment {
            let radius = CGFloat(12)
            let corners = groupSegment.cornerRadii(radius)
            let path = CGMutablePath()
            path.move(to: NSPoint(x: corners.topLeading, y: 0))
            path.addLine(to: NSPoint(x: bounds.maxX - corners.topTrailing, y: 0))
            path.addQuadCurve(to: NSPoint(x: bounds.maxX, y: corners.topTrailing), control: NSPoint(x: bounds.maxX, y: 0))
            path.addLine(to: NSPoint(x: bounds.maxX, y: bounds.maxY - corners.bottomTrailing))
            path.addQuadCurve(to: NSPoint(x: bounds.maxX - corners.bottomTrailing, y: bounds.maxY),
                              control: NSPoint(x: bounds.maxX, y: bounds.maxY))
            path.addLine(to: NSPoint(x: corners.bottomLeading, y: bounds.maxY))
            path.addQuadCurve(to: NSPoint(x: 0, y: bounds.maxY - corners.bottomLeading), control: NSPoint(x: 0, y: bounds.maxY))
            path.addLine(to: NSPoint(x: 0, y: corners.topLeading))
            path.addQuadCurve(to: NSPoint(x: corners.topLeading, y: 0), control: .zero)
            path.closeSubpath()
            let card = NSBezierPath(cgPath: path)
            NSGraphicsContext.saveGraphicsState()
            card.addClip()
            (opaque ? BrandTokens.cardBackground.nsColor : NSColor.controlBackgroundColor.withAlphaComponent(surface)).setFill()
            card.fill()
            if model?.selected == true {
                RankingRowSurface.playerFill.nsColor.setFill()
                NSBezierPath(rect: bounds).fill()
            }
            if !groupSegment.isFirst {
                NSColor.separatorColor.setStroke()
                let separator = NSBezierPath()
                separator.move(to: NSPoint(x: 12, y: 0.5))
                separator.line(to: NSPoint(x: bounds.maxX, y: 0.5))
                separator.lineWidth = FestivalLeadingHairline.height
                separator.stroke()
            }
            NSGraphicsContext.restoreGraphicsState()
            super.draw(dirtyRect)
            return
        }
        if model?.selected == true {
            if standaloneCard {
                RankingRowSurface.playerFill.nsColor.setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
            } else {
                if opaque, !(superview is NSButton) {
                    BrandTokens.cardBackground.nsColor.setFill()
                    NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 1), xRadius: 6, yRadius: 6).fill()
                }
                NSColor.systemPurple.withAlphaComponent(settings.systemContrast ? 0.48 : 0.38).setFill()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 1), xRadius: 6, yRadius: 6).fill()
            }
        }
        super.draw(dirtyRect)
    }
}
#endif
