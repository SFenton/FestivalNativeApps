import CoreGraphics
import FestivalCore
import SwiftUI
import Testing
@testable import FestivalUI

/// Issues #333 and #349: the iPhone Duo bottom search fields (Songs' Filter field, the
/// Search tab's field and scope bar) span the full width when flat, move to the
/// trailing page across a book-pose fold, and keep the system field everywhere else.
struct BottomSearchFieldPlacementTests {
    /// iPhone Duo inner display, landscape: the field row spans the safe area left of
    /// the trailing vertical bar.
    private let innerRow = CGRect(x: 0, y: 600, width: 867, height: 60)

    @Test("Slab iPhone, iPad, and Duo unfolded portrait keep Search Songs at the top; Duo vertical bars use the bottom field")
    func slabUsesTheSystemFieldAndDuoUsesTheBottomField() {
        #expect(SongsFilterFieldPlacement.resolve(pose: .standard, chrome: .tabBar) == .system)
        #expect(SongsFilterFieldPlacement.resolve(pose: .standard, chrome: .sidebar) == .system)
        #expect(SongsFilterFieldPlacement.resolve(pose: .unfolded, chrome: .tabBar) == .system)
        #expect(SongsFilterFieldPlacement.resolve(pose: .partiallyFolded, chrome: .tabBar) == .system)
        #expect(SongsFilterFieldPlacement.resolve(pose: .folded, chrome: .verticalBar(.trailing)) == .bottom)
        #expect(SongsFilterFieldPlacement.resolve(pose: .folded, chrome: .verticalBar(.leading)) == .bottom)
        #expect(SongsFilterFieldPlacement.resolve(pose: .unfolded, chrome: .verticalBar(.trailing)) == .bottom)
        #expect(SongsFilterFieldPlacement.resolve(pose: .partiallyFolded, chrome: .verticalBar(.trailing)) == .bottom)
    }

    @Test func searchUsesTheBottomFieldOnlyOnTheDuoInnerDisplay() {
        #expect(GlobalSearchFieldPlacement.resolve(pose: .unfolded, asTab: true) == .bottom)
        #expect(GlobalSearchFieldPlacement.resolve(pose: .partiallyFolded, asTab: true) == .bottom)
        // The folded outer display's system field already spans its bottom.
        #expect(GlobalSearchFieldPlacement.resolve(pose: .folded, asTab: true) == .system)
        #expect(GlobalSearchFieldPlacement.resolve(pose: .standard, asTab: true) == .system)
        // The iPad sidebar's Search page keeps the system field.
        #expect(GlobalSearchFieldPlacement.resolve(pose: .unfolded, asTab: false) == .system)
    }

    @Test func profilesSheetUsesTheBottomFieldInEveryDuoPose() {
        for pose in [DeviceLayout.Pose.folded, .partiallyFolded, .unfolded] {
            #expect(GlobalSearchFieldPlacement.resolve(pose: pose, asTab: false, inSheet: true) == .bottom)
        }
        // iPhone and iPad keep the system field under the sheet's title.
        #expect(GlobalSearchFieldPlacement.resolve(pose: .standard, asTab: false, inSheet: true) == .system)
    }

    @Test func onlyThePhoneSearchTabDrawsItsLargeTitleInTheBarRow() {
        // Issue #611: the tab's bar row has no items, so the large title fills it.
        #expect(GlobalSearchTitleStyle.resolve(asTab: true) == .inlineLarge)
        // The iPad sidebar page's row holds the bell and Profile; it keeps the default.
        #expect(GlobalSearchTitleStyle.resolve(asTab: false) == .standard)
    }

    @Test func onlyABookFoldMovesTheColumnToTheTrailingPage() {
        let fold = CGRect(x: 455, y: 0, width: 41, height: 669)
        let book = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular, verticalBarEdge: .trailing,
            hinge: .partiallyOpen, divisions: [fold]
        ))
        #expect(BottomSearchFieldPlacement.pageHinge(for: book) == fold)
        // Owner (#349): fully unfolded, the field takes the full bottom width; since
        // #361 the split hinge is nil flat too.
        let flat = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        #expect(flat.splitHinge == nil)
        #expect(BottomSearchFieldPlacement.pageHinge(for: flat) == nil)
        let folded = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            verticalBarEdge: .trailing, hinge: .closed
        ))
        #expect(BottomSearchFieldPlacement.pageHinge(for: folded) == nil)
        #expect(BottomSearchFieldPlacement.pageHinge(for: .standardPhone) == nil)
    }

    @Test func flatInnerLandscapeKeepsTheFullWidth() {
        let padding = BottomSearchFieldPlacement.horizontalPadding(container: innerRow, hinge: nil)
        #expect(padding.leading == 16)
        #expect(padding.trailing == 16)
    }

    @Test func noHingeKeepsStandardMargins() {
        // Folded (outer display), iPhone-sized rows.
        let padding = BottomSearchFieldPlacement.horizontalPadding(
            container: CGRect(x: 0, y: 600, width: 382, height: 60), hinge: nil
        )
        #expect(padding.leading == 16)
        #expect(padding.trailing == 16)
    }

    @Test func standaloneActionsReserveTheirWidthAndOneGap() {
        let ltr = BottomSearchFieldPlacement.actionPadding(
            container: innerRow, hinge: nil, actionWidth: 96, layoutDirection: .leftToRight
        )
        #expect(ltr.leading == 16)
        #expect(ltr.trailing == CGFloat(16 + 96 + 8))
        let rtl = BottomSearchFieldPlacement.actionPadding(
            container: innerRow, hinge: nil, actionWidth: 96, layoutDirection: .rightToLeft
        )
        #expect(rtl.leading == CGFloat(16 + 96 + 8))
        #expect(rtl.trailing == 16)
    }

    @Test func bookPoseFoldPutsTheFieldOnTheRightPage() {
        // A 24 pt active fold through the middle of the 951 pt window.
        let fold = CGRect(x: 463.5, y: 0, width: 24, height: 669)
        let padding = BottomSearchFieldPlacement.horizontalPadding(container: innerRow, hinge: fold)
        #expect(padding.leading == 487.5 + 16)
        #expect(padding.trailing == 16)
    }

    @Test func bookPoseWithoutAReportedRegionUsesTheMidline() {
        // `DeviceLayout.splitHinge` while partially folded with no division: a zero-width midline.
        let midline = CGRect(x: 475.5, y: 0, width: 0, height: 669)
        let padding = BottomSearchFieldPlacement.horizontalPadding(container: innerRow, hinge: midline)
        #expect(padding.leading == 475.5 + 16)
    }

    @Test func bookActionsGetTheMeasuredTrailingPaneWithoutMovingGlobalSearch() throws {
        let fold = CGRect(x: 450, y: 0, width: 32, height: 669)
        let leftToRight = try #require(BottomSearchFieldPlacement.bookActionSplit(
            container: innerRow, hinge: fold, minimumActionWidth: 96, layoutDirection: .leftToRight
        ))
        #expect(innerRow.maxX - leftToRight.fieldTrailing == fold.minX - 16)
        #expect(leftToRight.actionWidth == innerRow.maxX - fold.maxX - 32)
        let rightToLeft = try #require(BottomSearchFieldPlacement.bookActionSplit(
            container: innerRow, hinge: fold, minimumActionWidth: 96, layoutDirection: .rightToLeft
        ))
        #expect(innerRow.minX + rightToLeft.fieldTrailing == fold.maxX + 16)
        #expect(rightToLeft.actionWidth == fold.minX - innerRow.minX - 32)
        #expect(BottomSearchFieldPlacement.horizontalPadding(container: innerRow, hinge: fold).leading == fold.maxX + 16)
    }

    @Test func bookActionsDoNotSplitWhenEitherPaneCannotFit() {
        let fold = CGRect(x: 450, y: 0, width: 32, height: 669)
        #expect(BottomSearchFieldPlacement.bookActionSplit(
            container: innerRow, hinge: nil, minimumActionWidth: 96, layoutDirection: .leftToRight
        ) == nil)
        let narrowTrailing = CGRect(x: 0, y: 600, width: 609, height: 60)
        let narrowLeading = CGRect(x: 219, y: 600, width: 648, height: 60)
        for row in [narrowTrailing, narrowLeading] {
            #expect(BottomSearchFieldPlacement.bookActionSplit(
                container: row, hinge: fold, minimumActionWidth: 96, layoutDirection: .leftToRight
            ) == nil)
        }
    }

    @Test func rightToLeftUsesTheTrailingLeftPage() {
        let fold = CGRect(x: 463.5, y: 0, width: 24, height: 669)
        let padding = BottomSearchFieldPlacement.horizontalPadding(
            container: innerRow, hinge: fold, layoutDirection: .rightToLeft
        )
        // Leading is the right side: it reaches past the fold's left edge.
        #expect(padding.leading == 867 - 463.5 + 16)
        #expect(padding.trailing == 16)
    }

    @Test func horizontalFoldKeepsTheFullWidth() {
        // Inner portrait (laptop pose): the fold runs across the window, not beside the field.
        let fold = CGRect(x: 0, y: 463.5, width: 669, height: 24)
        let padding = BottomSearchFieldPlacement.horizontalPadding(
            container: CGRect(x: 0, y: 860, width: 669, height: 60), hinge: fold
        )
        #expect(padding.leading == 16)
    }

    @Test func hingeOutsideTheRowOrTooNarrowAPageKeepsTheFullWidth() {
        let fold = CGRect(x: 463.5, y: 0, width: 24, height: 669)
        // A row entirely on one side of the hinge.
        let left = BottomSearchFieldPlacement.horizontalPadding(
            container: CGRect(x: 0, y: 600, width: 450, height: 60), hinge: fold
        )
        #expect(left.leading == 16)
        // The trailing page would leave the field under 200 pt.
        let narrow = BottomSearchFieldPlacement.horizontalPadding(
            container: CGRect(x: 0, y: 600, width: 700, height: 60), hinge: fold
        )
        #expect(narrow.leading == 16)
        // Not measured yet.
        let zero = BottomSearchFieldPlacement.horizontalPadding(container: .zero, hinge: fold)
        #expect(zero.leading == 16)
    }

    @Test func keyboardLiftClosesOnlyTheGapTheSystemLeaves() {
        // Duo outer display: the system lifted the row to 505 but the keyboard starts at
        // 433, so the field (ending 8 pt above the row, at 497) needs 72 pt more to clear it by 8.
        #expect(BottomSearchFieldPlacement.keyboardLift(rowBottom: 505, keyboardTop: 433) == 72)
        // Already clear, hidden, or a hardware keyboard's off-screen frame: no lift.
        #expect(BottomSearchFieldPlacement.keyboardLift(rowBottom: 425, keyboardTop: 433) == 0)
        #expect(BottomSearchFieldPlacement.keyboardLift(rowBottom: 644, keyboardTop: nil) == 0)
        #expect(BottomSearchFieldPlacement.keyboardLift(rowBottom: 644, keyboardTop: 685) == 0)
        // Fractional overlap rounds up, so the field never touches the keyboard.
        #expect(BottomSearchFieldPlacement.keyboardLift(rowBottom: 433.4, keyboardTop: 433) == 1)
    }

    // MARK: Search button alignment (#358)

    @Test func theFieldIsAsTallAsTheSearchButtonInThePose() {
        // Folded (every rotation) and inner landscape: the vertical bar's 48 pt button.
        #expect(BottomSearchFieldPlacement.fieldHeight(for: .verticalBar(.trailing)) == 48)
        #expect(BottomSearchFieldPlacement.fieldHeight(for: .verticalBar(.leading)) == 48)
        // Inner portrait: the tab bar's 62 pt Search button.
        #expect(BottomSearchFieldPlacement.fieldHeight(for: .tabBar) == 62)
    }

    @Test func bottomScrollInsetReservesClearanceAboveTheDuoField() {
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 678, fieldMinY: 606, fieldHeight: 48, safeAreaBottom: 34
        ) == 46)
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 466, fieldMinY: 400, fieldHeight: 48, safeAreaBottom: 21
        ) == 53)
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 669, fieldMinY: 597, fieldHeight: 48, safeAreaBottom: 20
        ) == 60)
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 678, fieldMinY: 590, fieldHeight: 64, safeAreaBottom: 34
        ) == 62)
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 678, fieldMinY: 340, fieldHeight: 48, safeAreaBottom: 34
        ) == 312)
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 678, fieldMinY: 606, fieldHeight: 48, safeAreaBottom: 34, clearance: 4
        ) == 42)
    }

    @Test func bottomScrollInsetGuardsUnlaidGeometryAndClampsToTheSafeArea() {
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 678, fieldMinY: 0, fieldHeight: 0, safeAreaBottom: 34
        ) == 0)
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 0, fieldMinY: 0, fieldHeight: 48, safeAreaBottom: 34
        ) == 0)
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 678, fieldMinY: 678, fieldHeight: 48, safeAreaBottom: 34
        ) == 0)
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 678, fieldMinY: 700, fieldHeight: 48, safeAreaBottom: 34
        ) == 0)
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 678, fieldMinY: 652, fieldHeight: 48, safeAreaBottom: 34
        ) == 0)
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 678, fieldMinY: 652, fieldHeight: 48, safeAreaBottom: 50
        ) == 0)
        #expect(BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: 678, fieldMinY: 606, fieldHeight: 48, safeAreaBottom: 80
        ) == 0)
    }

    @Test func pageToolsShareTheSearchRowsHeightAndWidth() {
        #expect(PageToolMetrics.rowControlHeight(for: .verticalBar(.trailing)) == 48)
        #expect(PageToolMetrics.rowControlHeight(for: .verticalBar(.leading)) == 48)
        #expect(PageToolMetrics.rowControlHeight(for: .tabBar) == 62)
        #expect(PageToolMetrics.rowControlHeight(for: .sidebar) >= PageToolMetrics.minimumTarget)
        #expect(PageToolMetrics.iconRowWidth(count: 2, height: 48) == 104)
        #expect(PageToolMetrics.iconRowWidth(count: 2, height: 62) == 132)
        #expect(PageToolMetrics.iconRowWidth(count: 0, height: 48) == 0)
    }

    @Test func pageToolRowsUseOneMetricOwner() {
        let vertical = PageToolMetrics.row(for: .verticalBar(.trailing))
        #expect(vertical == PageToolMetrics.Row(
            controlHeight: 48,
            spacing: 8,
            sharesSearchRow: true
        ))
        let horizontal = PageToolMetrics.row(for: .tabBar)
        #expect(horizontal == PageToolMetrics.Row(
            controlHeight: 44,
            spacing: 10,
            sharesSearchRow: false
        ))
    }

    @Test func pagerChromeAlignsWithRailSearchOnlyWhenNeeded() {
        #expect(BottomSearchFieldPlacement.railAlignedChromeOffset(
            chrome: .verticalBar(.trailing),
            safeBottom: 643,
            windowBottom: 678,
            controlHeight: 48,
            slotBottomPadding: 8
        ) == 19)
        #expect(BottomSearchFieldPlacement.railAlignedChromeOffset(
            chrome: .verticalBar(.trailing),
            safeBottom: 643,
            windowBottom: 678,
            controlHeight: 56,
            slotBottomPadding: 8
        ) == 23)
        #expect(BottomSearchFieldPlacement.railAlignedChromeOffset(
            chrome: .tabBar,
            safeBottom: 643,
            windowBottom: 678,
            controlHeight: 48,
            slotBottomPadding: 8
        ) == nil)
    }

    @Test func railSearchCenterIsSharedByTheFieldAndItsToolRow() {
        #expect(BottomSearchFieldPlacement.railSearchButtonCenter(windowBottom: 669) == 621)
        #expect(BottomSearchFieldPlacement.railSearchButtonCenter(windowBottom: 678) == 630)
    }

    @Test func innerLandscapeCentresTheFieldOnTheRailSearchButton() {
        // Measured (iOS 27.1 simulator, 951 × 669): rail Search 48 pt at y 597–645,
        // the row's safe-area bottom at 635. The field reaches 10 pt into the bottom
        // inset so its 597–645 span matches the button's.
        let padding = BottomSearchFieldPlacement.searchButtonAlignedBottomPadding(
            chrome: .verticalBar(.trailing), rowBottom: 635, windowBottom: 669,
            fieldHeight: 48, keyboardTop: nil
        )
        #expect(padding == -10)
        let fieldBottom = 635 - (padding ?? 0)
        #expect(fieldBottom - 24 == 621, "Field centre on the button's centre")
    }

    @Test func foldedPortraitCentresTheFieldOnTheRailSearchButton() {
        // Folded portrait 466 × 678: rail Search at y 606–654.
        // Measured live: the row (and `DeviceLayout.size`) ends at 644, 34 pt above the
        // window's bottom, so the field reaches 10 pt below it.
        let layout = Self.duo(.closed, size: CGSize(width: 466, height: 678))
        #expect(layout.sectionChrome.isVerticalBar)
        let padding = BottomSearchFieldPlacement.bottomPadding(
            chrome: layout.sectionChrome, rowBottom: 644, windowBottom: 678, fieldHeight: 48,
            keyboardTop: nil
        )
        #expect(644 - padding == 654)
    }

    @Test func largerTextStaysCentredOnTheButton() {
        // A 60 pt field (large Dynamic Type) keeps the 621 centre: 591–651.
        let padding = BottomSearchFieldPlacement.searchButtonAlignedBottomPadding(
            chrome: .verticalBar(.trailing), rowBottom: 635, windowBottom: 669,
            fieldHeight: 60, keyboardTop: nil
        )
        #expect(padding == -16)
    }

    @Test func theKeyboardOrATabBarKeepsTheStandardRow() {
        let landscape = Self.duo(.fullyOpen, size: CGSize(width: 951, height: 669))
        // Software keyboard up: above it, with any measured lift.
        #expect(BottomSearchFieldPlacement.bottomPadding(
            chrome: landscape.sectionChrome, rowBottom: 330, windowBottom: 669, fieldHeight: 48, keyboardTop: 340
        ) == 8)
        #expect(BottomSearchFieldPlacement.bottomPadding(
            chrome: landscape.sectionChrome, rowBottom: 360, windowBottom: 669, fieldHeight: 48, keyboardTop: 340
        ) == 28)
        // A hardware keyboard's off-screen frame still aligns with the button.
        #expect(BottomSearchFieldPlacement.bottomPadding(
            chrome: landscape.sectionChrome, rowBottom: 635, windowBottom: 669, fieldHeight: 48, keyboardTop: 669
        ) == -10)
        // Inner portrait: the Search button is in the tab bar the field must not cover.
        let portrait = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .fullyOpen
        ), dualSource: false)
        #expect(portrait.sectionChrome == .tabBar)
        #expect(BottomSearchFieldPlacement.bottomPadding(
            chrome: portrait.sectionChrome, rowBottom: 868, windowBottom: 951, fieldHeight: 62, keyboardTop: nil
        ) == 8)
        // Not measured yet.
        #expect(BottomSearchFieldPlacement.bottomPadding(
            chrome: landscape.sectionChrome, rowBottom: 0, windowBottom: 0, fieldHeight: 0, keyboardTop: nil
        ) == 8)
        #expect(BottomSearchFieldPlacement.bottomPadding(
            chrome: DeviceLayout.standardPhone.sectionChrome, rowBottom: 635, windowBottom: 669, fieldHeight: 48, keyboardTop: nil
        ) == 8)
    }

    @Test func innerPortraitStacksTheFieldAboveTheFloatingTools() {
        // Issue #633: Duo inner portrait floats page tools in a 60 pt row above the tab
        // bar; the page's safe area still ends at the bar (868), so the field clears
        // the row (top 808) and sits 8 pt above it.
        let padding = BottomSearchFieldPlacement.bottomPadding(
            chrome: .tabBar, rowBottom: 868, windowBottom: 951, fieldHeight: 62, keyboardTop: nil,
            floatingRowTop: 808
        )
        #expect(padding == 68)
        let fieldBottom: CGFloat = 868 - padding
        #expect(fieldBottom == 800, "8 pt above the floating row's top")
        // Where the row is already outside the page's safe area, nothing is added.
        #expect(BottomSearchFieldPlacement.bottomPadding(
            chrome: .tabBar, rowBottom: 808, windowBottom: 951, fieldHeight: 62, keyboardTop: nil,
            floatingRowTop: 808
        ) == 8)
        // Keyboard up: the row rides above it with the page, so the field stays above
        // the row; a larger keyboard lift wins.
        #expect(BottomSearchFieldPlacement.bottomPadding(
            chrome: .tabBar, rowBottom: 500, windowBottom: 951, fieldHeight: 62, keyboardTop: 500,
            floatingRowTop: 440
        ) == 68)
        #expect(BottomSearchFieldPlacement.bottomPadding(
            chrome: .tabBar, rowBottom: 868, windowBottom: 951, fieldHeight: 62, keyboardTop: 500,
            floatingRowTop: 808
        ) == 376)
    }

    @Test func floatingRowClearanceIsNeverNegative() {
        #expect(BottomSearchFieldPlacement.floatingRowClearance(rowBottom: 868, floatingRowTop: nil) == 0)
        #expect(BottomSearchFieldPlacement.floatingRowClearance(rowBottom: 0, floatingRowTop: 808) == 0)
        #expect(BottomSearchFieldPlacement.floatingRowClearance(rowBottom: 700, floatingRowTop: 808) == 0)
        #expect(BottomSearchFieldPlacement.floatingRowClearance(rowBottom: 868.4, floatingRowTop: 808) == 61)
    }

    @Test func keyboardCoversOnlyWhenOnScreen() {
        #expect(!BottomSearchFieldPlacement.keyboardCovers(keyboardTop: nil, windowBottom: 669))
        #expect(!BottomSearchFieldPlacement.keyboardCovers(keyboardTop: 669, windowBottom: 669))
        #expect(BottomSearchFieldPlacement.keyboardCovers(keyboardTop: 340, windowBottom: 669))
    }

    @Test func keyboardGeometryOnlyAppliesWhileTheKeyboardIsActive() {
        #expect(BottomSearchFieldPlacement.activeKeyboardTop(340, keyboardActive: true) == 340)
        #expect(BottomSearchFieldPlacement.activeKeyboardTop(nil, keyboardActive: true) == nil)
        #expect(
            BottomSearchFieldPlacement.activeKeyboardTop(340, keyboardActive: false) == nil,
            "A completed keyboard dismissal must restore the Search-button anchor"
        )
    }

    // MARK: Fold per pose (#334)

    /// Inner landscape: the hinge runs down the middle of the 951 × 669 pt window.
    static let verticalHinge = CGRect(x: 463.5, y: 0, width: 24, height: 669)
    /// Inner portrait: the hinge runs across the middle of the 669 × 951 pt window.
    static let horizontalHinge = CGRect(x: 0, y: 463.5, width: 669, height: 24)

    /// A Duo window layout, as `DeviceLayoutPublisher` resolves it.
    ///
    /// - Parameters:
    ///   - hinge: Hinge status (`.closed` is the outer display).
    ///   - size: Window size in points.
    ///   - fold: The active division, while partially open.
    ///   - hinges: Every division, active or not (the hinge while flat).
    /// - Returns: The resolved layout.
    static func duo(
        _ hinge: HingeState?, size: CGSize, fold: CGRect? = nil, hinges: [CGRect] = []
    ) -> DeviceLayout {
        DeviceLayout.resolve(LayoutSignals(
            size: size, widthClass: hinge == .closed ? .compact : .regular,
            heightClass: hinge == .closed && size.width > size.height ? .compact : .regular,
            verticalBarEdge: .trailing, hinge: hinge,
            divisions: fold.map { [$0] } ?? [], hinges: hinges
        ), dualSource: false)
    }

    @Test func onlyABookPoseFoldMovesTheField() {
        let landscape = CGSize(width: 951, height: 669)
        let portrait = CGSize(width: 669, height: 951)
        // The bug: lying flat, the inactive hinge put the field on the right half.
        let flat = Self.duo(.fullyOpen, size: landscape, hinges: [Self.verticalHinge])
        #expect(flat.hingeFrame == Self.verticalHinge && flat.splitHinge == nil)
        #expect(BottomSearchFieldPlacement.pageHinge(for: flat) == nil)
        // Flat with no reported region (midline fallback) also keeps the full width.
        #expect(BottomSearchFieldPlacement.pageHinge(for: Self.duo(.fullyOpen, size: landscape)) == nil)
        #expect(BottomSearchFieldPlacement.pageHinge(
            for: Self.duo(.fullyOpen, size: portrait, hinges: [Self.horizontalHinge])
        ) == nil)
        // Folded, either orientation, even if a stale division were reported.
        #expect(BottomSearchFieldPlacement.pageHinge(
            for: Self.duo(.closed, size: CGSize(width: 382, height: 678))
        ) == nil)
        #expect(BottomSearchFieldPlacement.pageHinge(
            for: Self.duo(.closed, size: CGSize(width: 678, height: 466), hinges: [Self.verticalHinge])
        ) == nil)
        // iPhone, iPad, Mac.
        #expect(BottomSearchFieldPlacement.pageHinge(for: .standardPhone) == nil)
        // Book pose: the active fold, or the midline when no division is reported.
        let book = Self.duo(.partiallyOpen, size: landscape, fold: Self.verticalHinge)
        #expect(BottomSearchFieldPlacement.pageHinge(for: book) == Self.verticalHinge)
        let unreported = Self.duo(.partiallyOpen, size: landscape)
        #expect(
            BottomSearchFieldPlacement.pageHinge(for: unreported)
                == CGRect(x: 475.5, y: 0, width: 0, height: 669)
        )
    }

    /// One pose after another, as the device folds, unfolds and rotates: the field
    /// spans its row except on the right page of a book-pose landscape.
    @Test func everyPoseInSequenceSpansTheAvailableWidth() {
        let landscape = CGSize(width: 951, height: 669)
        let portrait = CGSize(width: 669, height: 951)
        let outer = CGSize(width: 382, height: 678)
        let outerLandscape = CGSize(width: 678, height: 466)
        let steps: [(name: String, layout: DeviceLayout, rightPage: Bool)] = [
            ("folded", Self.duo(.closed, size: outer), false),
            ("unfolded flat landscape", Self.duo(.fullyOpen, size: landscape, hinges: [Self.verticalHinge]), false),
            ("book landscape", Self.duo(.partiallyOpen, size: landscape, fold: Self.verticalHinge), true),
            ("flat again", Self.duo(.fullyOpen, size: landscape, hinges: [Self.verticalHinge]), false),
            ("rotated flat portrait", Self.duo(.fullyOpen, size: portrait, hinges: [Self.horizontalHinge]), false),
            ("book portrait", Self.duo(.partiallyOpen, size: portrait, fold: Self.horizontalHinge), false),
            ("rotated book landscape", Self.duo(.partiallyOpen, size: landscape, fold: Self.verticalHinge), true),
            ("folded landscape", Self.duo(.closed, size: outerLandscape), false),
            ("folded portrait", Self.duo(.closed, size: outer), false),
        ]
        for step in steps {
            let size = step.layout.size
            let row = CGRect(x: 0, y: size.height - 60, width: size.width, height: 60)
            let padding = BottomSearchFieldPlacement.horizontalPadding(
                container: row, hinge: BottomSearchFieldPlacement.pageHinge(for: step.layout)
            )
            let expectedLeading = step.rightPage ? Self.verticalHinge.maxX + 16 : 16
            #expect(padding.leading == expectedLeading, "\(step.name)")
            #expect(padding.trailing == 16, "\(step.name)")
        }
    }
}

#if os(macOS)
// MARK: - Hosted

/// The field's real frame on the right page of a book-pose inner display.
@MainActor
@Test func songsBottomFilterFieldLiesOnTheRightPageClearOfTheFold() async throws {
    let fold = CGRect(x: 463.5, y: 0, width: 24, height: 669)
    let size = CGSize(width: 867, height: 669)
    let view = VStack(spacing: 0) {
        List(0..<40, id: \.self) { Text("Row \($0)") }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
        BottomSearchField(
            text: .constant(""), prompt: "Search Songs", accessibilityLabel: "Search Songs",
            identifier: "fst.songs.filter-field", clearIdentifier: "fst.songs.filter-clear",
            hinge: fold, space: "page"
        )
    }
    .coordinateSpace(.named("page"))
    .frame(width: size.width, height: size.height)
    .preferredColorScheme(.dark)
    let host = nativeHostedView(view, size: size)
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host) {
        (nativeHostedAccessibilityFrame("fst.songs.filter-field", in: host)?.minX ?? 0) > fold.maxX
    }
    _ = try nativeHostedPNG(image, filename: "songs-duo-filter-book.png", environment: "FST_SHELL_RENDER_OUT")
    let field = try #require(nativeHostedAccessibilityFrame("fst.songs.filter-field", in: host))
    #expect(field.minX >= fold.maxX + 16, "Field starts a margin past the fold")
    #expect(field.maxX <= size.width - 16, "Field stays inside the page margin")
    #expect(field.minY > size.height / 2, "Field sits at the bottom")
}

/// Issue #349: the Search scope bar and bottom field share one column, the full width
/// when flat and the right page, clear of the fold, in book pose.
@MainActor
@Test(arguments: [false, true])
func searchScopeBarAndBottomFieldShareOneColumn(bookPose: Bool) async throws {
    let fold = CGRect(x: 463.5, y: 0, width: 24, height: 669)
    let hinge = bookPose ? fold : nil
    let size = CGSize(width: 867, height: 669)
    let view = VStack(spacing: 10) {
        Picker("Search Scope", selection: .constant(GlobalSearchScope.all)) {
            ForEach(GlobalSearchScope.allCases) { scope in Text(scope.title).tag(scope) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .bottomSearchFieldColumn(hinge: hinge)
        .accessibilityIdentifier("fst.global-search.scope")
        List(0..<40, id: \.self) { Text("Result \($0)") }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
        BottomSearchField(
            text: .constant(""), prompt: "Search songs, players, or bands",
            accessibilityLabel: "Search songs, players and bands",
            identifier: "fst.global-search.field", clearIdentifier: "fst.global-search.clear",
            hinge: hinge
        )
    }
    .frame(width: size.width, height: size.height)
    .preferredColorScheme(.dark)
    let host = nativeHostedView(view, size: size)
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host) {
        let field = nativeHostedAccessibilityFrame("fst.global-search.field", in: host)
        return (field?.width ?? 0) > 0 && (!bookPose || (field?.minX ?? 0) > fold.maxX)
    }
    _ = try nativeHostedPNG(
        image, filename: bookPose ? "search-duo-book.png" : "search-duo-flat.png",
        environment: "FST_SHELL_RENDER_OUT"
    )
    let scope = try #require(nativeHostedAccessibilityFrame("fst.global-search.scope", in: host))
    let field = try #require(nativeHostedAccessibilityFrame("fst.global-search.field", in: host))
    // One column: 16 pt margins when flat, a margin past the fold in book pose.
    let column = (minX: bookPose ? fold.maxX + 16 : 16, maxX: size.width - 16)
    // The segmented control fills the column on iOS; AppKit's keeps its intrinsic
    // width, centred in it. Either way it is centred in the field's column.
    #expect(abs(scope.midX - (column.minX + column.maxX) / 2) <= 1, "Scope bar centred in the column")
    #expect(scope.minX >= column.minX - 1 && scope.maxX <= column.maxX + 1, "Scope bar inside the column")
    // The text field sits inside the capsule's 12 pt padding, after the magnifier.
    #expect(field.minX >= column.minX && field.minX <= column.minX + 60, "Field starts at the column")
    #expect(field.maxX <= column.maxX && field.maxX >= column.maxX - 14, "Field ends at the column")
    #expect(field.minY > size.height / 2, "Field sits at the bottom")
}

/// Issue #358: beside the vertical bar the field is the rail Search button's 48 pt and
/// shares its centre, 48 pt above the window's bottom (the standard row would centre
/// it 32 pt above). The Duo's 34 pt gap under the SwiftUI root is covered by the
/// placement tests; a macOS host has no such gap.
@MainActor
@Test func bottomFieldLinesUpWithTheRailSearchButton() async throws {
    let size = CGSize(width: 867, height: 669)
    let layout = BottomSearchFieldPlacementTests.duo(.fullyOpen, size: CGSize(width: 951, height: 669))
    let view = Color.clear
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BottomSearchField(
                text: .constant(""), prompt: "Search Songs", accessibilityLabel: "Search Songs",
                identifier: "fst.songs.filter-field", clearIdentifier: "fst.songs.filter-clear",
                hinge: nil, space: "page"
            )
        }
        .coordinateSpace(.named("page"))
        .frame(width: size.width, height: size.height)
        .environment(\.deviceLayout, layout)
        .preferredColorScheme(.dark)
    let host = nativeHostedView(view, size: size)
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }
    let centre = size.height - 24 - 24
    let image = try await nativeHostedSettle(host) {
        guard let field = nativeHostedAccessibilityFrame("fst.songs.filter-field", in: host) else { return false }
        return abs(field.midY - centre) < 1.5
    }
    _ = try nativeHostedPNG(image, filename: "songs-duo-filter-rail.png", environment: "FST_SHELL_RENDER_OUT")
    let field = try #require(nativeHostedAccessibilityFrame("fst.songs.filter-field", in: host))
    #expect(abs(field.midY - centre) < 1.5, "Field centre \(field.midY), rail Search centre \(centre)")
}

/// Drives one hosted field through a fold/unfold/rotate sequence (issue #334).
@MainActor @Observable
private final class BottomSearchFieldPoseDriver {
    var layout: DeviceLayout

    init(_ layout: DeviceLayout) { self.layout = layout }
}

/// The page-sized row the hosted sequence lays out at the window's top-left.
private struct BottomSearchFieldPoseHost: View {
    let driver: BottomSearchFieldPoseDriver

    var body: some View {
        let size = driver.layout.size
        Color.clear
            .safeAreaInset(edge: .bottom, spacing: 0) {
                BottomSearchField(
                    text: .constant(""), prompt: "Search Songs", accessibilityLabel: "Search Songs",
                    identifier: "fst.songs.filter-field", clearIdentifier: "fst.songs.filter-clear",
                    hinge: BottomSearchFieldPlacement.pageHinge(for: driver.layout), space: "page"
                )
            }
            .coordinateSpace(.named("page"))
            .frame(width: size.width, height: size.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The same field instance, re-laid out pose after pose: it never keeps a previous
/// pose's width, and spans its row except on the right page of a book-pose fold.
@MainActor
@Test func bottomSearchFieldSpansTheWidthThroughFoldUnfoldAndRotate() async throws {
    typealias Poses = BottomSearchFieldPlacementTests
    let landscape = CGSize(width: 951, height: 669)
    let portrait = CGSize(width: 669, height: 951)
    let steps: [(name: String, layout: DeviceLayout, rightPage: Bool)] = [
        ("folded", Poses.duo(.closed, size: CGSize(width: 382, height: 678)), false),
        ("unfolded flat landscape", Poses.duo(.fullyOpen, size: landscape, hinges: [Poses.verticalHinge]), false),
        ("book landscape", Poses.duo(.partiallyOpen, size: landscape, fold: Poses.verticalHinge), true),
        ("flat again", Poses.duo(.fullyOpen, size: landscape, hinges: [Poses.verticalHinge]), false),
        ("rotated flat portrait", Poses.duo(.fullyOpen, size: portrait, hinges: [Poses.horizontalHinge]), false),
        ("book portrait", Poses.duo(.partiallyOpen, size: portrait, fold: Poses.horizontalHinge), false),
        ("rotated book landscape", Poses.duo(.partiallyOpen, size: landscape, fold: Poses.verticalHinge), true),
        ("folded landscape", Poses.duo(.closed, size: CGSize(width: 678, height: 466)), false),
    ]
    let window = CGSize(width: 951, height: 951)
    let driver = BottomSearchFieldPoseDriver(steps[0].layout)
    let host = nativeHostedView(BottomSearchFieldPoseHost(driver: driver), size: window)
    let hostWindow = nativeHostedWindow(host, size: window)
    defer { hostWindow.orderOut(nil) }
    // The identifier is on the text, inside the capsule: 12 pt padding, then the
    // magnifier and an 8 pt gap before it (no clear button while empty).
    let textInset = (leading: 35.5, trailing: 12.0)
    for step in steps {
        driver.layout = step.layout
        let width = step.layout.size.width
        let minX = (step.rightPage ? Poses.verticalHinge.maxX + 16 : 16) + textInset.leading
        let maxX = width - 16 - textInset.trailing
        func placed() -> Bool {
            guard let field = nativeHostedAccessibilityFrame("fst.songs.filter-field", in: host) else {
                return false
            }
            return abs(field.minX - minX) < 1.5 && abs(field.maxX - maxX) < 1.5
        }
        let image = try await nativeHostedSettle(host) { placed() }
        if step.name == "unfolded flat landscape" {
            _ = try nativeHostedPNG(image, filename: "songs-duo-filter-flat.png", environment: "FST_SHELL_RENDER_OUT")
        }
        let field = try #require(nativeHostedAccessibilityFrame("fst.songs.filter-field", in: host))
        #expect(abs(field.minX - minX) < 1.5, "\(step.name): field starts at \(field.minX), expected \(minX)")
        #expect(abs(field.maxX - maxX) < 1.5, "\(step.name): field ends at \(field.maxX), expected \(maxX)")
    }
}
#endif
