#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Wide-row profile panel

/// The right half of a wide Songs row (``SongProfilePanel``): one flat card per scored chart
/// of the selected player, or the selected band's one card, in equal-width columns.
///
/// Hidden from accessibility: the row lists each card as its own stop after the song
/// (`songs-profile-panel` R8), from ``cardFrames``.
final class UKSongProfilePanelView: UIView {
    private struct Card {
        let container: UIView
        let icon: UIView
        let iconSide: CGFloat
        let flow: UKSongMetadataFlowView?
        let label: UILabel?
    }

    private var tiles: [SongProfilePanelTile]
    private var arrangement: SongProfilePanelPolicy.Arrangement
    private var cards: [Card] = []
    /// Card stops use the same plan as the paint, even before the panel's own layout pass.
    var cardFrames: [CGRect] {
        bounds.width > 0 ? layoutPlan(width: bounds.width).frames : []
    }
    private var plan: (width: CGFloat, frames: [CGRect], height: CGFloat)?
    private static let cardInsetH: CGFloat = 8
    private static let cardInsetV: CGFloat = 6
    private static let iconSlot = SongProfilePanelPolicy.tileIconSlot

    /// Creates the panel.
    init(
        songId: String, tiles: [SongProfilePanelTile], arrangement: SongProfilePanelPolicy.Arrangement,
        keyboard: Bool, highContrast: Bool, traits: UITraitCollection
    ) {
        self.tiles = tiles
        self.arrangement = arrangement
        super.init(frame: .zero)
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        for tile in tiles {
            let card = UIView()
            card.backgroundColor = BrandUIColors.surfaceMuted.withAlphaComponent(0.35)
            card.layer.cornerRadius = 8
            card.layer.cornerCurve = .continuous
            if highContrast {
                card.layer.borderWidth = 1
                card.layer.borderColor = BrandUIColors.textPrimary.cgColor
            }
            let icon: UIView
            let iconSide: CGFloat
            switch tile.subject {
            case let .chart(chart):
                let view = UIImageView(image: UKInstrumentIconView.image(for: chart, keyboard: keyboard && (chart == .lead || chart == .proLead)))
                view.contentMode = .scaleAspectFit
                icon = view
                iconSide = SongProfilePanelPolicy.tileInstrumentIconSize
            case let .band(type, _):
                let view = UIImageView(image: UIImage(systemName: type.symbolName, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)))
                view.tintColor = BrandUIColors.textPrimary
                view.contentMode = .center
                icon = view
                iconSide = Self.iconSlot
            }
            icon.isAccessibilityElement = false
            card.addSubview(icon)
            let fields = arrangement.dropsStars ? tile.fields.filter { $0.id != .stars } : tile.fields
            var flow: UKSongMetadataFlowView?
            var label: UILabel?
            if !fields.isEmpty {
                let view = UKSongMetadataFlowView(fields: fields, traits: traits, leading: true)
                card.addSubview(view)
                flow = view
            } else {
                let text = UILabel()
                text.font = UKFont.font(.subheadline, weight: .semibold)
                text.adjustsFontForContentSizeCategory = true
                text.textColor = BrandUIColors.textPrimary
                text.text = tile.label
                text.numberOfLines = 0
                card.addSubview(text)
                label = text
            }
            addSubview(card)
            cards.append(Card(container: card, icon: icon, iconSide: iconSide, flow: flow, label: label))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Reuses every card and pill when the next row keeps the panel's arrangement.
    ///
    /// - Parameters:
    ///   - tiles: The next row's card values.
    ///   - arrangement: Column plan for the next row.
    ///   - keyboard: This song's Lead/Pro Lead icon variant.
    ///   - highContrast: Whether card borders are visible.
    ///   - traits: The row's current Dynamic Type and scale.
    /// - Returns: Whether the existing panel can represent all cards in place.
    @discardableResult
    func configure(
        tiles: [SongProfilePanelTile], arrangement: SongProfilePanelPolicy.Arrangement,
        keyboard: Bool, highContrast: Bool, traits: UITraitCollection
    ) -> Bool {
        guard arrangement == self.arrangement, cards.count == tiles.count,
              zip(self.tiles, tiles).allSatisfy({ $0.subject == $1.subject }) else { return false }
        let updatedFields = tiles.map {
            arrangement.dropsStars ? $0.fields.filter { $0.id != .stars } : $0.fields
        }
        guard zip(cards, updatedFields).allSatisfy({ card, fields in
            if fields.isEmpty { return card.flow == nil && card.label != nil }
            return card.flow?.canRepresent(fields: fields, traits: traits) == true
        }) else { return false }
        self.tiles = tiles
        self.arrangement = arrangement
        for (cardIndex, tile) in tiles.enumerated() {
            let card = cards[cardIndex]
            card.container.layer.borderWidth = highContrast ? 1 : 0
            card.container.layer.borderColor = highContrast ? BrandUIColors.textPrimary.cgColor : nil
            let fields = updatedFields[cardIndex]
            if fields.isEmpty {
                card.label?.text = tile.label
            } else {
                card.flow?.configure(fields: fields, traits: traits)
            }
            if let image = card.icon as? UIImageView {
                switch tile.subject {
                case let .chart(chart):
                    image.image = UKInstrumentIconView.image(
                        for: chart, keyboard: keyboard && (chart == .lead || chart == .proLead)
                    )
                case let .band(type, _):
                    image.image = UIImage(
                        systemName: type.symbolName,
                        withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
                    )
                }
            }
        }
        plan = nil
        setNeedsLayout()
        return true
    }

    /// The panel's height at `width`.
    func height(forWidth width: CGFloat) -> CGFloat { layoutPlan(width: width).height }

    private func cardHeight(_ index: Int, width: CGFloat) -> CGFloat {
        let inner = max(0, width - 2 * Self.cardInsetH - Self.iconSlot - 8)
        let content: CGFloat
        if let flow = cards[index].flow {
            content = flow.height(forWidth: inner)
        } else if let label = cards[index].label {
            content = ceil(label.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude)).height)
        } else {
            content = 0
        }
        return max(Self.iconSlot, content) + 2 * Self.cardInsetV
    }

    private func layoutPlan(width: CGFloat) -> (width: CGFloat, frames: [CGRect], height: CGFloat) {
        if let plan, plan.width == width { return plan }
        let columns = max(1, arrangement.columns)
        let spacing = SongProfilePanelPolicy.tileSpacing
        let cardWidth = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        var frames = [CGRect](repeating: .zero, count: cards.count)
        var y: CGFloat = 0
        var index = 0
        while index < cards.count {
            let line = index..<min(index + columns, cards.count)
            let lineHeight = line.map { cardHeight($0, width: cardWidth) }.max() ?? 0
            for (column, i) in line.enumerated() {
                frames[i] = CGRect(x: CGFloat(column) * (cardWidth + spacing), y: y, width: cardWidth, height: lineHeight)
            }
            y += lineHeight + spacing
            index += columns
        }
        let result = (width, frames, max(0, y - spacing))
        plan = result
        return result
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let plan = layoutPlan(width: bounds.width)
        for (card, frame) in zip(cards, plan.frames) {
            card.container.frame = frame
            let inset = (Self.iconSlot - card.iconSide) / 2
            card.icon.frame = CGRect(x: Self.cardInsetH + inset, y: Self.cardInsetV + inset,
                                     width: card.iconSide, height: card.iconSide)
            let x = Self.cardInsetH + Self.iconSlot + 8
            let inner = CGRect(x: x, y: Self.cardInsetV, width: max(0, frame.width - x - Self.cardInsetH), height: frame.height - 2 * Self.cardInsetV)
            card.flow?.frame = inner
            card.label?.frame = inner
        }
    }
}

#endif
