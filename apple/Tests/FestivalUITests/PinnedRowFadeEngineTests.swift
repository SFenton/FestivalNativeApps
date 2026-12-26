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
        // Hermetic: the legacy depth assumes no hard edge (scroll-edge R7), so the in-app
        // Reduce Transparency / Increase Contrast reads must be off. A prior app run or an
        // interrupted test can leave them set in the app's standard defaults; clear them for
        // this test and restore whatever was there (the sibling hard-edge test does the same).
        let keys = ["fst.accessibility.lessTransparency", "fst.accessibility.moreContrast"]
        let saved = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer {
            for (key, value) in saved {
                if let value { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        for key in keys { UserDefaults.standard.set(false, forKey: key) }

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
        if #available(iOS 26.0, *) {
            // The native UKScrollEdge owns the header fade; legacy masks stay off.
            #expect(rows.allSatisfy { $0.layer.mask == nil })
            #expect(fade.debugLayerWriteCount == 0)
        } else {
            #expect(rows.first?.layer.mask is CAGradientLayer)
        }
        #expect(rows.allSatisfy { !$0.accessibilityElementsHidden })

        let writes = fade.debugLayerWriteCount
        for _ in 0..<5 {
            scroll.setNeedsLayout()
            scroll.layoutIfNeeded()
            fade.update()
        }
        #expect(fade.debugLayerWriteCount == writes)
    }

    @Test("Scroll view layoutSubviews does not fire on a content-offset change without layoutIfNeeded")
    func layoutSubviewsDoesNotFireOnScroll() throws {
        let scroll = UKPinnedFadeScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentInset = UIEdgeInsets(top: 56, left: 0, bottom: 0, right: 0)
        scroll.contentSize = CGSize(width: 390, height: 900)
        let row = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 60))
        scroll.addSubview(row)
        var calls = 0
        scroll.didLayOutRows = { calls += 1 }
        let window = host(scroll)
        defer { window.isHidden = true }
        calls = 0
        scroll.setContentOffset(CGPoint(x: 0, y: 0), animated: false)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
        #expect(calls == 0, "layoutSubviews fired on scroll; calls=\(calls) bounds=\(scroll.bounds)")
    }

    @Test("Stack fade follows a content-offset change without a layout pass")
    func stackFadeFollowsContentOffsetWithoutLayout() throws {
        let scroll = UKPinnedFadeScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentInset = UIEdgeInsets(top: 56, left: 0, bottom: 0, right: 0)
        scroll.contentSize = CGSize(width: 390, height: 800)
        let stack = UIStackView(arrangedSubviews: (0..<12).map { index in
            let row = UIView()
            row.accessibilityIdentifier = "fst.stack.offset.row.\(index)"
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
        #expect(stack.arrangedSubviews.allSatisfy { $0.layer.mask == nil })

        scroll.setContentOffset(CGPoint(x: 0, y: -26), animated: false)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))

        if #available(iOS 26.0, *) {
            // The native UKScrollEdge owns the header fade; legacy masks stay off.
            #expect(stack.arrangedSubviews.allSatisfy { $0.layer.mask == nil })
            #expect(fade.debugLayerWriteCount == 0)
        } else {
            #expect(stack.arrangedSubviews.first?.layer.mask is CAGradientLayer)
            #expect(fade.debugLayerWriteCount > 0)
        }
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
