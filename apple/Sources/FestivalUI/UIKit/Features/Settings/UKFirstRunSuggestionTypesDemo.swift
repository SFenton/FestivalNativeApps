#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// A local, interactive prefix of the Suggestions category switches.
@MainActor
final class UKFirstRunSuggestionTypesDemo: UIView, UKFirstRunDemoHosting {
    private static let identifierPrefix = "fst.first-run.demo.suggestions-global-filter"
    private let block = UIView()
    private let formSection = UKFirstRunFormSectionView(
        title: "Filters",
        footer: "Turn whole suggestion categories on or off.",
        headerIdentifier: "\(identifierPrefix).heading",
        cardIdentifier: "\(identifierPrefix).card",
        footerIdentifier: "\(identifierPrefix).footer"
    )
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
        formSection.translatesAutoresizingMaskIntoConstraints = true
        addSubview(formSection)
        block.translatesAutoresizingMaskIntoConstraints = true
        formSection.card.contentView.addSubview(block)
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
        [(formSection, 0)]
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        min(
            CGFloat(FirstRunMotion.entranceRise),
            max(0, bounds.maxY - formSection.frame.maxY)
        )
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        guard !active else { return }
        formSection.layer.removeAllAnimations()
        formSection.alpha = 1
        formSection.transform = .identity
    }

    func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool {
        rows.contains {
            !$0.row.isHidden
                && $0.row.toggle.convert($0.row.toggle.bounds, to: self).contains(point)
        }
    }

    /// Measures the full wrapped form for accessibility-size scrolling.
    ///
    /// At standard text sizes, returns `nil` so the demo drops rows cleanly to fit the
    /// stage height instead of inflating a clipped scrolling viewport.
    ///
    /// - Parameter width: Offered demo width.
    /// - Returns: The complete form height at accessibility text sizes, or `nil`.
    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        guard traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        else { return nil }
        let contentWidth = max(0, width - 2 * UKGroupSectionView.formInset)
        guard contentWidth > 0, !rows.isEmpty else { return nil }
        let rowsHeight = rows.reduce(CGFloat.zero) {
            $0 + ceil($1.row.systemLayoutSizeFitting(
                CGSize(
                    width: contentWidth,
                    height: UIView.layoutFittingCompressedSize.height
                ),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height)
        }
        return formSection.fittingHeight(
            width: width,
            contentHeight: rowsHeight,
            showHeader: true,
            showFooter: true,
            compact: false
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        solveFit()
        layoutRows()
    }

    private func solveFit() {
        let width = max(0, stage.size.width - 2 * UKGroupSectionView.formInset)
        guard width > 0 else { return }
        rowHeights = rows.map {
            ceil($0.row.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height)
        }
        let compact = stage.size.height < 220
        let chromeHeight = formSection.fittingHeight(
            width: stage.size.width,
            contentHeight: 0,
            showHeader: true,
            showFooter: !compact,
            compact: compact
        )
        let fitted = FirstRunDemoRowsFit.count(
            availableHeight: Double(max(0, stage.size.height - chromeHeight)),
            rowHeights: rowHeights.map(Double.init),
            spacing: 0
        )
        visibleCount = rows.isEmpty ? 0 : max(1, fitted)
    }

    private func layoutRows() {
        let outerWidth = max(0, bounds.width)
        let width = max(0, outerWidth - 2 * UKGroupSectionView.formInset)
        let visibleHeights = rowHeights.prefix(visibleCount)
        let rowsHeight = visibleHeights.reduce(0, +)
        let compact = stage.size.height < 220
        formSection.setCompactSpacing(compact)
        formSection.setFooterVisible(!compact)
        let height = formSection.fittingHeight(
            width: outerWidth,
            contentHeight: rowsHeight,
            showHeader: true,
            showFooter: !compact,
            compact: compact
        )
        let top = max(0, (bounds.height - height) / 2)
        formSection.frame = CGRect(x: 0, y: top, width: outerWidth, height: height)
        formSection.setNeedsLayout()
        formSection.layoutIfNeeded()
        block.frame = CGRect(x: 0, y: 0, width: width, height: rowsHeight)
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
        var sectionElements: [Any] = [formSection.headerLabel]
            + rows.prefix(visibleCount).map(\.row)
        if !compact {
            sectionElements.append(formSection.footerLabel)
        }
        formSection.accessibilityElements = sectionElements
        accessibilityElements = sectionElements
    }
}
#endif
