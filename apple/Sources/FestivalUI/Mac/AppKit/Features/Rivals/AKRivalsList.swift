#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import Observation

// MARK: - Native Rivals list

/// A data-backed row in the native Rivals family. Identity is separate from the visual cell.
struct AKRivalsItem {
    let id: String
    let title: String
    let subtitle: String
    let detail: String
    let label: String
    let symbol: String?
    let action: (() -> Void)?
    let song: Song?
    let status: Int
    let selectionRoute: AppRoute?
    let instrument: Instrument?
    let wraps: Bool
    let pills: [AKRivalsPillValue]
    let pillSamples: [String]
    let badge: String?
    let stars: Int?
    var contextMenu: AKContextMenu? = nil
    var isCardAction = false

    var hasArtwork: Bool { symbol != nil || song?.albumArt != nil }
    var hasInstrumentIcon: Bool { instrument != nil }

    init(_ id: String, title: String, subtitle: String = "", detail: String = "", label: String? = nil,
         symbol: String? = nil, action: (() -> Void)? = nil, song: Song? = nil, status: Int = 0,
         contextMenu: AKContextMenu? = nil, selectionRoute: AppRoute? = nil, instrument: Instrument? = nil,
         wraps: Bool = false, pills: [AKRivalsPillValue] = [], pillSamples: [String] = [], badge: String? = nil,
         stars: Int? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.detail = detail
        self.label = label ?? ([title, subtitle, detail].filter { !$0.isEmpty }.joined(separator: ", "))
        self.symbol = symbol
        self.action = action
        self.song = song
        self.status = status
        self.contextMenu = contextMenu
        self.selectionRoute = selectionRoute
        self.instrument = instrument
        self.wraps = wraps
        self.pills = pills
        self.pillSamples = pillSamples
        self.badge = badge
        self.stars = stars.flatMap { $0 > 0 ? $0 : nil }
    }

    /// One native standing capsule, with its text available in the parent row's AX label.
    struct AKRivalsPillValue {
        let title: String
        let status: Int
    }
}

/// One native group; an explicit header is independent of its reusable rows.
struct AKRivalsGroup {
    let id: String
    let title: String
    let subtitle: String
    let items: [AKRivalsItem]
    let action: AKRivalsItem?
    let identifier: String?
    let offersQuickLink: Bool

    init(_ id: String, title: String, subtitle: String = "", items: [AKRivalsItem] = [], action: AKRivalsItem? = nil,
         identifier: String? = nil, offersQuickLink: Bool = true) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.items = items
        self.action = action
        self.identifier = identifier
        self.offersQuickLink = offersQuickLink
    }
}

/// Owns reusable AppKit rows, focus, list navigation and the common native page shell.
@MainActor
class AKRivalsListController: AKPageController, NSTableViewDataSource, NSTableViewDelegate, AKListNavigable {
    var session: FestivalSession { context.session }
    let table = AKRivalsTable()
    let scroll = NSScrollView()
    private let stateHost = NSView()
    private let footer = NSButton(title: "", target: nil, action: nil)
    private var observations: [NSObjectProtocol] = []
    private var groups: [AKRivalsGroup] = []
    private var rows: [Entry] = []
    private var currentGroups: [AKRivalsGroup] = []
    private var stateGeneration = 0
    private var lastIdentity: String?
    private var lastPublication: Int?
    private var lastSelection: Int?
    private var lastPlayerState: SelectedPlayerLoadState?
    private var observation: AKObservation?
    private var pageLoad: Task<Void, Never>?
    private(set) var suspended = false
    private var linkObservation: AKObservation?
    private(set) var groupRows: [(id: String, index: Int)] = []
    private var footerAction: (() -> Void)?
    private var footerLabel = ""
    private var stateFocus: NSButton?
    private var storedHeights: [String: CGFloat] = [:]
    private var deltaWidth: CGFloat = 0
    private(set) var restoringSelection = false
    lazy var settings = context.model.preferences
    var instruments: [Instrument] { AKRivalsSettings.instruments(in: settings) }
    var experimentalRanks: Bool { AKRivalsSettings.experimentalRanks(in: settings) }
    var textScale: CGFloat = 1 {
        didSet {
            guard textScale != oldValue else { return }
            measureDeltaColumn()
            storedHeights = [:]
            if !rows.isEmpty { table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count)) }
            table.reloadData()
        }
    }

    private enum Entry {
        case title(AKRivalsGroup)
        case group(AKRivalsGroup)
        case item(AKRivalsItem)
    }

    override var activeScrollView: NSScrollView? { scroll }
    override var primaryList: (any AKListNavigable)? { self }
    override var copyText: String? {
        guard let item = selectedItem, !item.isCardAction else { return nil }
        if case let .player(_, name)? = item.contextMenu { return name.flatMap { $0.isEmpty ? nil : $0 } }
        return item.label
    }
    override var quickLinks: QuickLinksController? { links }
    let links = QuickLinksController()

    var selectedItem: AKRivalsItem? {
        guard table.selectedRow >= 0, table.selectedRow < rows.count,
              case let .item(item) = rows[table.selectedRow] else { return nil }
        return item
    }

    /// - Parameters:
    ///   - account: Stable player identity, independent of the displayed name.
    ///   - scope: The originating group, or nil for an unscoped deep link.
    /// - Returns: The matching model index without realizing offscreen cells.
    func rivalRow(account: String, scope: RivalScope?) -> Int? {
        func matches(_ entry: Entry) -> Bool {
            guard case let .item(item) = entry,
                  case let .rivalDetail(id, _, source)? = item.selectionRoute else { return false }
            return id == account && (scope == nil || scope == source)
        }
        let selected = table.selectedRow
        if rows.indices.contains(selected), matches(rows[selected]) { return selected }
        return rows.firstIndex(where: matches)
    }

    var menuPresenter: ((NSMenu, NSView, NSEvent?) -> Void) = { AKContextMenu.present($0, on: $1, event: $2) }

    /// - Parameter item: The row currently under the pointer or selection.
    /// - Returns: The linked player's context menu, not a section or spotlight's menu.
    func menu(for item: AKRivalsItem) -> NSMenu? { item.contextMenu?.menu(navigator: context.navigator) }

    /// - Returns: The selected account's menu for keyboard and accessibility invocation.
    func menuForSelection() -> NSMenu? { selectedItem.flatMap(menu(for:)) }

    private func menu(for row: Int) -> NSMenu? {
        guard rows.indices.contains(row), case let .item(item) = rows[row] else { return nil }
        return menu(for: item)
    }

    private func showMenu(_ row: Int, view: NSView, event: NSEvent?) {
        guard let menu = menu(for: row) else { return }
        if event != nil {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            view.window?.makeFirstResponder(table)
        }
        menuPresenter(menu, view, event)
    }

    var selectionCount: Int { selectableRows.count }
    var selectedIndex: Int? {
        get { selectableRows.firstIndex(of: table.selectedRow) }
        set {
            let indices = selectableRows
            if let newValue, indices.indices.contains(newValue) {
                table.selectRowIndexes(IndexSet(integer: indices[newValue]), byExtendingSelection: false)
            } else { table.deselectAll(nil) }
        }
    }
    private var selectableRows: [Int] { rows.indices.filter { tableView(table, shouldSelectRow: $0) } }

    override func loadView() { view = NSView() }

    override func viewDidLoad() {
        super.viewDidLoad()
        table.style = .plain
        table.headerView = nil
        table.rowSizeStyle = .custom
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .regular
        table.allowsEmptySelection = true
        table.allowsMultipleSelection = false
        table.usesAlternatingRowBackgroundColors = false
        table.refusesFirstResponder = false
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("rivals")))
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.setAccessibilityIdentifier("fst.rivals.list")
        table.setAccessibilityLabel(title ?? "Rivals")
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(activate)
        table.activate = { [weak self] in self?.activateSelection() }
        table.beginSelection = { [weak self] forward in
            guard let self, self.selectionCount > 0 else { return }
            self.selectedIndex = forward ? 0 : self.selectionCount - 1
            self.scrollSelectionToVisible()
        }
        table.escape = { [weak self] in self?.selectedIndex = nil }
        table.menuProvider = { [weak self] event in
            guard let self else { return nil }
            return self.menu(for: self.table.row(at: self.table.convert(event.locationInWindow, from: nil)))
        }
        table.onMenu = { [weak self] row, event in
            guard let self else { return }
            self.showMenu(row, view: self.table, event: event)
        }
        table.selectionMenu = { [weak self] in self?.menuForSelection() }
        table.menuPresenter = { [weak self] menu, view in self?.menuPresenter(menu, view, nil) }
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.contentView.postsBoundsChangedNotifications = true
        AKLayout.pin(scroll, in: view)
        stateHost.isHidden = true
        AKLayout.pin(stateHost, in: view)
        footer.target = self
        footer.action = #selector(footerTapped)
        footer.bezelStyle = .inline
        footer.isHidden = true
        footer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footer)
        NSLayoutConstraint.activate([
            footer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
        ])
        observations.append(NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.viewportChanged() } })
        observations.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.didBecomeKey() } })
        observations.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { guard let self else { return }
        self.storedHeights = [:]
        if !self.rows.isEmpty { self.table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<self.rows.count)) }
        } })
        observations.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.settingsChanged() } })
        linkObservation = AKObservation(track: { [weak self] in _ = self?.links.jumpSerial }, apply: { [weak self] in
            guard let self, let target = self.links.jumpTarget,
                  let group = self.groupRows.first(where: { $0.id == target }) else { return }
            self.landQuickLink(self.table.rect(ofRow: group.index), in: self.scroll)
            self.viewportChanged()
            self.links.jumpDidSettle()
        })
        watchSession()
        configurePage()
        table.setAccessibilityLabel(title ?? "Rivals")
        pageToolsDidChange()
    }

    isolated deinit {
        pageLoad?.cancel()
        for observer in observations { NotificationCenter.default.removeObserver(observer) }
        observation?.cancel()
        linkObservation?.cancel()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        suspended = true
        observation?.cancel()
        observation = nil
        if cancelPendingLoads() || needsReloadOnReturn() { lastIdentity = nil }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        let returning = suspended
        suspended = false
        if returning { settingsChanged() }
        if observation == nil { watchSession() }
    }

    /// Feature-specific initial loading and configuration.
    func configurePage() {}
    /// An optional in-list title; section navigation never includes it.
    var pageHeading: AKRivalsGroup? { nil }
    /// The page's stable revision input (account, publication, chart and metric).
    var pageIdentity: String { "\(session.selectedPlayer?.accountId ?? "")|\(session.publicationRevision)|\(instruments.map(\.rawValue))" }
    /// Replace outstanding work only for an attached page. A retained, settled page keeps its rows.
    final func reload() {
        guard !suspended else { lastIdentity = nil; return }
        _ = cancelPendingLoads()
        loadPage()
    }

    /// Start the feature's current request after the previous generation has been cancelled.
    func loadPage() {}

    /// - Parameter operation: Main-actor work whose lifetime follows this page.
    func startPageLoad(_ operation: @escaping @MainActor () async -> Void) {
        guard !suspended else { return }
        pageLoad?.cancel()
        pageLoad = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            await operation()
            if !Task.isCancelled { self?.pageLoad = nil }
        }
    }

    /// - Returns: Whether reappearance needs to resume an unfinished read.
    func cancelPendingLoads() -> Bool {
        let interrupted = pageLoad != nil
        pageLoad?.cancel()
        pageLoad = nil
        return interrupted
    }

    /// - Returns: Whether settled work needs another read when the page returns.
    func needsReloadOnReturn() -> Bool { false }

    override func publicationDidChange() { reload() }
    override func refresh() async { reload() }

    /// - Parameters:
    ///   - groups: Grouped native rows, in reading order.
    ///   - footer: Optional continuation action label.
    ///   - action: Continuation action, retained without a layout callback.
    func setGroups(_ groups: [AKRivalsGroup], footer: String? = nil, action: (() -> Void)? = nil) {
        stateGeneration &+= 1
        stateHost.isHidden = true
        scroll.isHidden = false
        let previous = selectedItem?.id
        let previousRoute = selectedItem?.selectionRoute
        let keepVisible = previous != nil && table.window?.firstResponder === table
            && table.visibleRect.intersects(table.rect(ofRow: table.selectedRow))
        currentGroups = groups
        rows = pageHeading.map { [Entry.title($0)] } ?? []
        rows += groups.flatMap { group in
            var entries = (group.title.isEmpty ? [] : [Entry.group(group)]) + group.items.map(Entry.item)
            if var action = group.action, !group.items.isEmpty {
                action.isCardAction = true
                entries.append(.item(action))
            }
            return entries
        }
        self.groups = groups
        groupRows = rows.enumerated().compactMap { index, row in
            if case let .group(group) = row { return (group.id, index) }
            return nil
        }
        let linked = groups.filter(\.offersQuickLink)
        links.configure(title: "Quick Links", explicit: linked.count >= 2 ? linked.map {
            QuickLinkSection(id: $0.id, title: $0.title)
        } : [])
        measureDeltaColumn()
        storedHeights = [:]
        restoringSelection = true
        table.reloadData()
        if let previous, let index = rows.firstIndex(where: {
            if case let .item(item) = $0 { return item.id == previous && (previousRoute == nil || item.selectionRoute == previousRoute) }
            return false
        }) {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            if keepVisible { table.scrollRowToVisible(index) }
        } else if previous != nil {
            table.deselectAll(nil)
        }
        restoringSelection = false
        footerLabel = footer ?? ""
        footerAction = action
        self.footer.title = footerLabel
        self.footer.isHidden = footer == nil
        self.footer.setAccessibilityIdentifier("fst.suggestions.start-new-mix")
        if let footer { AKLayout.label(self.footer, "fst.suggestions.start-new-mix", footer, role: .button) }
        viewportChanged()
        pageToolsDidChange()
    }

    /// Reserve the widest delta across the page so shorter badges never widen the pills.
    private func measureDeltaColumn() {
        deltaWidth = 0
        for case let .item(item) in rows {
            guard let badge = item.badge else { continue }
            deltaWidth = max(deltaWidth, AKRivalsCell.badgeWidth(badge, scale: textScale))
        }
    }

    /// - Parameters:
    ///   - state: The canonical AppKit state.
    ///   - retry: An explicit retry action, when the state permits one.
    func setState(_ state: AKStateView.State, retry: (() -> Void)? = nil) {
        stateGeneration &+= 1
        stateHost.subviews.forEach { $0.removeFromSuperview() }
        let host = AKStateView(state, retry: retry)
        AKLayout.pin(host, in: stateHost)
        if case .failed = state, let title = host.subviews.flatMap({ $0.subviews }).compactMap({ $0 as? NSTextField }).first {
            AKLayout.label(title, "fst.status.title", title.stringValue, role: .staticText)
            AKLayout.heading(title)
        }
        if retry != nil, let button = host.subviews.flatMap({ $0.subviews }).compactMap({ $0 as? NSButton }).first {
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        }
        stateHost.isHidden = false
        scroll.isHidden = true
        footer.isHidden = true
        groups = []
        groupRows = []
        rows = []
        table.reloadData()
        links.configure(title: "Quick Links", explicit: [])
        pageToolsDidChange()
    }

    /// - Parameters:
    ///   - title: Accessible title of the explicit profile state.
    ///   - message: The state explanation.
    func showChooseProfile(_ title: String = "No Player Selected", message: String = "Choose a profile to see your rivals.") {
        setState(.empty(title, message))
        let button = NSButton(title: "Choose Profile", target: self, action: #selector(chooseProfile))
        button.bezelStyle = .rounded
        button.translatesAutoresizingMaskIntoConstraints = false
        stateHost.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: stateHost.centerXAnchor),
            button.topAnchor.constraint(equalTo: stateHost.centerYAnchor, constant: 72),
        ])
        AKLayout.label(button, "fst.rivals.chooseProfile", "Choose Profile", role: .button)
        stateFocus = button
    }

    /// Requests a stable group jump without rebuilding rows.
    func jump(to id: String) {
        links.jump(to: id)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        if case let .item(item) = rows[row], item.isCardAction, let open = item.action {
            let identifier = NSUserInterfaceItemIdentifier("AKRivalsCardAction")
            let button: AKViewAllButton
            if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? AKViewAllButton {
                reused.configure(item.title, identifier: item.id, name: item.label, textScale: textScale, action: open)
                button = reused
            } else {
                button = AKViewAllButton(item.title, identifier: item.id, name: item.label, textScale: textScale, action: open)
                button.identifier = identifier
            }
            button.setAccessibilitySelected(tableView.selectedRow == row)
            return button
        }
        let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("AKRivalsRow"), owner: self) as? AKRivalsCell
            ?? AKRivalsCell(identifier: NSUserInterfaceItemIdentifier("AKRivalsRow"))
        cell.session = session
        cell.textScale = textScale
        switch rows[row] {
        case let .title(group): cell.configure(group, pageTitle: true)
        case let .group(group): cell.configure(group)
        case let .item(item): cell.configure(item, deltaWidth: deltaWidth)
        }
        cell.isCurrent = tableView.selectedRow == row
        cell.setAccessibilitySelected(cell.isCurrent)
        cell.menuProvider = { [weak self] in self?.menu(for: row) }
        cell.onMenu = { [weak self, weak cell] event in
            guard let self, let cell else { return }
            self.showMenu(row, view: cell, event: event)
        }
        return cell
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard rows.indices.contains(row) else { return 44 }
        let key: String
        let width = max(0, tableView.bounds.width)
        switch rows[row] {
        case let .title(group): key = "t|\(group.id)|\(Int(width))|\(textScale)"
        case let .group(group): key = "g|\(group.id)|\(textScale)"
        case let .item(item): key = "i|\(item.id)|\(Int(width))|\(textScale)"
        }
        if let height = storedHeights[key] { return height }
        let height: CGFloat
        switch rows[row] {
        case let .title(group): height = group.subtitle.isEmpty ? 52 : 68
        case let .group(group): height = group.subtitle.isEmpty ? 44 : 62
        case let .item(item):
            let base = NSFont.preferredFont(forTextStyle: .body).pointSize * textScale
            if item.wraps, width > 0 {
                let fields = [(item.title, Self.font(.body, scale: textScale)),
                              (item.subtitle, Self.font(.caption1, scale: textScale)),
                              (item.pills.isEmpty ? item.detail : "", AKRivalsPill.font(scale: textScale))]
                let textHeight = fields.filter { !$0.0.isEmpty }.reduce(CGFloat.zero) { total, field in
                    let text = NSAttributedString(string: field.0, attributes: [.font: field.1])
                    let frame = text.boundingRect(with: NSSize(width: AKRivalsCell.textWidth(item, width: width), height: .greatestFiniteMagnitude),
                                                  options: [.usesLineFragmentOrigin, .usesFontLeading])
                    return total + ceil(frame.height) + 2
                }
                let pillHeight = item.pills.isEmpty ? 0 : (AKRivalsCell.pillsStack(item, width: width, scale: textScale, deltaWidth: deltaWidth) ? 2 : 1)
                    * max(24, ceil(AKRivalsPill.font(scale: textScale).pointSize + 10))
                let ratingHeight = item.stars == nil ? 0 : StarRating.Style.inline.defaultSize + 2
                height = max(48, textHeight + ratingHeight + pillHeight + 2 * AKRivalsCell.verticalInset(scale: textScale))
            } else { height = max(48, base * (item.subtitle.isEmpty && item.detail.isEmpty ? 2.5 : 4)) }
        }
        var fitted = height
        if case let .item(item) = rows[row] {
            var artHeight = item.hasArtwork ? AKRivalsCell.artworkSize : 0
            if item.hasInstrumentIcon {
                if item.hasArtwork { artHeight += AKRivalsCell.artworkInstrumentSpacing }
                artHeight += AKRivalsCell.instrumentSize
            }
            fitted = max(fitted, artHeight + 2 * AKRivalsCell.verticalInset(scale: textScale))
        }
        storedHeights[key] = fitted
        return fitted
    }

    /// - Parameters:
    ///   - style: The native text style.
    ///   - scale: Additional native accessibility text scaling.
    /// - Returns: The same system face at the requested size.
    static func font(_ style: NSFont.TextStyle, scale: CGFloat) -> NSFont {
        let base = NSFont.preferredFont(forTextStyle: style)
        return NSFontManager.shared.convert(base, toSize: base.pointSize * scale)
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard rows.indices.contains(row) else { return false }
        guard case let .item(item) = rows[row] else { return false }
        return item.id != "fst.rivals.loading" && (!item.isCardAction || item.action != nil)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        table.enumerateAvailableRowViews { view, row in
            let cell = view.view(atColumn: 0) as? NSView
            let selected = self.table.selectedRow == row
            (cell as? AKRivalsCell)?.isCurrent = selected
            cell?.setAccessibilitySelected(selected)
        }
    }

    func activateSelection() { selectedItem?.action?() }
    func scrollSelectionToVisible() { if table.selectedRow >= 0 { table.scrollRowToVisible(table.selectedRow) } }
    func nextSection(_ forward: Bool) {
        let groupIndices = rows.indices.filter { if case .group = rows[$0] { return true }; return false }
        let current = table.selectedRow < 0 ? (forward ? -1 : rows.count) : table.selectedRow
        let index = forward ? groupIndices.first(where: { $0 > current }) : groupIndices.last(where: { $0 < current })
        if let index, case let .group(group) = rows[index] { jump(to: group.id) }
    }
    func copySelection() {
        guard let copyText else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(copyText, forType: .string)
    }

    @objc private func activate() { activateSelection() }
    @objc private func chooseProfile() { context.navigator?.presentProfile() }
    @objc private func footerTapped() { footerAction?() }

    private func watchSession() {
        observation?.cancel()
        observation = AKObservation(track: { [weak self] in
            guard let self else { return }
            _ = self.session.selectedPlayer?.accountId
            _ = self.session.publicationRevision
            _ = self.session.selectionRevision
            _ = self.session.playerLoadState
        }, apply: { [weak self] in self?.sessionChanged() })
        sessionChanged()
    }

    /// Commit the current session and page controls as one load identity before starting work.
    func sessionChanged() {
        guard !suspended else { return }
        let identity = pageIdentity
        let publication = session.publicationRevision
        let selection = session.selectionRevision
        let playerState = session.playerLoadState
        if lastIdentity != identity || lastPublication != publication || lastSelection != selection || lastPlayerState != playerState {
            lastIdentity = identity
            lastPublication = publication
            lastSelection = selection
            lastPlayerState = playerState
            reload()
        }
    }

    private func didBecomeKey() { viewportChanged() }

    private func settingsChanged() {
        guard !suspended else { return }
        let instruments = instruments
        guard context.visibleInstruments != Set(instruments) || lastIdentity != pageIdentity else { return }
        context.visibleInstruments = Set(instruments)
        settingsDidChange()
        sessionChanged()
        pageToolsDidChange()
    }

    /// Feature-specific native controls reflect Settings before the new page identity is read.
    func settingsDidChange() {}

    private func viewportChanged() {
        guard !suspended, !scroll.isHidden else { return }
        if links.isAvailable {
            let viewport = scroll.contentView.bounds
            let origin = viewport.minY + scroll.contentInsets.top
            var frames: [String: QuickLinkFrame] = [:]
            for group in groupRows where group.index < table.numberOfRows {
                let rect = table.rect(ofRow: group.index)
                frames[group.id] = QuickLinkFrame(minY: rect.minY - origin, maxY: rect.maxY - origin)
            }
            links.reportViewport(height: viewport.height - scroll.contentInsets.top, frames: frames)
        }
        continuationIfNearEnd()
    }

    /// Subclasses request continuation from the data model, never from a per-row lifecycle callback.
    func continuationIfNearEnd() {}

    /// - Parameter item: The row currently activated by the table.
    func select(_ item: AKRivalsItem) { item.action?() }
}

/// The native table handles Return and Escape itself while it owns first responder.
@MainActor
final class AKRivalsTable: NSTableView {
    /// - Returns: Visible headings, rival actions and links in list order, independent of cell reuse.
    override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? {
        var cells: [(Int, NSView)] = []
        enumerateAvailableRowViews { row, index in
            guard index >= 0, index < self.numberOfRows, row.frame.intersects(self.visibleRect),
                  let cell = row.view(atColumn: 0) as? NSView else { return }
            cells.append((index, cell))
        }
        return cells.sorted { $0.0 < $1.0 }.map(\.1)
    }

    var activate: (() -> Void)?
    var beginSelection: ((Bool) -> Void)?
    var escape: (() -> Void)?
    var menuProvider: ((NSEvent) -> NSMenu?)?
    var onMenu: ((Int, NSEvent) -> Void)?
    var selectionMenu: (() -> NSMenu?)?
    var menuPresenter: ((NSMenu, NSView) -> Void)?
    override func keyDown(with event: NSEvent) {
        if selectedRow < 0, event.keyCode == 125 || event.keyCode == 126,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            beginSelection?(event.keyCode == 125)
            return
        }
        if event.keyCode == 110 || (event.keyCode == 109 && event.modifierFlags.contains(.shift))
            || (event.keyCode == 36 && event.modifierFlags.contains(.control)) {
            if let menu = selectionMenu?() { menuPresenter?(menu, self); return }
            super.keyDown(with: event); return
        }
        if event.keyCode == 36 || event.keyCode == 76 { activate?(); return }
        if event.keyCode == 53 { escape?(); return }
        super.keyDown(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?(event) }
    override func rightMouseDown(with event: NSEvent) {
        guard menu(for: event) != nil else { super.rightMouseDown(with: event); return }
        onMenu?(row(at: convert(event.locationInWindow, from: nil)), event)
    }
}

/// The shared feature-owned row treatment, reusing Core's standard hover/selection/focus.
@MainActor
final class AKRivalsCell: AKRowView {
    static let artworkSize: CGFloat = 44
    static let instrumentSize: CGFloat = 18
    static let artworkInstrumentSpacing: CGFloat = 4
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private var rating: AKStarRating?
    private let text = NSStackView()
    private let icon = AKArtworkIconView()
    private let instrumentIcon = NSImageView()
    private let artwork = NSStackView()
    private let stack = NSStackView()
    private lazy var stackTop = stack.topAnchor.constraint(equalTo: topAnchor, constant: 6)
    private lazy var stackBottom = stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
    private let pills = NSStackView()
    private let standing = NSStackView()
    private let badge = NSTextField(labelWithString: "")
    private var pillWidths: [NSLayoutConstraint] = []
    private var deltaWidth: CGFloat = 0
    private var item: AKRivalsItem?
    var textScale: CGFloat = 1
    weak var session: FestivalSession?
    var menuProvider: (() -> NSMenu?)?
    var onMenu: ((NSEvent?) -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        title.font = .preferredFont(forTextStyle: .body)
        title.lineBreakMode = .byTruncatingTail
        subtitle.font = .preferredFont(forTextStyle: .caption1)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail
        detail.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        instrumentIcon.imageScaling = .scaleProportionallyUpOrDown
        instrumentIcon.translatesAutoresizingMaskIntoConstraints = false
        pills.orientation = .horizontal
        pills.spacing = 6
        pills.alignment = .leading
        pills.setAccessibilityElement(false)
        standing.orientation = .horizontal
        standing.spacing = 6
        standing.alignment = .centerY
        standing.setAccessibilityElement(false)
        standing.addArrangedSubview(pills)
        standing.addArrangedSubview(badge)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        badge.setAccessibilityElement(false)
        badge.cell?.setAccessibilityElement(false)
        badge.setAccessibilityChildren([])
        for view in [icon, instrumentIcon, title, subtitle, detail] as [NSControl] {
            view.setAccessibilityElement(false)
            view.cell?.setAccessibilityElement(false)
            view.setAccessibilityChildren([])
        }
        setAccessibilityChildren([])
        stack.orientation = .horizontal
        stack.spacing = 10
        stack.alignment = .centerY
        for view in [title, subtitle, detail, standing] { text.addArrangedSubview(view) }
        text.orientation = .vertical
        text.spacing = 2
        text.alignment = .leading
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        artwork.addArrangedSubview(icon)
        artwork.addArrangedSubview(instrumentIcon)
        artwork.orientation = .vertical
        artwork.spacing = Self.artworkInstrumentSpacing
        artwork.alignment = .centerX
        stack.addArrangedSubview(artwork)
        stack.addArrangedSubview(text)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stackTop, stackBottom,
            artwork.widthAnchor.constraint(lessThanOrEqualToConstant: Self.artworkSize),
            icon.widthAnchor.constraint(equalToConstant: Self.artworkSize),
            icon.heightAnchor.constraint(equalToConstant: Self.artworkSize),
            instrumentIcon.widthAnchor.constraint(equalToConstant: Self.instrumentSize),
            instrumentIcon.heightAnchor.constraint(equalToConstant: Self.instrumentSize),
        ])
        setAccessibilityRole(.row)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// - Parameters:
    ///   - group: The explicit semantic section header.
    ///   - pageTitle: Whether this is the single in-list page title.
    func configure(_ group: AKRivalsGroup, pageTitle: Bool = false) {
        item = nil
        rating?.removeFromSuperview()
        rating = nil
        stackTop.constant = 6
        stackBottom.constant = -6
        title.stringValue = group.title
        subtitle.stringValue = group.subtitle
        detail.stringValue = ""
        subtitle.isHidden = group.subtitle.isEmpty
        detail.isHidden = true
        icon.isHidden = true
        icon.reset()
        instrumentIcon.isHidden = true
        artwork.isHidden = true
        standing.isHidden = true
        title.font = AKRivalsListController.font(pageTitle ? .title2 : .headline, scale: textScale)
        subtitle.font = AKRivalsListController.font(.caption1, scale: textScale)
        title.maximumNumberOfLines = 1
        title.lineBreakMode = .byTruncatingTail
        let identifier = group.identifier ?? "fst.rivals.section.\(group.id)"
        let label = pageTitle ? [group.title, group.subtitle].filter { !$0.isEmpty }.joined(separator: ", ") : group.title
        AKLayout.label(self, identifier, label, role: .group)
        AKLayout.heading(self)
        if !pageTitle, !group.subtitle.isEmpty {
            AKLayout.label(subtitle, "\(identifier).subtitle", group.subtitle, role: .staticText)
            subtitle.cell?.setAccessibilityElement(false)
            setAccessibilityChildren([subtitle])
        } else {
            subtitle.setAccessibilityElement(false)
            subtitle.setAccessibilityIdentifier("")
            subtitle.setAccessibilityLabel("")
            setAccessibilityChildren([])
        }
    }

    /// - Parameters:
    ///   - item: The stable native row and its action.
    ///   - deltaWidth: Space reserved across all comparisons on this page.
    func configure(_ item: AKRivalsItem, deltaWidth: CGFloat = 0) {
        self.item = item
        self.deltaWidth = deltaWidth
        let inset = Self.verticalInset(scale: textScale)
        stackTop.constant = inset
        stackBottom.constant = -inset
        setAccessibilityChildren([])
        subtitle.setAccessibilityElement(false)
        subtitle.setAccessibilityIdentifier("")
        subtitle.setAccessibilityLabel("")
        title.stringValue = item.title
        subtitle.stringValue = item.subtitle
        detail.stringValue = item.detail
        if rating?.stars != item.stars {
            rating?.removeFromSuperview()
            rating = AKStarRating(stars: item.stars, identifier: "\(item.id).stars")
            if let rating { text.insertArrangedSubview(rating, at: 2) }
        }
        rating?.setAccessibilityIdentifier("\(item.id).stars")
        subtitle.isHidden = item.subtitle.isEmpty
        detail.isHidden = item.detail.isEmpty || !item.pills.isEmpty
        icon.isHidden = !item.hasArtwork
        instrumentIcon.isHidden = !item.hasInstrumentIcon
        artwork.isHidden = icon.isHidden && instrumentIcon.isHidden
        instrumentIcon.image = item.instrument.flatMap { InstrumentIcon.menuPlatformImage(for: $0, keyboard: item.song?.usesKeyboardIcon == true, side: 18) }
        pills.arrangedSubviews.forEach { $0.removeFromSuperview() }
        pillWidths = []
        standing.isHidden = item.pills.isEmpty
        badge.isHidden = item.badge == nil
        for value in item.pills {
            let pill = AKRivalsPill(value, scale: textScale)
            pills.addArrangedSubview(pill)
            let width = pill.widthAnchor.constraint(equalToConstant: 0)
            width.isActive = true
            pillWidths.append(width)
        }
        if let value = item.badge {
            badge.font = AKRivalsPill.font(scale: textScale)
            badge.stringValue = value
        }
        title.font = AKRivalsListController.font(.body, scale: textScale)
        subtitle.font = AKRivalsListController.font(.caption1, scale: textScale)
        detail.font = AKRivalsPill.font(scale: textScale)
        for field in [title, subtitle, detail] {
            field.maximumNumberOfLines = item.wraps ? 0 : 1
            field.lineBreakMode = item.wraps ? .byWordWrapping : .byTruncatingTail
        }
        if item.status > 0 { detail.textColor = .systemGreen }
        else if item.status < 0 { detail.textColor = .systemRed }
        else { detail.textColor = .secondaryLabelColor }
        AKLayout.label(self, item.id, item.label, role: item.action == nil ? .staticText : .button)
        setAccessibilityEnabled(item.action != nil)
        setAccessibilityRoleDescription(nil)
        icon.bind(item.song?.albumArt, symbol: item.symbol, session: session,
                  pixels: ArtworkTile.decodedEdge(for: Self.artworkSize))
    }

    override func layout() {
        super.layout()
        guard let item else { return }
        if !item.pills.isEmpty {
            let stacked = Self.pillsStack(item, width: bounds.width, scale: textScale, deltaWidth: deltaWidth)
            pills.orientation = stacked ? .vertical : .horizontal
            let available = Self.pillWidth(item, width: bounds.width, scale: textScale, deltaWidth: deltaWidth)
            let samples = item.pillSamples.isEmpty ? item.pills.map(\.title) : item.pillSamples
            let benchmark = samples.map { $0.size(withAttributes: [.font: AKRivalsPill.font(scale: textScale)]).width + 16 }.max() ?? 0
            for (index, pill) in item.pills.enumerated() {
                guard pillWidths.indices.contains(index) else { continue }
                let natural = pill.title.size(withAttributes: [.font: AKRivalsPill.font(scale: textScale)]).width + 16
                let width = item.pillSamples.isEmpty ? natural : min(available, benchmark)
                pillWidths[index].constant = max(1, min(available, width))
            }
        }
        guard item.wraps else { return }
        let width = Self.textWidth(item, width: bounds.width)
        for field in [title, subtitle, detail] where !field.isHidden {
            if field.preferredMaxLayoutWidth != width { field.preferredMaxLayoutWidth = width }
        }
    }

    /// - Returns: The same scaled padding for measured text, artwork and the native stack.
    static func verticalInset(scale: CGFloat) -> CGFloat { ceil(6 * max(1, scale)) }

    /// - Returns: The label column after the row insets and optional leading stack.
    static func textWidth(_ item: AKRivalsItem, width: CGFloat) -> CGFloat {
        max(1, width - 28 - (item.hasArtwork || item.hasInstrumentIcon ? artworkSize + 10 : 0))
    }

    /// - Returns: The tabular delta text plus the native label's horizontal insets.
    static func badgeWidth(_ badge: String, scale: CGFloat) -> CGFloat {
        ceil(badge.size(withAttributes: [.font: AKRivalsPill.font(scale: scale)]).width) + 4
    }

    /// - Returns: The standing column after reserving the delta label and its stack gap.
    private static func pillWidth(_ item: AKRivalsItem, width: CGFloat, scale: CGFloat, deltaWidth: CGFloat) -> CGFloat {
        let available = textWidth(item, width: width)
        guard let badge = item.badge else { return available }
        let reserved = deltaWidth > 0 ? deltaWidth : badgeWidth(badge, scale: scale)
        return max(1, available - reserved - 6)
    }

    /// - Parameters:
    ///   - item: The row's capsule values and optional cross-row benchmark.
    ///   - width: The table width available for text and standing.
    ///   - scale: Native text scaling.
    ///   - deltaWidth: The table's widest measured delta.
    /// - Returns: Whether the capsules need separate lines.
    static func pillsStack(_ item: AKRivalsItem, width: CGFloat, scale: CGFloat, deltaWidth: CGFloat = 0) -> Bool {
        guard !item.pills.isEmpty else { return false }
        if item.badge == nil, scale > 1.25, width < 440 { return true }
        let samples = item.pillSamples.isEmpty ? item.pills.map(\.title) : item.pillSamples
        let font = AKRivalsPill.font(scale: scale)
        let benchmark = samples.map { $0.size(withAttributes: [.font: font]).width + 16 }.max() ?? 0
        let needed = item.pillSamples.isEmpty ? item.pills.reduce(0) { $0 + $1.title.size(withAttributes: [.font: font]).width + 16 } : benchmark * 2
        return needed + 6 > pillWidth(item, width: width, scale: scale, deltaWidth: deltaWidth)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        icon.reset()
        instrumentIcon.image = nil
        pills.arrangedSubviews.forEach { $0.removeFromSuperview() }
        pillWidths = []
        item = nil
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        if item != nil { window?.makeFirstResponder(superview as? NSTableView) }
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        pressed = false
        if let item, bounds.contains(convert(event.locationInWindow, from: nil)) { item.action?() }
        super.mouseUp(with: event)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let action = item?.action else { return false }
        action()
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard menuProvider?() != nil else { return false }
        onMenu?(nil)
        return true
    }
}

/// A decorative standing capsule; the row supplies the complete untruncated spoken value.
@MainActor
private final class AKRivalsPill: NSView {
    static func font(scale: CGFloat) -> NSFont {
        .monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize * scale, weight: .semibold)
    }
    private let text = NSTextField(labelWithString: "")
    private let tint: NSColor

    init(_ value: AKRivalsItem.AKRivalsPillValue, scale: CGFloat) {
        tint = value.status > 0 ? BrandTokens.statusGreen.nsColor : value.status < 0
            ? RivalStatusText.readable(BrandTokens.statusRed).nsColor : .labelColor
        super.init(frame: .zero)
        text.stringValue = value.title
        text.font = Self.font(scale: scale)
        text.textColor = tint
        text.lineBreakMode = .byTruncatingTail
        text.maximumNumberOfLines = 1
        text.translatesAutoresizingMaskIntoConstraints = false
        text.setAccessibilityElement(false)
        text.cell?.setAccessibilityElement(false)
        text.setAccessibilityChildren([])
        addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ceil(Self.font(scale: scale).pointSize + 8)),
        ])
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func draw(_ dirtyRect: NSRect) {
        let capsule = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        tint.withAlphaComponent(0.16).setFill()
        capsule.fill()
        tint.withAlphaComponent(0.4).setStroke()
        capsule.lineWidth = 1
        capsule.stroke()
        super.draw(dirtyRect)
    }
}
#endif
