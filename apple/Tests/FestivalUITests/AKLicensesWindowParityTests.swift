#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

// MARK: - Offscreen Settings license presentation

@MainActor
@Suite(.serialized)
struct AKLicensesWindowParityTests {
    private let entry = SoftwareLicense(
        id: "fixture-license", name: "Fixture Dependency", versionOrRole: "SwiftPM 1.0",
        licenseType: "Example", licenseText: "Fixture license text\nSecond line.", url: nil
    )

    private func host(entries: [SoftwareLicense]) throws -> (AKSettingsWindowController, AKLicensesController, NSWindow) {
        _ = NSApplication.shared
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        let session = FestivalSession(factory: { throw URLError(.unsupportedURL) }, selectionStorage: preferences)
        let model = MacAppModel(session: session, storage: nil)
        let settings = AKSettingsWindowController(model: model, navigator: nil, preferences: preferences)
        let window = try #require(settings.window)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        let root = try #require(window.contentViewController)
        let context = AKContext(model: model, navigator: nil, section: .settings, surface: .settingsWindow)
        let page = AKLicensesController(context: context, entries: entries)
        root.addChild(page)
        AKLayout.pin(page.view, in: root.view)
        root.view.layoutSubtreeIfNeeded()
        return (settings, page, window)
    }

    @Test func emptyManifestIsDistinctFromInjectedRows() throws {
        let (settings, page, window) = try host(entries: [])
        defer { window.close(); _ = settings }
        #expect(!window.isVisible)
        let empty = try #require(AKSettingsControls.find("fst.licenses.empty", in: page.view))
        #expect(empty.accessibilityLabel()?.contains("no external Swift package dependencies") == true)
        #expect(AKSettingsControls.find("fst.licenses.fixture-license", in: page.view) == nil)
    }

    @Test func populatedSheetAttachesToSettingsAndCloseReturnsFocus() async throws {
        let (settings, page, window) = try host(entries: [entry])
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
            _ = settings
        }
        #expect(!window.isVisible)
        #expect(AKSettingsControls.find("fst.licenses.empty", in: page.view) == nil)
        let row = try #require(AKSettingsControls.find("fst.licenses.fixture-license", in: page.view))
        #expect(row.accessibilityRole() == .button)
        #expect(row.accessibilityValue() as? String == "SwiftPM 1.0, Example")
        try #require(row.accessibilityPerformPress())
        let sheet = try #require(window.attachedSheet)
        #expect(sheet.sheetParent === window)
        #expect(sheet.title == "Fixture Dependency · Example")
        let root = try #require(sheet.contentView)
        let scroll = try #require(root.subviews.compactMap { $0 as? NSScrollView }.first)
        let text = try #require(scroll.documentView as? NSTextView)
        #expect(text.string == entry.licenseText && text.isSelectable && !text.isEditable)
        let close = try #require(AKSettingsControls.find("fst.licenses.close", in: root) as? NSButton)
        try akJourneyPress(close)
        try await akJourneyAwait { window.attachedSheet == nil && window.firstResponder === row }
    }

    @Test(arguments: [
        "Fixture Dependency",
        "A Very Long Fixture Dependency Name That Wraps Across Multiple Lines In The License Sheet Heading",
    ])
    func detailHasVisibleAccessibleHeading(name: String) throws {
        let entry = SoftwareLicense(
            id: "fixture-license", name: name, versionOrRole: "SwiftPM 1.0",
            licenseType: "Example", licenseText: "Fixture license text\nSecond line.", url: nil
        )
        let (settings, page, window) = try host(entries: [entry])
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
            _ = settings
        }
        let row = try #require(AKSettingsControls.find("fst.licenses.fixture-license", in: page.view))
        try #require(row.accessibilityPerformPress())
        let sheet = try #require(window.attachedSheet)
        let root = try #require(sheet.contentView)
        root.layoutSubtreeIfNeeded()
        let heading = try #require(AKSettingsControls.find("fst.licenses.close.title", in: root) as? NSTextField,
                                   "The presented sheet needs a visible, accessible heading.")
        #expect(!heading.isHiddenOrHasHiddenAncestor)
        #expect(sheet.title == "\(name) · Example")
        #expect(heading.stringValue == "\(name) · Example")
        #expect(heading.accessibilityLabel() == name)
        #expect(heading.accessibilityValue() as? String == "Example")
        if name != "Fixture Dependency" {
            let cell = try #require(heading.cell)
            let singleLine = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 10_000))
            #expect(heading.bounds.height > singleLine.height * 1.5)
        }
        let nodes = akJourneyReachableAX(root)
        let node = try #require(nodes.first { $0.id == "fst.licenses.close.title" })
        #expect(node.role == "AXHeading")
        #expect(node.name == name)
        #expect(node.value == "Example")
    }

    @Test func escapeFromLicenseTextDismissesAndRestoresFocus() async throws {
        let (settings, page, window) = try host(entries: [entry])
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
            _ = settings
        }
        let row = try #require(AKSettingsControls.find("fst.licenses.fixture-license", in: page.view))
        try #require(row.accessibilityPerformPress())
        let sheet = try #require(window.attachedSheet)
        let root = try #require(sheet.contentView)
        let scroll = try #require(root.subviews.compactMap { $0 as? NSScrollView }.first)
        let text = try #require(scroll.documentView as? NSTextView)
        try #require(sheet.makeFirstResponder(text))
        #expect(sheet.firstResponder === text)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: sheet.windowNumber, context: nil,
                                                  characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                                  isARepeat: false, keyCode: 53))
        sheet.sendEvent(event)
        try await akJourneyAwait { window.attachedSheet == nil && window.firstResponder === row }
    }
}
#endif
