#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Style

/// Shared colours and metrics for Festival's UIKit modal lists.
enum UKModalStyle {
    /// The destructive action colour used by every Reset section (#FF8C88).
    static let destructive = UIColor(red: 1, green: 140 / 255, blue: 136 / 255, alpha: 1)
}

// MARK: - Section model

/// A modal list section with an optional pinned heading, footer and prebuilt rows.
@MainActor
final class UKModalSection {
    let id: Int
    let title: String?
    let headerIdentifier: String?
    let headerIcon: UIImage?
    let rows: [UIView]
    let footer: String?
    let fill: UIColor?
    fileprivate var hiddenRows: Set<ObjectIdentifier> = []
    fileprivate(set) var isHidden = false

    init(
        id: Int, title: String?, headerIdentifier: String?, headerIcon: UIImage?,
        rows: [UIView], footer: String?, fill: UIColor?
    ) {
        self.id = id
        self.title = title
        self.headerIdentifier = headerIdentifier
        self.headerIcon = headerIcon
        self.rows = rows
        self.footer = footer
        self.fill = fill
    }
}

// MARK: - Pinned rows

/// A collection cell that can fade below the current pinned section heading.
@MainActor
protocol UKModalPinnedRow: AnyObject {
    /// Fades the cell before the heading edge and removes wholly covered accessibility stops.
    ///
    /// - Parameters:
    ///   - frame: Cell frame in collection coordinates.
    ///   - edge: Pinned heading's live bottom edge.
    ///   - visibleTop: Collection's visible top.
    ///   - fadeDepth: Current fade depth.
    func updateFade(frame: CGRect, edge: CGFloat, visibleTop: CGFloat, fadeDepth: CGFloat)
}

/// Updates every visible modal row from the current native pinned headings.
@MainActor
enum UKModalPinnedRows {
    /// Applies the Notifications-style pinned-heading fade to all visible rows.
    ///
    /// - Parameter collection: A collection whose headings are ``UKModalSectionHeader``.
    static func update(in collection: UICollectionView) {
        let visibleTop = collection.bounds.minY
        let pinLine = visibleTop + collection.adjustedContentInset.top
        var edge = pinLine
        for case let header as UKModalSectionHeader in
            collection.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader) {
            let frame = header.convert(header.bounds, to: collection)
            let gap = min(max(frame.minY, 0), PinnedHeaderEdgeFade.maximumHeaderGap)
            let lift = header.isFirst ? min(gap, max(0, frame.minY - pinLine)) : 0
            header.setLift(lift)
            if frame.minY - lift <= pinLine + 1 {
                edge = max(edge, frame.maxY - lift)
            }
        }
        let fade = PinnedHeaderEdgeFade.height(
            hardEdge: UKAccessibility.hardEdge(collection.traitCollection)
        )
        let fadeDepth = PinnedHeaderEdgeFade.depth(scrollOffset: pinLine, fade: fade)
        for cell in collection.visibleCells {
            guard let row = cell as? any UKModalPinnedRow else { continue }
            let frame = cell.convert(cell.bounds, to: collection)
            row.updateFade(frame: frame, edge: edge, visibleTop: visibleTop, fadeDepth: fadeDepth)
        }
    }
}

/// Reports each collection layout pass for the pinned-row engine and scroll reflow.
final class UKModalCollectionView: UICollectionView {
    var didLayOutRows: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        didLayOutRows?()
    }
}

// MARK: - Supplementaries

/// One accessible, natively pinned modal section heading.
@MainActor
final class UKModalSectionHeader: UICollectionReusableView {
    private let icon = UIImageView()
    private let label = UKLabel(style: .subheadline, weight: .semibold)
    private let line = UIStackView()
    private var leading: NSLayoutConstraint?
    private var trailing: NSLayoutConstraint?
    private var iconSize: NSLayoutConstraint?
    private(set) var isFirst = false

    /// The decorative icon's side, scaled with the heading's text style.
    static func iconSide(for traits: UITraitCollection) -> CGFloat {
        UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 20, compatibleWith: traits)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        line.axis = .horizontal
        line.alignment = .center
        line.spacing = 8
        line.translatesAutoresizingMaskIntoConstraints = false
        icon.contentMode = .scaleAspectFit
        icon.isHidden = true
        icon.isAccessibilityElement = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconSize = icon.widthAnchor.constraint(equalToConstant: Self.iconSide(for: traitCollection))
        iconSize?.isActive = true
        icon.heightAnchor.constraint(equalTo: icon.widthAnchor).isActive = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _: UITraitCollection) in
            self.iconSize?.constant = Self.iconSide(for: self.traitCollection)
        }
        label.isAccessibilityElement = false
        line.addArrangedSubview(icon)
        line.addArrangedSubview(label)
        addSubview(line)
        leading = line.leadingAnchor.constraint(
            equalTo: leadingAnchor, constant: 16
        )
        trailing = line.trailingAnchor.constraint(
            equalTo: trailingAnchor, constant: -16
        )
        leading?.priority = .defaultHigh
        trailing?.priority = .defaultHigh
        NSLayoutConstraint.activate([
            leading!, trailing!,
            line.leadingAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.leadingAnchor),
            line.trailingAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.trailingAnchor),
            line.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            line.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
        isAccessibilityElement = true
        accessibilityTraits = [.header, .staticText]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Sets the heading content and whether this is the first visible section.
    ///
    /// - Parameters:
    ///   - title: Visible and spoken heading.
    ///   - icon: Optional decorative instrument icon.
    ///   - identifier: Stable accessibility identifier.
    ///   - isFirst: Whether the heading receives the first-section lift.
    ///   - lines: Maximum lines, or zero for wrapping.
    ///   - leadingInset: Leading alignment from the visible safe area.
    ///   - trailingInset: Trailing alignment from the visible safe area.
    func configure(
        title: String, icon: UIImage? = nil, identifier: String?,
        isFirst: Bool, lines: Int = 0,
        leadingInset: CGFloat = 16, trailingInset: CGFloat = 16
    ) {
        self.isFirst = isFirst
        label.text = title
        label.numberOfLines = lines
        self.icon.image = icon
        self.icon.isHidden = icon == nil
        accessibilityLabel = title
        accessibilityIdentifier = identifier
        leading?.constant = leadingInset
        trailing?.constant = -trailingInset
        setLift(0)
    }

    /// Draws the first heading at its pin line without moving its layout band.
    func setLift(_ lift: CGFloat) {
        line.transform = CGAffineTransform(translationX: 0, y: -lift)
    }

    /// Pins a compositional supplementary to the collection's visible bounds.
    ///
    /// - Parameter item: Native section header item.
    static func pin(_ item: NSCollectionLayoutBoundarySupplementaryItem) {
        item.pinToVisibleBounds = true
        item.zIndex = 100
    }
}

/// A non-pinned footnote beneath a modal section.
@MainActor
private final class UKModalSectionFooter: UICollectionReusableView {
    private let label = UKLabel(style: .footnote, usesSwiftUILeading: true)
    private var leading: NSLayoutConstraint?
    private var trailing: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        leading = label.leadingAnchor.constraint(
            equalTo: leadingAnchor, constant: 16
        )
        trailing = label.trailingAnchor.constraint(
            equalTo: trailingAnchor, constant: -16
        )
        leading?.priority = .defaultHigh
        trailing?.priority = .defaultHigh
        NSLayoutConstraint.activate([
            leading!, trailing!,
            label.leadingAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.leadingAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.trailingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(
        _ text: String, leadingInset: CGFloat = 16, trailingInset: CGFloat = 16
    ) {
        label.text = text
        leading?.constant = leadingInset
        trailing?.constant = -trailingInset
    }
}

// MARK: - Row cell

/// A list cell that permanently hosts one prebuilt modal row.
@MainActor
final class UKModalRowCell: UICollectionViewListCell, UKModalPinnedRow {
    private static let horizontalInset: CGFloat = 20
    private var hosted: UIView?
    private let separator = UKHairlineView(leadingInset: 0, trailingInset: 0, color: .separator)
    private lazy var edgeFade = UKPinnedHeaderEdgeFade(maskedView: self)
    private var hiddenInCut = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = false
        separator.isUserInteractionEnabled = false
        separator.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(separator)
        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalInset),
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),
            separator.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Hosts `row` if this permanently assigned cell has not hosted it yet.
    ///
    /// - Parameters:
    ///   - row: A prebuilt form control.
    ///   - fill: The section's card fill.
    ///   - showsSeparator: Whether another row follows.
    func host(_ row: UIView, fill: UIColor?, showsSeparator: Bool) {
        if hosted !== row {
            precondition(hosted == nil, "A modal row cell changed its permanently hosted view")
            row.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalInset),
                row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),
                row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
                row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
                contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
            ])
            hosted = row
        }
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = fill ?? .secondarySystemGroupedBackground
        backgroundConfiguration = background
        separator.isHidden = !showsSeparator
    }

    override func preferredLayoutAttributesFitting(
        _ layoutAttributes: UICollectionViewLayoutAttributes
    ) -> UICollectionViewLayoutAttributes {
        let attributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
        attributes.size.height = UKSelfSizing.fittingHeight(
            of: contentView, width: layoutAttributes.size.width
        )
        return attributes
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        edgeFade.layout()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        edgeFade.updateRow(top: 0, edge: nil, depth: 0)
        hiddenInCut = false
        accessibilityElementsHidden = false
        isUserInteractionEnabled = true
    }

    /// Fades the complete row and hides it from VoiceOver only while wholly covered.
    func updateFade(frame: CGRect, edge: CGFloat, visibleTop: CGFloat, fadeDepth: CGFloat) {
        edgeFade.updateRow(top: frame.minY, edge: edge, depth: fadeDepth)
        hiddenInCut = PinnedHeaderEdgeFade.hiddenInCut(
            rowTop: frame.minY, rowHeight: frame.height, edge: edge, visibleTop: visibleTop
        )
        accessibilityElementsHidden = hiddenInCut
        isUserInteractionEnabled = !hiddenInCut
    }

    #if DEBUG
    /// Core Animation writes issued by this row's pinned-heading fade.
    var debugSectionFadeLayerWriteCount: Int { edgeFade.debugLayerWriteCount }
    #endif
}

// MARK: - List controller

/// A native inset-grouped list page for filter and sort sheets.
@MainActor
class UKModalListViewController:
    UIViewController, UKModalScrollProviding, UKScrollReflowSource {
    /// Stable collection accessibility identifier; set before `viewDidLoad`.
    var listIdentifier: String? { didSet { collection?.accessibilityIdentifier = listIdentifier } }
    /// The root page refreshed after a sub-page edit.
    weak var owner: UKModalListViewController?

    private(set) var collection: UKModalCollectionView!
    var ukModalScrollView: UIScrollView? { collection }

    private var sections: [UKModalSection] = []
    private var visibleSections: [UKModalSection] { sections.filter { !$0.isHidden } }
    private var sectionByID: [Int: UKModalSection] = [:]
    private var sectionByRow: [ObjectIdentifier: UKModalSection] = [:]
    private var rowsByID: [ObjectIdentifier: UIView] = [:]
    private var reuseIdentifiers: [ObjectIdentifier: String] = [:]
    private var dataSource: UICollectionViewDiffableDataSource<Int, ObjectIdentifier>?
    private var refreshers: [() -> Void] = []
    private var edgeSettings: UKAccessibilityObserver?
    private var startsAtCoverPinLine = false
    private var lastGutterLeading: CGFloat = -1
    private var lastGutterTrailing: CGFloat = -1
    private var lastPushedRow: UIView?
    private var pendingFadeRows: Set<ObjectIdentifier> = []
    private var revealGeneration = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .clear
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self else { return nil }
            let sectionModel = index < visibleSections.count
                ? visibleSections[index] : nil
            var list = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            list.backgroundColor = .clear
            list.showsSeparators = false
            list.headerMode = sectionModel?.title == nil ? .none : .supplementary
            list.footerMode = sectionModel?.footer == nil ? .none : .supplementary
            if index == 0, startsAtCoverPinLine {
                list.headerTopPadding = 0
            }
            let section = NSCollectionLayoutSection.list(using: list, layoutEnvironment: environment)
            section.boundarySupplementaryItems
                .filter { $0.elementKind == UICollectionView.elementKindSectionHeader }
                .forEach(UKModalSectionHeader.pin)
            let gutters = UKFormContentLayout.gutters(in: view, layout: ukWindowLayout)
            section.contentInsets = NSDirectionalEdgeInsets(
                top: 0, leading: gutters.leading, bottom: 0, trailing: gutters.trailing
            )
            section.contentInsetsReference = .none
            return section
        }
        collection = UKModalCollectionView(frame: .zero, collectionViewLayout: layout)
        collection.didLayOutRows = { [weak self] in
            guard let self else { return }
            collection.ukScrollReflowLayoutDidFinish()
            UKModalPinnedRows.update(in: collection)
        }
        collection.backgroundColor = .clear
        collection.showsHorizontalScrollIndicator = false
        collection.alwaysBounceHorizontal = false
        collection.ukScrollsOnlyWhenOverflowing()
        collection.keyboardDismissMode = .onDrag
        collection.translatesAutoresizingMaskIntoConstraints = false
        collection.accessibilityIdentifier = listIdentifier
        view.addSubview(collection)
        NSLayoutConstraint.activate([
            collection.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            collection.topAnchor.constraint(equalTo: view.topAnchor),
            collection.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        ukRegisterScrollReflow(collection, source: self)
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.formBuild)
        #endif
        build()
        installDataSource()
        applySnapshot(animatingDifferences: false)
        #if DEBUG
        UIKitLayoutCostProbe.end(measurement)
        #endif
        edgeSettings = UKAccessibilityObserver { [weak self] in
            guard let self else { return }
            UKModalPinnedRows.update(in: collection)
        }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let starts = ukWindowLayout.pose == .folded && ukWindowLayout.sectionChrome.isVerticalBar
        let gutters = UKFormContentLayout.gutters(in: view, layout: ukWindowLayout)
        if startsAtCoverPinLine != starts ||
            lastGutterLeading != gutters.leading || lastGutterTrailing != gutters.trailing {
            startsAtCoverPinLine = starts
            lastGutterLeading = gutters.leading
            lastGutterTrailing = gutters.trailing
            collection?.collectionViewLayout.invalidateLayout()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard UIAccessibility.isVoiceOverRunning, let lastPushedRow else { return }
        UIAccessibility.post(notification: .layoutChanged, argument: lastPushedRow)
        self.lastPushedRow = nil
    }

    /// Builds the page's sections; override once.
    func build() {}

    /// Re-reads state, then propagates a sub-page edit to its owner.
    func refresh() {
        refreshers.forEach { $0() }
        owner?.refresh()
    }

    /// Registers state synchronization after a row changes.
    ///
    /// - Parameter refresh: Re-reads a row's state from the draft.
    func onRefresh(_ refresh: @escaping () -> Void) { refreshers.append(refresh) }

    // MARK: Sections

    /// Adds a native grouped-list section.
    ///
    /// - Parameters:
    ///   - title: Optional pinned heading.
    ///   - identifier: Heading accessibility identifier.
    ///   - icon: Optional decorative heading icon.
    ///   - rows: Permanently hosted row views.
    ///   - footer: Optional non-pinned footnote.
    ///   - fill: Optional section card fill.
    ///   - hidden: Whether the whole section starts hidden.
    /// - Returns: The registered section model.
    @discardableResult
    func addSection(
        _ title: String? = nil, identifier: String? = nil, icon: UIImage? = nil,
        rows: [UIView], footer: String? = nil, fill: UIColor? = nil,
        hidden: Bool = false
    ) -> UKModalSection {
        let section = UKModalSection(
            id: sections.count, title: title, headerIdentifier: identifier, headerIcon: icon,
            rows: rows, footer: footer, fill: fill
        )
        section.isHidden = hidden
        sections.append(section)
        sectionByID[section.id] = section
        for row in rows {
            let id = ObjectIdentifier(row)
            precondition(sectionByRow[id] == nil, "A modal row view was used in more than one section")
            sectionByRow[id] = section
            rowsByID[id] = row
            reuseIdentifiers[id] = "UKModalRow.\(reuseIdentifiers.count)"
        }
        applySnapshot(animatingDifferences: false)
        return section
    }

    /// Adds the shared destructive Reset section used by every filter and sort.
    ///
    /// - Parameters:
    ///   - title: Spoken reset-section title.
    ///   - hint: Web reset hint.
    ///   - identifier: Reset button identifier.
    ///   - action: Restores the caller's defaults.
    func addResetSection(
        title: String, hint: String, identifier: String, action: @escaping () -> Void
    ) {
        let button = buttonRow("Reset", color: UKModalStyle.destructive, identifier: identifier, action: action)
        button.accessibilityLabel = title
        addSection(
            title, identifier: "\(identifier)-section", rows: [button], footer: hint
        )
    }

    /// Shows or hides rows using the shared accordion choreography.
    ///
    /// - Parameters:
    ///   - rows: Rows in this page.
    ///   - visible: Whether they should participate in the list.
    ///   - animated: Whether resize and fade motion is allowed.
    func setRows(_ rows: [UIView], visible: Bool, animated: Bool) {
        let ids = rows.compactMap { row in sectionByRow[ObjectIdentifier(row)].map { ($0, ObjectIdentifier(row)) } }
        let changed = ids.filter {
            let currentlyVisible = !$0.0.hiddenRows.contains($0.1)
            return currentlyVisible != visible
        }
        guard !changed.isEmpty else { return }
        let generation = revealGeneration + 1
        revealGeneration = generation
        let wantsMotion = animated && !UKAccessibility.reduceMotion
        for (section, id) in changed {
            if visible { section.hiddenRows.remove(id) } else { section.hiddenRows.insert(id) }
        }
        if visible {
            pendingFadeRows.formUnion(changed.map(\.1))
        } else {
            pendingFadeRows.subtract(changed.map(\.1))
        }
        if visible {
            let reveal = { [weak self] in
                guard let self else { return }
                applySnapshot(
                    animatingDifferences: wantsMotion,
                    completion: { [weak self] in
                        guard let self, generation == revealGeneration else { return }
                        let cells = changed.compactMap { pair -> UKModalRowCell? in
                            guard let path = dataSource?.indexPath(for: pair.1) else { return nil }
                            return collection.cellForItem(at: path) as? UKModalRowCell
                        }
                        let finish = {
                            cells.forEach { $0.alpha = 1 }
                            self.pendingFadeRows.subtract(changed.map(\.1))
                        }
                        guard animated else {
                            finish()
                            return
                        }
                        UIView.animate(
                            withDuration: AccordionChoreography.fadeDuration,
                            delay: UKAccessibility.reduceMotion
                                ? AccordionChoreography.reducedMotionSettle : 0,
                            options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]
                        ) {
                            cells.forEach { $0.alpha = 1 }
                        } completion: { _ in
                            guard generation == self.revealGeneration else { return }
                            self.pendingFadeRows.subtract(changed.map(\.1))
                        }
                    }
                )
            }
            if wantsMotion {
                UIView.animate(
                    withDuration: AccordionChoreography.resizeDuration,
                    delay: 0,
                    options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]
                ) {
                    reveal()
                    self.collection.layoutIfNeeded()
                }
            } else {
                reveal()
            }
            return
        }
        let cells = changed.compactMap { pair -> UKModalRowCell? in
            guard let path = dataSource?.indexPath(for: pair.1) else { return nil }
            return collection.cellForItem(at: path) as? UKModalRowCell
        }
        let collapse = { [weak self] in
            guard let self, generation == revealGeneration else { return }
            let apply = { self.applySnapshot(animatingDifferences: wantsMotion) }
            if wantsMotion {
                UIView.animate(
                    withDuration: AccordionChoreography.resizeDuration,
                    delay: 0,
                    options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]
                ) {
                    apply()
                    self.collection.layoutIfNeeded()
                }
            } else {
                apply()
            }
        }
        guard animated, !cells.isEmpty else {
            collapse()
            return
        }
        UIView.animate(
            withDuration: AccordionChoreography.fadeDuration,
            delay: 0, options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]
        ) {
            cells.forEach { $0.alpha = 0 }
        } completion: { _ in
            collapse()
        }
    }

    /// Shows or hides a complete section.
    ///
    /// - Parameters:
    ///   - section: A registered section.
    ///   - hidden: New hidden state.
    ///   - animated: Whether collection insertion or removal animates.
    func setSection(_ section: UKModalSection, hidden: Bool, animated: Bool) {
        guard section.isHidden != hidden else { return }
        section.isHidden = hidden
        applySnapshot(animatingDifferences: animated && !UKAccessibility.reduceMotion)
    }

    // MARK: Rows

    /// A switch row with a trailing native switch.
    func toggleRow(
        _ title: String, hint: String? = nil, identifier: String,
        accessibilityHint: String? = nil, visual: UIView? = nil,
        accessibilityLabel: String? = nil, isOn: @escaping () -> Bool,
        enabled: @escaping () -> Bool = { true }, set: @escaping (Bool) -> Void
    ) -> UIView {
        let row = UKToggleRow(
            title: title, hint: hint, identifier: identifier, accessibilityHint: accessibilityHint,
            visual: visual, accessibilityLabel: accessibilityLabel
        )
        nonisolated(unsafe) let set = set
        row.toggle.addAction(UIAction { [weak self, weak row] _ in
            guard let row else { return }
            set(row.toggle.isOn)
            self?.refresh()
        }, for: .valueChanged)
        let sync: () -> Void = { [weak row] in
            row?.toggle.isOn = isOn()
            row?.toggle.isEnabled = enabled()
        }
        sync()
        onRefresh(sync)
        return row
    }

    /// A native choice row with a selected checkmark.
    func radioRow(
        _ title: String, subtitle: String? = nil, identifier: String,
        selected: @escaping () -> Bool, enabled: Bool = true,
        select: @escaping () -> Void
    ) -> UIView {
        let row = UKRadioRow(title: title, subtitle: subtitle, identifier: identifier)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: UKGroupSectionView.minimumRowHeight).isActive = true
        nonisolated(unsafe) let select = select
        row.addAction(UIAction { [weak self] _ in
            select()
            self?.refresh()
        }, for: .touchUpInside)
        row.isEnabled = enabled
        let sync: () -> Void = { [weak row] in row?.isSelected = selected() }
        sync()
        onRefresh(sync)
        return row
    }

    /// A value-and-disclosure row that pushes another modal list page.
    ///
    /// - Parameters:
    ///   - title: Navigation task name.
    ///   - identifier: Row identifier.
    ///   - icon: Optional decorative leading icon.
    ///   - value: Current value summary.
    ///   - enabled: Whether the row can be pushed.
    ///   - destination: Factory for the one-level sub-page.
    /// - Returns: The row control.
    func navigationRow(
        _ title: String, identifier: String, icon: UIImage? = nil,
        value: @escaping () -> String?,
        enabled: @escaping () -> Bool = { true },
        destination: @escaping () -> UKModalListViewController
    ) -> UIView {
        let row = UKModalNavigationRow(
            title: title, icon: icon, identifier: identifier, value: value(), enabled: enabled()
        )
        nonisolated(unsafe) let destination = destination
        row.addAction(UIAction { [weak self, weak row] _ in
            guard let self, let row, let navigationController else { return }
            let page = destination()
            page.owner = self
            page.title = title
            page.navigationItem.title = title
            page.loadViewIfNeeded()
            navigationItem.backButtonTitle = navigationItem.title
            lastPushedRow = row
            navigationController.pushViewController(page, animated: true)
        }, for: .touchUpInside)
        let sync: () -> Void = { [weak self, weak row] in
            guard let row else { return }
            row.update(value: value(), enabled: enabled())
            self?.reconfigure(row)
        }
        sync()
        onRefresh(sync)
        return row
    }

    /// A supporting note row in a native list card.
    func noteRow(
        _ text: String, style: UIFont.TextStyle = .footnote, identifier: String? = nil
    ) -> UIView {
        let note = UKLabel(text, style: style, usesSwiftUILeading: true)
        note.accessibilityIdentifier = identifier
        return note
    }

    /// A custom row with the sheet's minimum touch height.
    func customRow(
        _ view: UIView, minimumHeight: CGFloat = UKGroupSectionView.minimumRowHeight
    ) -> UIView {
        view.heightAnchor.constraint(greaterThanOrEqualToConstant: minimumHeight).isActive = true
        return view
    }

    /// The shared icon selector in a modal list row.
    func instrumentSelectorRow(
        instruments: [Instrument], selected: Instrument?,
        identifier: String, deferSelection: Bool = true,
        onSelect: @escaping (Instrument?) -> Void
    ) -> UKInstrumentSelectorView {
        let selector = UKInstrumentSelectorView(
            instruments: instruments, selected: selected,
            deferSelection: deferSelection, identifier: identifier
        )
        selector.onSelect = onSelect
        return selector
    }

    /// Returns a modal sub-page with the supplied builder.
    ///
    /// - Parameters:
    ///   - title: Navigation title.
    ///   - listIdentifier: Stable scroll identifier.
    ///   - builder: Adds the page's sections.
    /// - Returns: A one-level modal list page.
    func modalSubpage(
        title: String, listIdentifier: String,
        builder: @escaping (UKModalListViewController) -> Void
    ) -> UKModalListViewController {
        let page = UKModalSubpage(builder: builder)
        page.title = title
        page.listIdentifier = listIdentifier
        return page
    }

    #if DEBUG || FST_PERF_TOUCH_DRIVER
    /// Activates one of this controller's prebuilt navigation rows without requiring
    /// its collection cell to be currently visible.
    ///
    /// - Parameter identifier: The row's stable accessibility identifier.
    /// - Returns: Whether an enabled navigation row was found and activated.
    @discardableResult
    func ukPerfActivateNavigationRow(identifier: String) -> Bool {
        loadViewIfNeeded()
        for section in sections where !section.isHidden {
            for row in section.rows {
                let rowIdentifier = ObjectIdentifier(row)
                guard !section.hiddenRows.contains(rowIdentifier),
                      row.accessibilityIdentifier == identifier,
                      let control = row as? UIControl,
                      control.isEnabled else { continue }
                control.sendActions(for: .touchUpInside)
                return true
            }
        }
        return false
    }
    #endif

    // MARK: Reflow

    /// Captures the leading visible prebuilt row after a fold or window change.
    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        guard let collection = scrollView as? UICollectionView else { return nil }
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let bottom = top + scrollView.bounds.height
            - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
        let visible = collection.indexPathsForVisibleItems.compactMap {
            indexPath -> (String, CGRect)? in
            guard let id = dataSource?.itemIdentifier(for: indexPath),
                  let reuse = reuseIdentifiers[id],
                  let frame = collection.layoutAttributesForItem(at: indexPath)?.frame,
                  frame.maxY > top, frame.minY < bottom else { return nil }
            return ("modal-row:\(reuse)", frame)
        }.sorted {
            if abs($0.1.minY - $1.1.minY) < 0.5 { return $0.1.minX < $1.1.minX }
            return $0.1.minY < $1.1.minY
        }
        guard let leading = visible.first else { return nil }
        return UKScrollReflowPosition(
            anchor: UKScrollReflowAnchor(identifier: leading.0),
            viewportY: leading.1.minY - top
        )
    }

    /// Resolves a retained row after a fold or window change.
    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        guard let collection = scrollView as? UICollectionView,
              let reuse = anchor.identifier.split(separator: ":").last.map(String.init),
              let id = reuseIdentifiers.first(where: { $0.value == reuse })?.key else { return nil }
        guard let indexPath = dataSource?.indexPath(for: id) else { return nil }
        return collection.layoutAttributesForItem(at: indexPath)?.frame
    }

    // MARK: Internals

    private func installDataSource() {
        for row in rowsByID {
            collection.register(
                UKModalRowCell.self,
                forCellWithReuseIdentifier: reuseIdentifiers[row.key]!
            )
        }
        dataSource = UICollectionViewDiffableDataSource<Int, ObjectIdentifier>(
            collectionView: collection
        ) { [weak self] collection, indexPath, id in
            guard let self,
                  let row = rowsByID[id],
                  let reuse = reuseIdentifiers[id],
                  let section = sectionByRow[id] else {
                preconditionFailure("Missing modal row registration")
            }
            let cell = collection.dequeueReusableCell(
                withReuseIdentifier: reuse, for: indexPath
            ) as! UKModalRowCell
            let visible = section.rows.filter { !section.hiddenRows.contains(ObjectIdentifier($0)) }
            cell.host(
                row, fill: section.fill,
                showsSeparator: indexPath.item < visible.count - 1
            )
            cell.alpha = pendingFadeRows.contains(id) ? 0 : 1
            return cell
        }
        let header = UICollectionView.SupplementaryRegistration<UKModalSectionHeader>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] view, _, indexPath in
            guard let self, let id = dataSource?.snapshot().sectionIdentifiers[indexPath.section],
                  let section = sectionByID[id] else { return }
            view.configure(
                title: section.title ?? "", icon: section.headerIcon,
                identifier: section.headerIdentifier,
                isFirst: visibleSections.first === section,
                leadingInset: 20 + UKFormContentLayout.gutters(
                    in: self.view, layout: ukWindowLayout
                ).leading,
                trailingInset: 20 + UKFormContentLayout.gutters(
                    in: self.view, layout: ukWindowLayout
                ).trailing
            )
        }
        let footer = UICollectionView.SupplementaryRegistration<UKModalSectionFooter>(
            elementKind: UICollectionView.elementKindSectionFooter
        ) { [weak self] view, _, indexPath in
            guard let self, let id = dataSource?.snapshot().sectionIdentifiers[indexPath.section],
                  let section = sectionByID[id], let text = section.footer else { return }
            let gutters = UKFormContentLayout.gutters(
                in: self.view, layout: ukWindowLayout
            )
            view.configure(
                text, leadingInset: 20 + gutters.leading,
                trailingInset: 20 + gutters.trailing
            )
        }
        dataSource?.supplementaryViewProvider = { [weak self] collection, kind, indexPath in
            guard self != nil else { return nil }
            if kind == UICollectionView.elementKindSectionHeader {
                return collection.dequeueConfiguredReusableSupplementary(
                    using: header, for: indexPath
                )
            }
            if kind == UICollectionView.elementKindSectionFooter {
                return collection.dequeueConfiguredReusableSupplementary(
                    using: footer, for: indexPath
                )
            }
            return nil
        }
    }

    private func applySnapshot(
        animatingDifferences: Bool, completion: (() -> Void)? = nil
    ) {
        guard let dataSource else {
            completion?()
            return
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, ObjectIdentifier>()
        let shown = visibleSections
        for section in shown {
            snapshot.appendSections([section.id])
            snapshot.appendItems(
                section.rows
                    .map(ObjectIdentifier.init)
                    .filter { !section.hiddenRows.contains($0) },
                toSection: section.id
            )
        }
        dataSource.apply(snapshot, animatingDifferences: animatingDifferences, completion: completion)
        if #available(iOS 26.0, *) {
            collection.topEdgeEffect.isHidden = shown.first?.title != nil
        }
    }

    private func reconfigure(_ row: UIView) {
        let id = ObjectIdentifier(row)
        guard let dataSource, dataSource.indexPath(for: id) != nil else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems([id])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func buttonRow(
        _ title: String, color: UIColor, identifier: String, action: @escaping () -> Void
    ) -> UIView {
        nonisolated(unsafe) let action = action
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.baseForegroundColor = color
        configuration.cornerStyle = .fixed
        configuration.background.cornerRadius = 0
        configuration.contentInsets = .zero
        configuration.titleAlignment = .leading
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UKFont.font(.body)
            return outgoing
        }
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            action()
            self?.refresh()
        })
        button.contentHorizontalAlignment = .leading
        button.accessibilityIdentifier = identifier
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }
}

/// A one-level list page built lazily by a navigation-row factory.
@MainActor
final class UKModalSubpage: UKModalListViewController {
    private let makeSections: (UKModalListViewController) -> Void

    /// Creates a sub-page.
    ///
    /// - Parameter builder: Adds this page's sections.
    init(builder: @escaping (UKModalListViewController) -> Void) {
        makeSections = builder
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func build() { makeSections(self) }
}

/// One accessible title, value and disclosure control.
@MainActor
private final class UKModalNavigationRow: UIControl {
    private let texts = UIStackView()
    private let title = UKLabel()
    private let value = UKLabel(style: .subheadline)
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))

    init(title: String, icon: UIImage?, identifier: String, value: String?, enabled: Bool) {
        super.init(frame: .zero)
        self.title.text = title
        self.title.isAccessibilityElement = false
        self.value.isAccessibilityElement = false
        texts.addArrangedSubview(self.title)
        texts.addArrangedSubview(self.value)
        texts.spacing = 8
        texts.axis = .horizontal
        self.value.textAlignment = .right
        self.value.textColor = BrandUIColors.textSecondary
        self.value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        chevron.tintColor = BrandUIColors.textMuted
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        chevron.isAccessibilityElement = false
        let leading: UIView?
        if let icon {
            let image = UIImageView(image: icon)
            image.contentMode = .scaleAspectFit
            image.isAccessibilityElement = false
            image.widthAnchor.constraint(equalToConstant: 24).isActive = true
            image.heightAnchor.constraint(equalToConstant: 24).isActive = true
            leading = image
        } else {
            leading = nil
        }
        let row = UIStackView(arrangedSubviews: [leading, texts, chevron].compactMap { $0 })
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        isAccessibilityElement = true
        accessibilityIdentifier = identifier
        accessibilityTraits = .button
        accessibilityLabel = title
        accessibilityHint = "Shows \(title) filters"
        update(value: value, enabled: enabled)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (row: UKModalNavigationRow, _) in row.updateTextAxis()
        }
        updateTextAxis()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates the value summary and enabled state.
    func update(value: String?, enabled: Bool) {
        self.value.text = value
        self.value.isHidden = value == nil
        accessibilityValue = value
        isEnabled = enabled
        alpha = enabled ? 1 : 0.55
        var traits: UIAccessibilityTraits = .button
        if !enabled { traits.insert(.notEnabled) }
        accessibilityTraits = traits
        setNeedsLayout()
    }

    override var isHighlighted: Bool {
        didSet { alpha = isEnabled ? (isHighlighted ? 0.6 : 1) : 0.55 }
    }

    private func updateTextAxis() {
        let accessibility = UKFont.isAccessibilitySize(traitCollection)
        texts.axis = accessibility ? .vertical : .horizontal
        texts.alignment = accessibility ? .leading : .center
        value.textAlignment = accessibility ? .left : .right
    }
}
#endif
