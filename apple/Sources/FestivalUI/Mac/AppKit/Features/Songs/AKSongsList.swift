#if os(macOS)
import AppKit
import QuartzCore
import FestivalCore
import FestivalDesign

// MARK: - Native collection

/// Stable, renderer-independent row content; artwork is resolved separately in each reused view.
struct AKSongsEntry: Equatable {
    let id: String
    let title: String
    let subtitle: String
    let detail: String?
    var detailGold = false
    let artwork: String?
    let highlight: ShopHighlight?
    let showsShopMembership: Bool
    let action: String?
    let actionID: String?
    let identifier: String
    let accessibility: String
    var contextMenu: AKContextMenu? = nil
    var actionAccessibility: String? = nil
    var rowIsButton = true
    var badges: [SongInstrumentBadge] = []
    var fields: [SongMetadataField] = []
    var tiles: [SongProfilePanelTile] = []
    var keyboard = false
    var filteredChart = false
    var panelAccessibility: String? = nil
}

/// One native section; IDs remain stable across publication and filtering.
struct AKSongsGroup: Equatable {
    let id: String
    let title: String
    let entries: [AKSongsEntry]
    var spokenTitle: String? = nil
}

/// A lazy, view-based native collection with one keyboard focus owner and a stable selection.
@MainActor
final class AKSongsList: NSView, NSCollectionViewDataSource, NSCollectionViewDelegate,
    NSCollectionViewDelegateFlowLayout, AKListNavigable {
    private let collection = AKSongsCollection()
    private let scroll = NSScrollView()
    private let flowLayout = AKSongsFlowLayout()
    private let itemIdentifier = NSUserInterfaceItemIdentifier("fst.mac.songs.item")
    private let headerIdentifier = NSUserInterfaceItemIdentifier("fst.mac.songs.header")
    private var groups: [AKSongsGroup] = []
    private var paths: [IndexPath] = []
    private var indicesByID: [String: Int] = [:]
    private var selectedID: String?
    private weak var session: FestivalSession?
    private var grid = false
    private var showsHeaders = false
    let quickLinks = QuickLinksController()
    private var sectionRange: Range<CGFloat>?
    private var reportedSection: (id: String, frame: NSRect)?
    private var jumpHeader: (id: String, frame: NSRect)?
    private var populatedSections: [Int] = []
    private var columns = 2
    private let reflow = AKReflow()
    private var lastWidth: CGFloat = 0
    private var pulseObservers: [NSObjectProtocol] = []
    private var pulseWorkspaceObserver: NSObjectProtocol?
    private let pulseCards = NSHashTable<AKSongsCardView>.weakObjects()
    /// The native foreground and motion gates; hosted tests can supply a deterministic foreground.
    var pulsePolicy: (NSWindow?) -> Bool = { window in
        window?.occlusionState.contains(.visible) == true && NSApp.isActive && !NSApp.isHidden
            && !AKLayout.reduceMotion && !DebugAnimationOverride.stillBackground
    } {
        didSet { refreshShopPulses() }
    }
    var profileSelected = false {
        didSet {
            guard profileSelected != oldValue else { return }
            let anchor = readingAnchor()
            updateLayout()
            if let anchor, let index = indicesByID[anchor.id] {
                collection.layoutSubtreeIfNeeded()
                if let frame = flowLayout.layoutAttributesForItem(at: paths[index])?.frame {
                    let target = NSRect(x: 0, y: frame.minY - anchor.offset, width: scroll.contentView.bounds.width,
                                        height: scroll.contentView.bounds.height)
                    scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(target).origin)
                }
            }
        }
    }
    /// An explicit Mac text scale; production uses the native default, and hosted tests can enlarge it.
    var textScale: CGFloat = 1 {
        didSet {
            guard textScale != oldValue else { return }
            let anchor = readingAnchor()
            let selected = selectedID
            updateLayout()
            if let anchor, let index = indicesByID[anchor.id] {
                collection.layoutSubtreeIfNeeded()
                if let frame = flowLayout.layoutAttributesForItem(at: paths[index])?.frame {
                    let target = NSRect(x: 0, y: frame.minY - anchor.offset, width: scroll.contentView.bounds.width,
                                        height: scroll.contentView.bounds.height)
                    scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(target).origin)
                }
            }
            scroll.reflectScrolledClipView(scroll.contentView)
            collection.reloadData()
            if let selected, let index = indicesByID[selected] { collection.selectItems(at: [paths[index]], scrollPosition: []) }
        }
    }
    var onActivate: ((String) -> Void)?
    var onAction: ((String) -> Void)?
    var onSelection: ((String?) -> Void)?
    var onSection: ((String) -> Void)?
    weak var navigator: (any AKNavigating)?
    var menuPresenter: ((NSMenu, NSView, NSEvent?) -> Void) = { AKContextMenu.present($0, on: $1, event: $2) }
    var copyText: String? { selectedIndex.flatMap { index in paths.indices.contains(index) ? entry(at: paths[index])?.title : nil } }

    /// - Parameter identifier: The page's stable list identifier.
    init(identifier: String) {
        super.init(frame: .zero)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = collection
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.contentView.postsBoundsChangedNotifications = true
        collection.collectionViewLayout = flowLayout
        collection.dataSource = self
        collection.delegate = self
        collection.isSelectable = true
        collection.allowsMultipleSelection = false
        collection.backgroundColors = [.clear]
        collection.register(AKSongsItem.self, forItemWithIdentifier: itemIdentifier)
        collection.register(AKSongsSectionHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, withIdentifier: headerIdentifier)
        collection.setAccessibilityIdentifier(identifier)
        collection.setAccessibilityLabel(identifier == "fst.shop.list" ? "Item Shop" : "Songs")
        collection.onKey = { [weak self] event in self?.handle(event) ?? false }
        collection.onMenu = { [weak self] event in self?.menu(for: event) }
        collection.onSecondary = { [weak self] event in
            guard let self, let path = self.collection.indexPathForItem(at: self.collection.convert(event.locationInWindow, from: nil)),
                  let entry = self.entry(at: path) else { return }
            self.showMenu(for: entry.id, view: self.collection, event: event)
        }
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        NotificationCenter.default.addObserver(
            self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification, object: scroll.contentView
        )
        let center = NotificationCenter.default
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSApplication.didHideNotification, NSApplication.didUnhideNotification,
                     NSWindow.didChangeOcclusionStateNotification, UserDefaults.didChangeNotification] {
            pulseObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let sourceWindow = note.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let sourceWindow, sourceWindow !== self.window { return }
                    self.refreshShopPulses()
                }
            })
        }
        pulseWorkspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refreshShopPulses() } }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    isolated deinit {
        for observer in pulseObservers { NotificationCenter.default.removeObserver(observer) }
        if let pulseWorkspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(pulseWorkspaceObserver) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshShopPulses()
    }

    override func viewDidHide() { super.viewDidHide(); refreshShopPulses() }
    override func viewDidUnhide() { super.viewDidUnhide(); refreshShopPulses() }

    /// Refresh only realized cards on native lifecycle/setting changes, never on scrolling.
    private func refreshShopPulses() {
        for card in pulseCards.allObjects { card.refreshShopPulse() }
    }

    private var shopPulseRunning: Bool { !isHiddenOrHasHiddenAncestor && window != nil && pulsePolicy(window) }

    /// - Parameters:
    ///   - groups: The visible ordered sections.
    ///   - session: The process-owned bounded artwork cache.
    ///   - grid: Whether these are square Shop cards instead of song rows.
    ///   - reset: Scroll to the first row for an intentional sort/filter change.
    func update(_ groups: [AKSongsGroup], session: FestivalSession, grid: Bool = false, reset: Bool = false) {
        let changed = groups != self.groups || grid != self.grid
        self.session = session
        guard changed else {
            if reset {
                selectedIndex = nil
                scroll.contentView.scroll(to: .zero)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            return
        }
        let anchor = reset ? nil : readingAnchor()
        self.grid = grid
        let previous = selectedID
        self.groups = groups
        clearReports()
        sectionRange = nil
        populatedSections = groups.indices.filter { !groups[$0].entries.isEmpty }
        showsHeaders = groups.count > 1 && groups.allSatisfy { !$0.id.isEmpty }
        quickLinks.configure(title: "Songs Sections", explicit: showsHeaders ? populatedSections.map {
            QuickLinkSection(id: groups[$0].id, title: groups[$0].title)
        } : [])
        paths.removeAll(keepingCapacity: true)
        indicesByID.removeAll(keepingCapacity: true)
        for (section, group) in groups.enumerated() {
            for (item, entry) in group.entries.enumerated() {
                if indicesByID[entry.id] == nil { indicesByID[entry.id] = paths.count }
                paths.append(IndexPath(item: item, section: section))
            }
        }
        reflow.settle()
        updateLayout(allowReflow: false)
        collection.reloadData()
        selectedIndex = reset ? nil : previous.flatMap { indicesByID[$0] }
        let clip = scroll.contentView
        if reset {
            clip.scroll(to: .zero)
        } else if let anchor, let index = indicesByID[anchor.id] {
            collection.layoutSubtreeIfNeeded()
            if let frame = flowLayout.layoutAttributesForItem(at: paths[index])?.frame {
                var target = clip.bounds
                target.origin.y = frame.minY - anchor.offset
                clip.scroll(to: clip.constrainBoundsRect(target).origin)
            }
        }
        scroll.reflectScrolledClipView(clip)
        if showsHeaders { collection.layoutSubtreeIfNeeded(); reportSection() }
    }

    /// - Returns: The first visible card and its displacement from the clip edge.
    private func readingAnchor() -> (id: String, offset: CGFloat)? {
        let viewport = scroll.contentView.bounds
        guard viewport.minY > 0,
              let path = collection.indexPathsForVisibleItems().min(),
              let entry = entry(at: path),
              let frame = flowLayout.layoutAttributesForItem(at: path)?.frame else { return nil }
        return (entry.id, frame.minY - viewport.minY)
    }

    /// The scroll owner that can restore a page's reading position.
    var scrollView: NSScrollView { scroll }

    override func layout() {
        super.layout()
        if scroll.contentView.bounds.width != lastWidth {
            clearReports()
            updateLayout()
        }
        if showsHeaders { reportSection() }
    }

    private func realizedCards() -> [AKReflow.Item] {
        collection.indexPathsForVisibleItems().compactMap { path in
            guard let view = collection.item(at: path)?.view, let entry = entry(at: path) else { return nil }
            return AKReflow.Item(view, id: entry.id)
        }
    }

    private func updateLayout(allowReflow: Bool = true) {
        sectionRange = nil
        let previous = columns
        lastWidth = scroll.contentView.bounds.width
        let width = max(1, lastWidth)
        columns = grid ? (width >= 1_000 ? 4 : width >= 760 ? 3 : width >= 480 ? 2 : 1)
            : (width >= 760 && textScale < 1.4 && !profileSelected ? 2 : 1)
        if grid, textScale >= 1.4 { columns = min(columns, width >= 760 ? 2 : 1) }
        if allowReflow && previous != columns { reflow.capture(realizedCards(), in: collection) }
        let inset: CGFloat = 18
        let gap: CGFloat = 12
        flowLayout.groups = groups
        flowLayout.columns = columns
        flowLayout.width = width
        flowLayout.grid = grid
        flowLayout.textScale = textScale
        flowLayout.hasHeaders = showsHeaders
        flowLayout.minimumInteritemSpacing = gap
        flowLayout.minimumLineSpacing = 8
        flowLayout.sectionInset = NSEdgeInsets(top: 8, left: inset, bottom: 8, right: inset)
        flowLayout.headerReferenceSize = showsHeaders ? NSSize(width: width, height: 34) : .zero
        flowLayout.invalidateMeasurements()
        if reflow.hasCapture {
            collection.layoutSubtreeIfNeeded()
            reflow.play(realizedCards(), in: collection)
        }
    }

    private func entry(at path: IndexPath) -> AKSongsEntry? {
        guard groups.indices.contains(path.section), groups[path.section].entries.indices.contains(path.item) else { return nil }
        return groups[path.section].entries[path.item]
    }

    private func entry(_ id: String) -> AKSongsEntry? {
        indicesByID[id].flatMap { entry(at: paths[$0]) }
    }

    /// - Parameter id: The hit-tested row, not necessarily the current selection.
    /// - Returns: The native menu for that song or offer, when it has contextual actions.
    func menu(for id: String) -> NSMenu? {
        entry(id)?.contextMenu?.menu(navigator: navigator)
    }

    /// - Parameter event: A native secondary click in collection coordinates.
    /// - Returns: The menu for the row under the pointer; empty areas have no menu.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = collection.indexPathForItem(at: collection.convert(event.locationInWindow, from: nil)),
              let entry = entry(at: path) else { return nil }
        return menu(for: entry.id)
    }

    /// - Returns: The current selection's menu for keyboard and accessibility invocation.
    func menuForSelection() -> NSMenu? { selectedID.flatMap(menu(for:)) }

    private func showMenu(for id: String, view: NSView, event: NSEvent? = nil) {
        guard let menu = menu(for: id) else { return }
        if event != nil {
            selectedID = id
            if let index = selectedIndex { collection.selectItems(at: [paths[index]], scrollPosition: []) }
            onSelection?(id)
        }
        menuPresenter(menu, view, event)
    }

    /// The flat row index for keyboard and accessibility navigation.
    var selectionCount: Int { paths.count }

    /// The highlighted row, distinct from activation.
    var selectedIndex: Int? {
        get { selectedID.flatMap { indicesByID[$0] } }
        set {
            let path = newValue.flatMap { paths.indices.contains($0) ? paths[$0] : nil }
            collection.selectionIndexPaths = path.map { [$0] } ?? []
            selectedID = path.flatMap { entry(at: $0)?.id }
            onSelection?(selectedID)
        }
    }

    /// Opens the highlighted song or official Shop offer.
    func activateSelection() {
        if let selectedID { onActivate?(selectedID) }
    }

    /// Reveals the highlighted row without moving focus.
    func scrollSelectionToVisible() {
        if let selectedIndex { collection.scrollToItems(at: [paths[selectedIndex]], scrollPosition: .nearestVerticalEdge) }
    }

    /// - Parameter forward: Next section when true, previous when false.
    func nextSection(_ forward: Bool) {
        guard groups.count > 1 else { return }
        let current = selectedIndex.map { paths[$0].section } ?? (forward ? -1 : groups.count)
        let next = current + (forward ? 1 : -1)
        guard groups.indices.contains(next), !groups[next].entries.isEmpty else { return }
        jump(to: groups[next].id)
    }

    /// Copies only the selected title.
    func copySelection() {
        guard let copyText else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(copyText, forType: .string)
    }

    /// - Parameter id: Stable group identifier; ignores unknown sections.
    func jump(to id: String) {
        guard let section = groups.firstIndex(where: { $0.id == id }),
              !groups[section].entries.isEmpty else { return }
        if quickLinks.jumpTarget != id || quickLinks.activeID != id {
            quickLinks.jump(to: id)
        }
        sectionRange = nil
        selectedID = groups[section].entries[0].id
        collection.selectItems(at: [IndexPath(item: 0, section: section)], scrollPosition: [])
        collection.layoutSubtreeIfNeeded()
        if let header = headerFrame(section) {
            let clip = scroll.contentView
            var target = clip.bounds
            target.origin.y = header.minY - CGFloat(quickLinks.activationOffset)
            jumpHeader = (id, header)
            clip.scroll(to: clip.constrainBoundsRect(target).origin)
            scroll.reflectScrolledClipView(clip)
            reportSection()
        }
        quickLinks.jumpDidSettle()
        onSelection?(selectedID)
        onSection?(id)
    }

    /// Gives the collection native focus without implicitly opening its selection.
    func focus() { window?.makeFirstResponder(collection) }

    private func handle(_ event: NSEvent) -> Bool {
        if event.keyCode == 110 || (event.keyCode == 109 && event.modifierFlags.contains(.shift))
            || (event.keyCode == 36 && event.modifierFlags.contains(.control)) {
            if let selectedID, let menu = menu(for: selectedID) {
                menuPresenter(menu, collection, nil)
                return true
            }
            return false
        }
        guard let character = event.charactersIgnoringModifiers?.first else { return false }
        let current = selectedIndex
        switch character {
        case "\r", "\u{3}": activateSelection(); return true
        case "\u{1B}": selectedIndex = nil; return true
        case "\u{F700}": moveVertically(from: current, down: false)
        case "\u{F701}": moveVertically(from: current, down: true)
        case "\u{F702}": move(from: current, by: -1)
        case "\u{F703}": move(from: current, by: 1)
        case "\u{F729}": selectedIndex = paths.isEmpty ? nil : 0
        case "\u{F72B}": selectedIndex = paths.isEmpty ? nil : paths.count - 1
        default: return false
        }
        scrollSelectionToVisible()
        return true
    }

    private func move(from current: Int?, by amount: Int) {
        guard !paths.isEmpty else { return }
        let start = current ?? (amount > 0 ? -1 : paths.count)
        selectedIndex = min(paths.count - 1, max(0, start + amount))
    }

    /// Rows restart at each section. Clamp the column for a partial final row.
    private func moveVertically(from current: Int?, down: Bool) {
        guard !paths.isEmpty else { return }
        guard let current else { selectedIndex = down ? 0 : paths.count - 1; return }
        let path = paths[current]
        let column = path.item % columns
        let first = current - path.item
        let count = groups[path.section].entries.count
        if down {
            let next = path.item - column + columns
            if next < count {
                selectedIndex = first + min(next + column, count - 1)
            } else if first + count < paths.count {
                let nextSection = paths[first + count].section
                selectedIndex = first + count + min(column, groups[nextSection].entries.count - 1)
            }
        } else if path.item >= columns {
            selectedIndex = current - columns
        } else if first > 0 {
            let previous = paths[first - 1]
            selectedIndex = first - 1 - max(0, previous.item % columns - column)
        }
    }

    @objc private func boundsChanged(_ notification: Notification) {
        // AppKit may resize the clip after the enclosing view's layout pass.
        if scroll.contentView.bounds.width != lastWidth {
            clearReports()
            updateLayout()
        }
        reportSection()
    }

    private func headerFrame(_ section: Int) -> NSRect? {
        flowLayout.layoutAttributesForSupplementaryView(
            ofKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section)
        )?.frame
    }

    private func clearReports() {
        if let reportedSection { quickLinks.report(reportedSection.id, frame: nil) }
        if let jumpHeader { quickLinks.report(jumpHeader.id, frame: nil) }
        reportedSection = nil
        jumpHeader = nil
    }

    private func reportSection() {
        guard showsHeaders, !populatedSections.isEmpty else { return }
        let viewport = scroll.contentView.bounds
        quickLinks.reportViewport(height: Double(viewport.height))
        let landing = viewport.minY + CGFloat(quickLinks.activationOffset) + 1
        func report(_ id: String, _ frame: NSRect) {
            quickLinks.report(id, frame: QuickLinkFrame(minY: Double(frame.minY - viewport.minY),
                                                       maxY: Double(frame.maxY - viewport.minY)))
        }
        if let jumpHeader {
            if jumpHeader.frame.intersects(viewport) {
                report(jumpHeader.id, jumpHeader.frame)
            } else {
                quickLinks.report(jumpHeader.id, frame: nil)
                self.jumpHeader = nil
            }
        }
        if let sectionRange, sectionRange.contains(landing), let reportedSection {
            report(reportedSection.id, reportedSection.frame)
            return
        }
        // A clip jump can arrive before AppKit updates the set of realized cells.
        // Find the last header above the activation line, not the last realized cell.
        var lower = 0, upper = populatedSections.count
        var end = CGFloat.infinity
        while lower < upper {
            let middle = (lower + upper) / 2
            guard let header = headerFrame(populatedSections[middle]), header.height > 0 else { return }
            if landing < header.minY {
                upper = middle
                end = header.minY
            } else {
                lower = middle + 1
            }
        }
        let section = populatedSections[max(0, lower - 1)]
        guard let header = headerFrame(section), header.minY < end else { return }
        sectionRange = header.minY..<end
        let id = groups[section].id
        if let old = reportedSection?.id, old != id, old != jumpHeader?.id {
            quickLinks.report(old, frame: nil)
        }
        reportedSection = (id, header)
        report(id, header)
        if jumpHeader == nil { onSection?(id) }
    }

    func numberOfSections(in collectionView: NSCollectionView) -> Int { groups.count }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        groups.indices.contains(section) ? groups[section].entries.count : 0
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: itemIdentifier, for: indexPath)
        if let item = item as? AKSongsItem, let entry = entry(at: indexPath) {
            item.configure(entry, grid: grid, session: session, scale: textScale)
            if let card = item.view as? AKSongsCardView {
                card.selected = collection.selectionIndexPaths.contains(indexPath)
                card.shopPulseRunning = { [weak self] in self?.shopPulseRunning == true }
                card.refreshShopPulse()
                if entry.highlight != nil || (!grid && entry.showsShopMembership) { pulseCards.add(card) }
                else { pulseCards.remove(card) }
            }
            item.onActivate = { [weak self] in self?.selectedID = entry.id; self?.onActivate?(entry.id) }
            item.onAction = { [weak self] in self?.onAction?(entry.id) }
            item.onMenu = { [weak self] event in
                guard let self, let view = self.collection.item(at: indexPath)?.view else { return }
                self.showMenu(for: entry.id, view: view, event: event)
            }
            item.menuProvider = { [weak self] in self?.menu(for: entry.id) }
        }
        return item
    }

    func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind, at indexPath: IndexPath) -> NSView {
        let view = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: headerIdentifier, for: indexPath)
        if let header = view as? AKSongsSectionHeader, groups.indices.contains(indexPath.section) {
            header.configure(groups[indexPath.section], scale: textScale)
        }
        return view
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        if let path = indexPaths.first, let entry = entry(at: path) { selectedID = entry.id; onSelection?(entry.id) }
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        if collectionView.selectionIndexPaths.isEmpty { selectedID = nil; onSelection?(nil) }
    }
}

/// The flow's row sizes are measured only when its data, width or text scale changes.
@MainActor
private final class AKSongsFlowLayout: NSCollectionViewFlowLayout {
    var groups: [AKSongsGroup] = []
    var columns = 1
    var width: CGFloat = 1
    var grid = false
    var textScale: CGFloat = 1
    var hasHeaders = false

    private struct Row {
        let section: Int
        let first: Int
        let count: Int
        let frame: NSRect
    }

    private var rows: [Row] = []
    private var headers: [NSRect] = []
    private var sectionStarts: [Int] = []
    private var needsMeasurement = true
    private var size = NSSize.zero
    private var itemWidth: CGFloat { max(1, floor((width - 36 - 12 * CGFloat(columns - 1)) / CGFloat(columns))) }

    override var collectionViewContentSize: NSSize { size }

    /// Only data, column, viewport-width or type changes require measuring every row again.
    func invalidateMeasurements() {
        needsMeasurement = true
        invalidateLayout()
    }

    override func prepare() {
        guard needsMeasurement else { return }
        needsMeasurement = false
        rows.removeAll(keepingCapacity: true)
        headers.removeAll(keepingCapacity: true)
        sectionStarts.removeAll(keepingCapacity: true)
        let cardWidth = itemWidth
        var plainHeight: CGFloat?
        var y: CGFloat = 0
        for (section, group) in groups.enumerated() {
            sectionStarts.append(rows.count)
            if hasHeaders {
                let height = max(34, AKSongsText.height(group.title, width: width - 36, style: .headline, scale: textScale) + 14)
                headers.append(NSRect(x: 0, y: y, width: width, height: height))
                y += height
            }
            y += 8
            var index = 0
            while index < group.entries.count {
                let count = min(columns, group.entries.count - index)
                var height = grid ? cardWidth : 0
                if !grid {
                    for item in index..<(index + count) {
                        let entry = group.entries[item]
                        // Nonwrapping, two-label rows have identical metrics within this layout pass.
                        let plain = textScale < 1.4 && !entry.title.isEmpty && !entry.subtitle.isEmpty
                            && entry.detail == nil && entry.action == nil
                            && entry.badges.isEmpty && entry.fields.isEmpty && entry.tiles.isEmpty
                        if plain, let plainHeight {
                            height = max(height, plainHeight)
                        } else {
                            let measured = AKSongsText.rowHeight(entry, width: cardWidth, scale: textScale)
                            if plain { plainHeight = measured }
                            height = max(height, measured)
                        }
                    }
                }
                rows.append(Row(section: section, first: index, count: count,
                                frame: NSRect(x: 18, y: y, width: width - 36, height: height)))
                y += height + 8
                index += count
            }
            y += 8
        }
        size = NSSize(width: width, height: max(0, y - 8))
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard groups.indices.contains(indexPath.section), groups[indexPath.section].entries.indices.contains(indexPath.item) else { return nil }
        let rowIndex = indexPath.item / columns
        guard sectionStarts.indices.contains(indexPath.section) else { return nil }
        let row = sectionStarts[indexPath.section] + rowIndex
        guard rows.indices.contains(row), rows[row].section == indexPath.section else { return nil }
        let value = rows[row]
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
        attributes.frame = NSRect(x: 18 + CGFloat(indexPath.item - value.first) * (itemWidth + 12),
                                  y: value.frame.minY, width: itemWidth, height: value.frame.height)
        return attributes
    }

    override func layoutAttributesForSupplementaryView(ofKind elementKind: NSCollectionView.SupplementaryElementKind,
                                                       at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard elementKind == NSCollectionView.elementKindSectionHeader, headers.indices.contains(indexPath.section) else { return nil }
        let attributes = NSCollectionViewLayoutAttributes(forSupplementaryViewOfKind: elementKind, with: indexPath)
        attributes.frame = headers[indexPath.section]
        return attributes
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        var found: [NSCollectionViewLayoutAttributes] = []
        var lower = 0, upper = headers.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if headers[middle].maxY <= rect.minY { lower = middle + 1 } else { upper = middle }
        }
        for section in lower..<headers.count {
            if headers[section].minY >= rect.maxY { break }
            guard headers[section].intersects(rect) else { continue }
            if let header = layoutAttributesForSupplementaryView(ofKind: NSCollectionView.elementKindSectionHeader,
                                                                 at: IndexPath(item: 0, section: section)) { found.append(header) }
        }
        lower = 0
        upper = rows.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if rows[middle].frame.maxY < rect.minY { lower = middle + 1 } else { upper = middle }
        }
        for index in lower..<rows.count {
            let row = rows[index]
            if row.frame.minY > rect.maxY { break }
            for item in row.first..<(row.first + row.count) {
                let path = IndexPath(item: item, section: row.section)
                if let attributes = layoutAttributesForItem(at: path), attributes.frame.intersects(rect) { found.append(attributes) }
            }
        }
        return found
    }

}

private final class AKSongsCollection: NSCollectionView {
    var onKey: ((NSEvent) -> Bool)?
    var onMenu: ((NSEvent) -> NSMenu?)?
    var onSecondary: ((NSEvent) -> Void)?

    /// The native item proxy repeats the card's identifier and omits supplementary headings.
    /// - Returns: Realized headings and cards in visual reading order.
    override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? {
        let cards = visibleItems().map(\.view)
        let headers = visibleSupplementaryViews(ofKind: NSCollectionView.elementKindSectionHeader)
        return (cards + headers).filter { !$0.isHidden && $0.frame.intersects(visibleRect) }.sorted {
            $0.frame.minY == $1.frame.minY ? $0.frame.minX < $1.frame.minX : $0.frame.minY < $1.frame.minY
        }
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
    override func menu(for event: NSEvent) -> NSMenu? { onMenu?(event) }
    override func rightMouseDown(with event: NSEvent) {
        guard onMenu?(event) != nil else { super.rightMouseDown(with: event); return }
        onSecondary?(event)
    }
}

private enum AKSongsText {
    @MainActor private static var shopActionMeasurement: (title: String, scale: CGFloat, width: CGFloat)?

    /// The Shop list's trailing group; a stacked action never reserves inline width.
    struct ShopListTrailing {
        static let indicatorSlot: CGFloat = 22
        static let indicatorSide: CGFloat = 18
        static let gap: CGFloat = 6
        static let textGap: CGFloat = 8
        static let actionHeight: CGFloat = 44

        let indicator: Bool
        let separate: Bool
        let actionWidth: CGFloat

        var width: CGFloat {
            let indicatorWidth = indicator ? Self.indicatorSlot : 0
            return separate ? indicatorWidth : indicatorWidth + (indicator && actionWidth > 0 ? Self.gap : 0) + actionWidth
        }

        var indicatorOffset: CGFloat {
            separate ? 0 : actionWidth + (indicator && actionWidth > 0 ? Self.gap : 0)
        }
    }

    static func font(_ style: NSFont.TextStyle, scale: CGFloat) -> NSFont {
        let base = NSFont.preferredFont(forTextStyle: style)
        return scale == 1 ? base : NSFontManager.shared.convert(base, toSize: base.pointSize * scale)
    }

    static func lineHeight(_ style: NSFont.TextStyle, scale: CGFloat) -> CGFloat {
        let font = font(style, scale: scale)
        return ceil(font.ascender - font.descender + font.leading)
    }

    static func height(_ text: String, width: CGFloat, style: NSFont.TextStyle, scale: CGFloat,
                       wrapping: Bool = true) -> CGFloat {
        guard !text.isEmpty, width > 0 else { return 0 }
        if !wrapping { return lineHeight(style, scale: scale) }
        let font = font(style, scale: scale)
        return ceil((text as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height)
    }

    /// The official action distinguishes Shop list rows from Songs' own membership badge and invalid-score action.
    @MainActor
    static func shopListTrailing(_ entry: AKSongsEntry, available: CGFloat, scale: CGFloat) -> ShopListTrailing? {
        guard let action = entry.action, entry.actionID?.hasPrefix("fst.shop.external.") == true else { return nil }
        let separate = !entry.rowIsButton || scale >= 1.4
        let indicator = entry.highlight == .leavingTomorrow
        guard !separate else { return ShopListTrailing(indicator: indicator, separate: true, actionWidth: 0) }
        let intrinsic: CGFloat
        if let measured = shopActionMeasurement, measured.title == action, measured.scale == scale {
            intrinsic = measured.width
        } else {
            let button = NSButton(title: action, target: nil, action: nil)
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = font(.caption1, scale: scale)
            intrinsic = max(60, ceil(button.fittingSize.width))
            shopActionMeasurement = (action, scale, intrinsic)
        }
        let reserved = indicator ? ShopListTrailing.indicatorSlot + ShopListTrailing.gap : 0
        let width = min(intrinsic, max(0, available - reserved))
        return ShopListTrailing(indicator: indicator, separate: false, actionWidth: width)
    }

    static func panel(_ entry: AKSongsEntry, width: CGFloat, scale: CGFloat) -> SongProfilePanelPolicy.Arrangement? {
        guard scale < 1.4, !entry.tiles.isEmpty, width >= SongProfilePanelPolicy.minimumRowWidth else { return nil }
        let half = SongProfilePanelPolicy.halfWidth(contentWidth: width - 24)
        return SongProfilePanelPolicy.arrangement(width: half, tiles: entry.tiles,
            overview: !entry.filteredChart, scale: scale)
    }

    @MainActor
    static func rowHeight(_ entry: AKSongsEntry, width: CGFloat, scale: CGFloat) -> CGFloat {
        let base: CGFloat = width < 480 ? 78 : 72
        let action = entry.action != nil
        let separate = !entry.rowIsButton || (scale >= 1.4 && action)
        let panel = panel(entry, width: width, scale: scale)
        let badgeText = entry.showsShopMembership ? "In Item Shop" : nil
        let badge = scale >= 1.4 ? badgeText.map {
            ($0 as NSString).size(withAttributes: [.font: font(.caption1, scale: scale)]).width + 28
        } ?? 0 : 0
        let indicator: CGFloat = scale >= 1.4 && entry.highlight == .leavingTomorrow ? 22 : 0
        let half = SongProfilePanelPolicy.halfWidth(contentWidth: width - 24)
        let listWidth = panel == nil ? width - 78 : half - 54
        let shopTrailing = shopListTrailing(entry, available: max(0, listWidth), scale: scale)
        let available: CGFloat
        if let shopTrailing {
            let trailing = shopTrailing.width
            available = max(1, listWidth - (trailing > 0 ? trailing + ShopListTrailing.textGap : 0))
        } else {
            available = max(1, listWidth - badge - indicator)
        }
        let title = max(20, height(entry.title, width: available, style: .headline, scale: scale, wrapping: scale >= 1.4))
        let subtitle = max(18, height(entry.subtitle, width: available, style: .subheadline, scale: scale, wrapping: scale >= 1.4))
        let chipCount = panel == nil ? chipRows(entry.badges.count, width: max(1, width - 24), scale: scale) : 0
        let fields = panel == nil ? fieldHeight(entry.fields, width: max(1, width - 78), scale: scale) : 0
        let detail = panel == nil ? entry.detail.map {
            height($0, width: available, style: .caption1, scale: scale, wrapping: scale >= 1.4)
        } ?? 0 : 0
        var panelHeight: CGFloat = 0
        if let panel, let first = entry.tiles.first {
            let lines = (entry.tiles.count + panel.columns - 1) / panel.columns
            let contentHeight = entry.filteredChart
                ? fieldHeight(first.fields, width: half - SongProfilePanelPolicy.tileChrome, scale: scale)
                : max(24, 24 * scale)
            panelHeight = CGFloat(lines) * max(44, contentHeight + 16) + CGFloat(lines - 1) * SongProfilePanelPolicy.tileSpacing
        }
        let content: CGFloat
        if chipCount > 0 {
            content = max(chipTopLineHeight(title: title, subtitle: subtitle)
                + SongRowLayoutPolicy.chipLinesTopGap + chipHeight(rows: chipCount, scale: scale), panelHeight)
        } else {
            content = max(title + subtitle + 8 + max(fields, detail), panelHeight)
        }
        let actionHeight: CGFloat = separate && action ? 44 : 0
        return max(base, 16 + content + (actionHeight > 0 ? actionHeight + 8 : 0))
    }

    /// - Returns: The artwork/title band above a mounted chip strip.
    static func chipTopLineHeight(title: CGFloat, subtitle: CGFloat) -> CGFloat {
        max(44, title + subtitle + 2)
    }

    /// - Returns: The height of all chip lines, excluding the gap above them.
    static func chipHeight(rows: Int, scale: CGFloat) -> CGFloat {
        guard rows > 0 else { return 0 }
        return CGFloat(rows) * 34 * max(1, scale) + CGFloat(rows - 1) * SongRowLayoutPolicy.chipGap
    }

    static func chipRows(_ count: Int, width: CGFloat, scale: CGFloat) -> Int {
        guard count > 0 else { return 0 }
        let size = 34 * max(1, scale)
        let fit = max(1, Int((width + 6) / (size + 6)))
        return (count + fit - 1) / fit
    }

    /// Measure and optionally place pills in reading order, using top-down offsets within the field area.
    /// - Returns: The height of all lines, including their interline gaps.
    @discardableResult
    static func fieldHeight(_ fields: [SongMetadataField], width: CGFloat, scale: CGFloat,
                            place: ((Int, NSRect) -> Void)? = nil) -> CGFloat {
        guard !fields.isEmpty else { return 0 }
        var x: CGFloat = 0, y: CGFloat = 0
        let height = max(24, 24 * scale)
        for (index, field) in fields.enumerated() {
            let size = fieldWidth(field, scale: scale)
            if x > 0 && x + size > width { y += height + 6; x = 0 }
            place?(index, NSRect(x: x, y: y, width: min(size, width), height: height))
            x += size + 6
        }
        return y + height
    }

    static func fieldWidth(_ field: SongMetadataField, scale: CGFloat) -> CGFloat {
        let text = fieldText(field)
        let measured = ceil((text as NSString).size(withAttributes: [.font: font(.body, scale: scale)]).width)
        switch field {
        case .season: return max(48, measured + 12)
        case .percentile: return max(80, measured + 12)
        case .accuracy: return max(66, measured + 12)
        case .intensity: return 62 * max(1, scale)
        case .lastPlayed, .lastPlayedChart: return max(108, measured + 12)
        case let .stars(count, _): return max(24, 24 * scale) * CGFloat(min(5, max(1, count)))
        default: return max(32, measured + 12)
        }
    }

    static func fieldText(_ field: SongMetadataField) -> String {
        switch field {
        case let .score(value): value.formatted()
        case let .scoreOverMax(score, max): "\(score.formatted()) / \(max?.formatted() ?? "—")"
        case let .accuracy(value, combo, percentageVisible, tint):
            if !combo && value != nil && tint == nil { "Accuracy display unavailable" }
            else if percentageVisible, let value { "\(ScoreFormatting.accuracy(value))%" }
            else { combo ? "FC" : "—" }
        case let .percentile(text, _): text
        case let .stars(count, _): "\(count)"
        case let .season(number, _): "S\(number)"
        case let .intensity(raw): "Intensity \(Int(DifficultyMeter.displayLevel(level: raw, raw: true)))"
        case let .difficulty(number): ["E", "M", "H", "X"].indices.contains(number) ? ["E", "M", "H", "X"][number] : "?"
        case let .lastPlayed(text), let .lastPlayedChart(text, _): text
        case let .maxScore(text, _): text
        }
    }
}

private final class AKSongsSectionHeader: NSView {
    private let title = NSTextField(labelWithString: "")
    override init(frame: NSRect) {
        super.init(frame: frame)
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = .preferredFont(forTextStyle: .headline)
        addSubview(title)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 4),
            title.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -4),
        ])
        AKLayout.heading(self)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    func configure(_ group: AKSongsGroup, scale: CGFloat) {
        title.stringValue = group.title
        title.font = AKSongsText.font(.headline, scale: scale)
        title.maximumNumberOfLines = 0
        title.lineBreakMode = .byWordWrapping
        setAccessibilityIdentifier("fst.songs.section.\(group.id)")
        setAccessibilityLabel(group.spokenTitle ?? group.title)
    }
}

private final class AKSongsItem: NSCollectionViewItem {
    var onActivate: (() -> Void)?
    var onAction: (() -> Void)?
    var onMenu: ((NSEvent?) -> Void)?
    var menuProvider: (() -> NSMenu?)?
    override func loadView() { view = AKSongsCardView() }
    func configure(_ entry: AKSongsEntry, grid: Bool, session: FestivalSession?, scale: CGFloat) {
        guard let card = view as? AKSongsCardView else { return }
        card.configure(entry, grid: grid, session: session, scale: scale)
        card.onActivate = { [weak self] in self?.onActivate?() }
        card.onAction = { [weak self] in self?.onAction?() }
        card.onMenu = { [weak self] event in self?.onMenu?(event) }
        card.menuProvider = { [weak self] in self?.menuProvider?() }
    }
    override var isSelected: Bool {
        didSet { (view as? AKSongsCardView)?.selected = isSelected }
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        view.layer?.removeAnimation(forKey: AKReflow.key)
        (view as? AKSongsCardView)?.reset()
        onActivate = nil
        onAction = nil
        onMenu = nil
        menuProvider = nil
    }
}

private final class AKSongsCardView: AKCardView {
    override var isFlipped: Bool { false }
    private let image = AKArtworkTileView(frame: .zero)
    private let scrim = AKSongsScrim()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let badge = NSTextField(labelWithString: "")
    private let leaving = NSImageView()
    private let action = NSButton(title: "", target: nil, action: nil)
    private var chips: [AKSongsChip] = []
    private var pills: [AKSongsPill] = []
    private var panel = AKSongsProfilePanel()
    private var pulse: ShopPulseView?
    private var grid = false
    private var scale: CGFloat = 1
    private var entry: AKSongsEntry?
    private var button = true
    private var panelMounted: Bool?
    var shopPulseRunning: (() -> Bool)?
    var onActivate: (() -> Void)?
    var onAction: (() -> Void)?
    var onMenu: ((NSEvent?) -> Void)?
    var menuProvider: (() -> NSMenu?)?
    var selected = false {
        didSet {
            guard selected != oldValue else { return }
            setAccessibilitySelected(selected)
            needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // List labels share the card's backing store. Grid text must composite above the artwork layer.
        canDrawSubviewsIntoLayer = true
        image.layer?.cornerRadius = 6
        addSubview(image)
        scrim.isHidden = true
        scrim.setAccessibilityElement(false)
        addSubview(scrim)
        for label in [title, subtitle, detail, badge] {
            label.setAccessibilityElement(false)
            label.cell?.setAccessibilityElement(false)
            label.setAccessibilityChildren([])
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            addSubview(label)
        }
        badge.wantsLayer = true
        badge.layer?.masksToBounds = true
        leaving.wantsLayer = true
        leaving.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)
        leaving.imageScaling = .scaleProportionallyDown
        leaving.setAccessibilityElement(false)
        leaving.cell?.setAccessibilityElement(false)
        leaving.setAccessibilityChildren([])
        addSubview(leaving)
        addSubview(panel)
        title.font = .preferredFont(forTextStyle: .headline)
        subtitle.font = .preferredFont(forTextStyle: .subheadline)
        detail.font = .preferredFont(forTextStyle: .caption1)
        badge.font = .preferredFont(forTextStyle: .caption1)
        action.bezelStyle = .rounded
        action.controlSize = .small
        action.font = .preferredFont(forTextStyle: .caption1)
        action.target = self
        action.action = #selector(activateAction)
        addSubview(action)
        setAccessibilityRole(.button)
        setAccessibilityEnabled(true)
        setAccessibilityElement(true)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refreshShopPulse() }
    override func viewDidHide() { super.viewDidHide(); refreshShopPulse() }
    override func viewDidUnhide() { super.viewDidUnhide(); refreshShopPulse() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshShopPulse() }

    override func refreshSurface() {
        super.refreshSurface()
        refreshShopPulse()
    }

    func configure(_ entry: AKSongsEntry, grid: Bool, session: FestivalSession?, scale: CGFloat) {
        if self.grid != grid { canDrawSubviewsIntoLayer = !grid }
        // Changing subview compositing can replace AppKit's backing layer.
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        self.grid = grid
        self.entry = entry
        button = entry.rowIsButton
        scrim.isHidden = !grid
        if self.scale != scale {
            self.scale = scale
            title.font = AKSongsText.font(.headline, scale: scale)
            subtitle.font = AKSongsText.font(.subheadline, scale: scale)
            let caption = AKSongsText.font(.caption1, scale: scale)
            detail.font = caption
            badge.font = caption
            action.font = caption
            for label in [title, subtitle, detail] {
                label.maximumNumberOfLines = scale >= 1.4 ? 0 : 1
                label.lineBreakMode = scale >= 1.4 ? .byWordWrapping : .byTruncatingTail
            }
        }
        if title.stringValue != entry.title { title.stringValue = entry.title }
        if subtitle.stringValue != entry.subtitle { subtitle.stringValue = entry.subtitle }
        let detailText = entry.detail ?? ""
        if detail.stringValue != detailText { detail.stringValue = detailText }
        detail.textColor = entry.detailGold ? BrandTokens.gold.nsColor : .labelColor
        let badgeText = grid ? (entry.highlight == .leavingTomorrow ? ShopHighlight.leavingTomorrow.label : "")
            : (entry.showsShopMembership ? "In Item Shop" : "")
        if badge.stringValue != badgeText { badge.stringValue = badgeText }
        badge.isHidden = badgeText.isEmpty
        badge.alignment = grid ? .center : .left
        leaving.isHidden = grid || entry.highlight != .leavingTomorrow
        detail.isHidden = grid || detailText.isEmpty
        detail.toolTip = entry.detail
        if action.title != (entry.action ?? "") { action.title = entry.action ?? "" }
        action.isHidden = entry.action == nil
        action.setAccessibilityIdentifier(entry.actionID)
        action.setAccessibilityLabel(entry.actionAccessibility ?? entry.action)
        setAccessibilityChildren(action.isHidden ? [] : [action])
        setAccessibilityIdentifier(entry.identifier)
        setAccessibilityLabel(entry.accessibility)
        setAccessibilityHelp(entry.action == nil ? nil : entry.action)
        setAccessibilityRole(button ? .button : .staticText)
        setAccessibilityEnabled(button)
        panelMounted = nil
        detail.alphaValue = entry.badges.isEmpty && entry.fields.isEmpty ? 1 : 0
        if let session {
            image.bind(entry.artwork, session: session, allowNetwork: true,
                       maxPixels: ArtworkTile.decodedEdge(for: grid ? 220 : 44))
        } else {
            image.reset()
        }
        refreshShopPulse()
        needsLayout = true
    }

    func reset() {
        image.reset()
        entry = nil
        shopPulseRunning = nil
        refreshShopPulse()
        clearMetadata()
        selected = false
        badge.stringValue = ""
        badge.isHidden = true
        leaving.isHidden = true
        action.setAccessibilityIdentifier(nil)
        action.setAccessibilityLabel(nil)
        setAccessibilityIdentifier(nil)
        setAccessibilityLabel(nil)
        setAccessibilityHelp(nil)
        setAccessibilityChildren([])
        detail.alphaValue = 1
        detail.textColor = .labelColor
    }

    /// - Returns: Whether the native appearance or either accessibility contrast setting is high.
    private var shopHighContrast: Bool {
        let settings = surfaceSettings()
        return settings.systemContrast || settings.moreContrast
            || effectiveAppearance.name == .accessibilityHighContrastAqua
            || effectiveAppearance.name == .accessibilityHighContrastDarkAqua
    }

    /// - Parameter tone: The published offer state.
    /// - Returns: The brand outline or its native high-contrast counterpart.
    private func shopOutline(_ tone: ShopStatusTone) -> NSColor {
        if shopHighContrast {
            return tone == .new ? .systemYellow : tone == .leaving ? .systemRed : .systemGreen
        }
        return tone.borderColor.nsColor
    }

    /// - Returns: The red indicator surface, using native contrast when requested.
    private var shopIndicator: NSColor { shopHighContrast ? .systemRed : BrandTokens.statusRed.nsColor }

    /// Songs' ordinary membership pulses green; Shop's plain offers have no pulse.
    func refreshShopPulse() {
        let tone = entry.flatMap { entry in
            entry.highlight.map(ShopStatusTone.init(highlight:))
                ?? (!grid && entry.showsShopMembership ? ShopStatusTone.inShop : nil)
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.borderColor = (self.entry?.highlight.flatMap { ShopStatusTone(highlight: $0) }.map(self.shopOutline)
                ?? .separatorColor).cgColor
            self.leaving.layer?.backgroundColor = self.shopIndicator.cgColor
        }
        let pill = grid && entry?.highlight == .leavingTomorrow
        badge.drawsBackground = pill
        badge.backgroundColor = pill ? shopIndicator : .clear
        badge.textColor = pill ? .white : .labelColor
        badge.layer?.cornerRadius = pill ? 11 : 0
        leaving.contentTintColor = .white
        guard let tone else {
            if let pulse {
                pulse.isHidden = true
                pulse.apply(.init(shape: .roundedStroke(cornerRadius: 10, lineWidth: 2),
                                  color: BrandTokens.diffPillEasy, period: ShopRowPulseBorder.period,
                                  restingOpacity: 0, running: false, opacity: { _ in 0 }),
                            color: NSColor.clear.cgColor)
            }
            return
        }
        let pulse = pulse ?? {
            let view = ShopPulseView(frame: .zero)
            view.setAccessibilityRole(.unknown)
            view.setAccessibilityChildren([])
            addSubview(view)
            self.pulse = view
            return view
        }()
        pulse.isHidden = false
        let running = window != nil && !isHiddenOrHasHiddenAncestor && shopPulseRunning?() == true
        let color = tone.borderColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            pulse.apply(.init(shape: .roundedStroke(cornerRadius: 10, lineWidth: 2), color: color,
                              period: ShopRowPulseBorder.period, restingOpacity: ShopRowPulseBorder.peak,
                              running: running, opacity: { ShopRowPulseBorder.opacity(at: $0, animating: true) }),
                        color: self.shopOutline(tone).cgColor)
        }
    }

    /// Release the previous song's score controls before rebinding or changing presentation.
    private func clearMetadata() {
        for chip in chips { chip.removeFromSuperview() }
        for pill in pills { pill.removeFromSuperview() }
        chips = []; pills = []
        panel.configure(nil, scale: 1)
        panel.setAccessibilityIdentifier(nil)
        panel.isHidden = true
        panelMounted = nil
    }

    @objc private func activateAction() { onAction?() }

    override func mouseDown(with event: NSEvent) {
        if button, event.clickCount == 1 { onActivate?() }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }

    override func rightMouseDown(with event: NSEvent) {
        guard menuProvider?() != nil else { super.rightMouseDown(with: event); return }
        onMenu?(event)
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard menuProvider?() != nil else { return false }
        onMenu?(nil)
        return true
    }

    override func accessibilityPerformPress() -> Bool {
        guard button else { return false }
        onActivate?()
        return true
    }

    override func layout() {
        super.layout()
        guard let entry else { return }
        let bounds = bounds
        if let pulse, pulse.frame != bounds { pulse.frame = bounds }
        let actionWidth = action.isHidden ? 0 : max(60, ceil(action.fittingSize.width))
        let separate = !button || (scale >= 1.4 && !action.isHidden)
        let panelArrangement = AKSongsText.panel(entry, width: bounds.width, scale: scale)
        let mounted = panelArrangement != nil
        if mounted != panelMounted {
            clearMetadata()
            panelMounted = mounted
            panel.isHidden = !mounted
            if mounted {
                panel.configure(entry, scale: scale)
            } else {
                panel.setAccessibilityIdentifier("fst.songs.profile-panel.\(entry.id)")
                chips = entry.badges.map { AKSongsChip($0) }
                for chip in chips { addSubview(chip) }
                pills = entry.fields.map { AKSongsPill($0, scale: scale) }
                for pill in pills { addSubview(pill) }
            }
            setAccessibilityLabel(mounted ? (entry.panelAccessibility ?? entry.accessibility) : entry.accessibility)
            setAccessibilityChildren((action.isHidden ? [] : [action]) + (mounted ? [panel] : []))
        }
        if grid {
            let stroke = layer?.borderWidth ?? 0
            image.frame = bounds.insetBy(dx: stroke, dy: stroke)
            scrim.frame = NSRect(x: stroke, y: stroke, width: image.frame.width, height: min(74, image.frame.height))
            let textWidth = max(0, bounds.width - 28)
            let subtitleHeight = max(18, AKSongsText.height(subtitle.stringValue, width: textWidth, style: .subheadline,
                                                           scale: scale, wrapping: scale >= 1.4))
            let titleHeight = max(22, AKSongsText.height(title.stringValue, width: textWidth, style: .headline,
                                                        scale: scale, wrapping: scale >= 1.4))
            scrim.frame.size.height = min(image.frame.height * 0.75, max(74, titleHeight + subtitleHeight + 22))
            subtitle.frame = NSRect(x: 14, y: 10, width: textWidth, height: subtitleHeight)
            title.frame = NSRect(x: 14, y: subtitle.frame.maxY + 4, width: textWidth, height: titleHeight)
            detail.frame = .zero
            let badgeWidth = min(max(0, bounds.width - 24), badge.fittingSize.width + 12)
            badge.frame = NSRect(x: bounds.width - 12 - badgeWidth, y: max(0, bounds.height - 30), width: badgeWidth, height: 22)
            if actionWidth > 0 {
                let full = !button || scale >= 1.4
                let actionTop = full && !badge.isHidden ? 82 : 70
                action.frame = NSRect(x: 12, y: max(0, bounds.height - CGFloat(actionTop)),
                                      width: full ? max(0, bounds.width - 24) : actionWidth, height: full ? 44 : 28)
            }
        } else {
            let x: CGFloat = 66
            let half = SongProfilePanelPolicy.halfWidth(contentWidth: bounds.width - 24)
            let right = mounted ? 12 + half : bounds.width - 12
            let available = max(0, right - x)
            let shopTrailing = AKSongsText.shopListTrailing(entry, available: available, scale: scale)
            let badgeWidth = badge.isHidden ? 0 : ceil(badge.fittingSize.width)
            let indicator = leaving.isHidden ? 0 : 22
            let trailing = shopTrailing?.width ?? min(available, separate ? badgeWidth + CGFloat(indicator) : max(badgeWidth + CGFloat(indicator), actionWidth))
            let textGap = shopTrailing == nil ? 8 : AKSongsText.ShopListTrailing.textGap
            let textWidth = max(1, available - (trailing > 0 ? trailing + textGap : 0))
            let titleHeight = max(20, AKSongsText.height(title.stringValue, width: textWidth, style: .headline, scale: scale,
                                                        wrapping: scale >= 1.4))
            let subtitleHeight = max(18, AKSongsText.height(subtitle.stringValue, width: textWidth, style: .subheadline, scale: scale,
                                                           wrapping: scale >= 1.4))
            let top = bounds.height - (detail.isHidden && entry.badges.isEmpty && entry.fields.isEmpty ? 16 : 8)
            let titleLine = max(20, AKSongsText.lineHeight(.headline, scale: scale))
            let topLineCenter = top - min(titleHeight, titleLine) / 2
            let chipTopLine = AKSongsText.chipTopLineHeight(title: titleHeight, subtitle: subtitleHeight)
            let artY = !mounted && !chips.isEmpty
                ? top - chipTopLine + (chipTopLine - 44) / 2 : max(0, (bounds.height - 44) / 2)
            image.frame = NSRect(x: 10, y: artY, width: 44, height: 44)
            title.frame = NSRect(x: x, y: top - titleHeight, width: textWidth, height: titleHeight)
            subtitle.frame = NSRect(x: x, y: title.frame.minY - subtitleHeight - 2, width: textWidth, height: subtitleHeight)
            let detailHeight = max(16, AKSongsText.height(detail.stringValue, width: textWidth, style: .caption1, scale: scale,
                                                         wrapping: scale >= 1.4))
            if !detail.isHidden { detail.frame = NSRect(x: x, y: max(4, subtitle.frame.minY - detailHeight - 4),
                                                       width: textWidth, height: detailHeight) }
            if !badge.isHidden {
                badge.frame = NSRect(x: right - badgeWidth, y: bounds.height - 24, width: badgeWidth, height: 18)
            }
            if !leaving.isHidden {
                if let shopTrailing {
                    let side = AKSongsText.ShopListTrailing.indicatorSide
                    let slot = AKSongsText.ShopListTrailing.indicatorSlot
                    leaving.frame = NSRect(x: max(x, right - shopTrailing.indicatorOffset - slot + (slot - side) / 2),
                                           y: topLineCenter - side / 2, width: side, height: side)
                } else {
                    leaving.frame = NSRect(x: max(x, right - badgeWidth - 24), y: bounds.height - 24, width: 18, height: 18)
                }
                leaving.layer?.cornerRadius = 9
            }
            if !action.isHidden {
                if separate {
                    action.frame = NSRect(x: 10, y: 6, width: max(0, bounds.width - 20), height: 44)
                } else if let shopTrailing {
                    action.frame = NSRect(x: right - shopTrailing.actionWidth, y: topLineCenter - AKSongsText.ShopListTrailing.actionHeight / 2,
                                          width: shopTrailing.actionWidth, height: AKSongsText.ShopListTrailing.actionHeight)
                } else {
                    action.frame = NSRect(x: right - trailing, y: badge.isHidden ? bounds.midY - 22 : 4,
                                          width: trailing, height: 44)
                }
            }
            if !mounted && !chips.isEmpty {
                let chipWidth = max(1, bounds.width - 24)
                let size = 34 * max(1, scale)
                let count = AKSongsText.chipRows(chips.count, width: chipWidth, scale: scale)
                let base = chips.count / count, extra = chips.count % count
                var first = 0
                for row in 0..<count {
                    let end = first + base + (row < extra ? 1 : 0)
                    let width = CGFloat(end - first) * size + CGFloat(max(0, end - first - 1)) * 6
                    for index in first..<end {
                        chips[index].frame = NSRect(x: 12 + max(0, (chipWidth - width) / 2) + CGFloat(index - first) * (size + 6),
                            y: top - chipTopLine - SongRowLayoutPolicy.chipLinesTopGap - size
                                - CGFloat(row) * (size + SongRowLayoutPolicy.chipGap), width: size, height: size)
                    }
                    first = end
                }
            }
            if !mounted && !pills.isEmpty {
                let width = max(1, bounds.width - 78)
                let widths = pills.map { AKSongsText.fieldWidth($0.field, scale: scale) }
                var lines: [[Int]] = [[]], used: CGFloat = 0
                for (index, size) in widths.enumerated() {
                    if used > 0 && used + size > width { lines.append([]); used = 0 }
                    lines[lines.count - 1].append(index)
                    used += size + 6
                }
                for (line, indices) in lines.enumerated() {
                    let total = indices.reduce(CGFloat.zero) { $0 + widths[$1] + 6 } - 6
                    var px = max(0, width - total)
                    let y = max(4, subtitle.frame.minY - 28 * scale) - CGFloat(line) * (max(24, 24 * scale) + 6)
                    for index in indices {
                        let size = widths[index]
                        pills[index].frame = NSRect(x: x + px, y: y, width: min(width, size), height: max(24, 24 * scale))
                        px += size + 6
                    }
                }
            }
            if let panelArrangement {
                panel.frame = NSRect(x: bounds.width - 12 - half, y: 8, width: half, height: max(0, bounds.height - 16))
                panel.arrangement = panelArrangement
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if selected {
            NSColor.selectedContentBackgroundColor.withAlphaComponent(0.28).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9).fill()
        }
    }
}

/// Distinct, decorative chart status surfaces; the parent row speaks the full source-ordered name.
private final class AKSongsChip: NSView {
    private let icon = NSImageView()
    private let badge: SongInstrumentBadge

    init(_ badge: SongInstrumentBadge) {
        self.badge = badge
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.backgroundColor = badge.status.fillColor.nsColor.cgColor
        layer?.borderColor = badge.status.strokeColor.nsColor.cgColor
        icon.image = InstrumentIcon.menuPlatformImage(for: badge.instrument, keyboard: false)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        addSubview(icon)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func layout() {
        super.layout()
        icon.frame = bounds.insetBy(dx: 5, dy: 5)
    }
}

/// A typed metadata pill; the row owns the full spoken field order.
private final class AKSongsPill: NSView {
    let field: SongMetadataField
    private let text = NSTextField(labelWithString: "")
    private var stars: [NSImageView] = []

    init(_ field: SongMetadataField, scale: CGFloat) {
        self.field = field
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        text.font = AKSongsText.font(.body, scale: scale)
        text.stringValue = AKSongsText.fieldText(field)
        text.alignment = .center
        text.maximumNumberOfLines = 1
        text.setAccessibilityElement(false)
        addSubview(text)
        setAccessibilityElement(false)
        switch field {
        case .score, .scoreOverMax:
            text.textColor = .labelColor
            layer?.borderWidth = 0
        case let .accuracy(_, combo, _, tint):
            text.textColor = combo ? BrandTokens.gold.nsColor : .labelColor
            if combo {
                layer?.borderWidth = 0
                let outline = CAShapeLayer()
                outline.name = "gold-outline"
                outline.fillColor = NSColor.clear.cgColor
                outline.strokeColor = BrandTokens.gold.nsColor.cgColor
                outline.lineWidth = 2
                layer?.addSublayer(outline)
            } else if let tint {
                layer?.backgroundColor = NSColor(red: CGFloat(tint.red) / 255, green: CGFloat(tint.green) / 255,
                                                  blue: CGFloat(tint.blue) / 255, alpha: 0.3).cgColor
            }
        case let .percentile(_, tier):
            text.textColor = tier == .ordinary ? .labelColor : BrandTokens.gold.nsColor
            if tier == .topOne {
                layer?.borderWidth = 0
                let outline = CAShapeLayer()
                outline.name = "gold-outline"
                outline.fillColor = NSColor.clear.cgColor
                outline.strokeColor = BrandTokens.gold.nsColor.cgColor
                outline.lineWidth = 2
                layer?.addSublayer(outline)
            } else {
                layer?.borderColor = tier == .topFive ? BrandTokens.gold.nsColor.cgColor : NSColor.separatorColor.cgColor
            }
        case let .season(_, current):
            layer?.backgroundColor = (current ? BrandTokens.textSecondary : BrandTokens.surfaceSubtle).nsColor.cgColor
            text.textColor = (current ? BrandTokens.surfaceSubtle : BrandTokens.textSecondary).nsColor
        case let .stars(count, gold):
            text.isHidden = true
            for _ in 0..<min(5, max(1, count)) {
                let image = NSImageView()
                image.image = StarRating.image(gold: gold)
                image.imageScaling = .scaleProportionallyUpOrDown
                image.setAccessibilityElement(false)
                addSubview(image)
                stars.append(image)
            }
            layer?.borderWidth = 0
        case let .difficulty(number):
            let colors = [BrandTokens.diffPillEasy, BrandTokens.diffPillMedium, BrandTokens.diffPillHard, BrandTokens.diffPillExpert]
            if colors.indices.contains(number) { layer?.backgroundColor = colors[number].nsColor.cgColor }
            text.textColor = (number == 0 || number == 2 ? BrandTokens.cardBackground : BrandTokens.textPrimary).nsColor
        case .intensity:
            text.isHidden = true
            layer?.borderWidth = 0
            layer?.backgroundColor = nil
        default: layer?.backgroundColor = BrandTokens.surfaceMuted.nsColor.cgColor
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func layout() {
        super.layout()
        text.frame = bounds.insetBy(dx: 4, dy: 2)
        if !stars.isEmpty {
            let side = min(bounds.height, bounds.width / CGFloat(stars.count))
            for (index, star) in stars.enumerated() {
                star.frame = NSRect(x: CGFloat(index) * side, y: (bounds.height - side) / 2, width: side, height: side)
            }
        }
        if let outline = layer?.sublayers?.first(where: { $0.name == "gold-outline" }) as? CAShapeLayer {
            outline.frame = bounds
            outline.path = GoldSkewBadgeShape(skewed: true, insetAmount: 1).path(in: bounds).cgPath
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard case let .intensity(raw) = field else { return }
        AKDifficultyMeter.drawBars(level: raw, in: self)
    }
}

/// The selected profile's score cards stay inside the single Songs row.
private final class AKSongsProfilePanel: NSView {
    private var entry: AKSongsEntry?
    private var scale: CGFloat = 1
    private var cards: [NSView] = []
    var arrangement: SongProfilePanelPolicy.Arrangement? {
        didSet { if arrangement != oldValue { needsLayout = true } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Profile scores")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func configure(_ entry: AKSongsEntry?, scale: CGFloat) {
        guard self.entry?.id != entry?.id || self.entry?.tiles != entry?.tiles || self.scale != scale
            || self.entry?.keyboard != entry?.keyboard else { return }
        self.entry = entry
        self.scale = scale
        for card in cards { card.removeFromSuperview() }
        cards = []
        for tile in entry?.tiles ?? [] {
            let card = NSView()
            card.wantsLayer = true
            card.layer?.cornerRadius = 8
            card.layer?.backgroundColor = BrandTokens.surfaceMuted.nsColor.withAlphaComponent(0.35).cgColor
            card.layer?.borderWidth = AKLayout.increasedContrast ? 1 : 0
            card.layer?.borderColor = NSColor.labelColor.cgColor
            card.setAccessibilityIdentifier("fst.songs.profile-panel.\(entry?.id ?? "").\(tile.id)")
            card.setAccessibilityLabel(tile.announcement)
            card.setAccessibilityRole(.staticText)
            card.setAccessibilityElement(true)
            let icon = NSImageView()
            switch tile.subject {
            case let .chart(chart):
                icon.image = InstrumentIcon.menuPlatformImage(for: chart, keyboard: entry?.keyboard == true)
            case let .band(type, _):
                icon.image = NSImage(systemSymbolName: type.symbolName, accessibilityDescription: nil)
            }
            icon.setAccessibilityElement(false)
            card.addSubview(icon)
            for field in tile.fields {
                let pill = AKSongsPill(field, scale: scale)
                card.addSubview(pill)
            }
            addSubview(card)
            cards.append(card)
        }
        setAccessibilityChildren(cards)
        setAccessibilityIdentifier(entry.map { "fst.songs.profile-panel.\($0.id)" })
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let arrangement, let entry else { return }
        let columns = max(1, arrangement.columns)
        let spacing = SongProfilePanelPolicy.tileSpacing
        let width = (bounds.width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let height = entry.filteredChart ? bounds.height : max(44, max(24, 24 * scale) + 16)
        for (index, card) in cards.enumerated() {
            let row = index / columns, column = index % columns
            card.frame = NSRect(x: CGFloat(column) * (width + spacing), y: bounds.height - height - CGFloat(row) * (height + spacing),
                                width: width, height: height)
            let side = SongProfilePanelPolicy.tileIconSlot
            if let icon = card.subviews.first as? NSImageView {
                icon.frame = NSRect(x: 8, y: (height - side) / 2, width: side, height: side)
            }
            let pills = card.subviews.compactMap { $0 as? AKSongsPill }
            let visible = pills.filter { pill in
                pill.isHidden = arrangement.dropsStars && pill.field.id == .stars
                return !pill.isHidden
            }
            let inner = max(1, width - SongProfilePanelPolicy.tileChrome)
            AKSongsText.fieldHeight(visible.map(\.field), width: inner, scale: scale) { index, frame in
                visible[index].frame = NSRect(x: 16 + side + frame.minX, y: height - 8 - frame.maxY,
                                              width: frame.width, height: frame.height)
            }
        }
    }
}

private final class AKSongsScrim: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.64).setFill()
        NSBezierPath(rect: bounds).fill()
    }
}
#endif
