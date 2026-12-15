#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Menus

/// The bar items the rankings and song boards offer (Instrument, Rank By, Band Size, Sort):
/// UIKit menus with the SwiftUI pickers' choices, identifiers and spoken values.
@MainActor
enum UKBoardMenus {
    /// Artwork size for the picker itself; it fits inside the system's 44 pt item.
    static let instrumentPickerIconSide: CGFloat = 24
    /// Artwork size for a native menu row, with the visible disc matching row symbols.
    static let instrumentDropdownIconSide: CGFloat = 20

    /// An instrument's artwork redrawn at menu size in original colours.
    ///
    /// - Parameter instrument: The instrument.
    /// - Returns: The image, or nil when the asset is missing.
    static func menuIcon(_ instrument: Instrument, side: CGFloat = instrumentPickerIconSide) -> UIImage? {
        guard let image = UKInstrumentIconView.image(for: instrument) else { return nil }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        return renderer.image { _ in image.draw(in: CGRect(x: 0, y: 0, width: side, height: side)) }.withRenderingMode(.alwaysOriginal)
    }

    /// The Instrument tool: a titled menu whose label carries the artwork.
    ///
    /// - Parameters:
    ///   - selected: The current chart.
    ///   - choices: The selectable charts.
    ///   - identifier: `fst.full-rankings.instrument-menu`.
    ///   - onSelect: Receives the picked chart.
    static func instrumentItem(
        selected: Instrument, choices: [Instrument], identifier: String, onSelect: @escaping (Instrument) -> Void
    ) -> UIBarButtonItem {
        let actions = choices.map { chart in
            let action = UIAction(
                title: chart.label, image: menuIcon(chart, side: instrumentDropdownIconSide),
                state: chart == selected ? .on : .off
            ) { _ in
                onSelect(chart)
            }
            action.accessibilityIdentifier = "fst.full-rankings.instrument.\(chart.rawValue)"
            return action
        }
        let item = UIBarButtonItem(
            title: selected.label, image: menuIcon(selected), primaryAction: nil,
            menu: UIMenu(title: "Instrument", options: .singleSelection, children: actions)
        )
        item.accessibilityIdentifier = identifier
        item.accessibilityLabel = "Instrument"
        item.accessibilityValue = selected.label
        return item
    }

    /// The Rank By tool for account boards.
    ///
    /// - Parameters:
    ///   - selection: The current metric.
    ///   - experimental: Settings › Experimental Ranks is on.
    ///   - onSelect: Receives the picked metric.
    static func rankByItem(selection: RankingMetric, experimental: Bool, onSelect: @escaping (RankingMetric) -> Void) -> UIBarButtonItem {
        let actions = RankingMetric.enabled(experimentalRanks: experimental).map { metric in
            let action = UIAction(title: metric.label, state: metric == selection ? .on : .off) { _ in onSelect(metric) }
            action.accessibilityIdentifier = "fst.rankings.rank-by.\(metric.rawValue)"
            return action
        }
        let item = UIBarButtonItem(
            title: selection.label, image: UIImage(systemName: "arrow.up.arrow.down"), primaryAction: nil,
            menu: UIMenu(title: "Rank By", options: .singleSelection, children: actions)
        )
        item.accessibilityIdentifier = "fst.rankings.rank-by-menu"
        item.accessibilityLabel = "Rank By"
        item.accessibilityValue = selection.label
        return item
    }

    /// The Rank By tool for band boards (no Max Score).
    ///
    /// - Parameters:
    ///   - selection: The current metric.
    ///   - experimental: Settings › Experimental Ranks is on.
    ///   - onSelect: Receives the picked metric.
    static func bandRankByItem(
        selection: BandRankingMetric, experimental: Bool, onSelect: @escaping (BandRankingMetric) -> Void
    ) -> UIBarButtonItem {
        let actions = BandRankingMetric.enabled(experimentalRanks: experimental).map { metric in
            let action = UIAction(title: metric.label, state: metric == selection ? .on : .off) { _ in onSelect(metric) }
            action.accessibilityIdentifier = "fst.band-rankings.rank-by.\(metric.rawValue)"
            return action
        }
        let item = UIBarButtonItem(
            title: selection.label, image: UIImage(systemName: "arrow.up.arrow.down"), primaryAction: nil,
            menu: UIMenu(title: "Rank By", options: .singleSelection, children: actions)
        )
        item.accessibilityIdentifier = "fst.band-rankings.rank-by-menu"
        item.accessibilityLabel = "Rank By"
        item.accessibilityValue = selection.label
        return item
    }

    /// The Band Size menu (the floating bar's pill, the rail item and the song band board's tool).
    ///
    /// - Parameters:
    ///   - selected: The current size.
    ///   - idPrefix: Identifier prefix for the choices.
    ///   - onSelect: Receives the picked size.
    static func bandTypeMenu(selected: BandType, idPrefix: String, onSelect: @escaping (BandType) -> Void) -> UIMenu {
        let actions = BandType.allCases.map { size in
            let action = UIAction(title: size.label, state: size == selected ? .on : .off) { _ in onSelect(size) }
            action.accessibilityIdentifier = "\(idPrefix).\(size.rawValue)"
            return action
        }
        return UIMenu(title: "Band Size", options: .singleSelection, children: actions)
    }

    /// The Band Size rail symbol uses the SwiftUI shell tint, with white at increased contrast.
    static var bandTypeRailTint: UIColor {
        let moreContrast = UKAccessibility.moreContrast
        return UIColor { traits in
            moreContrast || traits.accessibilityContrast == .high ? BrandUIColors.textPrimary : BrandUIColors.accentBlue
        }
    }
}

// MARK: - Pinned bar title

/// The bar's principal title slot of a page with an in-page heading: the pinned title while
/// the heading is scrolled away, otherwise an empty, unspoken placeholder that keeps the
/// system title off the bar (issue #93).
@MainActor
final class UKPinnedTitleSlot {
    private weak var item: UINavigationItem?
    private let placeholder = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    private var title: UIView?
    private(set) var isShown = false

    /// Creates the slot.
    ///
    /// - Parameter item: The page's navigation item.
    init(item: UINavigationItem) {
        self.item = item
        placeholder.isAccessibilityElement = false
        placeholder.accessibilityElementsHidden = true
        placeholder.isUserInteractionEnabled = false
        item.titleView = placeholder
    }

    /// Sets the pinned title view (rebuilt when the text or instrument changes).
    ///
    /// - Parameter view: The compact title.
    func setTitle(_ view: UIView?) {
        title = view
        item?.titleView = view ?? placeholder
        apply(animated: false)
    }

    /// Shows or hides the pinned title.
    ///
    /// - Parameters:
    ///   - shown: Whether the in-page heading has scrolled away.
    ///   - animated: Cross-fade.
    func setShown(_ shown: Bool, animated: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        apply(animated: animated && !UKAccessibility.reduceMotion)
    }

    private func apply(animated: Bool) {
        guard let title else { return }
        title.layer.removeAnimation(forKey: "opacity")
        title.accessibilityElementsHidden = !isShown
        title.isHidden = !isShown
        if isShown && animated {
            title.alpha = 0
            UIView.animate(withDuration: 0.2) { title.alpha = 1 }
        } else { title.alpha = 1 }
    }
}

// MARK: - Layout helpers

extension UIViewController {
    /// Whether this page is in a split's trailing pane (never two columns there, pattern `wide-columns`).
    var ukIsSplitSubPage: Bool { ukSplitPane == .trailing }
}

// MARK: - Chrome containers

/// Hit testing for bottom-chrome layout containers (scroll-edge R11): like a SwiftUI
/// stack, a container's own empty area is no touch target. Only its controls and
/// surfaces are. A drag between or above the pager's controls (the AX5 switcher pill
/// makes the bar taller than the capsule) reaches the list under the chrome.
@MainActor
enum UKChromeHitTesting {
    /// The target for a touch a container's `super.hitTest` resolved.
    ///
    /// - Parameters:
    ///   - hit: The view `super.hitTest` returned.
    ///   - container: The container.
    ///   - point: The touch in the container's coordinates.
    ///   - scrollTarget: The list under an outermost container; nil passes the touch on.
    /// - Returns: `hit` when a subview took the touch; otherwise the list itself (so a drag
    ///   scrolls it but a tap never activates a row hidden under the chrome), or nil.
    static func target(
        _ hit: UIView?, in container: UIView, point: CGPoint, scrollTarget: UIScrollView?
    ) -> UIView? {
        guard hit === container else { return hit }
        guard let scrollTarget, scrollTarget.window === container.window,
              scrollTarget.bounds.contains(container.convert(point, to: scrollTarget)) else { return nil }
        return scrollTarget
    }
}

/// A bottom-chrome layout view whose empty area isn't a touch target (``UKChromeHitTesting``).
class UKChromeContainerView: UIView {
    /// The list under this chrome when it's the outermost container; nil passes touches on.
    weak var scrollTarget: UIScrollView?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        UKChromeHitTesting.target(super.hitTest(point, with: event), in: self, point: point, scrollTarget: scrollTarget)
    }
}

/// A bottom-chrome stack whose empty area isn't a touch target (``UKChromeHitTesting``).
final class UKChromeContainerStack: UIStackView {
    /// The list under this chrome when it's the outermost container; nil passes touches on.
    weak var scrollTarget: UIScrollView?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        UKChromeHitTesting.target(super.hitTest(point, with: event), in: self, point: point, scrollTarget: scrollTarget)
    }
}

/// Wraps a bottom-chrome row (footer, pager) with insets; the padding isn't a touch
/// target (``UKChromeContainerView``).
///
/// - Parameters:
///   - view: The content.
///   - insets: Padding on each side.
/// - Returns: The padded container.
@MainActor
func ukChromePadded(_ view: UIView, _ insets: UIEdgeInsets) -> UKChromeContainerView {
    let holder = UKChromeContainerView()
    pad(view, insets, in: holder)
    return holder
}

/// Wraps a view with insets, for list heads and card rows.
///
/// - Parameters:
///   - view: The content.
///   - insets: Padding on each side.
/// - Returns: The padded container.
@MainActor
func ukPadded(_ view: UIView, _ insets: UIEdgeInsets) -> UIView {
    let holder = UIView()
    pad(view, insets, in: holder)
    return holder
}

@MainActor
private func pad(_ view: UIView, _ insets: UIEdgeInsets, in holder: UIView) {
    holder.translatesAutoresizingMaskIntoConstraints = false
    view.translatesAutoresizingMaskIntoConstraints = false
    holder.addSubview(view)
    NSLayoutConstraint.activate([
        view.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: insets.left),
        view.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -insets.right),
        view.topAnchor.constraint(equalTo: holder.topAnchor, constant: insets.top),
        view.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -insets.bottom),
    ])
}

// MARK: - Message views

/// "Loading your rank": the spotlight footer's spinner row at the row height.
///
/// - Parameter identifier: Accessibility identifier, or nil.
@MainActor
func ukSpotlightLoadingRow(identifier: String?) -> UIView {
    let loading = UKLoadingView(accessibilityLabel: "Loading your rank")
    let holder = UIView()
    holder.translatesAutoresizingMaskIntoConstraints = false
    loading.translatesAutoresizingMaskIntoConstraints = false
    holder.addSubview(loading)
    NSLayoutConstraint.activate([
        loading.centerXAnchor.constraint(equalTo: holder.centerXAnchor), loading.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
        holder.heightAnchor.constraint(greaterThanOrEqualToConstant: UKLeaderboardMetrics.minHeight),
    ])
    holder.isAccessibilityElement = true
    holder.accessibilityLabel = "Loading your rank"
    holder.accessibilityIdentifier = identifier
    return holder
}

/// A card-sized text message row (a card's empty and unranked states).
///
/// - Parameters:
///   - text: The message.
///   - identifier: Accessibility identifier.
@MainActor
func ukCardMessage(_ text: String, identifier: String? = nil) -> UIView {
    let label = UKLabel(text, style: .subheadline)
    label.isAccessibilityElement = true
    label.accessibilityIdentifier = identifier
    let holder = ukPadded(label, UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14))
    holder.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    return holder
}
#endif
