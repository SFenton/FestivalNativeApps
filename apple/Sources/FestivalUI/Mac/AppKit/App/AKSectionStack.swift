#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Retained section stack

/// The section path stays in `MacNavigationModel`; controllers and reading positions stay alive here.
@MainActor
final class AKSectionStack: NSViewController {
    let section: FestivalSection
    private let context: AKContext
    private let root: NSViewController
    private var pages: [AppRoute: NSViewController] = [:]
    private var identities: [AppRoute: AnyHashable] = [:]
    private var positions: [ObjectIdentifier: NSPoint] = [:]
    private var current: [NSViewController] = []
    private let divider = NSView()
    private let detailPane = NSView()
    let reflow = AKReflow()
    private var generation = 0
    private var pending: [AppRoute: Task<Void, Never>] = [:]
    private var covered = false
    private var observers: [NSObjectProtocol] = []
    private var workspaceObserver: NSObjectProtocol?
    private var selectionScheduled = false
    private var selectedButtons: [NSView] = []
    private var synchronizedRival: (id: String, scope: RivalScope?)?
    private var writingSelection = false
    private let increasedContrast: () -> Bool
    var backgroundModeDidChange: (() -> Void)?

    /// - Parameters:
    ///   - section: The root section.
    ///   - context: The owning section context.
    ///   - rootFactory: The native route factory that creates this section's root.
    ///   - increasedContrast: The system and app preference, injectable for rendered native evidence.
    init(section: FestivalSection, context: AKContext,
         rootFactory: (@MainActor (FestivalSection, AKContext) -> NSViewController)? = nil,
         increasedContrast: @escaping () -> Bool = { AKLayout.increasedContrast }) {
        self.section = section
        self.context = context
        self.increasedContrast = increasedContrast
        root = (rootFactory ?? { AKRouteDestination.root(for: $0, context: $1) })(section, context)
        super.init(nibName: nil, bundle: nil)
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSTableView.selectionDidChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let table = note.object as? AKRivalsTable else { return }
            MainActor.assumeIsolated { self?.rivalSelectionChanged(table) }
        })
        observers.append(center.addObserver(forName: .akPageToolsDidChange, object: nil, queue: .main) { [weak self] note in
            guard let page = note.object as? NSViewController else { return }
            MainActor.assumeIsolated {
                guard let self, self.current.first === page else { return }
                self.scheduleSelection()
            }
        })
        observers.append(center.addObserver(forName: .akPageToolsDidChange, object: nil, queue: .main) { [weak self] note in
            guard let page = note.object as? NSViewController else { return }
            MainActor.assumeIsolated { self?.pageBackgroundMayHaveChanged(page) }
        })
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.updateDivider() } }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
    }

    override func loadView() {
        view = NSView()
        detailPane.setAccessibilityElement(true)
        detailPane.setAccessibilityRole(.group)
        detailPane.setAccessibilityLabel("Detail")
        detailPane.setAccessibilityIdentifier("fst.split.trailing")
        divider.setAccessibilityElement(false)
        divider.setAccessibilityIdentifier("fst.split.divider")
    }

    /// Whether this window is actually showing an on-demand detail pane.
    var hasDetailPane: Bool { current.count == 2 && !covered }

    /// Only the first trailing route can borrow the identity of its leading page.
    private(set) var detailRootBesideList: OnDemandSplitPolicy.ListPage?

    /// The visible controllers in priority order; a profile covering the split wins alone.
    var backgroundMode: ArtworkBackgroundMode {
        for controller in current where !controller.view.isHiddenOrHasHiddenAncestor
            && (!covered || controller !== current.first) {
            if let song = (controller as? AKPageController)?.route?.song { return .song(song.albumArt) }
        }
        return .carousel
    }

    /// Re-resolves a visible page's artwork after its own tools/route change.
    /// - Parameter page: The page posting the notification; detached pages cannot change the backdrop.
    private func pageBackgroundMayHaveChanged(_ page: NSViewController) {
        guard current.contains(where: { $0 === page }) else { return }
        backgroundModeDidChange?()
    }

    /// - Returns: The top page of the focused column; detail wins when it is open.
    var top: NSViewController? {
        current.last
    }

    /// - Parameter column: The column that currently owns keyboard focus.
    /// - Returns: The top page of that column, or nil before it is built.
    func top(column: AKColumn) -> NSViewController? {
        if column == .leading && !covered { return current.first }
        return current.last
    }

    /// - Parameter column: The column that owns commands.
    /// - Returns: The native list that can receive a routed key without focusing a search field.
    func primaryListFocus(column: AKColumn) -> NSView? {
        guard let page = top(column: column) as? AKPageController, let list = page.primaryList else { return nil }
        let root = (list as? NSView) ?? page.view
        func find(_ view: NSView) -> NSView? {
            guard !view.isHiddenOrHasHiddenAncestor else { return nil }
            if (view is NSTableView || view is NSCollectionView), view.acceptsFirstResponder { return view }
            return view.subviews.lazy.compactMap(find).first
        }
        return find(root)
    }

    /// - Returns: The leading and trailing native views when a split is on screen.
    var columnViews: (leading: NSView?, trailing: NSView?) {
        (covered ? nil : current.first?.view, current.count == 2 ? current.last?.view : nil)
    }

    /// - Returns: The sidebar destination that owns this stack.
    var destination: MacDestination { MacSidebarPolicy.destination(for: section) ?? .songs }

    /// Retired controllers can be deallocated before their last drawn frame disappears.
    private func paneID(_ controller: NSViewController) -> AnyHashable {
        controller.akRoute.map(AnyHashable.init) ?? AnyHashable(ObjectIdentifier(controller))
    }

    /// The same controller may move between a standalone page and the trailing pane.
    private var paneItems: [AKReflow.Item] {
        guard let first = current.first else { return [] }
        if covered, let top { return [AKReflow.Item(top.view, id: paneID(top))] }
        var items = [AKReflow.Item(first.view, id: paneID(first))]
        if current.count == 2 {
            items.append(AKReflow.Item(detailPane, id: paneID(current[1]), trailing: true))
        }
        return items
    }

    /// Publishes updated Settings-visible instruments to the retained page contexts.
    var contextInstruments: Set<Instrument> {
        get { context.visibleInstruments }
        set {
            context.visibleInstruments = newValue
            for controller in [root] + Array(pages.values) {
                (controller as? AKPageController)?.context.visibleInstruments = newValue
            }
        }
    }

    /// Restores a path without rebuilding surviving controllers.
    /// - Parameter width: The content width, excluding the sidebar.
    func apply(width: CGFloat) {
        let path = context.model.navigation.paths[destination] ?? []
        let retained = Set(path)
        for route in pages.keys where !retained.contains(route) {
            pages.removeValue(forKey: route)
            identities.removeValue(forKey: route)
        }
        for route in pending.keys where !retained.contains(route) {
            pending.removeValue(forKey: route)?.cancel()
        }
        let cut = OnDemandSplitPolicy.cut(section: section, path: path, renderer: .desktop)
        let geometry = width >= 1 ? OnDemandSplitPolicy.geometry(.init(
            container: CGRect(x: 0, y: 0, width: width, height: 1),
            isLandscape: true, isRegular: true, hinge: nil
        )) : nil
        let leadingPath = geometry == nil ? path : (cut?.list ?? path)
        let detail = geometry == nil ? [] : (cut?.detail ?? [])
        let leading = leadingPath.last.map(controller(for:)) ?? root
        let trailing = detail.last.map(controller(for:))
        let next = trailing.map { [leading, $0] } ?? [leading]
        let cover = trailing == nil ? OnDemandSplitPolicy.Cover.none : (cut?.cover ?? .none)
        let besideList = detail.count == 1 && cover == .none ? cut?.page : nil
        if detailRootBesideList != besideList {
            detailRootBesideList = besideList
            // Replacing an intermediate route can leave both visible controllers and frames intact.
            if let trailing, trailing.isViewLoaded { trailing.view.needsLayout = true }
        }
        if next.elementsEqual(current, by: { $0 === $1 }), cover == lastCover {
            // Live resize must not detach the active controllers and restart their loads.
            if geometry != lastGeometry {
                lastGeometry = geometry
                view.needsLayout = true
            }
            synchronizeSelection()
            updateDivider()
            backgroundModeDidChange?()
            return
        }
        let changesSplit = !current.isEmpty && hasDetailPane != (trailing != nil && cover == .none)
        if changesSplit {
            let retained = Set(next.map { paneID($0) })
            reflow.capture(paneItems, in: view) { !retained.contains($0.id) }
        } else if next.contains(where: { reflow.isExiting(paneID($0)) }) {
            // Replacing a detail doesn't change the layout. Only a returning identity
            // needs to take over a drawing; unrelated exits retain their own timing.
            reflow.capture(paneItems, in: view)
        }
        lastGeometry = geometry
        lastCover = cover
        covered = cover != .none
        for old in current where !next.contains(where: { $0 === old }) {
            if old === root || pages.values.contains(where: { $0 === old }) {
                remember(old)
            }
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        for controller in next where !children.contains(where: { $0 === controller }) {
            addChild(controller)
        }
        current = next
        let owners = Set(([root] + Array(pages.values)).map(ObjectIdentifier.init))
        positions = positions.filter { owners.contains($0.key) }
        for child in next {
            let parent: NSView? = child === leading
                ? (cover == .overList ? nil : view)
                : (cover == .none ? detailPane : view)
            if child.view.superview !== parent { child.view.removeFromSuperview() }
            child.view.isHidden = false
        }
        divider.removeFromSuperview()
        if trailing == nil || cover != .none { detailPane.removeFromSuperview() }
        if let trailing, let geometry {
            if cover == .none {
                leading.view.setAccessibilityRole(.group)
                leading.view.setAccessibilityElement(true)
                if leading.view.superview !== view { view.addSubview(leading.view) }
                if detailPane.superview !== view { view.addSubview(detailPane) }
                leading.view.frame = NSRect(x: 0, y: 0, width: geometry.leadingWidth, height: view.bounds.height)
                detailPane.frame = NSRect(x: geometry.leadingWidth + geometry.dividerWidth, y: 0,
                                          width: geometry.trailingWidth, height: view.bounds.height)
                if trailing.view.superview !== detailPane { detailPane.addSubview(trailing.view) }
                trailing.view.frame = detailPane.bounds
                leading.view.autoresizingMask = [.height, .width]
                trailing.view.autoresizingMask = [.height, .width]
            } else {
                if cover == .overSplit {
                    if leading.view.superview !== view { view.addSubview(leading.view) }
                    leading.view.frame = NSRect(x: 0, y: 0, width: geometry.leadingWidth, height: view.bounds.height)
                    leading.view.isHidden = true
                }
                if trailing.view.superview !== view { view.addSubview(trailing.view) }
                trailing.view.frame = view.bounds
                trailing.view.autoresizingMask = [.width, .height]
            }
        } else {
            if leading.view.superview !== view { view.addSubview(leading.view) }
            leading.view.frame = view.bounds
            leading.view.autoresizingMask = [.width, .height]
        }
        let panes = view.subviews.filter { !$0.isHidden && $0 !== divider }
        view.setAccessibilityChildren(panes)
        view.setAccessibilityChildrenInNavigationOrder(panes)
        for child in next { restore(child) }
        synchronizeSelection()
        updateDivider()
        backgroundModeDidChange?()
        view.needsLayout = true
        if reflow.hasCapture { reflow.play(paneItems, in: view) }
    }

    private var lastGeometry: OnDemandSplitPolicy.Geometry?
    private var lastCover = OnDemandSplitPolicy.Cover.none

    override func viewDidLayout() {
        super.viewDidLayout()
        guard !covered, current.count == 2, let geometry = lastGeometry else { return }
        let width = view.bounds.width
        let leading = (width - geometry.dividerWidth) / 2
        current[0].view.frame = NSRect(x: 0, y: 0, width: leading, height: view.bounds.height)
        detailPane.frame = NSRect(x: leading + geometry.dividerWidth, y: 0,
                                  width: width - leading - geometry.dividerWidth, height: view.bounds.height)
        updateDivider()
    }

    /// Keeps the decorative midpoint in sync with the system and app contrast settings.
    func updateDivider() {
        guard !covered, current.count == 2, let geometry = lastGeometry,
              OnDemandSplitPolicy.drawsDividerLine(geometry, increasedContrast: increasedContrast()) else {
            divider.removeFromSuperview()
            return
        }
        if divider.superview !== view { view.addSubview(divider) }
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        divider.frame = NSRect(x: geometry.leadingWidth, y: 0, width: 1, height: view.bounds.height)
    }

    /// Reconciles mounted rows after a feature publishes asynchronous data.
    func scheduleSelection() {
        synchronizeSelection()
        guard !selectionScheduled else { return }
        selectionScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.selectionScheduled = false
            self.synchronizeSelection()
        }
    }

    private var detailRoute: AppRoute? {
        guard hasDetailPane else { return nil }
        let path = context.model.navigation.paths[destination] ?? []
        return OnDemandSplitPolicy.cut(section: section, path: path, renderer: .desktop)?.selection
    }

    private func synchronizeSelection() {
        let route = detailRoute
        if let page = current.first as? AKRivalsListController, section == .rivals || section == .compete {
            if case let .rivalDetail(id, _, scope)? = route {
                let table = page.table
                // A new group can move View All while the same rival stays open.
                // Only a different detail should take selection away from that action.
                let keepAction = page.selectedItem?.isCardAction == true
                    && synchronizedRival?.id == id && synchronizedRival?.scope == scope
                if !keepAction {
                    let found = page.rivalRow(account: id, scope: scope)
                    writingSelection = true
                    if let found, table.selectedRow != found {
                        table.selectRowIndexes(IndexSet(integer: found), byExtendingSelection: false)
                    } else if found == nil, table.selectedRow >= 0 {
                        table.deselectAll(nil)
                    }
                    writingSelection = false
                }
                synchronizedRival = (id, scope)
                markRivalSelection(table)
            } else if synchronizedRival != nil {
                if page.selectedItem?.isCardAction != true {
                    writingSelection = true
                    page.table.deselectAll(nil)
                    writingSelection = false
                }
                synchronizedRival = nil
                markRivalSelection(page.table)
            }
        }
        for button in selectedButtons { button.setAccessibilitySelected(false) }
        selectedButtons.removeAll()
        guard hasDetailPane, let leading = current.first?.view, let route,
              let identifier = selectionIdentifier(route) else { return }
        func find(_ view: NSView) {
            if view is AKViewAllButton, view.accessibilityIdentifier() == identifier {
                view.setAccessibilitySelected(true)
                selectedButtons.append(view)
            }
            for child in view.subviews { find(child) }
        }
        find(leading)
    }

    private func markRivalSelection(_ table: AKRivalsTable) {
        table.enumerateAvailableRowViews { rowView, row in
            (rowView.view(atColumn: 0) as? NSView)?.setAccessibilitySelected(table.selectedRow == row)
        }
    }

    private func rivalSelectionChanged(_ table: AKRivalsTable) {
        guard !writingSelection, let page = current.first as? AKRivalsListController,
              page.table === table, !page.restoringSelection else { return }
        markRivalSelection(table)
        guard hasDetailPane, case let .rivalDetail(id, _, scope)? = detailRoute,
              let route = page.selectedItem?.selectionRoute,
              case let .rivalDetail(selectedID, _, selectedScope) = route,
              selectedID != id || selectedScope != scope else { return }
        let wasFocused = table.window?.firstResponder === table
        context.navigator?.selectDetail(route)
        if wasFocused { table.window?.makeFirstResponder(table) }
    }

    private func selectionIdentifier(_ route: AppRoute) -> String? {
        guard section == .leaderboards else { return nil }
        switch route {
        case let .fullRankings(instrument, _, _, _): return "fst.leaderboards.card.\(instrument.rawValue).view-all"
        case let .bandRankings(type, _, _): return "fst.leaderboards.band-card.\(type).view-all"
        default: return nil
        }
    }

    /// - Parameter route: A route being shown.
    /// - Returns: A controller retained for that route/account.
    private func controller(for route: AppRoute) -> NSViewController {
        let identity = AKRouteDestination.identityKey(for: route, session: context.session)
        if let page = pages[route], identities[route] == identity { return page }
        let page = AKRouteDestination.make(route, context: context)
        pages[route] = page
        identities[route] = identity
        return page
    }

    private func remember(_ controller: NSViewController) {
        if let scroll = (controller as? AKPageController)?.activeScrollView {
            positions[ObjectIdentifier(controller)] = scroll.contentView.bounds.origin
        }
    }

    private func restore(_ controller: NSViewController) {
        if let scroll = (controller as? AKPageController)?.activeScrollView,
           let point = positions.removeValue(forKey: ObjectIdentifier(controller)) {
            scroll.contentView.scroll(to: point)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    /// Refreshes a live publication in place and re-resolves song-valued routes without popping.
    func publicationDidChange() {
        generation += 1
        let currentGeneration = generation
        for controller in current {
            (controller as? AKPageController)?.publicationDidChange()
        }
        for route in (context.model.navigation.paths[destination] ?? []) {
            guard let song = route.song else { continue }
            pending[route]?.cancel()
            let revision = context.session.publicationRevision
            let publication = context.session.publicationId
            pending[route] = Task { [weak self] in
                guard let self else { return }
                defer {
                    if !Task.isCancelled, self.generation == currentGeneration {
                        self.pending.removeValue(forKey: route)
                    }
                }
                do {
                    let payload = try await self.context.session.catalog()
                    guard !Task.isCancelled, currentGeneration == self.generation,
                          revision == self.context.session.publicationRevision else { return }
                    switch RouteSongRefresh.resolve(songId: song.songId, in: payload, publicationId: publication) {
                    case let .current(song):
                        let old = self.pages[route]
                        // The path identifies the stack slot. The page owns subsequent board and pager changes.
                        let liveRoute = old?.akRoute ?? route
                        if let old, !(old is AKStateController), liveRoute.song == song { return }
                        let replacement = AKRouteDestination.make(liveRoute.replacingSong(song), context: self.context)
                        self.pages[route] = replacement
                        if let old, self.current.contains(where: { $0 === old }) {
                            self.remember(old)
                            self.positions[ObjectIdentifier(replacement)] = self.positions.removeValue(forKey: ObjectIdentifier(old))
                            self.lastGeometry = nil
                            self.apply(width: self.view.bounds.width)
                        }
                    case .missing:
                        self.showUnavailable(route, .empty("Song unavailable", "This song is no longer available."))
                    case let .failed(issue):
                        self.showUnavailable(route, .failed(issue, "Song unavailable"))
                    case .route: break
                    }
                } catch is CancellationError { return }
                catch {
                    guard !Task.isCancelled, currentGeneration == self.generation else { return }
                    self.showUnavailable(route, .failed(ServiceIssue(error), "Song unavailable"))
                }
            }
        }
    }

    private func showUnavailable(_ route: AppRoute, _ state: AKStateView.State) {
        let page = AKStateController(state, context: context) { [weak self] in self?.publicationDidChange() }
        let old = pages[route]
        page.route = old?.akRoute ?? route
        pages[route] = page
        if let old, current.contains(where: { $0 === old }) {
            lastGeometry = nil
            apply(width: view.bounds.width)
        }
    }

    /// - Returns: The native list/selection state for Copy and Back.
    var selection: AppRoute? {
        let path = context.model.navigation.paths[destination] ?? []
        return MacCopyPolicy.selectedRoute(path: path, section: section, split: current.count == 2)
    }
}

extension NSViewController {
    /// Route attached to a feature page, when it is not an `AKPageController`.
    var akRoute: AppRoute? { (self as? AKPageController)?.route }
}
#endif
