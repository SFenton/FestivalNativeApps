#if os(iOS)
import FestivalDesign
import UIKit

// MARK: - Fonts

/// The SwiftUI text styles as Dynamic Type fonts: `.font(.body.weight(.semibold))` is
/// `UKFont.font(.body, weight: .semibold)`. Every font scales with the content size
/// category up to AX5 (`UIFontMetrics`), so a label that sets
/// `adjustsFontForContentSizeCategory` follows the setting live.
enum UKFont {
    /// A scaled system font.
    ///
    /// - Parameters:
    ///   - style: The text style (`.headline`, `.body`, `.caption` …).
    ///   - weight: A weight override (`.bold()` is `.bold`); nil keeps the style's weight.
    ///   - monospacedDigit: Fixed-width digits (`.monospacedDigit()`).
    ///   - italic: Italic (`.italic()`).
    ///   - monospaced: The monospaced system design (`.monospaced()`).
    /// - Returns: The font, scaled for the current content size category.
    static func font(
        _ style: UIFont.TextStyle, weight: UIFont.Weight? = nil, monospacedDigit: Bool = false, italic: Bool = false,
        monospaced: Bool = false
    ) -> UIFont {
        // A system font scaled by `UIFontMetrics`, landing on the style's own size at the current
        // content size category (what SwiftUI's `.font(style)` draws). Two traps:
        // - fonts not created through `UIFontMetrics` (or `preferredFont`) make the XCUITest
        //   accessibility snapshot drop the subtree they sit in (the open drawer's rows);
        // - the metrics alone run about 20% under the style's own size at AX5, so the base size
        //   is corrected by that ratio for the current category.
        let large = UIFont.preferredFont(
            forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)
        )
        let metrics = UIFontMetrics(forTextStyle: style)
        let target = UIFont.preferredFont(forTextStyle: style).pointSize
        let scaled = metrics.scaledValue(for: large.pointSize)
        let baseSize = scaled > 0 ? large.pointSize * target / scaled : large.pointSize
        let traits = large.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        let styleWeight = (traits?[.weight] as? CGFloat).map { UIFont.Weight($0) } ?? .regular
        let system = monospaced
            ? UIFont.monospacedSystemFont(ofSize: baseSize, weight: weight ?? styleWeight)
            : UIFont.systemFont(ofSize: baseSize, weight: weight ?? styleWeight)
        var descriptor = system.fontDescriptor
        if monospacedDigit {
            descriptor = descriptor.addingAttributes([
                .featureSettings: [[
                    UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
                ]],
            ])
        }
        if italic, let slanted = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitItalic)) {
            descriptor = slanted
        }
        return metrics.scaledFont(for: UIFont(descriptor: descriptor, size: baseSize))
    }

    /// A configured button's title in a scaled font. Pair it with the button's
    /// `titleLabel?.adjustsFontForContentSizeCategory = true`: a fixed `attributedTitle`
    /// font, or a title label that doesn't adjust, is reported by the accessibility audit
    /// as partially unsupported Dynamic Type (#710).
    ///
    /// - Parameters:
    ///   - style: The text style.
    ///   - weight: A weight override.
    /// - Returns: A transformer that sets the font for the current content size category.
    static func titleTransformer(_ style: UIFont.TextStyle, weight: UIFont.Weight? = nil) -> UIConfigurationTextAttributesTransformer {
        UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = font(style, weight: weight)
            return outgoing
        }
    }

    /// The preferred text style with SwiftUI's optical spacing, optionally emphasized.
    ///
    /// - Parameters:
    ///   - style: The Dynamic Type text style to preserve.
    ///   - bold: Whether to add the descriptor's bold trait.
    /// - Returns: The preferred font at the current content size category.
    static func preferredFont(_ style: UIFont.TextStyle, bold: Bool = false) -> UIFont {
        let preferred = UIFont.preferredFont(forTextStyle: style)
        guard bold else { return preferred }
        guard let descriptor = preferred.fontDescriptor.withSymbolicTraits(.traitBold) else {
            assertionFailure("The preferred \(style.rawValue) font has no bold descriptor")
            return font(style, weight: .bold)
        }
        return UIFont(descriptor: descriptor, size: 0)
    }

    /// Whether the content size category is an accessibility size (`isAccessibilitySize`).
    ///
    /// - Parameter traits: The view's trait collection.
    static func isAccessibilitySize(_ traits: UITraitCollection) -> Bool {
        traits.preferredContentSizeCategory.isAccessibilityCategory
    }

    /// A point value that scales with Dynamic Type (`@ScaledMetric(relativeTo:)`).
    ///
    /// - Parameters:
    ///   - value: The size at the default category.
    ///   - style: The text style it scales relative to.
    ///   - traits: The view's trait collection.
    static func scaled(_ value: CGFloat, relativeTo style: UIFont.TextStyle, traits: UITraitCollection? = nil) -> CGFloat {
        UIFontMetrics(forTextStyle: style).scaledValue(for: value, compatibleWith: traits)
    }

    /// Word-wrapped text with the extra leading SwiftUI gives its lines.
    ///
    /// - Parameters:
    ///   - style: The text style whose Dynamic Type metrics scale the leading.
    ///   - traits: The current content size traits.
    /// - Returns: The paragraph style without additional spacing between paragraphs.
    static func swiftUILeading(_ style: UIFont.TextStyle, traits: UITraitCollection? = nil) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = scaled(2, relativeTo: style, traits: traits)
        return paragraph
    }
}

// MARK: - Hidden reusable views

/// Re-applies a view's fonts at each new text size, even while the view is hidden. UIKit
/// adjusts a label's font only when it updates that label's traits, which it skips for the
/// cells and headers a collection view keeps hidden in its reuse pool: those labels keep the
/// old size, and the accessibility audit reports them as partially unsupported (#710).
@MainActor
final class UKFontRefresh {
    nonisolated(unsafe) private var observer: NSObjectProtocol?

    /// Starts re-applying fonts for `view`.
    ///
    /// - Parameters:
    ///   - view: The reusable view; it is laid out again after each change.
    ///   - apply: Sets the view's fonts; it runs with the new text size as the current traits.
    init(_ view: UIView, apply: @escaping @MainActor () -> Void) {
        observer = NotificationCenter.default.addObserver(
            forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main
        ) { [weak view] notification in
            let category = notification.userInfo?[UIContentSizeCategory.newValueUserInfoKey] as? UIContentSizeCategory
            MainActor.assumeIsolated {
                guard let view else { return }
                var traits = view.traitCollection
                if let category {
                    traits = UITraitCollection(traitsFrom: [traits, UITraitCollection(preferredContentSizeCategory: category)])
                }
                traits.performAsCurrent(apply)
                view.setNeedsLayout()
            }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}

// MARK: - Label

/// A label in the app's text rules: Dynamic Type, white by default (`FestivalText`),
/// wrapping unless told otherwise.
final class UKLabel: UILabel {
    private let wrapsToLayoutWidth: Bool

    /// Creates a label.
    ///
    /// - Parameters:
    ///   - text: The string.
    ///   - style: The text style.
    ///   - weight: A weight override.
    ///   - monospacedDigit: Fixed-width digits.
    ///   - color: Defaults to ``BrandUIColors/textPrimary`` (the white-text rule).
    ///   - lines: Line limit; 0 wraps (the SwiftUI default is unlimited with `fixedSize`).
    ///   - alignment: Text alignment.
    ///   - usesSwiftUILeading: Match SwiftUI's extra space between wrapped lines.
    ///   - wrapsToLayoutWidth: Recalculate multiline height after the parent assigns its width.
    init(
        _ text: String? = nil, style: UIFont.TextStyle = .body, weight: UIFont.Weight? = nil,
        monospacedDigit: Bool = false, color: UIColor = BrandUIColors.textPrimary,
        lines: Int = 0, alignment: NSTextAlignment = .natural, usesSwiftUILeading: Bool = false,
        wrapsToLayoutWidth: Bool = false
    ) {
        self.wrapsToLayoutWidth = wrapsToLayoutWidth
        super.init(frame: .zero)
        self.text = text
        font = UKFont.font(style, weight: weight, monospacedDigit: monospacedDigit)
        adjustsFontForContentSizeCategory = true
        textColor = color
        numberOfLines = lines
        textAlignment = alignment
        lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        translatesAutoresizingMaskIntoConstraints = false
        if wrapsToLayoutWidth {
            setContentCompressionResistancePriority(.required, for: .vertical)
            // The wrap width measured at the old text size caps the label's own width: release
            // it, or a label that a smaller size narrowed stays narrow and wraps a letter per
            // line in a stack that doesn't stretch it (#709).
            registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (label: UKLabel, _) in
                label.preferredMaxLayoutWidth = 0
                label.invalidateIntrinsicContentSize()
                label.setNeedsLayout()
            }
        }
        if usesSwiftUILeading, let text {
            func updateLeading(_ label: UKLabel) {
                let paragraph = UKFont.swiftUILeading(style, traits: label.traitCollection)
                label.attributedText = NSAttributedString(string: text, attributes: [.paragraphStyle: paragraph])
            }
            updateLeading(self)
            registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (label: UKLabel, _) in
                updateLeading(label)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if wrapsToLayoutWidth { updateWrappedHeight() }
    }

    /// Marks the label as a heading for VoiceOver (`.accessibilityAddTraits(.isHeader)`).
    ///
    /// - Returns: The label, for chaining.
    @discardableResult
    func asHeader() -> Self {
        accessibilityTraits.insert(.header)
        return self
    }
}

// MARK: - Row label

/// Primary text in a UIKit list row or card: one line with a tail ellipsis at
/// standard text sizes, then full wrapping at accessibility text sizes.
final class UKRowLabel: UILabel {
    /// Whether accessibility text sizes wrap this label instead of truncating it.
    var wrapsAtAccessibilitySizes = true { didSet { applyLineBehavior() } }
    /// Whether a short stack clips padding rather than collapsing this line.
    var keepsVerticalSize = false {
        didSet { if keepsVerticalSize != oldValue { applyLineBehavior() } }
    }
    /// Whether layout pins the wrap width to the label's bounds; off for labels sized by their own text.
    var tracksLayoutWidth = true
    private var layoutWrapping: Bool?
    #if DEBUG
    private(set) var debugLineBehaviorWriteCount = 0
    #endif

    /// Creates a row label.
    ///
    /// - Parameters:
    ///   - text: The complete text, which VoiceOver keeps even when the paint truncates.
    ///   - font: A font produced through ``UKFont``.
    ///   - color: The painted text color.
    ///   - wrapsAtAccessibilitySizes: Whether accessibility text sizes grow the row and wrap.
    init(
        _ text: String? = nil, font: UIFont = UKFont.font(.body),
        color: UIColor = BrandUIColors.textPrimary, wrapsAtAccessibilitySizes: Bool = true
    ) {
        self.wrapsAtAccessibilitySizes = wrapsAtAccessibilitySizes
        super.init(frame: .zero)
        self.text = text
        self.font = font
        textColor = color
        adjustsFontForContentSizeCategory = true
        adjustsFontSizeToFitWidth = false
        allowsDefaultTighteningForTruncation = true
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        accessibilityLabel = text
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        applyLineBehavior()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (label: UKRowLabel, _) in
            label.applyLineBehavior()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var text: String? {
        didSet { accessibilityLabel = text }
    }

    /// Overrides trait-driven wrapping while a detached collection cell is measured
    /// with an explicit trait collection.
    ///
    /// - Parameter wraps: Whether the row's layout trait collection grows the text.
    func useWrappingForLayout(_ wraps: Bool) {
        layoutWrapping = wraps
        applyLineBehavior()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyLineBehavior()
        if tracksLayoutWidth { updateWrappedHeight() }
    }

    private func applyLineBehavior() {
        let wraps = layoutWrapping
            ?? (wrapsAtAccessibilitySizes && UKFont.isAccessibilitySize(traitCollection))
        let lines = wraps ? 0 : 1
        let lineBreak: NSLineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        let verticalPriority: UILayoutPriority = keepsVerticalSize || wraps ? .required : .defaultLow
        if numberOfLines != lines {
            numberOfLines = lines
            #if DEBUG
            debugLineBehaviorWriteCount += 1
            #endif
        }
        if lineBreakMode != lineBreak {
            lineBreakMode = lineBreak
            #if DEBUG
            debugLineBehaviorWriteCount += 1
            #endif
        }
        if contentCompressionResistancePriority(for: .vertical) != verticalPriority {
            setContentCompressionResistancePriority(verticalPriority, for: .vertical)
            #if DEBUG
            debugLineBehaviorWriteCount += 1
            #endif
        }
    }
}

extension UILabel {
    /// Invalidates the text height when a multiline label receives a new layout width.
    func updateWrappedHeight() {
        let width = bounds.width
        guard numberOfLines != 1, width > 0, abs(preferredMaxLayoutWidth - width) > 0.5 else { return }
        preferredMaxLayoutWidth = width
        invalidateIntrinsicContentSize()
    }
}
#endif
