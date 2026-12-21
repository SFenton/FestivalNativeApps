import CoreGraphics
import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

struct WindowGeometry: Sendable, Equatable {
    var size: CGSize = .zero
    var safeAreaInsets = FestivalEdgeInsets()
    var occlusions: [CGRect] = []
    var divisions: [CGRect] = []
    /// Every division, active or not: the hinge even while the inner display is flat.
    var hinges: [CGRect] = []

    init() {}
}

// MARK: - Debug pose override

/// Launch-time hinge override for captures while Device Hub's pose controls cannot be
/// scripted (no Accessibility grant): `FST_DEBUG_DUO_POSE=half-portrait` or
/// `unfolded-portrait` (Debug builds only; `.agents/platforms/apple/duo.md`).
///
/// It replaces only the hinge and the fold, keeping the real window, size class,
/// safe area and vertical bar. On the folded outer display (466×678) it therefore
/// previews the dual-source regions at outer-display size inside the outer display's
/// chrome; it is layout evidence, not a capture of the inner display.
enum DebugDuoPose: String, Sendable {
    /// Partially open, portrait: a horizontal division across the window's middle.
    case halfPortrait = "half-portrait"
    /// Fully open, portrait: no division.
    case unfoldedPortrait = "unfolded-portrait"

    /// Height of the synthesized fold (points), close to the inner display's crease margin.
    static let foldHeight: CGFloat = 24

    /// The override named by the launch environment, if any.
    static let launch: DebugDuoPose? = parse(ProcessInfo.processInfo.environment["FST_DEBUG_DUO_POSE"])

    /// Parse an override value.
    ///
    /// - Parameter raw: `FST_DEBUG_DUO_POSE` value.
    /// - Returns: The override, or nil when absent or unknown.
    static func parse(_ raw: String?) -> DebugDuoPose? {
        raw.flatMap(DebugDuoPose.init(rawValue:))
    }

    /// Replace the hinge and fold in observed signals.
    ///
    /// - Parameter signals: Signals observed from the real window.
    /// - Returns: Signals with the overridden hinge (and synthesized fold).
    func apply(to signals: LayoutSignals) -> LayoutSignals {
        var result = signals
        guard signals.size.width > 0, signals.size.height > 0 else { return result }
        switch self {
        case .halfPortrait:
            result.hinge = .partiallyOpen
            result.divisions = [CGRect(
                x: 0, y: (signals.size.height - Self.foldHeight) / 2,
                width: signals.size.width, height: Self.foldHeight
            )]
        case .unfoldedPortrait:
            result.hinge = .fullyOpen
            result.divisions = []
        }
        return result
    }
}

// MARK: - Debug simulated Duo window

/// A whole simulated iPhone Duo window (size, size classes, hinge and vertical bar) for
/// journeys that must fold and unfold while the app keeps running: neither `simctl` nor
/// XCTest can change the Duo pose, and Device Hub needs UI scripting
/// (`.agents/design/apple/duo.md`, B8). Debug builds only.
///
/// Unlike ``DebugDuoPose`` it replaces the window's geometry too, so the layout model
/// sees the inner display while the real window keeps its size. It is shell evidence
/// (tabs, selection, stacks, UIKit's tab-bar rebuild under real size-class changes), not
/// a capture of the inner display.
enum DebugDuoWindow: String, Sendable, CaseIterable {
    /// Outer display, portrait: compact width, vertical bar on the trailing edge.
    case folded
    /// Inner display, landscape: regular width, the vertical bar stays trailing.
    case unfoldedLandscape = "unfolded-landscape"
    /// Inner display, portrait: regular width, the system horizontal tab bar.
    case unfoldedPortrait = "unfolded-portrait"
    /// Inner display in book pose (partially open, landscape): regular width, the
    /// vertical bar trailing and a vertical fold through the real window's middle (#368).
    case book

    /// Darwin notification name prefix a UI test posts to switch the window.
    static let notificationPrefix = "com.festival.debug.duo-window."

    /// Darwin notification that selects this window.
    var notificationName: String { Self.notificationPrefix + rawValue }

    /// Window size in points (iPhone Duo outer 466×678, inner 951×669).
    var size: CGSize {
        switch self {
        case .folded: CGSize(width: 466, height: 678)
        case .unfoldedLandscape, .book: CGSize(width: 951, height: 669)
        case .unfoldedPortrait: CGSize(width: 669, height: 951)
        }
    }

    /// Horizontal size class: compact outer display, regular inner display.
    var widthClass: WidthClass { self == .folded ? .compact : .regular }

    /// Parse a launch value or a notification name.
    ///
    /// - Parameter raw: `FST_DEBUG_DUO_WINDOW` value, or a full notification name.
    /// - Returns: The window, or nil when absent or unknown.
    static func parse(_ raw: String?) -> DebugDuoWindow? {
        guard let raw else { return nil }
        let value = raw.hasPrefix(notificationPrefix) ? String(raw.dropFirst(notificationPrefix.count)) : raw
        return DebugDuoWindow(rawValue: value)
    }

    /// Replace the window geometry, size classes, hinge and vertical bar in observed signals.
    ///
    /// Book pose places its fold (``DebugDuoPose/foldHeight`` wide) down the middle of the
    /// *real* window's free span (inside its safe area, so beside the vertical bar), so
    /// hinge-aligned layouts (``HingePanes``, hinge columns) split inside the panel the
    /// test can see, with room on both sides, rather than at the simulated inner display's
    /// middle. The readout reports where it lies (`fold=<x>`).
    ///
    /// - Parameter signals: Signals observed from the real window (safe area and shell kept).
    /// - Returns: Signals describing this simulated window.
    func apply(to signals: LayoutSignals) -> LayoutSignals {
        var result = signals
        result.size = size
        result.widthClass = widthClass
        result.heightClass = .regular
        result.verticalBarEdge = self == .unfoldedPortrait ? nil : .trailing
        result.occlusions = []
        result.divisions = []
        result.hinges = []
        switch self {
        case .folded:
            result.hinge = .closed
        case .unfoldedLandscape, .unfoldedPortrait:
            result.hinge = .fullyOpen
        case .book:
            result.hinge = .partiallyOpen
            let measured = signals.size.width > 0 && signals.size.height > 0
            let real = measured ? signals.size : size
            let insets = measured ? signals.safeAreaInsets : FestivalEdgeInsets()
            let middle = (max(0, insets.leading) + real.width - max(0, insets.trailing)) / 2
            let fold = CGRect(
                x: middle - DebugDuoPose.foldHeight / 2, y: 0,
                width: DebugDuoPose.foldHeight, height: real.height
            )
            result.divisions = [fold]
            result.hinges = [fold]
        }
        return result
    }
}

#if DEBUG && os(iOS)
/// Switches the simulated ``DebugDuoWindow`` while the app runs, from Darwin
/// notifications a UI test posts (`DuoShellJourneyTests`).
///
/// Enabled by `FST_DEBUG_DUO_WINDOW_REMOTE=1`; `FST_DEBUG_DUO_WINDOW=<window>` picks the
/// first one. Each switch also overrides the root view controllers' size classes, so
/// the native `UITabBarController` goes through the same trait
/// change a real fold or unfold pushes (the 2026-10-04 tab-rebuild crash path).
@MainActor @Observable
final class DebugDuoWindowRemote {
    /// The process-wide switch.
    static let shared = DebugDuoWindowRemote()

    /// Whether the launch environment enabled the switch.
    static let isEnabled = ProcessInfo.processInfo.environment["FST_DEBUG_DUO_WINDOW_REMOTE"] == "1"

    /// The simulated window, or nil to use the real one.
    private(set) var window: DebugDuoWindow?
    @ObservationIgnored private var started = false

    private init() {
        window = Self.isEnabled ? DebugDuoWindow.parse(ProcessInfo.processInfo.environment["FST_DEBUG_DUO_WINDOW"]) : nil
    }

    /// Observe the switch notifications and apply the launch window's traits (once).
    func start() {
        guard Self.isEnabled, !started else { return }
        started = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        for window in DebugDuoWindow.allCases {
            CFNotificationCenterAddObserver(center, nil, { _, _, name, _, _ in
                guard let window = DebugDuoWindow.parse(name?.rawValue as String?) else { return }
                Task { @MainActor in DebugDuoWindowRemote.shared.select(window) }
            }, window.notificationName as CFString, nil, .deliverImmediately)
        }
        if let window { applyTraits(window) }
    }

    /// Switch to a simulated window.
    ///
    /// - Parameter window: The window to simulate.
    func select(_ window: DebugDuoWindow) {
        self.window = window
        applyTraits(window)
    }

    /// Override every root view controller's size classes to the window's.
    private func applyTraits(_ window: DebugDuoWindow) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for root in scenes.flatMap(\.windows).compactMap(\.rootViewController) {
            root.traitOverrides.horizontalSizeClass = window.widthClass == .regular ? .regular : .compact
            root.traitOverrides.verticalSizeClass = .regular
        }
    }

}
#endif
