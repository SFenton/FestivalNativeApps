#if os(macOS)
import AppKit
import Foundation
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Main window

/// Only focus changes, not every display update, can change which pane owns commands.
@MainActor
private final class AKMainWindow: NSWindow {
    var focusChanged: ((NSView) -> Void)?
    var routedKey: ((NSEvent) -> Bool)?

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        guard super.makeFirstResponder(responder) else { return false }
        if let view = firstResponder as? NSView { focusChanged?(view) }
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, routedKey?(event) == true { return }
        super.sendEvent(event)
    }
}

/// One reopenable, retained native window and navigation shell for the whole process.
@MainActor
final class AKMainWindowController: NSWindowController, AKNavigating, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation {
    let model: MacAppModel
    private let split = NSSplitViewController()
    private let sidebar = AKSidebarViewController()
    private let content = NSViewController()
    private let pageHost = NSView()
    private let rootFactory: @MainActor (FestivalSection, AKContext) -> NSViewController
    private var stacks: [FestivalSection: AKSectionStack] = [:]
    private var selected: FestivalSection = .songs
    private var observations: [AKObservation] = []
    private var observers: [NSObjectProtocol] = []
    #if DEBUG
    private(set) var foreignPageToolsDropCount = 0
    #endif
    private var queuedSheets: [NSViewController] = []
    private var activeSheet: NSWindow?
    private var pickerReturn: (sheet: AKSheetsController, destination: MacDestination, path: [AppRoute],
                               selection: Int, publication: Int)?
    private var activePopover: NSPopover?
    private var updatingToolbar = false
    private var visibilityWork: DispatchWorkItem?
    private var lastPublication: Int?
    var announcePublication: (NSWindow, String) -> Void = { window, message in
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: message])
    }
    private var notificationsTask: Task<Void, Never>?
    private var focusedColumn: AKColumn = .leading
    private var firstRunPresented: Set<FirstRunPageKey> = []
    private var settings: AKSettingsWindowController?
    private let copyResponder = MacSelectionCopyResponder()
    private var lastSongReset = 0
    private let launcher: WhatsNewLauncher
    private var whatsNewReady = false
    var menuDelegate: AKMainMenu?
    private var backdrop: AKBackgroundHost?
    private let backgroundToken = UUID()
    private var backgroundRegistered = false
    private let liveToken = UUID()
    private var liveDemandHeld = false
    private var applicationHidden = false
    private var closed = false
    private let windowState: @MainActor (NSWindow?) -> (visible: Bool, active: Bool)
    private let notificationCenter: NotificationCenter

    var context: AKContext {
        AKContext(model: model, navigator: self, section: selected, visibleInstruments: visibleInstruments)
    }

    /// Frames restore only for the process model.
    /// - Parameters:
    ///   - model: The one retained process model.
    ///   - launcher: The process launch gate; hosted callers can inject an isolated launcher.
    ///   - rootFactory: The native route factory; isolated callers can supply feature-owned preferences.
    ///   - windowState: The native window's occlusion and application activation.
    ///   - notificationCenter: Native lifecycle notifications; hosted callers can isolate them.
    ///   - backdropPlayback: Native scene, network and motion state for the mounted backdrop.
    ///   - hostsBackdrop: False omits the decorative backdrop for isolated offscreen checks only.
    init(model: MacAppModel, launcher: WhatsNewLauncher = .shared,
         rootFactory: (@MainActor (FestivalSection, AKContext) -> NSViewController)? = nil,
         windowState: @escaping @MainActor (NSWindow?) -> (visible: Bool, active: Bool) = { window in
             (window?.occlusionState.contains(.visible) == true, NSApp.isActive)
         }, notificationCenter: NotificationCenter = .default,
         backdropPlayback: @escaping @MainActor (NSView) -> AKBackgroundHost.Playback = AKBackgroundHost.Playback.current,
         hostsBackdrop: Bool = true) {
        self.model = model
        self.launcher = launcher
        self.rootFactory = rootFactory ?? { AKRouteDestination.root(for: $0, context: $1) }
        self.windowState = windowState
        self.notificationCenter = notificationCenter
        let window = AKMainWindow(
            contentRect: NSRect(origin: .zero, size: MacWindowMetrics.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.minSize = MacWindowMetrics.minimum
        window.tabbingMode = .disallowed
        window.title = "Festival Score Tracker"
        window.titlebarAppearsTransparent = false
        window.toolbarStyle = .unified
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        let restoresFrame = model.preferences === UserDefaults.standard
        #if DEBUG
        if restoresFrame, ProcessInfo.processInfo.environment["FST_DEBUG_WINDOW_SIZE"] == nil {
            window.setFrameAutosaveName("FestivalMainWindow")
        }
        #else
        if restoresFrame {
            window.setFrameAutosaveName("FestivalMainWindow")
        }
        #endif
        super.init(window: window)
        window.delegate = self
        window.focusChanged = { [weak self] in self?.focusChanged($0) }
        window.routedKey = { [weak self] in self?.routeKey($0) ?? false }
        window.nextResponder = copyResponder
        copyResponder.nextResponder = self
        copyResponder.selectionText = { [weak self] in self?.copyText }
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 190
        sidebarItem.maximumThickness = 300
        sidebarItem.canCollapse = true
        // Page constraints may change, but only the user can collapse the sidebar or resize the window.
        sidebarItem.canCollapseFromWindowResize = false
        sidebarItem.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        sidebarItem.holdingPriority = .defaultHigh
        sidebarItem.preferredThicknessFraction = 220 / MacWindowMetrics.defaultSize.width
        sidebarItem.allowsFullHeightLayout = true
        let contentItem = NSSplitViewItem(viewController: content)
        contentItem.minimumThickness = 1
        contentItem.holdingPriority = .defaultLow
        content.view = NSView()
        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(contentItem)
        split.minimumThicknessForInlineSidebars = MacWindowMetrics.minimum.width
        let initialFrame = window.frame
        // Split child fitting sizes must not become the window's proposed frame.
        let host = NSViewController()
        host.view = NSView(frame: window.contentLayoutRect)
        window.contentViewController = host
        NSLayoutConstraint.activate([
            host.view.widthAnchor.constraint(greaterThanOrEqualToConstant: MacWindowMetrics.minimum.width),
            host.view.heightAnchor.constraint(greaterThanOrEqualToConstant: MacWindowMetrics.minimum.height),
        ])
        host.addChild(split)
        split.view.frame = host.view.bounds
        split.view.autoresizingMask = [.width, .height]
        host.view.addSubview(split.view)
        window.setFrame(initialFrame, display: false)
        split.view.layoutSubtreeIfNeeded()
        _ = sidebar.view
        _ = content.view
        split.view.setAccessibilityChildrenInNavigationOrder([sidebar.view, content.view])
        if hostsBackdrop {
            let backdrop = AKBackgroundHost(session: model.session, defaults: model.preferences, playback: backdropPlayback)
            self.backdrop = backdrop
            AKLayout.pin(backdrop, in: content.view)
        }
        pageHost.translatesAutoresizingMaskIntoConstraints = false
        content.view.addSubview(pageHost)
        NSLayoutConstraint.activate([
            pageHost.topAnchor.constraint(equalTo: content.view.safeAreaLayoutGuide.topAnchor),
            pageHost.bottomAnchor.constraint(equalTo: content.view.bottomAnchor),
            pageHost.leadingAnchor.constraint(equalTo: content.view.leadingAnchor),
            pageHost.trailingAnchor.constraint(equalTo: content.view.trailingAnchor),
        ])
        // AppKit mirrors insertions between toolbars sharing an identifier. Page
        // actions belong to this window, never another hosted or live window.
        let toolbar = NSToolbar(identifier: .init("FestivalDesktopToolbar.\(UUID().uuidString)"))
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = false
        window.toolbar = toolbar
        sidebar.onSelect = { [weak self] in self?.selectDestination($0) }
        sidebar.onProfile = { [weak self] in self?.presentProfile() }
        sidebar.onStatistics = { [weak self] in self?.select(.statistics) }
        sidebar.onDeselect = { [weak self] in self?.fstDeselect(nil) }
        window.appearance = NSAppearance(named: .darkAqua)
        observations = [
            AKObservation(track: { [model] in
                _ = model.navigation.selected
                _ = model.navigation.paths
                _ = model.navigation.visible
                _ = model.session.selectedPlayer
                _ = model.session.publicationRevision
                _ = model.session.songSettingsResetRevision
                _ = model.session.pendingPublicationId
            }, apply: { [weak self] in self?.refreshShell() }),
            AKObservation(track: { [model] in
                _ = model.session.selectionRevision
                _ = model.session.publicationRevision
            }, apply: { [weak self] in self?.refreshNotifications() }),
            AKObservation(track: { [model] in
                _ = model.session.notificationsCenter.unreadCount(for: model.session.selectedPlayer)
            }, apply: { [weak self] in self?.refreshToolbar() }),
        ]
        let center = notificationCenter
        observers.append(center.addObserver(forName: .akPageToolsDidChange, object: nil, queue: .main) { [weak self] note in
            let sender = note.object as? AKPageController
            MainActor.assumeIsolated {
                guard let self else { return }
                guard sender?.context.model === self.model else {
                    #if DEBUG
                    self.foreignPageToolsDropCount += 1
                    #endif
                    return
                }
                self.refreshToolbar()
                self.currentStack?.scheduleSelection()
            }
        })
        let isProcessModel = model.preferences === UserDefaults.standard
        let ownDefaults = ObjectIdentifier(model.preferences)
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] note in
            // AppKit also writes defaults while measuring and autosaving the toolbar.
            if !isProcessModel, let source = note.object as? UserDefaults, ObjectIdentifier(source) != ownDefaults {
                return
            }
            Task { @MainActor [weak self] in self?.preferencesChanged() }
        })
        observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.occlusionChanged() }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applicationActivationChanged()
                self?.refreshNotifications()
            }
        })
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applicationActivationChanged() }
        })
        observers.append(center.addObserver(forName: NSApplication.didHideNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applicationHidden = true
                self?.updateLiveDemand(visible: false, active: false)
            }
        })
        observers.append(center.addObserver(forName: NSApplication.didUnhideNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applicationHidden = false
                self?.applicationActivationChanged()
            }
        })
        observers.append(center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.isFullScreen = true; self?.refreshToolbar() }
        })
        observers.append(center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.isFullScreen = false; self?.refreshToolbar() }
        })
        #if DEBUG
        observers.append(center.addObserver(forName: MacDebugHooks.localCommandName, object: nil, queue: .main) { [weak self] note in
            guard let command = note.object as? MacDebugCommand else { return }
            MainActor.assumeIsolated { self?.run(command) }
        })
        #endif
        refreshShell()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    isolated deinit {
        notificationsTask?.cancel()
        visibilityWork?.cancel()
        for observer in observers { notificationCenter.removeObserver(observer) }
        for observation in observations { observation.cancel() }
        if backgroundRegistered { model.session.backgroundCoordinator.disappear(backgroundToken) }
        if liveDemandHeld { model.session.releaseLiveUpdates(liveToken) }
    }

    /// Opens (or reopens) the one primary window without creating a second shell.
    func show() {
        closed = false
        applicationHidden = false
        let initial = (currentPage as? AKPageController)?.initialResponder
        window?.initialFirstResponder = initial
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        registerBackground()
        if let initial { window?.makeFirstResponder(initial) }
        else { focusPrimaryListIfUnclaimed() }
        occlusionChanged()
        refreshNotifications()
        offerFirstRun()
        maybeWhatsNew()
        #if FST_PERF_MAC_DRIVER
        if let window { AKMacPerf.start(window: window) }
        #endif
    }

    func select(_ section: FestivalSection) {
        if section == .settings {
            openSettings(SettingsPane.restored(from: model.preferences.string(forKey: SettingsPane.storageKey)))
            return
        }
        guard let destination = MacSidebarPolicy.destination(for: section) else { return }
        selectDestination(destination)
    }

    func push(_ route: AppRoute) {
        if let destination = MacSidebarPolicy.destination(for: route),
           model.navigation.visible.contains(destination) {
            selectDestination(destination)
            return
        }
        model.navigation.push(route)
        refreshShell()
    }

    func open(_ route: AppRoute, returningTo sheet: AKSheetsController) {
        guard activeSheet?.contentViewController === sheet else { return }
        pickerReturn = (sheet, model.navigation.selected, model.navigation.currentPath + [route],
                        model.session.selectionRevision, model.session.publicationRevision)
        sheet.closeSheet()
        push(route)
    }

    func pop() {
        model.navigation.goBack()
        didNavigateBack()
    }

    /// Reuse the originating picker only when leaving its exact result, not a deeper push.
    private func didNavigateBack() {
        let origin = pickerReturn
        refreshShell()
        guard let origin, origin.destination == model.navigation.selected,
              origin.path.dropLast().elementsEqual(model.navigation.currentPath),
              origin.selection == model.session.selectionRevision,
              origin.publication == model.session.publicationRevision else { return }
        pickerReturn = nil
        presentSheet(origin.sheet)
    }

    func replaceTop(with route: AppRoute) {
        let destination = model.navigation.selected
        var path = model.navigation.paths[destination] ?? []
        if path.isEmpty { path = [route] } else { path[path.count - 1] = route }
        model.navigation.paths[destination] = path
        refreshShell()
    }

    func selectDetail(_ route: AppRoute) {
        let destination = model.navigation.selected
        let path = model.navigation.paths[destination] ?? []
        let width = content.view.bounds.width
        if width >= 2 * OnDemandSplitPolicy.minimumPaneWidth + 1,
           let cut = OnDemandSplitPolicy.cut(section: selected, path: path, renderer: .desktop),
           cut.page.accepts(route, renderer: .desktop) {
            model.navigation.paths[destination] = OnDemandSplitPolicy.path(
                selecting: route, in: path, section: selected, renderer: .desktop
            )
            let leadingRivals = currentStack?.primaryListFocus(column: .leading) as? AKRivalsTable
            if case .rivalDetail = route, let leadingRivals, window?.firstResponder === leadingRivals {
                focusedColumn = .leading
            } else {
                focusedColumn = .trailing
            }
        } else {
            model.navigation.push(route)
        }
        refreshShell()
    }

    @discardableResult func closeDetail() -> Bool {
        let destination = model.navigation.selected
        let path = model.navigation.paths[destination] ?? []
        guard let closed = OnDemandSplitPolicy.pathClosingDetail(path, section: selected, renderer: .desktop) else { return false }
        model.navigation.paths[destination] = closed
        focusedColumn = .leading
        didNavigateBack()
        return true
    }

    func presentSheet(_ controller: NSViewController) {
        if let activeSheet {
            if activeSheet.contentViewController !== controller && !queuedSheets.contains(where: { $0 === controller }) {
                queuedSheets.append(controller)
            }
            return
        }
        guard let window else { return }
        _ = controller.view
        var size = controller.preferredContentSize == .zero
            ? NSSize(width: 560, height: 640) : controller.preferredContentSize
        let style: NSWindow.StyleMask = [.titled, .closable]
        if let screen = window.screen ?? NSScreen.main {
            let available = NSWindow.contentRect(forFrameRect: screen.visibleFrame, styleMask: style)
            size.width = min(size.width, available.width)
            size.height = min(size.height, available.height)
        }
        let sheet = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: style, backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        controller.preferredContentSize = size
        sheet.contentViewController = controller
        sheet.title = controller.title ?? "Festival Score Tracker"
        activeSheet = sheet
        window.beginSheet(sheet) { [weak self] _ in
            MainActor.assumeIsolated {
                guard self?.activeSheet === sheet else { return }
                self?.activeSheet = nil
                self?.refreshToolbar()
                self?.offerNextSheet()
            }
        }
        refreshToolbar()
    }

    func dismissSheet() {
        guard let window, let sheet = activeSheet else { return }
        window.endSheet(sheet)
    }

    private func offerNextSheet() {
        if !queuedSheets.isEmpty { presentSheet(queuedSheets.removeFirst()) }
        else { offerWhatsNew() }
    }

    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) {
        activePopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        switch anchor {
        case let .view(view, rect):
            popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
        case let .toolbarItem(identifier):
            if let item = window?.toolbar?.visibleItems?.first(where: { $0.itemIdentifier == identifier }) {
                popover.show(relativeTo: item)
            } else {
                let view = content.view
                let visible = view.visibleRect
                let top = view.isFlipped ? visible.minY : visible.maxY - 1
                popover.show(relativeTo: NSRect(x: visible.midX, y: top, width: 1, height: 1),
                             of: view, preferredEdge: .maxY)
            }
        }
        activePopover = popover
    }

    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) {
        if settings == nil { settings = AKSettingsWindowController(model: model, navigator: self, preferences: model.preferences) }
        settings?.show(pane, topic: topic)
    }

    func showLicenses() { openSettings(.about); settings?.showLicenses() }

    private func selectDestination(_ destination: MacDestination) {
        // The profile picker may navigate in the same turn as the selection changes.
        synchronizeDestinations()
        guard model.navigation.visible.contains(destination) else { return }
        model.navigation.select(destination)
        refreshShell()
    }

    private func stack(for section: FestivalSection) -> AKSectionStack {
        if let stack = stacks[section] { return stack }
        let stack = AKSectionStack(section: section, context: AKContext(
            model: model, navigator: self, section: section, visibleInstruments: visibleInstruments
        ), rootFactory: rootFactory)
        stack.backgroundModeDidChange = { [weak self] in self?.registerBackground() }
        stacks[section] = stack
        return stack
    }

    private var currentStack: AKSectionStack? { stacks[selected] }
    private var currentPage: NSViewController? { currentStack?.top(column: focusedColumn) }

    private func synchronizeDestinations() {
        let visible = MacSidebarPolicy.destinations(
            hasPlayer: model.session.selectedPlayer != nil,
            hideShop: model.preferences.bool(forKey: "fst.settings.hideShop")
        )
        if model.navigation.visible != visible {
            model.navigation.update(visible: visible)
            for destination in MacDestination.allCases where !visible.contains(destination) {
                stacks.removeValue(forKey: destination.section ?? .shop)
                model.navigation.paths.removeValue(forKey: destination)
            }
        }
    }

    private func refreshShell() {
        let previous = currentStack
        let previousPage = currentPage
        synchronizeDestinations()
        let destination = model.navigation.selected
        let paths = model.navigation.paths
        for (key, path) in paths {
            let resolved = ProfileRoutePolicy.resolve(path, hasPlayer: model.session.selectedPlayer != nil)
            if resolved != path { model.navigation.paths[key] = resolved }
        }
        if let origin = pickerReturn, origin.destination != destination
            || origin.selection != model.session.selectionRevision
            || origin.publication != model.session.publicationRevision
            || !model.navigation.currentPath.starts(with: origin.path) {
            pickerReturn = nil
        }
        selected = destination.section ?? .shop
        sidebar.configure(visible: model.navigation.visible, selected: destination, player: model.session.selectedPlayer)
        let next = stack(for: selected)
        if content.children.first !== next {
            focusedColumn = .leading
            if let old = content.children.first { old.view.removeFromSuperview(); old.removeFromParent() }
            content.addChild(next)
            // Keep the window's user-selected size independent of each page's
            // intrinsic content size. Larger documents scroll inside the pane.
            content.view.layoutSubtreeIfNeeded()
            next.view.frame = pageHost.bounds
            next.view.autoresizingMask = [.width, .height]
            pageHost.addSubview(next.view)
        }
        backdrop?.setVisible(model.isWindowVisible)
        next.apply(width: content.view.bounds.width)
        registerSplit(next)
        registerBackground()
        if previous == nil || previous !== next || previousPage !== currentPage {
            focusPrimaryListIfUnclaimed()
        }
        if lastPublication != model.session.publicationRevision {
            let refreshing = lastPublication != nil
            lastPublication = model.session.publicationRevision
            if model.session.publicationRevision > 0 {
                if refreshing, let window, window.isVisible, !closed {
                    announcePublication(window, "Loading new scores")
                }
                next.publicationDidChange()
                (activeSheet?.contentViewController as? AKPageController)?.publicationDidChange()
            }
        }
        if lastSongReset != model.session.songSettingsResetRevision {
            lastSongReset = model.session.songSettingsResetRevision
            if let songs = stacks[.songs] { songs.publicationDidChange() }
        }
        refreshToolbar()
        offerFirstRun()
    }

    /// The navigation model only reports the pane currently displayed by this window.
    private func registerSplit(_ stack: AKSectionStack?) {
        let destination = model.navigation.selected
        let split: Set<MacDestination> = stack?.hasDetailPane == true ? [destination] : []
        if model.navigation.splitDestinations != split { model.navigation.splitDestinations = split }
    }

    /// The window, not its panes, owns the one artwork registration.
    private func registerBackground() {
        guard !closed, let stack = currentStack else { return }
        let mode = stack.backgroundMode
        if backgroundRegistered {
            model.session.backgroundCoordinator.update(backgroundToken, mode: mode, visible: true)
        } else {
            backgroundRegistered = true
            model.session.backgroundCoordinator.appear(backgroundToken, mode: mode, visible: true)
        }
    }

    private func preferencesChanged() {
        model.session.notificationsCenter.setExperimentalRanks(
            model.preferences.object(forKey: ExperimentalRanks.storageKey) as? Bool ?? ExperimentalRanks.defaultValue
        )
        currentStack?.updateDivider()
        let hide = model.preferences.bool(forKey: "fst.settings.hideShop")
        let destinations = MacSidebarPolicy.destinations(
            hasPlayer: model.session.selectedPlayer != nil, hideShop: hide
        )
        let instruments = visibleInstruments
        guard destinations != model.navigation.visible ||
                stacks.values.contains(where: { $0.contextInstruments != instruments }) else { return }
        for stack in stacks.values { stack.contextInstruments = instruments }
        refreshShell()
    }

    var visibleInstruments: Set<Instrument> {
        FestivalLaunchResets.visibleInstruments(in: model.preferences)
    }

    private func offerFirstRun() {
        guard window?.isVisible == true, activeSheet == nil, let page = (currentStack?.top as? AKPageController)?.firstRunPage
            ?? currentStack?.top?.akRoute?.firstRunPage else { return }
        guard !firstRunPresented.contains(page) else { return }
        let center = model.session.firstRunCenter
        let context = FirstRunPresentationPolicy.gateContext(
            for: page, hasPlayer: model.session.selectedPlayer != nil,
            hideShop: model.preferences.bool(forKey: "fst.settings.hideShop"),
            disableShopHighlighting: model.preferences.bool(forKey: "fst.settings.disableShopHighlighting"),
            experimentalRanks: model.preferences.object(forKey: ExperimentalRanks.storageKey) as? Bool
                ?? ExperimentalRanks.defaultValue, alwaysShow: center.debugMode == .force
        )
        guard !center.pendingSlides(for: page, context: context).isEmpty, center.claim(page.rawValue) else { return }
        firstRunPresented.insert(page)
        presentSheet(AKSheets.firstRun(page: page, context: self.context.with(surface: .sheet)))
    }

    private func maybeWhatsNew() {
        guard launcher.resolveIfNeeded() else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: WhatsNewGate.settleDelay)
            guard let self else { return }
            self.whatsNewReady = true
            self.offerWhatsNew()
        }
    }

    private func offerWhatsNew() {
        guard window?.isVisible == true, whatsNewReady, activeSheet == nil,
              launcher.claim(in: model.session.firstRunCenter) else { return }
        presentSheet(whatsNewSheet())
    }

    /// The same launch gate owns automatic presentation and explicit shell replay.
    private func whatsNewSheet() -> NSViewController {
        let context = context.with(surface: .sheet)
        if launcher === WhatsNewLauncher.shared { return AKSheets.whatsNew(context: context) }
        return AKWhatsNewSheetController(context: context, launcher: launcher)
    }

    private var copyText: String? {
        (currentPage as? AKPageController)?.copyText ?? currentStack?.selection.flatMap(MacCopyPolicy.text(for:))
    }

    private func focusChanged(_ responder: NSView) {
        guard let views = currentStack?.columnViews else { return }
        let column: AKColumn
        if let trailing = views.trailing, responder.isDescendant(of: trailing) { column = .trailing }
        else if let leading = views.leading, responder.isDescendant(of: leading) { column = .leading }
        else { return }
        if focusedColumn != column { focusedColumn = column; refreshToolbar() }
    }

    func windowDidResize(_ notification: Notification) {
        window?.contentView?.layoutSubtreeIfNeeded()
        currentStack?.apply(width: content.view.bounds.width)
        registerSplit(currentStack)
        refreshToolbar()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        refreshToolbar()
        applicationActivationChanged()
    }
    func windowDidResignKey(_ notification: Notification) { refreshToolbar() }

    /// Closes the window's single demand token; it can acquire again after reopening.
    func windowWillClose(_ notification: Notification) {
        closed = true
        pickerReturn = nil
        notificationsTask?.cancel()
        visibilityWork?.cancel()
        model.isWindowVisible = false
        backdrop?.setVisible(false)
        updateLiveDemand(visible: false, active: false)
        if backgroundRegistered {
            model.session.backgroundCoordinator.disappear(backgroundToken)
            backgroundRegistered = false
        }
    }

    /// Refresh only on launch, selection/publication change or reactivation, not on toolbar updates.
    private func refreshNotifications() {
        guard window?.isVisible == true, !(activeSheet?.contentViewController is AKNotificationsSheetController) else { return }
        let session = model.session
        notificationsTask?.cancel()
        let preferences = model.preferences
        notificationsTask = Task {
            session.notificationsCenter.setExperimentalRanks(
                preferences.object(forKey: ExperimentalRanks.storageKey) as? Bool ?? ExperimentalRanks.defaultValue
            )
            await session.notificationsCenter.refresh(session: session)
        }
    }

    /// Applies one idempotent live subscription for the native window's visible/active state.
    func updateLiveDemand(visible: Bool, active: Bool) {
        // A visible but inactive Mac window is the old scene's inactive (not background) phase.
        let wanted = !closed && !applicationHidden && visible && (active || liveDemandHeld)
        guard liveDemandHeld != wanted else { return }
        liveDemandHeld = wanted
        if wanted { model.session.acquireLiveUpdates(liveToken) }
        else { model.session.releaseLiveUpdates(liveToken) }
    }

    private func applicationActivationChanged() {
        let state = windowState(window)
        updateLiveDemand(visible: state.visible, active: state.active)
    }

    private func occlusionChanged() {
        guard !closed else { return }
        applicationActivationChanged()
        visibilityWork?.cancel()
        guard windowState(window).visible else {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.model.isWindowVisible = false
                    self?.backdrop?.setVisible(false)
                }
            }
            visibilityWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
            return
        }
        model.isWindowVisible = true
        backdrop?.setVisible(true)
    }

    @objc func fstGoBack(_ sender: Any?) { pop() }
    @objc func fstCloseDetail(_ sender: Any?) { closeDetail() }
    private func focusPrimaryListIfUnclaimed() {
        guard let window, let target = currentStack?.primaryListFocus(column: focusedColumn) else { return }
        if let responder = window.firstResponder, responder !== window {
            if let view = responder as? NSView, view.isDescendant(of: sidebar.view) { return }
            if let field = searchField(for: responder) {
                if field.window !== window { window.makeFirstResponder(target); return }
                guard field.stringValue.isEmpty, field.isDescendant(of: currentPage?.view ?? content.view) else { return }
            } else if let view = responder as? NSView, view.window === window { return }
        }
        window.makeFirstResponder(target)
    }

    private func searchField(for responder: NSResponder) -> NSSearchField? {
        if let field = responder as? NSSearchField { return field }
        if let editor = responder as? NSText, let field = editor.delegate as? NSSearchField { return field }
        return nil
    }

    private func routeKey(_ event: NSEvent) -> Bool {
        guard let window, activeSheet == nil, currentStack != nil,
              event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty else { return false }
        let responder = window.firstResponder
        if event.keyCode == 53, currentStack?.hasDetailPane == true,
           responder.map({ searchField(for: $0)?.stringValue.isEmpty ?? true }) ?? true {
            cancelOperation(nil)
            return true
        }
        guard [125, 126, 115, 119, 36, 76].contains(event.keyCode),
              let target = currentStack?.primaryListFocus(column: focusedColumn) else { return false }
        if responder === target { return false }
        let unclaimed = responder == nil || responder === window || (responder as? NSView).map { $0.window !== window } == true
        if let responder, !unclaimed {
            guard let field = searchField(for: responder), field.stringValue.isEmpty,
                  field.isDescendant(of: currentPage?.view ?? content.view), event.keyCode == 125 || event.keyCode == 126 else { return false }
        }
        window.makeFirstResponder(target)
        return false
    }

    override func cancelOperation(_ sender: Any?) {
        if activeSheet != nil { dismissSheet() }
        else if currentStack?.hasDetailPane == true { closeDetail() }
        else { (currentPage as? AKPageController)?.primaryList?.selectedIndex = nil }
    }
    override func moveUp(_ sender: Any?) { moveSelection(-1) }
    override func moveDown(_ sender: Any?) { moveSelection(1) }
    override func moveToBeginningOfDocument(_ sender: Any?) {
        guard let list = (currentPage as? AKPageController)?.primaryList, list.selectionCount > 0 else { return }
        list.selectedIndex = 0
    }
    override func moveToEndOfDocument(_ sender: Any?) {
        guard let list = (currentPage as? AKPageController)?.primaryList, list.selectionCount > 0 else { return }
        list.selectedIndex = list.selectionCount - 1
    }
    override func insertNewline(_ sender: Any?) { (currentPage as? AKPageController)?.primaryList?.activateSelection() }
    private func moveSelection(_ delta: Int) {
        guard let list = (currentPage as? AKPageController)?.primaryList, list.selectionCount > 0 else { return }
        let next = (list.selectedIndex ?? (delta > 0 ? -1 : list.selectionCount)) + delta
        guard (0..<list.selectionCount).contains(next) else { return }
        list.selectedIndex = next
        list.scrollSelectionToVisible()
    }
    @objc func fstRefresh(_ sender: Any?) {
        if let page = currentPage as? AKPageController {
            Task { await page.refresh() }
        } else { model.refresh() }
    }
    @objc func fstSearch(_ sender: Any?) { openSearch() }
    @objc func fstProfile(_ sender: Any?) { presentProfile() }
    @objc func fstToolbarProfile(_ sender: Any?) {
        if model.session.selectedPlayer != nil { select(.statistics) } else { presentProfile() }
    }
    @objc func fstNotifications(_ sender: Any?) { presentNotifications() }
    @objc func fstWhatsNew(_ sender: Any?) { presentSheet(whatsNewSheet()) }
    @objc func fstLicenses(_ sender: Any?) { showLicenses() }
    @objc func fstDeselect(_ sender: Any?) { AKSheets.confirmDeselect(context: context, from: window) }
    @objc func fstSettings(_ sender: Any?) { select(.settings) }
    @objc func fstSidebar(_ sender: Any?) { split.toggleSidebar(sender) }
    @objc func fstFullScreen(_ sender: Any?) { window?.toggleFullScreen(sender) }
    @objc func fstSelectSection(_ sender: NSMenuItem) {
        if let destination = MacDestination.allCases.first(where: { $0.rawValue == sender.identifier?.rawValue }) {
            selectDestination(destination)
        }
    }
    @objc func fstScrollToSelection(_ sender: Any?) { (currentPage as? AKPageController)?.primaryList?.scrollSelectionToVisible() }
    @objc func fstNextSection(_ sender: Any?) { jumpSection(by: 1) }
    @objc func fstPreviousSection(_ sender: Any?) { jumpSection(by: -1) }

    private func adjacentSection(by offset: Int) -> String? {
        guard let links = publishedQuickLinks, links.isAvailable else { return nil }
        return QuickLinksMenuCommand.neighbor(of: links.activeID, in: links.sections.map(\.id), offset: offset)
    }

    private func jumpSection(by offset: Int) {
        if let id = adjacentSection(by: offset) { publishedQuickLinks?.jump(to: id) }
    }
    @objc func fstSort(_ sender: Any?) { pageMenus.page?.sort?() }
    @objc func fstFilter(_ sender: Any?) { pageMenus.page?.filter?() }
    @objc func fstFindRival(_ sender: Any?) { pageMenus.page?.findRival?() }
    @objc func fstLayout(_ sender: NSMenuItem) { pageMenus.page?.layout?.select(sender.tag == 1) }
    @objc func fstRankBy(_ sender: NSMenuItem) { pageMenus.rankBy?.select(sender.identifier?.rawValue ?? "") }
    @objc func fstInstrument(_ sender: NSMenuItem) { pageMenus.instrument?.select(sender.identifier?.rawValue ?? "") }
    @objc func fstBandSize(_ sender: NSMenuItem) {
        if let type = BandType(rawValue: sender.identifier?.rawValue ?? "") { pageMenus.bandSize?.select(type) }
    }
    @objc func fstQuickLink(_ sender: NSMenuItem) {
        if let id = sender.identifier?.rawValue { (currentPage as? AKPageController)?.quickLinks?.jump(to: id) }
    }
    @objc func fstPaths(_ sender: Any?) { pageMenus.song?.paths?() }
    @objc func fstOpenInShop(_ sender: Any?) {
        if let action = pageMenus.song?.openShop { action() }
        else if let url = pageMenus.song?.shopURL { NSWorkspace.shared.open(url) }
    }
    @objc func fstSelectThisProfile(_ sender: Any?) { pageMenus.profile?.performIdentity?() }
    @objc func fstViewRivalProfile(_ sender: Any?) { pageMenus.profile?.viewRivalProfile?() }
    @objc func fstWebsite(_ sender: Any?) {
        if let url = URL(string: "https://festivalscoretracker.com") { NSWorkspace.shared.open(url) }
    }

    /// Native menu validation follows the same shell and page command state as the toolbar.
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let action = item.action else { return false }
        if closed { return action == #selector(fstSettings(_:)) || action == #selector(fstWebsite(_:)) }
        if activeSheet != nil {
            return action == #selector(fstSidebar(_:)) || action == #selector(fstFullScreen(_:))
        }
        switch action {
        case #selector(fstGoBack(_:)): return model.navigation.canGoBack
        case #selector(fstCloseDetail(_:)): return currentStack?.hasDetailPane == true
        case #selector(fstLayout(_:)): return pageMenus.page?.layout != nil
        case #selector(fstSort(_:)): return pageMenus.page?.sort != nil
        case #selector(fstFilter(_:)): return pageMenus.page?.filter != nil
        case #selector(fstFindRival(_:)): return pageMenus.page?.findRival != nil
        case #selector(fstPaths(_:)): return pageMenus.song?.paths != nil
        case #selector(fstOpenInShop(_:)): return pageMenus.song?.openShop != nil || pageMenus.song?.shopURL != nil
        case #selector(fstDeselect(_:)), #selector(fstNotifications(_:)): return model.session.selectedPlayer != nil
        case #selector(fstSelectThisProfile(_:)): return pageMenus.profile?.performIdentity != nil
        case #selector(fstViewRivalProfile(_:)): return pageMenus.profile?.viewRivalProfile != nil
        case #selector(fstScrollToSelection(_:)): return (currentPage as? AKPageController)?.primaryList?.selectedIndex != nil
        case #selector(fstNextSection(_:)): return adjacentSection(by: 1) != nil
        case #selector(fstPreviousSection(_:)): return adjacentSection(by: -1) != nil
        case #selector(fstSelectSection(_:)):
            return MacDestination.allCases.contains { $0.rawValue == item.identifier?.rawValue && model.navigation.visible.contains($0) }
        default: return true
        }
    }

    var publishedMenus: PageToolMenuState { closed ? PageToolMenuState() : (currentPage as? AKPageController)?.pageMenus ?? PageToolMenuState() }
    var publishedQuickLinks: QuickLinksController? { closed ? nil : (currentPage as? AKPageController)?.quickLinks }
    var visibleDestinations: [MacDestination] { model.navigation.visible }
    var sidebarCollapsed: Bool { split.splitViewItems.first?.isCollapsed == true }
    private var pageMenus: PageToolMenuState { publishedMenus }

    private func refreshToolbar() {
        guard !updatingToolbar else { return }
        updatingToolbar = true
        defer { updatingToolbar = false }
        if let toolbar = window?.toolbar {
            let actions = toolbarActions + globalActions
            let desired = actions.map(\.identifier)
            let current = toolbar.items.map(\.itemIdentifier)
            for (index, identifier) in current.enumerated().reversed()
                where identifier.rawValue.hasPrefix("fst.") && !desired.contains(identifier) {
                toolbar.removeItem(at: index)
            }
            for (offset, identifier) in desired.enumerated() where !toolbar.items.contains(where: { $0.itemIdentifier == identifier }) {
                let index = identifier == .akSearch || identifier == .akNotifications || identifier == .akProfile
                    ? toolbar.items.count : min(toolbar.items.count, 2 + offset)
                toolbar.insertItem(withItemIdentifier: identifier, at: index)
            }
            for item in toolbar.items {
                if let action = actions.first(where: { $0.identifier == item.itemIdentifier }) {
                    configure(item, action: action)
                }
            }
            if let sort = toolbar.items.first(where: { $0.itemIdentifier.rawValue == "fst.songs.sort" })?.view,
               let filter = toolbar.items.first(where: { $0.itemIdentifier.rawValue == "fst.songs.filter" })?.view,
               sort.nextKeyView !== filter {
                sort.nextKeyView = filter
            }
        }
        let title = currentPage?.title ?? model.navigation.selected.title
        if window?.title != title { window?.title = title }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace] + toolbarActions.map(\.identifier) + [.flexibleSpace] + globalActions.map(\.identifier)
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if itemIdentifier == .toggleSidebar || itemIdentifier == .sidebarTrackingSeparator { return nil }
        guard let action = (toolbarActions + globalActions).first(where: { $0.identifier == itemIdentifier }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.autovalidates = false
        configure(item, action: action)
        return item
    }

    /// A reused identifier can belong to a different account or the newly focused pane.
    private func configure(_ item: NSToolbarItem, action: AKToolbarAction) {
        let changed = item.label != action.title || item.action != action.action
        item.target = currentPage?.responds(to: action.action) == true ? currentPage : self
        item.isEnabled = action.isEnabled && activeSheet == nil
        if action.identifier == .akNotifications || action.identifier == .akProfile {
            let button = item.view as? NSButton ?? NSButton()
            button.bezelStyle = .toolbar
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.target = item.target
            button.action = action.action
            button.isEnabled = item.isEnabled
            button.setAccessibilityIdentifier(action.identifier.rawValue)
            button.setAccessibilityRole(.button)
            button.setAccessibilityElement(true)
            button.setAccessibilityChildren([])
            button.setAccessibilityValue(nil)
            if action.identifier == .akProfile {
                button.setAccessibilityHelp(RootProfileButton.accessibilityHint(hasPlayer: model.session.selectedPlayer != nil))
            } else {
                button.setAccessibilityHelp(nil)
            }
            if item.view == nil { item.view = button }
            item.minSize = Self.accountButtonSize
            item.maxSize = Self.accountButtonSize
            Self.fitAccountButton(button)
        }
        if action.identifier == .akNotifications {
            let count = model.session.notificationsCenter.unreadCount(for: model.session.selectedPlayer)
            let label = NotificationBadge.accessibilityLabel(unreadCount: count)
            item.label = label
            item.paletteLabel = action.title
            item.toolTip = label
            item.action = action.action
            if let button = item.view as? NSButton {
                button.title = ""
                button.setAccessibilityLabel(label)
                button.toolTip = label
            }
            if #available(macOS 26, *) {
                item.image = NSImage(systemSymbolName: "bell", accessibilityDescription: label)
                item.badge = NotificationBadge.text(unreadCount: count).map { .text($0) }
            } else {
                item.image = NSImage(systemSymbolName: count > 0 ? "bell.badge" : "bell", accessibilityDescription: label)
            }
            if let button = item.view as? NSButton {
                button.image = item.image
                Self.fitAccountButton(button)
            }
            return
        }
        if let value = action.accessibilityValue {
            let button = item.view as? NSButton ?? NSButton()
            button.bezelStyle = .toolbar
            button.imagePosition = .imageOnly
            button.image = action.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            button.target = item.target
            button.action = action.action
            button.isEnabled = item.isEnabled
            button.setAccessibilityIdentifier(action.identifier.rawValue)
            button.setAccessibilityLabel(action.title)
            button.setAccessibilityValue(value)
            button.toolTip = action.title
            if item.view == nil { button.sizeToFit(); item.view = button }
        }
        guard changed || action.identifier == .akProfile else { return }
        item.label = action.title
        item.paletteLabel = action.title
        switch action.identifier {
        case .akBack: item.toolTip = "Back (⌘[)"
        case .akClose: item.toolTip = "Close (Esc)"
        case .akSearch: item.toolTip = "Search Festival (⌘K)"
        case .init("fst.history.sort.open"): item.toolTip = "Sort Scores"
        default: item.toolTip = action.title
        }
        item.action = action.action
        if action.identifier == .akProfile, let player = model.session.selectedPlayer {
            let image = Self.monogram(for: player.displayName)
            image.accessibilityDescription = action.title
            item.image = image
        } else {
            item.image = action.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: action.title) }
        }
        if action.identifier == .akProfile, let button = item.view as? NSButton {
            button.title = ""
            button.image = item.image
            button.setAccessibilityLabel(action.title)
            button.toolTip = item.toolTip
            Self.fitAccountButton(button)
        }
    }

    /// Keeps both account actions at the native Mac control minimum, independently of their glyphs.
    private static let accountButtonSize = NSSize(width: 30, height: 30)

    /// - Parameter button: The native account control measured by the toolbar and accessibility.
    private static func fitAccountButton(_ button: NSButton) {
        if button.constraints.contains(where: { $0.firstAttribute == .width && $0.relation == .equal }) == false {
            button.widthAnchor.constraint(equalToConstant: accountButtonSize.width).isActive = true
        }
        if button.constraints.contains(where: { $0.firstAttribute == .height && $0.relation == .equal }) == false {
            button.heightAnchor.constraint(equalToConstant: accountButtonSize.height).isActive = true
        }
        button.frame.size = accountButtonSize
    }

    /// - Parameter name: The selected player's display name.
    /// - Returns: A scale-independent Mac toolbar image using the shared avatar policy.
    private static func monogram(for name: String) -> NSImage {
        let metrics = RootProfileButton.MonogramMetrics.current()
        let initial = ProfileAvatar.initial(for: name)
        let size = NSSize(width: metrics.diameter, height: metrics.diameter)
        return NSImage(size: size, flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect)
            let blue = BrandTokens.accentBlue.nsColor
            let purple = BrandTokens.accentPurple.nsColor
            NSGradient(colors: [blue, purple])?.draw(in: circle, angle: -45)
            if metrics.outlined {
                BrandTokens.glassBorder.nsColor.setStroke()
                NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
            }
            let font = NSFont.systemFont(ofSize: rect.height * 0.46, weight: .semibold)
            let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: font.pointSize) }
            let text = NSAttributedString(string: initial, attributes: [
                .font: rounded ?? font, .foregroundColor: BrandTokens.textPrimary.nsColor,
            ])
            let bounds = text.size()
            text.draw(at: NSPoint(x: rect.midX - bounds.width / 2, y: rect.midY - bounds.height / 2))
            return true
        }
    }

    private var globalActions: [AKToolbarAction] {
        var actions = [AKToolbarAction(.akSearch, title: "Search Festival", symbol: "magnifyingglass", action: #selector(fstSearch(_:)))]
        if model.session.selectedPlayer != nil {
            actions.append(.init(.akNotifications, title: "Notifications", symbol: "bell", action: #selector(fstNotifications(_:))))
        }
        actions.append(.init(.akProfile, title: model.session.selectedPlayer.map { "Show Statistics for \($0.displayName)" } ?? "Select Profile",
                             symbol: "person.crop.circle.badge.plus", action: #selector(fstToolbarProfile(_:))))
        return actions
    }
    private var toolbarActions: [AKToolbarAction] {
        var actions = (currentPage as? AKPageController)?.toolbarActions ?? []
        let path = model.navigation.paths[model.navigation.selected] ?? []
        let list = currentStack?.hasDetailPane == true
            ? OnDemandSplitPolicy.pathClosingDetail(path, section: selected, renderer: .desktop) : nil
        let atDetailRoot = list.map { path.count == $0.count + 1 } ?? false
        if atDetailRoot {
            actions.insert(.init(.akClose, title: "Close", symbol: "xmark", action: #selector(fstCloseDetail(_:))), at: 0)
        }
        if model.navigation.canGoBack && (!atDetailRoot || list?.isEmpty == false) {
            actions.insert(.init(.akBack, title: "Back", symbol: "chevron.left", action: #selector(fstGoBack(_:))), at: 0)
        }
        return actions
    }

    #if DEBUG
    private func run(_ command: MacDebugCommand) {
        switch command {
        case let .select(destination, number):
            if let destination { selectDestination(destination) }
            if let number { model.navigation.selectShortcut(number) }
        case let .route(raw):
            if let route = DebugLaunchRoute(environment: ["FST_DEBUG_ROUTE": raw]).route { push(route) }
        case .back: pop()
        case .refresh: fstRefresh(nil)
        case .search: openSearch()
        case .profile: presentProfile()
        case .notifications: presentNotifications()
        case .whatsNew: fstWhatsNew(nil)
        case .sort: fstSort(nil)
        case .filter: fstFilter(nil)
        case .settings: openSettings(.general)
        case let .settingsPane(pane): openSettings(pane)
        case .dismiss: dismissSheet()
        case .menus:
            if let menu = NSApp.mainMenu {
                try? MacDebugHooks.describe(menu).joined(separator: "\n").write(toFile: MacDebugHooks.menuDumpPath, atomically: true, encoding: .utf8)
            }
        case let .song(target):
            guard case let .songDetail(song) = currentStack?.selection else { return }
            switch target {
            case "leaderboard": selectDetail(.songLeaderboard(song, .lead, 1))
            case "history": selectDetail(.playerHistory(song, .lead))
            default: fstPaths(nil)
            }
        case let .key(name, modifiers): MacDebugHooks.sendKey(name, modifiers: modifiers)
        case .minimize: MacDebugHooks.setMainWindowMinimized(true)
        case .restore: MacDebugHooks.setMainWindowMinimized(false)
        }
    }
    #endif
}

extension NSToolbarItem.Identifier {
    static let akClose = Self("fst.toolbar.close")
    static let akBack = Self("fst.toolbar.back")
    static let akSearch = Self("fst.toolbar.search")
    static let akNotifications = Self("fst.toolbar.notifications")
    static let akProfile = Self("fst.toolbar.profile")
}
#endif
