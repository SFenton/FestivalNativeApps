import CoreGraphics
import Foundation
import FestivalAppSupport
import FestivalCore
import FestivalDesign

#if DEBUG
/// Screenshot-only hook: `FST_DEBUG_SONG=<title or songId>` auto-pushes that
/// song's Detail once the catalogue loads, so `tools/ios_sim.py shot` can
/// capture Song Detail without manual navigation. Never compiled into Release.
enum FestivalDebugLaunch {
    static var songTitleOrId: String? {
        let value = ProcessInfo.processInfo.environment["FST_DEBUG_SONG"]
        return (value?.isEmpty ?? true) ? nil : value
    }

    /// `FST_DEBUG_SONG_BAND=<bandType>` (e.g. `Band_Duets`) with `FST_DEBUG_SONG`
    /// pushes that song's full band leaderboard instead of its Detail page, so
    /// screenshots of every device and pose reach it without scrolling (issue #306).
    static var songBandType: String? {
        let value = ProcessInfo.processInfo.environment["FST_DEBUG_SONG_BAND"]
        return (value?.isEmpty ?? true) ? nil : value
    }

    /// `FST_DEBUG_SONG_INSTRUMENT=<instrument rawValue>` (e.g. `Solo_Guitar`) with
    /// `FST_DEBUG_SONG` pushes that song's solo Song Leaderboard (page 1) instead of its
    /// Detail page, so its song header can be captured directly (issue #315).
    static var songInstrument: Instrument? {
        ProcessInfo.processInfo.environment["FST_DEBUG_SONG_INSTRUMENT"].flatMap(Instrument.init(rawValue:))
    }
}
#endif

enum SongsScreen {
    enum LoadState {
        case loading
        case loaded(CatalogPayload)
        case failed(ServiceIssue)

        /// Whether the catalogue is still loading (drives ``FestivalReloadGate``).
        var isLoading: Bool {
            if case .loading = self { return true }
            return false
        }

        var isFailed: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    /// Coordinate space shared by the Duo bottom Filter field and the faded list.
    static let pageSpace = "fst.songs.page"

    /// Whether the section title lives in a bar above the List (iOS 26 scroll-edge
    /// effect) instead of opaque pinned List headers.
    static var usesSectionBar: Bool {
        if #available(iOS 26.0, macOS 26.0, *) { return true }
        return false
    }

    /// Stable key for a group's in-list title, from the group's scroll target.
    static func headerKey(_ id: AnyHashable) -> String { "\(id)" }

    /// A row's stagger index while the first rows are revealed: its place among them, or
    /// past the first screen for every other row, so rows a scroll or a section jump
    /// reaches during the reveal fade in with the rest instead of appearing opaque
    /// (load-transition R5, #323). Nil once the reveal is over (the plain row path).
    ///
    /// - Parameters:
    ///   - songId: The row's song.
    ///   - fadeOrder: Stagger index per first-screen song id; empty after the reveal.
    /// - Returns: The index to hand `festivalFadeIn(staggerIndex:)`.
    static func fadeIndex(_ songId: String, in fadeOrder: [String: Int]) -> Int? {
        guard !fadeOrder.isEmpty else { return nil }
        return fadeOrder[songId] ?? FestivalFadeIn.maxStaggeredItems
    }
}

/// Starts the A–Z scrubber's region below the collapsed inline bar or, at accessibility
/// sizes, 8 pt below the expanded header (issue #388): the large title and Filter field
/// then reach below the collapsed top (the field ended at y 312 at AX5, under the rail).
///
/// Reads ``SongsScrollChrome/expandedTopInset`` itself, so the inset re-renders only
/// this modifier, never the List (issue #8).
enum ScrubberTopReserve {

    /// The scrubber region's top.
    ///
    /// - Parameters:
    ///   - collapsed: The top below the collapsed inline bar.
    ///   - expandedInset: ``SongsScrollChrome/expandedTopInset``.
    ///   - accessibility: Whether an accessibility text size is in effect.
    /// - Returns: `collapsed`, or 8 pt below the expanded header at accessibility sizes.
    static func top(collapsed: CGFloat, expandedInset: CGFloat, accessibility: Bool) -> CGFloat {
        accessibility ? max(collapsed, expandedInset + 8) : collapsed
    }
}

// MARK: - Landscape grid policy

/// Pure rules for the Songs landscape grid (`.agents/design/apple/split-view.md`): the
/// app-wide ``WideColumns`` rule (pattern `wide-columns`, issue #350).
enum SongGridPolicy {
    /// Gap between the two cards of a grid row.
    static let spacing: CGFloat = WideColumns.spacing

    /// Two cards fit in a wide regular window in either orientation. Compact windows keep one.
    ///
    /// - Parameter layout: The page's device layout.
    /// - Returns: 1 or 2.
    static func columns(layout: DeviceLayout) -> Int {
        WideColumns.count(layout: layout)
    }

    /// Chunk a section's songs into rows of `columns`, keeping order (row-major).
    ///
    /// - Parameters:
    ///   - songs: The section's songs.
    ///   - columns: Cards per row (at least 1).
    /// - Returns: The rows; only the last may be short.
    static func rows<Item>(_ songs: [Item], columns: Int) -> [[Item]] {
        WideColumns.rows(songs, columns: columns)
    }
}
