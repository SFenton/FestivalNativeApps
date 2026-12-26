#if DEBUG && os(iOS)
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit form sheet row fade", .serialized)
struct FormSheetRowFadeTests {
    private final class FormFixture: UKFormViewController {
        override func build() {
            for index in 0..<12 {
                let row = UIView()
                row.accessibilityIdentifier = "fst.form.row.\(index)"
                row.heightAnchor.constraint(equalToConstant: 60).isActive = true
                stack.addArrangedSubview(row)
            }
        }
    }

    @Test("The form shell leaves rows unmasked at rest")
    func formRowsUnmaskedAtRest() throws {
        let fixture = FormFixture()
        let window = host(fixture)
        defer { window.isHidden = true }
        #expect(fixture.stack.arrangedSubviews.allSatisfy { $0.layer.mask == nil })
        #expect(fixture.stack.arrangedSubviews.allSatisfy { !$0.accessibilityElementsHidden })
    }

    @Test("The form shell fades a row under the sheet bar without hiding the element")
    func formRowsFadeUnderSheetBar() throws {
        let fixture = FormFixture()
        let window = host(fixture)
        defer { window.isHidden = true }
        fixture.scroll.contentInsetAdjustmentBehavior = .never
        fixture.scroll.contentInset.top = 56
        fixture.scroll.contentOffset.y = -56
        fixture.scroll.layoutIfNeeded()
        fixture.updateRowFade()

        fixture.scroll.contentOffset.y = -26
        fixture.scroll.layoutIfNeeded()
        fixture.updateRowFade()
        let first = try #require(fixture.stack.arrangedSubviews.first)
        if #available(iOS 26.0, *) {
            // The native UKScrollEdge owns the header fade; legacy masks stay off.
            #expect(first.layer.mask == nil)
            #expect(fixture.debugRowFadeLayerWriteCount == 0)
        } else {
            #expect(first.layer.mask is CAGradientLayer)
            #expect(fixture.debugRowFadeLayerWriteCount > 0)
        }
        #expect(!first.accessibilityElementsHidden)

        let writes = fixture.debugRowFadeLayerWriteCount
        for _ in 0..<5 {
            fixture.scroll.setNeedsLayout()
            fixture.scroll.layoutIfNeeded()
            fixture.updateRowFade()
        }
        #expect(fixture.debugRowFadeLayerWriteCount == writes)
    }

    private func host(_ controller: UIViewController) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        return window
    }
}
#endif
