import Foundation
import FestivalCore
import FestivalDesign

extension SongInstrumentStatus {
    /// One distinct color per status: with the corner mark removed, color is the
    /// *only* visual cue, so `inconsistentFullCombo` can no longer share red with
    /// `noScore` — it now gets its own amber (`BrandTokens.statusAmber`), a native
    /// safety deviation on top of the existing web-vs-native color deviation.
    var fillColor: BrandColor {
        switch self {
        case .fullCombo: BrandTokens.gold
        case .scored: BrandTokens.statusGreen
        case .noScore: BrandTokens.statusRed
        case .inconsistentFullCombo: BrandTokens.statusAmber
        case .unavailable: BrandTokens.surfaceMuted
        }
    }

    var strokeColor: BrandColor {
        switch self {
        case .fullCombo: BrandTokens.goldStroke
        case .scored: BrandTokens.statusGreenStroke
        case .noScore: BrandTokens.statusRedStroke
        case .inconsistentFullCombo: BrandTokens.statusAmberStroke
        case .unavailable: BrandTokens.textDisabled
        }
    }
}
