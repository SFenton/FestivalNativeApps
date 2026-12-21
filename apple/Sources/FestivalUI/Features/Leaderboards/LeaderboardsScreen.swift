import CoreGraphics
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - LeaderboardsScreen

/// `/leaderboards` — top-ten cards per Settings-visible instrument, plus every
/// band size, with a shared rank-by metric picker
/// (`FortniteFestivalWeb/src/pages/leaderboards/LeaderboardsOverviewPage.tsx`).
enum LeaderboardsScreen {

    /// Quick link for an instrument card.
    ///
    /// - Parameter instrument: Card's instrument.
    /// - Returns: Section with the web id and label.
    static func quickLink(for instrument: Instrument) -> QuickLinkSection {
        QuickLinkSection(id: "instrument:\(instrument.rawValue)", title: instrument.label, icon: .instrument(instrument))
    }

    /// Quick link for a band card.
    ///
    /// - Parameter bandType: Card's band size.
    /// - Returns: Section with the web id and label.
    static func quickLink(for bandType: BandType) -> QuickLinkSection {
        QuickLinkSection(id: "band:\(bandType.rawValue)", title: bandType.label, icon: .system("person.3.fill"))
    }

    /// Horizontal gap between the two card columns.
    static let cardSpacing: CGFloat = 20
    /// Page padding around the cards, per side.
    static let pagePadding: CGFloat = 16
    /// Narrowest card the two-column grid may draw, at the default text size: the
    /// Android overview's 340 dp card minimum (`LeaderboardsPolicy.MIN_CARD_DP`;
    /// Windows uses 360 epx). Narrower cards cut every name to a few characters, as the
    /// ~276 pt cards in a landscape iPad split's leading pane did (issue #352).
    static let minimumCardWidth: CGFloat = 340

    /// Whether the overview lays its cards out in two columns.
    ///
    /// A regular-width window or split column (``DeviceLayout/column(width:)``) gets
    /// two columns only while each card stays at least `minimumCardWidth` wide;
    /// otherwise one column, as on iPhone.
    ///
    /// - Parameters:
    ///   - widthClass: The page's width class.
    ///   - contentWidth: The overview's measured width, or nil before layout (the
    ///     width class alone decides).
    ///   - minimumCardWidth: The narrowest card, scaled with Dynamic Type.
    /// - Returns: True for two columns.
    static func usesTwoColumns(
        widthClass: WidthClass, contentWidth: CGFloat?, minimumCardWidth: CGFloat = minimumCardWidth
    ) -> Bool {
        guard widthClass == .regular else { return false }
        guard let contentWidth, contentWidth > 0 else { return true }
        return (contentWidth - 2 * pagePadding - cardSpacing) / 2 >= minimumCardWidth
    }

    /// Whether a card state holds data.
    ///
    /// - Parameter state: Card load state.
    /// - Returns: True for `.loaded`.
    private static func isLoaded<Payload>(_ state: RankLoadState<Payload>) -> Bool {
        if case .loaded = state { return true }
        return false
    }
}

// MARK: - Rank-by storage projection

private extension String {
    /// This raw value as a `RankingMetric` (Total Score when unrecognised); writing stores
    /// the metric's raw value. Used as a key path so the binding stays comparable.
    var rankingMetricSelection: RankingMetric {
        get { RankingMetric(rawValue: self) ?? .totalscore }
        set { self = newValue.rawValue }
    }
}
