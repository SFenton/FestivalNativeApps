#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

// MARK: - Native Settings

@MainActor
struct AKSettingsTests {
    private func context() -> AKContext {
        AKContext(model: MacAppModel(session: FestivalSession(factory: { throw URLError(.unsupportedURL) }), storage: nil),
                  navigator: nil, section: .settings, surface: .settingsWindow)
    }

    @Test func routesAndTopicsKeepTheirPane() {
        let context = context()
        #expect(AKSettingsRoutes.root(for: .settings, context: context) is AKSettingsViewController)
        #expect(AKSettingsRoutes.root(for: .songs, context: context) == nil)
        #expect(AKSettingsRoutes.make(.licenses, context: context) is AKLicensesController)
        #expect(AKSettingsRoutes.make(.shop, context: context) == nil)
        #expect(AKSettingsRoutes.pane(for: .syncSettings) == .sync)
        #expect(AKSettingsRoutes.pane(for: .paths) == .paths)
        #expect(AKSettingsRoutes.pane(for: .firstRun) == .guides)
        #expect(AKSettingsRoutes.pane(for: .serviceInfo) == .service)
        #expect(AKSettingsRoutes.pane(for: .privacyPolicy) == .about)
        #expect(AKSettingsRoutes.make(.settingsTopic(.paths), context: context) is AKSettingsViewController)
    }

    @Test func panesHaveTheirNativeControlsAndStableIdentifiers() {
        let context = context()
        let expected: [SettingsPane: [String]] = [
            .general: ["fst.settings.reduce-motion", "fst.settings.hide-shop", "fst.settings.shop-highlights",
                       "fst.settings.experimental-ranks", "fst.settings.reset"],
            .sync: ["fst.settings.sync", "fst.settings.sync-on-cellular", "fst.settings.image-art-on-cellular",
                    "fst.settings.sync-storage", "fst.settings.sync-storage.clear", "fst.settings.sync.clear-all"],
            .songs: ["fst.settings.show-instrument-icons", "fst.settings.enable-visual-order", "fst.settings.instrument.Solo_Guitar",
                     "fst.settings.metadata.score"],
            .paths: ["fst.settings.path-default-view", "fst.settings.path-column-order", "fst.settings.filter-invalid-scores"],
            .guides: ["fst.settings.first-run.songs", "fst.settings.first-run.songinfo", "fst.settings.first-run.playerhistory"],
            .service: ["fst.settings.service-info.state"],
            .about: ["fst.settings.app-version", "fst.settings.build", "fst.settings.service-version",
                     "fst.settings.whats-new", "fst.settings.privacy-policy"],
        ]
        for (pane, identifiers) in expected {
            let page = AKSettingsViewController(context: context, pane: pane, hasLicenses: true)
            page.loadView()
            #expect(page.title == pane.title)
            #expect(page.activeScrollView != nil)
            for identifier in identifiers {
                #expect(AKSettingsControls.find(identifier, in: page.view) != nil, "\(pane): \(identifier)")
            }
            for (other, identifiers) in expected where other != pane {
                for identifier in identifiers where identifier != "fst.settings.filter-invalid-scores" {
                    #expect(AKSettingsControls.find(identifier, in: page.view) == nil, "\(pane) contains \(identifier)")
                }
            }
        }
    }

    @Test func nativeToggleKeepsConfirmationValueAndOneAXElement() {
        var value = true
        var requests = 0
        let row = AKSettingsControls.toggle("Album Art Sync", detail: "Keep album art.", identifier: "fst.settings.sync",
                                             value: value) { next in
            requests += 1
            if next { value = true }
        }
        row.confirmOff()
        #expect(row.accessibilityRole() == .checkBox)
        #expect(row.accessibilityLabel() == "Album Art Sync")
        #expect((row.accessibilityValue() as? NSNumber)?.boolValue == true)
        #expect(row.accessibilityPerformPress())
        #expect(requests == 1)
        #expect(value)
        #expect((row.accessibilityValue() as? NSNumber)?.boolValue == true)
        let switchView = try? #require(row.subviews.first?.subviews.compactMap { $0 as? NSSwitch }.first)
        #expect(switchView?.state == .on)
        #expect(switchView?.isAccessibilityElement() == false)
        row.set(false)
        #expect((row.accessibilityValue() as? NSNumber)?.boolValue == false)
    }

    @Test func nativeSwitchSpaceRequestsConfirmationWithoutMovingKnob() {
        var requests = 0
        let row = AKSettingsControls.toggle("Album Art Sync", identifier: "fst.settings.sync", value: true) { _ in requests += 1 }
        row.confirmOff()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 70),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView?.addSubview(row)
        row.frame = NSRect(x: 0, y: 0, width: 320, height: 70)
        window.orderOut(nil)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        let control = row.subviews.first?.subviews.compactMap { $0 as? NSSwitch }.first
        #expect(control != nil)
        guard let control else { return }
        #expect(window.makeFirstResponder(control))
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: " ", charactersIgnoringModifiers: " ",
                                            isARepeat: false, keyCode: 49) {
                window.sendEvent(event)
            }
        }
        #expect(requests == 1)
        #expect(control.state == .on)
    }

    @Test func nativeActionHasAXNameAndDisabledGuard() {
        var invocations = 0
        let row = AKSettingsControls.action("Reset App Settings", identifier: "fst.settings.reset") { invocations += 1 }
        #expect(row.accessibilityRole() == .button)
        #expect(row.accessibilityLabel() == "Reset App Settings")
        #expect(row.accessibilityPerformPress())
        row.setEnabled(false)
        #expect(!row.accessibilityPerformPress())
        #expect(invocations == 1)
    }

    @Test func nativeReorderHasBoundedMovesAndAXActions() {
        var moved: (Int, Int)?
        let list = AKSettingsReorder(identifier: "fst.settings.path-column-order", values: ["note", "beat"],
                                     titles: ["Note", "Beat"]) { moved = ($0, $1) }
        let first = list.arrangedSubviews.first
        let second = list.arrangedSubviews.last
        #expect(first?.accessibilityValue() as? String == "1 of 2")
        #expect(second?.accessibilityValue() as? String == "2 of 2")
        #expect(first?.accessibilityCustomActions()?.map(\.name) == ["Move Down"])
        #expect(second?.accessibilityCustomActions()?.map(\.name) == ["Move Up"])
        #expect(first?.accessibilityCustomActions()?.first?.handler?() == true)
        #expect(moved?.0 == 0)
        #expect(moved?.1 == 1)
    }

    @Test func licensesAreManifestDrivenAndPrivacyIsLocal() {
        let context = context()
        let hidden = AKSettingsViewController(context: context, pane: .about, hasLicenses: false)
        hidden.loadView()
        #expect(AKSettingsControls.find("fst.settings.licenses", in: hidden.view) == nil)
        let shown = AKSettingsViewController(context: context, pane: .about, hasLicenses: true)
        shown.loadView()
        #expect(AKSettingsControls.find("fst.settings.licenses", in: shown.view) != nil)
        let empty = AKLicensesController(context: context, entries: [])
        empty.loadView()
        #expect(AKSettingsControls.find("fst.licenses.empty", in: empty.view) != nil)
        let privacy = AKPrivacyController(context: context)
        privacy.loadView()
        #expect(AKSettingsControls.find("fst.privacy-policy.effective-date", in: privacy.view) != nil)
        #expect(AKSettingsControls.find("fst.privacy-policy.section.overview", in: privacy.view) != nil)
    }

    @Test func licenseSheetShowsSelectableVerbatimTextAndReturnsFocus() async throws {
        let entry = SoftwareLicense(id: "sample", name: "Sample", versionOrRole: "1.0",
                                    licenseType: "Example", licenseText: "First paragraph.\n\nSecond paragraph.",
                                    url: URL(string: "https://example.invalid/sample"))
        let page = AKLicensesController(context: context(), entries: [entry])
        let window = akJourneyWindow(page)
        defer { window.close() }
        let row = try #require(AKSettingsControls.find("fst.licenses.sample", in: page.view))
        #expect(row.accessibilityValue() as? String == "1.0, Example")
        try #require(row.accessibilityPerformPress())
        let sheet = try #require(window.attachedSheet)
        let root = try #require(sheet.contentView)
        let scroll = try #require(root.subviews.compactMap { $0 as? NSScrollView }.first)
        let text = try #require(scroll.documentView as? NSTextView)
        #expect(text.string == entry.licenseText && text.isSelectable && !text.isEditable)
        #expect(sheet.title == "Sample · Example")
        let close = try #require(AKSettingsControls.find("fst.licenses.close", in: root) as? NSButton)
        #expect(close.accessibilityLabel() == "Close")
        try akJourneyPress(close)
        try await akJourneyAwait { window.attachedSheet == nil && window.firstResponder === row }
    }

    @Test func feedbackHasNativeFieldsAndInitialValidation() {
        let controller = AKSettingsFeedbackController(context: context(), kind: .bug) { _ in }
        controller.loadView()
        #expect(AKSettingsControls.find("fst.settings.feedback.field.title", in: controller.view) != nil)
        #expect(AKSettingsControls.find("fst.settings.feedback.field.description", in: controller.view) != nil)
        #expect(AKSettingsControls.find("fst.settings.feedback.field.repro", in: controller.view) != nil)
        #expect(AKSettingsControls.find("fst.settings.feedback.field.expected", in: controller.view) != nil)
        #expect(AKSettingsControls.find("fst.settings.feedback.attach", in: controller.view) != nil)
        #expect((AKSettingsControls.find("fst.settings.feedback.submit", in: controller.view) as? NSButton)?.isEnabled == false)
    }
}
#endif
