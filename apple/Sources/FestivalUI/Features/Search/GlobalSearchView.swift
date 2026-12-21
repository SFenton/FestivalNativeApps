import CoreGraphics
import Foundation
import FestivalCore

// MARK: - Identifiers

/// Accessibility identifiers of one search surface: `fst.global-search.*` for global
/// search, `fst.profile.*` for the Profiles sheet (issue #600).
struct GlobalSearchIdentifiers: Equatable, Sendable {
    /// Prefix of every identifier, e.g. "fst.global-search".
    let prefix: String
    /// Backoff key prefix of the sections' service-status rows.
    let statusScope: String
    /// The sheet's own text field (macOS profile sheet and the Mac search sheet).
    let field: String
    /// The field's clear button.
    let clear: String
    /// Player rows carry one identifier per account (`fst.profile.result.<accountId>`)
    /// rather than one shared `result.player`.
    let perAccountPlayerRows: Bool

    /// The identifiers for a surface that searches `targets`.
    ///
    /// - Parameter targets: What the surface searches.
    init(_ targets: GlobalSearchTargets) {
        switch targets {
        case .global:
            prefix = "fst.global-search"
            statusScope = "global-search"
            field = "fst.global-search.field"
            clear = "fst.global-search.clear"
            perAccountPlayerRows = false
        case .profiles:
            prefix = "fst.profile"
            statusScope = "profile"
            field = "fst.profile.search"
            clear = "fst.profile.clear"
            perAccountPlayerRows = true
        }
    }

    /// `prefix.suffix`.
    ///
    /// - Parameter suffix: e.g. "scope", "hint", "section.players".
    /// - Returns: The full identifier.
    func callAsFunction(_ suffix: String) -> String { "\(prefix).\(suffix)" }

    /// A player result's identifier.
    ///
    /// - Parameter accountId: The result's account.
    /// - Returns: `result.player`, or `result.<accountId>` on the Profiles sheet.
    func player(_ accountId: String) -> String {
        self(perAccountPlayerRows ? "result.\(accountId)" : "result.player")
    }
}

// MARK: - Results

/// Search results: a scope bar (All · Songs · Players · Bands, or All · Players · Bands
/// on the Profiles sheet, issue #600) over song rows then player rows then band cards,
/// mirroring the web `SearchModal` (`.agents/controls/global-search/spec.md`, pattern
/// `search-scopes`). In "All" each rendered section has its
/// Songs / Players / Bands title (issue #348, section-headers R9); a single scope has
/// none, because the scope bar already names it (issue #299).
///
/// The search field and scope bar sit on top; results, one centred spinner or a centred
/// message fill the rest. Every result is its own `List` row
/// holding one action (`.agents/platforms/apple/architecture.md`, "List rows hold one
/// action"). In wide landscape (``WideColumns``, pattern `wide-columns`, issue #350) a
/// section's cards pair up two per row, row-major, each still its own plain-style
/// button; titles and failure messages stay full width. Placement per layout:
/// `.agents/controls/global-search/ios.md`.
enum GlobalSearchResults {
    /// Quiet period before announcing, so typing or a second section settling does not
    /// speak intermediate counts.
    static let announcementDelay: Duration = .milliseconds(700)

    // MARK: Building blocks

    /// "artist · year · duration", like a Songs row.
    static func subtitle(for song: Song) -> String {
        var text = song.artist
        if let year = song.year, year != 0 { text += " · \(year)" }
        if let duration = song.formattedDuration { text += " · \(duration)" }
        return text
    }
}

// MARK: - Result geometry

/// Insets and minimums shared by native result lists.
enum GlobalSearchResultLayout {
    static let cardVerticalInset: CGFloat = 2
    static let resultHorizontalInset: CGFloat = 16
    static let cardHorizontalInset = resultHorizontalInset
    static let headingHorizontalInset: CGFloat = 20
    static let headingBottomInset: CGFloat = 6
    static let artworkSize: CGFloat = 44
    static let songVerticalPadding: CGFloat = 10
    static let playerCardMinimumHeight: CGFloat = 54

    /// - Parameter first: Whether this is the first visible category.
    /// - Returns: The spacing before its heading.
    static func headingTopInset(first: Bool) -> CGFloat { first ? 2 : 16 }
}
