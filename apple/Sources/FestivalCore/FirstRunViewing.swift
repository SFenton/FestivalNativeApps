import Foundation

// MARK: - Viewed slides

/// Which carousel slides a person actually saw, so dismissing a guide early persists only
/// those slides (operator batch 6, item 6.7). All offered slides are still suppressed for the
/// current process session, while unviewed slides return on the next launch.
public struct FirstRunViewing: Equatable, Sendable {
    /// Slide IDs shown on screen at least once during this presentation.
    public private(set) var viewedIDs: Set<String>

    /// Start a presentation; its first page is on screen as soon as it opens.
    ///
    /// - Parameter slides: Slides in presentation order.
    public init(slides: [FirstRunSlide]) {
        viewedIDs = slides.first.map { [$0.id] } ?? []
    }

    /// Record that the page at `index` is on screen.
    ///
    /// - Parameters:
    ///   - index: Page index; ignored when out of range.
    ///   - slides: Slides in presentation order.
    public mutating func view(_ index: Int, of slides: [FirstRunSlide]) {
        guard slides.indices.contains(index) else { return }
        viewedIDs.insert(slides[index].id)
    }

    /// Slides to mark seen when the presentation closes, in presentation order.
    ///
    /// - Parameter slides: Slides in presentation order.
    /// - Returns: Only the slides that were on screen.
    public func seenSlides(_ slides: [FirstRunSlide]) -> [FirstRunSlide] {
        slides.filter { viewedIDs.contains($0.id) }
    }
}

// MARK: - Controls

/// Which buttons a carousel page shows: a primary Next/Done and Back only when
/// there is a page to go back to. Close is the sole early dismissal action.
public struct FirstRunControls: Equatable, Sendable {
    /// Primary action title: "Next", or "Done" on the last (or only) page.
    public let primaryTitle: String
    /// Whether the primary action closes the carousel.
    public let primaryFinishes: Bool
    /// Whether a Back button is shown.
    public let showsBack: Bool
    /// Whether the carousel can move to an earlier page.
    public let canGoBack: Bool
    /// Whether the carousel can move to a later page.
    public let canGoForward: Bool
    /// Whether this is the last (or only) page.
    public let isLast: Bool

    /// Creates carousel controls, preserving the original macOS initializer.
    public init(
        primaryTitle: String, primaryFinishes: Bool, showsBack: Bool,
        canGoBack: Bool? = nil, canGoForward: Bool? = nil, isLast: Bool? = nil
    ) {
        self.primaryTitle = primaryTitle
        self.primaryFinishes = primaryFinishes
        self.showsBack = showsBack
        self.canGoBack = canGoBack ?? showsBack
        self.canGoForward = canGoForward ?? !primaryFinishes
        self.isLast = isLast ?? primaryFinishes
    }

    /// Controls for one page.
    ///
    /// - Parameters:
    ///   - index: Current page index.
    ///   - count: Number of pages.
    /// - Returns: The page's controls.
    public static func forPage(_ index: Int, of count: Int) -> FirstRunControls {
        let last = index >= count - 1
        let hasBack = index > 0 && count > 1
        return FirstRunControls(
            primaryTitle: last ? "Done" : "Next",
            primaryFinishes: last,
            showsBack: hasBack,
            canGoBack: hasBack,
            canGoForward: index < count - 1,
            isLast: last
        )
    }
}
