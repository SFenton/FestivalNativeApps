#if os(macOS)
import AppKit

// MARK: - Inline score rating

/// Bundled artwork for a score whose enclosing row owns the spoken rating and action.
@MainActor
final class AKStarRating: NSStackView {
    let stars: Int
    let spokenLabel: String

    /// - Parameter stars: An earned service rating. Zero and missing values have no view.
    /// - Parameter identifier: The stable decoration ID, not a second VoiceOver stop.
    init?(stars: Int?, identifier: String) {
        guard let stars, let label = StarRating.scoreLabel(stars) else { return nil }
        self.stars = stars
        spokenLabel = label
        super.init(frame: .zero)
        orientation = .horizontal
        spacing = StarRating.Style.inline.spacing
        alignment = .centerY
        toolTip = label
        setAccessibilityIdentifier(identifier)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
        setAccessibilityChildrenInNavigationOrder([])
        let rating = StarRating.display(stars: stars, gold: false)
        let image = StarRating.image(gold: rating.gold)
        for _ in 0..<rating.count {
            let star = NSImageView()
            star.image = image
            star.imageScaling = .scaleProportionallyUpOrDown
            star.setAccessibilityElement(false)
            star.cell?.setAccessibilityElement(false)
            star.translatesAutoresizingMaskIntoConstraints = false
            star.widthAnchor.constraint(equalToConstant: StarRating.Style.inline.defaultSize).isActive = true
            star.heightAnchor.constraint(equalTo: star.widthAnchor).isActive = true
            addArrangedSubview(star)
        }
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// - Parameter stars: Raw earned star count.
    /// - Returns: The measured slot width including only the gaps between images.
    static func width(for stars: Int) -> CGFloat {
        guard stars > 0 else { return 0 }
        let count = CGFloat(StarRating.display(stars: stars, gold: false).count)
        return count * StarRating.Style.inline.defaultSize + (count - 1) * StarRating.Style.inline.spacing
    }
}
#endif
