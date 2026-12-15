import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import FestivalUI
#if os(iOS)
import QuartzCore
import UIKit
#endif

// MARK: - Shared Shop pulse clock

/// Every pulse derives its phase from wall time, so rows created at different
/// moments pulse in lockstep.
@Test func shopPulseClockPhaseIsSharedWallTime() {
    let date = Date(timeIntervalSinceReferenceDate: 1001.25)
    #expect(ShopPulseClock.elapsed(period: 2, at: date) == 1.25)
    #expect(ShopPulseClock.elapsed(period: 3, at: date) == 2.25)
    #expect(ShopPulseClock.elapsed(period: 0, at: date) == 0)
    let before = Date(timeIntervalSinceReferenceDate: -0.5)
    #expect(ShopPulseClock.elapsed(period: 2, at: before) == 1.5)
}

/// Distinct planning instants join one 30 fps media-time grid without changing their values.
@Test func decorationBeginsOnOneThirtyFpsGrid() {
    let planned = [100.011, 100.014]
    let aligned = planned.map(DecorationFrameClock.beginTime)
    #expect(planned == [100.011, 100.014])
    #expect(aligned[0] == aligned[1])
    for index in planned.indices {
        let steps = aligned[index] / DecorationFrameClock.frameDuration
        #expect(abs(steps.rounded() - steps) < 1e-9)
        #expect(abs(aligned[index] - planned[index]) < DecorationFrameClock.frameDuration)
    }
}

/// The row border keyframes reproduce the former 30 fps `TimelineView` curve.
@Test func shopPulseKeyframesSampleTheRowCurveAt30fps() {
    let frames = ShopPulseClock.keyframes(period: ShopRowPulseBorder.period) {
        ShopRowPulseBorder.opacity(at: $0, animating: true)
    }
    #expect(frames.count == 61)
    #expect(frames.first == 0)
    #expect(abs(frames[30] - ShopRowPulseBorder.peak) < 1e-9)
    #expect(abs(frames[60]) < 1e-9)
    let breathe = ShopPulseClock.keyframes(period: ShopStatusTone.period) {
        ShopStatusBreathe.intensity(at: $0, animating: true) * ShopStatusTone.peakOpacity
    }
    #expect(breathe.count == 91)
    #expect(abs(breathe[45] - ShopStatusTone.peakOpacity) < 1e-9)
    for (period, samples) in [
        (ShopRowPulseBorder.period, frames.count),
        (ShopStatusTone.period, breathe.count),
        (CarouselSlotPlan.motionDuration, CarouselSlotPlan.keyframeFractions(duration: CarouselSlotPlan.motionDuration).count),
        (CarouselSlotPlan.fadeDuration, CarouselSlotPlan.keyframeFractions(duration: CarouselSlotPlan.fadeDuration).count),
    ] {
        #expect(abs(period / Double(samples - 1) - DecorationFrameClock.frameDuration) < 1e-9)
    }
}

/// A centred stroke's outer edge sits half a line outside the frame, as SwiftUI's
/// `RoundedRectangle.stroke(lineWidth:)`; a disc is the centred circle of the short side.
@Test func shopPulseShapeGeometryMatchesSwiftUIShapes() {
    let stroke = ShopPulseShape.roundedStroke(cornerRadius: 12, lineWidth: 2)
        .geometry(in: CGSize(width: 300, height: 80))
    #expect(stroke.frame == CGRect(x: -1, y: -1, width: 302, height: 82))
    #expect(stroke.cornerRadius == 13)
    #expect(stroke.borderWidth == 2)
    let disc = ShopPulseShape.disc.geometry(in: CGSize(width: 40, height: 34))
    #expect(disc.frame == CGRect(x: 3, y: 0, width: 34, height: 34))
    #expect(disc.cornerRadius == 17)
    #expect(disc.borderWidth == 0)
}

// MARK: - Marquee track

/// One cycle holds, scrolls linearly, holds, then jumps back (web `marqueeScroll`).
@Test func marqueeTrackCycleKeepsTheWebTiming() {
    #expect(MarqueeTrackLayer.keyTimes == [0, 0.05, 0.95, 1])
    #expect(MarqueeTrackLayer.offsets(distance: 120) == [0, 0, -120, -120])
}

/// The track bitmap is drawn at the display scale and sized in points.
@MainActor
@Test func marqueeTrackRendersAtDisplayScale() throws {
    var environment = EnvironmentValuesProbe.base
    environment.displayScale = 2
    let track = MarqueeTrackLayer(
        track: AnyView(Text("Long title").fixedSize()), renderKey: AnyHashable(1),
        gap: 28, cycleDuration: 8, syncGroup: nil
    )
    let rendered = try #require(track.render(in: environment))
    #expect(rendered.image.width == Int((rendered.size.width * 2).rounded()))
    #expect(rendered.size.width > 20)
    #expect(rendered.size.height > 5)
}

/// Default environment for render tests.
enum EnvironmentValuesProbe {
    static var base: EnvironmentValues { EnvironmentValues() }
}

#if os(iOS)
// MARK: - iOS pre-dimmed backdrop

/// A source-over black Core Animation stack and its pre-dimmed bitmap agree in
/// the same sRGB context, including transparent source pixels over the brand fill.
@MainActor
@Test func iOSDimmedArtworkMatchesCoreAnimationCompositeWithinOneLevel() throws {
    let sourceSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let sourceContext = try #require(CGContext(
        data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
        space: sourceSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue
    ))
    sourceContext.setFillColor(CGColor(
        srgbRed: 0.84, green: 0.38, blue: 0.18, alpha: 0.62
    ))
    sourceContext.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
    let source = try #require(sourceContext.makeImage())
    let background = CGColor(srgbRed: 0.12, green: 0.09, blue: 0.18, alpha: 1)
    let lightness = 0.3
    let baked = try #require(DimmedArtwork.render(
        source, lightness: lightness, background: background
    ))

    #expect(baked.alphaInfo == .none
        || baked.alphaInfo == .noneSkipFirst
        || baked.alphaInfo == .noneSkipLast)

    let referenceLayer = CALayer()
    referenceLayer.frame = CGRect(x: 0, y: 0, width: 4, height: 4)
    referenceLayer.backgroundColor = background
    let imageLayer = CALayer()
    imageLayer.frame = referenceLayer.bounds
    imageLayer.contents = source
    let dimLayer = CALayer()
    dimLayer.frame = referenceLayer.bounds
    dimLayer.backgroundColor = CGColor(gray: 0, alpha: 1)
    dimLayer.opacity = Float(1 - lightness)
    referenceLayer.addSublayer(imageLayer)
    referenceLayer.addSublayer(dimLayer)

    let reference = try #require(renderLayer(referenceLayer))
    let bakedPixels = readPixels(baked)
    let referencePixels = readPixels(reference)
    let delta = zip(bakedPixels, referencePixels).map {
        abs(Int($0) - Int($1))
    }.max() ?? 0
    #expect(delta <= 1, "baked and Core Animation pixels differ by \(delta)")
}

/// The carousel hosts one opaque image layer and hides only the outgoing slot.
@MainActor
@Test func iOSCarouselSlotUsesOneOpaqueLayerAndPaintsOnlyTheFade() async throws {
    let image = try #require(solidImage(red: 0.84, green: 0.42, blue: 0.2, alpha: 1))
    let slot = CarouselSlotView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
    let start = Date(timeIntervalSinceReferenceDate: 1_000)
    let outgoing = ArtworkBackdropState.Layer(
        id: 0, image: image, visible: false, moving: true,
        motion: ArtworkMotionPreset.all[0], motionStart: start
    )
    let active = ArtworkBackdropState.Layer(
        id: 1, image: image, visible: true, moving: true,
        motion: ArtworkMotionPreset.all[1], fadeStart: start, motionStart: start
    )

    let during = CarouselSlotPlan.shouldPaint(
        outgoing, isActive: false, activeLayer: active,
        coveredByOpaqueLayer: false, now: start.addingTimeInterval(0.5)
    )
    #expect(during)
    slot.apply(
        image: image, layer: outgoing, isActive: false, lightness: 0.3,
        animate: true, painted: during
    )
    #expect(!slot.isHidden)

    let ready = try #require(await waitForLayerContents(slot.layer))
    #expect(ready.alphaInfo == .none
        || ready.alphaInfo == .noneSkipFirst
        || ready.alphaInfo == .noneSkipLast)
    #expect(slot.layer.sublayers?.count == 1)
    #expect(slot.layer.sublayers?.first?.isOpaque == true)
    // The bitmap keeps the cover's size; the layer scales it to fill, so a resize
    // needs no new render and a full-screen copy is never held.
    #expect(ready.width == image.width && ready.height == image.height)
    #expect(slot.layer.sublayers?.first?.contentsGravity == .resizeAspectFill)
    #expect(!slot.isAccessibilityElement && !slot.isUserInteractionEnabled)

    let after = CarouselSlotPlan.shouldPaint(
        outgoing, isActive: false, activeLayer: active,
        coveredByOpaqueLayer: false, now: start.addingTimeInterval(1.1)
    )
    #expect(!after)
    slot.apply(
        image: image, layer: outgoing, isActive: false, lightness: 0.3,
        animate: true, painted: after
    )
    #expect(slot.isHidden)
    #expect(!CarouselSlotPlan.shouldPaint(
        outgoing, isActive: false, activeLayer: active,
        coveredByOpaqueLayer: true, now: start.addingTimeInterval(0.5)
    ))

    let held = SongOverlay(raw: "fixture-cover", image: image, start: start)
    let cover = CoverLayer(overlay: held, exit: nil)
    #expect(cover.blocksCarousel(at: start.addingTimeInterval(1)))
    let exiting = ExitingOverlay(
        overlay: held, start: start.addingTimeInterval(1)
    )
    #expect(!CoverLayer(
        overlay: exiting.overlay, exit: exiting
    ).blocksCarousel(at: start.addingTimeInterval(1)))
}

/// Increase Contrast atomically replaces the slot's pre-dimmed bitmap.
@MainActor
@Test func iOSContrastChangeReplacesSlotBitmapWithoutClearingIt() async throws {
    let image = try #require(solidImage(red: 0.84, green: 0.42, blue: 0.2, alpha: 1))
    let slot = CarouselSlotView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
    let layer = ArtworkBackdropState.Layer(id: 0, image: image, visible: true)
    slot.apply(
        image: image, layer: layer, isActive: true, lightness: 0.3,
        animate: false
    )
    let regular = try #require(await waitForLayerContents(slot.layer))

    slot.apply(
        image: image, layer: layer, isActive: true, lightness: 0.18,
        animate: false
    )
    let displayed = slot.layer.sublayers?.first?.contents as! CGImage
    #expect(displayed === regular)
    let contrast = try #require(await waitForDifferentLayerContents(
        slot.layer, from: regular
    ))
    #expect(contrast !== regular)
}

/// The focused song cover uses the same single opaque bitmap layer.
@MainActor
@Test func iOSSongCoverUsesOneOpaqueLayer() async throws {
    let image = try #require(solidImage(red: 0.84, green: 0.42, blue: 0.2, alpha: 1))
    let overlay = SongOverlay(
        raw: "fixture-cover", image: image,
        start: Date().addingTimeInterval(-1)
    )
    let cover = UKCoverLayerView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
    cover.apply(
        layer: CoverLayer(overlay: overlay, exit: nil), lightness: 0.3,
        animate: false
    )
    _ = try #require(await waitForLayerContents(cover.layer))
    #expect(cover.layer.sublayers?.count == 1)
    #expect(cover.layer.sublayers?.first?.isOpaque == true)
    #expect(!cover.isAccessibilityElement && !cover.isUserInteractionEnabled)
}

@Suite struct SongCoverFadeTests {
    /// A completed reveal remains visible when Core Animation removes its fade.
    @MainActor
    @Test func keepsFadeTargetInModelLayer() async throws {
        let image = try #require(solidImage(red: 0.84, green: 0.42, blue: 0.2, alpha: 1))
        let overlay = SongOverlay(raw: "fixture-cover", image: image, start: .now)
        let cover = UKCoverLayerView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        cover.apply(layer: CoverLayer(overlay: overlay, exit: nil), lightness: 0.3, animate: true)
        _ = try #require(await waitForLayerContents(cover.layer))
        let layer = try #require(cover.layer.sublayers?.first)
        #expect(layer.opacity == 1)
    }
}

/// Foreground resume restores animations stripped without changing the shared state key.
#if os(iOS)
@MainActor
@Test func iOSBackdropSlotReattachesStrippedAnimations() async throws {
    let image = try #require(solidImage(red: 0.6, green: 0.3, blue: 0.2, alpha: 1))
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
    let slot = CarouselSlotView(frame: window.bounds)
    window.addSubview(slot)
    let now = Date()
    let layer = ArtworkBackdropState.Layer(
        id: 0, image: image, visible: true, moving: true,
        motion: ArtworkMotionPreset.all[0],
        fadeStart: now, fadeFraction: 0, fadeStyle: .carousel,
        motionStart: now, motionFraction: 0
    )
    slot.apply(
        image: image, layer: layer, isActive: true,
        lightness: 0.3, animate: true
    )
    _ = try #require(await waitForLayerContents(slot.layer))
    let imageLayer = try #require(slot.layer.sublayers?.first)
    imageLayer.removeAllAnimations()
    #expect(imageLayer.animationKeys()?.isEmpty != false)

    slot.reattachAnimations()
    #expect(Set(imageLayer.animationKeys() ?? []).contains("motion"))
    #expect(Set(imageLayer.animationKeys() ?? []).contains("fade"))
}
#endif

/// Make a synthetic opaque or translucent fixture image.
@MainActor
private func solidImage(
    red: Double, green: Double, blue: Double, alpha: Double
) -> CGImage? {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue
    )
    context?.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha))
    context?.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
    return context?.makeImage()
}

/// Render a Core Animation layer stack into a synthetic reference bitmap.
@MainActor
private func renderLayer(_ layer: CALayer) -> CGImage? {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil, width: Int(layer.bounds.width), height: Int(layer.bounds.height),
        bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue
    )
    layer.render(in: context!)
    return context?.makeImage()
}

/// Read rendered channels into a layout-independent byte array.
private func readPixels(_ image: CGImage) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let context = CGContext(
        data: &bytes, width: image.width, height: image.height,
        bitsPerComponent: 8, bytesPerRow: image.width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue
    )
    context?.draw(image, in: CGRect(
        x: 0, y: 0, width: image.width, height: image.height
    ))
    return bytes
}

/// Wait for an asynchronous iOS artwork render without relying on wall-clock timing.
@MainActor
private func waitForLayerContents(_ root: CALayer) async -> CGImage? {
    for _ in 0..<200 {
        if let contents = root.sublayers?.first?.contents {
            return (contents as! CGImage)
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return nil
}

/// Wait for a contrast render to replace an earlier bitmap.
@MainActor
private func waitForDifferentLayerContents(
    _ root: CALayer, from previous: CGImage
) async -> CGImage? {
    for _ in 0..<200 {
        if let contents = root.sublayers?.first?.contents {
            let image = (contents as! CGImage)
            if image !== previous { return image }
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return nil
}
#endif

#if os(macOS)
// MARK: - Mac pre-dimmed artwork

/// The Mac multiplies cover pixels once instead of overlaying translucent black.
@MainActor
@Test func dimmedArtworkMultipliesEveryChannel() throws {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(
        data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    ))
    context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
    let white = try #require(context.makeImage())
    let dimmed = DimmedArtwork.image(white, lightness: 0.3)
    #expect(dimmed !== white)
    #expect(DimmedArtwork.image(white, lightness: 0.3) === dimmed)
    #expect(DimmedArtwork.image(white, lightness: 1) === white)
    let data = try #require(dimmed.dataProvider?.data as Data?)
    // BGRA little-endian: blue channel of the first pixel ≈ 0.3 × 255.
    #expect(abs(Int(data[0]) - 77) <= 1)
}
#endif
