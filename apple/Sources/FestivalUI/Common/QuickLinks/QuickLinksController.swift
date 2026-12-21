import SwiftUI
import Observation
import FestivalCore

// MARK: - Controller

/// Page-owned state for one page's quick links ("Jump to Section").
///
/// A page creates one with `@State`, hands it to both `.quickLinks(_:title:sections:)`
/// on its scroll view and `QuickLinksToolbarItem(_:)` in its toolbar, and tags each
/// anchor view with `.quickLinkSection(…)`. Frames are observation-ignored so
/// scrolling only invalidates views when the *active section* changes.
@MainActor
@Observable
public final class QuickLinksController {
    // MARK: Published state

    /// Menu, sheet and rotor title (web `PageQuickLinksConfig.title`).
    public internal(set) var title: String = "Quick Links"
    /// Display-ordered sections currently offered.
    public internal(set) var sections: [QuickLinkSection] = []
    /// Section highlighted in the menu and announced as the button's value.
    public private(set) var activeID: String?
    /// Increments on every jump; drives the scroll request and selection haptic.
    public private(set) var jumpSerial = 0
    /// Target of the latest jump request.
    public private(set) var jumpTarget: String?

    // MARK: Geometry (not observed)

    @ObservationIgnored private var tracker = QuickLinkTracker()
    @ObservationIgnored private var frames: [String: QuickLinkFrame] = [:]
    @ObservationIgnored private var viewportHeight: Double = 0
    @ObservationIgnored var activationOffset: Double = QuickLinks.defaultActivationOffset
    @ObservationIgnored private var explicitSections: [QuickLinkSection]?
    @ObservationIgnored private var discoveredSections: [QuickLinkSection] = []
    /// Deferred application of an empty discovery (see ``discover(_:)``).
    @ObservationIgnored private var pendingEmptyDiscovery: Task<Void, Never>?

    /// Create an empty controller; the `.quickLinks` modifier fills it in.
    public init() {}

    // MARK: Derived

    /// Whether the page should show its "Jump to Section" entry point.
    public var isAvailable: Bool { QuickLinks.isAvailable(sectionCount: sections.count) }

    /// The active section, if any.
    public var activeSection: QuickLinkSection? {
        sections.first { $0.id == activeID }
    }

    // MARK: Jumping

    /// Request an animated jump to a section. The `.quickLinks` modifier performs the
    /// scroll (instantly under Reduce Motion) and calls back when it lands.
    ///
    /// - Parameter id: Target section id; ignored when the page does not offer it.
    public func jump(to id: String) {
        guard sections.contains(where: { $0.id == id }) else { return }
        tracker.beginJump(to: id)
        jumpTarget = id
        jumpSerial += 1
        publishActive()
    }

    /// Mark the in-flight jump as landed.
    func jumpDidSettle() {
        tracker.settle(
            sections: sections, frames: frames,
            viewportHeight: viewportHeight, activationOffset: activationOffset
        )
        publishActive()
    }

    // MARK: Inputs from the view layer

    /// Update the page-declared title and sections.
    ///
    /// - Parameters:
    ///   - title: Menu title.
    ///   - explicit: Page-declared sections, or `nil` to use discovered ones.
    func configure(title: String, explicit: [QuickLinkSection]?) {
        if self.title != title { self.title = title }
        explicitSections = explicit
        resolveSections()
    }

    /// Replace the sections reported by `.quickLinkSection` views in tree order.
    ///
    /// - Parameter discovered: Discovered sections.
    func discover(_ discovered: [QuickLinkSection]) {
        pendingEmptyDiscovery?.cancel()
        pendingEmptyDiscovery = nil
        // Every section vanishing at once is usually the page being torn down (its scroll
        // view left the tree, e.g. a pop). Publishing that immediately emptied the toolbar
        // menu mid-transition, a structural toolbar change the iPhone Duo rail animated.
        // Defer it: a popped page is gone before it applies; a page whose sections really
        // disappeared still loses its menu a moment later.
        if discovered.isEmpty && !discoveredSections.isEmpty {
            pendingEmptyDiscovery = Task { [weak self] in
                try? await Task.sleep(for: Self.emptyDiscoveryDelay)
                guard !Task.isCancelled, let self else { return }
                self.pendingEmptyDiscovery = nil
                self.discoveredSections = []
                self.resolveSections()
            }
            return
        }
        discoveredSections = discovered
        resolveSections()
    }

    /// How long an all-sections-gone discovery waits (longer than a push/pop transition).
    static let emptyDiscoveryDelay: Duration = .milliseconds(700)

    /// Wait for a deferred empty discovery to apply or be cancelled (tests).
    func settleDeferredDiscovery() async {
        await pendingEmptyDiscovery?.value
    }

    /// Record one section's viewport-relative frame, or `nil` when it leaves the tree.
    ///
    /// A section leaving must recompute the active section (a Quick Links jump past a
    /// lazily unloaded section settles on it), so `nil` refreshes like any report.
    ///
    /// - Parameters:
    ///   - id: Section id.
    ///   - frame: New frame, or `nil` to forget it.
    func report(_ id: String, frame: QuickLinkFrame?) {
        guard frames[id] != frame else { return }
        frames[id] = frame
        refresh()
    }

    /// Record the viewport height and every section's content-space frame in one pass,
    /// recomputing the active section at most once per scroll frame.
    ///
    /// - Parameters:
    ///   - height: Visible viewport height in points.
    ///   - offsetY: Current scroll view `contentOffset.y`.
    ///   - topInset: Top obstruction inset in viewport coordinates.
    ///   - contentFrames: Section content-space geometry; entries with `height <= 0` clear that id.
    func reportBatch(
        viewportHeight height: Double,
        offsetY: Double,
        topInset: Double,
        contentFrames: [(id: String, minY: Double, height: Double)]
    ) {
        var changed = false
        if height > 0, viewportHeight != height {
            viewportHeight = height
            changed = true
        }
        let origin = offsetY + topInset
        for entry in contentFrames {
            if entry.height > 0 {
                let minY = entry.minY - origin
                let next = QuickLinkFrame(minY: minY, maxY: minY + entry.height)
                if frames[entry.id] != next {
                    frames[entry.id] = next
                    changed = true
                }
            } else if frames[entry.id] != nil {
                frames[entry.id] = nil
                changed = true
            }
        }
        if changed { refresh() }
    }

    /// Record the height of the scroll view's visible region.
    ///
    /// - Parameter height: Visible height in points.
    func reportViewport(height: Double) {
        // A collapsing (zero) viewport is teardown, not a real layout; ignore it.
        guard height > 0, viewportHeight != height else { return }
        viewportHeight = height
        refresh()
    }

    /// The most recently reported frame for a section, if any.
    ///
    /// Used by `QuickLinksContainerModifier.correctAndSettle` to poll a jump
    /// target's geometry until it stops changing before calling
    /// `jumpDidSettle()`, instead of guessing a fixed delay.
    ///
    /// - Parameter id: Section id.
    /// - Returns: The last frame `report(_:frame:)` recorded, or `nil`.
    func currentFrame(for id: String) -> QuickLinkFrame? { frames[id] }

    /// Scroll anchor that lands a section `activationOffset` points below the visible
    /// top (``QuickLinks/landingAnchorY(inset:viewportHeight:sectionHeight:)``).
    ///
    /// - Parameter id: Section id.
    /// - Returns: The anchor, or `.top` while the section or viewport is unmeasured
    ///   (a lazy container has not built it yet).
    func landingAnchor(for id: String) -> UnitPoint {
        guard let frame = frames[id], let y = QuickLinks.landingAnchorY(
            inset: activationOffset, viewportHeight: viewportHeight,
            sectionHeight: frame.maxY - frame.minY
        ) else { return .top }
        return UnitPoint(x: 0, y: y)
    }

    /// Whether a section's top sits on its landing line, within a point.
    ///
    /// - Parameter id: Section id.
    /// - Returns: `false` when the section is unmeasured or elsewhere.
    func isLanded(_ id: String) -> Bool {
        guard let frame = frames[id] else { return false }
        return abs(frame.minY - activationOffset) <= 1
    }

    // MARK: Private

    private func resolveSections() {
        let resolved = QuickLinks.ordered(explicit: explicitSections, discovered: discoveredSections)
        if resolved != sections {
            sections = resolved
            if !frames.isEmpty {
                let valid = Set(resolved.map(\.id))
                frames = frames.filter { valid.contains($0.key) }
            }
        }
        refresh()
    }

    private func refresh() {
        tracker.update(
            sections: sections, frames: frames,
            viewportHeight: viewportHeight, activationOffset: activationOffset
        )
        publishActive()
    }

    private func publishActive() {
        if activeID != tracker.activeID { activeID = tracker.activeID }
    }
}
