#if os(macOS)
import AppKit
import QuartzCore
import FestivalCore

// MARK: - Decorative artwork

/// One local-first request shared by layer-backed covers and native table icons.
/// Only unresolved artwork listens for recovery; a reused view cannot receive old pixels.
@MainActor
final class AKArtworkBinding {
    private weak var session: FestivalSession?
    private weak var view: NSView?
    private var source: String?
    private var pixels = 0
    private var allowNetwork = false
    private var display: ((CGImage) -> Void)?
    private var task: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var retryPending = false
    private let mayFetch: @MainActor (NSView?) -> Bool

    /// - Parameter mayFetch: Live window, application, power and path policy.
    init(mayFetch: @escaping @MainActor (NSView?) -> Bool = AKArtworkTileView.mayFetch) {
        self.mayFetch = mayFetch
    }

    isolated deinit {
        task?.cancel()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// - Parameters:
    ///   - raw: Canonical cover path, or nil for an unbound row.
    ///   - view: The mounted view whose visibility gates network access.
    ///   - session: The shared cache owner.
    ///   - pixels: Bounded decode bucket.
    ///   - allowNetwork: False for strictly local consumers such as demos.
    ///   - display: Installs a placeholder on a changed binding, then the decoded bitmap.
    func bind(_ raw: String?, in view: NSView, session: FestivalSession?, pixels: Int,
              allowNetwork: Bool, display: @escaping (CGImage?) -> Void) {
        if raw != nil, source == raw, self.session === session, self.pixels == pixels,
           self.allowNetwork == allowNetwork { return }
        cancel()
        guard let raw, !raw.isEmpty, let session else { display(nil); return }
        source = raw
        self.session = session
        self.view = view
        self.pixels = pixels
        self.allowNetwork = allowNetwork
        if let cached = session.cachedArtwork(raw: raw, maxPixels: pixels) {
            display(cached)
            return
        }
        display(nil)
        self.display = display
        load()
    }

    /// Retry a miss when the view attaches or becomes visible, without replacing mounted art.
    func recover() {
        guard display != nil, view?.window != nil else { return }
        if task == nil { load() }
        else if !observers.isEmpty { retryPending = true }
    }

    private func load() {
        guard let source, let session else { return }
        let pixels = pixels
        let gate = session.artwork.networkGate
        let generation = gate.generation
        let recovery = gate.recoveryGeneration
        task = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            let network = self?.networkAllowed == true
            do {
                let value = try await session.preparedArtwork(raw: source, maxPixels: pixels, allowNetwork: network)
                guard !Task.isCancelled, let self else { return }
                self.task = nil
                self.stopObserving()
                let display = self.display
                self.display = nil
                display?(value.image)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.task = nil
                self.observeRecovery()
                if self.retryPending || gate.generation != generation || gate.recoveryGeneration != recovery
                    || (!network && self.networkAllowed) {
                    self.retryPending = false
                    self.recover()
                }
            }
        }
    }

    private var networkAllowed: Bool { allowNetwork && mayFetch(view) }

    private func observeRecovery() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        for name in [ArtworkNetworkGate.generationNotification, NSApplication.didBecomeActiveNotification,
                     NSWindow.didChangeOcclusionStateNotification, .NSProcessInfoPowerStateDidChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let window = note.object as? NSWindow
                let gate = note.object as? ArtworkNetworkGate
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let window, window !== self.view?.window { return }
                    if let gate, gate !== self.session?.artwork.networkGate { return }
                    self.recover()
                }
            })
        }
    }

    private func stopObserving() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
    }

    /// Invalidate pending work and release observers without clearing a mounted layer.
    func cancel() {
        source = nil
        display = nil
        task?.cancel()
        task = nil
        retryPending = false
        stopObserving()
    }
}

/// Table-row artwork uses a native image view so its symbol and artwork share one slot.
@MainActor
final class AKArtworkIconView: NSImageView {
    private let binding = AKArtworkBinding()

    /// - Parameters:
    ///   - raw: Artwork path, if the item has a cover.
    ///   - symbol: Decorative fallback for this item.
    ///   - session: Shared artwork owner.
    ///   - pixels: Decode edge for the slot.
    ///   - size: Display size, or zero to preserve the image's natural size.
    func bind(_ raw: String?, symbol: String?, session: FestivalSession?, pixels: Int, size: NSSize = .zero) {
        binding.bind(raw, in: self, session: session, pixels: pixels, allowNetwork: true) { [weak self] cover in
            self?.image = cover.map { NSImage(cgImage: $0, size: size) }
                ?? symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        binding.recover()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        binding.recover()
    }

    /// Clear a recycled row's previous image and pending work.
    func reset() {
        binding.cancel()
        image = nil
    }
}

/// Reusable bounded, local-first artwork; it is deliberately hidden from accessibility.
@MainActor
final class AKArtworkTileView: NSView {
    private let image = CALayer()
    private let binding = AKArtworkBinding()
    private let fallback = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        image.contentsGravity = .resizeAspectFill
        image.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(image)
        fallback.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)
        fallback.setAccessibilityElement(false)
        fallback.cell?.setAccessibilityElement(false)
        fallback.setAccessibilityChildren([])
        addSubview(fallback)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    required init?(coder: NSCoder) { super.init(coder: coder) }

    override func layout() {
        super.layout()
        image.frame = bounds
        fallback.frame = bounds.insetBy(dx: bounds.width / 4, dy: bounds.height / 4)
    }

    /// - Parameters:
    ///   - raw: The canonical artwork URL path; nil clears an evicted or reused tile.
    ///   - session: The process-wide decoded and disk cache.
    ///   - allowNetwork: Whether this visible tile may request a network byte.
    ///   - maxPixels: Decode bucket for a reusable cell configured before layout.
    func bind(_ raw: String?, session: FestivalSession, allowNetwork: Bool, maxPixels: Int? = nil) {
        let edge = maxPixels ?? ArtworkTile.decodedEdge(for: max(bounds.width, bounds.height))
        binding.bind(raw, in: self, session: session, pixels: edge, allowNetwork: allowNetwork) { [weak self] cover in
            self?.image.contents = cover
            self?.fallback.isHidden = cover != nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        binding.recover()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        binding.recover()
    }

    /// - Parameter view: The mounted artwork owner. Local bytes remain usable while blocked.
    /// - Returns: Whether this visible surface can start an on-demand network read.
    static func mayFetch(in view: NSView?) -> Bool {
        guard let view, !view.isHiddenOrHasHiddenAncestor, view.window?.occlusionState.contains(.visible) == true,
              NSApp.isActive, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return false }
        let gate = ArtworkNetworkGate.shared
        let policy = gate.snapshot
        return policy.pathKnown && !policy.isConstrained && !policy.isLowPower && gate.allowsOnDemand
    }

    /// Cancels when its parent disappears; mounted pixels are not discarded.
    func cancel() {
        binding.cancel()
    }

    /// Only reuse or a changed source clears a mounted bitmap.
    func reset() {
        cancel()
        image.contents = nil
        fallback.isHidden = false
    }
}
#endif
