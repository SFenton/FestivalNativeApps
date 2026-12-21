import Testing
@testable import FestivalUI
import FestivalDesign
#if os(macOS)
import AppKit
import CoreGraphics
#endif

// MARK: - Grouped-row rules

/// Repeated entries share one ``FestivalGlassSection`` card (issue #381): grouped rows draw
/// no card of their own and the selected player's row becomes a flat band.
@Suite struct GroupedRowsTests {
    @Test("Inside a group a row drops its card; the selected row is a flat band")
    func groupedTreatment() {
        for card in [true, false] {
            #expect(RankingRowSurface.treatment(isSelected: false, card: card, grouped: true) == .bare)
            #expect(RankingRowSurface.treatment(isSelected: true, card: card, grouped: true) == .selectedBand)
        }
    }

    @Test("Outside a group the per-row card and the rounded selected card stay")
    func ungroupedTreatment() {
        #expect(RankingRowSurface.treatment(isSelected: false, card: true, grouped: false) == .card)
        #expect(RankingRowSurface.treatment(isSelected: false, card: false, grouped: false) == .bare)
        #expect(RankingRowSurface.treatment(isSelected: true, card: true, grouped: false) == .selectedCard)
        #expect(RankingRowSurface.treatment(isSelected: true, card: false, grouped: false) == .selectedCard)
    }

    @Test("Padded rows keep the Settings inset; flush rows inset to their own padding")
    func separatorInsets() {
        #expect(FestivalGroupRows.padded.separatorInset == 16)
        #expect(FestivalGroupRows.flush().separatorInset == 12)
        #expect(FestivalGroupRows.flush(separatorInset: RankingRowLayout.horizontalPadding).separatorInset == 14)
    }
}

// MARK: - In-card View All (issue #382)

/// The "View All" call to action ends its group card inside it (view-all-cta R1, #382).
@Suite struct CardActionTests {
    @Test("The in-card action's corners are concentric with the card's")
    func actionInsetIsConcentric() {
        #expect(FestivalGroupCardMetrics.actionInset == 10)
        #expect(
            FestivalGroupCardMetrics.cornerRadius
                - FestivalGroupCardMetrics.actionInset
                == PurpleActionSurface.cornerRadius
        )
    }

    @Test("The accessible name is the visible label first, then the card")
    func spokenNameIsLabelFirst() {
        #expect(PurpleActionName.spoken("View Full Leaderboard", card: "Lead") == "View Full Leaderboard, Lead")
        #expect(PurpleActionName.spoken("View All Bands (18)", card: "Duos") == "View All Bands (18), Duos")
        #expect(PurpleActionName.spoken("View All Rivals", card: nil) == "View All Rivals")
        #expect(PurpleActionName.spoken("View All Rivals", card: "") == "View All Rivals")
    }
}
