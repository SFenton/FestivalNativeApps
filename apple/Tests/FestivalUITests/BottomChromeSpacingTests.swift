import CoreGraphics
import Testing
@testable import FestivalUI

// MARK: - Bottom chrome spacing

struct BottomChromeSpacingTests {
    @Test("Vertical controls center on the rail Search button at every supported height")
    func verticalControlsCenterOnSearch() {
        for height: CGFloat in [44, 48, 56, 62] {
            let distance = BottomChromeSpacing.verticalBarControlTopDistanceFromWindowBottom(controlHeight: height)
            let top = BottomChromeSpacing.railRowControlTop(windowBottom: 678, controlHeight: height)
            #expect(distance == 48 + height / 2)
            #expect(top == 678 - distance)
            #expect(top + height / 2 == BottomSearchFieldPlacement.railSearchButtonCenter(windowBottom: 678))
        }
        #expect(BottomChromeSpacing.railRowControlTop(windowBottom: 700, controlHeight: 48) == 628)
        #expect(BottomChromeSpacing.verticalBarControlTopDistanceFromWindowBottom(
            controlHeight: 56, railSearchButtonBottomInset: 10, railSearchButtonSize: 40
        ) == 58)
    }

    @Test("Shell reserves only occlusion and never double-counts the root safe area")
    func shellReserve() {
        for (safe, expected): (CGFloat, CGFloat) in [(0, 72), (20, 52), (21, 51), (34, 38), (80, 0)] {
            #expect(BottomChromeSpacing.shellBottomReserve(
                hasBottomTools: true, isVerticalBar: true, controlHeight: 48, baseSafeAreaBottom: safe
            ) == expected)
        }
        #expect(BottomChromeSpacing.shellBottomReserve(
            hasBottomTools: true, isVerticalBar: false, controlHeight: 44, baseSafeAreaBottom: 20
        ) == 52)
        #expect(BottomChromeSpacing.shellBottomReserve(
            hasBottomTools: false, isVerticalBar: true, controlHeight: 48, baseSafeAreaBottom: 34
        ) == 0)
        #expect(BottomChromeSpacing.shellBottomReserve(
            hasBottomTools: false, isVerticalBar: false, controlHeight: 44, baseSafeAreaBottom: 20
        ) == 0)
        #expect(BottomChromeSpacing.shellBottomReserve(
            hasBottomTools: true, isVerticalBar: true, controlHeight: 0, baseSafeAreaBottom: 34
        ) == 0)
        #expect(FloatingPageToolsFit.topRowReserve(controlHeight: 44) == 60)
    }

    @Test("List and field insets preserve exact page-end breathing room")
    func listAndFieldInsets() {
        for (existing, expected): (CGFloat, CGFloat) in [(0, 16), (2, 14), (3, 13), (16, 0), (20, 0)] {
            #expect(BottomChromeSpacing.trailingScrollInset(existingBottomInset: existing) == expected)
        }
        #expect(BottomChromeSpacing.bottomFieldScrollInset(
            containerMaxY: 678, fieldMinY: 606, fieldHeight: 48, safeAreaBottom: 34, existingBottomInset: 2
        ) == 52)
        #expect(BottomChromeSpacing.bottomFieldScrollInset(
            containerMaxY: 678, fieldMinY: 606, fieldHeight: 48, safeAreaBottom: 34
        ) == 54)
        #expect(BottomChromeSpacing.bottomFieldScrollInset(
            containerMaxY: 678, fieldMinY: 598, fieldHeight: 64, safeAreaBottom: 34, existingBottomInset: 2
        ) == 60)
        #expect(BottomChromeSpacing.bottomFieldScrollInset(
            containerMaxY: 678, fieldMinY: 400, fieldHeight: 48, safeAreaBottom: 34, existingBottomInset: 2
        ) == 258)
        #expect(BottomChromeSpacing.bottomFieldScrollInset(
            containerMaxY: 678, fieldMinY: 606, fieldHeight: 0, safeAreaBottom: 34
        ) == 0)
        #expect(BottomChromeSpacing.bottomFieldScrollInset(
            containerMaxY: 678, fieldMinY: 678, fieldHeight: 48, safeAreaBottom: 34
        ) == 0)
        #expect(BottomChromeSpacing.pageEndGap >= FloatingPageToolsFit.verticalPadding)
    }

    @Test("Pager and offline footnote retain their independent spacing")
    func pagerSpacing() {
        #expect(BottomChromeSpacing.boardPagerBottomPadding(hasShellBottomRow: true) == 8)
        #expect(BottomChromeSpacing.boardPagerBottomPadding(hasShellBottomRow: false) == 8)
        #expect(BottomChromeSpacing.pagerToOfflineFootnoteGap == 4)
    }
}
