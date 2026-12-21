#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Profile views

/// A native, scrollable profile surface; sections are finite, while long band lists use a table.
@MainActor
class AKProfilePage: AKPageController, AKListNavigable {
    let scroll = NSScrollView()
    let content = NSStackView()
    private let document = AKScrollDocument()
    private var anchors: [String: NSView] = [:]
    private let links = QuickLinksController()
    private var observation: NSObjectProtocol?
    private var linkObservation: AKObservation?
    private var sectionIndex: Int?

    override var activeScrollView: NSScrollView? { scroll }
    override var quickLinks: QuickLinksController? { links }
    override var primaryList: (any AKListNavigable)? { offersQuickLinks ? self : nil }
    var offersQuickLinks: Bool { false }
    var textScale: CGFloat { 1 }
    override var toolbarActions: [AKToolbarAction] {
        guard offersQuickLinks else { return [] }
        return [AKToolbarAction(NSToolbarItem.Identifier("fst.profile.quick-links"), title: "Quick Links", symbol: "list.bullet", action: #selector(showQuickLinks(_:)), isEnabled: links.isAvailable)]
    }

    var selectionCount: Int { links.sections.count }
    var selectedIndex: Int? {
        get { sectionIndex }
        set { sectionIndex = newValue.flatMap { links.sections.indices.contains($0) ? $0 : nil } }
    }
    func activateSelection() { if let index = selectedIndex { jump(links.sections[index].id) } }
    func scrollSelectionToVisible() { if let index = selectedIndex { scrollTo(links.sections[index].id) } }
    func nextSection(_ forward: Bool) {
        guard !links.sections.isEmpty else { return }
        let current = selectedIndex ?? links.sections.firstIndex(where: { $0.id == links.activeID })
        let index = current.map { $0 + (forward ? 1 : -1) } ?? (forward ? 0 : links.sections.count - 1)
        guard links.sections.indices.contains(index) else { return }
        selectedIndex = index
        jump(links.sections[index].id)
    }
    func copySelection() { if let copyText { MacCopyPolicy.copy(copyText) } }

    override func loadView() {
        view = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.contentView.postsBoundsChangedNotifications = true
        AKLayout.pin(scroll, in: view)
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 20
        content.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 24, right: 20)
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            content.topAnchor.constraint(equalTo: document.topAnchor),
            content.bottomAnchor.constraint(lessThanOrEqualTo: document.bottomAnchor),
        ])
        observation = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reportSections() }
        }
        linkObservation = AKObservation(track: { [links] in _ = links.jumpSerial }, apply: { [weak self] in
            guard let self, let target = self.links.jumpTarget else { return }
            self.scrollTo(target)
        })
    }

    isolated deinit {
        if let observation { NotificationCenter.default.removeObserver(observation) }
        linkObservation?.cancel()
    }

    /// Replaces the finite body without changing the scroll position unless a new entity is shown.
    /// - Parameters:
    ///   - views: The new document sections.
    ///   - sections: Ordered Quick Links and their anchor views.
    ///   - reset: Whether the reading position belongs to a different entity.
    func set(_ views: [NSView], sections: [(QuickLinkSection, NSView)] = [], reset: Bool = false) {
        content.arrangedSubviews.forEach { cancelArtwork($0); content.removeArrangedSubview($0); $0.removeFromSuperview() }
        for child in views {
            content.addArrangedSubview(child)
            if !(child is AKProfileButton) {
                child.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -40).isActive = true
            }
        }
        content.setAccessibilityChildren(views)
        content.setAccessibilityChildrenInNavigationOrder(views)
        document.setAccessibilityChildren(views)
        document.setAccessibilityChildrenInNavigationOrder(views)
        anchors = Dictionary(uniqueKeysWithValues: sections.map { ($0.0.id, $0.1) })
        links.configure(title: "Quick Links", explicit: sections.map(\.0))
        if reset { scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView) }
        if sectionIndex.map({ !links.sections.indices.contains($0) }) == true { sectionIndex = nil }
        view.needsLayout = true
        pageToolsDidChange()
    }

    private func cancelArtwork(_ view: NSView) {
        if let tile = view as? AKArtworkTileView { tile.cancel() }
        view.subviews.forEach(cancelArtwork)
    }

    /// Scrolls to a registered section without moving focus away from the invoking control.
    /// - Parameter id: Stable Quick Links identifier.
    func jump(_ id: String) {
        guard let target = anchors[id] else { return }
        links.jump(to: id)
        scrollTo(target: target)
    }

    private func scrollTo(_ id: String) {
        guard let target = anchors[id] else { return }
        scrollTo(target: target)
    }

    private func scrollTo(target: NSView) {
        landQuickLink(target.convert(target.bounds, to: document), in: scroll)
        reportSections()
        links.jumpDidSettle()
    }

    private func reportSections() {
        let origin = document.visibleRect.minY
        links.reportViewport(height: scroll.contentView.bounds.height, frames: anchors.mapValues { target in
            let frame = target.convert(target.bounds, to: document)
            return QuickLinkFrame(minY: frame.minY - origin, maxY: frame.maxY - origin)
        })
    }

    /// A consistently spaced section with a real native accessibility header.
    /// - Parameters:
    ///   - title: Header text.
    ///   - subtitle: Optional body copy.
    ///   - views: Section content.
    ///   - identifier: Stable accessibility identifier.
    /// - Returns: The stacked section.
    func section(_ title: String, subtitle: String? = nil, views: [NSView], identifier: String? = nil) -> NSView {
        let header = AKProfileUI.label(title, style: .title2, identifier: identifier.map { "\($0).heading" }, scale: textScale)
        AKLayout.heading(header)
        var items: [NSView] = [header]
        if let subtitle { items.append(AKProfileUI.label(subtitle, style: .subheadline, secondary: true, scale: textScale)) }
        items += views
        let stack = AKProfileUI.stack(items)
        stack.setAccessibilityChildren(items)
        stack.setAccessibilityChildrenInNavigationOrder(items)
        if let identifier {
            stack.setAccessibilityIdentifier(identifier)
            stack.setAccessibilityRole(.group)
            stack.setAccessibilityElement(false)
        }
        return stack
    }

    /// - Parameters:
    ///   - title: Status title.
    ///   - message: Explanatory copy.
    ///   - identifier: Stable accessibility identifier.
    ///   - retry: Optional recovery action.
    /// - Returns: A native empty or paused state.
    func empty(_ title: String, _ message: String, identifier: String, retry: (() -> Void)? = nil) -> NSView {
        let state = AKStateView(.empty(title, message), retry: retry)
        state.setAccessibilityIdentifier(identifier)
        expose(state)
        return state
    }

    /// - Parameters:
    ///   - issue: The service issue.
    ///   - title: Fallback title.
    ///   - identifier: Stable accessibility identifier.
    ///   - retry: Retry action.
    /// - Returns: A native recoverable state.
    func failure(_ issue: ServiceIssue, _ title: String, identifier: String, retry: @escaping () -> Void) -> NSView {
        let state = AKStateView(.failed(issue, title), retry: retry)
        state.setAccessibilityIdentifier(identifier)
        expose(state)
        return state
    }

    /// - Parameters:
    ///   - label: The readable progress label.
    ///   - identifier: Stable accessibility identifier.
    /// - Returns: A native loading state.
    func loading(_ label: String, identifier: String) -> NSView {
        let state = AKStateView(.loading(label))
        state.setAccessibilityIdentifier(identifier)
        expose(state)
        return state
    }

    /// Keeps Retry and the status copy as independently reachable native AX elements.
    func expose(_ state: AKStateView) { state.setAccessibilityElement(false) }
}

/// Small AppKit building blocks for Profile's finite sections and accessible rows.
@MainActor
enum AKProfileUI {
    static func label(_ text: String, style: NSFont.TextStyle = .body, secondary: Bool = false, identifier: String? = nil,
                      scale: CGFloat = 1) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = font(style, scale: scale)
        field.textColor = secondary ? .secondaryLabelColor : .labelColor
        field.maximumNumberOfLines = 0
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        field.setAccessibilityRole(.staticText)
        field.setAccessibilityLabel(text)
        if let identifier {
            field.setAccessibilityIdentifier(identifier)
            field.setAccessibilityElement(true)
            field.cell?.setAccessibilityElement(false)
            field.setAccessibilityChildren([])
        }
        return field
    }

    /// - Parameters:
    ///   - style: System text style.
    ///   - scale: Explicit accessibility size, in addition to the system preference.
    /// - Returns: The scaled native font.
    static func font(_ style: NSFont.TextStyle, scale: CGFloat = 1) -> NSFont {
        let base = NSFont.preferredFont(forTextStyle: style)
        return scale == 1 ? base : NSFontManager.shared.convert(base, toSize: base.pointSize * scale)
    }

    static func stack(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        for child in views where child is NSTextField || child is NSStackView || child is NSGridView || child is AKCardView || child is AKStateView || child is AKProfileHistory || child is AKProfilePercentileChart || child is AKViewAllButton {
            child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    static func button(_ title: String, identifier: String, enabled: Bool = true, scale: CGFloat = 1,
                       action: @escaping () -> Void) -> AKProfileButton {
        AKProfileButton(title: title, identifier: identifier, enabled: enabled, scale: scale, action: action)
    }

    static func card(_ view: NSView) -> NSView {
        let card = AKCardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        view.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            view.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            view.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            view.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
        ])
        return card
    }

    static func tiles(_ tiles: [StatTile], prefix: String, scope: String, scale: CGFloat = 1,
                      open: @escaping (PlayerStatLink) -> Void) -> NSView {
        let grid = AKProfileTileGrid(scale: scale)
        grid.setAccessibilityIdentifier("\(prefix).\(scope)")
        grid.setAccessibilityRole(.group)
        grid.setAccessibilityElement(false)
        var cells: [NSView] = []
        for tile in tiles {
            let title = label(tile.label, style: .caption1, secondary: true, scale: scale)
            let id = "\(prefix).\(scope).\(tile.id)"
            let value = label(tile.value, style: .title3, scale: scale)
            let rating = tile.goldStars && !tile.isPlaceholder ? AKStarRating(stars: 6, identifier: "\(id).stars") : nil
            if tile.isPlaceholder {
                let font = font(.title3, scale: scale)
                value.attributedStringValue = NSAttributedString(string: tile.value, attributes: [
                    .font: font, .foregroundColor: NSColor.clear, .backgroundColor: NSColor.labelColor.withAlphaComponent(0.16),
                ])
            }
            if tile.isGold { value.textColor = .systemYellow }
            let spokenValue = tile.isPlaceholder ? "Loading" : (rating?.spokenLabel ?? tile.value)
            let content = stack([title], spacing: 3)
            if let rating { content.addArrangedSubview(rating) }
            else {
                content.addArrangedSubview(value)
                value.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            }
            for label in [title, value] {
                label.setAccessibilityElement(false)
                label.cell?.setAccessibilityElement(false)
                label.setAccessibilityChildren([])
            }
            let cell: NSView
            if let link = tile.link {
                let button = AKProfileButton(title: tile.label, identifier: id, action: { open(link) })
                button.title = ""
                button.bezelStyle = .regularSquare
                button.isBordered = false
                button.setAccessibilityValue(spokenValue)
                button.setAccessibilityHelp(StatTilePresentation.hint(for: link))
                button.translatesAutoresizingMaskIntoConstraints = false
                button.addSubview(content)
                content.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    content.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 10),
                    content.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -10),
                    content.topAnchor.constraint(equalTo: button.topAnchor, constant: 8),
                    content.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -8),
                ])
                button.setAccessibilityChildren([])
                cell = card(button)
            } else {
                let holder = card(content)
                holder.setAccessibilityIdentifier(id)
                holder.setAccessibilityLabel(tile.label)
                holder.setAccessibilityValue(spokenValue)
                holder.setAccessibilityRole(.staticText)
                holder.setAccessibilityElement(true)
                holder.setAccessibilityChildren([])
                cell = holder
            }
            cells.append(cell)
        }
        grid.install(cells)
        return grid
    }

    static func band(_ entry: PlayerBandEntry) -> AppRoute {
        .band(bandId: entry.bandId, name: entry.membersLabel, bandType: entry.bandType, teamKey: entry.teamKey)
    }

    /// The count is shared songs, not appearances in an individual member's history.
    static func bandCount(_ entry: PlayerBandEntry) -> String {
        "\(entry.appearanceCount.formatted()) \(entry.appearanceCount == 1 ? "song" : "songs") together"
    }

    /// - Parameters:
    ///   - entry: Published members and their shared song count.
    ///   - scale: The explicit accessibility text scale.
    /// - Returns: The same visual content for grouped previews and the full table.
    static func bandContents(_ entry: PlayerBandEntry, scale: CGFloat) -> NSView {
        let members = AKBandMemberLines(entry.members, scale: scale)
        let count = label(bandCount(entry), style: .caption1, scale: scale)
        let content = stack([members, count], spacing: 8)
        hideBandContents(content)
        return content
    }

    /// - Parameters:
    ///   - entry: The band's published roster.
    ///   - width: The table's available row width.
    ///   - scale: The explicit accessibility text scale.
    /// - Returns: The height needed to paint every member and the shared count without clipping.
    static func bandRowHeight(_ entry: PlayerBandEntry, width: CGFloat, scale: CGFloat) -> CGFloat {
        let available = max(1, (width > 0 ? width : 900) - 24)
        let memberHeight = AKBandMemberLines.height(entry.members, width: available, scale: scale)
        let countHeight = AKBandMemberLines.textHeight(bandCount(entry), width: available, font: font(.caption1, scale: scale))
        return max(48, ceil(memberHeight + 8 + countHeight + 16))
    }

    /// - Parameters:
    ///   - entry: Published members and shared song count for one band.
    ///   - open: The whole row's Band Detail action.
    /// - Returns: A single accessible control containing the members, count and decorative icons.
    static func bandPreviewRow(_ entry: PlayerBandEntry, scale: CGFloat = 1, open: @escaping () -> Void) -> NSButton {
        let button = button("", identifier: "fst.player.bands.row.\(entry.id)", scale: scale, action: open)
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.setAccessibilityLabel(entry.membersLabel)
        button.setAccessibilityValue(bandCount(entry))
        button.setAccessibilityHelp("Opens band")
        let content = bandContents(entry, scale: scale)
        button.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: button.topAnchor, constant: 8),
            content.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -8),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
        ])
        button.setAccessibilityChildrenInNavigationOrder([])
        return button
    }

    /// - Parameters:
    ///   - group: The empty band group.
    ///   - scale: The explicit accessibility text scale.
    /// - Returns: One native static stop containing the empty title and next step.
    static func emptyBand(_ group: PlayerBandGroup, scale: CGFloat = 1) -> NSView {
        let title = "No Bands Yet"
        let hint = "Band lineups will appear here once this player posts band scores."
        let card = AKCardView()
        let content = stack([label(title, style: .headline, scale: scale),
                             label(hint, style: .subheadline, secondary: true, scale: scale)], spacing: 4)
        content.setAccessibilityElement(false)
        content.subviews.forEach { $0.setAccessibilityElement(false); $0.setAccessibilityChildren([]) }
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            card.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        card.setAccessibilityIdentifier("fst.player.bands.empty.\(group.rawValue)")
        card.setAccessibilityRole(.staticText)
        card.setAccessibilityLabel("\(title), \(hint)")
        card.setAccessibilityElement(true)
        card.setAccessibilityChildren([])
        return card
    }

    /// Native bundled chart artwork; the row already speaks the chart names together.
    static func instruments(_ instruments: [Instrument]) -> NSView {
        let images = instruments.compactMap { instrument -> NSImageView? in
            guard let image = InstrumentIcon.menuPlatformImage(for: instrument, keyboard: false, side: 22) else { return nil }
            let view = NSImageView(image: image)
            view.setAccessibilityElement(false)
            view.cell?.setAccessibilityElement(false)
            view.setAccessibilityChildren([])
            view.widthAnchor.constraint(equalToConstant: 22).isActive = true
            view.heightAnchor.constraint(equalToConstant: 22).isActive = true
            return view
        }
        let stack = NSStackView(views: images)
        stack.orientation = .horizontal; stack.spacing = 4
        stack.setAccessibilityElement(false)
        return stack
    }
}

/// The native band roster: names share a leading edge and each member owns only their trailing icons.
@MainActor
final class AKBandMemberLines: NSStackView {
    private static let iconSide: CGFloat = 22
    private static let iconGap: CGFloat = 4
    private static let gap: CGFloat = 8
    private var members: [BandMember]
    private var font: NSFont
    private let showsScores: Bool
    private struct Line {
        let stack: NSStackView
        let fullWidth: NSLayoutConstraint
        let name: NSTextField
        let score: NSTextField?
        let icons: [NSImageView]
    }
    private var lines: [Line] = []
    private var stacked: Bool?
    private var measuredWidth: CGFloat?

    /// - Parameters:
    ///   - members: The service roster, in reading order.
    ///   - scale: The host's accessibility text scale.
    ///   - showsScores: Whether the row represents a particular song.
    ///   - identifier: The parent row ID for reusable board decorations.
    ///   - emphasized: Whether the selected band uses bold type.
    ///   - color: The foreground chosen by the parent row.
    init(_ members: [BandMember], scale: CGFloat, showsScores: Bool = false,
         identifier: String? = nil, emphasized: Bool = false, color: NSColor = .labelColor) {
        self.members = members
        self.showsScores = showsScores
        let body = AKProfileUI.font(.body, scale: scale)
        font = emphasized ? .boldSystemFont(ofSize: body.pointSize) : body
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = showsScores ? 4 : 8
        translatesAutoresizingMaskIntoConstraints = false
        for member in members {
            let name = AKProfileUI.label("", scale: scale)
            name.lineBreakMode = .byCharWrapping
            name.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let line = NSStackView(views: [name])
            line.translatesAutoresizingMaskIntoConstraints = false
            line.spacing = Self.gap
            var trailing: [NSView] = []
            var scoreField: NSTextField?
            var images: [NSImageView] = []
            if showsScores, member.score != nil {
                let value = AKProfileUI.label("", scale: scale)
                value.setContentHuggingPriority(.required, for: .horizontal)
                trailing.append(value)
                scoreField = value
            }
            if !member.chartedInstruments.isEmpty {
                let icons = AKProfileUI.instruments(member.chartedInstruments)
                images = icons.subviews.compactMap { $0 as? NSImageView }
                trailing.append(icons)
            }
            if !trailing.isEmpty {
                let tail = NSStackView(views: trailing)
                tail.orientation = .horizontal
                tail.alignment = .centerY
                tail.spacing = Self.gap
                tail.setContentHuggingPriority(.required, for: .horizontal)
                tail.setContentCompressionResistancePriority(.required, for: .horizontal)
                line.addArrangedSubview(tail)
            }
            let fullWidth = name.widthAnchor.constraint(equalTo: line.widthAnchor)
            fullWidth.isActive = false
            addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            lines.append(Line(stack: line, fullWidth: fullWidth, name: name, score: scoreField, icons: images))
        }
        bind(members, identifier: identifier, color: color)
        AKProfileUI.hideBandContents(self)
    }

    /// Reuse the native label, icon and constraint hierarchy when a board cell changes teams.
    /// - Returns: False if any member needs a different set of controls.
    func rebind(_ roster: [BandMember], identifier: String, font: NSFont, color: NSColor) -> Bool {
        guard showsScores, roster.count == lines.count,
              zip(lines, roster).allSatisfy({ line, member in
                  (line.score == nil) == (member.score == nil) && line.icons.count == member.chartedInstruments.count
              }) else { return false }
        self.font = font
        bind(roster, identifier: identifier, color: color)
        return true
    }

    private func bind(_ roster: [BandMember], identifier: String?, color: NSColor) {
        for (index, member) in roster.enumerated() {
            let id = identifier.map { "\($0).member.\(member.accountId)" }
            let line = lines[index]
            line.name.stringValue = member.resolvedName
            line.name.font = font
            line.name.textColor = color
            line.name.setAccessibilityIdentifier(id)
            if let field = line.score, let score = member.score {
                field.stringValue = score.formatted()
                field.font = font
                field.textColor = color
                field.setAccessibilityIdentifier(id.map { "\($0).score" })
            }
            let changed = members[index].instruments != member.instruments
            for (image, instrument) in zip(line.icons, member.chartedInstruments) {
                if changed { image.image = InstrumentIcon.menuPlatformImage(for: instrument, keyboard: false, side: 22) }
                image.toolTip = instrument.label
                image.setAccessibilityIdentifier(id.map { "\($0).instrument.\(instrument.rawValue)" })
            }
        }
        members = roster
        measuredWidth = nil
        needsLayout = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func layout() {
        defer { super.layout() }
        guard measuredWidth != bounds.width else { return }
        measuredWidth = bounds.width
        let stacked = Self.stacks(members, width: bounds.width, font: font, showsScores: showsScores)
        if self.stacked != stacked {
            self.stacked = stacked
            for line in lines {
                line.stack.orientation = stacked ? .vertical : .horizontal
                line.stack.alignment = stacked ? .leading : .centerY
                line.fullWidth.isActive = stacked
                line.stack.needsLayout = true
            }
        }
    }

    /// - Returns: Whether the whole roster must stack instead of mixing inline and stacked members.
    private static func stacks(_ members: [BandMember], width: CGFloat, font: NSFont, showsScores: Bool) -> Bool {
        guard width > 0 else { return false }
        if font.pointSize >= 18 { return true }
        return members.contains { member in
            let name = (member.resolvedName as NSString).size(withAttributes: [.font: font]).width
            return min(180, max(96, name)) + trailingWidth(member, font: font, showsScores: showsScores) > width
        }
    }

    /// - Returns: The section-wide column budget for a song member, including associated metadata.
    static func inlineWidth(_ member: BandMember, font: NSFont) -> CGFloat {
        let name = (member.resolvedName as NSString).size(withAttributes: [.font: font]).width
        return max(96, ceil(name) + 6) + trailingWidth(member, font: font, showsScores: true)
    }

    /// - Returns: The text's fully wrapped height at the available width.
    static func textHeight(_ text: String, width: CGFloat, font: NSFont) -> CGFloat {
        let bounds = (text as NSString).boundingRect(with: NSSize(width: max(1, width), height: .greatestFiniteMagnitude),
                                                     options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                     attributes: [.font: font])
        return ceil(bounds.height)
    }

    /// - Returns: The sum of the equally aligned member lines and their gaps.
    static func height(_ members: [BandMember], width: CGFloat, scale: CGFloat, showsScores: Bool = false,
                       emphasized: Bool = false) -> CGFloat {
        let body = AKProfileUI.font(.body, scale: scale)
        let font = emphasized ? NSFont.boldSystemFont(ofSize: body.pointSize) : body
        let stacked = stacks(members, width: width, font: font, showsScores: showsScores)
        var height: CGFloat = 0
        for member in members {
            let trailing = trailingWidth(member, font: font, showsScores: showsScores)
            let nameWidth = stacked ? width : max(1, width - trailing)
            let nameHeight = textHeight(member.resolvedName, width: nameWidth, font: font)
            let tailHeight = max(member.chartedInstruments.isEmpty ? 0 : iconSide,
                                 showsScores && member.score != nil ? ceil(font.ascender - font.descender + font.leading) : 0)
            if stacked && trailing > 0 {
                height += nameHeight + gap + tailHeight
            } else {
                height += max(nameHeight, tailHeight)
            }
        }
        return height + CGFloat(max(0, members.count - 1)) * (showsScores ? 4 : 8)
    }

    private static func trailingWidth(_ member: BandMember, font: NSFont, showsScores: Bool) -> CGFloat {
        let count = member.chartedInstruments.count
        let icons = count > 0 ? gap + CGFloat(count) * iconSide + CGFloat(count - 1) * iconGap : 0
        guard showsScores, let score = member.score else { return icons }
        return icons + gap + ceil((score.formatted() as NSString).size(withAttributes: [.font: font]).width) + 4
    }
}

/// The player and band stat grid follows the shared adaptive column policy without replacing tiles.
@MainActor
final class AKProfileTileGrid: NSGridView {
    enum Layout { case statistics, bandGroups }
    private let kind: Layout
    private let scale: CGFloat
    private var cells: [NSView] = []
    private var columns = 0
    private let reflow = AKReflow()

    init(_ kind: Layout = .statistics, scale: CGFloat = 1) {
        self.kind = kind
        self.scale = scale
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        rowSpacing = kind == .bandGroups ? 20 : 8
        columnSpacing = rowSpacing
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func install(_ cells: [NSView]) {
        self.cells = cells
        rebuild(kind == .bandGroups ? 1 : 2)
    }

    override func layout() {
        let accessibility = AKProfileUI.font(.body, scale: scale).pointSize >= 18
        if kind == .bandGroups {
            let size = enclosingScrollView?.contentSize ?? bounds.size
            rebuild(accessibility ? 1 : WideColumns.count(size: size))
        } else {
            let available = enclosingScrollView.map { max(0, $0.contentSize.width - 40) } ?? bounds.width
            rebuild(StatGridColumns.count(
                forWidth: Double(available),
                minimumTileWidth: accessibility ? StatGridColumns.accessibilityMinimumTileWidth : StatGridColumns.minimumTileWidth,
                minimumColumns: accessibility ? StatGridColumns.accessibilityMinimumColumns : StatGridColumns.minimumColumns
            ))
        }
        super.layout()
        if reflow.hasCapture { reflow.play(cells.map { AKReflow.Item($0) }, in: self) }
    }

    private func rebuild(_ count: Int) {
        guard count > 0, count != columns else { return }
        let moving = columns > 0 && !cells.isEmpty
        if moving { reflow.capture(cells.map { AKReflow.Item($0) }, in: self) }
        columns = count
        while numberOfRows > 0 { removeRow(at: numberOfRows - 1) }
        while numberOfColumns > 0 { removeColumn(at: numberOfColumns - 1) }
        guard !cells.isEmpty else { return }
        let width = min(count, cells.count)
        for start in stride(from: 0, to: cells.count, by: width) {
            var row = Array(cells[start..<min(start + width, cells.count)])
            while row.count < width { row.append(NSView()) }
            addRow(with: row)
        }
        for index in 0..<numberOfColumns {
            column(at: index).xPlacement = .fill
            if index > 0 { cells[index].widthAnchor.constraint(equalTo: cells[0].widthAnchor).isActive = true }
        }
        if kind == .bandGroups {
            for index in 0..<numberOfRows { row(at: index).yPlacement = .top }
            setAccessibilityChildrenInNavigationOrder(cells)
        }
    }
}

/// One native button; it never relies on child accessibility for its action or value.
@MainActor
final class AKProfileButton: NSButton {
    private let perform: () -> Void

    init(title: String, identifier: String, enabled: Bool = true, scale: CGFloat = 1, action: @escaping () -> Void) {
        perform = action
        super.init(frame: .zero)
        self.title = title
        font = AKProfileUI.font(.body, scale: scale)
        target = self
        self.action = #selector(activate(_:))
        isEnabled = enabled
        setButtonType(.momentaryPushIn)
        lineBreakMode = .byTruncatingTail
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setAccessibilityIdentifier(identifier)
        setAccessibilityLabel(title)
        setAccessibilityRole(.button)
        setAccessibilityElement(true)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @objc private func activate(_ sender: Any?) { if isEnabled { perform() } }

    override func accessibilityPerformPress() -> Bool {
        isEnabled && sendAction(action, to: target)
    }
}
#endif
