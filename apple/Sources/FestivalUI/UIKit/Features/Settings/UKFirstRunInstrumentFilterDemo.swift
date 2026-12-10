#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// Shared live instrument-filter lesson for Songs and Suggestions first-run demos.
@MainActor
final class UKFirstRunInstrumentFilterDemo: UIView, UKFirstRunDemoHosting {
    enum Heading {
        case perInstrument
        case fixed(String)

        func text(for instrument: Instrument?) -> String {
            switch self {
            case .perInstrument: "\(instrument?.label ?? "Instrument") Filters"
            case let .fixed(text): text
            }
        }
    }

    private struct Toggle {
        let key: String
        let title: String
        let hint: String
    }

    private static let toggles = [
        Toggle(
            key: "season", title: "Season",
            hint: "Filter by the season in which the score was achieved."
        ),
        Toggle(
            key: "percentile", title: "Percentile",
            hint: "Show or hide songs based on their leaderboard ranking bracket."
        ),
        Toggle(
            key: "stars", title: "Stars",
            hint: "Filter songs by the number of stars on your high score."
        ),
        Toggle(
            key: "intensity", title: "Song Intensity",
            hint: "Filter by the song's difficulty rating for the selected instrument."
        ),
    ]

    private let headingMode: Heading
    private let identifierPrefix: String
    private let instruments: [Instrument]
    private let selector: UKInstrumentSelectorView
    private let contentGroup = UIView()
    private let headingLabel = UKLabel("", style: .callout, weight: .bold)
    private var rows: [String: UKToggleRow] = [:]
    private var values: [Instrument: [String: Bool]] = [:]
    private var selected: Instrument?
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var fit = FirstRunFilterDemoFit.Result(showsHeading: false, rowCount: 0)

    /// Creates the shared Songs/Suggestions lesson.
    init(
        heading: Heading = .perInstrument,
        instruments: [Instrument] = Instrument.allCases.filter(UKSettings.visibleInstruments().contains),
        identifierPrefix: String = "fst.first-run.demo.songs-filter"
    ) {
        headingMode = heading
        self.identifierPrefix = identifierPrefix
        self.instruments = instruments
        selected = instruments.first
        selector = UKInstrumentSelectorView(
            instruments: instruments, selected: instruments.first,
            required: false, compact: nil, deferSelection: false, look: .graph,
            keyboardIcon: false, selectionAnimationSeconds: 0.15, selectionUsesCSSEase: true,
            identifier: "\(identifierPrefix).instrument"
        )
        super.init(frame: .zero)
        accessibilityIdentifier = identifierPrefix
        selector.accessibilityIdentifier = "\(identifierPrefix).instrument"
        selector.translatesAutoresizingMaskIntoConstraints = true
        contentGroup.translatesAutoresizingMaskIntoConstraints = true
        headingLabel.translatesAutoresizingMaskIntoConstraints = true
        headingLabel.accessibilityIdentifier = "\(identifierPrefix).heading"
        headingLabel.accessibilityTraits = .header
        headingLabel.adjustsFontForContentSizeCategory = true
        addSubview(selector)
        addSubview(contentGroup)
        contentGroup.addSubview(headingLabel)
        for definition in Self.toggles {
            let row = UKToggleRow(
                title: definition.title, hint: definition.hint,
                identifier: "\(identifierPrefix).toggle.\(definition.key)",
                accessibilityHint: definition.hint, visual: nil,
                accessibilityLabel: definition.title, metrics: .lesson
            )
            row.toggle.addAction(UIAction { [weak self] _ in
                guard let self, let selected = self.selected else { return }
                var chart = self.values[selected] ?? Self.defaults
                chart[definition.key] = row.toggle.isOn
                self.values[selected] = chart
            }, for: .valueChanged)
            row.toggle.accessibilityHint = definition.hint
            row.toggle.onTintColor = UKAccessibility.formControlTint(traitCollection)
            rows[definition.key] = row
            contentGroup.addSubview(row)
            row.translatesAutoresizingMaskIntoConstraints = true
        }
        selector.onSelect = { [weak self] instrument in
            self?.select(instrument)
        }
        applySelection(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: traits.preferredContentSizeCategory.isAccessibilityCategory ? 64 : 160,
            minimumWidth: 176,
            preferredHeight: 300, fit: .reflow, interactive: true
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
        [(selector, 0), (contentGroup, FirstRunMotion.demoGroupDelaySeconds)]
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        if !active {
            contentGroup.layer.removeAllAnimations()
            contentGroup.alpha = 1
            contentGroup.transform = .identity
        }
    }

    func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool {
        rows.values.contains {
            let frame = $0.toggle.convert($0.toggle.bounds, to: self)
            return frame.contains(point)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        solveFit()
        layoutFit()
    }

    private static let defaults = [
        "season": false,
        "percentile": false,
        "stars": true,
        "intensity": false,
    ]

    private func select(_ instrument: Instrument?) {
        selected = instrument
        selector.selected = instrument
        let hadContent = !contentGroup.isHidden
        applySelection(animated: true)
        solveFit()
        setNeedsLayout()
        if instrument != nil, !hadContent,
           FirstRunMotion.entranceAnimates(
               reduceMotion: UKAccessibility.reduceMotion,
               stillBackground: DebugAnimationOverride.stillBackground
           ) {
            contentGroup.alpha = 0
            contentGroup.transform = CGAffineTransform(translationX: 0, y: 12)
            let animator = UIViewPropertyAnimator(
                duration: FirstRunMotion.entranceSeconds,
                controlPoint1: CGPoint(x: 0, y: 0),
                controlPoint2: CGPoint(x: 0.58, y: 1)
            ) {
                self.contentGroup.alpha = 1
                self.contentGroup.transform = .identity
            }
            animator.startAnimation(afterDelay: FirstRunMotion.demoGroupDelaySeconds)
        }
        if UIAccessibility.isVoiceOverRunning, let instrument {
            UIAccessibility.post(
                notification: .announcement,
                argument: headingMode.text(for: instrument)
            )
        }
    }

    private func applySelection(animated: Bool) {
        headingLabel.text = headingMode.text(for: selected)
        let chartValues = selected.flatMap { values[$0] } ?? Self.defaults
        for definition in Self.toggles {
            rows[definition.key]?.toggle.setOn(
                chartValues[definition.key] ?? false, animated: animated && !UKAccessibility.reduceMotion
            )
        }
        contentGroup.isHidden = selected == nil
    }

    private func solveFit() {
        let width = max(0, stage.size.width)
        guard width > 0 else { return }
        let headingHeight = headingLabel.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        ).height
        let heights = Self.toggles.map {
            rows[$0.key]?.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height ?? 44
        }
        fit = FirstRunFilterDemoFit.solve(
            availableHeight: Double(stage.size.height),
            hasSelection: selected != nil,
            selectorHeight: 64, headingHeight: Double(ceil(headingHeight)),
            selectorGap: 8, headingGap: 4,
            rowHeights: heights.map(Double.init)
        )
    }

    private func layoutFit() {
        let width = bounds.width
        let selectorHeight: CGFloat = 64
        let headingHeight = fit.showsHeading ? ceil(headingLabel.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        ).height) : 0
        var rowsHeight: CGFloat = 0
        let rowHeights = Self.toggles.map {
            max(44, rows[$0.key]?.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height ?? 44)
        }
        for (index, definition) in Self.toggles.enumerated() {
            let visible = index < fit.rowCount
            rows[definition.key]?.isHidden = !visible
            if visible { rowsHeight += rowHeights[index] }
        }
        headingLabel.isHidden = !fit.showsHeading
        let groupHeight = (fit.showsHeading ? headingHeight + 4 : 0) + rowsHeight
        let totalHeight = selectorHeight + (selected == nil ? 0 : 8 + groupHeight)
        let top = max(0, (bounds.height - totalHeight) / 2)
        selector.frame = CGRect(x: 0, y: top, width: width, height: selectorHeight)
        selector.setNeedsLayout()
        selector.layoutIfNeeded()
        contentGroup.frame = CGRect(
            x: 0, y: top + selectorHeight + (selected == nil ? 0 : 8),
            width: width, height: groupHeight
        )
        var y: CGFloat = 0
        if fit.showsHeading {
            headingLabel.frame = CGRect(x: 0, y: 0, width: width, height: headingHeight)
            y = headingHeight + 4
        }
        for (index, definition) in Self.toggles.enumerated() where index < fit.rowCount {
            let height = rowHeights[index]
            rows[definition.key]?.frame = CGRect(x: 0, y: y, width: width, height: height)
            y += height
        }
        contentGroup.isHidden = selected == nil
    }
}
#endif
