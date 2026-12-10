#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Song Info score guide previews

/// Production Song Info score-history and top-score rows fitted to the modal's measured stage.
final class UKFirstRunSongScoresPreview: UIView, UKFirstRunDemoHosting {
    private enum Mode {
        case scoreHistory
        case topScores
    }

    private let slideID: String
    private let mode: Mode
    private let card: UKGroupSectionView
    private let rows: [UIView]
    private let heading: UIView?
    private let action: UKPurpleActionButton
    private let pulseGroup: UKFirstRunPulseGroup
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var visibleRows = 0
    private var active = false
    private var observer: UKAccessibilityObserver?
    private var measuredBodyHeight: CGFloat?

    /// The delay between successive illustrations in the entrance.
    let staggerInterval: Double

    /// Creates the Song Info score history or top-scores illustration.
    init?(slideID: String) {
        self.slideID = slideID
        let heading: UIView?
        let rows: [UIView]
        let actionTitle: String
        let mode: Mode
        let separatorInset: CGFloat
        switch slideID {
        case "songinfo-view-all":
            mode = .scoreHistory
            heading = nil
            let entries = FirstRunDemoPool.scoreHistoryDemo(now: Date())
            let columns = LeaderboardRowColumns.scoreHistory(entries.map(\.newScore))
            rows = entries.enumerated().map { index, entry in
                let row = UKScoreHistoryRowView(
                    entry: entry, isBest: false, seasonColumn: false, currentSeason: nil,
                    grouped: true, scoreTemplate: columns.scoreLabel
                )
                row.accessibilityIdentifier = "fst.first-run.demo.songinfo-view-all.row.\(index)"
                return row
            }
            actionTitle = "View All Scores"
            separatorInset = 14
            staggerInterval = FirstRunMotion.staggerSeconds
        case "songinfo-top-scores":
            mode = .topScores
            heading = UKSongInstrumentHeaderView(instrument: .lead)
            heading?.accessibilityIdentifier = "fst.first-run.demo.songinfo-top-scores.heading"
            rows = Self.topScoreRows()
            actionTitle = "View Full Leaderboard"
            separatorInset = 12
            staggerInterval = FirstRunMotion.staggerSeconds
        default:
            return nil
        }
        self.mode = mode
        self.heading = heading
        self.rows = rows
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
        observer = UKAccessibilityObserver { [weak self] in self?.fitContent() }
        setNeedsLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var entranceItems: [UIView] {
        [heading].compactMap { $0 } + Array(rows.prefix(visibleRows)) + [action]
    }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(minimumHeight: 172, minimumWidth: 280, preferredHeight: 300, fit: .reflow)
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        switch mode {
        case .scoreHistory:
            return FirstRunDemoMetrics(
                minimumHeight: 116, minimumWidth: 320, preferredHeight: 300, fit: .reflow
            )
        case .topScores:
            return FirstRunDemoMetrics(
                minimumHeight: 172, minimumWidth: 260, preferredHeight: 319, fit: .reflow
            )
        }
    }

    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        guard width > 0 else { return nil }
        let previousCount = visibleRows
        let headingHeight = heading.map {
            UKSelfSizing.fittingHeight(of: $0, width: width)
        } ?? 0
        let headingGap: CGFloat = heading == nil ? 0 : 8
        card.setVisibleRowCount(1)
        let measured = ceil(headingHeight + headingGap + card.fittedHeight(at: width))
        card.setVisibleRowCount(previousCount)
        return max(measured, measuredBodyHeight ?? 0)
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        entranceItems.enumerated().map {
            ($0.element, Double($0.offset) * staggerInterval)
        }
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        view === action ? 9 : 12
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        fitContent()
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        self.active = active
        pulseGroup.setActive(active)
        if !active { fitContent() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        pulseGroup.setActive(active)
        pulseGroup.updatePulse()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitContent()
    }

    private func fitContent() {
        guard stage.size.width > 0, stage.size.height > 0 else { return }
        let width = stage.size.width
        card.setVisibleRowCount(1)
        let headingHeight = heading.map {
            UKSelfSizing.fittingHeight(of: $0, width: width)
        } ?? 0
        let headingGap: CGFloat = heading == nil ? 0 : 8
        measuredBodyHeight = ceil(
            headingHeight + headingGap + card.fittedHeight(at: width)
        )
        var selected = 0
        var cardHeight: CGFloat = 0
        for count in 1...rows.count {
            card.setVisibleRowCount(count)
            card.surfaceTopFade = nil
            let height = ceil(card.fittedHeight(at: width))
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
        cardHeight = ceil(card.fittedHeight(at: width))
        visibleRows = selected
        if case .scoreHistory = mode, let first = rows.first, !UKAccessibility.hardEdge(traitCollection) {
            card.surfaceTopFade = UKSelfSizing.fittingHeight(of: first, width: width)
        } else {
            card.surfaceTopFade = nil
        }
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

    private static func topScoreRows() -> [UIView] {
        let samples = FirstRunDemoPool.topScores
        let columns = LeaderboardRowColumns.fit(
            .topScores, width: 320, ranks: samples.map(\.rank), scores: samples.map(\.score)
        )
        return samples.enumerated().map { index, sample in
            UKSongLeaderboardEntryRowView(
                entry: LeaderboardEntry(
                    accountId: "fre-\(sample.rank)", displayName: sample.name,
                    score: sample.score, rank: sample.rank,
                    accuracy: Double(sample.accuracyPercent) * 10_000,
                    isFullCombo: sample.isFullCombo, stars: sample.isFullCombo ? 6 : 5,
                    season: nil, difficulty: nil
                ),
                isPlayer: false, columns: columns, currentSeason: nil,
                chevron: false, hint: nil, horizontalPadding: 12
            ).identified("fst.first-run.demo.songinfo-top-scores.row.\(index + 1)")
        }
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
