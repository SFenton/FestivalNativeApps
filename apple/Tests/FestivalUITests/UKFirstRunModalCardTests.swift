#if os(iOS)
import Foundation
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit first-run modal card", .serialized)
struct UKFirstRunModalCardTests {
    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    private func surface(in view: UIView) throws -> UIView {
        try #require(descendants(in: view).first {
            $0.backgroundColor == UKGroupSectionView.formFill
                && $0.layer.cornerRadius == UKGroupSectionView.formCornerRadius
        })
    }

    private func host(_ views: [UIView]) -> UIWindow {
        let window = UIWindow(frame: CGRect(
            x: 0, y: 0, width: 420, height: 600
        ))
        for (index, view) in views.enumerated() {
            view.frame = CGRect(
                x: 20, y: 40 + CGFloat(index) * 260,
                width: 380, height: 220
            )
            window.addSubview(view)
        }
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }

    @Test("Form fill, radius, inset and header match the production group card")
    func formSurfaceParity() throws {
        let card = UKFirstRunModalCard(header: "Demo settings")
        let reference = UKGroupSectionView(
            "Demo settings", rows: .padded, surface: .form
        )
        let window = host([reference, card])
        defer { window.isHidden = true }

        let cardSurface = try surface(in: card)
        let referenceSurface = try surface(in: reference)
        #expect(cardSurface.backgroundColor == referenceSurface.backgroundColor)
        #expect(cardSurface.layer.cornerRadius == referenceSurface.layer.cornerRadius)
        #expect(cardSurface.layer.cornerCurve == .continuous)
        #expect(cardSurface.clipsToBounds)
        #expect(abs(
            card.contentView.frame.minX - cardSurface.frame.minX
                - UKGroupSectionView.formInset
        ) <= 0.001)
        let header = try #require(
            descendants(in: card).compactMap { $0 as? UILabel }.first
        )
        #expect(abs(cardSurface.frame.minY - header.frame.maxY - 10) <= 0.5)
        #expect(!card.isAccessibilityElement)
    }

    @Test("Increase Contrast promotes the hairline to the one point label border")
    func contrastBorderUpdates() throws {
        let defaults = UserDefaults.standard
        let key = "fst.accessibility.moreContrast"
        let saved = defaults.object(forKey: key)
        defaults.set(false, forKey: key)
        let card = UKFirstRunModalCard()
        let window = host([card])
        defer {
            window.isHidden = true
            if let saved {
                defaults.set(saved, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        }
        let cardSurface = try surface(in: card)
        if !UIAccessibility.isDarkerSystemColorsEnabled {
            #expect(abs(cardSurface.layer.borderWidth - 1 / window.screen.scale) < 0.001)
            #expect(cardSurface.layer.borderColor == UIColor.separator.cgColor)
        }

        defaults.set(true, forKey: key)
        NotificationCenter.default.post(name: UKSettings.didChange, object: nil)

        #expect(cardSurface.layer.borderWidth == 1)
        #expect(
            cardSurface.layer.borderColor
                == UIColor.label.withAlphaComponent(0.35).cgColor
        )
    }
}
#endif
