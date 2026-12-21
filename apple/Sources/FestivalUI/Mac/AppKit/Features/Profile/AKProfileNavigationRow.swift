#if os(macOS)
import AppKit

// MARK: - Profile navigation

/// A native, full-width navigation action for grouped or standalone profile content.
@MainActor
final class AKProfileNavigationRow: NSButton {
    enum Surface { case grouped, card; static var plain: Self { .grouped } }

    static let chevronInset: CGFloat = 22

    /// The owning list may handle a key before native button activation or forwarding.
    var navigationKey: ((NSEvent) -> Bool)?
    /// Reports a successfully focused row, so the owner can synchronize selection.
    var onFocus: (() -> Void)?
    /// The native key-window state can be supplied explicitly by a hosted test.
    var isEmphasized: () -> Bool {
        didSet { updateColors(); refreshPaint() }
    }
    /// Whether this is the list's current row; focus and selection remain separate states.
    var isCurrent = false {
        didSet {
            if isCurrent != oldValue { setAccessibilitySelected(isCurrent); updateColors(); refreshPaint() }
        }
    }
    var hovered = false {
        didSet { if hovered != oldValue { updateColors(); refreshPaint() } }
    }
    var pressed = false {
        didSet { if pressed != oldValue { refreshPaint() } }
    }

    override var isEnabled: Bool {
        didSet { if isEnabled != oldValue { updateState() } }
    }

    /// For standalone cards, forwards material settings to the actual backing card.
    var surfaceSettings: () -> AKLayout.Surface {
        get { backing?.surfaceSettings ?? material }
        set { material = newValue; backing?.surfaceSettings = newValue }
    }

    private let backing: AKCardView?
    private let paint = AKProfileNavigationPaint()
    private let titleField: NSTextField?
    private let subtitleField: NSTextField?
    private let chevron: NSImageView
    private let perform: () -> Void
    private var material: () -> AKLayout.Surface = { AKLayout.cardSurface }
    private var tracking: NSTrackingArea?
    private var windowObservers: [any NSObjectProtocol] = []
    private let windowNotificationCenter: NotificationCenter

    /// Creates a wrapping title/subtitle action.
    /// - Parameters:
    ///   - title: The visible and accessible action name.
    ///   - subtitle: An optional visible and accessible value.
    ///   - help: An optional native accessibility hint.
    ///   - identifier: The stable native test and accessibility identifier.
    ///   - surface: The surrounding group or a standalone card.
    ///   - scale: The enclosing page's text scale.
    ///   - windowNotificationCenter: The center for this row's key-window observers. Product code
    ///     omits it; tests pass a private center.
    ///   - action: The same route for keyboard, pointer and AX activation.
    convenience init(title: String, subtitle: String? = nil, help: String? = nil, identifier: String,
                     surface: Surface = .grouped, scale: CGFloat = 1,
                     windowNotificationCenter: NotificationCenter = .default, action: @escaping () -> Void) {
        let titleField = Self.field(title, style: .body, scale: scale)
        let subtitleField = subtitle.map { Self.field($0, style: .subheadline, scale: scale) }
        let stack = NSStackView(views: [titleField] + (subtitleField.map { [$0] } ?? []))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        titleField.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        subtitleField?.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        self.init(content: stack, titleField: titleField, subtitleField: subtitleField,
                  label: title, value: subtitle, help: help, identifier: identifier,
                  surface: surface, scale: scale, windowNotificationCenter: windowNotificationCenter, action: action)
    }

    /// Creates an action whose visual content is decorative to accessibility.
    /// - Parameters:
    ///   - content: The visual contents; these and all descendants are AX-hidden.
    ///   - accessibilityLabel: The whole action's name.
    ///   - accessibilityValue: The optional whole action's value.
    ///   - help: An optional native accessibility hint.
    ///   - identifier: The stable native test and accessibility identifier.
    ///   - surface: The surrounding group or a standalone card.
    ///   - scale: The enclosing page's text scale.
    ///   - windowNotificationCenter: The center for this row's key-window observers. Product code
    ///     omits it; tests pass a private center.
    ///   - action: The same route for keyboard, pointer and AX activation.
    convenience init(content: NSView, accessibilityLabel: String, accessibilityValue: String? = nil,
                     help: String? = nil, identifier: String, surface: Surface = .grouped,
                     scale: CGFloat = 1, windowNotificationCenter: NotificationCenter = .default,
                     action: @escaping () -> Void) {
        self.init(content: content, titleField: nil, subtitleField: nil, label: accessibilityLabel,
                  value: accessibilityValue, help: help, identifier: identifier, surface: surface, scale: scale,
                  windowNotificationCenter: windowNotificationCenter, action: action)
    }

    private init(content: NSView, titleField: NSTextField?, subtitleField: NSTextField?, label: String,
                 value: String?, help: String?, identifier: String, surface: Surface, scale: CGFloat,
                 windowNotificationCenter: NotificationCenter, action: @escaping () -> Void) {
        backing = surface == .card ? AKProfileNavigationBacking() : nil
        self.titleField = titleField
        self.subtitleField = subtitleField
        chevron = Self.chevronView(scale: scale)
        perform = action
        self.windowNotificationCenter = windowNotificationCenter
        isEmphasized = { false }
        super.init(frame: .zero)
        isEmphasized = { [weak self] in self?.window?.isKeyWindow == true }
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .none
        title = titleField?.stringValue ?? ""
        target = self
        self.action = #selector(activate(_:))
        if let backing {
            backing.translatesAutoresizingMaskIntoConstraints = false
            addSubview(backing)
            NSLayoutConstraint.activate([
                backing.leadingAnchor.constraint(equalTo: leadingAnchor), backing.trailingAnchor.constraint(equalTo: trailingAnchor),
                backing.topAnchor.constraint(equalTo: topAnchor), backing.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            Self.hide(backing)
        }
        paint.row = self
        paint.translatesAutoresizingMaskIntoConstraints = false
        AKLayout.pin(paint, in: self)
        Self.hide(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        addSubview(chevron)
        let inset = FestivalGroupRows.padded.separatorInset
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            content.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 10),
            content.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -10),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            content.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -8),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.chevronInset),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44 * scale),
        ])
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .vertical)
        AKLayout.label(self, identifier, label, role: .button)
        setAccessibilityValue(value)
        setAccessibilityHelp(help)
        setAccessibilitySelected(false)
        setAccessibilityChildren([])
        setAccessibilityChildrenInNavigationOrder([])
        cell?.setAccessibilityElement(false)
        updateState()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    isolated deinit { windowObservers.forEach { windowNotificationCenter.removeObserver($0) } }

    /// - Parameter scale: The enclosing page's text scale.
    /// - Returns: A decorative trailing chevron, including its native cell and children.
    static func chevronView(scale: CGFloat) -> NSImageView {
        let view = NSImageView()
        let configuration = NSImage.SymbolConfiguration(pointSize: 12 * scale, weight: .semibold)
        view.image = NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        view.contentTintColor = .secondaryLabelColor
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: 12 * scale).isActive = true
        view.heightAnchor.constraint(equalToConstant: 16 * scale).isActive = true
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        hide(view)
        return view
    }

    override var acceptsFirstResponder: Bool { isEnabled }

    override func becomeFirstResponder() -> Bool {
        guard isEnabled, super.becomeFirstResponder() else { return false }
        refreshPaint()
        onFocus?()
        return true
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        refreshPaint()
        return resigned
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowObservers.forEach { windowNotificationCenter.removeObserver($0) }
        windowObservers = []
        if let window {
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                windowObservers.append(windowNotificationCenter.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.updateColors(); self?.refreshPaint() }
                })
            }
        }
        updateColors()
        refreshPaint()
    }

    override func keyDown(with event: NSEvent) {
        if navigationKey?(event) == true { return }
        let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
        if navigationKey == nil, [36, 76, 49].contains(event.keyCode), modifiers.isEmpty {
            activate(nil)
            return
        }
        super.keyDown(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        if isEnabled { hovered = true }
        super.mouseEntered(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        super.mouseExited(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = true
        super.mouseDown(with: event)
        pressed = false
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
        super.updateTrackingAreas()
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isEnabled, let hit = super.hitTest(point) else { return nil }
        if hit === chevron || hit === titleField || hit === subtitleField || hit === titleField?.superview {
            return self
        }
        return hit
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        activate(nil)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {}

    fileprivate func drawNavigation(in bounds: NSRect) {
        if isEnabled && (hovered || pressed || isCurrent) {
            NSGraphicsContext.saveGraphicsState()
            if backing != nil {
                NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).addClip()
            }
            let color: NSColor = isCurrent
                ? (isEmphasized() ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor)
                : NSColor.white.withAlphaComponent(pressed ? 0.14 : 0.07)
            color.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 2), xRadius: 7, yRadius: 7).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        if isEnabled, window?.firstResponder === self {
            NSGraphicsContext.saveGraphicsState()
            NSColor.keyboardFocusIndicatorColor.setStroke()
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 7, yRadius: 7)
            ring.lineWidth = 3
            ring.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    @objc private func activate(_ sender: Any?) {
        if isEnabled { perform() }
    }

    private func updateState() {
        setAccessibilityRole(isEnabled ? .button : .staticText)
        setAccessibilityEnabled(isEnabled)
        chevron.isHidden = !isEnabled
        if !isEnabled { hovered = false; pressed = false }
        updateColors()
        refreshPaint()
    }

    private func updateColors() {
        let emphasized = isEnabled && isCurrent && isEmphasized()
        titleField?.textColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
        subtitleField?.textColor = emphasized ? .alternateSelectedControlTextColor : (isEnabled ? .secondaryLabelColor : .labelColor)
        chevron.contentTintColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
    }

    private func refreshPaint() { paint.needsDisplay = true }

    private static func field(_ text: String, style: NSFont.TextStyle, scale: CGFloat) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = AKProfileUI.font(style, scale: scale)
        field.maximumNumberOfLines = 0
        field.lineBreakMode = .byWordWrapping
        field.translatesAutoresizingMaskIntoConstraints = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        return field
    }

    private static func hide(_ view: NSView) {
        view.setAccessibilityElement(false)
        view.setAccessibilityChildren([])
        view.setAccessibilityChildrenInNavigationOrder([])
        if let field = view as? NSTextField { field.cell?.setAccessibilityElement(false) }
        if let image = view as? NSImageView { image.cell?.setAccessibilityElement(false) }
        view.subviews.forEach(hide)
    }
}

/// The standalone material paints normally but never claims hits from the action above it.
@MainActor
private final class AKProfileNavigationBacking: AKCardView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A transparent child paints above the card backing without covering the content or intercepting input.
@MainActor
private final class AKProfileNavigationPaint: NSView {
    weak var row: AKProfileNavigationRow?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { row?.drawNavigation(in: bounds) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
        setAccessibilityChildrenInNavigationOrder([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}
#endif
