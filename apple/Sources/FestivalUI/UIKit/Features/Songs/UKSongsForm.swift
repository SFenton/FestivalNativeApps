#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Form content layout

/// Lays out a grouped form inside a scroll view that already respects the sheet's safe area.
@MainActor
struct UKFormContentLayout {
    private static let horizontalMargin: CGFloat = 16
    private let leading: NSLayoutConstraint
    private let trailing: NSLayoutConstraint

    /// Installs a form column with native gutters, optionally capping its readable width.
    ///
    /// - Parameters:
    ///   - column: The grouped form content.
    ///   - scroll: The scroll view containing the form.
    ///   - bottom: Spacing below the last row, inside the bottom safe area.
    ///   - maximumWidth: The optional cap for a readable form on a wide display.
    init(_ column: UIView, in scroll: UIScrollView, bottom: CGFloat, maximumWidth: CGFloat? = nil) {
        scroll.addSubview(column)
        column.translatesAutoresizingMaskIntoConstraints = false
        let content = scroll.contentLayoutGuide
        let usable = UILayoutGuide()
        scroll.addLayoutGuide(usable)
        leading = usable.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.horizontalMargin)
        trailing = usable.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Self.horizontalMargin)
        let fill = column.widthAnchor.constraint(equalTo: usable.widthAnchor)
        if let maximumWidth {
            fill.priority = UILayoutPriority(999)
            column.widthAnchor.constraint(lessThanOrEqualToConstant: maximumWidth).isActive = true
        }
        NSLayoutConstraint.activate([
            leading, trailing, fill,
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            column.centerXAnchor.constraint(equalTo: usable.centerXAnchor),
            column.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            column.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -bottom),
            usable.topAnchor.constraint(equalTo: column.topAnchor),
            usable.bottomAnchor.constraint(equalTo: column.bottomAnchor),
        ])
    }

    /// Avoids adding a second margin on the folded rail side when the safe area supplies one.
    ///
    /// - Parameters:
    ///   - view: The sheet root, before the scroll view has been inset to its safe area.
    ///   - layout: The current window layout, including the rail's directional edge.
    func updateGutters(in view: UIView, layout: DeviceLayout) {
        let margins = Self.gutters(in: view, layout: layout)
        if leading.constant != margins.leading { leading.constant = margins.leading }
        if trailing.constant != -margins.trailing { trailing.constant = -margins.trailing }
    }

    /// Resolves the form's native horizontal insets around the folded-Duo rail.
    ///
    /// - Parameters:
    ///   - view: Sheet root whose safe area supplies the rail gutter.
    ///   - layout: Current window layout and directional rail edge.
    /// - Returns: Leading and trailing insets for a form or modal list.
    static func gutters(in view: UIView, layout: DeviceLayout) -> NSDirectionalEdgeInsets {
        var leadingMargin = horizontalMargin
        var trailingMargin = horizontalMargin
        if layout.pose == .folded, case let .verticalBar(edge) = layout.sectionChrome {
            let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let railOnLeft = edge == .leading ? !rtl : rtl
            let insets = view.safeAreaInsets
            if (railOnLeft ? insets.left : insets.right) >= horizontalMargin {
                if edge == .leading { leadingMargin = 0 } else { trailingMargin = 0 }
            }
        }
        return NSDirectionalEdgeInsets(
            top: 0, leading: leadingMargin, bottom: 0, trailing: trailingMargin
        )
    }
}

// MARK: - Form page

/// The keyboard editing form used by ``UKFindRivalViewController``. New list-style filter and
/// sort sheets use ``UKModalListViewController`` instead. Direct rows fade under the sheet bar
/// through ``UKPinnedFadeStack``.
class UKFormViewController: UIViewController, UKModalScrollProviding {
    /// Vertical separation between adjacent form sections, including accordion sections.
    static let sectionSpacing: CGFloat = 35
    static let titledSectionSpacing: CGFloat = 28
    private static let beforeFooterSpacing: CGFloat = 7
    private static let afterFooterSpacing: CGFloat = 23
    private var contentLayout: UKFormContentLayout?
    private var rowFade: UKPinnedFadeStack?
    private var fadeObserver: UKAccessibilityObserver?

    /// A collection view with no items, so the scrolling form is addressable as the list the
    /// SwiftUI `Form` is (XCUITest finds `Form` content in a table or collection view).
    let scroll: UIScrollView = {
        let collection = UKPinnedFadeCollectionView(
            frame: .zero, collectionViewLayout: UICollectionViewFlowLayout()
        )
        collection.backgroundColor = .clear
        return collection
    }()
    let stack = UIStackView()
    var refreshers: [() -> Void] = []

    var ukModalScrollView: UIScrollView? { scroll }

    /// Keeps an editing form's visible scroll region above the docked keyboard.
    var scrollsAboveKeyboard: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .clear
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.ukScrollsOnlyWhenOverflowing()
        scroll.keyboardDismissMode = .onDrag
        stack.axis = .vertical
        stack.spacing = Self.sectionSpacing
        view.addSubview(scroll)
        let safeArea = view.safeAreaLayoutGuide
        let scrollBottom = scrollsAboveKeyboard ? view.keyboardLayoutGuide.topAnchor : view.bottomAnchor
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: scrollBottom),
        ])
        contentLayout = UKFormContentLayout(stack, in: scroll, bottom: 20)
        rowFade = UKPinnedFadeStack(container: stack, in: scroll)
        (scroll as? UKPinnedFadeCollectionView)?.didLayOutRows = { [weak self] in
            self?.rowFade?.update()
        }
        fadeObserver = UKAccessibilityObserver { [weak self] in self?.rowFade?.update() }
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.formBuild)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        build()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        contentLayout?.updateGutters(in: view, layout: ukWindowLayout)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        rowFade?.update()
    }

    /// Re-applies the form's per-row fade after replacing dynamic content.
    func updateRowFade() { rowFade?.update() }

    #if DEBUG
    /// Core Animation writes issued by the form's direct-row fades.
    var debugRowFadeLayerWriteCount: Int { rowFade?.debugLayerWriteCount ?? 0 }
    #endif

    /// Builds the form's sections; override.
    func build() {}

    /// Re-reads every row's state after a draft change.
    func refresh() { refreshers.forEach { $0() } }

    /// Registers a row's refresh closure.
    func onRefresh(_ refresh: @escaping () -> Void) { refreshers.append(refresh) }

    // MARK: Sections

    /// Adds a grouped form section with an optional native footer beneath it.
    @discardableResult
    func addSection(
        _ title: String? = nil, subtitle: String? = nil, titleIdentifier: String? = nil,
        rows: [UIView], header: UIView? = nil, footer: String? = nil, fill: UIColor? = nil
    ) -> UKGroupSectionView {
        let section = UKGroupSectionView(
            header: header ?? title.map { UKSectionHeaderView($0, subtitle: subtitle) },
            surface: .form, formFill: fill
        )
        section.setRows(rows)
        if let titleIdentifier { section.accessibilityIdentifier = titleIdentifier }
        let titled = title != nil || header != nil
        if let footer {
            let holder = UIStackView(arrangedSubviews: [section, UKGroupSectionView.formFooter(footer)])
            holder.axis = .vertical
            holder.spacing = Self.beforeFooterSpacing
            appendSection(holder, titled: titled)
            stack.setCustomSpacing(Self.afterFooterSpacing, after: holder)
        } else {
            appendSection(section, titled: titled)
        }
        return section
    }

    /// Appends a prebuilt grouped form section using the same gaps as ``addSection``.
    func appendSection(_ section: UIView, titled: Bool = false) {
        if titled, let preceding = stack.arrangedSubviews.last {
            stack.setCustomSpacing(Self.titledSectionSpacing, after: preceding)
        }
        stack.addArrangedSubview(section)
    }

    // MARK: Rows

    /// A switch row: the title (and optional hint) with a trailing switch.
    func toggleRow(
        _ title: String, hint: String? = nil, identifier: String, accessibilityHint: String? = nil, visual: UIView? = nil,
        accessibilityLabel: String? = nil,
        isOn: @escaping () -> Bool, enabled: @escaping () -> Bool = { true }, set: @escaping (Bool) -> Void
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

    /// A choice row of an inline picker: the label with a trailing checkmark when selected.
    func radioRow(
        _ title: String, subtitle: String? = nil, identifier: String, selected: @escaping () -> Bool,
        enabled: Bool = true, density: UKRadioRow.Density = .form, select: @escaping () -> Void
    ) -> UIView {
        let row = UKRadioRow(title: title, subtitle: subtitle, identifier: identifier, density: density)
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

    /// A text button row (Reset in red).
    func buttonRow(_ title: String, color: UIColor, identifier: String, action: @escaping () -> Void) -> UIView {
        nonisolated(unsafe) let action = action
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.baseForegroundColor = color
        // The group owns the rounded surface; the button's rounding clips its wrapped title.
        configuration.cornerStyle = .fixed
        configuration.background.cornerRadius = 0
        let padding = UKGroupSectionView.formTextPadding
        configuration.contentInsets = NSDirectionalEdgeInsets(top: padding, leading: 0, bottom: padding, trailing: 0)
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
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: UKGroupSectionView.minimumRowHeight).isActive = true
        return button
    }

    /// The destructive sheet action colour (#FF8C88).
    static var destructive: UIColor { UKModalStyle.destructive }
}

// MARK: - Toggle row

/// A switch row.
final class UKToggleRow: UIView, UIGestureRecognizerDelegate {
    /// Metrics variant for production forms or an in-content First Run lesson.
    enum Metrics: Equatable {
        case form
        case lesson
    }

    let toggle = UKRowSwitch()
    private let honoursDebugStill: Bool

    init(
        title: String, hint: String?, identifier: String, accessibilityHint: String?,
        visual: UIView?, accessibilityLabel: String?, metrics: Metrics = .form
    ) {
        honoursDebugStill = metrics == .lesson
        super.init(frame: .zero)
        let label: UIView
        if let visual {
            label = visual
        } else {
            switch metrics {
            case .form:
                label = UKLabel(title)
            case .lesson:
                label = UKLabel(title, style: .subheadline, weight: .semibold)
            }
        }
        label.accessibilityIdentifier = "\(identifier).label"
        let texts = UIStackView(arrangedSubviews: [label])
        texts.alignment = visual == nil ? .fill : .leading
        texts.axis = .vertical
        texts.spacing = 2
        if let hint {
            let hintLabel: UKLabel = switch metrics {
            case .form: UKLabel(hint, style: .footnote)
            case .lesson: UKLabel(hint, style: .caption1)
            }
            hintLabel.accessibilityIdentifier = "\(identifier).hint"
            texts.addArrangedSubview(hintLabel)
        }
        texts.isUserInteractionEnabled = false
        texts.accessibilityElementsHidden = accessibilityLabel != nil
        toggle.onTintColor = metrics == .lesson
            ? UKAccessibility.formControlTint(traitCollection) : BrandUIColors.accentBlue
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        // At large Dynamic Type the title wraps; the switch never compresses past the card.
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        toggle.accessibilityLabel = accessibilityLabel ?? title
        toggle.accessibilityHint = accessibilityHint
        toggle.accessibilityIdentifier = identifier
        toggle.row = self
        toggle.framePadding = metrics == .lesson
            ? .zero : UIEdgeInsets(top: -6, left: -16, bottom: -6, right: -16)
        let row = UIStackView(arrangedSubviews: [texts, toggle])
        let verticalInset: CGFloat = metrics == .lesson ? 8 : 0
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        // The native switch's frame overhangs its alignment rect; lesson rows have no card padding to absorb it.
        let trailing: CGFloat = metrics == .lesson ? max(0, toggle.alignmentRectInsets.right) : 0
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -trailing),
            row.topAnchor.constraint(equalTo: topAnchor, constant: verticalInset),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -verticalInset),
        ])
        isAccessibilityElement = false
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func tapped() {
        toggle.flip(
            animated: !UKAccessibility.reduceMotion
                && !(honoursDebugStill && DebugAnimationOverride.stillBackground)
        )
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch
    ) -> Bool {
        !(touch.view?.isDescendant(of: toggle) ?? false)
    }
}

// MARK: - Radio row

/// One choice of an inline picker.
final class UKRadioRow: UIControl {
    /// Vertical rhythm for production form rows or compact guide rows.
    enum Density: Equatable {
        case form
        case compact
    }

    private let check = UIImageView(image: UIImage(systemName: "checkmark"))
    private let reservesCheckWidth: Bool
    private let commitSlop: CGFloat
    private var touchOrigin: CGPoint?

    init(
        title: String, subtitle: String?, identifier: String,
        density: Density = .form, horizontalInset: CGFloat = 0,
        reservesCheckWidth: Bool = false,
        commitSlop: CGFloat = CGFloat(FirstRunDemoPress.commitSlop)
    ) {
        self.reservesCheckWidth = reservesCheckWidth
        self.commitSlop = commitSlop
        super.init(frame: .zero)
        let label = UKLabel(title)
        let texts = UIStackView(arrangedSubviews: [label])
        texts.axis = .vertical
        texts.spacing = 2
        if let subtitle { texts.addArrangedSubview(UKLabel(subtitle, style: .footnote)) }
        texts.isUserInteractionEnabled = false
        texts.accessibilityElementsHidden = true
        check.accessibilityElementsHidden = true
        check.tintColor = BrandUIColors.accentBlue
        check.setContentHuggingPriority(.required, for: .horizontal)
        check.setContentCompressionResistancePriority(.required, for: .horizontal)
        check.isHidden = !reservesCheckWidth
        check.alpha = 0
        check.isUserInteractionEnabled = false
        let row = UIStackView(arrangedSubviews: [texts, check])
        row.spacing = 12
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let padding: CGFloat = density == .compact ? 0 : UKGroupSectionView.formTextPadding
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalInset),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalInset),
            row.topAnchor.constraint(equalTo: topAnchor, constant: padding),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padding),
        ])
        if density == .compact {
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        }
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .button
        accessibilityIdentifier = identifier
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isSelected: Bool { didSet { updateAppearance() } }
    override var isEnabled: Bool { didSet { updateAppearance() } }
    override var isHighlighted: Bool { didSet { updateAppearance() } }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        touchOrigin = touch.location(in: self)
        return super.beginTracking(touch, with: event)
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard let touchOrigin else {
            return super.continueTracking(touch, with: event)
        }
        let point = touch.location(in: self)
        guard FirstRunDemoPress.commits(
            horizontal: Double(point.x - touchOrigin.x),
            vertical: Double(point.y - touchOrigin.y),
            slop: Double(commitSlop)
        ) else {
            isHighlighted = false
            cancelTracking(with: event)
            return false
        }
        return super.continueTracking(touch, with: event)
    }

    private func updateAppearance() {
        check.isHidden = !isSelected && !reservesCheckWidth
        check.alpha = isSelected ? 1 : 0
        var traits: UIAccessibilityTraits = .button
        if isSelected { traits.insert(.selected) }
        if !isEnabled { traits.insert(.notEnabled) }
        accessibilityTraits = traits
        alpha = isHighlighted ? 0.6 : 1
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        touchOrigin = nil
        super.endTracking(touch, with: event)
    }

    override func cancelTracking(with event: UIEvent?) {
        touchOrigin = nil
        super.cancelTracking(with: event)
    }
}

// MARK: - Sort direction

/// Grows a rect to at least the 44 pt minimum target, centred on the original.
@MainActor
private func ukMinimumTarget(_ rect: CGRect) -> CGRect {
    let minimum = UKSortDirectionControl.minimumTarget
    return rect.insetBy(
        dx: -max(0, (minimum - rect.width) / 2),
        dy: -max(0, (minimum - rect.height) / 2)
    )
}

/// A direction segment whose 36 pt capsule keeps a 44 pt hit and accessibility frame.
private final class UKSortDirectionButton: UIButton {
    private let commitSlop: CGFloat
    private var touchOrigin: CGPoint?

    init(
        configuration: UIButton.Configuration,
        primaryAction: UIAction?,
        commitSlop: CGFloat = CGFloat(FirstRunDemoPress.commitSlop)
    ) {
        self.commitSlop = commitSlop
        super.init(frame: .zero)
        self.configuration = configuration
        if let primaryAction {
            addAction(primaryAction, for: .primaryActionTriggered)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        ukMinimumTarget(bounds).contains(point)
    }

    override var accessibilityFrame: CGRect {
        get { ukMinimumTarget(super.accessibilityFrame) }
        set { super.accessibilityFrame = newValue }
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        touchOrigin = touch.location(in: self)
        return super.beginTracking(touch, with: event)
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard let touchOrigin else {
            return super.continueTracking(touch, with: event)
        }
        let point = touch.location(in: self)
        guard FirstRunDemoPress.commits(
            horizontal: Double(point.x - touchOrigin.x),
            vertical: Double(point.y - touchOrigin.y),
            slop: Double(commitSlop)
        ) else {
            isHighlighted = false
            cancelTracking(with: event)
            return false
        }
        return super.continueTracking(touch, with: event)
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        touchOrigin = nil
        super.endTracking(touch, with: event)
    }

    override func cancelTracking(with event: UIEvent?) {
        touchOrigin = nil
        super.cancelTracking(with: event)
    }
}

/// The direction pill; accepts touches in its segments' 44 pt targets beyond its edge.
private final class UKSortDirectionPill: UIStackView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        arrangedSubviews.contains { ukMinimumTarget($0.frame).contains(point) }
            || super.point(inside: point, with: event)
    }
}

/// The Ascending / Descending control (``SortDirectionControl``).
final class UKSortDirectionControl: UIView {
    /// Minimum hit and accessibility height for each direction segment.
    static let minimumTarget: CGFloat = 44
    private let title = UKLabel()
    private let detail = UKLabel(style: .footnote)
    private let copy = UIStackView()
    private let pill = UKSortDirectionPill()
    private let row = UIStackView()
    private let thumb = UIView()
    private let stacksWhenNarrow: Bool
    private var detailHeight: NSLayoutConstraint?
    private let selectionFeedback = UISelectionFeedbackGenerator()
    private var choices: [(ascending: Bool, button: UIButton, arrow: UIImageView)] = []
    private let ascendingDetail: String
    private let descendingDetail: String
    private let heading: String?
    private var userInitiatedChange = false
    var ascending: Bool {
        didSet {
            guard ascending != oldValue else { return }
            apply(animated: window != nil, userInitiated: userInitiatedChange)
            userInitiatedChange = false
        }
    }
    var onChange: ((Bool) -> Void)?

    /// The demo's explicit VoiceOver order for the direction copy and controls.
    var firstRunAccessibilityElements: [Any] {
        [copy] + choices.map(\.button)
    }

    init(
        ascending: Bool, identifier: String, heading: String? = nil,
        ascendingDetail: String = "A–Z, low to high",
        descendingDetail: String = "Z–A, high to low",
        stacksWhenNarrow: Bool = false,
        commitSlop: CGFloat = CGFloat(FirstRunDemoPress.commitSlop)
    ) {
        self.ascending = ascending
        self.heading = heading
        self.ascendingDetail = ascendingDetail
        self.descendingDetail = descendingDetail
        self.stacksWhenNarrow = stacksWhenNarrow
        super.init(frame: .zero)
        title.isAccessibilityElement = false
        detail.isAccessibilityElement = false
        title.accessibilityElementsHidden = true
        detail.accessibilityElementsHidden = true
        copy.addArrangedSubview(title)
        copy.addArrangedSubview(detail)
        copy.axis = .vertical
        copy.spacing = 2
        if heading != nil {
            copy.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        copy.isAccessibilityElement = true
        copy.accessibilityTraits = heading == nil ? .staticText : [.staticText, .header]
        copy.accessibilityIdentifier = "\(identifier).copy"
        detail.numberOfLines = 0
        let detailHeight = detail.heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
        detailHeight.isActive = true
        self.detailHeight = detailHeight
        pill.spacing = 4
        pill.isLayoutMarginsRelativeArrangement = true
        pill.layoutMargins = UIEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)
        pill.backgroundColor = BrandUIColors.surfaceMuted
        pill.layer.cornerCurve = .continuous
        pill.layer.cornerRadius = 22
        thumb.backgroundColor = BrandUIColors.accentPurple
        thumb.layer.cornerCurve = .continuous
        thumb.isUserInteractionEnabled = false
        pill.addSubview(thumb)
        let buttonWidth: CGFloat = 44
        let pillWidth = 2 * buttonWidth + pill.spacing + pill.layoutMargins.left + pill.layoutMargins.right
        pill.widthAnchor.constraint(equalToConstant: pillWidth).isActive = true
        for up in [true, false] {
            var configuration = UIButton.Configuration.plain()
            configuration.cornerStyle = .capsule
            let button = UKSortDirectionButton(
                configuration: configuration,
                primaryAction: UIAction { [weak self] _ in
                guard let self, self.ascending != up else { return }
                self.userInitiatedChange = true
                self.ascending = up
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.onChange?(up)
                }
            }, commitSlop: commitSlop)
            button.addAction(UIAction { [weak self] _ in
                self?.selectionFeedback.prepare()
            }, for: .touchDown)
            button.accessibilityLabel = up ? "Ascending" : "Descending"
            button.accessibilityIdentifier = "\(identifier).\(up ? "ascending" : "descending")"
            button.widthAnchor.constraint(equalToConstant: buttonWidth).isActive = true
            button.heightAnchor.constraint(equalToConstant: 36).isActive = true
            let arrow = UIImageView(image: UIImage(systemName: up ? "arrow.up" : "arrow.down"))
            arrow.isAccessibilityElement = false
            arrow.isUserInteractionEnabled = false
            arrow.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(arrow)
            NSLayoutConstraint.activate([
                arrow.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                arrow.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            ])
            choices.append((up, button, arrow))
            pill.addArrangedSubview(button)
        }
        row.addArrangedSubview(copy)
        row.addArrangedSubview(pill)
        // Match the reference's 8 pt spacer and the 12 pt spacing on either side.
        row.spacing = 12 + 8 + 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11),
        ])
        accessibilityIdentifier = identifier
        accessibilityLabel = heading == nil ? "Sort Direction" : nil
        accessibilityContainerType = .semanticGroup
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (control: UKSortDirectionControl, _) in
            control.updateArrowFonts()
            control.updateStacking()
        }
        updateArrowFonts()
        apply(animated: false, userInitiated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateStacking()
        pill.layoutIfNeeded()
        guard let ascending = choices.first(where: { $0.ascending })?.button,
              let descending = choices.first(where: { !$0.ascending })?.button else { return }
        let base = pill.convert(ascending.bounds, from: ascending)
        let selected = pill.convert((self.ascending ? ascending : descending).bounds,
                                    from: self.ascending ? ascending : descending)
        placeThumb(at: base)
        thumb.transform = CGAffineTransform(translationX: selected.minX - base.minX, y: 0)
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        updateStacking()
    }

    private func updateStacking() {
        guard stacksWhenNarrow else { return }
        let previousAxis = row.axis
        let pillWidth: CGFloat = 98
        let horizontalCopyWidth = max(0, bounds.width - 32 - pillWidth)
        let captions: [String] = [ascendingDetail, descendingDetail]
        let captionNeedsStack = heading != nil
            && horizontalCopyWidth > 0
            && detail.font.map { font in
                let height = maxCaptionHeight(
                    captions, width: horizontalCopyWidth, font: font
                )
                return height > font.lineHeight * 2
            } == true
        let stacks = UKFont.isAccessibilitySize(traitCollection)
            || horizontalCopyWidth < 120
            || captionNeedsStack
        row.axis = stacks ? .vertical : .horizontal
        row.alignment = stacks ? .fill : .center
        row.spacing = stacks ? 8 : 32
        if heading != nil {
            let copyWidth = stacks ? bounds.width : horizontalCopyWidth
            if copyWidth > 0, let font = detail.font {
                let attributes: [NSAttributedString.Key: Any] = [.font: font]
                let size = CGSize(width: copyWidth, height: .greatestFiniteMagnitude)
                let ascending = (ascendingDetail as NSString).boundingRect(
                    with: size, options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attributes, context: nil
                )
                let descending = (descendingDetail as NSString).boundingRect(
                    with: size, options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attributes, context: nil
                )
                detailHeight?.constant = ceil(max(ascending.height, descending.height))
            }
        }
        if row.axis != previousAxis {
            invalidateIntrinsicContentSize()
            superview?.setNeedsLayout()
            row.setNeedsLayout()
            row.layoutIfNeeded()
        }
    }

    private func maxCaptionHeight(
        _ captions: [String], width: CGFloat, font: UIFont
    ) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let size = CGSize(width: width, height: .greatestFiniteMagnitude)
        return captions.map {
            ($0 as NSString).boundingRect(
                with: size, options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attributes, context: nil
            ).height
        }.max() ?? 0
    }

    /// Sizes the untransformed thumb over the ascending segment. Uses `bounds`/`center`
    /// because `frame` is undefined under the selection's translation transform: assigning it
    /// on a later layout pass left the thumb under Ascending while Descending was selected.
    private func placeThumb(at base: CGRect) {
        thumb.bounds = CGRect(origin: .zero, size: base.size)
        thumb.center = CGPoint(x: base.midX, y: base.midY)
        thumb.layer.cornerRadius = base.height / 2
    }

    private func updateArrowFonts() {
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        let symbol = UIImage.SymbolConfiguration(pointSize: font.pointSize, weight: .semibold)
        choices.forEach { $0.arrow.preferredSymbolConfiguration = symbol }
    }

    private func apply(animated: Bool, userInitiated: Bool) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.usesDefaultHyphenation = true
        let directionTitle = heading ?? (ascending ? "Ascending" : "Descending")
        let directionDetail = ascending ? ascendingDetail : descendingDetail
        let updateTitle = {
            self.title.attributedText = NSAttributedString(
                string: self.heading ?? directionTitle, attributes: [.paragraphStyle: paragraph]
            )
        }
        let updateDetail = {
            self.detail.text = directionDetail
        }
        if animated {
            UIView.transition(with: title, duration: 0.15, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                updateTitle()
            }
            UIView.transition(with: detail, duration: 0.15, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                updateDetail()
            }
        } else {
            updateTitle()
            updateDetail()
        }
        if let heading {
            copy.accessibilityLabel = "\(heading), \(directionDetail)"
        } else {
            copy.accessibilityLabel = "\(directionTitle), \(directionDetail)"
        }
        for (up, button, arrow) in choices {
            let selected = ascending == up
            var configuration = button.configuration
            configuration?.background.backgroundColor = .clear
            button.configuration = configuration
            button.accessibilityTraits = selected ? [.button, .selected] : .button
            let updateTint = { arrow.tintColor = selected ? BrandUIColors.textPrimary : BrandUIColors.textMuted }
            if animated {
                UIView.animate(withDuration: 0.2, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                    updateTint()
                }
            } else {
                updateTint()
            }
            if userInitiated, selected, !UKAccessibility.reduceMotion,
               #available(iOS 17.0, *) {
                arrow.addSymbolEffect(up ? .bounce.up : .bounce.down, options: .nonRepeating)
            }
        }
        moveThumb(animated: animated)
        if userInitiated {
            selectionFeedback.selectionChanged()
        }
    }

    private func moveThumb(animated: Bool) {
        pill.layoutIfNeeded()
        guard let ascending = choices.first(where: { $0.ascending })?.button,
              let descending = choices.first(where: { !$0.ascending })?.button else { return }
        let base = pill.convert(ascending.bounds, from: ascending)
        let selected = pill.convert((self.ascending ? ascending : descending).bounds,
                                    from: self.ascending ? ascending : descending)
        placeThumb(at: base)
        let target = CGAffineTransform(translationX: selected.minX - base.minX, y: 0)
        if !animated {
            thumb.transform = target
            return
        }
        if UKAccessibility.reduceMotion {
            UIView.transition(
                with: pill, duration: 0.15,
                options: [.transitionCrossDissolve, .allowUserInteraction]
            ) {
                // Crossfade only: the transition block would otherwise animate the travel.
                UIView.performWithoutAnimation { self.thumb.transform = target }
            }
            return
        }
        UIView.animate(
            springDuration: 0.35, bounce: 0.22, initialSpringVelocity: 0, delay: 0,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.thumb.transform = target
        }
    }

}

// MARK: - Sort sheet

/// The Sort sheet (``SongsSortSheet``): sort mode, the filtered-instrument modes, the
/// direction and Reset; each change applies at once.
final class UKSongsSortSheetController: UKModalListViewController {
    private var draftMode: SongSortMode
    private var draftAscending: Bool
    private let mode: SongSortMode
    private let showShop: Bool
    private let shopAvailable: Bool
    private let playerModes: [SongSortMode]
    private let modes: [SongSortMode]
    private let identifier: String
    private let onApply: (SongSortMode, Bool) -> Void

    /// Creates the sheet.
    init(
        mode: SongSortMode, ascending: Bool, showShop: Bool = false, shopAvailable: Bool = false,
        playerModes: [SongSortMode] = [], modes: [SongSortMode] = SongSortMode.catalogueModes,
        identifier: String = "fst.songs.sort", onApply: @escaping (SongSortMode, Bool) -> Void
    ) {
        self.mode = mode
        draftMode = mode
        draftAscending = ascending
        self.showShop = showShop
        self.shopAvailable = shopAvailable
        self.playerModes = playerModes
        self.modes = modes
        self.identifier = identifier
        self.onApply = onApply
        super.init(nibName: nil, bundle: nil)
        listIdentifier = "\(identifier).form"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var isApplicable: Bool {
        if draftMode.needsChart { return playerModes.contains(draftMode) }
        guard modes.contains(draftMode) else { return false }
        return draftMode != .shop || (showShop && shopAvailable)
    }

    private func commit() {
        guard isApplicable else { return }
        onApply(draftMode, draftAscending)
    }

    override func build() {
        let choices = modes.filter { showShop || $0 != .shop }
        var rows = choices.map { choice in
            let row = radioRow(
                choice.label, identifier: "\(identifier).mode", selected: { [unowned self] in draftMode == choice },
                enabled: !(choice == .shop && !shopAvailable)
            ) { [unowned self] in
                draftMode = choice
                commit()
            }
            row.accessibilityLabel = choice.accessibilityLabel
            return row
        }
        if showShop && !shopAvailable {
            rows.append(UKGroupSectionView.formNote("Item Shop sorting requires matching public Songs and Shop data."))
        } else if !showShop && mode == .shop {
            rows.append(UKGroupSectionView.formNote("Item Shop sort is saved but hidden. Reset to Title A-Z to choose another mode."))
        }
        addSection("Sort Mode", rows: rows)
        if !playerModes.isEmpty {
            let playerRows = playerModes.map { choice in
                let row = radioRow(choice.label, identifier: "\(identifier).player-mode", selected: { [unowned self] in draftMode == choice }) { [unowned self] in
                    draftMode = choice
                    commit()
                }
                row.accessibilityLabel = choice.accessibilityLabel
                return row
            }
            addSection(
                "Filtered Instrument Sort Mode", rows: playerRows,
                footer: "Filtering to a single instrument enables more sort options."
            )
        }
        let direction = UKSortDirectionControl(ascending: draftAscending, identifier: "\(identifier).direction")
        direction.onChange = { [unowned self] value in
            draftAscending = value
            commit()
        }
        addSection("Sort Direction", rows: [customRow(direction)])
        addResetSection(
            title: "Reset Sort Settings",
            hint: "Restore sort mode and direction to their defaults.",
            identifier: "\(identifier).reset"
        ) { [unowned self] in
            draftMode = .title
            draftAscending = true
            direction.ascending = true
            commit()
        }
    }
}
#endif
