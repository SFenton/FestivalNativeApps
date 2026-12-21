import Testing
@testable import FestivalUI
#if os(macOS)
import AppKit
#endif

// MARK: - Full-width top scrim (issue #335)

/// The page's top gradient extends under the top and both horizontal safe areas (the
/// iPhone Duo vertical bar is a leading or trailing inset), never the bottom.
@Test func topScrimExtendsUnderTheVerticalBarEdges() {
    let edges = TopEdgeScrim.extendedEdges
    #expect(edges.contains(.top))
    #expect(edges.contains(.leading))
    #expect(edges.contains(.trailing))
    #expect(!edges.contains(.bottom))
}

#if os(macOS)
/// A page beside a horizontal safe-area inset (standing in for the Duo vertical bar)
/// darkens its top edge equally on both sides of the inset's edge: the backdrop under
/// the bar gets the same scrim as the page.
#endif

// MARK: - Accessibility hard edge (scroll-edge R7, issue #393)

/// The page header keeps the soft system edge by default and asks for the hard one
/// whenever `ScrollEdgeHardEdge` is on, so the app's own Reduce Transparency or
/// Increase Contrast never leaves rows readable behind the bar.
@Test func pageTopEdgeIsHardWithAnAccessibilitySetting() {
    #expect(PageTopScrollEdge.resolve(hardEdge: false) == .soft)
    #expect(PageTopScrollEdge.resolve(hardEdge: true) == .hard)
    #expect(PageTopScrollEdge.resolve(
        hardEdge: ScrollEdgeHardEdge.resolve(reduceTransparency: true, increaseContrast: false)
    ) == .hard)
    #expect(PageTopScrollEdge.resolve(
        hardEdge: ScrollEdgeHardEdge.resolve(reduceTransparency: false, increaseContrast: true)
    ) == .hard)
}
