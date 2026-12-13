#if os(iOS)
import UIKit

// MARK: - Modal form card

/// An opaque, grouped-form card used by native first-run demonstrations.
@MainActor
final class UKFirstRunModalCard: UIView {
    /// The inset body where demo rows are arranged.
    let contentView = UIView()

    private let card = UIView()
    private var accessibilityObserver: UKAccessibilityObserver?

    /// Creates an unheaded form card.
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = false

        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UKGroupSectionView.formFill
        card.layer.cornerCurve = .continuous
        card.layer.cornerRadius = UKGroupSectionView.formCornerRadius
        card.clipsToBounds = true
        addSubview(card)
        contentView.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(contentView)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentView.leadingAnchor.constraint(
                equalTo: card.leadingAnchor, constant: UKGroupSectionView.formInset
            ),
            contentView.trailingAnchor.constraint(
                equalTo: card.trailingAnchor, constant: -UKGroupSectionView.formInset
            ),
            contentView.topAnchor.constraint(equalTo: card.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        registerForTraitChanges([
            UITraitAccessibilityContrast.self,
            UITraitDisplayScale.self,
        ]) { (card: UKFirstRunModalCard, _) in
            card.updateBorder()
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in
            self?.updateBorder()
        }
        updateBorder()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Places the external labels around the remaining card height.
    override func layoutSubviews() {
        super.layoutSubviews()
        card.layoutIfNeeded()
    }

    private func updateBorder() {
        let increasedContrast = UIAccessibility.isDarkerSystemColorsEnabled
            || UKAccessibility.systemIncreasedContrast(traitCollection)
            || UKAccessibility.moreContrast
        if increasedContrast {
            card.layer.borderWidth = 1
            card.layer.borderColor = UIColor.label.withAlphaComponent(0.35).cgColor
        } else {
            let scale = window?.screen.scale ?? UIScreen.main.scale
            card.layer.borderWidth = 1 / max(1, scale)
            card.layer.borderColor = UIColor.separator.cgColor
        }
    }
}

// MARK: - Modal form section

/// A first-run form group with production-modal heading and footer chrome.
@MainActor
final class UKFirstRunFormSectionView: UIView {
    /// Horizontal inset shared by native modal headings and footers.
    static let horizontalInset: CGFloat = 16
    /// Standard production spacing around a modal section heading.
    static let standardHeaderInsets = UIEdgeInsets(
        top: 10, left: horizontalInset, bottom: 10, right: horizontalInset
    )
    /// Compact heading spacing used by short first-run stages.
    static let compactHeaderInsets = UIEdgeInsets(
        top: 4, left: horizontalInset, bottom: 6, right: horizontalInset
    )
    /// Standard production spacing around a modal section footer.
    static let standardFooterInsets = UIEdgeInsets(
        top: 8, left: horizontalInset, bottom: 12, right: horizontalInset
    )

    /// Accessible section heading rendered above the card.
    let headerLabel = UKLabel(style: .subheadline, weight: .semibold)
    /// Glass card whose content hosts the form controls.
    let card = UKFirstRunModalCard()
    /// Helper copy rendered below the card.
    let footerLabel = UKLabel(style: .footnote, usesSwiftUILeading: true)

    private var footerVisible = true
    private var compactSpacing = false

    /// Creates one native modal-style form section.
    ///
    /// - Parameters:
    ///   - title: Optional external section heading.
    ///   - footer: Optional explanatory copy below the card.
    ///   - headerIdentifier: Stable accessibility identifier for the heading.
    ///   - cardIdentifier: Stable accessibility identifier for the card.
    ///   - footerIdentifier: Stable accessibility identifier for the footer.
    init(
        title: String?,
        footer: String? = nil,
        headerIdentifier: String? = nil,
        cardIdentifier: String? = nil,
        footerIdentifier: String? = nil
    ) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = false

        headerLabel.translatesAutoresizingMaskIntoConstraints = true
        headerLabel.numberOfLines = 0
        headerLabel.isAccessibilityElement = true
        headerLabel.accessibilityTraits = [.header, .staticText]
        headerLabel.accessibilityIdentifier = headerIdentifier

        footerLabel.translatesAutoresizingMaskIntoConstraints = true
        footerLabel.numberOfLines = 0
        footerLabel.isAccessibilityElement = true
        footerLabel.accessibilityTraits = .staticText
        footerLabel.accessibilityIdentifier = footerIdentifier
        footerLabel.text = footer

        card.translatesAutoresizingMaskIntoConstraints = true
        card.accessibilityIdentifier = cardIdentifier
        addSubview(headerLabel)
        addSubview(card)
        addSubview(footerLabel)
        setTitle(title)
        updateVisibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates the external section heading.
    ///
    /// - Parameter title: New visible and spoken heading, or `nil` to hide it.
    func setTitle(_ title: String?) {
        headerLabel.text = title
        headerLabel.accessibilityLabel = title
        updateVisibility()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// Shows or hides the below-card footer while preserving its copy.
    ///
    /// - Parameter visible: Whether the footer participates in layout.
    func setFooterVisible(_ visible: Bool) {
        footerVisible = visible
        updateVisibility()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// Selects standard or short-stage heading spacing.
    ///
    /// - Parameter compact: Whether to use the 4/6 pt compact insets.
    func setCompactSpacing(_ compact: Bool) {
        compactSpacing = compact
        setNeedsLayout()
    }

    /// Returns the measured section height for a card content height.
    ///
    /// - Parameters:
    ///   - width: Offered section width.
    ///   - contentHeight: Height of the rows hosted by the card.
    ///   - showHeader: Whether the heading participates in the calculation.
    ///   - showFooter: Whether the footer participates in the calculation.
    ///   - compact: Whether compact heading spacing is used.
    /// - Returns: The smallest complete section height at the offered width.
    func fittingHeight(
        width: CGFloat,
        contentHeight: CGFloat,
        showHeader: Bool,
        showFooter: Bool,
        compact: Bool
    ) -> CGFloat {
        let safeWidth = max(0, width)
        let safeContentHeight = max(0, contentHeight)
        let header = showHeader ? measuredHeaderHeight(width: safeWidth, compact: compact) : 0
        let footer = showFooter ? measuredFooterHeight(width: safeWidth) : 0
        return ceil(header + safeContentHeight + footer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = max(0, bounds.width)
        let showHeader = headerLabel.text?.isEmpty == false
        let showFooter = footerVisible && footerLabel.text?.isEmpty == false
        let headerHeight = showHeader
            ? measuredHeaderHeight(width: width, compact: compactSpacing)
            : 0
        let footerHeight = showFooter ? measuredFooterHeight(width: width) : 0
        let cardHeight = max(0, bounds.height - headerHeight - footerHeight)
        if showHeader {
            let insets = compactSpacing ? Self.compactHeaderInsets : Self.standardHeaderInsets
            headerLabel.frame = CGRect(
                x: insets.left,
                y: insets.top,
                width: max(0, width - insets.left - insets.right),
                height: max(0, headerHeight - insets.top - insets.bottom)
            )
        } else {
            headerLabel.frame = .zero
        }
        card.frame = CGRect(x: 0, y: headerHeight, width: width, height: cardHeight)
        card.setNeedsLayout()
        card.layoutIfNeeded()
        if showFooter {
            footerLabel.frame = CGRect(
                x: Self.standardFooterInsets.left,
                y: headerHeight + cardHeight + Self.standardFooterInsets.top,
                width: max(
                    0,
                    width - Self.standardFooterInsets.left - Self.standardFooterInsets.right
                ),
                height: max(
                    0, footerHeight
                        - Self.standardFooterInsets.top
                        - Self.standardFooterInsets.bottom
                )
            )
        } else {
            footerLabel.frame = .zero
        }
    }

    /// Synchronizes hidden and accessibility state for optional labels.
    private func updateVisibility() {
        headerLabel.isHidden = headerLabel.text?.isEmpty != false
        footerLabel.isHidden = !footerVisible || footerLabel.text?.isEmpty != false
        headerLabel.accessibilityElementsHidden = headerLabel.isHidden
        footerLabel.accessibilityElementsHidden = footerLabel.isHidden
    }

    /// Measures the heading, including the selected vertical insets.
    ///
    /// - Parameters:
    ///   - width: Offered section width.
    ///   - compact: Whether compact vertical insets are active.
    /// - Returns: The complete external heading height.
    private func measuredHeaderHeight(width: CGFloat, compact: Bool) -> CGFloat {
        guard headerLabel.text?.isEmpty == false else { return 0 }
        let insets = compact ? Self.compactHeaderInsets : Self.standardHeaderInsets
        let labelHeight = headerLabel.sizeThatFits(CGSize(
            width: max(0, width - insets.left - insets.right),
            height: .greatestFiniteMagnitude
        )).height
        return ceil(labelHeight + insets.top + insets.bottom)
    }

    /// Measures the helper footer, including its standard vertical insets.
    ///
    /// - Parameter width: Offered section width.
    /// - Returns: The complete external footer height.
    private func measuredFooterHeight(width: CGFloat) -> CGFloat {
        guard footerLabel.text?.isEmpty == false else { return 0 }
        let insets = Self.standardFooterInsets
        let labelHeight = footerLabel.sizeThatFits(CGSize(
            width: max(0, width - insets.left - insets.right),
            height: .greatestFiniteMagnitude
        )).height
        return ceil(labelHeight + insets.top + insets.bottom)
    }
}
#endif
