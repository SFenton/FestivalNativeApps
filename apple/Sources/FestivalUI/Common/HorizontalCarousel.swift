import CoreGraphics

// MARK: - Paging logic

/// Pure paging rules for ``HorizontalCarousel`` (unit-tested in `HorizontalCarouselTests`).
enum CarouselPaging {
    /// Most cards visible side by side, however wide the region.
    static let maximumColumns = 3
    /// Largest item count shown as dots; longer carousels show "n of N".
    static let maximumDots = 10
    /// Load the next page once a card this close to the end appears.
    static let loadMoreThreshold = 2
    /// Gap between cards, in points.
    static let spacing: CGFloat = 12
    /// Leading/trailing content margin, in points.
    static let margin: CGFloat = 16

    /// How many cards fit side by side.
    ///
    /// - Parameters:
    ///   - width: Carousel width in points.
    ///   - minimumCardWidth: Narrowest readable card.
    ///   - spacing: Gap between cards.
    ///   - margin: Leading/trailing content margin.
    /// - Returns: At least one, at most ``maximumColumns``.
    static func columns(width: CGFloat, minimumCardWidth: CGFloat, spacing: CGFloat, margin: CGFloat) -> Int {
        let usable = width - margin * 2
        guard usable > 0, minimumCardWidth > 0 else { return 1 }
        let fit = Int(((usable + spacing) / (minimumCardWidth + spacing)).rounded(.down))
        return min(max(fit, 1), maximumColumns)
    }

    /// How many cards a ``HorizontalCarousel`` of this width shows side by side, with its
    /// own spacing and margins.
    ///
    /// - Parameters:
    ///   - width: Carousel width in points.
    ///   - minimumCardWidth: Narrowest readable card.
    /// - Returns: At least one, at most ``maximumColumns``.
    static func columns(width: CGFloat, minimumCardWidth: CGFloat) -> Int {
        columns(width: width, minimumCardWidth: minimumCardWidth, spacing: spacing, margin: margin)
    }

    /// The page an adjustable (VoiceOver swipe up/down) or button step lands on.
    ///
    /// - Parameters:
    ///   - index: Current page.
    ///   - count: Pages loaded.
    ///   - forward: True for next, false for previous.
    /// - Returns: The new page, clamped to the loaded range (no wrap: VoiceOver users
    ///   should hear the ends).
    static func step(from index: Int, count: Int, forward: Bool) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index + (forward ? 1 : -1), 0), count - 1)
    }

    /// Whether a card appearing should request the next page of an endless source.
    ///
    /// - Parameters:
    ///   - index: Index of the card that appeared.
    ///   - count: Cards loaded.
    ///   - hasMore: Whether the source can produce more.
    /// - Returns: True within ``loadMoreThreshold`` of the end.
    static func shouldLoadMore(appearing index: Int, count: Int, hasMore: Bool) -> Bool {
        hasMore && count > 0 && index >= count - 1 - loadMoreThreshold
    }

    /// Whether the indicator draws dots (short, finite carousels) or a counter.
    ///
    /// - Parameters:
    ///   - count: Cards loaded.
    ///   - hasMore: Whether more may load.
    /// - Returns: True for 2…``maximumDots`` finite cards.
    static func usesDots(count: Int, hasMore: Bool) -> Bool {
        !hasMore && count > 1 && count <= maximumDots
    }

    /// Visible counter text ("3 / 12", "3 / 12+").
    ///
    /// - Parameters:
    ///   - index: Current page.
    ///   - count: Cards loaded.
    ///   - hasMore: Whether more may load.
    /// - Returns: Short counter.
    static func counter(index: Int, count: Int, hasMore: Bool) -> String {
        "\(min(index + 1, max(count, 1))) / \(count)\(hasMore ? "+" : "")"
    }

    /// VoiceOver value for the adjustable page indicator.
    ///
    /// - Parameters:
    ///   - index: Current page.
    ///   - count: Cards loaded.
    ///   - hasMore: Whether more may load.
    /// - Returns: "Page 3 of 12" (", more available" for an endless source).
    static func accessibilityValue(index: Int, count: Int, hasMore: Bool) -> String {
        let page = "Page \(min(index + 1, max(count, 1))) of \(count)"
        return hasMore ? page + ", more available" : page
    }
}
