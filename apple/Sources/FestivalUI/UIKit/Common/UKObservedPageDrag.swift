#if os(iOS)
import FestivalAppSupport
import OSLog
import UIKit

// MARK: - Fixed, non-identifying Instruments contract

/// Numeric route codes read by `tools/live_flick_score.py` (`PAGES`). Never put an associated `AppRoute` value in the trace.
enum UKObservedScrollPage: Int32, CaseIterable {
    case songs = 1, fullRankings, fullComboRankings, compete, songDetail, songLeaderboard, songBandLeaderboard
    case bandRankings, playerProfile, statistics, rivals, allRivals, rivalDetail, rivalry, suggestions, shop
    case playerBands, bandDetail, playerHistory, settings, globalSearch, privacyPolicy, notifications, songPaths, leaderboards
    case songsFilter = 26, songsSort, suggestionsFilter, songsFilterSub

    @MainActor
    static func resolve(_ controller: UIViewController.Type, route: AppRoute?) -> Self? {
        switch (controller, route) {
        case (is UKSongsViewController.Type, nil): .songs
        case (is UKFullRankingsViewController.Type, .fullRankings?): .fullRankings
        case (is UKFullRankingsViewController.Type, .fullComboRankings?): .fullComboRankings
        case (is UKCompeteViewController.Type, nil), (is UKCompeteViewController.Type, .compete?): .compete
        case (is UKSongDetailViewController.Type, .songDetail?): .songDetail
        case (is UKSongLeaderboardViewController.Type, .songLeaderboard?): .songLeaderboard
        case (is UKSongBandLeaderboardViewController.Type, .songBandLeaderboard?): .songBandLeaderboard
        case (is UKBandRankingsViewController.Type, .bandRankings?): .bandRankings
        case (is UKStatisticsViewController.Type, nil), (is UKStatisticsViewController.Type, .statistics?): .statistics
        case (is UKPlayerProfileViewController.Type, .player?): .playerProfile
        case (is UKRivalsViewController.Type, nil), (is UKRivalsViewController.Type, .rivals?): .rivals
        case (is UKAllRivalsViewController.Type, .allRivals?): .allRivals
        case (is UKRivalDetailViewController.Type, .rivalDetail?): .rivalDetail
        case (is UKRivalryViewController.Type, .rivalry?): .rivalry
        case (is UKSuggestionsViewController.Type, nil), (is UKSuggestionsViewController.Type, .suggestions?): .suggestions
        case (is UKShopViewController.Type, nil), (is UKShopViewController.Type, .shop?): .shop
        case (is UKPlayerBandsViewController.Type, .playerBands?): .playerBands
        case (is UKBandDetailViewController.Type, .band?): .bandDetail
        case (is UKPlayerHistoryViewController.Type, .playerHistory?): .playerHistory
        case (is UKSettingsViewController.Type, nil): .settings
        case (is UKGlobalSearchViewController.Type, nil): .globalSearch
        case (is UKPrivacyPolicyViewController.Type, nil): .privacyPolicy
        case (is UKNotificationsViewController.Type, nil): .notifications
        case (is UKSongPathsViewController.Type, nil): .songPaths
        case (is UKLeaderboardsViewController.Type, nil), (is UKLeaderboardsViewController.Type, .leaderboards?): .leaderboards
        case (is UKSongsFilterSheetController.Type, nil): .songsFilter
        case (is UKSongsSortSheetController.Type, nil): .songsSort
        case (is UKSuggestionsFilterViewController.Type, nil): .suggestionsFilter
        case (is UKModalSubpage.Type, nil): .songsFilterSub
        default: nil
        }
    }

    /// The actual viewport and a proof of loaded content, independent of the page's title.
    private var contract: (viewport: String?, proof: [String]) {
        switch self {
        case .songs: ("fst.songs.list", ["fst.songs.row."])
        case .fullRankings, .fullComboRankings: ("fst.full-rankings.rows", ["fst.full-rankings.ranked-count", "fst.full-rankings.row."])
        case .compete: ("fst.rivals.page.scroll", ["fst.compete.leaderboard-card."])
        case .songDetail: ("fst.song-detail.scroll", ["fst.song-detail.hero-title"])
        case .songLeaderboard: ("fst.song-leaderboard.rows", ["fst.song-leaderboard.row."])
        case .songBandLeaderboard: ("fst.song-band-leaderboard.rows", ["fst.song-band-leaderboard.row."])
        case .bandRankings: ("fst.band-rankings.rows", ["fst.band-rankings.row."])
        case .playerProfile, .statistics: ("fst.player.available", ["fst.player.overview"])
        case .rivals: ("fst.rivals.page.scroll", ["fst.rivals.song-card."])
        case .allRivals: ("fst.rivals.page.scroll", ["fst.all-rivals.row."])
        case .rivalDetail: ("fst.rivals.page.scroll", ["fst.rival-detail.category."])
        case .rivalry: ("fst.rivals.page.scroll", ["fst.rivalry.song."])
        case .suggestions: ("fst.suggestions.list", ["fst.suggestions.row."])
        case .shop: ("fst.shop.list", ["fst.shop.song.", "fst.shop.row."])
        case .playerBands: ("fst.player-bands.list", ["fst.player-bands.row."])
        case .bandDetail: (nil, ["fst.band.members-section"])
        case .playerHistory: ("fst.history", ["fst.history.row."])
        case .settings: ("fst.settings.page.scroll", ["fst.settings.privacy-policy"])
        case .globalSearch: (nil, ["fst.global-search.result.song"])
        case .privacyPolicy: ("fst.privacy-policy.content", ["fst.privacy-policy.effective-date"])
        case .notifications: ("fst.notifications.list", ["fst.notifications.row."])
        case .songPaths: ("fst.paths.text.", ["fst.paths.activation."])
        case .leaderboards: ("fst.leaderboards.list", [])
        case .songsFilter: ("fst.songs.filter.form", ["fst.songs.filter."])
        case .songsFilterSub: ("fst.songs.filter.form", ["fst.songs.filter."])
        case .songsSort: ("fst.songs.sort.form", ["fst.songs.sort."])
        case .suggestionsFilter: ("fst.suggestions.filter.form", ["fst.suggestions.filter.type."])
        }
    }

    /// Rejects alternate owners and loading, empty and error states.
    ///
    /// - Parameters:
    ///   - scroll: Candidate viewport.
    ///   - controller: Controller that owns the viewport.
    ///   - requireScrollable: Whether transition-ready but finite sheets must have vertical range.
    /// - Returns: Whether the viewport is populated and belongs to this page.
    @MainActor
    func hasProof(
        _ scroll: UIScrollView,
        in controller: UIViewController,
        requireScrollable: Bool = true
    ) -> Bool {
        if self == .songsFilterSub,
           !Self.isTopmostSongsFilterSubpage(controller) {
            return false
        }
        let inset = scroll.adjustedContentInset
        let minimumOffset = -inset.top
        let maximumOffset = scroll.contentSize.height - scroll.bounds.height + inset.bottom
        guard minimumOffset.isFinite, maximumOffset.isFinite,
              !requireScrollable || maximumOffset > minimumOffset + 1 else {
            return false
        }
        let (viewport, prefixes) = contract
        if self == .songPaths {
            guard scroll.accessibilityIdentifier?.hasPrefix("fst.paths.text.") == true else { return false }
        } else if let viewport {
            let isUnidentifiedLegacySheet =
                scroll.accessibilityIdentifier == nil
                    && (self == .songsFilter || self == .songsSort
                        || self == .suggestionsFilter || self == .songsFilterSub)
            guard scroll.accessibilityIdentifier == viewport || isUnidentifiedLegacySheet else { return false }
        } else if self == .bandDetail {
            guard scroll.superview === controller.viewIfLoaded else { return false }
        } else if !(scroll is UICollectionView) { return false }
        if self == .songsFilter || self == .songsSort
            || self == .suggestionsFilter || self == .songsFilterSub {
            return true
        }
        if let overview = controller as? UKLeaderboardsViewController { return overview.ukHasRankedOverviewContent }
        if let rankings = controller as? UKFullRankingsViewController { return rankings.ukDisplaysRankedRows(in: scroll) }
        if let board = controller as? UKSongBoardViewController { return board.ukDisplaysBoardRows(in: scroll) }
        if let suggestions = controller as? UKSuggestionsViewController { return suggestions.ukDisplaysSuggestedRows(in: scroll) }
        var queue: [(UIView, Int)]
        if let collection = scroll as? UICollectionView {
            queue = collection.visibleCells.prefix(16).map { ($0, 0) }
        } else {
            queue = [(scroll, 0)]
        }
        var index = 0
        while index < queue.count {
            let (view, depth) = queue[index]
            index += 1
            guard !view.isHidden, view.alpha > 0.01 else { continue }
            if let id = view.accessibilityIdentifier, prefixes.contains(where: id.hasPrefix) { return true }
            if depth < 32, queue.count < 512 {
                queue.append(contentsOf: view.subviews.prefix(512 - queue.count).map { ($0, depth + 1) })
            }
        }
        return false
    }

    /// Resolves the controller-collision rule for Songs Filter's shared sub-page scroll ID.
    ///
    /// - Parameter controller: The scroll-owning candidate controller.
    /// - Returns: Whether it is the pushed top controller of a Songs Filter navigation stack.
    @MainActor
    static func isTopmostSongsFilterSubpage(_ controller: UIViewController) -> Bool {
        guard controller is UKModalSubpage,
              let navigation = controller.navigationController,
              navigation.viewControllers.count > 1,
              navigation.topViewController === controller,
              navigation.viewControllers.first is UKSongsFilterSheetController else {
            return false
        }
        return true
    }
}

// MARK: - Passive drag witness

/// Records a natural pan in Instruments only. It never schedules a frame, navigates, requests data or writes to the device.
@MainActor
final class UKObservedPageDrag {
    fileprivate static let log = OSLog(subsystem: "com.sfenton.fst.page-scroll", category: .dynamicTracing)
    private weak var originalView: UIScrollView?
    private weak var originalController: UIViewController?
    private weak var originalWindow: UIWindow?
    private let id = OSSignpostID(log: UKObservedPageDrag.log)
    private let page: UKObservedScrollPage
    private let initialOffset: CGFloat
    private let viewport: CGSize
    private let range: ClosedRange<CGFloat>
    private var finished = false
    private init(_ scroll: UIScrollView, _ controller: UIViewController, _ page: UKObservedScrollPage,
                 _ range: ClosedRange<CGFloat>) {
        originalView = scroll
        originalController = controller
        originalWindow = scroll.window
        self.page = page
        self.range = range
        initialOffset = scroll.contentOffset.y
        viewport = scroll.bounds.size
    }

    /// Called only at a native pan transition. Unrecognized or unproven surfaces emit nothing.
    static func begin(scrollView: UIScrollView) -> UKObservedPageDrag? {
        guard log.signpostsEnabled else { return nil }
        #if targetEnvironment(simulator) || targetEnvironment(macCatalyst)
        return nil
        #else
        guard scrollView.isTracking, scrollView.panGestureRecognizer.state == .began,
              let (controller, page, range) = eligibility(scrollView) else { return nil }
        let witness = UKObservedPageDrag(scrollView, controller, page, range)
        os_signpost(.begin, log: log, name: "NativePageDrag", signpostID: witness.id, "route=%{public}d", page.rawValue)
        return witness
        #endif
    }

    /// A matching release must retain the viewport, readable content and scrollable range and actually move it.
    func finish(scrollView: UIScrollView?, completed: Bool) {
        guard !finished else { return }
        finished = true
        var valid: Int32 = 0
        var delta: CGFloat = 0
        if let scrollView, scrollView === originalView {
            let raw = scrollView.contentOffset.y - initialOffset
            if raw.isFinite, abs(raw) < CGFloat(Int32.max) {
                delta = raw
            }
        }
        if completed, let scrollView, scrollView === originalView, scrollView.window === originalWindow,
           let (controller, endPage, endRange) = Self.eligibility(scrollView), controller === originalController,
           endPage == page, scrollView.bounds.size == viewport,
           Self.provesTravel(from: initialOffset, to: scrollView.contentOffset.y, was: range, now: endRange) {
            valid = 1
        }
        os_signpost(.end, log: Self.log, name: "NativePageDrag", signpostID: id,
                    "route=%{public}d completed=%{public}d travel=%{public}d",
                    page.rawValue, valid, Int32(delta.rounded()))
    }

    /// Self-sizing can refine an offscreen bottom by a few points. Neither measured offset may have been clamped.
    static func provesTravel(from start: CGFloat, to end: CGFloat, was: ClosedRange<CGFloat>,
                             now: ClosedRange<CGFloat>) -> Bool {
        let travel = abs(end - start)
        let overlapLow = max(was.lowerBound, now.lowerBound) - 0.5
        let overlapHigh = min(was.upperBound, now.upperBound) + 0.5
        return travel.isFinite && travel >= 8 && travel < CGFloat(Int32.max)
            && abs(was.lowerBound - now.lowerBound) <= 0.5
            && abs(was.upperBound - now.upperBound) <= max(0.5, travel * 0.05)
            && overlapLow <= min(start, end) && max(start, end) <= overlapHigh
    }

    fileprivate static func eligibility(
        _ scroll: UIScrollView
    ) -> (UIViewController, UKObservedScrollPage, ClosedRange<CGFloat>)? {
        guard scroll.isScrollEnabled, !scroll.isZooming, !scroll.bounds.isEmpty, let window = scroll.window,
              window.isKeyWindow, window.windowScene?.activationState == .foregroundActive else { return nil }
        var view: UIView? = scroll
        while let current = view {
            guard !current.isHidden, current.alpha > 0.01 else { return nil }
            if current === window { break }
            view = current.superview
        }
        let inset = scroll.adjustedContentInset
        let lo = -inset.top, hi = scroll.contentSize.height - scroll.bounds.height + inset.bottom
        guard lo.isFinite, hi.isFinite, hi > lo + 1, (lo - 0.5...hi + 0.5).contains(scroll.contentOffset.y),
              scroll.contentSize.width + inset.left + inset.right <= scroll.bounds.width + 1 else { return nil }
        var responder: UIResponder? = scroll
        while let current = responder {
            if let vc = current as? UIViewController {
                guard let page = UKObservedScrollPage.resolve(type(of: vc), route: vc.ukRoute),
                      page.hasProof(scroll, in: vc) else { return nil }
                return (vc, page, lo...hi)
            }
            responder = current.next
        }
        return nil
    }
}

// MARK: - Passive coast witness

/// Records the native release-to-rest interval without scheduling any scrolling work.
@MainActor
final class UKObservedPageCoast {
    private weak var originalView: UIScrollView?
    private weak var originalController: UIViewController?
    private weak var originalWindow: UIWindow?
    private let id = OSSignpostID(log: UKObservedPageDrag.log)
    private let page: UKObservedScrollPage
    private let releaseOffset: CGFloat
    private let viewport: CGSize
    private let range: ClosedRange<CGFloat>
    private var finished = false
    private var boundaryEmitted = false

    private init(
        _ scroll: UIScrollView, _ controller: UIViewController, _ page: UKObservedScrollPage,
        _ range: ClosedRange<CGFloat>
    ) {
        originalView = scroll
        originalController = controller
        originalWindow = scroll.window
        self.page = page
        self.range = range
        releaseOffset = scroll.contentOffset.y
        viewport = scroll.bounds.size
    }

    /// Called when UIKit transitions the released scroll view into native deceleration.
    static func begin(
        scrollView: UIScrollView,
        releaseVelocityPointsPerSecond: Int32,
        decelerationRatePerMillion: Int32
    ) -> UKObservedPageCoast? {
        guard UKObservedPageDrag.log.signpostsEnabled else { return nil }
        #if targetEnvironment(simulator) || targetEnvironment(macCatalyst)
        return nil
        #else
        guard scrollView.isDecelerating,
              let (controller, page, range) = UKObservedPageDrag.eligibility(scrollView) else { return nil }
        let witness = UKObservedPageCoast(scrollView, controller, page, range)
        os_signpost(
            .begin, log: UKObservedPageDrag.log, name: "NativePageCoast",
            signpostID: witness.id,
            "route=%{public}d velocity=%{public}d rate=%{public}d",
            page.rawValue, releaseVelocityPointsPerSecond, decelerationRatePerMillion
        )
        return witness
        #endif
    }

    /// End the same physical scroll interval after deceleration settles or is interrupted.
    func finish(scrollView: UIScrollView?, completed: Bool) {
        guard !finished else { return }
        finished = true
        var valid: Int32 = 0
        var direction: Int32 = 0
        var travel: Int32 = 0
        if completed, let scrollView, scrollView === originalView, scrollView.window === originalWindow,
           let (controller, endPage, endRange) = UKObservedPageDrag.eligibility(scrollView),
           controller === originalController, endPage == page, scrollView.bounds.size == viewport,
           let movement = Self.movement(
               from: releaseOffset, to: scrollView.contentOffset.y, was: range, now: endRange
           ) {
            valid = 1
            direction = movement.direction
            travel = movement.travel
        }
        os_signpost(
            .end, log: UKObservedPageDrag.log, name: "NativePageCoast", signpostID: id,
            "route=%{public}d completed=%{public}d direction=%{public}d travel=%{public}d",
            page.rawValue, valid, direction, travel
        )
    }

    /// Emits one cheap event if native deceleration first moves beyond the valid loaded range.
    func observe(scrollView: UIScrollView) {
        guard !finished, !boundaryEmitted, scrollView === originalView,
              scrollView.isDecelerating,
              Self.isOutsideRange(scrollView.contentOffset.y, range)
        else { return }
        boundaryEmitted = true
        os_signpost(
            .event, log: UKObservedPageDrag.log, name: "NativePageCoastBoundary",
            signpostID: id,
            "route=%{public}d", page.rawValue
        )
    }

    static func isOutsideRange(_ offset: CGFloat, _ range: ClosedRange<CGFloat>) -> Bool {
        offset.isFinite && !range.contains(offset)
    }

    /// Resolve signed point travel only when it is a bounded, unclamped native movement.
    static func movement(
        from start: CGFloat, to end: CGFloat, was: ClosedRange<CGFloat>, now: ClosedRange<CGFloat>
    ) -> (direction: Int32, travel: Int32)? {
        guard UKObservedPageDrag.provesTravel(from: start, to: end, was: was, now: now) else {
            return nil
        }
        let delta = (end - start).rounded()
        guard delta != 0, abs(delta) < CGFloat(Int32.max) else { return nil }
        return (delta > 0 ? 1 : -1, Int32(delta))
    }

    /// Convert UIKit's vertical release velocity from points/millisecond to bounded integer points/second.
    static func releaseEvidence(
        velocityPointsPerMillisecond: CGPoint,
        decelerationRate: UIScrollView.DecelerationRate
    ) -> (velocity: Int32, rate: Int32)? {
        let velocity = velocityPointsPerMillisecond.y * 1_000
        let rate = decelerationRate.rawValue * 1_000_000
        guard velocity.isFinite, abs(velocity) <= CGFloat(Int32.max),
              rate.isFinite, rate > 0, rate < 1_000_000 else { return nil }
        return (Int32(velocity.rounded()), Int32(rate.rounded()))
    }
}
#endif
