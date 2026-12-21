#if os(macOS)
import AppKit
import FestivalDesign
import QuartzCore

// MARK: - Layout and accessibility

/// AppKit's default document origin is bottom-left. Reading surfaces start at the top.
final class AKScrollDocument: NSView {
    override var isFlipped: Bool { true }
}

/// The stack variant keeps its arranged subviews in reading order as rows arrive.
final class AKScrollStack: NSStackView {
    override var isFlipped: Bool { true }
}

/// A full-width card action, using native button focus, tracking and keyboard activation.
@MainActor
final class AKViewAllButton: NSButton {
    private var invoke: () -> Void
    var navigationKey: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if navigationKey?(event) != true { super.keyDown(with: event) }
    }

    /// - Parameters:
    ///   - title: The visible action, without repeated section context.
    ///   - identifier: The owning card's action identifier.
    ///   - name: The label followed by the section name for VoiceOver.
    ///   - textScale: The enclosing page's scale relative to the system body font.
    ///   - action: The same route as the card's keyboard action.
    init(_ title: String, identifier: String, name: String, textScale: CGFloat = 1, action: @escaping () -> Void) {
        invoke = action
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .exterior
        target = self
        self.action = #selector(activate)
        isHorizontalContentSizeConstraintActive = false
        heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        configure(title, identifier: identifier, name: name, textScale: textScale, action: action)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// Rebind a recycled table action without retaining its previous route or font size.
    func configure(_ title: String, identifier: String, name: String, textScale: CGFloat, action: @escaping () -> Void) {
        invoke = action
        self.title = title
        toolTip = name
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize * textScale, weight: .semibold),
            .foregroundColor: NSColor.white,
        ])
        AKLayout.label(self, identifier, name, role: .button)
    }

    override func draw(_ dirtyRect: NSRect) {
        let purple = BrandTokens.accentPurple.nsColor
        (isHighlighted ? purple.shadow(withLevel: 0.25) ?? purple : purple).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 12, yRadius: 12).fill()
        super.draw(dirtyRect)
    }

    override func accessibilityPerformPress() -> Bool {
        isEnabled && sendAction(action, to: target)
    }

    @objc private func activate() { invoke() }
}

/// Test-only display host; no production type conforms.
@MainActor
protocol AKDisplayInputsHost: AnyObject {
    var displayInputs: AKLayout.DisplayInputs? { get }
}

/// Pins a native view to its container without adding scroll or layout work to the main loop.
@MainActor
enum AKLayout {
    typealias Surface = (systemTransparency: Bool, systemContrast: Bool, lessTransparency: Bool, moreContrast: Bool)

    /// Isolated display inputs for a hosted rendering task. Unscoped windows read AppKit directly.
    @MainActor
    final class DisplayInputs {
        let defaults: UserDefaults
        var reduceMotion = false
        var reduceTransparency = false
        var increaseContrast = false
        var active = true
        var still = false

        /// - Parameter defaults: Preference domain belonging to the host.
        init(defaults: UserDefaults) { self.defaults = defaults }
    }

    @TaskLocal static var displayInputs: DisplayInputs?

    /// What a scoped object captured at creation: display inputs and, in DEBUG, the fallback probe.
    struct DisplayCapture {
        let inputs: DisplayInputs?
        #if DEBUG
        let probe: LiveFallbackProbe?
        #endif

        @MainActor static var current: DisplayCapture {
            #if DEBUG
            DisplayCapture(inputs: displayInputs, probe: liveFallbackProbe)
            #else
            DisplayCapture(inputs: displayInputs)
            #endif
        }

        static var none: DisplayCapture {
            #if DEBUG
            DisplayCapture(inputs: nil, probe: nil)
            #else
            DisplayCapture(inputs: nil)
            #endif
        }
    }

    #if DEBUG
    /// Records live fallbacks without reading the system or global preferences.
    @MainActor final class LiveFallbackProbe {
        fileprivate(set) var count = 0
        init() {}
    }

    @TaskLocal static var liveFallbackProbe: LiveFallbackProbe?
    enum LiveFallbackPolicy: Sendable { case live, deny }

    /// Read once from the process environment; there is no setter.
    nonisolated static let liveFallbackPolicy: LiveFallbackPolicy = ProcessInfo.processInfo.environment["FESTIVAL_DI_DENY_LIVE"] == "1" ? .deny : .live

    /// Monotonic; counts every fallback in this process (probe-diverted, deny-diverted or live).
    private(set) static var liveFallbackCount = 0
    #endif

    private struct LiveSnapshot {
        let systemTransparency: Bool
        let systemContrast: Bool
        let systemMotion: Bool
        let lessTransparency: Bool
        let moreContrast: Bool
        let appMotion: Bool

        static let shipped = LiveSnapshot(systemTransparency: false, systemContrast: false, systemMotion: false,
                                          lessTransparency: false, moreContrast: false, appMotion: false)

        var surface: Surface { (systemTransparency, systemContrast, lessTransparency, moreContrast) }
        var increasedContrast: Bool { systemContrast || moreContrast }
        var reduceMotion: Bool { systemMotion || appMotion }
    }

    /// - Parameters:
    ///   - view: The child view.
    ///   - parent: Its container.
    static func pin(_ view: NSView, in parent: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            view.topAnchor.constraint(equalTo: parent.topAnchor),
            view.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }

    /// - Parameters:
    ///   - view: The view to label.
    ///   - identifier: Stable native test identifier.
    ///   - label: The readable accessibility name.
    ///   - role: The native accessibility role.
    static func label(_ view: NSView, _ identifier: String, _ label: String, role: NSAccessibility.Role) {
        view.setAccessibilityIdentifier(identifier)
        view.setAccessibilityLabel(label)
        view.setAccessibilityRole(role)
        view.setAccessibilityElement(true)
    }

    /// Marks a native heading; macOS 14–25 use the spoken role description.
    /// - Parameter view: The named heading or section.
    static func heading(_ view: NSView) {
        view.setAccessibilityRole(.staticText)
        view.setAccessibilityRoleDescription("heading")
        if #available(macOS 26, *) { view.setAccessibilityRole(NSAccessibility.Role(rawValue: "AXHeading")) }
        view.setAccessibilityElement(true)
    }

    /// Resolves injected inputs without reading live preferences or counting fallbacks.
    /// - Parameters:
    ///   - view: The view whose window chain is checked first.
    ///   - captured: Inputs captured when the scoped object was created.
    /// - Returns: The first host, call-time or captured inputs, or nil.
    static func displayInputs(for view: NSView?, captured: DisplayInputs?) -> DisplayInputs? {
        var window = view?.window
        for _ in 0..<8 {
            guard let current = window else { break }
            if let host = current as? any AKDisplayInputsHost, let inputs = host.displayInputs { return inputs }
            window = current.sheetParent ?? current.parent
        }
        return displayInputs ?? captured
    }

    /// - Returns: The system preference or explicit accessibility override.
    static var reduceMotion: Bool {
        reduceMotion(for: nil, captured: .none)
    }

    /// Captures the host, not its preference values: AppKit cell callbacks run outside the creating task.
    static func motionReader() -> () -> Bool {
        let c = DisplayCapture.current
        return {
            if let i = c.inputs ?? displayInputs { return reduceMotion(defaults: i.defaults, system: i.reduceMotion) }
            return fallback(c).reduceMotion
        }
    }

    /// Holds the view weakly and captures inputs at creation for AppKit callbacks.
    /// - Parameter view: The anchor whose window chain is checked on each call.
    /// - Returns: A reader that resolves motion each time it is called.
    static func motionReader(anchoredTo view: NSView?) -> () -> Bool {
        let c = DisplayCapture.current
        return { [weak view] in reduceMotion(for: view, captured: c) }
    }

    /// - Parameters:
    ///   - view: The anchor whose window chain can supply inputs.
    ///   - captured: Inputs and, in DEBUG, the fallback probe captured at creation.
    /// - Returns: The effective motion preference.
    static func reduceMotion(for view: NSView?, captured: DisplayCapture) -> Bool {
        if let i = displayInputs(for: view, captured: captured.inputs) {
            return reduceMotion(defaults: i.defaults, system: i.reduceMotion)
        }
        return fallback(captured).reduceMotion
    }

    /// Resolves the effective motion preference without changing the system or global defaults.
    /// - Parameters:
    ///   - defaults: The app preference domain.
    ///   - system: The current system Reduce Motion preference.
    /// - Returns: Whether either motion preference requests reduced motion.
    static func reduceMotion(defaults: UserDefaults, system: Bool) -> Bool {
        system || defaults.bool(forKey: "fst.accessibility.reduceMotion")
    }

    /// - Returns: Whether the system or explicit accessibility contrast is increased.
    static var increasedContrast: Bool {
        increasedContrast(for: nil, captured: .none)
    }

    /// - Parameters:
    ///   - view: The anchor whose window chain can supply inputs.
    ///   - captured: Inputs and, in DEBUG, the fallback probe captured at creation.
    /// - Returns: Whether system or explicit accessibility contrast is increased.
    static func increasedContrast(for view: NSView?, captured: DisplayCapture) -> Bool {
        if let i = displayInputs(for: view, captured: captured.inputs) {
            return i.increaseContrast || i.defaults.bool(forKey: "fst.accessibility.moreContrast")
        }
        return fallback(captured).increasedContrast
    }

    /// The native card's separate system and app settings; system contrast strengthens the tint.
    static var cardSurface: Surface {
        cardSurface(for: nil, captured: .none)
    }

    /// - Parameters:
    ///   - view: The anchor whose window chain can supply inputs.
    ///   - captured: Inputs and, in DEBUG, the fallback probe captured at creation.
    /// - Returns: The separate system and app material settings.
    static func cardSurface(for view: NSView?, captured: DisplayCapture) -> Surface {
        if let i = displayInputs(for: view, captured: captured.inputs) {
            return cardSurface(defaults: i.defaults, systemTransparency: i.reduceTransparency, systemContrast: i.increaseContrast)
        }
        return fallback(captured).surface
    }

    /// Resolves all four material inputs without changing the system or global defaults.
    /// - Parameters:
    ///   - defaults: The app preference domain.
    ///   - systemTransparency: The current system Reduce Transparency preference.
    ///   - systemContrast: The current system Increase Contrast preference.
    /// - Returns: The separate system and app material settings.
    static func cardSurface(defaults: UserDefaults, systemTransparency: Bool, systemContrast: Bool) -> Surface {
        return (systemTransparency, systemContrast,
                defaults.bool(forKey: "fst.accessibility.lessTransparency"), defaults.bool(forKey: "fst.accessibility.moreContrast"))
    }

    /// Counts each unresolved read and diverts only DEBUG fallback paths.
    /// - Parameter c: The inputs and optional probe captured by the caller.
    /// - Returns: The live or diverted snapshot.
    private static func fallback(_ c: DisplayCapture) -> LiveSnapshot {
        #if DEBUG
        liveFallbackCount += 1
        if let probe = liveFallbackProbe ?? c.probe { probe.count += 1; return .shipped }
        if liveFallbackPolicy == .deny { return .shipped }
        #endif
        return liveInputs()
    }

    /// The only reader of live system display flags and standard app preferences.
    /// - Returns: All three system flags and three standard app preferences.
    private static func liveInputs() -> LiveSnapshot {
        let workspace = NSWorkspace.shared
        return LiveSnapshot(
            systemTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
            systemContrast: workspace.accessibilityDisplayShouldIncreaseContrast,
            systemMotion: workspace.accessibilityDisplayShouldReduceMotion,
            lessTransparency: UserDefaults.standard.bool(forKey: "fst.accessibility.lessTransparency"),
            moreContrast: UserDefaults.standard.bool(forKey: "fst.accessibility.moreContrast"),
            appMotion: UserDefaults.standard.bool(forKey: "fst.accessibility.reduceMotion")
        )
    }
}

/// A native one-element row with standard hover, press and focus treatment.
@MainActor
class AKRowView: NSTableCellView {
    var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }
    var pressed = false { didSet { if pressed != oldValue { needsDisplay = true } } }
    var isCurrent = false { didSet { if isCurrent != oldValue { needsDisplay = true } } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        installRowTracking()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        installRowTracking()
    }

    /// AppKit maintains the visible rectangle through scrolling, clipping and resizing.
    private func installRowTracking() {
        focusRingType = .exterior
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self, userInfo: nil
        ))
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        hovered = false
        pressed = false
        isCurrent = false
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        if hovered || pressed || isCurrent {
            let color: NSColor = isCurrent
                ? (window?.isKeyWindow == true ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor)
                : NSColor.white.withAlphaComponent(pressed ? 0.14 : 0.07)
            color.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 2), xRadius: 7, yRadius: 7).fill()
        }
        super.draw(dirtyRect)
        if focusRingType == .exterior && window?.firstResponder === self {
            NSGraphicsContext.saveGraphicsState()
            NSColor.keyboardFocusIndicatorColor.setStroke()
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 7, yRadius: 7)
            ring.lineWidth = 3
            ring.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

/// The single native card treatment for feature pages.
@MainActor
class AKCardView: NSView {
    private let rim = AKCardRim()
    private let displayCapture = AKLayout.DisplayCapture.current
    private var settingsObserver: (any NSObjectProtocol)?
    private var observedSuite: UserDefaults?
    private var workspaceObserver: (any NSObjectProtocol)?
    private var observesWorkspace = false
    private var injectedSurface: (() -> AKLayout.Surface)?
    private(set) var usesOpaqueFill = false
    /// Supplies current settings; injectable so native paint can exercise the same live path without global mutations.
    var surfaceSettings: () -> AKLayout.Surface {
        get { injectedSurface ?? { [weak self] in AKLayout.cardSurface(for: self, captured: self?.displayCapture ?? .none) } }
        set { injectedSurface = newValue; refreshSurface() }
    }

    #if DEBUG
    /// The registered preference suite and whether the workspace observer is active.
    var observerScopeForTesting: (suite: UserDefaults?, workspace: Bool) {
        (observedSuite, observesWorkspace)
    }
    #endif

    override init(frame: NSRect) {
        super.init(frame: frame)
        installRim()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        installRim()
    }

    private func installRim() {
        rim.autoresizingMask = [.width, .height]
        rim.setAccessibilityElement(false)
        addSubview(rim)
    }

    /// - Parameters:
    ///   - rows: Flush group contents in reading order.
    ///   - action: Optional trailing View All action.
    /// - Returns: A shared card that contains every row and its action.
    static func grouped(_ rows: [NSView], action: AKViewAllButton?) -> AKCardView {
        let card = AKCardView()
        let body = NSStackView(views: rows)
        body.orientation = .vertical
        body.alignment = .centerX
        body.spacing = 0
        AKLayout.pin(body, in: card)
        for row in rows { row.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true }
        if let action {
            let inset = FestivalGroupCardMetrics.actionInset
            body.edgeInsets.bottom = inset
            if let last = rows.last { body.setCustomSpacing(inset, after: last) }
            body.addArrangedSubview(action)
            action.widthAnchor.constraint(equalTo: body.widthAnchor, constant: -2 * inset).isActive = true
        }
        card.setAccessibilityChildren(body.arrangedSubviews)
        card.setAccessibilityChildrenInNavigationOrder(body.arrangedSubviews)
        return card
    }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        if let settingsObserver { center.removeObserver(settingsObserver) }
        if observesWorkspace, let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        settingsObserver = nil
        observedSuite = nil
        workspaceObserver = nil
        observesWorkspace = false
        if window != nil {
            if let suite = AKLayout.displayInputs(for: self, captured: displayCapture.inputs)?.defaults {
                settingsObserver = center.addObserver(forName: UserDefaults.didChangeNotification, object: suite, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshSurface() }
                }
                observedSuite = suite
            } else {
                settingsObserver = center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshSurface() }
                }
                workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                    forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshSurface() }
                }
                observesWorkspace = true
            }
        }
        refreshSurface()
    }

    isolated deinit {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        if observesWorkspace, let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
    }

    /// Repaints a mounted card when system or app accessibility settings change.
    func refreshSurface() {
        rim.frame = bounds
        if injectedSurface == nil && window == nil && AKLayout.displayInputs(for: self, captured: displayCapture.inputs) == nil { return }
        let settings = surfaceSettings()
        let opaque = settings.systemTransparency || settings.lessTransparency || settings.moreContrast
        usesOpaqueFill = opaque
        rim.render(opaque: opaque, contrast: settings.systemContrast || settings.moreContrast)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let settings = surfaceSettings()
        if settings.systemTransparency || settings.lessTransparency || settings.moreContrast {
            BrandTokens.cardBackground.nsColor.setFill()
        } else {
            let opacity = settings.systemContrast ? 0.94 : 0.88
            NSColor.controlBackgroundColor.withAlphaComponent(opacity).setFill()
        }
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        // Song rows already own their semantic highlight border.
        rim.isHidden = (layer?.borderWidth ?? 0) > 0
        super.draw(dirtyRect)
    }
}

/// A native card edge: only the decorative gradient and shape are composited on the render server.
@MainActor
private final class AKCardRim: NSView {
    private let gradient = CAGradientLayer()
    private let shape = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shape.fillColor = nil
        shape.strokeColor = NSColor.white.cgColor
        shape.lineWidth = 2
        gradient.startPoint = CGPoint(x: 0.5, y: 1)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        gradient.mask = shape
        layer?.addSublayer(gradient)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        shape.frame = bounds
        shape.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 11.5, cornerHeight: 11.5, transform: nil)
        CATransaction.commit()
    }

    /// - Parameters:
    ///   - opaque: Whether R4 replaces translucency.
    ///   - contrast: Whether system or app contrast is increased.
    func render(opaque: Bool, contrast: Bool) {
        let top = opaque ? (contrast ? NSColor.labelColor.withAlphaComponent(0.5) : BrandTokens.borderSubtle.nsColor)
            : NSColor.white.withAlphaComponent(RowCardStyle.rimTopOpacity)
        let bottom = opaque ? top : NSColor.white.withAlphaComponent(RowCardStyle.rimBottomOpacity)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = [top.cgColor, bottom.cgColor]
        CATransaction.commit()
    }
}
#endif
