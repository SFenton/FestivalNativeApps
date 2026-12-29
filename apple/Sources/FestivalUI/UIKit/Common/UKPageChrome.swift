#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Page title

nonisolated(unsafe) private var pageTitleModeKey: UInt8 = 0

/// A page's place in the navigation hierarchy.
enum UKPageRole: Equatable, Sendable {
    /// A section destination that keeps a leading, root-sized title.
    case root
    /// An ordinary drill-in page.
    case page
}

struct UKPageTitleMode {
    let mode: FestivalTitlePlacement.PageMode
    let role: UKPageRole
    let keepsNativeModeOnOpenDuo: Bool
    let keepsNavigationBarVisible: Bool
    let titleIcon: Instrument?
    let titleSubtitle: String?
    let managesCustomTitleView: Bool
    let titleIdentifier: String?

    init(
        mode: FestivalTitlePlacement.PageMode,
        role: UKPageRole,
        keepsNativeModeOnOpenDuo: Bool,
        keepsNavigationBarVisible: Bool,
        titleIcon: Instrument?,
        titleSubtitle: String? = nil,
        managesCustomTitleView: Bool = false,
        titleIdentifier: String?
    ) {
        self.mode = mode
        self.role = role
        self.keepsNativeModeOnOpenDuo = keepsNativeModeOnOpenDuo
        self.keepsNavigationBarVisible = keepsNavigationBarVisible
        self.titleIcon = titleIcon
        self.titleSubtitle = titleSubtitle
        self.managesCustomTitleView = managesCustomTitleView
        self.titleIdentifier = titleIdentifier
    }
}

/// The top inset left by an empty navigation title while Duo uses a vertical section bar.
enum UKScrollRevealHeaderTopInset {
    /// Whether a page may reclaim the empty horizontal navigation-bar reserve.
    ///
    /// - Parameters:
    ///   - sectionChrome: The window's current section chrome.
    ///   - hidesBarTitleAtRest: The page intentionally leaves its navigation title hidden until scroll.
    ///   - isBesidePane: Another pane is on screen beside the page, so both keep one title line.
    ///     A window that can split but shows the page full width is not split.
    /// - Returns: Whether the resting page should fill the otherwise empty top reserve.
    static func reclaimsEmptyTopBar(
        sectionChrome: DeviceLayout.SectionChrome, hidesBarTitleAtRest: Bool, isBesidePane: Bool
    ) -> Bool {
        sectionChrome.isVerticalBar && hidesBarTitleAtRest && !isBesidePane
    }

    /// The page-only safe-area reserve that can be removed from the scroller.
    ///
    /// - Parameters:
    ///   - sectionChrome: The window's current section chrome.
    ///   - hidesBarTitleAtRest: The page intentionally leaves its navigation title hidden until scroll.
    ///   - isBesidePane: Another pane is on screen beside the page.
    ///   - pageSafeAreaTop: The page view's resolved top safe-area inset.
    ///   - containerSafeAreaTop: The navigation controller or window's own top inset.
    /// - Returns: The empty reserve to reclaim, or zero.
    static func reclaimedInset(
        sectionChrome: DeviceLayout.SectionChrome, hidesBarTitleAtRest: Bool,
        isBesidePane: Bool, pageSafeAreaTop: CGFloat, containerSafeAreaTop: CGFloat
    ) -> CGFloat {
        guard reclaimsEmptyTopBar(
            sectionChrome: sectionChrome, hidesBarTitleAtRest: hidesBarTitleAtRest,
            isBesidePane: isBesidePane
        ) else { return 0 }
        return max(0, pageSafeAreaTop - containerSafeAreaTop)
    }

    /// The obstruction line used after the page has revealed its pinned title.
    ///
    /// - Parameters:
    ///   - reclaimed: The scroller's reclaimed empty-bar inset.
    ///   - pageSafeAreaTop: The page view's original top safe-area inset.
    ///   - adjustedContentInsetTop: The scroller's adjusted inset after reclamation.
    /// - Returns: The visible top obstruction line in the scroll view's viewport.
    static func scrolledBarTopInset(
        reclaimed: CGFloat, pageSafeAreaTop: CGFloat, adjustedContentInsetTop: CGFloat
    ) -> CGFloat {
        reclaimed > 0
            ? max(pageSafeAreaTop, adjustedContentInsetTop)
            : adjustedContentInsetTop
    }
}

/// A song page whose bar title stays hidden until its in-page header scrolls away.
///
/// The one owner of the reclaimed top reserve for Song Detail and every song board: adopters
/// describe their page, and call ``applyReclaimedTopInset()`` from their layout callbacks.
/// Never compute the reserve or write `contentInset.top` in a page.
@MainActor
protocol UKScrollRevealHeaderPage: UIViewController {
    /// The page's scroller, which gives up the empty reserve.
    var revealHeaderScrollView: UIScrollView { get }
    /// Whether the page leads with its own header, so the bar title is hidden at rest.
    var hidesBarTitleAtRest: Bool { get }
    /// Whether that header has scrolled away and the pinned title is showing.
    var isRevealHeaderHidden: Bool { get }
    /// The page's native top edge effect, hidden while the header rests in the reserve.
    var pageTopScrollEdge: UKScrollEdge? { get }
}

extension UKScrollRevealHeaderPage {
    /// The empty bar reserve the resting page fills, or zero.
    var reclaimedTopInset: CGFloat {
        UKScrollRevealHeaderTopInset.reclaimedInset(
            sectionChrome: ukWindowLayout.sectionChrome,
            hidesBarTitleAtRest: hidesBarTitleAtRest,
            isBesidePane: ukIsNarrowedBySplit,
            pageSafeAreaTop: view.safeAreaInsets.top,
            containerSafeAreaTop: navigationController?.view.safeAreaInsets.top
                ?? view.window?.safeAreaInsets.top
                ?? 0
        )
    }

    /// The top obstruction line once the pinned title is showing.
    var scrolledBarTopInset: CGFloat {
        UKScrollRevealHeaderTopInset.scrolledBarTopInset(
            reclaimed: reclaimedTopInset,
            pageSafeAreaTop: view.safeAreaInsets.top,
            adjustedContentInsetTop: revealHeaderScrollView.adjustedContentInset.top
        )
    }

    /// Applies the current reserve to the scroller and its edge effect.
    func applyReclaimedTopInset() {
        UKPageScrollViewport.applyReclaimedTopInset(reclaimedTopInset, to: revealHeaderScrollView)
        updateTopScrollEdge()
    }

    /// Shows the edge effect only when content can pass under a visible title.
    func updateTopScrollEdge() {
        pageTopScrollEdge?.setHidden(reclaimedTopInset > 0 && !isRevealHeaderHidden)
    }
}

/// UIKit's chrome-specific title mode. A system vertical bar hides a large title while
/// scrolling, so its persistent compact title is native navigation chrome instead.
enum UKPageTitlePolicy {
    struct Resolved: Equatable {
        let largeTitle: UINavigationItem.LargeTitleDisplayMode
        let style: UINavigationItem.ItemStyle
        let paneTitle: Bool
        let inlineCustomTitle: Bool
        let keepsBarVisible: Bool

        init(
            largeTitle: UINavigationItem.LargeTitleDisplayMode,
            style: UINavigationItem.ItemStyle,
            paneTitle: Bool,
            inlineCustomTitle: Bool = false,
            keepsBarVisible: Bool
        ) {
            self.largeTitle = largeTitle
            self.style = style
            self.paneTitle = paneTitle
            self.inlineCustomTitle = inlineCustomTitle
            self.keepsBarVisible = keepsBarVisible
        }
    }

    /// Resolves a title's native mode, role and pane treatment.
    ///
    /// - Parameters:
    ///   - preference: The page's requested title behavior.
    ///   - floatsPageTools: Whether the window places page tools above a tab bar.
    ///   - layout: The window's current layout.
    ///   - splitPane: The pane containing the page, if it is split.
    /// - Returns: One complete title configuration.
    static func resolve(
        _ preference: UKPageTitleMode, floatsPageTools: Bool,
        layout: DeviceLayout, splitPane: SplitPaneRole?
    ) -> Resolved {
        if preference.role == .root {
            if floatsPageTools {
                return Resolved(
                    largeTitle: .never,
                    style: .editor,
                    paneTitle: false,
                    inlineCustomTitle: false,
                    keepsBarVisible: keepsNavigationBarVisible(
                        requested: preference.keepsNavigationBarVisible,
                        chrome: layout.sectionChrome
                    )
                )
            }
            if layout.sectionChrome.isVerticalBar {
                return Resolved(
                    largeTitle: .never,
                    style: .editor,
                    paneTitle: false,
                    inlineCustomTitle: false,
                    keepsBarVisible: true
                )
            }
            return Resolved(
                largeTitle: .inline,
                style: .navigator,
                paneTitle: false,
                inlineCustomTitle: false,
                keepsBarVisible: preference.keepsNavigationBarVisible
            )
        }

        let keepNative = preference.keepsNativeModeOnOpenDuo && layout.pose == .unfolded
        let mode = displayMode(
            preference.mode,
            floatsPageTools: floatsPageTools,
            keepsNativeMode: keepNative,
            chrome: layout.sectionChrome
        )
        let largeTitle: UINavigationItem.LargeTitleDisplayMode = switch mode {
        case .automatic: .automatic
        case .inline: .never
        case .large: .always
        }
        let keepsBarVisible = keepsNavigationBarVisible(
            requested: preference.keepsNavigationBarVisible,
            chrome: layout.sectionChrome
        )
        if preference.managesCustomTitleView {
            return Resolved(
                largeTitle: largeTitle,
                style: FestivalTitlePlacement.resolve(
                    floatsPageTools: floatsPageTools && !keepNative
                ).usesEditorRole ? .editor : .navigator,
                paneTitle: false,
                inlineCustomTitle: false,
                keepsBarVisible: keepsBarVisible
            )
        }
        let hasCustomContent = preference.titleIcon != nil || preference.titleSubtitle != nil
        let identifiedTrailingPane = splitPane == .trailing && preference.titleIdentifier != nil
        return Resolved(
            largeTitle: largeTitle,
            style: FestivalTitlePlacement.resolve(
                floatsPageTools: floatsPageTools && !keepNative
            ).usesEditorRole ? .editor : .navigator,
            paneTitle: layout.sectionChrome.isVerticalBar
                && (splitPane != nil || hasCustomContent),
            inlineCustomTitle: !layout.sectionChrome.isVerticalBar
                && (hasCustomContent || identifiedTrailingPane),
            keepsBarVisible: keepsBarVisible
        )
    }

    /// Resolves the native title display mode for a page.
    ///
    /// - Parameters:
    ///   - mode: The page's requested mode.
    ///   - floatsPageTools: Whether this window uses floating tools and leading titles.
    ///   - keepsNativeMode: Whether an open-Duo page keeps its native horizontal mode.
    ///   - chrome: The window's current section chrome.
    /// - Returns: The mode the navigation item should keep.
    static func displayMode(
        _ mode: FestivalTitlePlacement.PageMode, floatsPageTools: Bool,
        keepsNativeMode: Bool, chrome: DeviceLayout.SectionChrome
    ) -> FestivalTitlePlacement.PageMode {
        guard !chrome.isVerticalBar else { return .inline }
        let placement = FestivalTitlePlacement.resolve(floatsPageTools: floatsPageTools && !keepsNativeMode)
        return placement.displayMode(for: mode)
    }

    /// Whether scrolling must leave the page's navigation title painted.
    ///
    /// - Parameters:
    ///   - requested: The page explicitly keeps its compact title visible.
    ///   - chrome: The window's current section chrome.
    /// - Returns: `true` for a persistent Duo rail title or an explicit custom title owner.
    static func keepsNavigationBarVisible(
        requested: Bool, chrome: DeviceLayout.SectionChrome
    ) -> Bool {
        requested || chrome.isVerticalBar
    }
}

// MARK: - Page scroll viewport

/// Shared geometry for page scrollers that sit behind native bars.
@MainActor
enum UKPageScrollViewport {
    /// Reclaims an empty native-bar reserve from a page scroller without changing its
    /// left, bottom or right inset.
    ///
    /// - Parameters:
    ///   - reclaimed: The positive reserve to remove, or zero to restore the default.
    ///   - scrollView: The page's actual scroller.
    @discardableResult
    static func applyReclaimedTopInset(_ reclaimed: CGFloat, to scrollView: UIScrollView) -> Bool {
        let previousAdjustedTop = scrollView.adjustedContentInset.top
        let wasAtTop = abs(scrollView.contentOffset.y + previousAdjustedTop) <= 1.5
        var inset = scrollView.contentInset
        let nextTop = -max(0, reclaimed)
        guard abs(inset.top - nextTop) > 0.5 else { return false }
        inset.top = nextTop
        scrollView.contentInset = inset
        if wasAtTop && !scrollView.ukScrollReflowIsActive {
            scrollView.contentOffset.y = -scrollView.adjustedContentInset.top
        }
        return true
    }

    /// Places a newly revealed page at its content's true top, compensating once for
    /// UIKit's adjusted top inset.
    ///
    /// - Parameter scrollView: The page scroller.
    /// - Returns: Whether the scroller is attached and its initial offset was applied.
    @discardableResult
    static func placeAtInitialTop(_ scrollView: UIScrollView) -> Bool {
        guard scrollView.window != nil, !scrollView.isHidden else { return false }
        let offset = CGPoint(x: scrollView.contentOffset.x, y: -scrollView.adjustedContentInset.top)
        if abs(scrollView.contentOffset.y - offset.y) > 0.5 {
            scrollView.setContentOffset(offset, animated: false)
        }
        return true
    }

    /// Finds the first visible, independently scrolling view below a page-state host.
    /// Skip non-scrolling holders but still consider their scrolling descendants.
    ///
    /// - Parameter host: The visible host that owns the page result.
    /// - Returns: The first enabled nested scroller, if one exists.
    static func scrollingDescendant(in host: UIView) -> UIScrollView? {
        guard !host.isHidden, host.alpha > 0.01, !host.bounds.isEmpty else { return nil }
        if let scrollView = host as? UIScrollView, scrollView.isScrollEnabled {
            return scrollView
        }
        for subview in host.subviews {
            if let scrollView = scrollingDescendant(in: subview) { return scrollView }
        }
        return nil
    }
}

extension UIViewController {
    /// Sets the page title the way ``View/festivalNavigationTitle(_:)`` does: the
    /// navigation title plus a title display mode. Automatic follows the system (large
    /// at the top of a scroll view, inline once scrolled); a page with floating page
    /// tools places its title leading and inline (``FestivalTitlePlacement``).
    ///
    /// - Parameters:
    ///   - title: The page title.
    ///   - mode: Requested display mode.
    ///   - role: The page's place in the hierarchy.
    ///   - outerMode: The enclosing page's mode, inherited by an `automatic` child.
    ///   - keepsNativeModeOnOpenDuo: Preserve the native title's scroll behavior on the flat inner display.
    ///   - keepsNavigationBarVisible: Keep the compact navigation title visible while its page scrolls.
    ///   - titleIcon: Optional instrument shown to the left of the title.
    ///   - titleSubtitle: Optional line shown under the title.
    ///   - titleIdentifier: Accessibility identifier for a custom navigation title.
    ///   - managesCustomTitleView: Leave a controller-owned `navigationItem.titleView` untouched.
    func ukSetPageTitle(
        _ title: String, mode: FestivalTitlePlacement.PageMode = .automatic,
        role: UKPageRole = .page,
        outerMode: FestivalTitlePlacement.PageMode? = nil, keepsNativeModeOnOpenDuo: Bool = false,
        keepsNavigationBarVisible: Bool = false, titleIcon: Instrument? = nil, titleSubtitle: String? = nil,
        titleIdentifier: String? = nil, managesCustomTitleView: Bool = false
    ) {
        self.title = title
        navigationItem.title = title
        let effective = FestivalTitlePlacement.effectiveMode(mode, outer: outerMode)
        let preference = UKPageTitleMode(
            mode: effective, role: role, keepsNativeModeOnOpenDuo: keepsNativeModeOnOpenDuo,
            keepsNavigationBarVisible: keepsNavigationBarVisible,
            titleIcon: titleIcon, titleSubtitle: titleSubtitle,
            managesCustomTitleView: managesCustomTitleView, titleIdentifier: titleIdentifier
        )
        objc_setAssociatedObject(navigationItem, &pageTitleModeKey, preference, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        ukRefreshPageTitlePlacement(floatsPageTools: ukSectionStack?.ukShell?.floatsPageTools == true)
    }

    /// Reapplies the page's requested title mode when the shell changes chrome without
    /// recreating the page, such as when a Duo rotates between the tab bar and rail.
    ///
    /// - Parameter floatsPageTools: The section uses a horizontal tab bar with floating tools.
    func ukRefreshPageTitlePlacement(floatsPageTools: Bool) {
        guard let preference = objc_getAssociatedObject(navigationItem, &pageTitleModeKey) as? UKPageTitleMode else {
            return
        }
        let resolved = UKPageTitlePolicy.resolve(
            preference,
            floatsPageTools: floatsPageTools,
            layout: ukWindowLayout,
            splitPane: ukSplitPane
        )
        navigationItem.largeTitleDisplayMode = resolved.largeTitle
        if #available(iOS 27.0, *) {
            navigationItem.navigationBarMinimization.minimizationBehavior =
                resolved.keepsBarVisible ? .never : .automatic
        }
        navigationItem.style = resolved.style
        if preference.managesCustomTitleView {
            return
        }
        if resolved.paneTitle {
            let identifier = preference.titleIdentifier ?? "fst.navigation.pane-title"
            if let paneTitle = navigationItem.titleView as? UKPaneTitleView,
               paneTitle.matches(
                   instrument: preference.titleIcon,
                   title: navigationItem.title ?? "",
                   subtitle: preference.titleSubtitle,
                   identifier: identifier
               ) {
                paneTitle.visibleSpanProvider = { [weak self] titleView in
                    self?.ukVisiblePaneSpan(in: titleView)
                }
                paneTitle.setNeedsLayout()
            } else {
                let paneTitle = UKPaneTitleView(
                    instrument: preference.titleIcon,
                    title: navigationItem.title ?? "",
                    subtitle: preference.titleSubtitle,
                    identifier: identifier
                )
                paneTitle.visibleSpanProvider = { [weak self] titleView in
                    self?.ukVisiblePaneSpan(in: titleView)
                }
                navigationItem.titleView = paneTitle
            }
        } else if resolved.inlineCustomTitle {
            let identifier = preference.titleIdentifier ?? "fst.navigation.inline-title"
            let alignment: UKInstrumentPageTitleView.HorizontalAlignment =
                floatsPageTools ? .leading : .automatic
            if let titleView = navigationItem.titleView as? UKInstrumentPageTitleView,
               titleView.matches(
                   instrument: preference.titleIcon,
                   title: navigationItem.title ?? "",
                   subtitle: preference.titleSubtitle,
                   alignment: alignment,
                   identifier: identifier
               ) {
                titleView.setNeedsLayout()
            } else {
                navigationItem.titleView = UKInstrumentPageTitleView(
                    instrument: preference.titleIcon,
                    title: navigationItem.title ?? "",
                    subtitle: preference.titleSubtitle,
                    style: .pinned,
                    alignment: alignment,
                    identifier: identifier
                )
            }
        } else if navigationItem.titleView is UKPaneTitleView
                    || navigationItem.titleView is UKInstrumentPageTitleView {
            navigationItem.titleView = nil
        }
    }

    private func ukVisiblePaneSpan(in titleView: UIView) -> CGRect? {
        guard let stack = ukSectionStack, ukSplitPane != nil else {
            return ukWindowVisibleSpan(in: titleView, pane: navigationController?.view ?? view)
        }
        let pane: UIView
        if ukSplitPane == .trailing, let trailing = stack.trailing {
            pane = trailing.view
        } else {
            pane = stack.leading.view
        }
        return ukWindowVisibleSpan(in: titleView, pane: pane)
    }

    private func ukWindowVisibleSpan(in titleView: UIView, pane: UIView) -> CGRect? {
        guard let window = pane.window ?? titleView.window,
              let span = ukWindowLayout.freeSpan(
                  layoutDirection: pane.effectiveUserInterfaceLayoutDirection == .rightToLeft
                      ? .rightToLeft : .leftToRight
              ) else { return nil }
        let free = CGRect(
            x: span.lowerBound, y: window.bounds.minY,
            width: span.upperBound - span.lowerBound, height: window.bounds.height
        )
        let paneFrame = pane.convert(pane.bounds, to: titleView)
        let freeFrame = window.convert(free, to: titleView)
        let visible = paneFrame.intersection(freeFrame)
        return visible.isNull || visible.isEmpty ? paneFrame : visible
    }
}

// MARK: - Pane title

/// The one navigation-bar title for a split pane or instrument page on a vertical bar.
/// Its content stays centered on the pane's visible span, excluding a system rail and
/// clamped inside the title slot UIKit reserves beside its bar items.
@MainActor
final class UKPaneTitleView: UIView {
    /// Returns the free pane span converted to this view's coordinates.
    var visibleSpanProvider: ((UKPaneTitleView) -> CGRect?)?

    private let content: UKInstrumentPageTitleView
    private let instrument: Instrument?
    private let titleText: String
    private let subtitleText: String?
    private let identity: String

    /// Creates a visible-span-aware bar title.
    ///
    /// - Parameters:
    ///   - instrument: Optional leading instrument icon.
    ///   - title: Page title.
    ///   - subtitle: Optional supporting line.
    ///   - identifier: Accessibility identifier.
    init(instrument: Instrument?, title: String, subtitle: String? = nil, identifier: String) {
        self.instrument = instrument
        titleText = title
        subtitleText = subtitle
        identity = identifier
        content = UKInstrumentPageTitleView(
            instrument: instrument, title: title, subtitle: subtitle, style: .pinned,
            identifier: identifier
        )
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = true
        addSubview(content)
        isAccessibilityElement = true
        accessibilityLabel = [title, subtitle].compactMap { $0 }.joined(separator: ", ")
        accessibilityIdentifier = identifier
        accessibilityTraits = .header
        content.isAccessibilityElement = false
        content.accessibilityElementsHidden = true
        showsLargeContentViewer = true
        largeContentTitle = accessibilityLabel
        addInteraction(UILargeContentViewerInteraction())
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKPaneTitleView, _) in
            self.invalidateIntrinsicContentSize()
            self.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: CGSize { UIView.layoutFittingExpandedSize }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Fit to the painted icon + text: targeting the bar width lets the column stack
        // stretch to the 260 pt cap and leaves the visible title off the span's center.
        var size = content.systemLayoutSizeFitting(
            UIView.layoutFittingCompressedSize,
            withHorizontalFittingPriority: .fittingSizeLevel,
            verticalFittingPriority: .fittingSizeLevel
        )
        size.width = min(size.width, max(0, bounds.width))
        size.height = min(size.height, max(0, bounds.height))
        let half = size.width / 2
        let lower = bounds.minX + half
        let upper = bounds.maxX - half
        let requested = visibleSpanProvider?(self)?.midX ?? bounds.midX
        let center = upper >= lower ? min(upper, max(lower, requested)) : bounds.midX
        content.frame = CGRect(
            x: center - half, y: bounds.midY - size.height / 2,
            width: size.width, height: size.height
        )
    }

    override var accessibilityFrame: CGRect {
        get { UIAccessibility.convertToScreenCoordinates(content.bounds, in: content) }
        set { super.accessibilityFrame = newValue }
    }

    /// Whether an installed title already has this identity.
    ///
    /// - Parameters:
    ///   - instrument: Leading instrument icon.
    ///   - title: Page title.
    ///   - subtitle: Optional supporting line.
    ///   - identifier: Accessibility identifier.
    /// - Returns: Whether the title can be retained.
    func matches(instrument: Instrument?, title: String, subtitle: String?, identifier: String) -> Bool {
        self.instrument == instrument && titleText == title
            && subtitleText == subtitle && identity == identifier
    }

    #if DEBUG
    /// The fitted title/content element used by geometry tests.
    var debugContentFrame: CGRect { content.frame }
    #endif
}

// MARK: - Instrument page title

/// A page title with instrument artwork (``InstrumentPageTitle``): the `header` style is
/// the large in-page title with the icon(s) beside or above it; `pinned` is the compact
/// bar title with contained text. One heading element (title and subtitle combined).
final class UKInstrumentPageTitleView: UIView {
    /// Horizontal alignment of the compact title's text column.
    enum HorizontalAlignment: Equatable {
        case automatic
        case leading
    }

    /// ``InstrumentPageTitle/Style``.
    enum Style {
        /// Large in-page title.
        case header
        /// Compact title pinned in the navigation bar.
        case pinned
        /// Decorative combo artwork when the system already names the board.
        case artwork
    }

    private let instruments: [Instrument]
    private let titleText: String
    private let subtitleText: String?
    private let subtitleInstrument: Instrument?
    private let style: Style
    private let alignment: HorizontalAlignment
    private let identity: String
    private var content: UIView?

    /// Creates the title.
    ///
    /// - Parameters:
    ///   - instruments: One instrument draws beside the title, several in a row above it.
    ///   - title: Title text.
    ///   - subtitle: Optional supporting line.
    ///   - subtitleInstrument: Icon before the subtitle.
    ///   - style: `header` or `pinned`.
    ///   - alignment: Horizontal text alignment for a pinned title.
    ///   - identifier: Accessibility identifier.
    init(
        instruments: [Instrument], title: String, subtitle: String? = nil, subtitleInstrument: Instrument? = nil,
        style: Style, alignment: HorizontalAlignment = .automatic, identifier: String
    ) {
        self.instruments = instruments
        self.titleText = title
        self.subtitleText = subtitle
        self.subtitleInstrument = subtitleInstrument
        self.style = style
        self.alignment = alignment
        identity = identifier
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = style != .artwork
        accessibilityElementsHidden = style == .artwork
        accessibilityLabel = [title, subtitle].compactMap { $0 }.joined(separator: ", ")
        accessibilityTraits = .header
        accessibilityIdentifier = identifier
        if style == .pinned {
            showsLargeContentViewer = true
            largeContentTitle = accessibilityLabel
            addInteraction(UILargeContentViewerInteraction())
        }
        rebuild()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKInstrumentPageTitleView, _) in self.rebuild() }
    }

    /// Convenience for a single optional instrument.
    convenience init(
        instrument: Instrument?, title: String, subtitle: String? = nil, subtitleInstrument: Instrument? = nil,
        style: Style, alignment: HorizontalAlignment = .automatic, identifier: String
    ) {
        self.init(
            instruments: instrument.map { [$0] } ?? [], title: title, subtitle: subtitle,
            subtitleInstrument: subtitleInstrument, style: style, alignment: alignment,
            identifier: identifier
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func rebuild() {
        content?.removeFromSuperview()
        let header = style != .pinned
        let iconSide = if header {
            UKFont.scaled(36, relativeTo: .largeTitle, traits: traitCollection)
        } else if subtitleText != nil {
            min(30, UKFont.scaled(28, relativeTo: .headline, traits: traitCollection))
        } else {
            min(30, UKFont.scaled(24, relativeTo: .headline, traits: traitCollection))
        }
        let subtitleSide = UKFont.scaled(header ? 18 : 14, relativeTo: header ? .subheadline : .caption1, traits: traitCollection)
        let outer = UIStackView()
        outer.axis = .horizontal
        outer.spacing = header ? 10 : 6
        outer.alignment = .center
        if instruments.count == 1, let instrument = instruments.first {
            outer.addArrangedSubview(UKInstrumentIconView(instrument, size: iconSide, hidesFromAccessibility: true))
        }
        let column = UIStackView()
        column.axis = .vertical
        column.spacing = header ? 2 : 0
        column.alignment = if header {
            .leading
        } else if alignment == .leading {
            .leading
        } else {
            instruments.count == 1 ? .leading : .center
        }
        if header {
            if instruments.count > 1 {
                let row = UKInstrumentIconRow(instruments: instruments, side: iconSide, spacing: 8)
                column.addArrangedSubview(row)
                column.setCustomSpacing(6, after: row)
            }
            if style != .artwork {
                column.addArrangedSubview(UKLabel(titleText, style: .largeTitle, weight: .bold))
            }
        } else {
            let font = UIFontMetrics(forTextStyle: .headline).scaledFont(
                for: UIFont.systemFont(ofSize: 17, weight: .semibold),
                maximumPointSize: subtitleText == nil ? 24 : 20
            )
            let title = UKRowLabel(
                titleText, font: font, wrapsAtAccessibilitySizes: false
            )
            column.addArrangedSubview(title)
        }
        if let subtitleText {
            let line = UIStackView()
            line.axis = .horizontal
            line.spacing = header ? 6 : 4
            line.alignment = .center
            if let subtitleInstrument {
                line.addArrangedSubview(UKInstrumentIconView(subtitleInstrument, size: subtitleSide, hidesFromAccessibility: true))
            }
            if header {
                line.addArrangedSubview(UKLabel(subtitleText, style: .subheadline))
            } else {
                let label = UKRowLabel(
                    subtitleText,
                    font: UIFontMetrics(forTextStyle: .caption1).scaledFont(
                        for: UIFont.systemFont(ofSize: 12, weight: .regular),
                        maximumPointSize: 15
                    ),
                    color: BrandUIColors.textSecondary,
                    wrapsAtAccessibilitySizes: false
                )
                line.addArrangedSubview(label)
            }
            column.addArrangedSubview(line)
        }
        outer.addArrangedSubview(column)
        outer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(outer)
        NSLayoutConstraint.activate([
            outer.leadingAnchor.constraint(equalTo: leadingAnchor), outer.topAnchor.constraint(equalTo: topAnchor),
            outer.bottomAnchor.constraint(equalTo: bottomAnchor),
            outer.trailingAnchor.constraint(equalTo: trailingAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: header ? 10_000 : 260),
        ])
        content = outer
    }

    /// Whether an installed compact title already has this identity.
    ///
    /// - Parameters:
    ///   - instrument: Optional leading instrument.
    ///   - title: Title text.
    ///   - subtitle: Optional supporting line.
    ///   - alignment: Horizontal text alignment.
    ///   - identifier: Accessibility identifier.
    /// - Returns: Whether the title can be retained.
    func matches(
        instrument: Instrument?, title: String, subtitle: String?,
        alignment: HorizontalAlignment, identifier: String
    ) -> Bool {
        instruments == instrument.map { [$0] } ?? []
            && titleText == title && subtitleText == subtitle
            && self.alignment == alignment && identity == identifier
    }
}

// MARK: - Song header text

/// A song's title and artist as marquees that scroll in step (``SongHeaderText``), with
/// room for details below. Use ``titleView`` to measure the title's bottom edge for the
/// scroll-away bar title (``SongHeaderScrollAway``).
final class UKSongHeaderTextView: UIView {
    /// The title marquee.
    let titleView: UKMarqueeLabel
    /// The artist marquee.
    let artistView: UKMarqueeLabel
    private let syncGroup = UKMarqueeSyncGroup()

    /// Creates the header text.
    ///
    /// - Parameters:
    ///   - title: Song title.
    ///   - artist: Artist name.
    ///   - titleFont: Title font (`.title3.bold()` in the row, `.title2.bold()` in Song Detail).
    ///   - spacing: Vertical spacing.
    ///   - details: Views under the artist.
    init(title: String, artist: String, titleFont: UIFont, spacing: CGFloat, details: [UIView] = []) {
        titleView = UKMarqueeLabel(title, font: titleFont)
        artistView = UKMarqueeLabel(artist, font: UKFont.font(.body))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        titleView.syncGroup = syncGroup
        artistView.syncGroup = syncGroup
        let stack = UIStackView(arrangedSubviews: [titleView, artistView] + details)
        stack.axis = .vertical
        stack.spacing = spacing
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// An instrument-and-text line under a song's artist (``SongBoardLine``): a body-scaled
/// 20 pt icon and a tail-truncating row label.
final class UKSongBoardLine: UIView {
    /// The board line's text.
    let label: UKRowLabel

    /// Creates the line.
    ///
    /// - Parameters:
    ///   - instrument: Icon, or nil for text only.
    ///   - text: The text.
    init(instrument: Instrument?, text: String) {
        label = UKRowLabel(text)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.alignment = .center
        if let instrument {
            stack.addArrangedSubview(UKInstrumentIconView(instrument, size: UKFont.scaled(20, relativeTo: .body), hidesFromAccessibility: true))
        }
        stack.addArrangedSubview(label)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

// MARK: - Leaderboard column slot

/// A leaderboard row column that keeps a fixed width across rows
/// (``LeaderboardColumnSlot``): at least as wide as the section's widest `template`
/// string measured in the bold monospaced-digit `font`, so numbers align down the list.
/// Above accessibility text sizes there is no template and the column shrinks to fit.
final class UKLeaderboardColumnSlot: UIView {
    private let content: UIView
    private let template: String?
    private let style: UIFont.TextStyle
    private var widthConstraint: NSLayoutConstraint?

    /// Creates a slot.
    ///
    /// - Parameters:
    ///   - template: The widest string the column shows (``LeaderboardRowColumns``), or nil.
    ///   - style: The column's text style (`.body` by default).
    ///   - content: The cell content.
    init(template: String?, style: UIFont.TextStyle = .body, content: UIView) {
        self.template = template
        self.style = style
        self.content = content
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor), content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor), content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        applyTemplate()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKLeaderboardColumnSlot, _) in
            self.applyTemplate()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func applyTemplate() {
        widthConstraint?.isActive = false
        widthConstraint = nil
        guard let template, !template.isEmpty, !UKFont.isAccessibilitySize(traitCollection) else { return }
        let bold = UKFont.font(style, weight: .bold, monospacedDigit: true)
        let width = ceil((template as NSString).size(withAttributes: [.font: bold]).width)
        widthConstraint = widthAnchor.constraint(greaterThanOrEqualToConstant: width)
        widthConstraint?.isActive = true
    }
}

/// The leaderboard row metrics the UIKit rows read (``LeaderboardRowMetrics``).
enum UKLeaderboardRowMetrics {
    /// Minimum height of a leaderboard row.
    static var minHeight: CGFloat { LeaderboardRowMetrics.minHeight }
}

// MARK: - Self sizing

/// Self-sizing collection-view cells, measured at the width the layout proposes (the
/// port's "Layout" rule): the cell fits its content to the proposed width with a required
/// horizontal and a flexible vertical priority, so Dynamic Type up to AX5 wraps and grows
/// the row exactly as the SwiftUI list does.
class UKSelfSizingCell: UICollectionViewCell {
    /// Rounding scale for the fitted height. Use the display scale to match pixel-aligned native lists.
    var fittingHeightScale: CGFloat { 1 }
    #if DEBUG
    /// Number of direct self-sizing measurements, for fit-path regression tests.
    private(set) var debugSelfSizingFitCount = 0
    #endif

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        #if DEBUG
        debugSelfSizingFitCount += 1
        #endif
        // Keep the layout's attributes, but don't fit the cell twice at the proposed width.
        let attributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
        attributes.size = CGSize(
            width: layoutAttributes.size.width,
            height: UKSelfSizing.fittingHeight(of: contentView, width: layoutAttributes.size.width, scale: fittingHeightScale)
        )
        return attributes
    }
}

/// A bounded batch of separately fitted native cards, with one collection-cell realization.
/// Each card keeps its own control, accessibility children and measured frame.
class UKFittedCardBatchCell<Card: UIView>: UKSelfSizingCell {
    private(set) var cards: [Card] = []
    private var gap: CGFloat = 0
    private var fit: (width: CGFloat, traits: UITraitCollection, heights: [CGFloat])?
    var didPositionCards: (() -> Void)?

    /// Installs the current cards without detaching views another cell has since claimed.
    ///
    /// - Parameters:
    ///   - next: Native cards in reading order.
    ///   - spacing: Space between cards, not part of any card's action.
    ///   - contentChanged: Invalidate measurements after rebinding retained views.
    func setCards(_ next: [Card], spacing: CGFloat, contentChanged: Bool = false) {
        let same = next.elementsEqual(cards) { $0 === $1 && $0.superview === contentView }
        guard !same || contentChanged || gap != spacing else { return }
        if !same {
            let keep = Set(next.map(ObjectIdentifier.init))
            for card in cards where card.superview === contentView && !keep.contains(ObjectIdentifier(card)) {
                card.removeFromSuperview()
            }
            for card in next {
                card.translatesAutoresizingMaskIntoConstraints = true
                contentView.addSubview(card)
            }
            cards = next
        }
        gap = spacing
        fit = nil
        setNeedsLayout()
    }

    /// The height one card needs at the actual proposed width. Immutable card types may reuse a previous fit.
    func fittedHeight(_ card: Card, width: CGFloat) -> CGFloat {
        UKSelfSizing.fittingHeight(of: card, width: width)
    }

    private func heights(at width: CGFloat) -> [CGFloat] {
        let cacheable = !traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        if cacheable, let fit, fit.width == width && fit.traits == traitCollection { return fit.heights }
        let heights = cards.map { fittedHeight($0, width: width) }
        if cacheable { fit = (width, traitCollection, heights) }
        return heights
    }

    override func preferredLayoutAttributesFitting(_ proposed: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let result = proposed.copy() as! UICollectionViewLayoutAttributes
        guard proposed.size.width > 0 else { return result }
        result.size.height = heights(at: proposed.size.width).reduce(0, +) + CGFloat(max(0, cards.count - 1)) * gap
        return result
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard contentView.bounds.width > 0 else { return }
        var y: CGFloat = 0
        for (card, height) in zip(cards, heights(at: contentView.bounds.width)) {
            card.frame = CGRect(x: 0, y: y, width: contentView.bounds.width, height: height)
            y += height + gap
        }
        didPositionCards?()
    }
}

/// Measurement helpers for self-sizing views.
enum UKSelfSizing {
    /// The height `view` needs at `width`.
    ///
    /// - Parameters:
    ///   - view: The view (its subviews' constraints must be complete).
    ///   - width: The proposed width.
    ///   - scale: Pixels per point for rounding, or 1 to align to whole points.
    /// - Returns: The fitted height, rounded up at the requested scale.
    @MainActor
    static func fittingHeight(of view: UIView, width: CGFloat, scale: CGFloat = 1) -> CGFloat {
        let height = view.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        ).height
        return ceil(height * scale) / scale
    }

    /// Temporarily exposes a stack's arranged subviews at their unconstrained heights.
    ///
    /// - Parameters:
    ///   - stack: Stack whose hidden arranged subviews need measurement.
    ///   - measure: Measurements to perform after `UIStackView` clears its hiding constraints.
    /// - Returns: The measurement result, after the original visibility is restored.
    @MainActor
    static func withUnhiddenArrangedSubviews<Result>(
        in stack: UIStackView, _ measure: () -> Result
    ) -> Result {
        let hidden = stack.arrangedSubviews.map(\.isHidden)
        for view in stack.arrangedSubviews { view.isHidden = false }
        stack.updateConstraintsIfNeeded()
        defer {
            for (view, wasHidden) in zip(stack.arrangedSubviews, hidden) {
                view.isHidden = wasHidden
            }
            stack.updateConstraintsIfNeeded()
        }
        return measure()
    }
}
#endif
