#if os(macOS)
import AppKit
import QuartzCore

// MARK: - Compositor-only layout transitions

/// Moves visible native layers between two settled layouts. Never animates constraints or scroll offsets.
@MainActor
final class AKReflow {
    static let key = "fst.reflow"
    static let duration: TimeInterval = 0.3

    struct Item {
        let id: AnyHashable
        let view: NSView
        let trailing: Bool

        init(_ view: NSView, id: AnyHashable? = nil, trailing: Bool = false) {
            self.id = id ?? AnyHashable(ObjectIdentifier(view))
            self.view = view
            self.trailing = trailing
        }
    }

    private struct Start {
        let rect: CGRect
        let opacity: Float
        let trailing: Bool
        let image: CGImage?
    }

    private struct Exit {
        let layer: CALayer
        let start: Start
        let generation: Int
    }

    var reduceMotion: () -> Bool = AKLayout.motionReader()
    private var starts: [AnyHashable: Start] = [:]
    private var moving: [CALayer] = []
    private var leaving: [AnyHashable: Exit] = [:]
    private(set) var hasCapture = false
    private var generation = 0
    private var defaultsObserver: NSObjectProtocol?
    private var displayObserver: NSObjectProtocol?

    isolated deinit { settle() }

    /// A returning route can reverse its own exit even when the pane count hasn't changed.
    /// - Parameter id: Logical identity, independent of the current controller instance.
    /// - Returns: Whether this identity still has an outgoing drawing.
    func isExiting(_ id: AnyHashable) -> Bool { leaving[id] != nil }

    /// Record painted positions before a breakpoint. Only views about to detach need an exit image.
    /// - Parameters:
    ///   - items: Currently realized items, keyed by logical identity across reuse.
    ///   - host: The common coordinate space before and after layout.
    ///   - snapshot: Whether this item can disappear from the new layout.
    func capture(_ items: [Item], in host: NSView, snapshot: (Item) -> Bool = { _ in false }) {
        guard host.window != nil, !reduceMotion() else { settle(); return }
        host.wantsLayer = true
        var captured: [AnyHashable: Start] = [:]
        for item in items where item.view.isDescendant(of: host) && !item.view.isHiddenOrHasHiddenAncestor {
            let view = item.view
            guard !view.bounds.isEmpty, view.visibleRect.intersects(view.bounds) else { continue }
            let layer = view.layer
            let painted = layer?.animation(forKey: Self.key) == nil ? nil : layer?.presentation()
            let rect = painted.flatMap { source in
                host.layer?.presentation().map { source.convert(source.bounds, to: $0) }
            } ?? view.convert(view.bounds, to: host)
            var image: CGImage?
            if snapshot(item), let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                image = bitmap.cgImage
            }
            captured[item.id] = Start(rect: rect, opacity: painted?.opacity ?? layer?.opacity ?? 1,
                                      trailing: item.trailing, image: image)
        }
        // Unrelated exits keep their original destination and deadline across an interruption.
        generation += 1
        stopMoves()
        starts = captured
        hasCapture = !captured.isEmpty || !leaving.isEmpty
    }

    /// Animate from the last capture. Removed content is a noninteractive layer, never a retained controller.
    /// - Parameters:
    ///   - items: Live items after final layout.
    ///   - host: The capture's coordinate space.
    func play(_ items: [Item], in host: NSView) {
        guard hasCapture else { return }
        hasCapture = false
        defer { starts.removeAll(keepingCapacity: true) }
        guard !reduceMotion(), let root = host.layer else { settle(); return }
        let token = generation
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            Task { @MainActor in
                self?.finish(token)
            }
        }
        for item in items where item.view.isDescendant(of: host) && !item.view.isHiddenOrHasHiddenAncestor {
            let view = item.view
            var previous = starts.removeValue(forKey: item.id)
            if let exit = leaving.removeValue(forKey: item.id) {
                // A reversal before the first commit has no presentation layer yet.
                previous = exit.layer.presentation().map {
                    Start(rect: $0.frame, opacity: $0.opacity, trailing: exit.start.trailing, image: nil)
                } ?? exit.start
                exit.layer.removeFromSuperlayer()
            }
            guard !view.bounds.isEmpty, view.visibleRect.intersects(view.bounds) else { continue }
            view.wantsLayer = true
            guard let layer = view.layer, let parent = layer.superlayer,
                  layer.animation(forKey: AKNativeEntrance.key) == nil,
                  layer.animation(forKey: "fst.reload.fade") == nil else { continue }
            let target = layer.frame
            let from = previous.map { parent.convert($0.rect, from: root) }
                ?? target.offsetBy(dx: item.trailing ? target.width : 0, dy: 0)
            if animate(layer, from: from, opacity: previous?.opacity ?? 0) { moving.append(layer) }
        }
        for (id, prior) in starts {
            guard let image = prior.image else { continue }
            let copy = CALayer()
            copy.name = Self.key + ".exit"
            copy.contents = image
            copy.frame = prior.rect.offsetBy(dx: prior.trailing ? prior.rect.width : 0, dy: 0)
            copy.opacity = 0
            copy.zPosition = 1
            root.addSublayer(copy)
            leaving[id] = Exit(layer: copy, start: prior, generation: token)
            _ = animate(copy, from: prior.rect, opacity: prior.opacity)
        }
        if !moving.isEmpty || !leaving.isEmpty { observeMotion() }
        CATransaction.commit()
    }

    /// Refit a retained layer from its old painted edges, including an unchanged leading edge.
    /// - Returns: Whether the layer has an active transition.
    private func animate(_ layer: CALayer, from: CGRect, opacity: Float) -> Bool {
        let target = layer.frame
        guard !target.isEmpty, from != target || opacity != layer.opacity else { return false }
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: CGPoint(x: from.minX + layer.anchorPoint.x * from.width,
                                                   y: from.minY + layer.anchorPoint.y * from.height))
        position.toValue = NSValue(point: layer.position)
        let scale = CABasicAnimation(keyPath: "transform")
        scale.fromValue = NSValue(caTransform3D: CATransform3DMakeScale(
            from.width / target.width, from.height / target.height, 1
        ))
        scale.toValue = NSValue(caTransform3D: layer.transform)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = layer.opacity
        let group = CAAnimationGroup()
        for animation in [position, scale, fade] { animation.duration = Self.duration }
        group.animations = [position, scale, fade]
        group.duration = Self.duration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: Self.key)
        return true
    }

    /// Only active transitions listen for a system or in-app Reduce Motion change.
    private func observeMotion() {
        guard defaultsObserver == nil else { return }
        let changed: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.reduceMotion() == true { self?.settle() }
            }
        }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main, using: changed
        )
        displayObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main, using: changed
        )
    }

    private func stopMoves() {
        for layer in moving { layer.removeAnimation(forKey: Self.key) }
        moving.removeAll()
    }

    /// A previous transaction may still own a departing bitmap, but never a new live view.
    private func finish(_ token: Int) {
        for (id, exit) in leaving where exit.generation == token {
            exit.layer.removeFromSuperlayer()
            leaving.removeValue(forKey: id)
        }
        if token == generation { stopMoves() }
        if moving.isEmpty && leaving.isEmpty { stopObserving() }
    }

    /// Remove only this transition, preserving native load animations and final layout.
    func settle() {
        generation += 1
        hasCapture = false
        starts.removeAll()
        stopMoves()
        for exit in leaving.values { exit.layer.removeFromSuperlayer() }
        leaving.removeAll()
        stopObserving()
    }

    private func stopObserving() {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        if let displayObserver { NSWorkspace.shared.notificationCenter.removeObserver(displayObserver) }
        defaultsObserver = nil
        displayObserver = nil
    }
}
#endif
