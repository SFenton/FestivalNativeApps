#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Score and ranking guide previews

/// Read-only scores and rankings built from the same production rows as their pages.
@MainActor
final class UKFirstRunRankingsPreview: UIView, UKFirstRunDemoHosting {
    private enum Kind {
        case history, topScores, overview, yourRank

        var isLeaderboard: Bool { self == .overview || self == .yourRank }
    }

    private let kind: Kind
    private let card = UKGroupSectionView(rows: .flush(separatorInset: UKLeaderboardMetrics.horizontalPadding))
    private let pulse = UKRowPulseBorderView()
    private var header: UKInstrumentSectionHeaderView?
    private var rows: [UIView] = []
    private var action: UKPurpleActionButton?
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var visibleRowRange: Range<Int> = 0..<0
    private var fittedHeaderHeight: CGFloat = 0
    private var fittedCardHeight: CGFloat = 0
    private var active = false
    private var pulseEpoch: CFTimeInterval?
    private var accessibilityObserver: UKAccessibilityObserver?
    private nonisolated(unsafe) var sceneObservers: [NSObjectProtocol] = []

    /// Creates a score history, song leaderboard or Leaderboards illustration.
    ///
    /// - Parameter slideID: The slide's registered catalogue identifier.
    init?(slideID: String) {
        switch slideID {
        case "songinfo-view-all": kind = .history
        case "songinfo-top-scores": kind = .topScores
        case "leaderboards-overview", "compete-leaderboards": kind = .overview
        case "leaderboards-your-rank": kind = .yourRank
        default: return nil
        }
        super.init(frame: .zero)
        clipsToBounds = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        translatesAutoresizingMaskIntoConstraints = true
        card.translatesAutoresizingMaskIntoConstraints = true

        switch kind {
        case .history:
            rows = Self.historyRows()
            action = UKPurpleActionButton(
                title: "View All Scores", card: nil, identifier: ""
            )
        case .topScores:
            header = UKInstrumentSectionHeaderView(
                title: Instrument.lead.label, instrument: .lead, variant: .leaderboard
            )
            rows = Self.topScoreRows()
            action = UKPurpleActionButton(
                title: "View Full Leaderboard", card: nil, identifier: ""
            )
        case .overview:
            header = UKInstrumentSectionHeaderView(
                title: Instrument.lead.label, instrument: .lead, variant: .leaderboard
            )
            rows = Self.rankingRows(Array(FirstRunDemoPool.rankings.prefix(8)), showsSongsColumn: false)
            let prefix = "fst.first-run.demo.\(slideID)"
            accessibilityIdentifier = prefix
            header?.accessibilityIdentifier = "\(prefix).header"
            card.accessibilityIdentifier = "\(prefix).card"
            rows.enumerated().forEach { index, row in
                row.accessibilityIdentifier = "\(prefix).row.\(index + 1)"
            }
        case .yourRank:
            rows = Self.rankingRows(FirstRunDemoPool.rankingNeighborhood, showsSongsColumn: false)
            let title = RankingsCountText.viewAllRankings(totalAccounts: 0)
            action = UKPurpleActionButton(
                title: title, card: nil,
                identifier: "fst.first-run.demo.leaderboards-your-rank.view-all"
            )
            card.accessibilityIdentifier = "fst.first-run.demo.leaderboards-your-rank.card"
            for (row, entry) in zip(rows, FirstRunDemoPool.rankingNeighborhood) {
                row.accessibilityIdentifier =
                    "fst.first-run.demo.leaderboards-your-rank.row.\(entry.rank)"
            }
        }
        header?.translatesAutoresizingMaskIntoConstraints = true
        card.setRows(rows)
        card.setAction(action)
        if let header { addSubview(header) }
        addSubview(card)

        if kind == .yourRank, let action {
            pulse.accessibilityIdentifier = "fst.first-run.demo.leaderboards-your-rank.pulse"
            action.ukPin(pulse)
            accessibilityObserver = UKAccessibilityObserver { [weak self] in self?.refreshPulse() }
            let center = NotificationCenter.default
            sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    guard let scene = note.object as? UIScene else { return }
                    let sceneID = ObjectIdentifier(scene)
                    MainActor.assumeIsolated {
                        guard let self, let ownScene = self.window?.windowScene,
                              ObjectIdentifier(ownScene) == sceneID else { return }
                        self.refreshPulse(
                            sceneActive: name == UIScene.didActivateNotification
                        )
                    }
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        sceneObservers.forEach(NotificationCenter.default.removeObserver)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshPulse()
    }

    // MARK: UKFirstRunDemoHosting

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: traits.preferredContentSizeCategory.isAccessibilityCategory ? 64 : 180,
            minimumWidth: 240, preferredHeight: 300,
            fit: .uniform(design: CGSize(width: 520, height: 300), minScale: 0)
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        guard kind.isLeaderboard else {
            return type(of: self).firstRunDemoMetrics(for: traitCollection)
        }
        let width: CGFloat = 240
        let minimumHeight: CGFloat
        let rowHeight = measuredRowHeights(width: width).first ?? 48
        if kind == .yourRank {
            minimumHeight = rowHeight + measuredActionBlock(width: width)
        } else {
            minimumHeight = measuredHeaderHeight(width: width)
                + UKInstrumentSectionHeaderView.spacingToCard + rowHeight
        }
        return FirstRunDemoMetrics(
            minimumHeight: ceilToPixel(minimumHeight),
            minimumWidth: 240, preferredHeight: 300, fit: .reflow
        )
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        guard kind.isLeaderboard else { return }
        solveFit()
        layoutFittedDemo()
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        if kind.isLeaderboard {
            var items: [(UIView, TimeInterval)] = []
            if let header, !header.isHidden {
                items.append((header, 0))
            }
            if let materials = card.cardSurface?.materialEntranceViews {
                let delay = kind == .overview ? FirstRunMotion.rowStaggerSeconds : 0
                items += materials.map { ($0, delay) }
            }
            let visible = Array(rows[visibleRowRange])
            for (index, row) in visible.enumerated() {
                let step = kind == .overview ? index + 1 : index
                let delay = Double(step) * FirstRunMotion.rowStaggerSeconds
                items.append((row, delay))
                // Each divider enters with the row below it.
                if let separator = card.separator(above: row), !separator.isHidden {
                    items.append((separator, delay))
                }
            }
            if let action {
                items.append((
                    action,
                    Double(visible.count) * FirstRunMotion.rowStaggerSeconds
                ))
            }
            return items
        }
        let items = ([header].compactMap { $0 } as [UIView]) + rows + [action].compactMap { $0 }
        return items.enumerated().map {
            ($0.element, Double($0.offset) * FirstRunMotion.staggerSeconds)
        }
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        if card.cardSurface?.materialEntranceViews.contains(where: { $0 === view }) == true {
            return 0
        }
        if view === action { return 9 }
        if rows.contains(where: { $0 === view || card.separator(above: $0) === view }),
           UKFont.isAccessibilitySize(traitCollection) {
            return 8
        }
        return CGFloat(FirstRunMotion.entranceRise)
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        self.active = active
        if active, pulseEpoch == nil { pulseEpoch = CACurrentMediaTime() }
        refreshPulse()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if kind.isLeaderboard {
            solveFit()
            layoutFittedDemo()
        } else {
            layoutLegacyDemo()
        }
    }

    // MARK: Fit

    private func solveFit() {
        let width = stage.size.width > 0 ? stage.size.width : bounds.width
        guard width > 0, stage.size.height > 0 else { return }
        let heights = measuredRowHeights(width: width)
        let scale = window?.screen.scale ?? UIScreen.main.scale
        let headerHeight = measuredHeaderHeight(width: width)

        switch kind {
        case .overview:
            let result = FirstRunRankingsFit.solve(
                availableHeight: Double(stage.size.height),
                headerHeight: Double(headerHeight),
                headerGap: Double(UKInstrumentSectionHeaderView.spacingToCard),
                rowHeights: heights.map(Double.init),
                separatorHeight: Double(FestivalLeadingHairline.height),
                displayScale: Double(scale)
            )
            header?.isHidden = !result.showsHeader
            fittedHeaderHeight = result.showsHeader ? ceil(headerHeight * scale) / scale : 0
            visibleRowRange = 0..<result.rowCount
            fittedCardHeight = CGFloat(result.requiredHeight)
                - fittedHeaderHeight
                - (result.showsHeader ? UKInstrumentSectionHeaderView.spacingToCard : 0)
        case .yourRank:
            let actionBlock = measuredActionBlock(width: width)
            let result = FirstRunRankWindow.fit(
                stageHeight: Double(stage.size.height),
                rowHeights: heights.map(Double.init),
                hairline: Double(FestivalLeadingHairline.height),
                actionBlock: Double(actionBlock),
                playerIndex: FirstRunDemoPool.rankingNeighborhood.firstIndex(where: \.isPlayer),
                displayScale: Double(scale)
            )
            if let result {
                let player = FirstRunDemoPool.rankingNeighborhood.firstIndex(where: \.isPlayer) ?? 3
                visibleRowRange = (player - result.above)..<(player + result.below + 1)
                fittedCardHeight = CGFloat(result.requiredHeight)
            } else {
                visibleRowRange = 0..<0
                fittedCardHeight = 0
            }
            fittedHeaderHeight = 0
            header?.isHidden = true
        case .history, .topScores:
            return
        }
        applyRowVisibility()
    }

    private func applyRowVisibility() {
        let visible = visibleRowRange
        for (index, row) in rows.enumerated() {
            let shown = visible.contains(index)
            row.isHidden = !shown
            if let separator = card.separator(above: row) {
                separator.isHidden = !shown || index == visible.lowerBound
            }
        }
        card.isHidden = visible.isEmpty
    }

    private func layoutFittedDemo() {
        let width = bounds.width
        guard width > 0, fittedCardHeight > 0 else {
            header?.isHidden = true
            card.isHidden = true
            return
        }
        let headerGap = fittedHeaderHeight > 0 ? UKInstrumentSectionHeaderView.spacingToCard : 0
        let contentHeight = fittedHeaderHeight + headerGap + fittedCardHeight
        var y = max(0, (bounds.height - contentHeight) / 2)
        if let header, fittedHeaderHeight > 0 {
            header.frame = CGRect(x: 0, y: y, width: width, height: fittedHeaderHeight)
            header.layoutIfNeeded()
            y += fittedHeaderHeight + headerGap
        }
        card.frame = CGRect(x: 0, y: y, width: width, height: fittedCardHeight)
        card.layoutIfNeeded()
    }

    private func layoutLegacyDemo() {
        let width = bounds.width
        guard width > 0 else { return }
        let headerHeight = header.map { measuredHeight(of: $0, width: width) } ?? 0
        let gap: CGFloat = headerHeight > 0 ? UKInstrumentSectionHeaderView.spacingToCard : 0
        let cardHeight = card.fittedHeight(at: width)
        let contentHeight = headerHeight + gap + cardHeight
        var y = max(0, (bounds.height - contentHeight) / 2)
        if let header {
            header.frame = CGRect(x: 0, y: y, width: width, height: headerHeight)
            header.layoutIfNeeded()
            y += headerHeight + gap
        }
        card.frame = CGRect(x: 0, y: y, width: width, height: cardHeight)
        card.layoutIfNeeded()
    }

    // MARK: Pulse

    private func refreshPulse(sceneActive: Bool? = nil) {
        guard kind == .yourRank else { return }
        let foreground = window?.windowScene?.activationState == .foregroundActive
        let running = FirstRunPulsePolicy.runs(
            slideActive: active && (sceneActive ?? foreground),
            reduceMotion: UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground
        ) && !UKAccessibility.cardIsOpaque
        if running, pulseEpoch == nil { pulseEpoch = CACurrentMediaTime() }
        pulse.configure(
            color: BrandUIColors.accentBlue,
            cornerRadius: PurpleActionSurface.cornerRadius,
            guideOrigin: pulseEpoch,
            guidePeak: 0.7,
            allowsMotion: running
        )
    }

    // MARK: Builders and measurement

    private static func historyRows() -> [UIView] {
        let entries = FirstRunDemoPool.ownHistory
        let columns = LeaderboardRowColumns.scoreHistory(entries.map(\.newScore))
        return entries.enumerated().map { index, entry in
            let row = UKScoreHistoryRowView(
                entry: entry, isBest: index == 0, seasonColumn: false, currentSeason: nil,
                grouped: true, scoreTemplate: columns.scoreLabel
            )
            guard index == entries.count - 1 else { return row }
            row.alpha = 0.45
            let holder = UIView()
            holder.ukPin(row)
            return holder
        }
    }

    private static func topScoreRows() -> [UIView] {
        FirstRunDemoPool.topScores.map { sample in
            UKSongLeaderboardEntryRowView(
                entry: LeaderboardEntry(
                    accountId: "fre-\(sample.rank)", displayName: sample.name,
                    score: sample.score, rank: sample.rank,
                    accuracy: Double(sample.accuracyPercent) * 10_000,
                    isFullCombo: sample.isFullCombo,
                    stars: sample.isFullCombo ? 6 : 5,
                    season: nil, difficulty: nil
                ),
                isPlayer: false, columns: nil, currentSeason: nil,
                chevron: nil, horizontalPadding: 14
            )
        }
    }

    /// Builds inert native ranking rows for Rankings and Compete lessons.
    static func rankingRows(
        _ entries: [FirstRunDemoPool.RankingEntry], showsSongsColumn: Bool = true
    ) -> [UIView] {
        entries.map { entry in
            let row = UKRankingRowView()
            row.apply(.init(
                rank: entry.rank, name: entry.name, songs: entry.songs, spokenSongs: "",
                rating: entry.rating, emphasized: entry.isPlayer,
                showsSongsColumn: showsSongsColumn, identifier: "", opensSomething: false
            ))
            return UKCardRowControl(
                content: row, selectedBand: entry.isPlayer, onTap: nil
            )
        }
    }

    private func measuredHeaderHeight(width: CGFloat) -> CGFloat {
        guard let header else { return 0 }
        return measuredHeight(of: header, width: width)
    }

    private func measuredRowHeights(width: CGFloat) -> [CGFloat] {
        rows.map { ceilToPixel(measuredHeight(of: $0, width: width)) }
    }

    private func measuredActionBlock(width: CGFloat) -> CGFloat {
        guard let action else { return 0 }
        let inset = FestivalGroupCardMetrics.actionInset
        let actionHeight = measuredHeight(
            of: action, width: max(0, width - inset * 2)
        )
        return actionHeight + inset * 2
    }

    private func measuredHeight(of view: UIView, width: CGFloat) -> CGFloat {
        UKSelfSizing.fittingHeight(of: view, width: max(0, width))
    }

    private func ceilToPixel(_ value: CGFloat) -> CGFloat {
        let scale = window?.screen.scale ?? UIScreen.main.scale
        return ceil(max(0, value) * scale) / scale
    }
}

// MARK: - Shared legacy guide pulse

/// The existing read-only guide pulse for Statistics and other fixed compositions.
///
/// Leaderboards' Your Rank CTA uses ``UKRowPulseBorderView`` directly so it shares the
/// production pulse geometry and guide epoch; this group remains for other guide consumers.
@MainActor
final class UKFirstRunPulseGroup {
    private let pulses: [ShopPulseView]
    private let shape: FirstRunGlowShape
    private var accessibilityObserver: UKAccessibilityObserver?
    private nonisolated(unsafe) var sceneObservers: [NSObjectProtocol] = []
    private var active = false

    /// Creates a pulse over existing guide targets.
    init(targets: [UIView], shape: FirstRunGlowShape) {
        self.shape = shape
        pulses = targets.map { target in
            let pulse = ShopPulseView()
            target.ukPin(pulse)
            return pulse
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in self?.updatePulse() }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let scene = note.object as? UIScene else { return }
                let sceneID = ObjectIdentifier(scene)
                MainActor.assumeIsolated {
                    guard let self, let scene = self.pulses.first?.window?.windowScene,
                          ObjectIdentifier(scene) == sceneID else { return }
                    self.updatePulse(sceneActive: name == UIScene.didActivateNotification)
                }
            }
        }
    }

    deinit { sceneObservers.forEach(NotificationCenter.default.removeObserver) }

    /// Updates the slide-active state.
    func setActive(_ active: Bool) {
        self.active = active
        updatePulse()
    }

    /// Replans the pulse for accessibility or scene changes.
    func updatePulse(sceneActive: Bool? = nil) {
        let foreground = pulses.first?.window?.windowScene?.activationState == .foregroundActive
        let running = FirstRunPulsePolicy.runs(
            slideActive: active && (sceneActive ?? foreground),
            reduceMotion: UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground
        )
        let layer = ShopPulseLayer(
            shape: shape.pulseShape,
            color: BrandTokens.accentBlue,
            period: ShopRowPulseBorder.period,
            restingOpacity: ShopRowPulseBorder.peak,
            running: running
        ) { ShopRowPulseBorder.opacity(at: $0, animating: true) }
        for pulse in pulses {
            pulse.apply(layer, color: BrandUIColors.accentBlue.cgColor)
        }
    }
}
#endif
