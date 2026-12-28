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
    /// The title over the trailing card when two one-song sections share a line.
    static let trailingKind = "UKSongsTrailingSectionHeader"
    static let kinds = [kind, trailingKind]
    /// Whether this title belongs to a line's trailing section.
    private var trailing = false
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
    ///
    /// - Parameters:
    ///   - group: The section to name.
    ///   - trailing: Whether it sits over the trailing card of a shared line.
    func configure(group: SongsListGroup, trailing: Bool = false) {
        self.trailing = trailing
        label.text = group.label
        accessibilityLabel = group.spokenLabel ?? group.label
        listIdentifier = group.accessibilityID
        setPinned(false)
        setNeedsLayout()
    }

    /// Keeps the pinned heading discoverable under the established UIKit test/accessibility
    /// identifier while retaining the group's identifier for its in-list state.
    func setPinned(_ pinned: Bool, obscured: Bool = false) {
        accessibilityIdentifier = pinned
            ? (trailing ? "fst.songs.section-bar.trailing" : "fst.songs.section-bar") : listIdentifier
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

// MARK: - Filter row actions

/// Sort, Filter and optional Quick Links beside the Songs Filter field; Duo book pose can
/// move them to the trailing pane.
final class UKSongsFilterActions: UIView {
    /// Minimum width left for the editable part of a labelled field.
    static let minimumFieldWidth: CGFloat = 160
    private static let spacing = BottomSearchFieldPlacement.actionGap
    private static let horizontalGlyphOpticalScale: CGFloat = 1.6
    private(set) var controlHeight: CGFloat = PageToolMetrics.minimumTarget
    /// Minimum pane budget for icon buttons and their gaps.
    ///
    /// - Parameters:
    ///   - controlHeight: The shared height of every action.
    ///   - buttonCount: The number of available actions.
    static func minimumBookWidth(controlHeight: CGFloat, buttonCount: Int = 2) -> CGFloat {
        PageToolMetrics.iconRowWidth(count: max(1, buttonCount), height: controlHeight)
    }

    var onSort: (() -> Void)?
    var onFilter: (() -> Void)?
    var onQuickLinks: (() -> Void)?

    private let stack = UIStackView()
    private let sort = UIButton(type: .system)
    private let filter = UIButton(type: .system)
    private let quickLinks = UIButton(type: .system)
    private let sortGlyph = UIImageView(image: UIImage(systemName: PageToolSymbols.sort))
    private let filterGlyph = UIImageView(image: UIImage(systemName: PageToolSymbols.filter))
    private let quickLinksGlyph = UIImageView(image: UIImage(systemName: "list.bullet.indent"))
    private weak var field: UITextField?
    private weak var overlayHost: UIView?
    private var splitPresentation = false
    private var sortActive = false
    private var filterActive = false
    private var labelledSortWidth: CGFloat?
    private var labelledFilterWidth: CGFloat?
    private var labelledQuickLinksWidth: CGFloat?
    private var appearanceObserver: UKAccessibilityObserver?
    private var overlayConstraints: [NSLayoutConstraint] = []
    private var overlayEdge: NSLayoutConstraint?
    private var contentColumn: ContentColumnInsets = .standard
    private lazy var iconWidths = [sort, filter, quickLinks].map { button in
        let exact = button.widthAnchor.constraint(equalTo: button.heightAnchor)
        let minimum = button.widthAnchor.constraint(greaterThanOrEqualTo: button.heightAnchor)
        minimum.priority = UILayoutPriority(999)
        minimum.isActive = true
        return (exact: exact, minimum: minimum)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.spacing = Self.spacing
        stack.translatesAutoresizingMaskIntoConstraints = true
        addSubview(stack)
        isAccessibilityElement = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        sort.addAction(UIAction { [weak self] _ in self?.onSort?() }, for: .touchUpInside)
        filter.addAction(UIAction { [weak self] _ in self?.onFilter?() }, for: .touchUpInside)
        quickLinks.addAction(
            UIAction { [weak self] _ in self?.onQuickLinks?() },
            for: .touchUpInside
        )
        for button in [sort, filter, quickLinks] {
            var configuration = UIButton.Configuration.plain()
            button.configuration = configuration
            let glyph = glyph(for: button)
            glyph.adjustsImageSizeForAccessibilityContentSizeCategory = false
            glyph.isUserInteractionEnabled = false
            glyph.accessibilityElementsHidden = true
            glyph.translatesAutoresizingMaskIntoConstraints = false
            glyph.tintColor = BrandUIColors.textPrimary
            button.addSubview(glyph)
            NSLayoutConstraint.activate([
                glyph.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                glyph.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            ])
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.showsLargeContentViewer = true
            stack.addArrangedSubview(button)
            setIconOnly(true, for: button)
        }
        sort.accessibilityIdentifier = "fst.songs.sort"
        sort.accessibilityLabel = "Sort"
        filter.accessibilityIdentifier = "fst.songs.filter"
        filter.accessibilityLabel = "Filter Songs"
        quickLinks.accessibilityIdentifier = "fst.quick-links.open"
        quickLinks.accessibilityLabel = "Quick Links"
        quickLinks.accessibilityHint = "Jumps to a section of this page"
        quickLinks.isHidden = true
        refreshSymbolSizes()
        refreshAppearance()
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

    /// Updates the active Quick Links value without rebuilding shell tools.
    func setQuickLinksValue(_ value: String) { quickLinks.accessibilityValue = value }

    /// Moves the same actions beside the custom field, with an optional book split.
    ///
    /// - Parameters:
    ///   - search: The leading pane's field, which sets the row's vertical anchor.
    ///   - host: The shared page view containing both panes.
    ///   - split: Whether the field and actions occupy opposite book panes.
    ///   - column: The page's card column.
    func install(
        beside search: UKBottomSearchField,
        in host: UIView,
        split: Bool,
        column: ContentColumnInsets = .standard
    ) {
        let layoutDirection = host.effectiveUserInterfaceLayoutDirection
        let samePlacement = overlayHost === host
            && field === search.field
            && splitPresentation == split
        if samePlacement {
            contentColumn = column
            updateOverlayEdge(layoutDirection: layoutDirection)
            maintainPresentation()
            return
        }
        detachOverlay()
        field = search.field
        splitPresentation = split
        overlayHost = host
        translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(self)
        let edge: NSLayoutConstraint
        if split {
            edge = layoutDirection == .leftToRight
                ? trailingAnchor.constraint(
                    equalTo: host.safeAreaLayoutGuide.trailingAnchor,
                    constant: -column.trailing
                )
                : leadingAnchor.constraint(
                    equalTo: host.safeAreaLayoutGuide.leadingAnchor,
                    constant: column.leading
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
        overlayConstraints = [
            edge,
            centerYAnchor.constraint(equalTo: search.centerYAnchor),
            heightAnchor.constraint(equalTo: search.heightAnchor),
        ]
        overlayEdge = edge
        contentColumn = column
        NSLayoutConstraint.activate(overlayConstraints)
        invalidateIntrinsicContentSize()
        refreshAppearance()
    }

    /// Updates the measured row height used for intrinsic and labelled sizing.
    ///
    /// - Parameter height: The companion field's current laid-out height.
    func setControlHeight(_ height: CGFloat) {
        let value = max(PageToolMetrics.minimumTarget, height)
        guard abs(controlHeight - value) > 0.5 else { return }
        controlHeight = value
        labelledSortWidth = nil
        labelledFilterWidth = nil
        labelledQuickLinksWidth = nil
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// Updates names, values, active tint and whether visible text accompanies each icon.
    func update(
        showLabels: Bool, canFilter: Bool, sortValue: String, filterValue: String,
        sortActive: Bool, filterActive: Bool, hasQuickLinks: Bool = false,
        quickLinksEnabled: Bool = true, quickLinksValue: String = "", quickLinksMenu: UIMenu? = nil
    ) {
        let sortTitle = showLabels ? "Sort" : nil
        let filterTitle = showLabels ? "Filter" : nil
        let quickLinksTitle = showLabels ? "Quick Links" : nil
        let sortChanged = self.sortActive != sortActive || sort.configuration?.title != sortTitle
        let filterChanged = self.filterActive != filterActive || filter.configuration?.title != filterTitle
        let quickLinksChanged = quickLinks.configuration?.title != quickLinksTitle
            || quickLinks.isEnabled != quickLinksEnabled
        quickLinks.isEnabled = quickLinksEnabled
        let visibilityChanged = filter.isHidden == canFilter || quickLinks.isHidden == hasQuickLinks
        let menuChanged = quickLinks.menu !== quickLinksMenu
            || quickLinks.showsMenuAsPrimaryAction != (quickLinksMenu != nil)
        if self.sortActive != sortActive { labelledSortWidth = nil }
        if self.filterActive != filterActive { labelledFilterWidth = nil }
        self.sortActive = sortActive
        self.filterActive = filterActive
        if sortChanged { apply(sort, title: sortTitle, active: sortActive) }
        if filterChanged { apply(filter, title: filterTitle, active: filterActive) }
        if quickLinksChanged { apply(quickLinks, title: quickLinksTitle, active: false) }
        if sort.accessibilityValue != sortValue { sort.accessibilityValue = sortValue }
        if filter.accessibilityValue != filterValue { filter.accessibilityValue = filterValue }
        if quickLinks.accessibilityValue != quickLinksValue {
            quickLinks.accessibilityValue = quickLinksValue
        }
        quickLinks.menu = quickLinksMenu
        quickLinks.showsMenuAsPrimaryAction = quickLinksMenu != nil
        quickLinks.preferredMenuElementOrder = .fixed
        if visibilityChanged { filter.isHidden = !canFilter }
        quickLinks.isHidden = !hasQuickLinks
        guard sortChanged || filterChanged || quickLinksChanged || visibilityChanged || menuChanged else {
            return
        }
        invalidateIntrinsicContentSize()
        stack.setNeedsLayout()
        setNeedsLayout()
        field?.setNeedsLayout()
        refreshAccessibilityOrder()
    }

    /// Measures labelled actions without installing them or changing the active layout.
    func labelledWidth(canFilter: Bool, hasQuickLinks: Bool = false) -> CGFloat {
        let sortWidth = labelledSortWidth ?? measureLabel("Sort", for: sort)
        labelledSortWidth = sortWidth
        var width = sortWidth
        if canFilter {
            let filterWidth = labelledFilterWidth ?? measureLabel("Filter", for: filter)
            labelledFilterWidth = filterWidth
            width += Self.spacing + filterWidth
        }
        if hasQuickLinks {
            let quickLinksWidth = labelledQuickLinksWidth
                ?? measureLabel("Quick Links", for: quickLinks)
            labelledQuickLinksWidth = quickLinksWidth
            width += Self.spacing + quickLinksWidth
        }
        return width
    }

    private func measureLabel(_ title: String, for button: UIButton) -> CGFloat {
        var width = controlHeight
        traitCollection.performAsCurrent {
            let previous = button.configuration
            let sizingButton = UIButton(configuration: UKPageToolAppearance.configuration(
                active: button.isSelected, surface: .bottomRow, title: title,
                image: symbolImage(for: button),
                symbolConfiguration: previous?.preferredSymbolConfigurationForImage,
                traits: traitCollection
            ))
            width = max(width, sizingButton.intrinsicContentSize.width)
        }
        return width
    }

    /// Restores the attachment UIKit may have relaid out after navigation-bar placement.
    func refreshPresentation() {
        maintainPresentation()
    }

    /// The controls in the drawn and spoken order, with unavailable actions omitted.
    var orderedAccessibilityElements: [UIView] {
        var elements = [sort]
        if !filter.isHidden { elements.append(filter) }
        if !quickLinks.isHidden { elements.append(quickLinks) }
        return elements
    }

    private func refreshAppearance() {
        labelledSortWidth = nil
        labelledFilterWidth = nil
        labelledQuickLinksWidth = nil
        apply(sort, title: sort.configuration?.title, active: sortActive)
        apply(filter, title: filter.configuration?.title, active: filterActive)
        apply(quickLinks, title: quickLinks.configuration?.title, active: false)
        invalidateIntrinsicContentSize()
    }

    private func apply(_ button: UIButton, title: String?, active: Bool) {
        let previous = button.configuration
        let glyph = glyph(for: button)
        let customGlyph = title == nil
        glyph.isHidden = !customGlyph
        button.configuration = UKPageToolAppearance.configuration(
            active: active, surface: .bottomRow, title: title,
            image: customGlyph ? nil : symbolImage(for: button),
            symbolConfiguration: previous?.preferredSymbolConfigurationForImage,
            traits: traitCollection, enabled: button.isEnabled
        )
        glyph.tintColor = button.isEnabled ? BrandUIColors.textPrimary : BrandUIColors.textDisabled
        setIconOnly(title == nil, for: button)
        UKPageToolAppearance.applyState(active: active, to: button)
        // Explicit traits replace UIKit's own, so the unavailable state is set here too.
        if button.isEnabled {
            button.accessibilityTraits.subtract(.notEnabled)
        } else {
            button.accessibilityTraits.insert(.notEnabled)
        }
        refreshAccessibilityOrder()
    }

    private func setIconOnly(_ iconOnly: Bool, for button: UIButton) {
        let index = button === sort ? 0 : (button === filter ? 1 : 2)
        iconWidths[index].exact.isActive = iconOnly
    }

    private func refreshAccessibilityOrder() {
        accessibilityElements = orderedAccessibilityElements
    }

    /// Match the field magnifier while text and labelled actions keep native scaling.
    private func refreshSymbolSizes() {
        labelledSortWidth = nil
        labelledFilterWidth = nil
        labelledQuickLinksWidth = nil
        let symbolConfiguration = UKPageToolAppearance.searchGlyphConfiguration(
            for: traitCollection
        )
        for (button, symbol) in [
            (sort, PageToolSymbols.sort),
            (filter, PageToolSymbols.filter),
            (quickLinks, "list.bullet.indent"),
        ] {
            guard var configuration = button.configuration else { continue }
            let image = UIImage(systemName: symbol)
            glyph(for: button).image = image
            glyph(for: button).preferredSymbolConfiguration = symbolConfiguration
            glyph(for: button).transform = button === filter
                ? CGAffineTransform(
                    scaleX: Self.horizontalGlyphOpticalScale,
                    y: Self.horizontalGlyphOpticalScale
                )
                : .identity
            configuration.preferredSymbolConfigurationForImage = symbolConfiguration
            configuration.image = button.configuration?.title == nil ? nil : image
            button.configuration = configuration
            button.imageView?.adjustsImageSizeForAccessibilityContentSizeCategory = false
            button.imageView?.transform = button === filter
                ? CGAffineTransform(
                    scaleX: Self.horizontalGlyphOpticalScale,
                    y: Self.horizontalGlyphOpticalScale
                )
                : .identity
            button.largeContentTitle = button.accessibilityLabel
            button.largeContentImage = UIImage(
                systemName: symbol,
                withConfiguration: symbolConfiguration
            )
        }
        invalidateIntrinsicContentSize()
        stack.setNeedsLayout()
        field?.setNeedsLayout()
    }

    private func glyph(for button: UIButton) -> UIImageView {
        if button === sort { return sortGlyph }
        if button === filter { return filterGlyph }
        return quickLinksGlyph
    }

    private func symbolImage(for button: UIButton) -> UIImage? {
        glyph(for: button).image
    }

    private var measuredWidth: CGFloat {
        stack.systemLayoutSizeFitting(
            CGSize(width: UIView.layoutFittingCompressedSize.width, height: controlHeight),
            withHorizontalFittingPriority: .fittingSizeLevel,
            verticalFittingPriority: .required
        ).width
    }

    override var intrinsicContentSize: CGSize {
        // When hosted beside `UKBottomSearchField`, `heightAnchor` already matches the field;
        // reporting cached `controlHeight` vertically latches the row at its previous peak height.
        CGSize(
            width: measuredWidth,
            height: overlayHost == nil ? controlHeight : UIView.noIntrinsicMetric
        )
    }

    /// The natural size of both independently presented actions.
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: measuredWidth, height: controlHeight)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        stack.frame = bounds
        maintainPresentation()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            refreshAppearance()
            maintainPresentation()
        }
    }

    private func detachOverlay() {
        NSLayoutConstraint.deactivate(overlayConstraints)
        overlayConstraints.removeAll()
        overlayEdge = nil
        if overlayHost != nil { removeFromSuperview() }
        overlayHost = nil
        splitPresentation = false
        invalidateIntrinsicContentSize()
    }

    private func updateOverlayEdge(layoutDirection: UIUserInterfaceLayoutDirection) {
        guard splitPresentation, let overlayEdge else { return }
        overlayEdge.constant = layoutDirection == .leftToRight
            ? -contentColumn.trailing
            : contentColumn.leading
    }

    private func maintainPresentation() {
        guard let overlayHost, superview === overlayHost else { return }
        if overlayHost.subviews.last !== self { overlayHost.bringSubviewToFront(self) }
    }
}

// MARK: - Top filter row

/// The slab-iPhone Songs filter row, composed from the system search bar and the
/// canonical page-tool actions.
///
/// The native search field still owns focus, Clear, keyboard and Dynamic Type behavior.
/// Sort and Filter are arranged as trailing siblings, never as descendants or overlays
/// of the editable field.
final class UKSongsTopFilterRow: UIView {
    private static let searchLeadingInsetCorrection: CGFloat = 8
    private static let actionTrailingInset: CGFloat = 16
    /// UIKit's detached search bar carries 11 pt of pre-field search-row padding
    /// that the navigation-owned field did not expose.
    static let navigationBarPaddingCorrection: CGFloat = 11
    /// The system bar keeps this much internal top clearance after detachment.
    /// Move its painted stack and the catalogue gate together.
    static let contentVerticalCorrection: CGFloat = 10

    let actions: UKSongsFilterActions
    private let searchBar: UISearchBar
    private let stack = UIStackView()
    private var lastControlHeight: CGFloat = 0

    /// Creates a row around the configured ``UISearchBar`` used by the page's
    /// ``UISearchController``.
    ///
    /// - Parameters:
    ///   - searchBar: The native field owner.
    ///   - actions: The canonical Sort and Filter controls.
    init(searchBar: UISearchBar, actions: UKSongsFilterActions) {
        self.searchBar = searchBar
        self.actions = actions
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "fst.songs.filter-top-row"
        isAccessibilityElement = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.distribution = .fill
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: 0,
            leading: Self.searchLeadingInsetCorrection,
            bottom: 0,
            trailing: Self.actionTrailingInset
        )
        addSubview(stack)
        attachSearchBar()
        stack.addArrangedSubview(actions)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(
                equalTo: topAnchor,
                constant: -Self.contentVerticalCorrection
            ),
            stack.bottomAnchor.constraint(
                equalTo: bottomAnchor,
                constant: -Self.contentVerticalCorrection
            ),
        ])
        searchBar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        actions.setContentHuggingPriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Reattaches the native search bar after UIKit moves it back from its row into
    /// another navigation item.
    func attachSearchBar() {
        guard searchBar.superview !== stack else { return }
        stack.insertArrangedSubview(searchBar, at: 0)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        attachSearchBar()
        let height = max(
            PageToolMetrics.minimumTarget,
            searchBar.searchTextField.bounds.height
        )
        guard abs(height - lastControlHeight) > 0.5 else { return }
        lastControlHeight = height
        actions.setControlHeight(height)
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
