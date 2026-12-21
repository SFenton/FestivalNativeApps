#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

// MARK: - Offscreen Settings privacy journey

@MainActor
private final class AKPrivacyOffscreenWindow: NSWindow {
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
}

@MainActor
@Suite(.serialized)
struct AKPrivacyReturnParityTests {
    /// Opens Privacy from the real Settings pane, scrolls to Contact, and closes without following links.
    @Test func settingsPrivacyScrollAndReturn() async throws {
        let session = try await akJourneySession(player: true)
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        let model = MacAppModel(session: session, storage: nil, preferences: preferences)
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: preferences), environment: [:])
        let navigator = AKMainWindowController(model: model, launcher: launcher, rootFactory: { _, _ in NSViewController() })
        let main = try #require(navigator.window)
        main.setFrameAutosaveName("")
        main.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        main.orderOut(nil)
        let settings = AKSettingsWindowController(model: model, navigator: navigator, preferences: preferences)
        let original = try #require(settings.window)
        let content = try #require(original.contentViewController)
        let toolbar = try #require(original.toolbar)
        original.contentViewController = nil
        original.toolbar = nil
        let window = AKPrivacyOffscreenWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 600, height: 420),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = content
        window.toolbar = toolbar
        window.delegate = settings
        settings.window = window
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            if let sheet = main.attachedSheet { main.endSheet(sheet) }
            window.close()
            navigator.close()
        }

        settings.show(.about)
        let page = try #require(window.contentViewController?.children.first as? AKSettingsViewController)
        page.view.layoutSubtreeIfNeeded()
        let source = try #require(AKSettingsControls.find("fst.settings.privacy-policy", in: page.view))
        let sourceScroll = try #require(page.activeScrollView)
        let sourceDocument = try #require(sourceScroll.documentView)
        sourceDocument.scrollToVisible(source.convert(source.bounds, to: sourceDocument))
        sourceScroll.reflectScrolledClipView(sourceScroll.contentView)
        let sourceBounds = sourceScroll.contentView.bounds
        #expect(sourceScroll.contentView.documentVisibleRect.intersects(source.convert(source.bounds, to: sourceDocument)))
        #expect(akJourneyReachableAX(page.view).contains { $0.id == "fst.settings.privacy-policy" && $0.role == "AXButton" })
        try #require(window.makeFirstResponder(source))
        _ = try akJourneyBitmap(window, name: "privacy-return-source", reachableOnly: true)
        try #require(source.accessibilityPerformPress())

        // Continue through the incorrectly attached main-window sheet if necessary,
        // while keeping the ownership failure visible in the test result.
        let sheet = try #require(window.attachedSheet ?? main.attachedSheet)
        #expect(sheet.sheetParent === window, "Privacy must attach to its Settings owner, not the main window")
        let privacy = try #require(sheet.contentViewController)
        let root = privacy.view
        root.layoutSubtreeIfNeeded()
        let scroll = try #require(AKSettingsControls.find("fst.privacy-policy.content", in: root) as? NSScrollView)
        let document = try #require(scroll.documentView)
        let contact = try #require(AKSettingsControls.find("fst.privacy-policy.section.contact", in: root))
        let before = scroll.contentView.documentVisibleRect
        let contactRect = contact.convert(contact.bounds, to: document)
        print("privacy before viewport=\(before) contact=\(contactRect)")
        #expect(!before.intersects(contactRect))
        _ = try akJourneyBitmap(sheet, name: "privacy-return-initial", reachableOnly: true)
        document.scrollToVisible(contactRect)
        scroll.reflectScrolledClipView(scroll.contentView)
        root.layoutSubtreeIfNeeded()
        let after = scroll.contentView.documentVisibleRect
        let visibleContact = contact.convert(contact.bounds, to: document)
        print("privacy after viewport=\(after) contact=\(visibleContact)")
        #expect(after != before && after.contains(visibleContact))
        #expect(akJourneyReachableAX(root).contains {
            $0.id == "fst.privacy-policy.section.contact" && $0.name == "Contact Us"
        })
        _ = try akJourneyBitmap(sheet, name: "privacy-return-contact", reachableOnly: true)

        let close = try #require(AKSettingsControls.find("fst.privacy-policy.close", in: root))
        if close.isDescendant(of: document) {
            document.scrollToVisible(close.convert(close.bounds, to: document))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        try #require(close.accessibilityPerformPress())
        try await akJourneyAwait { window.attachedSheet == nil && main.attachedSheet == nil }
        #expect(window.contentViewController?.children.first === page)
        #expect(sourceScroll.contentView.bounds == sourceBounds)
        #expect(window.firstResponder === source, "Keyboard focus must return to the Privacy Policy row")
        _ = try akJourneyBitmap(window, name: "privacy-return-dismissed", reachableOnly: true)
    }
}
#endif
