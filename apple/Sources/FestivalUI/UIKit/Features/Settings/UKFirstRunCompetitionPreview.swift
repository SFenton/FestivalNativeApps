#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// Measured ranking and rival phases for the Compete Hub first-run lesson.
@MainActor
final class UKFirstRunCompetitionPreview:
    UKFirstRunRivalPlaybackView, UKFirstRunDemoHosting
{
    private struct Measurements {
        let rankingRows: [CGFloat]
        let playerRow: CGFloat
        let rankingHeader: CGFloat
        let rivalRow: CGFloat
        let rivalHeading: CGFloat
    }

    private struct MeasurementKey: Hashable {
        let width: Int
        let category: String
    }

    private static let identifier = "fst.first-run.demo.compete-hub"
    private let rankingPhase = UIView()
    private let rankingHeader = UKInstrumentSectionHeaderView(
        title: Instrument.lead.label, instrument: .lead, variant: .leaderboard
    )
    private let measurementHost = UIView()
    private let leaderboard = UKGroupSectionView(
        rows: .flush(separatorInset: UKLeaderboardMetrics.horizontalPadding)
    )
    private let rivals = UIView()
    private var rivalGroups: [UKFirstRunRivalRowGroup] = []
    private var solution = FirstRunCompeteHubFit.Solution(
        rankingRows: 0, rivals: nil, rankingHeight: 0, rivalsHeight: 0
    )
    private var showsRivals = false
    private var measurementCache: [MeasurementKey: Measurements] = [:]
    private var metricsCache: [MeasurementKey: FirstRunDemoMetrics] = [:]
    private var hasRevealed = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = Self.identifier
        rankingPhase.accessibilityIdentifier = "\(Self.identifier).leaderboard"
        rankingHeader.accessibilityIdentifier = "\(Self.identifier).leaderboard.header"
        leaderboard.accessibilityIdentifier = "\(Self.identifier).leaderboard.card"
        rivals.accessibilityIdentifier = "\(Self.identifier).rivals"
        rankingHeader.translatesAutoresizingMaskIntoConstraints = true
        leaderboard.translatesAutoresizingMaskIntoConstraints = true
        measurementHost.isHidden = true
        measurementHost.translatesAutoresizingMaskIntoConstraints = true
        rankingPhase.addSubview(rankingHeader)
        rankingPhase.addSubview(leaderboard)
        addSubview(rankingPhase)
        addSubview(rivals)
        addSubview(measurementHost)
        rebuildLeaderboard(count: 0)
        rebuildRivals(.init(above: 1, below: 1))
        commitPhase(showsRivals: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: UKFirstRunDemoHosting

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: 200, minimumWidth: 240,
            preferredHeight: 259, fit: .reflow
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        let width: CGFloat = 240
        let key = measurementKey(for: width)
        if let cached = metricsCache[key] { return cached }
        let measurements = measure(at: width)
        let twoRankings = measurements.rankingRows.prefix(2).reduce(0, +)
            + measurements.playerRow + measurements.rankingHeader
            + UKInstrumentSectionHeaderView.spacingToCard
            + 2 * FestivalLeadingHairline.height
        let fourRankings = measurements.rankingRows.prefix(4).reduce(0, +)
            + measurements.playerRow + measurements.rankingHeader
            + UKInstrumentSectionHeaderView.spacingToCard
            + 4 * FestivalLeadingHairline.height
        let oneAndOne = 2 * (
            measurements.rivalHeading + UKGroupSectionView.paddedRowInset / 2
                + measurements.rivalRow
        ) + 12
        let twoAndOne = 2 * (
            measurements.rivalHeading + UKGroupSectionView.paddedRowInset / 2
        ) + 3 * measurements.rivalRow
            + FestivalLeadingHairline.height + 12
        let metrics = FirstRunDemoMetrics(
            minimumHeight: ceil(max(180, max(twoRankings, oneAndOne) + 12)),
            minimumWidth: 240,
            preferredHeight: ceil(max(fourRankings, twoAndOne) + 12),
            fit: .reflow
        )
        cache(metrics, for: key)
        return metrics
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        let geometryChanged = self.stage != stage
        firstRunApplyStage(stage)
        refit(geometryChanged: geometryChanged)
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        if active, !isFirstRunActive { commitPhase(showsRivals: false) }
        firstRunSetActive(active, animated: animated)
        if active { revealContent() }
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] { [] }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat { 0 }

    // MARK: Playback

    override var firstRunHasAutomaticWork: Bool {
        solution.rankingRows != nil && solution.rivals != nil
    }

    override var firstRunAnimatedViews: [UIView] {
        [rankingPhase, rivals] + rivalGroups.flatMap {
            [$0.section, $0.section.cardView] + $0.slots
        }
    }

    override func firstRunResetStillState() {
        commitPhase(showsRivals: false)
    }

    override func firstRunPerformSwap() async {
        guard firstRunHasAutomaticWork else { return }
        let outgoing = showsRivals ? rivals : rankingPhase
        let incoming = showsRivals ? rankingPhase : rivals
        let outgoingDrop = min(
            6, max(0, bounds.maxY - outgoing.convert(outgoing.bounds, to: self).maxY)
        )
        firstRunFade([outgoing], alpha: 0, drop: outgoingDrop)
        do { try await Task.sleep(for: FirstRunDemoTiming.fade) }
        catch {
            settleFirstRunMotion()
            return
        }
        incoming.isHidden = false
        incoming.alpha = 0
        incoming.transform = CGAffineTransform(translationX: 0, y: min(
            6, max(0, bounds.maxY - incoming.convert(incoming.bounds, to: self).maxY)
        ))
        outgoing.isHidden = true
        outgoing.alpha = 1
        outgoing.transform = .identity
        showsRivals.toggle()
        updateSnapshot()
        setNeedsLayout()
        firstRunFade([incoming], alpha: 1)
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = min(472, bounds.width)
        guard width > 0 else { return }
        let x = (bounds.width - width) / 2
        let headerHeight = ceil(UKSelfSizing.fittingHeight(of: rankingHeader, width: width))
        let cardHeight = ceil(leaderboard.fittedHeight(at: width))
        let rankingHeight = headerHeight
            + UKInstrumentSectionHeaderView.spacingToCard + cardHeight
        rankingPhase.frame = CGRect(
            x: x, y: max(0, (bounds.height - rankingHeight) / 2),
            width: width, height: rankingHeight
        )
        rankingHeader.frame = CGRect(x: 0, y: 0, width: width, height: headerHeight)
        leaderboard.frame = CGRect(
            x: 0, y: headerHeight + UKInstrumentSectionHeaderView.spacingToCard,
            width: width, height: cardHeight
        )
        rankingHeader.layoutIfNeeded()
        leaderboard.layoutIfNeeded()

        let heights = rivalGroups.map { ceil($0.section.fittedHeight(at: width)) }
        let rivalHeight = heights.reduce(0, +)
            + 12 * CGFloat(max(0, rivalGroups.count - 1))
        let rivalY = max(0, (bounds.height - rivalHeight) / 2)
        rivals.frame = CGRect(
            x: x, y: rivalY, width: width, height: rivalHeight
        )
        var y: CGFloat = 0
        for (group, height) in zip(rivalGroups, heights) {
            group.section.frame = CGRect(x: 0, y: y, width: width, height: height)
            group.section.layoutIfNeeded()
            y += height + 12
        }
        updateSnapshot()
    }

    private func refit(geometryChanged: Bool) {
        guard stage.size.width > 0, stage.size.height > 0 else { return }
        let width = min(472, stage.size.width)
        let measurements = measure(at: width)
        let next = FirstRunCompeteHubFit.solve(
            fitHeight: Double(max(0, stage.size.height - 12)),
            rankingRowHeights: measurements.rankingRows.map(Double.init),
            playerRowHeight: Double(measurements.playerRow),
            rankingHeaderHeight: Double(measurements.rankingHeader),
            rankingHeaderGap: Double(UKInstrumentSectionHeaderView.spacingToCard),
            rivalRowHeight: Double(measurements.rivalRow),
            headingHeight: Double(measurements.rivalHeading)
        )
        let changed = next.rankingRows != solution.rankingRows
            || next.rivals != solution.rivals
        solution = next
        if let rankingRows = next.rankingRows {
            rebuildLeaderboard(count: rankingRows)
        } else {
            leaderboard.setRows([])
        }
        if let rivals = next.rivals {
            rebuildRivals(rivals)
        }
        commitPhase(showsRivals: next.rivals == nil ? false : showsRivals)
        if changed {
            firstRunRestartClock()
        } else if geometryChanged {
            firstRunSettleAfterGeometryChange()
        }
        setNeedsLayout()
    }

    private func measure(at width: CGFloat) -> Measurements {
        let key = measurementKey(for: width)
        if let cached = measurementCache[key] { return cached }
        let entries = FirstRunDemoPool.rankings
            .map { entry -> CGFloat in
                let row = UKFirstRunRankingsPreview.rankingRows(
                    [entry], showsSongsColumn: false
                )[0]
                return settledHeight(of: row, width: width)
            }
        let player = UKFirstRunRankingsPreview.rankingRows(
            [FirstRunDemoPool.rankingNeighborhood[3]], showsSongsColumn: false
        )[0]
        let rankingHeader = UKInstrumentSectionHeaderView(
            title: Instrument.lead.label, instrument: .lead, variant: .leaderboard
        )
        let rivals = FirstRunDemoPool.rivalsAbove + FirstRunDemoPool.rivalsBelow
        let rivalHeight = rivals.map { entry -> CGFloat in
            let row = UKRivalRowView(
                displayName: entry.displayName,
                behindCount: entry.behindCount,
                aheadCount: entry.aheadCount,
                direction: .above,
                identifier: ""
            )
            return settledHeight(
                of: UKGroupSectionView.paddedRow(row), width: width
            )
        }.max() ?? 58
        let heading = [
            UKSectionHeaderView("Above You"),
            UKSectionHeaderView("Below You"),
        ].map { settledHeight(of: $0, width: max(1, width - 8)) }.max() ?? 21
        let result = Measurements(
            rankingRows: entries,
            playerRow: settledHeight(of: player, width: width),
            rankingHeader: settledHeight(of: rankingHeader, width: width),
            rivalRow: rivalHeight,
            rivalHeading: heading
        )
        if measurementCache.count >= 8 { measurementCache.removeAll(keepingCapacity: true) }
        measurementCache[key] = result
        return result
    }

    private func measurementKey(for width: CGFloat) -> MeasurementKey {
        let scale = window?.screen.scale ?? UIScreen.main.scale
        return MeasurementKey(
            width: Int((width * scale).rounded()),
            category: traitCollection.preferredContentSizeCategory.rawValue
        )
    }

    private func cache(_ metrics: FirstRunDemoMetrics, for key: MeasurementKey) {
        if metricsCache.count >= 8 { metricsCache.removeAll(keepingCapacity: true) }
        metricsCache[key] = metrics
    }

    private func settledHeight(of view: UIView, width: CGFloat) -> CGFloat {
        view.traitOverrides.preferredContentSizeCategory =
            traitCollection.preferredContentSizeCategory
        let translatedForMeasurement = view.translatesAutoresizingMaskIntoConstraints
        view.translatesAutoresizingMaskIntoConstraints = true
        measurementHost.addSubview(view)
        view.frame = CGRect(x: 0, y: 0, width: width, height: 1)
        view.updateTraitsIfNeeded()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        let height = UKSelfSizing.fittingHeight(of: view, width: width)
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = translatedForMeasurement
        return height
    }

    private func rebuildLeaderboard(count: Int) {
        let entries = Array(FirstRunDemoPool.rankings.prefix(count))
            + [FirstRunDemoPool.rankingNeighborhood[3]]
        let rows = UKFirstRunRankingsPreview.rankingRows(
            entries, showsSongsColumn: false
        )
        for (row, entry) in zip(rows, entries) {
            row.accessibilityIdentifier = entry.isPlayer
                ? "\(Self.identifier).leaderboard.you"
                : "\(Self.identifier).leaderboard.row.\(entry.rank)"
        }
        leaderboard.setRows(rows)
    }

    private func rebuildRivals(_ counts: FirstRunCompeteHubFit.RivalCounts) {
        rivalGroups.forEach { $0.section.removeFromSuperview() }
        rivalGroups = [
            UKFirstRunRivalRowGroup.make(
                title: "Above You", count: counts.above,
                identifierPrefix: "\(Self.identifier).rivals.above"
            ),
            UKFirstRunRivalRowGroup.make(
                title: "Below You", count: counts.below,
                identifierPrefix: "\(Self.identifier).rivals.below"
            ),
        ]
        bind(
            group: rivalGroups[0],
            entries: Array(FirstRunDemoPool.rivalsAbove.prefix(counts.above)),
            direction: .above
        )
        bind(
            group: rivalGroups[1],
            entries: Array(FirstRunDemoPool.rivalsBelow.prefix(counts.below)),
            direction: .below
        )
        rivalGroups.forEach { rivals.addSubview($0.section) }
    }

    private func bind(
        group: UKFirstRunRivalRowGroup,
        entries: [FirstRunDemoPool.RivalEntry],
        direction: RivalDirection
    ) {
        for (index, entry) in entries.enumerated() {
            group.slots[index].accessibilityIdentifier =
                "\(group.section.accessibilityIdentifier ?? "").row.\(index + 1)"
            group.slots[index].setRival(
                entry, direction: direction,
                identifier: group.slots[index].accessibilityIdentifier ?? ""
            )
        }
    }

    private func commitPhase(showsRivals: Bool) {
        self.showsRivals = showsRivals
        rankingPhase.isHidden = showsRivals
        rivals.isHidden = !showsRivals
        rankingPhase.alpha = 1
        rivals.alpha = 1
        rankingPhase.transform = .identity
        rivals.transform = .identity
        updateSnapshot()
    }

    private func updateSnapshot() {
        accessibilityValue = showsRivals ? "rivals" : "leaderboard"
    }

    private func revealContent() {
        guard !hasRevealed else { return }
        hasRevealed = true
        rankingPhase.alpha = 1
        rivals.alpha = 1
    }
}
#endif
