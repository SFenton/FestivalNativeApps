import CoreGraphics
import Foundation
import SwiftUI
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

/// Window layouts (points) for the on-demand split (`split-view.md`).
private enum SplitLayouts {
    static let iPhonePortrait = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 402, height: 874), widthClass: .compact
    ))
    static let largeIPhoneLandscape = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 956, height: 440), widthClass: .regular, heightClass: .compact,
        safeAreaInsets: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62)
    ))
    static let iPadLandscape = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 1210, height: 834), widthClass: .regular, usesSidebarShell: true
    ))
    static let iPadPortrait = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 834, height: 1210), widthClass: .regular, usesSidebarShell: true
    ))
    /// A regular Stage Manager window too narrow for two 360 pt panes.
    static let iPadNarrowLandscape = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 700, height: 600), widthClass: .regular, usesSidebarShell: true
    ))
    static let duoFolded = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 466, height: 678), widthClass: .compact,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
        verticalBarEdge: .trailing, hinge: .closed
    ))
    static let duoInnerLandscape = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 951, height: 669), widthClass: .regular,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 84),
        verticalBarEdge: .trailing, hinge: .fullyOpen
    ))
    static let duoInnerPortrait = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .fullyOpen
    ))
    /// Book pose: an active vertical fold, offset from the middle to prove alignment.
    static let duoBook = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 951, height: 669), widthClass: .regular,
        verticalBarEdge: .trailing, hinge: .partiallyOpen,
        divisions: [CGRect(x: 460, y: 0, width: 30, height: 669)]
    ))
    /// Flat, with the hinge reported as an inactive division.
    static let duoFlatReported = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 951, height: 669), widthClass: .regular,
        verticalBarEdge: .trailing, hinge: .fullyOpen,
        hinges: [CGRect(x: 470, y: 0, width: 11, height: 669)]
    ))
}

private func song(_ id: String) throws -> Song {
    try JSONDecoder().decode(Song.self, from: Data("""
    {"songId":"\(id)","title":"Song \(id)","artist":"Fixture Artist"}
    """.utf8))
}

private func player(_ id: String) -> AppRoute { .player(accountId: id, displayName: "P \(id)") }
private func rival(_ id: String) -> AppRoute {
    .rivalDetail(rivalId: id, name: "R \(id)", scope: .song(instruments: ["Solo_Guitar"]))
}
private func band(_ id: String) -> AppRoute { .band(bandId: id, name: nil, bandType: "Band_Duets", teamKey: id) }
private let rankings = AppRoute.fullRankings(instrument: .lead, rankBy: "adjusted")
private let comboRankings = AppRoute.fullComboRankings(
    combo: RankingCombo(instruments: [.lead, .bass])!, rankBy: "adjusted"
)
private let bandRankings = AppRoute.bandRankings(bandType: "Band_Duets")
private let allRivals = AppRoute.allRivals(scope: .song(instruments: ["Solo_Guitar"]))

/// Geometry of a split filling a whole window.
private func windowGeometry(_ layout: DeviceLayout) -> OnDemandSplitPolicy.Geometry? {
    OnDemandSplitPolicy.geometry(OnDemandSplitPolicy.context(
        layout: layout, container: CGRect(origin: .zero, size: layout.size)
    ))
}

// MARK: - Page classification

/// Each split page accepts exactly its detail routes (operator 2026-10-04 table).
@Test func splitPagesAcceptOnlyTheirDetails() throws {
    let detail = try AppRoute.songDetail(song("a"))
    let board = try AppRoute.songLeaderboard(song("a"), .lead, 1)
    let history = try AppRoute.playerHistory(song("a"), .lead)
    let bandBoard = try AppRoute.songBandLeaderboard(song("a"), bandType: "Band_Duets")
    typealias Page = OnDemandSplitPolicy.ListPage
    #expect(Page.rivals.accepts(rival("r")) && !Page.rivals.accepts(player("p")))
    #expect(Page.leaderboards.accepts(player("p")) && Page.leaderboards.accepts(band("b")))
    // View Full Leaderboard opens the full boards beside the overview (issue #352).
    #expect(Page.leaderboards.accepts(rankings) && Page.leaderboards.accepts(bandRankings))
    #expect(Page.songDetail.accepts(board) && Page.songDetail.accepts(history))
    // Duos, Trios and Quads boards open beside their song like instrument boards
    // (issue #367); its player and band rows and other songs push full width.
    #expect(Page.songDetail.accepts(bandBoard))
    #expect(!Page.songDetail.accepts(player("p")) && !Page.songDetail.accepts(band("b")))
    #expect(!Page.songDetail.accepts(detail))
    #expect(!Page.leaderboards.accepts(bandBoard) && !Page.rivals.accepts(bandBoard))
    #expect(Page.settings.accepts(.licenses) && !Page.settings.accepts(.shop))
    // Compete opens only its rival rows beside it (issue #369): its leaderboard previews,
    // View Full Leaderboard, Rivals and View All Rivals push full width.
    #expect(Page.compete.accepts(rival("r")))
    for route in [player("p"), band("b"), rankings, bandRankings, allRivals, AppRoute.rivals, .leaderboards] {
        #expect(!Page.compete.accepts(route), "\(route)")
    }
}

/// UIKit keeps Compete while its instrument, combo and All Rivals destinations occupy
/// the trailing stack; the native desktop retains its previous route classification.
@Test func uikitCompeteAcceptsItsFullNavigationTrails() {
    typealias Page = OnDemandSplitPolicy.ListPage
    for route in [rankings, comboRankings, allRivals] {
        #expect(Page.compete.accepts(route, renderer: .uikit), "\(route)")
        #expect(!Page.compete.accepts(route, renderer: .desktop), "\(route)")
        #expect(OnDemandSplitPolicy.cut(section: .compete, path: [route], renderer: .uikit)
            == .init(list: [], detail: [route], page: .compete, renderer: .uikit))
        #expect(OnDemandSplitPolicy.cut(section: .compete, path: [route], renderer: .desktop)?.page != .compete
                || OnDemandSplitPolicy.cut(section: .compete, path: [route], renderer: .desktop)?.detail.isEmpty == true)
    }
}

/// Never-split pages: Songs, Song Leaderboard, Shop, Statistics, Suggestions, Band Detail,
/// Player Bands and Rivalry have no cut, so their pushes are full width. Compete's
/// non-rival pushes leave its split (issue #369).
@Test func neverSplitPagesHaveNoCut() throws {
    let board = try AppRoute.songLeaderboard(song("a"), .lead, 1)
    #expect(OnDemandSplitPolicy.cut(section: .songs, path: []) == nil)
    #expect(OnDemandSplitPolicy.cut(section: .songs, path: [try .songDetail(song("a")), board, player("p")])
        == .init(list: [try .songDetail(song("a"))], detail: [board, player("p")], page: .songDetail))
    for section in [FestivalSection.shop, .statistics, .suggestions] {
        #expect(OnDemandSplitPolicy.cut(section: section, path: []) == nil)
    }
    #expect(OnDemandSplitPolicy.cut(section: .songs, path: [board]) == nil)
    // Band Detail and Player Bands never split (a band opened from Compete pushes).
    #expect(OnDemandSplitPolicy.cut(section: .compete, path: [band("b"), .playerBands(accountId: "p", displayName: nil)]) == nil)
    // Compete's View Full Leaderboard and player rows push full width (issue #369).
    #expect(OnDemandSplitPolicy.cut(section: .compete, path: [rankings]) == nil)
    #expect(OnDemandSplitPolicy.cut(section: .compete, path: [player("p")]) == nil)
    #expect(OnDemandSplitPolicy.cut(section: .rivals, path: [rival("r"), .rivalry(rivalId: "r", mode: "song", name: nil, scope: nil)])
        == .init(list: [], detail: [rival("r"), .rivalry(rivalId: "r", mode: "song", name: nil, scope: nil)], page: .rivals))
}

/// Root and pushed list pages cut at their first accepted route.
@Test func listPagesCutAtTheirFirstDetail() {
    #expect(OnDemandSplitPolicy.cut(section: .rivals, path: []) == .init(list: [], detail: [], page: .rivals))
    #expect(OnDemandSplitPolicy.cut(section: .rivals, path: [allRivals, rival("x")])
        == .init(list: [allRivals], detail: [rival("x")], page: .rivals))
    #expect(OnDemandSplitPolicy.cut(section: .leaderboards, path: [player("p")])
        == .init(list: [], detail: [player("p")], page: .leaderboards))
    // View Full Leaderboard opens Full or Band Rankings in the trailing pane (issue #352);
    // their rows push inside it.
    #expect(OnDemandSplitPolicy.cut(section: .leaderboards, path: [rankings])
        == .init(list: [], detail: [rankings], page: .leaderboards))
    #expect(OnDemandSplitPolicy.cut(section: .leaderboards, path: [bandRankings, band("b")])
        == .init(list: [], detail: [bandRankings, band("b")], page: .leaderboards))
    #expect(OnDemandSplitPolicy.cut(section: .settings, path: [.licenses])
        == .init(list: [], detail: [.licenses], page: .settings))
    // Compete opens a rival beside it; Rivalry and View All push inside the pane (issue #369).
    #expect(OnDemandSplitPolicy.cut(section: .compete, path: []) == .init(list: [], detail: [], page: .compete))
    let rivalry = AppRoute.rivalry(rivalId: "r", mode: "song", name: nil, scope: nil)
    #expect(OnDemandSplitPolicy.cut(section: .compete, path: [rival("r"), rivalry])
        == .init(list: [], detail: [rival("r"), rivalry], page: .compete))
    #expect(OnDemandSplitPolicy.cut(section: .compete, path: [rival("r"), rivalry])?.cover == OnDemandSplitPolicy.Cover.none)
    // A rival's profile pushed inside the pane covers Compete (issue #352).
    #expect(OnDemandSplitPolicy.cut(section: .compete, path: [rival("r"), player("r")])?.cover == .overSplit)
    // View All Rivals from Compete pushes All Rivals, which opens its own rows beside it.
    #expect(OnDemandSplitPolicy.cut(section: .compete, path: [allRivals, rival("x")])
        == .init(list: [allRivals], detail: [rival("x")], page: .rivals))
    // A Compete pushed on another stack (deep link) splits the same way.
    #expect(OnDemandSplitPolicy.cut(section: .songs, path: [.compete, rival("r")])
        == .init(list: [.compete], detail: [rival("r")], page: .compete))
    // Compete › Leaderboards (pushed) is a list page too.
    #expect(OnDemandSplitPolicy.cut(section: .compete, path: [.leaderboards, player("p")])
        == .init(list: [.leaderboards], detail: [player("p")], page: .leaderboards))
}

/// A band board opened from Song Detail sits in the trailing pane (issue #367): View
/// full leaderboard and the selected band's jump both cut there, a band opened from
/// it covers the split, Back on Song Detail closes it first, and opened anywhere else
/// it still pushes full width.
@Test func songBandBoardsOpenBesideSongDetail() throws {
    let detail = try AppRoute.songDetail(song("s"))
    let duos = try AppRoute.songBandLeaderboard(song("s"), bandType: "Band_Duets")
    let quadsJump = try AppRoute.songBandLeaderboard(
        song("s"), bandType: "Band_Quad", page: 2,
        focus: SongBandRowFocus(bandId: "b", bandType: "Band_Quad", teamKey: "b")
    )
    #expect(OnDemandSplitPolicy.cut(section: .songs, path: [detail, duos])
        == .init(list: [detail], detail: [duos], page: .songDetail))
    #expect(OnDemandSplitPolicy.cut(section: .songs, path: [detail, quadsJump])?.selection == quadsJump)
    // Picking another board from Song Detail replaces the open one.
    let lead = try AppRoute.songLeaderboard(song("s"), .lead, 1)
    #expect(OnDemandSplitPolicy.path(selecting: lead, in: [detail, duos], section: .songs) == [detail, lead])
    #expect(OnDemandSplitPolicy.path(settingList: [detail, duos], in: [detail, lead], section: .songs)
        == [detail, duos])
    // A band row inside the board is a full page over the split (issue #352).
    #expect(OnDemandSplitPolicy.cut(section: .songs, path: [detail, duos, band("b")])?.cover == .overSplit)
    // Back keeps Song Detail and closes the board first (issue #347).
    #expect(OnDemandSplitPolicy.pathAfterListBack([detail, duos], section: .songs) == [detail])
    #expect(OnDemandSplitPolicy.pathAfterListBack([detail, duos, band("b")], section: .songs) == [detail])
    // Without Song Detail under it the board is not a split's detail.
    #expect(OnDemandSplitPolicy.cut(section: .songs, path: [duos]) == nil)
    #expect(OnDemandSplitPolicy.cut(section: .compete, path: [band("b"), duos]) == nil)
}

// MARK: - Path writes

/// Selecting replaces the open item; closing returns to the list; a non-detail push
/// from the list closes the item with it; trailing pushes extend the detail.
@Test func pathWritesKeepOneNavigationState() {
    let open = [allRivals, rival("a")]
    #expect(OnDemandSplitPolicy.path(selecting: rival("b"), in: open, section: .rivals) == [allRivals, rival("b")])
    #expect(OnDemandSplitPolicy.path(selecting: rival("b"), in: [allRivals], section: .rivals) == [allRivals, rival("b")])
    #expect(OnDemandSplitPolicy.pathClosingDetail(open, section: .rivals) == [allRivals])
    #expect(OnDemandSplitPolicy.pathClosingDetail([allRivals], section: .rivals) == nil)
    // Leading stack writes: unchanged keeps the item, a pop or other push replaces.
    #expect(OnDemandSplitPolicy.path(settingList: [allRivals], in: open, section: .rivals) == open)
    #expect(OnDemandSplitPolicy.path(settingList: [], in: open, section: .rivals) == [])
    #expect(OnDemandSplitPolicy.path(settingList: [allRivals, .shop], in: open, section: .rivals) == [allRivals, .shop])
    // Trailing stack writes: a player pushed inside Full Rankings (issue #352).
    #expect(OnDemandSplitPolicy.path(settingDetailTail: [player("a")], in: [rankings], section: .leaderboards)
        == [rankings, player("a")])
    #expect(OnDemandSplitPolicy.path(settingDetailTail: [], in: [rankings, player("a")], section: .leaderboards) == [rankings])
    #expect(OnDemandSplitPolicy.path(settingDetailTail: [], in: [], section: .leaderboards) == [])
}

/// A nested All Rivals row extends Compete's trailing stack, while a leading rival row
/// still replaces the selected trailing root.
@Test func competeAllRivalsKeepsItsNestedTrail() {
    let path = [allRivals, rival("nested")]
    #expect(OnDemandSplitPolicy.cut(section: .compete, path: path, renderer: .uikit)
        == .init(list: [], detail: path, page: .compete, renderer: .uikit))
    #expect(OnDemandSplitPolicy.path(
        settingDetailTail: [rival("nested")], in: [allRivals], section: .compete, renderer: .uikit
    ) == path)
    #expect(OnDemandSplitPolicy.path(selecting: rival("leading"), in: path, section: .compete, renderer: .uikit)
        == [rival("leading")])
    #expect(OnDemandSplitPolicy.pathAfterListBack(path, section: .compete, renderer: .uikit) == [])
    #expect(OnDemandSplitPolicy.cut(
        section: .compete, path: [rankings, player("p")], renderer: .uikit
    )?.cover == .overSplit)
}

/// Profiles are full pages (issue #352): opened from the list page one covers it; pushed
/// in the trailing pane one widens the pane over it; anything else sits side by side.
@Test func profilesCoverTheListPage() throws {
    let board = try AppRoute.songLeaderboard(song("s"), .lead, 1)
    let detail = try AppRoute.songDetail(song("s"))
    func cover(_ section: FestivalSection, _ path: [AppRoute]) -> OnDemandSplitPolicy.Cover? {
        OnDemandSplitPolicy.cut(section: section, path: path)?.cover
    }
    #expect(OnDemandSplitPolicy.isFullPage(player("p")) && OnDemandSplitPolicy.isFullPage(band("b")))
    #expect(!OnDemandSplitPolicy.isFullPage(rankings) && !OnDemandSplitPolicy.isFullPage(rival("r")))
    #expect(cover(.leaderboards, []) == OnDemandSplitPolicy.Cover.none)
    #expect(cover(.leaderboards, [player("p")]) == .overList)
    #expect(cover(.leaderboards, [band("b")]) == .overList)
    #expect(cover(.leaderboards, [rankings]) == OnDemandSplitPolicy.Cover.none)
    #expect(cover(.leaderboards, [rankings, player("p")]) == .overSplit)
    #expect(cover(.leaderboards, [rankings, player("p"), .playerBands(accountId: "p", displayName: nil)]) == .overSplit)
    #expect(cover(.leaderboards, [bandRankings, band("b")]) == .overSplit)
    #expect(cover(.songs, [detail, board]) == OnDemandSplitPolicy.Cover.none)
    #expect(cover(.songs, [detail, board, player("p")]) == .overSplit)
    #expect(cover(.rivals, [rival("r")]) == OnDemandSplitPolicy.Cover.none)
}

/// The selected account's profile covers every UIKit split that pushed it into detail.
@Test func selectedBoardFooterCoversTheUIKitSplit() throws {
    let board = try AppRoute.songLeaderboard(song("s"), .lead, 1)
    let detail = try AppRoute.songDetail(song("s"))
    let routes: [(FestivalSection, [AppRoute])] = [
        (.leaderboards, [rankings, .statistics]),
        (.compete, [rankings, .statistics]),
        (.compete, [comboRankings, .statistics]),
        (.songs, [detail, board, .statistics]),
    ]
    for (section, path) in routes {
        #expect(OnDemandSplitPolicy.cut(section: section, path: path, renderer: .uikit)?.cover == .overSplit)
    }
    #expect(OnDemandSplitPolicy.cut(
        section: .songs, path: [
            try .songDetail(song("s")), try .playerHistory(song("s"), .lead), .statistics,
        ], renderer: .uikit
    )?.cover == .overSplit)
    #expect(OnDemandSplitPolicy.cut(
        section: .rivals, path: [rival("r"), .statistics], renderer: .uikit
    )?.cover == .overSplit)
    #expect(OnDemandSplitPolicy.cut(
        section: .leaderboards, path: [rankings, .statistics], renderer: .desktop
    )?.cover == OnDemandSplitPolicy.Cover.none)
}

/// Back on the leading pane's page closes an open item first, keeping the list page;
/// with nothing open it pops the list page; at the section root there is no Back
/// (issue #347).
@Test func listBackClosesTheOpenItemFirst() throws {
    let detail = try AppRoute.songDetail(song("s"))
    let board = try AppRoute.songLeaderboard(song("s"), .lead, 1)
    #expect(OnDemandSplitPolicy.pathAfterListBack([detail, board], section: .songs) == [detail])
    #expect(OnDemandSplitPolicy.pathAfterListBack([detail], section: .songs) == [])
    // A page pushed in the trailing pane closes with the item it was pushed from.
    let open = [rankings, player("a"), .playerBands(accountId: "a", displayName: nil)]
    #expect(OnDemandSplitPolicy.pathAfterListBack(open, section: .leaderboards) == [])
    #expect(OnDemandSplitPolicy.pathAfterListBack([detail, board, player("p")], section: .songs) == [detail])
    #expect(OnDemandSplitPolicy.pathAfterListBack([.leaderboards, rankings], section: .compete) == [.leaderboards])
    // A section root list page (Rivals) closes its item; at the root there is no Back.
    #expect(OnDemandSplitPolicy.pathAfterListBack([rival("r")], section: .rivals) == [])
    #expect(OnDemandSplitPolicy.pathAfterListBack([], section: .rivals) == nil)
    // Compete (back-keeps-place R6, issue #369): Back closes the rival's pane first, even
    // with Rivalry pushed inside it; a pushed Compete then pops.
    let rivalry = AppRoute.rivalry(rivalId: "r", mode: "song", name: nil, scope: nil)
    #expect(OnDemandSplitPolicy.pathAfterListBack([rival("r"), rivalry], section: .compete) == [])
    #expect(OnDemandSplitPolicy.pathAfterListBack([], section: .compete) == nil)
    #expect(OnDemandSplitPolicy.pathAfterListBack([.compete, rival("r")], section: .songs) == [.compete])
    #expect(OnDemandSplitPolicy.pathAfterListBack([.compete], section: .songs) == [])
    // Selecting another rival replaces the open one; a non-detail push closes it.
    #expect(OnDemandSplitPolicy.path(selecting: rival("b"), in: [rival("a"), rivalry], section: .compete) == [rival("b")])
    #expect(OnDemandSplitPolicy.path(settingList: [rankings], in: [rival("a")], section: .compete) == [rankings])
    // A page that never splits pops normally.
    #expect(OnDemandSplitPolicy.pathAfterListBack([.bands, player("p")], section: .statistics) == [.bands])
}

// MARK: - Eligibility and geometry

/// Landscape regular windows split; portrait, compact, large iPhone landscape and
/// folded Duo never do.
@Test func splitAppliesOnlyInLandscapeRegularWindows() {
    #expect(windowGeometry(SplitLayouts.iPhonePortrait) == nil)
    #expect(windowGeometry(SplitLayouts.largeIPhoneLandscape) == nil)
    #expect(windowGeometry(SplitLayouts.iPadPortrait) == nil)
    #expect(windowGeometry(SplitLayouts.duoFolded) == nil)
    #expect(windowGeometry(SplitLayouts.duoInnerPortrait) == nil)
    #expect(windowGeometry(.standardPhone) == nil)
    #expect(windowGeometry(SplitLayouts.iPadLandscape) != nil)
    #expect(windowGeometry(SplitLayouts.duoInnerLandscape) != nil)
}

/// Issue #383: the stack keeps only the container's horizontal span, so the iOS 26 tab
/// bar changing the container's height never re-runs it, and the split is unchanged.
@Test func splitStackIgnoresTheContainersHeight() throws {
    let expanded = CGRect(x: 0, y: 0, width: 1194, height: 673)
    let minimized = CGRect(x: 0, y: 12, width: 1194, height: 729)
    let span = OnDemandSplitPolicy.horizontalSpan(of: expanded)
    #expect(span == CGRect(x: 0, y: 0, width: 1194, height: 0))
    #expect(OnDemandSplitPolicy.horizontalSpan(of: minimized) == span)
    #expect(OnDemandSplitPolicy.horizontalSpan(of: CGRect(x: 40, y: 5, width: 800, height: 9))
        == CGRect(x: 40, y: 0, width: 800, height: 0))
    let full = OnDemandSplitPolicy.geometry(.init(container: expanded, isLandscape: true, isRegular: true))
    let spanned = OnDemandSplitPolicy.geometry(.init(container: span, isLandscape: true, isRegular: true))
    #expect(try #require(spanned) == #require(full))
}

/// Each half must be at least 360 pt.
@Test func eachPaneNeedsMinimumWidth() {
    #expect(windowGeometry(SplitLayouts.iPadNarrowLandscape) == nil)
    let context = { (width: CGFloat) in
        OnDemandSplitPolicy.Context(container: CGRect(x: 0, y: 0, width: width, height: 600), isLandscape: true, isRegular: true)
    }
    #expect(OnDemandSplitPolicy.geometry(context(720)) == nil)
    #expect(OnDemandSplitPolicy.geometry(context(721)) != nil)
}

/// iPad: the divider is exactly the midpoint, 50/50, 1 pt wide.
@Test func iPadSplitsAtExactMidpoint() throws {
    let geometry = try #require(windowGeometry(SplitLayouts.iPadLandscape))
    #expect(geometry.dividerMidX == 605)
    #expect(geometry.dividerWidth == 1)
    #expect(geometry.leadingWidth == geometry.trailingWidth)
    #expect(geometry.leadingWidth + geometry.dividerWidth + geometry.trailingWidth == 1210)
}

/// Mac: the midpoint of the content area right of the sidebar, in its own coordinates.
@Test func macContentAreaSplitsAtItsMidpoint() throws {
    let geometry = try #require(OnDemandSplitPolicy.geometry(.init(
        container: CGRect(x: 0, y: 0, width: 1060, height: 800), isLandscape: true, isRegular: true
    )))
    #expect(geometry.dividerMidX == 530 && geometry.leadingWidth == 529.5 && geometry.trailingWidth == 529.5)
}

/// Duo (owner #361): fully unfolded, the divider is the midpoint of the free space
/// beside the vertical bar, not the hinge; partially folded (book pose), it is the hinge.
/// The vertical bar stays inside the trailing pane.
@Test func duoSplitsAtTheFreeSpaceMidpointFlatAndTheHingeInBookPose() throws {
    // Flat, hinge unreported: the middle of 0…867 (951 less the 84 pt bar), not 475.5.
    let flat = try #require(windowGeometry(SplitLayouts.duoInnerLandscape))
    #expect(flat.dividerMidX == 433.5 && !flat.isHinge)
    #expect(flat.leadingWidth == 433 && flat.dividerWidth == 1 && flat.trailingWidth == 517)
    // The bar inside the trailing pane leaves the two panes' content equal.
    #expect(flat.trailingWidth - 84 == flat.leadingWidth)
    // A container that stops at the vertical bar splits at the same line.
    let insideBar = try #require(OnDemandSplitPolicy.geometry(OnDemandSplitPolicy.context(
        layout: SplitLayouts.duoInnerLandscape, container: CGRect(x: 0, y: 0, width: 867, height: 669)
    )))
    #expect(insideBar.dividerMidX == 433.5)
    #expect(insideBar.leadingWidth == 433 && insideBar.trailingWidth == 433)
    // A right-to-left layout's trailing bar is on the left in window coordinates.
    let rightToLeft = try #require(OnDemandSplitPolicy.geometry(OnDemandSplitPolicy.context(
        layout: SplitLayouts.duoInnerLandscape, container: CGRect(origin: .zero, size: SplitLayouts.duoInnerLandscape.size),
        layoutDirection: .rightToLeft
    )))
    #expect(rightToLeft.dividerMidX == 517.5)
    // Book pose: the panes end at the fold's edges, whatever its offset.
    let book = try #require(windowGeometry(SplitLayouts.duoBook))
    #expect(book.leadingWidth == 460 && book.dividerWidth == 30 && book.trailingWidth == 461 && book.isHinge)
    // Flat with the hinge reported as an inactive division: still the free-space midpoint.
    let reported = try #require(windowGeometry(SplitLayouts.duoFlatReported))
    #expect(reported.dividerMidX == 475.5 && reported.dividerWidth == 1 && !reported.isHinge)
}

/// A native tab measures the already-safe content span even while its safe-area
/// observation still reports the rail. Use the same midpoint as a full-window host.
@Test func nativeTabDoesNotSubtractTheDuoRailTwice() throws {
    let container = CGRect(x: 0, y: 0, width: 867, height: 635)
    var measured = SplitLayouts.duoInnerLandscape
    measured.size = container.size
    let tab = try #require(OnDemandSplitPolicy.geometry(OnDemandSplitPolicy.context(
        layout: measured, container: container, containerExcludesVerticalBar: true
    )))
    let window = try #require(windowGeometry(SplitLayouts.duoInnerLandscape))
    #expect(tab.dividerMidX == window.dividerMidX)
    #expect(tab.leadingWidth == tab.trailingWidth)

    let book = try #require(OnDemandSplitPolicy.geometry(OnDemandSplitPolicy.context(
        layout: SplitLayouts.duoBook, container: container, containerExcludesVerticalBar: true
    )))
    #expect(book.dividerMidX == SplitLayouts.duoBook.splitHinge?.midX)
    #expect(book.isHinge)
}

/// The free-space midpoint falls back to the container's when the span misses it.
@Test func freeMidpointClampsToTheContainer() {
    let box = CGRect(x: 100, y: 0, width: 800, height: 10)
    #expect(OnDemandSplitPolicy.freeMidX(container: box, freeSpan: nil) == 500)
    #expect(OnDemandSplitPolicy.freeMidX(container: box, freeSpan: 0...700) == 400)
    #expect(OnDemandSplitPolicy.freeMidX(container: box, freeSpan: 950...1000) == 500)
}

/// No split draws a divider line (#344): the band's space and the panes' margins separate
/// them. Increase Contrast restores the 1 pt hairline at a midpoint (iPad, Mac, a flat
/// iPhone Duo since #361), never on the iPhone Duo book-pose hinge.
@Test func dividerLineOnlyUnderIncreaseContrastAtAMidpoint() throws {
    let iPad = try #require(windowGeometry(SplitLayouts.iPadLandscape))
    let mac = try #require(OnDemandSplitPolicy.geometry(.init(
        container: CGRect(x: 0, y: 0, width: 1060, height: 800), isLandscape: true, isRegular: true
    )))
    let duo = try [SplitLayouts.duoBook].map { try #require(windowGeometry($0)) }
    let flatDuo = try [SplitLayouts.duoInnerLandscape, SplitLayouts.duoFlatReported]
        .map { try #require(windowGeometry($0)) }
    for midpoint in [iPad, mac] + flatDuo {
        #expect(!midpoint.isHinge)
        #expect(!OnDemandSplitPolicy.drawsDividerLine(midpoint, increasedContrast: false))
        #expect(OnDemandSplitPolicy.drawsDividerLine(midpoint, increasedContrast: true))
    }
    for hinge in duo {
        #expect(hinge.isHinge)
        #expect(!OnDemandSplitPolicy.drawsDividerLine(hinge, increasedContrast: false))
        #expect(!OnDemandSplitPolicy.drawsDividerLine(hinge, increasedContrast: true))
    }
}

/// The rendered band between the panes is clear (#344): a midpoint band and a hinge band
/// both show what lies under the split, never a lighter line.
@MainActor
@Test func renderedSplitBandDrawsNoLine() throws {
    let midpoint = try #require(OnDemandSplitPolicy.geometry(.init(
        container: CGRect(x: 0, y: 0, width: 801, height: 40), isLandscape: true, isRegular: true
    )))
    let hinge = try #require(OnDemandSplitPolicy.geometry(.init(
        container: CGRect(x: 0, y: 0, width: 801, height: 40), isLandscape: true, isRegular: true,
        hinge: CGRect(x: 395, y: 0, width: 11, height: 40)
    )))
    for geometry in [midpoint, hinge] {
        let split = OnDemandSplitLayout(geometry: geometry) {
            Color.black
        } trailing: {
            Color.black
        }
        .frame(width: 801, height: 40)
        .background(Color.black)
        let renderer = ImageRenderer(content: split)
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let context = try #require(CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try #require(context.data).bindMemory(to: UInt8.self, capacity: image.width * image.height * 4)
        let row = image.height / 2
        let brightest = (0..<image.width).map { pixels[(row * image.width + $0) * 4] }.max() ?? 0
        #expect(brightest < 8, "no divider line across the band (hinge: \(geometry.isHinge)): \(brightest)")
    }
}

/// Folding, rotating or resizing across the split threshold changes the stacks' shape a
/// run-loop turn later (#346); the first measurement applies at once.
@Test func windowChangesApplyOneTurnLater() {
    typealias State = OnDemandSplitPolicy.WindowState
    let unmeasured = State(measured: false, allowsSplit: false)
    let split = State(measured: true, allowsSplit: true)
    let single = State(measured: true, allowsSplit: false)
    // Launch: the container's first measurement shapes the stacks immediately.
    #expect(!OnDemandSplitPolicy.defersWindowChange(from: unmeasured, to: split))
    #expect(!OnDemandSplitPolicy.defersWindowChange(from: unmeasured, to: single))
    // Fold (or portrait) and unfold (or landscape) wait for the window's own update.
    #expect(OnDemandSplitPolicy.defersWindowChange(from: split, to: single))
    #expect(OnDemandSplitPolicy.defersWindowChange(from: single, to: split))
    // Resizes and hinge moves that keep the split need no deferral.
    #expect(!OnDemandSplitPolicy.defersWindowChange(from: split, to: split))
    #expect(!OnDemandSplitPolicy.defersWindowChange(from: single, to: single))
}

/// While a collapse is pending the stacks keep the last panes; while an expansion is
/// pending they stay one stack; once applied they follow the window.
@Test func appliedGeometryHoldsShapeUntilApplied() throws {
    let inner = try #require(windowGeometry(SplitLayouts.duoInnerLandscape))
    let folded = windowGeometry(SplitLayouts.duoFolded)
    #expect(folded == nil)
    // Before the first application: the live window.
    #expect(OnDemandSplitPolicy.appliedGeometry(live: inner, held: nil, applied: nil) == inner)
    #expect(OnDemandSplitPolicy.appliedGeometry(live: nil, held: inner, applied: nil) == nil)
    // Folded, collapse pending: the split keeps its panes for one turn.
    #expect(OnDemandSplitPolicy.appliedGeometry(live: folded, held: inner, applied: true) == inner)
    // Collapse applied: one stack, the open item pushed.
    #expect(OnDemandSplitPolicy.appliedGeometry(live: folded, held: inner, applied: false) == nil)
    // Unfolded, expansion pending: still one stack, then the split.
    #expect(OnDemandSplitPolicy.appliedGeometry(live: inner, held: inner, applied: false) == nil)
    #expect(OnDemandSplitPolicy.appliedGeometry(live: inner, held: inner, applied: true) == inner)
    // A resize while split follows the window at once.
    let book = try #require(windowGeometry(SplitLayouts.duoBook))
    #expect(OnDemandSplitPolicy.appliedGeometry(live: book, held: inner, applied: true) == book)
}

/// The hinge line exists only in book pose (owner #361): the fold, else the inner
/// display's middle. Flat, folded and non-Duo windows have none.
@Test func splitHingeSources() {
    #expect(SplitLayouts.duoBook.splitHinge == CGRect(x: 460, y: 0, width: 30, height: 669))
    let bookUnreported = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 951, height: 669), widthClass: .regular,
        verticalBarEdge: .trailing, hinge: .partiallyOpen
    ))
    #expect(bookUnreported.pose == .partiallyFolded)
    #expect(bookUnreported.splitHinge == CGRect(x: 475.5, y: 0, width: 0, height: 669))
    #expect(SplitLayouts.duoFlatReported.splitHinge == nil)
    #expect(SplitLayouts.duoInnerLandscape.splitHinge == nil)
    #expect(SplitLayouts.iPadLandscape.splitHinge == nil)
    #expect(SplitLayouts.duoFolded.splitHinge == nil)
}

/// The screen divide (a board pager's side, #345): the book-pose hinge, else the flat
/// inner landscape's free-space midline, else nothing.
@Test func screenDivideSources() {
    #expect(SplitLayouts.duoBook.screenDivide() == SplitLayouts.duoBook.splitHinge)
    #expect(SplitLayouts.duoInnerLandscape.screenDivide() == CGRect(x: 433.5, y: 0, width: 0, height: 669))
    #expect(SplitLayouts.duoInnerLandscape.screenDivide(layoutDirection: .rightToLeft)
        == CGRect(x: 517.5, y: 0, width: 0, height: 669))
    #expect(SplitLayouts.duoFlatReported.screenDivide() == CGRect(x: 475.5, y: 0, width: 0, height: 669))
    #expect(SplitLayouts.duoInnerPortrait.screenDivide() == nil)
    #expect(SplitLayouts.duoFolded.screenDivide() == nil)
    #expect(SplitLayouts.iPadLandscape.screenDivide() == nil)
    #expect(DeviceLayout.standardPhone.freeSpan() == nil)
}

/// A full SwiftUI board measures the rail-free span even when root geometry already excluded the rail.
@Test func screenDivideUsesTheRealizedFreeSpanWhenFlat() {
    let measured = CGRect(x: 0, y: 583, width: 867, height: 44)
    let layout = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 867, height: 635), widthClass: .regular,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
        verticalBarEdge: .trailing, hinge: .fullyOpen
    ))
    #expect(layout.screenDivide(flatContentFrame: measured) == CGRect(x: 433.5, y: 583, width: 0, height: 44))
    let mirrored = measured.offsetBy(dx: 84, dy: 0)
    #expect(layout.screenDivide(layoutDirection: .rightToLeft, flatContentFrame: mirrored)?.midX == 517.5)
    #expect(SplitLayouts.duoBook.screenDivide(flatContentFrame: measured) == SplitLayouts.duoBook.splitHinge)
}

/// The select action opens only the list page's detail routes and compares by page.
@Test func selectActionAcceptsPageDetails() {
    let action = ListDetailSelectAction(section: .leaderboards, page: .leaderboards) { _ in }
    #expect(action.accepts(player("p")) && action.accepts(rankings) && !action.accepts(rival("r")))
    #expect(action == ListDetailSelectAction(section: .leaderboards, page: .leaderboards) { _ in })
    #expect(action != ListDetailSelectAction(section: .leaderboards, page: .rivals) { _ in })
    // The shelved dual-source regions accept everything.
    #expect(ListDetailSelectAction(section: .songs) { _ in }.accepts(rankings))
}

/// The select action's close hook returns the trailing pane to its placeholder
/// (`split-panes` R6) without affecting equality; without a hook it does nothing.
@MainActor
@Test func selectActionCloseCallsItsHook() {
    var closed = 0
    let action = ListDetailSelectAction(section: .settings, page: .settings, close: { closed += 1 }) { _ in }
    action.close()
    #expect(closed == 1)
    #expect(action == ListDetailSelectAction(section: .settings, page: .settings) { _ in })
    ListDetailSelectAction(section: .settings, page: .settings) { _ in }.close()
    #expect(closed == 1)
}

/// Songs uses two cards per row in regular windows in both orientations (`wide-columns` R1).
@Test func songsGridColumns() {
    #expect(SongGridPolicy.columns(layout: SplitLayouts.iPadLandscape) == 2)
    #expect(SongGridPolicy.columns(layout: SplitLayouts.duoInnerLandscape) == 2)
    #expect(SongGridPolicy.columns(layout: SplitLayouts.iPadPortrait) == 2)
    #expect(SongGridPolicy.columns(layout: SplitLayouts.iPhonePortrait) == 1)
    #expect(SongGridPolicy.columns(layout: SplitLayouts.largeIPhoneLandscape) == 1)
    #expect(SongGridPolicy.columns(layout: SplitLayouts.duoFolded) == 1)
    #expect(SongGridPolicy.rows([1, 2, 3, 4, 5], columns: 2) == [[1, 2], [3, 4], [5]])
    #expect(SongGridPolicy.rows([1, 2], columns: 1) == [[1], [2]])
}

/// A selected player gives each song the full width for its instrument cards (#340);
/// no player keeps the landscape grid; Filter Invalid Scores no longer does (#613).
@Test func songsGridColumnsWithSelectedPlayer() {
    func columns(_ layout: DeviceLayout, player: Bool) -> Int {
        SongProfilePanelPolicy.gridColumns(
            layout: layout, hasSelectedProfile: player
        )
    }
    #expect(columns(SplitLayouts.iPadLandscape, player: false) == 2)
    #expect(columns(SplitLayouts.duoInnerLandscape, player: false) == 2)
    #expect(columns(SplitLayouts.iPadLandscape, player: true) == 1)
    #expect(columns(SplitLayouts.duoInnerLandscape, player: true) == 1)
    #expect(columns(SplitLayouts.iPadPortrait, player: true) == 1)
    #expect(columns(SplitLayouts.iPhonePortrait, player: false) == 1)
}

/// The flyout opens from a leading-edge swipe only.
@Test func flyoutEdgeSwipeRule() {
    #expect(FlyoutEdgeSwipe.opens(startFromLeading: 10, translation: CGSize(width: 90, height: 10)))
    #expect(!FlyoutEdgeSwipe.opens(startFromLeading: 80, translation: CGSize(width: 90, height: 10)))
    #expect(!FlyoutEdgeSwipe.opens(startFromLeading: 10, translation: CGSize(width: 30, height: 0)))
    #expect(!FlyoutEdgeSwipe.opens(startFromLeading: 10, translation: CGSize(width: 70, height: 120)))
}

// MARK: - Settings list/detail (issue #371)

/// Settings opens every topic and Licenses beside its list; selecting another topic
/// replaces the open one, and closing returns to the list.
@Test func settingsAcceptsTopicsBesideItsList() {
    typealias Page = OnDemandSplitPolicy.ListPage
    for topic in SettingsTopic.allCases {
        #expect(Page.settings.accepts(.settingsTopic(topic)), "\(topic)")
        #expect(!Page.rivals.accepts(.settingsTopic(topic)) && !Page.compete.accepts(.settingsTopic(topic)))
    }
    #expect(OnDemandSplitPolicy.cut(section: .settings, path: [.settingsTopic(.instruments)])
        == .init(list: [], detail: [.settingsTopic(.instruments)], page: .settings))
    #expect(OnDemandSplitPolicy.path(selecting: .settingsTopic(.version), in: [.settingsTopic(.instruments)], section: .settings)
        == [.settingsTopic(.version)])
    #expect(OnDemandSplitPolicy.pathClosingDetail([.settingsTopic(.paths)], section: .settings) == [])
    #expect(OnDemandSplitPolicy.pathClosingDetail([], section: .settings) == nil)
}

/// Only Settings keeps its trailing pane with a centred placeholder while nothing is
/// open (owner, issue #371); every other list page starts full width.
@Test func onlySettingsShowsAPlaceholder() {
    typealias Page = OnDemandSplitPolicy.ListPage
    let placeholder = Page.settings.placeholder
    #expect(placeholder?.title == "Settings")
    #expect(placeholder?.systemImage == "gearshape")
    #expect(placeholder?.subtitle == "Select a setting to see more options here")
    #expect(placeholder?.accessibilityIdentifier == "fst.settings.placeholder")
    for page in [Page.rivals, .compete, .leaderboards, .songDetail] {
        #expect(page.placeholder == nil, "\(page)")
    }
}

/// The trailing pane shows the open item, else the page's placeholder, and nothing
/// without a split or a list page.
@Test func trailingContentFollowsSelectionAndPlaceholder() throws {
    typealias Content = OnDemandSplitPolicy.TrailingContent
    let settings = OnDemandSplitPolicy.cut(section: .settings, path: [])
    let open = OnDemandSplitPolicy.cut(section: .settings, path: [.settingsTopic(.itemShop)])
    let rivals = OnDemandSplitPolicy.cut(section: .rivals, path: [])
    let placeholder = try #require(OnDemandSplitPolicy.ListPage.settings.placeholder)
    #expect(OnDemandSplitPolicy.trailingContent(cut: settings, allowsSplit: true) == .placeholder(placeholder))
    #expect(OnDemandSplitPolicy.trailingContent(cut: open, allowsSplit: true) == .item(.settingsTopic(.itemShop)))
    #expect(OnDemandSplitPolicy.trailingContent(cut: rivals, allowsSplit: true) == Content.none)
    #expect(OnDemandSplitPolicy.trailingContent(cut: settings, allowsSplit: false) == Content.none)
    #expect(OnDemandSplitPolicy.trailingContent(cut: open, allowsSplit: false) == Content.none)
    #expect(OnDemandSplitPolicy.trailingContent(cut: nil, allowsSplit: true) == Content.none)
}
