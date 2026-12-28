#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FentonAppleCore
import UIKit

// MARK: - Layout for pages

extension UIView {
    /// The nearest controller in this view's responder chain, if mounted in one.
    var ukOwningViewController: UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }
}

extension UIViewController {
    /// The window layout the shell last published (pose, hinge, section chrome, cutout-safe
    /// insets), or ``DeviceLayout/standardPhone`` outside a shell (a test host).
    var ukWindowLayout: DeviceLayout { ukShell?.layout ?? .standardPhone }

    /// The section stack this page sits in, if any.
    var ukSectionStack: UKSectionStack? {
        var current: UIViewController? = self
        while let controller = current {
            if let stack = controller as? UKSectionStack { return stack }
            current = controller.parent
        }
        return nil
    }

    /// Which half of an on-demand split this page is in; nil in one full-width stack.
    var ukSplitPane: SplitPaneRole? {
        guard let stack = ukSectionStack, stack.geometry != nil else { return nil }
        var current: UIViewController? = self
        while let controller = current {
            if controller === stack.trailing { return .trailing }
            if controller === stack.leading { return .leading }
            current = controller.parent
        }
        return nil
    }

    /// Whether this page is currently narrowed into one half of a visible side-by-side split
    /// (either pane while a trailing detail or Settings placeholder is mounted beside the
    /// leading pane and not covered by a full-width profile). False when a list page fills the
    /// whole window with no trailing pane open.
    var ukIsNarrowedBySplit: Bool {
        guard let stack = ukSectionStack, stack.isSplitVisible, let pane = ukSplitPane else {
            return false
        }
        // The outgoing pane keeps its narrow layout while it slides away; the page it leaves
        // must lay out full width at once, because nothing lays it out again afterwards.
        return pane == .trailing || !stack.isClosingPane
    }

    /// The layout this page should adapt to: the window layout, re-classified by the pane's
    /// own width while it sits in one half of an open on-demand split (`SplitPaneContext`), so a
    /// ~400 pt pane never picks two card columns from the window's regular size class.
    var ukLayout: DeviceLayout {
        let layout = ukWindowLayout
        guard ukIsNarrowedBySplit, let navigation = navigationController, navigation.view.bounds.width > 0 else {
            return layout
        }
        return layout.column(width: navigation.view.bounds.width)
    }

    /// The list page's detail route currently open in the trailing pane, for row highlights.
    var ukOpenDetail: AppRoute? {
        ukSectionStack?.openDetailRoute
    }
}

// MARK: - Hinge columns

/// Hinge-aware two-column placement for pages (the UIKit counterpart of ``HingeRow`` /
/// ``HingeGrid``): the pure ``HingeColumns`` maths over a UIKit view's frame.
@MainActor
enum UKHinge {
    /// The band a vertical fold makes across a view, in the view's own coordinates.
    ///
    /// - Parameters:
    ///   - view: The container.
    ///   - layout: The window layout.
    ///   - gutter: Smallest gap between columns.
    ///   - minimumSide: Narrowest column either side of the fold.
    ///   - contentFrame: The grid inside the container, or nil to use the whole bounds.
    /// - Returns: The leading width, fold clearance and trailing width, or nil when no vertical
    ///   fold crosses the view (flat, folded, or too narrow): lay out without a fold.
    static func band(
        in view: UIView, layout: DeviceLayout, gutter: CGFloat, minimumSide: CGFloat = HingeColumns.minimumSide,
        contentFrame: CGRect? = nil
    ) -> HingeBand? {
        guard let fold = layout.splitHinge, view.window != nil else { return nil }
        let frame = view.convert(contentFrame ?? view.bounds, to: nil)
        return HingeColumns.band(span: HorizontalSpan(frame), fold: fold, gutter: gutter, minimumSide: minimumSide)
    }

    /// Width to reserve at the directional trailing edge to keep the content on its starting side.
    ///
    /// - Parameters:
    ///   - view: The container.
    ///   - layout: The window layout.
    ///   - contentFrame: The full proposed content frame, before avoiding the fold.
    /// - Returns: The band and opposite pane's width, or zero without a separating fold.
    static func trailingReserve(in view: UIView, layout: DeviceLayout, contentFrame: CGRect) -> CGFloat {
        guard let band = band(in: view, layout: layout, gutter: 0, contentFrame: contentFrame) else { return 0 }
        let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        return band.gap + (rtl ? band.leadingWidth : band.trailingWidth)
    }

    /// A row-major group of self-sizing cards that leaves the gutter over an active fold.
    ///
    /// - Parameters:
    ///   - view: The collection or host containing the group.
    ///   - layout: The window layout.
    ///   - columns: The selected column count.
    ///   - contentFrame: The group's frame inside `view`.
    ///   - estimatedHeight: Estimated height for one row group.
    ///   - spacing: Gap between columns.
    /// - Returns: A horizontal collection group for one row.
    static func rowGroup(
        in view: UIView, layout: DeviceLayout, columns: Int, contentFrame: CGRect,
        estimatedHeight: CGFloat, spacing: CGFloat = WideColumns.spacing
    ) -> NSCollectionLayoutGroup {
        let count = max(1, columns)
        let height = NSCollectionLayoutDimension.estimated(estimatedHeight)
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height)
        if count == 2, let band = self.band(
            in: view, layout: layout, gutter: spacing, contentFrame: contentFrame
        ) {
            let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let widths = rtl ? [band.trailingWidth, band.leadingWidth] : [band.leadingWidth, band.trailingWidth]
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: size,
                subitems: widths.map {
                    NSCollectionLayoutItem(layoutSize: .init(
                        widthDimension: .absolute($0), heightDimension: height
                    ))
                }
            )
            group.interItemSpacing = .fixed(band.gap)
            return group
        }
        let items = (0..<count).map { _ in
            NSCollectionLayoutItem(layoutSize: .init(
                widthDimension: .fractionalWidth(1 / CGFloat(count)), heightDimension: height
            ))
        }
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: size, subitems: items
        )
        group.interItemSpacing = .fixed(spacing)
        return group
    }
}

/// Two columns that meet at a book-pose fold, or split evenly otherwise: the container the
/// feature lanes place paired cards and list/detail halves in.
@MainActor
final class UKHingeColumnsView: UIView {
    /// The leading half.
    let leadingContent = UIView()
    /// The trailing half.
    let trailingContent = UIView()
    /// Whether a secondary pane shares the width with the leading content.
    var showsTrailingContent = true {
        didSet {
            guard showsTrailingContent != oldValue else { return }
            trailingContent.isHidden = !showsTrailingContent
            setNeedsLayout()
        }
    }
    /// Spacing between the columns when no fold divides them.
    var spacing: CGFloat = 12 { didSet { setNeedsLayout() } }
    /// The window layout provider.
    var layoutProvider: () -> DeviceLayout = { .standardPhone } { didSet { setNeedsLayout() } }
    private var fittedLayout: DeviceLayout?

    /// Creates the container.
    init() {
        super.init(frame: .zero)
        addSubview(leadingContent)
        addSubview(trailingContent)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        fittedLayout = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard showsTrailingContent else {
            fittedLayout = nil
            leadingContent.frame = bounds
            return
        }
        let layout = layoutProvider()
        let previous = fittedLayout
        fittedLayout = layout
        let width = bounds.width
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let leadingWidth: CGFloat
        let gap: CGFloat
        if let band = UKHinge.band(in: self, layout: layout, gutter: spacing) {
            leadingWidth = band.leadingWidth
            gap = band.gap
        } else {
            gap = spacing
            leadingWidth = (width - gap) / 2
        }
        let trailingWidth = max(0, width - leadingWidth - gap)
        let first = CGRect(x: rtl ? width - leadingWidth : 0, y: 0, width: leadingWidth, height: bounds.height)
        let second = CGRect(x: rtl ? 0 : leadingWidth + gap, y: 0, width: trailingWidth, height: bounds.height)
        guard leadingContent.frame != first || trailingContent.frame != second else { return }
        let fit = {
            self.leadingContent.frame = first
            self.trailingContent.frame = second
        }
        guard let previous, previous.size == layout.size,
              previous.splitHinge != layout.splitHinge,
              DuoScrollReflowPolicy.tracks(from: previous, to: layout),
              window != nil, !leadingContent.bounds.isEmpty, !trailingContent.bounds.isEmpty else {
            fit()
            return
        }
        let fitContents = {
            fit()
            self.leadingContent.layoutIfNeeded()
            self.trailingContent.layoutIfNeeded()
        }
        if UKAccessibility.reduceMotion {
            UIView.performWithoutAnimation(fitContents)
        } else if UIView.inheritedAnimationDuration > 0 {
            fitContents()
        } else {
            UIView.animate(withDuration: FentonMotion().standard.duration, delay: 0,
                           options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction], animations: fitContents)
        }
    }
}
#endif
