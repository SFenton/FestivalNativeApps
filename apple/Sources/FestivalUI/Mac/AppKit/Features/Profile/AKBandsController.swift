#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Bands

/// Public band lookup landing; it navigates only, never calling a mutating band endpoint.
@MainActor
final class AKBandsController: AKProfilePage {
    private var observation: AKObservation?

    isolated deinit { observation?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Bands"
        scroll.setAccessibilityIdentifier("fst.bands.screen")
        observation = AKObservation(track: { [weak self] in _ = self?.context.session.selectedPlayer }, apply: { [weak self] in self?.render() })
        render()
    }

    private func render() {
        var items: [NSView] = []
        if let player = context.session.selectedPlayer {
            items.append(section("Your Bands", views: [
                AKProfileUI.button("View \(player.displayName)'s Bands", identifier: "fst.bands.your-bands") { [weak self] in
                    self?.context.navigator?.push(.playerBands(accountId: player.accountId, displayName: player.displayName, group: .all))
                },
            ]))
        }
        items.append(section("Band Rankings", subtitle: "Public rankings by band size.", views: BandType.allCases.map { type in
            AKProfileUI.button(type.label, identifier: "fst.bands.rankings.\(type.rawValue)") { [weak self] in
                self?.context.navigator?.push(.bandRankings(bandType: type.rawValue))
            }
        }))
        items.append(AKProfileUI.label("To find a band by a member's name, use Search.", style: .footnote, secondary: true))
        set(items)
    }
}

/// A view-based, reuse-driven native table for a player's bands and a pinned pager.
@MainActor
final class AKPlayerBandsController: AKPageController, NSTableViewDataSource, NSTableViewDelegate, AKListNavigable {
    private struct Key: Equatable { let group: PlayerBandGroup; let page: Int; let revision: Int }
    private let account: String
    private let name: String?
    private let textScale: CGFloat
    private var group: PlayerBandGroup
    private var page = 1
    private var rows: [PlayerBandEntry] = []
    private var total = 1
    private var task: Task<Void, Never>?
    private var key: Key?
    private var generation = 0
    private var suspended = false
    private var status: Status? = .loading
    private let picker = NSSegmentedControl()
    private let table = AKPlayerBandsTable()
    private let scroll = AKBoardScrollView()
    private let state = NSView()
    private let pager = AKRankingsPager()
    private let column = NSUserInterfaceItemIdentifier("fst.player-bands.row")

    init(context: AKContext, accountId: String, displayName: String?, group: PlayerBandGroup, textScale: CGFloat = 1) {
        account = accountId; name = displayName; self.group = group
        self.textScale = textScale
        super.init(context: context)
        title = displayName.map { "\($0)'s Bands" } ?? "Bands"
    }

    isolated deinit { task?.cancel() }

    override var primaryList: (any AKListNavigable)? { self }
    override var activeScrollView: NSScrollView? { scroll }
    override var copyText: String? { selectedIndex.flatMap { rows.indices.contains($0) ? rows[$0].membersLabel : nil } }
    var selectionCount: Int { rows.count }
    var selectedIndex: Int? {
        get { table.selectedRow >= 0 ? table.selectedRow : nil }
        set { if let newValue { table.selectRowIndexes(IndexSet(integer: newValue), byExtendingSelection: false) } else { table.deselectAll(nil) } }
    }

    override func loadView() {
        view = NSView()
        picker.segmentCount = PlayerBandGroup.allCases.count
        for (index, group) in PlayerBandGroup.allCases.enumerated() { picker.setLabel(group.label, forSegment: index) }
        picker.selectedSegment = PlayerBandGroup.allCases.firstIndex(of: group) ?? 0
        picker.target = self; picker.action = #selector(groupChanged(_:))
        AKLayout.label(picker, "fst.player-bands.group-picker", "Band Group", role: .radioGroup)
        picker.cell?.setAccessibilityLabel("Band Group")
        picker.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(picker)
        scroll.translatesAutoresizingMaskIntoConstraints = false; scroll.hasVerticalScroller = true; scroll.borderType = .noBorder
        scroll.documentView = table
        scroll.hasPinnedControls = { [weak pager] in pager?.isHidden == false }
        table.dataSource = self; table.delegate = self; table.headerView = nil; table.rowHeight = 48
        table.resized = { [weak self] in self?.resizeRows() }
        table.style = .plain; table.intercellSpacing = NSSize(width: 0, height: 4); table.target = self; table.doubleAction = #selector(activateRow(_:))
        table.setAccessibilityIdentifier("fst.player-bands.list"); table.setAccessibilityLabel("Bands")
        let tableColumn = NSTableColumn(identifier: column); tableColumn.resizingMask = .autoresizingMask; table.addTableColumn(tableColumn)
        scroll.setAccessibilityIdentifier("fst.player-bands.list")
        state.translatesAutoresizingMaskIntoConstraints = false
        for child in [scroll, state] { view.addSubview(child) }
        view.addSubview(pager)
        pager.onChange = { [weak self] destination in self?.go(destination) }
        NSLayoutConstraint.activate([
            picker.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            picker.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            scroll.topAnchor.constraint(equalTo: picker.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: pager.topAnchor, constant: -8),
            state.topAnchor.constraint(equalTo: scroll.topAnchor), state.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            state.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), state.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            pager.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
            pager.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])
    }

    override func viewDidLoad() { super.viewDidLoad(); refreshAction = { [weak self] in self?.load() }; load() }
    override func publicationDidChange() {
        if suspended { key = nil } else { load() }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        suspended = true
        task?.cancel()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        suspended = false
        let requested = Key(group: group, page: page, revision: context.session.publicationRevision)
        if key != requested || (status?.isLoading == true && (task == nil || task?.isCancelled == true))
            || status?.isFailed == true { load() }
    }

    private func load() {
        guard !suspended else { return }
        task?.cancel()
        generation += 1
        let current = generation
        let requested = Key(group: group, page: page, revision: context.session.publicationRevision); key = requested
        rows = []; table.reloadData(); total = 1; show(.loading); updatePager()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let payload = try await self.context.session.playerBands(accountId: self.account, group: requested.group, page: requested.page, pageSize: 25)
                guard !Task.isCancelled, self.key == requested, self.generation == current else { return }
                let corrected = min(max(1, requested.page), payload.list.pageCount(pageSize: 25))
                if corrected != requested.page { self.page = corrected; self.load(); return }
                self.rows = payload.list.entries; self.total = payload.list.pageCount(pageSize: 25)
                self.table.reloadData(); self.updatePager()
                if self.rows.isEmpty { self.show(.empty) } else { self.show(nil) }
            } catch is CancellationError { return }
            catch let error as URLError where error.code == .cancelled { return }
            catch { guard !Task.isCancelled, self.key == requested, self.generation == current else { return }; self.show(.failed(ServiceIssue(error))) }
        }
    }

    private enum Status {
        case loading, empty, failed(ServiceIssue)
        var isLoading: Bool { if case .loading = self { return true }; return false }
        var isFailed: Bool { if case .failed = self { return true }; return false }
    }
    private func show(_ status: Status?) {
        self.status = status
        state.subviews.forEach { $0.removeFromSuperview() }
        scroll.isHidden = status != nil; state.isHidden = status == nil
        guard let status else { return }
        let view: AKStateView
        switch status {
        case .loading: view = AKStateView(.loading("Loading bands")); view.setAccessibilityIdentifier("fst.player-bands.loading")
        case .empty: view = AKStateView(.empty("No Bands Yet", "No \(group.label.lowercased()) bands were found.")); view.setAccessibilityIdentifier("fst.player-bands.empty")
        case let .failed(issue): view = AKStateView(.failed(issue, "Bands unavailable")) { [weak self] in self?.load() }; view.setAccessibilityIdentifier("fst.player-bands.error")
        }
        view.setAccessibilityElement(false)
        AKLayout.pin(view, in: state)
    }

    private func updatePager() {
        pager.isHidden = rows.isEmpty || total == 1
        pager.show(RankingsPagerState(page: page, totalPages: total), prefix: "fst.player-bands")
    }

    private func resizeRows() {
        guard !rows.isEmpty else { return }
        table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
    }

    @objc private func groupChanged(_ sender: Any?) {
        let selected = PlayerBandGroup.allCases[picker.selectedSegment]
        guard group != selected else { return }
        group = selected; page = 1; load()
    }
    private func go(_ destination: Int) { guard destination != page else { return }; page = destination; load() }
    @objc private func activateRow(_ sender: Any?) { activateSelection() }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: column, owner: self) as? AKPlayerBandRow ?? AKPlayerBandRow()
        cell.identifier = column
        cell.subviews.forEach { $0.removeFromSuperview() }
        let entry = rows[row]
        let content = AKProfileUI.bandContents(entry, scale: textScale)
        content.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: cell.topAnchor, constant: 8),
            content.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -8),
        ])
        AKLayout.label(cell, "fst.player-bands.row.\(entry.id)", entry.membersLabel, role: .button)
        cell.setAccessibilityEnabled(true)
        cell.setAccessibilityValue(AKProfileUI.bandCount(entry))
        cell.setAccessibilityHelp("Opens band")
        cell.setAccessibilityChildren([])
        cell.setAccessibilityChildrenInNavigationOrder([])
        cell.open = { [weak self] in
            guard let self else { return }
            self.selectedIndex = row
            self.activateSelection()
        }
        return cell
    }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard rows.indices.contains(row) else { return 48 }
        return AKProfileUI.bandRowHeight(rows[row], width: tableView.bounds.width, scale: textScale)
    }
    func tableViewSelectionDidChange(_ notification: Notification) { table.enumerateAvailableRowViews { row, index in (row.view(atColumn: 0) as? AKRowView)?.isCurrent = index == self.table.selectedRow } }
    func activateSelection() { guard let index = selectedIndex, rows.indices.contains(index) else { return }; context.navigator?.push(AKProfileUI.band(rows[index])) }
    func scrollSelectionToVisible() { if let index = selectedIndex { table.scrollRowToVisible(index) } }
    func nextSection(_ forward: Bool) {
        guard !rows.isEmpty else { return }
        let next = min(max((selectedIndex ?? (forward ? -1 : rows.count)) + (forward ? 1 : -1), 0), rows.count - 1)
        selectedIndex = next; scrollSelectionToVisible()
    }
    func copySelection() { if let copyText { MacCopyPolicy.copy(copyText) } }
}

/// Reused row views enter the hierarchy in reuse order, not reading order.
@MainActor
private final class AKPlayerBandsTable: NSTableView {
    var resized: (() -> Void)?
    private var contentWidth: CGFloat = 0

    override func layout() {
        super.layout()
        let width = bounds.width
        if width > 0, abs(width - contentWidth) > 0.5 {
            contentWidth = width
            resized?()
        }
    }

    /// - Returns: Mounted, visible band actions in the current board order.
    override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? {
        var visible: [(Int, AKPlayerBandRow)] = []
        enumerateAvailableRowViews { row, index in
            guard index >= 0, index < self.numberOfRows, row.frame.intersects(self.visibleRect),
                  let cell = row.view(atColumn: 0) as? AKPlayerBandRow, cell.isAccessibilityElement() else { return }
            visible.append((index, cell))
        }
        return visible.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

/// The native table row exposes the same whole-row action as keyboard and pointer activation.
@MainActor
private final class AKPlayerBandRow: AKRowView {
    var open: (() -> Void)?

    override func accessibilityPerformPress() -> Bool {
        guard let open else { return false }
        open()
        return true
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        open = nil
    }
}
#endif
