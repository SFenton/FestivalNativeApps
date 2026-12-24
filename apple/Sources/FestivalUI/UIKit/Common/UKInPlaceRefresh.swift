#if os(iOS)
import FestivalCore
import UIKit

// MARK: - In-place refresh

/// Shared UIKit policy for silent publication updates.
@MainActor
enum UKInPlaceRefresh {
    private(set) static var isReconcilingInPlace = false

    /// Defers while a reader is interacting, otherwise resolves native motion settings.
    static func motion(
        for scroller: UIScrollView?, isUserInteracting: Bool,
        reason: InPlaceRefreshReason, hasLoadedContent: Bool
    ) -> UKInPlaceRefreshMotionResult {
        if isUserInteracting || scroller?.ukScrollReflowIsActive == true
            || scroller?.isTracking == true || scroller?.isDragging == true
            || scroller?.isDecelerating == true || scroller?.refreshControl?.isRefreshing == true {
            return .deferred
        }
        let motion = InPlaceRefreshMotion.resolve(
            reason: reason, hasLoadedContent: hasLoadedContent, reduceMotion: UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground, keepFades: DebugAnimationOverride.keepFades,
            fadeInEnabled: UKFadeIn.isEnabled
        )
        return motion.animatesDifferences ? .animated(motion) : .instant(motion)
    }

    /// Marks only a real reconciliation, never a scroll-driven cell reuse.
    static func reconcile(_ changes: () -> Void) {
        let previous = isReconcilingInPlace
        isReconcilingInPlace = true
        defer { isReconcilingInPlace = previous }
        changes()
    }

    /// Keeps tabular width templates equal when same-width numeric values change.
    static func numericTemplate(_ label: String?) -> String? {
        label.map { value in
            let zero = 0.formatted()
            return value.map { $0.isNumber ? zero : String($0) }.joined()
        }
    }

    /// Returns the index path of the collection cell currently focused by VoiceOver, if any.
    static func focusedIndexPath(in collectionView: UICollectionView) -> IndexPath? {
        guard UKAccessibility.isVoiceOverRunning(),
              let focused = UKAccessibility.focusedVoiceOverElement() as? UIView,
              focused.isDescendant(of: collectionView) else { return nil }
        var cursor: UIView? = focused
        while let view = cursor, view !== collectionView {
            if let cell = view as? UICollectionViewCell {
                return collectionView.indexPath(for: cell)
            }
            cursor = view.superview
        }
        return nil
    }

    /// Moves VoiceOver focus to the nearest surviving sibling when a focused item was deleted.
    static func postFocusFallbackIfDeleted<ID: Hashable>(
        focus: ID?, old: [ID], new: [ID],
        viewForItem: (ID) -> UIView?,
        emptyFallbackView: (() -> UIView?)? = nil,
        post: (UIView) -> Void = { UKAccessibility.post(.layoutChanged, argument: $0) }
    ) {
        guard UKAccessibility.isVoiceOverRunning(), let focus, !new.contains(focus) else { return }
        if let sibling = nearestSibling(to: focus, old: old, new: new), let view = viewForItem(sibling) {
            post(view)
        } else if let fallback = emptyFallbackView?() {
            post(fallback)
        }
    }

    /// The nearest surviving logical sibling, preferring the next one on a tie.
    static func nearestSibling<ID: Hashable>(to focus: ID, old: [ID], new: [ID]) -> ID? {
        guard let index = old.firstIndex(of: focus) else { return new.first }
        let surviving = Set(new)
        let after = old.dropFirst(index + 1).first(where: { surviving.contains($0) })
        let before = old.prefix(index).reversed().first(where: { surviving.contains($0) })
        if let after, let before, let ai = old.firstIndex(of: after), let bi = old.firstIndex(of: before) {
            return (ai - index) <= (index - bi) ? after : before
        }
        return after ?? before
    }
}

/// Crossfades mutable values without replacing artwork or card chrome.
@MainActor
enum UKInPlaceValueUpdater {
    static func crossfade(_ view: UIView, motion: InPlaceRefreshMotion, changes: @escaping () -> Void) {
        guard motion.crossfadeDuration > 0 else { changes(); return }
        UIView.transition(with: view, duration: motion.crossfadeDuration,
                          options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState],
                          animations: changes)
    }
}

/// Coalesces independently keyed refresh work until the reader's scroller settles.
@MainActor
final class UKInPlaceRefreshGate {
    private weak var scrollView: UIScrollView?
    private(set) var isUserInteracting = false
    private var pendingOrder: [AnyHashable] = []
    private var pendingWork: [AnyHashable: () -> Void] = [:]
    private var drainTask: Task<Void, Never>?
    private var drainGeneration = 0

    /// Attaches the scroller whose native interaction flags govern deferral.
    func attach(to scrollView: UIScrollView) { self.scrollView = scrollView }

    /// Whether a reader interaction or reflow currently prevents adoption.
    var isDeferring: Bool {
        UKInPlaceRefresh.motion(for: scrollView, isUserInteracting: isUserInteracting,
                                reason: .backgroundSync, hasLoadedContent: true) == .deferred
    }

    private func cancelDrain() {
        drainGeneration &+= 1
        drainTask?.cancel()
        drainTask = nil
    }

    /// Records an explicit gesture, flushing when it ends and native flags permit.
    func setUserInteracting(_ interacting: Bool) {
        isUserInteracting = interacting
        if interacting {
            cancelDrain()
        } else {
            flush()
            if !pendingWork.isEmpty { scheduleDrainIfNeeded() }
        }
    }

    /// Runs immediately or replaces pending work for a key without changing its order.
    func perform(_ key: AnyHashable, _ work: @escaping () -> Void) {
        if !isDeferring {
            if pendingWork.isEmpty { work(); return }
            if pendingWork[key] == nil { pendingOrder.append(key) }
            pendingWork[key] = work
            flush()
            return
        }
        if pendingWork[key] == nil { pendingOrder.append(key) }
        pendingWork[key] = work
        if !isUserInteracting { scheduleDrainIfNeeded() }
    }

    /// Runs queued work in insertion order after interaction flags have cleared.
    func flush() {
        guard !pendingWork.isEmpty else { return }
        if isDeferring {
            if !isUserInteracting { scheduleDrainIfNeeded() }
            return
        }
        cancelDrain()
        let order = pendingOrder, work = pendingWork
        pendingOrder.removeAll(); pendingWork.removeAll()
        for key in order { work[key]?() }
    }

    private func scheduleDrainIfNeeded() {
        guard drainTask == nil, !pendingWork.isEmpty, !isUserInteracting else { return }
        drainGeneration &+= 1
        let generation = drainGeneration
        drainTask = Task { @MainActor [weak self] in
            await Task.yield()
            for _ in 0..<40 {
                guard !Task.isCancelled, let self, self.drainGeneration == generation,
                      !self.isUserInteracting, !self.pendingWork.isEmpty else { break }
                if !self.isDeferring {
                    self.drainTask = nil
                    self.flush()
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            if let self, self.drainGeneration == generation { self.drainTask = nil }
        }
    }

    /// Cancels only one key, leaving unrelated cards queued.
    func cancel(key: AnyHashable) {
        pendingWork.removeValue(forKey: key)
        pendingOrder.removeAll { $0 == key }
        if pendingWork.isEmpty { cancelDrain() }
    }

    /// Cancels all queued work.
    func cancel() {
        pendingOrder.removeAll(); pendingWork.removeAll()
        cancelDrain()
    }
}

/// Applies diffable snapshots and flushes the newest deferred snapshot when a gesture settles.
@MainActor
final class UKDiffableRefreshCoordinator<Section: Hashable & Sendable, Item: Hashable & Sendable, ID: Hashable & Sendable> {
    typealias Snapshot = NSDiffableDataSourceSnapshot<Section, Item>
    private var pending: (() -> Void)?
    private var settleObserver: NSObjectProtocol?
    private var accessibilityPost: (UIView) -> Void = { UKAccessibility.post(.layoutChanged, argument: $0) }

    init(accessibilityPost: ((UIView) -> Void)? = nil) {
        if let accessibilityPost { self.accessibilityPost = accessibilityPost }
    }

    /// Registers a native scroll-reflow completion without retaining the owner.
    func observeSettle(_ scroller: UIScrollView) {
        settleObserver = scroller.ukScrollReflowOnSettle { [weak self] in self?.scrollInteractionDidSettle() }
    }

    /// Flushes only the newest queued update.
    func scrollInteractionDidSettle() {
        let action = pending
        pending = nil
        action?()
    }

    /// Applies logical IDs without rebuilding the collection or changing unrelated cells.
    func apply(
        _ snapshot: Snapshot, to dataSource: UICollectionViewDiffableDataSource<Section, Item>,
        collectionView: UICollectionView, old: [ID], new: [ID], visible: [ID], anchor: ID?,
        changedItems: [Item], structurallyReplacedItems: [Item] = [], reason: InPlaceRefreshReason,
        isUserInteracting: Bool = false, anchorY: @escaping (ID) -> CGFloat?,
        focus: ID? = nil, focusView: @escaping (ID) -> UIView? = { _ in nil },
        emptyFallbackView: (() -> UIView?)? = nil,
        captureVisible: (() -> [ID])? = nil,
        captureAnchor: (() -> ID?)? = nil,
        captureFocus: (() -> ID?)? = nil,
        willApply: (() -> Void)? = nil,
        onApplied: (() -> Void)? = nil
    ) {
        let motion = UKInPlaceRefresh.motion(for: collectionView, isUserInteracting: isUserInteracting,
                                            reason: reason, hasLoadedContent: true)
        if case .deferred = motion {
            pending = { [weak self] in
                guard let self else { return }
                let freshVisible = captureVisible?() ?? visible
                let freshAnchor = captureAnchor != nil ? captureAnchor?() : (captureVisible != nil ? freshVisible.first : anchor)
                let freshFocus = captureFocus != nil ? captureFocus?() : focus
                self.apply(snapshot, to: dataSource, collectionView: collectionView, old: old, new: new,
                           visible: freshVisible, anchor: freshAnchor, changedItems: changedItems,
                           structurallyReplacedItems: structurallyReplacedItems, reason: reason,
                           isUserInteracting: false, anchorY: anchorY, focus: freshFocus, focusView: focusView,
                           emptyFallbackView: emptyFallbackView, captureVisible: captureVisible,
                           captureAnchor: captureAnchor, captureFocus: captureFocus,
                           willApply: willApply, onApplied: onApplied)
            }
            return
        }
        pending = nil
        willApply?()
        applyNow(snapshot, to: dataSource, collectionView: collectionView, old: old, new: new,
                 visible: visible, anchor: anchor, changedItems: changedItems,
                 structurallyReplacedItems: structurallyReplacedItems, reason: reason,
                 motion: motion, anchorY: anchorY, focus: focus, focusView: focusView,
                 emptyFallbackView: emptyFallbackView, onApplied: onApplied)
    }

    private func applyNow(
        _ snapshot: Snapshot, to dataSource: UICollectionViewDiffableDataSource<Section, Item>,
        collectionView: UICollectionView, old: [ID], new: [ID], visible: [ID], anchor: ID?,
        changedItems: [Item], structurallyReplacedItems: [Item], reason: InPlaceRefreshReason,
        motion: UKInPlaceRefreshMotionResult, anchorY: (ID) -> CGFloat?,
        focus: ID?, focusView: (ID) -> UIView?,
        emptyFallbackView: (() -> UIView?)?,
        onApplied: (() -> Void)?
    ) {
        let plan = InPlaceDiffPlan(old: old, new: new, visible: visible, anchor: anchor,
                                   reconfigured: [])
        let captured = plan.survivingAnchor.flatMap(anchorY)
        let inset = collectionView.adjustedContentInset.top
        let preMinOffset = -inset
        let wasAtTop = collectionView.contentOffset.y <= preMinOffset + 0.5
        var next = snapshot
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        next.reconfigureItems(changedItems.filter { existing.contains($0) })
        if !structurallyReplacedItems.isEmpty { next.reloadItems(structurallyReplacedItems) }
        if reason == .userIntentChange { collectionView.ukScrollReflowIntentDidChange() }
        UKInPlaceRefresh.reconcile {
            let animated: Bool
            if case .animated = motion { animated = plan.animatesStructure && !UKAccessibility.isVoiceOverRunning() }
            else { animated = false }
            if animated {
                dataSource.apply(next, animatingDifferences: true)
            } else {
                UIView.performWithoutAnimation {
                    dataSource.apply(next, animatingDifferences: false)
                    collectionView.layoutIfNeeded()
                    if let id = plan.survivingAnchor, let captured, let current = anchorY(id) {
                        let postMinOffset = -collectionView.adjustedContentInset.top
                        let postMaxOffset = max(
                            postMinOffset,
                            collectionView.contentSize.height - collectionView.bounds.height
                                + collectionView.adjustedContentInset.bottom
                        )
                        let target = plan.clampedTargetOffset(
                            capturedViewportY: captured, currentViewportY: current,
                            currentOffset: collectionView.contentOffset.y,
                            minOffset: postMinOffset, maxOffset: postMaxOffset, wasAtTop: wasAtTop
                        )
                        if abs(target - collectionView.contentOffset.y) > 0.5 {
                            collectionView.contentOffset.y = target
                        }
                    }
                }
            }
        }
        onApplied?()
        UKInPlaceRefresh.postFocusFallbackIfDeleted(
            focus: focus, old: old, new: new,
            viewForItem: focusView,
            emptyFallbackView: emptyFallbackView,
            post: accessibilityPost
        )
    }

    /// The nearest surviving logical sibling, preferring the next one on a tie.
    static func nearestSibling(to focus: ID, old: [ID], new: [ID]) -> ID? {
        UKInPlaceRefresh.nearestSibling(to: focus, old: old, new: new)
    }
}

/// Reuses stack views by stable logical identity and updates them without replaying entrances.
@MainActor
final class UKInPlaceStackReconciler<ID: Hashable> {
    private var views: [ID: UIView] = [:]
    private var removing: [ID: UIView] = [:]

    /// The retained native view for an identity, if mounted.
    func view(for id: ID) -> UIView? { views[id] }

    /// Registers an existing host so a later refresh can reuse it.
    func remember(_ id: ID, view: UIView) { views[id] = view }

    /// Drops a retained identity so a structurally different view can take its place.
    func forget(_ id: ID) { views[id] = nil }

    /// Clears every retained view and pending removal animation when the container resets.
    func removeAll() {
        for view in removing.values {
            view.layer.removeAllAnimations()
            view.removeFromSuperview()
        }
        removing.removeAll()
        views.removeAll()
    }

    /// Updates, inserts and removes stable stack views without rebuilding survivors.
    func reconcile(
        _ ids: [ID], in stack: UIStackView, make: (ID) -> UIView,
        update: (ID, UIView) -> Void, motion: InPlaceRefreshMotion
    ) {
        let wanted = Set(ids)
        UKInPlaceRefresh.reconcile {
            for (id, view) in views where !wanted.contains(id) {
                if let prior = removing.removeValue(forKey: id), prior !== view {
                    prior.layer.removeAllAnimations()
                    stack.removeArrangedSubview(prior)
                    prior.removeFromSuperview()
                }
                if motion.animatesDifferences, view.superview != nil {
                    removing[id] = view
                    UIView.animate(withDuration: motion.layoutDuration, animations: { view.alpha = 0 }) { _ in
                        if self.removing[id] === view { self.removing[id] = nil }
                        if self.views[id] !== view {
                            stack.removeArrangedSubview(view)
                            view.removeFromSuperview()
                        }
                    }
                } else {
                    stack.removeArrangedSubview(view); view.removeFromSuperview()
                }
                views[id] = nil
            }
            for (index, id) in ids.enumerated() {
                if let fading = removing.removeValue(forKey: id), views[id] !== fading {
                    fading.layer.removeAllAnimations()
                    stack.removeArrangedSubview(fading)
                    fading.removeFromSuperview()
                }
                let view = views[id] ?? make(id)
                views[id] = view
                let new = view.superview == nil
                if new { stack.insertArrangedSubview(view, at: min(index, stack.arrangedSubviews.count)) }
                else if view.superview === stack, stack.arrangedSubviews.firstIndex(of: view) != index {
                    stack.removeArrangedSubview(view); stack.insertArrangedSubview(view, at: min(index, stack.arrangedSubviews.count))
                }
                if view.superview === stack { view.alpha = 1 }
                update(id, view)
                if new, motion.animatesDifferences { view.alpha = 0; UIView.animate(withDuration: motion.layoutDuration) { view.alpha = 1 } }
            }
        }
    }
}

/// Latest-wins, single-flight fetch; failure retains whatever is already rendered.
@MainActor
final class UKBackgroundRefresh<Token: Hashable> {
    private var task: Task<Void, Never>?
    private var latest: Token?
    private var generation = 0

    func refresh(_ token: Token, work: @escaping @MainActor () async -> Void) {
        guard latest != token else { return }
        latest = token
        task?.cancel()
        generation &+= 1
        let current = generation
        task = Task { @MainActor [weak self] in
            await work()
            if let self, self.generation == current { self.task = nil }
        }
    }

    @discardableResult
    func cancel() -> Bool {
        let wasRunning = task != nil
        generation &+= 1
        task?.cancel()
        task = nil
        latest = nil
        return wasRunning
    }
}

/// Observes only requested domains; offscreen observations wait for window attachment.
@MainActor
final class UKSyncRefreshObserver {
    private final class WindowAttachObserverView: UIView {
        var onAttach: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { onAttach?() }
        }
    }

    private let bag = UKObservationBag()
    private weak var view: UIView?
    private weak var windowObserver: WindowAttachObserverView?
    private var token: SyncRefreshToken?
    private var applied: SyncRefreshToken?
    private let refresh: () -> Bool
    private let gate: UKInPlaceRefreshGate?
    private var isCancelled = false

    init(session: FestivalSession, domains: [SyncRefreshDomain], view: UIView, gate: UKInPlaceRefreshGate? = nil, refresh: @escaping () -> Bool) {
        self.view = view
        self.refresh = refresh
        self.gate = gate
        let initial = session.syncToken(for: domains)
        self.token = initial
        self.applied = initial
        if !(view is UIStackView) {
            let observer = WindowAttachObserverView(frame: .zero)
            observer.isHidden = true
            observer.isUserInteractionEnabled = false
            observer.accessibilityElementsHidden = true
            observer.onAttach = { [weak self] in self?.flushIfNeeded() }
            view.addSubview(observer)
            windowObserver = observer
        }
        bag.observe(
            track: { [weak self] in self?.token = session.syncToken(for: domains) },
            apply: { [weak self] in self?.flushIfNeeded() }
        )
    }

    convenience init(session: FestivalSession, domains: [SyncRefreshDomain], view: UIView, gate: UKInPlaceRefreshGate? = nil, refresh: @escaping () -> Void) {
        self.init(session: session, domains: domains, view: view, gate: gate) {
            refresh()
            return true
        }
    }

    func viewWillAppear() { flushIfNeeded() }

    func viewDidAppear() { flushIfNeeded() }

    func flushIfNeeded() {
        guard !isCancelled, let window = view?.window, !window.isHidden, let token, applied != token else { return }
        if let gate, gate.isDeferring {
            gate.perform(ObjectIdentifier(self)) { [weak self] in self?.flushIfNeeded() }
            return
        }
        if refresh() { applied = token }
    }

    /// Marks an exact token already satisfied by the owner's own in-flight load, without
    /// discarding any newer external revision that arrives afterward.
    func markApplied(_ expected: SyncRefreshToken) {
        if token == nil { token = expected }
        applied = expected
    }

    /// Clears the applied token after an in-flight background refresh is cancelled before
    /// completion so the next flush retries the latest token.
    func invalidateApplied() {
        applied = nil
    }

    func cancel() {
        isCancelled = true
        gate?.cancel(key: ObjectIdentifier(self))
        bag.removeAll()
        windowObserver?.onAttach = nil
        windowObserver?.removeFromSuperview()
        windowObserver = nil
    }
}
#endif
