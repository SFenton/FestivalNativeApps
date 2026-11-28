import CoreGraphics
import FestivalDesign
import Foundation
import OSLog
import QuartzCore
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Pure slot plan

/// Scale and offset of one carousel slot (scale about the center, then translate).
struct CarouselSlotPose: Equatable {
    let scale: CGFloat
    let x: CGFloat
    let y: CGFloat

    /// Pose of a motion preset at a fraction of its journey.
    ///
    /// - Parameters:
    ///   - motion: Zoom/pan preset.
    ///   - fraction: Progress in 0...1 (clamped).
    init(_ motion: ArtworkMotionPreset, at fraction: Double) {
        let value = motion.value(at: fraction)
        scale = value.scale
        x = value.x
        y = value.y
    }

    /// Layer transform about a center anchor; matches `CarouselMotionEffect`.
    ///
    /// A point `q` relative to the anchor maps to `scale · q + (x, y)`.
    var transform: CATransform3D {
        CATransform3DConcat(
            CATransform3DMakeScale(scale, scale, 1), CATransform3DMakeTranslation(x, y, 0)
        )
    }
}

/// What one carousel slot shows and animates at an instant, derived from the
/// shared timestamps so every mirror and every re-sync joins in step.
///
/// Pure and platform-independent; the iOS Core Animation view applies it.
struct CarouselSlotPlan: Equatable {
    /// A running linear zoom/pan.
    struct Motion: Equatable {
        let preset: ArtworkMotionPreset
        let from: CarouselSlotPose
        let to: CarouselSlotPose
        let duration: TimeInterval
        /// Seconds since the motion began (negative when it starts later).
        let elapsed: TimeInterval
    }

    /// A running fade-in of the top slot.
    struct Fade: Equatable {
        let duration: TimeInterval
        /// Seconds since the fade began (negative when it starts later).
        let elapsed: TimeInterval
    }

    /// Length of one zoom/pan journey (`ArtworkTransitionSchedule.motion`).
    static let motionDuration: TimeInterval = 6
    /// Length of one crossfade (`ArtworkTransitionSchedule.fade`).
    static let fadeDuration: TimeInterval = 1
    /// Frame-rate ceiling for the drift and crossfade. The pan moves well under a
    /// point per frame at 30 fps, so ProMotion rates add GPU work but no visible
    /// smoothness to a decorative layer under Liquid Glass.
    static let preferredFramesPerSecond: Float = Float(DecorationFrameClock.framesPerSecond)

    /// Pose at the planning instant (the resting value when nothing runs).
    let pose: CarouselSlotPose
    /// Opacity at the planning instant.
    let opacity: Double
    /// Zoom/pan to run, if any.
    let motion: Motion?
    /// Fade-in to run, if any.
    let fade: Fade?

    /// Plan a slot from shared timestamps.
    ///
    /// - Parameters:
    ///   - layer: Slot timing from the shared backdrop state.
    ///   - isActive: Whether this is the top (fading-in) slot.
    ///   - animate: Whether the owning page is on screen and may animate.
    ///   - now: Planning instant.
    init(layer: ArtworkBackdropState.Layer, isActive: Bool, animate: Bool, now: Date) {
        let fraction = layer.fraction(at: now)
        pose = CarouselSlotPose(layer.motion, at: fraction)
        if animate, layer.moving, let start = layer.motionStart, fraction < 1 {
            motion = Motion(
                preset: layer.motion,
                from: CarouselSlotPose(layer.motion, at: 0),
                to: CarouselSlotPose(layer.motion, at: 1),
                duration: Self.motionDuration,
                elapsed: now.timeIntervalSince(start)
            )
        } else {
            motion = nil
        }
        guard isActive else {
            opacity = 1
            fade = nil
            return
        }
        opacity = layer.fadeOpacity(at: now)
        if animate, let start = layer.fadeStart,
           now.timeIntervalSince(start) < Self.fadeDuration {
            fade = Fade(duration: Self.fadeDuration, elapsed: now.timeIntervalSince(start))
        } else {
            fade = nil
        }
    }

    /// Whether any animation runs (otherwise the slot is a still image).
    var isAnimating: Bool { motion != nil || fade != nil }

    /// Whether a slot must still paint at the shared clock's current instant.
    ///
    /// A standby slot paints nothing. The outgoing slot remains visible only while
    /// the active slot fades in, and a fully opaque song cover suppresses both.
    ///
    /// - Parameters:
    ///   - layer: The slot being considered.
    ///   - isActive: Whether this is the incoming top slot.
    ///   - activeLayer: The carousel's current active slot.
    ///   - coveredByOpaqueLayer: Whether a focused cover is already opaque.
    ///   - now: Planning instant.
    /// - Returns: Whether the slot should participate in painting.
    static func shouldPaint(
        _ layer: ArtworkBackdropState.Layer, isActive: Bool,
        activeLayer: ArtworkBackdropState.Layer, coveredByOpaqueLayer: Bool,
        now: Date
    ) -> Bool {
        guard !coveredByOpaqueLayer, layer.image != nil else { return false }
        if isActive { return layer.visible }
        return layer.visible || activeLayer.fadeOpacity(at: now) < 1
    }

    /// Evenly spaced progress samples, one per frame at `preferredFramesPerSecond`.
    ///
    /// Played as discrete keyframes, the layer's value changes at most that often
    /// even where the frame-rate range is not honoured (60 Hz displays, Simulator),
    /// so the render server can skip recomposition between steps.
    ///
    /// - Parameter duration: Animation length in seconds.
    /// - Returns: Fractions from 0 to 1 inclusive (at least two).
    static func keyframeFractions(duration: TimeInterval) -> [Double] {
        let steps = max(1, Int((duration * Double(preferredFramesPerSecond)).rounded()))
        return (0...steps).map { Double($0) / Double(steps) }
    }

    /// Fade-in opacities on the backdrop's cubic ease-in-out (`BackdropEasing.inOut`).
    ///
    /// - Parameter duration: Fade length in seconds.
    /// - Returns: Opacities from 0 to 1, one per keyframe.
    static func fadeKeyframes(duration: TimeInterval) -> [Double] {
        keyframeFractions(duration: duration).map(BackdropEasing.inOut)
    }

    /// Linear zoom/pan poses for a motion preset, one per keyframe.
    ///
    /// - Parameters:
    ///   - motion: Zoom/pan preset.
    ///   - duration: Motion length in seconds.
    /// - Returns: Poses from the start to the end of the journey.
    static func motionKeyframes(
        _ motion: ArtworkMotionPreset, duration: TimeInterval
    ) -> [CarouselSlotPose] {
        keyframeFractions(duration: duration).map { CarouselSlotPose(motion, at: $0) }
    }
}

/// Inputs that require re-planning a slot; anything else leaves running
/// animations untouched.
struct CarouselSlotKey: Equatable {
    let image: ObjectIdentifier
    let motion: ArtworkMotionPreset
    let moving: Bool
    let motionStart: Date?
    let motionFraction: Double
    let fadeStart: Date?
    let isActive: Bool
    let animate: Bool

    /// Key a slot's timing.
    ///
    /// - Parameters:
    ///   - image: Decoded cover.
    ///   - layer: Slot timing.
    ///   - isActive: Whether this is the top slot.
    ///   - animate: Whether the owning page may animate.
    init(image: CGImage, layer: ArtworkBackdropState.Layer, isActive: Bool, animate: Bool) {
        self.image = ObjectIdentifier(image)
        motion = layer.motion
        moving = layer.moving
        motionStart = layer.motionStart
        motionFraction = layer.motionFraction
        fadeStart = layer.fadeStart
        self.isActive = isActive
        self.animate = animate
    }
}

// MARK: - Core Animation slot

#if os(iOS)
/// Platform view hosting Core Animation layers (carousel slots, Shop pulses, marquees).
typealias PlatformLayerHostView = UIView
#elseif os(macOS)
/// Platform view hosting Core Animation layers (carousel slots, Shop pulses, marquees).
typealias PlatformLayerHostView = NSView
#endif

/// One carousel slot rendered by Core Animation instead of SwiftUI.
///
/// A SwiftUI `GeometryEffect` driven from the app's display link costs a SwiftUI
/// graph update in the app for every frame of the never-ending zoom/pan and, with
/// ProMotion, up to 120 Hz of full-screen recomposition and Liquid Glass re-sampling
/// (issue #28 on iPhone; on the Mac it was about half of the Songs page's idle CPU,
/// see `.agents/platforms/apple/architecture.md`, Performance).
/// Here the motion and crossfade are discrete `CAKeyframeAnimation`s sampled at
/// `CarouselSlotPlan.preferredFramesPerSecond`, which the render server plays
/// without waking the app, with a matching frame-rate range.
struct CarouselSlotLayer {
    let image: CGImage
    let layer: ArtworkBackdropState.Layer
    let isActive: Bool
    let lightness: Double
    let animate: Bool
}

#if os(iOS)
extension CarouselSlotLayer: UIViewRepresentable {
    /// Create the hosting view.
    ///
    /// - Parameter context: Representable context.
    /// - Returns: An empty slot view, configured in `updateUIView`.
    func makeUIView(context: Context) -> CarouselSlotView {
        CarouselSlotView()
    }

    /// Apply new inputs; re-plans animations only when timing changed.
    ///
    /// - Parameters:
    ///   - view: Slot view.
    ///   - context: Representable context.
    func updateUIView(_ view: CarouselSlotView, context: Context) {
        view.apply(image: image, layer: layer, isActive: isActive,
                   lightness: lightness, animate: animate)
    }
}
#elseif os(macOS)
extension CarouselSlotLayer: NSViewRepresentable {
    /// Create the hosting view.
    ///
    /// - Parameter context: Representable context.
    /// - Returns: An empty slot view, configured in `updateNSView`.
    func makeNSView(context: Context) -> CarouselSlotView {
        CarouselSlotView()
    }

    /// Apply new inputs; re-plans animations only when timing changed.
    ///
    /// - Parameters:
    ///   - view: Slot view.
    ///   - context: Representable context.
    func updateNSView(_ view: CarouselSlotView, context: Context) {
        view.apply(image: image, layer: layer, isActive: isActive,
                   lightness: lightness, animate: animate)
    }
}
#endif

/// Platform host of one slot: the pre-dimmed cover (aspect-fill, transformed).
final class CarouselSlotView: PlatformLayerHostView {
    private let imageLayer = CALayer()
    private var artworkID: ObjectIdentifier?
    private var appliedLightness: Double?
    #if os(iOS)
    private weak var artworkSource: CGImage?
    private var appliedPixelSize: (width: Int, height: Int)?
    private var artworkTask: Task<Void, Never>?
    private var fadeCompletion: ArtworkFadeCompletion?
    /// Called after an asynchronous bitmap finishes; the host can then stop painting
    /// an opaque fallback beneath it.
    var onArtworkReady: (() -> Void)?
    /// Called at the render-server endpoint of the active slot's crossfade.
    var onFadeFinished: (() -> Void)?
    #endif
    private var key: CarouselSlotKey?
    private var timing: ArtworkBackdropState.Layer?
    private var active = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageLayer.contentsGravity = .resizeAspectFill
        #if os(iOS)
        imageLayer.contentsGravity = .resize
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = true
        layer.addSublayer(imageLayer)
        #elseif os(macOS)
        wantsLayer = true
        setAccessibilityElement(false)
        layer?.masksToBounds = true
        layer?.addSublayer(imageLayer)
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    #if os(iOS)
    deinit {
        artworkTask?.cancel()
    }
    #endif

    // MARK: - Layout

    #if os(iOS)
    override func layoutSubviews() {
        super.layoutSubviews()
        layoutSlot()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // The render server may drop animations while detached; rejoin the clock.
        if window != nil { replan() }
    }
    #elseif os(macOS)
    override func layout() {
        super.layout()
        layoutSlot()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The render server may drop animations while detached; rejoin the clock.
        if window != nil { replan() }
    }

    /// Decorative: never a click target.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif

    /// Size the layers to the view without disturbing a running transform.
    private func layoutSlot() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Bounds + position (not frame) so the running transform stays valid.
        imageLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        imageLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
        #if os(iOS)
        if let artworkSource {
            let pixels = artworkPixelSize()
            if appliedPixelSize?.width != pixels.width
                || appliedPixelSize?.height != pixels.height {
                appliedPixelSize = pixels
                prepareArtwork(
                    artworkSource, lightness: appliedLightness ?? 1,
                    pixelWidth: pixels.width, pixelHeight: pixels.height
                )
            }
        }
        #endif
    }

    // MARK: - Configuration

    /// Show a slot and (re)start its animations when its timing changed.
    ///
    /// - Parameters:
    ///   - image: Decoded cover.
    ///   - layer: Slot timing.
    ///   - isActive: Whether this is the top (fading-in) slot.
    ///   - lightness: Remaining brightness after dimming.
    ///   - animate: Whether the owning page may animate.
    ///   - painted: Whether the slot participates in the current paint.
    func apply(
        image: CGImage, layer: ArtworkBackdropState.Layer, isActive: Bool,
        lightness: Double, animate: Bool, painted: Bool = true
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        #if os(iOS)
        isHidden = !painted
        #endif
        #if os(macOS)
        // AppKit composites the black dimming layer so that it reads about twice as
        // bright as SwiftUI's `colorMultiply` (measured on the Songs page), so the
        // Mac multiplies the pixels once per cover instead.
        if artworkID != ObjectIdentifier(image) || appliedLightness != lightness {
            artworkID = ObjectIdentifier(image)
            appliedLightness = lightness
            imageLayer.contents = DimmedArtwork.image(image, lightness: lightness)
        }
        #else
        artworkSource = image
        if imageLayer.contents == nil { imageLayer.isOpaque = false }
        let pixels = artworkPixelSize()
        if artworkID != ObjectIdentifier(image) || appliedLightness != lightness
            || appliedPixelSize?.width != pixels.width
            || appliedPixelSize?.height != pixels.height {
            artworkID = ObjectIdentifier(image)
            appliedLightness = lightness
            appliedPixelSize = pixels
            prepareArtwork(
                image, lightness: lightness,
                pixelWidth: pixels.width, pixelHeight: pixels.height
            )
        }
        #endif
        CATransaction.commit()
        let next = CarouselSlotKey(image: image, layer: layer, isActive: isActive, animate: animate)
        timing = layer
        active = isActive
        guard next != key else { return }
        key = next
        replan()
    }

    /// Jump to the shared clock's current values, then let Core Animation play
    /// the remainder.
    private func replan() {
        guard let timing, let key else { return }
        let plan = CarouselSlotPlan(
            layer: timing, isActive: active, animate: key.animate && window != nil, now: Date()
        )
        let mediaNow = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.removeAllAnimations()
        #if os(iOS)
        fadeCompletion = nil
        #endif
        if let motion = plan.motion {
            imageLayer.transform = motion.to.transform
            let animation = CAKeyframeAnimation(keyPath: "transform")
            animation.values = CarouselSlotPlan.motionKeyframes(
                motion.preset, duration: motion.duration
            ).map { NSValue(caTransform3D: $0.transform) }
            Self.schedule(
                animation, duration: motion.duration, elapsed: motion.elapsed, at: mediaNow
            )
            imageLayer.add(animation, forKey: "motion")
        } else {
            imageLayer.transform = plan.pose.transform
        }
        if let fade = plan.fade {
            imageLayer.opacity = 1
            let animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.values = CarouselSlotPlan.fadeKeyframes(duration: fade.duration)
                .map { NSNumber(value: $0) }
            Self.schedule(
                animation, duration: fade.duration, elapsed: fade.elapsed, at: mediaNow
            )
            #if os(iOS)
            let completion = ArtworkFadeCompletion { [weak self] in
                self?.onFadeFinished?()
            }
            fadeCompletion = completion
            animation.delegate = completion
            #endif
            imageLayer.add(animation, forKey: "fade")
        } else {
            imageLayer.opacity = Float(plan.opacity)
        }
        CATransaction.commit()
    }

    #if os(iOS)
    /// Prepare one opaque, pre-dimmed bitmap without blocking the current frame.
    ///
    /// The old dimmed image remains installed while a contrast change renders, so
    /// a setting transition does not expose either undimmed or missing artwork.
    ///
    /// - Parameters:
    ///   - source: Newly decoded cover.
    ///   - lightness: Remaining brightness after dimming.
    ///   - pixelWidth: Opaque output width.
    ///   - pixelHeight: Opaque output height.
    private func prepareArtwork(
        _ source: CGImage, lightness: Double, pixelWidth: Int, pixelHeight: Int
    ) {
        artworkTask?.cancel()
        let id = ObjectIdentifier(source)
        let background = BrandUIColors.appBackground.cgColor
        if let cached = DimmedArtwork.cachedImage(
            source, lightness: lightness, background: background,
            pixelWidth: pixelWidth, pixelHeight: pixelHeight
        ) {
            installArtwork(
                cached, sourceID: id, lightness: lightness,
                pixelWidth: pixelWidth, pixelHeight: pixelHeight
            )
            return
        }
        artworkTask = Task(priority: .userInitiated) { [weak self] in
            guard let dimmed = await DimmedArtwork.preparedImage(
                source, lightness: lightness, background: background,
                pixelWidth: pixelWidth, pixelHeight: pixelHeight
            ) else { return }
            guard let self, !Task.isCancelled,
                  self.artworkID == id, self.appliedLightness == lightness,
                  self.appliedPixelSize?.width == pixelWidth,
                  self.appliedPixelSize?.height == pixelHeight else { return }
            self.installArtwork(
                dimmed, sourceID: id, lightness: lightness,
                pixelWidth: pixelWidth, pixelHeight: pixelHeight
            )
        }
    }

    /// Install a completed opaque bitmap and notify the host.
    ///
    /// - Parameters:
    ///   - image: Opaque pre-dimmed result.
    ///   - sourceID: Identity of the source requested for this slot.
    ///   - lightness: Requested remaining brightness.
    ///   - pixelWidth: Requested output width.
    ///   - pixelHeight: Requested output height.
    private func installArtwork(
        _ image: CGImage, sourceID: ObjectIdentifier, lightness: Double,
        pixelWidth: Int, pixelHeight: Int
    ) {
        guard artworkID == sourceID, appliedLightness == lightness,
              appliedPixelSize?.width == pixelWidth,
              appliedPixelSize?.height == pixelHeight else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image
        imageLayer.isOpaque = true
        CATransaction.commit()
        onArtworkReady?()
    }

    /// Whether this slot has a completed opaque bitmap ready to cover the fallback.
    var hasOpaqueArtwork: Bool { imageLayer.contents != nil && imageLayer.isOpaque }

    /// Display-sized pixels for an opaque backdrop image.
    private func artworkPixelSize() -> (width: Int, height: Int) {
        let scale = window?.screen.scale ?? UIScreen.main.scale
        return (
            max(1, Int((bounds.width * scale).rounded())),
            max(1, Int((bounds.height * scale).rounded()))
        )
    }
    #endif

    /// Play pre-sampled keyframes as discrete steps on the shared clock, capped
    /// at `CarouselSlotPlan.preferredFramesPerSecond` (ProMotion would otherwise
    /// run a decorative layer at 120 Hz).
    ///
    /// - Parameters:
    ///   - animation: Keyframe animation with its values set.
    ///   - duration: Full animation length in seconds.
    ///   - elapsed: Seconds already played (negative to start later).
    ///   - mediaNow: Current `CACurrentMediaTime()`.
    private static func schedule(
        _ animation: CAKeyframeAnimation, duration: TimeInterval,
        elapsed: TimeInterval, at mediaNow: CFTimeInterval
    ) {
        animation.calculationMode = .discrete
        animation.duration = duration
        animation.beginTime = DecorationFrameClock.beginTime(mediaNow - elapsed)
        animation.fillMode = .backwards
        let fps = CarouselSlotPlan.preferredFramesPerSecond
        animation.preferredFrameRateRange = CAFrameRateRange(
            minimum: 15, maximum: fps, preferred: fps
        )
    }
}

#if os(iOS)
/// A single Core Animation endpoint callback, not a timer or display link.
@MainActor
final class ArtworkFadeCompletion: NSObject, @preconcurrency CAAnimationDelegate {
    private var completion: (() -> Void)?

    /// Create one endpoint callback.
    ///
    /// - Parameter completion: Host update to run if the animation finishes.
    init(_ completion: @escaping () -> Void) {
        self.completion = completion
    }

    /// Report a completed render-server fade.
    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        guard flag else { return }
        let completion = self.completion
        self.completion = nil
        completion?()
    }
}
#endif

// MARK: - Pre-dimmed artwork

/// Covers multiplied by the backdrop's gray once, shared by every mirror.
///
/// Exactly SwiftUI's `colorMultiply(gray)` over opaque art, computed once per cover
/// (every five seconds at most) instead of per frame.
@MainActor
enum DimmedArtwork {
    private struct RenderKey: Hashable {
        let source: ObjectIdentifier
        let lightness: Double
        let width: Int
        let height: Int
    }

    private final class Entry {
        weak var source: CGImage?
        let lightness: Double
        let background: CGColor?
        let width: Int
        let height: Int
        let dimmed: CGImage

        init(
            source: CGImage, lightness: Double, background: CGColor?,
            width: Int, height: Int, dimmed: CGImage
        ) {
            self.source = source
            self.lightness = lightness
            self.background = background
            self.width = width
            self.height = height
            self.dimmed = dimmed
        }
    }

    /// Most recent results (the visible cover, the standby one and a fading one).
    private static var entries: [Entry] = []
    private static let capacity = 4
    private static var inFlight: [RenderKey: Task<CGImage?, Never>] = [:]
    nonisolated private static let renderQueue = DispatchQueue(
        label: "com.sfenton.festivalscoretracker.artwork-dimming",
        qos: .userInitiated
    )
    private static let log = Logger(
        subsystem: "com.sfenton.festivalscoretracker",
        category: "artwork-background-render"
    )

    /// The cover with every channel multiplied by `lightness`.
    ///
    /// - Parameters:
    ///   - source: Decoded, bounded cover.
    ///   - lightness: Remaining brightness in 0...1.
    ///   - background: Opaque color transparent source pixels should composite over.
    /// - Returns: The dimmed copy (the source itself when nothing dims or drawing fails).
    static func image(
        _ source: CGImage, lightness: Double, background: CGColor? = nil
    ) -> CGImage {
        guard lightness < 1 else { return source }
        if let hit = cachedImage(source, lightness: lightness, background: background) { return hit }
        guard let dimmed = render(
            source, lightness: lightness, background: background
        ) else { return source }
        return store(
            dimmed, for: source, lightness: lightness, background: background
        )
    }

    /// A completed cache hit, without retaining the source image.
    ///
    /// - Parameters:
    ///   - source: Decoded cover.
    ///   - lightness: Remaining brightness.
    ///   - background: Opaque compositing fallback, or nil for the Mac's original alpha output.
    ///   - pixelWidth: Optional output pixel width.
    ///   - pixelHeight: Optional output pixel height.
    /// - Returns: A prior dimmed result, if its source still exists.
    static func cachedImage(
        _ source: CGImage, lightness: Double, background: CGColor? = nil,
        pixelWidth: Int? = nil, pixelHeight: Int? = nil
    ) -> CGImage? {
        entries.removeAll { $0.source == nil }
        let width = pixelWidth ?? source.width
        let height = pixelHeight ?? source.height
        return entries.first(where: {
            $0.source === source && $0.lightness == lightness
                && $0.width == width && $0.height == height
                && Self.sameColor($0.background, background)
        })?.dimmed
    }

    /// Render an opaque iOS bitmap away from the main thread and cache it on return.
    ///
    /// - Parameters:
    ///   - source: Decoded cover.
    ///   - lightness: Remaining brightness.
    ///   - background: Opaque brand color beneath transparent source pixels.
    ///   - pixelWidth: Output pixel width.
    ///   - pixelHeight: Output pixel height.
    /// - Returns: The completed bitmap, or nil if Core Graphics could not allocate it.
    static func preparedImage(
        _ source: CGImage, lightness: Double, background: CGColor,
        pixelWidth: Int, pixelHeight: Int
    ) async -> CGImage? {
        if let hit = cachedImage(
            source, lightness: lightness, background: background,
            pixelWidth: pixelWidth, pixelHeight: pixelHeight
        ) {
            return hit
        }
        let key = RenderKey(
            source: ObjectIdentifier(source), lightness: lightness,
            width: pixelWidth, height: pixelHeight
        )
        let task = inFlight[key] ?? Task(priority: .userInitiated) {
            await Self.renderSerially(
                source, lightness: lightness, background: background,
                pixelWidth: pixelWidth, pixelHeight: pixelHeight
            )
        }
        inFlight[key] = task
        let dimmed = await task.value
        inFlight[key] = nil
        guard !Task.isCancelled else { return nil }
        guard let dimmed else {
            log.error(
                "Could not render \(source.width)x\(source.height) artwork for lightness \(lightness)"
            )
            return nil
        }
        return store(
            dimmed, for: source, lightness: lightness, background: background,
            pixelWidth: pixelWidth, pixelHeight: pixelHeight
        )
    }

    /// Render one full-screen bitmap at a time to cap transient memory.
    ///
    /// - Parameters:
    ///   - source: Decoded cover.
    ///   - lightness: Requested multiplier.
    ///   - background: Opaque compositing color.
    ///   - pixelWidth: Output pixel width.
    ///   - pixelHeight: Output pixel height.
    /// - Returns: The rendered bitmap, if allocation succeeds.
    private nonisolated static func renderSerially(
        _ source: CGImage, lightness: Double, background: CGColor,
        pixelWidth: Int, pixelHeight: Int
    ) async -> CGImage? {
        await withCheckedContinuation { continuation in
            renderQueue.async {
                continuation.resume(returning: render(
                    source, lightness: lightness, background: background,
                    pixelWidth: pixelWidth, pixelHeight: pixelHeight
                ))
            }
        }
    }

    /// Store one result in the four-cover MRU cache.
    ///
    /// - Parameters:
    ///   - dimmed: Completed bitmap.
    ///   - source: Source whose lifetime validates the weak cache key.
    ///   - lightness: Requested multiplier.
    ///   - background: Opaque compositing fallback.
    ///   - pixelWidth: Optional output width.
    ///   - pixelHeight: Optional output height.
    /// - Returns: `dimmed`.
    private static func store(
        _ dimmed: CGImage, for source: CGImage, lightness: Double,
        background: CGColor?, pixelWidth: Int? = nil, pixelHeight: Int? = nil
    ) -> CGImage {
        let width = pixelWidth ?? source.width
        let height = pixelHeight ?? source.height
        entries.removeAll {
            $0.source === source && $0.lightness == lightness
                && $0.width == width && $0.height == height
                && Self.sameColor($0.background, background)
        }
        entries.insert(
            Entry(
                source: source, lightness: lightness,
                background: background, width: width, height: height, dimmed: dimmed
            ),
            at: 0
        )
        if entries.count > capacity { entries.removeLast(entries.count - capacity) }
        return dimmed
    }

    /// Draw the cover, then multiply it by an opaque gray.
    ///
    /// - Parameters:
    ///   - source: Cover.
    ///   - lightness: Gray level.
    ///   - background: Opaque color to flatten over, or nil to preserve the Mac's
    ///     original alpha-capable output.
    ///   - pixelWidth: Optional display-sized output width.
    ///   - pixelHeight: Optional display-sized output height.
    /// - Returns: The multiplied bitmap, or nil when no context could be made.
    nonisolated static func render(
        _ source: CGImage, lightness: Double, background: CGColor? = nil,
        pixelWidth: Int? = nil, pixelHeight: Int? = nil
    ) -> CGImage? {
        let width = max(1, pixelWidth ?? source.width)
        let height = max(1, pixelHeight ?? source.height)
        let alpha = background == nil
            ? CGImageAlphaInfo.premultipliedFirst
            : CGImageAlphaInfo.noneSkipLast
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: alpha.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue
              ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        if let background {
            context.setFillColor(background)
            context.fill(rect)
        }
        let imageRect: CGRect
        if pixelWidth != nil || pixelHeight != nil {
            let scale = max(
                CGFloat(width) / CGFloat(source.width),
                CGFloat(height) / CGFloat(source.height)
            )
            let size = CGSize(
                width: CGFloat(source.width) * scale,
                height: CGFloat(source.height) * scale
            )
            imageRect = CGRect(
                x: (CGFloat(width) - size.width) / 2,
                y: (CGFloat(height) - size.height) / 2,
                width: size.width, height: size.height
            )
        } else {
            imageRect = rect
        }
        context.draw(source, in: imageRect)
        context.setBlendMode(.multiply)
        let value = min(max(lightness, 0), 1)
        context.setFillColor(
            CGColor(srgbRed: value, green: value, blue: value, alpha: 1)
        )
        context.fill(rect)
        return context.makeImage()
    }

    /// Compare two optional colors without retaining their object identity.
    ///
    /// - Parameters:
    ///   - lhs: First cache color.
    ///   - rhs: Second cache color.
    /// - Returns: Whether Core Foundation considers the colors equal.
    private static func sameColor(_ lhs: CGColor?, _ rhs: CGColor?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case let (first?, second?): CFEqual(first, second)
        default: false
        }
    }
}
