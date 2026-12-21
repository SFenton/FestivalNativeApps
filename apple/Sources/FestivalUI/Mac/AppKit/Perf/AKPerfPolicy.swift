#if os(macOS)
import AppKit

// MARK: - Registry and motion policy

/// The native scroll surfaces; these names mirror the iOS target registry, not its geometry.
enum AKPerfSurface: String, CaseIterable, Sendable {
    case songs, suggestions, leaderboards, rivals, compete, shop, settings, songDetail = "song-detail"
    case songLeaderboard = "song-leaderboard", playerProfile = "player-profile", search
    case notifications, songPaths = "song-paths", fullRankings = "full-rankings"
    case fullComboRankings = "full-combo-rankings", bandRankings = "band-rankings"
    case songBandLeaderboard = "song-band-leaderboard", statistics, allRivals = "all-rivals"
    case rivalDetail = "rival-detail", rivalry, playerBands = "player-bands", bandDetail = "band-detail"
    case playerHistory = "player-history", privacyPolicy = "privacy-policy"
    case songsFilter = "songs-filter", songsSort = "songs-sort", suggestionsFilter = "suggestions-filter"
    case songsFilterSub = "songs-filter-sub"

    var identifier: String? {
        switch self {
        case .songs: "fst.songs.list"
        case .suggestions, .rivals, .compete, .allRivals, .rivalDetail, .rivalry: "fst.rivals.list"
        case .leaderboards: "fst.leaderboards"
        case .shop: "fst.shop.list"
        case .settings: "fst.settings.page.scroll"
        case .songDetail: "fst.song-detail.scroll"
        case .songLeaderboard: "fst.song-leaderboard.rows"
        case .playerProfile, .statistics: "fst.player.available"
        case .search: "fst.global-search.results"
        case .notifications: "fst.notifications.surface"
        case .songPaths: "fst.paths.text."
        case .fullRankings, .fullComboRankings: "fst.full-rankings.rows"
        case .bandRankings: "fst.band-rankings.rows"
        case .songBandLeaderboard: "fst.song-band-leaderboard.rows"
        case .playerBands: "fst.player-bands.list"
        case .bandDetail: "fst.band.summary-section"
        case .playerHistory: "fst.history.rows"
        case .privacyPolicy: "fst.privacy-policy.content"
        case .songsFilter, .songsFilterSub: "fst.songs.filter.form"
        case .songsSort: "fst.songs.sort.form"
        case .suggestionsFilter: "fst.suggestions.filter.form"
        }
    }

    var aliases: [String] { self == .search ? ["global-search"] : [] }

    /// The search sheet is resized only in the probe; the production default stays wide.
    var probeSheetSize: NSSize? { self == .search ? NSSize(width: 620, height: 520) : nil }

    /// The capped Search and 25-row boards need a shorter fixed gesture than long lists.
    var usesCompactMotion: Bool {
        switch self {
        case .search, .songLeaderboard, .songBandLeaderboard, .fullRankings, .fullComboRankings,
             .bandRankings, .playerBands: true
        default: false
        }
    }

    /// - Parameters:
    ///   - window: The real, attached native sheet.
    ///   - controller: The sheet's real controller.
    /// - Returns: Whether the probe size is committed and the content has laid out.
    @MainActor
    func prepareSheet(_ window: NSWindow, controller: NSViewController) -> Bool {
        guard let size = probeSheetSize else { return true }
        guard window.styleMask.contains(.resizable) else { return false }
        if controller.preferredContentSize != size { controller.preferredContentSize = size }
        if window.contentLayoutRect.size != size {
            window.setContentSize(size)
            guard window.contentLayoutRect.size == size else { return false }
        }
        window.contentView?.layoutSubtreeIfNeeded()
        return true
    }

    /// - Parameter name: CLI surface name or a validated filter suffix.
    /// - Returns: The registered surface, or nil without a fallback.
    static func named(_ name: String) -> Self? {
        if let page = allCases.first(where: { $0 != .songsFilterSub && ($0.rawValue == name || $0.aliases.contains(name)) }) { return page }
        let suffixes = ["year", "duration", "shop", "double-bass", "score.global", "score.individual",
                        "season", "percentile", "stars", "intensity"]
        if name.hasPrefix("songs-filter-sub:"),
           suffixes.contains(String(name.dropFirst("songs-filter-sub:".count))) { return .songsFilterSub }
        return nil
    }

    /// - Parameter view: The real native scroll viewport.
    /// - Returns: Whether it is an explicitly registered, populated, visible owner.
    @MainActor
    func owns(_ scroll: NSScrollView) -> Bool {
        guard scroll.window != nil, !scroll.isHiddenOrHasHiddenAncestor,
              scroll.contentSize.width > 0, scroll.contentSize.height > 0,
              (scroll.documentView?.frame.height ?? 0) > scroll.contentSize.height + 1 else { return false }
        guard let identifier else { return false }
        if self == .songPaths {
            guard scroll.accessibilityIdentifier().hasPrefix(identifier)
                || scroll.documentView?.accessibilityIdentifier().hasPrefix(identifier) == true else { return false }
        } else if self == .leaderboards {
            guard ancestor(scroll, matching: identifier),
                  let table = descendant(scroll.documentView, matching: "fst.leaderboards") as? NSTableView,
                  table.numberOfRows > 0 else { return false }
        } else if self == .songsFilter || self == .songsFilterSub || self == .songsSort {
            guard ancestor(scroll, matching: identifier) else { return false }
        } else if self == .search || self == .notifications {
            guard ancestor(scroll, matching: identifier) else { return false }
            if self == .search {
                guard let table = scroll.documentView as? NSTableView, table.numberOfRows > 0 else { return false }
            } else if let table = scroll.documentView as? NSTableView {
                guard table.numberOfRows > 0 else { return false }
            }
        } else if self == .bandDetail {
            guard descendant(scroll.documentView, matching: identifier) != nil else { return false }
        } else if scroll.accessibilityIdentifier() != identifier,
                  descendant(scroll.documentView, matching: identifier) == nil {
            return false
        }
        if let table = scroll.documentView as? NSTableView { return table.numberOfRows > 0 }
        if let table = descendant(scroll.documentView, matching: identifier) as? NSTableView {
            return table.numberOfRows > 0
        }
        if let collection = scroll.documentView as? NSCollectionView {
            return (0..<collection.numberOfSections).contains { collection.numberOfItems(inSection: $0) > 0 }
        }
        return scroll.documentView.map { populated($0) } == true
    }

    @MainActor
    private func ancestor(_ view: NSView, matching identifier: String) -> Bool {
        var current: NSView? = view
        while let view = current {
            if view.accessibilityIdentifier() == identifier { return true }
            current = view.superview
        }
        return false
    }

    @MainActor
    private func descendant(_ view: NSView?, matching identifier: String) -> NSView? {
        guard let view, !view.isHiddenOrHasHiddenAncestor else { return nil }
        let actual = view.accessibilityIdentifier()
        if actual == identifier || (self == .leaderboards && actual.hasPrefix(identifier + ".") && actual.hasSuffix(".rows")) { return view }
        for child in view.subviews {
            if let found = descendant(child, matching: identifier) { return found }
        }
        return nil
    }

    @MainActor
    private func populated(_ view: NSView) -> Bool {
        if let table = view as? NSTableView { return table.numberOfRows > 0 }
        if let collection = view as? NSCollectionView {
            return (0..<collection.numberOfSections).contains { collection.numberOfItems(inSection: $0) > 0 }
        }
        if let text = view as? NSTextField, !text.stringValue.isEmpty { return true }
        return view.subviews.contains { populated($0) }
    }
}

/// Fixed diagnostic wheel profiles and minimum measured travel for physical gestures.
struct AKPerfMotion: Sendable {
    // Feed input faster than a refresh so a 100 Hz driver can't cap a 120 Hz renderer.
    static let intervalMS = 4
    static let ticks = 160
    static let gestures = 6
    static let minimumVelocity = 300.0

    /// - Parameters:
    ///   - tick: Zero-based input tick.
    ///   - compact: Whether the surface uses the shorter fixed gesture.
    /// - Returns: The bounded contact delta in points; the next gesture reverses direction.
    static func contactDelta(_ tick: Int, compact: Bool = false) -> Int {
        compact ? 1 : (tick < 8 || tick >= ticks - 15 ? 1 : 3)
    }

    /// - Parameters:
    ///   - tick: Zero-based momentum tick.
    ///   - compact: Whether the surface uses the shorter fixed gesture.
    /// - Returns: A declining diagnostic delta in points, not a native momentum event.
    static func coastDelta(_ tick: Int, compact: Bool = false) -> Int {
        compact ? max(2, 3 - tick / 50) : max(2, 4 - tick / 50)
    }

    /// - Parameter compact: Whether the surface uses the shorter fixed gesture.
    /// - Returns: The real range needed for one contact plus its coast without clamping.
    static func plannedTravel(compact: Bool) -> Int {
        (0..<ticks).reduce(0) { $0 + contactDelta($1, compact: compact) + coastDelta($1, compact: compact) }
    }

    /// - Parameters:
    ///   - actual: Signed clip displacement in the requested direction.
    ///   - planned: Sum of delivered deltas in this phase.
    /// - Returns: Whether motion completed without clamping, allowing subpoint clip rounding.
    static func completed(_ actual: Double, planned: Int) -> Bool {
        planned > 0 && actual.isFinite && abs(actual - Double(planned)) < 1
    }

    /// - Parameters:
    ///   - documentHeight: The real document height in points.
    ///   - viewportHeight: The real scroll clip height in points.
    /// - Returns: The available viewport range, never a synthetic delta.
    static func range(documentHeight: Double, viewportHeight: Double) -> Double {
        guard documentHeight.isFinite, viewportHeight.isFinite else { return 0 }
        return max(0, documentHeight - viewportHeight)
    }

    /// - Parameters:
    ///   - from: Initial offset.
    ///   - to: Final offset.
    /// - Returns: Absolute real viewport travel.
    static func travel(_ from: Double, _ to: Double) -> Double {
        from.isFinite && to.isFinite ? abs(to - from) : 0
    }

    /// - Parameters:
    ///   - travel: Observed travel.
    ///   - seconds: Real elapsed time.
    /// - Returns: The measured point velocity.
    static func velocity(_ travel: Double, seconds: Double) -> Double {
        seconds > 0 && seconds.isFinite && travel.isFinite ? travel / seconds : 0
    }
}

#if DEBUG || FST_PERF_MAC_DRIVER
/// Records only one uninterrupted AppKit phase. A momentum event has no finger phase.
struct AKTrackpadPhase {
    let momentum: Bool
    private(set) var samples: [UInt] = []

    /// - Returns: Whether the event extends this phase in begin/change/end order.
    mutating func record(contact: NSEvent.Phase, coast: NSEvent.Phase) -> Bool {
        let active = momentum ? coast : contact
        guard (momentum ? contact : coast).isEmpty, samples.count < 4096 else { return false }
        if samples.isEmpty {
            guard active == .began else { return false }
        } else {
            guard !complete, active == .changed || (active == .ended && samples.count > 1) else { return false }
        }
        samples.append(contact.rawValue | (coast.rawValue << 8))
        return true
    }

    /// Whether a matching end was seen after motion in this phase.
    var complete: Bool {
        samples.last == (NSEvent.Phase.ended.rawValue << (momentum ? 8 : 0))
    }
}
#endif
#endif
