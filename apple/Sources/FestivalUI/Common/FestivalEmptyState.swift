import CoreGraphics
import Foundation

// MARK: - Empty state

/// Where an empty state sits in its container (web `EmptyState` `fullPage`); non-generic
/// so the UIKit port's `UKEmptyStateView` shares it.
enum FestivalEmptyStatePlacement: Sendable {
    /// Fill the proposed region and centre in it, scrolling at large text sizes.
    /// For a page, a list region or a pane with a bounded height.
    case fill
    /// Content height with the web's 48-point vertical padding, centred
    /// horizontally. For a region inside an existing scroll view.
    case inline
}

/// How VoiceOver reads an empty state's title and subtitle.
enum FestivalEmptyStateReading: Sendable {
    /// The title as a heading, then the subtitle (the default).
    case separate
    /// One static element, "title. subtitle" (Global Search, issue #299).
    case combined
}

/// Shared layout metrics for an empty state.
enum FestivalEmptyState {
    typealias Placement = FestivalEmptyStatePlacement
    typealias Reading = FestivalEmptyStateReading

    static let fillPadding: CGFloat = 24
    static let inlineVerticalPadding: CGFloat = 48
    static let spacing: CGFloat = 12
}

// MARK: - Copy

/// Text rules shared by every ``FestivalEmptyState``.
enum FestivalEmptyStateCopy {
    /// One VoiceOver label for a combined state: the title, then the subtitle.
    ///
    /// - Parameters:
    ///   - title: The state's headline.
    ///   - subtitle: The optional next-step sentence.
    /// - Returns: "title. subtitle", or the title alone when there is no subtitle.
    static func accessibilityLabel(title: String, subtitle: String?) -> String {
        guard let subtitle, !subtitle.isEmpty else { return title }
        return "\(title). \(subtitle)"
    }
}

// MARK: - Fold-avoiding placement

/// Where a centred message sits so nothing lands on an iPhone Duo fold
/// (`.agents/design/apple/duo.md`: custom overlays "stay out of `foldFrame`"; HIG
/// Designing for iPhone Duo: "use reserved-region APIs to keep important elements
/// clear of the center").
enum FoldAvoidingPlacement {
    /// Smallest side of the fold worth centring in; a narrower side keeps the whole
    /// container (moving only what's necessary).
    static let minimumRegion: CGFloat = 160

    /// The rectangle, in the container's own coordinates, to centre content in.
    ///
    /// - Parameters:
    ///   - container: The container's frame in window coordinates.
    ///   - fold: The book-pose hinge (``DeviceLayout/splitHinge``) in window coordinates, or nil.
    /// - Returns: The whole container when there is no fold crossing it; otherwise the
    ///   larger side of the fold (leading or top on a tie), unless that side is
    ///   smaller than ``minimumRegion``.
    static func region(container: CGRect, fold: CGRect?) -> CGRect {
        let whole = CGRect(origin: .zero, size: container.size)
        guard let fold else { return whole }
        if fold.height > fold.width {
            // Vertical fold (book pose): pick the wider side.
            let leading = fold.minX - container.minX
            let trailing = container.maxX - fold.maxX
            guard leading > 0, trailing > 0,
                  fold.maxY > container.minY, fold.minY < container.maxY else { return whole }
            let width = max(leading, trailing)
            guard width >= minimumRegion else { return whole }
            let x = leading >= trailing ? 0 : container.width - trailing
            return CGRect(x: x, y: 0, width: width, height: container.height)
        } else {
            // Horizontal fold (laptop pose): pick the taller side.
            let above = fold.minY - container.minY
            let below = container.maxY - fold.maxY
            guard above > 0, below > 0,
                  fold.maxX > container.minX, fold.minX < container.maxX else { return whole }
            let height = max(above, below)
            guard height >= minimumRegion else { return whole }
            let y = above >= below ? 0 : container.height - below
            return CGRect(x: 0, y: y, width: container.width, height: height)
        }
    }
}
