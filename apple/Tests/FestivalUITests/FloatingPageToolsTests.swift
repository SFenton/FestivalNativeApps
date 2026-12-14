import CoreGraphics
import SwiftUI
import Testing
@testable import FestivalUI

// MARK: - FloatingPageToolsFit (issues #92, #300, #632)

@Suite("Floating page tools fit")
struct FloatingPageToolsFitTests {
    @Test("Each tool is a 44 pt circle 10 pt from its neighbour (web Gap.sm)")
    func requiredWidth() {
        #expect(FloatingPageToolsFit.slot == 44)
        #expect(FloatingPageToolsFit.requiredWidth(pageTools: 0) == 0)
        #expect(FloatingPageToolsFit.requiredWidth(pageTools: 1) == 44)
        // Sort, Filter, Quick Links.
        #expect(FloatingPageToolsFit.requiredWidth(pageTools: 3) == 152)
    }

    @Test("Negative counts are treated as zero")
    func negativeCounts() {
        #expect(FloatingPageToolsFit.requiredWidth(pageTools: -3) == 0)
    }

    @Test("The row reserves the circle plus clear space above and below")
    func reservedHeight() {
        #expect(FloatingPageToolsFit.reservedHeight == 60)
    }

    @Test("A page ends its content at the floating row's top (issue #678)")
    func pageBottomReserve() {
        // iPhone 17 Pro: the page's frame ends at the tab bar (791), the row starts 60 pt up.
        #expect(FloatingPageToolsFit.pageBottomReserve(pageBottom: 791, floatingRowTop: 731) == 60)
        // Fractional overlap rounds up so the last row never touches a button.
        #expect(FloatingPageToolsFit.pageBottomReserve(pageBottom: 791, floatingRowTop: 730.5) == 61)
    }

    @Test("No reserve where no row floats, the inset already reaches the page, or before layout")
    func pageBottomReserveNone() {
        #expect(FloatingPageToolsFit.pageBottomReserve(pageBottom: 791, floatingRowTop: nil) == 0)
        // The stack's inset already ends the page at the row: never lift twice.
        #expect(FloatingPageToolsFit.pageBottomReserve(pageBottom: 731, floatingRowTop: 731) == 0)
        #expect(FloatingPageToolsFit.pageBottomReserve(pageBottom: 700, floatingRowTop: 731) == 0)
        #expect(FloatingPageToolsFit.pageBottomReserve(pageBottom: 0, floatingRowTop: 731) == 0)
    }

    @Test("The available width is the window less a 16 pt margin each side")
    func availableWidth() {
        #expect(FloatingPageToolsFit.availableWidth(windowWidth: 402) == 370)
        #expect(FloatingPageToolsFit.availableWidth(windowWidth: 320) == 288)
        #expect(FloatingPageToolsFit.availableWidth(windowWidth: 20) == 0)
    }

    @Test("Songs keeps every tool from 320 pt up")
    func songsNeverFoldsAtStandardSizes() {
        for window: CGFloat in [320, 375, 393, 402, 440] {
            #expect(!FloatingPageToolsFit.folds(windowWidth: window, pageTools: 3))
        }
    }

    @Test("A window too narrow for the row folds")
    func narrowWindowFolds() {
        #expect(FloatingPageToolsFit.folds(windowWidth: 150, pageTools: 3))
        #expect(!FloatingPageToolsFit.folds(windowWidth: 150, pageTools: 2))
    }

    @Test("An unmeasured window never folds on width alone")
    func unmeasured() {
        #expect(!FloatingPageToolsFit.folds(windowWidth: 0, pageTools: 3))
    }
}

@Suite("Bottom row title fit")
struct BottomRowTitleFitTests {
    @Test("The complete mixed row must fit, including spacing and icon-only tools")
    func mixedRowWidth() {
        let items: [(wantsTitle: Bool, titledWidth: CGFloat)] = [
            (true, 100), (false, 200), (true, 30),
        ]
        func fits(_ width: CGFloat) -> Bool {
            BottomRowTitleFit.shouldRenderTitles(
                allowsTitles: true, isAccessibilityCategory: false, availableWidth: width,
                controlHeight: 48, spacing: 8, items: items
            )
        }
        #expect(fits(212))
        #expect(fits(211.5))
        #expect(!fits(211.4))
        #expect(!fits(0))
    }

    @Test("Titles require permission, non-accessibility text, and an opted-in item")
    func prerequisites() {
        let titled: [(wantsTitle: Bool, titledWidth: CGFloat)] = [(true, 90)]
        func fits(_ allowed: Bool, _ accessibility: Bool,
                  _ items: [(wantsTitle: Bool, titledWidth: CGFloat)]) -> Bool {
            BottomRowTitleFit.shouldRenderTitles(
                allowsTitles: allowed, isAccessibilityCategory: accessibility,
                availableWidth: 300, controlHeight: 48, spacing: 8, items: items
            )
        }
        #expect(fits(true, false, titled))
        #expect(!fits(false, false, titled))
        #expect(!fits(true, true, titled))
        #expect(!fits(true, false, []))
        #expect(!fits(true, false, [(false, 90)]))
    }
}

// MARK: - Placement policy (R35)

@Suite("Page tools row placement")
struct PageToolsRowPolicyTests {
    @Test("The policy covers every horizontal, vertical, flyout and bar-only combination")
    func allCombinations() {
        for floats in [false, true] {
            for vertical in [false, true] {
                for stays in [false, true] {
                    for bottom in [false, true] {
                        for slab in [false, true] {
                            for flyout in [false, true] {
                                let destination = PageToolsRowPolicy.destination(
                                    floatsAboveTabBar: floats, verticalBar: vertical,
                                    staysInBar: stays, prefersBottomRail: bottom,
                                    slabPhone: slab, flyout: flyout
                                )
                                let floating = !stays && (floats || (bottom && (vertical || flyout)))
                                #expect(
                                    destination == (floating ? .floatingRow : .bar),
                                    "floats=\(floats) vertical=\(vertical) stays=\(stays) bottom=\(bottom) slab=\(slab) flyout=\(flyout)"
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    @Test("A tab bar floats, but a system-rail-only tool stays in the bar")
    func keyDestinations() {
        #expect(PageToolsRowPolicy.destination(
            floatsAboveTabBar: true, verticalBar: false, staysInBar: false, prefersBottomRail: false
        ) == .floatingRow)
        #expect(PageToolsRowPolicy.destination(
            floatsAboveTabBar: false, verticalBar: true, staysInBar: false, prefersBottomRail: true
        ) == .floatingRow)
        #expect(PageToolsRowPolicy.destination(
            floatsAboveTabBar: false, verticalBar: true, staysInBar: false, prefersBottomRail: false
        ) == .bar)
        #expect(PageToolsRowPolicy.destination(
            floatsAboveTabBar: true, verticalBar: true, staysInBar: true, prefersBottomRail: true
        ) == .bar)
        #expect(PageToolsRowPolicy.destination(
            floatsAboveTabBar: true, verticalBar: false, staysInBar: false,
            prefersBottomRail: false, slabPhone: true
        ) == .floatingRow)
        #expect(PageToolsRowPolicy.destination(
            floatsAboveTabBar: false, verticalBar: false, staysInBar: false,
            prefersBottomRail: true, flyout: true
        ) == .floatingRow)
        #expect(PageToolsRowPolicy.destination(
            floatsAboveTabBar: false, verticalBar: false, staysInBar: false,
            prefersBottomRail: false, flyout: true
        ) == .bar)
    }
}

@Suite("Page tools row edge")
struct PageToolsRowEdgeTests {
    @Test("Bottom tab bars (slab iPhone, compact iPad, Duo inner portrait) use the top; flyout and Duo vertical bars use the bottom")
    func deviceMatrix() {
        let cases: [(DeviceLayout.Pose, Bool, PageToolsRowEdge)] = [
            (.standard, true, .top), // Slab iPhone and compact iPad.
            (.standard, false, .bottom), // Regular iPad flyout.
            (.folded, false, .bottom),
            (.folded, true, .bottom),
            (.partiallyFolded, false, .bottom), // Duo book landscape vertical bar.
            (.partiallyFolded, true, .top), // Duo partially folded portrait tab bar.
            (.unfolded, false, .bottom), // Duo unfolded landscape vertical bar.
            (.unfolded, true, .top), // Duo unfolded portrait tab bar.
        ]
        for (pose, hasBottomTabBar, expected) in cases {
            #expect(PageToolsRowPolicy.rowEdge(
                pose: pose, hasBottomTabBar: hasBottomTabBar
            ) == expected)
        }
    }
}

@Suite("Slab iPhone chrome")
struct SlabPhoneChromeTests {
    @Test("Only a standard-pose phone with a horizontal tab bar is a slab iPhone")
    func formFactors() {
        #expect(SlabPhoneChrome.applies(
            floatsPageTools: true, pose: .standard, isPhone: true
        ))
        #expect(!SlabPhoneChrome.applies(
            floatsPageTools: true, pose: .standard, isPhone: false
        ))
        #expect(!SlabPhoneChrome.applies(
            floatsPageTools: true, pose: .folded, isPhone: true
        ))
        #expect(!SlabPhoneChrome.applies(
            floatsPageTools: true, pose: .unfolded, isPhone: true
        ))
        #expect(!SlabPhoneChrome.applies(
            floatsPageTools: false, pose: .standard, isPhone: true
        ))
    }
}

// MARK: - FloatingPageToolsMotion (issue #632)

@Suite("Floating page tools motion")
struct FloatingPageToolsMotionTests {
    @Test("Web MobileFloatingActionButton timings")
    func webConstants() {
        #expect(FloatingPageToolsMotion.staggerInterval == 0.125)
        #expect(FloatingPageToolsMotion.fadeDuration == 0.4)
        #expect(FloatingPageToolsMotion.quickFade == 0.15)
        #expect(FloatingPageToolsMotion.rise == 12)
    }

    @Test("First reveal staggers, a revisit cross-fades, Reduce Motion removes both")
    func resolve() {
        #expect(FloatingPageToolsMotion.resolve(reduceMotion: false, revealed: false) == .staggered)
        #expect(FloatingPageToolsMotion.resolve(reduceMotion: false, revealed: true) == .quick)
        #expect(FloatingPageToolsMotion.resolve(reduceMotion: true, revealed: false) == .none)
        #expect(FloatingPageToolsMotion.resolve(reduceMotion: true, revealed: true) == .none)
    }

    @Test("The stagger reveals right to left")
    func staggerRightToLeft() {
        #expect(FloatingPageToolsMotion.staggerDelay(index: 2, count: 3) == 0)
        #expect(FloatingPageToolsMotion.staggerDelay(index: 1, count: 3) == 0.125)
        #expect(FloatingPageToolsMotion.staggerDelay(index: 0, count: 3) == 0.25)
        #expect(FloatingPageToolsMotion.staggerDelay(index: 3, count: 3) == 0)
        #expect(FloatingPageToolsMotion.staggerDelay(index: -1, count: 3) == 0)
    }
}

// MARK: - PageToolsRegistry (issue #92)

@Suite("Floating page tools registry")
@MainActor
struct PageToolsRegistryTests {
    private func entry(_ registry: PageToolsRegistry, _ scope: UUID, _ order: Int) -> UUID {
        let id = UUID()
        registry.upsert(id: id, scope: scope, order: order, content: AnyView(EmptyView()))
        return id
    }

    @Test("The selected row's top is kept until that row clears it (issue #633)")
    func floatingRowTopOwnership() {
        let registry = PageToolsRegistry()
        let songs = UUID()
        let leaderboards = UUID()
        #expect(registry.floatingRowTop == nil)
        registry.reportFloatingRow(top: 808, from: songs)
        #expect(registry.floatingRowTop == 808)
        // Tab switch: the new tab reports before the old one's late clear.
        registry.reportFloatingRow(top: 806, from: leaderboards)
        registry.reportFloatingRow(top: nil, from: songs)
        #expect(registry.floatingRowTop == 806)
        registry.reportFloatingRow(top: nil, from: leaderboards)
        #expect(registry.floatingRowTop == nil)
    }

    @Test("Leaving the tab bar forgets pages, so a page popped meanwhile never returns as the front (#633)")
    func resetPagesForgetsStalePages() {
        let registry = PageToolsRegistry()
        let songs = UUID()
        let detail = UUID()
        registry.pageAppeared(songs)
        _ = entry(registry, songs, PageToolOrder.primary)
        registry.pageAppeared(detail)
        _ = entry(registry, detail, PageToolOrder.primary)
        registry.reportFloatingRow(top: 808, from: UUID())
        registry.markRevealed(detail)
        // Rotated to the vertical bar: Song Detail is popped while no registry is published.
        registry.resetPages()
        #expect(registry.frontScope == nil)
        #expect(registry.frontItems.isEmpty)
        #expect(registry.entries.isEmpty)
        #expect(registry.floatingRowTop == nil)
        #expect(registry.hasRevealed(detail))
        // Back in portrait, only Songs reports itself.
        registry.pageAppeared(songs)
        let sort = entry(registry, songs, PageToolOrder.primary)
        #expect(registry.frontScope == songs)
        #expect(registry.frontItems.map(\.id) == [sort])
    }

    @Test("No page on screen shows no tools")
    func emptyWithoutPage() {
        let registry = PageToolsRegistry()
        _ = entry(registry, UUID(), PageToolOrder.primary)
        #expect(registry.frontItems.isEmpty)
    }

    @Test("Tools sort by order, keeping registration order for ties")
    func ordering() {
        let registry = PageToolsRegistry()
        let page = UUID()
        registry.pageAppeared(page)
        let quickLinks = entry(registry, page, PageToolOrder.quickLinks)
        let filter = entry(registry, page, PageToolOrder.secondary)
        let sort = entry(registry, page, PageToolOrder.primary)
        let sortTwin = entry(registry, page, PageToolOrder.primary)
        #expect(registry.frontItems.map(\.id) == [sort, sortTwin, filter, quickLinks])
    }

    @Test("Only a page with registered tools reserves the floating row (issue #678)")
    func hasToolsPerPage() {
        let registry = PageToolsRegistry()
        let profile = UUID()
        let board = UUID()
        registry.pageAppeared(profile)
        registry.pageAppeared(board)
        #expect(!registry.hasTools(in: profile))
        let quickLinks = entry(registry, profile, PageToolOrder.primary)
        #expect(registry.hasTools(in: profile))
        #expect(!registry.hasTools(in: board))
        registry.remove(id: quickLinks)
        #expect(!registry.hasTools(in: profile))
    }

    @Test("Only the front page's tools show; popping restores the page below")
    func frontPageScoping() {
        let registry = PageToolsRegistry()
        let songs = UUID()
        let detail = UUID()
        registry.pageAppeared(songs)
        let sort = entry(registry, songs, PageToolOrder.primary)
        registry.pageAppeared(detail)
        let paths = entry(registry, detail, PageToolOrder.secondary)
        #expect(registry.frontItems.map(\.id) == [paths])
        registry.pageDisappeared(detail)
        #expect(registry.frontItems.map(\.id) == [sort])
    }

    @Test("A page that reappears becomes the front page again")
    func reappearMovesToFront() {
        let registry = PageToolsRegistry()
        let first = UUID()
        let second = UUID()
        registry.pageAppeared(first)
        registry.pageAppeared(second)
        let tool = entry(registry, first, PageToolOrder.primary)
        registry.pageAppeared(first)
        #expect(registry.frontItems.map(\.id) == [tool])
    }

    @Test("A page in an unselected tab never takes the front (#487)")
    func unselectedTabNeverTakesFront() {
        let registry = PageToolsRegistry()
        let songs = UUID()
        let settings = UUID()
        registry.pageVisibilityChanged(songs, onScreen: true, inSelectedTab: true)
        let sort = entry(registry, songs, PageToolOrder.primary)
        let quickLinks = entry(registry, settings, PageToolOrder.quickLinks)
        // A deselect drops the profile tabs; SwiftUI calls Settings' root `onAppear`.
        registry.pageVisibilityChanged(settings, onScreen: true, inSelectedTab: false)
        #expect(registry.frontItems.map(\.id) == [sort])
        // Choosing Settings brings its tools forward; leaving it restores Songs'.
        registry.pageVisibilityChanged(songs, onScreen: true, inSelectedTab: false)
        registry.pageVisibilityChanged(settings, onScreen: true, inSelectedTab: true)
        #expect(registry.frontItems.map(\.id) == [quickLinks])
        registry.pageVisibilityChanged(settings, onScreen: true, inSelectedTab: false)
        registry.pageVisibilityChanged(songs, onScreen: true, inSelectedTab: true)
        #expect(registry.frontItems.map(\.id) == [sort])
    }

    @Test("A page off screen in the selected tab is not the front")
    func offScreenInSelectedTab() {
        let registry = PageToolsRegistry()
        let songs = UUID()
        let detail = UUID()
        registry.pageVisibilityChanged(songs, onScreen: true, inSelectedTab: true)
        let sort = entry(registry, songs, PageToolOrder.primary)
        registry.pageVisibilityChanged(detail, onScreen: true, inSelectedTab: true)
        let paths = entry(registry, detail, PageToolOrder.secondary)
        #expect(registry.frontItems.map(\.id) == [paths])
        registry.pageVisibilityChanged(detail, onScreen: false, inSelectedTab: true)
        #expect(registry.frontItems.map(\.id) == [sort])
    }

    @Test("Replacing a tool keeps its slot; removing it drops it")
    func upsertAndRemove() {
        let registry = PageToolsRegistry()
        let page = UUID()
        registry.pageAppeared(page)
        let sort = entry(registry, page, PageToolOrder.primary)
        let filter = entry(registry, page, PageToolOrder.primary)
        registry.upsert(id: sort, scope: page, order: PageToolOrder.primary, content: AnyView(Text("Sort")))
        #expect(registry.frontItems.map(\.id) == [sort, filter])
        registry.remove(id: sort)
        #expect(registry.frontItems.map(\.id) == [filter])
    }

    @Test("Window width reports are stored")
    func reportWindow() {
        let registry = PageToolsRegistry()
        #expect(registry.windowWidth == 0)
        registry.reportWindow(width: 402)
        #expect(registry.windowWidth == 402)
        registry.reportWindow(width: 402)
        #expect(registry.windowWidth == 402)
    }

    @Test("A page's tools are revealed once; a revisit does not replay (web hasVisitedPage)")
    func revealedOnce() {
        let registry = PageToolsRegistry()
        let songs = UUID()
        let detail = UUID()
        registry.pageAppeared(songs)
        #expect(registry.frontScope == songs)
        #expect(!registry.hasRevealed(songs))
        registry.markRevealed(songs)
        registry.markRevealed(songs)
        #expect(registry.hasRevealed(songs))
        registry.pageAppeared(detail)
        #expect(registry.frontScope == detail)
        #expect(!registry.hasRevealed(detail))
        registry.pageDisappeared(detail)
        #expect(registry.frontScope == songs)
        #expect(registry.hasRevealed(songs))
    }

    @Test("A covering sheet hides the tools without dropping them")
    func covered() {
        let registry = PageToolsRegistry()
        let page = UUID()
        registry.pageAppeared(page)
        let sort = entry(registry, page, PageToolOrder.primary)
        #expect(!registry.isCovered)
        registry.setCovered(true)
        #expect(registry.isCovered)
        #expect(registry.frontItems.map(\.id) == [sort])
        registry.setCovered(false)
        #expect(!registry.isCovered)
    }

    @Test("No page on screen has no front scope")
    func noFrontScope() {
        #expect(PageToolsRegistry().frontScope == nil)
    }

    @Test("An inline menu choice runs only after its sheet has closed")
    func inlineMenuChoiceRunsAfterDismissal() {
        let registry = PageToolsRegistry()
        var picked: [String] = []
        let sort = PageToolMenuChoice(id: "sort", label: AnyView(Text("Sort…"))) { picked.append("sort") }
        let filter = PageToolMenuChoice(id: "filter", label: AnyView(Text("Filter…"))) { picked.append("filter") }
        registry.presentInlineMenu(title: "Sort and Filter", choices: [sort, filter])
        #expect(registry.inlineMenu?.title == "Sort and Filter")
        #expect(registry.inlineMenu?.choices.map(\.id) == ["sort", "filter"])
        registry.choose(filter)
        #expect(registry.inlineMenu == nil)
        #expect(picked.isEmpty)
        registry.inlineMenuDismissed()
        #expect(picked == ["filter"])
        registry.inlineMenuDismissed()
        #expect(picked == ["filter"])
    }

    @Test("Closing an inline menu without a choice runs nothing")
    func inlineMenuCloseRunsNothing() {
        let registry = PageToolsRegistry()
        var ran = false
        let choice = PageToolMenuChoice(id: "a", label: AnyView(Text("A"))) { ran = true }
        registry.presentInlineMenu(title: "Rank By", choices: [choice])
        registry.inlineMenu = nil
        registry.inlineMenuDismissed()
        #expect(!ran)
        #expect(registry.inlineMenu == nil)
    }
}

// MARK: - Host gate (iPhone, iPhone Duo)

@Suite("Floating page tools host")
struct FloatingPageToolsHostTests {
    @Test("iPhone portrait floats page tools")
    func iPhoneHosts() {
        let phone = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 402, height: 874), widthClass: .compact,
            safeAreaInsets: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)
        ))
        #expect(FloatingPageToolsHost.floatsPageTools(in: phone))
    }

    @Test("Large iPhone landscape (regular width, horizontal tab bar) floats page tools")
    func iPhoneLandscapeFloats() {
        let landscape = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 956, height: 440), widthClass: .regular, heightClass: .compact,
            safeAreaInsets: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62)
        ))
        #expect(landscape.sectionChrome == .tabBar)
        #expect(FloatingPageToolsHost.floatsPageTools(in: landscape))
    }

    @Test("Duo inner portrait, flat or partially folded, floats page tools (#633)")
    func duoInnerPortraitFloats() {
        let inner = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .fullyOpen
        ))
        let tabletop = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .partiallyOpen
        ))
        #expect(inner.sectionChrome == .tabBar)
        #expect(FloatingPageToolsHost.floatsPageTools(in: inner))
        #expect(tabletop.sectionChrome == .tabBar)
        #expect(FloatingPageToolsHost.floatsPageTools(in: tabletop))
    }

    @Test("Compact iPad windows float page tools; the regular sidebar shell keeps bar items")
    func iPadWindows() {
        let slideOver = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 375, height: 820), widthClass: .compact
        ))
        let sidebar = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 1180, height: 820), widthClass: .regular, usesSidebarShell: true
        ))
        #expect(slideOver.sectionChrome == .tabBar)
        #expect(FloatingPageToolsHost.floatsPageTools(in: slideOver))
        #expect(sidebar.sectionChrome == .sidebar)
        #expect(!FloatingPageToolsHost.floatsPageTools(in: sidebar))
    }

    @Test("Duo vertical bars do not opt into a row by host chrome alone")
    func verticalBarsDoNot() {
        let folded = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            verticalBarEdge: .trailing, hinge: .closed
        ))
        let foldedLandscape = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 678, height: 466), widthClass: .compact, heightClass: .compact,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 21, trailing: 84),
            verticalBarEdge: .trailing, hinge: .closed
        ))
        let innerLandscape = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 84),
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        let book = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            verticalBarEdge: .leading, hinge: .partiallyOpen
        ))
        for layout in [folded, foldedLandscape, innerLandscape, book] {
            #expect(layout.sectionChrome.isVerticalBar)
            #expect(!FloatingPageToolsHost.floatsPageTools(in: layout))
        }
    }

    @Test("The Mac sidebar shell never floats page tools")
    func macDoesNot() {
        let mac = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 1280, height: 800), widthClass: .regular, usesSidebarShell: true
        ))
        #expect(!FloatingPageToolsHost.floatsPageTools(in: mac))
    }
}
