#if os(iOS)
@testable import FestivalCore
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit First Run accessibility", .serialized)
struct UKFirstRunAccessibilityTests {
    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    private func exposed(in root: UIView) -> [UIView] {
        guard !root.isHidden, !root.accessibilityElementsHidden else { return [] }
        return (root.isAccessibilityElement ? [root] : []) + root.subviews.flatMap { exposed(in: $0) }
    }

    @Test(arguments: FirstRunPageKey.allCases)
    func everyRegisteredNativeDemoKeepsDecorativeContentsOutOfAccessibility(_ page: FirstRunPageKey) throws {
        let interactive: Set<String> = [
            "songs-sort", "songs-navigation", "songs-filter", "songinfo-chart", "songinfo-bar-select",
            "songinfo-paths", "playerhistory-sort", "suggestions-global-filter", "suggestions-instrument-filter",
            "leaderboards-experimental-metrics",
        ]
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let slides = FirstRunCatalog.slides(for: page)
        #expect(!slides.isEmpty)
        let root = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 520, height: 740))
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for definition in slides {
            let slide = UKFirstRunSlideView(page: page, slide: definition, session: session, scoreHistoryEntries: [],
                                            preview: nil, layout: { .standardPhone })
            let host = UIView(frame: CGRect(x: 0, y: 0, width: 520, height: 740))
            root.view.addSubview(host)
            host.addSubview(slide)
            defer { slide.setActive(false, animated: false); host.removeFromSuperview() }
            slide.apply(.init(
                arrangement: .stacked, footerArrangement: .inline, scrollMode: .none,
                stage: .init(x: 16, y: 8, width: 488, height: 320),
                narration: .init(x: 16, y: 344, width: 488, height: 220),
                footer: .init(x: 16, y: 624, width: 488, height: 60),
                leadingMargin: 16, trailingMargin: 16
            ))
            host.layoutIfNeeded()
            slide.setActive(true, animated: false)
            let stage = try #require(descendants(in: slide).compactMap { $0 as? UKFirstRunDemoSlot }.first)
            let narration = slide.narrationAccessibilityElement
            let context = Comment(rawValue: definition.id)
            #expect(!slide.accessibilityElementsHidden, context)
            #expect(narration.isAccessibilityElement && narration.accessibilityLabel?.contains(definition.title) == true,
                    "\(definition.id) must expose its narration")
            #expect(stage.accessibilityRoot.isAccessibilityElement == false, context)
            #expect(stage.isInteractive == interactive.contains(definition.id), context)
            #expect(stage.accessibilityElementsHidden == !interactive.contains(definition.id), context)
            #expect(stage.accessibilityRoot.accessibilityElementsHidden == !interactive.contains(definition.id), context)
            if interactive.contains(definition.id) {
                #expect(narration !== slide, context)
                let elements = slide.accessibilityElements as? [UIView]
                #expect(elements?.count == 2 && elements?.first === narration && elements?.last === stage.accessibilityRoot,
                        "\(definition.id) only exposes narration and its opted-in controls")
            } else {
                #expect(narration === slide && slide.accessibilityElements == nil, context)
                #expect(exposed(in: stage).isEmpty, "\(definition.id) leaked decorative content")
            }
        }
    }
}
#endif
