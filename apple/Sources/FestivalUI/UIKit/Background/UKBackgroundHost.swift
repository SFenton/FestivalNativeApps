#if os(iOS)
import CoreGraphics
import FestivalCore
import UIKit

// MARK: - Host

/// Drives the session's single shared backdrop for a window: the UIKit counterpart of
/// ``FestivalBackgroundHost``, owned by ``UKBackgroundView`` and living as long as it.
///
/// It runs the one `ArtworkCarouselEngine` under the full artwork policy (Reduce Motion,
/// Low Data / Low Power, inactive scene, the in-app toggles, sheet coverage) and turns the
/// coordinator's resolved page mode into song-cover transitions through the same
/// `FestivalBackgroundCoordinator.present` the SwiftUI host calls. Because the root hosts
/// it once, the carousel's loader and clock never restart on tab switches or pushes.
///
/// Its inputs are the observable session / coordinator / sheet-coverage / network state
/// (re-evaluated through ``UKObservation``) and the non-observable system state (settings,
/// accessibility switches, power state, scene activation, size), which call
/// ``evaluate()`` directly. Like SwiftUI's `.task(id:)`, a task restarts only when its key
/// changes.
@MainActor
final class UKBackgroundHost {
    private let session: FestivalSession
    nonisolated(unsafe) private var observations: [NSObjectProtocol] = []
    private let observation = UKObservationBag()
    private var carouselKey: CarouselKey?
    private var coverKey: CoverKey?
    private var carouselTask: Task<Void, Never>?
    private var coverTask: Task<Void, Never>?
    private var catalogueTask: Task<Void, Never>?
    private var catalogueRevision: Int?
    private var debugTask: Task<Void, Never>?
    private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var size: CGSize = .zero
    private var scale: CGFloat = 2
    private var sceneForeground = UKBackgroundHost.anySceneForeground()
    /// Off-main pre-dimming hook supplied by the window before a reveal is stamped.
    var prepareArtwork: (@MainActor (CGImage) async -> Void)?

    /// Times the carousel loader was (re)started; a debug probe reads it to prove tab
    /// switches and pushes never restart the carousel.
    private(set) var carouselPlays = 0

    /// Called after every evaluation (the debug probe refreshes from it).
    var didEvaluate: (() -> Void)?

    #if DEBUG
    /// The cover at each end of the last inactive period, before playback is restarted.
    private(set) var artworkOnDeactivation: String?
    private(set) var artworkOnActivation: String?
    private(set) var artworkMovingOnActivation: Bool?
    #endif

    /// Inputs of the carousel loader; any change restarts it from the same state.
    private struct CarouselKey: Hashable {
        let paths: [String]
        let policy: ArtworkPlaybackPolicy
        let maxPixels: Int
        let revision: Int
        let recoveryGeneration: Int
    }

    /// Inputs that decide which song cover (if any) is shown.
    private struct CoverKey: Hashable {
        let mode: ArtworkBackgroundMode
        let policy: ArtworkPlaybackPolicy
        let maxPixels: Int
    }

    /// Creates the host and starts following the system state.
    ///
    /// - Parameter session: Artwork cache and coordinator owner.
    init(session: FestivalSession) {
        self.session = session
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            UKSettings.didChange, Notification.Name.NSProcessInfoPowerStateDidChange,
            UIAccessibility.reduceMotionStatusDidChangeNotification,
            UIAccessibility.reduceTransparencyStatusDidChangeNotification,
            UIScene.didActivateNotification, UIScene.willDeactivateNotification,
            UIScene.didEnterBackgroundNotification, UIScene.willEnterForegroundNotification,
            ArtworkNetworkGate.generationNotification,
        ]
        for name in names {
            observations.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let name = note.name
                MainActor.assumeIsolated {
                    switch name {
                    case .NSProcessInfoPowerStateDidChange:
                        self?.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                    case UIScene.didActivateNotification:
                        #if DEBUG
                        if let self, self.didEvaluate != nil, !self.sceneActive {
                            let state = self.session.backgroundCoordinator.carousel.state
                            self.artworkOnActivation = state.currentRaw
                            self.artworkMovingOnActivation = state.animating
                        }
                        #endif
                        self?.sceneForeground = true
                        self?.sceneActive = true
                    case UIScene.willEnterForegroundNotification:
                        self?.sceneForeground = true
                    case UIScene.willDeactivateNotification:
                        // `willDeactivate` fires before the state flips: ScenePhase.inactive.
                        #if DEBUG
                        if let self, self.didEvaluate != nil, self.sceneActive {
                            self.artworkOnDeactivation = self.session.backgroundCoordinator.carousel.state.currentRaw
                        }
                        #endif
                        self?.sceneActive = false
                        self?.session.backgroundCoordinator.carousel.pauseForDeactivation()
                    case UIScene.didEnterBackgroundNotification:
                        #if DEBUG
                        if let self, self.didEvaluate != nil, self.sceneActive {
                            self.artworkOnDeactivation = self.session.backgroundCoordinator.carousel.state.currentRaw
                        }
                        #endif
                        self?.sceneForeground = false
                        self?.sceneActive = false
                        self?.session.backgroundCoordinator.carousel.settleForBackground()
                        Task { await self?.session.flushArtworkPersistence() }
                    default:
                        break
                    }
                    self?.evaluate()
                }
            })
        }
    }

    deinit {
        observations.forEach(NotificationCenter.default.removeObserver)
        carouselTask?.cancel()
        coverTask?.cancel()
        catalogueTask?.cancel()
        debugTask?.cancel()
    }

    // MARK: Inputs

    /// Starts following observable state and runs the first evaluation.
    func start() {
        observation.observe { [weak self] in self?.evaluate() }
        #if DEBUG
        if debugTask == nil {
            let coordinator = session.backgroundCoordinator
            debugTask = Task { [session] in await coordinator.debugCycle(session: session) }
        }
        #endif
    }

    /// Records the backdrop's size (the decode bound follows it) and screen scale.
    ///
    /// - Parameters:
    ///   - size: Backdrop size in points.
    ///   - scale: Screen scale.
    func resize(_ size: CGSize, scale: CGFloat) {
        guard size != self.size || scale != self.scale else { return }
        self.size = size
        self.scale = scale
        evaluate()
    }

    // MARK: Policy

    /// Whether continuous decoration may run: an active (foreground) window scene, the
    /// UIKit counterpart of ``AnimationActivity/sceneActive(_:windowVisible:)``.
    private var sceneActive = UKBackgroundHost.anySceneActive()

    /// Whether any window scene is foreground-active right now.
    private static func anySceneActive() -> Bool {
        UIApplication.shared.connectedScenes.contains { $0.activationState == .foregroundActive }
    }

    /// Whether a window remains eligible to decode local foreground-inactive art.
    private static func anySceneForeground() -> Bool {
        UIApplication.shared.connectedScenes.contains {
            $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive
        }
    }

    /// Combine system and in-app preferences into one artwork policy.
    ///
    /// - Parameters:
    ///   - visible: Whether the carousel is uncovered.
    ///   - artCount: Number of candidate covers.
    /// - Returns: Loading and animation decisions.
    private func policy(
        visible: Bool, artCount: Int, scope: ArtworkRequestScope
    ) -> ArtworkPlaybackPolicy {
        ArtworkPlaybackPolicy.resolve(
            sceneActive: sceneActive,
            visible: visible,
            pathKnown: ArtworkNetworkStatus.shared.pathKnown,
            pathSatisfied: ArtworkNetworkStatus.shared.pathSatisfied,
            reduceMotion: UKSettings.bool("fst.accessibility.reduceMotion", default: false)
                || UIAccessibility.isReduceMotionEnabled,
            disableAnimation: UKSettings.bool("fst.accessibility.disableAnimatedArtwork", default: false),
            reduceTransparency: UKSettings.bool("fst.accessibility.lessTransparency", default: false)
                || UIAccessibility.isReduceTransparencyEnabled,
            saveData: scope != .onDemand && ArtworkNetworkStatus.shared.isConstrained,
            lowPower: lowPower, artCount: artCount,
            sceneForeground: sceneForeground,
            networkAllowed: scope == .onDemand
                ? ArtworkNetworkGate.shared.allowsOnDemand
                : ArtworkNetworkGate.shared.allowsBackdrop
        )
    }

    /// Re-read every input and restart whichever task's key changed.
    func evaluate() {
        defer { didEvaluate?() }
        session.markVisibleArtworkDemanded()
        let coordinator = session.backgroundCoordinator
        let maxPixels = ArtworkBackdropCanvas.maxPixels(for: size, displayScale: scale)
        let revision = session.publicationRevision
        if catalogueRevision != revision {
            catalogueRevision = revision
            catalogueTask?.cancel()
            catalogueTask = Task { [session] in await session.loadArtworkCatalogIfNeeded() }
        }
        // Read every observable input before the size guard, so the tracking that runs
        // this method also follows them while the size is still unknown.
        let paths = session.artworkPaths
        let mode = coordinator.resolvedMode
        let carouselPolicy = policy(
            visible: coordinator.carouselVisible && !FestivalSheetCoverage.shared.isCovered,
            artCount: paths.count, scope: .backdrop
        )
        let coverPolicy = policy(visible: true, artCount: 1, scope: .onDemand)
        guard size != .zero else { return }
        let recoveryKey = coordinator.carousel.state.hasImage
            ? 0 : ArtworkNetworkGate.shared.recoveryGeneration
        let nextCarousel = CarouselKey(
            paths: paths, policy: carouselPolicy, maxPixels: maxPixels, revision: revision,
            recoveryGeneration: recoveryKey
        )
        if coordinator.hasResolvedInitialMode && nextCarousel != carouselKey {
            carouselKey = nextCarousel
            carouselTask?.cancel()
            if sceneActive || !coordinator.carousel.state.hasImage {
                carouselPlays += 1
                carouselTask = Task {
                    await coordinator.carousel.play(
                        paths, maxPixels: maxPixels, policy: carouselPolicy,
                        prepare: prepareArtwork
                    )
                }
            }
        }
        let nextCover = CoverKey(mode: mode, policy: coverPolicy, maxPixels: maxPixels)
        if nextCover != coverKey {
            coverKey = nextCover
            coverTask?.cancel()
            coverTask = Task { [session] in
                await coordinator.present(
                    mode, session: session, policy: coverPolicy,
                    maxPixels: maxPixels, prepare: prepareArtwork
                )
            }
        }
    }
}
#endif
