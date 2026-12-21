#if os(macOS)
import AppKit
import FestivalCore
import QuartzCore

// MARK: - Sheet rows

/// A stable native row, with a single meaningful action and an optional separate heading.
@MainActor
enum AKSheetsRow {
    case header(String, String)
    case song(Song, String)
    case player(PlayerSearchResult, String, label: String? = nil)
    case band(PlayerBandEntry, String)
    case failure(ServiceIssue, String, String)
    case notification(AppNotification, Bool, String)

    var id: String {
        switch self {
        case let .header(_, id), let .song(_, id), let .player(_, id, _), let .band(_, id),
             let .failure(_, _, id), let .notification(_, _, id): id
        }
    }

    var identity: String {
        switch self {
        case let .header(text, _): "header.\(text)"
        case let .song(song, _): "song.\(song.id)"
        case let .player(player, _, _): "player.\(player.accountId)"
        case let .band(band, _): "band.\(band.id)"
        case let .failure(_, _, id): id
        case let .notification(notification, _, _): notification.id
        }
    }

    var activatable: Bool {
        switch self {
        case .header, .failure: false
        default: true
        }

    }

    var spansColumns: Bool {
        switch self {
        case .header, .failure: true
        default: false
        }
    }

    var artwork: String? {
        switch self {
        case let .song(song, _): song.albumArt
        case let .notification(notification, _, _):
            switch notification.media {
            case let .song(art), let .songInstrumentGrid(art, _): art
            case .soloInstrument: nil
            }
        default: nil
        }
    }

    var title: String {
        switch self {
        case let .header(title, _): title
        case let .song(song, _): song.title
        case let .player(player, _, _): player.displayName
        case let .band(band, _): band.membersLabel
        case let .failure(issue, fallback, _): issue.title ?? fallback
        case let .notification(notification, _, _): notification.title
        }
    }

    var detail: String? {
        switch self {
        case let .song(song, _): return GlobalSearchResults.subtitle(for: song)
        case let .band(band, _): return AKProfileUI.bandCount(band)
        case let .failure(issue, _, _): return issue.message
        case let .notification(notification, _, _):
            let flags = notification.flagGroups.isEmpty ? notification.flags.map(\.label).joined(separator: ", ")
                : notification.flagGroups.map(\.accessibilityLabel).joined(separator: ". ")
            return [notification.message, flags].filter { !$0.isEmpty }.joined(separator: "\n")
        default: return nil
        }
    }

    var label: String {
        switch self {
        case let .notification(notification, unread, _):
            let flags = notification.flagGroups.isEmpty ? notification.flags.map(\.label).joined(separator: ", ")
                : notification.flagGroups.map(\.accessibilityLabel).joined(separator: ". ")
            let text = flags.isEmpty ? notification.accessibilityLabel : "\(notification.accessibilityLabel) \(flags)."
            return unread ? "Unread. \(text)" : text
        case let .player(_, _, label): return label ?? title
        default: return [title, detail].compactMap { $0 }.joined(separator: ". ")
        }
    }

    var symbol: String? {
        switch self {
        case .song: "music.note"
        case .player: "person.crop.circle"
        case .band: "person.3"
        case let .notification(notification, _, _):
            switch notification.media {
            case .song, .songInstrumentGrid: "music.note"
            case .soloInstrument: "bell"
            }
        default: nil
        }
    }
}

// MARK: - Table

/// View-based, stable-ID rows; only this table handles arrows, Return and Escape.
@MainActor
final class AKSheetsTable: NSView, NSTableViewDataSource, NSTableViewDelegate {
    let table = AKSheetsNativeTable()
    let scroll = NSScrollView()
    var activated: ((AKSheetsRow) -> Void)?
    var seen: (([String]) -> Void)?
    var allowsColumns = false
    var headingFont = NSFont.preferredFont(forTextStyle: .headline) {
        didSet {
            pinnedRows.forEach { $0.font = headingFont }
            table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<grid.count))
            for index in grid.indices {
                if let value = value(row: index, column: 0), case .header = value,
                   let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? AKSheetCell {
                    cell.configure(value, session: session, headingFont: headingFont)
                }
            }
            updatePinned()
        }
    }
    var surfaceSettings = { AKLayout.cardSurface } { didSet { needsLayout = true } }
    var pinsNotificationSections = false {
        didSet {
            if pinsNotificationSections {
                table.intercellSpacing.height = 0
            }
        }
    }
    weak var session: FestivalSession?
    private var pendingSeen: Task<Void, Never>?
    private var selection: String?
    private var selectedColumn = 0
    private var columns = 1
    let reflow = AKReflow()
    private var grid: [[AKSheetsRow?]] = []
    private let pinned = AKSheetPinnedHeadings()
    private var pinnedRows: [AKSheetPinnedHeading] = []
    private var headerIndices: [Int] = []
    private var updatingPinned = false
    private var pinnedHeight: NSLayoutConstraint!
    private let cellIdentifier = NSUserInterfaceItemIdentifier("fst.mac.sheet.cell")
    private(set) var rows: [AKSheetsRow] = [] {
        didSet {
            rebuildGrid()
            scheduleSeen()
        }
    }

    /// Moves from the search field to the first logical result, never a remembered column.
    /// - Returns: Whether the table accepted keyboard focus.
    func focusFirstResult() -> Bool {
        guard !isHidden, let first = rows.first(where: \.activatable),
              let position = position(of: first.identity),
              window?.makeFirstResponder(table) == true else { return false }
        select(row: position.row, column: position.column)
        table.scrollRowToVisible(position.row)
        return true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = table
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification, object: scroll.contentView
        )
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.rowSizeStyle = .custom
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.selectionHighlightStyle = .regular
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear
        table.refusesFirstResponder = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClick)
        table.activate = { [weak self] in self?.activateSelection() }
        table.escape = { [weak self] in self?.clearSelection() }
        table.move = { [weak self] horizontal, delta in self?.move(horizontal: horizontal, delta: delta) }
        table.click = { [weak self] row, column in self?.activate(row: row, column: column) }
        configureColumns()
        AKLayout.pin(scroll, in: self)
        pinned.translatesAutoresizingMaskIntoConstraints = false
        pinned.clipsToBounds = true
        addSubview(pinned)
        pinnedHeight = pinned.heightAnchor.constraint(equalToConstant: AKSheetCell.headerHeight())
        NSLayoutConstraint.activate([
            pinned.leadingAnchor.constraint(equalTo: leadingAnchor),
            pinned.trailingAnchor.constraint(equalTo: trailingAnchor),
            pinned.topAnchor.constraint(equalTo: topAnchor),
            pinnedHeight,
        ])
        setAccessibilityIdentifier("fst.sheet.results")
        setAccessibilityRole(.group)
        setAccessibilityElement(false)
        setAccessibilityChildren([scroll])
        setAccessibilityChildrenInNavigationOrder([scroll])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let defaults = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        defaults.removeObserver(self, name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
        workspace.removeObserver(self, name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        guard window != nil, pinsNotificationSections else { return }
        defaults.addObserver(self, selector: #selector(edgeSettingsChanged), name: UserDefaults.didChangeNotification,
                             object: UserDefaults.standard)
        workspace.addObserver(self, selector: #selector(edgeSettingsChanged),
                              name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        updatePinned()
    }

    @objc private nonisolated func edgeSettingsChanged() {
        Task { @MainActor [weak self] in self?.updatePinned() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateColumns()
    }

    override func layout() {
        super.layout()
        updateColumns()
        resizeBandRows()
        updatePinned()
    }

    func updateColumns() {
        let next = allowsColumns ? WideColumns.count(size: bounds.size) : 1
        if next != columns {
            let moving = !grid.isEmpty && window != nil
            let top = table.rows(in: table.visibleRect).location
            let anchor = value(row: top, column: 0)?.identity
            let offset = anchor == nil ? 0 : table.visibleRect.minY - table.rect(ofRow: top).minY
            let selectedWasVisible = table.selectedRow >= 0 && table.visibleRect.intersects(table.rect(ofRow: table.selectedRow))
            if moving { reflow.capture(visibleResults(), in: self) { _ in true } }
            columns = next
            configureColumns()
            rebuildGrid()
            if moving {
                scroll.layoutSubtreeIfNeeded()
                table.layoutSubtreeIfNeeded()
                if let anchor, let position = position(of: anchor) {
                    let clip = scroll.contentView
                    var target = clip.bounds
                    target.origin.y = table.rect(ofRow: position.row).minY + offset
                    clip.scroll(to: clip.constrainBoundsRect(target).origin)
                    scroll.reflectScrolledClipView(clip)
                }
                if selectedWasVisible, table.selectedRow >= 0 { table.scrollRowToVisible(table.selectedRow) }
                reflow.play(visibleResults(), in: self)
            }
        }
    }

    /// Native cells are reusable, so reflow follows the logical result rather than its table position.
    private func visibleResults() -> [AKReflow.Item] {
        var items: [AKReflow.Item] = []
        table.enumerateAvailableRowViews { row, index in
            for column in 0..<self.columns {
                guard let result = self.value(row: index, column: column), result.activatable,
                      let cell = row.view(atColumn: column) as? AKSheetCell else { continue }
                items.append(AKReflow.Item(cell, id: result.identity))
            }
        }
        return items
    }

    /// Replaces the data, preserving an existing selected entity and scroll position.
    /// - Parameter values: The new projected rows.
    func setRows(_ values: [AKSheetsRow]) {
        reflow.settle()
        rows = values
    }

    func numberOfRows(in tableView: NSTableView) -> Int { grid.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard grid.indices.contains(row), let tableColumn else { return nil }
        let column = tableView.tableColumns.firstIndex(of: tableColumn) ?? 0
        guard grid[row].indices.contains(column), let value = grid[row][column] else { return nil }
        if columns == 2, value.spansColumns { return nil }
        let cell = tableView.makeView(withIdentifier: cellIdentifier, owner: self) as? AKSheetCell
            ?? AKSheetCell(identifier: cellIdentifier)
        cell.configure(value, session: session, notification: pinsNotificationSections, headingFont: headingFont)
        if pinsNotificationSections, case .header = value {
            let pinned = pinnedRows.contains { $0.headingID == value.id && !$0.isHidden }
            cell.headingAccessible(!pinned && NSLocationInRange(row, table.rows(in: table.visibleRect)), row: value)
        }
        cell.updateSelection(table.selectedRow == row && selectedColumn == column, paired: columns == 2)
        updateCell(cell, at: row)
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard columns == 2, grid.indices.contains(row), let value = grid[row].first, value?.spansColumns == true else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("fst.mac.sheet.span")
        let span = tableView.makeView(withIdentifier: identifier, owner: self) as? AKSheetSpanRow
            ?? AKSheetSpanRow(identifier: identifier)
        span.configure(value, session: session)
        return span
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard grid.indices.contains(row) else { return 28 }
        if columns == 2, let first = grid[row].first, first?.spansColumns == true, let value = first {
            return AKSheetCell.height(value, width: max(100, tableView.bounds.width - 28), headingFont: headingFont)
        }
        let width = max(100, (tableView.bounds.width - (columns == 2 ? WideColumns.spacing : 0)) / CGFloat(columns) - 28)
        return grid[row].compactMap { value -> CGFloat? in
            guard let value else { return nil }
            if case .band = value { return AKSheetCell.height(value, width: bandCellWidth) }
            return AKSheetCell.height(value, width: width, headingFont: headingFont)
        }.max() ?? 28
    }

    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        if let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? AKSheetCell {
            updateCell(cell, at: row)
            if pinsNotificationSections, let value = value(row: row, column: 0), case .header = value {
                updatePinned()
            }
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateSelection()
    }

    private func updateSelection() {
        selection = value(row: table.selectedRow, column: selectedColumn)?.identity
        if selection == nil { selectedColumn = 0 }
        table.enumerateAvailableRowViews { view, row in
            for column in 0..<self.columns {
                let cell = view.view(atColumn: column) as? AKSheetCell
                cell?.updateSelection(self.table.selectedRow == row && self.selectedColumn == column,
                                      paired: self.columns == 2)
            }
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        grid.indices.contains(row) && grid[row].contains { $0?.activatable == true }
    }

    @objc private func doubleClick() { activateSelection() }

    private func configureColumns() {
        table.tableColumns.forEach { table.removeTableColumn($0) }
        table.intercellSpacing.width = columns == 2 ? WideColumns.spacing : 0
        for index in 0..<columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("sheet-row-\(index)"))
            column.resizingMask = .autoresizingMask
            column.width = columns == 2 ? max(1, (bounds.width - WideColumns.spacing) / 2) : max(1, bounds.width)
            table.addTableColumn(column)
        }
        table.selectionHighlightStyle = columns == 2 ? .none : .regular
    }

    private var lastBandWidth: CGFloat = 0

    /// AppKit can request heights while the old table columns are being removed.
    private var bandCellWidth: CGFloat {
        let width = scroll.contentView.bounds.width
        return max(1, (width > 0 ? width : bounds.width) / CGFloat(columns) - table.intercellSpacing.width)
    }

    /// Re-measure bands when a column narrows without crossing the two-column breakpoint.
    private func resizeBandRows() {
        let cellWidth = bandCellWidth
        guard cellWidth != lastBandWidth else { return }
        lastBandWidth = cellWidth
        let bands = grid.indices.filter { row in
            grid[row].contains { if case .band? = $0 { return true }; return false }
        }
        guard !bands.isEmpty else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            for column in table.tableColumns where abs(column.width - cellWidth) > 0.5 {
                column.width = cellWidth
            }
            table.noteHeightOfRows(withIndexesChanged: IndexSet(bands))
        }
    }

    private func rebuildGrid() {
        let previous = selection
        if columns == 1 {
            grid = rows.map { [$0] }
        } else {
            grid = []
            var pair: [AKSheetsRow?] = []
            for row in rows {
                if row.spansColumns {
                    if !pair.isEmpty { grid.append(pair + [nil]); pair = [] }
                    grid.append([row, nil])
                } else {
                    pair.append(row)
                    if pair.count == 2 { grid.append(pair); pair = [] }
                }
            }
            if !pair.isEmpty { grid.append(pair + [nil]) }
        }
        lastBandWidth = 0
        table.reloadData()
        resizeBandRows()
        if pinsNotificationSections {
            headerIndices = grid.indices.filter { index in
                if case .header? = value(row: index, column: 0) { return true }
                return false
            }
            let headings = headerIndices.compactMap { value(row: $0, column: 0) }
            if pinnedRows.map(\.headingID) != headings.map(\.id) {
                pinnedRows.forEach { $0.removeFromSuperview() }
                pinnedRows = headings.map { row in
                    let view = AKSheetPinnedHeading(row: row, font: headingFont)
                    pinned.addSubview(view)
                    return view
                }
            }
            updatePinned()
        }
        if let previous, let found = position(of: previous) {
            select(row: found.row, column: found.column)
        } else {
            table.deselectAll(nil)
            selection = nil
            selectedColumn = 0
        }
    }

    private func position(of identity: String) -> (row: Int, column: Int)? {
        for (row, values) in grid.enumerated() {
            if let column = values.firstIndex(where: { $0?.identity == identity }) { return (row, column) }
        }
        return nil
    }

    private func value(row: Int, column: Int) -> AKSheetsRow? {
        guard grid.indices.contains(row), grid[row].indices.contains(column) else { return nil }
        return grid[row][column]
    }

    private func select(row: Int, column: Int) {
        selectedColumn = column
        if table.selectedRow == row {
            // AppKit doesn't send a row-selection notification when only the column changes.
            updateSelection()
        } else {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    private func activate(row: Int, column: Int) {
        guard let value = value(row: row, column: column), value.activatable else { return }
        select(row: row, column: column)
        activated?(value)
    }

    private func activateSelection() {
        activate(row: table.selectedRow, column: selectedColumn)
    }

    private func clearSelection() {
        if table.selectedRow >= 0 { table.deselectAll(nil); selection = nil }
        else { nextResponder?.cancelOperation(nil) }
    }

    private func move(horizontal: Bool, delta: Int) {
        if columns == 1, horizontal { return }
        if columns == 2, horizontal {
            guard value(row: table.selectedRow, column: selectedColumn) != nil else { return }
            let column = selectedColumn + delta
            guard value(row: table.selectedRow, column: column)?.activatable == true else { return }
            select(row: table.selectedRow, column: column)
            return
        }
        let current = table.selectedRow >= 0 ? value(row: table.selectedRow, column: selectedColumn) : nil
        let index = current.flatMap { value in rows.firstIndex { $0.identity == value.identity } } ?? (delta > 0 ? -1 : rows.count)
        var next = index + delta
        while rows.indices.contains(next) {
            if rows[next].activatable, let position = position(of: rows[next].identity) {
                select(row: position.row, column: position.column)
                table.scrollRowToVisible(position.row)
                return
            }
            next += delta
        }
    }

    @objc private func boundsChanged() {
        updatePinned()
        scheduleSeen()
    }

    private func hardEdge() -> Bool {
        let settings = surfaceSettings()
        return ScrollEdgeHardEdge.resolve(
            reduceTransparency: settings.systemTransparency || settings.lessTransparency,
            increaseContrast: settings.systemContrast || settings.moreContrast
        )
    }

    private func headers() -> [(index: Int, top: CGFloat)] {
        let top = scroll.contentView.bounds.minY
        return headerIndices.map { index in
            (index, table.convert(table.rect(ofRow: index), to: scroll.contentView).minY - top)
        }
    }

    private func updatePinned() {
        guard pinsNotificationSections, !grid.isEmpty, !updatingPinned else { return }
        updatingPinned = true
        defer { updatingPinned = false }
        let height = AKSheetCell.headerHeight(font: headingFont)
        let hard = hardEdge()
        let headers = headers()
        let current = headers.last { $0.top <= 0 }
        var edge: CGFloat? = current == nil ? nil : height
        var outgoing: Int?
        if let current, let next = headers.first(where: { $0.index > current.index }),
           next.top < height {
            outgoing = current.index
            edge = max(0, next.top)
        }
        pinnedHeight.constant = height
        for (index, view) in pinnedRows.enumerated() {
            guard headers.indices.contains(index) else { continue }
            let header = headers[index]
            let active = header.top <= 0
            let currentHeading = current?.index == header.index
            view.isHidden = !active || (!currentHeading && (outgoing != header.index || edge == 0))
            view.hard = hard
            view.frame = NSRect(x: 0, y: outgoing == header.index ? (edge ?? 0) - height : 0, width: bounds.width, height: height)
            view.setAccessibilityIdentifier(view.isHidden ? "" : view.headingID)
            view.setAccessibilityElement(active && !view.isHidden)
        }
        let visible = table.rows(in: scroll.contentView.bounds)
        let offset = scroll.contentView.bounds.minY
        let depth = PinnedHeaderEdgeFade.depth(scrollOffset: offset, fade: PinnedHeaderEdgeFade.height(hardEdge: hard))
        var accessible: [NSView] = []
        // Only headings can be exposed outside the viewport. Don't walk the full feed per scroll.
        let visibleRows = visible.location == NSNotFound ? 0..<0 : visible.location..<NSMaxRange(visible)
        for row in headerIndices.filter({ $0 < visibleRows.lowerBound }) + visibleRows {
            guard let value = value(row: row, column: 0) else { continue }
            if case .header = value {
                let native = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? AKSheetCell
                if let overlay = pinnedRows.first(where: { $0.headingID == value.id }), !overlay.isHidden,
                   overlay.isAccessibilityElement() {
                    native?.headingAccessible(false, row: value)
                    accessible.append(overlay)
                } else if NSLocationInRange(row, visible),
                          let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AKSheetCell,
                          table.convert(table.rect(ofRow: row), to: scroll.contentView).maxY
                            > scroll.contentView.bounds.minY {
                    cell.headingAccessible(true, row: value)
                    accessible.append(cell)
                } else {
                    native?.headingAccessible(false, row: value)
                }
                continue
            }
            if NSLocationInRange(row, visible),
               let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AKSheetCell {
                if let edge {
                    applyEdge(to: cell, row: row, top: offset, edge: edge, depth: depth, hard: hard)
                } else {
                    cell.edge(cut: nil, hard: false, hidden: false)
                }
                if !cell.isHidden { accessible.append(cell) }
            }
        }
        table.setAccessibilityChildren(accessible)
        table.setAccessibilityChildrenInNavigationOrder(accessible)
    }

    private func updateCell(_ cell: AKSheetCell, at row: Int) {
        guard pinsNotificationSections, let value = value(row: row, column: 0),
              case .notification = value else { return }
        let top = scroll.contentView.bounds.minY
        let headers = headers()
        guard let current = headers.last(where: { $0.top <= 0 }) else {
            cell.edge(cut: nil, hard: false, hidden: false)
            return
        }
        let next = headers.first { $0.index > current.index }
        let height = AKSheetCell.headerHeight(font: headingFont)
        let edge = next.flatMap { $0.top < height ? max(0, $0.top) : nil } ?? height
        let hard = hardEdge()
        let depth = PinnedHeaderEdgeFade.depth(scrollOffset: top, fade: PinnedHeaderEdgeFade.height(hardEdge: hard))
        applyEdge(to: cell, row: row, top: top, edge: edge, depth: depth, hard: hard)
    }

    /// Apply one viewport's shared fade geometry to a newly realized or scrolled row.
    private func applyEdge(to cell: AKSheetCell, row: Int, top: CGFloat, edge: CGFloat, depth: CGFloat, hard: Bool) {
        let rect = table.convert(table.rect(ofRow: row), to: scroll.contentView)
        let rectTop = rect.minY - top
        let hidden = PinnedHeaderEdgeFade.hiddenInCut(
            rowTop: rectTop, rowHeight: rect.height, edge: edge, visibleTop: 0
        )
        cell.edge(cut: PinnedHeaderEdgeFade.cut(rowTop: rectTop, edge: edge, depth: depth), hard: hard,
                  hidden: hidden, fade: depth)
    }

    private func scheduleSeen() {
        guard seen != nil else { return }
        pendingSeen?.cancel()
        pendingSeen = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self else { return }
            self.reportSeen()
        }
    }

    private func reportSeen() {
        let viewport = scroll.contentView.bounds
        let visible = grid.enumerated().flatMap { index, pair -> [(id: String, frame: CGRect)] in
            pair.compactMap { row in
                guard let row else { return nil }
                guard case let .notification(notification, _, _) = row else { return nil }
                return (notification.id, table.rect(ofRow: index))
            }
        }
        let ids = Array(NotificationSeenVisibility.observed(
            rows: visible, viewport: viewport, candidates: Set(visible.map(\.id))
        )).sorted()
        if !ids.isEmpty { seen?(ids) }
    }
}

// MARK: - Keyboard and reusable cell

/// A table with explicit Return activation; arrow selection never navigates.
@MainActor
final class AKSheetsNativeTable: NSTableView {
    var activate: (() -> Void)?
    var escape: (() -> Void)?
    var move: ((Bool, Int) -> Void)?
    var click: ((Int, Int) -> Void)?

    /// Search row proxies omit spanning headings and individual actions in paired rows.
    /// - Returns: Visible results in keyboard order, or the notification owner's pinned order.
    override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? {
        guard let owner = dataSource as? AKSheetsTable, !owner.pinsNotificationSections else {
            return super.accessibilityChildrenInNavigationOrder()
        }
        let visible = rows(in: visibleRect)
        guard visible.location != NSNotFound else { return [] }
        var children: [NSView] = []
        for row in visible.location..<NSMaxRange(visible) {
            if let span = rowView(atRow: row, makeIfNecessary: true) as? AKSheetSpanRow {
                children.append(span.cell)
            } else {
                for column in 0..<numberOfColumns {
                    if let cell = view(atColumn: column, row: row, makeIfNecessary: true) as? AKSheetCell,
                       !cell.isHiddenOrHasHiddenAncestor {
                        children.append(cell)
                    }
                }
            }
        }
        return children
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { activate?(); return }
        if event.keyCode == 53 { escape?(); return }
        if event.keyCode == 125 || event.keyCode == 126 { move?(false, event.keyCode == 125 ? 1 : -1); return }
        if event.keyCode == 123 || event.keyCode == 124 { move?(true, event.keyCode == 124 ? 1 : -1); return }
        super.keyDown(with: event)
    }
}

/// The native heading copy only exists while the in-list heading is pinned; the table owns its AX order.
@MainActor
private final class AKSheetPinnedHeadings: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The heading has no duplicate text view; the table exposes it once in the native reading order.
@MainActor
private final class AKSheetPinnedHeading: NSView {
    let headingID: String
    private let title: String
    var font: NSFont { didSet { needsDisplay = true } }
    var hard = false { didSet { needsDisplay = true } }

    init(row: AKSheetsRow, font: NSFont) {
        title = row.title
        headingID = row.id
        self.font = font
        super.init(frame: .zero)
        setAccessibilityIdentifier(headingID)
        setAccessibilityLabel(title)
        setAccessibilityRole(.staticText)
        setAccessibilityRoleDescription("heading")
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        if hard { NSColor.windowBackgroundColor.setFill(); dirtyRect.fill() }
        let text = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        let size = text.size()
        text.draw(at: NSPoint(x: 48, y: (bounds.height - size.height) / 2))
    }
}

/// The heading or failure owns the whole native row rather than one of its columns.
@MainActor
private final class AKSheetSpanRow: NSTableRowView {
    let cell = AKSheetCell(frame: .zero)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
        AKLayout.pin(cell, in: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    convenience init(identifier: NSUserInterfaceItemIdentifier) {
        self.init(frame: .zero)
        self.identifier = identifier
    }

    func configure(_ row: AKSheetsRow?, session: FestivalSession?) {
        if let row { cell.configure(row, session: session) }
    }
}

/// One native row exposing its complete text and action as one accessibility element.
@MainActor
final class AKSheetCell: AKRowView {
    private let title = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private lazy var titleTop = title.topAnchor.constraint(equalTo: topAnchor, constant: 8)
    private lazy var titleCenter = title.centerYAnchor.constraint(equalTo: centerYAnchor)
    private lazy var detailBottom = detail.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8)
    private let icon = AKArtworkIconView()
    private let dot = NSView()
    private var heading = false
    private var activatable = false
    private var action: (() -> Void)?
    private var bandEntry: PlayerBandEntry?
    private var bandContent: NSView?
    private var notification = false
    private var mask: CAGradientLayer?
    private var cut: CGFloat?
    private var hard = false
    private var fade: CGFloat = 0
    /// The native table draws single-column selection; paired results highlight just one cell.
    func updateSelection(_ selected: Bool, paired: Bool) {
        setAccessibilitySelected(selected)
        if isCurrent != (paired && selected) { isCurrent = paired && selected }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title.translatesAutoresizingMaskIntoConstraints = false
        detail.translatesAutoresizingMaskIntoConstraints = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemYellow.cgColor
        dot.layer?.cornerRadius = 4
        for child in [title, detail, icon, dot] { addSubview(child) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
            icon.heightAnchor.constraint(equalToConstant: 22),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -30),
            titleCenter,
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3),
            dot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
        ])
        title.maximumNumberOfLines = 0
        detail.maximumNumberOfLines = 0
        detail.textColor = .secondaryLabelColor
        setAccessibilityElement(true)
        for child in [title, detail, icon, dot] { child.setAccessibilityElement(false) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    convenience init(identifier: NSUserInterfaceItemIdentifier) {
        self.init(frame: .zero)
        self.identifier = identifier
    }

    func configure(_ row: AKSheetsRow, session: FestivalSession?, notification: Bool = false,
                   headingFont: NSFont = .preferredFont(forTextStyle: .headline)) {
        self.notification = notification
        isHidden = false
        cut = nil
        hard = false
        fade = 0
        layer?.mask = nil
        if notification, case .notification = row { wantsLayer = true }
        if case .header = row { heading = true } else { heading = false }
        activatable = row.activatable
        if case let .band(entry, _) = row {
            title.stringValue = ""
            detail.stringValue = ""
            title.isHidden = true
            detail.isHidden = true
            icon.reset()
            icon.isHidden = true
            if bandEntry != entry {
                bandContent?.removeFromSuperview()
                let content = AKProfileUI.bandContents(entry, scale: 1)
                content.translatesAutoresizingMaskIntoConstraints = false
                addSubview(content)
                NSLayoutConstraint.activate([
                    content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
                    content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
                    content.topAnchor.constraint(equalTo: topAnchor, constant: 8),
                    content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
                ])
                bandContent = content
                bandEntry = entry
            }
            setAccessibilityChildren([])
            setAccessibilityChildrenInNavigationOrder([])
        } else {
            clearBand()
            title.stringValue = row.title
            title.isHidden = false
            detail.stringValue = row.detail ?? ""
            detail.isHidden = row.detail == nil
            icon.isHidden = row.symbol == nil && row.artwork == nil
            icon.bind(row.artwork, symbol: row.symbol, session: session, pixels: 66, size: NSSize(width: 22, height: 22))
            setAccessibilityChildren(nil)
            setAccessibilityChildrenInNavigationOrder(nil)
        }
        title.font = heading ? headingFont : .preferredFont(forTextStyle: .body)
        detail.font = .preferredFont(forTextStyle: .subheadline)
        // A hidden text field still has an intrinsic height. Don't reserve a second
        // line in a heading or a player-only row when reusing a two-line cell.
        titleTop.isActive = !detail.isHidden
        detailBottom.isActive = !detail.isHidden
        titleCenter.isActive = detail.isHidden
        if case let .notification(notification, _, _) = row {
            let attributed = NSMutableAttributedString()
            let font = NSFont.preferredFont(forTextStyle: .subheadline)
            for part in notification.messageParts {
                let style = part.emphasis ? NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) : font
                attributed.append(NSAttributedString(string: part.text, attributes: [.font: style]))
            }
            let flags = notification.flagGroups.isEmpty ? notification.flags.map(\.label).joined(separator: ", ")
                : notification.flagGroups.map(\.accessibilityLabel).joined(separator: ". ")
            if !flags.isEmpty { attributed.append(NSAttributedString(string: "\n\(flags)", attributes: [.font: font])) }
            detail.attributedStringValue = attributed
        }
        if case let .notification(_, unread, _) = row { dot.isHidden = !unread } else { dot.isHidden = true }
        setAccessibilityIdentifier(row.id)
        setAccessibilityLabel(row.label)
        setAccessibilityRole(heading ? .staticText : row.activatable ? .button : .staticText)
        setAccessibilityEnabled(row.activatable)
        setAccessibilityElement(true)
        setAccessibilityRoleDescription(heading ? "heading" : nil)
        if case let .notification(_, unread, _) = row {
            setAccessibilityValue(unread ? "Unread" : "Read")
        } else { setAccessibilityValue(nil) }
        needsLayout = true
    }

    /// Discard mounted roster content before a different result owns the reusable cell.
    private func clearBand() {
        bandContent?.removeFromSuperview()
        bandContent = nil
        bandEntry = nil
    }

    func headingAccessible(_ enabled: Bool, row: AKSheetsRow) {
        setAccessibilityIdentifier(enabled ? row.id : "")
        setAccessibilityRole(enabled ? .staticText : .unknown)
        setAccessibilityRoleDescription(enabled ? "heading" : nil)
        setAccessibilityElement(enabled)
    }

    /// - Parameters:
    ///   - cut: Distance below the row's top to the live heading edge, if masked.
    ///   - hard: Whether accessibility settings request an unsoftened edge.
    ///   - hidden: Whether the row is wholly in the heading's cut.
    ///   - fade: The visible ramp depth for this scroll position.
    func edge(cut: CGFloat?, hard: Bool, hidden: Bool, fade: CGFloat = 0) {
        self.cut = cut
        self.hard = hard
        self.fade = fade
        isHidden = hidden
        updateMask()
    }

    private func updateMask() {
        guard let layer, wantsLayer else { return }
        guard let cut, bounds.height > 0, cut < bounds.height,
              cut > 0 || (!hard && cut + fade > 0) else { layer.mask = nil; return }
        let mask = mask ?? CAGradientLayer()
        self.mask = mask
        mask.frame = bounds
        mask.startPoint = CGPoint(x: 0.5, y: 1)
        mask.endPoint = CGPoint(x: 0.5, y: 0)
        mask.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
        let edge = max(0, min(1, cut / bounds.height))
        let end = hard || fade <= 0 ? edge : min(1, max(edge, (cut + fade) / bounds.height))
        mask.locations = [NSNumber(value: Double(edge)), NSNumber(value: Double(end))]
        layer.mask = mask
    }

    override func layout() {
        super.layout()
        updateMask()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if notification, !heading {
            NSColor.separatorColor.withAlphaComponent(0.45).setStroke()
            let line = NSBezierPath()
            let y = isFlipped ? bounds.maxY - 0.5 : 0.5
            line.move(to: NSPoint(x: 48, y: y))
            line.line(to: NSPoint(x: bounds.width - 14, y: y))
            line.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard activatable, let table = ancestorTable() else { return }
        let row = table.row(for: self)
        let column = table.column(for: self)
        if row >= 0, column >= 0 { table.click?(row, column) }
    }

    override func accessibilityPerformPress() -> Bool {
        guard activatable, let table = ancestorTable() else { return false }
        let row = table.row(for: self)
        let column = table.column(for: self)
        if row >= 0, column >= 0 {
            table.click?(row, column)
            return true
        }

        return false
    }

    private func ancestorTable() -> AKSheetsNativeTable? {
        var parent = superview
        while parent != nil, !(parent is AKSheetsNativeTable) { parent = parent?.superview }
        return parent as? AKSheetsNativeTable
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        layer?.removeAnimation(forKey: AKReflow.key)
        icon.reset()
        clearBand()
        updateSelection(false, paired: false)
        isHidden = false
        layer?.mask = nil
        setAccessibilityRoleDescription(nil)
        setAccessibilityChildren(nil)
        setAccessibilityChildrenInNavigationOrder(nil)
    }

    static func headerHeight(font: NSFont = .preferredFont(forTextStyle: .headline)) -> CGFloat {
        return max(28, ceil(font.ascender - font.descender + font.leading + 12))
    }

    static func height(_ row: AKSheetsRow, width: CGFloat,
                       headingFont: NSFont = .preferredFont(forTextStyle: .headline)) -> CGFloat {
        if case .header = row { return headerHeight(font: headingFont) }
        if case let .band(entry, _) = row { return AKProfileUI.bandRowHeight(entry, width: width, scale: 1) }
        let title = measured(row.title, font: .preferredFont(forTextStyle: .body), width: width)
        let detail = row.detail.map { measured($0, font: .preferredFont(forTextStyle: .subheadline), width: width) } ?? 0
        return max(44, ceil(title + detail + (detail > 0 ? 19 : 16)))
    }

    private static func measured(_ text: String, font: NSFont, width: CGFloat) -> CGFloat {
        let frame = (text as NSString).boundingRect(
            with: NSSize(width: max(40, width - 50), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]
        )
        return ceil(frame.height)
    }
}
#endif
