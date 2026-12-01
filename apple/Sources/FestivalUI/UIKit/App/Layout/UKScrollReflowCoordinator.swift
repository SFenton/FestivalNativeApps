#if os(iOS)
import UIKit

// MARK: - Duo scroll reflow

/// Keeps a logical leading item at its prior in-pane position while the iPhone Duo's
/// reserved regions change. Scroll views and their data sources stay mounted; the
/// coordinator changes only a correction delta after the new geometry settles.
@MainActor
final class UKScrollReflowCoordinator {
    /// Accessibility element emitted by the opt-in transition trace.
    static let traceIdentifier = "fst.debug.duo-scroll-reflow"

    private final class WeakObject<Object: AnyObject> {
        weak var value: Object?
        init(_ value: Object) { self.value = value }
    }

    private struct Anchor {
        let logicalIdentifier: String
        let view: WeakObject<UIView>
        let viewportY: CGFloat
    }

    private struct ScrollSnapshot {
        let scroll: WeakObject<UIScrollView>
        let identifier: String
        let objectID: String
        let offset: CGFloat
        let range: CGFloat
        let anchor: Anchor?
        let wasDeep: Bool
        let dataSourceIdentity: String?
        var layoutSamples = 0
        var restores = 0
        var gestureInterrupted = false
        var dataChanged = false
        var anchorMissing = false
        var lastLayoutSignature: String
    }

    private struct Transition {
        let generation: Int
        let from: String
        var to: String
        let started: CFTimeInterval
        let revision: Int
        let preserve: Bool
        let controller: WeakObject<UIViewController>
        let controllersBefore: [String: String]
        var snapshots: [ScrollSnapshot]
    }

    private var transition: Transition?
    private var displayLink: CADisplayLink?
    private var generation = 0
    private var trace: UKScrollReflowTraceView?
    private var revisionProvider: (() -> Int)?

    /// Installs the one-element Debug trace without affecting layout.
    ///
    /// - Parameter root: The shell's root view.
    func installDebugTrace(in root: UIView) {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["FST_DEBUG_DUO_SCROLL_REFLOW"] == "1",
              trace == nil else { return }
        let probe = UKScrollReflowTraceView()
        root.addSubview(probe)
        probe.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            probe.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            probe.topAnchor.constraint(equalTo: root.topAnchor),
            probe.widthAnchor.constraint(equalToConstant: 1),
            probe.heightAnchor.constraint(equalToConstant: 1),
        ])
        trace = probe
        #endif
    }

    /// Captures semantic anchors before the inner window's new reserved-region geometry
    /// reaches surviving controllers.
    ///
    /// - Parameters:
    ///   - controller: Mounted shell controller.
    ///   - from: Previously published layout.
    ///   - to: Geometry about to publish.
    ///   - revision: Observed data publication.
    func begin(
        in controller: UIViewController, from: DeviceLayout, to: DeviceLayout, revision: Int
    ) {
        guard DuoScrollReflowPolicy.tracks(from: from, to: to) else { return }
        if var active = transition, active.controller.value === controller {
            active.to = poseName(to.pose)
            transition = active
            return
        }
        finish()
        generation += 1
        let snapshots = scrollingSurfaces(in: controller.view).map { scroll in
            ScrollSnapshot(
                scroll: WeakObject(scroll),
                identifier: scroll.accessibilityIdentifier
                    ?? "\(String(describing: type(of: scroll))):\(Identity.pointer(scroll))",
                objectID: Identity.pointer(scroll),
                offset: scroll.contentOffset.y,
                range: scrollRange(scroll),
                anchor: anchor(in: scroll),
                wasDeep: isDeep(scroll),
                dataSourceIdentity: dataSourceIdentity(in: scroll),
                lastLayoutSignature: layoutSignature(scroll)
            )
        }
        let preserve = ProcessInfo.processInfo.environment["FST_DEBUG_DUO_SCROLL_REFLOW_PRESERVE"] != "0"
        transition = Transition(
            generation: generation,
            from: poseName(from.pose),
            to: poseName(to.pose),
            started: CACurrentMediaTime(),
            revision: revision,
            preserve: preserve,
            controller: WeakObject(controller),
            controllersBefore: mountedControllers(in: controller),
            snapshots: snapshots
        )
        revisionProvider = { revision }
        trace?.begin(generation: generation, from: poseName(from.pose), to: poseName(to.pose))
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 60, preferred: 30)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// Follows the session's live publication revision after layout publication.
    ///
    /// - Parameter provider: Current observed publication revision.
    func followRevision(_ provider: @escaping () -> Int) {
        revisionProvider = provider
    }

    @objc private func tick() {
        guard var active = transition else { return }
        let unchanged = revisionProvider?() == active.revision
        for index in active.snapshots.indices {
            guard let scroll = active.snapshots[index].scroll.value else { continue }
            let signature = layoutSignature(scroll)
            if signature != active.snapshots[index].lastLayoutSignature {
                active.snapshots[index].layoutSamples += 1
                active.snapshots[index].lastLayoutSignature = signature
            }
            if !unchanged {
                active.snapshots[index].dataChanged = true
                continue
            }
            if scroll.isTracking || scroll.isDecelerating {
                active.snapshots[index].gestureInterrupted = true
                continue
            }
            guard !active.snapshots[index].gestureInterrupted,
                  let anchor = active.snapshots[index].anchor,
                  scroll.window != nil,
                  let resolved = currentAnchor(anchor, in: scroll) else {
                if active.snapshots[index].anchor != nil, !active.snapshots[index].gestureInterrupted {
                    active.snapshots[index].anchorMissing = true
                }
                continue
            }
            guard DuoScrollReflowPolicy.permitsCorrection(
                preserve: active.preserve,
                wasDeep: active.snapshots[index].wasDeep,
                gestureInterrupted: active.snapshots[index].gestureInterrupted,
                dataUnchanged: unchanged,
                hasAnchor: true
            ) else { continue }
            active.snapshots[index].anchorMissing = false
            guard let correction = DuoScrollReflowPolicy.correction(
                capturedViewportY: anchor.viewportY,
                currentViewportY: resolved.viewportY,
                offset: scroll.contentOffset.y,
                minimumOffset: minimumOffset(scroll),
                maximumOffset: maximumOffset(scroll)
            ), abs(correction.delta) > 0.5 else { continue }
            scroll.setContentOffset(
                CGPoint(x: scroll.contentOffset.x, y: correction.offset), animated: false
            )
            active.snapshots[index].restores += 1
        }
        transition = active
        if CACurrentMediaTime() - active.started >= 0.85 {
            finish()
        }
    }

    private func finish() {
        displayLink?.invalidate()
        displayLink = nil
        guard let active = transition else { return }
        let controllersAfter = active.controller.value.map(mountedControllers(in:)) ?? [:]
        let retainedControllers = active.controllersBefore.filter {
            controllersAfter[$0.key] == $0.value
        }.count
        var retainedScrolls = 0
        var replacedDataSources = 0
        let scrolls = active.snapshots.map { snapshot -> [String: Any] in
            let scroll = snapshot.scroll.value
            let scrollRetained = scroll?.window != nil
            if scrollRetained { retainedScrolls += 1 }
            let resolved = scroll.flatMap { scroll in
                snapshot.anchor.flatMap { currentAnchor($0, in: scroll) }
            }
            let dataSourceAfter = scroll.flatMap(dataSourceIdentity(in:))
            let dataSourceRetained = dataSourceRetained(before: snapshot.dataSourceIdentity, after: dataSourceAfter)
            if dataSourceRetained == false { replacedDataSources += 1 }
            let beforeY = snapshot.anchor?.viewportY ?? 0
            let afterY = resolved?.viewportY
            let offsetAfter = scroll?.contentOffset.y ?? snapshot.offset
            let rangeAfter = scroll.map(scrollRange) ?? snapshot.range
            return [
                "identifier": snapshot.identifier,
                "scrollIdentity": snapshot.objectID,
                "scrollIdentityRetained": scrollRetained,
                "dataSourceIdentityBefore": snapshot.dataSourceIdentity ?? NSNull(),
                "dataSourceIdentityAfter": dataSourceAfter ?? NSNull(),
                "dataSourceIdentityRetained": dataSourceRetained ?? NSNull(),
                "offsetBefore": Double(snapshot.offset),
                "offsetAfter": Double(offsetAfter),
                "offsetDelta": Double(offsetAfter - snapshot.offset),
                "rangeBefore": Double(snapshot.range),
                "rangeAfter": Double(rangeAfter),
                "rangeDelta": Double(rangeAfter - snapshot.range),
                "anchor": snapshot.anchor?.logicalIdentifier ?? NSNull(),
                "anchorYBefore": Double(beforeY),
                "anchorYAfter": afterY.map(Double.init) ?? NSNull(),
                "anchorDelta": afterY.map { Double($0 - beforeY) } ?? NSNull(),
                "anchorViewIdentityRetained":
                    identityRetained(before: snapshot.anchor?.view.value, after: resolved?.view) ?? NSNull(),
                "layoutSamples": snapshot.layoutSamples,
                "restoreCount": snapshot.restores,
                "wasDeep": snapshot.wasDeep,
                "gestureInterrupted": snapshot.gestureInterrupted,
                "dataChanged": snapshot.dataChanged,
                "anchorMissing": snapshot.anchorMissing,
            ]
        }
        trace?.finish([
            "format": "duo-scroll-reflow-v1",
            "generation": active.generation,
            "from": active.from,
            "to": active.to,
            "preserve": active.preserve,
            "scrolls": scrolls,
            "controllersBefore": active.controllersBefore.count,
            "controllersAfter": controllersAfter.count,
            "controllersRetained": retainedControllers,
            "scrollsBefore": active.snapshots.count,
            "scrollsRetained": retainedScrolls,
            "dataSourcesReplaced": replacedDataSources,
            "rebuildCount":
                active.controllersBefore.count - retainedControllers
                + active.snapshots.count - retainedScrolls
                + replacedDataSources,
        ])
        transition = nil
        revisionProvider = nil
    }

    private func scrollingSurfaces(in root: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        func visit(_ view: UIView) {
            if let scroll = view as? UIScrollView,
               scroll.window != nil, scroll.isScrollEnabled,
               !scroll.isHidden, scroll.alpha > 0.01,
               scroll.bounds.height > 1, scroll.bounds.width > 1 {
                found.append(scroll)
            }
            view.subviews.forEach(visit)
        }
        visit(root)
        return found
    }

    private func anchor(in scroll: UIScrollView) -> Anchor? {
        if let collection = scroll as? UICollectionView {
            let viewport = usableFrame(scroll)
            let visible = collection.indexPathsForVisibleItems.compactMap {
                path -> (IndexPath, UICollectionViewCell, CGRect, String)? in
                guard let cell = collection.cellForItem(at: path),
                      !cell.isHidden, cell.alpha > 0.01,
                      let identifier = semanticIdentifier(in: cell) else { return nil }
                let frame = cell.convert(cell.bounds, to: scroll)
                guard frame.intersects(viewport) else { return nil }
                return (path, cell, frame, identifier)
            }.sorted {
                if abs($0.2.minY - $1.2.minY) < 0.5 { return $0.2.minX < $1.2.minX }
                return $0.2.minY < $1.2.minY
            }
            guard let leading = visible.first else { return nil }
            return Anchor(
                logicalIdentifier: leading.3,
                view: WeakObject(leading.1),
                viewportY: leading.2.minY - scroll.bounds.minY
            )
        }
        let viewport = usableFrame(scroll)
        var candidates: [(UIView, String, CGRect)] = []
        func visit(_ view: UIView) {
            if let identifier = view.accessibilityIdentifier,
               !identifier.isEmpty, view.alpha > 0.01, !view.isHidden {
                let frame = view.convert(view.bounds, to: scroll)
                if frame.intersects(viewport) { candidates.append((view, identifier, frame)) }
            }
            view.subviews.forEach(visit)
        }
        scroll.subviews.forEach(visit)
        candidates.sort {
            if abs($0.2.minY - $1.2.minY) < 0.5 {
                if $0.0.accessibilityContainerType != $1.0.accessibilityContainerType {
                    return $0.0.accessibilityContainerType == .semanticGroup
                }
                return $0.2.minX < $1.2.minX
            }
            return $0.2.minY < $1.2.minY
        }
        guard let leading = candidates.first else { return nil }
        return Anchor(
            logicalIdentifier: leading.1,
            view: WeakObject(leading.0),
            viewportY: leading.2.minY - scroll.bounds.minY
        )
    }

    private struct ResolvedAnchor {
        let view: UIView?
        let viewportY: CGFloat
    }

    private func currentAnchor(_ captured: Anchor, in scroll: UIScrollView) -> ResolvedAnchor? {
        if let view = find(identifier: captured.logicalIdentifier, in: scroll) {
            let frame = view.convert(view.bounds, to: scroll)
            return ResolvedAnchor(view: view, viewportY: frame.minY - scroll.bounds.minY)
        }
        return nil
    }

    private func find(identifier: String, in root: UIView) -> UIView? {
        for child in root.subviews {
            if child.accessibilityIdentifier == identifier, !child.isHidden, child.alpha > 0.01 {
                return child
            }
            if let found = find(identifier: identifier, in: child) { return found }
        }
        return nil
    }

    private func semanticIdentifier(in view: UIView) -> String? {
        if let identifier = view.accessibilityIdentifier, !identifier.isEmpty { return identifier }
        for child in view.subviews {
            if let identifier = semanticIdentifier(in: child) { return identifier }
        }
        return nil
    }

    private func isDeep(_ scroll: UIScrollView) -> Bool {
        scrollRange(scroll) > 1 && scroll.contentOffset.y > minimumOffset(scroll) + 1
    }

    private func usableFrame(_ scroll: UIScrollView) -> CGRect {
        scroll.bounds.inset(by: scroll.adjustedContentInset)
    }

    private func layoutSignature(_ scroll: UIScrollView) -> String {
        [
            "\(Double(scroll.bounds.width).rounded())",
            "\(Double(scroll.bounds.height).rounded())",
            "\(Double(scroll.contentSize.width).rounded())",
            "\(Double(scroll.contentSize.height).rounded())",
            "\(Double(scroll.adjustedContentInset.top).rounded())",
            "\(Double(scroll.adjustedContentInset.bottom).rounded())",
        ].joined(separator: ":")
    }

    private func dataSourceIdentity(in scroll: UIScrollView) -> String? {
        guard let collection = scroll as? UICollectionView,
              let dataSource = collection.dataSource else { return nil }
        return Identity.pointer(dataSource as AnyObject)
    }

    private func dataSourceRetained(before: String?, after: String?) -> Bool? {
        guard let before else { return nil }
        return before == after
    }

    private func scrollRange(_ scroll: UIScrollView) -> CGFloat {
        maximumOffset(scroll) - minimumOffset(scroll)
    }

    private func minimumOffset(_ scroll: UIScrollView) -> CGFloat {
        -scroll.adjustedContentInset.top
    }

    private func maximumOffset(_ scroll: UIScrollView) -> CGFloat {
        max(
            minimumOffset(scroll),
            scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
        )
    }

    private func mountedControllers(in root: UIViewController) -> [String: String] {
        var result: [String: String] = [:]
        func visit(_ controller: UIViewController) {
            result[Identity.pointer(controller)] = String(describing: type(of: controller))
            controller.children.forEach(visit)
        }
        visit(root)
        return result
    }

    private func identityRetained(before: UIView?, after: UIView?) -> Bool? {
        guard let before, let after else { return nil }
        return Identity.pointer(before) == Identity.pointer(after)
    }

    private func poseName(_ pose: DeviceLayout.Pose) -> String {
        switch pose {
        case .standard: "standard"
        case .folded: "folded"
        case .unfolded: "unfolded"
        case .partiallyFolded: "partiallyFolded"
        }
    }

    private enum Identity {
        static func pointer(_ object: AnyObject) -> String {
            String(describing: Unmanaged.passUnretained(object).toOpaque())
        }
    }
}

#if DEBUG
/// One-pixel accessibility probe carrying the last completed Duo reflow report.
@MainActor
private final class UKScrollReflowTraceView: UIView {
    override init(frame: CGRect = .zero) {
        super.init(frame: frame)
        alpha = 0.02
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = UKScrollReflowCoordinator.traceIdentifier
        accessibilityLabel = "Duo scroll reflow trace"
        accessibilityTraits = .staticText
        accessibilityValue = "{\"format\":\"duo-scroll-reflow-v1\",\"state\":\"idle\"}"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func begin(generation: Int, from: String, to: String) {
        publish([
            "format": "duo-scroll-reflow-v1", "state": "running",
            "generation": generation, "from": from, "to": to,
        ])
    }

    func finish(_ report: [String: Any]) {
        var settled = report
        settled["state"] = "complete"
        publish(settled)
    }

    private func publish(_ report: [String: Any]) {
        let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        accessibilityValue = data.flatMap { String(data: $0, encoding: .utf8) }
    }
}
#endif
#endif
