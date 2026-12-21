#if os(macOS)
import AppKit
import FestivalCore
import QuartzCore

// MARK: - Pinned board edge

/// Masks only the scrolling clip. The scroller and the pinned controls remain fully opaque.
@MainActor
final class AKBoardScrollView: NSScrollView {
    private let ramp = CAGradientLayer()
    private var maximumDistance: CGFloat = 0
    private var defaultsObserver: (any NSObjectProtocol)?
    private var workspaceObserver: (any NSObjectProtocol)?
    var hasPinnedControls: () -> Bool = { false }
    var surfaceSettings = { AKLayout.cardSurface } { didSet { refreshAppearance() } }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let workspace = NSWorkspace.shared.notificationCenter
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        if let workspaceObserver { workspace.removeObserver(workspaceObserver) }
        guard window != nil else { return }
        contentView.wantsLayer = true
        ramp.colors = [NSColor.black.cgColor, NSColor.clear.cgColor]
        // NSClipView adopts its document's coordinate system. The transparent
        // end belongs at the pager, not at the first visible rank.
        let top: CGFloat = contentView.isFlipped ? 0 : 1
        ramp.startPoint = CGPoint(x: 0.5, y: top)
        ramp.endPoint = CGPoint(x: 0.5, y: 1 - top)
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refreshAppearance() } }
        workspaceObserver = workspace.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refreshAppearance() } }
        refreshAppearance()
    }

    isolated deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        updateEdge()
    }

    override func layout() {
        super.layout()
        updateEdge()
    }

    private func refreshAppearance() {
        let settings = surfaceSettings()
        maximumDistance = BottomChromeFade.fadeDistance(
            ScrollEdgeFade.distance, systemReduceTransparency: settings.systemTransparency,
            lessTransparency: settings.lessTransparency, systemContrast: settings.systemContrast,
            moreContrast: settings.moreContrast
        )
        updateEdge()
    }

    private func updateEdge() {
        guard let layer = contentView.layer else { return }
        let bounds = contentView.bounds
        let overflow = (documentView?.frame.maxY ?? 0) - bounds.maxY
        let distance = ScrollEdgeFade.bottomDistance(lastRowOverflow: overflow, distance: maximumDistance)
        guard distance > 0, bounds.height > 0, hasPinnedControls() else {
            if layer.mask === ramp { layer.mask = nil }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if ramp.bounds.size != bounds.size || ramp.frame.origin != bounds.origin { ramp.frame = bounds }
        let stops = ScrollEdgeFade.bottom(height: bounds.height, obscured: 0, distance: distance)
        if ramp.locations?.first?.doubleValue != stops.fadeStart {
            ramp.locations = [NSNumber(value: stops.fadeStart), NSNumber(value: stops.fadeEnd)]
        }
        if layer.mask !== ramp { layer.mask = ramp }
        CATransaction.commit()
    }
}
#endif
