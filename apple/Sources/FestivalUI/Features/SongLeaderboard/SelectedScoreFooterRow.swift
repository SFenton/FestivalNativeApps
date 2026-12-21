import CoreGraphics
import FestivalCore
import FestivalDesign

// MARK: - Row card

/// One song-board row: the ``SongLeaderboardEntryRow`` columns, the in-card disclosure
/// chevron, the 48-unit minimum and the row surface (the selected player's purple). The
/// one row for the Solo board, where it is a segment of the page's group card
/// (``FestivalGroupSegment``, owner #543), both boards' pinned footers, which stay
/// floating cards of their own, and the section's width probe (``SongLeaderboardNameFit``).
///
/// The chevron is centred on the whole card, so it stays centred when a crowded
/// trailing-pane board stacks its rows into multi-row cards (#364; HIG Lists and
/// tables: "for drill-down, use a disclosure indicator").
enum SongLeaderboardRowCard {

    /// The row's horizontal padding, also the group card's hairline inset.
    static let horizontalPadding: CGFloat = 14
}

// MARK: - Pinned footer backing

/// The opaque backing of a board's pinned selected row (song boards and Full
/// Rankings, issue #318). The footer floats over artwork with no band behind it
/// (issue #93): with Reduce Transparency or Increase Contrast its translucent purple
/// gets an opaque backing, as the pager's plates already have. The system settings and
/// the app's own toggles both count, as for every other surface (surface-materials
/// R4 through ``FestivalGlassSurface/resolve(reduceTransparency:systemContrast:lessTransparency:moreContrast:glassAvailable:)``;
/// issue #461: the app's toggles had left the row translucent over artwork beside an
/// opaque pager).
enum PinnedFooterBacking {

    /// Whether the pinned row needs its opaque backing.
    ///
    /// - Parameters:
    ///   - reduceTransparency: System Reduce Transparency.
    ///   - systemContrast: Whether system Increase Contrast is on.
    ///   - lessTransparency: The app's Reduce Transparency toggle.
    ///   - moreContrast: The app's Increase Contrast toggle.
    /// - Returns: True whenever the shared surfaces turn opaque.
    static func isOpaque(
        reduceTransparency: Bool, systemContrast: Bool,
        lessTransparency: Bool, moreContrast: Bool
    ) -> Bool {
        FestivalGlassSurface.resolve(
            reduceTransparency: reduceTransparency, increasedContrast: systemContrast,
            lessTransparency: lessTransparency, moreContrast: moreContrast, glassAvailable: true
        ) == .opaque
    }
}
