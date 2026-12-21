import Foundation
import Network
import Observation
import os
import CoreGraphics
import FestivalCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Share one system Low Data Mode signal between visible page backgrounds.
@MainActor
@Observable
final class ArtworkNetworkStatus {
    static let shared = ArtworkNetworkStatus()

    @ObservationIgnored
    private let monitor = NWPathMonitor()
    @ObservationIgnored
    private let queue = DispatchQueue(label: "com.sfenton.festivalscoretracker.artwork-network")
    @ObservationIgnored
    private let latestPathSequence = OSAllocatedUnfairLock<UInt64>(initialState: 0)
    private(set) var pathKnown = false
    private(set) var pathSatisfied = false
    private(set) var isConstrained = false
    private(set) var isExpensive = false

    /// Observe the current network path without persisting or requesting data.
    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            #if DEBUG
            let resolved = Self.debugPathOverride(
                ProcessInfo.processInfo.environment["FST_DEBUG_NETWORK_PATH"]
            )
            #else
            let resolved: (
                satisfied: Bool, constrained: Bool, expensive: Bool
            )? = nil
            #endif
            let constrained = resolved?.constrained ?? path.isConstrained
            let satisfied = resolved?.satisfied ?? (path.status == .satisfied)
            let expensive = resolved?.expensive ?? path.isExpensive
            let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            let sequence = self.latestPathSequence.withLock { state -> UInt64 in
                state &+= 1
                return state
            }
            if resolved == nil {
                ArtworkNetworkGate.shared.updatePath(
                    known: true, satisfied: satisfied,
                    constrained: constrained, expensive: expensive,
                    lowPower: lowPower, notify: false
                )
            }
            Task { @MainActor [weak self] in
                guard let self,
                      self.latestPathSequence.withLock({ $0 }) == sequence else { return }
                let mirrorChanged = self.pathKnown != true
                    || self.pathSatisfied != satisfied
                    || self.isConstrained != constrained
                    || self.isExpensive != expensive
                self.isConstrained = constrained
                self.isExpensive = expensive
                self.pathSatisfied = satisfied
                self.pathKnown = true
                self.refreshGate(notify: false)
                if mirrorChanged {
                    ArtworkNetworkGate.shared.postGenerationChange()
                }
            }
        }
        monitor.start(queue: queue)
        let center = NotificationCenter.default
        var names: [Notification.Name] = [
            UserDefaults.didChangeNotification,
            .NSProcessInfoPowerStateDidChange,
        ]
        #if os(iOS)
        names += [
            UIApplication.didBecomeActiveNotification,
            UIApplication.willResignActiveNotification,
            UIApplication.didEnterBackgroundNotification,
        ]
        #else
        names += [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didResignActiveNotification,
        ]
        #endif
        for name in names {
            center.addObserver(
                forName: name,
                object: name == UserDefaults.didChangeNotification ? UserDefaults.standard : nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshGate() }
            }
        }
        refreshGate(notify: false)
    }

    deinit {
        monitor.cancel()
    }

    /// A known but unsatisfied network path must never start decorative HTTP work.
    ///
    /// - Parameters:
    ///   - known: Whether Network.framework delivered an initial path.
    ///   - satisfied: Whether that path can send a request.
    /// - Returns: True only for a known usable path.
    nonisolated static func canFetch(known: Bool, satisfied: Bool) -> Bool {
        known && satisfied
    }

    /// Parse deterministic launch-time network paths without touching main actor state.
    nonisolated static func debugPathOverride(
        _ raw: String?
    ) -> (satisfied: Bool, constrained: Bool, expensive: Bool)? {
        switch raw {
        case "wifi":
            (true, false, false)
        case "wifi-constrained":
            (true, true, false)
        case "cellular":
            (true, false, true)
        case "cellular-constrained":
            (true, true, true)
        case "offline":
            (false, false, false)
        default:
            nil
        }
    }

    private func refreshGate(notify: Bool = true) {
        #if os(iOS)
        let active = UIApplication.shared.connectedScenes.contains {
            $0.activationState == .foregroundActive
        }
        #else
        let active = NSApp?.isActive == true
        #endif
        #if DEBUG
        if let override = Self.debugPathOverride(
            ProcessInfo.processInfo.environment["FST_DEBUG_NETWORK_PATH"]
        ) {
            pathKnown = true
            pathSatisfied = override.satisfied
            isConstrained = override.constrained
            isExpensive = override.expensive
            ArtworkNetworkGate.shared.update(
                pathKnown: true, pathSatisfied: override.satisfied,
                constrained: override.constrained, expensive: override.expensive,
                lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                sceneActive: active, notify: notify
            )
            ArtworkNetworkGate.shared.syncDefaults(notify: notify)
            return
        }
        #endif
        ArtworkNetworkGate.shared.updateSceneAndPower(
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            sceneActive: active, notify: notify
        )
        ArtworkNetworkGate.shared.syncDefaults(notify: notify)
    }
}

/// Pure, testable accessibility, energy and visibility decisions for artwork.
struct ArtworkPlaybackPolicy: Hashable {
    let activeScene: Bool
    let visiblePage: Bool
    let reduceMotion: Bool
    let disableAnimation: Bool
    let reduceTransparency: Bool
    let saveData: Bool
    let lowPower: Bool
    let artCount: Int
    let sceneForeground: Bool
    let pathCanFetch: Bool
    let stillBackground: Bool

    /// Preserve the existing initializer while exposing cold-boot, network and
    /// deterministic-still inputs explicitly.
    init(
        activeScene: Bool, visiblePage: Bool, reduceMotion: Bool,
        disableAnimation: Bool, reduceTransparency: Bool, saveData: Bool,
        lowPower: Bool, artCount: Int, sceneForeground: Bool? = nil,
        pathCanFetch: Bool = true, stillBackground: Bool = false
    ) {
        self.activeScene = activeScene
        self.visiblePage = visiblePage
        self.reduceMotion = reduceMotion
        self.disableAnimation = disableAnimation
        self.reduceTransparency = reduceTransparency
        self.saveData = saveData
        self.lowPower = lowPower
        self.artCount = artCount
        self.sceneForeground = sceneForeground ?? activeScene
        self.pathCanFetch = pathCanFetch
        self.stillBackground = stillBackground
    }

    /// Do not fetch decoration while hidden, on constrained data, or with opaque UI.
    var mayLoad: Bool {
        mayFetchNetwork
    }

    /// Local artwork may appear while the scene is foreground-inactive, offline or
    /// under Low Data Mode.
    var mayDisplay: Bool {
        sceneForeground && visiblePage && !reduceTransparency && artCount > 0
    }

    /// Network fetching remains an active-scene, usable-path decision.
    var mayFetchNetwork: Bool {
        mayDisplay && activeScene && pathCanFetch && !saveData
    }

    /// A single cover or reduced-motion preference never schedules transitions.
    var mayAnimate: Bool {
        mayDisplay && activeScene && artCount > 1 && !reduceMotion
            && !disableAnimation && !stillBackground && !lowPower
    }
}

// MARK: - Shared resolution

extension ArtworkPlaybackPolicy {
    /// Combine system and in-app preferences into one artwork policy, for the SwiftUI host
    /// and the UIKit port's host alike.
    ///
    /// - Parameters:
    ///   - sceneActive: ``AnimationActivity/sceneActive(_:windowVisible:)`` or the UIKit scene's state.
    ///   - visible: Whether the artwork is uncovered by a sheet or a full cover.
    ///   - pathKnown: ``ArtworkNetworkStatus/pathKnown``.
    ///   - pathSatisfied: ``ArtworkNetworkStatus/pathSatisfied``.
    ///   - reduceMotion: `fst.accessibility.reduceMotion` or the system setting.
    ///   - disableAnimation: `fst.accessibility.disableAnimatedArtwork` (the debug still
    ///     background is added here).
    ///   - reduceTransparency: `fst.accessibility.lessTransparency` or the system setting.
    ///   - saveData: Low Data Mode.
    ///   - lowPower: Low Power Mode.
    ///   - artCount: Number of candidate covers.
    /// - Returns: Loading and animation decisions.
    static func resolve(
        sceneActive: Bool, visible: Bool, pathKnown: Bool, pathSatisfied: Bool,
        reduceMotion: Bool, disableAnimation: Bool, reduceTransparency: Bool,
        saveData: Bool, lowPower: Bool, artCount: Int,
        sceneForeground: Bool? = nil, networkAllowed: Bool = true
    ) -> Self {
        Self(
            activeScene: sceneActive,
            visiblePage: visible,
            reduceMotion: reduceMotion,
            disableAnimation: disableAnimation,
            reduceTransparency: reduceTransparency,
            saveData: saveData, lowPower: lowPower, artCount: artCount,
            sceneForeground: sceneForeground ?? sceneActive,
            pathCanFetch: ArtworkNetworkStatus.canFetch(
                known: pathKnown, satisfied: pathSatisfied
            ) && networkAllowed,
            stillBackground: DebugAnimationOverride.stillBackground
        )
    }
}

/// How the shared backdrop is drawn under the user's accessibility settings.
enum BackdropPresentation {
    /// Solid black base used by every no-art and flattening backdrop surface.
    static let baseColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    #if os(iOS)
    /// UIKit form of ``baseColor``.
    static let baseUIColor = UIColor.black
    /// Core Graphics form of ``baseColor``.
    static let baseCGColor = baseColor
    #endif

    /// Black-overlay equivalent: 0.7, or 0.82 with increased contrast.
    ///
    /// - Parameters:
    ///   - appMoreContrast: `fst.accessibility.moreContrast`.
    ///   - systemIncreased: The system's Increase Contrast.
    /// - Returns: Dimming in 0...1.
    static func dimming(appMoreContrast: Bool, systemIncreased: Bool) -> Double {
        appMoreContrast || systemIncreased ? 0.82 : 0.7
    }

    /// Whether album art is drawn at all (otherwise the plain brand surface).
    ///
    /// - Parameters:
    ///   - appLessTransparency: `fst.accessibility.lessTransparency`.
    ///   - systemReduceTransparency: The system's Reduce Transparency.
    ///   - constrained: Low Data Mode.
    /// - Returns: False for opaque accessibility presentation or data saving.
    static func showsArt(
        appLessTransparency: Bool, systemReduceTransparency: Bool, constrained: Bool,
        hasLocalArt: Bool = false
    ) -> Bool {
        !(appLessTransparency || systemReduceTransparency)
            && (!constrained || hasLocalArt)
    }
}
