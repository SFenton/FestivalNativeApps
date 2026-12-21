#if os(macOS)
import AppKit
import FestivalCore

// MARK: - Licenses and policy

/// The build's actual third-party manifest; a direct route still has an explicit empty state.
@MainActor
final class AKLicensesController: AKPageController {
    private let entries: [SoftwareLicense]
    private let scroll = NSScrollView()

    /// - Parameters:
    ///   - context: The one process-wide session and shell.
    ///   - entries: The bundled manifest, injectable for native hosted tests.
    init(context: AKContext, entries: [SoftwareLicense] = LicenseManifest.thirdPartySoftware) {
        self.entries = entries
        super.init(context: context)
        title = "Licenses"
    }

    override var activeScrollView: NSScrollView? { scroll }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 620, height: 560))
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        AKLayout.pin(scroll, in: view)
        let document = AKScrollDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        var rows: [NSView] = []
        if context.surface == .settingsWindow {
            rows.append(AKSettingsControls.action("Back to About", trailing: "Back", identifier: "fst.settings.licenses.back") { [weak self] in
                self?.context.navigator?.openSettings(.about)
            })
        }
        if entries.isEmpty {
            let empty = AKSettingsControls.label("This build has no external Swift package dependencies — every module (FestivalCore, FestivalDesign, FestivalUI) is first-party. This list updates the day one is added.")
            AKLayout.label(empty, "fst.licenses.empty", "This build has no external Swift package dependencies — every module (FestivalCore, FestivalDesign, FestivalUI) is first-party. This list updates the day one is added.", role: .staticText)
            empty.setAccessibilityChildren([])
            rows.append(empty)
        } else {
            rows += entries.map { entry in
                let row = AKSettingsControls.action(entry.name, detail: entry.versionOrRole, trailing: entry.licenseType,
                                                    identifier: "fst.licenses.\(entry.id)", hint: "Shows the full license text") { [weak self] in
                    guard let self else { return }
                    AKLicenseDetailController(entry: entry, context: self.context).present(from: self.view.window)
                }
                row.setAccessibilityValue([entry.versionOrRole, entry.licenseType].joined(separator: ", "))
                return row
            }
        }
        let section = AKSettingsControls.section("Third-Party Software", subtitle: "Open source packages bundled in this build.", rows: rows)
        let column = AKSettingsControls.stack([section], spacing: 28)
        document.addSubview(column)
        let preferredWidth = column.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -40)
        preferredWidth.priority = .init(999)
        NSLayoutConstraint.activate([
            preferredWidth,
            column.leadingAnchor.constraint(greaterThanOrEqualTo: document.leadingAnchor, constant: 20),
            column.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -20),
            column.topAnchor.constraint(equalTo: document.topAnchor, constant: 20),
            column.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -32),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: 680),
            column.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
        ])
    }
}

/// A selectable, verbatim third-party license, with native dismissal and focus return.
@MainActor
final class AKLicenseDetailController: NSViewController {
    private let entry: SoftwareLicense
    private let context: AKContext
    private var sheet: NSWindow?

    init(entry: SoftwareLicense, context: AKContext) {
        self.entry = entry
        self.context = context
        super.init(nibName: nil, bundle: nil)
        title = "\(entry.name) · \(entry.licenseType)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 620, height: 560))
        preferredContentSize = view.frame.size
        let heading = AKLicenseHeading(wrappingLabelWithString: "\(entry.name) · \(entry.licenseType)")
        heading.licenseType = entry.licenseType
        heading.font = .preferredFont(forTextStyle: .title2)
        heading.maximumNumberOfLines = 0
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heading.translatesAutoresizingMaskIntoConstraints = false
        AKLayout.label(heading, "fst.licenses.close.title", entry.name, role: .staticText)
        AKLayout.heading(heading)
        let close = NSButton(title: "Close", target: self, action: #selector(closeSheet))
        close.bezelStyle = .rounded
        AKLayout.label(close, "fst.licenses.close", "Close", role: .button)
        close.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let text = NSTextView()
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        text.string = entry.licenseText
        text.textContainerInset = NSSize(width: 16, height: 12)
        text.autoresizingMask = [.width]
        scroll.documentView = text
        view.addSubview(heading)
        view.addSubview(close)
        view.addSubview(scroll)
        if let url = entry.url {
            let link = NSButton(title: url.absoluteString, target: self, action: #selector(openURL))
            link.bezelStyle = .inline
            link.isBordered = false
            link.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(link)
            NSLayoutConstraint.activate([
                link.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                link.centerYAnchor.constraint(equalTo: close.centerYAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            heading.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            heading.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            close.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            close.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.topAnchor.constraint(equalTo: close.bottomAnchor, constant: 12),
        ])
    }

    func present(from window: NSWindow?) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        sheet.title = title ?? "License"
        sheet.contentViewController = self
        sheet.isReleasedWhenClosed = false
        self.sheet = sheet
        window.beginSheet(sheet) { _ in }
    }

    override func cancelOperation(_ sender: Any?) { closeSheet() }

    @objc private func openURL() {
        if let url = entry.url { NSWorkspace.shared.open(url) }
    }

    @objc private func closeSheet() {
        guard let sheet, let parent = sheet.sheetParent else { return }
        parent.endSheet(sheet)
        self.sheet = nil
        if let content = parent.contentView { AKSettingsControls.focus("fst.licenses.\(entry.id)", in: content) }
    }
}

/// The native field otherwise returns its full visible title as its AX value, repeating the package name.
private final class AKLicenseHeading: NSTextField {
    var licenseType = ""

    override func accessibilityValue() -> String? { licenseType }
}

/// The shared privacy contract, rendered as selectable native text without a network read.
@MainActor
final class AKPrivacyController: AKPageController {
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 620, height: 560))
        preferredContentSize = view.frame.size
        title = PrivacyPolicy.current.title
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        AKLayout.pin(scroll, in: view)
        scroll.setAccessibilityIdentifier("fst.privacy-policy.content")
        let document = AKScrollDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        let date = AKSettingsControls.label(PrivacyPolicy.current.effectiveDateText)
        AKLayout.label(date, "fst.privacy-policy.effective-date", PrivacyPolicy.current.effectiveDateText, role: .staticText)
        date.setAccessibilityChildren([])
        var rows: [NSView] = [date]
        for section in PrivacyPolicy.current.sections {
            let heading = AKSettingsControls.label(section.title, heading: true)
            AKLayout.label(heading, "fst.privacy-policy.section.\(section.id)", section.title, role: .staticText)
            heading.setAccessibilityChildren([])
            rows.append(heading)
            for block in section.blocks {
                switch block {
                case let .paragraph(text): rows.append(paragraph(text, bold: false))
                case let .bullets(items):
                    for item in items { rows.append(paragraph("• \(item)", bold: true)) }
                }
            }
        }
        if context.surface == .sheet {
            rows.append(AKSettingsControls.action("Close", identifier: "fst.privacy-policy.close") { [weak self] in
                self?.context.navigator?.dismissSheet()
            })
        }
        let column = AKSettingsControls.stack(rows, spacing: 14)
        document.addSubview(column)
        let preferredWidth = column.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -40)
        preferredWidth.priority = .init(999)
        NSLayoutConstraint.activate([
            preferredWidth,
            column.leadingAnchor.constraint(greaterThanOrEqualTo: document.leadingAnchor, constant: 20),
            column.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -20),
            column.topAnchor.constraint(equalTo: document.topAnchor, constant: 20),
            column.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -32),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: 680),
            column.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
        ])
    }

    private func paragraph(_ text: String, bold: Bool) -> NSView {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .preferredFont(forTextStyle: .body)
        field.maximumNumberOfLines = 0
        field.allowsEditingTextAttributes = true
        field.isSelectable = true
        if bold { field.attributedStringValue = NSAttributedString(PrivacyPolicy.styledText(text, boldLead: true)) }
        if !PrivacyPolicy.links(in: text).isEmpty {
            let attributed = NSMutableAttributedString(string: text)
            for link in PrivacyPolicy.links(in: text) {
                if let range = text.range(of: link.absoluteString) {
                    attributed.addAttribute(.link, value: link, range: NSRange(range, in: text))
                }
            }
            field.attributedStringValue = attributed
        }
        return field
    }
}
#endif
