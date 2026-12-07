#if DEBUG && os(iOS)
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit pinned row fade engine", .serialized)
struct PinnedRowFadeEngineTests {
    private final class RecordingRow: UIView, UKPinnedFadeRow {
        var reading: (
            frame: CGRect, edge: CGFloat, visibleTop: CGFloat, fadeDepth: CGFloat
        )?

        func updateFade(
            frame: CGRect, edge: CGFloat, visibleTop: CGFloat, fadeDepth: CGFloat
        ) {
            reading = (frame, edge, visibleTop, fadeDepth)
        }
    }

    @Test("A sheet fade preserves the legacy scroll-offset depth")
    func scrollOffsetDepthMatchesLegacy() throws {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentInset = UIEdgeInsets(top: 56, left: 0, bottom: 0, right: 0)
        scroll.contentSize = CGSize(width: 390, height: 900)
        let row = RecordingRow(frame: CGRect(x: 0, y: 0, width: 390, height: 60))
        scroll.addSubview(row)
        let window = host(scroll)
        defer { window.isHidden = true }

        scroll.contentOffset = CGPoint(x: 0, y: -26)
        UKPinnedRowFade.update(in: scroll, rows: [row])

        let reading = try #require(row.reading)
        #expect(reading.visibleTop == -26)
        #expect(reading.edge == 30)
        #expect(reading.fadeDepth == 30)
    }

    @Test("A pinned-section landing is opaque and the next scroll point adds one point of fade")
    func pinnedSectionDepthStartsAtLanding() {
        #expect(UKPinnedRowFade.pinnedSectionDepth(
            globalDepth: 40, edge: 80, contentGap: 12, firstRowTop: 92
        ) == 0)
        #expect(UKPinnedRowFade.pinnedSectionDepth(
            globalDepth: 40, edge: 80, contentGap: 12, firstRowTop: 82
        ) == 10)
        #expect(UKPinnedRowFade.pinnedSectionDepth(
            globalDepth: 6, edge: 80, contentGap: 12, firstRowTop: 0
        ) == 6)
    }

    @Test("An accessibility hard edge resolves the sheet depth to zero")
    func hardEdgeGivesZeroDepth() throws {
        let key = "fst.accessibility.lessTransparency"
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.set(true, forKey: key)

        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentInset = UIEdgeInsets(top: 56, left: 0, bottom: 0, right: 0)
        scroll.contentSize = CGSize(width: 390, height: 900)
        let row = RecordingRow(frame: CGRect(x: 0, y: 0, width: 390, height: 60))
        scroll.addSubview(row)
        let window = host(scroll)
        defer { window.isHidden = true }
        scroll.contentOffset = CGPoint(x: 0, y: -16)

        UKPinnedRowFade.update(in: scroll, rows: [row])
        #expect(try #require(row.reading).fadeDepth == 0)
    }

    @Test("Stack rows fade only after scrolling and keep their accessibility elements")
    func stackRowsFadeOnlyWhenScrolledAndSettleWithoutWrites() throws {
        let scroll = UKPinnedFadeScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentInset = UIEdgeInsets(top: 56, left: 0, bottom: 0, right: 0)
        scroll.contentSize = CGSize(width: 390, height: 800)
        let stack = UIStackView(arrangedSubviews: (0..<12).map { index in
            let row = UIView()
            row.accessibilityIdentifier = "fst.stack.row.\(index)"
            row.heightAnchor.constraint(equalToConstant: 60).isActive = true
            return row
        })
        stack.axis = .vertical
        stack.frame = CGRect(x: 0, y: 0, width: 390, height: 720)
        scroll.addSubview(stack)
        let fade = UKPinnedFadeStack(container: stack, in: scroll)
        scroll.didLayOutRows = { fade.update() }
        let window = host(scroll)
        defer { window.isHidden = true }
        scroll.contentOffset = CGPoint(x: 0, y: -56)
        scroll.layoutIfNeeded()
        fade.update()

        let rows = stack.arrangedSubviews
        #expect(rows.allSatisfy { $0.layer.mask == nil })
        #expect(rows.allSatisfy { !$0.accessibilityElementsHidden })

        scroll.contentOffset = CGPoint(x: 0, y: -26)
        scroll.layoutIfNeeded()
        fade.update()
        #expect(rows.first?.layer.mask is CAGradientLayer)
        #expect(rows.allSatisfy { !$0.accessibilityElementsHidden })

        let writes = fade.debugLayerWriteCount
        for _ in 0..<5 {
            scroll.setNeedsLayout()
            scroll.layoutIfNeeded()
            fade.update()
        }
        #expect(fade.debugLayerWriteCount == writes)
    }

    private func host(_ view: UIView) -> UIWindow {
        let window = UIWindow(frame: view.bounds)
        let controller = UIViewController()
        controller.view.addSubview(view)
        window.rootViewController = controller
        window.isHidden = false
        window.makeKeyAndVisible()
        view.layoutIfNeeded()
        return window
    }
}
#endif
