#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Feature controller

/// Base for a native feature page. Only the top page of the focused column publishes tools.
@MainActor
class AKPageController: NSViewController {
    let context: AKContext
    var route: AppRoute?
    var firstRunPage: FirstRunPageKey? { nil }
    var pageMenus: PageToolMenuState { PageToolMenuState() }
    var quickLinks: QuickLinksController? { nil }
    var primaryList: (any AKListNavigable)? { nil }
    var initialResponder: NSView? { nil }
    var activeScrollView: NSScrollView? { nil }
    var toolbarActions: [AKToolbarAction] {
        guard quickLinks?.isAvailable == true else { return [] }
        return [AKToolbarAction(.init("fst.quick-links.open"), title: "Quick Links", symbol: "list.bullet",
                                action: #selector(showQuickLinks(_:)), accessibilityValue: quickLinks?.activeSection?.accessibilityTitle)]
    }
    var copyText: String? { nil }
    private var storedRefresh: (@MainActor () async -> Void)?
    private let quickRotor = AKQuickLinksRotor()
    private var quickObservation: AKObservation?
    #if DEBUG
    private var scrollStress: Task<Void, Never>?
    #endif
    var refreshAction: (@MainActor () async -> Void)? {
        get { storedRefresh }
        set { storedRefresh = newValue }
    }

    /// - Parameter context: The owning section's shared feature context.
    init(context: AKContext) {
        self.context = context
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    isolated deinit {
        quickObservation?.cancel()
        #if DEBUG
        scrollStress?.cancel()
        #endif
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        publishQuickLinks()
        configureSectionAccessibility(in: view)
        #if DEBUG
        if PageScrollStress.isRequested, self is AKLeaderboardsViewController || self is AKPlayerProfileController
            || self is AKSettingsViewController, let scroll = activeScrollView {
            scrollStress?.cancel()
            scrollStress = Task { @MainActor [weak scroll] in
                try? await Task.sleep(for: .seconds(PageScrollStress.initialDelay))
                guard !Task.isCancelled, let scroll, scroll.window != nil else { return }
                MainThreadStallMonitor.count(PageScrollStress.startCounter)
                for step in PageScrollStress.plan() {
                    guard !Task.isCancelled, scroll.window != nil else { return }
                    Self.scrollForStress(scroll, step: step)
                    try? await Task.sleep(for: .seconds(step.duration + step.pause))
                }
                if !Task.isCancelled { MainThreadStallMonitor.count(PageScrollStress.endCounter) }
            }
        }
        #endif
    }

    #if DEBUG
    override func viewDidDisappear() {
        super.viewDidDisappear()
        scrollStress?.cancel()
        scrollStress = nil
    }

    /// - Parameters:
    ///   - scroll: The displayed card page’s native scroll view.
    ///   - step: One end-to-end movement in the shared Debug workload.
    static func scrollForStress(_ scroll: NSScrollView, step: PageScrollStress.Step) {
        let clip = scroll.contentView
        let document = clip.documentRect
        var target = clip.bounds
        target.origin.y = (step.edge == .bottom) == clip.isFlipped
            ? document.maxY - target.height : document.minY
        let origin = clip.constrainBoundsRect(target).origin
        NSAnimationContext.runAnimationGroup { context in
            context.duration = step.duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            clip.animator().setBoundsOrigin(origin)
        }
    }
    #endif

    /// A new publication refreshes in place; an entity must not retain the previous account.
    func publicationDidChange() {}

    /// - Returns: The page's native section chooser, shared by Go and the toolbar.
    func quickLinksMenu() -> NSMenu {
        let menu = NSMenu(title: "Quick Links")
        AKMainMenu.populateQuickLinks(menu, links: quickLinks, target: self, action: #selector(chooseQuickLink(_:)))
        return menu
    }

    /// Present the focused page's section chooser using the same actions as Go.
    @objc func showQuickLinks(_ sender: Any?) {
        guard let links = quickLinks, links.isAvailable else { return }
        let menu = quickLinksMenu()
        if let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        } else {
            let anchor = (sender as? NSToolbarItem)?.view ?? (sender as? NSView) ?? view
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height), in: anchor)
        }
    }

    @objc func chooseQuickLink(_ sender: NSMenuItem) {
        // The page's jump observer owns scrolling. Only a rotor needs synchronous realization.
        if let id = sender.identifier?.rawValue { quickLinks?.jump(to: id) }
    }

    /// Place a measured section at the shared activation line in a flipped scroll document.
    func landQuickLink(_ frame: NSRect, in scroll: NSScrollView) {
        guard let links = quickLinks else { return }
        let clip = scroll.contentView
        var target = clip.bounds
        let heading = links.jumpTarget.flatMap { id in
            links.sections.first { $0.id == id }.flatMap { section in
                self.heading(for: section, near: frame, in: scroll)
            }
        }
        target.origin.y = (heading?.frame.minY ?? frame.minY) - CGFloat(links.activationOffset) - scroll.contentInsets.top
        clip.scroll(to: clip.constrainBoundsRect(target).origin)
        scroll.reflectScrolledClipView(clip)
    }

    /// Jumps via the controller so native menus and the rotor own exactly the same destination.
    /// - Parameter id: Stable section identifier from the page's ordered model.
    func jumpQuickLink(to id: String) {
        guard let links = quickLinks, links.sections.contains(where: { $0.id == id }) else { return }
        links.jump(to: id)
        if let frame = links.currentFrame(for: id), let scroll = activeScrollView {
            let origin = scroll.contentView.bounds.minY + scroll.contentInsets.top
            let target = NSRect(x: 0, y: origin + frame.minY, width: scroll.contentView.bounds.width,
                                height: frame.maxY - frame.minY)
            landQuickLink(target, in: scroll)
        }
    }

    /// - Parameter section: The ordered destination that VoiceOver selected.
    /// - Returns: The real native heading after realizing the destination, or the scroll surface.
    func quickLinkTarget(_ section: QuickLinkSection) -> (any NSAccessibilityElementProtocol)? {
        jumpQuickLink(to: section.id)
        view.layoutSubtreeIfNeeded()
        guard let scroll = activeScrollView else { return view }
        if let document = scroll.documentView {
            document.layoutSubtreeIfNeeded()
            if let table = document as? NSTableView, table.numberOfColumns > 0 {
                let visible = table.rows(in: table.convert(scroll.contentView.bounds, from: scroll.contentView))
                let start = max(0, visible.location)
                let end = min(table.numberOfRows, visible.location + visible.length)
                if start < end {
                    for row in start..<end { _ = table.view(atColumn: 0, row: row, makeIfNecessary: true) }
                }
            }
            if let current = quickLinks?.currentFrame(for: section.id) {
                let origin = scroll.contentView.bounds.minY + scroll.contentInsets.top
                let frame = NSRect(x: 0, y: origin + current.minY, width: document.bounds.width,
                                   height: current.maxY - current.minY)
                if let heading = heading(for: section, near: frame, in: scroll) { return heading.view }
            }
            if let heading = headings(in: document).first(where: { $0.accessibilityLabel() == section.title }) { return heading }
        }
        return scroll
    }

    /// Runs the page's refresh, if it has one.
    func refresh() async {
        if let action = refreshAction { await action() }
        else { context.model.refresh() }
    }

    /// Notifies the shell when a feature's tools or Quick Links change.
    func pageToolsDidChange() {
        NotificationCenter.default.post(name: .akPageToolsDidChange, object: self)
        publishQuickLinks()
        if isViewLoaded, quickLinks == nil { configureSectionAccessibility(in: view) }
    }

    private func publishQuickLinks() {
        guard isViewLoaded else { return }
        quickRotor.page = self
        if let links = quickLinks {
            let top = links.sections.filter { !$0.id.contains(".") }
            if top.count >= 2 {
                let sections = links.sections.filter { section in
                    guard let prefix = section.id.split(separator: ".", maxSplits: 1).first,
                          section.id.contains(".") else { return true }
                    return !top.contains { $0.id.localizedCaseInsensitiveContains(String(prefix)) }
                }
                if sections != links.sections { links.configure(title: links.title, explicit: sections) }
            }
            if quickObservation == nil {
                quickObservation = AKObservation(track: { [weak self] in
                    guard let links = self?.quickLinks else { return }
                    _ = links.activeID
                    _ = links.sections
                }, apply: { [weak self] in self?.refreshQuickLinksAccessibility() })
            }
        }
        refreshQuickLinksAccessibility()
    }

    private func refreshQuickLinksAccessibility() {
        guard isViewLoaded else { return }
        let links = quickLinks
        let other = ((view.value(forKey: "accessibilityCustomRotors") as? [NSAccessibilityCustomRotor]) ?? [])
            .filter { $0.label != "Quick Links" }
        if links?.isAvailable == true {
            quickRotor.rotor.itemLoadingDelegate = quickRotor
            view.setAccessibilityCustomRotors(other + [quickRotor.rotor])
        } else {
            view.setAccessibilityCustomRotors(other)
        }
        let value = links?.activeSection?.accessibilityTitle
        guard let toolbar = view.window?.toolbar else { return }
        for item in toolbar.items where item.action == #selector(showQuickLinks(_:)) {
            item.toolTip = "Jumps to a section of this page"
            let button = item.view as? NSButton ?? NSButton()
            if item.view == nil {
                button.bezelStyle = .toolbar
                button.imagePosition = .imageOnly
                button.image = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: nil)
                button.sizeToFit()
                item.view = button
            }
            button.target = item.target
            button.action = item.action
            button.isEnabled = item.isEnabled
            AKLayout.label(button, "fst.quick-links.open", "Quick Links", role: .menuButton)
            button.setAccessibilityHelp("Jumps to a section of this page")
            button.setAccessibilityValue(value)
            button.toolTip = "Jumps to a section of this page"
        }
    }

    private func heading(for section: QuickLinkSection, near frame: NSRect, in scroll: NSScrollView) -> (view: NSView, frame: NSRect)? {
        guard let document = scroll.documentView else { return nil }
        return headings(in: document).compactMap { heading -> (view: NSView, frame: NSRect)? in
            let name = heading.accessibilityLabel() ?? (heading as? NSTextField)?.stringValue
            let identifier = heading.accessibilityIdentifier()
            guard name == section.title || name == section.accessibilityTitle || identifier == section.id
                    || identifier.hasSuffix(".\(section.id)") || identifier.hasSuffix(":\(section.id)") else { return nil }
            let rect = heading.convert(heading.bounds, to: document)
            if frame.minY - rect.minY <= 72, rect.maxY <= frame.minY + 2 { return (heading, rect) }
            if rect.minY >= frame.minY, rect.minY - frame.minY <= 24 { return (heading, rect) }
            return nil
        }.min { abs($0.frame.minY - frame.minY) < abs($1.frame.minY - frame.minY) }
    }

    private func headings(in view: NSView) -> [NSView] {
        var result: [NSView] = []
        if Self.isHeading(view) { result.append(view) }
        for child in view.subviews { result += headings(in: child) }
        return result
    }

    private static func isHeading(_ view: NSView) -> Bool {
        view.accessibilityRoleDescription() == "heading" || view.accessibilityRole()?.rawValue == "AXHeading"
    }

    /// Native card headings and column stacks retain their semantic reading order when assembled.
    /// Call after a page is assembled, not during every layout pass.
    private func configureSectionAccessibility(in view: NSView) {
        if let outer = view as? NSStackView {
            if let heading = outer.arrangedSubviews.first as? NSStackView,
               outer.arrangedSubviews.dropFirst().first is AKCardView,
               let title = heading.arrangedSubviews.first as? NSTextField {
                if !heading.accessibilityIdentifier().isEmpty {
                    heading.setAccessibilityRole(.staticText)
                    heading.setAccessibilityRoleDescription("heading")
                    if #available(macOS 26, *) { heading.setAccessibilityRole(.init(rawValue: "AXHeading")) }
                    title.setAccessibilityElement(false)
                } else {
                    AKLayout.heading(title)
                    title.setAccessibilityLabel(title.stringValue)
                }
            }
            if outer.orientation == .horizontal, outer.arrangedSubviews.count == 2,
               outer.arrangedSubviews.allSatisfy({ column in
                   guard let column = column as? NSStackView, column.orientation == .vertical else { return false }
                   return column.arrangedSubviews.contains { section in
                       guard let section = section as? NSStackView else { return false }
                       return section.arrangedSubviews.dropFirst().first is AKCardView
                   }
               }) {
                outer.setAccessibilityChildren(outer.arrangedSubviews)
                outer.setAccessibilityChildrenInNavigationOrder(outer.arrangedSubviews)
                for column in outer.arrangedSubviews.compactMap({ $0 as? NSStackView }) {
                    column.setAccessibilityChildren(column.arrangedSubviews)
                    column.setAccessibilityChildrenInNavigationOrder(column.arrangedSubviews)
                }
            }
        }
        for child in view.subviews { configureSectionAccessibility(in: child) }
    }
}

/// The native rotor searches the same ordered model as the menu and loads a real destination on selection.
@MainActor
private final class AKQuickLinksRotor: NSObject, @MainActor NSAccessibilityCustomRotorItemSearchDelegate, @MainActor NSAccessibilityElementLoading {
    weak var page: AKPageController?
    lazy var rotor = NSAccessibilityCustomRotor(label: "Quick Links", itemSearchDelegate: self)

    /// - Parameters:
    ///   - rotor: The native rotor being searched.
    ///   - parameters: The previous result, direction and optional filter.
    /// - Returns: The next destination in page order, without wrapping.
    func rotor(_ rotor: NSAccessibilityCustomRotor, resultFor parameters: NSAccessibilityCustomRotor.SearchParameters) -> NSAccessibilityCustomRotor.ItemResult? {
        guard let links = page?.quickLinks, links.isAvailable else { return nil }
        let filter = parameters.filterString
        let matches = links.sections.filter {
            filter.isEmpty || $0.accessibilityTitle.localizedCaseInsensitiveContains(filter)
        }
        let current = parameters.currentItem?.itemLoadingToken as? String
        let index = current.flatMap { value in matches.firstIndex { $0.id == value } }
        let next = index.map { $0 + (parameters.searchDirection == .next ? 1 : -1) }
            ?? (parameters.searchDirection == .next ? 0 : matches.count - 1)
        guard matches.indices.contains(next) else { return nil }
        let section = matches[next]
        return NSAccessibilityCustomRotor.ItemResult(itemLoadingToken: section.id as NSString, customLabel: section.accessibilityTitle)
    }

    /// - Parameter token: The stable Quick Links section identifier.
    /// - Returns: The realized native heading, if the current page still offers it.
    func accessibilityElement(withToken token: NSAccessibilityLoadingToken) -> (any NSAccessibilityElementProtocol)? {
        guard let id = token as? String, let page,
              let section = page.quickLinks?.sections.first(where: { $0.id == id }) else { return nil }
        return page.quickLinkTarget(section)
    }
}

extension Notification.Name {
    /// Posted by a native feature after changing its published commands.
    static let akPageToolsDidChange = Notification.Name("FSTAKPageToolsDidChange")
}
#endif
