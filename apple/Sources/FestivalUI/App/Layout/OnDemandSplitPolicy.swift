import FestivalAppSupport
import CoreGraphics
import Foundation
import SwiftUI

// MARK: - On-demand split policy

/// Pure rules for the on-demand split (`.agents/design/apple/split-view.md`, operator
/// 2026-10-04): a list page starts full width; selecting one of its items splits the
/// content area 50/50 at its exact vertical midpoint (iPhone Duo: at the hinge) and shows
/// the item in the trailing half; closing returns to full width.
///
/// The section's single `[AppRoute]` path stays the only navigation state. When the
/// window allows a split, the path is *viewed* as `list + detail`: the leading pane's
/// stack shows `list`, the trailing pane's stack shows `detail`. Everywhere else the
/// whole path is one pushed stack, so rotating, resizing or folding never loses the
/// open item: it is simply pushed (portrait) or lifted into the trailing pane again.
///
/// | List page (leading pane top) | Detail roots (trailing pane) |
/// |---|---|
/// | Rivals root, `.rivals`, `.allRivals` | `.rivalDetail` |
/// | Compete root, `.compete` | `.rivalDetail`, Full/Combo Rankings and `.allRivals` (UIKit only) |
/// | Leaderboards root, `.leaderboards` | `.fullRankings`, `.bandRankings`; `.player`, `.band` (full page) |
/// | `.songDetail` | `.songLeaderboard`, `.songBandLeaderboard` (issue #367), `.playerHistory` |
/// | Settings root | `.licenses`, `.settingsTopic` (issue #371) |
///
/// **Settings is always split** (issue #371, owner-approved `split-panes` variant): while
/// the window allows a split, its trailing pane stays on screen with a centred placeholder
/// (``ListPage/placeholder``) until a row opens a topic, and no Close button shows on it.
///
/// Songs, Song Leaderboard, Song Band Leaderboard, Full and Band Rankings, Item Shop,
/// Suggestions, Statistics, Band Detail, Player Bands and Rivalry are not list-page
/// roots: what they push opens full width. Compete splits its rival rows on every
/// renderer; UIKit also keeps direct Full/Combo Rankings and All Rivals routes in its
/// trailing pane (issue #369). On phones, Compete can also host the hidden Leaderboards
/// or Rivals route at the start of its path; that route then becomes the list page and
/// applies its own split rules.
///
/// **Profiles are full pages** (issue #352, agent decision the owner may override):
/// a player or band profile never sits in a half pane. Opened from the list page it
/// covers the whole width, and opened inside the trailing pane (Full Rankings beside
/// Leaderboards, a song board beside Song Detail) the trailing pane widens over the list
/// page. The list page stays alive, hidden, behind it, so Back returns to it with its
/// place kept (``Cover``).
enum OnDemandSplitPolicy {
    /// Which Apple renderer consumes the route cut.
    enum Renderer: Sendable, Equatable {
        /// iOS, iPadOS and iPhone Duo's UIKit shell.
        case uikit
        /// The native macOS shell.
        case desktop

        /// The renderer compiled into this product build.
        static var current: Self {
            #if os(iOS)
            .uikit
            #else
            .desktop
            #endif
        }
    }

    /// A page whose items open in the trailing pane.
    enum ListPage: Sendable, Equatable {
        /// Rivals hub or All Rivals.
        case rivals
        /// The Compete hub: its rival rows open Rival Detail beside it (issue #369).
        case compete
        /// The Leaderboards overview (instrument and band cards).
        case leaderboards
        /// Song Detail (its full instrument and band leaderboards and score history).
        case songDetail
        /// The Settings list (iPad, iPhone Duo; the Mac has a Settings window).
        case settings

        /// Whether a route pushed from this page opens in the trailing pane.
        ///
        /// - Parameter route: Route pushed directly from the list page.
        /// - Parameter renderer: Apple renderer consuming the route cut.
        /// - Returns: True for this page's detail routes.
        func accepts(_ route: AppRoute, renderer: Renderer = .current) -> Bool {
            switch (self, route) {
            case (.rivals, .rivalDetail), (.compete, .rivalDetail),
                 (.leaderboards, .fullRankings), (.leaderboards, .bandRankings),
                 (.leaderboards, .player), (.leaderboards, .band),
                 (.songDetail, .songLeaderboard), (.songDetail, .songBandLeaderboard),
                 (.songDetail, .playerHistory),
                 (.settings, .licenses), (.settings, .settingsTopic):
                true
            case (.compete, .fullRankings), (.compete, .fullComboRankings), (.compete, .allRivals):
                renderer == .uikit
            default:
                false
            }
        }

        /// What the trailing pane shows while nothing is open, for a list page that keeps
        /// its trailing pane on screen; nil for pages that start full width.
        ///
        /// Settings is a list/detail page wherever the window allows a split (issue #371,
        /// owner: "right side should have vertical centered {Settings Icon} under that
        /// 'Settings' under that 'Select a setting to see more options here'").
        var placeholder: Placeholder? {
            switch self {
            case .settings:
                Placeholder(
                    title: "Settings", systemImage: "gearshape",
                    subtitle: "Select a setting to see more options here",
                    accessibilityIdentifier: "fst.settings.placeholder"
                )
            default:
                nil
            }
        }
    }

    /// The trailing pane's centred empty state while nothing is open (``ListPage/placeholder``),
    /// drawn with the canonical `FestivalEmptyState` (pattern `empty-error-states` R5).
    struct Placeholder: Sendable, Equatable {
        /// Short headline.
        let title: String
        /// Decorative SF Symbol above the title (the section's own symbol).
        let systemImage: String
        /// The next step.
        let subtitle: String
        /// Test identifier.
        let accessibilityIdentifier: String
    }

    /// What the trailing pane shows.
    enum TrailingContent: Sendable, Equatable {
        /// No trailing pane: the list page fills the width (or one stack, no split).
        case none
        /// The list page's placeholder while nothing is open.
        case placeholder(Placeholder)
        /// The open item.
        case item(AppRoute)
    }

    /// What the trailing pane shows for a cut while the window allows a split.
    ///
    /// - Parameters:
    ///   - cut: The path's cut, or nil (no list page on top).
    ///   - allowsSplit: Whether the window allows a split now.
    /// - Returns: The open item, the page's placeholder while nothing is open, or none.
    static func trailingContent(cut: Cut?, allowsSplit: Bool) -> TrailingContent {
        guard allowsSplit, let cut else { return .none }
        if let selection = cut.selection { return .item(selection) }
        return cut.page.placeholder.map(TrailingContent.placeholder) ?? .none
    }

    /// A path cut at its first detail route.
    struct Cut: Sendable, Equatable {
        /// Routes pushed in the leading pane (its root is the section root).
        let list: [AppRoute]
        /// The trailing pane: the detail root first, then deeper pushes. Empty while
        /// nothing is open (the list page is full width).
        let detail: [AppRoute]
        /// The list page on top of the leading pane.
        let page: ListPage
        /// The shell interpreting the detail routes.
        private let renderer: Renderer

        /// Creates the list and detail paths for the given renderer.
        init(list: [AppRoute], detail: [AppRoute], page: ListPage, renderer: Renderer = .current) {
            self.list = list
            self.detail = detail
            self.page = page
            self.renderer = renderer
        }

        /// The open item's route, if any.
        var selection: AppRoute? { detail.first }

        /// How the open item shares the split with the list page.
        var cover: Cover {
            guard let selection else { return .none }
            if OnDemandSplitPolicy.isFullPage(selection) { return .overList }
            if renderer == .uikit, detail.dropFirst().contains(.statistics) {
                switch selection {
                case .fullRankings, .fullComboRankings, .songLeaderboard:
                    return .overSplit
                default:
                    break
                }
            }
            return detail.contains(where: OnDemandSplitPolicy.isFullPage) ? .overSplit : .none
        }
    }

    /// Whether the trailing pane covers the list page (issue #352: profiles are full
    /// pages). A covered list page stays alive behind it, hidden from sight, touch and
    /// assistive technologies, so Back returns to it with its place kept.
    enum Cover: Sendable, Equatable {
        /// Side by side, or nothing open.
        case none
        /// A profile pushed inside the trailing pane (Full Rankings › player): the pane
        /// widens over the whole split and the hidden list page keeps its half width.
        case overSplit
        /// The open item is itself a profile (Leaderboards › player): it covers the
        /// whole width and the hidden list page keeps the full width it had. iOS pushes
        /// it on the leading stack instead (a real push, with the system Back and its
        /// edge swipe); the Mac covers the list in the trailing pane.
        case overList
    }

    /// Whether a route is a full page that never sits in a half pane: a player or band
    /// profile (issue #352).
    ///
    /// - Parameter route: Any route.
    /// - Returns: True for `.player` and `.band`.
    static func isFullPage(_ route: AppRoute) -> Bool {
        switch route {
        case .player, .band: true
        default: false
        }
    }

    /// Narrowest pane: each half must be at least this wide for the split to apply.
    static let minimumPaneWidth: CGFloat = 360

    // MARK: Path cut

    /// The list page a section's root screen is, if any.
    ///
    /// - Parameter section: Root section.
    /// - Returns: Rivals, Compete, Leaderboards or Settings; nil for every other root.
    static func rootPage(of section: FestivalSection) -> ListPage? {
        switch section {
        case .rivals: .rivals
        case .compete: .compete
        case .leaderboards: .leaderboards
        case .settings: .settings
        default: nil
        }
    }

    /// The list page a pushed route is, if any.
    ///
    /// - Parameter route: A route in a section path.
    /// - Returns: The list page kind, or nil for pages that never split.
    static func page(of route: AppRoute) -> ListPage? {
        switch route {
        case .rivals, .allRivals: .rivals
        case .compete: .compete
        case .leaderboards: .leaderboards
        case .songDetail: .songDetail
        default: nil
        }
    }

    /// Cut a section path at its first detail route.
    ///
    /// The detail starts at the first route pushed directly from a list page that the
    /// page accepts. Without one the cut has an empty detail while a list page is on
    /// top (rows then open the trailing pane), else there is no cut.
    ///
    /// - Parameters:
    ///   - section: Section owning the path.
    ///   - path: The section's navigation path.
    ///   - renderer: Apple renderer consuming the route cut.
    /// - Returns: The cut, or nil when the top page is not a list page.
    static func cut(
        section: FestivalSection, path: [AppRoute], renderer: Renderer = .current
    ) -> Cut? {
        var owner = rootPage(of: section)
        for (index, route) in path.enumerated() {
            if let page = owner, page.accepts(route, renderer: renderer) {
                return Cut(list: Array(path[..<index]), detail: Array(path[index...]), page: page, renderer: renderer)
            }
            owner = page(of: route)
        }
        return owner.map { Cut(list: path, detail: [], page: $0, renderer: renderer) }
    }

    /// The section path after the leading pane's stack writes its path.
    ///
    /// An unchanged list keeps the open item; anything else (a pop, or a push of a
    /// page that is not a detail, such as Songs from Song Detail) replaces the path, so
    /// the open item closes with the list page it belonged to. A detail route pushed
    /// by a plain link stays in the new path and the cut lifts it into the trailing pane.
    ///
    /// - Parameters:
    ///   - newList: Path the leading pane's stack wrote.
    ///   - path: Current section path.
    ///   - section: Section owning the path.
    ///   - renderer: Apple renderer consuming the route cut.
    /// - Returns: The new section path.
    static func path(
        settingList newList: [AppRoute], in path: [AppRoute], section: FestivalSection,
        renderer: Renderer = .current
    ) -> [AppRoute] {
        guard let cut = cut(section: section, path: path, renderer: renderer), newList == cut.list else { return newList }
        return path
    }

    /// The section path after the trailing pane's stack writes its path (every route
    /// after the detail root).
    ///
    /// - Parameters:
    ///   - tail: Path the trailing pane's stack wrote.
    ///   - path: Current section path.
    ///   - section: Section owning the path.
    ///   - renderer: Apple renderer consuming the route cut.
    /// - Returns: The new path; unchanged while nothing is open.
    static func path(
        settingDetailTail tail: [AppRoute], in path: [AppRoute], section: FestivalSection,
        renderer: Renderer = .current
    ) -> [AppRoute] {
        guard let cut = cut(section: section, path: path, renderer: renderer), let root = cut.selection else { return path }
        return cut.list + [root] + tail
    }

    /// The section path after selecting a list row: the list page plus the row's route
    /// (replacing any open item).
    ///
    /// - Parameters:
    ///   - route: The row's detail route.
    ///   - path: Current section path.
    ///   - section: Section owning the path.
    ///   - renderer: Apple renderer consuming the route cut.
    /// - Returns: The new path.
    static func path(
        selecting route: AppRoute, in path: [AppRoute], section: FestivalSection,
        renderer: Renderer = .current
    ) -> [AppRoute] {
        (cut(section: section, path: path, renderer: renderer)?.list ?? path) + [route]
    }

    /// The section path after closing the trailing pane (close button, Escape).
    ///
    /// - Parameters:
    ///   - path: Current section path.
    ///   - section: Section owning the path.
    ///   - renderer: Apple renderer consuming the route cut.
    /// - Returns: The list-only path, or nil when nothing is open.
    static func pathClosingDetail(
        _ path: [AppRoute], section: FestivalSection, renderer: Renderer = .current
    ) -> [AppRoute]? {
        guard let cut = cut(section: section, path: path, renderer: renderer), cut.selection != nil else { return nil }
        return cut.list
    }

    /// The section path after Back on the leading pane's page (issue #347): an open
    /// item closes first and the list page stays; with nothing open, the list page pops.
    ///
    /// - Parameters:
    ///   - path: Current section path.
    ///   - section: Section owning the path.
    ///   - renderer: Apple renderer consuming the route cut.
    /// - Returns: The new path, or nil when the leading pane is at its section root.
    static func pathAfterListBack(
        _ path: [AppRoute], section: FestivalSection, renderer: Renderer = .current
    ) -> [AppRoute]? {
        if let closed = pathClosingDetail(path, section: section, renderer: renderer) { return closed }
        let list = cut(section: section, path: path, renderer: renderer)?.list ?? path
        return list.isEmpty ? nil : Array(list.dropLast())
    }

    // MARK: Geometry

    /// Where the two panes sit in the split's container.
    struct Geometry: Sendable, Equatable {
        /// Leading pane width (container leading edge to the divider band).
        let leadingWidth: CGFloat
        /// Divider band width: 1 pt at a midpoint, the hinge's own width on iPhone Duo.
        let dividerWidth: CGFloat
        /// Trailing pane width (divider band to the container trailing edge).
        let trailingWidth: CGFloat
        /// The divider band's centre in window coordinates.
        let dividerMidX: CGFloat
        /// Whether the band is a vertical hinge (iPhone Duo) rather than a midpoint.
        var isHinge = false
    }

    /// What the split needs to know about its container and window.
    struct Context: Sendable, Equatable {
        /// The split container's frame in window coordinates (leading-edge x).
        var container: CGRect
        /// Whether the window is landscape (iOS) or the platform has no portrait rule (Mac).
        var isLandscape: Bool
        /// Whether the window is regular width and height (iOS) or a Mac window.
        var isRegular: Bool
        /// A vertical hinge (iPhone Duo book-pose fold) in window coordinates, if any.
        var hinge: CGRect?
        /// The window's free horizontal span (inside the safe area, without the iPhone
        /// Duo vertical bar) in window coordinates; nil to use the whole container.
        var freeSpan: ClosedRange<CGFloat>?
    }

    /// The width of the divider band at a midpoint (no hinge).
    static let midpointDividerWidth: CGFloat = 1

    /// Whether the divider band draws its 1 pt hairline.
    ///
    /// The panes are separated by the band's space and each pane's full-page margins, not
    /// by a drawn line (owner #344: "Split View should not have visible vertical splitter
    /// component"). Increase Contrast restores the hairline at a midpoint (HIG
    /// Accessibility: provide a higher-contrast scheme when Increase Contrast is on); a
    /// hinge never draws one, the fold itself divides the panes.
    ///
    /// - Parameters:
    ///   - geometry: The open split's geometry.
    ///   - increasedContrast: Whether the system's or the app's Increase Contrast
    ///     setting is on (#480).
    /// - Returns: True to draw the hairline at the band's centre.
    static func drawsDividerLine(_ geometry: Geometry, increasedContrast: Bool) -> Bool {
        increasedContrast && !geometry.isHinge
    }

    /// The panes for a container, or nil when the split does not apply.
    ///
    /// The divider band is the hinge when a vertical hinge crosses the container (book
    /// pose), else 1 pt centred on the midpoint of the container's free space: the part
    /// of it inside ``Context/freeSpan``, so a flat iPhone Duo divides the content beside
    /// its vertical bar in half rather than at the hinge (owner, issue #361). Each pane
    /// runs from a container edge to the band, so the vertical bar stays inside its pane.
    /// The split applies in landscape, regular windows only, and only while each pane is
    /// at least ``minimumPaneWidth`` wide.
    ///
    /// - Parameter context: Container, orientation, size class and hinge.
    /// - Returns: The pane geometry, or nil (one full-width stack).
    static func geometry(_ context: Context) -> Geometry? {
        let box = context.container
        guard context.isLandscape, context.isRegular, box.width > 0 else { return nil }
        var band: ClosedRange<CGFloat>
        var isHinge = false
        if let hinge = context.hinge, hinge.height >= hinge.width,
           hinge.midX > box.minX, hinge.midX < box.maxX {
            band = hinge.minX...hinge.maxX
            isHinge = true
        } else {
            let mid = freeMidX(container: box, freeSpan: context.freeSpan)
            band = mid...mid
        }
        if band.upperBound - band.lowerBound < midpointDividerWidth {
            let mid = (band.lowerBound + band.upperBound) / 2
            band = (mid - midpointDividerWidth / 2)...(mid + midpointDividerWidth / 2)
        }
        let leading = band.lowerBound - box.minX
        let trailing = box.maxX - band.upperBound
        guard leading >= minimumPaneWidth, trailing >= minimumPaneWidth else { return nil }
        return Geometry(
            leadingWidth: leading, dividerWidth: band.upperBound - band.lowerBound,
            trailingWidth: trailing, dividerMidX: (band.lowerBound + band.upperBound) / 2,
            isHinge: isHinge
        )
    }

    /// The part of a split container's frame that ``geometry(_:)`` reads: its leading
    /// edge and width, with the vertical extent zeroed.
    ///
    /// The split stack stores only this, so a height change never re-runs it. On iOS 26 the
    /// tab bar minimizes as a list scrolls down and expands at the top, which changes the
    /// container's height (673 ↔ 729 pt on an iPhone 17 Pro), and the stack re-ran in the
    /// middle of every large-title transition (issue #383).
    ///
    /// - Parameter frame: The container's frame in window coordinates.
    /// - Returns: A zero-height rectangle at `frame`'s leading edge, as wide as `frame`.
    static func horizontalSpan(of frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: 0, width: frame.width, height: 0)
    }

    /// The midpoint of the part of `container` inside `freeSpan`, or of the whole
    /// container when there is no free span or it misses the container.
    ///
    /// - Parameters:
    ///   - container: The split container in window coordinates.
    ///   - freeSpan: The window's free horizontal span, if known.
    /// - Returns: The x of the free space's midpoint, in window coordinates.
    static func freeMidX(container: CGRect, freeSpan: ClosedRange<CGFloat>?) -> CGFloat {
        guard let freeSpan else { return container.midX }
        let lower = max(container.minX, freeSpan.lowerBound)
        let upper = min(container.maxX, freeSpan.upperBound)
        return upper > lower ? (lower + upper) / 2 : container.midX
    }

    // MARK: - Window changes (fold, rotation, resize)

    /// Whether the window allows a split, and whether its container has been measured.
    struct WindowState: Sendable, Equatable {
        /// The split container has a non-zero measured width.
        var measured: Bool
        /// ``geometry(_:)`` returns panes for the window.
        var allowsSplit: Bool
    }

    /// Whether a change in what the window allows waits a run-loop turn before the
    /// stacks change shape.
    ///
    /// Folding iPhone Duo with a split open (#346) moved the window to the outer display,
    /// changed its size class, pushed the open item onto the leading stack and removed the
    /// trailing stack, all in one animated update: the outer display stayed black until
    /// unfolded. As for the tab set (`ShellPresentation.applying`), the split keeps its
    /// shape while the window changes and applies the new one, unanimated, a turn later.
    /// The first measurement applies at once, so launch never shows a pushed frame first.
    ///
    /// - Parameters:
    ///   - old: The window state before the change.
    ///   - new: The window state after it.
    /// - Returns: True when the change should apply one run-loop turn later.
    static func defersWindowChange(from old: WindowState, to new: WindowState) -> Bool {
        old.measured && new.measured && old.allowsSplit != new.allowsSplit
    }

    /// The panes to lay out while a window change may be pending.
    ///
    /// - Parameters:
    ///   - live: The panes the window allows now, or nil.
    ///   - held: The last panes the window allowed, or nil.
    ///   - applied: Whether the applied shape is split; nil before the first one.
    /// - Returns: `live` once applied; while a collapse is pending, `held` (the stacks keep
    ///   their shape); while an expansion is pending, nil (one stack).
    static func appliedGeometry(live: Geometry?, held: Geometry?, applied: Bool?) -> Geometry? {
        switch applied {
        case nil: live
        case true?: live ?? held
        case false?: nil
        }
    }

    /// The context an iOS split reads from the published window layout.
    ///
    /// - Parameters:
    ///   - layout: Published window layout.
    ///   - container: The split container's frame in window coordinates.
    ///   - layoutDirection: The split's layout direction (which side the safe-area
    ///     insets are on in window coordinates).
    ///   - containerExcludesVerticalBar: True when the native tab container already
    ///     measures the span beside the rail, as on iPhone Duo in SwiftUI.
    /// - Returns: The context (landscape, regular in both dimensions, the Duo book-pose
    ///   hinge, the window's free span).
    static func context(
        layout: DeviceLayout, container: CGRect, layoutDirection: LayoutDirection = .leftToRight,
        containerExcludesVerticalBar: Bool = false
    ) -> Context {
        Context(
            container: container,
            isLandscape: layout.orientation == .landscape,
            isRegular: layout.windowWidthClass == .regular && layout.heightClass == .regular,
            hinge: layout.splitHinge,
            freeSpan: containerExcludesVerticalBar ? nil : layout.freeSpan(layoutDirection: layoutDirection)
        )
    }
}
