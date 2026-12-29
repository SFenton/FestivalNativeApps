#if os(iOS)
import FestivalCore
import SwiftUI
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalUI

@MainActor
@Suite("UIKit bottom row anchor", .serialized)
struct UKBottomRowAnchorTests {
    @Test("A page-owned pager drops below its safe bottom on a vertical bar")
    func verticalBarOffset() {
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        owner.view.layoutIfNeeded()

        let target = UIView()
        target.translatesAutoresizingMaskIntoConstraints = false
        owner.view.addSubview(target)
        let bottom = target.bottomAnchor.constraint(
            equalTo: owner.view.safeAreaLayoutGuide.bottomAnchor
        )
        NSLayoutConstraint.activate([
            target.widthAnchor.constraint(equalToConstant: 100),
            target.heightAnchor.constraint(equalToConstant: 48),
            target.leadingAnchor.constraint(equalTo: owner.view.leadingAnchor),
            bottom,
        ])
        owner.view.layoutIfNeeded()

        let currentBottom = owner.view.safeAreaInsets.bottom
        owner.additionalSafeAreaInsets.bottom = max(0, 35 - currentBottom)
        owner.view.layoutIfNeeded()
        let safeBottom = owner.view.convert(
            owner.view.safeAreaLayoutGuide.layoutFrame,
            to: window
        ).maxY
        let anchor = UKBottomRowAnchor(bottom: bottom, slotBottomPadding: 8)
        let changed = anchor.update(
            in: owner.view,
            chrome: .verticalBar(.trailing),
            controlHeight: 48
        )
        let expected = BottomSearchFieldPlacement.railAlignedChromeOffset(
            chrome: .verticalBar(.trailing),
            safeBottom: safeBottom,
            windowBottom: window.bounds.maxY,
            controlHeight: 48,
            slotBottomPadding: 8
        )

        #expect(changed)
        #expect(anchor.offset == expected?.rounded())
        #expect(bottom.constant == anchor.offset)
        #expect(anchor.reset())
        #expect(anchor.offset == 0)
        #expect(!anchor.reset())
    }

    @Test("A horizontal chrome never moves the pager")
    func tabBarKeepsSafeBottom() {
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 800))
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let target = UIView()
        target.translatesAutoresizingMaskIntoConstraints = false
        owner.view.addSubview(target)
        let bottom = target.bottomAnchor.constraint(
            equalTo: owner.view.safeAreaLayoutGuide.bottomAnchor
        )
        bottom.isActive = true
        owner.view.layoutIfNeeded()

        let anchor = UKBottomRowAnchor(bottom: bottom, slotBottomPadding: 8)
        #expect(!anchor.update(in: owner.view, chrome: .tabBar, controlHeight: 44))
        #expect(anchor.offset == 0)
        #expect(bottom.constant == 0)
    }

    @Test("Board content reserves only the chrome portion above the safe bottom")
    func boardInsetUsesAlignedChrome() {
        let shell = UKShellState()
        shell.layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678),
            widthClass: .compact,
            verticalBarEdge: .trailing,
            hinge: .closed
        ))
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        owner.additionalSafeAreaInsets.bottom = 34

        let board = UKBoardView(
            gateKey: "anchor",
            isLoading: false,
            spinnerLabel: "Rankings",
            spinnerIdentifier: nil,
            retainsFrame: false,
            shell: shell
        )
        board.translatesAutoresizingMaskIntoConstraints = false
        owner.view.addSubview(board)
        NSLayoutConstraint.activate([
            board.leadingAnchor.constraint(equalTo: owner.view.leadingAnchor),
            board.trailingAnchor.constraint(equalTo: owner.view.trailingAnchor),
            board.topAnchor.constraint(equalTo: owner.view.topAnchor),
            board.bottomAnchor.constraint(equalTo: owner.view.bottomAnchor),
        ])
        let pager = UKRankingsPagerView(idPrefix: "fst.anchor", shell: shell)
        pager.show(RankingsPagerState(page: 1, totalPages: 3))
        board.installPagerChrome(pager, top: 8).forEach { board.chrome.addArrangedSubview($0) }
        board.alignsToSearchRow = true
        owner.view.layoutIfNeeded()

        let chromeHeight = board.chrome.bounds.height
        #expect(chromeHeight > 0)
        let alignedInset = board.collectionView.contentInset.bottom
        #expect(alignedInset < chromeHeight)

        board.alignsToSearchRow = false
        owner.view.layoutIfNeeded()
        #expect(abs(board.collectionView.contentInset.bottom - chromeHeight) <= 0.5)
    }

    @Test("Board pager leaves the Search row while bottom tools are present")
    func bottomToolsMovePagerAboveReserve() async throws {
        let shell = UKShellState()
        shell.layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            verticalBarEdge: .trailing, hinge: .closed
        ))
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        owner.additionalSafeAreaInsets.bottom = 100
        let board = UKBoardView(
            gateKey: "anchor-tools", isLoading: false, spinnerLabel: "Rankings",
            spinnerIdentifier: nil, retainsFrame: false, shell: shell
        )
        board.translatesAutoresizingMaskIntoConstraints = false
        owner.view.addSubview(board)
        NSLayoutConstraint.activate([
            board.leadingAnchor.constraint(equalTo: owner.view.leadingAnchor),
            board.trailingAnchor.constraint(equalTo: owner.view.trailingAnchor),
            board.topAnchor.constraint(equalTo: owner.view.topAnchor),
            board.bottomAnchor.constraint(equalTo: owner.view.bottomAnchor),
        ])
        let pager = UKRankingsPagerView(idPrefix: "fst.anchor", shell: shell)
        pager.show(RankingsPagerState(page: 1, totalPages: 3))
        board.installPagerChrome(pager, top: 8).forEach { board.chrome.addArrangedSubview($0) }
        board.alignsToSearchRow = true
        owner.view.layoutIfNeeded()
        let alignedBottom = board.chrome.convert(board.chrome.bounds, to: window).maxY
        let safeBottom = board.convert(board.safeAreaLayoutGuide.layoutFrame, to: window).maxY
        #expect(alignedBottom > safeBottom)

        shell.hasVerticalBottomTools = true
        let moved = await FrameTicker.wait(timeout: 3) {
            owner.view.layoutIfNeeded()
            board.layoutIfNeeded()
            return abs(board.chrome.convert(board.chrome.bounds, to: window).maxY - safeBottom) < 1
        }
        #expect(moved != nil, "chrome=\(board.chrome.convert(board.chrome.bounds, to: window).maxY), safe=\(safeBottom), aligned=\(alignedBottom)")
        #expect(board.chrome.convert(board.chrome.bounds, to: window).maxY <= safeBottom + 0.5)

        shell.hasVerticalBottomTools = false
        try #require(await FrameTicker.wait(timeout: 3) {
            owner.view.layoutIfNeeded()
            board.layoutIfNeeded()
            return abs(board.chrome.convert(board.chrome.bounds, to: window).maxY - alignedBottom) < 1
        } != nil)
    }

    @Test("A hosted board separates its pager and offline footnote from real shell tools and preserves content-to-pager spacing")
    func pagerAndOfflineFootnoteRespectBottomRow() async throws {
        let folded = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            verticalBarEdge: .trailing, hinge: .closed
        ))
        for footnote in [false, true] {
            let root = UKRootViewController()
            root.deviceIsPhoneOverride = false
            root.layoutOverride = folded
            root.layout = folded
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
            window.rootViewController = root
            window.makeKeyAndVisible()
            root.loadViewIfNeeded()
            root.additionalSafeAreaInsets.bottom = 34
            window.layoutIfNeeded()

            let page = HostedBoardPageController(shell: root.shellState)
            page.showsTools = true
            let stack = UKSectionStack(section: root.selected, root: page, host: root)
            root.stacks[root.selected] = stack
            root.tabs.setViewControllers([stack], animated: false)
            if #available(iOS 18.0, *) { root.tabs.setTabBarHidden(true, animated: false) } else { root.tabs.tabBar.isHidden = true }
            defer {
                root.tabs.setViewControllers([], animated: false)
                window.rootViewController = nil
                window.isHidden = true
            }
            stack.layoutDidChange()
            window.layoutIfNeeded()

            let board = page.board
            let pager = UKRankingsPagerView(idPrefix: "fst.anchor", shell: root.shellState)
            pager.show(RankingsPagerState(page: 1, totalPages: 3))
            let note = footnote ? UKLabel("Offline boundary", style: .footnote) : nil
            board.installPagerChrome(pager, top: 8, footnote: note).forEach { board.chrome.addArrangedSubview($0) }
            board.chrome.accessibilityElements = board.chrome.arrangedSubviews
            board.alignsToSearchRow = true
            board.rowsInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
            let rows: [(id: String, row: UKLeaderboardRow)] = (1...25).map { rank in
                (
                    id: "row-\(rank)",
                    row: UKLeaderboardRow(
                        kind: .ranking,
                        make: {
                            let label = UKLabel("Row #\(rank)", style: .body)
                            label.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
                            return label
                        },
                        apply: { _ in },
                        onTap: nil
                    )
                )
            }
            board.setContent(headViews: [], rowItems: rows)
            root.updateFloatingTools()
            try #require(await FrameTicker.wait(timeout: 3) {
                window.layoutIfNeeded()
                board.layoutIfNeeded()
                return !root.floatingTools.isHidden
                    && root.floatingTools.bounds.height > 0
                    && abs(board.chrome.convert(board.chrome.bounds, to: window).maxY
                        - board.convert(board.safeAreaLayoutGuide.layoutFrame, to: window).maxY) < 1
            } != nil)

            let toolButtons = boardDescendants(of: root.floatingTools).compactMap { $0 as? UIButton }.filter { !$0.isHidden }
            let button = try #require(toolButtons.first)
            let buttonFrame = button.convert(button.bounds, to: window)
            #expect(buttonFrame.width >= 44 && buttonFrame.height >= 44)
            #expect(button.accessibilityLabel?.isEmpty == false)
            #expect(abs(buttonFrame.minY - (window.bounds.maxY - 72)) <= 1)

            let pagerFrame = pager.convert(pager.bounds, to: window)
            if let note {
                let noteFrame = note.convert(note.bounds, to: window)
                #expect(abs(buttonFrame.minY - noteFrame.maxY - BottomChromeSpacing.pagerToBottomRowGap) <= 1)
                #expect(abs(noteFrame.minY - pagerFrame.maxY - BottomChromeSpacing.pagerToOfflineFootnoteGap) <= 1)
            } else {
                #expect(abs(buttonFrame.minY - pagerFrame.maxY - BottomChromeSpacing.pagerToBottomRowGap) <= 1)
            }
            #expect(buttonFrame.insetBy(dx: -4, dy: -4).intersection(pagerFrame).isEmpty)
            #expect(board.chrome.arrangedSubviews.allSatisfy { $0 is UKChromeContainerView })

            // Verify content-to-pager spacing is preserved when scrolled to the bottom end.
            let list = board.collectionView
            for _ in 0..<4 {
                let end = max(-list.adjustedContentInset.top, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)
                list.setContentOffset(CGPoint(x: 0, y: end), animated: false)
                list.layoutIfNeeded()
            }
            let lastIndex = IndexPath(item: rows.count - 1, section: 1)
            let lastAttributes = try #require(list.layoutAttributesForItem(at: lastIndex))
            let lastFrame = list.convert(lastAttributes.frame, to: window)
            #expect(abs(pagerFrame.minY - lastFrame.maxY - 8) <= 1,
                    "pager=\(pagerFrame), lastRow=\(lastFrame), contentInset=\(list.contentInset), adjusted=\(list.adjustedContentInset)")

            // Removing bottom tools restores Search-row alignment on vertical bar.
            if !footnote {
                page.showsTools = false
                root.updateFloatingTools()
                let searchCenter = BottomSearchFieldPlacement.railSearchButtonCenter(windowBottom: window.bounds.maxY)
                try #require(await FrameTicker.wait(timeout: 3) {
                    window.layoutIfNeeded()
                    board.layoutIfNeeded()
                    return abs(pager.convert(pager.bounds, to: window).midY - searchCenter) <= 1.5
                } != nil)
            }
        }
    }

    @Test("Repeated band rankings chrome refreshes retain the mounted bar in place and one offline footnote")
    func repeatedBandChromeKeepsOneOfflineFootnote() async throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        session.dataRouter.updateConnectivity(.offline)
        let controller = UKBandRankingsViewController(
            context: UKContext(session: session), bandType: BandType.duets.rawValue,
            rankBy: nil, page: OfflineSyncLimits.maxOfflinePage
        )
        let board = try #require(controller.view as? UKBoardView)
        let gate = try #require(controller.ukChromeRevealGate)
        gate.revealIfReady(true, animated: false)
        controller.applyChrome()
        let firstBarHost = try #require(board.chrome.arrangedSubviews.first)
        let firstBar = try #require(firstBarHost.subviews.first)
        controller.applyChrome()
        #expect(board.chrome.arrangedSubviews.count == 2)
        #expect(board.chrome.accessibilityElements?.count == 2)
        #expect(board.chrome.arrangedSubviews.first === firstBarHost)
        #expect(board.chrome.arrangedSubviews.first?.subviews.first === firstBar)
        #expect(board.chrome.arrangedSubviews.filter {
            $0.subviews.contains { $0.accessibilityIdentifier == "fst.band-rankings.offline-boundary" }
        }.count == 1)
        #expect(firstBar.alpha == 1)

        // Transitioning back online settles after DataSourceRouter's debounce and removes the footnote cleanly.
        session.dataRouter.updateConnectivity(.online)
        try #require(await FrameTicker.wait(timeout: 2) { session.dataRouter.connectivity == .online } != nil)
        controller.applyChrome()
        #expect(board.chrome.arrangedSubviews.count == 1)
        #expect(board.chrome.accessibilityElements?.count == 1)
    }

    @Test("A buried board ignores bottom-tool changes and a leading split board keeps Search alignment")
    func offWindowAndLeadingBoardsDoNotOwnTheRow() async throws {
        // 1. Buried off-window board: mount on-window first so rowAnchorOffset is non-zero,
        // then detach from window and verify neither rowAnchorOffset nor contentInset.bottom mutates.
        let buriedShell = UKShellState()
        buriedShell.layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            verticalBarEdge: .trailing, hinge: .closed
        ))
        let owner = UIViewController()
        let buriedWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        buriedWindow.rootViewController = owner
        buriedWindow.makeKeyAndVisible()
        owner.additionalSafeAreaInsets.bottom = 34
        let buriedBoard = UKBoardView(
            gateKey: "anchor-buried", isLoading: false, spinnerLabel: "Rankings",
            spinnerIdentifier: nil, retainsFrame: false, shell: buriedShell
        )
        buriedBoard.translatesAutoresizingMaskIntoConstraints = false
        owner.view.addSubview(buriedBoard)
        NSLayoutConstraint.activate([
            buriedBoard.leadingAnchor.constraint(equalTo: owner.view.leadingAnchor),
            buriedBoard.trailingAnchor.constraint(equalTo: owner.view.trailingAnchor),
            buriedBoard.topAnchor.constraint(equalTo: owner.view.topAnchor),
            buriedBoard.bottomAnchor.constraint(equalTo: owner.view.bottomAnchor),
        ])
        let buriedPager = UKRankingsPagerView(idPrefix: "fst.anchor-buried", shell: buriedShell)
        buriedPager.show(RankingsPagerState(page: 1, totalPages: 3))
        buriedBoard.installPagerChrome(buriedPager, top: 8).forEach { buriedBoard.chrome.addArrangedSubview($0) }
        buriedBoard.alignsToSearchRow = true
        owner.view.layoutIfNeeded()
        buriedBoard.layoutIfNeeded()
        let priorOffset = buriedBoard.rowAnchorOffset
        let priorInset = buriedBoard.collectionView.contentInset.bottom
        #expect(priorOffset > 0)

        buriedBoard.removeFromSuperview()
        buriedWindow.isHidden = true
        #expect(buriedBoard.window == nil)
        buriedShell.hasBottomRowTools = true
        buriedShell.hasVerticalBottomTools = true
        try await Task.sleep(for: .milliseconds(40))
        #expect(buriedBoard.rowAnchorOffset == priorOffset)
        #expect(buriedBoard.collectionView.contentInset.bottom == priorInset)

        // 2. Leading-pane board inside a real side-by-side split keeps rail-Search alignment
        // while the trailing pane owns bottom-row tools.
        let unfoldedLandscape = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        let root = UKRootViewController()
        root.deviceIsPhoneOverride = false
        root.layoutOverride = unfoldedLandscape
        root.layout = unfoldedLandscape
        let splitWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        splitWindow.rootViewController = root
        splitWindow.makeKeyAndVisible()
        root.loadViewIfNeeded()
        root.additionalSafeAreaInsets.bottom = 34
        splitWindow.layoutIfNeeded()
        root.selected = .rivals

        let leadingBoardPage = HostedBoardPageController(shell: root.shellState)
        leadingBoardPage.showsTools = false
        let stack = UKSectionStack(section: .rivals, root: leadingBoardPage, host: root)
        root.stacks[.rivals] = stack
        root.addChild(stack)
        stack.view.frame = root.view.bounds
        stack.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        root.view.addSubview(stack.view)
        stack.didMove(toParent: root)
        defer {
            stack.willMove(toParent: nil)
            stack.view.removeFromSuperview()
            stack.removeFromParent()
            splitWindow.rootViewController = nil
            splitWindow.isHidden = true
        }
        splitWindow.layoutIfNeeded()
        let route = AppRoute.rivalDetail(rivalId: "fixture-rival", name: "Rival", scope: nil)
        let detail = HostedBoardPageController(shell: root.shellState)
        detail.showsTools = true
        detail.ukRoute = route
        stack.leading.setViewControllers([leadingBoardPage, detail], animated: false)
        stack.reshape(path: [route], animated: false)
        splitWindow.layoutIfNeeded()
        let trailing = try #require(stack.trailing)
        #expect(stack.showsSideBySidePages)

        let leadingBoard = leadingBoardPage.board
        let leadingPager = UKRankingsPagerView(idPrefix: "fst.anchor-leading", shell: root.shellState)
        leadingPager.show(RankingsPagerState(page: 1, totalPages: 3))
        leadingBoard.installPagerChrome(leadingPager, top: 8).forEach { leadingBoard.chrome.addArrangedSubview($0) }
        leadingBoard.alignsToSearchRow = true
        root.updateFloatingTools()
        let searchCenter = BottomSearchFieldPlacement.railSearchButtonCenter(windowBottom: splitWindow.bounds.maxY)
        try #require(await FrameTicker.wait(timeout: 3) {
            splitWindow.layoutIfNeeded()
            leadingBoard.layoutIfNeeded()
            return root.shellState.hasBottomRowTools
                && leadingBoard.rowAnchorOffset != 0
                && abs(leadingPager.convert(leadingPager.bounds, to: splitWindow).midY - searchCenter) <= 1.5
        } != nil)
        #expect(leadingBoardPage.ukIsNarrowedBySplit && leadingBoardPage.ukSplitPane == .leading)
        #expect(stack.additionalSafeAreaInsets.bottom == 0)
        #expect(trailing.additionalSafeAreaInsets.bottom == 38)
        #expect(leadingBoard.rowAnchorOffset != 0)
    }
}

@MainActor
private final class HostedBoardPageController: UIViewController, UKPageToolsProviding {
    let board: UKBoardView
    var showsTools = false
    private let toolItem: UIBarButtonItem = {
        let item = UIBarButtonItem(
            title: "Quads", image: UIImage(systemName: "person.3.fill"),
            target: nil, action: nil
        )
        item.accessibilityIdentifier = "fst.test.board.tool"
        item.accessibilityLabel = "Band size"
        return item
    }()

    init(shell: UKShellState) {
        board = UKBoardView(
            gateKey: "hosted-board", isLoading: false, spinnerLabel: "Rankings",
            spinnerIdentifier: nil, retainsFrame: false, shell: shell
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() { view = board }

    var ukPageTools: [UKPageTool] {
        showsTools ? [UKPageTool(
            order: PageToolOrder.primary, item: toolItem,
            verticalBarPlacement: .bottomRail, showsTitleInBottomRow: true
        )] : []
    }
}

@MainActor
private func boardDescendants(of root: UIView) -> [UIView] {
    var result: [UIView] = []
    var stack = root.subviews
    while let view = stack.popLast() {
        result.append(view)
        stack.append(contentsOf: view.subviews)
    }
    return result
}
#endif
