#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// A local, interactive prefix of the Suggestions category switches.
@MainActor
final class UKFirstRunSuggestionTypesDemo: UIView, UKFirstRunDemoHosting {
    private static let identifierPrefix = "fst.first-run.demo.suggestions-global-filter"
    private let block = UIView()
    private let card = UKFirstRunModalCard()
    private let rows: [(type: SuggestionCategoryType, row: UKToggleRow)]
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var rowHeights: [CGFloat] = []
    private var visibleCount = 0

    /// Creates thirteen independent switches in catalogue order, initially on.
    init() {
        rows = SuggestionCategoryType.allCases.map { type in
            let row = UKToggleRow(
                title: type.label,
                hint: type.filterDescription,
                identifier: "\(Self.identifierPrefix).toggle.\(type.rawValue)",
                accessibilityHint: type.filterDescription,
                visual: nil,
                accessibilityLabel: type.label,
                metrics: .lesson
            )
            row.toggle.setOn(true, animated: false)
            row.translatesAutoresizingMaskIntoConstraints = true
            return (type, row)
        }
        super.init(frame: .zero)
        accessibilityIdentifier = Self.identifierPrefix
        card.translatesAutoresizingMaskIntoConstraints = true
        card.layoutMargins = UIEdgeInsets(
            top: 0, left: UKGroupSectionView.formInset,
            bottom: 0, right: UKGroupSectionView.formInset
        )
        addSubview(card)
        block.translatesAutoresizingMaskIntoConstraints = true
        card.contentView.addSubview(block)
        rows.forEach { block.addSubview($0.row) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        var minimumHeight: CGFloat = 180
        traits.performAsCurrent {
            let nearFC = UKToggleRow(
                title: SuggestionCategoryType.nearFC.label,
                hint: SuggestionCategoryType.nearFC.filterDescription,
                identifier: "fst.first-run.demo.suggestions-global-filter.measure",
                accessibilityHint: SuggestionCategoryType.nearFC.filterDescription,
                visual: nil,
                accessibilityLabel: SuggestionCategoryType.nearFC.label,
                metrics: .lesson
            )
            minimumHeight = max(
                180,
                ceil(nearFC.systemLayoutSizeFitting(
                    CGSize(
                        width: 240,
                        height: UIView.layoutFittingCompressedSize.height
                    ),
                    withHorizontalFittingPriority: .required,
                    verticalFittingPriority: .fittingSizeLevel
                ).height)
            )
        }
        return FirstRunDemoMetrics(
            minimumHeight: minimumHeight,
            minimumWidth: 240,
            preferredHeight: 300,
            fit: .reflow,
            interactive: true
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        type(of: self).firstRunDemoMetrics(for: traitCollection)
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        solveFit()
        setNeedsLayout()
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        [(block, 0)]
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        min(
            CGFloat(FirstRunMotion.entranceRise),
            max(0, bounds.maxY - block.frame.maxY)
        )
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        guard !active else { return }
        block.layer.removeAllAnimations()
        block.alpha = 1
        block.transform = .identity
    }

    func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool {
        rows.contains {
            !$0.row.isHidden
                && $0.row.toggle.convert($0.row.toggle.bounds, to: self).contains(point)
        }
    }

    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        let contentWidth = max(
            0, width - card.layoutMargins.left - card.layoutMargins.right
        )
        guard contentWidth > 0, let first = rows.first else { return nil }
        let singleRow = ceil(first.row.systemLayoutSizeFitting(
            CGSize(width: contentWidth, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height)
        return singleRow + card.layoutMargins.top + card.layoutMargins.bottom
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        solveFit()
        layoutRows()
    }

    private func solveFit() {
        let width = max(
            0, stage.size.width - card.layoutMargins.left - card.layoutMargins.right
        )
        guard width > 0 else { return }
        rowHeights = rows.map {
            ceil($0.row.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height)
        }
        let fitted = FirstRunDemoRowsFit.count(
            availableHeight: Double(stage.size.height),
            rowHeights: rowHeights.map(Double.init),
            spacing: 0
        )
        visibleCount = rows.isEmpty ? 0 : max(1, fitted)
    }

    private func layoutRows() {
        let outerWidth = max(0, bounds.width)
        let width = max(
            0, outerWidth - card.layoutMargins.left - card.layoutMargins.right
        )
        let visibleHeights = rowHeights.prefix(visibleCount)
        let height = visibleHeights.reduce(0, +)
        let top = max(0, (bounds.height - height) / 2)
        card.frame = CGRect(x: 0, y: top, width: outerWidth, height: height)
        card.setNeedsLayout()
        card.layoutIfNeeded()
        block.frame = CGRect(x: 0, y: 0, width: width, height: height)
        var y: CGFloat = 0
        for (index, item) in rows.enumerated() {
            let visible = index < visibleCount
            item.row.isHidden = !visible
            item.row.accessibilityElementsHidden = !visible
            guard visible, rowHeights.indices.contains(index) else { continue }
            item.row.frame = CGRect(
                x: 0, y: y, width: width, height: rowHeights[index]
            )
            y += rowHeights[index]
        }
        isAccessibilityElement = false
        accessibilityElements = rows.prefix(visibleCount).map(\.row)
    }
}
#endif
