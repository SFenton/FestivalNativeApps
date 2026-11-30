#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Solo row

/// One Solo song-board row: hosts the shared ``UKSongLeaderboardEntryRowView`` (Common) in
/// the board's columns with separate rank, name, season, score and accuracy elements for
/// VoiceOver, 14 pt side padding and the in-card chevron. The tap is the cell's.
final class UKSongScoreRowView: UKRowHostView {
    /// What the row shows.
    struct Model {
        var entry: LeaderboardEntry
        var isPlayer = false
        var currentSeason: Int?
        var starsAfterScore = false
        var columns: LeaderboardRowColumns?
        var identifier: String
        var seasonColumn = false
        var hint: String?
        var onOpen: (() -> Void)?
    }

    private var model: Model?
    private var row: UKSongLeaderboardEntryRowView?

    /// Fills the row.
    ///
    /// - Parameter model: The row's values.
    func apply(_ model: Model) {
        self.model = model
        var columns = model.columns
        if model.seasonColumn { columns?.showsSeason = true }
        let reused = row?.updateIfCompatible(
            entry: model.entry, isPlayer: model.isPlayer, columns: columns, currentSeason: model.currentSeason,
            chevron: true, hint: model.hint, separateParts: true, horizontalPadding: UKLeaderboardMetrics.horizontalPadding,
            starsAfterScore: model.starsAfterScore
        ) == true
        if !reused {
            let replacement = UKSongLeaderboardEntryRowView(
                entry: model.entry, isPlayer: model.isPlayer, columns: columns, currentSeason: model.currentSeason,
                chevron: true, hint: model.hint, separateParts: true, horizontalPadding: UKLeaderboardMetrics.horizontalPadding,
                starsAfterScore: model.starsAfterScore
            )
            row = replacement
            host(replacement)
        }
        row?.accessibilityContainerType = .semanticGroup
        row?.accessibilityIdentifier = model.identifier
        row?.onTap = model.onOpen
        row?.isUserInteractionEnabled = model.onOpen != nil
        accessibilityIdentifier = nil
    }

    /// Measure the real score columns with the section's widest unwrapped name.
    static func oneLineWidth(
        columns: LeaderboardRowColumns, names: [RankingRowName], template: LeaderboardEntry,
        currentSeason: Int?, starsAfterScore: Bool
    ) -> CGFloat {
        let nameWidth = names.map { UKLeaderboardNameView.oneLineWidth($0.name, emphasized: $0.emphasized) }.max() ?? 0
        let row = UKSongLeaderboardEntryRowView(
            entry: template, isPlayer: false, columns: columns, currentSeason: currentSeason,
            chevron: true, horizontalPadding: UKLeaderboardMetrics.horizontalPadding,
            starsAfterScore: starsAfterScore, probeNameWidth: nameWidth
        )
        return row.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if previous?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory, let model { apply(model) }
    }
}

// MARK: - Band card

/// One band score card (``SongBandPreviewRow``): each member's name and instruments, then
/// rank, team score, stars and accuracy, with the chevron centred on the card. One button
/// element for VoiceOver.
final class UKSongBandCardView: UIView {
    /// What the card shows.
    struct Model {
        var entry: SongBandLeaderboardEntry
        var highlighted: Bool
        var identifier: String
        var route: AppRoute
        var footerLayout: UKSongBandScoreFooterView.Layout
    }

    /// Measure the widest unwrapped member line plus its instruments and card chrome.
    static func oneLineWidth(_ rows: [SongBandNameRow]) -> CGFloat? {
        UKSongBandCardContentsView.oneLineWidth(rows)
    }

    private let contents = UKSongBandCardContentsView()
    private var model: Model?

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        addSubview(contents)
        NSLayoutConstraint.activate([
            contents.leadingAnchor.constraint(equalTo: leadingAnchor),
            contents.trailingAnchor.constraint(equalTo: trailingAnchor),
            contents.topAnchor.constraint(equalTo: topAnchor),
            contents.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        registerForTraitChanges([
            UITraitPreferredContentSizeCategory.self,
            UITraitUserInterfaceStyle.self,
            UITraitAccessibilityContrast.self,
        ]) { (self: UKSongBandCardView, _) in
            if let model = self.model { self.apply(model) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Fills the card.
    ///
    /// - Parameter model: The card's values.
    func apply(_ model: Model) {
        self.model = model
        let entry = model.entry
        contents.apply(
            entry: entry, highlighted: model.highlighted,
            wrapsMembers: UKFont.isAccessibilitySize(traitCollection),
            footerLayout: model.footerLayout, traits: traitCollection
        )
        accessibilityIdentifier = model.identifier
        accessibilityLabel = SongBandPreviewText.spokenLabel(entry, selected: model.highlighted)
        accessibilityHint = SongBandRowNavigation.hint(for: model.route)
    }
}

// MARK: - Score history row

/// One score of Score History: hosts the shared ``UKScoreHistoryRowView`` (Song Detail's,
/// its own card, the best score a purple card with border).
final class UKBoardScoreHistoryRowView: UKRowHostView {
    /// What the row shows.
    struct Model {
        var entry: ScoreHistoryEntry
        var isBest: Bool
        var seasonColumn: Bool
        var currentSeason: Int?
        var columns: LeaderboardRowColumns?
        var identifier: String
    }

    private var model: Model?
    private var row: UKScoreHistoryRowView?

    /// Fills the row.
    ///
    /// - Parameter model: The row's values.
    func apply(_ model: Model) {
        self.model = model
        let reused = row?.updateIfCompatible(
            entry: model.entry, isBest: model.isBest, seasonColumn: model.seasonColumn,
            currentSeason: model.currentSeason, grouped: false, scoreTemplate: model.columns?.scoreLabel,
            traits: traitCollection
        ) == true
        if !reused {
            let replacement = UKScoreHistoryRowView(
                entry: model.entry, isBest: model.isBest, seasonColumn: model.seasonColumn,
                currentSeason: model.currentSeason, grouped: false, scoreTemplate: model.columns?.scoreLabel,
                traits: traitCollection
            )
            row = replacement
            host(replacement)
        }
        row?.accessibilityIdentifier = model.identifier
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if previous?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory, let model { apply(model) }
    }
}
#endif
