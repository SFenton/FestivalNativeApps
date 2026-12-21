#if os(macOS)
import AppKit
import FestivalCore
import FestivalDesign

// MARK: - Settings form controls

/// Visual companion to the spoken Service Info phase; unknown totals never imply zero progress.
@MainActor
final class AKServiceProgressBar: NSView {
    private let fill = CALayer()
    private let sweep = ServiceProgressSweepView(frame: .zero)
    private var percent: Double?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 10).isActive = true
        setAccessibilityIdentifier("fst.settings.service-info.progress")
        setAccessibilityElement(false)
        wantsLayer = true
        layer?.backgroundColor = BrandTokens.surfaceMuted.cgColor
        layer?.cornerRadius = 5
        layer?.masksToBounds = true
        fill.backgroundColor = BrandTokens.accentPurple.cgColor
        fill.cornerRadius = 5
        layer?.addSublayer(fill)
        sweep.apply(color: BrandTokens.accentPurple.cgColor)
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSWindow.didChangeOcclusionStateNotification, UserDefaults.didChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(refreshMotion), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshMotion),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// - Parameter value: Percent complete, or nil for an unknown total.
    func setPercent(_ value: Double?) {
        guard percent != value else { return }
        percent = value
        needsLayout = true
        refreshMotion()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshMotion()
    }

    @objc private func refreshMotion() {
        let inputs = AKLayout.displayInputs
        updateMotion(active: window?.occlusionState.contains(.visible) == true && (inputs?.active ?? NSApp.isActive),
                     reduceMotion: AKLayout.reduceMotion, still: inputs?.still ?? DebugAnimationOverride.stillBackground)
    }

    /// Apply the current activity and accessibility policy without restarting an unchanged sweep.
    func updateMotion(active: Bool, reduceMotion: Bool, still: Bool) {
        if ServiceProgressBar.sweeps(percent: percent, reduceMotion: reduceMotion, sceneActive: active, still: still) {
            if sweep.superview == nil {
                sweep.frame = bounds
                addSubview(sweep)
            }
        } else {
            sweep.removeFromSuperview()
        }
    }

    override func layout() {
        super.layout()
        sweep.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = CGRect(x: 0, y: 0, width: bounds.width * min(100, max(0, percent ?? 0)) / 100, height: bounds.height)
        CATransaction.commit()
    }
}

/// The native Mac Settings form uses system controls and the shared card surface; no
/// feature-specific materials or SwiftUI hosting are introduced.
@MainActor
enum AKSettingsControls {
    static let minimumTarget: CGFloat = 28

    static func label(_ title: String, detail: String? = nil, heading: Bool = false) -> NSStackView {
        var views: [NSView] = [titleField(title, heading: heading)]
        if let detail { views.append(detailField(detail)) }
        return stack(views, spacing: 4)
    }

    static func titleField(_ title: String, heading: Bool = false) -> NSTextField {
        let text = NSTextField(wrappingLabelWithString: title)
        text.font = .preferredFont(forTextStyle: heading ? .title2 : .body)
        text.textColor = .labelColor
        text.maximumNumberOfLines = 0
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return text
    }

    static func detailField(_ title: String) -> NSTextField {
        let text = NSTextField(wrappingLabelWithString: title)
        text.font = .preferredFont(forTextStyle: .subheadline)
        text.textColor = .secondaryLabelColor
        text.maximumNumberOfLines = 0
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return text
    }

    static func stack(_ views: [NSView], spacing: CGFloat = 12, horizontal: Bool = false) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = horizontal ? .horizontal : .vertical
        stack.alignment = horizontal ? .centerY : .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        if !horizontal { stack.setHuggingPriority(.defaultLow, for: .horizontal) }
        return stack
    }

    static func section(_ title: String, subtitle: String? = nil, identifier: String? = nil,
                        rows: [NSView]) -> NSView {
        let heading = label(title, detail: subtitle, heading: true)
        if let identifier {
            AKLayout.label(heading, identifier, title, role: .group)
            heading.setAccessibilityChildren([])
        }
        let card = AKCardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        let contents = stack(rows, spacing: 8)
        contents.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(contents)
        NSLayoutConstraint.activate([
            contents.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            contents.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            contents.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            contents.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
        ])
        for row in rows { row.widthAnchor.constraint(equalTo: contents.widthAnchor).isActive = true }
        let group = stack([heading, card], spacing: 8)
        heading.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
        card.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
        return group
    }

    /// - Returns: A one-element native switch. The whole row is a single AX target.
    static func toggle(_ title: String, detail: String? = nil, identifier: String,
                       hint: String? = nil, value: Bool, enabled: Bool = true,
                       on: @escaping (Bool) -> Void) -> AKSettingsToggle {
        AKSettingsToggle(title, detail: detail, identifier: identifier, hint: hint,
                         value: value, enabled: enabled, on: on)
    }

    static func action(_ title: String, detail: String? = nil, trailing: String? = nil,
                       identifier: String, hint: String? = nil, destructive: Bool = false,
                       action: @escaping () -> Void) -> AKSettingsAction {
        AKSettingsAction(title, detail: detail, trailing: trailing, identifier: identifier,
                         hint: hint, destructive: destructive, action: action)
    }

    static func value(_ title: String, value: String, detail: String? = nil,
                      identifier: String, spoken: String? = nil) -> NSView {
        AKSettingsValueRow(title, value: value, detail: detail, identifier: identifier, spoken: spoken)
    }

    static func choice(_ title: String, detail: String, identifier: String, options: [String],
                       selected: Int, change: @escaping (Int) -> Void) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let leading = label(title, detail: detail)
        let button = AKSettingsPopup(options: options, selected: selected, change: change)
        AKLayout.label(button, identifier, title, role: .popUpButton)
        button.setAccessibilityValue(options.indices.contains(selected) ? options[selected] : nil)
        let content = stack([leading, button], horizontal: true)
        AKLayout.pin(content, in: row)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: minimumTarget).isActive = true
        return row
    }

    /// A native confirmation with leading Cancel and a trailing destructive action.
    static func confirm(_ title: String, message: String, cancel: String? = "Cancel",
                        confirm: String, cancelID: String? = nil, confirmID: String? = nil,
                        destructive: Bool = true, from window: NSWindow?, action: @escaping (Bool) -> Void) {
        guard let window, window.attachedSheet == nil else { action(false); return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        let accept = alert.addButton(withTitle: confirm)
        accept.hasDestructiveAction = destructive
        if let cancel {
            let decline = alert.addButton(withTitle: cancel)
            decline.keyEquivalent = "\u{1b}"
            if let cancelID { decline.setAccessibilityIdentifier(cancelID) }
        } else {
            accept.keyEquivalent = "\r"
        }
        alert.layout()
        if let confirmID { accept.setAccessibilityIdentifier(confirmID) }
        if let cancelID { alert.buttons.dropFirst().first?.setAccessibilityIdentifier(cancelID) }
        alert.beginSheetModal(for: window) { response in
            action(response == .alertFirstButtonReturn)
        }
    }

    static func focus(_ identifier: String, in root: NSView) {
        guard let target = find(identifier, in: root) else { return }
        let keyboard = target is AKSettingsToggle ? firstSwitch(in: target) ?? target
            : (target as? AKSettingsReorder)?.arrangedSubviews.first ?? target
        root.window?.makeFirstResponder(keyboard)
        if NSWorkspace.shared.isVoiceOverEnabled {
            NSAccessibility.post(element: target, notification: .focusedUIElementChanged)
        }
    }

    private static func firstSwitch(in view: NSView) -> NSSwitch? {
        if let control = view as? NSSwitch { return control }
        for child in view.subviews {
            if let control = firstSwitch(in: child) { return control }
        }
        return nil
    }

    static func find(_ identifier: String, in view: NSView) -> NSView? {
        if view.accessibilityIdentifier() == identifier { return view }
        for child in view.subviews {
            if let found = find(identifier, in: child) { return found }
        }
        return nil
    }
}

/// The shared fit policy rendered with native wrapping fields and a single static AX item.
@MainActor
final class AKSettingsValueRow: NSView {
    private let title: String
    private let titleField: NSTextField
    private var detailField: NSTextField?
    private let valueField: NSTextField
    private let leading: NSStackView
    private let content: NSStackView
    private let stackedValueWidth: NSLayoutConstraint
    private var spoken: String?

    init(_ title: String, value: String, detail: String?, identifier: String, spoken: String?) {
        self.title = title
        self.spoken = spoken
        let field = NSTextField(wrappingLabelWithString: title)
        field.font = .preferredFont(forTextStyle: .body)
        field.textColor = .labelColor
        field.maximumNumberOfLines = 0
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleField = field
        let leadingStack = AKSettingsControls.stack([field], spacing: 4)
        leading = leadingStack
        let valueText = NSTextField(wrappingLabelWithString: value)
        valueField = valueText
        let contentStack = AKSettingsControls.stack([leadingStack, valueText], horizontal: true)
        content = contentStack
        stackedValueWidth = valueText.widthAnchor.constraint(equalTo: contentStack.widthAnchor)
        super.init(frame: .zero)
        valueField.font = .preferredFont(forTextStyle: .body)
        valueField.maximumNumberOfLines = 0
        valueField.lineBreakMode = .byWordWrapping
        valueField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        valueField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        content.spacing = SettingsValueRowLayout.inlineGap
        content.setHuggingPriority(.defaultLow, for: .horizontal)
        stackedValueWidth.priority = .required
        stackedValueWidth.isActive = false
        translatesAutoresizingMaskIntoConstraints = false
        AKLayout.pin(content, in: self)
        leading.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor).isActive = true
        valueField.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor).isActive = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: AKSettingsControls.minimumTarget).isActive = true
        AKLayout.label(self, identifier, SettingsValueRowLayout.spokenLabel(title: title, detail: detail), role: .staticText)
        setAccessibilityValue(spoken ?? value)
        setAccessibilityChildren([])
        setDetail(detail)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var acceptsFirstResponder: Bool { accessibilityIdentifier() == "fst.settings.sync-storage" }

    override func layout() {
        let titleWidth = titleField.stringValue.size(withAttributes: [.font: titleField.font ?? .systemFont(ofSize: NSFont.systemFontSize)]).width
        let valueWidth = valueField.stringValue.size(withAttributes: [.font: valueField.font ?? .systemFont(ofSize: NSFont.systemFontSize)]).width
        let inline = SettingsValueRowLayout.fitsInline(titleWidth: ceil(titleWidth), valueWidth: ceil(valueWidth),
                                                        available: bounds.width)
        if inline != (content.orientation == .horizontal) {
            content.orientation = inline ? .horizontal : .vertical
            content.alignment = inline ? .centerY : .leading
            content.spacing = inline ? SettingsValueRowLayout.inlineGap : SettingsValueRowLayout.stackSpacing
            stackedValueWidth.isActive = !inline
        }
        valueField.setContentHuggingPriority(inline ? .required : .defaultLow, for: .horizontal)
        if inline { valueField.alignment = .right } else { valueField.alignment = .left }
        super.layout()
    }

    /// Update the native value and any supporting text without replacing the AX item.
    /// - Parameters:
    ///   - value: The current visible value.
    ///   - detail: Optional supporting text, if supplied.
    func setValue(_ value: String, detail: String? = nil) {
        valueField.stringValue = value
        setDetail(detail)
        setAccessibilityValue(spoken ?? value)
        needsLayout = true
    }

    private func setDetail(_ detail: String?) {
        if let detail, !detail.isEmpty {
            if detailField == nil {
                let field = NSTextField(wrappingLabelWithString: detail)
                field.font = .preferredFont(forTextStyle: .subheadline)
                field.textColor = .secondaryLabelColor
                field.maximumNumberOfLines = 0
                field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                leading.addArrangedSubview(field)
                detailField = field
            } else { detailField?.stringValue = detail }
        } else if let field = detailField {
            leading.removeArrangedSubview(field)
            field.removeFromSuperview()
            detailField = nil
        }
        setAccessibilityLabel(SettingsValueRowLayout.spokenLabel(title: title, detail: detail))
    }
}

/// A row-sized switch; `Space` requests OFF without moving its knob when confirmation is needed.
@MainActor
final class AKSettingsToggle: NSView {
    private let control = NSSwitch()
    private let titleField: NSTextField
    private let detailField: NSTextField?
    private let hint: String?
    private var callback: (Bool) -> Void
    private var confirmsOff = false
    private var current: Bool
    private var allowed: Bool

    init(_ title: String, detail: String?, identifier: String, hint: String?, value: Bool,
         enabled: Bool, on: @escaping (Bool) -> Void) {
        self.hint = hint
        current = value
        allowed = enabled
        callback = on
        titleField = AKSettingsControls.titleField(title)
        detailField = detail.map(AKSettingsControls.detailField)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        control.target = self
        control.action = #selector(changed)
        control.controlSize = .mini
        control.state = value ? .on : .off
        control.setAccessibilityElement(false)
        var labels: [NSView] = [titleField]
        if let detailField { labels.append(detailField) }
        let leading = AKSettingsControls.stack(labels, spacing: 4)
        let content = AKSettingsControls.stack([leading, control], horizontal: true)
        AKLayout.pin(content, in: self)
        heightAnchor.constraint(greaterThanOrEqualToConstant: AKSettingsControls.minimumTarget).isActive = true
        leading.widthAnchor.constraint(greaterThanOrEqualToConstant: 100).isActive = true
        AKLayout.label(self, identifier, title, role: .checkBox)
        setAccessibilityChildren([])
        set(value, enabled: enabled)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var acceptsFirstResponder: Bool { false }
    override func accessibilityPerformPress() -> Bool { guard allowed else { return false }; requestToggle(); return true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { requestToggle() } else { super.keyDown(with: event) }
    }

    /// - Parameters:
    ///   - value: The current checked state.
    ///   - enabled: Whether the switch accepts changes.
    ///   - disabledReason: The optional reason spoken while the switch is unavailable.
    func set(_ value: Bool, enabled: Bool = true, disabledReason: String? = nil) {
        current = value
        allowed = enabled
        control.state = value ? .on : .off
        control.isEnabled = enabled
        titleField.isEnabled = enabled
        titleField.textColor = enabled ? .labelColor : .disabledControlTextColor
        detailField?.isEnabled = enabled
        detailField?.textColor = enabled ? .secondaryLabelColor : .disabledControlTextColor
        setAccessibilityHelp(enabled ? (hint ?? detailField?.stringValue) : (disabledReason ?? hint ?? detailField?.stringValue))
        setAccessibilityValue(NSNumber(value: value))
        setAccessibilityEnabled(enabled)
    }

    func confirmOff() { confirmsOff = true }

    @objc private func changed() {
        control.state = current ? .on : .off
        requestToggle()
    }

    private func requestToggle() {
        guard allowed else { return }
        let value = !current
        if confirmsOff && !value { callback(value); return }
        set(value, enabled: allowed)
        callback(value)
    }
}

/// Native settings action: a whole row, with a descriptive AX name.
@MainActor
final class AKSettingsAction: NSView {
    private let action: () -> Void
    private var enabled = true

    init(_ title: String, detail: String?, trailing: String?, identifier: String, hint: String?,
         destructive: Bool, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        var views: [NSView] = [AKSettingsControls.label(title, detail: detail)]
        if let trailing {
            let text = NSTextField(labelWithString: trailing)
            text.textColor = destructive ? .systemRed : .linkColor
            text.font = .preferredFont(forTextStyle: .body)
            text.setContentHuggingPriority(.required, for: .horizontal)
            views.append(text)
        }
        let content = AKSettingsControls.stack(views, horizontal: true)
        AKLayout.pin(content, in: self)
        heightAnchor.constraint(greaterThanOrEqualToConstant: AKSettingsControls.minimumTarget).isActive = true
        AKLayout.label(self, identifier, title, role: .button)
        setAccessibilityEnabled(enabled)
        setAccessibilityHelp(hint ?? detail)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var acceptsFirstResponder: Bool { enabled }
    override func accessibilityPerformPress() -> Bool { guard enabled else { return false }; action(); return true }
    override func mouseDown(with event: NSEvent) {
        guard enabled else { return }
        window?.makeFirstResponder(self)
        action()
    }
    override func keyDown(with event: NSEvent) {
        if enabled && (event.keyCode == 36 || event.keyCode == 49) { action() } else { super.keyDown(with: event) }
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        alphaValue = enabled ? 1 : 0.45
        setAccessibilityEnabled(enabled)
    }
}

/// Keeps a pop-up's spoken value in sync as soon as a native choice is made.
@MainActor
private final class AKSettingsPopup: NSPopUpButton {
    private let change: (Int) -> Void

    init(options: [String], selected: Int, change: @escaping (Int) -> Void) {
        self.change = change
        super.init(frame: .zero, pullsDown: false)
        translatesAutoresizingMaskIntoConstraints = false
        addItems(withTitles: options)
        if options.indices.contains(selected) { selectItem(at: selected) }
        target = self
        action = #selector(changed)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @objc private func changed() {
        change(indexOfSelectedItem)
        setAccessibilityValue(titleOfSelectedItem)
    }
}

/// A native reorder list with button actions and accessible Move Up/Down, preserving the
/// shared settings codec and `SettingsReorder`'s bounded movement.
@MainActor
final class AKSettingsReorder: NSStackView {
    private let rowIdentifier: String
    private var values: [String]
    private var titles: [String]
    private let change: (Int, Int) -> Void

    init(identifier: String, values: [String], titles: [String], change: @escaping (Int, Int) -> Void) {
        self.rowIdentifier = identifier
        self.values = values
        self.titles = titles
        self.change = change
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 4
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityIdentifier(identifier)
        registerForDraggedTypes([.string])
        rebuild()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func rebuild() {
        let existing = Dictionary(uniqueKeysWithValues: arrangedSubviews.compactMap { view -> (String, AKSettingsReorderRow)? in
            guard let row = view as? AKSettingsReorderRow else { return nil }
            return (row.value, row)
        })
        arrangedSubviews.forEach { removeArrangedSubview($0); $0.removeFromSuperview() }
        for (index, title) in titles.enumerated() {
            let value = values[index]
            let row = existing[value] ?? AKSettingsReorderRow(value: value, identifier: "\(rowIdentifier).\(value)",
                                                              dragToken: "\(rowIdentifier):\(value)")
            row.configure(title: title, position: "\(index + 1) of \(titles.count)",
                          up: index > 0 ? { [weak self] in self?.change(index, index - 1) } : nil,
                          down: index + 1 < titles.count ? { [weak self] in self?.change(index, index + 1) } : nil)
            addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
    }

    func update(values: [String], titles: [String]) {
        guard self.values != values || self.titles != titles else { return }
        self.values = values
        self.titles = titles
        rebuild()
        needsLayout = true
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        sourceIndex(sender) == nil ? [] : .move
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        sourceIndex(sender) == nil ? [] : .move
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let from = sourceIndex(sender) else { return false }
        let point = convert(sender.draggingLocation, from: nil)
        let target = arrangedSubviews.enumerated().min {
            abs($0.element.frame.midY - point.y) < abs($1.element.frame.midY - point.y)
        }?.offset
        guard let target, target != from else { return false }
        change(from, target)
        return true
    }

    private func sourceIndex(_ sender: any NSDraggingInfo) -> Int? {
        guard let token = sender.draggingPasteboard.string(forType: .string),
              token.hasPrefix("\(rowIdentifier):") else { return nil }
        let value = String(token.dropFirst(rowIdentifier.count + 1))
        return values.firstIndex(of: value)
    }
}

@MainActor
private final class AKSettingsReorderRow: NSView, NSDraggingSource {
    let value: String
    private let title: NSTextField
    private let upButton: NSButton
    private let downButton: NSButton
    private let textWidth: NSLayoutConstraint
    private let buttonsWidth: NSLayoutConstraint
    private var up: (() -> Void)?
    private var down: (() -> Void)?
    private let dragToken: String

    init(value: String, identifier: String, dragToken: String) {
        self.value = value
        self.dragToken = dragToken
        title = NSTextField(wrappingLabelWithString: "")
        upButton = NSButton(title: "Move Up", target: nil, action: nil)
        downButton = NSButton(title: "Move Down", target: nil, action: nil)
        let buttons = AKSettingsControls.stack([upButton, downButton], spacing: 8, horizontal: true)
        let row = AKSettingsControls.stack([title, buttons], horizontal: true)
        textWidth = title.widthAnchor.constraint(equalTo: row.widthAnchor)
        buttonsWidth = buttons.widthAnchor.constraint(equalTo: row.widthAnchor)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        title.maximumNumberOfLines = 0
        title.lineBreakMode = .byWordWrapping
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        upButton.target = self
        upButton.action = #selector(moveRowUp)
        downButton.target = self
        downButton.action = #selector(moveRowDown)
        upButton.heightAnchor.constraint(greaterThanOrEqualToConstant: AKSettingsControls.minimumTarget).isActive = true
        downButton.heightAnchor.constraint(greaterThanOrEqualToConstant: AKSettingsControls.minimumTarget).isActive = true
        buttons.setHuggingPriority(.defaultHigh, for: .horizontal)
        AKLayout.pin(row, in: self)
        row.setHuggingPriority(.defaultLow, for: .horizontal)
        title.widthAnchor.constraint(lessThanOrEqualTo: row.widthAnchor).isActive = true
        buttons.widthAnchor.constraint(lessThanOrEqualTo: row.widthAnchor).isActive = true
        textWidth.isActive = false
        buttonsWidth.isActive = false
        AKLayout.label(self, identifier, "", role: .staticText)
        setAccessibilityHelp("Use Move Up or Move Down to reorder.")
        setAccessibilityChildren([])
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    /// - Parameters:
    ///   - title: The field's current visible and spoken label.
    ///   - position: The current 1-based position in the list.
    ///   - up: The action for the preceding position, if available.
    ///   - down: The action for the following position, if available.
    func configure(title: String, position: String, up: (() -> Void)?, down: (() -> Void)?) {
        self.title.stringValue = title
        self.up = up
        self.down = down
        upButton.isEnabled = up != nil
        downButton.isEnabled = down != nil
        setAccessibilityLabel(title)
        setAccessibilityValue(position)
        var actions: [NSAccessibilityCustomAction] = []
        if let up { actions.append(NSAccessibilityCustomAction(name: "Move Up", handler: { up(); return true })) }
        if let down { actions.append(NSAccessibilityCustomAction(name: "Move Down", handler: { down(); return true })) }
        setAccessibilityCustomActions(actions)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override var acceptsFirstResponder: Bool { true }
    override func layout() {
        guard let row = subviews.first as? NSStackView,
              let title = row.arrangedSubviews.first as? NSTextField,
              let buttons = row.arrangedSubviews.last as? NSStackView else { return }
        let titleWidth = title.stringValue.size(withAttributes: [.font: title.font ?? .systemFont(ofSize: NSFont.systemFontSize)]).width
        let buttonsWidth = buttons.arrangedSubviews.reduce(CGFloat(0)) { $0 + $1.fittingSize.width } + buttons.spacing
        let inline = bounds.width >= ceil(titleWidth + buttonsWidth + row.spacing)
        if inline != (row.orientation == .horizontal) {
            row.orientation = inline ? .horizontal : .vertical
            row.alignment = inline ? .centerY : .leading
            textWidth.isActive = !inline
            self.buttonsWidth.isActive = !inline
        }
        let buttonInline = bounds.width >= buttonsWidth
        if buttonInline != (buttons.orientation == .horizontal) {
            buttons.orientation = buttonInline ? .horizontal : .vertical
            buttons.alignment = buttonInline ? .centerY : .leading
        }
        super.layout()
    }
    override func mouseDragged(with event: NSEvent) {
        let item = NSPasteboardItem()
        item.setString(dragToken, forType: .string)
        let drag = NSDraggingItem(pasteboardWriter: item)
        drag.setDraggingFrame(bounds, contents: bitmapImageRepForCachingDisplay(in: bounds))
        beginDraggingSession(with: [drag], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [] : .move
    }
    @objc private func moveRowUp() { up?() }
    @objc private func moveRowDown() { down?() }
}
#endif
