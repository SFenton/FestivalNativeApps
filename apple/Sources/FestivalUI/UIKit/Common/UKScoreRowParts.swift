#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Accuracy badge

/// The score row's accuracy pill (the badge of ``SongLeaderboardEntryRow``): white text on
/// the graded 25 % tint, or the web's gold bold-italic text in a transparent pill with a
/// 2 pt gold outline skewed -8 degrees for a full combo. Compact sizes keep a fixed
/// column-width pill; accessibility sizes let it grow around its text. Spoken as
/// ``spoken`` (static text) with the identifier `fst.score.accuracy.<account>`.
final class UKAccuracyBadgeView: UIView {
    private static let bandWidth: CGFloat = 72
    private static let plainCornerRadius: CGFloat = 8
    private let label: UKLabel
    private var outline: CAShapeLayer?
    private var fill: CAShapeLayer?
    private var lastSkewedBounds: CGRect = .zero
    private var fullCombo: Bool
    private var currentTint: ScoreAccuracyTint?
    private let compact: Bool
    private let skewsAlways: Bool

    private var usesSkewedShape: Bool { fullCombo && (compact || skewsAlways) }

    /// Creates a badge.
    ///
    /// - Parameters:
    ///   - text: The visible text ("98%", or "FC" when a full combo has no accuracy).
    ///   - spoken: The VoiceOver label.
    ///   - tint: Graded fill colour (25 % opacity applied here), nil for a full combo.
    ///   - fullCombo: Draw the gold outline.
    ///   - compact: Fixed pill (standard sizes) instead of growing around the text.
    ///   - width: Compact pill width at the default size (scaled with Dynamic Type).
    ///   - fixedSize: A compact pill of exactly this unscaled size (Score History's 76 x 24).
    ///   - skewsAlways: Skew a full combo's outline even when the pill grows (Score History).
    ///   - wrapsAtAccessibilitySize: Allow a descriptive label to wrap in a growing pill.
    ///   - identifier: Accessibility identifier.
    init(
        text: String, spoken: String, tint: ScoreAccuracyTint?, fullCombo: Bool, compact: Bool, width: CGFloat = 72,
        fixedSize: CGSize? = nil, skewsAlways: Bool = false, wrapsAtAccessibilitySize: Bool = true, identifier: String?
    ) {
        self.fullCombo = fullCombo
        self.compact = compact
        self.skewsAlways = skewsAlways
        let singleLine = compact || !wrapsAtAccessibilitySize
        label = UKLabel(
            text, style: .body, color: fullCombo ? BrandUIColors.gold : BrandUIColors.textPrimary,
            lines: singleLine ? 1 : 0, alignment: singleLine ? .center : .natural,
            wrapsToLayoutWidth: !singleLine
        )
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerCurve = .continuous
        label.font = UKFont.font(.body, weight: fullCombo ? .bold : nil, italic: fullCombo)
        label.adjustsFontSizeToFitWidth = singleLine
        label.minimumScaleFactor = 0.8
        addSubview(label)
        let padding: CGFloat = compact ? 0 : 4
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding),
            label.topAnchor.constraint(equalTo: topAnchor, constant: padding),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padding),
        ])
        if compact {
            let side = fixedSize?.width ?? Self.scaledWidth(width)
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: side),
                heightAnchor.constraint(equalToConstant: fixedSize?.height ?? UKFont.scaled(24, relativeTo: .body)),
            ])
        } else {
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        applyContent(text: text, spoken: spoken, tint: tint, fullCombo: fullCombo, identifier: identifier)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) { (self: UKAccuracyBadgeView, _) in
            self.applyDecoration()
            self.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard usesSkewedShape else { return }
        guard bounds != lastSkewedBounds else { return }
        lastSkewedBounds = bounds
        let shape = GoldSkewBadgeShape(skewed: true)
        if let fill {
            fill.frame = bounds
            fill.path = shape.path(in: bounds).cgPath
        }
        if let outline {
            outline.frame = bounds
            outline.path = shape.inset(by: 1).path(in: bounds).cgPath
        }
    }

    /// The badge for a solo or history score: graded tint, gold full combo, or the
    /// full-combo-without-accuracy form.
    ///
    /// - Parameters:
    ///   - accuracy: Expanded accuracy (1,000,000 = 100 %), if the service sent one.
    ///   - fullCombo: Whether the row is a full combo.
    ///   - accessibilitySize: Accessibility text size (longer text, growing pill).
    ///   - identifier: Accessibility identifier.
    /// - Returns: The badge, or nil when there is neither accuracy nor a full combo.
    static func make(accuracy: Double?, fullCombo: Bool, accessibilitySize: Bool, identifier: String) -> UKAccuracyBadgeView? {
        guard let presentation = presentation(
            accuracy: accuracy, fullCombo: fullCombo, accessibilitySize: accessibilitySize
        ) else { return nil }
        return UKAccuracyBadgeView(
            text: presentation.text, spoken: presentation.spoken, tint: presentation.tint,
            fullCombo: presentation.fullCombo, compact: !accessibilitySize, width: 72, identifier: identifier
        )
    }

    /// Updates an existing accuracy badge without replacing its view or shape layers.
    ///
    /// - Parameters:
    ///   - accuracy: Expanded accuracy (1,000,000 = 100 %), if the service sent one.
    ///   - fullCombo: Whether the score is a full combo.
    ///   - accessibilitySize: Accessibility text size (longer text, growing pill).
    ///   - identifier: Accessibility identifier.
    /// - Returns: Whether the score still has an accuracy badge.
    @discardableResult
    func apply(accuracy: Double?, fullCombo: Bool, accessibilitySize: Bool, identifier: String) -> Bool {
        guard let presentation = Self.presentation(
            accuracy: accuracy, fullCombo: fullCombo, accessibilitySize: accessibilitySize
        ) else { return false }
        applyContent(
            text: presentation.text, spoken: presentation.spoken, tint: presentation.tint,
            fullCombo: presentation.fullCombo, identifier: identifier
        )
        setNeedsLayout()
        return true
    }

    /// Rebinds Score History's fixed badge while preserving its percentage-only paint.
    ///
    /// - Parameters:
    ///   - accuracy: Expanded accuracy (1,000,000 = 100 %).
    ///   - fullCombo: Whether the score is a full combo.
    func applyHistory(accuracy: Double, fullCombo: Bool) {
        let tint = try? ScoreFormatting.accuracyTint(accuracy)
        applyContent(
            text: "\(ScoreFormatting.accuracy(accuracy))%", spoken: "", tint: fullCombo ? nil : tint,
            fullCombo: fullCombo, identifier: nil
        )
        setNeedsLayout()
    }

    /// Draws just the percentage on a band card; the card speaks the full score description.
    ///
    /// - Parameters:
    ///   - accuracy: Expanded accuracy (1,000,000 = 100 %).
    ///   - fullCombo: Whether the band achieved a full combo.
    ///   - accessibilitySize: Whether the badge grows around its text.
    /// - Returns: The band's one-line accuracy badge.
    static func band(accuracy: Int, fullCombo: Bool, accessibilitySize: Bool) -> UKAccuracyBadgeView? {
        let value = Double(accuracy)
        guard let tint = try? ScoreFormatting.accuracyTint(value) else { return nil }
        let percent = "\(ScoreFormatting.accuracy(value))%"
        return UKAccuracyBadgeView(
            text: percent, spoken: percent, tint: fullCombo ? nil : tint, fullCombo: fullCombo,
            compact: !accessibilitySize, width: bandWidth, wrapsAtAccessibilitySize: false, identifier: nil
        )
    }

    /// Rebinds the band's percentage and full-combo treatment without changing its
    /// one-line band-card presentation.
    ///
    /// - Parameters:
    ///   - accuracy: Expanded accuracy (1,000,000 = 100 %).
    ///   - fullCombo: Whether the band achieved a full combo.
    /// - Returns: Whether the percentage is supported.
    @discardableResult
    func applyBand(accuracy: Int, fullCombo: Bool) -> Bool {
        let value = Double(accuracy)
        guard let tint = try? ScoreFormatting.accuracyTint(value) else { return false }
        let percent = "\(ScoreFormatting.accuracy(value))%"
        applyContent(
            text: percent, spoken: percent, tint: fullCombo ? nil : tint,
            fullCombo: fullCombo, identifier: nil
        )
        setNeedsLayout()
        return true
    }

    /// Space the compact band badge takes at the current Dynamic Type size.
    static var compactBandWidth: CGFloat { scaledWidth(bandWidth) }

    private static func scaledWidth(_ width: CGFloat) -> CGFloat {
        UKFont.scaled(width - 16, relativeTo: .body) + 16
    }

    private static func presentation(
        accuracy: Double?, fullCombo: Bool, accessibilitySize: Bool
    ) -> (text: String, spoken: String, tint: ScoreAccuracyTint?, fullCombo: Bool)? {
        if let value = accuracy {
            let percent = "\(ScoreFormatting.accuracy(value))%"
            let spoken = fullCombo ? "Full combo, accuracy \(percent)" : "Accuracy \(percent)"
            guard let tint = try? ScoreFormatting.accuracyTint(value) else { return nil }
            return (accessibilitySize ? spoken : percent, spoken, fullCombo ? nil : tint, fullCombo)
        }
        guard fullCombo else { return nil }
        return (
            accessibilitySize ? "Full combo" : "FC",
            "Full combo; accuracy unavailable", nil, true
        )
    }

    private func applyContent(
        text: String, spoken: String, tint: ScoreAccuracyTint?, fullCombo: Bool, identifier: String?
    ) {
        self.fullCombo = fullCombo
        self.currentTint = tint
        label.text = text
        label.font = UKFont.font(.body, weight: fullCombo ? .bold : nil, italic: fullCombo)
        label.textColor = fullCombo ? BrandUIColors.gold : BrandUIColors.textPrimary
        applyDecoration()
        isAccessibilityElement = true
        accessibilityLabel = spoken
        accessibilityTraits = .staticText
        accessibilityIdentifier = identifier
        label.accessibilityLabel = spoken
        label.accessibilityIdentifier = identifier
    }

    private func applyDecoration() {
        let tintColor = currentTint.map {
            UIColor(red: CGFloat($0.red) / 255, green: CGFloat($0.green) / 255, blue: CGFloat($0.blue) / 255, alpha: 0.25).cgColor
        }
        let strokeColor = fullCombo ? BrandUIColors.goldStroke.resolvedColor(with: traitCollection).cgColor : nil
        if usesSkewedShape {
            layer.backgroundColor = nil
            layer.cornerRadius = 0
            layer.borderWidth = 0
            layer.borderColor = nil
            if let tintColor {
                let shape = fill ?? makeShapeLayer(at: 0)
                fill = shape
                shape.fillColor = tintColor
                shape.isHidden = false
            } else {
                fill?.removeFromSuperlayer()
                fill = nil
            }
            let shape = outline ?? makeShapeLayer(at: fill == nil ? 0 : 1)
            outline = shape
            shape.fillColor = nil
            shape.strokeColor = strokeColor
            shape.lineWidth = 2
            shape.isHidden = false
            lastSkewedBounds = .zero
        } else {
            fill?.removeFromSuperlayer()
            fill = nil
            outline?.removeFromSuperlayer()
            outline = nil
            lastSkewedBounds = .zero
            layer.backgroundColor = tintColor
            layer.cornerRadius = Self.plainCornerRadius
            layer.borderWidth = fullCombo ? 2 : 0
            layer.borderColor = strokeColor
        }
    }

    private func makeShapeLayer(at index: UInt32) -> CAShapeLayer {
        let shape = CAShapeLayer()
        layer.insertSublayer(shape, at: index)
        return shape
    }
}

// MARK: - Band score footer

/// The shared footer of a song band preview and full-board row.
final class UKSongBandScoreFooterView: UIStackView {
    /// Inline when the section fits, split at standard sizes when it doesn't, and
    /// one value per line at accessibility sizes.
    enum Layout: Equatable {
        case inline, badgesBelow, accessibility
    }

    private struct StarShape: Equatable {
        var count: Int
        var gold: Bool
    }

    private struct Shape: Equatable {
        var layout: Layout
        var contentSize: UIContentSizeCategory
        var stars: StarShape?
        var accuracy: Bool
    }

    private struct Content {
        var rank: UKLabel
        var score: UKLabel
        var accuracy: UKAccuracyBadgeView?
    }

    static let cardInset: CGFloat = 12
    static let chevronGap: CGFloat = 8
    private static let itemSpacing: CGFloat = 8
    private var entry: SongBandLeaderboardEntry
    private var highlighted: Bool
    private var shape: Shape?
    private var content: Content?

    init(entry: SongBandLeaderboardEntry, highlighted: Bool, layout: Layout) {
        self.entry = entry
        self.highlighted = highlighted
        super.init(frame: .zero)
        apply(entry: entry, highlighted: highlighted, layout: layout, traits: UITraitCollection.current)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Fit every row to the section's narrowest card, including its chevron and insets.
    static func layout(
        for rows: [(entry: SongBandLeaderboardEntry, highlighted: Bool)], cardWidth: CGFloat, traits: UITraitCollection
    ) -> Layout {
        if UKFont.isAccessibilitySize(traits) { return .accessibility }
        guard cardWidth > 0 else { return .inline }
        var layout = Layout.inline
        traits.performAsCurrent {
            let available = cardWidth - cardInset * 2 - chevronGap - ukRowChevron().intrinsicContentSize.width
            let regular = UKFont.font(.body, monospacedDigit: true)
            let bold = UKFont.font(.body, weight: .bold, monospacedDigit: true)
            for (entry, highlighted) in rows {
                let rank = ("#\(entry.rank.formatted())" as NSString).size(withAttributes: [.font: highlighted ? bold : regular]).width
                let score = (entry.score.formatted() as NSString).size(withAttributes: [.font: regular]).width
                var needed = ceil(rank) + ceil(score) + itemSpacing * 2
                if entry.stars > 0 {
                    needed += UKStarRatingView.inlineWidth(stars: entry.stars, traits: traits) + itemSpacing
                }
                if entry.accuracy >= 0, (try? ScoreFormatting.accuracyTint(Double(entry.accuracy))) != nil {
                    needed += UKAccuracyBadgeView.compactBandWidth + itemSpacing
                }
                if needed > available {
                    layout = .badgesBelow
                    break
                }
            }
        }
        return layout
    }

    /// Updates the score, emphasis and appearance without replacing compatible values.
    ///
    /// - Parameters:
    ///   - entry: The replacement band score.
    ///   - highlighted: Whether the band is selected or focused.
    ///   - layout: The section's shared footer layout.
    ///   - traits: Traits that determine text sizing and appearance.
    func apply(
        entry: SongBandLeaderboardEntry, highlighted: Bool, layout: Layout, traits: UITraitCollection
    ) {
        self.entry = entry
        self.highlighted = highlighted
        let nextShape = Self.shape(entry: entry, layout: layout, traits: traits)
        traits.performAsCurrent {
            if shape != nextShape {
                rebuild(entry: entry, highlighted: highlighted, shape: nextShape)
            }
            bind(entry: entry, highlighted: highlighted)
        }
        setNeedsLayout()
    }

    /// Update the footer in place when the preview's width or text size changes.
    ///
    /// - Parameters:
    ///   - layout: The section's shared footer layout.
    ///   - traits: Traits that determine text sizing and appearance.
    func apply(_ layout: Layout, traits: UITraitCollection) {
        apply(entry: entry, highlighted: highlighted, layout: layout, traits: traits)
    }

    private static func shape(
        entry: SongBandLeaderboardEntry, layout: Layout, traits: UITraitCollection
    ) -> Shape {
        let stars: StarShape? = entry.stars > 0
            ? {
                let display = StarRating.display(stars: entry.stars, gold: false)
                return StarShape(count: display.count, gold: display.gold)
            }()
            : nil
        return Shape(
            layout: layout,
            contentSize: traits.preferredContentSizeCategory,
            stars: stars,
            accuracy: entry.accuracy >= 0 && (try? ScoreFormatting.accuracyTint(Double(entry.accuracy))) != nil
        )
    }

    private func rebuild(
        entry: SongBandLeaderboardEntry, highlighted: Bool, shape: Shape
    ) {
        arrangedSubviews.forEach {
            removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let rank = ukRowLabel(.body, weight: highlighted ? .bold : nil, monospaced: true)
        let score = ukRowLabel(.body, monospaced: true)
        var badges: [UIView] = []
        if shape.stars != nil {
            let view = UKStarRatingView(stars: entry.stars)
            badges.append(view)
        }
        var accuracy: UKAccuracyBadgeView?
        if shape.accuracy,
           let view = UKAccuracyBadgeView.band(
               accuracy: entry.accuracy, fullCombo: entry.isFullCombo,
               accessibilitySize: shape.layout == .accessibility
           ) {
            view.isAccessibilityElement = false
            accuracy = view
            badges.append(view)
        }
        axis = shape.layout == .inline ? .horizontal : .vertical
        alignment = shape.layout == .inline ? .center : (shape.layout == .accessibility ? .leading : .fill)
        spacing = shape.layout == .inline ? Self.itemSpacing : 6
        switch shape.layout {
        case .inline:
            ([rank, UIView(), score] + badges).forEach(addArrangedSubview)
        case .badgesBelow:
            addArrangedSubview(Self.line([rank, UIView(), score]))
            if !badges.isEmpty { addArrangedSubview(Self.line([UIView()] + badges)) }
        case .accessibility:
            ([rank, score] + badges).forEach(addArrangedSubview)
        }
        self.shape = shape
        content = Content(rank: rank, score: score, accuracy: accuracy)
    }

    private func bind(entry: SongBandLeaderboardEntry, highlighted: Bool) {
        guard let content else { return }
        content.rank.text = "#\(entry.rank.formatted())"
        content.rank.font = UKFont.font(.body, weight: highlighted ? .bold : nil, monospacedDigit: true)
        content.score.text = entry.score.formatted()
        if let accuracy = content.accuracy {
            _ = accuracy.applyBand(accuracy: entry.accuracy, fullCombo: entry.isFullCombo)
            accuracy.isAccessibilityElement = false
        }
    }

    private static func line(_ views: [UIView]) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.spacing = itemSpacing
        stack.alignment = .center
        return stack
    }
}

// MARK: - Band card contents

/// The shared member names, instrument icons, score footer and chevron drawn by
/// Song Detail's grouped band previews and the full song band board.
final class UKSongBandCardContentsView: UIView {
    static let iconSide: CGFloat = 22
    static let iconGap: CGFloat = 4
    static let columnGap: CGFloat = 8

    private struct MemberShape: Equatable {
        var wraps: Bool
        var count: Int
    }

    private struct MemberContent {
        var name: UKLeaderboardNameView
        var icons: UKInstrumentIconRow
    }

    private let outer = UIStackView()
    private let column = UIStackView()
    private let members = UIStackView()
    private let chevron = ukRowChevron()
    private var memberShape: MemberShape?
    private var memberContent: [MemberContent] = []
    private var footer: UKSongBandScoreFooterView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        outer.axis = .horizontal
        outer.spacing = UKSongBandScoreFooterView.chevronGap
        outer.alignment = .center
        outer.translatesAutoresizingMaskIntoConstraints = false
        column.axis = .vertical
        column.spacing = 8
        members.axis = .vertical
        members.spacing = 4
        column.addArrangedSubview(members)
        outer.addArrangedSubview(column)
        outer.addArrangedSubview(chevron)
        addSubview(outer)
        NSLayoutConstraint.activate([
            outer.leadingAnchor.constraint(
                equalTo: leadingAnchor, constant: UKSongBandScoreFooterView.cardInset
            ),
            outer.trailingAnchor.constraint(
                equalTo: trailingAnchor, constant: -UKSongBandScoreFooterView.cardInset
            ),
            outer.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            outer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            heightAnchor.constraint(greaterThanOrEqualToConstant: UKLeaderboardMetrics.minHeight),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Binds every visible and spoken card value, retaining compatible member and
    /// footer hierarchies.
    ///
    /// - Parameters:
    ///   - entry: The replacement band score.
    ///   - highlighted: Whether the band is selected or focused.
    ///   - wrapsMembers: Whether member names wrap at the current text size.
    ///   - footerLayout: The section's shared score-footer layout.
    ///   - traits: Traits that determine card text and appearance.
    func apply(
        entry: SongBandLeaderboardEntry, highlighted: Bool, wrapsMembers: Bool,
        footerLayout: UKSongBandScoreFooterView.Layout, traits: UITraitCollection, showsChevron: Bool = true
    ) {
        chevron.alpha = showsChevron ? 1 : 0
        traits.performAsCurrent {
            let accessibilitySize = UKFont.isAccessibilitySize(traits)
            let nextShape = MemberShape(
                wraps: accessibilitySize || wrapsMembers,
                count: entry.members.count
            )
            let resolvedFooterLayout = accessibilitySize
                ? UKSongBandScoreFooterView.Layout.accessibility
                : (footerLayout == .accessibility ? .inline : footerLayout)
            if memberShape != nextShape {
                rebuildMembers(entry: entry, highlighted: highlighted, shape: nextShape)
            } else {
                for (content, member) in zip(memberContent, entry.members) {
                    content.name.apply(name: member.resolvedName, emphasized: highlighted)
                    content.icons.setInstruments(member.chartedInstruments)
                }
            }
            if let footer {
                footer.apply(
                    entry: entry, highlighted: highlighted,
                    layout: resolvedFooterLayout, traits: traits
                )
            } else {
                let footer = UKSongBandScoreFooterView(
                    entry: entry, highlighted: highlighted, layout: resolvedFooterLayout
                )
                column.addArrangedSubview(footer)
                self.footer = footer
            }
        }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// The widest unwrapped member line plus the icons, chevron and card insets.
    ///
    /// - Parameter rows: The section's member rows.
    /// - Returns: The required one-line width, or nil without members.
    static func oneLineWidth(_ rows: [SongBandNameRow]) -> CGFloat? {
        let memberWidths = rows.flatMap { row in
            row.members.map { member in
                let count = CGFloat(member.chartedInstruments.count)
                let icons = count * iconSide + max(0, count - 1) * iconGap
                return UKLeaderboardNameView.oneLineWidth(
                    member.resolvedName, emphasized: row.emphasized
                ) + columnGap + icons
            }
        }
        let chevronWidth = ukRowChevron().intrinsicContentSize.width
        return memberWidths.max().map {
            $0 + UKSongBandScoreFooterView.cardInset * 2
                + UKSongBandScoreFooterView.chevronGap + chevronWidth
        }
    }

    private func rebuildMembers(
        entry: SongBandLeaderboardEntry, highlighted: Bool, shape: MemberShape
    ) {
        members.arrangedSubviews.forEach {
            members.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        memberContent = entry.members.map { member in
            let name = UKLeaderboardNameView(
                name: member.resolvedName, emphasized: highlighted, wraps: shape.wraps
            )
            let icons = UKInstrumentIconRow(
                instruments: member.chartedInstruments, side: Self.iconSide, spacing: Self.iconGap
            )
            icons.setContentHuggingPriority(.required, for: .horizontal)
            icons.setContentCompressionResistancePriority(.required, for: .horizontal)
            let line = UIStackView(arrangedSubviews: [name, icons])
            line.spacing = Self.columnGap
            line.alignment = .center
            members.addArrangedSubview(line)
            return MemberContent(name: name, icons: icons)
        }
        memberShape = shape
    }
}

// MARK: - Season pill

/// The season column's pill (``ScoreSeasonPill``): "S12" (or "Season 12" at accessibility
/// sizes), inverted for the current season. A nil season is an invisible slot of the
/// pill's width so the score column lines up (none at accessibility sizes).
final class UKSeasonPillView: UIView {
    private var label: UKLabel?

    /// Creates the pill.
    ///
    /// - Parameters:
    ///   - season: The season, or nil for the empty slot.
    ///   - current: Whether it is the catalogue's current season.
    ///   - accessibilitySize: Accessibility text size.
    ///   - traits: Host traits for the pill's fixed compact dimensions.
    init(season: Int?, current: Bool, accessibilitySize: Bool, traits: UITraitCollection? = nil) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let width = UKFont.scaled(44, relativeTo: .body, traits: traits)
        let height = UKFont.scaled(24, relativeTo: .body, traits: traits)
        guard let season else {
            isAccessibilityElement = false
            accessibilityElementsHidden = true
            if !accessibilitySize {
                NSLayoutConstraint.activate([
                    widthAnchor.constraint(equalToConstant: width),
                    heightAnchor.constraint(equalToConstant: height),
                ])
            } else {
                isHidden = true
            }
            return
        }
        let compact = !accessibilitySize
        let label = UKLabel(
            compact ? "S\(season)" : "Season \(season)", style: .body, weight: .semibold, monospacedDigit: true,
            color: current ? BrandUIColors.surfaceSubtle : BrandUIColors.textSecondary,
            lines: compact ? 1 : 0, alignment: .center
        )
        label.adjustsFontSizeToFitWidth = compact
        label.minimumScaleFactor = 0.8
        backgroundColor = current ? BrandUIColors.textSecondary : BrandUIColors.surfaceSubtle
        layer.cornerRadius = 6
        layer.borderWidth = 2
        layer.borderColor = (current ? BrandUIColors.surfaceSubtle : BrandUIColors.borderSubtle).cgColor
        addSubview(label)
        let padding: CGFloat = compact ? 0 : 4
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding),
            label.topAnchor.constraint(equalTo: topAnchor, constant: padding),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padding),
        ])
        if compact {
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: width),
                heightAnchor.constraint(equalToConstant: height),
            ])
        }
        self.label = label
        isAccessibilityElement = true
        accessibilityLabel = ScoreSeasonPill.spokenLabel(season: season, current: current)
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates the text and selected treatment when the season remains present.
    ///
    /// - Parameters:
    ///   - season: The row's season.
    ///   - current: Whether it is the catalogue's current season.
    ///   - accessibilitySize: Accessibility text size.
    func apply(season: Int, current: Bool, accessibilitySize: Bool) {
        guard let label else { return }
        label.text = accessibilitySize ? "Season \(season)" : "S\(season)"
        label.textColor = current ? BrandUIColors.surfaceSubtle : BrandUIColors.textSecondary
        backgroundColor = current ? BrandUIColors.textSecondary : BrandUIColors.surfaceSubtle
        layer.borderColor = (current ? BrandUIColors.surfaceSubtle : BrandUIColors.borderSubtle).cgColor
        accessibilityLabel = ScoreSeasonPill.spokenLabel(season: season, current: current)
    }
}

// MARK: - Purple action

/// The in-card "View Full Leaderboard" / "View All Scores" action (``PurpleActionLabel``):
/// a 12 pt-radius purple button, at least 48 pt tall including padding, white semibold title. Inside a card
/// it is the solid purple; the spoken name adds the card after the title
/// (``PurpleActionName``).
final class UKPurpleActionButton: UIControl {
    private let titleLabel: UKLabel
    private let offlineIcon = UIImageView(image: UIImage(systemName: "wifi.slash"))
    private var splitObservation: UKObservation?

    /// Called on a tap.
    var onTap: (() -> Void)?

    /// Creates the button.
    ///
    /// - Parameters:
    ///   - title: The visible title.
    ///   - card: What the action ends, spoken after the title.
    ///   - identifier: Accessibility identifier.
    ///   - onTap: Called on a tap.
    init(title: String, card: String?, identifier: String, onTap: (() -> Void)? = nil) {
        titleLabel = UKLabel(title, style: .body, weight: .semibold, alignment: .center)
        self.onTap = onTap
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = BrandUIColors.accentPurple
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        titleLabel.isUserInteractionEnabled = false
        offlineIcon.isHidden = true
        offlineIcon.tintColor = .white
        offlineIcon.isAccessibilityElement = false
        offlineIcon.setContentHuggingPriority(.required, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [offlineIcon, titleLabel])
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: PurpleActionMetrics.verticalPadding),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -PurpleActionMetrics.verticalPadding),
            heightAnchor.constraint(greaterThanOrEqualToConstant: PurpleActionMetrics.minimumHeight),
        ])
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = PurpleActionName.spoken(title, card: card)
        accessibilityIdentifier = identifier
        addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Creates an action that can stay selected beside its open split detail.
    ///
    /// - Parameters:
    ///   - title: The visible title.
    ///   - card: What the action ends, spoken after the title.
    ///   - identifier: Accessibility identifier.
    ///   - detail: The route to open.
    ///   - context: The navigator and observable shell for the originating page.
    convenience init(title: String, card: String?, identifier: String, detail: AppRoute, context: UKContext) {
        self.init(title: title, card: card, identifier: identifier) { [weak navigator = context.navigator] in
            navigator?.selectDetail(detail)
        }
        splitObservation = UKSplitSelection.bind(self, to: detail, in: context)
    }

    /// Updates the button's visible title, spoken card context and detail route in place.
    func update(title: String, card: String?, detail: AppRoute, context: UKContext) {
        titleLabel.text = title
        accessibilityLabel = PurpleActionName.spoken(title, card: card)
        onTap = { [weak navigator = context.navigator] in
            navigator?.selectDetail(detail)
        }
        splitObservation = UKSplitSelection.bind(self, to: detail, in: context)
    }

    /// Keep the offline action visible without permitting a dead-end navigation.
    func setOfflineDisabled(_ disabled: Bool, title: String, card: String?, hint: String?) {
        titleLabel.text = title
        offlineIcon.isHidden = !disabled
        isEnabled = !disabled
        backgroundColor = disabled ? UIColor(red: 0x4B / 255.0, green: 0x2E / 255.0, blue: 0x7A / 255.0, alpha: 1) : BrandUIColors.accentPurple
        titleLabel.textColor = .white
        titleLabel.alpha = 1
        offlineIcon.alpha = 1
        alpha = 1
        accessibilityTraits = disabled ? [.button, .notEnabled] : .button
        accessibilityLabel = PurpleActionName.spoken(title, card: card)
        accessibilityHint = hint
    }

    override var isHighlighted: Bool {
        didSet { alpha = isEnabled && isHighlighted ? 0.7 : 1 }
    }
}

// MARK: - Split selection

@MainActor
enum UKSplitSelection {
    /// Every bound control, weakly held, so a reflowing page can find its selected one.
    private static let bound = NSHashTable<UIControl>.weakObjects()

    /// Scrolls `scrollView` so its selected split control sits in the visible area.
    ///
    /// - Parameter scrollView: The page's scroll view after a reflow.
    static func revealSelected(in scrollView: UIScrollView) {
        guard let control = bound.allObjects.first(where: {
            $0.isSelected && $0.window != nil && $0.isDescendant(of: scrollView)
        }) else { return }
        let rect = control.convert(control.bounds, to: scrollView)
        let inset = scrollView.adjustedContentInset
        let visible = scrollView.bounds.inset(by: inset)
        guard !visible.contains(rect) else { return }
        let minY = -inset.top
        let maxY = max(minY, scrollView.contentSize.height + inset.bottom - scrollView.bounds.height)
        let y = rect.midY - inset.top - visible.height / 2
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: min(max(y, minY), maxY)), animated: false)
    }

    /// Exposes the selected accessibility state while its exact route is open in the
    /// current section's split. Selection has no visual marker.
    ///
    /// - Parameters:
    ///   - control: The accessible leading-pane control.
    ///   - route: The detail it opens.
    ///   - context: The originating page and its observable shell.
    /// - Returns: The binding, retained by the control.
    static func bind(
        _ control: UIControl, to route: AppRoute, in context: UKContext
    ) -> UKObservation {
        bound.add(control)
        return UKObservation { [weak control, weak shell = context.shell, section = context.section] in
            guard let control, let shell else { return }
            let selected = shell.selectedSection == section && shell.splitSelection == route
            if selected, !control.isSelected {
                var view = control.superview
                while let candidate = view, !(candidate is UKControlScrollView) { view = candidate.superview }
                (view as? UKControlScrollView)?.keepSelectionVisible()
            }
            control.isSelected = selected
            if selected { control.accessibilityTraits.insert(.selected) }
            else { control.accessibilityTraits.remove(.selected) }
        }
    }
}

// MARK: - Name label

/// A leaderboard row's name (``LeaderboardNameText``): one line with a tail ellipsis
/// when it does not fit; wrapping in full at accessibility sizes or when `stacked`.
/// Bold for the selected player's row. Static text.
final class UKLeaderboardNameView: UIView {
    private let content: UILabel

    /// The preferred body font keeps the same optical spacing as SwiftUI's row names.
    /// The fit probe and both presentations use it, including for the selected name.
    ///
    /// - Parameter emphasized: Whether the name uses the bold body font.
    /// - Parameters:
    ///   - emphasized: Whether the name uses the bold body font.
    ///   - traits: Explicit host traits, or the current traits.
    /// - Returns: The name's font at the selected Dynamic Type size.
    static func nameFont(emphasized: Bool, traits: UITraitCollection? = nil) -> UIFont {
        guard let traits else { return UKFont.preferredFont(.body, bold: emphasized) }
        let preferred = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        guard emphasized,
              let descriptor = preferred.fontDescriptor.withSymbolicTraits(.traitBold) else {
            return preferred
        }
        return UIFont(descriptor: descriptor, size: 0)
    }

    /// The natural width of the name as this view draws it before scrolling or wrapping.
    static func oneLineWidth(
        _ name: String, emphasized: Bool, traits: UITraitCollection? = nil
    ) -> CGFloat {
        let font = nameFont(emphasized: emphasized, traits: traits)
        return ceil((name as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Creates the name.
    ///
    /// - Parameters:
    ///   - name: Display name.
    ///   - emphasized: Bold (the selected player's own row or band).
    ///   - wraps: Wrap in full instead of scrolling.
    init(name: String, emphasized: Bool, wraps: Bool) {
        let font = UKLeaderboardNameView.nameFont(emphasized: emphasized)
        let content: UILabel
        if wraps {
            let label = UKLabel(name, wrapsToLayoutWidth: true)
            label.font = font
            content = label
        } else {
            let label = UKRowLabel(name, font: font)
            content = label
        }
        self.content = content
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        // A wrapping label must measure the assigned column width, not its natural line width.
        let trailing = wraps
            ? content.trailingAnchor.constraint(equalTo: trailingAnchor)
            : content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor), trailing,
            content.topAnchor.constraint(equalTo: topAnchor), content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        content.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        isAccessibilityElement = true
        accessibilityLabel = name
        accessibilityTraits = .staticText
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates the displayed and spoken name while retaining its column hierarchy.
    ///
    /// - Parameters:
    ///   - name: The complete display name.
    ///   - emphasized: Whether the selected player's name is bold.
    func apply(name: String, emphasized: Bool) {
        content.text = name
        content.font = Self.nameFont(emphasized: emphasized)
        content.accessibilityLabel = name
        accessibilityLabel = name
    }
}

// MARK: - Entry row

/// One solo score row as Song Detail's top-ten cards and the Solo chart draw it
/// (``SongLeaderboardEntryRow`` plus the preview row's chrome): rank, name, optional season
/// pill, score and accuracy badge in the section's shared columns, a drill-down chevron,
/// 12 pt side padding and a 48 pt minimum height. The selected player's row is the flat
/// purple band (``RankingRowSurface/playerFill``) with bold rank and name.
///
/// With a `route` the whole row is one button (rank, name, score and accuracy spoken
/// together); without one it is plain text whose parts are separate elements.
final class UKSongLeaderboardEntryRowView: UIButton {
    private struct Layout: Equatable {
        var columns: LeaderboardRowColumns?
        var contentSize: UIContentSizeCategory
        var chevron: Bool?
        var separateParts: Bool
        var horizontalPadding: CGFloat
        var starsAfterScore: Bool
        var probeNameWidth: CGFloat?
        var seasonPresent: Bool
        var starCount: Int?
        var starGold: Bool?
        var accuracyPresent: Bool
    }

    private struct Content {
        var rank: UKLabel
        var name: UKLeaderboardNameView
        var season: UKSeasonPillView?
        var score: UKLabel
        var stars: UKStarRatingView?
        var accuracy: UKAccuracyBadgeView?
    }

    /// Called when a row with a route is tapped.
    var onTap: (() -> Void)?

    private var layout: Layout?
    private var content: Content?
    private var isPlayerRow = false
    private var passesTouches = false

    /// Creates a row.
    ///
    /// - Parameters:
    ///   - entry: The board row.
    ///   - isPlayer: The selected player's own row.
    ///   - columns: The section's fitted columns (rank / score templates, season).
    ///   - currentSeason: The catalogue's current season.
    ///   - chevron: nil for no chevron column; false keeps its width invisible; true draws it.
    ///   - hint: Spoken hint for a row with a route.
    ///   - separateParts: Keep rank, name, season, score and accuracy separate VoiceOver elements even with a chevron (the song boards' rows, whose tap belongs to the list cell).
    ///   - horizontalPadding: Side padding (12 in Song Detail's cards, 14 on the song boards).
    ///   - starsAfterScore: Draw the band footer's stars if the columns show them.
    ///   - probeNameWidth: Width of the widest unwrapped name, only for an offscreen sizing row.
    init(
        entry: LeaderboardEntry, isPlayer: Bool, columns: LeaderboardRowColumns?, currentSeason: Int?,
        chevron: Bool?, hint: String? = nil, separateParts: Bool = false, horizontalPadding: CGFloat = 12,
        starsAfterScore: Bool = false, probeNameWidth: CGFloat? = nil
    ) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let accessibilitySize = UKFont.isAccessibilitySize(UITraitCollection.current)
        let stacksName = columns?.stacksName == true && !accessibilitySize && probeNameWidth == nil
        let name = SongLeaderboardEntryRow.displayName(entry)
        let rankText = SongLeaderboardEntryRow.spokenRank(entry.rank, isPlayer: isPlayer)

        let rank = UKLabel("#\(entry.rank.formatted())", style: .body, weight: isPlayer ? .bold : nil, monospacedDigit: true, lines: 1)
        rank.accessibilityLabel = rankText
        let rankSlot = UKLeaderboardColumnSlot(template: columns?.rankLabel, content: rank)
        let nameView = UKLeaderboardNameView(name: name, emphasized: isPlayer, wraps: accessibilitySize || stacksName)
        if let probeNameWidth {
            nameView.widthAnchor.constraint(equalToConstant: probeNameWidth).isActive = true
        }
        rankSlot.setContentHuggingPriority(.required, for: .horizontal)
        rankSlot.setContentCompressionResistancePriority(.required, for: .horizontal)
        nameView.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)

        var values: [UIView] = []
        var spokenParts = [rankText, name]
        var seasonView: UKSeasonPillView?
        let season = entry.season.flatMap { $0 > 0 ? $0 : nil }
        if columns?.showsSeason == true {
            let pill = UKSeasonPillView(season: season, current: season != nil && season == currentSeason, accessibilitySize: accessibilitySize)
            values.append(pill)
            seasonView = pill
            if let season { spokenParts.append(ScoreSeasonPill.spokenLabel(season: season, current: season == currentSeason)) }
        }
        let score = UKLabel(entry.score.formatted(), style: .body, monospacedDigit: true, lines: 1, alignment: .right)
        score.setContentCompressionResistancePriority(.required, for: .horizontal)
        let scoreSlot = UKLeaderboardColumnSlot(template: columns?.scoreLabel, content: score)
        scoreSlot.setContentHuggingPriority(.required, for: .horizontal)
        values.append(scoreSlot)
        spokenParts.append(entry.score.formatted())
        var starView: UKStarRatingView?
        if starsAfterScore, columns?.showsStars == true, let stars = entry.stars, stars > 0 {
            let rating = UKStarRatingView(stars: stars)
            values.append(rating)
            if let label = rating.accessibilityLabel { spokenParts.append(label) }
            starView = rating
        }
        var accuracyView: UKAccuracyBadgeView?
        if columns?.showsAccuracy != false {
            if let badge = UKAccuracyBadgeView.make(
                accuracy: entry.accuracy, fullCombo: entry.isFullCombo == true, accessibilitySize: accessibilitySize,
                identifier: "fst.score.accuracy.\(entry.accountId)"
            ) {
                values.append(badge)
                spokenParts.append(badge.accessibilityLabel ?? "")
                accuracyView = badge
            } else if !accessibilitySize {
                let placeholder = UIView()
                placeholder.translatesAutoresizingMaskIntoConstraints = false
                placeholder.isAccessibilityElement = false
                NSLayoutConstraint.activate([
                    placeholder.widthAnchor.constraint(equalToConstant: UKFont.scaled(56, relativeTo: .body) + 16),
                    placeholder.heightAnchor.constraint(equalToConstant: UKFont.scaled(24, relativeTo: .body)),
                ])
                values.append(placeholder)
            }
        }

        let line = UIStackView()
        line.isUserInteractionEnabled = false
        line.translatesAutoresizingMaskIntoConstraints = false
        if accessibilitySize {
            line.axis = .vertical
            line.alignment = .leading
            line.spacing = 8
            let head = UIStackView(arrangedSubviews: [rankSlot, nameView])
            head.spacing = 8
            head.alignment = .center
            let tail = UIStackView(arrangedSubviews: values)
            tail.axis = .vertical
            tail.alignment = .leading
            tail.spacing = 8
            line.addArrangedSubview(head)
            line.addArrangedSubview(tail)
        } else if stacksName {
            line.axis = .vertical
            line.spacing = SongLeaderboardEntryRow.stackedLineSpacing
            let tail = UIStackView(arrangedSubviews: [rankSlot, UIView()] + values)
            tail.alignment = .center
            tail.spacing = 8
            line.addArrangedSubview(nameView)
            line.addArrangedSubview(tail)
        } else {
            line.axis = .horizontal
            line.alignment = .center
            line.spacing = 8
            for view in [rankSlot, nameView] + values { line.addArrangedSubview(view) }
        }

        let outer = UIStackView(arrangedSubviews: [line])
        outer.isUserInteractionEnabled = false
        outer.spacing = 8
        outer.alignment = .center
        outer.translatesAutoresizingMaskIntoConstraints = false
        if let chevron {
            let image = UIImageView(image: UIImage(systemName: "chevron.forward"))
            image.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.footnote, weight: .semibold))
            image.tintColor = BrandUIColors.textMuted
            image.alpha = chevron ? 1 : 0
            image.isAccessibilityElement = false
            image.setContentHuggingPriority(.required, for: .horizontal)
            image.setContentCompressionResistancePriority(.required, for: .horizontal)
            outer.addArrangedSubview(image)
        }
        addSubview(outer)
        let vertical = stacksName ? SongLeaderboardEntryRow.stackedVerticalPadding : (accessibilitySize ? 8 : 0)
        NSLayoutConstraint.activate([
            outer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding),
            outer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPadding),
            outer.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
            outer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
            heightAnchor.constraint(greaterThanOrEqualToConstant: LeaderboardRowMetrics.minHeight),
        ])
        addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
        // A row with a destination is one button; an anonymous row's parts stay separate.
        if chevron == true, !separateParts {
            // The parts are not elements of their own (VoiceOver reads the button), but XCUITest
            // lists a button's text-bearing subviews as its static-text children, as it does
            // for the SwiftUI row's `Text`s.
            for part in [rank, nameView, score] + values.compactMap({ $0 as? UKAccuracyBadgeView }) + values.compactMap({ $0 as? UKSeasonPillView }) as [UIView] {
                part.isAccessibilityElement = false
            }
            isAccessibilityElement = true
            accessibilityTraits = .button
        } else {
            // Touches fall through to the list cell (`hitTest`), but the group itself stays
            // enabled and named for assistive tech: disabling interaction marked it not enabled (#710).
            passesTouches = true
            isAccessibilityElement = false
            line.isUserInteractionEnabled = false
            if separateParts { accessibilityLabel = spokenParts.joined(separator: ", ") }
            if stacksName { accessibilityElements = [rank, nameView] + values.map { $0 === scoreSlot ? score : $0 } }
        }
        if chevron == true {
            accessibilityLabel = spokenParts.joined(separator: ", ")
            accessibilityHint = hint
        }
        layout = Self.makeLayout(
            entry: entry, columns: columns, chevron: chevron, separateParts: separateParts,
            horizontalPadding: horizontalPadding, starsAfterScore: starsAfterScore, probeNameWidth: probeNameWidth
        )
        content = Content(
            rank: rank, name: nameView, season: seasonView, score: score,
            stars: starView, accuracy: accuracyView
        )
        applySurface(isPlayer: isPlayer)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        passesTouches ? nil : super.hitTest(point, with: event)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet {
            applyHighlight()
        }
    }

    /// Updates this row when a new model has the same hierarchy, columns and traits.
    ///
    /// - Parameters:
    ///   - entry: The replacement board row.
    ///   - isPlayer: The selected player's own row.
    ///   - columns: The section's fitted columns.
    ///   - currentSeason: The catalogue's current season.
    ///   - chevron: nil for no chevron column; false keeps its width invisible; true draws it.
    ///   - hint: Spoken hint for a row with a route.
    ///   - separateParts: Keep the row's values as separate VoiceOver elements.
    ///   - horizontalPadding: Side padding.
    ///   - starsAfterScore: Draw stars if the columns show them.
    ///   - probeNameWidth: Offscreen sizing-row name width.
    /// - Returns: Whether the existing hierarchy could be reused.
    @discardableResult
    func updateIfCompatible(
        entry: LeaderboardEntry, isPlayer: Bool, columns: LeaderboardRowColumns?, currentSeason: Int?,
        chevron: Bool?, hint: String? = nil, separateParts: Bool = false, horizontalPadding: CGFloat = 12,
        starsAfterScore: Bool = false, probeNameWidth: CGFloat? = nil
    ) -> Bool {
        let next = Self.makeLayout(
            entry: entry, columns: columns, chevron: chevron, separateParts: separateParts,
            horizontalPadding: horizontalPadding, starsAfterScore: starsAfterScore, probeNameWidth: probeNameWidth
        )
        guard let content, layout == next else { return false }
        let accessibilitySize = UKFont.isAccessibilitySize(UITraitCollection.current)
        let name = SongLeaderboardEntryRow.displayName(entry)
        let rankText = SongLeaderboardEntryRow.spokenRank(entry.rank, isPlayer: isPlayer)
        content.rank.text = "#\(entry.rank.formatted())"
        content.rank.font = UKFont.font(.body, weight: isPlayer ? .bold : nil, monospacedDigit: true)
        content.rank.accessibilityLabel = rankText
        content.name.apply(name: name, emphasized: isPlayer)
        var spokenParts = [rankText, name]

        let season = entry.season.flatMap { $0 > 0 ? $0 : nil }
        if let season, let pill = content.season {
            pill.apply(season: season, current: season == currentSeason, accessibilitySize: accessibilitySize)
            spokenParts.append(ScoreSeasonPill.spokenLabel(season: season, current: season == currentSeason))
        }

        content.score.text = entry.score.formatted()
        spokenParts.append(entry.score.formatted())
        if let label = content.stars?.accessibilityLabel {
            spokenParts.append(label)
        }
        if let accuracy = content.accuracy {
            guard accuracy.apply(
                accuracy: entry.accuracy, fullCombo: entry.isFullCombo == true,
                accessibilitySize: accessibilitySize, identifier: "fst.score.accuracy.\(entry.accountId)"
            ) else { return false }
            spokenParts.append(accuracy.accessibilityLabel ?? "")
        }
        if chevron == true {
            accessibilityLabel = spokenParts.joined(separator: ", ")
            accessibilityHint = hint
        }
        applySurface(isPlayer: isPlayer)
        setNeedsLayout()
        return true
    }

    private static func makeLayout(
        entry: LeaderboardEntry, columns: LeaderboardRowColumns?, chevron: Bool?, separateParts: Bool,
        horizontalPadding: CGFloat, starsAfterScore: Bool, probeNameWidth: CGFloat?
    ) -> Layout {
        let stars = starsAfterScore && columns?.showsStars == true
            ? entry.stars.flatMap { $0 > 0 ? $0 : nil }
            : nil
        let display = stars.map { StarRating.display(stars: $0, gold: false) }
        let accuracyPresent = columns?.showsAccuracy != false
            && (entry.accuracy.map { (try? ScoreFormatting.accuracyTint($0)) != nil } ?? (entry.isFullCombo == true))
        return Layout(
            columns: columns, contentSize: UITraitCollection.current.preferredContentSizeCategory,
            chevron: chevron, separateParts: separateParts, horizontalPadding: horizontalPadding,
            starsAfterScore: starsAfterScore, probeNameWidth: probeNameWidth,
            seasonPresent: columns?.showsSeason == true
                && entry.season.flatMap { $0 > 0 ? $0 : nil } != nil,
            starCount: display?.count, starGold: display?.gold, accuracyPresent: accuracyPresent
        )
    }

    /// Measures the real row's widest one-line name and shared numeric columns.
    ///
    /// - Parameters:
    ///   - entry: A row carrying the section's visible optional columns.
    ///   - columns: The section's fitted columns before a possible name-stack decision.
    ///   - names: Every name the section can draw, including a pinned row.
    ///   - currentSeason: The catalogue's current season.
    ///   - chevron: The row's chevron mode.
    ///   - horizontalPadding: Side padding for the row.
    ///   - starsAfterScore: Whether the row draws stars after its score.
    ///   - traits: The host's current traits.
    /// - Returns: The one-line width the complete row needs without truncation.
    static func oneLineWidth(
        entry: LeaderboardEntry, columns: LeaderboardRowColumns, names: [RankingRowName],
        currentSeason: Int?, chevron: Bool?, horizontalPadding: CGFloat,
        starsAfterScore: Bool = false, traits: UITraitCollection
    ) -> CGFloat {
        var width: CGFloat = 0
        traits.performAsCurrent {
            let nameWidth = names.map {
                UKLeaderboardNameView.oneLineWidth(
                    $0.name, emphasized: $0.emphasized, traits: traits
                )
            }.max() ?? 0
            var oneLineColumns = columns
            oneLineColumns.stacksName = false
            let row = UKSongLeaderboardEntryRowView(
                entry: entry, isPlayer: false, columns: oneLineColumns,
                currentSeason: currentSeason, chevron: chevron,
                horizontalPadding: horizontalPadding, starsAfterScore: starsAfterScore,
                probeNameWidth: nameWidth
            )
            row.traitOverrides.preferredContentSizeCategory =
                traits.preferredContentSizeCategory
            row.updateTraitsIfNeeded()
            width = row.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        }
        return width
    }

    /// Measures the numeric line of a stacked row, excluding the full name width.
    ///
    /// - Parameters:
    ///   - entry: A row carrying the section's visible optional columns.
    ///   - columns: The section's fitted columns with `stacksName` enabled.
    ///   - currentSeason: The catalogue's current season.
    ///   - horizontalPadding: Side padding for the row.
    ///   - traits: The host's current traits.
    /// - Returns: The width the rank, score and optional accuracy line needs.
    static func stackedNumericLineWidth(
        entry: LeaderboardEntry, columns: LeaderboardRowColumns,
        currentSeason: Int?, horizontalPadding: CGFloat, traits: UITraitCollection
    ) -> CGFloat {
        var width: CGFloat = 0
        traits.performAsCurrent {
            var stackedColumns = columns
            stackedColumns.stacksName = true
            let row = UKSongLeaderboardEntryRowView(
                entry: entry, isPlayer: false, columns: stackedColumns,
                currentSeason: currentSeason, chevron: false,
                horizontalPadding: horizontalPadding, probeNameWidth: 0
            )
            row.traitOverrides.preferredContentSizeCategory =
                traits.preferredContentSizeCategory
            row.updateTraitsIfNeeded()
            width = row.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        }
        return width
    }

    private func applySurface(isPlayer: Bool) {
        isPlayerRow = isPlayer
        applyHighlight()
    }

    private func applyHighlight() {
        if isPlayerRow {
            backgroundColor = UIColor(red: 75 / 255, green: 15 / 255, blue: 99 / 255, alpha: 0.75)
            alpha = isHighlighted ? 0.8 : 1
        } else {
            alpha = 1
            backgroundColor = isHighlighted ? UIColor.white.withAlphaComponent(0.1) : .clear
        }
    }
}
#endif
