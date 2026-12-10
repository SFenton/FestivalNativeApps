#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// Interactive Sort Songs lesson built from the production radio rows and direction control.
@MainActor
final class UKFirstRunSortDemo: UIView, UKFirstRunDemoHosting {
    private struct Fit {
        let rowCount: Int
        let showsHint: Bool
        let showsDirection: Bool
        let name: String
    }

    private let session: FestivalSession
    private let sessionObservation = UKObservationBag()
    private let scroll = UKScrollView()
    private let modeGroup = UIView()
    private let header: UKSectionHeaderView
    private var rowViews: [SongSortMode: UKRadioRow] = [:]
    private let direction: UKSortDirectionControl
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var modes: [SongSortMode] = [.title, .artist, .year]
    private var selectedMode: SongSortMode = .title
    private var ascending = false
    private var fit = Fit(rowCount: 3, showsHint: true, showsDirection: true, name: "C1")
    private var visibleModes: [SongSortMode] = []
    private var fitRung = "C1"

    /// Creates the local Sort lesson.
    init(session: FestivalSession) {
        self.session = session
        header = UKSectionHeaderView(
            "Mode", subtitle: "Choose which property to sort the song list by.",
            identifier: "fst.first-run.demo.songs-sort.mode.heading",
            subtitleIdentifier: "fst.first-run.demo.songs-sort.mode.hint"
        )
        direction = UKSortDirectionControl(
            ascending: false, identifier: "fst.first-run.demo.songs-sort.direction",
            heading: "Sort Direction",
            ascendingDetail: "Ascending (A–Z, low–high)",
            descendingDetail: "Descending (Z–A, high–low)"
        )
        super.init(frame: .zero)
        accessibilityIdentifier = "fst.first-run.demo.songs-sort.root"
        header.accessibilityTraits = .header
        modeGroup.accessibilityIdentifier = "fst.first-run.demo.songs-sort.mode"
        modeGroup.translatesAutoresizingMaskIntoConstraints = true
        header.translatesAutoresizingMaskIntoConstraints = true
        direction.translatesAutoresizingMaskIntoConstraints = true
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.alwaysBounceVertical = false
        addSubview(scroll)
        scroll.addSubview(modeGroup)
        scroll.addSubview(direction)
        modeGroup.addSubview(header)
        rebuildRows()
        direction.onChange = { [weak self] value in
            self?.ascending = value
            self?.setNeedsLayout()
        }
        sessionObservation.observe { [weak self] in
            _ = session.selectedPlayer
            _ = session.playerLoadState
            self?.refreshPlayerModes()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: traits.preferredContentSizeCategory.isAccessibilityCategory ? 64 : 176,
            minimumWidth: 220,
            preferredHeight: 330, fit: .reflow, interactive: true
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
        [(modeGroup, 0), (direction, 0.3)]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let signature = LayoutSignature(
            size: bounds.size, stage: stage.size, modes: modes, selected: selectedMode,
            ascending: ascending, category: traitCollection.preferredContentSizeCategory
        )
        // Child layout can re-dirty this view; identical inputs must not re-solve forever.
        guard signature != lastLayout else { return }
        if lastLayout?.category != signature.category { sizingHeaders = [:] }
        lastLayout = signature
        scroll.frame = bounds
        solveFit()
        layoutFit()
        accessibilityValue = fitRung
    }

    private struct LayoutSignature: Equatable {
        let size: CGSize
        let stage: CGSize
        let modes: [SongSortMode]
        let selected: SongSortMode
        let ascending: Bool
        let category: UIContentSizeCategory
    }

    private var lastLayout: LayoutSignature?
    private var sizingHeaders: [Bool: UKSectionHeaderView] = [:]

    private func refreshPlayerModes() {
        let available = session.selectedPlayer != nil && session.playerLoadState == .available
        let next: [SongSortMode] = available
            ? [.title, .artist, .year, .hasFC] : [.title, .artist, .year]
        guard next != modes else { return }
        modes = next
        if !next.contains(selectedMode) { selectedMode = .title }
        rebuildRows()
        solveFit()
        setNeedsLayout()
    }

    private func rebuildRows() {
        rowViews.values.forEach { $0.removeFromSuperview() }
        rowViews = [:]
        for mode in modes {
            let row = UKRadioRow(
                title: mode.label, subtitle: nil,
                identifier: "fst.first-run.demo.songs-sort.mode.\(mode.rawValue)",
                density: .compact
            )
            row.isSelected = mode == selectedMode
            row.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                guard self.selectedMode != mode else { return }
                self.selectedMode = mode
                self.updateSelection()
            }, for: .touchUpInside)
            rowViews[mode] = row
            modeGroup.addSubview(row)
        }
        updateSelection()
    }

    private func updateSelection() {
        rowViews.forEach { $0.value.isSelected = $0.key == selectedMode }
        solveFit()
        setNeedsLayout()
    }

    private func solveFit() {
        let width = max(0, stage.size.width)
        guard width > 0 else { return }
        let full = candidate(rowCount: modes.count, showsHint: true, direction: true, name: "C1", width: width)
        var candidates = [full]
        candidates.append(candidate(
            rowCount: modes.count, showsHint: false, direction: true, name: "C2", width: width
        ))
        if modes.count > 1 {
            candidates += stride(from: modes.count - 1, through: 1, by: -1).map {
                candidate(rowCount: $0, showsHint: false, direction: true, name: "C\(modes.count - $0 + 2)", width: width)
            }
        }
        candidates.append(candidate(rowCount: 1, showsHint: false, direction: false, name: "floor", width: width))
        fit = candidates.first { height(of: $0, width: width) + 24 <= stage.size.height }
            ?? candidates.last!
        fitRung = fit.name
        let selectedIndex = modes.firstIndex(of: selectedMode) ?? 0
        if selectedIndex < fit.rowCount {
            visibleModes = Array(modes.prefix(fit.rowCount))
        } else {
            visibleModes = Array(modes[(selectedIndex - fit.rowCount + 1)...selectedIndex])
        }
    }

    private func candidate(
        rowCount: Int, showsHint: Bool, direction: Bool, name: String, width: CGFloat
    ) -> Fit {
        Fit(
            rowCount: rowCount, showsHint: showsHint,
            showsDirection: direction, name: name
        )
    }

    private func height(of candidate: Fit, width: CGFloat) -> CGFloat {
        let headerHeight = measuredHeader(showsHint: candidate.showsHint, width: width)
        let rows = modes.prefix(candidate.rowCount).reduce(CGFloat(0)) { total, mode in
            total + max(44, rowViews[mode]?.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height ?? 44)
        }
        let headingToRows: CGFloat = headerHeight > 0 ? 8 : 0
        let directionHeight = candidate.showsDirection
            ? direction.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height + 12 : 0
        return headerHeight + headingToRows + rows + directionHeight
    }

    private func measuredHeader(showsHint: Bool, width: CGFloat) -> CGFloat {
        let label = sizingHeaders[showsHint] ?? UKSectionHeaderView(
            "Mode",
            subtitle: showsHint ? "Choose which property to sort the song list by." : nil
        )
        sizingHeaders[showsHint] = label
        return label.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
    }

    private func layoutFit() {
        let width = bounds.width
        let headerHeight = measuredHeader(showsHint: fit.showsHint, width: width)
        header.setSubtitleVisible(fit.showsHint)
        var y: CGFloat = 0
        header.frame = CGRect(x: 0, y: y, width: width, height: headerHeight)
        header.layoutIfNeeded()
        y += headerHeight + (headerHeight > 0 ? 8 : 0)
        for (mode, row) in rowViews where !visibleModes.contains(mode) {
            row.isHidden = true
            row.accessibilityElementsHidden = true
            row.removeFromSuperview()
        }
        // Lay out in `visibleModes` order; dictionary iteration order is unspecified.
        for mode in visibleModes {
            guard let row = rowViews[mode] else { continue }
            if row.superview == nil { modeGroup.addSubview(row) }
            row.isHidden = false
            row.accessibilityElementsHidden = false
            let height = max(44, row.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height)
            row.frame = CGRect(x: 0, y: y, width: width, height: height)
            row.layoutIfNeeded()
            y += height
        }
        modeGroup.frame = CGRect(x: 0, y: 0, width: width, height: y)
        modeGroup.accessibilityElements = [header] + visibleModes.compactMap { rowViews[$0] }
        if fit.showsDirection {
            y += 12
            let directionHeight = direction.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
            direction.isHidden = false
            direction.accessibilityElementsHidden = false
            if direction.superview == nil { scroll.addSubview(direction) }
            direction.frame = CGRect(x: 0, y: modeGroup.frame.height + 12, width: width, height: directionHeight)
            direction.layoutIfNeeded()
            y += directionHeight
        } else {
            direction.isHidden = true
            direction.accessibilityElementsHidden = true
            direction.removeFromSuperview()
        }
        let contentHeight = max(y, 44)
        let origin = max(0, (bounds.height - contentHeight) / 2)
        modeGroup.frame.origin.y = origin
        if fit.showsDirection { direction.frame.origin.y = origin + direction.frame.origin.y }
        scroll.isScrollEnabled = contentHeight > bounds.height
        scroll.contentSize = CGSize(width: width, height: contentHeight)
    }
}
#endif
