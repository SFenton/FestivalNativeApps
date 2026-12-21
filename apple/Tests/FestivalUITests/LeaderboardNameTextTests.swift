#if os(macOS)
import AppKit
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Presentation (issue #292)

/// Ordinary text sizes keep the name on one line (scrolling when it overflows);
/// accessibility sizes wrap it instead.
@Test(arguments: [
    (FestivalDynamicTypeSize.xSmall, LeaderboardNameText.Presentation.marquee),
    (.large, .marquee),
    (.xxxLarge, .marquee),
    (.accessibility1, .wrapping),
    (.accessibility5, .wrapping),
])
func leaderboardNamePresentation(size: FestivalDynamicTypeSize, expected: LeaderboardNameText.Presentation) {
    #expect(LeaderboardNameText.presentation(for: size) == expected)
}
#endif
