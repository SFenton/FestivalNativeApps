#if os(iOS)
import Testing
import UIKit
import FestivalCore
import FestivalDesign
@testable import FestivalUI

@MainActor
private final class RevealTestPage: UIViewController, UKPageToolsProviding {
    lazy var gate = UKChromeRevealGate(owner: self)
    var ukChromeRevealGate: UKChromeRevealGate? { gate }
    let first = UIBarButtonItem(title: "First", style: .plain, target: nil, action: nil)
    let second = UIBarButtonItem(title: "Second", style: .plain, target: nil, action: nil)
    var ukPageTools: [UKPageTool] {
        [UKPageTool(order: 2, item: second), UKPageTool(order: 1, item: first)]
    }
}

@MainActor
private final class RevealTestSheet: UKRivalsPageViewController {
    lazy var gate = UKChromeRevealGate(owner: self)
    override var ukChromeRevealGate: UKChromeRevealGate? { gate }
    let item = UIBarButtonItem(title: "Filter", style: .plain, target: nil, action: nil)
    override var pageTools: [UKPageTool] { [UKPageTool(order: 1, item: item)] }
}

@MainActor
struct UKChromeRevealGateTests {
    @Test func animatedRevealKeepsInteractionAndAccessibilityInSync() throws {
        let owner = UIViewController()
        let gate = UKChromeRevealGate(owner: owner)
        let overlay = UIView()
        let field = UITextField()
        var changes: [Bool] = []
        gate.onChange = { changes.append($0) }
        gate.manage(overlay, textField: field)
        #expect(overlay.alpha == 0 && !overlay.isUserInteractionEnabled)
        #expect(overlay.accessibilityElementsHidden && !field.isEnabled)
        gate.revealIfReady(false)
        #expect(changes.isEmpty && !gate.isRevealed && overlay.alpha == 0)

        gate.revealIfReady(true, animated: true)
        #expect(gate.isRevealed && overlay.isUserInteractionEnabled)
        #expect(!overlay.accessibilityElementsHidden && field.isEnabled)
        let animator = try #require(gate.animator)
        #expect(gate.hasRunningRevealAnimator)
        gate.applyOverlayVisibility()
        #expect(gate.animator === animator && gate.hasRunningRevealAnimator)
        gate.revealIfReady(true, animated: true)
        #expect(changes == [true] && gate.animator === animator)

        let later = UIView()
        later.alpha = 0
        gate.manage(later)
        #expect(later.alpha == 1 && later.isUserInteractionEnabled && !later.accessibilityElementsHidden)
        gate.reset()
        #expect(!gate.isRevealed && !gate.hasRunningRevealAnimator)
        #expect(overlay.alpha == 0 && !overlay.isUserInteractionEnabled)
        #expect(overlay.accessibilityElementsHidden && !field.isEnabled && later.alpha == 0)
        #expect(changes == [true, false])
    }

    @Test func nonanimatedRevealSnapsAndLatches() {
        let owner = UIViewController()
        let gate = UKChromeRevealGate(owner: owner)
        let overlay = UIView()
        var changes: [Bool] = []
        gate.onChange = { changes.append($0) }
        gate.manage(overlay)
        gate.revealIfReady(true, animated: false)
        #expect(overlay.alpha == 1 && !gate.hasRunningRevealAnimator)
        gate.revealIfReady(true, animated: true)
        #expect(overlay.alpha == 1 && !gate.hasRunningRevealAnimator && changes == [true])
    }

    @Test func shellSortsToolsOnlyAfterReveal() {
        let shell = UKRootViewController()
        let page = RevealTestPage()
        #expect(shell.tools(of: page).isEmpty)
        page.gate.revealIfReady(true, animated: false)
        let tools = shell.tools(of: page)
        #expect(tools.map(\.order) == [1, 2])
        #expect(tools.first?.item === page.first)
    }

    @Test func sheetToolsWaitForReveal() {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let context = UKContext(session: session).with { $0.surface = .sheet }
        let page = RevealTestSheet(context: context)
        page.refreshSheetTools()
        #expect(page.navigationItem.rightBarButtonItems?.isEmpty == true)
        page.gate.revealIfReady(true, animated: false)
        page.refreshSheetTools()
        #expect(page.navigationItem.rightBarButtonItems?.first === page.item)
    }

    @Test func songsSlabAndSystemSearchWaitForReveal() throws {
        for slab in [true, false] {
            let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
            let shell = UKShellState()
            shell.layout = .standardPhone
            shell.isSlabPhone = slab
            shell.pageToolsRowEdge = slab ? .top : .bottom
            var context = UKContext(session: session)
            context.shell = shell
            let songs = UKSongsViewController(context: context)
            songs.loadViewIfNeeded()
            songs.installFilterPlacement()
            #expect(songs.navigationItem.searchController == nil)
            if slab {
                let row = try #require(songs.topFilterRow)
                #expect(row.alpha == 0 && !row.isUserInteractionEnabled && row.accessibilityElementsHidden)
                #expect(!songs.topSearchBar.searchTextField.isEnabled)
            }
            songs.chromeGate.revealIfReady(true, animated: false)
            if slab {
                let row = try #require(songs.topFilterRow)
                #expect(row.alpha == 1 && row.isUserInteractionEnabled && !row.accessibilityElementsHidden)
                #expect(songs.topSearchBar.searchTextField.isEnabled)
            } else {
                #expect(songs.navigationItem.searchController === songs.searchController)
            }
        }
    }

    @Test func reloadCallbacksObserveRevealedContent() async throws {
        let gate = UKReloadGate(key: 1, isLoading: true)
        var observations: [Bool] = []
        gate.onReveal = { observations.append(gate.showsContent) }
        gate.onChromeReveal = { observations.append(gate.showsContent) }
        gate.update(key: 1, isLoading: false)
        try #require(await FrameTicker.wait(timeout: 3) { observations.count == 2 } != nil)
        #expect(observations == [true, true])
    }
}
#endif
