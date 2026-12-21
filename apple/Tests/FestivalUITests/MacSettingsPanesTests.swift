#if os(macOS)
import AppKit
import Foundation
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
#endif
