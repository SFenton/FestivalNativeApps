#if os(macOS)
import AppKit
import FestivalCore

// MARK: - Native sidebar

/// A source-list sidebar with a persistent profile footer and native selection.
@MainActor
final class AKSidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    var onSelect: ((MacDestination) -> Void)?
    var onProfile: (() -> Void)?
    var onStatistics: (() -> Void)?
    var onDeselect: (() -> Void)?
    private let table = AKSidebarTable()
    private let footer = NSStackView()
    private var visible: [MacDestination] = []
    private var selected: MacDestination = .songs
    private var configuringSelection = false
    private var footerConfigured = false
    private var footerPlayer: SelectedPlayerIdentity?

    override func loadView() {
        view = NSView()
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        table.headerView = nil
        table.style = .sourceList
        table.setAccessibilityElement(true)
        table.setAccessibilityRole(.outline)
        table.setAccessibilityLabel("Sidebar")
        table.rowSizeStyle = .medium
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = false
        table.target = self
        table.action = #selector(activateDestination)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("destination"))
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        scroll.translatesAutoresizingMaskIntoConstraints = false
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.orientation = .horizontal
        footer.spacing = 8
        footer.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        view.addSubview(scroll)
        view.addSubview(footer)
        view.setAccessibilityChildren([table, footer])
        view.setAccessibilityChildrenInNavigationOrder([table, footer])
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    /// - Parameters:
    ///   - visible: The currently visible destinations.
    ///   - selected: The selected destination.
    ///   - player: The selected profile, if any.
    func configure(visible: [MacDestination], selected: MacDestination, player: SelectedPlayerIdentity?) {
        // Reloading an empty source list can select Songs before the requested row is applied.
        let wasConfiguringSelection = configuringSelection
        configuringSelection = true
        defer { configuringSelection = wasConfiguringSelection }
        self.selected = selected
        if self.visible != visible { self.visible = visible; table.reloadData() }
        if let index = visible.firstIndex(of: selected) {
            if table.selectedRow != index {
                table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            }
            table.enumerateAvailableRowViews { rowView, row in
                (rowView.view(atColumn: 0) as? NSTableCellView)?.setAccessibilitySelected(row == index)
            }
        }
        guard !footerConfigured || footerPlayer != player else { return }
        footerConfigured = true
        footerPlayer = player
        footer.arrangedSubviews.forEach { footer.removeArrangedSubview($0); $0.removeFromSuperview() }
        if let player {
            let name = NSButton(title: player.displayName, target: self, action: #selector(statistics))
            name.bezelStyle = .inline
            name.image = NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil)
            name.imagePosition = .imageLeading
            name.lineBreakMode = .byTruncatingTail
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            name.setAccessibilityIdentifier("fst.profile.sidebar.name")
            name.setAccessibilityLabel("Profile: \(player.displayName). Show Statistics")
            name.toolTip = "Show Statistics for \(player.displayName)"
            let deselect = NSButton(title: "Deselect", target: self, action: #selector(deselect))
            deselect.bezelStyle = .inline
            deselect.setAccessibilityIdentifier("fst.profile.sidebar.deselect")
            deselect.setAccessibilityLabel("Deselect Profile")
            footer.addArrangedSubview(name)
            footer.addArrangedSubview(deselect)
        } else {
            let choose = NSButton(title: "Select Profile", target: self, action: #selector(profile))
            choose.bezelStyle = .inline
            choose.image = NSImage(systemSymbolName: "person.crop.circle.badge.plus", accessibilityDescription: nil)
            choose.imagePosition = .imageLeading
            choose.setAccessibilityIdentifier("fst.profile.sidebar.select")
            choose.setAccessibilityLabel("Select Profile")
            choose.toolTip = "Select Profile (⇧⌘P)"
            footer.addArrangedSubview(choose)
        }
        footer.setAccessibilityChildren(footer.arrangedSubviews)
        footer.setAccessibilityChildrenInNavigationOrder(footer.arrangedSubviews)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard visible.indices.contains(row) else { return nil }
        let destination = visible[row]
        let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("destination"), owner: self) as? NSTableCellView
            ?? NSTableCellView()
        cell.identifier = NSUserInterfaceItemIdentifier("destination")
        if cell.textField == nil {
            let field = NSTextField(labelWithString: "")
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.textField = field
            cell.addSubview(field)
        }
        if cell.imageView == nil {
            let image = NSImageView()
            image.setAccessibilityElement(false)
            image.cell?.setAccessibilityElement(false)
            image.setAccessibilityChildren([])
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.imageView = image
            cell.addSubview(image)
            if let field = cell.textField {
                NSLayoutConstraint.activate([
                    image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
                    image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    image.widthAnchor.constraint(equalToConstant: 18),
                    image.heightAnchor.constraint(equalToConstant: 18),
                    field.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 8),
                    field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                    field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])
            }
        }
        cell.textField?.stringValue = destination.title
        cell.imageView?.image = NSImage(systemSymbolName: destination.symbol, accessibilityDescription: nil)
        cell.imageView?.contentTintColor = .controlAccentColor
        cell.toolTip = row < 9 ? "\(destination.title) (⌘\(row + 1))" : destination.title
        AKLayout.label(cell, destination.accessibilityIdentifier, destination.title, role: .row)
        cell.setAccessibilitySelected(destination == selected)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        // A click sends the control action, including a repeated click that returns to the root.
        guard !configuringSelection, !table.trackingClick, visible.indices.contains(table.selectedRow),
              visible[table.selectedRow] != selected else { return }
        activateDestination()
    }

    @objc private func activateDestination() {
        guard visible.indices.contains(table.selectedRow) else { return }
        onSelect?(visible[table.selectedRow])
    }
    @objc private func profile() { onProfile?() }
    @objc private func statistics() { onStatistics?() }
    @objc private func deselect() { onDeselect?() }
}

/// Expose the named destination cells, not the table's unnamed accessibility row proxies.
@MainActor
private final class AKSidebarTable: NSTableView {
    private(set) var trackingClick = false

    override func mouseDown(with event: NSEvent) {
        trackingClick = true
        defer { trackingClick = false }
        super.mouseDown(with: event)
    }

    override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? {
        (0..<numberOfRows).compactMap { view(atColumn: 0, row: $0, makeIfNecessary: false) }
    }
}
#endif
