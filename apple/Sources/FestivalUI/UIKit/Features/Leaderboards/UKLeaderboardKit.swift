#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Shared metrics

/// Metrics every leaderboard row shares (the SwiftUI `RankingRowLayout` and
/// `SongLeaderboardRowCard` constants).
enum UKLeaderboardMetrics {
    /// Spacing between a ranking row's columns.
    static let columnSpacing: CGFloat = 10
    /// Horizontal padding inside a row, also the group card's hairline inset.
    static let horizontalPadding: CGFloat = 14
    /// A rankings board's gap between two rows and above the pinned chrome.
    static let rowGap: CGFloat = 6
    /// Minimum height of a leaderboard row (web `entryRowHeight`).
    static var minHeight: CGFloat { LeaderboardRowMetrics.minHeight }
    /// Corner radius of a board's group card.
    static let cardRadius: CGFloat = FestivalGroupCardMetrics.cornerRadius
    /// Fill of the selected player's row (web `Colors.purpleHighlight`).
    static let playerFill = UIColor(red: 75 / 255, green: 15 / 255, blue: 99 / 255, alpha: 0.75)
    /// Border of the selected player's own card (web `Colors.purpleHighlightBorder`).
    static let playerBorder = UIColor(red: 124 / 255, green: 58 / 255, blue: 237 / 255, alpha: 0.5)
}

// MARK: - Column slot

/// A column that keeps a fixed minimum width across rows (``LeaderboardColumnSlot``) with a
/// template that can change as the section's widest label changes; the content aligns to
/// the slot's leading or trailing edge.
final class UKColumnSlot: UIView {
    private let content: UIView
    private let style: UIFont.TextStyle
    private let monospacedBold: Bool
    private var widthConstraint: NSLayoutConstraint?
    private var measuredWidth: CGFloat?
    private var floor: CGFloat = 0

    /// The widest string the column shows; nil lets the column shrink to its content.
    var template: String? { didSet { if template != oldValue { applyTemplate() } } }

    /// Creates a slot.
    ///
    /// - Parameters:
    ///   - content: The column's content.
    ///   - style: The text style the template is measured in.
    ///   - bold: Measure the template bold (rank and rating columns).
    ///   - minimumWidth: A width floor used while there is no template (the SwiftUI row's scaled 40 pt rank column).
    init(content: UIView, style: UIFont.TextStyle = .body, bold: Bool = true, minimumWidth: CGFloat = 0) {
        self.content = content
        self.style = style
        self.monospacedBold = bold
        self.floor = minimumWidth
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor), content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor), content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKColumnSlot, _) in
            self.applyTemplate()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Re-measures the template, e.g. after the minimum floor changed.
    func applyTemplate() {
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.columnTemplateApply)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        let nextWidth: CGFloat? = {
            if let template, !template.isEmpty, !UKFont.isAccessibilitySize(traitCollection) {
                let font = UKFont.font(style, weight: monospacedBold ? .bold : nil, monospacedDigit: true)
                return ceil((template as NSString).size(withAttributes: [.font: font]).width)
            }
            if template == nil, !UKFont.isAccessibilitySize(traitCollection) {
                let width = UKFont.scaled(floor, relativeTo: .body, traits: traitCollection)
                return width > 0 ? width : nil
            }
            return nil
        }()
        guard nextWidth != measuredWidth else { return }
        widthConstraint?.isActive = false
        widthConstraint = nil
        measuredWidth = nextWidth
        guard let nextWidth else { return }
        #if DEBUG
        UIKitLayoutCostProbe.record(.columnConstraintUpdate)
        #endif
        widthConstraint = widthAnchor.constraint(greaterThanOrEqualToConstant: nextWidth)
        widthConstraint?.isActive = true
    }

    #if DEBUG
    /// The installed minimum-width constraint, for deterministic reuse tests.
    var debugWidthConstraint: NSLayoutConstraint? { widthConstraint }
    #endif
}

// MARK: - Small shared views

/// The in-card disclosure chevron (`chevron.forward`, footnote semibold, muted).
@MainActor
func ukRowChevron() -> UIImageView {
    let image = UIImageView(image: UIImage(
        systemName: "chevron.forward",
        withConfiguration: UIImage.SymbolConfiguration(font: UKFont.font(.footnote, weight: .semibold))
    ))
    image.tintColor = BrandUIColors.textMuted
    image.contentMode = .scaleAspectFit
    image.isAccessibilityElement = false
    image.translatesAutoresizingMaskIntoConstraints = false
    image.setContentHuggingPriority(.required, for: .horizontal)
    image.setContentCompressionResistancePriority(.required, for: .horizontal)
    return image
}

/// A one-line label in the row text rules.
@MainActor
func ukRowLabel(
    _ style: UIFont.TextStyle, weight: UIFont.Weight? = nil, monospaced: Bool = false,
    color: UIColor = BrandUIColors.textPrimary, lines: Int = 1, alignment: NSTextAlignment = .natural
) -> UKLabel {
    let label = UKLabel(nil, style: style, weight: weight, monospacedDigit: monospaced, color: color, lines: lines, alignment: alignment)
    label.setContentHuggingPriority(.required, for: .horizontal)
    label.setContentCompressionResistancePriority(.required, for: .horizontal)
    return label
}

/// A row content view that hosts a shared row, rebinding compatible contents and
/// replacing only incompatible hierarchies, so boards never duplicate Common row parts.
class UKRowHostView: UIView {
    private var hosted: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Replaces the hosted view.
    ///
    /// - Parameter view: The shared row view.
    func host(_ view: UIView) {
        hosted?.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor), view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        hosted = view
        isAccessibilityElement = false
        accessibilityElements = [view]
    }
}

/// A flexible holder for a row's name column: it takes the row's slack (no intrinsic
/// width of its own), and the label inside truncates at the holder's width.
///
/// - Parameter label: The name label.
/// - Returns: The holder to put in the row's stack.
@MainActor
func ukNameHolder(_ label: UIView) -> UIView {
    let holder = UIView()
    holder.translatesAutoresizingMaskIntoConstraints = false
    label.translatesAutoresizingMaskIntoConstraints = false
    holder.addSubview(label)
    NSLayoutConstraint.activate([
        label.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
        label.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor),
        label.topAnchor.constraint(equalTo: holder.topAnchor), label.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
    ])
    let fill = label.trailingAnchor.constraint(equalTo: holder.trailingAnchor)
    fill.priority = UILayoutPriority(1)
    fill.isActive = true
    holder.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
    holder.setContentCompressionResistancePriority(UILayoutPriority(1), for: .horizontal)
    return holder
}

// MARK: - Row models

/// What a leaderboard cell shows: the row kind decides which content view the one
/// ``UKLeaderboardRowCell`` hosts.
struct UKLeaderboardRow {
    /// The content view a row needs.
    enum Kind: Hashable {
        case ranking, song, songBand, history
    }

    /// Selects the content view.
    var kind: Kind
    /// Creates a content view of this kind.
    var make: @MainActor () -> UIView
    /// Applies this row's values to a content view of its kind.
    var apply: @MainActor (UIView) -> Void
    /// The selected player's row: a flat purple band inside the group card.
    var isSelectedBand = false
    /// The content draws its own card (Score History's rows); the cell draws none.
    var bare = false
    /// Runs when the row is tapped or activated; nil for a read-only row.
    var onTap: (() -> Void)?
    /// Stable rendered-input signature for selective in-place reconfiguration.
    var bindingSignature: String? = nil
}

/// The one collection-view cell every leaderboard board uses: flat grouped-row content,
/// a hairline above all but the first row and the selected-player band. Grouped boards
/// are backed by one ``UKCardView`` per column in ``UKBoardMaterialDecorationView``;
/// separate-card boards still retain one card in each row.
final class UKLeaderboardRowCell: UKSelfSizingCell {
    /// Reuse identifier.
    static let reuseIdentifier = "UKLeaderboardRowCell"

    private var card: UKCardView?
    private let band = UIView()
    private let hairline = UKHairlineView(leadingInset: UKLeaderboardMetrics.horizontalPadding)
    private var content: UIView?
    private var kind: UKLeaderboardRow.Kind?
    private var layoutConstraints: [NSLayoutConstraint] = []
    private var contentTop: NSLayoutConstraint?
    private var bandTop: NSLayoutConstraint?
    private weak var builtContainer: UIView?
    private weak var builtContent: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        band.backgroundColor = UKLeaderboardMetrics.playerFill
        band.translatesAutoresizingMaskIntoConstraints = false
        band.layer.cornerCurve = .continuous
        band.clipsToBounds = true
        band.isHidden = true
        hairline.translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func prepareForReuse() {
        super.prepareForReuse()
        contentView.layer.removeAllAnimations()
        contentView.alpha = 1
        contentView.transform = .identity
        layer.removeAllAnimations()
        alpha = 1
        transform = .identity
    }

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let attributes = super.preferredLayoutAttributesFitting(layoutAttributes)
        if kind == .song || kind == .ranking, UKFont.isAccessibilitySize(traitCollection) {
            // Resolve the name and badge's wrap widths before returning a final height to the list.
            contentView.bounds.size = attributes.size
            contentView.setNeedsLayout()
            contentView.layoutIfNeeded()
            attributes.size.height = UKSelfSizing.fittingHeight(of: contentView, width: attributes.size.width)
        }
        return attributes
    }

    override var isHighlighted: Bool {
        didSet { content?.alpha = isHighlighted ? 0.55 : 1 }
    }

    /// Whether this reusable cell owns a material, which grouped board cells must not do.
    var ownsMaterial: Bool { card != nil }

    /// Fills the cell.
    ///
    /// - Parameters:
    ///   - row: The row's model.
    ///   - segment: This row's place in its column's group card.
    ///   - grouped: The board material is supplied by a column decoration.
    func configure(_ row: UKLeaderboardRow, segment: FestivalGroupSegment, grouped: Bool) {
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.leaderboardCellConfigure)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        let container: UIView
        if !grouped && !row.bare {
            let material: UKCardView
            if let card {
                material = card
            } else {
                material = UKCardView(cornerRadius: UKLeaderboardMetrics.cardRadius)
                material.clipsContent = true
                contentView.addSubview(material)
                NSLayoutConstraint.activate([
                    material.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                    material.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                    material.topAnchor.constraint(equalTo: contentView.topAnchor),
                    material.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                ])
                card = material
            }
            material.segment = segment
            container = material.contentView
        } else {
            card?.removeFromSuperview()
            card = nil
            container = contentView
        }

        hairline.isHidden = segment.isFirst || row.bare
        band.isHidden = !row.isSelectedBand
        if kind != row.kind || content?.superview !== container {
            content?.removeFromSuperview()
            let made = row.make()
            content = made
            kind = row.kind
        }
        rebuildLayout(in: container, segment: segment)
        if let content { row.apply(content) }
        content?.alpha = isHighlighted ? 0.55 : 1
    }

    private func rebuildLayout(in container: UIView, segment: FestivalGroupSegment) {
        if let content, builtContainer === container, builtContent === content,
           !layoutConstraints.isEmpty, content.superview === container,
           band.superview === container, hairline.superview === container {
            apply(segment: segment)
            return
        }
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.leaderboardCellLayoutBuild)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        NSLayoutConstraint.deactivate(layoutConstraints)
        layoutConstraints.removeAll()
        contentTop = nil
        bandTop = nil
        builtContainer = nil
        builtContent = nil
        band.removeFromSuperview()
        hairline.removeFromSuperview()
        content?.removeFromSuperview()
        guard let content else { return }

        container.insertSubview(band, at: 0)
        container.insertSubview(hairline, aboveSubview: band)
        container.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        let radius = UKLeaderboardMetrics.cardRadius
        band.layer.cornerRadius = radius
        let separator = hairline.isHidden ? 0 : FestivalLeadingHairline.height
        let contentTop = content.topAnchor.constraint(equalTo: container.topAnchor, constant: separator)
        let bandTop = band.topAnchor.constraint(equalTo: container.topAnchor, constant: separator)
        layoutConstraints = [
            band.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            band.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bandTop, band.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            hairline.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hairline.topAnchor.constraint(equalTo: container.topAnchor),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            contentTop, content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ]
        NSLayoutConstraint.activate(layoutConstraints)
        self.contentTop = contentTop
        self.bandTop = bandTop
        builtContainer = container
        builtContent = content
        apply(segment: segment)
    }

    private func apply(segment: FestivalGroupSegment) {
        var maskedCorners: CACornerMask = []
        if segment.isFirst {
            maskedCorners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner])
        }
        if segment.isLast {
            maskedCorners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        }
        if band.layer.maskedCorners != maskedCorners { band.layer.maskedCorners = maskedCorners }

        let separator = hairline.isHidden ? 0 : FestivalLeadingHairline.height
        if contentTop?.constant != separator { contentTop?.constant = separator }
        if bandTop?.constant != separator { bandTop?.constant = separator }
    }

    #if DEBUG
    var debugLayoutConstraints: [NSLayoutConstraint] { layoutConstraints }
    var debugContent: UIView? { content }
    var debugContainer: UIView? { builtContainer }
    var debugMaterial: UKCardView? { card }
    var debugContentTop: NSLayoutConstraint? { contentTop }
    var debugBandTop: NSLayoutConstraint? { bandTop }
    var debugBandMaskedCorners: CACornerMask { band.layer.maskedCorners }
    var debugBandIsHidden: Bool { band.isHidden }
    var debugHairlineIsHidden: Bool { hairline.isHidden }
    #endif
}

// MARK: - Ranking row

/// One account- or band-rankings row (``AccountRankingRow``, ``BandRankingRow``): rank,
/// name, songs, accent-coloured value and a chevron on one line; stacked at accessibility
/// text sizes. One element for VoiceOver: a button when it opens something.
final class UKRankingRowView: UIView {
    private struct Arrangement: Equatable {
        let stacked: Bool
        let hidesSongs: Bool
        let showsChevron: Bool
        let reservesChevron: Bool
    }

    /// What the row shows.
    struct Model {
        var rank: Int
        var name: String
        var songs: String
        var spokenSongs: String
        var rating: String
        var bayesian: String?
        var emphasized = false
        var showsChevron = false
        /// Whether the production songs column participates in either row arrangement.
        var showsSongsColumn = true
        var columns: LeaderboardRowColumns?
        var identifier: String
        /// A link to a profile or band; false is a read-only row.
        var opensSomething = true
        /// The row's accessibility hint (anonymous rows: "Profile unavailable").
        var hint: String?
        /// Replaces the spoken label ("Your rank, 3rd. Name.").
        var spokenOverride: String?
    }

    private let rankLabel = ukRowLabel(.body, monospaced: true)
    private lazy var rankSlot = UKColumnSlot(content: rankLabel, minimumWidth: 40)
    private let nameLabel = UKRowLabel("")
    private let nameWrapping = UKLabel(nil, style: .body, lines: 0)
    private lazy var nameHolder = ukNameHolder(nameLabel)
    private let songsLabel = ukRowLabel(.subheadline, monospaced: true, alignment: .right)
    private lazy var songsSlot = UKColumnSlot(content: songsLabel, style: .subheadline, bold: false)
    private let ratingLabel = ukRowLabel(.body, weight: .semibold, monospaced: true, color: UKAccentText.blue, alignment: .right)
    private let bayesianLabel = ukRowLabel(.caption1, monospaced: true, alignment: .right)
    private let ratingColumn = UIStackView()
    private lazy var ratingSlot = UKColumnSlot(content: ratingColumn)
    private let chevron = ukRowChevron()
    private let line = UIStackView()
    private let accessibilityLine = UIStackView()
    private let valuesLine = UIStackView()
    private let valuesGap = UIView()
    private var model: Model?
    private var arrangement: Arrangement?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        translatesAutoresizingMaskIntoConstraints = false
        ratingColumn.axis = .vertical
        ratingColumn.alignment = .trailing
        ratingColumn.addArrangedSubview(ratingLabel)
        ratingColumn.addArrangedSubview(bayesianLabel)
        ratingLabel.adjustsFontSizeToFitWidth = true
        ratingLabel.minimumScaleFactor = 0.5
        nameLabel.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        nameWrapping.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        line.axis = .horizontal
        line.alignment = .center
        line.spacing = UKLeaderboardMetrics.columnSpacing
        accessibilityLine.axis = .vertical
        accessibilityLine.spacing = 4
        accessibilityLine.alignment = .fill
        valuesLine.axis = .horizontal
        valuesLine.alignment = .firstBaseline
        valuesLine.spacing = 8
        for stack in [line, accessibilityLine] {
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
        }
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: UKLeaderboardMetrics.horizontalPadding),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -UKLeaderboardMetrics.horizontalPadding),
            line.topAnchor.constraint(equalTo: topAnchor, constant: 8), line.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            accessibilityLine.leadingAnchor.constraint(equalTo: leadingAnchor, constant: UKLeaderboardMetrics.horizontalPadding),
            accessibilityLine.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -UKLeaderboardMetrics.horizontalPadding),
            accessibilityLine.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            accessibilityLine.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            heightAnchor.constraint(greaterThanOrEqualToConstant: UKLeaderboardMetrics.minHeight),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKRankingRowView, _) in
            if let model = self.model { self.apply(model) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func accessibilityActivate() -> Bool {
        guard model?.opensSomething == true else { return false }
        return super.accessibilityActivate()
    }

    override func layoutSubviews() {
        fitValuesLine()
        super.layoutSubviews()
    }

    /// Fills the row.
    ///
    /// - Parameter model: The row's values.
    func apply(_ model: Model) {
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.rankingRowApply)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        self.model = model
        let stacked = UKFont.isAccessibilitySize(traitCollection)
        let hidesSongs = !model.showsSongsColumn
            || model.columns?.showsSongs == false && !stacked
        rankLabel.text = "#\(model.rank.formatted())"
        nameLabel.text = model.name
        nameLabel.font = UKFont.font(.body, weight: model.emphasized ? .bold : nil)
        nameWrapping.text = model.name
        nameWrapping.font = UKFont.font(.body, weight: model.emphasized ? .bold : nil)
        songsLabel.text = model.songs
        songsLabel.font = UKFont.font(.subheadline, weight: model.emphasized ? .bold : nil, monospacedDigit: true)
        ratingLabel.text = model.rating
        ratingLabel.font = UKFont.font(.body, weight: model.emphasized ? .bold : .semibold, monospacedDigit: true)
        bayesianLabel.text = model.bayesian
        bayesianLabel.isHidden = model.bayesian == nil
        rankSlot.template = model.columns?.rankLabel
        songsSlot.template = model.columns?.songsLabel
        ratingSlot.template = model.columns?.ratingLabel
        arrange(stacked: stacked, model: model, hidesSongs: hidesSongs)
        rankSlot.applyTemplate()
        songsSlot.applyTemplate()
        ratingSlot.applyTemplate()
        // Accessibility.
        accessibilityIdentifier = model.identifier
        accessibilityTraits = model.opensSomething ? .button : .staticText
        let shownSongs = hidesSongs ? nil : model.spokenSongs
        accessibilityLabel = model.spokenOverride ?? [
            "#\(model.rank.formatted())", model.name, shownSongs, model.rating, model.bayesian,
        ].compactMap { $0 }.joined(separator: ", ")
        accessibilityValue = model.showsSongsColumn && hidesSongs ? model.spokenSongs : nil
        accessibilityHint = model.hint
    }

    /// Updates the section's column plan without replacing the row or its action.
    ///
    /// - Parameter columns: The fitted columns for every row in the card.
    func applyColumns(_ columns: LeaderboardRowColumns?) {
        guard var model, model.columns != columns else { return }
        model.columns = columns
        apply(model)
    }

    private func arrange(stacked: Bool, model: Model, hidesSongs: Bool) {
        let next = Arrangement(
            stacked: stacked,
            hidesSongs: hidesSongs,
            showsChevron: model.showsSongsColumn && !stacked && model.showsChevron,
            reservesChevron: model.showsSongsColumn && !stacked && !model.showsChevron && model.columns != nil
        )
        line.isHidden = stacked
        accessibilityLine.isHidden = !stacked
        guard next != arrangement else { return }
        arrangement = next
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.rankingRowArrange)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        line.arrangedSubviews.forEach { line.removeArrangedSubview($0); $0.removeFromSuperview() }
        accessibilityLine.arrangedSubviews.forEach { accessibilityLine.removeArrangedSubview($0); $0.removeFromSuperview() }
        valuesLine.arrangedSubviews.forEach { valuesLine.removeArrangedSubview($0); $0.removeFromSuperview() }
        nameHolder.removeFromSuperview()
        nameWrapping.removeFromSuperview()
        if stacked {
            let head = UIStackView(arrangedSubviews: [rankSlot, nameWrapping])
            head.axis = .horizontal
            head.alignment = .firstBaseline
            head.spacing = 8
            if !hidesSongs {
                valuesLine.addArrangedSubview(songsSlot)
                valuesLine.addArrangedSubview(valuesGap)
            }
            valuesLine.addArrangedSubview(ratingSlot)
            accessibilityLine.addArrangedSubview(head)
            accessibilityLine.addArrangedSubview(valuesLine)
            // The AX row has no template columns: the slots shrink to their content.
            setNeedsLayout()
        } else {
            valuesLine.axis = .horizontal
            valuesLine.spacing = 8
            valuesLine.alignment = .firstBaseline
            valuesGap.isHidden = false
            ratingColumn.alignment = .trailing
            ratingLabel.textAlignment = .right
            bayesianLabel.textAlignment = .right
            songsLabel.textAlignment = .right
            line.addArrangedSubview(rankSlot)
            line.addArrangedSubview(nameHolder)
            if !hidesSongs { line.addArrangedSubview(songsSlot) }
            line.addArrangedSubview(ratingSlot)
            if next.showsChevron || next.reservesChevron {
                // A hidden arranged subview collapses out of a stack, so reserve this slot
                // with opacity when an aligned read-only row has no destination.
                chevron.isHidden = false
                chevron.alpha = next.showsChevron ? 1 : 0
                chevron.isAccessibilityElement = false
                chevron.accessibilityElementsHidden = true
                line.addArrangedSubview(chevron)
            }
        }
        rankSlot.applyTemplate()
        songsSlot.applyTemplate()
        ratingSlot.applyTemplate()
        fitValuesLine()
    }

    /// The one-line values' spacing; the fit measures with it in both axes so it cannot
    /// flip-flop with the stacked spacing.
    private static let valuesSpacing: CGFloat = 8

    /// At accessibility sizes, songs and the value share a line when it fits; otherwise they
    /// stack and the value may scale down to half rather than run past the row, as
    /// ``AccountRankingRow``'s `ViewThatFits` does (Compete at AX5, #710).
    private func fitValuesLine() {
        let stacked = !accessibilityLine.isHidden
        let available = bounds.width - UKLeaderboardMetrics.horizontalPadding * 2
        let shares = !stacked || available <= 0 || {
            songsSlot.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
                + Self.valuesSpacing * 2 + 8
                + ratingColumn.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width <= available
        }()
        let axis: NSLayoutConstraint.Axis = shares ? .horizontal : .vertical
        guard valuesLine.axis != axis || valuesGap.isHidden == shares else { return }
        valuesLine.axis = axis
        valuesLine.alignment = shares ? .firstBaseline : .leading
        valuesLine.spacing = shares ? Self.valuesSpacing : 2
        valuesGap.isHidden = !shares
        ratingColumn.alignment = shares ? .trailing : .leading
        let resistance: UILayoutPriority = shares ? .required : .defaultHigh
        ratingLabel.setContentCompressionResistancePriority(resistance, for: .horizontal)
        bayesianLabel.setContentCompressionResistancePriority(resistance, for: .horizontal)
        invalidateIntrinsicContentSize()
    }

    #if DEBUG
    /// The name font after the latest apply, for font/emphasis regressions.
    var debugNameFont: UIFont { nameLabel.font }
    /// The one-line name label used at standard text sizes.
    var debugNameLabel: UKRowLabel { nameLabel }
    /// The wrapping name label used by the accessibility stack.
    var debugWrappingNameLabel: UKLabel { nameWrapping }
    /// Whether the row currently uses its accessibility stack.
    var debugIsStacked: Bool { line.isHidden && !accessibilityLine.isHidden }
    /// The normal row's direct arranged views, in reading order.
    var debugLineViews: [UIView] { line.arrangedSubviews }
    /// The stacked row's direct arranged views, in reading order.
    var debugAccessibilityLineViews: [UIView] { accessibilityLine.arrangedSubviews }
    /// The rank slot's installed width constraint.
    var debugRankWidthConstraint: NSLayoutConstraint? { rankSlot.debugWidthConstraint }
    /// The rating slot's installed width constraint.
    var debugRatingWidthConstraint: NSLayoutConstraint? { ratingSlot.debugWidthConstraint }
    /// The value label used to verify fixed-column trailing alignment.
    var debugRatingLabel: UILabel { ratingLabel }
    /// The songs label used to verify fixed-column trailing alignment.
    var debugSongsLabel: UILabel { songsLabel }
    /// Whether the songs slot participates in the current one-line or stacked arrangement.
    var debugSongsSlotIsMounted: Bool { songsSlot.superview != nil }
    /// The disclosure view, including an opacity-reserved slot.
    var debugChevron: UIImageView { chevron }
    #endif
}
#endif
