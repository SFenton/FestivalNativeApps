#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Registry

/// The Quick Links of the page on screen, for the menu bar's Next / Previous Section.
@MainActor
final class UKQuickLinksRegistry {
    /// The window-wide registry.
    static let shared = UKQuickLinksRegistry()
    /// The front page's controller.
    weak var front: QuickLinksController?
}

// MARK: - Quick Links binding

/// Wires a page's ``QuickLinksController`` to its scroll view and bar: the UIKit
/// counterpart of the `.quickLinks(_:title:sections:)` container, `.quickLinkSection(…)`
/// anchors and ``QuickLinksToolbarItem``.
///
/// A page creates one with its controller, calls ``attach(to:rect:element:)``, forwards
/// `scrollViewDidScroll` to ``scrollViewDidScroll()``, calls ``didAppear()`` and
/// ``willDisappear()``, and lists ``tool`` among its ``UKPageToolsProviding/ukPageTools``.
/// Frames are measured against the scroll view's visible region below its bars, as the
/// SwiftUI container does, so the active section and landing line match.
@MainActor
final class UKQuickLinks {
    /// The page's controller.
    let controller: QuickLinksController
    private let title: String
    private let explicit: [QuickLinkSection]?
    private let activationOffset: Double
    private weak var scrollView: UIScrollView?
    private var rect: ((String) -> CGRect?)?
    private var element: ((String) -> NSObject?)?
    private var viewportTopInset: (() -> CGFloat)?
    private let observations = UKObservationBag()
    private var lastJump = 0
    private var lastJumpTarget: String?
    private struct ItemInput: Equatable {
        let isAvailable: Bool
        let title: String
        let activeTitle: String
    }
    private var lastItemInput: ItemInput?
    private var pendingItemInput: ItemInput?
    private var pendingJump: (serial: Int, target: String?)?
    private let feedback = UISelectionFeedbackGenerator()
    private var item: UIBarButtonItem?
    private var sheet: UKPageToolSheet?
    private var cachedContentFrames: [(id: String, minY: Double, height: Double)] = []
    private var cachedContentSize: CGSize = .zero
    private var cachedBoundsWidth: CGFloat = -1
    private var framesDirty = true
    private var lastScrollState: (offsetY: CGFloat, topInset: CGFloat, viewport: CGFloat)?
    #if DEBUG
    private(set) var debugMeasurePassCount = 0
    #endif
    /// Called when the tool appears, disappears or changes (the page then refreshes its bar).
    var onToolChange: (() -> Void)?
    /// Publishes active-section values to page-owned controls without rebuilding shell chrome.
    var onActiveSectionChange: (() -> Void)?

    /// Creates the binding.
    ///
    /// - Parameters:
    ///   - controller: Page-owned controller.
    ///   - title: Menu and rotor title.
    ///   - sections: Display-ordered sections (required for lazy lists), or nil to call
    ///     ``discover(_:)`` as anchors appear.
    ///   - activationOffset: Distance below the visible top where a section becomes active.
    init(
        controller: QuickLinksController, title: String, sections: [QuickLinkSection]? = nil,
        activationOffset: Double = QuickLinks.defaultActivationOffset
    ) {
        self.controller = controller
        self.title = title
        self.explicit = sections
        self.activationOffset = activationOffset
        controller.activationOffset = activationOffset
        controller.configure(title: title, explicit: sections)
        lastJump = controller.jumpSerial
        observations.observe(
            track: { [weak self] in
                guard let self else { return }
                self.pendingJump = (self.controller.jumpSerial, self.controller.jumpTarget)
            },
            apply: { [weak self] in self?.jumpRequested() }
        )
        observations.observe(
            track: { [weak self] in
                guard let self else { return }
                self.pendingItemInput = ItemInput(isAvailable: self.controller.isAvailable, title: self.controller.title,
                                                  activeTitle: self.controller.activeSection?.title ?? "")
            },
            apply: { [weak self] in
                guard let self, let input = self.pendingItemInput, input != self.lastItemInput else { return }
                self.lastItemInput = input
                self.rebuildItem()
            }
        )
    }

    /// Attaches the page's scroll view.
    ///
    /// - Parameters:
    ///   - scrollView: The scrolling surface.
    ///   - rect: A section's frame in the scroll view's content coordinates, or nil while
    ///     it is not laid out.
    ///   - element: A section's accessibility element for the VoiceOver rotor.
    ///   - viewportTopInset: Optional live obstruction line in scroll-view viewport coordinates.
    func attach(
        to scrollView: UIScrollView, rect: @escaping (String) -> CGRect?,
        element: ((String) -> NSObject?)? = nil,
        viewportTopInset: (() -> CGFloat)? = nil
    ) {
        self.scrollView = scrollView
        self.rect = rect
        self.element = element
        self.viewportTopInset = viewportTopInset
        framesDirty = true
        lastScrollState = nil
        scrollView.accessibilityCustomRotors = [rotor()]
        scrollViewDidScroll()
    }

    /// Replaces the sections discovered from the anchors on screen.
    ///
    /// - Parameter sections: Sections in page order.
    func discover(_ sections: [QuickLinkSection]) {
        framesDirty = true
        controller.discover(sections)
    }

    /// Marks cached section content-space frames dirty after a layout or content pass and
    /// re-reports the current scroll position.
    func invalidateSectionFrames() {
        framesDirty = true
        lastScrollState = nil
        scrollViewDidScroll()
    }

    /// The page's scroll view moved or resized: reports the viewport and each frame in one pass.
    func scrollViewDidScroll() {
        guard let scrollView, let rect else { return }
        let top = topInset(in: scrollView)
        let viewport = scrollView.bounds.height - top - scrollView.adjustedContentInset.bottom
        let offsetY = scrollView.contentOffset.y
        let sections = controller.sections
        let usesLiveFrames = (scrollView is UICollectionView) || (scrollView is UITableView)
        let contentSize = scrollView.contentSize
        let boundsWidth = scrollView.bounds.width
        let needsMeasure = usesLiveFrames
            || framesDirty
            || cachedContentSize != contentSize
            || cachedBoundsWidth != boundsWidth
            || !sectionIDsMatch(sections)
        if !needsMeasure,
           let last = lastScrollState,
           last.offsetY == offsetY,
           last.topInset == top,
           last.viewport == viewport {
            return
        }
        if needsMeasure {
            cachedContentFrames.removeAll(keepingCapacity: true)
            if cachedContentFrames.capacity < sections.count {
                cachedContentFrames.reserveCapacity(sections.count)
            }
            for section in sections {
                if let frame = rect(section.id), frame.height > 0 {
                    cachedContentFrames.append((id: section.id, minY: Double(frame.minY), height: Double(frame.height)))
                } else {
                    cachedContentFrames.append((id: section.id, minY: 0, height: 0))
                }
            }
            #if DEBUG
            debugMeasurePassCount += 1
            #endif
            if !usesLiveFrames {
                cachedContentSize = contentSize
                cachedBoundsWidth = boundsWidth
                framesDirty = false
            }
        }
        lastScrollState = (offsetY: offsetY, topInset: top, viewport: viewport)
        controller.reportBatch(
            viewportHeight: Double(viewport),
            offsetY: Double(offsetY),
            topInset: Double(top),
            contentFrames: cachedContentFrames
        )
    }

    /// The page appeared: it becomes the menu bar's Quick Links.
    func didAppear() {
        UKQuickLinksRegistry.shared.front = controller
        invalidateSectionFrames()
    }

    /// The page disappeared.
    func willDisappear() {
        if UKQuickLinksRegistry.shared.front === controller { UKQuickLinksRegistry.shared.front = nil }
    }

    private func sectionIDsMatch(_ sections: [QuickLinkSection]) -> Bool {
        guard cachedContentFrames.count == sections.count else { return false }
        for index in sections.indices where cachedContentFrames[index].id != sections[index].id {
            return false
        }
        return true
    }

    // MARK: Jumping

    private func jumpRequested() {
        guard let (serial, target) = pendingJump else { return }
        guard serial != lastJump || target != lastJumpTarget else { return }
        lastJump = serial
        lastJumpTarget = target
        guard let target else { return }
        scrollView?.ukScrollReflowIntentDidChange()
        feedback.selectionChanged()
        Task { @MainActor in await self.land(on: target, serial: serial) }
    }

    /// Scrolls the target onto the landing line, re-landing a lazily built target until its
    /// frame stops moving, then reports arrival (`correctAndSettle`).
    private func land(on target: String, serial: Int) async {
        var relandings = 0
        var last: QuickLinkFrame?
        var stable = 0
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            guard controller.jumpSerial == serial, let scrollView else { return }
            invalidateSectionFrames()
            let frame = controller.currentFrame(for: target)
            if frame == last, frame != nil { stable += 1 } else { stable = 0 }
            last = frame
            if let frame {
                let delta = frame.minY - controller.activationOffset
                if abs(delta) > 1, relandings < 4 {
                    relandings += 1
                    let minOffset = -scrollView.adjustedContentInset.top
                    let maxOffset = max(minOffset, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
                    let y = min(max(scrollView.contentOffset.y + CGFloat(delta), minOffset), maxOffset)
                    scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: y), animated: false)
                    stable = 0
                } else if stable >= 2 {
                    break
                }
            } else if let rect = rect?(target) {
                // Not measured yet: jump near it so a lazy list builds it.
                let y = max(-scrollView.adjustedContentInset.top, rect.minY - topInset(in: scrollView) - CGFloat(controller.activationOffset))
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: y), animated: false)
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard controller.jumpSerial == serial else { return }
        controller.jumpDidSettle()
    }

    /// The page's live obstruction line, or the adjusted inset when no page override exists.
    private func topInset(in scrollView: UIScrollView) -> CGFloat {
        if let proposed = viewportTopInset?(), proposed.isFinite {
            return max(0, proposed)
        }
        return scrollView.adjustedContentInset.top
    }

    // MARK: Tool

    /// The page tool while the page offers Quick Links (two or more sections), else nil.
    var tool: UKPageTool? {
        guard controller.isAvailable, let item else { return nil }
        return UKPageTool(
            order: PageToolOrder.quickLinks,
            item: item,
            sheet: sheet,
            verticalBarPlacement: .bottomRail,
            showsTitleInBottomRow: true
        )
    }

    private func rebuildItem() {
        let available = controller.isAvailable
        let menuTitle = controller.title
        let value = controller.activeSection?.title ?? ""
        let titleChanged = sheet?.title != menuTitle
        guard available else {
            if item != nil { item = nil; sheet = nil; onToolChange?() }
            return
        }
        if titleChanged || sheet == nil { sheet = UKPageToolSheet(title: menuTitle) { [weak self] in
            guard let self else { return [] }
            return self.controller.sections.map { section in
                UKPageToolChoice(
                    identifier: "fst.quick-links.item.\(section.id)",
                    title: String(repeating: "\u{2007}\u{2007}", count: section.depth) + section.title,
                    spokenTitle: section.accessibilityTitle, icon: section.icon,
                    isSelected: section.id == self.controller.activeID
                ) { [weak self] in self?.controller.jump(to: section.id) }
            }
        } }
        let created = item == nil
        let valueChanged = item?.accessibilityValue != value
        let bar = item ?? UKForwardedBarButtonItem(title: "Quick Links", image: UIImage(systemName: "list.bullet.indent"), target: nil, action: nil)
        if created {
            let choices = UIDeferredMenuElement.uncached { [weak self] complete in
                complete(self?.menuActions() ?? [])
            }
            bar.menu = UIMenu(children: [UIMenu(options: [.displayInline, .singleSelection], children: [choices])])
            bar.preferredMenuElementOrder = .fixed
            bar.tintColor = BrandUIColors.textPrimary
            bar.accessibilityLabel = "Quick Links"
            bar.accessibilityHint = "Jumps to a section of this page"
            bar.accessibilityIdentifier = "fst.quick-links.open"
            item = bar
        }
        if created || valueChanged {
            bar.accessibilityValue = value
        }
        if created || titleChanged { onToolChange?() }
        else if valueChanged { onActiveSectionChange?() }
    }

    /// Builds the native menu from the current sections and traits when UIKit opens it.
    func menuActions() -> [UIAction] {
        let traits = scrollView?.traitCollection ?? UITraitCollection.current
        let active = controller.activeID
        return controller.sections.map { section in
            let action = UIAction(
                title: section.accessibilityTitle, image: Self.menuImage(for: section.icon, traits: traits),
                identifier: nil, state: section.id == active ? .on : .off
            ) { [weak self] _ in self?.controller.jump(to: section.id) }
            action.accessibilityIdentifier = "fst.quick-links.item.\(section.id)"
            return action
        }
    }

    /// Returns the native menu glyph at the same visual weight as the SwiftUI chooser.
    ///
    /// - Parameters:
    ///   - icon: The section's decorative icon.
    ///   - traits: The current content-size traits.
    private static func menuImage(for icon: QuickLinkIcon?, traits: UITraitCollection) -> UIImage? {
        switch icon {
        case let .system(name):
            UIImage(systemName: name)
        case let .instrument(instrument):
            InstrumentIcon.menuPlatformImage(
                for: instrument, keyboard: false,
                side: UKPageToolMenuMetrics.scaled(QuickLinkLabel.instrumentIconBaseSide(.menu), traits: traits)
            )
        case nil:
            nil
        }
    }

    // MARK: Rotor

    private func rotor() -> UIAccessibilityCustomRotor {
        UIAccessibilityCustomRotor(name: controller.title) { [weak self] predicate in
            guard let self, let element = self.element else { return nil }
            let ids = self.controller.sections.map(\.id)
            guard !ids.isEmpty else { return nil }
            let forward = predicate.searchDirection == .next
            var index: Int?
            if let current = predicate.currentItem.targetElement as? NSObject,
               let known = ids.firstIndex(where: { element($0) === current }) {
                index = known + (forward ? 1 : -1)
            } else {
                index = forward ? 0 : ids.count - 1
            }
            guard let index, ids.indices.contains(index), let target = element(ids[index]) else { return nil }
            return UIAccessibilityCustomRotorItemResult(targetElement: target, targetRange: nil)
        }
    }
}
#endif
