#if DEBUG && os(iOS)
import FestivalCore
import UIKit

// MARK: - Page reporting

/// Debug-only page contract used to expose the actual rendered column plan.
@MainActor
protocol UKLayoutParityReporting {
    /// The page's active column count and rendered full-width/grid geometry.
    var ukLayoutParityReport: UKLayoutParityReport { get }
}

// MARK: - Page report

/// Builds a Debug page report from the actual mounted grids, boards and visible collection cells.
@MainActor
enum UKLayoutParityPageReport {
    /// Reports a page from its actual mounted grids, boards, collection rows and
    /// measurably full-width visible views (never fabricating columns from policy).
    ///
    /// - Parameters:
    ///   - controller: The visible page.
    ///   - activeColumns: An explicit rendered column count owned by the page's layout,
    ///     used when the page uses a compositional/collection layout without a mounted
    ///     ``UKProfileColumnGrid`` or ``UKBoardView``.
    /// - Returns: The page's current layout report.
    static func make(
        for controller: UIViewController, activeColumns: Int? = nil
    ) -> UKLayoutParityReport {
        let descendants = allSubviews(of: controller.view)
        let gridMetrics = descendants.compactMap { view -> UKLayoutParitySnapshot.PairedGridMetrics? in
            guard !view.isHidden, view.alpha > 0.01, view.bounds.width > 0 else { return nil }
            if let grid = view as? UKProfileColumnGrid { return grid.ukLayoutParityGridMetrics }
            if let board = view as? UKBoardView { return board.ukLayoutParityGridMetrics }
            return nil
        }
        let visibleCollectionColumns = descendants
            .compactMap { $0 as? UICollectionView }
            .filter { !$0.isHidden && $0.alpha > 0.01 }
            .compactMap(collectionColumns)
            .max()
        let measuredColumns = gridMetrics.map(\.columnCount).max() ?? visibleCollectionColumns
        let resolvedColumns = activeColumns ?? measuredColumns ?? 1
        let fullWidth = Array(Set(spanningIdentifiers(in: descendants, controller: controller))).sorted()
        return UKLayoutParityReport(
            activeColumns: resolvedColumns,
            fullWidthElementIDs: fullWidth,
            pairedGridMetrics: gridMetrics
        )
    }

    private static func allSubviews(of root: UIView) -> [UIView] {
        var result: [UIView] = []
        var pending = root.subviews
        while let next = pending.first {
            pending.removeFirst()
            result.append(next)
            pending.append(contentsOf: next.subviews)
        }
        return result
    }

    private static func isAccessible(_ view: UIView, within root: UIView) -> Bool {
        var child: UIView = view
        var current: UIView? = view
        while let candidate = current {
            if candidate.isHidden || candidate.alpha <= 0.01 || candidate.accessibilityElementsHidden {
                return false
            }
            if candidate !== view {
                if candidate.isAccessibilityElement {
                    return false
                }
                if let explicit = candidate.accessibilityElements {
                    let allowed = explicit.contains { element in
                        guard let ancestor = element as? UIView else { return false }
                        return ancestor === view || view.isDescendant(of: ancestor)
                    }
                    if !allowed { return false }
                }
            }
            if candidate === root { break }
            child = candidate
            current = candidate.superview
        }
        _ = child
        return true
    }

    private static func spanningIdentifiers(in views: [UIView], controller: UIViewController) -> [String] {
        guard let window = controller.view.window else { return [] }
        let safe = controller.view.convert(controller.view.safeAreaLayoutGuide.layoutFrame, to: window)
        guard safe.width > 0 else { return [] }
        let visibleViewport = window.bounds.intersection(safe)
        let extraTrailing: CGFloat
        if let column = (controller as? UKContentColumnProviding)?.ukContentColumn {
            extraTrailing = max(0, column.trailing - 16)
        } else {
            extraTrailing = 0
        }
        // Standard page padding is 16 pt each side (plus optional 4 pt header inset = 20 pt).
        let leadingTolerance: CGFloat = 24
        let trailingTolerance: CGFloat = 24 + extraTrailing
        return views.compactMap { view in
            guard view.bounds.width > 0, view.bounds.height > 0,
                  let identifier = view.accessibilityIdentifier, !identifier.isEmpty,
                  view.window != nil,
                  isAccessible(view, within: controller.view) else { return nil }
            let frame = view.convert(view.bounds, to: window)
            guard frame.intersects(visibleViewport) else { return nil }
            let spans = frame.minX <= safe.minX + leadingTolerance
                && frame.maxX >= safe.maxX - trailingTolerance
                && frame.width >= safe.width - leadingTolerance - trailingTolerance
            return spans ? identifier : nil
        }
    }

    /// Collects visible in-page tool controls (such as Songs' inline Sort/Filter/Quick Links
    /// bar or a rankings board's floating menu/pager bar) so tool parity reflects every
    /// reachable control across both Duo and iPad chrome placements.
    static func inlineToolIdentifiers(in controller: UIViewController?) -> [String] {
        guard let controller, controller.isViewLoaded, let window = controller.view.window else { return [] }
        var identifiers: [String] = []
        var pending = controller.view.subviews
        while let next = pending.first {
            pending.removeFirst()
            guard !next.isHidden, next.alpha > 0.01 else { continue }
            if next is UKSongsFilterActions || next is UKRankingsFloatingBar {
                var controls = next.subviews
                while let view = controls.first {
                    controls.removeFirst()
                    guard !view.isHidden, view.alpha > 0.01 else { continue }
                    if let id = view.accessibilityIdentifier, !id.isEmpty, view is UIControl {
                        let frame = view.convert(view.bounds, to: window)
                        if !frame.isEmpty, frame.intersects(window.bounds), !identifiers.contains(id) {
                            identifiers.append(id)
                        }
                    }
                    controls.append(contentsOf: view.subviews)
                }
                continue
            }
            pending.append(contentsOf: next.subviews)
        }
        return identifiers
    }

    private static func collectionColumns(_ collection: UICollectionView) -> Int? {
        let cells = collection.visibleCells.filter { !$0.isHidden && $0.alpha > 0.01 && $0.frame.width > 0 }
        guard !cells.isEmpty else { return nil }
        var columnsByY: [Int: Int] = [:]
        for cell in cells {
            let row = Int((cell.frame.minY / 4).rounded())
            columnsByY[row, default: 0] += 1
        }
        return max(1, columnsByY.values.max() ?? 1)
    }
}

// MARK: - Probe

/// An opt-in, one-point accessibility surface containing the current layout-parity JSON.
@MainActor
final class UKLayoutParityProbe: UIView {
    static let accessibilityIdentifier = "fst.debug.layout-parity"

    private weak var root: UKRootViewController?
    private var displayLink: CADisplayLink?
    private var lastJSON: String?
    private var frameCounter = 0

    /// Installs the probe only for a Debug launch with `FST_DEBUG_LAYOUT_PARITY=1`.
    ///
    /// - Parameter root: The window root whose visible page is reported.
    /// - Returns: The installed probe, or nil when the launch did not opt in.
    static func install(on root: UKRootViewController) -> UKLayoutParityProbe? {
        guard ProcessInfo.processInfo.environment["FST_DEBUG_LAYOUT_PARITY"] == "1" else { return nil }
        let probe = UKLayoutParityProbe(root: root)
        probe.translatesAutoresizingMaskIntoConstraints = false
        probe.isAccessibilityElement = true
        probe.accessibilityLabel = "Layout parity"
        probe.accessibilityIdentifier = Self.accessibilityIdentifier
        root.view.addSubview(probe)
        NSLayoutConstraint.activate([
            probe.topAnchor.constraint(equalTo: root.view.safeAreaLayoutGuide.topAnchor),
            probe.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            probe.widthAnchor.constraint(equalToConstant: 1),
            probe.heightAnchor.constraint(equalToConstant: 1),
        ])
        probe.refresh()
        probe.startDisplayLink()
        return probe
    }

    private init(root: UKRootViewController) {
        self.root = root
        super.init(frame: .zero)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window == nil else { return }
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Refreshes the accessibility value from the currently visible front page.
    func refresh() {
        guard let root else { return }
        let snapshot = Self.snapshot(root: root)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(snapshot),
              let json = String(data: data, encoding: .utf8),
              json != lastJSON else { return }
        lastJSON = json
        accessibilityValue = json
    }

    private func startDisplayLink() {
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func tick() {
        frameCounter += 1
        guard frameCounter % 12 == 0 else { return }
        refresh()
    }

    private static func snapshot(root: UKRootViewController) -> UKLayoutParitySnapshot {
        let page: UIViewController?
        let section: String
        if root.searchActive {
            page = root.searchController
            section = "search"
        } else {
            page = root.frontPage
            section = root.selected.rawValue
        }
        let report = (page as? UKLayoutParityReporting)?.ukLayoutParityReport
            ?? UKLayoutParityReport(activeColumns: 1)
        let stack = root.stacks[root.selected]
        let visibleSplit = stack?.isSplitVisible == true
        let geometry = visibleSplit ? stack?.geometry : nil
        let split = UKLayoutParitySnapshot.Split(
            isSplit: geometry != nil,
            leadingWidth: geometry.map { Double($0.leadingWidth) } ?? 0,
            trailingWidth: geometry.map { Double($0.trailingWidth) } ?? 0,
            dividerMidX: geometry.map { Double($0.leadingWidth + $0.dividerWidth / 2) } ?? 0,
            isHinge: geometry?.isHinge ?? false
        )
        let pageName = page.map {
            String(describing: type(of: $0))
        } ?? "none"
        let safe = page.flatMap { controller in
            controller.view.window.map { window in
                controller.view.convert(controller.view.safeAreaLayoutGuide.layoutFrame, to: window)
            }
        } ?? .zero
        var toolIDs = root.tools(of: page).compactMap(\.item.accessibilityIdentifier)
        for id in UKLayoutParityPageReport.inlineToolIdentifiers(in: page) where !toolIDs.contains(id) {
            toolIDs.append(id)
        }
        return UKLayoutParitySnapshot(
            window: .init(layout: root.layout),
            section: section,
            page: pageName,
            split: split,
            safeArea: .init(minX: Double(safe.minX), maxX: Double(safe.maxX)),
            wideColumnsCount: WideColumns.count(layout: root.layout),
            activeColumns: report.activeColumns,
            fullWidthElementIDs: report.fullWidthElementIDs,
            pairedGridMetrics: report.pairedGridMetrics,
            pageToolIDs: toolIDs
        )
    }
}
#endif
