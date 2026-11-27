#if DEBUG && os(iOS)
import CoreGraphics
import QuartzCore
import UIKit

// MARK: - Layer census

/// A point-in-time count of the render tree for the opt-in Debug perf autorun.
@MainActor
enum LayerTreeCensus {
    /// Numeric fields captured from one layer-tree walk.
    struct Snapshot: Equatable {
        var total = 0
        var visible = 0
        var masks = 0
        var maskedArea: Double = 0
        var rasterized = 0
        var groupOpacity = 0
        var shadowsWithoutPath = 0
        var runningAnimations = 0
        var rimMasks = 0
        var rimMaskedArea: Double = 0
    }

    /// Walks a layer tree, including masks, once.
    ///
    /// - Parameter root: Root of the measured tree.
    /// - Returns: Numeric census fields.
    static func snapshot(root: CALayer) -> Snapshot {
        var snapshot = Snapshot()
        var visited = Set<ObjectIdentifier>()

        func visit(_ layer: CALayer, inheritedVisibility: Bool, inRim: Bool) {
            let id = ObjectIdentifier(layer)
            guard visited.insert(id).inserted else { return }
            let rim = inRim || layer.delegate is UKRimView
            let visible = inheritedVisibility && !layer.isHidden
                && layer.opacity > 0.01 && layer.bounds.width > 0 && layer.bounds.height > 0
            snapshot.total += 1
            if visible { snapshot.visible += 1 }
            let maskLayer = layer.mask
            if let mask = maskLayer {
                snapshot.masks += 1
                let area = Double(max(0, layer.bounds.width) * max(0, layer.bounds.height))
                snapshot.maskedArea += area
                if rim {
                    snapshot.rimMasks += 1
                    snapshot.rimMaskedArea += area
                }
                visit(mask, inheritedVisibility: visible, inRim: rim)
            }
            if layer.shouldRasterize { snapshot.rasterized += 1 }
            if layer.opacity < 0.999, !(layer.sublayers?.isEmpty ?? true) { snapshot.groupOpacity += 1 }
            if layer.shadowOpacity > 0, layer.shadowPath == nil { snapshot.shadowsWithoutPath += 1 }
            if !(layer.animationKeys()?.isEmpty ?? true) { snapshot.runningAnimations += 1 }
            for child in layer.sublayers ?? [] {
                visit(child, inheritedVisibility: visible, inRim: rim)
            }
        }

        visit(root, inheritedVisibility: true, inRim: false)
        return snapshot
    }

    /// Formats a snapshot as numeric-only `key=value` pairs for `FSTPERF`.
    ///
    /// - Parameter root: Root of the key window's measured tree.
    /// - Returns: Census fields.
    static func summary(root: CALayer) -> String {
        let value = snapshot(root: root)
        return [
            "layers_total=\(value.total)",
            "layers_visible=\(value.visible)",
            "layers_masked=\(value.masks)",
            "masked_area_pt2=\(String(format: "%.1f", value.maskedArea))",
            "layers_rasterized=\(value.rasterized)",
            "layers_group_opacity=\(value.groupOpacity)",
            "layers_shadow_no_path=\(value.shadowsWithoutPath)",
            "layers_animating=\(value.runningAnimations)",
            "rim_masks=\(value.rimMasks)",
            "rim_masked_area_pt2=\(String(format: "%.1f", value.rimMaskedArea))",
        ].joined(separator: " ")
    }
}
#endif
