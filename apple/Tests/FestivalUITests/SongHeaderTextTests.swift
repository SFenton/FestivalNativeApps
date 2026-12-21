#if os(macOS)
import AppKit
import Testing
@testable import FestivalCore
@testable import FestivalUI

/// The in-page song header's title fills the width beside the art on one line
/// (scrolling when it overflows) instead of wrapping beside empty space (issue #315),
/// and still wraps at accessibility text sizes.
@MainActor
struct SongHeaderTextTests {
    /// Width measured by the probe after layout.
    private final class Probe { var width: CGFloat = 0 }

    private let long = "Through the Fire and Flames and Several More Words"
    private let rowWidth: CGFloat = 320
    private let artWidth: CGFloat = 80
    private let spacing: CGFloat = 12

    /// Lay out a header row (art placeholder + text column) like Song Leaderboard's.
    ///
    /// - Parameters:
    ///   - title: Song title.
    ///   - size: Dynamic Type size.
    ///   - probe: Receives the text column's laid-out width.
    /// - Returns: The row's fitting height.




    // MARK: Leaderboard header row

    /// A session whose client points at a closed loopback port; the rows below carry
    /// no artwork, so nothing is requested.
    private func offlineSession() throws -> FestivalSession {
        let client = try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:9")!)
        return FestivalSession(factory: { client })
    }

    /// A song with no artwork.
    private func song(_ title: String) -> Song {
        Song(
            songId: "fixture-song", title: title, artist: "DragonForce", album: nil,
            year: 2006, durationSeconds: 441, albumArt: nil, difficulty: nil,
            pathArtifactGenerationId: nil, sig: nil, maxScores: nil, doubleBassSupported: nil
        )
    }

    /// Lay out the shared leaderboard header (Song Leaderboard, Band Song Leaderboard).
    ///
    /// - Parameters:
    ///   - title: Song title.
    ///   - size: Dynamic Type size.
    ///   - probe: Receives the row's laid-out width.
    /// - Returns: The row's fitting height.


    /// macOS fonts do not grow with Dynamic Type, so the title must wrap past the
    /// 80 pt art to change the row's height.

    // MARK: Scrolled away

    @Test func scrollAwayPolicyWaitsForTheHeadersBottomEdge() {
        #expect(!SongHeaderScrollAway.isHidden(offset: 0, headerBottom: 120))
        #expect(!SongHeaderScrollAway.isHidden(offset: 119, headerBottom: 120))
        #expect(SongHeaderScrollAway.isHidden(offset: 120, headerBottom: 120))
        #expect(SongHeaderScrollAway.isHidden(offset: 400, headerBottom: 120))
        #expect(!SongHeaderScrollAway.isHidden(offset: 400, headerBottom: 0), "unmeasured header")
        #expect(!SongHeaderScrollAway.isHidden(offset: .infinity, headerBottom: 120))
    }

    /// Scrolled under the bar, a board's header is reported hidden (the boards then
    /// build the pinned ``SongBarTitleToolbarItem``); scrolled back, shown again. Covers
    /// the Song Leaderboard's `List`, whose recycled header row once never reported it,
    /// and the Band Song Leaderboard's `ScrollView`, on both reading paths.

    /// Song Details' hero reports its title's bottom edge in the scroll content, so the
    /// threshold stays put while the page scrolls (scroll-view coordinates move with
    /// the bar, which hid the pinned title again in a loop), and the page pins the
    /// title once that edge passes the top.

    /// The first scroll view under `view`.
    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for subview in view.subviews {
            if let found = scrollView(in: subview) { return found }
        }
        return nil
    }

    /// VoiceOver meets the header as one heading that names the song once.

    // MARK: Pinned bar title

    /// Lay out the pinned bar title in the width a bar offers its title slot.
    ///
    /// - Parameters:
    ///   - title: Song title.
    ///   - offered: Width the bar offers.
    ///   - size: Dynamic Type size.
    /// - Returns: The title's laid-out size.

    /// Size measured by the probe after layout.
    private final class SizeProbe { var size: CGSize = .zero }

    /// R4: an overflowing bar title takes every point the bar offers (no fixed cap, so
    /// it scrolls only once that space runs out), on a phone-width bar and a wide iPad
    /// or Mac bar alike; a short one keeps its own width so the bar centres it.

    /// R4: the bar title stays on one line at accessibility sizes.

    // MARK: Board line icon (#542)

    /// Lay out a board line's or bar title's natural width.
    ///
    /// - Parameter view: The view to measure.
    /// - Returns: Its fitting width.

    /// An instrument caption in the pinned bar title is led by the instrument's icon
    /// (14 pt and the 4 pt gap at the default size); a band size's caption is not.

    /// The in-page board line is led by the instrument's icon (20 pt and a 6 pt gap at the
    /// default size); a band size's line is its text alone.

    /// VoiceOver meets the pinned bar title as one heading that reads the song and the
    /// caption once each: the icon beside the caption is decorative and hidden, so its
    /// "Lead" label does not repeat the instrument.

    /// The leaderboard header with an instrument board line still reads as one heading
    /// naming the song once, and the line's icon adds no second "Lead".
}

/// A board's scroll content (the Song Leaderboard's `List` or the Band Song
/// Leaderboard's `ScrollView`): the song header 20 pt below the top, then rows, with
/// ``legacy renderer/View/songHeaderScrollAway(headerBottom:legacy:action:)`` following the
/// header's measured height, like the boards.
/// Song Details' scroll content in miniature: the hero ``SongHeaderText`` reporting its
/// title's bottom edge in ``legacy renderer/View/songHeaderContentSpace()``, which drives
/// ``legacy renderer/View/songHeaderScrollAway(headerBottom:legacy:action:)``.
#endif
