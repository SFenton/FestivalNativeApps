#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Section header

/// A section's in-list title (`SongsInlineSectionTitle`): a plain row that carries the jump
/// target; the floating bar draws the same name once it has passed (the mask hides this copy
/// above the bar's edge).
final class UKSongsSectionHeaderView: UICollectionReusableView {
    static let kind = "UKSongsSectionHeader"
    static let topPadding: CGFloat = 8
    static let bottomPadding: CGFloat = 2
    private let label = UILabel()
    private var fontRefresh: UKFontRefresh?
    /// Width kept clear of the A–Z rail beyond the 20 pt margin, as the SwiftUI List's
    /// trailing safe-area inset does (`scrubberExtraInset`).
    var trailingReserve: CGFloat = 0 {
        didSet { if trailingReserve != oldValue { setNeedsLayout() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = UKFont.font(.subheadline, weight: .bold)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = BrandUIColors.textPrimary
        label.numberOfLines = 0
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = [.staticText, .header]
        fontRefresh = UKFontRefresh(self) { [weak self] in
            self?.label.font = UKFont.font(.subheadline, weight: .bold)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The title text's own frame, as the floating bar's `current` label reports it, so the
    /// in-list title and its pinned copy measure and land alike (section-headers R4–R6, #710).
    override var accessibilityFrame: CGRect {
        get { UIAccessibility.convertToScreenCoordinates(label.frame, in: self) }
        set { super.accessibilityFrame = newValue }
    }

    /// Sets the title.
    func configure(group: SongsListGroup) {
        label.text = group.label
        accessibilityLabel = group.spokenLabel ?? group.label
        accessibilityIdentifier = group.accessibilityID
        setNeedsLayout()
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

// MARK: - Floating section bar

/// The current section's title, floating just below the navigation bar once the list has
/// scrolled (`SongsSectionBar`), with the incoming title pushing it out. No backing: the
/// rows fade out under its bottom edge (``UKPinnedHeaderEdgeFade``).
final class UKSongsSectionBar: UIView {
    private let current = UILabel()
    private let outgoing = UILabel()
    private let incoming = UILabel()
    /// The bar's own height.
    private(set) var barHeight: CGFloat = 0
    private var currentText = ""
    /// Each shown title's top within the bar, from the last ``update(current:currentY:outgoing:outgoingY:incoming:incomingY:)``.
    private var tops: [ObjectIdentifier: CGFloat] = [:]
    /// Width kept clear of the A–Z rail, as the in-list titles keep it.
    var trailingReserve: CGFloat = 0 {
        didSet { if trailingReserve != oldValue { setNeedsLayout() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false
        for label in [current, outgoing, incoming] {
            label.font = UKFont.font(.subheadline, weight: .bold)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = BrandUIColors.textPrimary
            label.numberOfLines = 0
            label.isHidden = true
            addSubview(label)
        }
        for label in [outgoing, incoming] { label.isAccessibilityElement = false }
        current.isAccessibilityElement = true
        current.accessibilityTraits = [.staticText, .header]
        current.accessibilityIdentifier = "fst.songs.section-bar"
        isAccessibilityElement = false
        isHidden = true
        // The titles' fonts follow a new text size at once; their frames follow at the next layout.
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (bar: UKSongsSectionBar, _) in
            bar.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Re-places the shown titles at their fonts' current line height and the bar's width, so
    /// a text-size or width change between scroll updates never leaves a title clipped (#711).
    override func layoutSubviews() {
        super.layoutSubviews()
        for label in [current, outgoing, incoming] where !label.isHidden {
            if let top = tops[ObjectIdentifier(label)] { place(label, y: top) }
        }
    }

    /// The bar's height for one title at the current text size and bar width.
    ///
    /// Titles wrap like the in-list ``UKSongsSectionHeaderView`` rather than truncate, so the
    /// bar is as tall as the in-list copy it lands on (section-headers R3/R4, #712).
    ///
    /// - Parameters:
    ///   - title: The title the bar shows.
    ///   - width: The bar's width.
    /// - Returns: The wrapped title's height plus the header's paddings.
    func height(for title: String, width: CGFloat) -> CGFloat {
        measure.font = UKFont.font(.subheadline, weight: .bold)
        measure.text = title
        return textHeight(of: measure, width: width)
            + UKSongsSectionHeaderView.topPadding + UKSongsSectionHeaderView.bottomPadding
    }

    private let measure: UILabel = {
        let label = UILabel()
        label.numberOfLines = 0
        return label
    }()

    private func textWidth(in width: CGFloat) -> CGFloat { max(0, width - 40 - trailingReserve) }

    private func textHeight(of label: UILabel, width: CGFloat) -> CGFloat {
        let fit = label.sizeThatFits(CGSize(width: textWidth(in: width), height: .greatestFiniteMagnitude))
        return ceil(max(fit.height, label.font.lineHeight))
    }

    /// Shows the titles.
    ///
    /// - Parameters:
    ///   - current: The current title and its spoken form.
    ///   - currentY: Its top within the bar (0 at rest, negative while pushed).
    ///   - outgoing: The previous title, drawn only while it leaves.
    ///   - incoming: The next title and its top while it enters.
    func update(
        current: (label: String, spoken: String)?, currentY: CGFloat, outgoing: String?, outgoingY: CGFloat,
        incoming: String?, incomingY: CGFloat
    ) {
        guard let current else { isHidden = true; return }
        barHeight = height(for: current.label, width: bounds.width)
        isHidden = false
        self.current.text = current.label
        self.current.accessibilityLabel = current.spoken
        place(self.current, y: currentY)
        if let outgoing {
            self.outgoing.text = outgoing
            place(self.outgoing, y: outgoingY)
        } else {
            self.outgoing.isHidden = true
        }
        if let incoming {
            self.incoming.text = incoming
            place(self.incoming, y: incomingY)
        } else {
            self.incoming.isHidden = true
        }
    }

    private func place(_ label: UILabel, y: CGFloat) {
        label.isHidden = false
        tops[ObjectIdentifier(label)] = y
        label.frame = CGRect(
            x: 20, y: y + UKSongsSectionHeaderView.topPadding, width: textWidth(in: bounds.width),
            height: textHeight(of: label, width: bounds.width)
        )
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

    /// The rail's semibold letter font at `size` points, built through `UIFontMetrics` so
    /// its labels follow Dynamic Type: the accessibility audit reports a fixed-size label
    /// as partially unsupported (#710). ``configure(sections:availableHeight:)`` re-sizes
    /// it to the rail's own scale whenever the text size changes.
    ///
    /// - Parameters:
    ///   - size: The point size at the current text size.
    ///   - traits: The rail's trait collection.
    /// - Returns: A metrics-scaled font of `size` points.
    static func letterFont(size: CGFloat, traits: UITraitCollection) -> UIFont {
        let metrics = UIFontMetrics(forTextStyle: .caption2)
        let unit = metrics.scaledValue(for: size, compatibleWith: traits)
        let base = unit > 0 ? size * size / unit : size
        return metrics.scaledFont(for: UIFont.systemFont(ofSize: base, weight: .semibold), compatibleWith: traits)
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
