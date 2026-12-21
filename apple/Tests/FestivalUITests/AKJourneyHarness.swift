#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

/// Owns only the lifetime of a hosted model's private suite, including writes by Settings.
final class AKHostedPreferences: UserDefaults {
    private let suite: String
    var suiteName: String { suite }

    /// - Parameter id: Unique identifier for this model's preference domain.
    init?(id: UUID) {
        suite = "fst.tests.ak-model.\(id.uuidString)"
        super.init(suiteName: suite)
    }

    deinit { removePersistentDomain(forName: suite) }
}

/// Isolated guide and notification stores for a hosted session.
@MainActor
final class AKJourneyGuideStores {
    let defaults: AKHostedPreferences
    let suiteName: String
    let firstRun: FirstRunCenter
    let notifications: NotificationsCenter
    let launcher: WhatsNewLauncher
    let changelogHash: String

    /// - Parameters:
    ///   - defaults: Fresh hosted preference domain.
    ///   - environment: Explicit What's New launch environment.
    ///   - changelogHash: Changelog identity for this fixture.
    init(defaults: AKHostedPreferences, environment: [String: String], changelogHash: String) {
        self.defaults = defaults
        self.suiteName = defaults.suiteName
        self.firstRun = FirstRunCenter(store: FirstRunSeenStore(defaults: defaults), debugMode: .normal)
        self.notifications = NotificationsCenter(seenDefaults: defaults)
        self.launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: defaults),
                                         environment: environment, changelogHash: changelogHash)
        self.changelogHash = changelogHash
    }

    /// Seed the guides other than the requested pages and optionally the changelog.
    /// - Parameters:
    ///   - pages: Pages left unseen.
    ///   - changelog: Whether to mark the changelog seen.
    func seedGuidesSeen(except pages: Set<FirstRunPageKey> = [], changelog: Bool = true) {
        let slides = FirstRunPageKey.allCases.filter { !pages.contains($0) }.flatMap { FirstRunCatalog.slides(for: $0) }
        FirstRunSeenStore(defaults: defaults).markSeen(slides)
        if changelog { ChangelogSeenStore(defaults: defaults).markSeen(version: "st-fixture", hash: changelogHash) }
    }

    /// Remove the isolated persistent domain after closing its windows.
    func remove() {
        defaults.removePersistentDomain(forName: suiteName)
        #expect(defaults.persistentDomain(forName: suiteName)?.isEmpty != false)
    }
}

/// Install private guide stores before either session center is accessed.
/// - Parameters:
///   - session: Session whose center registries are still empty.
///   - whatsNewEnvironment: Explicit launch environment.
///   - changelogHash: Changelog identity for this fixture.
/// - Returns: Stores and cleanup owner.
@MainActor
func akJourneyGuideStores(installingOn session: FestivalSession, whatsNewEnvironment: [String: String] = [:],
                          changelogHash: String = Changelog.currentHash) throws -> AKJourneyGuideStores {
    let defaults = try #require(AKHostedPreferences(id: UUID()))
    let stores = AKJourneyGuideStores(defaults: defaults, environment: whatsNewEnvironment, changelogHash: changelogHash)
    var installed = false
    defer { if !installed { stores.remove() } }
    try #require(stores.suiteName == stores.defaults.suiteName)
    try #require(defaults.persistentDomain(forName: stores.suiteName)?.isEmpty != false)
    try #require(session.installNotificationsCenter(stores.notifications))
    try #require(session.installFirstRunCenter(stores.firstRun))
    try #require(session.notificationsCenter === stores.notifications)
    try #require(session.firstRunCenter === stores.firstRun)
    installed = true
    return stores
}

extension MacAppModel {
    /// Hosted windows must not inherit the shared SwiftPM runner's saved chart choices.
    /// - Parameters:
    ///   - session: Fixture session.
    ///   - storage: Optional sidebar restoration domain.
    ///   - initial: Starting destination.
    ///   - initialRoute: Optional pushed route.
    convenience init(session: FestivalSession, storage: UserDefaults?, initial: MacDestination? = nil,
                     initialRoute: AppRoute? = nil) {
        guard let preferences = AKHostedPreferences(id: UUID()) else {
            preconditionFailure("Unable to create isolated AppKit preferences")
        }
        self.init(session: session, storage: storage, preferences: preferences, initial: initial, initialRoute: initialRoute)
    }
}

/// A dedicated fixture session, never the production client.
@MainActor
func akJourneySession(player: Bool = false) async throws -> FestivalSession {
    let origin = try await RivalsMockService.shared.baseURL()
    return try akJourneySession(origin: origin, account: player ? ("fixture-player-1", "Fixture Player 1") : nil)
}

/// - Parameters:
///   - origin: Explicit loopback origin owned by the test harness.
///   - account: Fixture identity, or nil for anonymous navigation.
/// - Returns: A session with a self-cleaning private selection domain.
@MainActor
func akJourneySession(origin: URL, account: (String, String)?) throws -> FestivalSession {
    _ = NSApplication.shared
    try #require(origin.scheme == "http" && origin.host == "127.0.0.1" && (origin.port ?? 0) > 0)
    let client = try FestivalAPI(baseURL: origin, transport: URLSessionHTTPTransport())
    let storage = try #require(AKHostedPreferences(id: UUID()))
    if let (id, name) = account {
        let identity = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: id, displayName: name))
        storage.set(try JSONEncoder().encode(identity), forKey: SelectedPlayerIdentity.storageKey)
    }
    return FestivalSession(factory: { client }, selectionStorage: storage, artworkSettingsStorage: storage)
}

/// AppKit's content window: never shown and retained by the caller.
@MainActor
func akJourneyWindow(_ controller: NSViewController, size: CGSize = MacWindowMetrics.defaultSize) -> NSWindow {
    _ = NSApplication.shared
    let window = AKJourneyHostingWindow(
        contentRect: NSRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    controller.view.frame = CGRect(origin: .zero, size: size)
    controller.preferredContentSize = size
    window.contentViewController = controller
    window.orderOut(nil)
    window.appearance?.performAsCurrentDrawingAppearance {
        window.backgroundColor = .windowBackgroundColor
    }
    if let root = window.contentView, root.layer?.backgroundColor == nil {
        root.wantsLayer = true
        root.layer?.backgroundColor = window.backgroundColor.cgColor
    }
    window.setContentSize(size)
    controller.view.frame = CGRect(origin: .zero, size: size)
    controller.view.layoutSubtreeIfNeeded()
    let lifecycle = AKJourneyWindowDelegate(controller)
    window.lifecycle = lifecycle
    window.delegate = lifecycle
    controller.viewWillAppear()
    controller.viewDidAppear()
    window.contentView?.layoutSubtreeIfNeeded()
    return window
}

@MainActor
private final class AKJourneyHostingWindow: NSWindow {
    var lifecycle: AKJourneyWindowDelegate?
}

@MainActor
private final class AKJourneyWindowDelegate: NSObject, NSWindowDelegate {
    private let controller: NSViewController

    init(_ controller: NSViewController) { self.controller = controller }

    func windowWillClose(_ notification: Notification) {
        controller.viewWillDisappear()
        controller.viewDidDisappear()
    }
}

/// Condition-based AppKit readiness without a fixed sleep or a live service.
@MainActor
func akJourneyAwait(sourceLocation: SourceLocation = #_sourceLocation, _ condition: @MainActor () -> Bool) async throws {
    var budget = NativeHostedPollBudget(.seconds(12))
    while !condition(), !budget.isExhausted {
        try await budget.sleep(for: .milliseconds(40))
    }
    try #require(condition(), "native AppKit view did not become ready", sourceLocation: sourceLocation)
}

/// Capture real native AppKit pixels; an optional export is outside the checkout.
@MainActor
func akJourneyBitmap(_ window: NSWindow, name: String, reachableOnly: Bool = false,
                     content: NSView? = nil) throws -> CGImage {
    let view = try #require(content ?? window.contentView)
    try #require(view.window === window)
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    let bounds = view.bounds
    try #require(bounds.width > 0 && bounds.height > 0)
    let image = try nativeHostedCache(view, in: bounds)
    _ = try nativeHostedPNG(image, filename: "ak-\(name).png", environment: "FST_AK_RENDER_OUT")
    if let directory = ProcessInfo.processInfo.environment["FST_AK_AX_OUT"] {
        let nodes = reachableOnly ? akJourneyReachableAX(view) : akJourneyAX(view)
        let dump = nodes.map { "\($0.id) | \($0.role) | \($0.name) | \($0.value) | \($0.selected)" }
            .joined(separator: "\n")
        let url = URL(fileURLWithPath: directory).appendingPathComponent("ak-\(name).ax.txt")
        try dump.write(to: url, atomically: true, encoding: .utf8)
    }
    #expect(image.width >= Int(view.bounds.width) * 2)
    #expect(image.height >= Int(view.bounds.height) * 2)
    return image
}

// MARK: - Accessibility

/// The native tree's name, role, state and point frame, in its reading order.
struct AKJourneyAXNode: Equatable {
    let id: String
    let role: String
    let name: String
    let value: String
    let isElement: Bool
    let selected: Bool
    let enabled: Bool
    let frame: CGRect
}

/// Walks AppKit accessibility children before native subviews, de-duplicating proxies.
@MainActor
func akJourneyAX(_ root: NSView) -> [AKJourneyAXNode] {
    akJourneyAX(root, includeSubviews: true)
}

/// Reachable native elements in accessibility navigation order, without diagnostic subview fallback.
@MainActor
func akJourneyReachableAX(_ root: NSView) -> [AKJourneyAXNode] {
    akJourneyAX(root, includeSubviews: false).filter(\.isElement)
}

/// The native toolbar's accessibility navigation order, never its configured item order.
@MainActor
func akJourneyToolbarAX(_ toolbar: NSToolbar, window: NSWindow, mountedViews: [NSView] = []) -> [AKJourneyAXNode] {
    guard window.toolbar === toolbar else { return [] }
    func attribute(_ object: NSObject, _ key: String) -> Any? {
        object.responds(to: NSSelectorFromString(key)) ? object.value(forKey: key) : nil
    }
    func children(_ object: NSObject) -> [NSObject] {
        let order = (attribute(object, "accessibilityChildrenInNavigationOrder") as? [Any])
            ?? (attribute(object, "accessibilityChildren") as? [Any]) ?? []
        return order.compactMap { $0 as? NSObject }
    }
    func isToolbar(_ object: NSObject) -> Bool {
        (attribute(object, "accessibilityRole") as? String) == "AXToolbar"
    }
    var seen = Set<ObjectIdentifier>()
    func find(_ object: NSObject, depth: Int) -> NSObject? {
        guard depth < 100, seen.insert(ObjectIdentifier(object)).inserted else { return nil }
        if isToolbar(object) { return object }
        for child in children(object) {
            if let found = find(child, depth: depth + 1) { return found }
        }
        return nil
    }
    window.layoutIfNeeded()
    if let button = attribute(window, "accessibilityToolbarButton") as? NSObject,
       let object = find(button, depth: 0) {
        return akJourneyAXObject(object, includeSubviews: false)
    }
    for view in mountedViews {
        var parent = attribute(view, "accessibilityParent") as? NSObject
        var ancestors = Set<ObjectIdentifier>()
        while let object = parent, ancestors.insert(ObjectIdentifier(object)).inserted {
            if isToolbar(object) { return akJourneyAXObject(object, includeSubviews: false) }
            parent = attribute(object, "accessibilityParent") as? NSObject
        }
    }
    seen.removeAll()
    if let object = find(window, depth: 0) { return akJourneyAXObject(object, includeSubviews: false) }
    return []
}

/// - Parameters:
///   - root: The native host.
///   - includeSubviews: Disable the diagnostic view fallback when checking the
///     system-provided navigation order; subviews are not evidence of reachability.
/// - Returns: Named native elements and structural containers in traversal order.
@MainActor
func akJourneyAX(_ root: NSView, includeSubviews: Bool) -> [AKJourneyAXNode] {
    root.layoutSubtreeIfNeeded()
    return akJourneyAXObject(root, includeSubviews: includeSubviews)
}

@MainActor
private func akJourneyAXObject(_ root: NSObject, includeSubviews: Bool) -> [AKJourneyAXNode] {
    var seen = Set<ObjectIdentifier>()
    var result: [AKJourneyAXNode] = []
    func attribute(_ object: NSObject, _ key: String) -> Any? {
        object.responds(to: NSSelectorFromString(key)) ? object.value(forKey: key) : nil
    }
    func text(_ object: NSObject, _ key: String) -> String {
        switch attribute(object, key) {
        case let value as String: value
        case let value as NSAttributedString: value.string
        case let value as NSNumber: value.stringValue
        default: ""
        }
    }
    func walk(_ object: NSObject, depth: Int) {
        guard depth < 100, seen.insert(ObjectIdentifier(object)).inserted else { return }
        // AppKit can return the button's cell directly in the native navigation order.
        if let cell = object as? NSButtonCell, cell.isAccessibilityElement(),
           let button = cell.controlView as? NSButton, button.cell === cell {
            walk(button, depth: depth + 1)
            return
        }
        if let view = object as? NSView, view.isHiddenOrHasHiddenAncestor { return }
        // AppKit can put the role, value and enabled state on an NSButtonCell
        // while its containing view owns the stable identifier and label.
        let cell = (object as? NSButton)?.cell
        let proxy = cell.flatMap { $0.isAccessibilityElement() ? $0 : nil }
        let nativeRole = text(object, "accessibilityRole")
        let rawRole = (nativeRole.isEmpty || nativeRole == "AXUnknown")
            ? proxy.map { text($0, "accessibilityRole") } ?? nativeRole : nativeRole
        let isHeading = text(object, "accessibilityRoleDescription").caseInsensitiveCompare("heading") == .orderedSame
        let controlRole: String
        if object is NSPopUpButton { controlRole = "AXPopUpButton" }
        else if object is NSSearchField { controlRole = "AXSearchField" }
        else if let button = object as? NSButton {
            switch button.bezelStyle {
            case .disclosure: controlRole = "AXDisclosureTriangle"
            default: controlRole = "AXButton"
            }
        }
        else if object is NSTextField { controlRole = "AXStaticText" }
        else { controlRole = "" }
        let role = isHeading ? "AXHeading" : (rawRole.isEmpty || rawRole == "AXUnknown" ? controlRole : rawRole)
        let nativeTitle = (object as? NSButton)?.title ?? (object as? NSTextField)?.stringValue ?? ""
        let name = [text(object, "accessibilityLabel"), text(object, "accessibilityTitle"), nativeTitle,
                    text(object, "accessibilityValue")].first { !$0.isEmpty } ?? ""
        let element = (attribute(object, "isAccessibilityElement") as? Bool) == true || proxy != nil
        let value = text(object, "accessibilityValue")
        if let proxy { seen.insert(ObjectIdentifier(proxy)) }
        if element || !role.isEmpty {
            result.append(AKJourneyAXNode(
                id: text(object, "accessibilityIdentifier"), role: role, name: name,
                value: value.isEmpty ? proxy.map { text($0, "accessibilityValue") } ?? "" : value,
                isElement: element,
                selected: (attribute(object, "isAccessibilitySelected") as? Bool) ?? false,
                enabled: (object as? NSButton)?.isEnabled ?? (attribute(object, "isAccessibilityEnabled") as? Bool) ?? true,
                frame: (attribute(object, "accessibilityFrame") as? NSValue)?.rectValue ?? .zero
            ))
        }
        let navigation = attribute(object, "accessibilityChildrenInNavigationOrder") as? [Any]
        let children = navigation ?? (attribute(object, "accessibilityChildren") as? [Any]) ?? []
        for child in children.compactMap({ $0 as? NSObject }) {
            if object is NSButton || object is NSScroller, !(child is NSView),
               text(child, "accessibilityIdentifier").isEmpty, text(child, "accessibilityLabel").isEmpty,
               ["AXButton", "AXCheckBox", "AXRadioButton", "AXDisclosureTriangle"].contains(text(child, "accessibilityRole")) { continue }
            walk(child, depth: depth + 1)
        }
        if let view = object as? NSView {
            if let table = view as? NSTableView, includeSubviews || navigation == nil {
                let rows = (attribute(table, "accessibilityVisibleRows") as? [Any])
                    ?? (attribute(table, "accessibilityRows") as? [Any]) ?? []
                for row in rows.compactMap({ $0 as? NSObject }) { walk(row, depth: depth + 1) }
            }
            if includeSubviews {
                for child in view.subviews { walk(child, depth: depth + 1) }
            }
        }
    }
    walk(root, depth: 0)
    return result
}

/// Only native controls with an actual action must have a nonempty name.
@MainActor
func akJourneyNamedControls(_ nodes: [AKJourneyAXNode]) -> [String] {
    let actionable: Set<String> = ["AXButton", "AXCheckBox", "AXPopUpButton", "AXRadioButton", "AXSlider",
                                   "AXIncrementor", "AXTextField", "AXSearchField", "AXLink",
                                   "AXMenuButton", "AXDisclosureTriangle"]
    return nodes.filter { actionable.contains($0.role) && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        .map(\.id)
}

/// Dispatch to the native cell when it owns the button's AX action. AppKit may
/// return false even after sending the action; callers must verify its effect.
@MainActor
func akJourneyPress(_ button: NSButton, sourceLocation: SourceLocation = #_sourceLocation) throws {
    try #require(button.isEnabled && !button.isHiddenOrHasHiddenAncestor, sourceLocation: sourceLocation)
    if let cell = button.cell, cell.isAccessibilityElement() {
        _ = cell.accessibilityPerformPress()
    } else {
        try #require(button.isAccessibilityElement(), sourceLocation: sourceLocation)
        _ = button.accessibilityPerformPress()
    }
}

/// AppKit canary: the harness sees real controls, a native AX value and backing pixels.
@MainActor
@Test func akJourneyHarnessProvesNativeControlsAndBitmaps() throws {
    let controller = NSViewController()
    let button = NSButton(title: "Fixture action", target: nil, action: nil)
    button.bezelStyle = .rounded
    button.setAccessibilityIdentifier("fst.ak.fixture.button")
    button.frame = CGRect(x: 20, y: 20, width: 160, height: 44)
    controller.view = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
    controller.view.addSubview(button)
    let window = akJourneyWindow(controller, size: CGSize(width: 400, height: 200))
    defer { window.close() }
    let nodes = akJourneyAX(controller.view)
    #expect(nodes.contains { $0.id == "fst.ak.fixture.button" && $0.name == "Fixture action" && $0.role == "AXButton" && $0.isElement })
    #expect(akJourneyReachableAX(controller.view).contains { $0.id == "fst.ak.fixture.button" && $0.isElement })
    #expect(akJourneyNamedControls(nodes).isEmpty)
    let image = try akJourneyBitmap(window, name: "harness")
    #expect(nativeHostedContent(image).inkFraction > 0)
}

/// The diagnostic view walk must not turn an inaccessible or disconnected view into a reachable stop.
@MainActor
@Test func akJourneyHarnessRejectsInaccessibleAndDisconnectedSubviews() {
    let root = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
    func button(_ name: String, _ id: String) -> NSButton {
        let control = NSButton(title: name, target: nil, action: nil)
        control.setAccessibilityIdentifier(id)
        control.setAccessibilityLabel(name)
        control.setAccessibilityElement(true)
        control.cell?.setAccessibilityElement(true)
        return control
    }
    let first = button("First", "fst.ak.fixture.first")
    let second = button("Second", "fst.ak.fixture.second")
    let inaccessible = button("Inaccessible", "fst.ak.fixture.inaccessible")
    inaccessible.setAccessibilityElement(false)
    inaccessible.cell?.setAccessibilityElement(false)
    let disconnected = button("Disconnected", "fst.ak.fixture.disconnected")
    for view in [first, inaccessible, second, disconnected] { root.addSubview(view) }
    root.setAccessibilityChildrenInNavigationOrder([second, inaccessible, first])
    let reachable = akJourneyReachableAX(root)
    #expect(reachable.map(\.id) == ["fst.ak.fixture.second", "fst.ak.fixture.first"])
    #expect(!reachable.contains { $0.id == inaccessible.accessibilityIdentifier() || $0.id == disconnected.accessibilityIdentifier() })
    #expect(disconnected.isAccessibilityElement())
    let diagnostic = akJourneyAX(root)
    #expect(diagnostic.contains { $0.id == inaccessible.accessibilityIdentifier() && !$0.isElement })
    #expect(diagnostic.contains { $0.id == disconnected.accessibilityIdentifier() && $0.isElement })
}

/// A real feature heading stays semantic, and hidden native actions are not reachable.
@MainActor
@Test func akJourneyHeadingsAndHiddenControlsStayNative() throws {
    let sort = AKSongsSortController(mode: .title, ascending: true, modes: [.title], instrumentModes: [],
                                     shopAvailable: false, identifier: "fst.songs.sort") { _, _ in }
    let window = akJourneyWindow(sort, size: CGSize(width: 340, height: 470))
    defer { window.close() }
    let hidden = NSButton(title: "Hidden action", target: nil, action: nil)
    hidden.setAccessibilityIdentifier("fst.ak.hidden")
    hidden.isHidden = true
    sort.view.addSubview(hidden)
    let nodes = akJourneyAX(sort.view)
    #expect(nodes.contains { $0.id == "fst.songs.sort.title" && $0.name == "Sort By" && $0.role == "AXHeading" })
    #expect(!nodes.contains { $0.id == "fst.ak.hidden" })
    #expect(akJourneyNamedControls(nodes).isEmpty)
}
#endif
