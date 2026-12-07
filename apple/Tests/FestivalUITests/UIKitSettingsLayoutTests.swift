#if DEBUG && os(iOS)
import FestivalCore
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalUI

@MainActor
@Suite("UIKit Settings layout")
struct UIKitSettingsLayoutTests {
    @Test("Settings link rows wrap after the column narrows")
    func settingsLinkRowsWrapAfterWidthChange() throws {
        try assertRowsFit(context: .large, size: CGSize(width: 320, height: 900))
    }

    @Test("Settings link rows remain whole at AX5")
    func settingsLinkRowsWrapAtAX5() throws {
        try assertRowsFit(
            context: .accessibilityExtraExtraExtraLarge,
            size: CGSize(width: 320, height: 1200)
        )
    }

    @Test("Topic pages do not repeat their list-row subtitle")
    func topicPagesDoNotRepeatRowSubtitle() {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        for topic in SettingsTopic.allCases {
            let page = UKSettingsViewController(context: UKContext(session: session), topic: topic)
            page.loadViewIfNeeded()
            let labels = descendants(of: UILabel.self, in: page.view)

            #expect(
                !labels.contains { $0.text == topic.subtitle },
                "\(topic.rawValue) repeated its list-row subtitle"
            )
            if topic == .accessibility || topic == .metadata {
                #expect(labels.contains {
                    $0.accessibilityIdentifier == "fst.settings.topic-note" && $0.text?.isEmpty == false
                }, "\(topic.rawValue) lost its page-specific note")
            }
        }
    }

    private func assertRowsFit(
        context: UIContentSizeCategory, size: CGSize
    ) throws {
        let scene = try #require(
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
        )
        let page = UKSettingsViewController(
            context: UKContext(session: FestivalSession(factory: {
                throw FestivalAPIError.invalidResource
            }))
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: CGSize(width: 700, height: size.height))
        window.rootViewController = UINavigationController(rootViewController: page)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        page.traitOverrides.preferredContentSizeCategory = context
        page.updateTraitsIfNeeded()
        window.frame.size = size
        page.view.setNeedsLayout()
        window.layoutIfNeeded()

        let rows = descendants(of: UIControl.self, in: page.view).filter {
            $0 is UKSettingsLinkRow && $0.accessibilityIdentifier?.hasPrefix("fst.settings.topic.") == true
        }
        #expect(!rows.isEmpty)
        for row in rows {
            let labels = descendants(of: UILabel.self, in: row).filter { !$0.isHidden }
            #expect(labels.allSatisfy {
                $0.bounds.height >= $0.intrinsicContentSize.height - 0.5
            }, "\(row.accessibilityIdentifier ?? "unknown")")
            #expect(row.bounds.height >= 44, "\(row.accessibilityIdentifier ?? "unknown")")
        }
    }

    private func descendants<T: UIView>(of type: T.Type, in root: UIView) -> [T] {
        [root as? T].compactMap { $0 } + root.subviews.flatMap { descendants(of: type, in: $0) }
    }
}
#endif
