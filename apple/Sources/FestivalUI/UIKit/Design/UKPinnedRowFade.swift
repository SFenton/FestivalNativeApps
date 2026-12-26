#if os(iOS)
import UIKit

// MARK: - Pinned row fade

/// A row that fades below the live pinned-heading or sheet-bar edge.
@MainActor
protocol UKPinnedFadeRow: AnyObject {
    /// The view whose frame the engine measures; collection cells normally return `self`.
    var pinnedFadeFrameView: UIView? { get }

    /// Updates the row's fade and covered-stop policy.
    ///
    /// - Parameters:
    ///   - frame: Row frame in the scroll view's coordinates.
    ///   - edge: Live pinned edge in the scroll view's coordinates.
    ///   - visibleTop: Scroll view's visible top.
    ///   - fadeDepth: Current fade depth.
    func updateFade(frame: CGRect, edge: CGFloat, visibleTop: CGFloat, fadeDepth: CGFloat)
}

extension UKPinnedFadeRow where Self: UIView {
    var pinnedFadeFrameView: UIView? { self }
}

/// A pinned section heading that defines the live edge.
@MainActor
protocol UKPinnedFadeHeading: UIView {
    /// Whether the heading draws lifted to the pin line before its layout band arrives.
    var liftsToPinLine: Bool { get }

    /// Draws the heading lifted without moving its layout band.
    func setLift(_ lift: CGFloat)
}

extension UKPinnedFadeHeading {
    var liftsToPinLine: Bool { false }
    func setLift(_ lift: CGFloat) {}
}

/// Resolves one live edge and drives every mounted row beneath it.
@MainActor
enum UKPinnedRowFade {
    /// How the fade depth grows from a pinned section's landing geometry.
    enum DepthAnchor {
        /// Global distance scrolled from the resting top.
        case scrollOffset
        /// Distance the pinned section's first item has travelled under the edge.
        case pinnedSection(contentGap: CGFloat)
    }

    /// Updates all visible collection rows from headings of `headingKind`.
    static func update(
        in collection: UICollectionView,
        headingKind: String = UICollectionView.elementKindSectionHeader,
        depthAnchor: DepthAnchor = .scrollOffset
    ) {
        let visibleTop = collection.bounds.minY
        let pinLine = visibleTop + collection.adjustedContentInset.top
        var edge = pinLine
        var pinnedSection: Int?
        for indexPath in collection.indexPathsForVisibleSupplementaryElements(ofKind: headingKind) {
            guard let heading = collection.supplementaryView(
                forElementKind: headingKind, at: indexPath
            ) as? any UKPinnedFadeHeading else { continue }
            let frame = heading.convert(heading.bounds, to: collection)
            let gap = min(max(frame.minY, 0), PinnedHeaderEdgeFade.maximumHeaderGap)
            let lift = heading.liftsToPinLine
                ? min(gap, max(0, frame.minY - pinLine))
                : 0
            heading.setLift(lift)
            let liftedBottom = frame.maxY - lift
            if frame.minY - lift <= pinLine + 1, liftedBottom >= edge {
                edge = liftedBottom
                pinnedSection = indexPath.section
            }
        }

        let fade = PinnedHeaderEdgeFade.height(
            hardEdge: UKAccessibility.hardEdge(collection.traitCollection)
        )
        var depth = PinnedHeaderEdgeFade.depth(scrollOffset: pinLine, fade: fade)
        if case let .pinnedSection(contentGap) = depthAnchor,
           let section = pinnedSection,
           collection.numberOfItems(inSection: section) > 0,
           let first = collection.layoutAttributesForItem(
               at: IndexPath(item: 0, section: section)
           ) {
            depth = pinnedSectionDepth(
                globalDepth: depth,
                edge: edge,
                contentGap: contentGap,
                firstRowTop: first.frame.minY
            )
        }
        apply(
            collection.visibleCells.compactMap { $0 as? any UKPinnedFadeRow },
            in: collection,
            edge: edge,
            visibleTop: visibleTop,
            depth: depth
        )
    }

    /// Updates rows under a heading-less sheet bar.
    static func update(in scroll: UIScrollView, rows: [any UKPinnedFadeRow]) {
        let visibleTop = scroll.bounds.minY
        let pinLine = visibleTop + scroll.adjustedContentInset.top
        let fade = PinnedHeaderEdgeFade.height(
            hardEdge: UKAccessibility.hardEdge(scroll.traitCollection)
        )
        apply(
            rows,
            in: scroll,
            edge: pinLine,
            visibleTop: visibleTop,
            depth: PinnedHeaderEdgeFade.depth(scrollOffset: pinLine, fade: fade)
        )
    }

    /// Caps a section fade by the first card's travel beneath a newly pinned heading.
    static func pinnedSectionDepth(
        globalDepth: CGFloat,
        edge: CGFloat,
        contentGap: CGFloat,
        firstRowTop: CGFloat
    ) -> CGFloat {
        min(globalDepth, max(0, edge + contentGap - firstRowTop))
    }

    private static func apply(
        _ rows: [any UKPinnedFadeRow],
        in scroll: UIScrollView,
        edge: CGFloat,
        visibleTop: CGFloat,
        depth: CGFloat
    ) {
        for row in rows {
            guard let view = row.pinnedFadeFrameView, view.window != nil else { continue }
            row.updateFade(
                frame: view.convert(view.bounds, to: scroll),
                edge: edge,
                visibleTop: visibleTop,
                fadeDepth: depth
            )
        }
    }
}

/// Reports each collection layout pass to the pinned-row fade owner.
@MainActor
final class UKPinnedFadeCollectionView: UKCollectionView {
    var didLayOutRows: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        didLayOutRows?()
    }
}

/// Reports each stack scroll-view layout pass to the pinned-row fade owner.
@MainActor
final class UKPinnedFadeScrollView: UKScrollView {
    var didLayOutRows: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        didLayOutRows?()
    }
}

/// Adapts a stack's direct arranged rows to the visual-only sheet fade.
@MainActor
final class UKPinnedFadeStack {
    private final class Row: UKPinnedFadeRow {
        weak var view: UIView?
        private let fade: UKPinnedHeaderEdgeFade

        var pinnedFadeFrameView: UIView? { view }

        init(view: UIView) {
            self.view = view
            fade = UKPinnedHeaderEdgeFade(maskedView: view)
        }

        func updateFade(
            frame: CGRect, edge: CGFloat, visibleTop: CGFloat, fadeDepth: CGFloat
        ) {
            fade.updateRow(top: frame.minY, edge: edge, depth: fadeDepth)
        }

        func remove() { fade.remove() }

        #if DEBUG
        var debugLayerWriteCount: Int { fade.debugLayerWriteCount }
        #endif
    }

    private weak var container: UIView?
    private weak var scroll: UIScrollView?
    private var rows: [ObjectIdentifier: Row] = [:]
    private var offsetObservation: NSKeyValueObservation?
    private var settingsObserver: UKAccessibilityObserver?

    /// Creates a direct-row adapter for a sheet content column.
    ///
    /// - Parameters:
    ///   - container: A stack view or ordinary direct-child container.
    ///   - scroll: The scrolling viewport below the sheet bar.
    init(container: UIView, in scroll: UIScrollView) {
        self.container = container
        self.scroll = scroll
        // On iOS 26+ the registered `UKScrollEdge` owns the header fade, exactly
        // as What's New defers to it; legacy row masks would cut the content
        // hard instead of letting it blur under the header. Before iOS 26 a
        // content-offset change does not re-run `layoutSubviews`, so drive the
        // masks from the offset directly rather than waiting for a layout pass.
        if #unavailable(iOS 26.0) {
            offsetObservation = scroll.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateMasksOnly() }
            }
        }
        // Accessibility-setting changes (Reduce Motion, Less Transparency, VoiceOver)
        // re-run the fade so they take effect immediately. `update()` owns the iOS 26
        // gate, so this is a no-op refresh on 26+. Owning the observer here keeps the
        // driver whole and lets each heading-less sheet consumer drop its own wiring.
        settingsObserver = UKAccessibilityObserver { [weak self] in
            self?.update()
        }
    }

    isolated deinit {
        offsetObservation?.invalidate()
    }

    /// Reconciles direct rows and updates their visual fade.
    func update() {
        if #available(iOS 26.0, *) { return }
        guard let container, let scroll, !scroll.bounds.isEmpty else { return }
        container.layoutIfNeeded()
        let views = ((container as? UIStackView)?.arrangedSubviews ?? container.subviews)
            .filter { !$0.isHidden }
        let live = Set(views.map(ObjectIdentifier.init))
        for (identifier, row) in rows
            where row.view == nil || !live.contains(identifier) || row.view?.isHidden == true {
            row.remove()
            rows.removeValue(forKey: identifier)
        }

        let resolved = views.map { view in
            let identifier = ObjectIdentifier(view)
            if let row = rows[identifier], row.view === view { return row }
            let row = Row(view: view)
            rows[identifier] = row
            return row
        }
        UKPinnedRowFade.update(in: scroll, rows: resolved)
    }

    /// Recomputes masks from rows already reconciled by ``update()``, without
    /// reconciling or laying out. Used from the pre-iOS 26 `contentOffset`
    /// observation, where a full ``update()`` would force layout on every
    /// scroll tick. Identical stops are de-duplicated by `UKEdgeFadeMask`, so
    /// repeated calls with unchanged geometry issue no Core Animation writes.
    func updateMasksOnly() {
        if #available(iOS 26.0, *) { return }
        guard let scroll, !scroll.bounds.isEmpty, !rows.isEmpty else { return }
        UKPinnedRowFade.update(in: scroll, rows: Array(rows.values))
    }

    #if DEBUG
    /// Core Animation writes issued by every currently mounted direct row.
    var debugLayerWriteCount: Int { rows.values.reduce(0) { $0 + $1.debugLayerWriteCount } }
    #endif
}
#endif
