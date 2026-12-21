import CoreGraphics
import FestivalAppSupport
import FestivalCore
import FestivalDesign

/// A persistent user preference, forced to list in compact layouts.
enum ShopViewMode: String, CaseIterable, Identifiable {
    case grid
    case list

    var id: String { rawValue }

    /// Name the active native Shop layout.
    ///
    /// - Returns: Grid or List.
    var label: String { rawValue.capitalized }
}

/// Native, keyless Shop page inside Songs navigation, not a fourth compact tab.
enum ShopScreen {

    /// Why a saved Duration sort shows title order (`catalogue-sort` R7).
    static let sortPausedMessage = "Duration sort paused until song lengths for this "
        + "Item Shop load. Showing title order; your preference is saved."

    /// What Songs announces when Settings removes an open Shop route.
    static let hiddenNavigationNotice = "Item Shop was hidden. Returned to Songs."

    /// What the Filter button announces after its label.
    ///
    /// - Parameter filter: The applied Shop filter.
    /// - Returns: "No filters", or "Hiding" and the switched-off groups in display order.
    static func filterAccessibilityValue(_ filter: ShopOfferFilter) -> String {
        filter.isActive
            ? "Hiding " + filter.hidden.map(\.label).joined(separator: ", ")
            : "No filters"
    }
}

// MARK: - Row metrics and first-screen artwork

/// Fixed geometry shared by the Song row's Item Shop decoration and the Shop's
/// overlaid bag link.
enum ShopRowMetrics {
    /// Album art edge in points: the shared Song row's art (the PWA's rows use ~44pt).
    static let art: CGFloat = 44
    /// Minimum hit target of the official bag action.
    static let bagSlot: CGFloat = 44
    /// Width the row label reserves for the bag; the 44pt target overhangs it
    /// into the spacing on both sides, leaving more room for the text.
    static let bagReserve: CGFloat = 32
    /// Width reserved for the Detail chevron.
    static let chevronWidth: CGFloat = 12
    /// Horizontal spacing between row elements.
    static let spacing: CGFloat = 8
    /// Trailing inset inside the row card (the Song row's horizontal padding).
    static let rowInset: CGFloat = 12

    /// Trailing padding that centres the 44pt bag target on its reserved slot.
    ///
    /// - Parameter navigable: Whether a chevron follows the bag.
    /// - Returns: Distance from the row's trailing edge to the bag target.
    static func bagTrailingInset(navigable: Bool) -> CGFloat {
        let slotEnd = rowInset + (navigable ? chevronWidth + spacing : 0)
        return slotEnd - (bagSlot - bagReserve) / 2
    }
}

/// Which Shop covers to decode before the first reveal, so the first screen of
/// rows paints with art instead of spinners (gap #17).
enum ShopArtworkPrimePolicy {
    /// Rows that fit on one phone screen, plus one partially visible.
    static let count = 12
    /// Never hold the reveal longer than this for slow art.
    static let timeout: Duration = .milliseconds(900)

    /// Covers to warm for a list of `columns` rows across: one screen of rows per column.
    ///
    /// - Parameter columns: List columns (wide-columns R1); at least 1.
    /// - Returns: ``count`` per column.
    static func limit(columns: Int) -> Int {
        count * max(1, columns)
    }

    /// First-screen artwork paths, in display order, without blanks or repeats.
    ///
    /// - Parameters:
    ///   - offers: Offers in the order the list renders them.
    ///   - limit: Maximum number of covers to warm.
    /// - Returns: Up to `limit` distinct non-empty `albumArt` paths.
    static func paths(for offers: [ShopSong], limit: Int = count) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for offer in offers where result.count < limit {
            guard let raw = offer.albumArt, !raw.isEmpty, seen.insert(raw).inserted else {
                continue
            }
            result.append(raw)
        }
        return result
    }
}

// MARK: - Grid columns

/// Column count for the Item Shop grid.
///
/// A landscape inner display keeps an even grid count through flat and book poses.
/// A flat portrait inner display uses every card that fits the measured width.
enum ShopGridPolicy {
    /// Narrowest card in the adaptive grid.
    static let minimumCardWidth: CGFloat = 210
    /// Narrowest adaptive card on a flat inner display, including portrait.
    static let minimumInnerCardWidth: CGFloat = 190
    /// Narrowest card on each side of a book-pose fold (``HingeGrid``): the trailing
    /// side, narrowed by the vertical bar, keeps two cards (pattern `hinge-columns`).
    static let minimumFoldCardWidth: CGFloat = 160
    /// Spacing between cards and rows.
    static let spacing: CGFloat = 12

    /// The adaptive card minimum for this layout.
    static func minimumCardWidth(for layout: DeviceLayout) -> CGFloat {
        layout.pose == .unfolded ? minimumInnerCardWidth : minimumCardWidth
    }

    /// The even column count on the inner display, unless fully open in portrait.
    ///
    /// - Parameters:
    ///   - width: The grid's measured width (0 before the first layout pass).
    ///   - layout: Current `\.deviceLayout`.
    /// - Returns: 2, 4, … on the Duo inner display (flat or partially folded), or nil
    ///   for the adaptive grid (other windows, unmeasured, or room for one column only).
    static func evenColumnCount(width: CGFloat, layout: DeviceLayout) -> Int? {
        guard layout.pose == .unfolded || layout.pose == .partiallyFolded, width > 0 else { return nil }
        if layout.pose == .unfolded, layout.orientation == .portrait { return nil }
        let fit = MacKeyboardPolicy.adaptiveColumns(width: width, minimum: minimumInnerCardWidth, spacing: spacing)
        guard fit >= 2 else { return nil }
        return fit - fit % 2
    }

    /// The number of columns the grid draws (for arrow-key navigation too).
    ///
    /// - Parameters:
    ///   - width: The grid's measured width.
    ///   - layout: Current `\.deviceLayout`.
    /// - Returns: The even count on the Duo inner display, else the adaptive count.
    static func columnCount(width: CGFloat, layout: DeviceLayout) -> Int {
        evenColumnCount(width: width, layout: layout)
            ?? MacKeyboardPolicy.adaptiveColumns(width: width, minimum: minimumCardWidth(for: layout), spacing: spacing)
    }
}

// MARK: - Empty copy

/// Item Shop empty-state copy (issue #377).
///
/// The genuine empty Shop is the web `ShopPage` `EmptyState` (`shop.empty` /
/// `shop.emptyHint`). The web Shop has no filters, so the filtered state follows the web's
/// filtered-empty copy instead, scoped to the Item Shop and worded like Android's
/// filtered Shop state (empty-error-states R8).
enum ShopEmptyCopy {
    /// Web `shop.empty`.
    static let emptyTitle = "No songs in the Item Shop"
    /// Web `shop.emptyHint`.
    static let emptySubtitle = "Check back later \u{2014} the shop updates regularly."
    /// Web `songs.noResults` scoped to the Item Shop, without a sentence period as a title.
    static let filteredTitle = "No Item Shop songs match your filters"
    /// Web filtered-empty next step.
    static let filteredSubtitle = "Try changing your filters to see more songs."
}
