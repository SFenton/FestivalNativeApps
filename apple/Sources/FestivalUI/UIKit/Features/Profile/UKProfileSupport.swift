#if os(iOS)
import FestivalCore
import FestivalDesign
import FentonAppleCore
import UIKit

// MARK: - Width-dependent views

/// A view whose content depends on the width it is given (column counts, chart paging,
/// stacked-or-side-by-side rows). The parent tells it the width before Auto Layout sizes it,
/// so the first frame already has its final shape (the SwiftUI custom `Layout`s read the
/// proposed width in the same pass; UIKit has no equivalent, so the width is passed down).
@MainActor
protocol UKWidthDependent: AnyObject {
    /// The width the view will be laid out at.
    ///
    /// - Parameter width: The view's width in points.
    func prepare(width: CGFloat)
}

// MARK: - View helpers

extension UIView {
    /// Adds `child` and pins it to this view's edges.
    ///
    /// - Parameters:
    ///   - child: The view to add.
    ///   - insets: Distance from each edge.
    func ukPin(_ child: UIView, insets: UIEdgeInsets = .zero) {
        child.translatesAutoresizingMaskIntoConstraints = false
        addSubview(child)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            child.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
        ])
    }

    /// Makes the view a labelled container XCUITest and VoiceOver can find while its children
    /// stay separate elements (`.accessibilityElement(children: .contain)` plus an identifier).
    ///
    /// - Parameters:
    ///   - identifier: Accessibility identifier.
    ///   - label: Optional spoken name.
    func ukContain(identifier: String, label: String? = nil) {
        isAccessibilityElement = false
        accessibilityContainerType = .semanticGroup
        accessibilityIdentifier = identifier
        accessibilityLabel = label
    }

    /// Forwards a width to this view and every descendant that depends on it, top down.
    ///
    /// - Parameter width: The width this view is laid out at.
    func ukPrepare(width: CGFloat) {
        (self as? UKWidthDependent)?.prepare(width: width)
    }
}

// MARK: - Metrics

/// Page metrics shared by the lane's screens.
enum UKProfileMetrics {
    /// Padding around the page content (`.padding(16)`).
    static let pagePadding: CGFloat = 16
    /// Space between the page's sections (`VStack(spacing: 20)`).
    static let sectionSpacing: CGFloat = 20
    /// The text inset of a section header inside the page column (`.padding(.horizontal, 4)`).
    static let headerInset: CGFloat = 4
    /// Band row card corner radius.
    static let rowCornerRadius: CGFloat = 12
}

// MARK: - Inset wrapper

/// Wraps a view with horizontal padding (`.padding(.horizontal, n)`), forwarding widths.
final class UKProfileInset: UIView, UKWidthDependent {
    private let child: UIView
    private let horizontal: CGFloat

    /// Creates the wrapper.
    ///
    /// - Parameters:
    ///   - child: The wrapped view.
    ///   - horizontal: Padding on both sides.
    ///   - bottom: Extra space below the child.
    init(_ child: UIView, horizontal: CGFloat, bottom: CGFloat = 0) {
        self.child = child
        self.horizontal = horizontal
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        ukPin(child, insets: UIEdgeInsets(top: 0, left: horizontal, bottom: bottom, right: horizontal))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func prepare(width: CGFloat) { child.ukPrepare(width: max(0, width - 2 * horizontal)) }
}

// MARK: - Vertical section

/// A vertical stack that forwards its width to its arranged subviews: a page section.
final class UKProfileSection: UIStackView, UKWidthDependent {
    /// Creates a section.
    ///
    /// - Parameters:
    ///   - views: The arranged subviews, top to bottom.
    ///   - spacing: Space between them.
    init(_ views: [UIView], spacing: CGFloat) {
        super.init(frame: .zero)
        axis = .vertical
        alignment = .fill
        self.spacing = spacing
        translatesAutoresizingMaskIntoConstraints = false
        views.forEach(addArrangedSubview)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func prepare(width: CGFloat) { arrangedSubviews.forEach { $0.ukPrepare(width: width) } }
}

// MARK: - Notice row

/// Creates one gold footnote whose padded row is spoken as a single static text element.
///
/// - Parameters:
///   - text: The message.
///   - identifier: Accessibility identifier.
/// - Returns: A shared padded content row with Profile's notice styling.
func ukProfileNoticeRow(text: String, identifier: String) -> UIView {
    let label = UKGroupSectionView.contentNote(text)
    label.textColor = BrandUIColors.gold
    // Wrap like SwiftUI Text rather than using UILabel's balancing strategy.
    label.lineBreakStrategy = []
    label.isAccessibilityElement = false
    let row = UKGroupSectionView.paddedRow(label)
    row.isAccessibilityElement = true
    row.accessibilityLabel = text
    row.accessibilityTraits = .staticText
    row.accessibilityIdentifier = identifier
    return row
}

// MARK: - Width host

/// A container that remembers the width it was prepared at and forwards it to its content:
/// a section whose content is swapped as reads settle (a card that shows a spinner, a chart
/// or an error).
final class UKProfileHost: UIView, UKWidthDependent {
    /// The width the host was last prepared at.
    private(set) var width: CGFloat = 0

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func prepare(width: CGFloat) {
        self.width = width
        subviews.forEach { $0.ukPrepare(width: width) }
    }
}

// MARK: - Column grid

/// Equal-height-or-natural-height rows of cells in side-by-side columns, with the centre
/// gutter on an iPhone Duo fold while it is in book pose (``HingeGrid`` / ``HingeEagerGrid``
/// and the stat-tile grid's custom layout in one view).
///
/// The column count comes from the width the parent passes to ``prepare(width:)``; cells are
/// pinned to constant column widths, so nested self-sizing views measure exactly.
final class UKProfileColumnGrid: UIView, UKWidthDependent {
    /// How the column count is chosen.
    enum Columns: Equatable {
        /// A fixed count, split evenly (two flexible columns).
        case fixed(Int)
        /// Landscape sections pair only if both measured columns can fit their content.
        case readablePair
        /// The stat-tile grid's adaptive rule (``StatGridColumns``).
        case stat(minimumTile: Double, minimumColumns: Int)
        /// As many columns of at least this width as fit.
        case adaptive(minimum: CGFloat)
    }

    private struct Plan: Equatable {
        var offsets: [CGFloat]
        var widths: [CGFloat]
    }

    private struct Placement {
        let cell: UIView
        let leading: NSLayoutConstraint
        let width: NSLayoutConstraint
    }

    /// Column rule; changing it re-plans at the current width.
    var columns: Columns { didSet { if columns != oldValue { replan(force: true) } } }
    /// The window layout provider (for the Duo fold).
    var layoutProvider: () -> DeviceLayout = { .standardPhone }
    /// Whether a cell fits the proposed column width and current text size.
    var cellFits: (Int, CGFloat, UITraitCollection) -> Bool = { _, _, _ in true }
    private let spacing: CGFloat
    private let rowSpacing: CGFloat
    private let stackedRowSpacing: CGFloat?
    private let stretches: Bool
    private let rows = UIStackView()
    /// The stable, non-visual stack used by identity-based reconciliation.
    private let identities = UIStackView()
    var reconcileStack: UIStackView { identities }
    private var cells: [UIView] = []
    private var plan: Plan?
    private var plannedLayout: DeviceLayout?
    private var reflowFrames: [ObjectIdentifier: CGRect] = [:]
    private let movingContents = NSHashTable<UIView>.weakObjects()
    private var motionObserver: UKAccessibilityObserver?
    private var width: CGFloat = 0
    private var active: [NSLayoutConstraint] = []
    private var placements: [Placement] = []
    private var appliedColumnCount = 0
    private weak var reflowScrollView: UIScrollView?
    private var reflowTransitionToken: UInt64?
    private var reflowGeneration: UInt64 = 0
    private static let reflowKey = "festival.hinge-reflow"

    /// Creates a grid.
    ///
    /// - Parameters:
    ///   - columns: The column rule.
    ///   - spacing: Gap between columns (and the narrowest clearance over a fold).
    ///   - rowSpacing: Gap between rows; defaults to `spacing`.
    ///   - stackedRowSpacing: Gap between rows in one column; defaults to `rowSpacing`.
    ///   - stretchesCells: Whether every cell fills its row's height (tiles) or keeps its own.
    init(
        columns: Columns, spacing: CGFloat, rowSpacing: CGFloat? = nil,
        stackedRowSpacing: CGFloat? = nil, stretchesCells: Bool = false
    ) {
        self.columns = columns
        self.spacing = spacing
        self.rowSpacing = rowSpacing ?? spacing
        self.stackedRowSpacing = stackedRowSpacing
        self.stretches = stretchesCells
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        rows.axis = .vertical
        rows.spacing = self.rowSpacing
        ukPin(rows)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (grid: UKProfileColumnGrid, _) in
            if grid.columns == .readablePair { grid.replan(force: false) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Replaces the cells.
    ///
    /// - Parameter newCells: The views, in reading order.
    func setCells(_ newCells: [UIView]) {
        stopReflow()
        let previous = cells
        if previous.count == newCells.count && zip(previous, newCells).allSatisfy({ $0 === $1 }) { return }
        let retained = Set(newCells.map(ObjectIdentifier.init))
        for cell in previous where !retained.contains(ObjectIdentifier(cell)) { cell.removeFromSuperview() }
        cells = newCells
        replan(force: true)
    }

    /// The cells in reading order.
    var cellViews: [UIView] { cells }

    #if DEBUG
    /// The applied column count for the layout-parity accessibility probe.
    var ukLayoutParityColumnCount: Int { plan?.widths.count ?? max(1, appliedColumnCount) }

    /// Actual paired-grid geometry for the layout-parity accessibility probe.
    var ukLayoutParityGridMetrics: UKLayoutParitySnapshot.PairedGridMetrics {
        let widths = plan?.widths.map(Double.init) ?? [Double(width)]
        let count = max(1, widths.count)
        let offsets = plan?.offsets ?? [0]
        let gap = count > 1 && offsets.count > 1
            ? Double(max(0, offsets[1] - offsets[0] - (plan?.widths[0] ?? 0)))
            : 0
        return UKLayoutParitySnapshot.PairedGridMetrics(
            columnCount: count, columnWidths: widths, gap: gap,
            containerWidth: Double(bounds.width > 0 ? bounds.width : width)
        )
    }
    #endif

    func prepare(width: CGFloat) {
        self.width = width
        replan(force: false)
    }

    /// Rechecks content fit when a previously unresolved cell receives its data.
    func invalidateContentFit() { replan(force: false) }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A parent preparing its next size can still see the previous frame.
        // Once the grid is laid out, its actual width is authoritative.
        if bounds.width > 0 {
            width = bounds.width
            replan(force: false)
        }
        playReflow()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            replan(force: false)
        } else {
            stopReflow()
        }
    }

    private func hingeBand(in layout: DeviceLayout, minimumSide: CGFloat) -> HingeBand? {
        guard bounds.width > 0, abs(bounds.width - width) < 1 else { return nil }
        guard let band = UKHinge.band(in: self, layout: layout, gutter: spacing, minimumSide: minimumSide) else { return nil }
        return abs(band.width - width) < 1 ? band : nil
    }

    private func makePlan(width: CGFloat, layout: DeviceLayout) -> Plan {
        guard width > 0 else { return Plan(offsets: [0], widths: [0]) }
        let count: Int
        let band: HingeBand?
        let perSide: HingeColumns.PerSide
        switch columns {
        case let .fixed(fixed):
            count = max(1, fixed)
            band = count >= 2 ? hingeBand(in: layout, minimumSide: HingeColumns.minimumSide) : nil
            perSide = .columns(max(1, count / 2))
        case .readablePair:
            let fold = hingeBand(in: layout, minimumSide: 0)
            let single: Plan
            if let fold, fold.trailingWidth > fold.leadingWidth {
                single = Plan(offsets: [fold.leadingWidth + fold.gap], widths: [fold.trailingWidth])
            } else {
                single = Plan(offsets: [0], widths: [fold?.leadingWidth ?? width])
            }
            guard WideColumns.count(layout: layout, width: width + WideColumns.rowMargins) == 2 else { return single }
            let proposed: Plan
            if let fold {
                let spec = HingeColumns.spec(band: fold, spacing: spacing, perSide: .columns(1))
                proposed = Plan(offsets: spec.offsets, widths: spec.widths)
            } else {
                let half = (width - spacing) / 2
                proposed = Plan(offsets: [0, half + spacing], widths: [half, half])
            }
            guard proposed.widths.count == 2, proposed.widths.allSatisfy({ $0 >= WideColumns.minimumColumnWidth }),
                  cells.indices.allSatisfy({ cellFits($0, proposed.widths[$0 % 2], traitCollection) })
            else { return single }
            return proposed
        case let .stat(minimumTile, minimumColumns):
            count = StatGridColumns.count(
                forWidth: Double(width), minimumTileWidth: minimumTile, spacing: Double(spacing),
                minimumColumns: minimumColumns,
                maximumColumns: HingeColumns.maximumStatColumns(width: width, layout: layout)
            )
            band = hingeBand(in: layout, minimumSide: max(CGFloat(minimumTile), HingeColumns.minimumSide))
            perSide = .fit(minimum: CGFloat(minimumTile))
        case let .adaptive(minimum):
            count = HingeColumns.fitCount(width: width, minimum: minimum, spacing: spacing)
            band = count >= 2 ? hingeBand(in: layout, minimumSide: HingeColumns.minimumSide) : nil
            perSide = .fit(minimum: minimum)
        }
        if let band {
            let spec = HingeColumns.spec(band: band, spacing: spacing, perSide: perSide)
            return Plan(offsets: spec.offsets, widths: spec.widths)
        }
        let each = max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
        return Plan(offsets: (0..<count).map { CGFloat($0) * (each + spacing) }, widths: Array(repeating: each, count: count))
    }

    private func replan(force: Bool) {
        let layout = layoutProvider()
        let next = makePlan(width: width, layout: layout)
        guard force || next != plan else { return }
        if !force, let previous = plannedLayout, previous.size == layout.size,
           reflowFrames.isEmpty, !UKAccessibility.reduceMotion,
           let window, let presentedWindow = window.layer.presentation() {
            let hingeChanged = previous.splitHinge != layout.splitHinge
            for cell in cells {
                guard hingeChanged || cell.layer.animation(forKey: Self.reflowKey) != nil,
                      let presented = cell.layer.presentation(),
                      cell.alpha == 1, presented.opacity >= 0.99 else { continue }
                let frame = presented.convert(presented.bounds, to: presentedWindow)
                if !frame.isEmpty, presentedWindow.bounds.intersects(frame) {
                    reflowFrames[ObjectIdentifier(cell)] = frame
                }
            }
            if !reflowFrames.isEmpty {
                beginReflowTransition()
                setNeedsLayout()
            }
        }
        plannedLayout = layout
        plan = next
        rebuild(next)
    }

    /// Glides surviving cards and their fitted contents from their painted horizontal spans.
    private func playReflow() {
        guard !reflowFrames.isEmpty else { return }
        let frames = reflowFrames
        reflowFrames.removeAll()
        guard !UKAccessibility.reduceMotion, let window, let plan else { return }
        rows.layoutIfNeeded()
        if motionObserver == nil {
            motionObserver = UKAccessibilityObserver { [weak self] in
                if UKAccessibility.reduceMotion { self?.stopReflow() }
            }
        }
        var animated = false
        CATransaction.begin()
        let generation = reflowGeneration
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                self?.finishReflowTransition(generation)
            }
        }
        for (index, cell) in cells.enumerated() {
            guard let row = cell.superview, let start = frames[ObjectIdentifier(cell)],
                  !cell.bounds.isEmpty, cell.transform.isIdentity else { continue }
            // The new leading constraint can precede the new frame during this layout pass.
            let column = index % plan.offsets.count
            var target = cell.frame
            target.origin.x = plan.offsets[column]
            target.size.width = plan.widths[column]
            let from = row.convert(start, from: window)
            cell.layer.removeAnimation(forKey: Self.reflowKey)
            guard UKHorizontalReflow.animate(cell, from: from, to: target, key: Self.reflowKey) else { continue }
            if abs(from.width - target.width) > 0.5 {
                UKHorizontalReflow.animateFittedContents(of: cell, key: Self.reflowKey, tracking: movingContents)
            }
            animated = true
        }
        CATransaction.commit()
        if !animated { finishReflowTransition(generation) }
    }

    /// Stops the glide at the final layout without changing unrelated animations.
    private func stopReflow() {
        reflowGeneration &+= 1
        movingContents.allObjects.forEach { $0.layer.removeAnimation(forKey: Self.reflowKey) }
        movingContents.removeAllObjects()
        reflowFrames.removeAll()
        cells.forEach { $0.layer.removeAnimation(forKey: Self.reflowKey) }
        finishReflowTransition(reflowGeneration)
    }

    private func beginReflowTransition() {
        guard reflowTransitionToken == nil else { return }
        guard let scrollView = ukScrollReflowAncestor,
              let token = scrollView.ukScrollReflowChildTransitionWillBegin() else { return }
        reflowScrollView = scrollView
        reflowTransitionToken = token
        reflowGeneration &+= 1
    }

    private func finishReflowTransition(_ generation: UInt64) {
        guard generation == reflowGeneration,
              let token = reflowTransitionToken else { return }
        reflowTransitionToken = nil
        reflowScrollView?.ukScrollReflowChildTransitionDidFinish(token)
        reflowScrollView = nil
    }

    private func rebuild(_ plan: Plan) {
        let count = max(1, plan.widths.count)
        rows.spacing = count == 1 ? (stackedRowSpacing ?? rowSpacing) : rowSpacing
        if appliedColumnCount == count, placements.count == cells.count,
           zip(placements, cells).allSatisfy({ $0.cell === $1 }) {
            let refit = {
                for (index, placement) in self.placements.enumerated() {
                    let offset = index % count
                    placement.leading.constant = plan.offsets[offset]
                    placement.width.constant = plan.widths[offset]
                    placement.cell.ukPrepare(width: plan.widths[offset])
                }
            }
            if UKAccessibility.reduceMotion {
                UIView.performWithoutAnimation {
                    refit()
                    self.rows.setNeedsLayout()
                    self.rows.layoutIfNeeded()
                }
            } else {
                refit()
                if !reflowFrames.isEmpty {
                    for row in rows.arrangedSubviews where row.subviews.contains(where: {
                        reflowFrames[ObjectIdentifier($0)] != nil
                    }) {
                        row.setNeedsLayout()
                        row.layoutIfNeeded()
                    }
                }
            }
            setNeedsLayout()
            return
        }
        NSLayoutConstraint.deactivate(active)
        active.removeAll()
        placements.removeAll()
        for row in rows.arrangedSubviews {
            rows.removeArrangedSubview(row)
            row.removeFromSuperview()
        }
        for start in stride(from: 0, to: cells.count, by: count) {
            let row = UIView()
            row.translatesAutoresizingMaskIntoConstraints = false
            for (offset, cell) in cells[start ..< min(start + count, cells.count)].enumerated() {
                cell.translatesAutoresizingMaskIntoConstraints = false
                row.addSubview(cell)
                let leading = cell.leadingAnchor.constraint(
                    equalTo: row.leadingAnchor, constant: plan.offsets[offset]
                )
                let width = cell.widthAnchor.constraint(equalToConstant: plan.widths[offset])
                placements.append(Placement(cell: cell, leading: leading, width: width))
                active += [
                    leading, width,
                    cell.topAnchor.constraint(equalTo: row.topAnchor),
                    stretches
                        ? cell.bottomAnchor.constraint(equalTo: row.bottomAnchor)
                        : cell.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor),
                ]
                cell.ukPrepare(width: plan.widths[offset])
            }
            rows.addArrangedSubview(row)
        }
        NSLayoutConstraint.activate(active)
        appliedColumnCount = count
    }
}

// MARK: - Purple action

/// The purple "View All ..." button that ends a card of preview rows (``PurpleActionLink``
/// inside a ``FestivalGlassSection``): a flat accent-purple fill, white semibold text, 44 pt
/// minimum, 12 pt corners, spoken as its title and the card it opens.
final class UKProfilePurpleActionButton: UIControl {
    private let label: UKLabel
    /// Called when tapped.
    var onTap: (() -> Void)?

    /// Creates the button.
    ///
    /// - Parameters:
    ///   - title: Visible Title Case label.
    ///   - identifier: Accessibility identifier.
    ///   - card: The card it opens, spoken after the title.
    init(title: String, identifier: String, card: String?) {
        label = UKLabel(title, style: .body, weight: .semibold, lines: 0, alignment: .center)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = BrandUIColors.accentPurple
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        label.isUserInteractionEnabled = false
        ukPin(label, insets: UIEdgeInsets(top: 2, left: 12, bottom: 2, right: 12))
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = PurpleActionName.spoken(title, card: card)
        accessibilityIdentifier = identifier
        addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet { label.alpha = isHighlighted ? 0.6 : 1 }
    }
}

// MARK: - Chevron row

/// A label-and-chevron navigation row for a flush group card. The padded row is one
/// button, with a decorative chevron and a target that includes the padding.
final class UKProfileChevronRow: UIControl {
    private let label: UKLabel
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
    /// Called when tapped.
    var onTap: (() -> Void)?

    /// Creates the row.
    ///
    /// - Parameters:
    ///   - title: Row text.
    ///   - identifier: Accessibility identifier.
    init(title: String, identifier: String) {
        label = UKLabel(title, style: .body)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        label.isUserInteractionEnabled = false
        chevron.tintColor = BrandUIColors.textMuted
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.footnote, weight: .semibold))
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        chevron.isUserInteractionEnabled = false
        chevron.translatesAutoresizingMaskIntoConstraints = false
        let content = UIView()
        content.isUserInteractionEnabled = false
        content.addSubview(label)
        content.addSubview(chevron)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            label.topAnchor.constraint(equalTo: content.topAnchor),
            label.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            chevron.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 8),
            chevron.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            chevron.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: UKGroupSectionView.minimumRowHeight),
        ])
        let padded = UKGroupSectionView.paddedRow(content, minimumHeight: 0)
        padded.isUserInteractionEnabled = false
        ukPin(padded)
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .button
        accessibilityIdentifier = identifier
        addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }
}

// MARK: - Retry button

/// The caption-sized Retry control beside an inline failure line.
final class UKProfileRetryButton: UIButton {
    /// Creates the button.
    ///
    /// - Parameter onTap: Retry action.
    init(onTap: @escaping () -> Void) {
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.plain()
        configuration.title = "Retry"
        configuration.baseForegroundColor = UKAccentText.blue
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { container in
            var container = container
            container.font = UKFont.font(.caption1, weight: .semibold)
            return container
        }
        self.configuration = configuration
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        translatesAutoresizingMaskIntoConstraints = false
        addAction(UIAction { _ in onTap() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
#endif
