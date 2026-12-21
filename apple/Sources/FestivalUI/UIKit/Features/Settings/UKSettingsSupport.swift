#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Settings writes

/// Writes the `fst.*` settings every other page reads (`@AppStorage` in SwiftUI): the same
/// keys in the same representation, through `UserDefaults.standard`, so a switch in the port
/// changes the SwiftUI app's pages and the port's pages alike (``UKSettings`` is the read
/// side). Each write posts `UserDefaults.didChangeNotification`, which ``UKSettings/didChange``
/// observers follow.
@MainActor
enum UKSettingsStore {
    /// Writes a Boolean setting.
    ///
    /// - Parameters:
    ///   - value: The new value.
    ///   - key: The `fst.*` key.
    static func set(_ value: Bool, forKey key: String) { UserDefaults.standard.set(value, forKey: key) }

    /// Writes a number setting.
    ///
    /// - Parameters:
    ///   - value: The new value.
    ///   - key: The `fst.*` key.
    static func set(_ value: Double, forKey key: String) { UserDefaults.standard.set(value, forKey: key) }

    /// Writes a string setting.
    ///
    /// - Parameters:
    ///   - value: The new value.
    ///   - key: The `fst.*` key.
    static func set(_ value: String, forKey key: String) { UserDefaults.standard.set(value, forKey: key) }

    /// A number setting, falling back to its default.
    ///
    /// - Parameters:
    ///   - key: The `fst.*` key.
    ///   - fallback: The value when nothing is stored.
    /// - Returns: The stored or default value.
    static func double(_ key: String, default fallback: Double) -> Double {
        UserDefaults.standard.object(forKey: key) == nil ? fallback : UserDefaults.standard.double(forKey: key)
    }

    /// A string setting, falling back to its default.
    ///
    /// - Parameters:
    ///   - key: The `fst.*` key.
    ///   - fallback: The value when nothing is stored.
    /// - Returns: The stored or default value.
    static func string(_ key: String, default fallback: String) -> String {
        UserDefaults.standard.string(forKey: key) ?? fallback
    }
}

// MARK: - Scroll page

/// A Settings-lane page: a transparent scroll view over the shared background holding one
/// column of cards, 16 pt from the horizontal safe area, 8 pt below the bar and the shared page-end gap above the bottom, capped to
/// the readable 680 pt column centred on wide windows (`ReadableWidthContainer`).
@MainActor
class UKSettingsScrollPage: UIViewController, UKModalScrollProviding, UKScrollReflowSource {
    /// Settings' readable column width (`ReadableWidthContainer.columnWidth`).
    static let columnWidth: CGFloat = 680
    /// Space between cards.
    static let cardSpacing: CGFloat = 28

    /// The page scroll view.
    let scrollView: UIScrollView = UKControlScrollView()
    /// The vertical column of cards.
    let column = UIStackView()
    /// The context the page was created in.
    let context: UKContext

    private var settledWidth: CGFloat = 0
    private var columnWidthConstraint: NSLayoutConstraint?
    var ukModalScrollView: UIScrollView? { scrollView }

    /// Maximum width of this Settings surface's content column.
    var settingsMaximumColumnWidth: CGFloat { Self.columnWidth }

    /// Creates the page.
    ///
    /// - Parameter context: The page's context.
    init(context: UKContext) {
        self.context = context
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.ukScrollsOnlyWhenOverflowing()
        scrollView.keyboardDismissMode = .interactive
        scrollView.backgroundColor = .clear
        scrollView.accessibilityIdentifier = "fst.settings.page.scroll"
        view.addSubview(scrollView)
        column.axis = .vertical
        column.spacing = Self.cardSpacing
        column.alignment = .fill
        column.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        columnWidthConstraint = Self.install(
            column, in: scrollView, side: 16, top: 8, bottom: BottomChromeSpacing.pageEndGap,
            maximumWidth: settingsMaximumColumnWidth
        )
        ukRegisterScrollReflow(scrollView, source: self)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKSettingsScrollPage, _) in
            self.settledWidth = 0
            self.column.setNeedsLayout()
            self.scrollView.setNeedsLayout()
        }
    }

    /// Places `content` in `scrollView` as one centred column: `side` from each edge, at most
    /// ``columnWidth`` wide.
    ///
    /// - Parameters:
    ///   - content: The column.
    ///   - scrollView: The scroll view.
    ///   - side: Distance from the left and right edges.
    ///   - top: Distance below the top.
    ///   - bottom: Distance above the bottom.
    ///   - readableWidth: Width the column can use; defaults to the scroll frame's width.
    ///   - maximumWidth: Maximum centred column width.
    /// - Returns: The active maximum-width constraint, so the page can reflow it.
    @discardableResult
    static func install(
        _ content: UIView, in scrollView: UIScrollView, side: CGFloat, top: CGFloat, bottom: CGFloat,
        readableWidth: NSLayoutDimension? = nil, maximumWidth: CGFloat = columnWidth
    ) -> NSLayoutConstraint {
        content.translatesAutoresizingMaskIntoConstraints = false
        let holder = UIView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(holder)
        holder.addSubview(content)
        let guide = scrollView.contentLayoutGuide
        let fill = content.widthAnchor.constraint(equalTo: holder.widthAnchor, constant: -2 * side)
        fill.priority = UILayoutPriority(999)
        let cap = content.widthAnchor.constraint(lessThanOrEqualToConstant: maximumWidth)
        NSLayoutConstraint.activate([
            holder.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            holder.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            holder.topAnchor.constraint(equalTo: guide.topAnchor),
            holder.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            holder.widthAnchor.constraint(equalTo: readableWidth ?? scrollView.frameLayoutGuide.widthAnchor),
            content.topAnchor.constraint(equalTo: holder.topAnchor, constant: top),
            content.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -bottom),
            content.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            cap,
            fill,
        ])
        return cap
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        columnWidthConstraint?.constant = settingsMaximumColumnWidth
        let width = scrollView.bounds.width
        if abs(width - settledWidth) > 0.5 {
            settledWidth = width
            if Self.settleWrappedText(in: scrollView) { scrollView.setNeedsLayout() }
        }
        scrollView.ukScrollReflowLayoutDidFinish()
    }

    /// Lays out `root`, gives wrapping labels their settled width and lays out again (at most two passes).
    ///
    /// - Parameter root: The view tree containing wrapping labels.
    /// - Returns: Whether any label height changed.
    @discardableResult
    static func settleWrappedText(in root: UIView) -> Bool {
        var changed = false
        for _ in 0..<2 {
            root.layoutIfNeeded()
            guard remeasureLabels(in: root) else { break }
            changed = true
            root.setNeedsLayout()
        }
        if changed { root.layoutIfNeeded() }
        return changed
    }

    /// Gives every wrapping label the width it was laid out at as its wrap width, so its height
    /// follows the final column rather than the width of an earlier pass.
    ///
    /// - Parameter view: The root to walk.
    /// - Returns: Whether any label changed.
    @discardableResult
    private static func remeasureLabels(in view: UIView) -> Bool {
        var changed = false
        if let label = view as? UILabel, label.numberOfLines != 1, label.bounds.width > 0,
           abs(label.preferredMaxLayoutWidth - label.bounds.width) > 0.5 {
            label.preferredMaxLayoutWidth = label.bounds.width
            label.invalidateIntrinsicContentSize()
            changed = true
        }
        for sub in view.subviews where Self.remeasureLabels(in: sub) { changed = true }
        return changed
    }

    /// Replaces the column's cards.
    ///
    /// - Parameter views: The cards in page order.
    func setCards(_ views: [UIView]) {
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        views.forEach(column.addArrangedSubview)
        settledWidth = 0
    }

    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        UKScrollReflowStack.position(
            in: scrollView,
            sections: column.arrangedSubviews.enumerated().map {
                ($0.element.accessibilityIdentifier ?? "settings-section:\($0.offset)", $0.element)
            }
        )
    }

    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        UKScrollReflowStack.frame(for: anchor, in: scrollView)
    }
}

// MARK: - Labels

/// Title plus optional description, the web's setting-row layout (`SettingLabel`):
/// semibold body title, regular subheadline description, both white.
@MainActor
final class UKSettingLabel: UIStackView {
    private let titleLabel: UKLabel
    private let detailLabel: UKLabel?

    /// Creates a label.
    ///
    /// - Parameters:
    ///   - title: Title Case setting name.
    ///   - detail: Optional sentence-case explanation.
    ///   - isHeading: Whether the title introduces a group of rows.
    init(_ title: String, detail: String? = nil, isHeading: Bool = false) {
        titleLabel = UKLabel(title, style: .body, weight: .semibold)
        detailLabel = detail.map { UKLabel($0, style: .subheadline) }
        super.init(frame: .zero)
        axis = .vertical
        spacing = 4
        alignment = .fill
        translatesAutoresizingMaskIntoConstraints = false
        if isHeading { titleLabel.accessibilityTraits.insert(.header) }
        addArrangedSubview(titleLabel)
        if let detailLabel { addArrangedSubview(detailLabel) }
        for label in [titleLabel, detailLabel].compactMap({ $0 }) {
            label.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        setContentCompressionResistancePriority(.required, for: .vertical)
        applyLeading()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKSettingLabel, _) in
            self.applyLeading()
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Replaces the description.
    ///
    /// - Parameter text: The new text.
    func setDetail(_ text: String?) { setText(text, on: detailLabel, style: .subheadline) }

    private func applyLeading() {
        setText(titleLabel.text, on: titleLabel, style: .body)
        setText(detailLabel?.text, on: detailLabel, style: .subheadline)
    }

    private func setText(_ text: String?, on label: UKLabel?, style: UIFont.TextStyle) {
        label?.attributedText = text.map {
            NSAttributedString(string: $0, attributes: [.paragraphStyle: UKFont.swiftUILeading(style, traits: traitCollection)])
        }
    }
}

// MARK: - Toggle row

/// A Settings switch whose whole row is its touch target (``SettingsRowToggleStyle``):
/// the title and description flip the switch too, the row is at least 44 pt tall, and it
/// reads as one switch with the row's label, value and hint. The row is the accessibility
/// element (a toggle button with value "1" or "0"); the system switch inside is decoration
/// that follows it.
@MainActor
final class UKSettingsToggleRow: UIView, UIGestureRecognizerDelegate {
    private let switchView = UKRowSwitch()
    private let content: UKSettingLabel
    private let leading: UIView?
    private let titleText: String
    private let key: String
    private let fallback: Bool
    private let inverted: Bool

    /// Whether a proposed displayed value needs confirmation before it is written.
    var confirmsChange: ((Bool) -> Bool)?
    /// Runs when a tap or accessibility action requires confirmation.
    var onConfirmationRequested: ((Bool) -> Void)?
    /// Called after the user flips the switch, with the new displayed value.
    var onChange: ((Bool) -> Void)?
    /// Whether the row accepts taps.
    var isRowEnabled = true {
        didSet {
            switchView.isEnabled = isRowEnabled
            content.alpha = isRowEnabled ? 1 : 0.4
            leading?.alpha = content.alpha
            updateAccessibility()
        }
    }

    /// The displayed state.
    var isOn: Bool { switchView.isOn }

    /// Creates a row bound to a setting.
    ///
    /// - Parameters:
    ///   - title: Title Case name.
    ///   - detail: Optional description.
    ///   - key: The `fst.*` key it reads and writes.
    ///   - fallback: The key's registered default.
    ///   - inverted: Show the opposite of the stored value (Highlight Shop Items).
    ///   - accessibilityLabel: A label that replaces "title, detail".
    ///   - hint: The accessibility hint.
    ///   - identifier: The accessibility identifier.
    ///   - leading: A decorative view before the label (an instrument icon).
    init(
        title: String, detail: String? = nil, key: String, default fallback: Bool, inverted: Bool = false,
        accessibilityLabel: String? = nil, hint: String? = nil, identifier: String, leading: UIView? = nil,
        leadingIndent: CGFloat = 0
    ) {
        content = UKSettingLabel(title, detail: detail)
        self.leading = leading
        titleText = accessibilityLabel ?? (detail.map { "\(title), \($0)" } ?? title)
        self.key = key
        self.fallback = fallback
        self.inverted = inverted
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let row = UIStackView(arrangedSubviews: (leading.map { [$0] } ?? []) + [content, switchView])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        row.setCustomSpacing(8, after: content)
        row.translatesAutoresizingMaskIntoConstraints = false
        switchView.setContentHuggingPriority(.required, for: .horizontal)
        switchView.setContentCompressionResistancePriority(.required, for: .horizontal)
        switchView.row = self
        switchView.interceptsChange = { [weak self] in
            guard let self else { return false }
            return self.confirmsChange?(!self.switchView.isOn) == true
        }
        switchView.onIntercept = { [weak self] in
            guard let self else { return }
            self.onConfirmationRequested?(!self.switchView.isOn)
        }
        switchView.addAction(UIAction { [weak self] _ in self?.switchFlipped() }, for: .valueChanged)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leadingIndent), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: SettingsRowToggleStyle.minimumHeight),
        ])
        let tap = UITapGestureRecognizer(target: self, action: #selector(rowTapped))
        tap.delegate = self
        addGestureRecognizer(tap)
        isAccessibilityElement = false
        accessibilityElements = [switchView]
        switchView.isAccessibilityElement = true
        switchView.accessibilityIdentifier = identifier
        switchView.accessibilityHint = hint
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (self: UKSettingsToggleRow, _) in
            self.updateTint()
        }
        sync()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Reads the setting into the switch.
    func sync() {
        let stored = UKSettings.bool(key, default: fallback)
        let shown = inverted ? !stored : stored
        if switchView.isOn != shown { switchView.setOn(shown, animated: window != nil) }
        updateTint()
        updateAccessibility()
    }

    func commitDisplayedValue(_ value: Bool, animated: Bool = false) {
        if switchView.isOn != value { switchView.setOn(value, animated: animated) }
        UKSettingsStore.set(inverted ? !value : value, forKey: key)
        updateAccessibility()
        onChange?(value)
    }

    private func updateTint() {
        switchView.onTintColor = UKAccessibility.formControlTint(traitCollection)
    }

    private func switchFlipped() {
        let next = switchView.isOn
        let stored = UKSettings.bool(key, default: fallback)
        let shown = inverted ? !stored : stored
        if confirmsChange?(next) == true {
            switchView.setOn(shown, animated: false)
            onConfirmationRequested?(next)
            return
        }
        UKSettingsStore.set(inverted ? !next : next, forKey: key)
        updateAccessibility()
        onChange?(next)
    }

    @objc private func rowTapped() {
        switchView.flip()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touch.view?.isDescendant(of: switchView) != true
    }

    private func updateAccessibility() {
        switchView.accessibilityLabel = titleText
        switchView.accessibilityValue = switchView.isOn ? "1" : "0"
    }
}

// MARK: - Link rows

/// A standalone link row (``SettingsScreen``'s `chevronRow`): the section title and
/// description with a trailing chevron, no card, the whole row tappable. In a split it
/// exposes the open state to assistive technologies without a visual selection marker.
/// Grows to fit its wrapped description (Dynamic Type up to AX5).
@MainActor
final class UKSettingsLinkRow: UIControl {
    private var action: () -> Void

    /// Whether the row's route is open beside the list.
    var isOpen = false {
        didSet {
            accessibilityTraits = isOpen ? [.button, .selected] : .button
        }
    }

    /// Creates the row.
    ///
    /// - Parameters:
    ///   - title: Title Case section title.
    ///   - subtitle: Sentence-case description, also the accessibility hint.
    ///   - label: Accessibility label.
    ///   - identifier: Accessibility identifier.
    ///   - inCard: Row sits in a card (label and description, no header styling).
    ///   - action: Runs when tapped.
    init(
        title: String, subtitle: String, label: String, identifier: String, inCard: Bool = false,
        action: @escaping () -> Void
    ) {
        self.action = action
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let text: UIView = inCard
            ? UKSettingLabel(title, detail: subtitle)
            : UKSectionHeaderView(title, subtitle: subtitle, usesSwiftUILeading: true)
        text.isUserInteractionEnabled = false
        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.body, weight: .semibold))
        chevron.tintColor = BrandUIColors.textPrimary
        chevron.contentMode = .scaleAspectFit
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        chevron.isAccessibilityElement = false
        let row = UIStackView(arrangedSubviews: [text, chevron])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = inCard ? 8 : 16
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let inset: CGFloat = inCard ? 0 : 4
        let hugTop = row.topAnchor.constraint(equalTo: topAnchor)
        hugTop.priority = .init(999)
        let hugBottom = row.bottomAnchor.constraint(equalTo: bottomAnchor)
        hugBottom.priority = .init(999)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            row.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            hugTop, hugBottom,
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        isAccessibilityElement = true
        accessibilityLabel = label
        accessibilityHint = subtitle
        accessibilityIdentifier = identifier
        accessibilityTraits = .button
        addAction(UIAction { [weak self] _ in self?.action() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }
}

/// A button row with a trailing accent "Show" word (What's New).
@MainActor
final class UKSettingsShowRow: UIControl {
    /// Creates the row.
    ///
    /// - Parameters:
    ///   - title: Setting title.
    ///   - detail: Description.
    ///   - action: Trailing word ("Show").
    ///   - hint: Accessibility hint.
    ///   - identifier: Accessibility identifier.
    ///   - onTap: Runs when tapped.
    init(title: String, detail: String, action: String, hint: String, identifier: String, onTap: @escaping () -> Void) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let label = UKSettingLabel(title, detail: detail)
        label.isUserInteractionEnabled = false
        let word = UKLabel(action, style: .subheadline, weight: .semibold, color: BrandUIColors.accentBlue, lines: 1)
        word.setContentHuggingPriority(.required, for: .horizontal)
        word.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [label, word])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "\(title), \(detail), \(action)"
        accessibilityHint = hint
        accessibilityIdentifier = identifier
        accessibilityTraits = .button
        addAction(UIAction { _ in onTap() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }
}

// MARK: - Buttons

/// Buttons in the Settings lane's styles.
@MainActor
enum UKSettingsButtons {
    /// A prominent filled button (`.borderedProminent` with `AccentText.prominentFill`).
    ///
    /// - Parameters:
    ///   - title: Label.
    ///   - font: Label font.
    ///   - fill: Fill override (the brand red of Reset).
    ///   - identifier: Accessibility identifier.
    ///   - verticalPadding: Padding above and below the label.
    ///   - compactCapsule: Inset the painted fill inside the hit target and widen its sides.
    ///   - action: Runs when tapped.
    /// - Returns: The button.
    static func prominent(
        _ title: String, font: UIFont, fill: UIColor? = nil, identifier: String, verticalPadding: CGFloat = 6,
        compactCapsule: Bool = false, action: @escaping () -> Void
    ) -> UIButton {
        var configuration = UIButton.Configuration.filled()
        let colors = UKAccentText.prominentColors(increasedContrast: UKAccessibility.moreContrast)
        configuration.baseBackgroundColor = fill ?? colors.fill
        configuration.baseForegroundColor = fill == nil ? colors.label : BrandUIColors.textPrimary
        configuration.cornerStyle = .capsule
        let fillInset: CGFloat = compactCapsule ? 6 : 0
        let horizontal: CGFloat = compactCapsule ? 18 : 12
        let vertical = verticalPadding + fillInset
        configuration.contentInsets = .init(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal)
        if compactCapsule {
            configuration.background.backgroundInsets = .init(top: fillInset, leading: 0, bottom: fillInset, trailing: 0)
        }
        configuration.title = title
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = font
            return attributes
        }
        let button = UIButton(configuration: configuration)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 0
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityIdentifier = identifier
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    /// One shared destructive header and full-width filled action.
    static func destructiveBlock(
        title: String, subtitle: String, buttonTitle: String, identifier: String,
        enabled: Bool = true, action: @escaping (UIButton) -> Void
    ) -> (view: UIView, button: UIButton) {
        let header = UKSectionHeaderView(title, subtitle: subtitle)
        let holder = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(header)
        var button: UIButton!
        button = prominent(
            buttonTitle,
            font: UKFont.font(.headline),
            fill: BrandUIColors.statusRed,
            identifier: identifier,
            verticalPadding: 13
        ) {
            action(button)
        }
        button.accessibilityLabel = buttonTitle
        button.isEnabled = enabled
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 4),
            header.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -4),
            header.topAnchor.constraint(equalTo: holder.topAnchor),
            header.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
        ])
        let stack = UIStackView(arrangedSubviews: [holder, button])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        return (stack, button)
    }
}

// MARK: - Section card

/// A Settings section on the shared group card (``SettingsSectionCard`` over
/// ``FestivalGlassSection``): titled with its description above the card, or untitled on
/// a topic page whose pane title names it. Untitled pages can show page-specific `note`
/// guidance; they never repeat their list row's subtitle.
@MainActor
final class UKSettingsSection: UIView {
    /// The card; rows live in it.
    let card = UKCardView(cornerRadius: UKGroupSectionView.cornerRadius)
    private let rowStack = UIStackView()

    /// Creates a section.
    ///
    /// - Parameters:
    ///   - title: Title Case section title.
    ///   - subtitle: Sentence-case description for a titled section.
    ///   - note: Page-specific guidance shown on an untitled topic page.
    ///   - titled: False on a topic page: no header or repeated list-row subtitle.
    ///   - headerIdentifier: Stable identifier for the titled section header.
    init(
        _ title: String, subtitle: String? = nil, note: String? = nil, titled: Bool = true,
        headerIdentifier: String? = nil
    ) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        rowStack.axis = .vertical
        card.embed(rowStack)
        let outer = UIStackView()
        outer.axis = .vertical
        outer.spacing = 8
        outer.translatesAutoresizingMaskIntoConstraints = false
        if titled {
            let header = UKSectionHeaderView(title, subtitle: subtitle)
            header.accessibilityIdentifier = headerIdentifier
            outer.addArrangedSubview(Self.inset(header))
        } else if let note {
            let label = UKLabel(note, style: .subheadline)
            label.accessibilityIdentifier = "fst.settings.topic-note"
            outer.addArrangedSubview(Self.inset(label))
        }
        outer.addArrangedSubview(card)
        addSubview(outer)
        NSLayoutConstraint.activate([
            outer.leadingAnchor.constraint(equalTo: leadingAnchor), outer.trailingAnchor.constraint(equalTo: trailingAnchor),
            outer.topAnchor.constraint(equalTo: topAnchor), outer.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func inset(_ view: UIView) -> UIView {
        let holder = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 4),
            view.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -4),
            view.topAnchor.constraint(equalTo: holder.topAnchor), view.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
        ])
        return holder
    }

    /// Replaces the card's rows.
    ///
    /// - Parameter rows: Row views; an accordion row manages its own padding and hairline.
    func setRows(_ rows: [UIView]) {
        rowStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        appendRows(rows)
    }

    /// Appends rows without disturbing existing controls or the card's entrance.
    ///
    /// - Parameter rows: Row views, using the same insets and separators as ``setRows(_:)``.
    func appendRows(_ rows: [UIView]) {
        for row in rows {
            if row is UKSettingsAccordionRow {
                rowStack.addArrangedSubview(row)
                continue
            }
            if !rowStack.arrangedSubviews.isEmpty {
                rowStack.addArrangedSubview(UKHairlineView(leadingInset: FestivalGroupRows.padded.separatorInset))
            }
            rowStack.addArrangedSubview(UKGroupSectionView.paddedRow(row))
        }
    }
}

/// A block that joins its card only while open, in the shared accordion choreography
/// (pattern `accordion`): a hairline above the padded content.
@MainActor
final class UKSettingsAccordionRow: UIView {
    private let accordion: UKAccordionView<Bool>
    private let hairline = UKHairlineView(leadingInset: FestivalGroupRows.padded.separatorInset)

    /// Creates the row.
    ///
    /// - Parameters:
    ///   - isOpen: Whether it starts open.
    ///   - content: Builds the block.
    init(isOpen: Bool, content: @escaping () -> UIView) {
        accordion = UKAccordionView<Bool>(isOpen ? true : nil) { _ in UKGroupSectionView.paddedRow(content()) }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView(arrangedSubviews: [hairline, accordion])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        hairline.isHidden = !isOpen
        accordion.onLayoutChange = { [weak self] in self?.hairline.isHidden = self?.accordion.state.shown == nil }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Opens or closes the block.
    ///
    /// - Parameter open: The wanted state.
    func follow(_ open: Bool) {
        guard (accordion.state.target != nil) != open else { return }
        if open { hairline.isHidden = false }
        accordion.follow(open ? true : nil)
    }
}
#endif
