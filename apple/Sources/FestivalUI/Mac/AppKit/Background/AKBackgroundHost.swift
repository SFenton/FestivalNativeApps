#if os(macOS)
import AppKit
import CoreGraphics
import QuartzCore
import FestivalCore

// MARK: - Shared decorative backdrop

/// One muted native backdrop behind all content; artwork is decorative and never blocks the page.
@MainActor
final class AKBackgroundHost: NSView {
    struct Playback {
        let active: Bool
        let pathKnown: Bool
        let pathSatisfied: Bool
        let constrained: Bool
        let reduceMotion: Bool
        let lowPower: Bool
        let mayFetch: Bool

        @MainActor
        static func current(for view: NSView) -> Self {
            let network = ArtworkNetworkStatus.shared
            return Self(
                active: NSApp.isActive && view.window?.occlusionState.contains(.visible) == true,
                pathKnown: network.pathKnown, pathSatisfied: network.pathSatisfied,
                constrained: network.isConstrained, reduceMotion: AKLayout.reduceMotion,
                lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                mayFetch: AKArtworkTileView.mayFetch(in: view)
            )
        }
    }

    private let session: FestivalSession
    private let defaults: UserDefaults
    private let clock: any Clock<Duration>
    private let playback: @MainActor (NSView) -> Playback
    private var observation: AKObservation?
    private var coverTask: Task<Void, Never>?
    private var playTask: Task<Void, Never>?
    private var catalogTask: Task<Void, Never>?
    private var pixelLimit = 0
    private var visible = true
    private var mounted = false
    private(set) var coveredBySheet = false
    private var lastPlay: (paths: [String], policy: ArtworkPlaybackPolicy, pixels: Int, recovery: Int)?
    private var lastCover: (mode: ArtworkBackgroundMode, policy: ArtworkPlaybackPolicy, pixels: Int, recovery: Int)?
    private let canvas = NSView()
    private var slots: [Int: CarouselSlotView] = [:]
    private var covers: [UUID: CALayer] = [:]

    /// - Parameters:
    ///   - session: The process-wide artwork cache and coordinator.
    ///   - defaults: The app's additive accessibility preferences.
    ///   - clock: Paces carousel dwells and retries.
    ///   - playback: Native scene, network and motion state for this mounted view.
    init(session: FestivalSession, defaults: UserDefaults = .standard,
         clock: any Clock<Duration> = ContinuousClock(),
         playback: @escaping @MainActor (NSView) -> Playback = Playback.current) {
        self.session = session
        self.defaults = defaults
        self.clock = clock
        self.playback = playback
        super.init(frame: .zero)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = BackdropPresentation.baseColor
        canvas.wantsLayer = true
        canvas.layer?.masksToBounds = true
        canvas.layer?.allowsGroupOpacity = true
        canvas.setAccessibilityElement(false)
        addSubview(canvas)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged),
            name: UserDefaults.didChangeNotification, object: defaults)
        for name in [.NSProcessInfoPowerStateDidChange,
                     NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged), name: name, object: nil)
        }
        session.artwork.networkGate.notificationCenter.addObserver(self, selector: #selector(preferencesChanged),
            name: ArtworkNetworkGate.generationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(preferencesChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    isolated deinit {
        observation?.cancel()
        coverTask?.cancel()
        playTask?.cancel()
        catalogTask?.cancel()
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.willBeginSheetNotification, object: nil)
        center.removeObserver(self, name: NSWindow.didEndSheetNotification, object: nil)
        coveredBySheet = window?.attachedSheet != nil
        if let window {
            for name in [NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification] {
                center.addObserver(self, selector: #selector(sheetChanged(_:)), name: name, object: window)
            }
            if observation == nil {
                observation = AKObservation(track: { [weak self] in
                    guard let self else { return }
                    _ = self.session.artworkPaths
                    let coordinator = self.session.backgroundCoordinator
                    _ = coordinator.hasResolvedInitialMode
                    _ = coordinator.resolvedMode
                    _ = coordinator.overlay
                    _ = coordinator.exiting
                    _ = coordinator.carouselVisible
                    _ = coordinator.carousel.state
                }, apply: { [weak self] in self?.update() })
            }
            mounted = true
            session.markVisibleArtworkDemanded()
            catalogTask?.cancel()
            catalogTask = Task { @MainActor [weak self] in await self?.session.loadArtworkCatalogIfNeeded() }
            update()
        } else {
            observation?.cancel()
            observation = nil
            pause()
            catalogTask?.cancel()
            mounted = false
        }
    }

    @objc private func sheetChanged(_ notification: Notification) {
        coveredBySheet = notification.name == NSWindow.willBeginSheetNotification
        if coveredBySheet { pause() } else { update() }
    }

    override func layout() {
        super.layout()
        canvas.frame = bounds
        for slot in slots.values { slot.frame = canvas.bounds }
        for cover in covers.values { cover.frame = canvas.bounds }
        if !inLiveResize && pixelLimit != requestedPixels { update() }
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        update()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        update()
    }

    private var requestedPixels: Int {
        ArtworkBackdropCanvas.maxPixels(for: bounds.size, displayScale: window?.backingScaleFactor ?? 1)
    }

    @objc private nonisolated func preferencesChanged() {
        Task { @MainActor [weak self] in self?.update() }
    }

    /// - Parameter visible: Whether any part of the window can be seen.
    func setVisible(_ visible: Bool) {
        self.visible = visible
        if visible { update() } else { pause() }
    }

    private func pause() {
        coverTask?.cancel()
        playTask?.cancel()
        lastPlay = nil
        lastCover = nil
        session.backgroundCoordinator.carousel.pauseForDeactivation()
        render(animate: false)
    }

    private func update() {
        guard mounted, visible, !coveredBySheet, bounds.width > 0, bounds.height > 0 else { return }
        let coordinator = session.backgroundCoordinator
        let edge = requestedPixels
        pixelLimit = edge
        let playback = playback(self)
        let workspace = NSWorkspace.shared
        let opaque = defaults.bool(forKey: "fst.accessibility.lessTransparency")
            || workspace.accessibilityDisplayShouldReduceTransparency
        // A single opacity over black implements the same dim as the mobile renderer.
        canvas.alphaValue = 1 - BackdropPresentation.dimming(
            appMoreContrast: defaults.bool(forKey: "fst.accessibility.moreContrast"),
            systemIncreased: workspace.accessibilityDisplayShouldIncreaseContrast
        )
        canvas.isHidden = opaque
        guard coordinator.hasResolvedInitialMode else { return }
        let active = playback.active
        let gate = session.artwork.networkGate
        let paths = session.artworkPaths
        func policy(carousel: Bool) -> ArtworkPlaybackPolicy {
            ArtworkPlaybackPolicy.resolve(
                sceneActive: active, visible: !carousel || coordinator.carouselVisible, pathKnown: playback.pathKnown,
                pathSatisfied: playback.pathSatisfied,
                reduceMotion: playback.reduceMotion || AKLayout.reduceMotion(defaults: defaults, system: false),
                disableAnimation: defaults.bool(forKey: "fst.accessibility.disableAnimatedArtwork"),
                reduceTransparency: opaque, saveData: playback.constrained,
                lowPower: playback.lowPower,
                artCount: carousel ? paths.count : 1, sceneForeground: visible,
                networkAllowed: playback.mayFetch && (!carousel || gate.allowsBackdrop)
            )
        }
        let carousel = policy(carousel: true)
        let recovery = gate.recoveryGeneration
        if lastPlay?.paths != paths || lastPlay?.policy != carousel || lastPlay?.pixels != edge
            || (!coordinator.carousel.state.hasImage && lastPlay?.recovery != recovery) {
            playTask?.cancel()
            if !active { coordinator.carousel.pauseForDeactivation() }
            lastPlay = (paths, carousel, edge, recovery)
            playTask = Task { [coordinator, clock] in
                await coordinator.carousel.play(paths, maxPixels: edge, policy: carousel, clock: clock)
            }
        }
        let mode = coordinator.resolvedMode
        let cover = policy(carousel: false)
        if lastCover?.mode != mode || lastCover?.policy != cover || lastCover?.pixels != edge
            || (coordinator.overlay?.image == nil && lastCover?.recovery != recovery) {
            coverTask?.cancel()
            lastCover = (mode, cover, edge, recovery)
            coverTask = Task { [session] in
                guard !Task.isCancelled else { return }
                await coordinator.present(mode, session: session, policy: cover, maxPixels: edge)
            }
        }
        render(animate: active)
    }

    /// Reconcile at most two carousel slots and two covers. Core Animation owns every frame.
    /// - Parameter animate: Whether this window can currently present a transition.
    private func render(animate: Bool) {
        let coordinator = session.backgroundCoordinator
        let carousel = coordinator.carousel.state
        let now = Date()
        let paint = !canvas.isHidden
        for timing in carousel.layers {
            let active = timing.id == carousel.active
            guard paint, let image = timing.image, CarouselSlotPlan.shouldPaint(
                timing, isActive: active, activeLayer: carousel.layers[carousel.active],
                coveredByOpaqueLayer: !coordinator.carouselVisible, now: now
            ) else {
                slots.removeValue(forKey: timing.id)?.removeFromSuperview()
                continue
            }
            let slot = slots[timing.id] ?? CarouselSlotView(frame: canvas.bounds)
            if slot.superview == nil {
                slots[timing.id] = slot
                canvas.addSubview(slot)
            }
            slot.layer?.zPosition = active ? 1 : 0
            var presentation = timing
            if !animate, !timing.moving, timing.fadeStart != nil {
                presentation.fadeStart = nil
                presentation.fadeFraction = 1
            }
            slot.apply(image: image, layer: presentation, isActive: active, lightness: 1, animate: animate)
        }
        let layers = paint ? CoverLayer.layers(overlay: coordinator.overlay, exiting: coordinator.exiting) : []
        for id in covers.keys where !layers.contains(where: { $0.id == id }) {
            covers.removeValue(forKey: id)?.removeFromSuperlayer()
        }
        for cover in layers {
            let layer = covers[cover.id] ?? CALayer()
            if layer.superlayer == nil {
                layer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(),
                                 "opacity": NSNull(), "zPosition": NSNull()]
                layer.frame = canvas.bounds
                layer.contentsGravity = .resizeAspectFill
                layer.backgroundColor = BackdropPresentation.baseColor
                layer.contents = cover.overlay.image
                covers[cover.id] = layer
                canvas.layer?.addSublayer(layer)
            }
            layer.zPosition = cover.exit == nil ? 3 : 2
            let target = Float(cover.target)
            if !animate { layer.removeAnimation(forKey: "cover") }
            if animate, layer.opacity != target || layer.animation(forKey: "cover") == nil,
               cover.remaining(at: now) > 0 {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = cover.opacity(at: now)
                fade.toValue = cover.target
                fade.duration = cover.remaining(at: now)
                fade.timingFunction = CAMediaTimingFunction(name: .default)
                layer.add(fade, forKey: "cover")
            }
            layer.opacity = target
        }
    }
}
#endif
