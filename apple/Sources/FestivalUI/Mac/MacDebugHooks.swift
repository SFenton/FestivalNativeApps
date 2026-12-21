#if os(macOS)
import AppKit
import Foundation

// MARK: - Debug window hooks

/// Debug-only hooks that let `tools/mac_app.py` size and quit the app without Apple
/// Events or Accessibility permission (the Mac app cannot be driven by XCUITest here).
///
/// - `FST_DEBUG_WINDOW_SIZE=<w>x<h>` sets the main window's content size at launch.
/// - Distributed notification `…mac.debug.resize` (`width`, `height`) resizes it later.
/// - Distributed notification `…mac.debug.quit` calls `NSApp.terminate`, so AppKit quits
///   normally and never records an unexpected exit.
///
/// Release builds compile this to a no-op.
public enum MacDebugHooks {
    /// Notification posted by `tools/mac_window.swift quit`.
    static let quitName = Notification.Name("com.sfenton.festivalscoretracker.mac.debug.quit")
    /// Notification posted by `tools/mac_window.swift command`.
    static let commandName = Notification.Name("com.sfenton.festivalscoretracker.mac.debug.command")
    /// In-process notification carrying a parsed ``MacDebugCommand`` to the window.
    static let localCommandName = Notification.Name("FSTMacDebugCommand")
    /// In-process notification asking the shown Song Detail to open its Paths sheet.
    static let openPathsName = Notification.Name("FSTMacDebugOpenPaths")
    /// Where the `menus` command writes the menu bar.
    static let menuDumpPath = "/tmp/fst-mac-menus.txt"

    /// Text outline of a menu: one line per item with its shortcut and state.
    ///
    /// - Parameters:
    ///   - menu: The menu to describe.
    ///   - depth: Indent level.
    /// - Returns: Lines such as `  Copy ⌘C` or `  Paste (disabled)`.
    @MainActor static func describe(_ menu: NSMenu, depth: Int = 0) -> [String] {
        menu.update()
        return menu.items.flatMap { item -> [String] in
            if item.isSeparatorItem { return [String(repeating: "  ", count: depth) + "—"] }
            var line = String(repeating: "  ", count: depth) + item.title
            if !item.keyEquivalent.isEmpty {
                let flags = item.keyEquivalentModifierMask
                var keys = ""
                if flags.contains(.control) { keys += "⌃" }
                if flags.contains(.option) { keys += "⌥" }
                if flags.contains(.shift) || item.keyEquivalent != item.keyEquivalent.lowercased() { keys += "⇧" }
                if flags.contains(.command) { keys += "⌘" }
                line += " \(keys)\(item.keyEquivalent.uppercased())"
            }
            if !item.isEnabled { line += " (disabled)" }
            if item.isHidden { line += " (hidden)" }
            let children = depth < 1 ? (item.submenu.map { describe($0, depth: depth + 1) } ?? []) : []
            return [line] + children
        }
    }

    /// Characters and virtual key code of a named key (`key:` Debug command).
    ///
    /// - Parameter name: `up`, `down`, `left`, `right`, `home`, `end`, `return`,
    ///   `escape` or a single character.
    /// - Returns: The key's characters and key code, or nil when unknown.
    static func keyEvent(named name: String) -> (characters: String, keyCode: UInt16)? {
        func function(_ scalar: Int) -> String { String(UnicodeScalar(UInt16(scalar)).map(Character.init) ?? " ") }
        switch name {
        case "up": return (function(NSUpArrowFunctionKey), 126)
        case "down": return (function(NSDownArrowFunctionKey), 125)
        case "left": return (function(NSLeftArrowFunctionKey), 123)
        case "right": return (function(NSRightArrowFunctionKey), 124)
        case "home": return (function(NSHomeFunctionKey), 115)
        case "end": return (function(NSEndFunctionKey), 119)
        case "return": return ("\r", 36)
        case "escape": return ("\u{1b}", 53)
        default:
            let letters: [Character: UInt16] = ["j": 38, "c": 8, "k": 40, "r": 15]
            guard name.count == 1, let code = letters[Character(name)] else { return nil }
            return (name, code)
        }
    }

    /// Modifier flags from `cmd+opt+shift+ctrl` text.
    ///
    /// - Parameter raw: `+`-separated modifier names.
    /// - Returns: The flags (unknown names are ignored).
    static func modifierFlags(_ raw: String) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        for name in raw.split(separator: "+") {
            switch name {
            case "cmd": flags.insert(.command)
            case "opt": flags.insert(.option)
            case "shift": flags.insert(.shift)
            case "ctrl": flags.insert(.control)
            default: break
            }
        }
        return flags
    }

    /// Deliver a key press to the main window: a menu key equivalent first (as AppKit
    /// does), else `keyDown`/`keyUp` through `NSWindow.sendEvent`.
    ///
    /// - Parameters:
    ///   - name: Key name (``keyEvent(named:)``).
    ///   - modifiers: `+`-separated modifier names.
    @MainActor static func sendKey(_ name: String, modifiers: String) {
        guard let window = mainWindow, let key = keyEvent(named: name) else { return }
        var flags = modifierFlags(modifiers)
        if key.keyCode >= 115 && key.keyCode <= 126 { flags.insert([.function, .numericPad]) }
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: key.characters, charactersIgnoringModifiers: key.characters,
                isARepeat: false, keyCode: key.keyCode
            )
        }
        guard let down = event(.keyDown), let up = event(.keyUp) else { return }
        if !flags.isDisjoint(with: [.command, .control]), NSApp.mainMenu?.performKeyEquivalent(with: down) == true {
            return
        }
        window.sendEvent(down)
        window.sendEvent(up)
    }

    /// The opaque window `minimize` put over the main window.
    @MainActor private static var cover: NSWindow?

    /// Fully cover the main window with an opaque window of the app's own, or remove it
    /// (Debug `minimize` / `restore`), which changes the main window's occlusion state
    /// as minimizing does. AppKit ignores `miniaturize(_:)` from an inactive app (these
    /// tools never activate it), an ordered-out last window quits a SwiftUI `Window`
    /// app, and AppKit keeps a moved window partly on screen.
    ///
    /// - Parameter minimized: True to cover the window.
    @MainActor static func setMainWindowMinimized(_ minimized: Bool) {
        cover?.orderOut(nil)
        cover = nil
        guard minimized, let window = mainWindow else { return }
        let panel = NSWindow(
            contentRect: window.frame.insetBy(dx: -20, dy: -20), styleMask: .borderless,
            backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = true
        panel.backgroundColor = .black
        panel.order(.above, relativeTo: window.windowNumber)
        cover = panel
    }

    /// Notification posted by `tools/mac_window.swift resize`.
    static let resizeName = Notification.Name("com.sfenton.festivalscoretracker.mac.debug.resize")

    #if DEBUG
    @MainActor private final class Receiver: NSObject {
        @objc func receive(_ note: Notification) {
            switch note.name {
            case quitName:
                DispatchQueue.main.async { NSApplication.shared.terminate(nil) }
            case commandName:
                guard let raw = note.userInfo?["command"] as? String else { return }
                // Leave distributed delivery before an action changes defaults or
                // enters an AppKit tracking loop (menus, popovers and sheets).
                DispatchQueue.main.async {
                    guard let command = MacDebugCommand(raw) else { return }
                    NotificationCenter.default.post(name: localCommandName, object: command)
                }
            case resizeName:
                guard let width = (note.userInfo?["width"] as? NSNumber)?.doubleValue,
                      let height = (note.userInfo?["height"] as? NSNumber)?.doubleValue,
                      width.isFinite, height.isFinite, width > 0, height > 0 else { return }
                DispatchQueue.main.async { resizeMainWindow(to: CGSize(width: width, height: height)) }
            default: break
            }
        }
    }

    @MainActor private static let receiver = Receiver()
    #endif

    /// Install the observers and apply any launch window size. Call once at launch.
    @MainActor public static func install() {
        #if DEBUG
        let center = DistributedNotificationCenter.default()
        for name in [quitName, commandName, resizeName] {
            center.addObserver(receiver, selector: #selector(Receiver.receive(_:)), name: name,
                               object: nil, suspensionBehavior: .deliverImmediately)
        }
        if let size = ProcessInfo.processInfo.environment["FST_DEBUG_WINDOW_SIZE"]
            .flatMap(parseSize) {
            // The main window is created after the launch delegate runs.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { applyWhenWindowAppears(size, attemptsLeft: 100) }
            }
        }
        #endif
    }

    /// Parse `WIDTHxHEIGHT` points.
    ///
    /// - Parameter raw: Text such as `1280x800`.
    /// - Returns: The size, or nil when malformed or not positive.
    static func parseSize(_ raw: String) -> CGSize? {
        let parts = raw.lowercased().split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]),
              width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    /// Frame for a new content size that keeps the window's top-left corner fixed.
    ///
    /// - Parameters:
    ///   - frame: Current window frame (AppKit coordinates, origin bottom-left).
    ///   - newFrameSize: Window frame size for the requested content size.
    /// - Returns: The new frame.
    static func topAnchoredFrame(_ frame: CGRect, newFrameSize: CGSize) -> CGRect {
        CGRect(
            x: frame.minX, y: frame.maxY - newFrameSize.height,
            width: newFrameSize.width, height: newFrameSize.height
        )
    }

    #if DEBUG
    @MainActor private static func applyWhenWindowAppears(_ size: CGSize, attemptsLeft: Int) {
        if mainWindow != nil {
            resizeMainWindow(to: size)
            return
        }
        guard attemptsLeft > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            MainActor.assumeIsolated { applyWhenWindowAppears(size, attemptsLeft: attemptsLeft - 1) }
        }
    }
    #endif

    /// The app's main content window (largest visible titled window).
    @MainActor private static var mainWindow: NSWindow? {
        NSApplication.shared.windows
            .filter { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    @MainActor private static func resizeMainWindow(to size: CGSize) {
        guard let window = mainWindow else { return }
        let target = window.frameRect(forContentRect: CGRect(origin: .zero, size: size)).size
        window.setFrame(topAnchoredFrame(window.frame, newFrameSize: target), display: true)
    }
}

// MARK: - Debug commands

/// A shell command sent by `tools/mac_app.py command` (Debug only), so one launch can
/// visit pages and sheets for evidence without Accessibility permission.
enum MacDebugCommand: Equatable {
    /// `select:<n>` (⌘n) or `select:<destination>`.
    case select(MacDestination?, number: Int?)
    /// `route:<FST_DEBUG_ROUTE syntax>`: push (or select) a route.
    case route(String)
    case back, refresh, search, profile, notifications, whatsNew, sort, filter, dismiss, settings
    /// `settings:<pane>`: open the Settings window on a pane.
    case settingsPane(SettingsPane)
    /// `song:<leaderboard|history|paths>`: open the selected song's Lead leaderboard,
    /// score history or Paths sheet.
    case song(String)
    /// `menus`: write the menu bar (titles, shortcuts, enabled state) to
    /// ``MacDebugHooks/menuDumpPath`` for evidence without Accessibility permission.
    case menus
    /// `key:<name>[:cmd|opt|…]`: deliver a key press to the main window through
    /// `NSWindow.sendEvent` (the real responder chain; no event tap or permission),
    /// e.g. `key:down`, `key:return`, `key:j:cmd`, `key:down:opt+cmd`.
    case key(String, modifiers: String)
    /// `minimize` / `restore`: cover the main window with an opaque window and uncover
    /// it (occlusion tests; a real minimize needs an active app).
    case minimize, restore

    /// Parse command text.
    ///
    /// - Parameter raw: e.g. `select:2`, `select:shop`, `route:player:abc`, `back`.
    init?(_ raw: String) {
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        switch (parts.first, parts.count) {
        case ("select", 2):
            if let number = Int(parts[1]) {
                self = .select(nil, number: number)
            } else if let destination = MacDestination(rawValue: parts[1]) {
                self = .select(destination, number: nil)
            } else {
                return nil
            }
        case ("route", 2): self = .route(parts[1])
        case ("back", 1): self = .back
        case ("refresh", 1): self = .refresh
        case ("search", 1): self = .search
        case ("profile", 1): self = .profile
        case ("notifications", 1): self = .notifications
        case ("whatsnew", 1): self = .whatsNew
        case ("sort", 1): self = .sort
        case ("filter", 1): self = .filter
        case ("dismiss", 1): self = .dismiss
        case ("settings", 1): self = .settings
        case ("menus", 1): self = .menus
        case ("minimize", 1): self = .minimize
        case ("restore", 1): self = .restore
        case ("key", 2):
            let fields = parts[1].split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard MacDebugHooks.keyEvent(named: fields[0]) != nil else { return nil }
            self = .key(fields[0], modifiers: fields.count > 1 ? fields[1] : "")
        case ("song", 2):
            guard ["leaderboard", "history", "paths"].contains(parts[1]) else { return nil }
            self = .song(parts[1])
        case ("settings", 2):
            guard let pane = SettingsPane(rawValue: parts[1]) else { return nil }
            self = .settingsPane(pane)
        default: return nil
        }
    }
}
#endif
