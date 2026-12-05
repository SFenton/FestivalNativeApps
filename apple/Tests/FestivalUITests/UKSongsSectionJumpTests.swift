import CoreGraphics
import Testing
@testable import FestivalUI

@Suite("UIKit Songs section jumps")
struct UKSongsSectionJumpTests {
    @Test("The drawn navigation edge owns the pin line through title collapse")
    func drawnNavigationEdgeOwnsPinLine() {
        #expect(SongsScrollChrome.pinInset(
            adjustedContentInset: 0, drawnNavigationBottom: 58
        ) == 58)
        #expect(SongsScrollChrome.pinInset(
            adjustedContentInset: 58, drawnNavigationBottom: 28
        ) == 28)
        #expect(SongsScrollChrome.pinInset(
            adjustedContentInset: 82, drawnNavigationBottom: nil
        ) == 82)
    }

    @Test("Landing derives the natural header from its row, not its pinned frame")
    func landingUsesUnpinnedHeaderFrame() throws {
        let first = CGRect(x: 16, y: 180, width: 350, height: 72)
        let pinned = CGRect(x: 0, y: 24, width: 382, height: 69)
        let unpinned = try #require(SongsScrollChrome.unpinnedHeaderFrame(
            headerFrame: pinned, firstRowFrame: first, rowTopInset: 2, headerHeight: 69
        ))
        #expect(unpinned == CGRect(x: 0, y: 109, width: 382, height: 69))

        let changedPin = CGRect(x: 0, y: 82, width: 382, height: 69)
        let stillNatural = try #require(SongsScrollChrome.unpinnedHeaderFrame(
            headerFrame: changedPin, firstRowFrame: first, rowTopInset: 2, headerHeight: 69
        ))
        #expect(stillNatural == unpinned)
    }

    @Test("Landing clamps near both content ends")
    func landingClampsAtReachableEnds() throws {
        let interior = try #require(SongsScrollChrome.landingContentOffset(
            headerMinY: 240, pinInset: 58, minimumOffset: -58, maximumOffset: 1_000
        ))
        #expect(interior == 182)
        let beginning = try #require(SongsScrollChrome.landingContentOffset(
            headerMinY: 30, pinInset: 58, minimumOffset: -58, maximumOffset: 1_000
        ))
        #expect(beginning == -28)
        let ending = try #require(SongsScrollChrome.landingContentOffset(
            headerMinY: 2_000, pinInset: 58, minimumOffset: -58, maximumOffset: 720
        ))
        #expect(ending == 720)
    }
}
