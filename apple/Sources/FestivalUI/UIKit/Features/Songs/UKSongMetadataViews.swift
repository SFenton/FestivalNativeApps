#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Flow maths

/// Row wrapping for the Songs row's pills and chips: the arithmetic of ``SongMetadataFlow``
/// and ``SongChipRows`` over measured sizes, so a row can lay itself out by hand.
enum UKSongFlow {
    /// Wraps source-order sizes greedily, then balances the rows when more than one is needed.
    ///
    /// - Parameters:
    ///   - sizes: Each item's size.
    ///   - width: The available width.
    ///   - spacing: Gap between items on a line.
    /// - Returns: Contiguous index ranges, one per line.
    static func pillRows(_ sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> [Range<Int>] {
        guard !sizes.isEmpty else { return [] }
        var groups: [Range<Int>] = []
        var start = 0
        var used: CGFloat = 0
        for index in sizes.indices {
            let required = sizes[index].width + (index == start ? 0 : spacing)
            if index > start && used + required > width {
                groups.append(start..<index)
                start = index
                used = sizes[index].width
            } else {
                used += required
            }
        }
        groups.append(start..<sizes.count)
        guard groups.count > 1 else { return groups }
        let base = sizes.count / groups.count
        let extra = sizes.count % groups.count
        var first = 0
        let balanced = (0..<groups.count).map { row -> Range<Int> in
            let end = first + base + (row < extra ? 1 : 0)
            defer { first = end }
            return first..<end
        }
        return balanced.allSatisfy { rowWidth($0, sizes: sizes, spacing: spacing) <= width } ? balanced : groups
    }

    /// Splits chips evenly across the fewest-wide rows that fit.
    ///
    /// - Parameters:
    ///   - sizes: Each chip's size.
    ///   - width: The available width.
    ///   - spacing: Gap between chips.
    /// - Returns: Contiguous index ranges, one per line.
    static func chipRows(_ sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> [Range<Int>] {
        guard !sizes.isEmpty else { return [] }
        let widest = sizes.map(\.width).max() ?? 0
        let ideal = rowWidth(sizes.indices, sizes: sizes, spacing: spacing)
        let measured = min(max(0, width), ideal)
        let fit = max(1, Int((measured + spacing) / (widest + spacing)))
        let rowCount = (sizes.count + fit - 1) / fit
        let base = sizes.count / rowCount
        let extra = sizes.count % rowCount
        var start = 0
        return (0..<rowCount).map { row in
            let end = start + base + (row < extra ? 1 : 0)
            defer { start = end }
            return start..<end
        }
    }

    /// Sums one line's widths and gaps.
    static func rowWidth<C: Collection>(_ indices: C, sizes: [CGSize], spacing: CGFloat) -> CGFloat where C.Element == Int {
        indices.reduce(CGFloat.zero) { $0 + sizes[$1].width } + CGFloat(max(0, indices.count - 1)) * spacing
    }

    /// Positions items on lines.
    ///
    /// - Parameters:
    ///   - rows: Line ranges.
    ///   - sizes: Item sizes.
    ///   - width: Container width.
    ///   - spacing: Gap between items and between lines.
    ///   - alignment: Where each line starts: leading, trailing or centred.
    /// - Returns: Frames in source order and the total height.
    static func place(
        rows: [Range<Int>], sizes: [CGSize], width: CGFloat, spacing: CGFloat, alignment: Alignment
    ) -> (frames: [CGRect], height: CGFloat) {
        var frames = [CGRect](repeating: .zero, count: sizes.count)
        var y: CGFloat = 0
        for row in rows {
            let lineWidth = rowWidth(row, sizes: sizes, spacing: spacing)
            var x: CGFloat
            switch alignment {
            case .leading: x = 0
            case .trailing: x = width - lineWidth
            case .center: x = max(0, (width - lineWidth) / 2)
            }
            let height = row.reduce(CGFloat.zero) { max($0, sizes[$1].height) }
            for index in row {
                frames[index] = CGRect(origin: CGPoint(x: x, y: y), size: sizes[index])
                x += sizes[index].width + spacing
            }
            y += height + spacing
        }
        return (frames, max(0, y - spacing))
    }

    /// Horizontal anchoring of a line.
    enum Alignment { case leading, trailing, center }
}

// MARK: - Pill

/// One compact score field with its explicit look (``SongMetadataFieldView``): drawn by hand
/// from a label and layer properties so a row holds few views.
final class UKSongMetadataFieldView: UIView {
    private(set) var field: SongMetadataField
    private let label = UILabel()
    private var stars: UKStarRatingView?
    private var meter: UKDifficultyMeterView?
    private var icon: UIImageView?
    private var outline: CAShapeLayer?
    private let isAX: Bool
    private let inset: CGFloat
    private let badgeHeight: CGFloat
    private let percentWidth: CGFloat

    /// Creates the pill.
    ///
    /// - Parameters:
    ///   - field: The validated field.
    ///   - traits: The row's trait collection (Dynamic Type).
    init(field: SongMetadataField, traits: UITraitCollection) {
        self.field = field
        isAX = traits.preferredContentSizeCategory.isAccessibilityCategory
        inset = UKFont.scaled(4, relativeTo: .body, traits: traits)
        badgeHeight = max(UKFont.scaled(28, relativeTo: .body, traits: traits), isAX ? 44 : 28)
        percentWidth = UKFont.scaled(66, relativeTo: .callout, traits: traits)
        super.init(frame: .zero)
        isAccessibilityElement = false
        label.numberOfLines = 0
        label.textColor = BrandUIColors.textPrimary
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Build

    private func build() {
        switch field {
        case let .score(value):
            style(label, .title3, bold: true, mono: true)
            label.text = value.formatted()
            addSubview(label)
        case let .scoreOverMax(score, max):
            style(label, .title3, bold: true, mono: true)
            label.text = "\(score.formatted()) / \(max?.formatted() ?? "—")"
            addSubview(label)
        case let .accuracy(value, combo, percentageVisible, tint):
            style(label, .callout, bold: true, italic: combo)
            label.textAlignment = .center
            label.numberOfLines = 1
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.8
            label.text = Self.accuracyLabel(value: value, fullCombo: combo, percentageVisible: percentageVisible, tint: tint)
            label.textColor = combo ? BrandUIColors.gold : BrandUIColors.textPrimary
            addSubview(label)
            if combo {
                addSkewedOutline(stroke: BrandUIColors.gold)
            } else {
                layer.cornerRadius = 6
                layer.cornerCurve = .continuous
                if let tint {
                    backgroundColor = UIColor(
                        red: CGFloat(tint.red) / 255, green: CGFloat(tint.green) / 255, blue: CGFloat(tint.blue) / 255, alpha: 0.25
                    )
                } else {
                    backgroundColor = BrandUIColors.statusRed
                }
            }
        case let .percentile(text, tier):
            let highlighted = tier != .ordinary
            style(label, .callout, bold: true, italic: tier == .topOne)
            label.text = text
            label.textAlignment = .center
            label.numberOfLines = isAX ? 2 : 1
            label.textColor = highlighted ? BrandUIColors.gold : BrandUIColors.textPrimary
            if tier == .topOne {
                addSkewedOutline(stroke: BrandUIColors.goldStroke, fill: BrandUIColors.cardBackground)
            } else {
                backgroundColor = highlighted ? BrandUIColors.cardBackground : BrandUIColors.surfaceMuted
                layer.cornerRadius = 6
                layer.cornerCurve = .continuous
                layer.borderWidth = highlighted ? 2 : 0
                layer.borderColor = BrandUIColors.goldStroke.cgColor
            }
            addSubview(label)
        case let .stars(count, gold):
            if isAX {
                let image = UIImageView(image: UIImage(named: StarRating.assetName(gold: gold), in: .module, compatibleWith: nil))
                image.contentMode = .scaleAspectFit
                icon = image
                addSubview(image)
                style(label, .callout, bold: true)
                label.text = gold ? "\(count) gold stars" : "\(count) stars"
                label.textColor = gold ? BrandUIColors.gold : BrandUIColors.textPrimary
                addSubview(label)
            } else {
                let rating = UKStarRatingView(stars: count, gold: gold, style: .mini, size: badgeHeight / 1.2)
                rating.translatesAutoresizingMaskIntoConstraints = true
                rating.isAccessibilityElement = false
                stars = rating
                addSubview(rating)
            }
        case let .season(number, current):
            style(label, .callout, bold: true)
            label.text = "S\(number)"
            label.textAlignment = .center
            label.numberOfLines = 1
            label.textColor = current ? BrandUIColors.surfaceSubtle : BrandUIColors.textPrimary
            backgroundColor = current ? BrandUIColors.textSecondary : BrandUIColors.surfaceSubtle
            layer.cornerRadius = 6
            layer.cornerCurve = .continuous
            addSubview(label)
        case let .intensity(raw):
            let view = UKDifficultyMeterView(level: raw, raw: true)
            view.translatesAutoresizingMaskIntoConstraints = true
            view.isAccessibilityElement = false
            meter = view
            addSubview(view)
            if isAX {
                style(label, .callout, bold: true)
                label.text = "Intensity \(Self.intensityLevel(raw)) of 7"
                label.textAlignment = .center
                label.numberOfLines = 1
                label.textColor = BrandUIColors.textPrimary
                backgroundColor = BrandUIColors.surfaceSubtle
                layer.cornerRadius = 6
                layer.cornerCurve = .continuous
                addSubview(label)
                label.isHidden = true
            }
        case let .difficulty(number):
            style(label, .callout, bold: true)
            label.text = Self.difficultyInitial(number)
            label.textAlignment = .center
            label.numberOfLines = 1
            label.textColor = Self.difficultyForeground(number)
            backgroundColor = Self.difficultyBackground(number)
            layer.cornerRadius = 6
            layer.cornerCurve = .continuous
            layer.borderWidth = 1
            layer.borderColor = BrandUIColors.borderSubtle.cgColor
            addSubview(label)
        case let .lastPlayed(value):
            style(label, .footnote)
            label.text = value
            label.textAlignment = isAX ? .natural : .center
            backgroundColor = BrandUIColors.surfaceSubtle
            layer.cornerRadius = 6
            layer.cornerCurve = .continuous
            addSubview(label)
        case let .lastPlayedChart(value, chart):
            style(label, .footnote)
            label.text = value
            let image = UIImageView(image: UKInstrumentIconView.image(for: chart))
            image.contentMode = .scaleAspectFit
            image.isAccessibilityElement = false
            icon = image
            addSubview(image)
            backgroundColor = BrandUIColors.surfaceSubtle
            layer.cornerRadius = 6
            layer.cornerCurve = .continuous
            addSubview(label)
        case let .maxScore(text, percent):
            style(label, .callout, bold: true)
            label.text = text
            label.textAlignment = .center
            label.numberOfLines = 1
            if let tint = SongMaxScoreColor.tint(percent: percent) {
                label.textColor = tint.usesDarkText
                    ? BrandUIColors.cardBackground : BrandUIColors.textPrimary
                backgroundColor = UIColor(
                    red: CGFloat(tint.red) / 255,
                    green: CGFloat(tint.green) / 255,
                    blue: CGFloat(tint.blue) / 255, alpha: 1
                )
            } else {
                label.textColor = BrandUIColors.textPrimary
                backgroundColor = BrandUIColors.surfaceMuted
            }
            layer.cornerRadius = 6
            layer.cornerCurve = .continuous
            addSubview(label)
        }
    }

    /// Whether the next field can use this view's existing painted structure.
    ///
    /// - Parameters:
    ///   - field: The new value.
    ///   - traits: The row's current Dynamic Type and scale.
    /// - Returns: Whether the existing subviews can represent the value without replacement.
    func canRepresent(field: SongMetadataField, traits: UITraitCollection) -> Bool {
        Self.structure(of: self.field) == Self.structure(of: field)
            && isAX == traits.preferredContentSizeCategory.isAccessibilityCategory
            && inset == UKFont.scaled(4, relativeTo: .body, traits: traits)
            && badgeHeight == max(
                UKFont.scaled(28, relativeTo: .body, traits: traits),
                traits.preferredContentSizeCategory.isAccessibilityCategory ? 44 : 28
            )
            && percentWidth == UKFont.scaled(66, relativeTo: .callout, traits: traits)
    }

    /// Updates content in place when the next field uses the same painted structure.
    ///
    /// - Parameters:
    ///   - field: The new value.
    ///   - traits: The row's current Dynamic Type and scale.
    /// - Returns: Whether the existing subviews can represent the value without replacement.
    @discardableResult
    func configure(field: SongMetadataField, traits: UITraitCollection) -> Bool {
        guard canRepresent(field: field, traits: traits) else { return false }
        self.field = field
        switch field {
        case let .score(value):
            label.text = value.formatted()
        case let .scoreOverMax(score, max):
            label.text = "\(score.formatted()) / \(max?.formatted() ?? "—")"
        case let .accuracy(value, combo, percentageVisible, tint):
            label.text = Self.accuracyLabel(
                value: value, fullCombo: combo, percentageVisible: percentageVisible, tint: tint
            )
            label.textColor = combo ? BrandUIColors.gold : BrandUIColors.textPrimary
            if !combo {
                backgroundColor = tint.map {
                    UIColor(
                        red: CGFloat($0.red) / 255, green: CGFloat($0.green) / 255,
                        blue: CGFloat($0.blue) / 255, alpha: 0.25
                    )
                } ?? BrandUIColors.statusRed
            }
        case let .percentile(text, tier):
            label.text = text
            label.textColor = tier == .ordinary ? BrandUIColors.textPrimary : BrandUIColors.gold
        case let .stars(count, gold):
            label.text = gold ? "\(count) gold stars" : "\(count) stars"
            icon?.image = UIImage(named: StarRating.assetName(gold: gold), in: .module, compatibleWith: nil)
        case let .season(number, current):
            label.text = "S\(number)"
            label.textColor = current ? BrandUIColors.surfaceSubtle : BrandUIColors.textPrimary
            backgroundColor = current ? BrandUIColors.textSecondary : BrandUIColors.surfaceSubtle
        case let .intensity(raw):
            meter?.configure(level: raw, raw: true)
            label.text = "Intensity \(Self.intensityLevel(raw)) of 7"
        case let .difficulty(number):
            label.text = Self.difficultyInitial(number)
            label.textColor = Self.difficultyForeground(number)
            backgroundColor = Self.difficultyBackground(number)
        case let .lastPlayed(value):
            label.text = value
        case let .lastPlayedChart(value, chart):
            label.text = value
            icon?.image = UKInstrumentIconView.image(for: chart)
        case let .maxScore(text, percent):
            label.text = text
            if let tint = SongMaxScoreColor.tint(percent: percent) {
                label.textColor = tint.usesDarkText
                    ? BrandUIColors.cardBackground : BrandUIColors.textPrimary
                backgroundColor = UIColor(
                    red: CGFloat(tint.red) / 255,
                    green: CGFloat(tint.green) / 255,
                    blue: CGFloat(tint.blue) / 255, alpha: 1
                )
            } else {
                label.textColor = BrandUIColors.textPrimary
                backgroundColor = BrandUIColors.surfaceMuted
            }
        }
        setNeedsLayout()
        return true
    }

    private func style(_ label: UILabel, _ style: UIFont.TextStyle, bold: Bool = false, mono: Bool = false, italic: Bool = false) {
        label.font = UKFont.font(style, weight: bold ? .bold : nil, monospacedDigit: mono, italic: italic)
        label.adjustsFontForContentSizeCategory = true
    }

    /// Draws the shared gold badge under the text without affecting its layout.
    private func addSkewedOutline(stroke: UIColor, fill: UIColor? = nil) {
        let shape = CAShapeLayer()
        shape.fillColor = fill?.cgColor
        shape.strokeColor = stroke.cgColor
        shape.lineWidth = 2
        layer.insertSublayer(shape, at: 0)
        outline = shape
    }

    // MARK: Measure

    /// The unwrapped field size when used in an Auto Layout stack.
    override var intrinsicContentSize: CGSize { fittedSize(maxWidth: .greatestFiniteMagnitude) }

    /// The pill's size within `maxWidth`.
    ///
    /// - Parameter maxWidth: The widest the pill may be.
    /// - Returns: Its size.
    func fittedSize(maxWidth: CGFloat) -> CGSize {
        switch field {
        case .score, .scoreOverMax:
            return label.sizeThatFits(CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
        case .accuracy:
            return CGSize(width: min(percentWidth, maxWidth), height: badgeHeight)
        case .percentile:
            let text = label.sizeThatFits(CGSize(width: maxWidth - 2 * inset, height: .greatestFiniteMagnitude))
            return CGSize(width: min(maxWidth, max(80, text.width + 2 * inset)), height: max(badgeHeight, text.height))
        case .stars:
            if isAX {
                let text = label.sizeThatFits(CGSize(width: maxWidth - 18 - 4 - 2 * inset, height: .greatestFiniteMagnitude))
                return CGSize(width: min(maxWidth, 18 + 4 + text.width + 2 * inset), height: max(badgeHeight, text.height))
            }
            let natural = stars?.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize) ?? .zero
            return CGSize(width: natural.width, height: badgeHeight)
        case .season:
            let text = label.sizeThatFits(CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
            return CGSize(width: min(maxWidth, max(42, text.width + 2 * inset)), height: badgeHeight)
        case .intensity:
            let scale = badgeHeight / 20
            let naturalWidth = 62 * scale
            if isAX, naturalWidth > maxWidth {
                let text = label.sizeThatFits(CGSize(
                    width: max(0, maxWidth - 2 * inset),
                    height: .greatestFiniteMagnitude
                ))
                return CGSize(
                    width: min(maxWidth, text.width + 2 * inset),
                    height: max(badgeHeight, text.height)
                )
            }
            return CGSize(width: naturalWidth, height: badgeHeight)
        case .difficulty:
            let text = label.sizeThatFits(CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
            return CGSize(width: min(maxWidth, max(32, text.width + 2 * inset)), height: badgeHeight)
        case .lastPlayed:
            let text = label.sizeThatFits(CGSize(width: maxWidth - 2 * inset, height: .greatestFiniteMagnitude))
            return CGSize(width: min(maxWidth, max(108, text.width + 2 * inset)), height: max(badgeHeight, text.height))
        case .lastPlayedChart:
            let text = label.sizeThatFits(CGSize(width: maxWidth - 28 - 4 - 2 * inset, height: .greatestFiniteMagnitude))
            return CGSize(width: min(maxWidth, 28 + 4 + text.width + 2 * inset), height: max(badgeHeight, text.height))
        case .maxScore:
            let text = label.sizeThatFits(CGSize(width: maxWidth - 2 * inset, height: .greatestFiniteMagnitude))
            return CGSize(width: min(maxWidth, max(80, text.width + 2 * inset)), height: badgeHeight)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.bounds
        switch field {
        case .score, .scoreOverMax:
            label.frame = bounds
        case .accuracy, .percentile, .season, .difficulty, .lastPlayed, .maxScore:
            label.frame = bounds.insetBy(dx: inset, dy: 0)
        case .stars:
            if isAX {
                icon?.frame = CGRect(x: inset, y: (bounds.height - 18) / 2, width: 18, height: 18)
                label.frame = CGRect(x: inset + 22, y: 0, width: max(0, bounds.width - inset - 22 - inset), height: bounds.height)
            } else {
                stars?.frame = bounds
            }
        case .intensity:
            let scale = badgeHeight / 20
            let usesText = isAX && 62 * scale > bounds.width
            meter?.isHidden = usesText
            label.isHidden = !usesText
            if usesText {
                label.frame = bounds.insetBy(dx: inset, dy: 0)
            } else {
                meter?.bounds = CGRect(x: 0, y: 0, width: 62, height: 20)
                meter?.center = CGPoint(x: bounds.midX, y: bounds.midY)
                meter?.transform = CGAffineTransform(scaleX: scale, y: scale)
            }
        case .lastPlayedChart:
            icon?.frame = CGRect(x: inset, y: (bounds.height - 28) / 2, width: 28, height: 28)
            label.frame = CGRect(
                x: inset + 32, y: 0,
                width: max(0, bounds.width - inset - 32 - inset),
                height: bounds.height
            )
        }

        if let outline {
            outline.path = bounds.width > outline.lineWidth && bounds.height > outline.lineWidth
                ? GoldSkewBadgeShape(skewed: true).inset(by: outline.lineWidth / 2).path(in: bounds).cgPath
                : nil
        }
    }

    private static func intensityLevel(_ raw: Double) -> Int {
        Int(max(0, min(6, raw.rounded(.towardZero)))) + 1
    }

    // MARK: Copy

    /// Do not make an invalid non-FC tint look like a correctly graded score.
    static func accuracyLabel(value: Double?, fullCombo: Bool, percentageVisible: Bool, tint: ScoreAccuracyTint?) -> String {
        if !fullCombo && value != nil && tint == nil { return "Accuracy display unavailable" }
        if percentageVisible, let value { return "\(ScoreFormatting.accuracy(value))%" }
        return fullCombo ? "FC" : "Accuracy unavailable"
    }

    static func difficultyInitial(_ number: Int) -> String {
        switch number {
        case 0: "E"
        case 1: "M"
        case 2: "H"
        case 3: "X"
        default: "?"
        }
    }

    static func difficultyForeground(_ number: Int) -> UIColor {
        switch number {
        case 0, 2: BrandUIColors.cardBackground
        case 1, 3: BrandUIColors.textPrimary
        default: BrandUIColors.gold
        }
    }

    static func difficultyBackground(_ number: Int) -> UIColor {
        switch number {
        case 0: BrandUIColors.diffPillEasy
        case 1: BrandUIColors.diffPillMedium
        case 2: BrandUIColors.diffPillHard
        case 3: BrandUIColors.diffPillExpert
        default: BrandUIColors.statusRed
        }
    }

    private enum Structure: Equatable {
        case score, scoreOverMax, accuracy(combo: Bool, tinted: Bool), percentile(tier: SongPercentileTier)
        case stars(count: Int, gold: Bool), season(current: Bool), intensity, difficulty
        case lastPlayed, lastPlayedChart, maxScore
    }

    private static func structure(of field: SongMetadataField) -> Structure {
        switch field {
        case .score: return .score
        case .scoreOverMax: return .scoreOverMax
        case let .accuracy(_, combo, _, tint): return .accuracy(combo: combo, tinted: tint != nil)
        case let .percentile(_, tier): return .percentile(tier: tier)
        case let .stars(count, gold):
            let display = StarRating.display(stars: count, gold: gold)
            return .stars(count: display.count, gold: display.gold)
        case let .season(_, current): return .season(current: current)
        case .intensity: return .intensity
        case .difficulty: return .difficulty
        case .lastPlayed: return .lastPlayed
        case .lastPlayedChart: return .lastPlayedChart
        case .maxScore: return .maxScore
        }
    }
}

// MARK: - Pill flow

/// Ordered pills that wrap and align to the trailing (or leading) edge
/// (``SongProfileMetadataPills``), laid out by hand.
final class UKSongMetadataFlowView: UIView {
    private var pills: [UKSongMetadataFieldView] = []
    private let leading: Bool
    private let spacing: CGFloat = 10
    private var plan: (width: CGFloat, frames: [CGRect], height: CGFloat)?

    /// Creates the flow.
    ///
    /// - Parameters:
    ///   - fields: Ordered fields.
    ///   - traits: The row's trait collection.
    ///   - leading: Lines start at the leading edge (a wide row's instrument cards).
    init(fields: [SongMetadataField], traits: UITraitCollection, leading: Bool) {
        self.leading = leading
        super.init(frame: .zero)
        pills = fields.map { UKSongMetadataFieldView(field: $0, traits: traits) }
        pills.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Whether the next fields can use this flow's existing pill structure.
    ///
    /// - Parameters:
    ///   - fields: The new ordered fields.
    ///   - traits: The row's current Dynamic Type and scale.
    /// - Returns: Whether the existing pills can be updated in place.
    func canRepresent(fields: [SongMetadataField], traits: UITraitCollection) -> Bool {
        pills.count == fields.count && zip(pills, fields).allSatisfy {
            $0.canRepresent(field: $1, traits: traits)
        }
    }

    /// Reuses the flow's pills when field order and painted shapes are unchanged.
    ///
    /// - Parameters:
    ///   - fields: The new ordered fields.
    ///   - traits: The row's current Dynamic Type and scale.
    /// - Returns: Whether the existing pills can be updated in place.
    @discardableResult
    func configure(fields: [SongMetadataField], traits: UITraitCollection) -> Bool {
        guard canRepresent(fields: fields, traits: traits),
              zip(pills, fields).allSatisfy({
                  $0.configure(field: $1, traits: traits)
              }) else { return false }
        plan = nil
        setNeedsLayout()
        return true
    }

    private func layout(width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        if let plan, plan.width == width { return (plan.frames, plan.height) }
        let ideal = pills.map { $0.fittedSize(maxWidth: .greatestFiniteMagnitude) }
        let intrinsic = UKSongFlow.rowWidth(ideal.indices, sizes: ideal, spacing: spacing)
        let available = max(1, min(width, max(1, intrinsic)))
        let sizes = pills.enumerated().map { index, pill in
            ideal[index].width > available ? pill.fittedSize(maxWidth: available) : ideal[index]
        }
        let rows = UKSongFlow.pillRows(sizes, width: available, spacing: spacing)
        let placed = UKSongFlow.place(
            rows: rows, sizes: sizes, width: width, spacing: spacing, alignment: leading ? .leading : .trailing
        )
        plan = (width, placed.frames, placed.height)
        return placed
    }

    /// The height needed at `width`.
    func height(forWidth width: CGFloat) -> CGFloat { layout(width: width).height }

    /// Field frames from the same plan that places the pills, even before UIKit lays them out.
    var fieldFrames: [(field: SongMetadataField, frame: CGRect)] {
        guard bounds.width > 0 else { return [] }
        return zip(pills, layout(width: bounds.width).frames).map { ($0.field, $1) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frames = layout(width: bounds.width).frames
        for (pill, frame) in zip(pills, frames) { pill.frame = frame }
    }
}

// MARK: - Instrument status chips

/// A song's per-chart status circles (``SongInstrumentStatusChips``), pre-drawn once per
/// instrument, status and size and laid out in balanced centred rows.
final class UKSongStatusChipsView: UIView {
    private var images: [UIImageView] = []
    private let side: CGFloat
    private let spacing: CGFloat = 4
    private var plan: (width: CGFloat, frames: [CGRect], height: CGFloat)?
    /// The spoken statuses, joined with "; ".
    private(set) var announcement: String

    /// Creates the chips.
    ///
    /// - Parameters:
    ///   - badges: Source-ordered statuses.
    ///   - keyboard: This song's Lead/Pro Lead use the keys icon.
    ///   - traits: The row's trait collection.
    init(badges: [SongInstrumentBadge], keyboard: Bool, traits: UITraitCollection) {
        let scaled = UKFont.scaled(34, relativeTo: .body, traits: traits)
        side = min(max(scaled, traits.preferredContentSizeCategory.isAccessibilityCategory ? 48 : 34), 64)
        announcement = badges.map(\.announcement).joined(separator: "; ")
        super.init(frame: .zero)
        isAccessibilityElement = false
        let scale = traits.displayScale > 0 ? traits.displayScale : 3
        for badge in badges {
            let usesKeys = keyboard && (badge.instrument == .lead || badge.instrument == .proLead)
            let view = UIImageView(image: Self.image(instrument: badge.instrument, keyboard: usesKeys, status: badge.status, side: side, scale: scale))
            view.isAccessibilityElement = false
            images.append(view)
            addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates existing image views when the chip count and traits are unchanged.
    ///
    /// - Parameters:
    ///   - badges: Source-ordered statuses.
    ///   - keyboard: This song's Lead/Pro Lead icon variant.
    ///   - traits: The row's current Dynamic Type and display scale.
    /// - Returns: Whether the existing chip views can represent the values.
    @discardableResult
    func configure(badges: [SongInstrumentBadge], keyboard: Bool, traits: UITraitCollection) -> Bool {
        let scaled = UKFont.scaled(34, relativeTo: .body, traits: traits)
        let nextSide = min(max(scaled, traits.preferredContentSizeCategory.isAccessibilityCategory ? 48 : 34), 64)
        let scale = traits.displayScale > 0 ? traits.displayScale : 3
        guard nextSide == side, badges.count == images.count else { return false }
        announcement = badges.map(\.announcement).joined(separator: "; ")
        for (badge, view) in zip(badges, images) {
            let usesKeys = keyboard && (badge.instrument == .lead || badge.instrument == .proLead)
            view.image = Self.image(
                instrument: badge.instrument, keyboard: usesKeys, status: badge.status, side: side, scale: scale
            )
        }
        plan = nil
        setNeedsLayout()
        return true
    }

    private func layout(width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        if let plan, plan.width == width { return (plan.frames, plan.height) }
        let sizes = [CGSize](repeating: CGSize(width: side, height: side), count: images.count)
        let rows = UKSongFlow.chipRows(sizes, width: width, spacing: spacing)
        let placed = UKSongFlow.place(rows: rows, sizes: sizes, width: width, spacing: spacing, alignment: .center)
        plan = (width, placed.frames, placed.height)
        return placed
    }

    /// The height needed at `width`.
    func height(forWidth width: CGFloat) -> CGFloat { layout(width: width).height }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frames = layout(width: bounds.width).frames
        for (view, frame) in zip(images, frames) {
            // The bitmap carries the stroke's 1 pt overhang on every side.
            view.frame = frame.insetBy(dx: -Self.overhang, dy: -Self.overhang)
        }
    }

    // MARK: Bitmaps

    private struct Key: Hashable {
        let instrument: Instrument
        let keyboard: Bool
        let status: SongInstrumentStatus
        let side: CGFloat
        let scale: CGFloat
    }

    nonisolated(unsafe) private static var cache: [Key: UIImage] = [:]
    /// Stroke overhang outside the chip frame on each side.
    static let overhang: CGFloat = 1

    /// The chip bitmap, drawn on first use.
    static func image(instrument: Instrument, keyboard: Bool, status: SongInstrumentStatus, side: CGFloat, scale: CGFloat) -> UIImage {
        let key = Key(instrument: instrument, keyboard: keyboard, status: status, side: side, scale: scale)
        if let cached = cache[key] { return cached }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let canvas = CGSize(width: side + 2 * overhang, height: side + 2 * overhang)
        let image = UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
            let circle = CGRect(x: overhang, y: overhang, width: side, height: side)
            fillColor(status).setFill()
            UIBezierPath(ovalIn: circle).fill()
            if let icon = UKInstrumentIconView.image(for: instrument, keyboard: keyboard) {
                let edge = side * 0.7
                let rect = CGRect(x: circle.midX - edge / 2, y: circle.midY - edge / 2, width: edge, height: edge)
                icon.draw(in: rect)
            }
            let ring = UIBezierPath(ovalIn: circle)
            ring.lineWidth = 2
            strokeColor(status).setStroke()
            ring.stroke()
        }
        cache[key] = image
        return image
    }

    static func fillColor(_ status: SongInstrumentStatus) -> UIColor {
        switch status {
        case .fullCombo: BrandUIColors.gold
        case .scored: BrandUIColors.statusGreen
        case .noScore: BrandUIColors.statusRed
        case .inconsistentFullCombo: BrandUIColors.statusAmber
        case .unavailable: BrandUIColors.surfaceMuted
        }
    }

    static func strokeColor(_ status: SongInstrumentStatus) -> UIColor {
        switch status {
        case .fullCombo: BrandUIColors.goldStroke
        case .scored: BrandUIColors.statusGreenStroke
        case .noScore: BrandUIColors.statusRedStroke
        case .inconsistentFullCombo: BrandUIColors.statusAmberStroke
        case .unavailable: BrandUIColors.textDisabled
        }
    }
}
#endif
