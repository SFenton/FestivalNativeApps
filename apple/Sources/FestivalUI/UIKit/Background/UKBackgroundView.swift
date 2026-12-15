#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Backdrop view

/// The one shared, animated album-art backdrop of a window: the UIKit counterpart of
/// ``ArtworkBackdropCanvas`` plus ``FestivalBackgroundHost``.
///
/// The window root installs it once, behind the tab container (``install(in:)``), so every
/// page shows through it, the carousel never restarts on a tab switch or push, and opening
/// a song fades that song's cover over the carousel (and back on pop) because pages declare
/// their mode through ``UKBackgroundRegistration``. It is decorative: not interactive and
/// hidden from accessibility (pattern R3).
///
/// Cost: carousel slots are ``CarouselSlotView``s (the SwiftUI app's own Core Animation
/// slot, pre-sampled keyframes capped at 30 fps) and covers fade with one `CABasicAnimation`
/// each, so a running transition does no per-frame app work. Nothing here uses a display
/// link.
final class UKBackgroundView: UIView {
    /// Backdrops created in this process; the debug probe reports it so a test can tell
    /// whether the view was rebuilt.
    private(set) static var installCount = 0

    private let session: FestivalSession
    private let host: UKBackgroundHost
    private let observation = UKObservationBag()
    private var slotViews: [Int: CarouselSlotView] = [:]
    private var coverViews: [UUID: UKCoverLayerView] = [:]
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    nonisolated(unsafe) private var foregroundObservers: [NSObjectProtocol] = []
    private(set) var foregroundResumeEpoch = 0
    private var probe: UKBackgroundProbeView?

    /// Creates the backdrop for a session.
    ///
    /// - Parameter session: Artwork cache and coordinator owner.
    init(session: FestivalSession) {
        self.session = session
        host = UKBackgroundHost(session: session)
        super.init(frame: .zero)
        Self.installCount += 1
        backgroundColor = BackdropPresentation.baseUIColor
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.prepareArtwork = { [weak self] image in
            guard let self else { return }
            _ = await DimmedArtwork.preparedImage(
                image, lightness: 1 - self.dimming,
                background: BackdropPresentation.baseCGColor
            )
        }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UKSettings.didChange, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.apply() } }
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (view: UKBackgroundView, _) in
            view.apply()
        }
        for name in [
            UIScene.willEnterForegroundNotification,
            UIScene.didActivateNotification,
        ] {
            foregroundObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.window != nil else { return }
                    self.foregroundResumeEpoch += 1
                    self.reattachAnimations()
                    self.apply()
                }
            })
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["FST_DEBUG_BACKGROUND_PROBE"] == "1" {
            probe = UKBackgroundProbeView()
            host.didEvaluate = { [weak self] in self?.updateProbe() }
            foregroundObservers.append(NotificationCenter.default.addObserver(
                forName: UKArtworkTileView.placeholderNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateProbe() }
            })
        }
        #endif
        observation.observe { [weak self] in self?.apply() }
        host.start()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        foregroundObservers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: Installation

    /// Fills `root` with the backdrop, beneath everything already in it.
    ///
    /// - Parameter root: The window root's view.
    func install(in root: UIView) {
        frame = root.bounds
        root.backgroundColor = nil
        root.isOpaque = false
        root.insertSubview(self, at: 0)
        if let probe {
            probe.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            root.addSubview(probe)
        }
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        host.resize(bounds.size, scale: window?.screen.scale ?? traitCollection.displayScale)
        slotViews.values.forEach { $0.frame = bounds }
        coverViews.values.forEach { $0.frame = bounds }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
        apply()
    }

    // MARK: Drawing

    /// Black-overlay equivalent (0.7, or 0.82 with increased contrast).
    private var dimming: Double {
        BackdropPresentation.dimming(
            appMoreContrast: UKSettings.bool("fst.accessibility.moreContrast", default: false),
            systemIncreased: traitCollection.accessibilityContrast == .high
        )
    }

    /// Show the shared state: the carousel slots, then the song covers above them.
    ///
    /// Runs inside the observation, so it re-runs when the carousel's slots, the cover or
    /// the network's Low Data state change.
    private func apply() {
        let coordinator = session.backgroundCoordinator
        let carousel = coordinator.carousel.state
        let overlay = coordinator.overlay
        let exiting = coordinator.exiting
        let constrained = ArtworkNetworkStatus.shared.isConstrained
        let dimming = self.dimming
        defer { updateProbe() }

        if DebugAnimationOverride.noBackdrop {
            showOnly(color: BackdropPresentation.baseUIColor)
            return
        }
        if DebugAnimationOverride.flatBackdrop {
            showOnly(color: BackdropPresentation.baseUIColor)
            return
        }
        let showsArt = BackdropPresentation.showsArt(
            appLessTransparency: UKSettings.bool("fst.accessibility.lessTransparency", default: false),
            systemReduceTransparency: UIAccessibility.isReduceTransparencyEnabled,
            constrained: constrained,
            hasLocalArt: carousel.hasImage || overlay?.image != nil
        )
        let animate = window != nil
        let lightness = 1 - dimming
        let now = Date()

        // Song covers: the exiting one beneath the entering one.
        let covers = showsArt ? CoverLayer.layers(overlay: overlay, exiting: exiting) : []
        for (index, cover) in covers.enumerated() {
            let view = coverViews[cover.id] ?? makeCover(cover.id)
            view.layer.zPosition = 2 + CGFloat(index)
            view.apply(layer: cover, lightness: lightness, animate: animate)
        }
        let liveCovers = Set(covers.map(\.id))
        for id in coverViews.keys where !liveCovers.contains(id) {
            coverViews[id]?.removeFromSuperview()
            coverViews[id] = nil
        }

        let covered = covers.contains {
            $0.blocksCarousel(at: now)
                && coverViews[$0.id]?.hasOpaqueContents == true
        }

        // Carousel slots (a slot without an image has no view, as in SwiftUI).
        var liveSlots: Set<Int> = []
        if showsArt {
            let activeLayer = carousel.layers[carousel.active]
            for layer in carousel.layers {
                guard let image = layer.image else { continue }
                liveSlots.insert(layer.id)
                let isActive = layer.id == carousel.active
                let view = slotViews[layer.id] ?? makeSlot(layer.id)
                view.layer.zPosition = isActive ? 1 : 0
                view.apply(
                    image: image, layer: layer, isActive: isActive,
                    lightness: lightness, animate: animate,
                    painted: CarouselSlotPlan.shouldPaint(
                        layer, isActive: isActive, activeLayer: activeLayer,
                        coveredByOpaqueLayer: covered, now: now
                    )
                )
            }
        }
        for id in slotViews.keys where !liveSlots.contains(id) {
            slotViews[id]?.removeFromSuperview()
            slotViews[id] = nil
        }
        refreshBacking(carousel: carousel, covers: covers, now: now, animate: animate)
    }

    /// Debug override: nothing but one flat colour.
    private func showOnly(color: UIColor) {
        backgroundColor = color
        slotViews.values.forEach { $0.removeFromSuperview() }
        slotViews.removeAll()
        coverViews.values.forEach { $0.removeFromSuperview() }
        coverViews.removeAll()
    }

    private func makeSlot(_ id: Int) -> CarouselSlotView {
        let view = CarouselSlotView(frame: bounds)
        view.isUserInteractionEnabled = false
        view.onArtworkReady = { [weak self] in self?.apply() }
        view.onFadeFinished = { [weak self] in self?.carouselFadeFinished(id) }
        addSubview(view)
        slotViews[id] = view
        return view
    }

    /// Stop the covered slot at the render server's exact crossfade endpoint.
    ///
    /// - Parameter id: Slot whose fade animation just reached opacity one.
    private func carouselFadeFinished(_ id: Int) {
        let state = session.backgroundCoordinator.carousel.state
        guard state.active == id,
              slotViews[id]?.hasOpaqueArtwork == true else { return }
        for (slotID, view) in slotViews where slotID != id {
            view.isHidden = true
        }
        backgroundColor = nil
    }

    private func makeCover(_ id: UUID) -> UKCoverLayerView {
        let view = UKCoverLayerView(frame: bounds)
        view.onArtworkReady = { [weak self] in self?.apply() }
        view.onFadeFinished = { [weak self] in self?.apply() }
        addSubview(view)
        coverViews[id] = view
        return view
    }

    /// Paint the brand fallback only when no opaque, full-screen artwork covers it.
    ///
    /// The root view is clear and this view owns the one fallback fill, so an
    /// already opaque artwork bitmap does not pay for either backing underneath.
    ///
    /// - Parameters:
    ///   - carousel: Current shared slot state.
    ///   - covers: Ordered focused-cover layers.
    ///   - now: Shared-clock planning instant.
    ///   - animate: Whether the window is allowed to play animations.
    private func refreshBacking(
        carousel: ArtworkBackdropState, covers: [CoverLayer], now: Date, animate: Bool
    ) {
        let opaqueSlot = carousel.layers.contains {
            guard let view = slotViews[$0.id], !view.isHidden, view.hasOpaqueArtwork else {
                return false
            }
            let plan = CarouselSlotPlan(
                layer: $0, isActive: $0.id == carousel.active,
                animate: animate, now: now
            )
            return plan.opacity >= 0.999
        }
        let opaqueCover = covers.contains {
            $0.blocksCarousel(at: now)
                && coverViews[$0.id]?.hasOpaqueContents == true
        }
        backgroundColor = opaqueSlot || opaqueCover ? nil : BackdropPresentation.baseUIColor
    }

    /// Rejoin Core Animations the render server may strip while a scene is inactive.
    func reattachAnimations() {
        slotViews.values.forEach { $0.reattachAnimations() }
        coverViews.values.forEach { $0.reattachAnimations() }
    }

    // MARK: Debug probe

    /// Publishes the shared state through the probe element (`FST_DEBUG_BACKGROUND_PROBE=1`
    /// in a Debug build only), so a UI test can see whether the carousel restarted.
    private func updateProbe() {
        #if DEBUG
        guard let probe else { return }
        let coordinator = session.backgroundCoordinator
        let state = coordinator.carousel.state
        let mode: String
        switch coordinator.resolvedMode {
        case .carousel: mode = "carousel"
        case .song: mode = "song"
        }
        probe.accessibilityValue = [
            "mode=\(mode)",
            "cover=\(coordinator.overlay?.raw ?? "none")",
            "slot=\(state.active)",
            "raw=\(state.currentRaw ?? "none")",
            "moving=\(state.animating ? 1 : 0)",
            "plays=\(host.carouselPlays)",
            "views=\(Self.installCount)",
            "deactivated=\(host.artworkOnDeactivation ?? "none")",
            "activated=\(host.artworkOnActivation ?? "none")",
            "activatedMoving=\(host.artworkMovingOnActivation.map { $0 ? "1" : "0" } ?? "none")",
            "resumeEpoch=\(foregroundResumeEpoch)",
            "initialResolved=\(coordinator.hasResolvedInitialMode ? 1 : 0)",
            "bootPhase=\(coordinator.hasResolvedInitialMode ? "resolved" : "pending")",
            "fade=\(state.layers[state.active].fadeOpacity(at: Date()))",
            "carouselSource=\(state.currentRaw.flatMap(session.artworkSource(raw:)).map(String.init(describing:)) ?? "none")",
            "coverSource=\(coordinator.overlay.flatMap { session.artworkSource(raw: $0.raw) }.map(String.init(describing:)) ?? "none")",
            "carouselReady=\(slotViews[state.active]?.hasOpaqueArtwork == true ? 1 : 0)",
            "coverReady=\(coordinator.overlay.flatMap { coverViews[$0.id]?.hasOpaqueContents } == true ? 1 : 0)",
            "tilePlaceholder=\(UKArtworkTileView.debugBlockedPlaceholder ? "music.note" : "none")",
        ].joined(separator: ";")
        #endif
    }
}

/// The accessibility element a UI test reads (``UKBackgroundView/updateProbe()``); never
/// created unless the launch asks for it.
private final class UKBackgroundProbeView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityIdentifier = "fst.debug.backgroundProbe"
        accessibilityLabel = "Background probe"
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

// MARK: - Song cover

/// One song cover, faded by Core Animation from the shared timestamps: the UIKit
/// counterpart of ``CoverLayerView``.
///
/// On first sight and whenever the fade changes direction it jumps (without animation) to
/// the timestamp value for "now", then animates the remainder on the web's `ease` curve.
/// Only opacity animates, so a fade is composited without layout or app work per frame.
final class UKCoverLayerView: UIView {
    private let imageLayer = CALayer()
    private var syncedKey: SyncKey?
    private var artworkID: ObjectIdentifier?
    private var appliedLightness: Double?
    private var artworkTask: Task<Void, Never>?
    private var fadeCompletion: ArtworkFadeCompletion?
    private var pendingLayer: CoverLayer?
    private var artworkReadyAt: Date?
    private var lastAnimate = false

    /// Called when an opaque bitmap becomes ready.
    var onArtworkReady: (() -> Void)?
    /// Called when the shared-clock fade reaches its endpoint.
    var onFadeFinished: (() -> Void)?

    /// Inputs that require re-synchronising with the shared clock.
    private struct SyncKey: Equatable {
        let exitStart: Date?
        let animate: Bool
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = true
        imageLayer.contentsGravity = .resizeAspectFill
        layer.addSublayer(imageLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        artworkTask?.cancel()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }

    /// Show a cover and (re)sync its fade when its timing changed.
    ///
    /// - Parameters:
    ///   - layer: Cover and fade timing.
    ///   - lightness: Remaining brightness for art (the brand surface is never dimmed).
    ///   - animate: Whether the window is on screen.
    func apply(layer cover: CoverLayer, lightness: Double, animate: Bool) {
        pendingLayer = cover
        lastAnimate = animate
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let image = cover.overlay.image {
            imageLayer.backgroundColor = nil
            if imageLayer.contents == nil { imageLayer.isOpaque = false }
            if artworkID != ObjectIdentifier(image) || appliedLightness != lightness {
                artworkID = ObjectIdentifier(image)
                appliedLightness = lightness
                artworkReadyAt = nil
                imageLayer.contents = nil
                imageLayer.opacity = 0
                imageLayer.isOpaque = false
                prepareArtwork(image, lightness: lightness)
            }
        } else {
            artworkTask?.cancel()
            artworkID = nil
            appliedLightness = nil
            imageLayer.contents = nil
            imageLayer.backgroundColor = BackdropPresentation.baseCGColor
            imageLayer.isOpaque = true
        }
        CATransaction.commit()
        let key = SyncKey(exitStart: cover.exit?.start, animate: animate)
        guard key != syncedKey else { return }
        syncedKey = key
        sync(cover, animate: animate)
    }

    /// Jump to the shared clock's current opacity, then animate the remainder.
    private func sync(_ cover: CoverLayer, animate: Bool) {
        let now = Date()
        let revealStart = artworkReadyAt ?? cover.overlay.start
        artworkReadyAt = nil
        let revealLayer = cover.exit == nil && revealStart != cover.overlay.start
            ? CoverLayer(
                overlay: SongOverlay(
                    raw: cover.overlay.raw, image: cover.overlay.image, start: revealStart
                ),
                exit: nil
            )
            : cover
        let current = Float(revealLayer.opacity(at: now))
        let left = revealLayer.remaining(at: now)
        let target = Float(cover.target)
        imageLayer.removeAnimation(forKey: "fade")
        fadeCompletion = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.opacity = imageLayer.contents == nil ? 0 : target
        CATransaction.commit()
        guard imageLayer.contents != nil, animate, left > 0 else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = current
        fade.toValue = target
        fade.duration = left
        // CSS `ease`, the web's default `transition` timing.
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
        let completion = ArtworkFadeCompletion { [weak self] in
            self?.onFadeFinished?()
        }
        fadeCompletion = completion
        fade.delegate = completion
        imageLayer.add(fade, forKey: "fade")
    }

    /// Whether the layer has an opaque bitmap or opaque brand fallback.
    var hasOpaqueContents: Bool {
        imageLayer.contents != nil
            || imageLayer.backgroundColor?.alpha == 1
    }

    /// Render the source off the main thread and keep the previous bitmap until it
    /// completes, including an Increase Contrast update.
    ///
    /// - Parameters:
    ///   - source: Decoded song cover.
    ///   - lightness: Remaining brightness after dimming.
    private func prepareArtwork(_ source: CGImage, lightness: Double) {
        artworkTask?.cancel()
        let id = ObjectIdentifier(source)
        let background = BackdropPresentation.baseCGColor
        if let cached = DimmedArtwork.cachedImage(source, lightness: lightness, background: background) {
            // Synchronous: the host is still applying and reads the result itself.
            installArtwork(cached, sourceID: id, lightness: lightness, notify: false)
            return
        }
        artworkTask = Task(priority: .userInitiated) { [weak self] in
            guard let dimmed = await DimmedArtwork.preparedImage(
                source, lightness: lightness, background: background
            ) else { return }
            guard let self, !Task.isCancelled else { return }
            self.installArtwork(dimmed, sourceID: id, lightness: lightness)
        }
    }

    /// Swap one completed opaque result into the only painting child layer.
    ///
    /// - Parameters:
    ///   - image: Opaque pre-dimmed bitmap.
    ///   - sourceID: Source identity requested by `prepareArtwork`.
    ///   - lightness: Requested brightness.
    ///   - notify: Whether to tell the host; false when it is the caller.
    private func installArtwork(
        _ image: CGImage, sourceID: ObjectIdentifier, lightness: Double, notify: Bool = true
    ) {
        guard artworkID == sourceID, appliedLightness == lightness else { return }
        let wasMissing = imageLayer.contents == nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image
        imageLayer.isOpaque = true
        CATransaction.commit()
        if wasMissing {
            artworkReadyAt = Date()
            if let pendingLayer { sync(pendingLayer, animate: lastAnimate) }
        }
        if notify { onArtworkReady?() }
    }

    /// Rejoin a fade stripped from the render server during scene deactivation.
    func reattachAnimations() {
        if let pendingLayer { sync(pendingLayer, animate: lastAnimate) }
    }
}
#endif
