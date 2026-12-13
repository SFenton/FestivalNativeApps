#if os(iOS)
import FestivalCore
import Testing
import UIKit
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

        let board = UKBoardView(
            gateKey: "anchor",
            isLoading: false,
            spinnerLabel: "Rankings",
            spinnerIdentifier: nil,
            retainsFrame: false,
            shell: shell
        )
        owner.view.addSubview(board)
        NSLayoutConstraint.activate([
            board.leadingAnchor.constraint(equalTo: owner.view.leadingAnchor),
            board.trailingAnchor.constraint(equalTo: owner.view.trailingAnchor),
            board.topAnchor.constraint(equalTo: owner.view.topAnchor),
            board.bottomAnchor.constraint(equalTo: owner.view.bottomAnchor),
        ])
        let pager = UKRankingsPagerView(idPrefix: "fst.anchor", shell: shell)
        pager.show(RankingsPagerState(page: 1, totalPages: 3))
        board.chrome.addArrangedSubview(ukChromePadded(
            pager,
            UIEdgeInsets(
                top: 8,
                left: 0,
                bottom: UKBoardView.pagerBottomPadding,
                right: 0
            )
        ))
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
        board.chrome.addArrangedSubview(ukChromePadded(
            pager, UIEdgeInsets(top: 8, left: 0, bottom: UKBoardView.pagerBottomPadding, right: 0)
        ))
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
}
#endif
