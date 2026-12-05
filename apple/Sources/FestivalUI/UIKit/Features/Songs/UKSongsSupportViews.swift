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
    private var fontRefresh: UKFontRefresh?
    /// Width kept clear of the A–Z rail beyond the 20 pt margin.
    var trailingReserve: CGFloat = 0 {
        didSet { if trailingReserve != oldValue { setNeedsLayout() } }
    }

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
        fontRefresh = UKFontRefresh(self) { [weak self] in
            self?.label.font = UKFont.font(.subheadline, weight: .bold)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The title text's own frame, matching the pinned supplementary's painted bounds.
    override var accessibilityFrame: CGRect {
        get { UIAccessibility.convertToScreenCoordinates(label.frame, in: self) }
        set { super.accessibilityFrame = newValue }
    }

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
        let text = label.sizeThatFits(
            CGSize(width: layoutAttributes.size.width - 40 - trailingReserve, height: .greatestFiniteMagnitude)
        )
        attributes.size.height = ceil(text.height) + Self.topPadding + Self.bottomPadding
        return attributes
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = CGRect(
            x: 20, y: Self.topPadding, width: max(0, bounds.width - 40 - trailingReserve),
            height: max(0, bounds.height - Self.topPadding - Self.bottomPadding)
        )
    }
}

// MARK: - Inline search field

/// A product-owned iPad row that keeps a native `UISearchTextField` beside the Songs actions.
///
/// The system stacked search controller still reserves the navigation-bar height and
/// adjusted scroll insets. Its managed field is hidden, while this row sizes a native
/// replacement with ordinary Auto Layout constraints instead of changing that field's
/// UIKit-owned frame.
final class UKSongsInlineSearchRow: UIView, UITextFieldDelegate {
    private static let minimumFieldHeight: CGFloat = 44
    private static let leadingMargin: CGFloat = 20
    private static let trailingMargin: CGFloat = 8

    let field = UISearchTextField()
    /// Called when native editing, including Clear, changes the query.
    var onChange: ((String) -> Void)?

    private let stack = UIStackView()
    private weak var actions: UKSongsFilterActions?
    private weak var searchBar: UISearchBar?
    private weak var reservedField: UISearchTextField?
    private var overlayConstraints: [NSLayoutConstraint] = []
    private var reservedAlpha: CGFloat?
    private var reservedInteraction: Bool?
    private var reservedAccessibilityHidden: Bool?
    private var reservedIdentifier: String?
    private var backing: SearchFieldBacking = .none

    /// Creates the iPad-only field/action row.
    ///
    /// - Parameter actions: The shared renderer and state owner for Sort and Filter.
    init(actions: UKSongsFilterActions) {
        self.actions = actions
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        overrideUserInterfaceStyle = .dark
        isAccessibilityElement = false
        field.placeholder = "Filter Songs"
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.returnKeyType = .search
        field.clearButtonMode = .whileEditing
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = BrandUIColors.textPrimary
        field.overrideUserInterfaceStyle = .dark
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.accessibilityIdentifier = "fst.songs.filter-field"
        field.accessibilityLabel = "Filter Songs"
        field.accessibilityTraits.insert(.searchField)
        field.delegate = self
        field.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onChange?(self.field.text ?? "")
        }, for: .editingChanged)
        heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumFieldHeight).isActive = true
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = BottomSearchFieldPlacement.actionGap
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(field)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            field.heightAnchor.constraint(equalTo: stack.heightAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The current query without converting through the reserved `UISearchBar`.
    var text: String {
        get { field.text ?? "" }
        set {
            guard field.text != newValue else { return }
            field.text = newValue
        }
    }

    /// Installs the row in the stacked search bar while retaining its native height reserve.
    ///
    /// - Parameter searchBar: The Songs search controller's stacked search bar.
    func install(in searchBar: UISearchBar) {
        if self.searchBar !== searchBar || reservedField !== searchBar.searchTextField {
            uninstall()
            self.searchBar = searchBar
            let reserved = searchBar.searchTextField
            reservedField = reserved
            reservedAlpha = reserved.alpha
            reservedInteraction = reserved.isUserInteractionEnabled
            reservedAccessibilityHidden = reserved.accessibilityElementsHidden
            reservedIdentifier = reserved.accessibilityIdentifier
            searchBar.addSubview(self)
            let nativeHeight = heightAnchor.constraint(equalTo: reserved.heightAnchor)
            nativeHeight.priority = .defaultHigh
            overlayConstraints = [
                leadingAnchor.constraint(
                    equalTo: searchBar.safeAreaLayoutGuide.leadingAnchor,
                    constant: Self.leadingMargin
                ),
                trailingAnchor.constraint(
                    equalTo: searchBar.safeAreaLayoutGuide.trailingAnchor,
                    constant: -Self.trailingMargin
                ),
                centerYAnchor.constraint(equalTo: reserved.centerYAnchor),
                nativeHeight,
            ]
            NSLayoutConstraint.activate(overlayConstraints)
        } else if superview !== searchBar {
            searchBar.addSubview(self)
        }
        hideReservedField()
        if let actions { actions.install(in: stack, after: field) }
        updateBacking(backing)
        refreshAccessibilityOrder()
        searchBar.bringSubviewToFront(self)
    }

    /// Restores the managed search field and detaches this iPad-only row.
    func uninstall() {
        NSLayoutConstraint.deactivate(overlayConstraints)
        overlayConstraints.removeAll()
        if let reserved = reservedField {
            reserved.alpha = reservedAlpha ?? 1
            reserved.isUserInteractionEnabled = reservedInteraction ?? true
            reserved.accessibilityElementsHidden = reservedAccessibilityHidden ?? false
            reserved.accessibilityIdentifier = reservedIdentifier
        }
        removeFromSuperview()
        searchBar = nil
        reservedField = nil
        reservedAlpha = nil
        reservedInteraction = nil
        reservedAccessibilityHidden = nil
        reservedIdentifier = nil
    }

    /// Applies the same glass or opaque backing as the system Songs drawer.
    ///
    /// - Parameter backing: The resolved field material for the current accessibility mode.
    func updateBacking(_ backing: SearchFieldBacking) {
        self.backing = backing
        if #available(iOS 26.0, *) {
            SearchFieldBackingView.apply(backing, to: field)
        }
    }

    /// Reattaches the action view if UIKit relaid the stacked search bar.
    func refreshPresentation() {
        hideReservedField()
        if let actions { actions.install(in: stack, after: field) }
        refreshAccessibilityOrder()
        superview?.bringSubviewToFront(self)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        hideReservedField()
        updateBacking(backing)
        refreshAccessibilityOrder()
        superview?.bringSubviewToFront(self)
    }

    private func hideReservedField() {
        guard let reservedField else { return }
        reservedField.alpha = 0
        reservedField.isUserInteractionEnabled = false
        reservedField.accessibilityElementsHidden = true
        reservedField.accessibilityIdentifier = "fst.songs.filter-field.reserved"
    }

    private func refreshAccessibilityOrder() {
        guard let actions else { return }
        accessibilityElements = [field] + actions.orderedAccessibilityElements
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}

// MARK: - Filter row actions

/// Sort and Filter controls for Songs' filter row. One instance belongs to the
/// system/iPad-inline field; the Duo instance sits beside its custom field and moves
/// to the trailing pane in book pose.
final class UKSongsFilterActions: UIView {
    /// Minimum width left for the editable part of a labelled field.
    static let minimumFieldWidth: CGFloat = 160
    private static let spacing = BottomSearchFieldPlacement.actionGap
    private static let target: CGFloat = 44
    /// Minimum pane budget for two icon buttons and their gap.
    static var minimumBookWidth: CGFloat { 2 * target + spacing }

    var onSort: (() -> Void)?
    var onFilter: (() -> Void)?

    private let stack = UIStackView()
    private let sort = UIButton(type: .system)
    private let filter = UIButton(type: .system)
    private let sortSelectedMark = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
    private let filterSelectedMark = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
    private weak var field: UITextField?
    private weak var overlayHost: UIView?
    private weak var searchBar: UISearchBar?
    private var splitPresentation = false
    private var systemPresentation = false
    private var sortActive = false
    private var filterActive = false
    private var labelledSortWidth: CGFloat?
    private var labelledFilterWidth: CGFloat?
    private var appearanceObserver: UKAccessibilityObserver?
    private var overlayConstraints: [NSLayoutConstraint] = []
    private var systemFieldConstraints: [NSLayoutConstraint] = []
    private var originalSystemMargins: NSDirectionalEdgeInsets?
    private var originalSystemFieldTranslatesAutoresizingMaskIntoConstraints: Bool?
    private var originalSystemAccessibilityElements: [Any]?
    private var reservedSystemMargin: UIUserInterfaceLayoutDirection?
    private var systemMarginObservation: NSKeyValueObservation?
    private var systemFieldBoundsObservation: NSKeyValueObservation?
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
        stack.spacing = Self.spacing
        stack.translatesAutoresizingMaskIntoConstraints = true
        addSubview(stack)
        isAccessibilityElement = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        sort.addAction(UIAction { [weak self] _ in self?.onSort?() }, for: .touchUpInside)
        filter.addAction(UIAction { [weak self] _ in self?.onFilter?() }, for: .touchUpInside)
        for (button, mark, symbol) in [
            (sort, sortSelectedMark, "arrow.up.arrow.down"),
            (filter, filterSelectedMark, "line.3.horizontal.decrease"),
        ] {
            var configuration = UIButton.Configuration.plain()
            configuration.image = UIImage(systemName: symbol)
            button.configuration = configuration
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.target).isActive = true
            let minimumWidth = button.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.target)
            minimumWidth.priority = UILayoutPriority(999)
            minimumWidth.isActive = true
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.showsLargeContentViewer = true
            mark.tintColor = BrandUIColors.textPrimary
            mark.isAccessibilityElement = false
            mark.accessibilityElementsHidden = true
            mark.translatesAutoresizingMaskIntoConstraints = false
            mark.isHidden = true
            button.addSubview(mark)
            NSLayoutConstraint.activate([
                mark.topAnchor.constraint(equalTo: button.topAnchor, constant: 2),
                mark.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -2),
                mark.widthAnchor.constraint(equalToConstant: 12),
                mark.heightAnchor.constraint(equalToConstant: 12),
            ])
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
            (actions: UKSongsFilterActions, _) in actions.refreshAppearance()
        }
        appearanceObserver = UKAccessibilityObserver { [weak self] in self?.refreshAppearance() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Moves the same actions beside the custom field, with an optional book split.
    ///
    /// - Parameters:
    ///   - search: The leading pane's field, which sets the row's vertical anchor.
    ///   - host: The shared page view containing both panes.
    ///   - split: Whether the field and actions occupy opposite book panes.
    func install(beside search: UKBottomSearchField, in host: UIView, split: Bool) {
        let layoutDirection = host.effectiveUserInterfaceLayoutDirection
        guard overlayHost !== host || field !== search.field || splitPresentation != split
            || self.searchBar != nil
        else {
            maintainPresentation()
            return
        }
        detachOverlay()
        field = search.field
        splitPresentation = split
        systemPresentation = false
        overlayHost = host
        translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(self)
        let edge: NSLayoutConstraint
        if split {
            edge = layoutDirection == .leftToRight
                ? trailingAnchor.constraint(
                    equalTo: host.safeAreaLayoutGuide.trailingAnchor,
                    constant: -BottomSearchFieldPlacement.margin
                )
                : leadingAnchor.constraint(
                    equalTo: host.safeAreaLayoutGuide.leadingAnchor,
                    constant: BottomSearchFieldPlacement.margin
                )
        } else {
            edge = layoutDirection == .leftToRight
                ? leadingAnchor.constraint(
                    equalTo: search.trailingAnchor,
                    constant: BottomSearchFieldPlacement.actionGap
                )
                : trailingAnchor.constraint(
                    equalTo: search.leadingAnchor,
                    constant: -BottomSearchFieldPlacement.actionGap
                )
        }
        overlayConstraints = [edge, centerYAnchor.constraint(equalTo: search.centerYAnchor),
                              heightAnchor.constraint(equalToConstant: Self.target)]
        NSLayoutConstraint.activate(overlayConstraints)
        refreshAppearance()
    }

    /// Presents the interactive controls beside a managed `UISearchTextField`.
    func install(in searchBar: UISearchBar) {
        let field = searchBar.searchTextField
        let presentationChanged = overlayHost !== searchBar || self.searchBar !== searchBar
            || self.field !== field
            || overlayConstraints.isEmpty || splitPresentation
        if presentationChanged {
            detachOverlay()
            self.searchBar = searchBar
            overlayHost = searchBar
            self.field = field
            splitPresentation = false
            systemPresentation = true
            originalSystemAccessibilityElements = searchBar.accessibilityElements
            translatesAutoresizingMaskIntoConstraints = false
            searchBar.addSubview(self)
            overlayConstraints = [
                trailingAnchor.constraint(
                    equalTo: searchBar.safeAreaLayoutGuide.trailingAnchor,
                    constant: -BottomSearchFieldPlacement.actionGap
                ),
                centerYAnchor.constraint(equalTo: searchBar.safeAreaLayoutGuide.centerYAnchor),
                heightAnchor.constraint(equalToConstant: Self.target),
            ]
            NSLayoutConstraint.activate(overlayConstraints)
            refreshAppearance()
            installSystemFieldConstraints(on: field, in: searchBar)
            observeSystemFieldMargins(of: searchBar)
            observeSystemFieldBounds(of: field)
        } else if superview !== searchBar {
            searchBar.addSubview(self)
        }
        reserveSystemFieldSpace()
    }

    /// Presents the actions in a product-owned field row instead of the managed search bar.
    ///
    /// - Parameters:
    ///   - stack: The row's horizontal stack.
    ///   - field: The native replacement search field preceding the actions.
    func install(in stack: UIStackView, after field: UITextField) {
        let changed = overlayHost !== stack || self.field !== field || superview !== stack
            || !stack.arrangedSubviews.contains(where: { $0 === self })
        if changed {
            detachOverlay()
            overlayHost = stack
            self.field = field
            splitPresentation = false
            systemPresentation = false
            translatesAutoresizingMaskIntoConstraints = false
            let insertion = stack.arrangedSubviews.firstIndex(where: { $0 === field }).map { $0 + 1 }
                ?? stack.arrangedSubviews.endIndex
            stack.insertArrangedSubview(self, at: insertion)
            refreshAppearance()
        }
        maintainPresentation()
    }

    /// Updates names, values, active tint and whether visible text accompanies each icon.
    func update(
        showLabels: Bool, canFilter: Bool, sortValue: String, filterValue: String,
        sortActive: Bool, filterActive: Bool
    ) {
        let sortTitle = showLabels ? "Sort" : nil
        let filterTitle = showLabels ? "Filter" : nil
        let sortChanged = self.sortActive != sortActive || sort.configuration?.title != sortTitle
        let filterChanged = self.filterActive != filterActive || filter.configuration?.title != filterTitle
        let visibilityChanged = filter.isHidden == canFilter
        if self.sortActive != sortActive { labelledSortWidth = nil }
        if self.filterActive != filterActive { labelledFilterWidth = nil }
        self.sortActive = sortActive
        self.filterActive = filterActive
        if sortChanged { apply(sort, title: sortTitle, active: sortActive) }
        if filterChanged { apply(filter, title: filterTitle, active: filterActive) }
        if sort.accessibilityValue != sortValue { sort.accessibilityValue = sortValue }
        if filter.accessibilityValue != filterValue { filter.accessibilityValue = filterValue }
        if visibilityChanged { filter.isHidden = !canFilter }
        guard sortChanged || filterChanged || visibilityChanged else { return }
        invalidateIntrinsicContentSize()
        stack.setNeedsLayout()
        setNeedsLayout()
        field?.setNeedsLayout()
        refreshAccessibilityOrder()
    }

    /// Measures labelled actions without installing them or changing the active layout.
    func labelledWidth(canFilter: Bool) -> CGFloat {
        let sortWidth = labelledSortWidth ?? measureLabel("Sort", for: sort)
        labelledSortWidth = sortWidth
        guard canFilter else { return sortWidth }
        let filterWidth = labelledFilterWidth ?? measureLabel("Filter", for: filter)
        labelledFilterWidth = filterWidth
        return sortWidth + Self.spacing + filterWidth
    }

    private func measureLabel(_ title: String, for button: UIButton) -> CGFloat {
        var width = Self.target
        traitCollection.performAsCurrent {
            let sizingButton = UIButton(configuration: configuration(for: button, title: title, active: button.isSelected))
            width = max(width, sizingButton.intrinsicContentSize.width)
        }
        return width
    }

    /// Projects space left by labelled actions in a managed or product-owned search row.
    func editableWidth(reserving actions: CGFloat) -> CGFloat {
        guard let field else { return 0 }
        if let searchBar, let container = field.superview, field.bounds.width > 0 {
            let safe = searchBar.convert(searchBar.safeAreaLayoutGuide.layoutFrame, to: container)
            let span = searchBar.effectiveUserInterfaceLayoutDirection == .rightToLeft
                ? field.frame.maxX - safe.minX : safe.maxX - field.frame.minX
            return max(0, span - actions - 2 * Self.spacing - GlobalSearchField.clearTarget)
        }
        guard let overlayHost, overlayHost.bounds.width > 0 else { return 0 }
        return max(0, overlayHost.bounds.width - actions - Self.spacing - GlobalSearchField.clearTarget)
    }

    /// Restores the attachment UIKit may have relaid out after navigation-bar placement.
    func refreshPresentation() {
        maintainPresentation()
        reserveSystemFieldSpace()
    }

    /// The controls in the drawn and spoken order, with unavailable Filter omitted.
    var orderedAccessibilityElements: [UIView] {
        filter.isHidden ? [sort] : [sort, filter]
    }

    private func refreshAppearance() {
        labelledSortWidth = nil
        labelledFilterWidth = nil
        apply(sort, title: sort.configuration?.title, active: sortActive)
        apply(filter, title: filter.configuration?.title, active: filterActive)
        invalidateIntrinsicContentSize()
    }

    private func apply(_ button: UIButton, title: String?, active: Bool) {
        button.configuration = configuration(for: button, title: title, active: active)
        button.isSelected = active
        if active {
            button.accessibilityTraits.insert(.selected)
        } else {
            button.accessibilityTraits.subtract(.selected)
        }
        (button === sort ? sortSelectedMark : filterSelectedMark).isHidden = !active
        refreshAccessibilityOrder()
    }

    private func refreshAccessibilityOrder() {
        accessibilityElements = orderedAccessibilityElements
        if systemPresentation, let searchBar, let field {
            searchBar.accessibilityElements = [field] + orderedAccessibilityElements
        }
    }

    private func configuration(for button: UIButton, title: String?, active: Bool) -> UIButton.Configuration {
        let previous = button.configuration
        var configuration: UIButton.Configuration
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
        configuration.image = previous?.image
        configuration.preferredSymbolConfigurationForImage = previous?.preferredSymbolConfigurationForImage
        configuration.title = title
        configuration.imagePadding = title == nil ? 0 : 6
        let inset: CGFloat = title == nil ? 0 : 8
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset)
        return configuration
    }

    /// Keep icon-only actions inside their 44 pt slots at accessibility sizes.
    ///
    /// Text and native text-field editing keep their own Dynamic Type sizing.
    private func refreshSymbolSizes() {
        labelledSortWidth = nil
        labelledFilterWidth = nil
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

    /// The natural size of both independently presented actions.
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
        if window != nil {
            maintainPresentation()
            reserveSystemFieldSpace()
        }
    }

    private func detachOverlay() {
        NSLayoutConstraint.deactivate(overlayConstraints)
        overlayConstraints.removeAll()
        restoreSystemFieldSpace()
        if overlayHost != nil { removeFromSuperview() }
        searchBar = nil
        splitPresentation = false
        systemPresentation = false
    }

    private func maintainPresentation() {
        guard let overlayHost, superview === overlayHost else { return }
        if overlayHost.subviews.last !== self { overlayHost.bringSubviewToFront(self) }
    }

    /// Restores the reservation if UIKit resets the bar's margins during a later layout.
    private func observeSystemFieldMargins(of searchBar: UISearchBar) {
        systemMarginObservation = searchBar.observe(\.directionalLayoutMargins, options: [.new]) {
            [weak self] _, _ in
            MainActor.assumeIsolated { self?.reserveSystemFieldSpace() }
        }
    }

    /// Re-applies the reservation when UIKit replaces the managed field's bounds.
    private func observeSystemFieldBounds(of field: UISearchTextField) {
        systemFieldBoundsObservation = field.observe(\.bounds, options: [.new]) {
            [weak self] _, _ in
            MainActor.assumeIsolated { self?.reserveSystemFieldSpace() }
        }
    }

    /// Keeps the real managed field on the left side of the independent action group.
    private func installSystemFieldConstraints(on field: UISearchTextField, in searchBar: UISearchBar) {
        originalSystemFieldTranslatesAutoresizingMaskIntoConstraints =
            field.translatesAutoresizingMaskIntoConstraints
        field.translatesAutoresizingMaskIntoConstraints = false
        systemFieldConstraints = [
            field.leadingAnchor.constraint(equalTo: searchBar.safeAreaLayoutGuide.leadingAnchor),
            field.trailingAnchor.constraint(
                equalTo: leadingAnchor, constant: -BottomSearchFieldPlacement.actionGap
            ),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.target),
        ]
        NSLayoutConstraint.activate(systemFieldConstraints)
    }

    /// Lets UIKit size its `UISearchTextField` around the independent action group.
    private func reserveSystemFieldSpace() {
        guard systemPresentation, let searchBar, let field,
              searchBar.bounds.width > 0
        else { return }
        if !systemFieldConstraints.isEmpty {
            field.translatesAutoresizingMaskIntoConstraints = false
            systemFieldConstraints.forEach { $0.isActive = true }
        }
        if originalSystemMargins == nil {
            originalSystemMargins = searchBar.directionalLayoutMargins
        }
        guard let originalSystemMargins else { return }
        let direction = searchBar.effectiveUserInterfaceLayoutDirection
        var margins = searchBar.directionalLayoutMargins
        var changed = false
        if let reservedSystemMargin, reservedSystemMargin != direction {
            if reservedSystemMargin == .rightToLeft {
                margins.leading = originalSystemMargins.leading
            } else {
                margins.trailing = originalSystemMargins.trailing
            }
            changed = true
        }
        let reservation = intrinsicContentSize.width + 2 * Self.spacing
        if direction == .rightToLeft {
            if abs(margins.leading - reservation) > 0.5 {
                margins.leading = reservation
                changed = true
            }
        } else if abs(margins.trailing - reservation) > 0.5 {
            margins.trailing = reservation
            changed = true
        }
        reservedSystemMargin = direction
        if changed {
            searchBar.directionalLayoutMargins = margins
            searchBar.setNeedsLayout()
        }
        if let container = field.superview {
            let actionFrame = convert(bounds, to: container)
            if !actionFrame.isEmpty {
                var fieldFrame = field.frame
                if direction == .rightToLeft {
                    let minimum = actionFrame.maxX + Self.spacing
                    if fieldFrame.minX < minimum - 0.5 {
                        let maximum = fieldFrame.maxX
                        fieldFrame.origin.x = minimum
                        fieldFrame.size.width = max(1, maximum - minimum)
                    }
                } else {
                    let maximum = actionFrame.minX - Self.spacing
                    if fieldFrame.maxX > maximum + 0.5 {
                        fieldFrame.size.width = max(1, maximum - fieldFrame.minX)
                    }
                }
                if fieldFrame != field.frame {
                    field.frame = fieldFrame
                }
            }
        }
        field.setNeedsLayout()
    }

    private func restoreSystemFieldSpace() {
        systemMarginObservation = nil
        systemFieldBoundsObservation = nil
        NSLayoutConstraint.deactivate(systemFieldConstraints)
        systemFieldConstraints.removeAll()
        if let field, let translates =
            originalSystemFieldTranslatesAutoresizingMaskIntoConstraints {
            field.translatesAutoresizingMaskIntoConstraints = translates
        }
        originalSystemFieldTranslatesAutoresizingMaskIntoConstraints = nil
        searchBar?.accessibilityElements = originalSystemAccessibilityElements
        originalSystemAccessibilityElements = nil
        guard let searchBar, let originalSystemMargins, let reservedSystemMargin else { return }
        var margins = searchBar.directionalLayoutMargins
        if reservedSystemMargin == .rightToLeft {
            margins.leading = originalSystemMargins.leading
        } else {
            margins.trailing = originalSystemMargins.trailing
        }
        searchBar.directionalLayoutMargins = margins
        searchBar.setNeedsLayout()
        field?.setNeedsLayout()
        self.originalSystemMargins = nil
        self.reservedSystemMargin = nil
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

    /// The rail's semibold letter font at the current Dynamic Type size.
    static func letterFont(size: CGFloat, traits: UITraitCollection) -> UIFont {
        let metrics = UIFontMetrics(forTextStyle: .caption2)
        let unit = metrics.scaledValue(for: size, compatibleWith: traits)
        let base = unit > 0 ? size * size / unit : size
        return metrics.scaledFont(
            for: UIFont.systemFont(ofSize: base, weight: .semibold), compatibleWith: traits
        )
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
        let sized = Self.letterFont(size: 11 * scale, traits: traitCollection)
        let displayScale = max(1, traitCollection.displayScale)
        labelHeight = ceil(sized.lineHeight * displayScale) / displayScale
        let limit = SongSectionIndexScrubber.heightLimit(labelCount: sections.count, labelHeight: labelHeight, scale: scale)
            .map { min($0, availableHeight) } ?? availableHeight
        let capacity = SongSectionIndexScrubber.capacity(availableHeight: limit, labelHeight: labelHeight)
        entries = SongSectionIndexScrubber.entries(labels: sections.map(\.label), capacity: capacity)
        while labels.count < entries.count {
            let label = UILabel()
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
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
