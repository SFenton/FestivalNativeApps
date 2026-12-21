import AppKit
import CoreGraphics
import Testing
@testable import FestivalUI

// MARK: - Semantics

@Test("Six stars draw five gold stars; lower counts draw that many white stars, at least one")
func starRatingDisplayMatchesWebMiniStars() {
    #expect(StarRating.display(stars: 6, gold: false) == (5, true))
    #expect(StarRating.display(stars: 7, gold: false) == (5, true))
    #expect(StarRating.display(stars: 5, gold: false) == (5, false))
    #expect(StarRating.display(stars: 3, gold: false) == (3, false))
    #expect(StarRating.display(stars: 0, gold: false) == (1, false))
    #expect(StarRating.display(stars: 2, gold: true) == (5, true))
}

@Test("Accessibility labels follow the web's starCount / goldStarCount strings")
func starRatingAccessibilityLabels() {
    #expect(StarRating.accessibilityLabel(count: 1, gold: false) == "1 star")
    #expect(StarRating.accessibilityLabel(count: 4, gold: false) == "4 stars")
    #expect(StarRating.accessibilityLabel(count: 5, gold: true) == "5 gold stars")
    #expect(StarRating.assetName(gold: true) == "star_gold")
    #expect(StarRating.assetName(gold: false) == "star_white")
}

// MARK: - Rendering

/// Render a star row and count gold-ish and white-ish painted pixels.
///
/// - Parameter view: Star row to render on a black backdrop.
/// - Returns: Gold and white pixel counts and the rendered width.
/// - Throws: An empty image rendering result.


@Test("Suggestion rows show stars only in star-progress categories, like the web CategoryCard")
func suggestionStarsOnlyInStarProgressCategories() {
    #expect(SuggestionSongRowView.showsStars(categoryKey: "star_gains_lead"))
    #expect(SuggestionSongRowView.showsStars(categoryKey: "band_star_progress_Band_Duets"))
    #expect(!SuggestionSongRowView.showsStars(categoryKey: "pct_push_proBass_20s"))
    #expect(!SuggestionSongRowView.showsStars(categoryKey: "song_rival_spotlight_x"))
    #expect(!SuggestionSongRowView.showsStars(categoryKey: "near_fc_lead"))
}
