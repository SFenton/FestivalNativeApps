#if DEBUG && os(iOS)
import Testing
import UIKit
@testable import FestivalUI

// MARK: - Place kept around a split

/// A list page's scroller keeps the reader's place when the pane beside it closes
/// (back-keeps-place R6): the original place if they never moved the page, else what they read.
@MainActor
@Suite("UIKit split place", .serialized)
struct UKSplitPlaceTests {
    /// Rows that are taller in the narrow pane, so equal offsets show different content.
    private final class ReflowingRow: UIControl {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    }

    private final class Page: UIViewController {
        let scroll = UKControlScrollView()
        let rows = (0..<40).map { _ in ReflowingRow() }
        static let wide: CGFloat = 800
        static let narrow: CGFloat = 400

        override func viewDidLoad() {
            super.viewDidLoad()
            scroll.contentInsetAdjustmentBehavior = .never
            view.addSubview(scroll)
            rows.forEach(scroll.addSubview)
        }

        func show(width: CGFloat) {
            scroll.frame = CGRect(x: 0, y: 0, width: width, height: 600)
            let height: CGFloat = width == Self.wide ? 100 : 160
            for (index, row) in rows.enumerated() {
                row.frame = CGRect(x: 0, y: CGFloat(index) * height, width: width, height: height - 10)
            }
            scroll.contentSize = CGSize(width: width, height: height * CGFloat(rows.count))
            scroll.layoutIfNeeded()
            scroll.applySplitPlace()
        }

        func open() {
            scroll.splitWillOpen()
            show(width: Self.narrow)
        }

        func close() {
            scroll.splitWillClose()
            show(width: Self.wide)
        }

        /// A row's top on screen.
        func screenY(_ row: Int) -> CGFloat { rows[row].frame.minY - scroll.contentOffset.y }
    }

    private func mounted(at offset: CGFloat) -> (Page, UIWindow) {
        let page = Page()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        window.rootViewController = page
        window.makeKeyAndVisible()
        page.show(width: Page.wide)
        page.scroll.contentOffset.y = offset
        page.scroll.layoutIfNeeded()
        return (page, window)
    }

    @Test("An unmoved page returns to its original place", arguments: [0, 1234] as [CGFloat])
    func unmovedPageReturns(offset: CGFloat) {
        let (page, window) = mounted(at: offset)
        defer { window.isHidden = true }
        page.open()
        page.close()
        #expect(page.scroll.contentOffset.y == offset)
    }

    @Test("A move made by the opening itself is not the reader's")
    func openingRevealIsNotAMove() {
        let (page, window) = mounted(at: 1234)
        defer { window.isHidden = true }
        page.scroll.splitWillOpen()
        page.scroll.contentOffset.y = 1900
        page.show(width: Page.narrow)
        page.close()
        #expect(page.scroll.contentOffset.y == 1234)
    }

    @Test("A page moved beside the pane keeps the row being read")
    func movedPageKeepsItsRow() {
        let (page, window) = mounted(at: 1234)
        defer { window.isHidden = true }
        page.open()
        page.scroll.contentOffset.y = 160 * 7 - 30
        let before = page.screenY(7)
        page.close()
        #expect(abs(page.screenY(7) - before) <= 1)
    }

    @Test("A page moved to its top stays at its top")
    func movedToTopStays() {
        let (page, window) = mounted(at: 1234)
        defer { window.isHidden = true }
        page.open()
        page.scroll.contentOffset.y = 0
        page.close()
        #expect(page.scroll.contentOffset.y == 0)
    }

    @Test("Each opening remembers its own place")
    func reopeningForgetsTheEarlierMove() {
        let (page, window) = mounted(at: 1234)
        defer { window.isHidden = true }
        page.open()
        page.scroll.contentOffset.y = 500
        page.close()
        page.scroll.contentOffset.y = 900
        page.open()
        page.close()
        #expect(page.scroll.contentOffset.y == 900)
    }
}
#endif
