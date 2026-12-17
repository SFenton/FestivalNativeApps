#if DEBUG && os(iOS)
import FestivalCore
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalUI

@MainActor
@Suite("UIKit Settings layout")
struct UIKitSettingsLayoutTests {
    @Test("Repeated accordion follows preserve the reveal sequence")
    func repeatedAccordionFollowIsIdempotent() async throws {
        let content = UIView()
        let accordion = UKAccordionView<Bool> { _ in content }
        accordion.follow(true)
        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(20))
            accordion.follow(true)
        }
        try await Task.sleep(for: .milliseconds(250))
        #expect(accordion.state.shown == true)
        #expect(accordion.state.showsContent)
        #expect(content.alpha == 1)
    }

    @Test("Sync progress keeps one value-row header while updating")
    func syncProgressUpdatesHeaderInPlace() {
        let progress = UKArtworkCacheProgressView()
        let header = descendants(of: UKSettingsValueRow.self, in: progress).first
        progress.apply(.init(
            title: "Syncing", count: "1 of 10", percent: 10,
            spokenValue: "10%, 1 of 10 covers", footnote: nil
        ))
        progress.apply(.init(
            title: "Syncing", count: "2 of 10", percent: 20,
            spokenValue: "20%, 2 of 10 covers", footnote: nil
        ))
        let updated = descendants(of: UKSettingsValueRow.self, in: progress).first
        #expect(header === updated)
        #expect(updated?.valueLabel?.text == "2 of 10")
    }

    @Test("Storage cover count is supporting text, not the byte value")
    func storageCoverCountRemainsSupportingText() {
        let row = UKSettingsStorageRow()
        row.setValue("48 KB", detail: "2 covers")
        #expect(row.valueRow.valueLabel?.text == "48 KB")
        #expect(row.valueRow.accessibilityLabel == "Album Art Storage, 2 covers")
        row.setValue("0 KB", detail: nil)
        #expect(row.valueRow.valueLabel?.text == "0 KB")
        #expect(row.valueRow.accessibilityLabel == "Album Art Storage")
    }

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

    @Test("Settings hides the Third-Party Licenses row when unused and shows it when present")
    func settingsLicensesRowFollowsManifestAvailability() {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })

        let hidden = UKSettingsViewController(context: UKContext(session: session), hasThirdPartyLicenses: false)
        hidden.loadViewIfNeeded()
        let hiddenRows = descendants(of: UKSettingsLinkRow.self, in: hidden.view)
        #expect(!hiddenRows.contains { $0.accessibilityIdentifier == "fst.settings.licenses" })
        #expect(hiddenRows.contains { $0.accessibilityIdentifier == "fst.settings.privacy-policy" })

        let shown = UKSettingsViewController(context: UKContext(session: session), hasThirdPartyLicenses: true)
        shown.loadViewIfNeeded()
        let shownRows = descendants(of: UKSettingsLinkRow.self, in: shown.view)
        let licenses = shownRows.first { $0.accessibilityIdentifier == "fst.settings.licenses" }
        #expect(licenses != nil)
        #expect(licenses?.accessibilityLabel == "View Licenses")
        #expect(licenses?.accessibilityTraits.contains(.button) == true)
        #expect(shownRows.contains { $0.accessibilityIdentifier == "fst.settings.privacy-policy" })

        let defaultPage = UKSettingsViewController(context: UKContext(session: session))
        defaultPage.loadViewIfNeeded()
        let defaultRows = descendants(of: UKSettingsLinkRow.self, in: defaultPage.view)
        #expect(
            defaultRows.contains { $0.accessibilityIdentifier == "fst.settings.licenses" }
                == LicenseManifest.hasThirdPartyLicenses
        )
    }

    @Test("Settings root and topic pages expose no Quick Links chrome or registry entry")
    func settingsRootAndTopicsOfferNoQuickLinks() throws {
        let scene = try #require(
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
        )
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let pages: [UKSettingsViewController] = [
            UKSettingsViewController(context: UKContext(session: session)),
        ] + SettingsTopic.allCases.map {
            UKSettingsViewController(context: UKContext(session: session), topic: $0)
        }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        defer { window.isHidden = true }

        let previousFront = UKQuickLinksRegistry.shared.front
        for page in pages {
            #expect(!(page is UKPageToolsProviding), "Settings must not provide Quick Links page tools")
            window.rootViewController = UINavigationController(rootViewController: page)
            window.makeKeyAndVisible()
            page.viewDidAppear(false)
            window.layoutIfNeeded()
            #expect(
                UKQuickLinksRegistry.shared.front === previousFront,
                "Settings must not register a Quick Links controller"
            )
            let navItems = (page.navigationItem.leftBarButtonItems ?? [])
                + (page.navigationItem.rightBarButtonItems ?? [])
            #expect(!navItems.contains { $0.accessibilityIdentifier == "fst.quick-links.open" })
            let views = descendants(of: UIView.self, in: page.view)
            #expect(!views.contains { $0.accessibilityIdentifier == "fst.quick-links.open" })
            page.viewWillDisappear(false)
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
