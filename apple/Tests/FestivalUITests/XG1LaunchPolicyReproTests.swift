import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

#if DEBUG
/// Characterizes the current launch ordering using pure policies, without starting a session.
@Test func xg1StatisticsTabLaunchOrdering() throws {
    let debug = DebugLaunchRoute(environment: ["FST_DEBUG_TAB": "statistics"])
    let requested = try #require(debug.section)
    let visible = ShellPresentation.resolve(
        layout: .standardPhone, usesSidebarShell: false
    ).sections(profile: .player)
    #expect(debug.route == nil)
    #expect(!visible.contains(.statistics))

    // FestivalLaunch resolves the section before synthesizing the overflow route.
    let selected = FestivalTabPolicy.resolve(requested, in: visible)
    let overflow = try #require(FestivalTabPolicy.searchTabOverflowRoute(
        for: requested, profile: .player, visible: visible
    ))
    #expect(selected == .compete)
    #expect(overflow == .statistics)
    #expect(FestivalTabPolicy.ownership(
        for: overflow, visible: visible, selectedAccountId: "fixture"
    )?.host == .songs)
}

/// Anonymous requests fall back instead of synthesizing a player-only route.
@Test func xg1AnonymousStatisticsTabGuard() throws {
    let debug = DebugLaunchRoute(environment: [
        "FST_DEBUG_TAB": "statistics", "FST_DEBUG_ANONYMOUS": "1",
    ])
    let requested = try #require(debug.section)
    let visible = ShellPresentation.resolve(
        layout: .standardPhone, usesSidebarShell: false
    ).sections(profile: .none)
    #expect(debug.anonymous)
    #expect(FestivalTabPolicy.resolve(requested, in: visible) == .leaderboards)
    #expect(FestivalTabPolicy.searchTabOverflowRoute(
        for: requested, profile: .none, visible: visible
    ) == nil)
    #expect(ProfileRoutePolicy.resolve([.statistics], hasPlayer: false).isEmpty)
}

/// A debug route exists before ownership is resolved, unlike a tab overflow route.
@Test func xg1ExplicitStatisticsRouteOwnership() throws {
    let debug = DebugLaunchRoute(environment: ["FST_DEBUG_ROUTE": "statistics"])
    let route = try #require(debug.route)
    let visible = ShellPresentation.resolve(
        layout: .standardPhone, usesSidebarShell: false
    ).sections(profile: .player)
    #expect(route == .statistics)
    #expect(FestivalTabPolicy.ownership(
        for: route, visible: visible, selectedAccountId: "fixture"
    )?.host == .songs)
}
#endif
