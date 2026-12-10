#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// One score beneath the Score History chart (``ScoreHistoryListRow``): date, optional
/// season pill, score and the accuracy badge, the best score purple and bold. A flat entry
/// inside the song page's group card (the best one a purple band), or its own card for the
/// tapped bar's detail row. Read-only text: one static-text element.
///
/// At accessibility sizes the date, season, score and accuracy stack. Compatible values
/// rebind this hierarchy in place; a changed content shape is rebuilt by the caller.
final class UKScoreHistoryRowView: UIView {
    /// The date presentation used by the row.
    enum DateStyle: Equatable {
        /// Device-localized abbreviated month, day and year.
        case medium
        /// The production chart's compact `M/D/YY` date.
        case chart
    }

    /// The width-aware date treatment for a first-run detail row.
    struct DemoDatePresentation: Equatable {
        let dateStyle: DateStyle
        let reflows: Bool
    }

    private enum SeasonShape: Equatable {
        case none, pill, emptySlot
    }

    private enum AccuracyShape: Equatable {
        case none, badge, emptySlot
    }

    private enum Surface: Equatable {
        case grouped, card, highlighted
    }

    private struct Shape: Equatable {
        var sizeCategory: UIContentSizeCategory
        var accessibilitySize: Bool { sizeCategory.isAccessibilityCategory }
        var surface: Surface
        var season: SeasonShape
        var accuracy: AccuracyShape
        var scoreTemplate: String?
        var dateStyle: DateStyle
        var reflows: Bool
    }

    private struct Content {
        var date: UKLabel
        var score: UKLabel
        var season: UKSeasonPillView?
        var accuracy: UKAccuracyBadgeView?
    }

    private var shape: Shape?
    private var content: Content?

    /// Creates a row.
    ///
    /// - Parameters:
    ///   - entry: The history row.
    ///   - isBest: The list's best score.
    ///   - seasonColumn: Show the season pill before the score.
    ///   - currentSeason: The catalogue's current season, whose pill is inverted.
    ///   - grouped: Inside the Score History group card (no card of its own).
    ///   - scoreTemplate: The list's widest score, so scores line up (``LeaderboardRowColumns/scoreLabel``).
    ///   - dateStyle: The date format to draw.
    ///   - reflows: Stack the date above a complete score/accuracy line.
    ///   - traits: Traits that determine Dynamic Type shape.
    init(
        entry: ScoreHistoryEntry, isBest: Bool, seasonColumn: Bool, currentSeason: Int?,
        grouped: Bool, scoreTemplate: String?, dateStyle: DateStyle = .medium,
        reflows: Bool = false, traits: UITraitCollection = .current
    ) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        traits.performAsCurrent {
            rebuild(
                Model(
                    entry: entry, isBest: isBest, seasonColumn: seasonColumn,
                    currentSeason: currentSeason, grouped: grouped,
                    scoreTemplate: scoreTemplate, dateStyle: dateStyle, reflows: reflows
                ),
                traits: traits
            )
        }
    }

    /// Rebinds this row when the replacement keeps the same hierarchy and presentation.
    ///
    /// - Parameters:
    ///   - entry: The history row.
    ///   - isBest: The list's best score.
    ///   - seasonColumn: Show the season pill before the score.
    ///   - currentSeason: The catalogue's current season, whose pill is inverted.
    ///   - grouped: Inside the Score History group card.
    ///   - scoreTemplate: The list's widest score.
    ///   - dateStyle: The date format to draw.
    ///   - reflows: Stack the date above a complete score/accuracy line.
    ///   - traits: The host's current traits when it is rebinding during a trait change.
    /// - Returns: Whether the existing hierarchy was compatible.
    @discardableResult
    func updateIfCompatible(
        entry: ScoreHistoryEntry, isBest: Bool, seasonColumn: Bool, currentSeason: Int?,
        grouped: Bool, scoreTemplate: String?, dateStyle: DateStyle = .medium,
        reflows: Bool = false, traits: UITraitCollection? = nil
    ) -> Bool {
        let model = Model(
            entry: entry, isBest: isBest, seasonColumn: seasonColumn,
            currentSeason: currentSeason, grouped: grouped,
            scoreTemplate: scoreTemplate, dateStyle: dateStyle, reflows: reflows
        )
        let traits = traits ?? traitCollection
        let next = Self.shape(model, traits: traits)
        guard shape == next, let content else { return false }
        traits.performAsCurrent {
            bind(model, content: content, shape: next)
        }
        setNeedsLayout()
        return true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Whether the row uses its explicit complete-content reflow shape.
    var demoUsesReflow: Bool { shape?.reflows == true }

    private struct Model {
        var entry: ScoreHistoryEntry
        var isBest: Bool
        var seasonColumn: Bool
        var currentSeason: Int?
        var grouped: Bool
        var scoreTemplate: String?
        var dateStyle: DateStyle
        var reflows: Bool
    }

    private static func season(_ entry: ScoreHistoryEntry, in model: Model) -> Int? {
        model.seasonColumn ? entry.season.flatMap { $0 > 0 ? $0 : nil } : nil
    }

    private static func shape(_ model: Model, traits: UITraitCollection) -> Shape {
        let accessibilitySize = UKFont.isAccessibilitySize(traits)
        let season = Self.season(model.entry, in: model)
        let seasonShape: SeasonShape = if accessibilitySize {
            season == nil ? .none : .pill
        } else if model.seasonColumn {
            season == nil ? .emptySlot : .pill
        } else {
            .none
        }
        let accuracyShape: AccuracyShape = if model.entry.accuracy != nil {
            .badge
        } else if accessibilitySize {
            .none
        } else {
            .emptySlot
        }
        return Shape(
            sizeCategory: traits.preferredContentSizeCategory,
            surface: model.grouped ? .grouped : (model.isBest ? .highlighted : .card),
            season: seasonShape,
            accuracy: accuracyShape,
            scoreTemplate: accessibilitySize || model.reflows ? nil : model.scoreTemplate,
            dateStyle: model.dateStyle,
            reflows: model.reflows
        )
    }

    private func rebuild(_ model: Model, traits: UITraitCollection) {
        let next = Self.shape(model, traits: traits)
        subviews.forEach { $0.removeFromSuperview() }
        content = nil
        backgroundColor = .clear
        layer.cornerRadius = 0
        layer.borderWidth = 0
        layer.borderColor = nil

        switch next.surface {
        case .grouped:
            break
        case .card:
            let card = UKCardView(cornerRadius: 12)
            card.isUserInteractionEnabled = false
            card.translatesAutoresizingMaskIntoConstraints = false
            addSubview(card)
            NSLayoutConstraint.activate([
                card.leadingAnchor.constraint(equalTo: leadingAnchor),
                card.trailingAnchor.constraint(equalTo: trailingAnchor),
                card.topAnchor.constraint(equalTo: topAnchor),
                card.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        case .highlighted:
            layer.cornerRadius = 12
            layer.cornerCurve = .continuous
            layer.borderWidth = 1
        }

        let expands = next.accessibilitySize || next.reflows
        let date = UKLabel(nil, style: .body, lines: expands ? 0 : 1)
        date.adjustsFontSizeToFitWidth = !expands
        date.minimumScaleFactor = expands ? 1 : 0.75
        if expands {
            date.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let score = UKLabel(
            nil, style: .body, weight: .semibold, monospacedDigit: true, lines: 1,
            alignment: .right
        )
        score.adjustsFontSizeToFitWidth = next.accessibilitySize
        score.minimumScaleFactor = next.accessibilitySize ? 0.5 : 1
        score.setContentCompressionResistancePriority(.required, for: .horizontal)
        let scoreView: UIView = expands
            ? score
            : UKLeaderboardColumnSlot(template: next.scoreTemplate, content: score)

        let season = Self.season(model.entry, in: model)
        let seasonView: UKSeasonPillView? = switch next.season {
        case .none:
            nil
        case .pill:
            UKSeasonPillView(
                season: season, current: season == model.currentSeason,
                accessibilitySize: next.accessibilitySize, traits: traits
            )
        case .emptySlot:
            UKSeasonPillView(season: nil, current: false, accessibilitySize: false, traits: traits)
        }

        var accuracyView: UKAccuracyBadgeView?
        var accuracyColumn: UIView?
        switch next.accuracy {
        case .none:
            break
        case .badge:
            if let accuracy = model.entry.accuracy {
                let fullCombo = model.entry.isFullCombo == true
                let tint = try? ScoreFormatting.accuracyTint(accuracy)
                let badge = UKAccuracyBadgeView(
                    text: "\(ScoreFormatting.accuracy(accuracy))%", spoken: "",
                    tint: fullCombo ? nil : tint, fullCombo: fullCombo,
                    compact: !expands,
                    fixedSize: expands ? nil : CGSize(width: 76, height: 24),
                    skewsAlways: true,
                    identifier: nil
                )
                accuracyView = badge
                accuracyColumn = badge
            }
        case .emptySlot:
            let gap = UIView()
            gap.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                gap.widthAnchor.constraint(equalToConstant: 76),
                gap.heightAnchor.constraint(equalToConstant: 24),
            ])
            accuracyColumn = gap
        }

        let stack = UIStackView()
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        if next.accessibilitySize {
            stack.axis = .vertical
            stack.alignment = .leading
            stack.spacing = 6
            stack.addArrangedSubview(date)
            if let seasonView { stack.addArrangedSubview(seasonView) }
            stack.addArrangedSubview(scoreView)
            if let accuracyColumn { stack.addArrangedSubview(accuracyColumn) }
        } else if next.reflows {
            stack.axis = .vertical
            stack.alignment = .leading
            stack.spacing = 6
            let values = UIStackView()
            values.axis = .horizontal
            values.alignment = .center
            values.spacing = 10
            values.addArrangedSubview(scoreView)
            if let accuracyColumn { values.addArrangedSubview(accuracyColumn) }
            stack.addArrangedSubview(date)
            if let seasonView { stack.addArrangedSubview(seasonView) }
            stack.addArrangedSubview(values)
        } else {
            stack.axis = .horizontal
            stack.alignment = .center
            stack.spacing = 10
            stack.addArrangedSubview(date)
            stack.addArrangedSubview(UIView())
            if let seasonView { stack.addArrangedSubview(seasonView) }
            stack.addArrangedSubview(scoreView)
            if let accuracyColumn { stack.addArrangedSubview(accuracyColumn) }
        }
        addSubview(stack)
        let vertical: CGFloat = expands ? 10 : 0
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
        ])

        let built = Content(
            date: date, score: score,
            season: next.season == .pill ? seasonView : nil,
            accuracy: accuracyView
        )
        shape = next
        content = built
        traits.performAsCurrent {
            bind(model, content: built, shape: next)
        }
    }

    private func bind(_ model: Model, content: Content, shape: Shape) {
        let entry = model.entry
        let season = Self.season(entry, in: model)
        let dateText = Self.dateText(entry, style: shape.dateStyle)
        content.date.text = dateText
        content.date.font = UKFont.font(.body, weight: model.isBest ? .bold : nil)
        content.score.text = entry.newScore.formatted()
        if let season, let pill = content.season {
            pill.apply(
                season: season, current: season == model.currentSeason,
                accessibilitySize: shape.accessibilitySize
            )
        }
        if let accuracy = entry.accuracy, let badge = content.accuracy {
            badge.applyHistory(accuracy: accuracy, fullCombo: entry.isFullCombo == true)
        }

        let purple = UIColor(red: 75 / 255, green: 15 / 255, blue: 99 / 255, alpha: 0.75)
        switch shape.surface {
        case .grouped:
            backgroundColor = model.isBest ? purple : .clear
        case .card:
            backgroundColor = .clear
        case .highlighted:
            backgroundColor = purple
            layer.borderColor = BrandUIColors.accentPurple.withAlphaComponent(0.5).cgColor
        }
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        accessibilityLabel = SongScoreHistoryChartMath.spokenRow(
            dateText: dateText, season: season, currentSeason: model.currentSeason,
            entry: entry, isBest: model.isBest
        )
    }

    private static func dateText(_ entry: ScoreHistoryEntry, style: DateStyle) -> String {
        guard let date = entry.displayDate else { return "\u{2014}" }
        switch style {
        case .medium:
            return date.formatted(.dateTime.month(.abbreviated).day().year())
        case .chart:
            return SongScoreHistoryChartMath.dateLabel(entry)
        }
    }

    /// Measures the row's complete one-line width, including its shared score and
    /// fixed accuracy slot, without allowing the date or score to shrink.
    ///
    /// - Parameters:
    ///   - entries: Every row in the section.
    ///   - isBest: Whether the measured row is emphasized.
    ///   - scoreTemplate: The section's widest score.
    ///   - dateStyle: The date format to measure.
    ///   - traits: The host's current traits.
    /// - Returns: The widest unshrunk row width.
    static func oneLineWidth(
        entries: [ScoreHistoryEntry], isBest: Bool = false, scoreTemplate: String?,
        dateStyle: DateStyle, traits: UITraitCollection
    ) -> CGFloat {
        guard !entries.isEmpty else { return 0 }
        var measured: CGFloat = 0
        let dateWidth = entries.map { entry -> CGFloat in
            let label = UKLabel(
                Self.dateText(entry, style: dateStyle), style: .body,
                weight: isBest ? .bold : nil, lines: 1
            )
            label.traitOverrides.preferredContentSizeCategory =
                traits.preferredContentSizeCategory
            label.updateTraitsIfNeeded()
            return label.intrinsicContentSize.width
        }.max() ?? 0
        let score = UKLabel(
            scoreTemplate ?? "0", style: .body, weight: .semibold,
            monospacedDigit: true, lines: 1
        )
        score.traitOverrides.preferredContentSizeCategory =
            traits.preferredContentSizeCategory
        score.updateTraitsIfNeeded()
        measured = ceil(28 + 30 + dateWidth + score.intrinsicContentSize.width + 76)
        return measured
    }

    /// Resolves the first-run detail row's date without allowing an ellipsis or font shrink.
    static func demoDatePresentation(
        entries: [ScoreHistoryEntry], width: CGFloat, scoreTemplate: String?,
        traits: UITraitCollection
    ) -> DemoDatePresentation {
        guard !entries.isEmpty else {
            return DemoDatePresentation(dateStyle: .medium, reflows: false)
        }
        if UKFont.isAccessibilitySize(traits) {
            return DemoDatePresentation(dateStyle: .medium, reflows: false)
        }
        let widestScore = scoreTemplate
            ?? LeaderboardRowColumns.scoreHistory(entries.map(\.newScore)).scoreLabel
        let mediumWidth = oneLineWidth(
            entries: entries, scoreTemplate: widestScore, dateStyle: .medium, traits: traits
        )
        if mediumWidth <= width {
            return DemoDatePresentation(dateStyle: .medium, reflows: false)
        }
        let chartWidth = oneLineWidth(
            entries: entries, scoreTemplate: widestScore, dateStyle: .chart, traits: traits
        )
        return chartWidth <= width
            ? DemoDatePresentation(dateStyle: .chart, reflows: false)
            : DemoDatePresentation(dateStyle: .medium, reflows: true)
    }
}
#endif
