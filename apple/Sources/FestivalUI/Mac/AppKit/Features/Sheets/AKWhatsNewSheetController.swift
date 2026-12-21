#if os(macOS)
import AppKit
import FestivalCore

// MARK: - What's New

/// The native scrolling changelog. Release notes remain the shared, hardcoded Apple catalog.
@MainActor
final class AKWhatsNewSheetController: AKSheetsController {
    private let scroll = NSScrollView()
    private let contents = NSStackView()
    private let dismiss = NSButton(title: "Dismiss", target: nil, action: nil)
    private let launcher: WhatsNewLauncher
    private let entries: [ChangelogEntry]
    private var claimed = false
    private var identifiers: Set<String> = []

    /// - Parameters:
    ///   - context: The active shell and shared first-run coordinator.
    ///   - launcher: The process launcher, or an isolated hosted-test launcher.
    ///   - entries: The shared display entries, or explicit hosted changelog data.
    init(context: AKContext, launcher: WhatsNewLauncher = .shared, entries: [ChangelogEntry] = Changelog.displayEntries()) {
        self.launcher = launcher
        self.entries = Changelog.displayEntries(entries)
        super.init(
            heading: WhatsNewSheet.title(version: WhatsNewGate.appVersion()), closeID: "fst.whats-new.close",
            size: NSSize(width: 620, height: 680), context: context
        )
    }

    override func buildBody(in container: NSView) {
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let document = AKScrollDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        contents.orientation = .vertical
        contents.alignment = .leading
        contents.spacing = 8
        contents.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(contents)
        scroll.documentView = document
        container.addSubview(scroll)
        dismiss.target = self
        dismiss.action = #selector(closeSheet)
        dismiss.bezelStyle = .rounded
        dismiss.keyEquivalent = "\r"
        AKLayout.label(dismiss, "fst.whats-new.dismiss", "Dismiss", role: .button)
        dismiss.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(dismiss)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: dismiss.topAnchor, constant: -12),
            contents.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20),
            contents.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20),
            contents.topAnchor.constraint(equalTo: document.topAnchor, constant: 12),
            contents.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -20),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            dismiss.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            dismiss.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            dismiss.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
            dismiss.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        for (entryIndex, entry) in entries.enumerated() {
            if let heading = entry.displayHeading {
                add(heading, style: .title2, identifier: identifier("entry", path: [entryIndex]), heading: true)
            }
            for (sectionIndex, section) in entry.sections.enumerated() {
                if !section.title.isEmpty {
                    add(section.displayTitle, style: .headline, identifier: identifier("section", path: [entryIndex, sectionIndex]), heading: true)
                }
                for (itemIndex, item) in section.items.enumerated() {
                    add(item, style: .body, identifier: identifier("item", path: [entryIndex, sectionIndex, itemIndex]), heading: false)
                }
                if let last = contents.arrangedSubviews.last { contents.setCustomSpacing(20, after: last) }
            }
        }
        onSheetClose = { [weak self] in
            guard let self else { return }
            self.launcher.finish(in: self.context.session.firstRunCenter)
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        let center = context.session.firstRunCenter
        if center.activeKey == nil { claimed = center.claim(WhatsNewGate.slotKey) }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        if claimed { context.session.firstRunCenter.release(WhatsNewGate.slotKey) }
    }

    override func initialFocus() -> NSView? { scroll }

    private func identifier(_ kind: String, path: [Int]) -> String {
        let base = "fst.whats-new.\(kind)"
        if identifiers.insert(base).inserted { return base }
        return base + "." + path.map(String.init).joined(separator: ".")
    }

    private func add(_ text: String, style: NSFont.TextStyle, identifier: String, heading: Bool) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .preferredFont(forTextStyle: style)
        label.maximumNumberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        AKLayout.label(label, identifier, text, role: .staticText)
        if heading {
            AKLayout.heading(label)
            contents.addArrangedSubview(label)
            label.widthAnchor.constraint(equalTo: contents.widthAnchor).isActive = true
        } else {
            let bullet = AKWhatsNewBullet()
            bullet.translatesAutoresizingMaskIntoConstraints = false
            bullet.widthAnchor.constraint(equalToConstant: 10).isActive = true
            bullet.heightAnchor.constraint(equalToConstant: max(18, label.font?.pointSize ?? 18)).isActive = true
            let row = NSStackView(views: [bullet, label])
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = 6
            row.translatesAutoresizingMaskIntoConstraints = false
            row.setAccessibilityElement(false)
            contents.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: contents.widthAnchor).isActive = true
        }
    }
}

/// A visual bullet, absent from the native accessibility tree.
@MainActor
private final class AKWhatsNewBullet: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let font = NSFont.preferredFont(forTextStyle: .body)
        let text = NSAttributedString(string: "•", attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        text.draw(at: NSPoint(x: 0, y: max(0, (bounds.height - text.size().height) / 2)))
    }
}
#endif
