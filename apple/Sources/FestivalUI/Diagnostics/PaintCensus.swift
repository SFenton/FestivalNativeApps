#if DEBUG && os(iOS)
import CoreGraphics
import QuartzCore
import UIKit

// MARK: - Paint census

/// What one window asks the render server to paint, by kind, for the opt-in Debug perf
/// autorun (`FST_PERF_LAYER_CENSUS=1`).
///
/// A simulator cannot report GPU load, but it can report the work that causes it: how
/// much on-screen area is blended rather than opaque (overdraw), how much sits under a
/// system effect that re-samples the content behind it every frame (glass, blur, the
/// scroll-edge pocket), and how many layers need an off-screen pass (masks, rounded
/// clips of several sublayers, filters). Areas are in hundredths of the window's area,
/// so `blended_x100=350` means the blended layers add up to three and a half screens.
///
/// It is an estimate from the model layer tree: transforms other than translation are
/// ignored, and a layer under an opaque sibling still counts.
@MainActor
enum PaintCensus {
    /// What a painting layer belongs to.
    enum Kind: String, CaseIterable {
        /// A system visual effect: glass, blur or the scroll-edge pocket.
        case effect
        /// The shared album-art backdrop.
        case artwork
        /// A content card's translucent fill.
        case card
        /// A card's rim.
        case rim
        /// Text.
        case text
        /// An image view.
        case image
        /// Anything else that paints.
        case other
    }

    /// Totals from one walk.
    struct Snapshot: Equatable {
        /// Area of the measured window, in square points.
        var screenArea: Double = 0
        /// Blended on-screen area by kind, in square points.
        var blended: [Kind: Double] = [:]
        /// Opaque on-screen area by kind, in square points.
        var opaque: [Kind: Double] = [:]
        /// Painting layers by kind.
        var count: [Kind: Int] = [:]
        /// Views that host a system visual effect.
        var effectViews = 0
        /// On-screen area of those views, in square points.
        var effectArea: Double = 0
        /// Layers that re-sample what is behind them (class name contains `Backdrop`).
        var backdropLayers = 0
        /// On-screen area of those layers, in square points.
        var backdropArea: Double = 0
        /// Layers with a filter, a background filter or a compositing filter.
        var filtered = 0
        /// Layers that clip more than one painting sublayer to rounded corners.
        var roundedClipGroups = 0
        /// On-screen area of those clips, in square points.
        var roundedClipArea: Double = 0

        /// All blended area, in square points.
        var blendedTotal: Double { blended.values.reduce(0, +) }
    }

    /// Walks a window's layer tree once.
    ///
    /// - Parameter root: The window's layer.
    /// - Returns: Paint totals.
    static func snapshot(root: CALayer) -> Snapshot {
        var snapshot = Snapshot()
        let screen = root.bounds
        snapshot.screenArea = Double(screen.width * screen.height)

        func visit(_ layer: CALayer, clip: CGRect, opacity: CGFloat, inherited: Kind?) {
            guard !layer.isHidden, layer.opacity > 0.01, layer.bounds.width > 0, layer.bounds.height > 0 else { return }
            let frame = layer.convert(layer.bounds, to: root).intersection(clip)
            guard !frame.isNull, frame.width > 0, frame.height > 0 else { return }
            let area = Double(frame.width * frame.height)
            let effective = opacity * CGFloat(layer.opacity)
            let view = layer.delegate as? UIView
            let className = String(describing: type(of: layer))
            let viewName = view.map { String(describing: type(of: $0)) } ?? ""

            var kind = inherited
            if kind == nil, let view {
                if view is UIVisualEffectView || viewName.contains("Glass") || viewName.contains("Lens")
                    || viewName.contains("Pocket") || viewName.contains("Backdrop") {
                    kind = .effect
                    snapshot.effectViews += 1
                    snapshot.effectArea += area
                } else if view is UKBackgroundView {
                    kind = .artwork
                } else if view is UKRimView {
                    kind = .rim
                } else if let card = view.superview as? UKCardView, card.subviews.first === view {
                    kind = .card
                }
            }
            if className.contains("Backdrop") {
                snapshot.backdropLayers += 1
                snapshot.backdropArea += area
            }
            if !(layer.filters?.isEmpty ?? true) || !(layer.backgroundFilters?.isEmpty ?? true) || layer.compositingFilter != nil {
                snapshot.filtered += 1
            }

            let background = layer.backgroundColor.map { $0.alpha } ?? 0
            let border = layer.borderWidth > 0 ? (layer.borderColor.map { $0.alpha } ?? 0) : 0
            let shape = (layer as? CAShapeLayer).map { $0.fillColor != nil || $0.strokeColor != nil } ?? false
            let gradient = (layer as? CAGradientLayer).map { !($0.colors?.isEmpty ?? true) } ?? false
            let fills = layer.contents != nil || background > 0.003 || shape || gradient
                || className.contains("Backdrop")
            let paints = fills || border > 0.003
            if paints {
                // A layer that only draws a border fills its perimeter, not its bounds.
                let area = fills ? area : min(area, Double(2 * (frame.width + frame.height) * layer.borderWidth))
                let own: Kind
                if let kind {
                    own = kind
                } else if view is UILabel || viewName.contains("Label") {
                    own = .text
                } else if view is UIImageView {
                    own = .image
                } else {
                    own = .other
                }
                let solid = effective > 0.999 && layer.cornerRadius == 0 && layer.mask == nil
                    && (layer.isOpaque || (background > 0.999 && layer.contents == nil))
                snapshot.count[own, default: 0] += 1
                if solid {
                    snapshot.opaque[own, default: 0] += area
                } else {
                    snapshot.blended[own, default: 0] += area
                }
            }

            let children = layer.sublayers ?? []
            if layer.masksToBounds, layer.cornerRadius > 0 {
                let painting = children.filter {
                    !$0.isHidden && ($0.contents != nil || ($0.backgroundColor?.alpha ?? 0) > 0.003 || !($0.sublayers?.isEmpty ?? true))
                }
                if painting.count > 1 {
                    snapshot.roundedClipGroups += 1
                    snapshot.roundedClipArea += area
                }
            }
            let nextClip = layer.masksToBounds ? frame : clip
            for child in children {
                visit(child, clip: nextClip, opacity: effective, inherited: kind)
            }
        }

        visit(root, clip: screen, opacity: 1, inherited: nil)
        return snapshot
    }

    /// Lists every layer that hosts or is a system effect, for `FST_PERF_PAINT_DUMP`.
    ///
    /// - Parameter root: The window's layer.
    /// - Returns: One tab-separated line per layer: layer class, on-screen frame, share of
    ///   the window in hundredths, and the chain of owning view classes up to the window.
    static func effectReport(root: CALayer) -> [String] {
        var lines: [String] = []
        let screen = root.bounds
        let screenArea = max(Double(screen.width * screen.height), 1)

        func chain(_ layer: CALayer) -> String {
            var names: [String] = []
            var current: CALayer? = layer
            while let item = current, names.count < 7 {
                if let view = item.delegate as? UIView { names.append(String(describing: type(of: view))) }
                current = item.superlayer
            }
            return names.joined(separator: " < ")
        }

        func visit(_ layer: CALayer, clip: CGRect) {
            guard !layer.isHidden, layer.opacity > 0.01, layer.bounds.width > 0, layer.bounds.height > 0 else { return }
            let frame = layer.convert(layer.bounds, to: root).intersection(clip)
            guard !frame.isNull, frame.width > 0, frame.height > 0 else { return }
            let className = String(describing: type(of: layer))
            let viewName = (layer.delegate as? UIView).map { String(describing: type(of: $0)) } ?? ""
            let filtered = !(layer.filters?.isEmpty ?? true) || !(layer.backgroundFilters?.isEmpty ?? true)
                || layer.compositingFilter != nil
            if className.contains("Backdrop") || filtered || viewName.contains("Glass") || viewName.contains("Lens")
                || viewName.contains("Pocket") || layer.delegate is UIVisualEffectView {
                let share = Int((100 * Double(frame.width * frame.height) / screenArea).rounded())
                let rect = String(
                    format: "%.0f,%.0f %.0fx%.0f", frame.minX, frame.minY, frame.width, frame.height
                )
                lines.append("\(className)\t\(rect)\t\(share)\t\(filtered ? "filtered" : "-")\t\(chain(layer))")
            }
            let nextClip = layer.masksToBounds ? frame : clip
            for child in layer.sublayers ?? [] { visit(child, clip: nextClip) }
        }

        visit(root, clip: screen)
        return lines
    }

    /// Formats a snapshot as numeric-only `key=value` pairs for `FSTPERF`.
    ///
    /// - Parameter root: The window's layer.
    /// - Returns: Paint fields, areas in hundredths of the window's area.
    static func summary(root: CALayer) -> String {
        let value = snapshot(root: root)
        let screen = max(value.screenArea, 1)
        func share(_ area: Double) -> String { String(Int((100 * area / screen).rounded())) }
        var fields = [
            "paint_blended_x100=\(share(value.blendedTotal))",
            "paint_opaque_x100=\(share(value.opaque.values.reduce(0, +)))",
            "paint_effect_views=\(value.effectViews)",
            "paint_effect_view_x100=\(share(value.effectArea))",
            "paint_backdrop_layers=\(value.backdropLayers)",
            "paint_backdrop_x100=\(share(value.backdropArea))",
            "paint_filtered=\(value.filtered)",
            "paint_rounded_clips=\(value.roundedClipGroups)",
            "paint_rounded_clip_x100=\(share(value.roundedClipArea))",
        ]
        for kind in Kind.allCases {
            fields.append("paint_\(kind.rawValue)_n=\(value.count[kind, default: 0])")
            fields.append("paint_\(kind.rawValue)_blended_x100=\(share(value.blended[kind, default: 0]))")
        }
        return fields.joined(separator: " ")
    }
}
#endif
