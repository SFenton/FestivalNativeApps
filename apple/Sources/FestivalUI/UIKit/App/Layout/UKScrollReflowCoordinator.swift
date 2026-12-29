#if os(iOS)
import FentonAppleCore
import UIKit

// MARK: - Anchor contracts

/// A stable place in one registered page scroller.
@MainActor
struct UKScrollReflowAnchor {
    /// Stable collection item/row token, or a diagnostic name for a retained stack view.
    let identifier: String
    fileprivate let retainedView: UKScrollReflowWeakView?

    /// A collection item or row that can be resolved through layout attributes.
    ///
    /// - Parameter identifier: Stable item identifier, not an index path.
    init(identifier: String) {
        self.identifier = identifier
        retainedView = nil
    }

    /// A direct, retained section of a scrolling stack.
    ///
    /// - Parameters:
    ///   - view: The direct section view.
    ///   - identifier: Stable diagnostic name.
    init(view: UIView, identifier: String) {
        self.identifier = identifier
        retainedView = UKScrollReflowWeakView(view)
    }

    fileprivate var view: UIView? { retainedView?.value }
}

/// The semantic item position in the scroller's coordinate system.
@MainActor
struct UKScrollReflowPosition {
    /// Stable logical anchor.
    let anchor: UKScrollReflowAnchor
    /// The anchor's top relative to the adjusted visible top.
    let viewportY: CGFloat
}

/// A page-owned resolver for a registered scroller. Sources may use collection layout
/// attributes or a bounded list of direct stack sections; they must never discover
/// arbitrary descendant views.
@MainActor
protocol UKScrollReflowSource: AnyObject {
    /// The leading semantic place currently visible in the scroller.
    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition?
    /// The anchor's real frame in the scroller's content coordinate system.
    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect?
}

/// Capture/resolve helpers for direct sections owned by one scrolling stack.
@MainActor
enum UKScrollReflowStack {
    /// Captures the leading direct section that intersects the adjusted viewport.
    ///
    /// - Parameters:
    ///   - scrollView: The page scroller.
    ///   - sections: Stable names paired with direct stack-section views.
    /// - Returns: The first semantic section at the visible edge.
    static func position(
        in scrollView: UIScrollView, sections: [(String, UIView)]
    ) -> UKScrollReflowPosition? {
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let bottom = top + scrollView.bounds.height
            - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
        let candidates = sections.compactMap { identifier, view -> (String, UIView, CGRect)? in
            guard view.window != nil, view.superview != nil,
                  !view.isHidden, view.alpha > 0.01 else { return nil }
            let frame = view.convert(view.bounds, to: scrollView)
            guard frame.maxY > top && frame.minY < bottom else { return nil }
            return (identifier, view, frame)
        }.sorted {
            if abs($0.2.minY - $1.2.minY) < 0.5 { return $0.2.minX < $1.2.minX }
            return $0.2.minY < $1.2.minY
        }
        guard let leading = candidates.first else { return nil }
        return UKScrollReflowPosition(
            anchor: UKScrollReflowAnchor(view: leading.1, identifier: leading.0),
            viewportY: leading.2.minY - top
        )
    }

    /// Resolves a retained stack section's current frame.
    ///
    /// - Parameters:
    ///   - anchor: Captured direct section.
    ///   - scrollView: The registered page scroller.
    /// - Returns: Its frame in the scroller's content coordinate system.
    static func frame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        guard let view = anchor.view, view.window != nil,
              view.isDescendant(of: scrollView), !view.isHidden else { return nil }
        return view.convert(view.bounds, to: scrollView)
    }
}

/// Compositor-only horizontal edges and endpoint layout for a retained cell or card.
@MainActor
enum UKHorizontalReflow {
    /// Moves a view from its painted horizontal span. The model frame stays at its destination.
    @discardableResult
    static func animate(_ view: UIView, from: CGRect, to: CGRect, key: String) -> Bool {
        guard let delta = DuoScrollReflowPolicy.horizontalTransition(
            from: from, to: to, anchorX: view.layer.anchorPoint.x
        ) else { return false }
        func part(_ path: String, end: CGFloat, delta: CGFloat) -> CABasicAnimation {
            let part = CABasicAnimation(keyPath: path)
            // UIKit may already animate a full position or bounds on this layer. Replace only
            // its horizontal component; adding another translation would double the travel.
            part.fromValue = end + delta
            part.toValue = end
            return part
        }
        let animation = CAAnimationGroup()
        animation.animations = [
            part("position.x", end: to.minX + to.width * view.layer.anchorPoint.x, delta: delta.position),
            part("bounds.size.width", end: to.width, delta: delta.width),
        ]
        animation.duration = FentonMotion().standard.duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        view.layer.add(animation, forKey: key)
        return true
    }

    /// Only descendants whose local span changed need their own animation. Others already move
    /// with their parent. Never interfere with the offset or zoom of a nested scroll view.
    static func animateFittedContents(of view: UIView, key: String, tracking moving: NSHashTable<UIView>) {
        guard !(view is UIScrollView) else { return }
        for child in view.subviews where !child.isHidden && child.alpha == 1 && child.transform.isIdentity {
            guard let presented = child.layer.presentation(), presented.opacity >= 0.99 else { continue }
            let from = presented.frame
            let to = child.frame
            if animate(child, from: from, to: to, key: key) { moving.add(child) }
            if abs(from.width - to.width) > 0.5 {
                animateFittedContents(of: child, key: key, tracking: moving)
            }
        }
    }
}

/// A collection view that reports native layout events and keeps retained visible cells
/// on the shared horizontal-only reflow path.
@MainActor
final class UKScrollReflowCollectionView: UKCollectionView {
    private struct VisibleFrame {
        let cell: UICollectionReusableView
        /// Nil for a cell, else the supplementary kind.
        let kind: String?
        let path: IndexPath
        let frame: CGRect
    }

    private static let horizontalReflowKey = "festival.collection-hinge-reflow"
    private let movingContents = NSHashTable<UIView>.weakObjects()
    private var accessibilityObserver: UKAccessibilityObserver?
    /// Whether a list resting at its end stays there through a reflow, because pinned chrome
    /// would cover its last row (page-tools-and-nav-chrome R44).
    var keepsRestingEnd = false

    override func layoutSubviews() {
        super.layoutSubviews()
        ukScrollReflowLayoutDidFinish()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, accessibilityObserver == nil {
            accessibilityObserver = UKAccessibilityObserver { [weak self] in
                if UKAccessibility.reduceMotion || UIAccessibility.isReduceMotionEnabled {
                    self?.ukCancelHorizontalScrollReflow()
                }
            }
        } else if window == nil {
            ukCancelHorizontalScrollReflow()
            accessibilityObserver = nil
        }
    }

    override func setCollectionViewLayout(
        _ layout: UICollectionViewLayout, animated: Bool
    ) {
        setCollectionViewLayout(layout, animated: animated, completion: nil)
    }

    override func setCollectionViewLayout(
        _ layout: UICollectionViewLayout, animated: Bool,
        completion: ((Bool) -> Void)?
    ) {
        let token = animated ? ukScrollReflowLayoutTransitionWillBegin() : nil
        if token != nil { ukCancelHorizontalScrollReflow() }
        super.setCollectionViewLayout(layout, animated: animated) { [weak self] completed in
            if let token { self?.ukScrollReflowLayoutTransitionDidFinish(token) }
            completion?(completed)
        }
    }

    /// Refit the installed layout once, preserving its scroll metrics. Animate only
    /// the moving horizontal edges of cells that still represent the same item.
    ///
    /// - Parameters:
    ///   - animated: Whether the edges move visibly.
    ///   - supplementaryKinds: Headings over a column, which travel with its cells.
    func refitHorizontalColumns(animated: Bool, supplementaryKinds: [String] = []) {
        let paintedCollection = layer.presentation()
        let moving: [(view: UICollectionReusableView, kind: String?, path: IndexPath)] =
            visibleCells.compactMap { cell in indexPath(for: cell).map { (cell, nil, $0) } }
            + supplementaryKinds.flatMap { kind in
                indexPathsForVisibleSupplementaryElements(ofKind: kind).compactMap { path in
                    supplementaryView(forElementKind: kind, at: path).map { ($0, kind, path) }
                }
            }
        let origins: [VisibleFrame] = moving.compactMap { cell, kind, path in
            guard animated, !UKAccessibility.reduceMotion, !isTracking, !isDecelerating,
                  !cell.isHidden, cell.alpha > 0.01,
                  let p = cell.layer.presentation(), let paintedCollection else { return nil }
            return VisibleFrame(cell: cell, kind: kind, path: path, frame: p.convert(p.bounds, to: paintedCollection))
        }
        ukCancelHorizontalScrollReflow()
        UIView.performWithoutAnimation {
            collectionViewLayout.invalidateLayout()
            layoutIfNeeded()
        }
        guard !origins.isEmpty else { return }
        let token = ukScrollReflowLayoutTransitionWillBegin()
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                if let token { self?.ukScrollReflowLayoutTransitionDidFinish(token) }
            }
        }
        for old in origins where old.cell.transform.isIdentity {
            let cell = old.cell
            if let kind = old.kind {
                guard supplementaryView(forElementKind: kind, at: old.path) === cell else { continue }
                movingContents.add(cell)
            } else {
                guard (cell as? UICollectionViewCell).flatMap({ indexPath(for: $0) }) == old.path else { continue }
            }
            let frame = cell.frame
            guard !frame.isEmpty, UKHorizontalReflow.animate(
                cell, from: old.frame, to: frame, key: Self.horizontalReflowKey
            ) else { continue }
            if abs(old.frame.width - frame.width) > 0.5 {
                cell.layoutIfNeeded()
                UKHorizontalReflow.animateFittedContents(of: cell, key: Self.horizontalReflowKey, tracking: movingContents)
            }
        }
        CATransaction.commit()
    }

    func ukCancelHorizontalScrollReflow() {
        visibleCells.forEach { $0.layer.removeAnimation(forKey: Self.horizontalReflowKey) }
        movingContents.allObjects.forEach { $0.layer.removeAnimation(forKey: Self.horizontalReflowKey) }
        movingContents.removeAllObjects()
    }
}

// MARK: - Registration

@MainActor
private final class UKScrollReflowWeakView {
    weak var value: UIView?
    init(_ value: UIView) { self.value = value }
}

/// The reader's place as one reflow left it. A layout too short to show that place parks the
/// page elsewhere, which says nothing about what the reader chose: the next reflow starts
/// from this place, not from where the page was parked. A move at the same width is the
/// reader's and ends it; a move that comes with a new width is the layout's.
@MainActor
private struct UKScrollReflowKeptPlace {
    let position: UKScrollReflowPosition
    let wasAtTop: Bool
    let wasAtKeptEnd: Bool
    let intentRevision: Int
    let revision: Int
    /// Where the page was last left, and the width it had there.
    var offset: CGFloat
    var width: CGFloat

    /// Whether the page is still where the reflow left it, or where UIKit clamped it since.
    func isUnmoved(offset current: CGFloat, maximum: CGFloat) -> Bool {
        abs(current - min(offset, maximum)) <= 0.5
    }
}

@MainActor
private final class UKScrollReflowActivity {
    var intentRevision = 0
    weak var coordinator: UKScrollReflowCoordinator?
    weak var owner: UIViewController?
    let settleStorage = UKScrollReflowSettleStorage()
    /// The place the last reflow kept, until the reader moves the page.
    var kept: UKScrollReflowKeptPlace?

    func intentDidChange() { intentRevision &+= 1 }
}

final class UKScrollReflowSettleStorage: @unchecked Sendable {
    private let lock = NSLock()
    private var handlers: [UUID: @MainActor () -> Void] = [:]

    func insert(_ id: UUID, handler: @escaping @MainActor () -> Void) {
        lock.lock(); defer { lock.unlock() }
        handlers[id] = handler
    }

    func remove(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        handlers.removeValue(forKey: id)
    }

    func snapshot() -> [@MainActor () -> Void] {
        lock.lock(); defer { lock.unlock() }
        return Array(handlers.values)
    }
}

/// Retains one independently removable scroll-settle handler for its owner.
final class UKScrollReflowSettleToken: NSObject {
    private weak var storage: UKScrollReflowSettleStorage?
    private let id: UUID

    init(storage: UKScrollReflowSettleStorage, id: UUID) {
        self.storage = storage
        self.id = id
    }

    nonisolated deinit { storage?.remove(id) }
}

nonisolated(unsafe) private var scrollReflowActivityKey: UInt8 = 0

extension UIScrollView {
    /// Registers an independently retained in-place refresh completion for this scroller.
    func ukScrollReflowOnSettle(_ action: @escaping @MainActor () -> Void) -> NSObjectProtocol? {
        let activity = ukScrollReflowActivity ?? UKScrollReflowActivity()
        ukScrollReflowActivity = activity
        let id = UUID()
        activity.settleStorage.insert(id, handler: action)
        return UKScrollReflowSettleToken(storage: activity.settleStorage, id: id)
    }

    fileprivate var ukScrollReflowActivity: UKScrollReflowActivity? {
        get { objc_getAssociatedObject(self, &scrollReflowActivityKey) as? UKScrollReflowActivity }
        set { objc_setAssociatedObject(self, &scrollReflowActivityKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    /// Invalidates any captured scroll place before a Quick Link, explicit jump, refresh
    /// or other programmatic move that expresses newer reader intent.
    func ukScrollReflowIntentDidChange() {
        ukScrollReflowActivity?.intentDidChange()
        (self as? UKScrollReflowCollectionView)?.ukCancelHorizontalScrollReflow()
    }

    /// Whether this scroller has a captured reader place that a child reflow must not
    /// reset with an unrelated first-page offset.
    var ukScrollReflowIsActive: Bool {
        guard let activity = ukScrollReflowActivity, let coordinator = activity.coordinator,
              let owner = activity.owner else { return false }
        return coordinator.tracks(owner: owner, scrollView: self)
    }

    /// Tells the registered coordinator that native layout has reached this scroller.
    func ukScrollReflowLayoutDidFinish() {
        guard let activity = ukScrollReflowActivity,
              let coordinator = activity.coordinator, let owner = activity.owner else { return }
        coordinator.layoutDidFinish(for: owner, scrollView: self)
    }

    fileprivate func ukScrollReflowLayoutTransitionWillBegin() -> UInt64? {
        guard let coordinator = ukScrollReflowActivity?.coordinator else { return nil }
        return coordinator.layoutTransitionWillBegin(for: self)
    }

    fileprivate func ukScrollReflowLayoutTransitionDidFinish(_ token: UInt64) {
        guard let activity = ukScrollReflowActivity,
              let coordinator = activity.coordinator, let owner = activity.owner else { return }
        coordinator.layoutTransitionDidFinish(token, for: owner, scrollView: self)
    }

    func ukScrollReflowChildTransitionWillBegin() -> UInt64? {
        ukScrollReflowLayoutTransitionWillBegin()
    }

    func ukScrollReflowChildTransitionDidFinish(_ token: UInt64) {
        ukScrollReflowLayoutTransitionDidFinish(token)
    }
}

extension UIView {
    /// Finds the nearest already-registered reflow owner, never an arbitrary
    /// descendant. Retained stack grids use this to extend the owner's transition.
    var ukScrollReflowAncestor: UIScrollView? {
        var ancestor = superview
        while let view = ancestor {
            if let scrollView = view as? UIScrollView,
               scrollView.ukScrollReflowActivity?.coordinator != nil {
                return scrollView
            }
            ancestor = view.superview
        }
        return nil
    }
}

extension UIViewController {
    /// Registers the one authoritative page scroller with its page-owned anchor resolver.
    ///
    /// - Parameters:
    ///   - scrollView: The scroller, or nil to release registration.
    ///   - source: Page, board or collection resolver.
    func ukRegisterScrollReflow(
        _ scrollView: UIScrollView?, source: any UKScrollReflowSource
    ) {
        UKNativeDragRate.bind(scrollView, to: self)
        ukShell?.scrollReflow.register(scrollView, owner: self, source: source)
    }
}

// MARK: - Coordinator

/// Preserves one logical leading item per explicitly registered visible page scroller
/// during an iPhone Duo reserved-region reflow. It runs only when a layout publication
/// captures anchors and a registered scroller reports its completed layout.
@MainActor
final class UKScrollReflowCoordinator {
    #if DEBUG
    /// Accessibility element emitted by the opt-in transition trace.
    static let traceIdentifier = "fst.debug.duo-scroll-reflow"
    private var generation = 0
    private var trace: UKScrollReflowTraceView?
    #endif

    private final class WeakController {
        weak var value: UIViewController?
        init(_ value: UIViewController) { self.value = value }
    }

    private final class WeakSource {
        weak var value: (any UKScrollReflowSource)?
        init(_ value: any UKScrollReflowSource) { self.value = value }
    }

    private final class Registration {
        weak var scrollView: UIScrollView?
        let owner: WeakController
        let source: WeakSource

        init(scrollView: UIScrollView, owner: UIViewController, source: any UKScrollReflowSource) {
            self.scrollView = scrollView
            self.owner = WeakController(owner)
            self.source = WeakSource(source)
        }
    }

    private struct Snapshot {
        weak var scrollView: UIScrollView?
        weak var ownerView: UIViewController?
        let source: WeakSource
        let position: UKScrollReflowPosition
        let intentRevision: Int
        let revision: Int
        let offset: CGFloat
        let range: CGFloat
        /// Whether the page rested at its top when the layout began changing.
        var wasAtTop = false
        /// Whether the page rested at an end it keeps when the layout began changing.
        var wasAtKeptEnd = false
        /// Whether newer reader intent or data ended this capture early.
        var abandoned = false
        #if DEBUG
        var identifier = "unidentified-scroll"
        var wasDeep = false
        weak var dataSource: NSObject?
        var layoutSamples = 0
        var restoreCount = 0
        var clamped = false
        var gestureInterrupted = false
        var dataChanged = false
        var anchorMissing = false
        #endif
    }

    private var registrations: [Registration] = []
    private var activePass: DuoScrollReflowPolicy.Pass<Snapshot>?
    private var revisionProvider: (() -> Int)?
    private var nextPassGeneration: UInt64 = 0
    private var activePassGeneration: UInt64 = 0
    private var nextTransitionToken: UInt64 = 0
    private var collectionTransitions:
        [UInt64: (scroll: ObjectIdentifier, pass: UInt64)] = [:]
    private var pendingSettlements: [ObjectIdentifier: UInt64] = [:]
    #if DEBUG
    private var traceFrom = ""
    private var traceTo = ""
    #endif

    /// Adds or replaces a page's authoritative scroller registration.
    ///
    /// - Parameters:
    ///   - scrollView: The page scroller, or nil to unregister the owner.
    ///   - owner: The visible page controller.
    ///   - source: Page-owned semantic anchor resolver.
    func register(
        _ scrollView: UIScrollView?, owner: UIViewController, source: any UKScrollReflowSource
    ) {
        for registration in registrations where registration.owner.value === owner {
            if let previous = registration.scrollView, previous !== scrollView {
                previous.ukScrollReflowActivity?.coordinator = nil
                previous.ukScrollReflowActivity?.owner = nil
            }
        }
        registrations.removeAll {
            $0.owner.value == nil || $0.source.value == nil || $0.scrollView == nil
                || $0.owner.value === owner
        }
        guard let scrollView else { return }
        let activity = scrollView.ukScrollReflowActivity ?? UKScrollReflowActivity()
        scrollView.ukScrollReflowActivity = activity
        activity.coordinator = self
        activity.owner = owner
        registrations.append(Registration(
            scrollView: scrollView, owner: owner, source: source
        ))
    }

    func tracks(owner: UIViewController, scrollView: UIScrollView) -> Bool {
        activePass?.snapshots.contains {
            $0.ownerView === owner && $0.scrollView === scrollView
        } == true
    }

    /// Installs the one-element Debug trace without affecting Release.
    ///
    /// - Parameter root: Shell root view.
    func installDebugTrace(in root: UIView) {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["FST_DEBUG_DUO_SCROLL_REFLOW"] == "1",
              trace == nil else { return }
        let probe = UKScrollReflowTraceView()
        root.addSubview(probe)
        probe.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            probe.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            probe.topAnchor.constraint(equalTo: root.topAnchor),
            probe.widthAnchor.constraint(equalToConstant: 1),
            probe.heightAnchor.constraint(equalToConstant: 1),
        ])
        trace = probe
        #endif
    }

    /// Captures registered visible panes before publishing a new reserved-region layout.
    ///
    /// - Parameters:
    ///   - pages: The currently visible leading/trailing page controllers.
    ///   - from: Previous layout.
    ///   - to: Next layout.
    ///   - revision: Current publication revision.
    func begin(
        visiblePages pages: [UIViewController], from: DeviceLayout, to: DeviceLayout,
        revision: @escaping () -> Int
    ) {
        var tracks = DuoScrollReflowPolicy.tracks(from: from, to: to)
        #if DEBUG
        // An explicitly instrumented iPad resize can exercise the same layout callbacks. As on
        // Duo, a same-size publication during a pass must not cancel it.
        if trace != nil, UIDevice.current.userInterfaceIdiom == .pad,
           from.pose == .standard, to.pose == .standard,
           from.size != to.size || activePass != nil {
            tracks = true
        }
        #endif
        if activePass != nil, tracks, from.pose == to.pose {
            return
        }
        collectionTransitions.removeAll()
        pendingSettlements.removeAll()
        for registration in registrations {
            (registration.scrollView as? UKScrollReflowCollectionView)?
                .ukCancelHorizontalScrollReflow()
        }
        activePass = nil
        guard tracks else { revisionProvider = nil; return }
        revisionProvider = revision
        registrations.removeAll {
            $0.owner.value == nil || $0.source.value == nil || $0.scrollView == nil
        }
        let snapshots: [Snapshot] = registrations.compactMap { registration in
            guard let owner = registration.owner.value,
                  pages.contains(where: { $0 === owner }),
                  owner.view.window != nil,
                  owner.navigationController?.topViewController == nil
                    || owner.navigationController?.topViewController === owner,
                  let scrollView = registration.scrollView,
                  scrollView.window != nil, scrollView.isScrollEnabled,
                  !scrollView.isHidden, scrollView.alpha > 0.01,
                  let source = registration.source.value,
                  let position = source.ukScrollReflowPosition(in: scrollView) else { return nil }
            let activity = scrollView.ukScrollReflowActivity
            let kept = keptPlace(in: scrollView, source: source, revision: revision())
            var snapshot = Snapshot(
                scrollView: scrollView, ownerView: owner, source: registration.source,
                position: kept?.position ?? position, intentRevision: activity?.intentRevision ?? 0,
                revision: revision(), offset: scrollView.contentOffset.y,
                range: maximumOffset(scrollView) - minimumOffset(scrollView)
            )
            snapshot.wasAtTop = kept?.wasAtTop
                ?? (scrollView.contentOffset.y <= minimumOffset(scrollView) + 1)
            snapshot.wasAtKeptEnd = kept?.wasAtKeptEnd ?? (!snapshot.wasAtTop
                && (scrollView as? UKScrollReflowCollectionView)?.keepsRestingEnd == true
                && scrollView.contentOffset.y >= maximumOffset(scrollView) - 1)
            #if DEBUG
            snapshot.identifier = scrollView.accessibilityIdentifier ?? "unidentified-scroll"
            snapshot.wasDeep = scrollRange(scrollView) > 1 && !snapshot.wasAtTop
            snapshot.dataSource = (scrollView as? UICollectionView)?.dataSource as? NSObject
            #endif
            return snapshot
        }
        #if DEBUG
        generation += 1
        traceFrom = poseName(from.pose)
        traceTo = poseName(to.pose)
        trace?.begin(generation: generation, from: poseName(from.pose), to: poseName(to.pose))
        if snapshots.isEmpty {
            trace?.finish([
                "format": "duo-scroll-reflow-v2",
                "generation": generation,
                "from": traceFrom,
                "to": traceTo,
                "scrolls": [],
                "scrollsBefore": 0,
                "scrollsRetained": 0,
            ])
        }
        #endif
        if snapshots.isEmpty {
            revisionProvider = nil
        } else {
            nextPassGeneration &+= 1
            activePassGeneration = nextPassGeneration
            activePass = DuoScrollReflowPolicy.Pass(snapshots)
        }
    }

    /// Marks a real animated collection-layout transition so the semantic anchor is
    /// re-applied on every intermediate native layout instead of only the first one.
    func layoutTransitionWillBegin(for scrollView: UIScrollView) -> UInt64? {
        guard let pass = activePass, pass.snapshots.contains(where: {
            $0.scrollView === scrollView
        }) else { return nil }
        nextTransitionToken &+= 1
        let token = nextTransitionToken
        let key = ObjectIdentifier(scrollView)
        pendingSettlements[key] = nil
        collectionTransitions[token] = (key, activePassGeneration)
        return token
    }

    /// Settles the newest animated transition after restoring its final model frame.
    func layoutTransitionDidFinish(
        _ token: UInt64, for owner: UIViewController, scrollView: UIScrollView
    ) {
        let key = ObjectIdentifier(scrollView)
        guard let transition = collectionTransitions.removeValue(forKey: token),
              transition.scroll == key else { return }
        guard transition.pass == activePassGeneration else { return }
        sampleLayoutCompletion(
            for: owner, scrollView: scrollView, settleImmediately: true
        )
    }

    /// Restores one page scroller after that scroller's completed native layout event.
    ///
    /// - Parameters:
    ///   - owner: Page whose scroller completed layout.
    ///   - scrollView: Registered scroller.
    func layoutDidFinish(for owner: UIViewController, scrollView: UIScrollView) {
        guard tracks(owner: owner, scrollView: scrollView) else {
            followKeptPlace(owner: owner, scrollView: scrollView)
            return
        }
        sampleLayoutCompletion(
            for: owner, scrollView: scrollView, settleImmediately: false
        )
    }

    /// Keeps the last reflow's place through layouts outside a pass: a closing split takes the
    /// page off screen and returns it at another width, where UIKit picks its own offset.
    private func followKeptPlace(owner: UIViewController, scrollView: UIScrollView) {
        guard let activity = scrollView.ukScrollReflowActivity, var kept = activity.kept,
              scrollView.window != nil else { return }
        guard !scrollView.isTracking, !scrollView.isDecelerating,
              kept.intentRevision == activity.intentRevision else {
            activity.kept = nil
            return
        }
        let maximum = maximumOffset(scrollView)
        if abs(scrollView.bounds.width - kept.width) <= 0.5 {
            if !kept.isUnmoved(offset: scrollView.contentOffset.y, maximum: maximum) {
                activity.kept = nil
            }
            return
        }
        guard let source = registrations.first(where: { $0.owner.value === owner })?.source.value,
              let frame = source.ukScrollReflowFrame(for: kept.position.anchor, in: scrollView)
        else { return }
        let minimum = minimumOffset(scrollView)
        let target = if kept.wasAtTop {
            minimum
        } else if kept.wasAtKeptEnd {
            maximum
        } else {
            min(max(minimum, frame.minY - scrollView.adjustedContentInset.top
                - kept.position.viewportY), maximum)
        }
        kept.offset = target
        kept.width = scrollView.bounds.width
        activity.kept = kept
        if abs(scrollView.contentOffset.y - target) > 0.5 {
            scrollView.setContentOffset(
                CGPoint(x: scrollView.contentOffset.x, y: target), animated: false
            )
        }
    }

    private func sampleLayoutCompletion(
        for owner: UIViewController, scrollView: UIScrollView,
        settleImmediately: Bool
    ) {
        guard let pass = activePass else { return }
        var abandon = false
        let sampled = pass.sample(where: {
            $0.ownerView === owner && $0.scrollView === scrollView
        }) { snapshot in
            // Losing its window is the layout's doing; only newer intent or data ends the place.
            defer { if abandon, scrollView.window != nil { snapshot.abandoned = true } }
            #if DEBUG
            snapshot.layoutSamples += 1
            #endif
            guard scrollView.window != nil,
                  owner.navigationController?.topViewController == nil
                    || owner.navigationController?.topViewController === owner else {
                abandon = true
                return
            }
            guard let source = snapshot.source.value else {
                #if DEBUG
                snapshot.anchorMissing = true
                #endif
                abandon = true
                return
            }
            let revisionUnchanged = revisionProvider?() == snapshot.revision
            let intentUnchanged = scrollView.ukScrollReflowActivity?.intentRevision == snapshot.intentRevision
            guard revisionUnchanged, intentUnchanged else {
                #if DEBUG
                snapshot.dataChanged = !revisionUnchanged
                #endif
                abandon = true
                return
            }
            guard !scrollView.isTracking, !scrollView.isDecelerating else {
                #if DEBUG
                snapshot.gestureInterrupted = true
                #endif
                abandon = true
                return
            }
            // A page at rest stays at rest: the top inset can change with the pose, so the
            // captured offset says nothing about the new top.
            if snapshot.wasAtTop {
                let top = minimumOffset(scrollView)
                if scrollView.contentOffset.y > top + 0.5 {
                    scrollView.setContentOffset(
                        CGPoint(x: scrollView.contentOffset.x, y: top), animated: false
                    )
                }
                return
            }
            guard scrollRange(scrollView) > 1 else { return }
            // Holding the leading row here would slide the last row under pinned chrome.
            if snapshot.wasAtKeptEnd {
                #if DEBUG
                snapshot.clamped = true
                #endif
                let end = maximumOffset(scrollView)
                if abs(scrollView.contentOffset.y - end) > 0.5 {
                    #if DEBUG
                    snapshot.restoreCount += 1
                    #endif
                    scrollView.setContentOffset(
                        CGPoint(x: scrollView.contentOffset.x, y: end), animated: false
                    )
                }
                return
            }
            guard let frame = source.ukScrollReflowFrame(
                for: snapshot.position.anchor, in: scrollView
            ) else {
                #if DEBUG
                snapshot.anchorMissing = true
                #endif
                return
            }
            let currentY = frame.minY - scrollView.contentOffset.y
                - scrollView.adjustedContentInset.top
            guard let correction = DuoScrollReflowPolicy.correction(
                capturedViewportY: snapshot.position.viewportY,
                currentViewportY: currentY,
                offset: scrollView.contentOffset.y,
                minimumOffset: minimumOffset(scrollView),
                maximumOffset: maximumOffset(scrollView)
            ), abs(correction.delta) > 0.5, activePass === pass else { return }
            #if DEBUG
            let wanted = scrollView.contentOffset.y
                + currentY - snapshot.position.viewportY
            snapshot.clamped = abs(correction.offset - wanted) > 0.5
            snapshot.restoreCount += 1
            #endif
            scrollView.setContentOffset(
                CGPoint(x: scrollView.contentOffset.x, y: correction.offset), animated: false
            )
        }
        guard sampled else { return }
        let hasTransition = collectionTransitions.values.contains {
            $0.scroll == ObjectIdentifier(scrollView)
                && $0.pass == activePassGeneration
        }
        if abandon || !hasTransition {
            if abandon || settleImmediately {
                settle(pass, for: owner, scrollView: scrollView)
            } else {
                scheduleSettlement(pass, for: owner, scrollView: scrollView)
            }
        } else {
            return
        }
    }

    private func scheduleSettlement(
        _ pass: DuoScrollReflowPolicy.Pass<Snapshot>,
        for owner: UIViewController, scrollView: UIScrollView
    ) {
        let key = ObjectIdentifier(scrollView)
        guard pendingSettlements[key] != activePassGeneration else { return }
        let generation = activePassGeneration
        pendingSettlements[key] = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.activePass === pass,
                  self.activePassGeneration == generation else { return }
            if self.collectionTransitions.values.contains(where: {
                $0.scroll == ObjectIdentifier(scrollView) && $0.pass == generation
            }) {
                self.pendingSettlements[key] = nil
                return
            }
            self.settle(pass, for: owner, scrollView: scrollView)
        }
    }

    private func settle(
        _ pass: DuoScrollReflowPolicy.Pass<Snapshot>,
        for owner: UIViewController, scrollView: UIScrollView
    ) {
        guard activePass === pass else { return }
        pendingSettlements[ObjectIdentifier(scrollView)] = nil
        keepPlace(from: pass, owner: owner, scrollView: scrollView)
        var complete = pass.settle(where: {
            $0.ownerView === owner && $0.scrollView === scrollView
        })
        // A pane the new layout dropped never lays out again, so the pass must not wait for it.
        for snapshot in pass.snapshots where !complete && snapshot.scrollView?.window == nil {
            complete = pass.settle(where: {
                $0.ownerView === snapshot.ownerView && $0.scrollView === snapshot.scrollView
            })
        }
        guard complete else { return }
        activePass = nil
        let settledScrollViews = pass.snapshots.map(\.scrollView)
        revisionProvider = nil
        collectionTransitions = collectionTransitions.filter {
            $0.value.pass != activePassGeneration
        }
        for settled in settledScrollViews {
            settled?.ukScrollReflowActivity?.settleStorage.snapshot().forEach { $0() }
        }
        #if DEBUG
        finishTrace(pass.snapshots)
        #endif
    }

    /// Remembers the place this pass kept for a scroller, or forgets it for newer intent.
    private func keepPlace(
        from pass: DuoScrollReflowPolicy.Pass<Snapshot>,
        owner: UIViewController, scrollView: UIScrollView
    ) {
        guard let activity = scrollView.ukScrollReflowActivity,
              let snapshot = pass.snapshots.first(where: {
                  $0.ownerView === owner && $0.scrollView === scrollView
              }) else { return }
        guard !snapshot.abandoned, !scrollView.isTracking, !scrollView.isDecelerating,
              activity.intentRevision == snapshot.intentRevision else {
            activity.kept = nil
            return
        }
        activity.kept = UKScrollReflowKeptPlace(
            position: snapshot.position, wasAtTop: snapshot.wasAtTop,
            wasAtKeptEnd: snapshot.wasAtKeptEnd, intentRevision: snapshot.intentRevision,
            revision: snapshot.revision, offset: scrollView.contentOffset.y,
            width: scrollView.bounds.width
        )
    }

    /// The place the last reflow kept, while the reader has not moved the page since.
    private func keptPlace(
        in scrollView: UIScrollView, source: any UKScrollReflowSource, revision: Int
    ) -> UKScrollReflowKeptPlace? {
        guard let activity = scrollView.ukScrollReflowActivity, let kept = activity.kept,
              !scrollView.isTracking, !scrollView.isDecelerating,
              kept.intentRevision == activity.intentRevision, kept.revision == revision,
              kept.isUnmoved(
                  offset: scrollView.contentOffset.y, maximum: maximumOffset(scrollView)
              ),
              source.ukScrollReflowFrame(for: kept.position.anchor, in: scrollView) != nil
        else { return nil }
        return kept
    }

    #if DEBUG
    private func finishTrace(_ snapshots: [Snapshot]) {
        guard let trace else { return }
        let reports = snapshots.map { snapshot -> [String: Any] in
            let scrollView = snapshot.scrollView
            let frame = scrollView.flatMap {
                snapshot.source.value?.ukScrollReflowFrame(
                    for: snapshot.position.anchor, in: $0
                )
            }
            let currentY = scrollView.flatMap { scroll -> CGFloat? in
                guard let frame else { return nil }
                return frame.minY - scroll.contentOffset.y - scroll.adjustedContentInset.top
            }
            let dataSourceRetained: Any = {
                guard let before = snapshot.dataSource else { return NSNull() }
                guard let current = (scrollView as? UICollectionView)?.dataSource as? NSObject
                else { return false }
                return before === current
            }()
            return [
                "identifier": snapshot.identifier,
                "scrollIdentityRetained": scrollView?.window != nil,
                "dataSourceIdentityRetained": dataSourceRetained,
                "ownerIdentityRetained": snapshot.ownerView?.view.window != nil,
                "anchor": snapshot.position.anchor.identifier,
                "anchorYBefore": Double(snapshot.position.viewportY),
                "anchorYAfter": currentY.map(Double.init) ?? NSNull(),
                "anchorDelta": currentY.map {
                    Double($0 - snapshot.position.viewportY)
                } ?? NSNull(),
                "offsetBefore": Double(snapshot.offset),
                "offsetAfter": Double(scrollView?.contentOffset.y ?? snapshot.offset),
                "rangeBefore": Double(snapshot.range),
                "rangeAfter": Double(scrollView.map(scrollRange) ?? snapshot.range),
                "offsetDelta": Double((scrollView?.contentOffset.y ?? snapshot.offset) - snapshot.offset),
                "rangeDelta": Double((scrollView.map(scrollRange) ?? snapshot.range) - snapshot.range),
                "anchorViewIdentityRetained":
                    snapshot.position.anchor.view.map { $0.window != nil } ?? NSNull(),
                "layoutSamples": snapshot.layoutSamples,
                "restoreCount": snapshot.restoreCount,
                "wasDeep": snapshot.wasDeep,
                "clamped": snapshot.clamped,
                "gestureInterrupted": snapshot.gestureInterrupted,
                "dataChanged": snapshot.dataChanged,
                "anchorMissing": snapshot.anchorMissing,
            ]
        }
        trace.finish([
            "format": "duo-scroll-reflow-v2",
            "generation": generation,
            "from": traceFrom,
            "to": traceTo,
            "scrolls": reports,
            "scrollsBefore": snapshots.count,
            "scrollsRetained": snapshots.reduce(into: 0) {
                $0 += $1.scrollView?.window == nil ? 0 : 1
            },
        ])
    }
    #endif

    private func minimumOffset(_ scrollView: UIScrollView) -> CGFloat {
        -scrollView.adjustedContentInset.top
    }

    private func maximumOffset(_ scrollView: UIScrollView) -> CGFloat {
        max(
            minimumOffset(scrollView),
            scrollView.contentSize.height - scrollView.bounds.height
                + scrollView.adjustedContentInset.bottom
        )
    }

    private func scrollRange(_ scrollView: UIScrollView) -> CGFloat {
        maximumOffset(scrollView) - minimumOffset(scrollView)
    }

    #if DEBUG
    private func poseName(_ pose: DeviceLayout.Pose) -> String {
        switch pose {
        case .standard: "standard"
        case .folded: "folded"
        case .unfolded: "unfolded"
        case .partiallyFolded: "partiallyFolded"
        }
    }
    #endif
}

#if DEBUG
/// One-pixel accessibility probe carrying the last completed Duo reflow report.
@MainActor
private final class UKScrollReflowTraceView: UIView {
    override init(frame: CGRect = .zero) {
        super.init(frame: frame)
        alpha = 0.02
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = UKScrollReflowCoordinator.traceIdentifier
        accessibilityLabel = "Duo scroll reflow trace"
        accessibilityTraits = .staticText
        accessibilityValue = "{\"format\":\"duo-scroll-reflow-v2\",\"state\":\"idle\"}"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func begin(generation: Int, from: String, to: String) {
        publish([
            "format": "duo-scroll-reflow-v2", "state": "running",
            "generation": generation, "from": from, "to": to,
        ])
    }

    func finish(_ report: [String: Any]) {
        var settled = report
        settled["state"] = "complete"
        publish(settled)
    }

    private func publish(_ report: [String: Any]) {
        let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        accessibilityValue = data.flatMap { String(data: $0, encoding: .utf8) }
    }
}
#endif
#endif
