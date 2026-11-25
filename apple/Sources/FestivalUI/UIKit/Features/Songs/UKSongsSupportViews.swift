#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Section header

/// Canonical Songs section-bar policy for compositional-list pinning.
enum UKSongsSectionBar {
    /// Enables native pinning for one boundary supplementary header.
    static func pin(_ header: NSCollectionLayoutBoundarySupplementaryItem) {
        header.pinToVisibleBounds = true
        header.zIndex = 100
    }

    /// Whether the section title needs an opaque accessibility backing.
    ///
    /// The normal decorated page lets the shared artwork show through. The same
    /// accessibility settings that make scroll edges hard and materials opaque keep
    /// the pinned title on a solid page surface.
    static func usesOpaquePaint(
        systemReduceTransparency: Bool, systemIncreasedContrast: Bool,
        lessTransparency: Bool, moreContrast: Bool, glassAvailable: Bool
    ) -> Bool {
        if !glassAvailable { return true }
        return FestivalGlassSurface.resolve(
            reduceTransparency: systemReduceTransparency,
            increasedContrast: systemIncreasedContrast,
            lessTransparency: lessTransparency,
            moreContrast: moreContrast,
            glassAvailable: glassAvailable
        ) == .opaque
    }
}

/// A section's native pinned title (`SongsInlineSectionTitle`): the collection pins this
/// boundary supplementary view while rows receive the separate edge mask.
final class UKSongsSectionHeaderView: UICollectionReusableView {
    static let kind = "UKSongsSectionHeader"
    static let topPadding: CGFloat = 8
    static let bottomPadding: CGFloat = 2
    private let label = UILabel()
    private var listIdentifier = ""
    private var appearanceObserver: UKAccessibilityObserver?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        label.font = UKFont.font(.subheadline, weight: .bold)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = BrandUIColors.textPrimary
        label.numberOfLines = 0
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = [.staticText, .header]
        appearanceObserver = UKAccessibilityObserver { [weak self] in self?.refreshPaint() }
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (self: UKSongsSectionHeaderView, _) in
            self.refreshPaint()
        }
        refreshPaint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Sets the title.
    func configure(group: SongsListGroup) {
        label.text = group.label
        accessibilityLabel = group.spokenLabel ?? group.label
        listIdentifier = group.accessibilityID
        setPinned(false)
        setNeedsLayout()
    }

    /// Keeps the pinned heading discoverable under the established UIKit test/accessibility
    /// identifier while retaining the group's identifier for its in-list state.
    func setPinned(_ pinned: Bool, obscured: Bool = false) {
        accessibilityIdentifier = pinned ? "fst.songs.section-bar" : listIdentifier
        accessibilityElementsHidden = obscured
        isAccessibilityElement = !obscured
        alpha = obscured ? 0 : 1
    }

    /// Applies the decorated or opaque paint for the active accessibility policy.
    func applyPaint(
        systemReduceTransparency: Bool, systemIncreasedContrast: Bool,
        lessTransparency: Bool, moreContrast: Bool, glassAvailable: Bool
    ) {
        let opaque = UKSongsSectionBar.usesOpaquePaint(
            systemReduceTransparency: systemReduceTransparency,
            systemIncreasedContrast: systemIncreasedContrast,
            lessTransparency: lessTransparency,
            moreContrast: moreContrast,
            glassAvailable: glassAvailable
        )
        backgroundColor = opaque ? BrandUIColors.appBackground : .clear
    }

    private func refreshPaint() {
        applyPaint(
            systemReduceTransparency: UKAccessibility.systemReduceTransparency,
            systemIncreasedContrast: UKAccessibility.systemIncreasedContrast(traitCollection),
            lessTransparency: UKAccessibility.lessTransparency,
            moreContrast: UKAccessibility.moreContrast,
            glassAvailable: FestivalGlassSurface.glassAvailable
        )
    }

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let attributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
        let text = label.sizeThatFits(CGSize(width: layoutAttributes.size.width - 40, height: .greatestFiniteMagnitude))
        attributes.size.height = ceil(text.height) + Self.topPadding + Self.bottomPadding
        return attributes
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = CGRect(x: 20, y: Self.topPadding, width: max(0, bounds.width - 40), height: max(0, bounds.height - Self.topPadding - Self.bottomPadding))
    }
}

// MARK: - Filter row actions

/// Sort and Filter controls for Songs' filter row. One instance belongs to the system
/// drawer; the Duo instance moves from the field to the trailing pane in book pose.
final class UKSongsFilterActions: UIView {
    /// Minimum width left for the editable part of a labelled field.
    static let minimumFieldWidth: CGFloat = 160
    private static let bookSpacing: CGFloat = 8
    private static let target: CGFloat = 44
    /// Minimum pane budget for two icon buttons and their gap.
    static var minimumBookWidth: CGFloat { 2 * target + bookSpacing }

    var onSort: (() -> Void)?
    var onFilter: (() -> Void)?

    private let stack = UIStackView()
    private let sort = UIButton(type: .system)
    private let filter = UIButton(type: .system)
    private weak var field: UITextField?
    private weak var overlayHost: UIView?
    private var bookPresentation = false
    private var sortActive = false
    private var filterActive = false
    private var appearanceObserver: UKAccessibilityObserver?
    private var overlayConstraints: [NSLayoutConstraint] = []
    private lazy var rightViewReserve = UKSongsFilterActionReserve(actions: self)
    private lazy var accessibilityIconWidths = [sort, filter].map { button in
        let width = button.widthAnchor.constraint(equalToConstant: Self.target)
        // Let the stack collapse an unavailable action.
        width.priority = UILayoutPriority(999)
        return width
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = true
        addSubview(stack)
        isAccessibilityElement = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        sort.addAction(UIAction { [weak self] _ in self?.onSort?() }, for: .touchUpInside)
        filter.addAction(UIAction { [weak self] _ in self?.onFilter?() }, for: .touchUpInside)
        for (button, symbol) in [(sort, "arrow.up.arrow.down"), (filter, "line.3.horizontal.decrease")] {
            var configuration = UIButton.Configuration.plain()
            configuration.image = UIImage(systemName: symbol)
            button.configuration = configuration
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.target).isActive = true
            let minimumWidth = button.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.target)
            minimumWidth.priority = UILayoutPriority(999)
            minimumWidth.isActive = true
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.showsLargeContentViewer = true
            stack.addArrangedSubview(button)
        }
        sort.accessibilityIdentifier = "fst.songs.sort"
        sort.accessibilityLabel = "Sort"
        filter.accessibilityIdentifier = "fst.songs.filter"
        filter.accessibilityLabel = "Filter Songs"
        refreshSymbolSizes()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (actions: UKSongsFilterActions, _) in actions.refreshSymbolSizes()
        }
        registerForTraitChanges([UITraitAccessibilityContrast.self]) {
            (actions: UKSongsFilterActions, _) in actions.refreshBookAppearance()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Installs the action controls as a native text field's trailing accessory.
    func install(in field: UITextField) {
        detachOverlay()
        overlayHost = nil
        bookPresentation = false
        stack.spacing = 0
        translatesAutoresizingMaskIntoConstraints = true
        self.field = field
        maintainPresentation()
    }

    /// Moves the same actions out of the text field into the trailing book pane.
    ///
    /// - Parameters:
    ///   - search: The leading pane's field, which sets the row's vertical anchor.
    ///   - host: The shared page view containing both panes.
    func install(beside search: UKBottomSearchField, in host: UIView) {
        guard !bookPresentation || overlayHost !== host else { return }
        detachOverlay()
        let previousField = field
        field = nil
        if previousField?.rightView === self { previousField?.rightView = nil }
        bookPresentation = true
        stack.spacing = Self.bookSpacing
        overlayHost = host
        translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(self)
        overlayConstraints = [
            trailingAnchor.constraint(
                equalTo: host.safeAreaLayoutGuide.trailingAnchor, constant: -BottomSearchFieldPlacement.margin
            ),
            centerYAnchor.constraint(equalTo: search.centerYAnchor),
            heightAnchor.constraint(equalToConstant: Self.target),
        ]
        NSLayoutConstraint.activate(overlayConstraints)
        if appearanceObserver == nil {
            appearanceObserver = UKAccessibilityObserver { [weak self] in self?.refreshBookAppearance() }
        }
    }

    /// Presents the interactive controls beside a managed `UISearchTextField` while a
    /// noninteractive right-view reserve keeps the native text and Clear button clear.
    func install(in searchBar: UISearchBar) {
        let field = searchBar.searchTextField
        let presentationChanged = overlayHost !== searchBar
            || self.field !== field
            || overlayConstraints.isEmpty
        if presentationChanged {
            detachOverlay()
            overlayHost = searchBar
            self.field = field
            translatesAutoresizingMaskIntoConstraints = false
            searchBar.addSubview(self)
            overlayConstraints = [
                trailingAnchor.constraint(
                    equalTo: field.trailingAnchor,
                    constant: -GlobalSearchField.clearTarget
                ),
                centerYAnchor.constraint(equalTo: field.centerYAnchor),
                heightAnchor.constraint(equalToConstant: Self.target),
            ]
            NSLayoutConstraint.activate(overlayConstraints)
        } else if superview !== searchBar {
            searchBar.addSubview(self)
        }
        maintainPresentation()
    }

    /// Updates names, values, active tint and whether visible text accompanies each icon.
    func update(
        showLabels: Bool, canFilter: Bool, sortValue: String, filterValue: String,
        sortActive: Bool, filterActive: Bool
    ) {
        self.sortActive = sortActive
        self.filterActive = filterActive
        apply(sort, title: showLabels ? "Sort" : nil, active: sortActive)
        apply(filter, title: showLabels ? "Filter" : nil, active: filterActive)
        sort.accessibilityValue = sortValue
        filter.accessibilityValue = filterValue
        filter.isHidden = !canFilter
        invalidateIntrinsicContentSize()
        stack.setNeedsLayout()
        if !bookPresentation && overlayHost != nil {
            rightViewReserve.invalidateIntrinsicContentSize()
            rightViewReserve.sizeToFit()
        } else if !bookPresentation {
            sizeToFit()
        }
        field?.setNeedsLayout()
    }

    /// Whether the field has the required editable width with labels and, for a managed
    /// search field, UIKit's trailing Clear Search target.
    func labelsFit(in field: UITextField) -> Bool {
        let clearWidth = overlayHost != nil ? GlobalSearchField.clearTarget : 0
        return field.bounds.width - intrinsicContentSize.width - clearWidth
            >= Self.minimumFieldWidth
    }

    /// Restores the attachment UIKit may have relaid out after navigation-bar placement.
    func refreshPresentation() {
        maintainPresentation()
    }

    private func refreshBookAppearance() {
        guard bookPresentation else { return }
        apply(sort, title: sort.configuration?.title, active: sortActive)
        apply(filter, title: filter.configuration?.title, active: filterActive)
        invalidateIntrinsicContentSize()
    }

    private func apply(_ button: UIButton, title: String?, active: Bool) {
        let previous = button.configuration
        var configuration: UIButton.Configuration
        if bookPresentation {
            if #available(iOS 26.0, *), UKAccessibility.glassSurface(traitCollection) == .glass {
                configuration = active ? .prominentGlass() : .clearGlass()
                if active { configuration.baseBackgroundColor = UKAccentText.prominentFill }
            } else {
                configuration = .filled()
                configuration.baseBackgroundColor = active ? UKAccentText.prominentFill : BrandUIColors.cardBackground
                configuration.background.strokeColor = BrandUIColors.borderSubtle
                configuration.background.strokeWidth = 1
            }
            configuration.cornerStyle = .capsule
            configuration.baseForegroundColor = BrandUIColors.textPrimary
        } else {
            configuration = .plain()
            configuration.baseForegroundColor = active ? BrandUIColors.gold : BrandUIColors.accentBlue
        }
        configuration.image = previous?.image
        configuration.preferredSymbolConfigurationForImage = previous?.preferredSymbolConfigurationForImage
        configuration.title = title
        configuration.imagePadding = title == nil ? 0 : 6
        let inset: CGFloat = bookPresentation && title == nil ? 0 : 8
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset)
        button.configuration = configuration
    }

    /// Keep icon-only actions inside their 44 pt slots at accessibility sizes.
    ///
    /// Text and native text-field editing keep their own Dynamic Type sizing.
    private func refreshSymbolSizes() {
        let fixedWidth = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        for width in accessibilityIconWidths { width.isActive = fixedWidth }
        for button in [sort, filter] {
            guard var configuration = button.configuration else { continue }
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
                pointSize: UKFloatingPageToolsView.symbolPointSize(for: traitCollection)
            )
            button.configuration = configuration
            button.largeContentTitle = button.accessibilityLabel
            button.largeContentImage = configuration.image
        }
        invalidateIntrinsicContentSize()
        stack.setNeedsLayout()
        if !bookPresentation && overlayHost != nil {
            rightViewReserve.invalidateIntrinsicContentSize()
            rightViewReserve.sizeToFit()
        } else if !bookPresentation {
            sizeToFit()
        }
        field?.setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(
            width: stack.systemLayoutSizeFitting(
                CGSize(width: UIView.layoutFittingCompressedSize.width, height: Self.target),
                withHorizontalFittingPriority: .fittingSizeLevel,
                verticalFittingPriority: .required
            ).width,
            height: Self.target
        )
    }

    /// A text field asks its `rightView` to size itself; a plain `UIView` otherwise
    /// returns its current (initially zero) bounds.
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        intrinsicContentSize
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        stack.frame = bounds
        maintainPresentation()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { maintainPresentation() }
    }

    private func detachOverlay() {
        NSLayoutConstraint.deactivate(overlayConstraints)
        overlayConstraints.removeAll()
        if overlayHost != nil { removeFromSuperview() }
    }

    private func maintainPresentation() {
        guard let field else { return }
        if let overlayHost {
            guard superview === overlayHost else { return }
            if overlayHost.subviews.last !== self { overlayHost.bringSubviewToFront(self) }
            let reserveChanged = field.rightView !== rightViewReserve
                || field.rightViewMode != .always
            if reserveChanged {
                rightViewReserve.sizeToFit()
                field.rightView = rightViewReserve
                field.rightViewMode = .always
                field.setNeedsLayout()
            }
        } else {
            let accessoryChanged = field.rightView !== self
                || field.rightViewMode != .always
            if accessoryChanged {
                field.rightView = self
                field.rightViewMode = .always
                sizeToFit()
                field.setNeedsLayout()
            }
        }
    }
}

/// The noninteractive width reservation for actions that are siblings of `UISearchBar`.
private final class UKSongsFilterActionReserve: UIView {
    private weak var actions: UKSongsFilterActions?

    init(actions: UKSongsFilterActions) {
        self.actions = actions
        super.init(frame: .zero)
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: CGSize {
        let actionSize = actions?.intrinsicContentSize ?? .zero
        return CGSize(
            width: actionSize.width + GlobalSearchField.clearTarget,
            height: actionSize.height
        )
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        intrinsicContentSize
    }
}

// MARK: - Notice cell

/// A cell that shows one notice view above the rows (a banner, freshness notice or retry button).
final class UKSongsNoticeCell: UICollectionViewCell {
    private var hosted: UIView?
    private var listNotice: (view: UIView, insets: NSDirectionalEdgeInsets)?

    /// Hosts a notice directly, or with plain List insets and an optional divider.
    func host(_ view: UIView, listInsets: NSDirectionalEdgeInsets? = nil, separated: Bool = false) {
        hosted?.removeFromSuperview()
        listNotice = listInsets.map { (view, $0) }
        let row = listInsets == nil ? view : UIView()
        hosted = row
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            row.topAnchor.constraint(equalTo: contentView.topAnchor), row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        if let listInsets {
            row.backgroundColor = .systemBackground
            row.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: row.topAnchor, constant: listInsets.top),
                view.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -listInsets.bottom),
            ])
            pinHorizontallyToSafeArea(view, leading: listInsets.leading, trailing: listInsets.trailing)
            if separated {
                let divider = UKHairlineView(
                    leadingInset: listInsets.leading + 48, trailingInset: listInsets.trailing, color: .separator
                )
                row.addSubview(divider)
                divider.topAnchor.constraint(equalTo: row.topAnchor).isActive = true
                pinHorizontallyToSafeArea(divider)
            }
        }
    }

    private func pinHorizontallyToSafeArea(_ view: UIView, leading: CGFloat = 0, trailing: CGFloat = 0) {
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: leading),
            view.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -trailing),
        ])
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        // A folded cell can be measured before it inherits the rail's safe area.
        if listNotice != nil { contentView.invalidateIntrinsicContentSize() }
    }

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let attributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
        let width = layoutAttributes.size.width
        if let (view, insets) = listNotice {
            let noticeWidth = max(1, width - safeAreaInsets.left - safeAreaInsets.right - insets.leading - insets.trailing)
            attributes.size.height = UKSelfSizing.fittingHeight(of: view, width: noticeWidth) + insets.top + insets.bottom
        } else {
            attributes.size.height = UKSelfSizing.fittingHeight(of: contentView, width: width)
        }
        return attributes
    }
}

/// Native text actions for Songs notices and full-region states.
enum UKSongsButtons {
    /// Builds an unplated, leading-aligned action with a minimum 44 pt target.
    ///
    /// - Parameters:
    ///   - title: Spoken and displayed action name.
    ///   - identifier: Accessibility identifier.
    ///   - inList: Whether the button owns the plain List row's vertical padding.
    ///   - style: Dynamic Type text style.
    ///   - color: Text color.
    ///   - action: Called on activation.
    @MainActor
    static func plain(
        _ title: String, identifier: String, inList: Bool,
        style: UIFont.TextStyle = .body, color: UIColor = BrandUIColors.textPrimary,
        action: @escaping () -> Void
    ) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.titleAlignment = .leading
        configuration.titleLineBreakMode = .byWordWrapping
        configuration.baseForegroundColor = color
        let padding: CGFloat = inList ? 15 : 0
        configuration.contentInsets = NSDirectionalEdgeInsets(top: padding, leading: 0, bottom: padding, trailing: 0)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UKFont.preferredFont(style)
            return outgoing
        }
        nonisolated(unsafe) let action = action
        let button = UKSongsProfileActionButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.contentHorizontalAlignment = .leading
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 0
        button.accessibilityIdentifier = identifier
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    /// Measures the complete native button title at the same safe width the notice cell uses.
    private final class UKSongsProfileActionButton: UIButton {
        override func systemLayoutSizeFitting(
            _ targetSize: CGSize,
            withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
            verticalFittingPriority: UILayoutPriority
        ) -> CGSize {
            guard horizontalFittingPriority == .required, verticalFittingPriority == .fittingSizeLevel,
                  let label = titleLabel, let insets = configuration?.contentInsets else {
                return super.systemLayoutSizeFitting(
                    targetSize, withHorizontalFittingPriority: horizontalFittingPriority,
                    verticalFittingPriority: verticalFittingPriority
                )
            }
            let width = max(1, targetSize.width - insets.leading - insets.trailing)
            let titleHeight = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            return CGSize(width: targetSize.width, height: max(44, titleHeight + insets.top + insets.bottom))
        }
    }

    /// Builds a card-plated action for the Shop read and full-region recovery states.
    ///
    /// - Parameters:
    ///   - title: Label.
    ///   - identifier: Accessibility identifier.
    ///   - action: Called on tap.
    static func plated(_ title: String, identifier: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.baseForegroundColor = BrandUIColors.textPrimary
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        configuration.background.backgroundColor = BrandUIColors.cardBackground
        configuration.background.cornerRadius = 10
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UKFont.font(.body)
            return outgoing
        }
        nonisolated(unsafe) let action = action
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.accessibilityIdentifier = identifier
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }
}

// MARK: - Adjustable stop

/// The A-Z rail's VoiceOver control: an invisible adjustable element over the rail.
final class UKSongsAdjustableView: UIView {
    var onIncrement: (() -> Void)?
    var onDecrement: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func accessibilityIncrement() { onIncrement?() }
    override func accessibilityDecrement() { onDecrement?() }
}

// MARK: - A–Z scrubber

/// The trailing A–Z jump rail (``SongSectionIndexScrubber``): a capsule of letters that scrubs
/// the list under the finger, adjustable for VoiceOver.
final class UKSongSectionIndexView: UIView {
    private let card = UKCardView(cornerRadius: 11, capsule: true)
    private var labels: [UILabel] = []
    private var entries: [SongSectionIndexScrubber.Entry] = []
    private var sections: [SongSection] = []
    private var activeIndex = 0
    private var isActive = false
    private var touchIndex: Int?
    private let feedback = UISelectionFeedbackGenerator()
    private var labelHeight: CGFloat = SongSectionIndexScrubber.defaultLabelHeight
    private let adjustable = UKSongsAdjustableView()
    /// Called with a section's id as the rail passes over it.
    var onSelect: ((Int) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.translatesAutoresizingMaskIntoConstraints = true
        addSubview(card)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(scrub(_:)))
        press.minimumPressDuration = 0
        addGestureRecognizer(press)
        // The rail is a container: its letters are static texts under it (the SwiftUI strip's
        // `Text` children), and an adjustable stop inside it carries the VoiceOver control.
        isAccessibilityElement = false
        accessibilityIdentifier = "fst.songs.section-index"
        adjustable.isAccessibilityElement = true
        adjustable.accessibilityLabel = "Jump to section"
        adjustable.accessibilityIdentifier = "fst.songs.section-index.adjustable"
        adjustable.accessibilityTraits = .adjustable
        adjustable.onIncrement = { [weak self] in self?.move(by: 1) }
        adjustable.onDecrement = { [weak self] in self?.move(by: -1) }
        addSubview(adjustable)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The rail's scale for a text size (Caption 2 grows to Accessibility 2).
    static func scale(for category: UIContentSizeCategory) -> CGFloat {
        let points: CGFloat
        switch category {
        case .extraSmall, .small, .medium, .large, .unspecified: points = 11
        case .extraLarge: points = 13
        case .extraExtraLarge: points = 15
        case .extraExtraExtraLarge: points = 17
        case .accessibilityMedium: points = 20
        default: points = 24
        }
        return points / 11
    }

    /// The rail's width for a text size.
    static func width(for category: UIContentSizeCategory) -> CGFloat {
        (SongSectionIndexScrubber.baseWidth * scale(for: category)).rounded()
    }

    /// Sets the sections and fits the rail to `availableHeight`.
    ///
    /// - Parameters:
    ///   - sections: The A–Z sections.
    ///   - availableHeight: The most height the rail may take.
    /// - Returns: The rail's size.
    @discardableResult
    func configure(sections: [SongSection], availableHeight: CGFloat) -> CGSize {
        self.sections = sections
        let category = traitCollection.preferredContentSizeCategory
        let scale = Self.scale(for: category)
        let font = UKFont.font(.caption2, weight: .semibold)
        let sized = UIFont(descriptor: font.fontDescriptor, size: 11 * scale)
        let displayScale = max(1, traitCollection.displayScale)
        labelHeight = ceil(sized.lineHeight * displayScale) / displayScale
        let limit = SongSectionIndexScrubber.heightLimit(labelCount: sections.count, labelHeight: labelHeight, scale: scale)
            .map { min($0, availableHeight) } ?? availableHeight
        let capacity = SongSectionIndexScrubber.capacity(availableHeight: limit, labelHeight: labelHeight)
        entries = SongSectionIndexScrubber.entries(labels: sections.map(\.label), capacity: capacity)
        while labels.count < entries.count {
            let label = UILabel()
            label.textAlignment = .center
            card.contentView.addSubview(label)
            labels.append(label)
        }
        for (index, label) in labels.enumerated() {
            label.isHidden = index >= entries.count
            guard index < entries.count else { continue }
            label.font = sized
            label.text = entries[index].label
        }
        let height = 2 * SongSectionIndexScrubber.labelInset + CGFloat(entries.count) * labelHeight
            + CGFloat(max(0, entries.count - 1)) * SongSectionIndexScrubber.labelSpacing
        let size = CGSize(width: Self.width(for: category), height: height)
        adjustable.accessibilityValue = sections.indices.contains(activeIndex) ? sections[activeIndex].label : ""
        refreshColors()
        setNeedsLayout()
        return size
    }

    private func refreshColors() {
        for (index, label) in labels.enumerated() where index < entries.count {
            label.textColor = isActive && entries[index].sections.contains(activeIndex) ? BrandUIColors.gold : BrandUIColors.textPrimary
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        card.frame = bounds
        adjustable.frame = bounds
        var y = SongSectionIndexScrubber.labelInset
        for (index, label) in labels.enumerated() where index < entries.count {
            label.frame = CGRect(x: 0, y: y, width: bounds.width, height: labelHeight)
            y += labelHeight + SongSectionIndexScrubber.labelSpacing
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -8, dy: 0).contains(point)
    }

    @objc private func scrub(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            let y = gesture.location(in: self).y
            guard let index = SongSectionIndexScrubber.section(
                at: y, height: bounds.height, inset: SongSectionIndexScrubber.labelInset, entries: entries
            ), sections.indices.contains(index) else { return }
            isActive = true
            guard index != touchIndex else { return }
            touchIndex = index
            if index != activeIndex {
                activeIndex = index
                feedback.selectionChanged()
            }
            adjustable.accessibilityValue = sections[index].label
            refreshColors()
            onSelect?(sections[index].id)
        default:
            isActive = false
            touchIndex = nil
            refreshColors()
        }
    }

    private func move(by delta: Int) {
        guard !sections.isEmpty else { return }
        let index = min(sections.count - 1, max(0, activeIndex + delta))
        activeIndex = index
        adjustable.accessibilityValue = sections[index].label
        onSelect?(sections[index].id)
    }
}
#endif
