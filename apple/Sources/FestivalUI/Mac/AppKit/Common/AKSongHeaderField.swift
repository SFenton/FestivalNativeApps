#if os(macOS)
import AppKit
import QuartzCore

// MARK: - Synchronized song identity

/// One timing group per in-page header, including the optional third board line.
@MainActor
final class AKSongHeaderMarquee {
    private weak var title: AKSongHeaderField?
    private weak var caption: AKSongHeaderField?
    private weak var board: AKSongHeaderField?
    private let epoch = CACurrentMediaTime()
    private var observers: [NSObjectProtocol] = []
    private var displayObserver: NSObjectProtocol?
    private var refreshing = false
    var reduceMotion: () -> Bool = { AKLayout.reduceMotion }
    var active: (NSWindow) -> Bool = {
        NSApp.isActive && $0.occlusionState.contains(.visible) && !DebugAnimationOverride.stillBackground
    }

    /// Bind header lines without retaining the views from the timing group.
    /// - Parameters:
    ///   - title: The song's native heading.
    ///   - caption: The artist.
    ///   - board: Optional instrument or band size and visible total.
    ///   - reduceMotion: The system and application motion policy.
    init(title: AKSongHeaderField, caption: AKSongHeaderField, board: AKSongHeaderField? = nil,
         reduceMotion: @escaping () -> Bool = { AKLayout.reduceMotion }) {
        self.title = title
        self.caption = caption
        self.board = board
        self.reduceMotion = reduceMotion
        title.marquee = self
        caption.marquee = self
        board?.marquee = self
        let update: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        let center = NotificationCenter.default
        observers = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSWindow.didChangeOcclusionStateNotification, UserDefaults.didChangeNotification].map {
            center.addObserver(forName: $0, object: nil, queue: .main, using: update)
        }
        displayObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main, using: update
        )
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        if let displayObserver { NSWorkspace.shared.notificationCenter.removeObserver(displayObserver) }
    }

    /// Re-evaluate only on layout, display or preference changes. Core Animation advances the tracks.
    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let lines = [title, caption, board].compactMap { $0 }
        let largeText = (title?.font?.pointSize ?? 0) >= 28 || (caption?.font?.pointSize ?? 0) >= 18
        for line in lines { line.largeText = largeText }
        let allowed = !reduceMotion()
        let widths = lines.map { line -> CGFloat in
            guard allowed, let window = line.window, active(window), !line.isHiddenOrHasHiddenAncestor,
                  !line.wrapsAtCurrentSize, !line.bounds.isEmpty else { return 0 }
            let width = line.naturalSize.width
            return MarqueeTiming.overflows(textWidth: width, available: line.bounds.width) ? width : 0
        }
        let gap: CGFloat = 28
        let shared = MarqueeTiming.syncDistance(widths: widths, gap: gap)
        for (line, width) in zip(lines, widths) {
            let distance = width > 0 ? MarqueeTiming.distance(textWidth: width, gap: gap, syncDistance: shared) : nil
            line.apply(distance: distance, epoch: epoch)
        }
    }
}

/// A native label with a clipped, display-scale drawing for overflowing song identity lines.
@MainActor
final class AKSongHeaderField: NSTextField {
    static let animationKey = "fst.song-header.marquee"
    fileprivate(set) var marquee: AKSongHeaderMarquee?
    private let track = CALayer()
    private var distance: CGFloat?
    private var rendered: CGImage?
    private var measurement: NSSize?
    fileprivate var largeText = false { didSet { if oldValue != largeText { updateWrapping() } } }
    var wrapsForLayout = false { didSet { if oldValue != wrapsForLayout { updateWrapping() } } }
    fileprivate var wrapsAtCurrentSize: Bool { wrapsForLayout || largeText }

    init() {
        super.init(frame: .zero)
        isBezeled = false
        drawsBackground = false
        isEditable = false
        isSelectable = false
        setAccessibilityRole(.staticText)
        setAccessibilityElement(true)
        setAccessibilityChildren([])
        setAccessibilityChildrenInNavigationOrder([])
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        updateWrapping()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var font: NSFont? {
        didSet {
            guard font != oldValue else { return }
            updateWrapping()
            invalidateImage()
        }
    }

    override var stringValue: String {
        didSet { if stringValue != oldValue { invalidateImage() } }
    }

    override func layout() {
        super.layout()
        marquee?.refresh()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        invalidateImage()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        invalidateImage()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        invalidateImage()
    }

    override func viewDidHide() { super.viewDidHide(); marquee?.refresh() }
    override func viewDidUnhide() { super.viewDidUnhide(); marquee?.refresh() }

    override func draw(_ dirtyRect: NSRect) {
        if distance == nil { super.draw(dirtyRect) }
    }

    private func invalidateImage() {
        rendered = nil
        measurement = nil
        needsLayout = true
        marquee?.refresh()
    }

    private func updateWrapping() {
        let wraps = wrapsAtCurrentSize
        maximumNumberOfLines = wraps ? 0 : 1
        cell?.wraps = wraps
        lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    private var text: NSAttributedString {
        NSAttributedString(string: stringValue, attributes: [
            .font: font ?? NSFont.preferredFont(forTextStyle: .body),
            .foregroundColor: textColor ?? NSColor.labelColor,
        ])
    }

    fileprivate var naturalSize: NSSize {
        if let measurement { return measurement }
        let size = text.size()
        let measured = NSSize(width: ceil(size.width), height: ceil(size.height))
        measurement = measured
        return measured
    }

    /// Rasterize once at the window's backing scale. Both copies share the same pixels.
    /// - Returns: The complete single line, or nil if no drawing context is available.
    private func image(size: NSSize, scale: CGFloat) -> CGImage? {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(ceil(size.width * scale)), pixelsHigh: Int(ceil(size.height * scale)),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        bitmap.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        effectiveAppearance.performAsCurrentDrawingAppearance { text.draw(at: .zero) }
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.cgImage
    }

    fileprivate func apply(distance next: CGFloat?, epoch: CFTimeInterval) {
        if distance == next {
            guard next != nil else { return }
            if rendered != nil, track.bounds.size == bounds.size,
               track.superlayer != nil, track.animation(forKey: Self.animationKey) != nil { return }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        track.removeAnimation(forKey: Self.animationKey)
        distance = nil
        needsDisplay = true
        let scale = window?.backingScaleFactor ?? 1
        let size = naturalSize
        guard let next, let image = rendered ?? image(size: size, scale: scale) else {
            track.removeFromSuperlayer()
            track.sublayers = nil
            rendered = nil
            return
        }
        rendered = image
        distance = next
        wantsLayer = true
        layer?.masksToBounds = true
        if track.superlayer == nil { layer?.addSublayer(track) }
        track.frame = bounds
        track.sublayers = [CGFloat.zero, next].map { x in
            let copy = CALayer()
            copy.contentsScale = scale
            copy.contents = image
            copy.frame = NSRect(x: x, y: floor((bounds.height - size.height) / 2), width: size.width, height: size.height)
            return copy
        }
        let motion = CAKeyframeAnimation(keyPath: "transform.translation.x")
        motion.keyTimes = MarqueeTrackLayer.keyTimes.map { NSNumber(value: $0) }
        motion.values = MarqueeTrackLayer.offsets(distance: next).map { NSNumber(value: $0) }
        motion.duration = 8
        motion.repeatCount = .infinity
        motion.beginTime = track.convertTime(epoch, from: nil)
        track.add(motion, forKey: Self.animationKey)
    }
}
#endif
