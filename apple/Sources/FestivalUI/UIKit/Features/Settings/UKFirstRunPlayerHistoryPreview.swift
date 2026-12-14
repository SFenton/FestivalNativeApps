#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Score-list fit

/// The whole-row prefix a fixed Score History stage can admit.
enum FirstRunScoreListFit: Equatable {
    case rows(count: Int, opacityOnly: Bool)
    case compact
    case unavailable

    /// Selects the largest whole-row prefix, reserving entrance clearance.
    ///
    /// - Parameters:
    ///   - heights: Fitted row heights in display order.
    ///   - stageHeight: Available stage height.
    ///   - gap: Space between rows.
    ///   - entranceRise: Motion clearance.
    ///   - allowsCompact: Whether the AX specimen may replace a row.
    /// - Returns: A whole-row, specimen or shell-failure result.
    static func solve(
        heights: [CGFloat], stageHeight: CGFloat, gap: CGFloat = 4,
        entranceRise: CGFloat = 12, allowsCompact: Bool
    ) -> FirstRunScoreListFit {
        guard !heights.isEmpty, stageHeight >= 0 else { return .unavailable }
        let full = (1...heights.count).last { count in
            groupHeight(heights: heights, count: count, gap: gap)
                + entranceRise <= stageHeight
        }
        if let full { return .rows(count: full, opacityOnly: false) }
        if groupHeight(heights: heights, count: 1, gap: gap) <= stageHeight {
            return .rows(count: 1, opacityOnly: true)
        }
        return allowsCompact ? .compact : .unavailable
    }

    /// Measures a prefix of rows.
    static func groupHeight(
        heights: [CGFloat], count: Int, gap: CGFloat = 4
    ) -> CGFloat {
        guard count > 0 else { return 0 }
        return heights.prefix(count).reduce(0, +)
            + gap * CGFloat(count - 1)
    }

    /// Returns a no-crop group origin inside a stage.
    static func top(
        groupHeight: CGFloat, stageHeight: CGFloat, entranceRise: CGFloat = 12,
        opacityOnly: Bool
    ) -> CGFloat {
        guard stageHeight > groupHeight else { return 0 }
        let centered = (stageHeight - groupHeight) / 2
        guard !opacityOnly else { return centered }
        return max(
            0,
            min(centered, stageHeight - groupHeight - entranceRise)
        )
    }
}

// MARK: - Score History sample

/// Five canonical Score History rows fitted as whole samples in the measured stage.
@MainActor
final class UKFirstRunScoreListDemo: UIView, UKFirstRunDemoHosting {
    private let entries: [ScoreHistoryEntry]
    private let rows: [UKBoardScoreHistoryRowView]
    private let compact = UIView()
    private let compactLine = UIView()
    private let compactMark = UIView()
    private var fit = FirstRunScoreListFit.unavailable
    private var isActive = false

    /// The currently admitted entrance views.
    private var entranceViews: [UIView] {
        switch fit {
        case let .rows(count, _):
            return Array(rows.prefix(count))
        case .compact:
            return [compact]
        case .unavailable:
            return []
        }
    }

    /// Compatibility seam for fit-rule hosted tests; slot consumers use protocol items.
    var entranceItems: [UIView] { entranceViews }

    /// Whether the admitted sample uses alpha only because it cannot reserve rise.
    var usesOpacityOnlyEntrance: Bool {
        switch fit {
        case let .rows(_, opacityOnly):
            return opacityOnly
        case .compact:
            return true
        case .unavailable:
            return false
        }
    }

    static func firstRunDemoMetrics(
        for traits: UITraitCollection
    ) -> FirstRunDemoMetrics {
        metrics(
            entries: FirstRunDemoPool.scoreHistoryDemo(
                now: FirstRunDemoPool.scoreHistoryDemoAnchor(),
                calendar: .current
            ),
            traits: traits
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        Self.metrics(entries: entries, traits: traitCollection)
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        entranceViews.enumerated().map {
            ($0.element, Double($0.offset) * FirstRunMotion.staggerSeconds)
        }
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        switch fit {
        case let .rows(_, opacityOnly):
            return opacityOnly ? 0 : CGFloat(FirstRunMotion.entranceRise)
        case .compact:
            return 0
        case .unavailable:
            return CGFloat(FirstRunMotion.entranceRise)
        }
    }

    /// Measures the exact metrics for a fixed presentation anchor.
    static func metrics(
        entries: [ScoreHistoryEntry],
        traits: UITraitCollection
    ) -> FirstRunDemoMetrics {
        let accessibility = UKFont.isAccessibilitySize(traits)
        return FirstRunDemoMetrics(
            minimumHeight: accessibility ? 32 : 48,
            minimumWidth: accessibility
                ? 64 : minimumUnshrunkWidth(entries: entries, traits: traits),
            preferredHeight: 268,
            fit: .reflow,
            interactive: false
        )
    }

    /// The width needed by all five samples without shrinking canonical labels.
    static func minimumUnshrunkWidth(
        entries: [ScoreHistoryEntry],
        traits: UITraitCollection
    ) -> CGFloat {
        guard !entries.isEmpty, !UKFont.isAccessibilitySize(traits) else {
            return 64
        }
        var width: CGFloat = 0
        traits.performAsCurrent {
            let scoreTemplate = LeaderboardRowColumns
                .scoreHistory(entries.map(\.newScore)).scoreLabel ?? "0"
            let score = UKLabel(
                scoreTemplate,
                style: .body,
                weight: .semibold,
                monospacedDigit: true,
                lines: 1
            )
            let scoreWidth = score.sizeThatFits(CGSize(
                width: CGFloat.greatestFiniteMagnitude,
                height: CGFloat.greatestFiniteMagnitude
            )).width
            for (index, entry) in entries.enumerated() {
                let dateText = entry.displayDate?
                    .formatted(.dateTime.month(.abbreviated).day().year()) ?? "—"
                let date = UKLabel(
                    dateText,
                    style: .body,
                    weight: index == 0 ? .bold : nil,
                    lines: 1
                )
                let dateWidth = date.sizeThatFits(CGSize(
                    width: CGFloat.greatestFiniteMagnitude,
                    height: CGFloat.greatestFiniteMagnitude
                )).width
                width = max(width, ceil(28 + 30 + dateWidth + scoreWidth + 76))
            }
        }
        return width
    }

    /// Creates a score-list sample for one frozen guide anchor.
    init(entries: [ScoreHistoryEntry]) {
        self.entries = entries
        let columns = LeaderboardRowColumns.scoreHistory(entries.map(\.newScore))
        rows = entries.enumerated().map { index, entry in
            let row = UKBoardScoreHistoryRowView()
            row.apply(.init(
                entry: entry,
                isBest: index == 0,
                seasonColumn: false,
                currentSeason: nil,
                columns: columns,
                identifier:
                    "fst.first-run.demo.playerhistory-score-list.row.\(index)"
            ))
            row.accessibilityIdentifier =
                "fst.first-run.demo.playerhistory-score-list.row.\(index)"
            row.translatesAutoresizingMaskIntoConstraints = true
            return row
        }
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        accessibilityIdentifier =
            "fst.first-run.demo.playerhistory-score-list.canvas"
        rows.forEach(addSubview)
        configureCompact()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        settle()
        let width = min(472, max(0, stage.size.width))
        let rowHeights = rows.map { row in
            if UKFont.isAccessibilitySize(traitCollection) {
                return ceil(row.systemLayoutSizeFitting(
                    CGSize(
                        width: width,
                        height: UIView.layoutFittingCompressedSize.height
                    ),
                    withHorizontalFittingPriority: .required,
                    verticalFittingPriority: .fittingSizeLevel
                ).height)
            }
            return 48
        }
        fit = FirstRunScoreListFit.solve(
            heights: rowHeights,
            stageHeight: stage.size.height,
            allowsCompact: UKFont.isAccessibilitySize(traitCollection)
        )
        let x = (stage.size.width - width) / 2
        switch fit {
        case let .rows(count, opacityOnly):
            compact.isHidden = true
            rows.enumerated().forEach { index, row in
                let shown = index < count
                row.isHidden = !shown
                if shown {
                    row.frame = CGRect(
                        x: x,
                        y: 0,
                        width: width,
                        height: rowHeights[index]
                    )
                }
            }
            let group = FirstRunScoreListFit.groupHeight(
                heights: rowHeights,
                count: count
            )
            var y = FirstRunScoreListFit.top(
                groupHeight: group,
                stageHeight: stage.size.height,
                opacityOnly: opacityOnly
            )
            for row in rows.prefix(count) {
                row.frame.origin.y = y
                y += row.bounds.height + 4
            }
        case .compact:
            rows.forEach { $0.isHidden = true }
            compact.isHidden = false
            layoutCompact(width: width, stage: stage)
        case .unavailable:
            rows.forEach { $0.isHidden = true }
            compact.isHidden = true
        }
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        isActive = active
        if !active { settle() }
    }

    /// Marks whether this preview belongs to the committed page.
    func setActive(_ active: Bool) {
        firstRunDemoSetActive(active, animated: false)
    }

    private func settle() {
        for item in entranceViews + rows {
            UKFirstRunSlideView.removeDemoAnimations(from: item)
            if isActive { item.alpha = 1 }
            item.transform = .identity
        }
    }

    private func configureCompact() {
        compact.accessibilityIdentifier =
            "fst.first-run.demo.playerhistory-score-list.compact"
        compact.backgroundColor = UIColor(
            red: 75 / 255,
            green: 15 / 255,
            blue: 99 / 255,
            alpha: 0.75
        )
        compact.layer.cornerRadius = 12
        compact.layer.cornerCurve = .continuous
        compact.layer.borderWidth = 1
        compact.layer.borderColor =
            BrandUIColors.accentPurple.withAlphaComponent(0.5).cgColor
        compactLine.backgroundColor =
            BrandUIColors.textPrimary.withAlphaComponent(0.65)
        compactLine.layer.cornerRadius = 2
        compactMark.backgroundColor = .clear
        compactMark.layer.borderWidth = 2
        compactMark.layer.borderColor = BrandUIColors.goldStroke.cgColor
        compactMark.layer.cornerRadius = 2
        compactMark.transform =
            CGAffineTransform(rotationAngle: -8 * .pi / 180)
        compact.addSubview(compactLine)
        compact.addSubview(compactMark)
        addSubview(compact)
    }

    private func layoutCompact(width: CGFloat, stage: FirstRunStage) {
        let tileWidth = min(120, width)
        let x = (stage.size.width - tileWidth) / 2
        let y = max(0, (stage.size.height - 32) / 2)
        compact.frame = CGRect(
            x: x,
            y: y,
            width: tileWidth,
            height: 32
        )
        if tileWidth >= 64 {
            compactLine.isHidden = false
            compactLine.frame = CGRect(
                x: 12,
                y: 14,
                width: min(40, tileWidth - 56),
                height: 4
            )
        } else {
            compactLine.isHidden = true
        }
        compactMark.isHidden = false
        compactMark.bounds = CGRect(
            origin: .zero,
            size: CGSize(width: 24, height: 14)
        )
        compactMark.center = CGPoint(x: tileWidth - 24, y: 16)
    }
}
#endif
