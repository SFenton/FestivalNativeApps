#if os(macOS)
import AppKit
import FestivalCore
import FestivalDesign

// MARK: - Feature layout

/// The scroll document is a flipped, fixed-width stack; its height follows its content.
@MainActor
final class AKSongDocument: NSView {
    let stack = NSStackView()
    weak var scroll: AKSongScroll?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 20
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 24, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// - Parameter child: A full-width section in reading order.
    func add(_ child: NSView) {
        stack.addArrangedSubview(child)
        child.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -horizontalInset).isActive = true
        if let grid = child as? AKSongSectionGrid {
            grid.arrange(in: sectionViewport)
        } else {
            scroll?.prepare(child)
        }
    }

    private var horizontalInset: CGFloat { stack.edgeInsets.left + stack.edgeInsets.right }

    fileprivate var sectionViewport: NSSize {
        let size = scroll?.contentView.bounds.size ?? .zero
        return NSSize(width: max(0, size.width - horizontalInset), height: size.height)
    }
}

/// Row-major Song Detail sections; resizing reflows the same cards without reloading them.
@MainActor
final class AKSongSectionGrid: NSGridView {
    private let cards: [NSView]
    private let reflow = AKReflow()
    private var columns = 0
    private var widthConstraints: [NSLayoutConstraint] = []
    private var prepared = false

    /// - Parameters:
    ///   - cards: Sections in their reading and Quick Links order.
    ///   - split: Whether this page is a split's trailing pane.
    init(_ cards: [NSView], split: Bool) {
        self.cards = cards
        self.split = split
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        rowSpacing = 20
        columnSpacing = WideColumns.spacing
        setAccessibilityElement(false)
        setAccessibilityChildren(cards)
        setAccessibilityChildrenInNavigationOrder(cards)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private let split: Bool

    /// - Parameter viewport: The scroll owner's available size, independent of this grid's fitting pass.
    fileprivate func arrange(in viewport: NSSize) {
        let large = NSFont.preferredFont(forTextStyle: .body).pointSize >= 18
        let count = split || large ? 1 : min(cards.count, WideColumns.count(size: viewport))
        guard count != columns, !cards.isEmpty else { return }
        if prepared { reflow.capture(cards.map { AKReflow.Item($0) }, in: self) }
        columns = count
        NSLayoutConstraint.deactivate(widthConstraints)
        widthConstraints = []
        while numberOfRows > 0 { removeRow(at: numberOfRows - 1) }
        while numberOfColumns > 0 { removeColumn(at: numberOfColumns - 1) }
        for group in WideColumns.rows(cards, columns: count) {
            var row = group
            if row.count < count {
                let filler = NSView()
                filler.translatesAutoresizingMaskIntoConstraints = false
                row.append(filler)
            }
            addRow(with: row)
        }
        for index in 0..<numberOfRows { row(at: index).yPlacement = .top }
        for index in 0..<numberOfColumns {
            column(at: index).xPlacement = .fill
            if index > 0, let leading = cell(atColumnIndex: 0, rowIndex: 0).contentView,
               let trailing = cell(atColumnIndex: index, rowIndex: 0).contentView {
                widthConstraints.append(trailing.widthAnchor.constraint(equalTo: leading.widthAnchor))
            }
            for rowIndex in 1..<numberOfRows {
                if index > 0, let leading = cell(atColumnIndex: 0, rowIndex: rowIndex).contentView,
                   let trailing = cell(atColumnIndex: index, rowIndex: rowIndex).contentView {
                    widthConstraints.append(trailing.widthAnchor.constraint(equalTo: leading.widthAnchor))
                }
            }
        }
        NSLayoutConstraint.activate(widthConstraints)
        invalidateIntrinsicContentSize()
        setAccessibilityChildren(cards)
        setAccessibilityChildrenInNavigationOrder(cards)
        needsLayout = true
    }

    override func layout() {
        prepareCards()
        super.layout()
        if reflow.hasCapture { reflow.play(cards.map { AKReflow.Item($0) }, in: self) }
    }

    private func prepareCards() {
        guard !prepared, let scroll = enclosingScrollView as? AKSongScroll else { return }
        prepared = true
        for card in cards {
            card.clipsToBounds = true
            scroll.prepare(card)
        }
    }
}

/// A native scroll view with stable accessibility and no scroll-time reconstruction.
@MainActor
final class AKSongScroll: NSScrollView {
    let document = AKSongDocument()
    let entrance = FestivalFadeInScope()
    var reduceMotion: () -> Bool = { AKLayout.reduceMotion }
    private var seenCards = Set<String>()
    private var observer: (any NSObjectProtocol)?
    private var resizeObserver: (any NSObjectProtocol)?

    /// - Parameter identifier: Stable accessibility identifier.
    init(_ identifier: String) {
        super.init(frame: .zero)
        document.scroll = self
        drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        contentView.clipsToBounds = true
        documentView = document
        contentView.postsBoundsChangedNotifications = true
        document.translatesAutoresizingMaskIntoConstraints = false
        document.widthAnchor.constraint(equalTo: contentView.widthAnchor).isActive = true
        document.heightAnchor.constraint(greaterThanOrEqualTo: contentView.heightAnchor).isActive = true
        setAccessibilityIdentifier(identifier)
        entrance.noteContentOffset(0)
        observer = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: contentView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.entrance.noteContentOffset(self.contentView.bounds.minY)
            }
        }
        contentView.postsFrameChangedNotifications = true
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: contentView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateSectionViewport() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
    }

    private func updateSectionViewport() {
        // A grid can acquire a provisional width while Auto Layout measures its
        // rows. Changing its structure from that width can alternate forever.
        let viewport = document.sectionViewport
        for case let grid as AKSongSectionGrid in document.stack.arrangedSubviews {
            grid.arrange(in: viewport)
        }
    }

    /// - Parameter child: A native section; its card enters once, not again as scroll rebuilds it.
    func prepare(_ child: NSView) {
        let identifier = child.accessibilityIdentifier()
        guard !identifier.isEmpty else { return }
        func visit(_ view: NSView) {
            if view is AKCardView {
                view.wantsLayer = true
                let first = seenCards.insert(identifier).inserted
                let delay = first && !reduceMotion() && SelectedRowReveal.loadFadesPlay
                    ? entrance.scheduleFade(.after(0)) : nil
                if let layer = view.layer { AKNativeEntrance.apply(to: layer, delay: delay) }
            } else {
                for subview in view.subviews { visit(subview) }
            }
        }
        visit(child)
    }
}

/// Song Detail's local section and row presentation, using the canonical card surface.
@MainActor
enum AKSongViews {
    /// - Parameters:
    ///   - text: Heading text.
    ///   - id: Accessibility identifier.
    /// - Returns: A native, heading-labelled text field.
    static func heading(_ text: String, id: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .preferredFont(forTextStyle: .title2)
        field.textColor = .labelColor
        AKLayout.label(field, id, text, role: .staticText)
        AKLayout.heading(field)
        return field
    }

    /// - Parameter text: Wrapping body copy.
    /// - Returns: A readable native label.
    static func label(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .preferredFont(forTextStyle: .body)
        field.textColor = .labelColor
        return field
    }

    /// - Parameters:
    ///   - title: Button and accessibility name.
    ///   - id: Stable identifier.
    ///   - action: The same action as any equivalent menu.
    /// - Returns: A native 28 pt minimum Mac button.
    static func button(_ title: String, id: String, action: @escaping () -> Void) -> AKSongButton {
        let button = AKSongButton(title: title, action: action)
        AKLayout.label(button, id, title, role: .button)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        return button
    }

    /// - Parameters:
    ///   - entry: The native preview's score.
    ///   - selected: Whether it belongs to the selected player.
    ///   - season: The catalogue's current season.
    /// - Returns: The chart row's native button with decorative metadata beside its score.
    static func score(_ entry: LeaderboardEntry, id: String, selected: Bool, currentSeason: Int?,
                      action: @escaping () -> Void) -> AKSongButton {
        let name = SongLeaderboardEntryRow.displayName(entry)
        let text = "\(entry.rank.formatted()). \(name) · \(entry.score.formatted())"
        let button = AKSongButton(title: text, action: action)
        AKLayout.label(button, id, text, role: .button)
        button.setScoreMetadata(season: entry.season, currentSeason: currentSeason,
                                accuracy: entry.accuracy, fullCombo: entry.isFullCombo == true)
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: LeaderboardRowMetrics.minHeight).isActive = true
        if selected { button.contentTintColor = .controlAccentColor }
        return button
    }

    /// - Parameters:
    ///   - entry: The band row, including each member's score and instruments.
    ///   - id: Stable identifier for the whole native action.
    ///   - title: The existing combined copy and accessibility fallback.
    ///   - highlighted: Whether this is the selected player's band.
    ///   - action: The same route as the row's keyboard action.
    /// - Returns: One native button with decorative, individually aligned member lines and team metadata.
    static func band(_ entry: SongBandLeaderboardEntry, id: String, title: String, highlighted: Bool,
                     action: @escaping () -> Void) -> AKSongButton {
        let button = AKSongButton(title: "", action: action)
        AKLayout.label(button, id, title, role: .button)
        button.wantsLayer = true
        button.canDrawSubviewsIntoLayer = true
        button.setAccessibilityChildren([])
        button.setAccessibilityChildrenInNavigationOrder([])
        let content = AKSongBandContent(entry, identifier: id, highlighted: highlighted)
        button.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 8),
            content.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -8),
            content.topAnchor.constraint(equalTo: button.topAnchor, constant: 8),
            content.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -8),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: LeaderboardRowMetrics.minHeight),
        ])
        AKProfileUI.hideBandContents(content)
        return button
    }

    /// - Parameters:
    ///   - entry: The score history row.
    ///   - index: Its best-first position.
    ///   - currentSeason: The catalogue's current season.
    ///   - detail: Whether this is a tapped bar's always-season row.
    /// - Returns: One native static-text row with width-aware spoken season metadata.
    static func historyRow(_ entry: ScoreHistoryEntry, index: Int, currentSeason: Int?, detail: Bool = false) -> NSView {
        AKSongHistoryRow(entry, index: index, currentSeason: currentSeason, detail: detail)
    }

    /// - Parameters:
    ///   - field: The native primary text whose font is being measured.
    ///   - width: The viewport for history, or the card for a top score.
    /// - Returns: Whether enlarged score fields should restack without dropping the season.
    static func stacksScoreFields(_ field: AKSongText, width: CGFloat) -> Bool {
        field.font.pointSize >= 18 && width >= CGFloat(ScoreRowSeasonPolicy.breakpoint)
    }

    /// - Parameters:
    ///   - stack: The retained score-field stack.
    ///   - field: The primary text, which can wrap when it takes the entire line.
    ///   - width: The field's optional full-line width constraint.
    ///   - stacked: Whether to put each field on its own line.
    static func restack(_ stack: NSStackView, field: AKSongText, width: NSLayoutConstraint, stacked: Bool) {
        let orientation: NSUserInterfaceLayoutOrientation = stacked ? .vertical : .horizontal
        guard stack.orientation != orientation else { return }
        stack.orientation = orientation
        stack.alignment = stacked ? .leading : .centerY
        width.isActive = stacked
        field.needsLayout = true
        stack.invalidateIntrinsicContentSize()
        stack.needsLayout = true
    }

    /// - Parameters:
    ///   - title: Section heading.
    ///   - id: Stable section identifier.
    ///   - headingID: Optional exact accessibility identifier for the heading.
    ///   - children: Section content in reading order.
    /// - Returns: The section's card and heading as a single native group.
    static func section(_ title: String, id: String, headingID: String? = nil, children: [NSView]) -> NSView {
        let heading = heading(title, id: headingID ?? "\(id).heading")
        let stack = NSStackView(views: [heading] + children)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        for child in children { child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        stack.setAccessibilityIdentifier(id)
        stack.setAccessibilityRole(.group)
        stack.setAccessibilityLabel(title)
        stack.setAccessibilityElement(true)
        stack.setAccessibilityChildren([heading] + children)
        stack.setAccessibilityChildrenInNavigationOrder([heading] + children)
        return stack
    }

    /// - Parameter children: Ordered card contents.
    /// - Returns: The canonical AppKit card surface.
    static func card(_ children: [NSView]) -> AKCardView {
        if let action = children.last as? AKViewAllButton {
            return AKCardView.grouped(Array(children.dropLast()), action: action)
        }
        let card = AKCardView()
        let stack = NSStackView(views: children)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])
        for child in children { child.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true }
        card.setAccessibilityChildren(children)
        card.setAccessibilityChildrenInNavigationOrder(children)
        return card
    }

    /// - Parameters:
    ///   - label: Text to show.
    ///   - value: Optional value.
    /// - Returns: A named, readable metadata line.
    static func metadata(_ label: String, _ value: String?) -> NSView? {
        guard let value else { return nil }
        return Self.label("\(label): \(value)")
    }
}

/// The band roster sits above its native rank and team score; badges reflow below when they cannot fit.
@MainActor
private final class AKSongBandContent: NSView {
    private let footer = NSStackView()
    private let primary = NSStackView()
    private let badges = NSStackView()
    private var primaryWidth: NSLayoutConstraint?
    private var badgesWidth: NSLayoutConstraint?
    private var stacked: Bool?
    private var footerWidth: CGFloat = 0

    /// - Parameters:
    ///   - entry: The band score, including team stars, FC and accuracy.
    ///   - identifier: The parent's stable test identifier.
    ///   - highlighted: Whether the rank is emphasized.
    init(_ entry: SongBandLeaderboardEntry, identifier: String, highlighted: Bool) {
        super.init(frame: .zero)
        let font = NSFont.preferredFont(forTextStyle: .body)
        let rank = Self.field("\(entry.rank.formatted()).", identifier: "\(identifier).rank",
                              font: .monospacedDigitSystemFont(ofSize: font.pointSize, weight: highlighted ? .bold : .regular))
        let score = Self.field(entry.score.formatted(), identifier: "\(identifier).score",
                               font: .monospacedDigitSystemFont(ofSize: font.pointSize, weight: .semibold))
        primary.addArrangedSubview(rank)
        primary.addArrangedSubview(Self.spacer())
        primary.addArrangedSubview(score)
        primary.spacing = 8
        primary.orientation = .horizontal
        primary.alignment = .centerY
        primary.translatesAutoresizingMaskIntoConstraints = false
        primaryWidth = primary.widthAnchor.constraint(equalTo: footer.widthAnchor)
        badgesWidth = badges.widthAnchor.constraint(equalTo: footer.widthAnchor)
        primaryWidth?.isActive = false
        badgesWidth?.isActive = false

        badges.addArrangedSubview(Self.spacer())
        var width: CGFloat = 0
        if let stars = AKStarRating(stars: entry.stars, identifier: "\(identifier).stars") {
            badges.addArrangedSubview(stars)
            width += AKStarRating.width(for: entry.stars)
        }
        if entry.isFullCombo {
            badges.addArrangedSubview(Self.field("FC", identifier: "\(identifier).fc",
                                                 font: .systemFont(ofSize: font.pointSize, weight: .bold), color: BrandTokens.gold.nsColor))
            width += ("FC" as NSString).size(withAttributes: [.font: font]).width
        }
        if let accuracy = AKSongMetadataPill.accuracy(Double(entry.accuracy), fullCombo: entry.isFullCombo) {
            accuracy.setAccessibilityIdentifier("\(identifier).accuracy")
            badges.addArrangedSubview(accuracy)
            width += 48
        }
        badges.spacing = 8
        badges.orientation = .horizontal
        badges.alignment = .centerY
        badges.translatesAutoresizingMaskIntoConstraints = false
        footer.addArrangedSubview(primary)
        footer.addArrangedSubview(badges)
        footer.spacing = 8
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.translatesAutoresizingMaskIntoConstraints = false
        let rankWidth = (rank.stringValue as NSString).size(withAttributes: [.font: rank.font ?? font]).width
        let scoreWidth = (score.stringValue as NSString).size(withAttributes: [.font: score.font ?? font]).width
        footerWidth = ceil(rankWidth + scoreWidth + width + CGFloat(badges.arrangedSubviews.count - 1) * 8 + 24)
        translatesAutoresizingMaskIntoConstraints = false
        let members = AKBandMemberLines(entry.members, scale: 1, showsScores: true)
        let stack = NSStackView(views: [members, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            members.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func layout() {
        let stacked = bounds.width > 0 && (bounds.width < footerWidth || NSFont.preferredFont(forTextStyle: .body).pointSize >= 18)
        if self.stacked != stacked {
            self.stacked = stacked
            footer.orientation = stacked ? .vertical : .horizontal
            footer.alignment = stacked ? .leading : .centerY
            primaryWidth?.isActive = stacked
            badgesWidth?.isActive = stacked
        }
        super.layout()
    }

    private static func field(_ text: String, identifier: String, font: NSFont, color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.translatesAutoresizingMaskIntoConstraints = false
        field.setAccessibilityIdentifier(identifier)
        field.setContentHuggingPriority(.required, for: .horizontal)
        field.setContentCompressionResistancePriority(.required, for: .horizontal)
        return field
    }

    private static func spacer() -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        return spacer
    }

}

/// One read-only history row; its season follows the measured page width on resize.
@MainActor
final class AKSongHistoryRow: NSView {
    private var entry: ScoreHistoryEntry
    private let index: Int
    private let currentSeason: Int?
    private let detail: Bool
    private var width: CGFloat = -1
    private let label = AKSongText()
    private let score = AKSongText()
    private let stack = NSStackView()
    private var labelWidth: NSLayoutConstraint?
    private var seasonPill: AKSongMetadataPill?
    private var accuracyPill: AKSongMetadataPill?

    /// - Parameters:
    ///   - entry: The score history row.
    ///   - index: Its best-first position.
    ///   - currentSeason: The catalogue's current season.
    ///   - detail: Whether the tapped bar always names its season.
    init(_ entry: ScoreHistoryEntry, index: Int, currentSeason: Int?, detail: Bool) {
        self.entry = entry
        self.index = index
        self.currentSeason = currentSeason
        self.detail = detail
        seasonPill = entry.season.flatMap { $0 > 0 ? AKSongMetadataPill("S\($0)", current: $0 == currentSeason) : nil }
        super.init(frame: .zero)
        let date = entry.displayDate.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? entry.changedAt
        label.text = date
        label.font = .preferredFont(forTextStyle: .body)
        label.textColor = .labelColor
        label.wraps = true
        label.setAccessibilityElement(false)
        label.setAccessibilityChildren([])
        score.text = entry.newScore.formatted()
        score.font = .preferredFont(forTextStyle: .body)
        if index == 0 {
            label.font = NSFontManager.shared.convert(label.font, toHaveTrait: .boldFontMask)
            score.font = label.font
        }
        var views: [NSView] = [label]
        if let seasonPill { views.append(seasonPill) }
        views.append(score)
        for view in views { stack.addArrangedSubview(view) }
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        labelWidth = label.widthAnchor.constraint(equalTo: stack.widthAnchor)
        stack.setAccessibilityElement(false)
        stack.setAccessibilityChildren([])
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setAccessibilityIdentifier(detail ? "fst.song-detail.history.detail" : "fst.song-detail.history.row.\(index)")
        updateAccuracy()
        setAccessibilityRole(.staticText)
        setAccessibilityElement(true)
        setAccessibilityChildren([])
        heightAnchor.constraint(greaterThanOrEqualToConstant: LeaderboardRowMetrics.minHeight).isActive = true
        updateSpoken()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// Updates the same detail row when another native chart bar is selected.
    /// - Parameter entry: The newly selected history entry.
    func update(_ entry: ScoreHistoryEntry) {
        guard self.entry != entry else { return }
        self.entry = entry
        label.text = entry.displayDate.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? entry.changedAt
        score.text = entry.newScore.formatted()
        updateAccuracy()
        if let season = entry.season, season > 0 {
            if let seasonPill {
                seasonPill.setSeason(season, current: season == currentSeason)
            } else {
                let pill = AKSongMetadataPill("S\(season)", current: season == currentSeason)
                seasonPill = pill
                stack.insertArrangedSubview(pill, at: 1)
            }
        }
        updateSpoken()
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    /// Replace the decorative badge when selecting a different chart bar, including an ungraded score.
    private func updateAccuracy() {
        if let accuracyPill {
            stack.removeArrangedSubview(accuracyPill)
            accuracyPill.removeFromSuperview()
        }
        accuracyPill = AKSongMetadataPill.accuracy(entry.accuracy, fullCombo: entry.isFullCombo == true)
        if let accuracyPill {
            accuracyPill.setAccessibilityIdentifier("\(accessibilityIdentifier()).accuracy")
            stack.addArrangedSubview(accuracyPill)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if index == 0 {
            RankingRowSurface.playerFill.nsColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        super.draw(dirtyRect)
    }

    override func layout() {
        super.layout()
        // Auto Layout has already sized the document when its rows lay out;
        // NSScrollView.contentSize can still describe the previous tiling pass.
        let size = enclosingScrollView?.documentView?.bounds.width ?? window?.contentLayoutRect.width ?? 0
        if let labelWidth {
            AKSongViews.restack(stack, field: label, width: labelWidth,
                                stacked: AKSongViews.stacksScoreFields(label, width: size))
        }
        guard size != width else { return }
        width = size
        updateSpoken()
    }

    private func updateSpoken() {
        let date = entry.displayDate.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? entry.changedAt
        let season = entry.season.flatMap { value in
            value > 0 && (detail || ScoreRowSeasonPolicy.showsSeason(.historyList, width: Double(width), season: value)) ? value : nil
        }
        seasonPill?.isHidden = season == nil
        setAccessibilityLabel(SongScoreHistoryChartMath.spokenRow(
            dateText: date, season: season, currentSeason: currentSeason, entry: entry, isBest: index == 0))
    }
}

/// Decorative native text inside a row with one accessibility stop.
@MainActor
final class AKSongText: NSView {
    private let backing = NSTextField(labelWithString: "")
    var text = "" { didSet { if text != oldValue { updateText() } } }
    var font = NSFont.preferredFont(forTextStyle: .body) {
        didSet {
            if font != oldValue {
                updateText()
                superview?.superview?.needsLayout = true
            }
        }
    }
    var textColor = NSColor.labelColor { didSet { if textColor != oldValue { updateText() } } }
    var wraps = false { didSet { if wraps != oldValue { updateText() } } }
    private var naturalSize = NSSize.zero
    private var wrappedSize: (width: CGFloat, size: NSSize)?
    private var layoutWidth: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        backing.isSelectable = false
        backing.isEditable = false
        backing.setAccessibilityElement(false)
        backing.cell?.setAccessibilityElement(false)
        backing.setAccessibilityChildren([])
        addSubview(backing)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// Keep the native field's layout and drawing independent of clip-view scrolling.
    private func updateText() {
        backing.font = font
        backing.textColor = textColor
        backing.maximumNumberOfLines = wraps ? 0 : 1
        backing.cell?.wraps = wraps
        backing.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        backing.stringValue = text
        // The native cell rounds glyph runs differently from NSString. A fractional
        // underestimate causes an ellipsis even when the score has room to fit.
        let size = backing.intrinsicContentSize
        naturalSize = NSSize(width: ceil(size.width), height: ceil(size.height))
        wrappedSize = nil
        invalidateIntrinsicContentSize()
        needsLayout = true
        if let parent = superview { parent.needsLayout = true }
    }

    override var intrinsicContentSize: NSSize {
        guard wraps else { return naturalSize }
        if let wrappedSize, wrappedSize.width == bounds.width { return wrappedSize.size }
        let naturalWidth = ceil(naturalSize.width)
        guard bounds.width > 0 else { return NSSize(width: naturalWidth, height: ceil(naturalSize.height)) }
        let size = (text as NSString).boundingRect(
            with: NSSize(width: bounds.width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin], attributes: [.font: font]).size
        let measured = NSSize(width: naturalWidth, height: ceil(size.height))
        wrappedSize = (bounds.width, measured)
        return measured
    }

    override func layout() {
        super.layout()
        if layoutWidth != bounds.width {
            layoutWidth = bounds.width
            if wraps { invalidateIntrinsicContentSize() }
        }
        let height = min(bounds.height, ceil(intrinsicContentSize.height))
        let rect = NSRect(x: 0, y: floor((bounds.height - height) / 2), width: bounds.width, height: height)
        backing.frame = backing.frame(forAlignmentRect: rect)
    }
}

/// The Song Detail season and accuracy badges; their names belong to their parent row.
@MainActor
private final class AKSongMetadataPill: NSView {
    private let label = AKSongText()
    private let outlined: Bool
    private var current: Bool
    private let tint: NSColor?

    /// - Parameters:
    ///   - value: Expanded service accuracy, if reported.
    ///   - fullCombo: The explicit FC flag, independent of rounded accuracy.
    /// - Returns: A graded percentage, an outlined FC badge, or nil when neither was supplied.
    static func accuracy(_ value: Double?, fullCombo: Bool) -> AKSongMetadataPill? {
        guard let value, let tint = try? ScoreFormatting.accuracyTint(value) else {
            return fullCombo ? AKSongMetadataPill("FC", outlined: true) : nil
        }
        let color = NSColor(srgbRed: CGFloat(tint.red) / 255, green: CGFloat(tint.green) / 255,
                            blue: CGFloat(tint.blue) / 255, alpha: 0.25)
        return AKSongMetadataPill("\(ScoreFormatting.accuracy(value))%", outlined: fullCombo,
                                  tint: fullCombo ? nil : color)
    }

    /// - Parameters:
    ///   - text: Short visible value.
    ///   - outlined: Whether the value is a full combo.
    ///   - current: Whether the season is current.
    ///   - tint: Optional graded accuracy tint.
    init(_ text: String, outlined: Bool = false, current: Bool = false, tint: NSColor? = nil) {
        self.outlined = outlined
        self.current = current
        self.tint = tint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        label.text = text
        toolTip = text
        label.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize, weight: .semibold)
        label.textColor = outlined ? BrandTokens.gold.nsColor : current ? BrandTokens.surfaceSubtle.nsColor : BrandTokens.textSecondary.nsColor
        label.setAccessibilityElement(false)
        label.setAccessibilityChildren([])
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 48),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 24),
        ])
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    /// Updates the existing decorative season after a different history bar is selected.
    /// - Parameters:
    ///   - season: The selected entry's season.
    ///   - current: Whether it is the catalogue's current season.
    func setSeason(_ season: Int, current: Bool) {
        self.current = current
        label.text = "S\(season)"
        label.textColor = current ? BrandTokens.surfaceSubtle.nsColor : BrandTokens.textSecondary.nsColor
        toolTip = label.text
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let box = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
        if outlined {
            let transform = SongLeaderboardEntryRow.goldSkew(height: box.height)
            path.transform(using: AffineTransform(m11: transform.a, m12: transform.b, m21: transform.c, m22: transform.d, tX: transform.tx, tY: transform.ty))
            BrandTokens.goldStroke.nsColor.setStroke()
            path.lineWidth = 2
            path.stroke()
        } else {
            (current ? BrandTokens.textSecondary.nsColor : tint ?? BrandTokens.surfaceSubtle.nsColor).setFill()
            path.fill()
            if !current { BrandTokens.borderSubtle.nsColor.setStroke(); path.lineWidth = 2; path.stroke() }
        }
    }
}

/// A native button with explicit action ownership, so it is also callable from a menu.
@MainActor
final class AKSongButton: NSButton {
    private let callback: () -> Void
    private var season: Int?
    private var seasonPill: NSView?
    private var spokenPrefix = ""
    private var spokenSuffix = ""
    private var spokenSeason: String?
    private var scoreLabel: AKSongText?
    private var scoreStack: NSStackView?
    private var labelWidth: NSLayoutConstraint?

    /// - Parameters:
    ///   - title: The native label.
    ///   - action: One shared action closure.
    init(title: String, action: @escaping () -> Void) {
        callback = action
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .rounded
        target = self
        self.action = #selector(invokeAction)
        lineBreakMode = .byWordWrapping
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @objc private func invokeAction() { callback() }

    /// Adds native, decorative score metadata without adding AX stops to the row.
    /// - Parameters:
    ///   - season: The score's reported season.
    ///   - currentSeason: The catalogue's current season.
    ///   - accuracy: Expanded service accuracy, when present.
    ///   - fullCombo: Whether the score is a full combo.
    func setScoreMetadata(season: Int?, currentSeason: Int?, accuracy: Double?, fullCombo: Bool) {
        self.season = season
        wantsLayer = true
        canDrawSubviewsIntoLayer = true
        let text = title
        title = ""
        let label = AKSongText()
        scoreLabel = label
        label.text = text
        label.setAccessibilityElement(false)
        label.setAccessibilityChildren([])
        var views: [NSView] = [label]
        if let season, season > 0 {
            let pill = AKSongMetadataPill("S\(season)", current: season == currentSeason)
            pill.setAccessibilityIdentifier("\(accessibilityIdentifier() ?? "").season")
            seasonPill = pill
            views.append(pill)
        }
        if let pill = AKSongMetadataPill.accuracy(accuracy, fullCombo: fullCombo) {
            pill.setAccessibilityIdentifier("\(accessibilityIdentifier() ?? "").accuracy")
            views.append(pill)
        }
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        scoreStack = stack
        labelWidth = label.widthAnchor.constraint(equalTo: stack.widthAnchor)
        stack.setAccessibilityElement(false)
        stack.setAccessibilityChildren([])
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setAccessibilityChildren([])
    }

    /// Sets the row's spoken order while keeping its season width-aware.
    /// - Parameters:
    ///   - prefix: Rank and name, before the season.
    ///   - season: The season's spoken value, if reported.
    ///   - suffix: Score and remaining metadata.
    func setScoreSpoken(prefix: String, season: String?, suffix: String) {
        spokenPrefix = prefix
        spokenSeason = season
        spokenSuffix = suffix
        updateSpoken()
    }

    private func updateSpoken() {
        let shows = season.map { ScoreRowSeasonPolicy.showsSeason(.topScores, width: Double(bounds.width), season: $0) } ?? false
        let parts = [spokenPrefix, shows ? spokenSeason : nil, spokenSuffix].compactMap { $0 }.filter { !$0.isEmpty }
        if !parts.isEmpty { setAccessibilityLabel(parts.joined(separator: ", ")) }
    }

    override func layout() {
        super.layout()
        if let scoreLabel, let scoreStack, let labelWidth {
            let enlarged = scoreLabel.font.pointSize >= 18
            if scoreLabel.wraps != enlarged { scoreLabel.wraps = enlarged }
            AKSongViews.restack(scoreStack, field: scoreLabel, width: labelWidth,
                                stacked: AKSongViews.stacksScoreFields(scoreLabel, width: bounds.width))
        }
        if let seasonPill, let season {
            seasonPill.isHidden = !ScoreRowSeasonPolicy.showsSeason(.topScores, width: Double(bounds.width), season: season)
        }
        updateSpoken()
    }

    override func accessibilityPerformPress() -> Bool {
        isEnabled && sendAction(action, to: target)
    }
}
#endif
