import SwiftUI
#if os(macOS)
import AppKit
#endif

// MARK: - Row toggle

/// A Settings switch whose whole card row is its touch target, like the web `ToggleRow`
/// (the row is the button): the title and description flip the switch too, and the
/// element is at least 44 pt tall (HIG Accessibility › Mobility: "iOS, iPadOS 44×44pt"
/// default; issue #496). It stays the system switch, so VoiceOver reads one switch with
/// the row's label, value and hint.
///
/// Applied on iOS and iPadOS only: Mac Settings rows keep the 28 pt control size.
/// Pattern `settings-toggle-row` (`.agents/patterns/settings-toggle-row.md`).
struct SettingsRowToggleStyle: ToggleStyle {
    /// The row's minimum touch height, the iOS default target size.
    static let minimumHeight: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        SettingsRowToggle(configuration: configuration)
    }
}

/// A system Toggle that keeps an enabled setting unchanged until turn-off is confirmed.
struct ConfirmableSettingsToggle: View {
    let title: String
    let detail: String?
    @Binding private var isOn: Bool
    let confirmOff: Bool
    let onRequestOff: () -> Void
    var interceptsTransition: ((Bool) -> Bool)? = nil
    var onIntercept: ((Bool) -> Void)? = nil

    init(
        title: String, detail: String? = nil, isOn: Binding<Bool>,
        confirmOff: Bool, onRequestOff: @escaping () -> Void,
        interceptsTransition: ((Bool) -> Bool)? = nil, onIntercept: ((Bool) -> Void)? = nil
    ) {
        self.title = title
        self.detail = detail
        _isOn = isOn
        self.confirmOff = confirmOff
        self.onRequestOff = onRequestOff
        self.interceptsTransition = interceptsTransition
        self.onIntercept = onIntercept
    }

    var body: some View {
        #if os(macOS)
        HStack(spacing: 12) {
            SettingLabel(title, detail: detail)
                .accessibilityHidden(true)
            Spacer(minLength: 12)
            ConfirmableMacSwitch(
                isOn: $isOn,
                confirmOff: confirmOff,
                onRequestOff: onRequestOff,
                interceptsTransition: interceptsTransition, onIntercept: onIntercept,
                accessibilityLabel: detail.map { "\(title), \($0)" } ?? title
            )
        }
        #else
        ZStack(alignment: .trailing) {
            Toggle(isOn: Self.guardedBinding(
                isOn: $isOn, confirmOff: confirmOff,
                onRequestOff: onRequestOff, interceptsTransition: interceptsTransition, onIntercept: onIntercept
            )) {
                SettingLabel(title, detail: detail)
            }
            .toggleStyle(.switch)
            .allowsHitTesting(!(interceptsTransition?(!isOn) ?? (isOn && confirmOff)))

            if interceptsTransition?(!isOn) ?? (isOn && confirmOff) {
                Color.clear
                    .frame(width: switchWidth, height: switchHeight)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if let onIntercept { onIntercept(!isOn) } else { onRequestOff() }
                    }
            }
        }
        #endif
    }

    static func guardedBinding(
        isOn: Binding<Bool>, confirmOff: Bool,
        onRequestOff: @escaping () -> Void,
        interceptsTransition: ((Bool) -> Bool)? = nil, onIntercept: ((Bool) -> Void)? = nil
    ) -> Binding<Bool> {
        Binding(
            get: { isOn.wrappedValue },
            set: { next in
                if interceptsTransition?(next) == true {
                    if let onIntercept { onIntercept(next) } else { onRequestOff() }
                } else if !next && confirmOff && interceptsTransition == nil {
                    onRequestOff()
                } else {
                    isOn.wrappedValue = next
                }
            }
        )
    }

    private var switchWidth: CGFloat { 51 }
    private var switchHeight: CGFloat { 31 }
}

#if os(macOS)
@MainActor
private struct ConfirmableMacSwitch: NSViewRepresentable {
    @Binding var isOn: Bool
    let confirmOff: Bool
    let onRequestOff: () -> Void
    var interceptsTransition: ((Bool) -> Bool)?
    var onIntercept: ((Bool) -> Void)?
    let accessibilityLabel: String

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> InterceptingNSSwitch {
        let control = InterceptingNSSwitch()
        control.target = context.coordinator
        control.action = #selector(Coordinator.valueChanged(_:))
        control.translatesAutoresizingMaskIntoConstraints = false
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.isOn = isOn
        control.confirmOff = confirmOff
        control.onRequestOff = onRequestOff
        control.interceptsTransition = interceptsTransition
        control.onIntercept = onIntercept
        control.setAccessibilityLabel(accessibilityLabel)
        control.setAccessibilityValue(isOn ? "1" : "0")
        return control
    }

    func updateNSView(_ control: InterceptingNSSwitch, context: Context) {
        context.coordinator.parent = self
        control.isOn = isOn
        control.confirmOff = confirmOff
        control.onRequestOff = onRequestOff
        control.interceptsTransition = interceptsTransition
        control.onIntercept = onIntercept
        control.setAccessibilityLabel(accessibilityLabel)
        control.setAccessibilityValue(isOn ? "1" : "0")
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: ConfirmableMacSwitch

        init(parent: ConfirmableMacSwitch) {
            self.parent = parent
        }

        @objc func valueChanged(_ sender: InterceptingNSSwitch) {
            parent.isOn = sender.isOn
        }
    }
}

@MainActor
private final class InterceptingNSSwitch: NSSwitch {
    var confirmOff = false
    var onRequestOff: () -> Void = {}
    var interceptsTransition: ((Bool) -> Bool)?
    var onIntercept: ((Bool) -> Void)?

    var isOn: Bool {
        get { state == .on }
        set { state = newValue ? .on : .off }
    }

    override func mouseDown(with event: NSEvent) {
        if intercepts { intercept() } else { super.mouseDown(with: event) }
    }

    override func keyDown(with event: NSEvent) {
        if intercepts,
           event.charactersIgnoringModifiers == " " || event.keyCode == 49 {
            intercept()
            return
        }
        super.keyDown(with: event)
    }

    override func performClick(_ sender: Any?) {
        if intercepts { intercept() } else { super.performClick(sender) }
    }

    override func accessibilityPerformPress() -> Bool {
        if intercepts {
            intercept()
            return true
        }
        return super.accessibilityPerformPress()
    }

    private var intercepts: Bool { interceptsTransition?(!isOn) ?? (isOn && confirmOff) }
    private func intercept() {
        if let onIntercept { onIntercept(!isOn) } else { onRequestOff() }
    }
}

/// The native Mac checkbox, with the same pre-flip guard as the switch.
struct ConfirmableSettingsCheckbox: View {
    let title: String
    let detail: String?
    @Binding var isOn: Bool
    var interceptsTransition: (Bool) -> Bool = { _ in false }
    var onIntercept: (Bool) -> Void = { _ in }
    var body: some View {
        HStack(spacing: 12) {
            SettingLabel(title, detail: detail).accessibilityHidden(true)
            Spacer(minLength: 12)
            CheckboxControl(
                isOn: $isOn,
                label: detail.map { "\(title), \($0)" } ?? title,
                interceptsTransition: interceptsTransition,
                onIntercept: onIntercept
            )
        }
    }
}

@MainActor
private struct CheckboxControl: NSViewRepresentable {
    @Binding var isOn: Bool
    let label: String
    let interceptsTransition: (Bool) -> Bool
    let onIntercept: (Bool) -> Void
    func makeNSView(context: Context) -> InterceptingNSCheckbox {
        let control = InterceptingNSCheckbox(checkboxWithTitle: "", target: context.coordinator, action: #selector(Coordinator.change))
        updateNSView(control, context: context)
        return control
    }
    func updateNSView(_ control: InterceptingNSCheckbox, context: Context) {
        context.coordinator.parent = self
        control.state = isOn ? .on : .off
        control.interceptsTransition = interceptsTransition
        control.onIntercept = onIntercept
        control.setAccessibilityLabel(label)
    }
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    @MainActor final class Coordinator: NSObject {
        var parent: CheckboxControl
        init(parent: CheckboxControl) { self.parent = parent }
        @objc func change(_ sender: NSButton) { parent.isOn = sender.state == .on }
    }
}

@MainActor
private final class InterceptingNSCheckbox: NSButton {
    var interceptsTransition: (Bool) -> Bool = { _ in false }
    var onIntercept: (Bool) -> Void = { _ in }
    private var intercepts: Bool { interceptsTransition(state != .on) }
    private func intercept() { onIntercept(state != .on) }
    override func mouseDown(with event: NSEvent) { if intercepts { intercept() } else { super.mouseDown(with: event) } }
    override func keyDown(with event: NSEvent) {
        if intercepts, event.charactersIgnoringModifiers == " " || event.keyCode == 49 { intercept() } else { super.keyDown(with: event) }
    }
    override func performClick(_ sender: Any?) { if intercepts { intercept() } else { super.performClick(sender) } }
    override func accessibilityPerformPress() -> Bool {
        if intercepts { intercept(); return true }; return super.accessibilityPerformPress()
    }
}
#endif

/// The body of ``SettingsRowToggleStyle``: the system switch with a tappable label.
private struct SettingsRowToggle: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Toggle(isOn: configuration.$isOn) {
            // Only the label takes this tap; the switch keeps its own, so a tap never
            // flips it twice.
            configuration.label
                .frame(maxWidth: .infinity, minHeight: SettingsRowToggleStyle.minimumHeight, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard isEnabled else { return }
                    configuration.isOn.toggle()
                }
        }
        .toggleStyle(.switch)
    }
}

extension View {
    /// Make each Settings switch's whole row its touch target on touch platforms
    /// (``SettingsRowToggleStyle``); no change on the Mac.
    @ViewBuilder func settingsRowToggles() -> some View {
        #if os(macOS)
        self
        #else
        toggleStyle(SettingsRowToggleStyle())
        #endif
    }
}
