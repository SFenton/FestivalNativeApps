import SwiftUI
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Board freshness

/// Shared publication and transport-fallback disclosure for every ranking board.
enum RankingBoardDisclosure {
    static func resolve(isStale: Bool, provenPublicationId: Int?, observedPublicationId: Int?,
                        sessionPublicationId: Int? = nil, sessionUnresolvedPublicationId: Int?,
                        isOffline: Bool, identifier: String,
                        content: OfflineDisclosure.Content = .rankings) -> (message: String, symbol: String)? {
        let target: Int? = switch (sessionPublicationId, sessionUnresolvedPublicationId) {
        case let (committed?, unresolved?): max(committed, unresolved)
        case let (committed?, nil): committed
        case let (nil, unresolved?): unresolved
        case (nil, nil): nil
        }
        let mismatch = target.map { target in
            target > 0 && (provenPublicationId ?? observedPublicationId).map { $0 > 0 && $0 < target } == true
        } ?? false
        if mismatch && !isOffline {
            let subject = content == .scores ? "Scores" : "Rankings"
            return ("\(subject) are from an earlier publication while updates load.", "arrow.triangle.2.circlepath")
        }
        if isStale || isOffline && mismatch || isOffline && provenPublicationId == nil && observedPublicationId != nil {
            return (OfflineDisclosure.label(content, publicationId: provenPublicationId), "wifi.slash")
        }
        return nil
    }
}

// MARK: - Load state

/// Shared loading/loaded/failed state for every rankings surface in this feature.
enum RankLoadState<Value> {
    case loading
    case loaded(Value)
    case failed(ServiceIssue)

    /// Whether the value is still loading (drives ``FestivalReloadGate``).
    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    /// Failed offline pages recover on the single offline-data token.
    var isOfflineFailure: Bool {
        guard case let .failed(issue) = self else { return false }
        return issue == .offline || issue.isOfflineUnavailable
    }
}

// MARK: - Account ranking row

/// One account-rankings row, shared by the overview cards and the full board.
///
/// A compact single-line row (rank, name, `728 / 729`, accent-coloured value),
/// matching the web client's `RankingEntry` inside `RankingCard.tsx`. In the
/// Leaderboards overview and Compete previews the rows are entries of one group card,
/// like the Rivals cards (``EnvironmentValues/festivalGroupedRow``, issue #381; no card
/// in a card); on the full boards each row is a segment of the page's group card
/// (``FestivalGroupSegment``, owner #543), and only the pinned footer keeps a card.
///
/// Navigates to the viewed player's profile, matching the web client's row link
/// to `/player/:accountId` (or Statistics for the signed-in player, which native
/// resolves the same way once a selected-profile route exists). Anonymous
/// production rows (empty `accountId`) render the same content without a link.
struct AccountRankingRow: View {
    let entry: AccountRankingEntry
    let metric: RankingMetric
    /// True for the selected player's own row, whether it is highlighted in place
    /// among the top rows or shown as a separate spotlight below them — matching
    /// the web client's `isPlayer` accent treatment
    /// (`RankingCard.tsx`'s `playerEntryRow` style: a tinted fill plus border).
    var isSelected: Bool = false
    /// Draw the row as its own material card when ungrouped (Full Rankings' pinned
    /// footer). Ignored inside a flush ``FestivalGlassSection`` (Leaderboards overview,
    /// Compete) or a board's group card segment (#543), whose card is the surface: no
    /// card in a card.
    var cardSurface: Bool = false
    /// Wrap the row in its profile link. Off for a board's pinned footer, whose caller
    /// wraps the row in the selected-row action instead (``SelectedRowAction``, #318).
    var opensProfile: Bool = true
    var allowsProfile = true
    var session: FestivalSession?
    @Environment(\.festivalSession) private var environmentSession
    @State private var localAllowsProfile: Bool?
    private var routingSession: FestivalSession? { session ?? environmentSession }
    /// The section's columns and text size, for the link's hidden-songs value (#38, #675).
    @Environment(\.leaderboardRowColumns) private var columns
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var displayName: String { Self.displayName(entry) }

    /// Songs played/total as the row draws them.
    private var songs: String { entry.songsLabel(for: metric) }

    /// Songs played/total as VoiceOver reads them.
    private var spokenSongs: String {
        RankingsCountText.spokenSongs(songs, fullCombos: metric == .fcrate)
    }

    /// The name a row shows for `entry` ("Unknown User" without one).
    ///
    /// - Parameter entry: A rankings row.
    /// - Returns: The display name as drawn.
    static func displayName(_ entry: AccountRankingEntry) -> String {
        entry.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown User"
    }

    /// The profile a row opens.
    ///
    /// - Parameter entry: A rankings row with an account.
    /// - Returns: The player route.
    static func route(_ entry: AccountRankingEntry) -> AppRoute {
        .player(accountId: entry.accountId, displayName: entry.displayName)
    }

    /// Mac arrow-key rows for a board's linked rows (anonymous rows open nothing).
    ///
    /// - Parameters:
    ///   - entries: Rows in display order.
    ///   - prefix: Keeps ids unique when one page shows several boards.
    ///   - container: The lazily built card holding them, if any.
    /// - Returns: Rows with ids `prefix + entry.id`.
    static func keyRows(
        _ entries: [AccountRankingEntry], prefix: String = "", container: String? = nil,
        allows: (AccountRankingEntry) -> Bool = { _ in true }
    ) -> [MacKeyRow] {
        entries.filter { $0.hasAccount && allows($0) }.map {
            MacKeyRow(id: prefix + $0.id, action: .route(route($0)), container: container)
        }
    }

    var body: some View {
        Group {
            if !opensProfile {
                // The caller's button or link is the row's action.
                rowContent
            } else if entry.hasAccount && allowsProfile && (routingSession?.dataRouter.connectivity != .offline || localAllowsProfile == true) {
                ListDetailLink(
                    value: AppRoute.player(accountId: entry.accountId, displayName: entry.displayName)
                ) {
                    rowContent
                }
                .buttonStyle(.plain)
                .modifier(HiddenSongsAccessibility(
                    spokenSongs: RankingRowLayout.hidesSongs(columns: columns, dynamicTypeSize: dynamicTypeSize)
                        ? spokenSongs : nil
                ))
                #if os(macOS)
                .contextMenu {
                    MacPlayerRowMenu(accountId: entry.accountId, displayName: entry.displayName, allowsProfile: routingSession?.dataRouter.connectivity != .offline || localAllowsProfile == true)
                }
                #else
                .openInNewWindowMenu(.player(accountId: entry.accountId, displayName: entry.displayName))
                #endif
            } else {
                // Anonymous production rows have no profile to open.
                rowContent
                    .accessibilityHint("Profile unavailable")
            }
        }
        .accessibilityIdentifier(opensProfile ? "fst.rankings.row.\(entry.id)" : "fst.rankings.footer-row.\(entry.id)")
        .modifier(SelectedRankAccessibilityLabel(
            isSelected: isSelected, rank: entry.rank(for: metric), name: displayName
        ))
        .task(id: "\(String(describing: routingSession?.syncToken(for: [.offlineData])))|\(entry.accountId)") {
            if let routingSession { localAllowsProfile = await routingSession.dataRouter.allowsProfile(entry.accountId) }
        }
    }

    /// The rank, name, songs and rating columns shared by linked and anonymous rows.
    private var rowContent: some View {
        RankingRowLayout(
            rank: entry.rank(for: metric),
            name: displayName,
            songs: songs,
            spokenSongs: spokenSongs,
            rating: RankingFormatting.rating(entry.ratingValue(for: metric), metric: metric),
            bayesian: entry.bayesianValue(for: metric).map(RankingFormatting.bayesian),
            emphasized: isSelected,
            showsChevron: entry.hasAccount && allowsProfile && (routingSession?.dataRouter.connectivity != .offline || localAllowsProfile == true),
            // The profile link's button already makes the row one element (#675).
            combinesAccessibility: !(opensProfile && entry.hasAccount)
        )
        .modifier(RankingRowSurface(isSelected: isSelected, card: cardSurface))
    }
}

// MARK: - Shared row layout

/// Compact rankings row content: `#rank`, the name, the songs column and the
/// accent-coloured value (web `RankingEntry.tsx`: `colRank`, `colName`, `colSongs`,
/// `colRating` = `Colors.accentBlue*`), on one line. Text is primary white throughout
/// (operator rule: no gray de-emphasis on these pages).
///
/// The name is a ``LeaderboardNameText``: it stays inside the name column and scrolls
/// (marquee) when it does not fit, tail-truncating under Reduce Motion (issue #292,
/// reversing batch 7.7's truncate-only rule).
///
/// Adjusted/Weighted add their Bayesian value as a second, smaller line under the
/// value (the web's compact two-row percentile layout). At accessibility Dynamic Type
/// sizes the row stacks (rank + name, then songs + value) and the name wraps instead
/// of truncating or scrolling.
///
/// Inside a fitted section the songs column shares the section's widest songs label,
/// and the section may hide it on every row to give names their room (#38,
/// `leaderboardSectionColumns(_:hidingCrowdedSongsFor:)`); VoiceOver still reads it.
struct RankingRowLayout: View {
    let rank: Int
    let name: String
    let songs: String
    let spokenSongs: String
    let rating: String
    let bayesian: String?
    /// Bold name and value for the selected player's own row (web `isPlayer`).
    var emphasized: Bool = false
    /// A trailing in-card chevron on rows that open something (operator batch 7.12).
    var showsChevron: Bool = false
    /// Combine the columns into one VoiceOver element. Off when a link's button wraps the
    /// row: the button already reads its label as one element, and a second combined
    /// element nested inside it surfaces under the iPad's Open in New Window context
    /// menu, where XCUITest's hit test lands on it and reports the row unhittable
    /// (#675).
    var combinesAccessibility: Bool = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The section's shared rank/rating widths (web `computeRankWidth`, issue #37).
    @Environment(\.leaderboardRowColumns) private var columns
    /// Minimum rank column outside a fitted section (first-run demos), so `#1`…`#10`
    /// names still line up.
    @ScaledMetric(relativeTo: .body) private var rankWidth: CGFloat = 40

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        rankText
                        nameText
                    }
                    // Songs and value share a line when it fits; otherwise they stack and the
                    // value scales down rather than run past the row (folded Duo at AX5: a
                    // 596 pt row in a 350 pt column, under the vertical bar).
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            songsText
                            Spacer(minLength: 8)
                            ratingColumn
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            songsText
                            stackedRatingColumn
                        }
                    }
                }
                // Fill the row like the one-line layout's name column, so the whole band is the
                // target and the selected player's purple band spans the card (#493, #499;
                // `ScoreHistoryListRow` stacks the same way).
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: Self.columnSpacing) {
                    LeaderboardColumnSlot(template: columns?.rankLabel) { rankText }
                        .frame(minWidth: columns == nil ? rankWidth : nil, alignment: .leading)
                    nameText
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !hidesSongs {
                        LeaderboardColumnSlot(
                            template: columns?.songsLabel, alignment: .trailing, font: Self.songsFont
                        ) {
                            songsText
                        }
                    }
                    LeaderboardColumnSlot(template: columns?.ratingLabel, alignment: .trailing) {
                        ratingColumn
                    }
                    if showsChevron {
                        Self.chevron
                    } else if columns != nil {
                        // Keep the rating column aligned with linked rows in the section.
                        Self.chevron.hidden()
                    }
                }
            }
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, 8)
        // The web's 48 pt `entryRow`, like every other leaderboard row (issue #90).
        .frame(minHeight: LeaderboardRowMetrics.minHeight)
        .contentShape(Rectangle())
        .modifier(CombinedRowAccessibility(isOn: combinesAccessibility))
        // Without the combined element, the wrapping button carries the value instead.
        .modifier(HiddenSongsAccessibility(
            spokenSongs: combinesAccessibility && hidesSongs ? spokenSongs : nil
        ))
    }

    /// The section hid the songs column (#38); stacked accessibility-size rows keep it.
    private var hidesSongs: Bool {
        Self.hidesSongs(columns: columns, dynamicTypeSize: dynamicTypeSize)
    }

    /// Whether a row in this section hides its songs column (#38).
    ///
    /// - Parameters:
    ///   - columns: The section's shared columns, if any.
    ///   - dynamicTypeSize: The row's text size; stacked accessibility-size rows keep songs.
    /// - Returns: True when the songs column is hidden and VoiceOver reads it as the value.
    static func hidesSongs(columns: LeaderboardRowColumns?, dynamicTypeSize: DynamicTypeSize) -> Bool {
        columns?.showsSongs == false && !dynamicTypeSize.isAccessibilitySize
    }

    // MARK: Shared metrics

    /// Spacing between the row's columns.
    static let columnSpacing: CGFloat = 10
    /// Horizontal padding inside the row card.
    static let horizontalPadding: CGFloat = 14
    /// The songs played/total column's font.
    static let songsFont: Font = .subheadline

    /// The trailing disclosure chevron (operator batch 7.12).
    static var chevron: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(FestivalText.deemphasized)
            .accessibilityHidden(true)
    }

    /// A row name at its natural one-line size, in the row's font, for width probes
    /// (``RankingRowWidthProbe``); the row itself draws a ``LeaderboardNameText``.
    ///
    /// - Parameters:
    ///   - name: Display name.
    ///   - emphasized: The selected player's own row.
    /// - Returns: A one-line name.
    static func nameText(_ name: String, emphasized: Bool) -> some View {
        Text(name)
            .lineLimit(1)
            .font(LeaderboardNameText.font(emphasized: emphasized))
            .foregroundStyle(FestivalText.primary)
    }

    private var rankText: some View {
        Text("#\(rank.formatted())")
            .font(.body)
            .monospacedDigit()
            .foregroundStyle(FestivalText.primary)
            .fixedSize()
    }

    /// Scrolls when it does not fit, tail-truncating under Reduce Motion (issue #292
    /// reverses batch 7.7's truncate-only rule); wraps at accessibility sizes.
    private var nameText: some View {
        LeaderboardNameText(name: name, emphasized: emphasized)
    }

    private var songsText: some View {
        Text(songs)
            .font(Self.songsFont)
            .fontWeight(emphasized ? .bold : .regular)
            .monospacedDigit()
            .foregroundStyle(FestivalText.primary)
            .fixedSize()
            .accessibilityLabel(spokenSongs)
    }

    /// The value on its own line at accessibility sizes: one line that scales down to
    /// fit the row instead of overflowing it (digits never wrap).
    private var stackedRatingColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(rating)
                .font(.body)
                .fontWeight(emphasized ? .bold : .semibold)
                .monospacedDigit()
                .foregroundStyle(AccentText.blue)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let bayesian {
                Text(bayesian)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(FestivalText.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
        }
    }

    private var ratingColumn: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(rating)
                .font(.body)
                .fontWeight(emphasized ? .bold : .semibold)
                .monospacedDigit()
                .foregroundStyle(AccentText.blue)
            if let bayesian {
                Text(bayesian)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(FestivalText.primary)
            }
        }
        .fixedSize()
    }
}

// MARK: - Leaderboard name

/// A leaderboard row's player or band name (issue #292): one line that stays inside
/// its column and scrolls with the shared ``MarqueeText`` when it does not fit; short
/// names stay still. ``MarqueeText`` tail-truncates instead of scrolling under Reduce
/// Motion (system or in-app), in inactive or hidden scenes and under the debug
/// still-background flag, and VoiceOver always reads the full name.
///
/// At accessibility Dynamic Type sizes, where the rows already stack, the name wraps
/// onto as many lines as it needs instead: the HIG's "Keep text truncation to a
/// minimum as font size increases" (`typography`), and layout lets rows "grow to
/// avoid clipping/overlap and allow multiple lines" (`layout`).
///
/// Shared by every leaderboard row (``RankingRowLayout``, `SongLeaderboardEntryRow`,
/// `SongBandPreviewRow`). It stays a static-text element for VoiceOver and XCUITest.
struct LeaderboardNameText: View {
    /// How a name is laid out at a text size.
    enum Presentation: Equatable {
        /// One line; scrolls when it overflows, else tail-truncates (``MarqueeText``).
        case marquee
        /// As many lines as the name needs.
        case wrapping
    }

    /// Display name, read in full by VoiceOver.
    let name: String
    /// Bold, for the selected player's own row (web `isPlayer`).
    var emphasized: Bool = false
    /// The name has a line of its own in a multi-row card (#364): it wraps rather
    /// than scrolls at every text size.
    var stacked: Bool = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            switch Self.presentation(for: dynamicTypeSize, stacked: stacked) {
            case .marquee:
                MarqueeText(name, font: Self.font(emphasized: emphasized))
            case .wrapping:
                Text(name)
                    .font(Self.font(emphasized: emphasized))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(FestivalText.primary)
        .accessibilityAddTraits(.isStaticText)
    }

    /// The name's layout at a text size.
    ///
    /// - Parameters:
    ///   - size: Current Dynamic Type size.
    ///   - stacked: The name is on its own line of a multi-row card (#364).
    /// - Returns: ``Presentation/wrapping`` at accessibility sizes or when stacked,
    ///   else ``Presentation/marquee``.
    static func presentation(for size: DynamicTypeSize, stacked: Bool = false) -> Presentation {
        stacked || size.isAccessibilitySize ? .wrapping : .marquee
    }

    /// The name's font: body, bold for the selected player's row.
    ///
    /// - Parameter emphasized: The selected player's own row.
    /// - Returns: The row name font.
    static func font(emphasized: Bool) -> Font {
        emphasized ? .body.bold() : .body
    }
}

// MARK: - Songs column fitting (#38)

/// Combines a row's columns into one VoiceOver element unless a wrapping button already
/// does (``RankingRowLayout/combinesAccessibility``).
private struct CombinedRowAccessibility: ViewModifier {
    /// Whether to combine.
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn {
            content.accessibilityElement(children: .combine)
        } else {
            content
        }
    }
}

/// Keeps a hidden songs played/total value in the row's VoiceOver element: the combined
/// row, or the profile link's button that wraps an uncombined row.
struct HiddenSongsAccessibility: ViewModifier {
    /// The spoken songs value when the column is hidden, else nil.
    let spokenSongs: String?

    func body(content: Content) -> some View {
        if let spokenSongs {
            content.accessibilityValue(spokenSongs)
        } else {
            content
        }
    }
}

/// One rankings row's name as its section draws it, for the songs-column fit.
struct RankingRowName: Hashable {
    /// Display name as the row shows it.
    let name: String
    /// Drawn bold (the selected player's row).
    var emphasized: Bool = false
}

extension View {
    /// Share `columns` with the section's rows like `leaderboardSectionColumns(_:)`,
    /// and hide the songs played/total column on **every** row when showing it would
    /// truncate any of `names` at the section's measured width (issue #38).
    ///
    /// The decision re-runs whenever the section width (orientation, split view,
    /// window size) or the text size changes, because both measurements are live.
    ///
    /// - Parameters:
    ///   - columns: The section's fitted rankings columns (`LeaderboardRowColumns.rankings`),
    ///     or nil while the section has no rows (natural widths, nothing to fit), so a
    ///     card keeps one view structure from loading to loaded.
    ///   - names: Every row's name in the section, including a pinned/spotlight row.
    ///   - rowInset: Total horizontal padding between this view's edges and its rows
    ///     (for example 32 for a page that pads its rows by 16 on each side).
    ///   - pageColumns: Columns of rows across the section (pattern `wide-columns`,
    ///     issue #353): the fit measures one column's row width
    ///     (``WideColumns/columnPageWidth(_:columns:)``).
    /// - Returns: This view with the decided columns in its environment.
    func leaderboardSectionColumns(
        _ columns: LeaderboardRowColumns?, hidingCrowdedSongsFor names: [RankingRowName],
        rowInset: CGFloat = 0, pageColumns: Int = 1
    ) -> some View {
        modifier(RankingSongsFit(columns: columns, names: names, rowInset: rowInset, pageColumns: pageColumns))
    }
}

/// Measures a rankings section and its widest possible row, then hides the songs
/// column when that row would not fit (`LeaderboardRowColumns.fittingSongs`).
struct RankingSongsFit: ViewModifier {
    let columns: LeaderboardRowColumns?
    let names: [RankingRowName]
    var rowInset: CGFloat = 0
    var pageColumns: Int = 1
    @State private var availableWidth: CGFloat = 0
    @State private var requiredWidth: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .leaderboardSectionColumns(columns?.fittingSongs(
                availableWidth: Double(Self.rowWidth(section: availableWidth, rowInset: rowInset, columns: pageColumns)),
                requiredWidth: Double(requiredWidth)
            ))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
            .background(alignment: .topLeading) {
                if let columns {
                    RankingRowWidthProbe(columns: columns, names: names)
                        .fixedSize()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { requiredWidth = $0 }
                        .hidden()
                        .accessibilityHidden(true)
                }
            }
    }

    /// One row's width in a section: one column's page-equivalent width less the row
    /// padding, at least 1 once measured; 0 before measurement.
    ///
    /// - Parameters:
    ///   - section: The section's measured width.
    ///   - rowInset: Horizontal padding around each row.
    ///   - columns: Columns of rows across the section.
    /// - Returns: The width a row's columns must fit.
    static func rowWidth(section: CGFloat, rowInset: CGFloat, columns: Int) -> CGFloat {
        guard section > 0 else { return 0 }
        return max(1, WideColumns.columnPageWidth(section, columns: columns) - rowInset)
    }
}

/// A hidden template of the section's widest row with songs shown: the same columns,
/// fonts, spacing and padding as `RankingRowLayout`, with every name stacked so the
/// longest one sets the name column's ideal width.
struct RankingRowWidthProbe: View {
    let columns: LeaderboardRowColumns
    let names: [RankingRowName]

    var body: some View {
        HStack(spacing: RankingRowLayout.columnSpacing) {
            LeaderboardColumnSlot(template: columns.rankLabel) { EmptyView() }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(names.enumerated()), id: \.offset) { _, row in
                    RankingRowLayout.nameText(row.name, emphasized: row.emphasized)
                }
            }
            LeaderboardColumnSlot(
                template: columns.songsLabel, alignment: .trailing, font: RankingRowLayout.songsFont
            ) { EmptyView() }
            LeaderboardColumnSlot(template: columns.ratingLabel, alignment: .trailing) { EmptyView() }
            RankingRowLayout.chevron
        }
        .padding(.horizontal, RankingRowLayout.horizontalPadding)
    }
}

// MARK: - Row surface

/// Per-row material card, with the selected player's accent fill and border on top
/// (web `entryRow` / `playerEntryRow`: `purpleHighlight` rgba(75,15,99,0.75) and a
/// `purpleHighlightBorder` rgba(124,58,237,0.5) hairline). The one leaderboard row design
/// for Song Detail cards, song leaderboards, Leaderboards, Full Rankings and Compete
/// (operator batch 7.4).
///
/// Other rows sit on the shared material card (`festivalRowCard(cornerRadius:)`),
/// fitted to the tinted Liquid Glass card these rows used to draw (issue #291). Under a live
/// `glassEffect` a row skipped its staggered load-in fade (it showed with the page's
/// reveal), so the selected player's row, which never had glass, faded in last
/// (issue #295). HIG Materials: "Don't use Liquid Glass in the content layer. Use
/// standard materials for content-layer elements".
///
/// Inside a flush ``FestivalGlassSection`` or a board's group card segment
/// (``EnvironmentValues/festivalGroupedRow``, issues #381, #543) the group card is the
/// surface: the row draws no card, and the selected
/// player's row is a flat, full-width purple band between the group's hairlines
/// (surface-materials R6: no card in a card).
struct RankingRowSurface: ViewModifier {
    /// Web `Colors.purpleHighlight`.
    static let playerFill = Color(.sRGB, red: 75 / 255, green: 15 / 255, blue: 99 / 255, opacity: 0.75)
    /// Web `Colors.purpleHighlightBorder`.
    static let playerBorder = Color(.sRGB, red: 124 / 255, green: 58 / 255, blue: 237 / 255, opacity: 0.5)

    let isSelected: Bool
    /// False keeps only the selected-row accent, for rows already inside a card.
    var card: Bool = true
    @Environment(\.festivalGroupedRow) private var grouped

    /// What a row draws, given where it sits.
    enum Treatment: Equatable {
        /// Its own rounded material card.
        case card
        /// Nothing: the surrounding card shows through.
        case bare
        /// The selected player's rounded purple card with its border.
        case selectedCard
        /// The selected player's flat, full-width purple band inside a group card.
        case selectedBand
    }

    /// The row's treatment.
    ///
    /// - Parameters:
    ///   - isSelected: The selected player's own row.
    ///   - card: The row is allowed its own card when ungrouped.
    ///   - grouped: The row sits in a flush ``FestivalGlassSection``.
    /// - Returns: What the row draws.
    static func treatment(isSelected: Bool, card: Bool, grouped: Bool) -> Treatment {
        if grouped { return isSelected ? .selectedBand : .bare }
        if isSelected { return .selectedCard }
        return card ? .card : .bare
    }

    func body(content: Content) -> some View {
        switch Self.treatment(isSelected: isSelected, card: card, grouped: grouped) {
        case .selectedBand:
            content.background { Rectangle().fill(Self.playerFill) }
        case .bare:
            content
        case .card, .selectedCard:
            ungrouped(content)
        }
    }

    /// The per-row card treatment outside a group.
    private func ungrouped(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return content
            .background {
                if isSelected {
                    shape.fill(Self.playerFill)
                }
            }
            .modifier(OptionalRowCard(enabled: card && !isSelected))
            .overlay {
                if isSelected {
                    shape.stroke(Self.playerBorder, lineWidth: 1)
                }
            }
    }
}

// MARK: - Selected-row accessibility

/// Overrides a rankings row's spoken label only for the selected player's own
/// row (e.g. "Your rank, 1,234th. PlayerName."); every other row keeps SwiftUI's
/// default combined label so unrelated VoiceOver behavior is unchanged.
struct SelectedRankAccessibilityLabel: ViewModifier {
    let isSelected: Bool
    let rank: Int
    let name: String

    func body(content: Content) -> some View {
        if isSelected {
            content.accessibilityLabel("Your rank, \(RankingFormatting.ordinal(rank)). \(name).")
        } else {
            content
        }
    }
}

// MARK: - Spotlight placeholders

/// Compact "your rank" loading placeholder shown while the selected player's own
/// per-account ranking read (`GET /api/rankings/{instrument}/{accountId}`) is in flight.
struct RankingSpotlightLoadingRow: View {
    var body: some View {
        HStack(spacing: 6) {
            // Operator standard: white spinner, no visible loading subtitle.
            FestivalLoadingView(accessibilityLabel: "Loading your rank")
                .controlSize(.small)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Loading your rank")
    }
}

/// "Not yet ranked" text shown when the selected player has no row on this board.
struct RankingSpotlightUnrankedRow: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(FestivalText.primary)
    }
}

/// Applies the material row card only when enabled.
private struct OptionalRowCard: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.festivalRowCard(cornerRadius: 12)
        } else {
            content
        }
    }
}

// MARK: - Band ranking row

/// One band-rankings row, shared by the overview cards and the full board, in the
/// same compact card layout as ``AccountRankingRow``.
///
/// Navigates to the band's detail page, matching the web client's row link
/// to `/bands/:bandId`.
struct BandRankingRow: View {
    let entry: BandRankingEntry
    let metric: BandRankingMetric
    /// Carried so Band Detail can call its safe `teamKey`-filtered rankings read
    /// instead of the side-effecting `/api/bands/{bandId}` lookup — see
    /// `Bands.swift`'s `BandDetail` documentation (Lane Bands, 2026-09-27).
    let bandType: BandType
    /// Draw the row as its own material card; see ``AccountRankingRow/cardSurface``.
    var cardSurface: Bool = false
    var routingSession: FestivalSession?
    @Environment(\.festivalSession) private var environmentSession
    @State private var localAllowsBand: Bool?
    private var session: FestivalSession? { routingSession ?? environmentSession }

    /// The band a row opens, titled by its members so Band Detail's large title is
    /// right before its board loads (#555).
    ///
    /// - Parameters:
    ///   - entry: A band rankings row.
    ///   - bandType: The board's band size.
    /// - Returns: The band route.
    static func route(_ entry: BandRankingEntry, bandType: BandType) -> AppRoute {
        let names = entry.teamMembers.map { $0.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown User" }
        return .band(
            bandId: entry.bandId, name: names.isEmpty ? nil : BandPageFormatting.title(memberNames: names),
            bandType: bandType.rawValue, teamKey: entry.teamKey
        )
    }

    /// Mac arrow-key rows for a band board.
    ///
    /// - Parameters:
    ///   - entries: Rows in display order.
    ///   - bandType: The board's band size.
    ///   - prefix: Keeps ids unique when one page shows several boards.
    ///   - container: The lazily built card holding them, if any.
    /// - Returns: Rows with ids `prefix + teamKey`.
    static func keyRows(
        _ entries: [BandRankingEntry], bandType: BandType, prefix: String = "", container: String? = nil,
        allows: (BandRankingEntry) -> Bool = { _ in true }
    ) -> [MacKeyRow] {
        entries.filter(allows).map {
            MacKeyRow(id: prefix + $0.teamKey, action: .route(route($0, bandType: bandType)), container: container)
        }
    }

    var body: some View {
        let songs = entry.songsLabel(for: metric)
        let allowed = session?.dataRouter.connectivity != .offline || localAllowsBand == true
        // Band Detail is a full page (issue #352): from the Leaderboards band cards it
        // covers the split, from Band Rankings in the trailing pane it widens that pane.
        Group {
            if allowed {
                ListDetailLink(value: Self.route(entry, bandType: bandType)) { row(songs: songs, allowed: allowed) }
                    .buttonStyle(.plain)
            } else {
                row(songs: songs, allowed: allowed)
            }
        }
        .accessibilityIdentifier("fst.band-rankings.row.\(entry.teamKey)")
        .task(id: "\(String(describing: session?.syncToken(for: [.offlineData])))|\(entry.bandId)|\(entry.teamKey)") {
            guard let session else { return }
            let id = entry.bandId.isEmpty ? await session.dataRouter.bandId(bandType: bandType, teamKey: entry.teamKey) : entry.bandId
            if let id { localAllowsBand = await session.dataRouter.allowsBand(id) }
            else { localAllowsBand = session.dataRouter.connectivity != .offline }
        }
    }

    private func row(songs: String, allowed: Bool) -> some View {
            RankingRowLayout(
                rank: entry.rank(for: metric),
                name: entry.membersLabel,
                songs: songs,
                spokenSongs: RankingsCountText.spokenSongs(songs, fullCombos: metric == .fcrate),
                rating: RankingFormatting.rating(
                    entry.ratingValue(for: metric), metric: metric.asRankingMetric
                ),
                bayesian: entry.bayesianValue(for: metric).map(RankingFormatting.bayesian),
                showsChevron: allowed
            )
            .modifier(RankingRowSurface(isSelected: false, card: cardSurface))
    }
}

// MARK: - Skeleton

/// Redacted placeholder rows shown while a rankings request is in flight; card
/// rows where the loaded rows are cards, at the loaded rows' height so nothing jumps
/// when the data arrives (issue #90). Inside a flush ``FestivalGlassSection`` the
/// placeholders are the group's own entries, separated by its hairlines (#381).
struct RankingsSkeletonRows: View {
    let count: Int
    /// Match full-height leaderboard rows (Leaderboards) instead of plain rows inside a card.
    var cardRows: Bool = false
    @Environment(\.festivalGroupedRow) private var grouped

    var body: some View {
        if grouped {
            // Top-level rows, so the group card separates them like the loaded rows.
            rows
        } else {
            VStack(spacing: 6) { rows }
        }
    }

    private var rows: some View {
        ForEach(0..<count, id: \.self) { _ in
            HStack(spacing: 10) {
                Capsule().frame(width: 28, height: 14)
                Capsule().frame(width: 120, height: 14)
                Spacer()
                Capsule().frame(width: 56, height: 14)
            }
            .foregroundStyle(BrandTokens.surfaceMuted)
            .padding(.horizontal, cardRows ? 14 : 0)
            .frame(minHeight: cardRows ? LeaderboardRowMetrics.minHeight : nil)
            .modifier(RankingRowSurface(isSelected: false, card: cardRows))
            .redacted(reason: .placeholder)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Rail clearance (B6)

extension View {
    /// Keeps a rankings `List`'s rows clear of hardware cutouts beside the iPhone Duo
    /// vertical bar (B6).
    ///
    /// Pads by `cutoutInsets.trailing` (camera occlusion only), not
    /// `overlayInsets.trailing`: the page's safe area already ends at the rail, so the
    /// full overlay inset counted the bar twice and left a rail-wide gap beside it
    /// (the same double inset the Duo lane fixed for the Songs scrubber, `186b430`).
    /// Zero on iPhone and wherever there is no cutout inside the safe area. Full and
    /// Band Rankings no longer use it (their `ScrollView` stops at the rail); song
    /// leaderboards and Player Bands still do.
    ///
    /// - Parameter layout: Current `\.deviceLayout`.
    /// - Returns: The list, inset clear of in-safe-area cutouts.
    func rankingsListRailClearance(_ layout: DeviceLayout) -> some View {
        padding(.trailing, layout.cutoutInsets.trailing)
    }
}

// MARK: - Pager (text footer)

/// Discoverable first/previous/next/last paging footer shared by the song
/// leaderboards, Full Rankings (issue #294: one pager for every instrument and song
/// board) and Player Bands. Band Rankings still uses ``RankingsFloatingBar``.
///
/// The `page / total` badge is one adjustable VoiceOver element ("Page, 2 of 48"):
/// swipe up/down to page, as the floating pager allows.
///
/// The arrows and badge sit on the rows' own card surface (``View/festivalCardCapsule()``,
/// ``View/festivalCard(cornerRadius:)``), like the web `Paginator`'s `frostedCard`
/// arrows (surface-materials R1, issue #319): same fill, translucency, rim and opaque
/// Reduce Transparency / Increase Contrast fallback. Rows never draw beneath the pager
/// (``View/bottomChromeFade(chromeTop:distance:in:legacyScrollTracking:)``), so no
/// row text sits under its glyphs.
///
/// Every layout keeps this one in-content pager under the board, the iPhone Duo
/// vertical bar included (issue #345: never rail toolbar items; HIG Designing for
/// iPhone Duo: "Keep controls near the content they affect"). Where a vertical hinge
/// crosses the board (Duo unfolded or book pose in landscape) it sits on the screen
/// beside the vertical bar instead of on the hinge (``PagerScreenPlacement``).
struct RankingsPagerView: View {
    let page: Int
    let totalPages: Int
    let idPrefix: String
    /// Space above the controls; a list with pinned chrome passes less so its last
    /// row rests one row gap above the pager (issue #293).
    var topPadding: CGFloat = 8
    var offlinePageLimit: Int?
    let onChange: (Int) -> Void

    var body: some View {
        // Web `FixedLeaderboardPagination` / `Paginator`: one centred row of
        // frosted circle arrows around a "page / total" badge (operator batch 7.5).
        VStack(spacing: 4) {
        HStack(spacing: 10) {
            arrow("chevron.backward.2", "First page", id: "page-first", enabled: page > 1) { onChange(1) }
            arrow("chevron.backward", "Previous page", id: "page-previous", enabled: page > 1) { onChange(page - 1) }
            Text("\(page) / \(totalPages)")
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(FestivalText.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                // The row card itself (12 pt corners like the rows), not a capsule:
                // the badge's whole accessibility frame stays on the card (issue #319).
                .festivalCard(cornerRadius: 12)
                .accessibilityElement()
                .accessibilityLabel("Page")
                .accessibilityValue(pagerState.accessibilityValue)
                .accessibilityAdjustableAction { direction in
                    let action: RankingsPagerAction? = switch direction {
                    case .increment: .next
                    case .decrement: .previous
                    @unknown default: nil
                    }
                    if let action, let destination = pagerState.destination(for: action) {
                        onChange(destination)
                    }
                }
                .accessibilityIdentifier("\(idPrefix).page-info")
            arrow("chevron.forward", "Next page", id: "page-next", enabled: page < effectiveLimit) { onChange(page + 1) }
            arrow("chevron.forward.2", "Last page", id: "page-last", enabled: page < effectiveLimit) { onChange(effectiveLimit) }
        }
        if let offlinePageLimit, page >= offlinePageLimit {
            Text("Only the Top \(OfflineSyncLimits.topN) entries are stored offline.")
                .font(.footnote)
                .foregroundStyle(FestivalText.deemphasized)
                .accessibilityIdentifier("\(idPrefix).offline-boundary")
        }
        }
        // One top edge for every control: read left to right at AX5 (issue #462). The
        // row is one group, as ``RankingsGlassPager``, so the pinned selected row reads
        // before the pager (#481).
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(idPrefix).pager")
        .padding(.horizontal, 16)
        .pagerScreenPlacement()
        .padding(.top, topPadding)
        .padding(.bottom, 8)
    }

    /// Clamped page facts for the spoken value and the adjustable action.
    private var pagerState: RankingsPagerState {
        let state = RankingsPagerState(page: page, totalPages: effectiveLimit)
        return state
    }

    private var effectiveLimit: Int { offlinePageLimit.map { min(totalPages, max(1, $0)) } ?? totalPages }

    /// A 44 pt frosted circle arrow (web `arrowBtnBase`), faded when disabled.
    ///
    /// - Parameters:
    ///   - symbol: Chevron symbol.
    ///   - label: Spoken action.
    ///   - id: Identifier suffix.
    ///   - enabled: Whether the move is possible.
    ///   - action: Page change.
    /// - Returns: The arrow button.
    private func arrow(
        _ symbol: String, _ label: String, id: String, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(enabled ? FestivalText.primary : FestivalText.disabled)
                .frame(width: 44, height: 44)
                .festivalCardCapsule()
                .contentShape(Circle())
                .pagerRowHeight()
        }
        .buttonStyle(HighContrastPagerStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier("\(idPrefix).\(id)")
    }
}

// MARK: - Pager reading order

extension View {
    /// Stretch a pager control to its row's height, centred, so every control shares
    /// one top edge.
    ///
    /// SwiftUI orders a container's elements by frame, top edge first, and the XCUITest
    /// hierarchy ignores `accessibilitySortPriority`. At the largest accessibility text
    /// sizes the `page / total` badge grows taller than the fixed 44 pt arrows, so its
    /// top sat above theirs and VoiceOver read "Page" before First and Previous (issue
    /// #462). Equal heights keep the order First, Previous, Page, Next, Last. The row
    /// must be `fixedSize(horizontal: false, vertical: true)` so it stays as tall as its
    /// tallest control.
    ///
    /// - Returns: The control, as tall as its row.
    func pagerRowHeight() -> some View {
        frame(maxHeight: .infinity).contentShape(Rectangle())
    }
}

// MARK: - Pager screen placement

/// Which side of an iPhone Duo hinge a board's pager sits on (issue #345).
///
/// Unfolded (or in book pose) in landscape a full-width board divides into two screens:
/// at the hinge in book pose, at the midpoint of the free space beside the vertical bar
/// when flat (``DeviceLayout/screenDivide(layoutDirection:flatContentFrame:)``, owner #361), where the
/// board's two columns meet. The pager moves to the screen beside the vertical bar (the
/// right screen in the usual landscape), within thumb reach of the rail, as Android's
/// unfolded song band board puts its pager on the trailing side. HIG Designing for iPhone Duo: "use
/// reserved-region APIs to keep important elements clear of the center" and "move only
/// what's necessary": the rows and the pinned selected row keep their full width.
enum PagerScreenPlacement {
    /// Narrowest screen side the pager moves into; a narrower side keeps the whole
    /// container (the pager's four 44 pt arrows, its badge and 16 pt margins).
    static let minimumRegion: CGFloat = 320

    /// The rectangle, in the container's own coordinates, to centre the pager in.
    ///
    /// - Parameters:
    ///   - container: The pager container's frame in window coordinates (leading-edge x).
    ///   - hinge: ``DeviceLayout/screenDivide(layoutDirection:flatContentFrame:)``: the book-pose hinge,
    ///     or the flat inner display's free-space midline; nil without either.
    ///   - preferredEdge: The vertical bar's edge (the pager's screen); `.trailing`
    ///     when there is no vertical bar.
    /// - Returns: Nil (centre in the whole container) unless a vertical hinge crosses
    ///   the container; otherwise the preferred side of the hinge, or the other side
    ///   when the preferred one is narrower than ``minimumRegion``.
    static func region(container: CGRect, hinge: CGRect?, preferredEdge: HorizontalEdge) -> CGRect? {
        guard let hinge, hinge.height >= hinge.width,
              hinge.minX > container.minX, hinge.maxX < container.maxX,
              hinge.maxY > container.minY, hinge.minY < container.maxY else { return nil }
        let leading = CGRect(x: 0, y: 0, width: hinge.minX - container.minX, height: container.height)
        let trailing = CGRect(
            x: hinge.maxX - container.minX, y: 0,
            width: container.maxX - hinge.maxX, height: container.height
        )
        let sides = preferredEdge == .trailing ? [trailing, leading] : [leading, trailing]
        return sides.first { $0.width >= minimumRegion }
    }
}

/// Centres the pager on one screen of an iPhone Duo inner display (``PagerScreenPlacement``),
/// else across the whole width. Measures its own full-width frame, so the placement
/// never feeds back into the measurement.
private struct PagerScreenPlacementModifier: ViewModifier {
    @Environment(\.deviceLayout) private var layout
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var container: CGRect = .zero

    func body(content: Content) -> some View {
        let region = PagerScreenPlacement.region(
            container: container,
            hinge: layout.screenDivide(layoutDirection: layoutDirection, flatContentFrame: flatContentFrame),
            preferredEdge: preferredEdge
        )
        content
            .frame(width: region?.width)
            .padding(.leading, region?.minX ?? 0)
            .frame(maxWidth: .infinity, alignment: region == nil ? .center : .leading)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { container = $0 }
    }

    /// The full board already excludes the rail. SwiftUI's root geometry can report
    /// that same width *and* the rail inset, so subtracting the inset again shifts the
    /// divider. Inside a split or a simulated window, keep using the window divider.
    private var flatContentFrame: CGRect? {
        #if DEBUG && os(iOS)
        guard DebugDuoWindowRemote.shared.window == nil else { return nil }
        #endif
        return layout.windowWidthClassOverride == nil ? container : nil
    }

    /// The vertical bar's edge, else trailing.
    private var preferredEdge: HorizontalEdge {
        if case let .verticalBar(edge) = layout.sectionChrome { return edge }
        return .trailing
    }
}

extension View {
    /// Spread the pager across the board, or onto the screen beside the vertical bar
    /// where an iPhone Duo hinge crosses it (issue #345).
    ///
    /// - Returns: The pager, full width, with its content placed.
    func pagerScreenPlacement() -> some View {
        modifier(PagerScreenPlacementModifier())
    }
}

// MARK: - Board bottom chrome

extension View {
    /// Pin a board's bottom chrome (the selected row and the pager) under its rows as a
    /// bottom safe-area inset, read after the rows ([leaderboard-row] R5).
    ///
    /// SwiftUI orders an inset's content before the view it insets, so VoiceOver would
    /// read the pinned row and pager before the board's header and rows (#461). The board
    /// takes a higher sort priority inside a container at the default priority (the
    /// `FestivalReloadGate` precedent), so reading order follows the web DOM — header,
    /// rows, pinned row, pager — without lifting the board above the page's own controls.
    ///
    /// - Parameter chrome: The pinned bottom chrome.
    /// - Returns: The board with its chrome inset beneath it.
    func boardBottomChrome<Chrome: View>(@ViewBuilder _ chrome: () -> Chrome) -> some View {
        accessibilitySortPriority(1)
            .safeAreaInset(edge: .bottom, spacing: 0, content: chrome)
            .accessibilityElement(children: .contain)
            .accessibilitySortPriority(0)
    }
}

// MARK: - Floating pager

/// Floating bottom bar for Band Rankings: a material pager
/// capsule (`« ‹ 1 / 34,757 › »`) beside the board's switcher menu, mirroring the
/// web's floating pagination pill and instrument pill (`FullRankingsPage.tsx`).
///
/// Place it with `.safeAreaInset(edge: .bottom)` on the page: inside a `TabView` the
/// page's bottom safe area already ends above the floating tab bar, so the bar sits
/// above it and the scroll content insets under it. On the iPhone Duo vertical bar it
/// shows the pager alone (issue #345: the pager never moves into the rail), because
/// the caller keeps its switcher menu in the rail there (`/duo` J1); unfolded, it sits
/// on the screen beside the vertical bar (``PagerScreenPlacement``).
///
/// Layout falls back in order: one row with the menu's title, one row with an
/// icon-only menu, then pager above menu (large Dynamic Type).
struct RankingsFloatingBar<SwitcherMenu: View>: View {
    /// Nil while the first page of a new selection loads: only the menu shows.
    let pager: RankingsPagerState?
    let idPrefix: String
    var offlinePageLimit: Int? = nil
    let onChange: (Int) -> Void
    /// Board switcher (instrument or band size); `true` asks for its visible title.
    @ViewBuilder let menu: (_ showsTitle: Bool) -> SwitcherMenu
    @Environment(\.deviceLayout) private var layout

    var body: some View {
        Group {
            if layout.sectionChrome.isVerticalBar {
                pagerView
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        pagerView
                        placedMenu(showsTitle: true)
                    }
                    HStack(spacing: 8) {
                        pagerView
                        placedMenu(showsTitle: false)
                    }
                    VStack(spacing: 8) {
                        pagerView
                        placedMenu(showsTitle: true)
                    }
                }
            }
        }
        // The menu is the bar's only child until the first page loads, and iOS kept it
        // ahead of the pager inserted later: VoiceOver read "Band size" before the page
        // controls drawn to its left (or above it at AX5). One container with the pager
        // first reads them as drawn (#620).
        .accessibilityElement(children: .contain)
        .padding(.horizontal, 16)
        .pagerScreenPlacement()
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var pagerView: some View {
        if let pager {
            VStack(spacing: 4) {
                RankingsGlassPager(state: effectivePager(pager), idPrefix: idPrefix, onChange: onChange)
                if let offlinePageLimit, pager.page >= offlinePageLimit {
                    Text("Only the Top \(OfflineSyncLimits.topN) entries are stored offline.")
                        .font(.footnote).foregroundStyle(FestivalText.deemphasized)
                        .accessibilityIdentifier("\(idPrefix).offline-boundary")
                }
            }
                .accessibilitySortPriority(1)
        }
    }

    private func effectivePager(_ pager: RankingsPagerState) -> RankingsPagerState {
        guard let offlinePageLimit else { return pager }
        return .init(page: pager.page, totalPages: min(pager.totalPages, offlinePageLimit))
    }

    /// The switcher menu, rebuilt whenever the pager beside it appears or changes.
    ///
    /// Until the first page loads the menu is the bar's only child, and on iPad the iOS
    /// platform menu's element then kept the whole bar's frame after the pager arrived: a
    /// 560 × 124 pt "Band size" target over the pager at AX5 (345 pt at the default size),
    /// so VoiceOver's focus ring and touch exploration found the menu where the page
    /// badge is (issue #462). A new identity per pager label lays the element out afresh;
    /// a placeholder in the pager's slot, `fixedSize`, `compositingGroup`, a constant `id`
    /// or a `.contain` wrapper did not.
    ///
    /// - Parameter showsTitle: Whether the pill shows the board's name.
    /// - Returns: The caller's menu with an identity tied to the pager's label.
    private func placedMenu(showsTitle: Bool) -> some View {
        menu(showsTitle).id(pager?.label)
    }
}

/// The material pager capsule (``View/festivalCardCapsule()``): First, Previous, the `page / total` label, Next, Last.
///
/// Buttons are SF Symbols with spoken titles ("First Page" …) and keep their
/// existing `<idPrefix>.page-*` identifiers. The label is one adjustable element
/// ("Page, 1 of 34,757"): VoiceOver swipes up/down to page.
///
/// Like ``RankingsPagerView``, the arrows keep a fixed 44 pt target while their symbols
/// and the label grow with Dynamic Type, and the label shrinks to fit: the targets used
/// to scale to 124 pt at AX5, which pushed First Page and Last Page off an iPhone screen
/// (issue #454).
struct RankingsGlassPager: View {
    let state: RankingsPagerState
    let idPrefix: String
    let onChange: (Int) -> Void
    /// HIG Accessibility: iOS, iPadOS default control size 44×44 pt.
    private let buttonSize: CGFloat = 44

    var body: some View {
        HStack(spacing: 0) {
            button(.first)
            button(.previous)
            Text(state.label)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(FestivalText.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 6)
                .frame(minWidth: buttonSize, minHeight: buttonSize)
                // The shape makes the 44 pt frame the element's frame; without it the
                // audit measured the bare text (31 × 18 pt, "Hit area is too small").
                .contentShape(Rectangle())
                .accessibilityElement()
                .accessibilityLabel("Page")
                .accessibilityValue(state.accessibilityValue)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: go(.next)
                    case .decrement: go(.previous)
                    @unknown default: break
                    }
                }
                .accessibilityIdentifier("\(idPrefix).page-info")
            button(.next)
            button(.last)
        }
        // One top edge for every control: read left to right at AX5 (issue #462).
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
        .festivalCardCapsule()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(idPrefix).pager")
    }

    /// Move to an action's destination when it is enabled.
    ///
    /// - Parameter action: Pager step.
    private func go(_ action: RankingsPagerAction) {
        if let destination = state.destination(for: action) { onChange(destination) }
    }

    /// One symbol button; disabled at the matching edge.
    ///
    /// - Parameter action: Pager step.
    /// - Returns: A 44 pt plain button with a spoken title and stable id.
    private func button(_ action: RankingsPagerAction) -> some View {
        let enabled = state.destination(for: action) != nil
        return Button { go(action) } label: {
            Image(systemName: Self.symbol(action))
                .font(.body.weight(.semibold))
                .foregroundStyle(enabled ? FestivalText.primary : FestivalText.disabled)
                .frame(width: buttonSize, height: buttonSize)
                .contentShape(Circle())
                .pagerRowHeight()
        }
        .buttonStyle(HighContrastPagerStyle())
        .disabled(!enabled)
        .accessibilityLabel(Self.title(action))
        .accessibilityIdentifier("\(idPrefix).page-\(action.rawValue)")
    }

    /// SF Symbol for an action (web `«`, `‹`, `›`, `»`).
    ///
    /// - Parameter action: Pager step.
    /// - Returns: Symbol name.
    static func symbol(_ action: RankingsPagerAction) -> String {
        switch action {
        case .first: "chevron.backward.2"
        case .previous: "chevron.backward"
        case .next: "chevron.forward"
        case .last: "chevron.forward.2"
        }
    }

    /// Spoken title for an action.
    ///
    /// - Parameter action: Pager step.
    /// - Returns: "First Page", "Previous Page", "Next Page" or "Last Page".
    static func title(_ action: RankingsPagerAction) -> String {
        switch action {
        case .first: "First Page"
        case .previous: "Previous Page"
        case .next: "Next Page"
        case .last: "Last Page"
        }
    }
}

/// Material pill label for a board switcher menu in ``RankingsFloatingBar``: the
/// board's icon, plus its name when there is room (web instrument pill).
///
/// The pill is one accessibility element that the menu names ("Band size, Duos"). Without
/// that, macOS turned the icon and the title into two separate 28 × 14 pt menu buttons,
/// so VoiceOver read the menu twice and drew a focus ring smaller than the 44 pt pill
/// (issue #454).
struct RankingsSwitcherPillLabel<Icon: View>: View {
    let title: String
    let showsTitle: Bool
    @ViewBuilder let icon: () -> Icon
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 44

    var body: some View {
        HStack(spacing: 8) {
            icon()
            if showsTitle {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .foregroundStyle(FestivalText.primary)
        .padding(.leading, showsTitle ? 8 : 0)
        .padding(.trailing, showsTitle ? 14 : 0)
        .frame(minWidth: height, minHeight: height)
        .contentShape(Capsule())
        .festivalCardCapsule()
        .accessibilityElement(children: .ignore)
    }
}

// MARK: - Ranked-count header

/// The board's ranked count ("868,901 ranked players") as the first line under the
/// large title (web `PageHeader` subtitle, `rankings.totalRanked`).
///
/// Content, not `navigationSubtitle`: the system subtitle renders too small to read
/// comfortably (operator, 2026-09-28), so this uses `.subheadline` semibold in
/// primary white and scales with Dynamic Type.
struct RankingsCountHeader: View {
    let text: String
    let id: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(FestivalText.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 4)
            .accessibilityIdentifier(id)
    }
}

// MARK: - Metric picker

/// Native toolbar menu for the shared account rank-by metrics.
///
/// Offers only the metrics Settings › Experimental Ranks enables (pattern
/// `experimental-ranks`); pages show it only while the switch is on, as on the web.
struct RankByMenu: View {
    @Binding var selection: RankingMetric
    @AppStorage(ExperimentalRanks.storageKey) private var experimentalRanks = ExperimentalRanks.defaultValue

    private var metrics: [RankingMetric] { RankingMetric.enabled(experimentalRanks: experimentalRanks) }

    var body: some View {
        PageToolMenu("Rank By", choices: choices) {
            Picker("Rank By", selection: $selection) {
                ForEach(metrics) { metric in
                    Text(metric.label).tag(metric)
                }
            }
        } label: {
            Label(selection.label, systemImage: "arrow.up.arrow.down")
        }
        .accessibilityIdentifier("fst.rankings.rank-by-menu")
    }

    /// The metrics for the floating tool's sheet (``PageToolMenu``).
    private func choices() -> [PageToolMenuChoice] {
        metrics.map { metric in
            PageToolMenuChoice(
                id: "fst.rankings.rank-by.\(metric.rawValue)", label: AnyView(Text(metric.label)),
                isSelected: metric == selection, action: { selection = metric }
            )
        }
    }
}

/// Native toolbar menu for the band-safe rank-by metrics (no Max Score), in the web's
/// order, Total Score first (`BandRankingMetric.menuOrder`, pattern `experimental-ranks` R1).
///
/// Offers only the metrics Settings › Experimental Ranks enables (pattern
/// `experimental-ranks`); pages show it only while the switch is on, as on the web.
struct BandRankByMenu: View {
    @Binding var selection: BandRankingMetric
    @AppStorage(ExperimentalRanks.storageKey) private var experimentalRanks = ExperimentalRanks.defaultValue

    private var metrics: [BandRankingMetric] { BandRankingMetric.enabled(experimentalRanks: experimentalRanks) }

    var body: some View {
        PageToolMenu("Rank By", choices: choices) {
            Picker("Rank By", selection: $selection) {
                ForEach(metrics) { metric in
                    Text(metric.label).tag(metric)
                }
            }
        } label: {
            Label(selection.label, systemImage: "arrow.up.arrow.down")
        }
        .accessibilityIdentifier("fst.band-rankings.rank-by-menu")
    }

    /// The metrics for the floating tool's sheet (``PageToolMenu``).
    private func choices() -> [PageToolMenuChoice] {
        metrics.map { metric in
            PageToolMenuChoice(
                id: "fst.band-rankings.rank-by.\(metric.rawValue)", label: AnyView(Text(metric.label)),
                isSelected: metric == selection, action: { selection = metric }
            )
        }
    }
}
