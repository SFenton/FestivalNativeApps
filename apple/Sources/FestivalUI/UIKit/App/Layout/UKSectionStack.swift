#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import FentonAppleCore
import FentonUIKit
import UIKit

// MARK: - Rail transition

/// The native rail owner's lifetime and outgoing opacity for one split shape.
struct UKSplitRailTransition: Equatable {
    /// Which retained navigation item owns the system rail through the move.
    enum Owner: Equatable {
        case leading
        case trailing
        case automatic
    }

    /// The stable navigation item that stages the final rail plan.
    let owner: Owner
    /// Keep the current trailing navigation item attached through settlement.
    let retainsOutgoingOwner: Bool
    /// The trailing navigation layer's final opacity.
    let trailingAlpha: CGFloat

    /// Resolves the canonical split ownership transition.
    ///
    /// - Parameters:
    ///   - animated: Whether the shape change animates.
    ///   - hadTrailingPane: Whether the old shape installed a trailing owner.
    ///   - hasTrailingPane: Whether the destination shape keeps a trailing owner.
    ///   - currentOwner: The owner of an in-flight transition, or automatic.
    /// - Returns: Whether to retain the outgoing owner and its target opacity.
    static func resolve(
        animated: Bool, hadTrailingPane: Bool, hasTrailingPane: Bool,
        currentOwner: Owner = .automatic
    ) -> UKSplitRailTransition {
        let owner: Owner
        if animated, currentOwner != .automatic {
            owner = currentOwner
        } else if animated, !hadTrailingPane, hasTrailingPane {
            owner = .leading
        } else if animated, hadTrailingPane, !hasTrailingPane {
            owner = .trailing
        } else {
            owner = .automatic
        }
        return UKSplitRailTransition(
            owner: owner,
            retainsOutgoingOwner: animated && hadTrailingPane && !hasTrailingPane,
            trailingAlpha: hasTrailingPane ? 1 : 0
        )
    }
}

/// The leading navigation item's state displaced only while it owns the opening rail.
@MainActor
private struct UKNavigationBackSnapshot {
    let controller: UIViewController
    let leftBarButtonItem: UIBarButtonItem?
    let hidesBackButton: Bool
    let supplementsBack: Bool
}

// MARK: - Host

/// What a section stack asks of the shell that owns it.
@MainActor
protocol UKSectionStackHost: AnyObject {
    /// The window layout the shell last published.
    var stackLayout: DeviceLayout { get }
    /// The screen for a pushed route, created in the stack's section context.
    func stackMakeScreen(_ route: AppRoute, section: FestivalSection) -> UIViewController
    /// A page is about to show in one of the stack's navigation controllers.
    func stackWillShow(_ controller: UIViewController, in stack: UKSectionStack, navigation: UINavigationController)
    /// Installs the current stack's native item groups without publishing a navigation change.
    func refreshChrome(for stack: UKSectionStack)
    /// The stack's path changed through a system gesture, Back button or split reshape.
    func stackDidChangePath(_ stack: UKSectionStack)
    /// Returns from a cross-tab direct detail root back to the section that opened it.
    func stackReturn(_ stack: UKSectionStack, to origin: FestivalSection)
}

// MARK: - Section stack

/// One section's navigation: a leading `UINavigationController` holding the section root
/// and every page pushed on it, and, in a landscape regular window while a list page is on
/// top, an on-demand split with a second `UINavigationController` for the open item
/// (``OnDemandSplitPolicy``). The UIKit counterpart of `OnDemandSplitStack`.
///
/// The section's `[AppRoute]` ``path`` is the one source of truth: pushes, pops and
/// window changes edit it, and ``reshape(animated:)`` lays the page controllers out as
/// one pushed stack or as `list + detail`, reusing a controller whenever its route is
/// still on the path, so rotating, folding or resizing never loses the open item or
/// reloads a page.
@MainActor
final class UKSectionStack: FentonCoverSplitViewController, UINavigationControllerDelegate {
    /// The section this stack belongs to.
    let section: FestivalSection
    /// The section's canonical root screen, restored when the stack returns to `[]`.
    private let canonicalRoot: UIViewController
    /// The originating section when a cross-tab detail replaced this stack's root directly.
    private(set) var returnSection: FestivalSection?
    /// The leading (or only) navigation controller.
    let leading: UINavigationController = FentonNavigationController()
    /// The trailing controller allocated on the first real split. It survives one
    /// in-flight transition so rapid reversal keeps its route and native item owner,
    /// then releases with the detail at settlement.
    private var trailingNavigation: UINavigationController?
    /// The trailing pane's navigation controller while the split shows it.
    var trailing: UINavigationController? { trailingController as? UINavigationController }
    /// The shell.
    unowned let host: any UKSectionStackHost
    /// Pane geometry while the split is laid out, nil for one full-width stack.
    private(set) var geometry: OnDemandSplitPolicy.Geometry?
    private var appliedWindowState = OnDemandSplitPolicy.WindowState(measured: false, allowsSplit: false)
    private var appliedWindowGeometry: OnDemandSplitPolicy.Geometry?
    private var windowChangePending = false
    private var cut: OnDemandSplitPolicy.Cut?
    private var placeholder: UIViewController?
    private var applyingPath = false
    private enum Pane: Hashable {
        case leading, trailing
    }
    private var paneCorrection: [Pane: (left: CGFloat, right: CGFloat)] = [:]
    private var accessibilityObserver: UKAccessibilityObserver?
    private var animatingPaneChange = false
    private var transitionRailOwner: UKSplitRailTransition.Owner = .automatic
    private var paneAnimationGeneration = 0
    private var transitionBackSnapshot: UKNavigationBackSnapshot?
    private weak var suppressedListBackPage: UIViewController?
    #if DEBUG
    private var paneAnimationTrace: UKSplitAnimationTraceView?
    #endif
    /// Called when the trailing pane opens or closes (Escape and the menu bar's Close).
    var onSplitOpenChanged: ((Bool) -> Void)?
    private var reportedOpen = false
    /// Moves VoiceOver to the open item's title when the trailing pane opens.
    private let paneFocusAnchor = AccessibilityFocusAnchor.AnchorView()
    private var paneFocusToken = 0
    /// The whole band between the panes (the fold in book pose, the 1 pt midpoint when flat),
    /// clear and silent, carrying the band's automation identifier as the SwiftUI
    /// `SplitDivider` did. The Fenton divider is only the centred hairline, never the fold.
    private let band = UIView()

    /// Creates a stack.
    ///
    /// - Parameters:
    ///   - section: The root section.
    ///   - root: The section's root screen.
    ///   - host: The shell.
    init(section: FestivalSection, root: UIViewController, host: any UKSectionStackHost) {
        self.section = section
        canonicalRoot = root
        self.host = host
        super.init(leading: leading)
        configure(leading)
        leading.setViewControllers([root], animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func configure(_ navigation: UINavigationController) {
        navigation.delegate = self
        navigation.navigationBar.prefersLargeTitles = true
        navigation.view.backgroundColor = .clear
        navigation.isNavigationBarHidden = false
    }

    /// Allocates the trailing stack only when a real split will show content.
    private func makeTrailingNavigation() -> UINavigationController {
        if let trailingNavigation { return trailingNavigation }
        let navigation = FentonNavigationController()
        configure(navigation)
        navigation.view.accessibilityIdentifier = "fst.split.trailing"
        trailingNavigation = navigation
        return navigation
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        band.accessibilityIdentifier = "fst.split.divider"
        band.isUserInteractionEnabled = false
        band.isAccessibilityElement = false
        band.backgroundColor = .clear
        band.isHidden = true
        view.addSubview(band)
        accessibilityObserver = UKAccessibilityObserver { [weak self] in self?.view.setNeedsLayout() }
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (self: UKSectionStack, _) in
            self.view.setNeedsLayout()
        }
        #if DEBUG
        if let trace = UKSplitAnimationTraceView.makeIfEnabled() {
            paneAnimationTrace = trace
            trace.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            view.addSubview(trace)
        }
        #endif
    }

    // MARK: Path

    /// The section root screen.
    var root: UIViewController? { leading.viewControllers.first }

    /// The routes on the stack, leading pane first.
    var path: [AppRoute] {
        let detail = geometry == nil ? [] : trailing?.viewControllers.compactMap(\.ukRoute) ?? []
        return leading.viewControllers.compactMap(\.ukRoute) + detail
    }

    /// The page on top of the stack, if any.
    var topRoute: AppRoute? { path.last }

    /// Whether the stack is currently applying a programmatic path reshape.
    var isApplyingPath: Bool { applyingPath }

    /// Whether the stack is showing only its active root screen, with no Back action.
    var isAtRoot: Bool {
        leading.viewControllers.count <= 1 && !isDetailOpen && returnSection == nil
    }

    /// Replaces the path, reshaping the panes.
    ///
    /// - Parameters:
    ///   - newPath: The routes above the root.
    ///   - animated: Whether the change animates.
    func setPath(_ newPath: [AppRoute], animated: Bool) {
        returnSection = nil
        reshape(path: newPath, animated: animated)
    }

    /// Replaces the stack's root directly with `route` (without mounting the canonical
    /// root as an intermediary) and remembers `origin` so Back returns there.
    ///
    /// - Parameters:
    ///   - route: The detail route to place at index 0.
    ///   - origin: The section that opened `route`.
    func replaceRoot(with route: AppRoute, returningTo origin: FestivalSection) {
        returnSection = origin
        reshape(path: [route], animated: false)
    }

    /// Pushes a route on the path (a detail route of a list page on top opens beside it).
    ///
    /// - Parameter route: The page to show.
    func push(_ route: AppRoute) {
        if geometry != nil || splitIsPossible {
            reshape(path: path + [route], animated: true)
        } else {
            leading.pushViewController(host.stackMakeScreen(route, section: section), animated: true)
            host.stackDidChangePath(self)
        }
    }

    /// Opens a list row's detail: replaces an open item beside the list, else pushes.
    ///
    /// - Parameter route: The detail route.
    func select(_ route: AppRoute) {
        if geometry != nil {
            reshape(path: OnDemandSplitPolicy.path(selecting: route, in: path, section: section), animated: true)
        } else {
            push(route)
        }
    }

    /// Pops the top page (closing the open item first in a split, or returning to the
    /// originating tab from a cross-tab direct detail root).
    func pop() {
        if leading.viewControllers.count <= 1 && !isDetailOpen {
            if let origin = returnSection { host.stackReturn(self, to: origin) }
            return
        }
        var current = path
        guard !current.isEmpty else { return }
        current.removeLast()
        reshape(path: current, animated: true)
    }

    /// Replaces the top page.
    ///
    /// - Parameter route: The page to show instead.
    func replaceTop(with route: AppRoute) {
        var current = path
        guard !current.isEmpty else { return push(route) }
        current[current.count - 1] = route
        reshape(path: current, animated: false)
    }

    /// Pops to the section root.
    func popToRoot(animated: Bool) {
        returnSection = nil
        reshape(path: [], animated: animated)
    }

    /// Closes the open item beside the list page (Escape, the Close button).
    ///
    /// - Returns: Whether an item was open.
    @discardableResult
    func closeDetail() -> Bool {
        guard let list = OnDemandSplitPolicy.pathClosingDetail(path, section: section) else { return false }
        reshape(path: list, animated: true)
        return true
    }

    /// The selection associated with the trailing pane, even when a profile covers it.
    var openDetailRoute: AppRoute? { geometry == nil ? nil : cut?.selection }

    /// Whether the trailing pane shows an open item.
    var isDetailOpen: Bool { openDetailRoute != nil }

    /// Whether a side-by-side split is visibly mounted on screen (an open detail route or
    /// Settings' placeholder beside the leading pane, and not covered by a full-width profile).
    var isSplitVisible: Bool {
        geometry != nil && trailing != nil && cut?.cover != .overSplit
    }

    /// Whether the trailing pane is only sliding out: the list page already has the full width.
    var isClosingPane: Bool { trailing != nil && !isDetailOpen && placeholder == nil }

    /// The list page's scroller, when it keeps the reader's place around an open detail.
    private var leadingScroller: UKControlScrollView? {
        leading.topViewController?.contentScrollView(for: .top) as? UKControlScrollView
    }

    /// The one native navigation item that can own the system display-edge rail.
    var chromeOwner: UIViewController? {
        if transitionRailOwner == .leading { return leading.topViewController }
        if transitionRailOwner == .trailing, let page = trailingNavigation?.topViewController { return page }
        if geometry != nil, let page = trailing?.topViewController { return page }
        return leading.topViewController
    }

    /// The visible pages whose contextual tools belong in the shared page-action group.
    var chromePages: [UIViewController] {
        if transitionRailOwner == .trailing && geometry == nil {
            return leading.topViewController.map { [$0] } ?? []
        }
        if cut?.cover == .overSplit {
            return trailing?.topViewController.map { [$0] } ?? []
        }
        var pages = leading.topViewController.map { [$0] } ?? []
        if geometry != nil, let page = trailing?.topViewController { pages.append(page) }
        return pages
    }

    /// Every currently owned navigation item, including the outgoing split owner while
    /// the close transition keeps it on screen.
    var chromeManagedPages: [UIViewController] {
        let candidates = [leading.topViewController, trailing?.topViewController].compactMap { $0 }
        return candidates.reduce(into: []) { pages, page in
            if !pages.contains(where: { $0 === page }) { pages.append(page) }
        }
    }

    /// Removes shell chrome from every managed page except the current owner.
    ///
    /// A reshape can keep the owner identity while changing which panes are visible.
    ///
    /// - Parameter owner: The page that keeps the window's chrome.
    func clearChrome(except owner: UIViewController) {
        for page in chromeManagedPages where page !== owner {
            UKRootChrome.clear(on: page)
        }
    }

    /// The page that owns window-level drawer and notification policy in the current shape.
    var chromeWindowPage: UIViewController? {
        if transitionRailOwner != .automatic { return leading.topViewController }
        return cut?.cover == .overSplit ? trailing?.topViewController : leading.topViewController
    }

    /// Whether the root section's drawer, rather than a pushed page's Back, belongs on
    /// the shared chrome.
    var chromeShowsDrawer: Bool {
        transitionRailOwner == .automatic && !isDetailOpen
            && cut?.cover != .overSplit && chromeWindowPage === root
            && returnSection == nil
    }

    /// Both side-by-side panes can contribute items to the shared header.
    var showsSideBySidePages: Bool {
        geometry != nil && trailing != nil && cut?.cover != .overSplit
    }

    /// Whether a controller belongs to either retained navigation stack, including a
    /// closed trailing pane awaiting reuse.
    func owns(_ controller: UIViewController) -> Bool {
        leading.viewControllers.contains(where: { $0 === controller })
            || trailingNavigation?.viewControllers.contains(where: { $0 === controller }) == true
    }

    /// Whether an actual split has allocated and retained a trailing navigation resource.
    var hasTrailingNavigationResource: Bool { trailingNavigation != nil }

    // MARK: Shape

    private var rightToLeft: Bool { view.effectiveUserInterfaceLayoutDirection == .rightToLeft }

    /// The panes the window allows now, whatever page is on top.
    private var windowGeometry: OnDemandSplitPolicy.Geometry? {
        guard view.window != nil, view.bounds.width > 0 else { return nil }
        let frame = view.convert(view.bounds, to: nil)
        return OnDemandSplitPolicy.geometry(OnDemandSplitPolicy.uikitContext(
            layout: host.stackLayout, container: OnDemandSplitPolicy.horizontalSpan(of: frame),
            rightToLeft: rightToLeft
        ))
    }

    private var splitIsPossible: Bool { appliedWindowGeometry != nil }

    /// Recomputes the pane shape for the current window and path.
    ///
    /// - Parameters:
    ///   - path: The path to show; nil keeps the current one.
    ///   - animated: Whether the panes animate.
    func reshape(path newPath: [AppRoute]? = nil, animated: Bool) {
        guard !applyingPath else { return }
        applyingPath = true
        defer { applyingPath = false }
        let target = newPath ?? path
        var pool = leading.viewControllers.filter { $0.ukRoute != nil }
            + (trailingNavigation?.viewControllers.filter { $0.ukRoute != nil } ?? [])
        func screen(_ route: AppRoute) -> UIViewController {
            if let index = pool.firstIndex(where: { $0.ukRoute == route }) { return pool.remove(at: index) }
            let made = host.stackMakeScreen(route, section: section)
            return made
        }
        let windowShape = appliedWindowGeometry
        let candidate = OnDemandSplitPolicy.cut(section: section, path: target).flatMap { $0.cover == .overList ? nil : $0 }
        let split = candidate != nil && windowShape != nil
        let content = OnDemandSplitPolicy.trailingContent(cut: candidate, allowsSplit: split)
        let hadTrailingPane = trailing != nil
        let wasCovered = cut?.cover == .overSplit
        let previousGeometry = geometry
        let leadingRoutes: [AppRoute]
        let trailingRoutes: [AppRoute]
        if split, let candidate {
            leadingRoutes = candidate.list
            trailingRoutes = candidate.detail
        } else {
            leadingRoutes = target
            trailingRoutes = []
        }
        // The list page keeps its reader's place; capture it before any geometry changes.
        let opensDetail = split && candidate?.selection != nil
        if opensDetail, !isDetailOpen {
            leadingScroller?.splitWillOpen()
        } else if isDetailOpen, candidate?.selection == nil {
            leadingScroller?.splitWillClose()
        }
        // Detach the pooled pages first: a controller has one parent.
        let leadingScreens = leadingRoutes.map(screen)
        let trailingScreens = trailingRoutes.map(screen)
        let oldTrailing = trailingNavigation
        let replacesRoot = returnSection != nil || (leadingRoutes.first.map {
            FestivalTabPolicy.replacesHostRoot($0, on: section)
        } ?? false)
        let targetLeading = replacesRoot ? leadingScreens : [canonicalRoot] + leadingScreens
        if let oldTrailing, oldTrailing.viewControllers.contains(where: { targetLeading.contains($0) }) {
            for page in targetLeading where page.navigationItem.leftBarButtonItem?.accessibilityIdentifier == "fst.split.close" {
                page.navigationItem.leftBarButtonItem = nil
            }
            oldTrailing.setViewControllers([], animated: false)
        }
        cut = split ? candidate : nil
        geometry = split ? windowShape : nil
        let sameRoot = leading.viewControllers.first === targetLeading.first
        let animateLeading = animated && sameRoot && content == .none && !hadTrailingPane
            && targetLeading.count != leading.viewControllers.count
        if leading.viewControllers != targetLeading {
            if animateLeading,
               leading.viewControllers.count == targetLeading.count + 1,
               Array(leading.viewControllers.dropLast()) == targetLeading {
                leading.popViewController(animated: true)
            } else {
                leading.setViewControllers(targetLeading, animated: animateLeading)
            }
        }
        var pane: UINavigationController?
        if split, content != .none {
            let navigation = oldTrailing ?? makeTrailingNavigation()
            var screens = trailingScreens
            switch content {
            case let .placeholder(info):
                let holder = placeholder ?? UKSplitPlaceholderViewController(info)
                placeholder = holder
                screens = [holder]
            default:
                placeholder = nil
            }
            let previous = navigation.viewControllers
            if previous != screens {
                let keepDetailRoot = previous.first?.ukRoute != nil && previous.first === screens.first
                navigation.setViewControllers(
                    screens,
                    animated: hadTrailingPane && animated && keepDetailRoot && previous.count != screens.count
                )
            }
            pane = navigation
        } else {
            placeholder = nil
        }
        let railTransition = UKSplitRailTransition.resolve(
            animated: animated, hadTrailingPane: hadTrailingPane, hasTrailingPane: pane != nil,
            currentOwner: transitionRailOwner
        )
        transitionRailOwner = railTransition.owner
        if !railTransition.retainsOutgoingOwner { setTrailingController(pane) }
        if let page = leading.topViewController { installLeadingChrome(on: page, navigation: leading) }
        if transitionRailOwner == .leading, let page = leading.topViewController {
            installTransitionBack(on: page)
        } else if let pane, let page = pane.topViewController {
            installTrailingChrome(on: page, navigation: pane)
        }
        applyFrames(
            animated: animated && (
                hadTrailingPane != (pane != nil)
                || wasCovered != (cut?.cover == .overSplit)
                || previousGeometry != geometry
            ),
            enteringPane: !hadTrailingPane && pane != nil,
            stagesOwnership: railTransition.owner != .automatic,
            detachesPaneWhenSettled: railTransition.retainsOutgoingOwner,
            trailingAlpha: railTransition.trailingAlpha,
            outgoingGeometry: railTransition.retainsOutgoingOwner ? previousGeometry : nil
        )
        let open = isDetailOpen
        if open != reportedOpen {
            reportedOpen = open
            onSplitOpenChanged?(open)
            if open { requestPaneHeadingFocus() }
        }
        host.stackDidChangePath(self)
        if !animated { applyPageSafeAreas() }
    }

    /// Sends VoiceOver focus to the top heading of the trailing pane once it has slid in, as
    /// the SwiftUI split did (`AccessibilityFocusMove`; HIG VoiceOver: inform VoiceOver of
    /// layout changes). Only the person's own open asks for it, never a page update.
    private func requestPaneHeadingFocus() {
        guard let pane = trailing else { return }
        if paneFocusAnchor.superview !== pane.view {
            paneFocusAnchor.removeFromSuperview()
            paneFocusAnchor.isUserInteractionEnabled = false
            paneFocusAnchor.isAccessibilityElement = false
            paneFocusAnchor.frame = pane.view.bounds
            paneFocusAnchor.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            pane.view.insertSubview(paneFocusAnchor, at: 0)
        }
        paneFocusToken += 1
        let request = AccessibilityFocusRequest(target: .topHeading, token: paneFocusToken)
        paneFocusAnchor.handled = request
        paneFocusAnchor.schedule(request, attempt: 0)
    }

    private func applyFrames(
        animated: Bool, enteringPane: Bool = false, stagesOwnership: Bool = false,
        detachesPaneWhenSettled: Bool = false,
        trailingAlpha: CGFloat = 1,
        outgoingGeometry: OnDemandSplitPolicy.Geometry? = nil
    ) {
        if !animated {
            paneAnimationGeneration += 1
            animatingPaneChange = false
            leading.view.layer.removeAllAnimations()
            trailing?.view.layer.removeAllAnimations()
        }
        let panes = geometry.map {
            FentonSplitGeometry(leadingWidth: $0.leadingWidth, bandWidth: $0.dividerWidth,
                                trailingWidth: $0.trailingWidth, isHinge: $0.isHinge)
        }
        let contrast = UKAccessibility.systemIncreasedContrast(traitCollection) || UKAccessibility.moreContrast
        let close = trailing?.viewControllers.first?.navigationItem.leftBarButtonItem
        if close?.accessibilityIdentifier == "fst.split.close" {
            let tint = contrast ? BrandUIColors.textPrimary : BrandUIColors.accentBlue
            if close?.tintColor != tint { close?.tintColor = tint }
        }
        let drawsLine = geometry.map { OnDemandSplitPolicy.drawsDividerLine($0, increasedContrast: contrast) } ?? false
        if enteringPane, trailing?.view.alpha != 0 { trailing?.view.alpha = 0 }
        if animated, detachesPaneWhenSettled, let outgoingGeometry {
            let outgoing = FentonSplitGeometry(
                leadingWidth: outgoingGeometry.leadingWidth,
                bandWidth: outgoingGeometry.dividerWidth,
                trailingWidth: outgoingGeometry.trailingWidth,
                isHinge: outgoingGeometry.isHinge
            )
            layoutPanes(
                geometry: outgoing, coversLeading: false,
                dividerColor: nil, animate: nil
            )
            leading.view.layoutIfNeeded()
            trailing?.view.layoutIfNeeded()
            let trailingFrame = trailing?.view.frame ?? .zero
            let trailingDestination = CGRect(
                x: rightToLeft ? -trailingFrame.width : view.bounds.maxX,
                y: trailingFrame.minY, width: trailingFrame.width, height: trailingFrame.height
            )
            animatePaneChange(
                stagesOwnership: stagesOwnership,
                detachesPaneWhenSettled: true
            ) {
                self.leading.view.frame = self.view.bounds
                self.trailing?.view.frame = trailingDestination
                self.trailing?.view.alpha = trailingAlpha
                self.applyPageSafeAreas()
                self.leading.view.layoutIfNeeded()
                self.leadingScroller?.applySplitPlace()
                self.trailing?.view.layoutIfNeeded()
            }
            return
        }
        let animate: ((@escaping () -> Void) -> Void)? = animated ? { apply in
            self.animatePaneChange(
                stagesOwnership: stagesOwnership,
                detachesPaneWhenSettled: detachesPaneWhenSettled
            ) {
                apply()
                self.trailing?.view.alpha = trailingAlpha
                self.applyPageSafeAreas()
                self.leading.view.layoutIfNeeded()
                self.leadingScroller?.applySplitPlace()
                self.trailing?.view.layoutIfNeeded()
            }
        } : nil
        layoutPanes(
            geometry: panes, coversLeading: cut?.cover == .overSplit,
            dividerColor: drawsLine ? UIColor.white.withAlphaComponent(0.16) : nil,
            animate: animate
        )
        if !animated {
            trailing?.view.alpha = trailingAlpha
            if stagesOwnership {
                finishSplitTransition(detachesPaneWhenSettled: detachesPaneWhenSettled)
            }
            applyPageSafeAreas()
        }
        placeBand(panes)
    }

    /// Frames ``band`` over the whole band between the panes, hidden without a side-by-side split.
    ///
    /// - Parameter panes: The laid-out geometry, nil for one full-width stack.
    private func placeBand(_ panes: FentonSplitGeometry?) {
        guard let panes, trailing != nil, cut?.cover != .overSplit else {
            band.isHidden = true
            return
        }
        let bounds = view.bounds
        let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let minX = rtl ? bounds.maxX - panes.leadingWidth - panes.bandWidth : bounds.minX + panes.leadingWidth
        band.frame = CGRect(x: minX, y: bounds.minY, width: panes.bandWidth, height: bounds.height)
        band.isHidden = false
    }

    private func animatePaneChange(
        stagesOwnership: Bool,
        detachesPaneWhenSettled: Bool,
        _ apply: @escaping () -> Void
    ) {
        paneAnimationGeneration += 1
        let generation = paneAnimationGeneration
        let reduce = UIAccessibility.isReduceMotionEnabled || UKSettings.bool("fst.accessibility.reduceMotion", default: false)
        if reduce {
            animatingPaneChange = false
            apply()
            if stagesOwnership {
                finishSplitTransition(detachesPaneWhenSettled: detachesPaneWhenSettled)
            }
            return
        }
        #if DEBUG
        if let trailingLayer = trailing?.view.layer {
            paneAnimationTrace?.begin(
                generation: generation,
                leading: leading.view.layer,
                trailing: trailingLayer
            )
        }
        #endif
        animatingPaneChange = true
        UIView.animate(
            withDuration: 0.3, delay: 0,
            options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction],
            animations: {
                if stagesOwnership, self.host.stackLayout.sectionChrome.isVerticalBar {
                    self.host.refreshChrome(for: self)
                }
                apply()
            }
        ) { [weak self] _ in
            guard let self, self.paneAnimationGeneration == generation else { return }
            #if DEBUG
            self.paneAnimationTrace?.finish(generation: generation)
            #endif
            self.animatingPaneChange = false
            if stagesOwnership {
                self.finishSplitTransition(detachesPaneWhenSettled: detachesPaneWhenSettled)
            }
            self.applyPageSafeAreas()
            self.view.setNeedsLayout()
        }
    }

    /// Hands an already-final rail plan from the transition owner to the destination
    /// navigation controller without changing any item membership in the visible frame.
    private func finishSplitTransition(detachesPaneWhenSettled: Bool) {
        transitionRailOwner = .automatic
        if !detachesPaneWhenSettled,
           let trailingNavigation, let page = trailingNavigation.topViewController {
            installTrailingChrome(on: page, navigation: trailingNavigation)
        }
        restoreTransitionBack()
        if let page = leading.topViewController {
            installLeadingChrome(on: page, navigation: leading)
        }
        if detachesPaneWhenSettled { releaseTrailingNavigation() }
        host.stackDidChangePath(self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !applyWindowShape(), !animatingPaneChange { applyFrames(animated: false) }
        if !animatingPaneChange { applyPageSafeAreas() }
    }

    /// Owns horizontal page safe-area corrections for every page in both panes.
    /// Pages read the result and never write horizontal `additionalSafeAreaInsets`.
    private func applyPageSafeAreas() {
        let isSideBySide = trailing != nil && geometry != nil && cut?.cover != .overSplit
        let windowInsets = host.stackLayout.sectionChrome.isVerticalBar ? view.safeAreaInsets : .zero

        func update(_ navigation: UINavigationController, pane: Pane, dividerAtRight: Bool) {
            let correction: (left: CGFloat, right: CGFloat)
            if let page = navigation.topViewController, let pageView = page.viewIfLoaded {
                correction = UKPageSafeAreaPolicy.correction(
                    isSideBySide: isSideBySide, dividerAtRight: dividerAtRight,
                    windowInsets: windowInsets, observed: pageView.safeAreaInsets,
                    current: page.additionalSafeAreaInsets, pane: navigation.view.safeAreaInsets
                )
            } else {
                correction = isSideBySide ? paneCorrection[pane] ?? (0, 0) : (0, 0)
            }
            paneCorrection[pane] = correction
            for page in navigation.viewControllers {
                setPageSafeAreaCorrection(correction, on: page)
            }
        }

        update(leading, pane: .leading, dividerAtRight: !rightToLeft)
        if let trailingNavigation {
            update(trailingNavigation, pane: .trailing, dividerAtRight: rightToLeft)
        } else {
            paneCorrection[.trailing] = (0, 0)
        }
    }

    /// Writes one pane's correction while preserving a page's vertical insets.
    ///
    /// - Parameters:
    ///   - correction: The horizontal additional insets.
    ///   - page: The page receiving the correction.
    private func setPageSafeAreaCorrection(
        _ correction: (left: CGFloat, right: CGFloat), on page: UIViewController
    ) {
        var next = page.additionalSafeAreaInsets
        next.left = correction.left
        next.right = correction.right
        if next != page.additionalSafeAreaInsets { page.additionalSafeAreaInsets = next }
    }

    /// Seeds a page entering a navigation stack before its transition begins.
    ///
    /// - Parameters:
    ///   - page: The page about to be shown.
    ///   - navigation: The pane navigation showing it.
    private func seedPageSafeArea(_ page: UIViewController, in navigation: UINavigationController) {
        let pane: Pane
        if navigation === leading {
            pane = .leading
        } else if navigation === trailingNavigation {
            pane = .trailing
        } else {
            return
        }
        setPageSafeAreaCorrection(paneCorrection[pane] ?? (0, 0), on: page)
    }

    /// Re-evaluates the shape after the shell published a new layout.
    func layoutDidChange() {
        let floats = ukShell?.floatsPageTools == true
        if let page = leading.topViewController {
            installLeadingChrome(on: page, navigation: leading)
        }
        for page in [leading.topViewController, trailing?.topViewController].compactMap({ $0 }) {
            page.ukRefreshPageTitlePlacement(floatsPageTools: floats)
            // Book and flat poses can have identical page bounds.
            page.viewIfLoaded?.setNeedsLayout()
        }
        view.setNeedsLayout()
    }

    private func applyWindowShape(deferIfNeeded: Bool = true) -> Bool {
        guard !applyingPath, !windowChangePending else { return false }
        let shape = windowGeometry
        let next = OnDemandSplitPolicy.WindowState(
            measured: view.window != nil && view.bounds.width > 0, allowsSplit: shape != nil
        )
        if deferIfNeeded, OnDemandSplitPolicy.defersWindowChange(from: appliedWindowState, to: next) {
            windowChangePending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.windowChangePending = false
                _ = self.applyWindowShape(deferIfNeeded: false)
            }
            return false
        }
        appliedWindowState = next
        let previous = appliedWindowGeometry
        guard previous != shape else { return false }
        appliedWindowGeometry = shape
        let pose = host.stackLayout.pose
        if previous != nil, let shape, transitionRailOwner == .automatic,
           pose == .unfolded || pose == .partiallyFolded {
            // Both widths admit the same route cut. A moving crease resizes the
            // mounted panes; it does not select a route or change the Back owner.
            if geometry != nil { geometry = shape }
            applyFrames(animated: trailing != nil && cut?.cover != .overSplit)
            return true
        }
        reshape(animated: previous != nil && shape != nil && cut?.cover != .overSplit)
        return true
    }

    // MARK: Navigation delegate

    func navigationController(
        _ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool
    ) {
        viewController.ukRefreshPageTitlePlacement(floatsPageTools: ukShell?.floatsPageTools == true)
        seedPageSafeArea(viewController, in: navigationController)
        host.stackWillShow(viewController, in: self, navigation: navigationController)
        if navigationController === trailing, transitionRailOwner != .leading {
            installTrailingChrome(on: viewController, navigation: navigationController)
        }
        if navigationController === leading { installLeadingChrome(on: viewController, navigation: navigationController) }
    }

    func navigationController(
        _ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool
    ) {
        applyPageSafeAreas()
        guard !applyingPath else { return }
        if navigationController === leading, let cut {
            // The leading pane popped (Back or edge swipe): its open item closes with it.
            let newList = leading.viewControllers.compactMap(\.ukRoute)
            if newList != cut.list { reshape(path: newList, animated: false); return }
        }
        if navigationController === trailing, let cut {
            let detail = navigationController.viewControllers.compactMap(\.ukRoute)
            if detail != cut.detail { reshape(path: cut.list + detail, animated: animated); return }
        }
        host.stackDidChangePath(self)
    }

    /// The split's Back button on the open item's root.
    private func installTrailingChrome(on controller: UIViewController, navigation: UINavigationController) {
        guard controller === navigation.viewControllers.first, controller.ukRoute != nil else { return }
        guard controller.navigationItem.leftBarButtonItem?.accessibilityIdentifier != "fst.split.close" else { return }
        installSplitBack(on: controller)
    }

    /// Gives the leading navigation item the same final split Back while it stages an
    /// opening rail update. The route itself remains on the incoming detail controller.
    private func installTransitionBack(on controller: UIViewController) {
        let item = controller.navigationItem
        guard item.leftBarButtonItem?.accessibilityIdentifier != "fst.split.list-back" else { return }
        if transitionBackSnapshot == nil {
            transitionBackSnapshot = UKNavigationBackSnapshot(
                controller: controller,
                leftBarButtonItem: item.leftBarButtonItem,
                hidesBackButton: item.hidesBackButton,
                supplementsBack: item.leftItemsSupplementBackButton
            )
        }
        installSplitBack(on: controller)
        controller.navigationItem.leftItemsSupplementBackButton = false
    }

    /// Installs the canonical native split-close control on one navigation item.
    private func installSplitBack(on controller: UIViewController) {
        let image = UIImage(systemName: "chevron.backward")
        let action = UIAction(title: "Back", image: image) { [weak self] _ in self?.closePressed() }
        let back = UIBarButtonItem(image: image, primaryAction: action)
        back.menuRepresentation = action
        back.accessibilityLabel = "Back"
        back.accessibilityIdentifier = "fst.split.close"
        back.largeContentSizeImage = nil
        controller.navigationItem.leftBarButtonItem = back
        controller.navigationItem.leftItemsSupplementBackButton = false
    }

    /// Restores the leading page's own native or custom Back after the opening owner
    /// hands off, including when Back interrupts the opening move.
    private func restoreTransitionBack() {
        guard let snapshot = transitionBackSnapshot else { return }
        transitionBackSnapshot = nil
        let item = snapshot.controller.navigationItem
        item.leftBarButtonItem = snapshot.leftBarButtonItem
        item.hidesBackButton = snapshot.hidesBackButton
        item.leftItemsSupplementBackButton = snapshot.supplementsBack
    }

    /// Releases all detail and observer resources once the outgoing pane has settled.
    private func releaseTrailingNavigation() {
        guard let navigation = trailingNavigation else { return }
        setTrailingController(nil)
        navigation.delegate = nil
        navigation.setViewControllers([], animated: false)
        placeholder = nil
        trailingNavigation = nil
        layoutPanes(geometry: nil, coversLeading: false, dividerColor: nil)
    }

    /// Back on the leading pane's list page closes the open item first (issue #347), and
    /// a cross-tab direct detail root exposes a Back button returning to its originating tab.
    private func installLeadingChrome(on controller: UIViewController, navigation: UINavigationController) {
        let item = controller.navigationItem
        let hasSplitBack = item.leftBarButtonItem?.accessibilityIdentifier == "fst.split.list-back"
        let hasReturnBack = item.leftBarButtonItem?.accessibilityIdentifier == "fst.nav.return-back"
        let vertical = host.stackLayout.sectionChrome.isVerticalBar
        if controller === navigation.viewControllers.first {
            if returnSection != nil {
                if cut?.selection != nil, showsSideBySidePages {
                    if vertical {
                        if hasReturnBack || hasSplitBack { item.leftBarButtonItem = nil }
                    } else if !hasSplitBack {
                        let back = UIBarButtonItem(
                            image: UIImage(systemName: "chevron.backward"), style: .plain,
                            target: self, action: #selector(listBackPressed)
                        )
                        back.accessibilityLabel = "Back"
                        back.accessibilityIdentifier = "fst.split.list-back"
                        item.leftBarButtonItem = back
                        item.hidesBackButton = true
                    }
                } else {
                    if hasSplitBack { item.hidesBackButton = false }
                    if !hasReturnBack { installReturnBack(on: controller) }
                }
            } else {
                if hasSplitBack {
                    item.leftBarButtonItem = nil
                    item.hidesBackButton = false
                } else if hasReturnBack {
                    item.leftBarButtonItem = nil
                }
            }
            return
        }
        if vertical, cut?.selection != nil, showsSideBySidePages,
           controller === navigation.viewControllers.last,
           controller !== navigation.viewControllers.first {
            if hasSplitBack { item.leftBarButtonItem = nil }
            item.hidesBackButton = true
            suppressedListBackPage = controller
            return
        }
        if suppressedListBackPage === controller,
           !(vertical && cut?.selection != nil && showsSideBySidePages) {
            item.hidesBackButton = false
            suppressedListBackPage = nil
        }
        guard cut?.selection != nil,
              controller === navigation.viewControllers.last,
              controller !== navigation.viewControllers.first else {
            if hasSplitBack {
                item.leftBarButtonItem = nil
                item.hidesBackButton = false
            }
            return
        }
        guard !hasSplitBack else { return }
        let back = UIBarButtonItem(image: UIImage(systemName: "chevron.backward"), style: .plain, target: self, action: #selector(listBackPressed))
        back.accessibilityLabel = "Back"
        back.accessibilityIdentifier = "fst.split.list-back"
        controller.navigationItem.leftBarButtonItem = back
        controller.navigationItem.hidesBackButton = true
    }

    /// Installs the leading Back button on a cross-tab direct detail root.
    private func installReturnBack(on controller: UIViewController) {
        let image = UIImage(systemName: "chevron.backward")
        let action = UIAction(title: "Back", image: image) { [weak self] _ in self?.returnBackPressed() }
        let back = UIBarButtonItem(image: image, primaryAction: action)
        back.menuRepresentation = action
        back.accessibilityLabel = "Back"
        back.accessibilityIdentifier = "fst.nav.return-back"
        back.largeContentSizeImage = nil
        controller.navigationItem.leftBarButtonItem = back
        controller.navigationItem.leftItemsSupplementBackButton = false
    }

    @objc private func returnBackPressed() {
        guard let origin = returnSection else { return }
        host.stackReturn(self, to: origin)
    }

    @objc private func closePressed() { closeDetail() }

    @objc private func listBackPressed() {
        if let next = OnDemandSplitPolicy.pathAfterListBack(path, section: section) { reshape(path: next, animated: true) }
    }
}

// MARK: - Hosted lifecycle harness

#if DEBUG
/// Drives real ``UKSectionStack`` and ``UKRootChrome`` ownership in the hosted
/// iOS unit-test target without exposing package-private route types to that target.
@MainActor
final class UKSectionStackLifecycleHarness: UKSectionStackHost, UKChromeActions {
    enum Pane {
        case leading, trailing
    }

    /// One ordinary phone or regular split configuration.
    enum Scenario {
        case unfoldedRoot
        case unfoldedPushedList
        case regularPushedList
        case foldedFullRankings
        case ordinaryPhone
        case phoneCompeteHosted
        case phoneSongsCrossTab
    }

    let chromeSession = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let chromeFloatsPageTools = false
    private let scenario: Scenario
    private(set) var chromeLayout: DeviceLayout
    let root = UIViewController()
    private weak var installedChromeOwner: UIViewController?
    private weak var observedDetailController: UIViewController?
    private(set) var stack: UKSectionStack!
    private(set) var animatedPageGroups: [[String]] = []
    private(set) var pathNotifications = 0
    private var returnedToOrigin: FestivalSection?
    var returnedToOriginName: String? { returnedToOrigin?.rawValue }

    /// Creates a hosted section stack for one navigation lifecycle.
    ///
    /// - Parameter scenario: The native route shape the hosted test exercises.
    init(_ scenario: Scenario) {
        self.scenario = scenario
        switch scenario {
        case .unfoldedRoot, .unfoldedPushedList, .regularPushedList:
            chromeLayout = DeviceLayout.resolve(LayoutSignals(
                uikitSize: CGSize(width: 951, height: 669),
                widthClass: .regular, heightClass: .regular,
                safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 21, right: 71),
                verticalBarIsLeading: false, hinge: .fullyOpen,
                occlusions: [], divisions: [], hinges: [],
                usesSidebarShell: scenario == .regularPushedList
            ))
        case .foldedFullRankings:
            chromeLayout = DeviceLayout.resolve(LayoutSignals(
                uikitSize: CGSize(width: 466, height: 678),
                widthClass: .compact, heightClass: .compact,
                safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
                verticalBarIsLeading: false, hinge: .closed,
                occlusions: [], divisions: [], hinges: [], usesSidebarShell: false
            ))
        case .ordinaryPhone, .phoneCompeteHosted, .phoneSongsCrossTab:
            chromeLayout = .standardPhone
        }
        let section: FestivalSection = switch scenario {
        case .unfoldedRoot: .leaderboards
        case .phoneCompeteHosted: .compete
        case .phoneSongsCrossTab: .songs
        case .unfoldedPushedList, .regularPushedList, .foldedFullRankings, .ordinaryPhone: .rivals
        }
        stack = UKSectionStack(section: section, root: root, host: self)
    }

    var stackLayout: DeviceLayout { chromeLayout }

    func stackMakeScreen(_ route: AppRoute, section: FestivalSection) -> UIViewController {
        let controller = UIViewController()
        controller.ukRoute = route
        return controller
    }

    func stackWillShow(
        _ controller: UIViewController, in stack: UKSectionStack,
        navigation: UINavigationController
    ) {}

    func stackDidChangePath(_ stack: UKSectionStack) {
        pathNotifications += 1
        refreshChrome(for: stack)
    }

    func stackReturn(_ stack: UKSectionStack, to origin: FestivalSection) {
        returnedToOrigin = origin
    }

    func refreshChrome(for stack: UKSectionStack) {
        guard let owner = stack.chromeOwner else { return }
        if owner === stack.trailing?.topViewController { observedDetailController = owner }
        if installedChromeOwner !== owner {
            if let installedChromeOwner { UKRootChrome.clear(on: installedChromeOwner) }
        }
        stack.clearChrome(except: owner)
        var toolIDs = ["fst.quick-links.open"]
        if stack.isDetailOpen { toolIDs.insert("fst.rival-detail.view-profile", at: 0) }
        let items = toolIDs.map { id in
            let item = UIBarButtonItem(title: id, style: .plain, target: nil, action: nil)
            item.accessibilityIdentifier = id
            return item
        }
        UKRootChrome.install(
            on: owner, actions: self, drawer: stack.chromeShowsDrawer,
            pageItems: items, forwardsPageItems: stack.showsSideBySidePages,
            showsNotifications: true
        )
        if UIView.inheritedAnimationDuration > 0, let group = owner.navigationItem.trailingItemGroups.last {
            animatedPageGroups.append(group.barButtonItems.compactMap(\.accessibilityIdentifier))
        }
        installedChromeOwner = owner
    }

    func chromeOpenDrawer() {}
    func chromeOpenNotifications() {}
    func chromePressProfile() {}

    /// Mounts the stack at a native iOS size and installs its initial chrome.
    func mount(size: CGSize) -> UIWindow {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: .zero)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = stack
        window.makeKeyAndVisible()
        publishWindowSafeArea()
        stack.view.setNeedsLayout()
        window.layoutIfNeeded()
        stackDidChangePath(stack)
        return window
    }

    /// Removes the hosted stack from the window.
    func unmount(_ window: UIWindow) {
        window.rootViewController = nil
        window.isHidden = true
    }

    /// Opens Full Rankings from the root Leaderboards list.
    func openRootDetail() {
        stack.push(.fullRankings(instrument: .lead, rankBy: "totalscore"))
    }

    /// Publishes an inner-display fold while keeping the same hosted window and path.
    func moveInnerFold(toBook: Bool) {
        chromeLayout = DeviceLayout.resolve(LayoutSignals(
            uikitSize: stack.view.bounds.size, widthClass: .regular, heightClass: .regular,
            safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 21, right: 71),
            verticalBarIsLeading: false, hinge: toBook ? .partiallyOpen : .fullyOpen,
            occlusions: [], divisions: toBook ? [CGRect(x: 455, y: 0, width: 41, height: 669)] : [],
            hinges: [],
            usesSidebarShell: scenario == .regularPushedList
        ))
        publishWindowSafeArea()
        stack.layoutDidChange()
        stack.view.layoutIfNeeded()
    }

    /// Publishes the folded window and rail after an unfolded split was open.
    func foldUnfolded() {
        chromeLayout = DeviceLayout.resolve(LayoutSignals(
            uikitSize: CGSize(width: 466, height: 678),
            widthClass: .compact, heightClass: .compact,
            safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
            verticalBarIsLeading: false, hinge: .closed,
            occlusions: [], divisions: [], hinges: [], usesSidebarShell: false
        ))
        stack.view.window?.frame = CGRect(x: 0, y: 0, width: 466, height: 678)
        publishWindowSafeArea()
        stack.layoutDidChange()
        stack.view.setNeedsLayout()
        stack.view.layoutIfNeeded()
    }

    /// Recreates the folded push-to-detail path, then unfolds it while retaining the owner.
    func unfoldFoldedFullRankings() {
        stack.setPath([
            .allRivals(scope: .song(instruments: ["Solo_Guitar"])),
            .rivalDetail(rivalId: "echo", name: "Echo", scope: nil),
        ], animated: false)
        chromeLayout = DeviceLayout.resolve(LayoutSignals(
            uikitSize: CGSize(width: 951, height: 669),
            widthClass: .regular, heightClass: .regular,
            safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 21, right: 71),
            verticalBarIsLeading: false, hinge: .fullyOpen,
            occlusions: [], divisions: [], hinges: [], usesSidebarShell: false
        ))
        stack.view.window?.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
        publishWindowSafeArea()
        stack.layoutDidChange()
        stack.view.setNeedsLayout()
        stack.view.layoutIfNeeded()
    }

    /// Replaces the Compete stack's root directly with Leaderboards or Rivals, as the side panel does.
    func openHostedLeaderboards() {
        stack.setPath([.leaderboards], animated: false)
    }

    /// Replaces the Compete stack's root directly with Rivals, as the side panel does.
    func openHostedRivals() {
        stack.setPath([.rivals], animated: false)
    }

    /// Replaces the Songs stack's root directly with Song Detail returning to Suggestions.
    func openCrossTabSongDetail() throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist"}
        """.utf8))
        stack.replaceRoot(with: .songDetail(song), returningTo: .suggestions)
    }

    /// Pushes a Song Leaderboard on top of Song Detail.
    func pushSongLeaderboard() throws {
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist"}
        """.utf8))
        stack.push(.songLeaderboard(song, .lead, 1))
    }

    /// Restores the section's canonical root, as re-tapping the Compete tab does.
    func popToRoot() {
        stack.popToRoot(animated: true)
    }

    /// Unfolds the hosted stack to an inner-display split without changing its path.
    func unfoldToSplit() {
        chromeLayout = DeviceLayout.resolve(LayoutSignals(
            uikitSize: CGSize(width: 951, height: 669),
            widthClass: .regular, heightClass: .regular,
            safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 21, right: 71),
            verticalBarIsLeading: false, hinge: .fullyOpen,
            occlusions: [], divisions: [], hinges: [], usesSidebarShell: false
        ))
        stack.view.window?.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
        publishWindowSafeArea()
        stack.layoutDidChange()
        stack.view.setNeedsLayout()
        stack.view.layoutIfNeeded()
    }

    /// Reads a page's additional safe area at one index in a pane.
    ///
    /// - Parameters:
    ///   - index: The page's navigation-stack index.
    ///   - pane: The pane to inspect.
    /// - Returns: The page's additional insets.
    func pageAdditionalInsets(at index: Int, pane: Pane) -> UIEdgeInsets {
        let navigation = pane == .leading ? stack.leading : stack.trailing
        return navigation?.viewControllers[index].additionalSafeAreaInsets ?? .zero
    }

    /// Reads a page's laid-out safe area at one index in a pane.
    ///
    /// - Parameters:
    ///   - index: The page's navigation-stack index.
    ///   - pane: The pane to inspect.
    /// - Returns: The page view's safe-area insets.
    func pageSafeAreaInsets(at index: Int, pane: Pane) -> UIEdgeInsets {
        let navigation = pane == .leading ? stack.leading : stack.trailing
        return navigation?.viewControllers[index].view.safeAreaInsets ?? .zero
    }

    /// Seeds a stale page correction to verify that a pane refresh reaches non-top pages.
    ///
    /// - Parameters:
    ///   - insets: The stale additional insets.
    ///   - index: The page's navigation-stack index.
    ///   - pane: The pane to mutate.
    func setPageAdditionalInsets(_ insets: UIEdgeInsets, at index: Int, pane: Pane) {
        let navigation = pane == .leading ? stack.leading : stack.trailing
        navigation?.viewControllers[index].additionalSafeAreaInsets = insets
    }

    /// Re-publishes the pane layout and its page safe-area corrections.
    func refreshPageSafeAreas() {
        stack.layoutDidChange()
        stack.view.layoutIfNeeded()
    }

    private func publishWindowSafeArea() {
        let layout = chromeLayout.safeAreaInsets
        let isRTL = stack.view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        // A real Duo window already has its own rail inset; add only what the layout still needs.
        let window = stack.view.window?.safeAreaInsets ?? .zero
        var insets = stack.additionalSafeAreaInsets
        insets.left = (isRTL ? layout.trailing : layout.leading) - window.left
        insets.right = (isRTL ? layout.leading : layout.trailing) - window.right
        if insets != stack.additionalSafeAreaInsets { stack.additionalSafeAreaInsets = insets }
    }

    var trailingPaneWidth: CGFloat? { stack.geometry?.trailingWidth }

    /// Pushes the ordinary All Rivals list page without opening a split item.
    func pushList() {
        stack.push(.allRivals(scope: .song(instruments: ["Solo_Guitar"])))
    }

    /// Opens Rival Detail beside the pushed All Rivals list.
    func openListDetail() {
        stack.push(.rivalDetail(rivalId: "echo", name: "Echo", scope: nil))
    }

    /// Closes the currently open detail, including an interrupted opening.
    @discardableResult
    func closeDetail() -> Bool {
        stack.closeDetail()
    }

    /// Pops the ordinary phone path.
    func pop() { stack.pop() }

    var hasTrailingNavigationResource: Bool { stack.hasTrailingNavigationResource }
    var hasTrailingPane: Bool { stack.trailing != nil }
    var railOwnerIsRoot: Bool { stack.chromeOwner === root }
    var railOwnerIsDetail: Bool { stack.chromeOwner === stack.trailing?.topViewController }
    var leadingPageDiffersFromRoot: Bool { stack.leading.topViewController !== root }
    var leadingCount: Int { stack.leading.viewControllers.count }
    var canonicalRootViewLoaded: Bool { root.isViewLoaded }
    var isAtRoot: Bool { stack.isAtRoot }
    var showsDrawer: Bool { stack.chromeShowsDrawer }
    var topRouteName: String? { stack.topRoute?.ukPlaceholderTitle }
    var leadingTransitionIsActive: Bool { stack.leading.transitionCoordinator != nil }
    var detailDiffersFromList: Bool { stack.trailing?.topViewController !== stack.leading.topViewController }
    var outgoingPaneHasValidSize: Bool {
        guard let trailing = stack.trailing else { return false }
        return trailing.view.frame.width >= 360 && trailing.view.frame.height > 0
    }
    var ownsRootWithoutAllocation: Bool { stack.owns(root) }
    var splitBackItemCount: Int {
        [stack.leading.topViewController, stack.trailing?.topViewController]
            .compactMap { $0 }
            .filter {
                $0.navigationItem.leftBarButtonItem?.accessibilityIdentifier == "fst.split.close"
            }.count
    }
    var listBackItemCount: Int {
        [stack.leading.topViewController, stack.trailing?.topViewController]
            .compactMap { $0 }
            .filter {
                $0.navigationItem.leftBarButtonItem?.accessibilityIdentifier == "fst.split.list-back"
            }.count
    }
    var detailControllerWasReleased: Bool { observedDetailController == nil }
    var rootBackIdentifier: String? { root.navigationItem.leftBarButtonItem?.accessibilityIdentifier }
    var rootHidesBack: Bool { root.navigationItem.hidesBackButton }
    var listBackIdentifier: String? {
        stack.leading.topViewController?.navigationItem.leftBarButtonItem?.accessibilityIdentifier
    }
    var listHidesBack: Bool { stack.leading.topViewController?.navigationItem.hidesBackButton == true }
    var detailBackIdentifier: String? {
        stack.trailing?.topViewController?.navigationItem.leftBarButtonItem?.accessibilityIdentifier
    }
    var leadingChromeIdentifiers: [String] {
        guard let page = stack.leading.topViewController else { return [] }
        let item = page.navigationItem
        return (item.leadingItemGroups + item.trailingItemGroups)
            .flatMap(\.barButtonItems)
            .compactMap(\.accessibilityIdentifier)
            + (item.rightBarButtonItems ?? []).compactMap(\.accessibilityIdentifier)
            + [item.leftBarButtonItem?.accessibilityIdentifier].compactMap { $0 }
    }
}
#endif

// MARK: - Debug pane presentation trace

#if DEBUG
/// One-pixel, opt-in Debug probe for ``UKSectionStack``'s real pane presentation
/// (`FST_DEBUG_SPLIT_ANIMATION_TRACE=1`). It records only compositor presentation
/// frames and stops at the animation completion or a bounded timeout.
@MainActor
private final class UKSplitAnimationTraceView: UIView {
    /// Creates the trace element only when the Debug launch explicitly asks for it.
    static func makeIfEnabled() -> UKSplitAnimationTraceView? {
        ProcessInfo.processInfo.environment["FST_DEBUG_SPLIT_ANIMATION_TRACE"] == "1"
            ? UKSplitAnimationTraceView()
            : nil
    }

    private struct Frames: Equatable {
        let leading: CGRect
        let trailing: CGRect
    }

    private struct Sample {
        let elapsed: CFTimeInterval
        let frames: Frames
        let trailingOpacity: Float
    }

    private let ticker = FrameTicker()
    private weak var leadingLayer: CALayer?
    private weak var trailingLayer: CALayer?
    private var activeGeneration: Int?
    private var generation = 0
    private var startedAt: CFTimeInterval = 0
    private var finishing = false
    private var samples: [Sample] = []
    private var target: Frames?
    private var targetTrailingOpacity: Float?
    private let maximumSamples = 120
    private let maximumDuration: CFTimeInterval = 2

    private init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        alpha = 0.02
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "fst.debug.split-animation-trace"
        accessibilityLabel = "Split animation trace"
        accessibilityValue = value(state: "idle", target: nil, samples: [])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Starts a bounded trace before the canonical pane animation sets its model frames.
    ///
    /// - Parameters:
    ///   - generation: The pane animation generation this trace belongs to.
    ///   - leading: The real leading navigation controller's layer.
    ///   - trailing: The real trailing navigation controller's layer.
    func begin(generation: Int, leading: CALayer, trailing: CALayer) {
        ticker.stop()
        activeGeneration = generation
        self.generation = generation
        leadingLayer = leading
        trailingLayer = trailing
        target = nil
        targetTrailingOpacity = nil
        samples = []
        startedAt = CACurrentMediaTime()
        finishing = false
        accessibilityValue = value(state: "running", target: nil, samples: [])
        record(CACurrentMediaTime())
        ticker.start { [weak self] timestamp in self?.tick(timestamp, generation: generation) }
    }

    /// Records the canonical animation's model destination after its animation block runs.
    ///
    /// - Parameter generation: The pane animation generation this destination belongs to.
    func finish(generation: Int) {
        guard activeGeneration == generation, let leadingLayer, let trailingLayer else { return }
        target = Frames(leading: leadingLayer.frame, trailing: trailingLayer.frame)
        targetTrailingOpacity = trailingLayer.opacity
        record(CACurrentMediaTime())
        finishing = true
        publishIfSettled()
    }

    private func tick(_ timestamp: CFTimeInterval, generation: Int) {
        guard activeGeneration == generation else { return }
        record(timestamp)
        if publishIfSettled() { return }
        if timestamp - startedAt >= maximumDuration || samples.count >= maximumSamples {
            ticker.stop()
            activeGeneration = nil
            accessibilityValue = value(state: "timed-out", target: target, samples: samples)
        }
    }

    private func record(_ timestamp: CFTimeInterval) {
        guard let leading = leadingLayer?.presentation()?.frame,
              let trailing = trailingLayer?.presentation()?.frame else { return }
        let frames = Frames(leading: leading, trailing: trailing)
        let opacity = trailingLayer?.presentation()?.opacity ?? trailingLayer?.opacity ?? 1
        guard frames != samples.last?.frames || opacity != samples.last?.trailingOpacity else { return }
        samples.append(Sample(
            elapsed: max(0, timestamp - startedAt), frames: frames, trailingOpacity: opacity
        ))
    }

    @discardableResult
    private func publishIfSettled() -> Bool {
        guard finishing, samples.last?.frames == target,
              samples.last?.trailingOpacity == targetTrailingOpacity else { return false }
        ticker.stop()
        activeGeneration = nil
        accessibilityValue = value(state: "settled", target: target, samples: samples)
        return true
    }

    private func value(state: String, target: Frames?, samples: [Sample]) -> String {
        let targetValue = target.map(encode) ?? "none"
        let sampleValue = samples.map {
            "\(Int(($0.elapsed * 1_000).rounded()))@\(encode($0.frames))"
        }.joined(separator: "|")
        let opacitySampleValue = samples.map {
            "\(Int(($0.elapsed * 1_000).rounded()))@\(String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Double($0.trailingOpacity)))"
        }.joined(separator: "|")
        let targetOpacityValue = targetTrailingOpacity.map {
            String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Double($0))
        } ?? "none"
        return [
            "format=split-presentation-v2",
            "generation=\(generation)",
            "state=\(state)",
            "target=\(targetValue)",
            "target-trailing-opacity=\(targetOpacityValue)",
            "samples=\(sampleValue)",
            "trailing-opacity-samples=\(opacitySampleValue)",
        ].joined(separator: ";")
    }

    private func encode(_ frames: Frames) -> String {
        "\(encode(frames.leading))/\(encode(frames.trailing))"
    }

    private func encode(_ frame: CGRect) -> String {
        [frame.minX, frame.minY, frame.width, frame.height]
            .map { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Double($0)) }
            .joined(separator: ",")
    }
}
#endif

// MARK: - Placeholder

/// The trailing pane's centred placeholder while a list page has nothing open (Settings,
/// issue #371).
final class UKSplitPlaceholderViewController: UIViewController {
    private let info: OnDemandSplitPolicy.Placeholder

    /// Creates the placeholder.
    ///
    /// - Parameter info: Its title, symbol, subtitle and identifier.
    init(_ info: OnDemandSplitPolicy.Placeholder) {
        self.info = info
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        navigationItem.largeTitleDisplayMode = .never
        let state = UKEmptyStateView(
            info.title, systemImage: info.systemImage, subtitle: info.subtitle, identifier: info.accessibilityIdentifier
        )
        view.addSubview(state)
        let region = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            state.leadingAnchor.constraint(equalTo: region.leadingAnchor),
            state.trailingAnchor.constraint(equalTo: region.trailingAnchor),
            state.topAnchor.constraint(equalTo: region.topAnchor),
            state.bottomAnchor.constraint(equalTo: region.bottomAnchor),
        ])
    }
}
#endif
