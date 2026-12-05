import CoreGraphics
import FestivalCore
import SwiftUI
import Testing
@testable import FestivalUI

/// Where Paths presents and which view modes it offers (owner, issue #368).
struct SongPathsPolicyTests {
    private let phone = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 402, height: 874), widthClass: .compact
    ))
    /// A large iPhone in landscape is regular width but keeps the sheet.
    private let phoneLandscape = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 956, height: 440), widthClass: .regular, heightClass: .compact
    ))
    private let folded = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 466, height: 678), widthClass: .compact,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
        verticalBarEdge: .trailing, hinge: .closed
    ))
    private let unfolded = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 951, height: 669), widthClass: .regular,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 84),
        verticalBarEdge: .trailing, hinge: .fullyOpen
    ))
    private let unfoldedPortrait = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .fullyOpen
    ))
    private let book = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 951, height: 669), widthClass: .regular,
        verticalBarEdge: .trailing, hinge: .partiallyOpen
    ))
    private let iPad = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 1210, height: 834), widthClass: .regular, usesSidebarShell: true
    ))
    /// An iPad window in Slide Over or a narrow split keeps the tab bar and the sheet.
    private let compactIPad = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 375, height: 834), widthClass: .compact
    ))
    /// A narrow Mac pane: the sidebar shell still covers the whole window.
    private let macPane = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 420, height: 700), widthClass: .compact, usesSidebarShell: true
    ))

    @Test func iPhoneFoldedDuoAndCompactIPadKeepTheSheet() {
        for layout in [phone, phoneLandscape, folded, compactIPad] {
            #expect(SongPathsPolicy.coverage(layout) == .sheet)
            #expect(SongPathsPolicy.modes(for: layout) == [.image, .text])
            #expect(SongPathsPolicy.showsViewMenu(layout))
        }
    }

    @Test func duoInnerDisplayIPadAndMacCoverTheWindowWithThreeModes() {
        for layout in [unfolded, unfoldedPortrait, iPad, macPane] {
            #expect(SongPathsPolicy.coverage(layout) == .fullScreen)
            #expect(SongPathsPolicy.modes(for: layout) == [.image, .text, .sideBySide])
            #expect(SongPathsPolicy.showsViewMenu(layout))
        }
    }

    @Test func bookPoseForcesSideBySide() {
        #expect(book.pose == .partiallyFolded)
        #expect(SongPathsPolicy.coverage(book) == .fullScreen)
        #expect(SongPathsPolicy.modes(for: book) == [.sideBySide])
        #expect(!SongPathsPolicy.showsViewMenu(book))
        for selection in PathViewMode.allCases {
            #expect(SongPathsPolicy.resolve(selection, layout: book, fallback: .image) == .sideBySide)
        }
    }

    /// A full-window viewer can see the cover's compact traits before the hinge report settles.
    @Test func pathsTitleFollowsTheLitDisplayDuringFolding() {
        let compactWithUnsettledHinge = DeviceLayout.resolve(LayoutSignals(
            size: folded.size, widthClass: .compact, verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        #expect(SongPathsPolicy.titlePose(for: compactWithUnsettledHinge) == .folded)
        #expect(SongPathsPolicy.titlePose(for: book) == .partiallyFolded)
        #expect(SongPathsPolicy.titlePose(for: unfoldedPortrait) == .unfolded)
        #expect(SongPathsPolicy.titlePose(for: phone) == .standard)
    }

    @Test func sideBySideFallsBackToTheSettingsDefaultWhereItDoesNotFit() {
        #expect(SongPathsPolicy.resolve(.sideBySide, layout: folded, fallback: .text) == .text)
        #expect(SongPathsPolicy.resolve(.sideBySide, layout: phone, fallback: .image) == .image)
        #expect(SongPathsPolicy.resolve(.text, layout: folded, fallback: .image) == .text)
        #expect(SongPathsPolicy.resolve(.sideBySide, layout: unfolded, fallback: .text) == .sideBySide)
        #expect(SongPathsPolicy.resolve(.image, layout: iPad, fallback: .text) == .image)
    }

    @Test func modesLoadTheirFormsImageFirst() {
        #expect(PathViewMode.image.displays == [.image])
        #expect(PathViewMode.text.displays == [.text])
        #expect(PathViewMode.sideBySide.displays == [.image, .text])
        #expect(PathViewMode(.text) == .text)
        #expect(PathViewMode.allCases.map(\.label) == ["Image", "Text", "Side by Side"])
    }

    /// Issue #612: in a sheet no wider than the web's mobile breakpoint, the Instrument
    /// and View menus show their icon alone unless the accessibility-size layout stacks them.
    @Test func narrowSheetRowsShowIconOnlySelectorsUntilTheyStack() {
        for layout in [phone, compactIPad] {
            #expect(!SongPathsPolicy.selectorsShowNames(layout, stacked: false))
            #expect(SongPathsPolicy.selectorsShowNames(layout, stacked: true))
        }
    }

    /// Folded iPhone Duo is icon-only at every size (issue #360), now for View too (#612).
    @Test func foldedDuoSelectorsAreIconOnlyAtEverySize() {
        #expect(!SongPathsPolicy.selectorsShowNames(folded, stacked: false))
        #expect(!SongPathsPolicy.selectorsShowNames(folded, stacked: true))
    }

    @Test func wideLayoutsKeepNamedSelectors() {
        // A large iPhone in landscape keeps the sheet but is wider than the web's mobile
        // breakpoint, where icon + name fit (web desktop row).
        for layout in [phoneLandscape, unfolded, unfoldedPortrait, book, iPad, macPane] {
            #expect(SongPathsPolicy.selectorsShowNames(layout, stacked: false))
            #expect(SongPathsPolicy.selectorsShowNames(layout, stacked: true))
        }
    }

    /// Every View option has its own symbol (menus: "icons for all or none").
    @Test func everyViewModeHasADistinctSymbol() {
        let symbols = PathViewMode.allCases.map(\.systemImage)
        #expect(symbols == ["photo", "doc.text", "rectangle.split.2x1"])
        #expect(Set(symbols).count == symbols.count)
    }

    #if os(macOS)
    @Test func macFullWindowSheetMatchesTheParentContentArea() {
        #expect(MacWindowSizedSheet<EmptyView>.size(window: CGSize(width: 1280, height: 748))
            == CGSize(width: 1280, height: 748))
        #expect(MacWindowSizedSheet<EmptyView>.size(window: CGSize(width: 400, height: 300))
            == MacWindowSizedSheet<EmptyView>.minimumSize)
        #expect(MacWindowSizedSheet<EmptyView>.size(window: nil) == MacWindowSizedSheet<EmptyView>.minimumSize)
    }
    #endif
}
