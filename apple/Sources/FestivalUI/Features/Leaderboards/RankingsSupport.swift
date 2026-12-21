import CoreGraphics
import FestivalAppSupport
import FestivalCore
import FestivalDesign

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
}

// MARK: - Account ranking row

/// One account-rankings row, shared by the overview cards and the full board.
///
/// A compact single-line row (rank, name, `728 / 729`, accent-coloured value),
/// matching the web client's `RankingEntry` inside `RankingCard.tsx`. In the
/// Leaderboards overview and Compete previews the rows are entries of one group card,
/// like the Rivals cards (the grouped-row policy, issue #381; no card
/// in a card); on the full boards each row is a segment of the page's group card
/// (``FestivalGroupSegment``, owner #543), and only the pinned footer keeps a card.
///
/// Navigates to the viewed player's profile, matching the web client's row link
/// to `/player/:accountId` (or Statistics for the signed-in player, which native
/// resolves the same way once a selected-profile route exists). Anonymous
/// production rows (empty `accountId`) render the same content without a link.
enum AccountRankingRow {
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
        _ entries: [AccountRankingEntry], prefix: String = "", container: String? = nil
    ) -> [MacKeyRow] {
        entries.filter(\.hasAccount).map {
            MacKeyRow(id: prefix + $0.id, action: .route(route($0)), container: container)
        }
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
enum RankingRowLayout {
    /// Whether a row in this section hides its songs column (#38).
    ///
    /// - Parameters:
    ///   - columns: The section's shared columns, if any.
    ///   - dynamicTypeSize: The row's text size; stacked accessibility-size rows keep songs.
    /// - Returns: True when the songs column is hidden and VoiceOver reads it as the value.
    static func hidesSongs(columns: LeaderboardRowColumns?, dynamicTypeSize: FestivalDynamicTypeSize) -> Bool {
        columns?.showsSongs == false && !dynamicTypeSize.isAccessibilitySize
    }

    // MARK: Shared metrics

    /// Spacing between the row's columns.
    static let columnSpacing: CGFloat = 10
    /// Horizontal padding inside the row card.
    static let horizontalPadding: CGFloat = 14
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
enum LeaderboardNameText {
    /// How a name is laid out at a text size.
    enum Presentation: Equatable {
        /// One line; scrolls when it overflows, else tail-truncates (``MarqueeText``).
        case marquee
        /// As many lines as the name needs.
        case wrapping
    }

    /// The name's layout at a text size.
    ///
    /// - Parameters:
    ///   - size: Current Dynamic Type size.
    ///   - stacked: The name is on its own line of a multi-row card (#364).
    /// - Returns: ``Presentation/wrapping`` at accessibility sizes or when stacked,
    ///   else ``Presentation/marquee``.
    static func presentation(for size: FestivalDynamicTypeSize, stacked: Bool = false) -> Presentation {
        stacked || size.isAccessibilitySize ? .wrapping : .marquee
    }
}

/// One rankings row's name as its section draws it, for the songs-column fit.
struct RankingRowName: Hashable {
    /// Display name as the row shows it.
    let name: String
    /// Drawn bold (the selected player's row).
    var emphasized: Bool = false
}

/// Measures a rankings section and its widest possible row, then hides the songs
/// column when that row would not fit (`LeaderboardRowColumns.fittingSongs`).
enum RankingSongsFit {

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
/// (the grouped-row policy, issues #381, #543) the group card is the
/// surface: the row draws no card, and the selected
/// player's row is a flat, full-width purple band between the group's hairlines
/// (surface-materials R6: no card in a card).
enum RankingRowSurface {
    /// Web `Colors.purpleHighlight`.
    static let playerFill = BrandColor(red: 75 / 255, green: 15 / 255, blue: 99 / 255, alpha: 0.75)
    /// Web `Colors.purpleHighlightBorder`.
    static let playerBorder = BrandColor(red: 124 / 255, green: 58 / 255, blue: 237 / 255, alpha: 0.5)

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
}

// MARK: - Band ranking row

/// One band-rankings row, shared by the overview cards and the full board, in the
/// same compact card layout as ``AccountRankingRow``.
///
/// Navigates to the band's detail page, matching the web client's row link
/// to `/bands/:bandId`.
enum BandRankingRow {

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
        _ entries: [BandRankingEntry], bandType: BandType, prefix: String = "", container: String? = nil
    ) -> [MacKeyRow] {
        entries.map {
            MacKeyRow(id: prefix + $0.teamKey, action: .route(route($0, bandType: bandType)), container: container)
        }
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
    static func region(container: CGRect, hinge: CGRect?, preferredEdge: FestivalHorizontalEdge) -> CGRect? {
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

/// The material pager capsule (`festivalCardCapsule`): First, Previous, the `page / total` label, Next, Last.
///
/// Buttons are SF Symbols with spoken titles ("First Page" …) and keep their
/// existing `<idPrefix>.page-*` identifiers. The label is one adjustable element
/// ("Page, 1 of 34,757"): VoiceOver swipes up/down to page.
///
/// Like ``RankingsPagerView``, the arrows keep a fixed 44 pt target while their symbols
/// and the label grow with Dynamic Type, and the label shrinks to fit: the targets used
/// to scale to 124 pt at AX5, which pushed First Page and Last Page off an iPhone screen
/// (issue #454).
enum RankingsGlassPager {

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
