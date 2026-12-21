#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalUI

private final class BNReadOnlyDefaults: UserDefaults {
    init() { super.init(suiteName: "fst.bn.readonly.\(UUID().uuidString)")! }
    override func bool(forKey defaultName: String) -> Bool { false }
    override func object(forKey defaultName: String) -> Any? { nil }
    override func set(_ value: Any?, forKey defaultName: String) { Issue.record("Unexpected preference write") }
    override func set(_ value: Bool, forKey defaultName: String) { Issue.record("Unexpected preference write") }
    override func removeObject(forKey defaultName: String) { Issue.record("Unexpected preference removal") }
    override func removePersistentDomain(forName domainName: String) { Issue.record("Unexpected domain removal") }
}

@MainActor
private final class BNKeyRecorder: NSResponder {
    var keys: [UInt16] = []
    override func keyDown(with event: NSEvent) { keys.append(event.keyCode) }
}

@MainActor
private final class BNActionTarget: NSObject {
    var actions = 0
    @objc func activate(_ sender: Any?) { actions += 1 }
}

@MainActor
private final class BNObservation {
    var calls = 0
}

/// Records registrations and removals without forwarding notifications or retaining observed objects.
private final class BNRecordingCenter: NotificationCenter, @unchecked Sendable {
    final class Registration {
        let name: Notification.Name?
        let objectWasNil: Bool
        weak var object: AnyObject?
        let isMainQueue: Bool
        let token: any NSObjectProtocol
        let block: @Sendable (Notification) -> Void
        var removalCount = 0

        init(name: Notification.Name?, object: Any?, isMainQueue: Bool, token: any NSObjectProtocol,
             block: @escaping @Sendable (Notification) -> Void) {
            self.name = name
            objectWasNil = object == nil
            self.object = object.map { $0 as AnyObject }
            self.isMainQueue = isMainQueue
            self.token = token
            self.block = block
        }
    }

    final class Removal {
        let observer: AnyObject
        let name: Notification.Name?
        let objectWasNil: Bool
        weak var object: AnyObject?

        init(observer: Any, name: Notification.Name?, object: Any?) {
            self.observer = observer as AnyObject
            self.name = name
            objectWasNil = object == nil
            self.object = object.map { $0 as AnyObject }
        }
    }

    struct Match: Sendable {
        let block: @Sendable (Notification) -> Void
        let valid: Bool
    }

    struct Facts: Sendable {
        let index: Int
        let name: Notification.Name?
        let objectWasNil: Bool
        let isWindow: Bool
        let isMainQueue: Bool
    }

    struct Counts: Sendable {
        let added: Int
        let foreign: Int
        let duplicate: Int
        let filtered: Int
        let invalid: Int
    }

    private let lock = NSLock()
    private var added: [Registration] = []
    private var removals: [Removal] = []
    private var depth: [ObjectIdentifier: Int] = [:]
    private var foreign = 0
    private var duplicate = 0
    private var filtered = 0
    private var invalid = 0

    override func addObserver(forName name: Notification.Name?, object obj: Any?, queue: OperationQueue?,
                              using block: @escaping @Sendable (Notification) -> Void) -> any NSObjectProtocol {
        let token = super.addObserver(forName: name, object: obj, queue: queue, using: block)
        let isMainQueue = queue === OperationQueue.main
        lock.withLock {
            added.append(Registration(name: name, object: obj, isMainQueue: isMainQueue, token: token, block: block))
            if name == nil || obj == nil || !isMainQueue { invalid += 1 }
        }
        return token
    }

    override func removeObserver(_ observer: Any) {
        let key = enter(observer, nil, nil)
        defer { leave(key) }
        super.removeObserver(observer)
    }

    override func removeObserver(_ observer: Any, name aName: Notification.Name?, object anObject: Any?) {
        let key = enter(observer, aName, anObject)
        defer { leave(key) }
        super.removeObserver(observer, name: aName, object: anObject)
    }

    /// Snapshots removal hits before a nested Foundation call can release a weak object.
    private func enter(_ observer: Any, _ name: Notification.Name?, _ object: Any?) -> ObjectIdentifier {
        let key = ObjectIdentifier(Thread.current)
        lock.withLock {
            let d = depth[key, default: 0]
            depth[key] = d + 1
            guard d == 0 else { return }
            let removal = Removal(observer: observer, name: name, object: object)
            let tokens = added.filter { $0.token === removal.observer }
            if tokens.isEmpty { foreign += 1 }
            if tokens.contains(where: { $0.removalCount > 0 }) { duplicate += 1 }
            let matches = added.filter { hits(removal, $0) }
            if name != nil || object != nil { filtered += 1 }
            for registration in matches { registration.removalCount += 1 }
            removals.append(removal)
        }
        return key
    }

    private func leave(_ key: ObjectIdentifier) {
        lock.withLock {
            let d = depth[key, default: 0]
            if d > 1 { depth[key] = d - 1 } else { depth.removeValue(forKey: key) }
        }
    }

    private func hits(_ removal: Removal, _ registration: Registration) -> Bool {
        removal.observer === registration.token
            && (removal.name == nil || removal.name == registration.name)
            && (removal.objectWasNil || (removal.object != nil && removal.object === registration.object))
    }

    /// Supplies only Sendable snapshots; the caller invokes each live block after releasing the lock.
    private func liveMatches(_ name: Notification.Name, object window: NSWindow) -> [Match] {
        lock.withLock {
            added.filter {
                $0.removalCount == 0 && ($0.name == nil || $0.name == name)
                    && ($0.objectWasNil || $0.object === window)
            }.map {
                Match(block: $0.block, valid: $0.name != nil && !$0.objectWasNil && $0.object != nil && $0.isMainQueue)
            }
        }
    }

    /// Invokes the recorded production block directly; it does not post a notification.
    @MainActor func deliver(_ name: Notification.Name, object window: NSWindow) -> Int {
        var invoked = 0
        for match in liveMatches(name, object: window) {
            if !match.valid {
                Issue.record("invalid key-window registration")
                continue
            }
            match.block(Notification(name: name, object: window))
            invoked += 1
        }
        return invoked
    }

    var liveCount: Int {
        lock.withLock { added.filter { $0.removalCount == 0 }.count }
    }

    func liveFacts(window: NSWindow) -> [Facts] {
        lock.withLock {
            added.enumerated().filter { $0.element.removalCount == 0 }.map { index, registration in
                Facts(index: index, name: registration.name, objectWasNil: registration.objectWasNil,
                      isWindow: registration.object === window, isMainQueue: registration.isMainQueue)
            }
        }
    }

    func removalCount(_ index: Int) -> Int {
        lock.withLock { added[index].removalCount }
    }

    func distinctTokens(_ a: [Int], _ b: [Int]) -> Bool {
        lock.withLock {
            a.allSatisfy { first in b.allSatisfy { second in added[first].token !== added[second].token } }
        }
    }

    var counts: Counts {
        lock.withLock { Counts(added: added.count, foreign: foreign, duplicate: duplicate, filtered: filtered, invalid: invalid) }
    }
}

@MainActor
private final class BNLifecycleController: NSViewController {
    private(set) var lifecycleEvents: [String] = []

    override func viewWillAppear() { super.viewWillAppear(); lifecycleEvents.append("willAppear") }
    override func viewDidAppear() { super.viewDidAppear(); lifecycleEvents.append("didAppear") }
    override func viewWillDisappear() { super.viewWillDisappear(); lifecycleEvents.append("willDisappear") }
    override func viewDidDisappear() { super.viewDidDisappear(); lifecycleEvents.append("didDisappear") }
}

@MainActor
private func bnHost(_ rows: [NSView], display: AKLayout.DisplayInputs) -> (BNLifecycleController, BNHostingWindow) {
    let stack = NSStackView(views: rows)
    stack.orientation = .vertical
    stack.alignment = .width
    stack.spacing = 0
    let controller = BNLifecycleController()
    controller.view = stack
    let window = bnWindow(controller, size: CGSize(width: 360, height: 360), display: display)
    let backings = rows.flatMap { $0.subviews.compactMap { $0 as? AKCardView } }
    #expect(backings.count == rows.count)
    #if DEBUG
    for backing in backings {
        #expect(backing.observerScopeForTesting.suite === display.defaults && !backing.observerScopeForTesting.workspace)
    }
    #endif
    return (controller, window)
}

@MainActor
private final class BNHostingWindow: NSWindow, AKDisplayInputsHost {
    var displayInputs: AKLayout.DisplayInputs?
    var lifecycle: BNWindowDelegate?
}

@MainActor
private final class BNWindowDelegate: NSObject, NSWindowDelegate {
    private weak var controller: NSViewController?
    private(set) var didClose = false

    init(_ controller: NSViewController) { self.controller = controller }

    func windowWillClose(_ notification: Notification) {
        guard !didClose else { return }
        didClose = true
        controller?.viewWillDisappear()
        controller?.viewDidDisappear()
    }
}

@MainActor
private func bnWindow(_ controller: NSViewController, size: CGSize, display: AKLayout.DisplayInputs) -> BNHostingWindow {
    _ = NSApplication.shared
    let window = AKLayout.$displayInputs.withValue(display) {
        let window = BNHostingWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
                                     styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.displayInputs = display
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        controller.view.frame = CGRect(origin: .zero, size: size)
        controller.preferredContentSize = size
        window.contentViewController = controller
        window.orderOut(nil)
        window.appearance?.performAsCurrentDrawingAppearance { window.backgroundColor = .windowBackgroundColor }
        if let root = window.contentView, root.layer?.backgroundColor == nil {
            root.wantsLayer = true
            root.layer?.backgroundColor = window.backgroundColor.cgColor
        }
        window.setContentSize(size)
        controller.view.frame = CGRect(origin: .zero, size: size)
        controller.view.layoutSubtreeIfNeeded()
        let lifecycle = BNWindowDelegate(controller)
        window.lifecycle = lifecycle
        window.delegate = lifecycle
        controller.viewWillAppear()
        controller.viewDidAppear()
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }
    #expect(window.frameAutosaveName.isEmpty && !window.isVisible && !window.isKeyWindow && !window.isMainWindow)
    return window
}

@MainActor
private func bnTeardown(_ window: BNHostingWindow) {
    if window.lifecycle?.didClose != true {
        #expect(!window.isVisible && !window.isKeyWindow)
        window.close()
    }
    window.contentViewController = nil
}

/// Verifies that no live display fallback was used, including when the body throws.
@MainActor
private func bnFallbackProbe<T>(_ body: () throws -> T) rethrows -> T {
    #if DEBUG
    let probe = AKLayout.LiveFallbackProbe()
    return try AKLayout.$liveFallbackProbe.withValue(probe) {
        defer { #expect(probe.count == 0) }
        return try body()
    }
    #else
    return try body()
    #endif
}

/// Scopes the full display body and its teardown to a probe.
@MainActor
private func bnScopedDisplay<T>(_ display: AKLayout.DisplayInputs, _ body: () throws -> T) rethrows -> T {
    try AKLayout.$displayInputs.withValue(display) { try bnFallbackProbe(body) }
}

@MainActor
private func bnKey(_ window: NSWindow, _ row: NSView, code: UInt16,
                   text: String, flags: NSEvent.ModifierFlags = []) throws {
    try #require(window.firstResponder === row)
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        window.sendEvent(event)
    }
}

@MainActor
private func bnHit(_ root: NSView, point: NSPoint) throws -> NSView? {
    let parent = try #require(root.superview)
    return root.hitTest(root.convert(point, to: parent))
}

@Suite("BN-SH1 profile navigation row", .serialized)
@MainActor
struct AKProfileNavigationRowTests {
    @Test func keyboardDispatchesOnceAndPreservesFocus() throws {
        let display = AKLayout.DisplayInputs(defaults: BNReadOnlyDefaults())
        try bnScopedDisplay(display) {
            var actions = 0
            let row = AKProfileNavigationRow(title: "Duos", subtitle: "Rankings",
                identifier: "fst.test.duos", surface: .card, windowNotificationCenter: NotificationCenter()) { actions += 1 }
            let (_, window) = bnHost([row], display: display)
            defer { bnTeardown(window) }
            let recorder = BNKeyRecorder()
            let previous = row.nextResponder
            recorder.nextResponder = previous
            row.nextResponder = recorder
            defer { row.nextResponder = previous }
            try #require(window.makeFirstResponder(row))
            var focused = 0
            row.onFocus = { focused += 1 }
            try #require(window.makeFirstResponder(nil))
            try #require(window.makeFirstResponder(row))
            #expect(focused == 1)
            for (code, text, flags) in [
                (UInt16(36), "\r", NSEvent.ModifierFlags.function),
                (UInt16(76), "\u{3}", NSEvent.ModifierFlags.numericPad),
                (UInt16(49), " ", NSEvent.ModifierFlags.function),
            ] {
                let before = actions
                try bnKey(window, row, code: code, text: text, flags: flags)
                #expect(actions == before + 1)
                #expect(window.firstResponder === row)
            }
            #expect(recorder.keys.isEmpty)
            var keys: [UInt16] = []
            row.navigationKey = { event in keys.append(event.keyCode); return event.keyCode == 36 }
            let before = actions
            try bnKey(window, row, code: 36, text: "\r")
            #expect(actions == before && keys == [36] && recorder.keys.isEmpty)
            try bnKey(window, row, code: 49, text: " ")
            #expect(actions == before + 1 && keys == [36, 49])
            #expect(window.firstResponder === row)
        }
    }

    @Test func modifiedActivationKeysAreForwarded() throws {
        let display = AKLayout.DisplayInputs(defaults: BNReadOnlyDefaults())
        try bnScopedDisplay(display) {
            var actions = 0
            let row = AKProfileNavigationRow(title: "Duos", identifier: "fst.test.duos", surface: .card,
                windowNotificationCenter: NotificationCenter()) { actions += 1 }
            let (_, window) = bnHost([row], display: display)
            defer { bnTeardown(window) }
            let recorder = BNKeyRecorder()
            let previous = row.nextResponder
            recorder.nextResponder = previous
            row.nextResponder = recorder
            defer { row.nextResponder = previous }
            try #require(window.makeFirstResponder(row))
            for flags in [NSEvent.ModifierFlags.option, .shift, .control] {
                let before = recorder.keys.count
                try bnKey(window, row, code: 36, text: "\r", flags: flags)
                #expect(actions == 0 && recorder.keys.count == before + 1 && recorder.keys.last == 36)
                #expect(window.firstResponder === row)
            }
        }
    }

    @Test func reachableAccessibilityAndScaling() throws {
        let display = AKLayout.DisplayInputs(defaults: BNReadOnlyDefaults())
        bnScopedDisplay(display) {
            var actions = 0
            let first = AKProfileNavigationRow(title: "Duos", subtitle: "Public rankings", help: "Open rankings",
                identifier: "fst.test.duos", surface: .card, windowNotificationCenter: NotificationCenter()) { actions += 1 }
            let content = NSTextField(labelWithString: "Decorative child")
            let second = AKProfileNavigationRow(content: content, accessibilityLabel: "Trios", accessibilityValue: "Second",
                identifier: "fst.test.trios", surface: .card, scale: 1.75,
                windowNotificationCenter: NotificationCenter()) { actions += 1 }
            let (controller, window) = bnHost([first, second], display: display)
            defer { bnTeardown(window) }
            controller.view.layoutSubtreeIfNeeded()
            let nodes = akJourneyReachableAX(controller.view).filter { $0.id.hasPrefix("fst.test.") }
            #expect(nodes.map(\.id) == ["fst.test.duos", "fst.test.trios"])
            #expect(nodes.map(\.name) == ["Duos", "Trios"])
            #expect(nodes.allSatisfy { $0.role == "AXButton" && $0.enabled })
            #expect(first.accessibilityValue() as? String == "Public rankings")
            #expect(first.accessibilityHelp() == "Open rankings")
            #expect(second.accessibilityValue() as? String == "Second")
            #expect(first.accessibilityChildren()?.isEmpty == true && second.accessibilityChildren()?.isEmpty == true)
            #expect(!content.isAccessibilityElement())
            #expect(first.frame.height >= 44 && second.frame.height >= 44 * 1.75)
            #expect(second.frame.height > first.frame.height)
            first.isCurrent = true
            #expect(first.isAccessibilitySelected())
            #expect(first.accessibilityPerformPress() && actions == 1)
            first.isEnabled = false
            #expect(first.accessibilityRole() == .staticText && !first.isAccessibilityEnabled())
            #expect(!first.accessibilityPerformPress() && actions == 1 && !first.acceptsFirstResponder)
            first.isEnabled = true
            #expect(first.accessibilityRole() == .button && first.isAccessibilityEnabled())

            let negativeRoot = NSView()
            let disconnected = NSButton(title: "Disconnected", target: nil, action: nil)
            disconnected.setAccessibilityIdentifier("fst.test.disconnected")
            disconnected.setAccessibilityElement(true)
            negativeRoot.addSubview(disconnected)
            negativeRoot.setAccessibilityChildrenInNavigationOrder([])
            #expect(akJourneyAX(negativeRoot).contains { $0.id == "fst.test.disconnected" && $0.isElement })
            #expect(!akJourneyReachableAX(negativeRoot).contains { $0.id == "fst.test.disconnected" })
        }
    }

    @Test func cardHitPaths() throws {
        let display = AKLayout.DisplayInputs(defaults: BNReadOnlyDefaults())
        try bnScopedDisplay(display) {
            var actions = 0
            let row = AKProfileNavigationRow(title: "Duos", subtitle: "Rankings",
                identifier: "fst.test.duos", surface: .card, windowNotificationCenter: NotificationCenter()) { actions += 1 }
            let (controller, window) = bnHost([row], display: display)
            defer { bnTeardown(window) }
            let root = controller.view
            root.layoutSubtreeIfNeeded()
            let backing = try #require(row.subviews.compactMap { $0 as? AKCardView }.first)
            let stack = try #require(row.subviews.compactMap { $0 as? NSStackView }.first)
            let title = try #require(stack.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
            let chevron = try #require(row.subviews.compactMap { $0 as? NSImageView }.first)
            try #require(row.bounds.width > 8 && row.bounds.height > 0)
            try #require(title.bounds.width > 0 && title.bounds.height > 0)
            try #require(chevron.bounds.width > 0 && chevron.bounds.height > 0)
            let background = row.convert(NSPoint(x: 4, y: row.bounds.midY), to: root)
            let text = title.convert(NSPoint(x: title.bounds.midX, y: title.bounds.midY), to: root)
            let arrow = chevron.convert(NSPoint(x: chevron.bounds.midX, y: chevron.bounds.midY), to: root)
            #expect(backing.hitTest(row.convert(background, from: root)) == nil)
            for point in [background, text, arrow] {
                try #require(root.bounds.contains(point))
                try #require(row.bounds.contains(row.convert(point, from: root)))
                #expect(try bnHit(root, point: point) === row)
            }
            #expect(try bnHit(root, point: NSPoint(x: root.bounds.maxX + 10, y: root.bounds.midY)) == nil)
            row.isEnabled = false
            for point in [background, text, arrow] {
                let hit = try bnHit(root, point: point)
                var ancestor = hit
                while let view = ancestor, view !== row { ancestor = view.superview }
                #expect(ancestor == nil)
            }
            #expect(actions == 0)
        }
    }

    @Test func nativeControlActionDelivery() throws {
        let display = AKLayout.DisplayInputs(defaults: BNReadOnlyDefaults())
        bnScopedDisplay(display) {
            var actions = 0
            let row = AKProfileNavigationRow(title: "Duos",
                identifier: "fst.test.duos", surface: .card, windowNotificationCenter: NotificationCenter()) { actions += 1 }
            let (_, window) = bnHost([row], display: display)
            defer { bnTeardown(window) }
            row.performClick(nil)
            #expect(actions == 1)
        }
    }

    @Test func injectedNativeControlKeepsItsOwnHitAndAction() throws {
        let display = AKLayout.DisplayInputs(defaults: BNReadOnlyDefaults())
        try bnScopedDisplay(display) {
            var rowActions = 0
            let control = NSButton(title: "Native", target: nil, action: nil)
            let target = BNActionTarget()
            control.target = target
            control.action = #selector(BNActionTarget.activate(_:))
            let row = AKProfileNavigationRow(content: control, accessibilityLabel: "Duos",
                identifier: "fst.test.duos", surface: .card, windowNotificationCenter: NotificationCenter()) { rowActions += 1 }
            let (controller, window) = bnHost([row], display: display)
            defer { bnTeardown(window) }
            controller.view.layoutSubtreeIfNeeded()
            try #require(control.bounds.width > 0 && control.bounds.height > 0)
            let point = control.convert(NSPoint(x: control.bounds.midX, y: control.bounds.midY), to: controller.view)
            try #require(controller.view.bounds.contains(point))
            try #require(row.bounds.contains(row.convert(point, from: controller.view)))
            let hit = try bnHit(controller.view, point: point)
            #expect(hit === control)
            #expect(target.actions == 0 && rowActions == 0)
            control.performClick(nil)
            #expect(target.actions == 1 && rowActions == 0)
        }
    }

    @Test func backingReceivesFourSurfaceModes() throws {
        let display = AKLayout.DisplayInputs(defaults: BNReadOnlyDefaults())
        try bnScopedDisplay(display) {
            let row = AKProfileNavigationRow(title: "Duos", identifier: "fst.test.duos", surface: .card,
                windowNotificationCenter: NotificationCenter()) {}
            let (controller, window) = bnHost([row], display: display)
            defer { bnTeardown(window) }
            #expect(window.contentViewController === controller)
            let backing = try #require(row.subviews.compactMap { $0 as? AKCardView }.first)
            let modes: [(AKLayout.Surface, Bool)] = [
                ((false, false, false, false), false), ((false, true, false, false), false),
                ((true, false, false, false), true), ((false, false, true, false), true),
                ((false, false, false, true), true),
            ]
            for (mode, opaque) in modes {
                row.surfaceSettings = { mode }
                let actual = backing.surfaceSettings()
                #expect(actual.systemTransparency == mode.systemTransparency)
                #expect(actual.systemContrast == mode.systemContrast)
                #expect(actual.lessTransparency == mode.lessTransparency)
                #expect(actual.moreContrast == mode.moreContrast)
                #expect(backing.usesOpaqueFill == opaque)
                #expect(row.subviews.contains { $0 === backing })
            }
            let grouped = AKProfileNavigationRow(title: "Grouped", identifier: "fst.test.grouped", surface: .grouped,
                windowNotificationCenter: NotificationCenter()) {}
            #expect(!grouped.subviews.contains { $0 is AKCardView })
        }
    }

    @Test func detachRehostAndReleaseObservers() throws {
        try bnFallbackProbe {
            let a = AKLayout.DisplayInputs(defaults: BNReadOnlyDefaults())
            let b = AKLayout.DisplayInputs(defaults: BNReadOnlyDefaults())
            b.reduceTransparency = true
            #expect(a.defaults !== b.defaults)
            weak var weakRow: AKProfileNavigationRow?
            weak var weakBacking: AKCardView?
            weak var weakObservation: BNObservation?
            weak var weakController: BNLifecycleController?
            let center = BNRecordingCenter()
            try autoreleasepool {
                try AKLayout.$displayInputs.withValue(a) {
                    let observation = BNObservation()
                    let row = AKProfileNavigationRow(title: "Duos", identifier: "fst.test.duos", surface: .card,
                        windowNotificationCenter: center) {}
                    let backing = try #require(row.subviews.compactMap { $0 as? AKCardView }.first)
                    weakRow = row
                    weakBacking = backing
                    weakObservation = observation
                    row.isCurrent = true
                    row.isEmphasized = { observation.calls += 1; return false }
                    let (firstController, firstWindow) = bnHost([row], display: a)
                    let (secondController, secondWindow) = bnHost([], display: b)
                    defer { bnTeardown(firstWindow); bnTeardown(secondWindow) }
                    #expect(firstWindow !== secondWindow)
                    #expect(row.window === firstWindow && backing.window === firstWindow)
                    #expect(firstWindow.displayInputs === a && secondWindow.displayInputs === b)
                    #expect(firstController.lifecycleEvents == ["willAppear", "didAppear"])
                    #expect(secondController.lifecycleEvents == ["willAppear", "didAppear"])
                    #expect(AKLayout.displayInputs(for: backing, captured: nil) === a)
                    #expect(!backing.surfaceSettings().systemTransparency && !backing.usesOpaqueFill)
                    #if DEBUG
                    #expect(backing.observerScopeForTesting.suite === a.defaults && !backing.observerScopeForTesting.workspace)
                    #endif
                    let firstLive = center.liveFacts(window: firstWindow)
                    #expect(firstLive.count == 2 && center.liveCount == 2)
                    #expect(Set(firstLive.compactMap(\.name)) == [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification])
                    #expect(firstLive.allSatisfy { $0.isWindow && !$0.objectWasNil && $0.isMainQueue })
                    let start = observation.calls
                    #expect(center.deliver(NSWindow.didBecomeKeyNotification, object: firstWindow) == 1)
                    #expect(observation.calls > start)
                    let afterP1 = observation.calls
                    #expect(center.deliver(NSWindow.didBecomeKeyNotification, object: secondWindow) == 0)
                    #expect(center.deliver(NSWindow.willCloseNotification, object: firstWindow) == 0)
                    #expect(observation.calls == afterP1)
                    let firstStack = try #require(firstController.view as? NSStackView)
                    firstStack.removeArrangedSubview(row)
                    row.removeFromSuperview()
                    #expect(row.window == nil && backing.window == nil)
                    #expect(center.liveCount == 0)
                    #expect(firstLive.allSatisfy { center.removalCount($0.index) == 1 })
                    let detached = observation.calls
                    #expect(center.deliver(NSWindow.didBecomeKeyNotification, object: firstWindow) == 0)
                    #expect(observation.calls == detached && row.window == nil)
                    #if DEBUG
                    #expect(backing.observerScopeForTesting.suite == nil && !backing.observerScopeForTesting.workspace)
                    #endif
                    let stack = try #require(secondController.view as? NSStackView)
                    stack.addArrangedSubview(row)
                    secondController.view.layoutSubtreeIfNeeded()
                    #expect(row.window === secondWindow && backing.window === secondWindow)
                    #expect(AKLayout.displayInputs(for: backing, captured: a) === b)
                    #expect(backing.surfaceSettings().systemTransparency && backing.usesOpaqueFill)
                    #if DEBUG
                    #expect(backing.observerScopeForTesting.suite === b.defaults && !backing.observerScopeForTesting.workspace)
                    #endif
                    let rehostLive = center.liveFacts(window: secondWindow)
                    #expect(rehostLive.count == 2 && center.liveCount == 2)
                    #expect(Set(rehostLive.compactMap(\.name)) == [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification])
                    #expect(rehostLive.allSatisfy { $0.isWindow && !$0.objectWasNil && $0.isMainQueue })
                    #expect(center.distinctTokens(firstLive.map(\.index), rehostLive.map(\.index)))
                    let rehosted = observation.calls
                    #expect(center.deliver(NSWindow.didBecomeKeyNotification, object: firstWindow) == 0)
                    #expect(observation.calls == rehosted)
                    #expect(center.deliver(NSWindow.didBecomeKeyNotification, object: secondWindow) == 1)
                    #expect(observation.calls > rehosted)
                    let afterP4 = observation.calls
                    #expect(center.deliver(NSWindow.didResignKeyNotification, object: secondWindow) == 1)
                    #expect(observation.calls > afterP4)
                    stack.removeArrangedSubview(row)
                    row.removeFromSuperview()
                    #expect(row.window == nil && backing.window == nil)
                    #expect(center.liveCount == 0)
                    #expect(rehostLive.allSatisfy { center.removalCount($0.index) == 1 })
                    #if DEBUG
                    #expect(backing.observerScopeForTesting.suite == nil && !backing.observerScopeForTesting.workspace)
                    #endif
                    let final = observation.calls
                    #expect(center.deliver(NSWindow.didBecomeKeyNotification, object: secondWindow) == 0)
                    #expect(observation.calls == final && row.window == nil)
                    #expect(firstController.view.window === firstWindow)
                    #expect(secondController.view.window === secondWindow)
                    #expect(!firstWindow.isVisible && !secondWindow.isVisible && !firstWindow.isKeyWindow && !secondWindow.isKeyWindow)
                    firstWindow.close()
                    secondWindow.close()
                    #expect(firstController.lifecycleEvents == ["willAppear", "didAppear", "willDisappear", "didDisappear"])
                    #expect(secondController.lifecycleEvents == ["willAppear", "didAppear", "willDisappear", "didDisappear"])
                    bnTeardown(firstWindow)
                    bnTeardown(secondWindow)
                    #expect(firstController.lifecycleEvents == ["willAppear", "didAppear", "willDisappear", "didDisappear"])
                    #expect(secondController.lifecycleEvents == ["willAppear", "didAppear", "willDisappear", "didDisappear"])
                }
            }
            #expect(weakRow == nil && weakBacking == nil && weakObservation == nil)
            let ledger = center.counts
            #expect(ledger.added >= 4 && center.liveCount == 0)
            #expect((0..<ledger.added).allSatisfy { center.removalCount($0) == 1 })
            #expect(ledger.foreign == 0 && ledger.duplicate == 0 && ledger.filtered == 0 && ledger.invalid == 0)
            let lifecycleWindow = autoreleasepool {
                let controller = BNLifecycleController()
                controller.view = NSView()
                weakController = controller
                let window = bnWindow(controller, size: CGSize(width: 360, height: 360), display: a)
                #expect(window.lifecycle === window.delegate)
                #expect(controller.lifecycleEvents == ["willAppear", "didAppear"])
                #expect(!window.isVisible)
                window.close()
                #expect(window.lifecycle?.didClose == true)
                #expect(controller.lifecycleEvents == ["willAppear", "didAppear", "willDisappear", "didDisappear"])
                #expect(!window.isVisible)
                window.close()
                window.lifecycle?.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
                #expect(controller.lifecycleEvents == ["willAppear", "didAppear", "willDisappear", "didDisappear"])
                window.contentViewController = nil
                return window
            }
            #expect(weakController == nil)
            #expect(lifecycleWindow.lifecycle?.didClose == true)
            bnTeardown(lifecycleWindow)
        }
    }
}
#endif
