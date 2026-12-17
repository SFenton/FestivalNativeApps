#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Pane model

/// Every pane has a short toolbar label (HIG Toolbars: under 15 characters), a symbol
/// and a unique identifier, and a missing or unknown stored pane restores General.
@Test func settingsPanesHaveShortTitlesAndRestoreGeneral() {
    #expect(SettingsPane.allCases.map(\.title) == [
        "General", "Sync", "Songs", "Paths", "Guides", "Service", "About"
    ])
    for pane in SettingsPane.allCases {
        #expect(pane.title.count < 15)
        #expect(!pane.symbol.isEmpty)
    }
    #expect(Set(SettingsPane.allCases.map(\.accessibilityIdentifier)).count == SettingsPane.allCases.count)
    #expect(SettingsPane.restored(from: nil) == .general)
    #expect(SettingsPane.restored(from: "nowhere") == .general)
    #expect(SettingsPane.restored(from: "paths") == .paths)
}

// MARK: - Pane content

/// Settings identifiers each pane must show; every registered setting appears in
/// exactly one pane.
private let paneIdentifiers: [SettingsPane: [String]] = [
    .general: [
        "fst.settings.reduce-motion", "fst.settings.more-contrast", "fst.settings.hide-shop",
        "fst.settings.shop-highlights", "fst.settings.experimental-ranks", "fst.settings.reset",
    ],
    .sync: [
        "fst.settings.sync", "fst.settings.sync-on-cellular",
        "fst.settings.image-art-on-cellular", "fst.settings.sync-storage",
        "fst.settings.sync-storage.clear", "fst.settings.sync.clear-all",
    ],
    .songs: [
        "fst.settings.show-instrument-icons", "fst.settings.enable-visual-order",
        "fst.settings.instrument.Solo_Guitar", "fst.settings.metadata.score",
    ],
    .paths: [
        "fst.settings.path-default-view", "fst.settings.path-column-order",
        "fst.settings.filter-invalid-scores",
    ],
    .about: ["fst.settings.whats-new"]
        + (LicenseManifest.hasThirdPartyLicenses ? ["fst.settings.licenses"] : [])
        + ["fst.settings.privacy-policy"],
]

@MainActor
private func paneHost(
    _ pane: SettingsPane,
    hasThirdPartyLicenses: Bool = LicenseManifest.hasThirdPartyLicenses
) -> (NSHostingView<some View>, NSWindow) {
    let storage = UserDefaults(suiteName: "fst.tests.mac-settings.\(UUID().uuidString)")!
    storage.set(true, forKey: "fst.accessibility.reduceMotion")
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let size = MacSettingsView.size
    let host = nativeHostedView(
        NavigationStack {
            SettingsScreen(session: session, pane: pane, hasThirdPartyLicenses: hasThirdPartyLicenses)
        }
            .frame(width: size.width, height: 2600)
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: size.width, height: 2600)
    )
    return (host, nativeHostedWindow(host, size: CGSize(width: size.width, height: 2600)))
}

/// The Mac About pane hides Third-Party Licenses when the build uses none and shows it when
/// dependencies are present.
@MainActor
@Test func macSettingsAboutPaneHidesLicensesWhenUnused() async throws {
    for hasLicenses in [false, true] {
        let (host, window) = paneHost(.about, hasThirdPartyLicenses: hasLicenses)
        defer { window.orderOut(nil) }
        let expected = hasLicenses
            ? ["fst.settings.whats-new", "fst.settings.licenses", "fst.settings.privacy-policy"]
            : ["fst.settings.whats-new", "fst.settings.privacy-policy"]
        let image = try await nativeHostedSettle(host) {
            let ids = nativeHostedAccessibility(host).identifiers
            return expected.allSatisfy(ids.contains)
        }
        assertRendersContent(
            host, image: image,
            containing: hasLicenses ? ["View Licenses", "Privacy Policy"] : ["Privacy Policy"],
            notContaining: hasLicenses ? [] : ["View Licenses"]
        )
        let ids = nativeHostedAccessibility(host).identifiers
        #expect(ids.contains("fst.settings.licenses") == hasLicenses)
    }
}

/// Each Mac Settings pane shows its own settings (same identifiers as the iPhone page)
/// and none of another pane's.
@MainActor
@Test(arguments: [SettingsPane.general, .sync, .songs, .paths, .about])
func macSettingsPaneShowsOnlyItsSettings(_ pane: SettingsPane) async throws {
    let (host, window) = paneHost(pane)
    defer { window.orderOut(nil) }
    let expected = paneIdentifiers[pane] ?? []
    let image = try await nativeHostedSettle(host) {
        let ids = nativeHostedAccessibility(host).identifiers
        return expected.allSatisfy(ids.contains)
    }
    _ = try nativeHostedPNG(image, filename: "mac-settings-\(pane.rawValue).png", environment: "FST_SETTINGS_RENDER_OUT")
    assertRendersContent(host, image: image)
    let ids = nativeHostedAccessibility(host).identifiers
    for (other, otherIds) in paneIdentifiers where other != pane {
        for id in otherIds {
            #expect(!ids.contains(id), "\(pane) pane shows \(other)'s \(id)")
        }
    }
}

/// The Guides and Service panes show their sections and no other pane's settings.
@MainActor
@Test func macSettingsGuidesAndServicePanesShowTheirSections() async throws {
    for (pane, title) in [(SettingsPane.guides, "First Run Guides"), (.service, ServiceInfoText.title)] {
        let (host, window) = paneHost(pane)
        defer { window.orderOut(nil) }
        let image = try await nativeHostedSettle(host, untilText: [title])
        // Before its first read the Service pane shows only the state row (web parity, #22),
        // so its glyph ink on the tall canvas sits under the default floor.
        assertRendersContent(
            host, image: image, minimumInkFraction: pane == .service ? 0.001 : 0.002,
            containing: [title], notContaining: ["Show Instruments"]
        )
    }
}

/// In the Mac Settings window a single-choice setting is a pop-up button showing the
/// current choice, not the inline accordion.
@MainActor
@Test func macSettingsChoiceRowIsAPopUpButton() async throws {
    let size = CGSize(width: 640, height: 120)
    var mode = PathDisplayMode.text
    let binding = Binding(get: { mode }, set: { mode = $0 })
    let host = nativeHostedView(
        SettingsChoiceRow(
            title: "CHOpt Path Default View", detail: "Choose a view.",
            options: PathDisplayMode.allCases, label: \.label, selection: binding,
            identifier: "fst.settings.path-default-view"
        )
        .environment(\.settingsChoicesUsePopUpButtons, true)
        .padding(16)
        .frame(width: size.width, height: size.height)
        .preferredColorScheme(.dark),
        size: size
    )
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["Text"])
    // The accordion speaks "Text, Collapsed"; the pop-up button only its choice.
    assertRendersContent(host, image: image, containing: ["Text"], notContaining: ["Collapsed", "Expanded"])
}

@MainActor
private func allViews(in view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap(allViews)
}

@MainActor
@Test func macConfirmableToggleSpaceRequestsConfirmationWithoutMovingKnob() async throws {
    var isOn = true
    var requests = 0
    let size = CGSize(width: 640, height: 96)
    let host = nativeHostedView(
        ConfirmableSettingsToggle(
            title: "Album Art Sync",
            detail: "Keep album art on this device.",
            isOn: Binding(get: { isOn }, set: { isOn = $0 }),
            confirmOff: true,
            onRequestOff: { requests += 1 }
        )
        .accessibilityIdentifier("fst.settings.sync")
        .padding(16)
        .frame(width: size.width, height: size.height)
        .preferredColorScheme(.dark),
        size: size
    )
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }
    _ = try await nativeHostedSettle(host, untilText: ["Album Art Sync"])
    let control = try #require(
        allViews(in: host).compactMap { $0 as? NSSwitch }.first
    )
    #expect(window.makeFirstResponder(control))

    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let event = try #require(NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: 49
        ))
        window.sendEvent(event)
    }
    try await Task.sleep(for: .milliseconds(20))

    #expect(requests == 1)
    #expect(isOn)
    #expect(control.state == .on)
}
#endif
