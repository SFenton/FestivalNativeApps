#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Song Info score guide previews

/// Production Song Info score-history and top-score rows fitted to the modal's measured stage.
final class UKFirstRunSongScoresPreview: UIView, UKFirstRunDemoHosting {
    private enum Mode: Equatable {
        case scoreHistory
        case topScores
    }

    private struct RowLayout: Equatable {
        var width: CGFloat
        var contentSize: UIContentSizeCategory
    }

    private let slideID: String
    private let mode: Mode
    private let scoreHistoryEntries: [ScoreHistoryEntry]
    private let topScoreEntries: [LeaderboardEntry]
    private let card: UKGroupSectionView
    private var rows: [UIView]
    private var heading: UIView?
    private let action: UKPurpleActionButton
    private let pulseGroup: UKFirstRunPulseGroup
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var visibleRows = 0
    private var active = false
    private var playbackPaused = false
    private var rotation = FirstRunInstrumentRotation(
        visibleInstruments: Instrument.allCases.filter(UKSettings.visibleInstruments().contains)
    )
    private var rotationTask: Task<Void, Never>?
    private var rotationRunStarted: ContinuousClock.Instant?
    private var observer: UKAccessibilityObserver?
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []
    private var measuredBodyHeight: CGFloat?
    private var renderedRowLayout: RowLayout?

    /// The delay between successive illustrations in the entrance.
    let staggerInterval: Double

    /// Creates the Song Info score history or top-scores illustration.
    init?(slideID: String) {
        self.slideID = slideID
        let heading: UIView?
        let actionTitle: String
        let mode: Mode
        let separatorInset: CGFloat
        let scoreHistoryEntries: [ScoreHistoryEntry]
        let topScoreEntries: [LeaderboardEntry]
        switch slideID {
        case "songinfo-view-all":
            mode = .scoreHistory
            heading = nil
            scoreHistoryEntries = FirstRunDemoPool.scoreHistoryDemo(now: Date())
            topScoreEntries = []
            actionTitle = ViewAllCta.viewAllScores
            separatorInset = 14
            staggerInterval = FirstRunMotion.staggerSeconds
        case "songinfo-top-scores":
            mode = .topScores
            heading = UKSongInstrumentHeaderView(instrument: .lead)
            heading?.accessibilityIdentifier = "fst.first-run.demo.songinfo-top-scores.heading"
            scoreHistoryEntries = []
            topScoreEntries = Self.topScores()
            actionTitle = ViewAllCta.viewFullLeaderboard
            separatorInset = 12
            staggerInterval = FirstRunMotion.staggerSeconds
        default:
            return nil
        }
        self.mode = mode
        self.heading = heading
        self.scoreHistoryEntries = scoreHistoryEntries
        self.topScoreEntries = topScoreEntries
        rows = Self.rows(
            mode: mode, scoreHistoryEntries: scoreHistoryEntries,
            topScoreEntries: topScoreEntries, width: 320, traits: .current
        )
        card = UKGroupSectionView(rows: .flush(separatorInset: separatorInset))
        action = UKPurpleActionButton(
            title: actionTitle, card: nil,
            identifier: songScoresActionIdentifier(for: slideID)
        )
        action.accessibilityIdentifier = songScoresActionIdentifier(for: slideID)
        pulseGroup = UKFirstRunPulseGroup(
            targets: [action], shape: .roundedRect(cornerRadius: PurpleActionSurface.cornerRadius),
            identifier: "fst.first-run.demo.\(slideID).pulse"
        )
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        clipsToBounds = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "fst.first-run.demo.\(slideID)"
        card.accessibilityIdentifier = "fst.first-run.demo.\(slideID).card"
        card.translatesAutoresizingMaskIntoConstraints = true
        card.setRows(rows)
        card.setAction(action)
        if let heading {
            heading.translatesAutoresizingMaskIntoConstraints = true
            addSubview(heading)
        }
        addSubview(card)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: UKFirstRunSongScoresPreview, _) in self.fitContent()
        }
        observer = UKAccessibilityObserver { [weak self] in
            self?.fitContent()
            self?.refreshRotation()
        }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UKSettings.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshVisibleInstruments() }
        }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let scene = note.object as? UIScene else { return }
                MainActor.assumeIsolated {
                    guard let self, self.window?.windowScene === scene else { return }
                    self.refreshRotation(
                        sceneActive: name == UIScene.didActivateNotification
                    )
                }
            }
        }
        setNeedsLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        rotationTask?.cancel()
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
        sceneObservers.forEach(NotificationCenter.default.removeObserver)
    }

    var entranceItems: [UIView] {
        [heading].compactMap { $0 } + Array(rows.prefix(visibleRows)) + [action]
    }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        let score = measuredMetrics(mode: .scoreHistory, traits: traits)
        let top = measuredMetrics(mode: .topScores, traits: traits)
        return FirstRunDemoMetrics(
            minimumHeight: max(score.minimumHeight, top.minimumHeight),
            minimumWidth: 280,
            preferredHeight: max(score.preferredHeight, top.preferredHeight),
            fit: .reflow
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        Self.measuredMetrics(mode: mode, traits: traitCollection)
    }

    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        guard width > 0 else { return nil }
        let measured = Self.measuredCompactHeight(
            mode: mode, scoreHistoryEntries: scoreHistoryEntries,
            topScoreEntries: topScoreEntries, width: width, traits: traitCollection
        )
        return max(measured, measuredBodyHeight ?? 0)
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        var items: [(UIView, TimeInterval)] = []
        if let heading {
            items.append((heading, 0))
        }
        let rowStart = heading == nil ? 0 : 1
        if let materials = card.cardSurface?.materialEntranceViews {
            items += materials.map { ($0, Double(heading == nil ? 0 : 1) * staggerInterval) }
        }
        for (index, row) in rows.prefix(visibleRows).enumerated() {
            let delay = Double(rowStart + index) * staggerInterval
            items.append((row, delay))
            if let separator = card.separator(above: row), !separator.isHidden {
                items.append((separator, delay))
            }
        }
        if visibleRows > 0 {
            items.append((action, Double(rowStart + visibleRows) * staggerInterval))
        }
        return items
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        if card.cardSurface?.materialEntranceViews.contains(where: { $0 === view }) == true {
            return 0
        }
        return view === action ? 9 : 12
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        fitContent()
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        self.active = active
        pulseGroup.setActive(active && !playbackPaused)
        if !active { fitContent() }
        refreshRotation()
    }

    func firstRunDemoPausePlayback(_ paused: Bool) {
        playbackPaused = paused
        pulseGroup.setActive(active && !paused)
        refreshRotation()
    }

    func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool { false }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        pulseGroup.setActive(active)
        pulseGroup.updatePulse()
        refreshRotation()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitContent()
    }

    private func fitContent() {
        guard stage.size.width > 0, stage.size.height > 0 else { return }
        let width = stage.size.width
        refitRows(at: width)
        let headingHeight = heading.map {
            UKSelfSizing.fittingHeight(of: $0, width: width)
        } ?? 0
        let headingGap: CGFloat = heading == nil ? 0 : 8
        measuredBodyHeight = ceil(
            headingHeight + headingGap
                + card.fittedHeight(at: width, visibleRowCount: 1)
        )
        var selected = 0
        var cardHeight: CGFloat = 0
        for count in 1...rows.count {
            let height = ceil(card.fittedHeight(
                at: width, visibleRowCount: count
            ))
            if headingHeight + headingGap + height <= stage.size.height + 0.5 {
                selected = count
                cardHeight = height
            } else {
                break
            }
        }
        if selected == 0 {
            selected = 1
        }
        card.setVisibleRowCount(selected)
        cardHeight = ceil(card.fittedHeight(
            at: width, visibleRowCount: selected
        ))
        visibleRows = selected
        let total = headingHeight + headingGap + cardHeight
        let groupTop = max(0, (stage.size.height - total) / 2)
        if let heading {
            heading.frame = CGRect(x: 0, y: groupTop, width: width, height: headingHeight)
        }
        card.frame = CGRect(
            x: 0, y: groupTop + headingHeight + headingGap,
            width: width, height: cardHeight
        )
    }

    /// The visible heading and rows used by the first-run entrance.
    var entranceItemsForHosting: [UIView] { entranceItems }

    private func refitRows(at width: CGFloat) {
        let next = RowLayout(
            width: width.rounded(), contentSize: traitCollection.preferredContentSizeCategory
        )
        guard renderedRowLayout != next else { return }
        renderedRowLayout = next
        rows = Self.rows(
            mode: mode, scoreHistoryEntries: scoreHistoryEntries,
            topScoreEntries: topScoreEntries, width: width, traits: traitCollection
        )
        card.setRows(rows)
    }

    private static func rows(
        mode: Mode, scoreHistoryEntries: [ScoreHistoryEntry],
        topScoreEntries: [LeaderboardEntry], width: CGFloat, traits: UITraitCollection
    ) -> [UIView] {
        switch mode {
        case .scoreHistory:
            let columns = LeaderboardRowColumns.scoreHistory(scoreHistoryEntries.map(\.newScore))
            let presentation = UKScoreHistoryRowView.demoDatePresentation(
                entries: scoreHistoryEntries, width: width,
                scoreTemplate: columns.scoreLabel, traits: traits
            )
            return scoreHistoryEntries.enumerated().map { index, entry in
                let row = UKScoreHistoryRowView(
                    entry: entry, isBest: false, seasonColumn: false, currentSeason: nil,
                    grouped: true, scoreTemplate: columns.scoreLabel,
                    dateStyle: presentation.dateStyle, reflows: presentation.reflows,
                    traits: traits
                )
                row.traitOverrides.preferredContentSizeCategory =
                    traits.preferredContentSizeCategory
                row.updateTraitsIfNeeded()
                row.accessibilityIdentifier = "fst.first-run.demo.songinfo-view-all.row.\(index)"
                return row
            }
        case .topScores:
            let baseColumns = LeaderboardRowColumns.fit(
                .topScores, width: Double(width), ranks: topScoreEntries.map(\.rank),
                scores: topScoreEntries.map(\.score)
            )
            let names = topScoreEntries.map { RankingRowName(name: $0.displayName ?? "Unknown User") }
            let requiredWidth = topScoreEntries.first.map {
                UKSongLeaderboardEntryRowView.oneLineWidth(
                    entry: $0, columns: baseColumns, names: names, currentSeason: nil,
                    chevron: false, horizontalPadding: 12, traits: traits
                )
            } ?? 0
            var columns = SongLeaderboardNameFit.fittedColumns(
                baseColumns, rowWidth: width, scoreWidth: requiredWidth, bandWidth: nil
            )
            if columns.stacksName, let first = topScoreEntries.first {
                let numericWidth = UKSongLeaderboardEntryRowView.stackedNumericLineWidth(
                    entry: first, columns: columns, currentSeason: nil,
                    horizontalPadding: 12, traits: traits
                )
                if numericWidth > width {
                    columns.showsAccuracy = false
                }
            }
            var fitted: [UIView] = []
            traits.performAsCurrent {
                fitted = topScoreEntries.enumerated().map { index, entry in
                    let row = UKSongLeaderboardEntryRowView(
                        entry: entry,
                        isPlayer: false, columns: columns, currentSeason: nil,
                        chevron: false, hint: nil, horizontalPadding: 12
                    ).identified("fst.first-run.demo.songinfo-top-scores.row.\(index + 1)")
                    row.traitOverrides.preferredContentSizeCategory =
                        traits.preferredContentSizeCategory
                    row.updateTraitsIfNeeded()
                    return row
                }
            }
            return fitted
        }
    }

    private static func measuredMetrics(
        mode: Mode, traits: UITraitCollection
    ) -> FirstRunDemoMetrics {
        let scoreHistoryEntries = FirstRunDemoPool.scoreHistoryDemo(
            now: FirstRunDemoPool.scoreHistoryDemoAnchor()
        )
        let topScoreEntries = topScores()
        let width: CGFloat = mode == .scoreHistory ? 320 : 260
        return FirstRunDemoMetrics(
            minimumHeight: measuredCompactHeight(
                mode: mode, scoreHistoryEntries: scoreHistoryEntries,
                topScoreEntries: topScoreEntries, width: width, traits: traits
            ),
            minimumWidth: width,
            preferredHeight: mode == .scoreHistory ? 300 : 319,
            fit: .reflow
        )
    }

    private static func measuredCompactHeight(
        mode: Mode, scoreHistoryEntries: [ScoreHistoryEntry],
        topScoreEntries: [LeaderboardEntry], width: CGFloat, traits: UITraitCollection
    ) -> CGFloat {
        var minimumHeight: CGFloat = mode == .scoreHistory ? 116 : 172
        traits.performAsCurrent {
            let samples = rows(
                mode: mode, scoreHistoryEntries: scoreHistoryEntries,
                topScoreEntries: topScoreEntries, width: width, traits: traits
            )
            let heading: UIView?
            if mode == .topScores {
                let instrumentHeading = UKSongInstrumentHeaderView(instrument: .lead)
                instrumentHeading.translatesAutoresizingMaskIntoConstraints = true
                instrumentHeading.traitOverrides.preferredContentSizeCategory =
                    traits.preferredContentSizeCategory
                instrumentHeading.updateTraitsIfNeeded()
                heading = instrumentHeading
            } else {
                heading = nil
            }
            let headingHeight = heading.map {
                UKSelfSizing.fittingHeight(of: $0, width: width)
            } ?? 0
            let headingGap: CGFloat = heading == nil ? 0 : 8
            let card = UKGroupSectionView(
                rows: .flush(separatorInset: mode == .scoreHistory ? 14 : 12)
            )
            card.translatesAutoresizingMaskIntoConstraints = true
            if let first = samples.first { card.setRows([first]) }
            let action = UKPurpleActionButton(
                title: mode == .scoreHistory
                    ? ViewAllCta.viewAllScores
                    : ViewAllCta.viewFullLeaderboard,
                card: nil,
                identifier: songScoresActionIdentifier(
                    for: mode == .scoreHistory
                        ? "songinfo-view-all" : "songinfo-top-scores"
                )
            )
            action.traitOverrides.preferredContentSizeCategory =
                traits.preferredContentSizeCategory
            action.updateTraitsIfNeeded()
            card.setAction(action)
            card.setVisibleRowCount(1)
            minimumHeight = ceil(
                headingHeight + headingGap + card.fittedHeight(at: width)
            )
        }
        return minimumHeight
    }

    private static func topScores() -> [LeaderboardEntry] {
        FirstRunDemoPool.topScores.map { sample in
            LeaderboardEntry(
                accountId: "fre-\(sample.rank)", displayName: sample.name,
                score: sample.score, rank: sample.rank,
                accuracy: Double(sample.accuracyPercent) * 10_000,
                isFullCombo: sample.isFullCombo, stars: sample.isFullCombo ? 6 : 5,
                season: nil, difficulty: nil
            )
        }
    }

    private func refreshVisibleInstruments() {
        let visible = Instrument.allCases.filter(UKSettings.visibleInstruments().contains)
        guard rotation.setVisibleInstruments(visible) else { return }
        pauseRotation()
        applyRotatedInstrument()
    }

    private func refreshRotation(sceneActive: Bool? = nil) {
        guard mode == .topScores else { return }
        let foreground = sceneActive ?? (
            window?.windowScene?.activationState == .foregroundActive
        )
        if rotation.canRotate(
            isActive: active,
            isPaused: playbackPaused,
            reduceMotion: stage.reduceMotion || UKAccessibility.reduceMotion,
            voiceOver: UIAccessibility.isVoiceOverRunning,
            switchControl: UIAccessibility.isSwitchControlRunning,
            stillBackground: DebugAnimationOverride.stillBackground,
            opaqueCard: UKAccessibility.cardIsOpaque,
            sceneActive: foreground
        ) {
            startRotationIfNeeded()
        } else {
            pauseRotation()
        }
    }

    private func startRotationIfNeeded() {
        guard rotationTask == nil else { return }
        let started = ContinuousClock.now
        rotationRunStarted = started
        let remaining = rotation.deadline.remaining
        rotationTask = Task { @MainActor [weak self] in
            var deadline = started.advanced(by: remaining)
            while !Task.isCancelled {
                do { try await Task.sleep(until: deadline, tolerance: .milliseconds(8), clock: .continuous) }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                self.rotationRunStarted = deadline
                if self.rotation.advance() {
                    self.applyRotatedInstrument()
                }
                deadline = deadline.advanced(by: FirstRunDemoTiming.swapInterval)
            }
        }
    }

    private func pauseRotation() {
        if let started = rotationRunStarted {
            rotation.pause(after: ContinuousClock.now - started)
        }
        rotationTask?.cancel()
        rotationTask = nil
        rotationRunStarted = nil
    }

    private func applyRotatedInstrument() {
        guard mode == .topScores, let instrument = rotation.currentInstrument else { return }
        heading?.removeFromSuperview()
        let next = UKSongInstrumentHeaderView(instrument: instrument)
        next.accessibilityIdentifier = "fst.first-run.demo.songinfo-top-scores.heading"
        next.translatesAutoresizingMaskIntoConstraints = true
        heading = next
        addSubview(next)
        fitContent()
        refreshRotation()
    }
}

private func songScoresActionIdentifier(for slideID: String) -> String {
    switch slideID {
    case "songinfo-view-all": "fst.first-run.demo.songinfo-view-all.cta"
    case "songinfo-top-scores": "fst.first-run.demo.songinfo-top-scores.view-all"
    default: "fst.first-run.demo.\(slideID).cta"
    }
}
#endif
