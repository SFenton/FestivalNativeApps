import FestivalDesign

/// Readable accent text on the app's dark surfaces.
///
/// `BrandTokens.accentBlue` is a fill and tint colour; as text on the row and tile cards
/// it rendered 3.8–4.2:1 on iPad (leaderboard ratings at 17 pt semibold, stat values),
/// below WCAG AA 4.5:1 for text that is not bold or 18 pt and up (HIG Accessibility
/// contrast table). This lighter blue of the same hue reads about 7:1 on those cards.
enum AccentText {
    /// Lighter accent blue for values and ratings drawn as text on dark surfaces.
    static let blue = BrandColor(red: blueRGB.red, green: blueRGB.green, blue: blueRGB.blue)

    /// ``blue`` as components, shared with the UIKit port's `UKAccentText`.
    static let blueRGB = (red: 0.38, green: 0.64, blue: 1.0)
}

extension AccentText {
    /// Darker accent blue for the fill of any prominent button with a white label: the brand
    /// `accentBlue` fill measured 3.86:1 behind white 17 pt text ("Start New Mix", iPad
    /// audit 2026-10-05), below WCAG AA 4.5:1 (HIG Accessibility contrast table). This
    /// same-hue blue gives about 5.2:1.
    static let prominentFill = BrandColor(
        red: prominentFillRGB.red, green: prominentFillRGB.green, blue: prominentFillRGB.blue
    )

    /// ``prominentFill`` as components, shared with the UIKit port.
    static let prominentFillRGB = (red: 31.0 / 255, green: 108.0 / 255, blue: 203.0 / 255)
}

/// Fill and label of a prominent native button.
///
/// `.borderedProminent` keeps a white label whatever its tint, so the white increased-contrast
/// tint alone painted a blank white capsule (issue #477: "Choose Profile" unreadable under
/// Increase Contrast). Each fill is paired with its label; HIG Color: "Supply … an
/// increased-contrast option for each" custom colour.
struct FestivalProminentButtonColors: Equatable {
    /// The button's tint (its fill).
    let fill: BrandColor
    /// The label's colour on that fill.
    let label: BrandColor

    /// The colours for the current contrast setting.
    ///
    /// - Parameter increasedContrast: System Increase Contrast or the app's More Contrast.
    init(increasedContrast: Bool) {
        if increasedContrast {
            // The root tint under Increase Contrast, with the page's dark background as label
            // (about 18:1).
            fill = BrandTokens.textPrimary
            label = BrandTokens.appBackground
        } else {
            // White on the readable accent blue (about 5.2:1).
            fill = AccentText.prominentFill
            label = BrandTokens.textPrimary
        }
    }
}
