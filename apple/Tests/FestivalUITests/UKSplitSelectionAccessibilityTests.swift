#if os(iOS)
import FestivalCore
import Foundation
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalUI

@MainActor
@Suite("UIKit split selection accessibility")
struct UKSplitSelectionAccessibilityTests {
    @Test("Settings keeps Selected without drawing an open-row marker")
    func settingsSelectionIsProgrammaticOnly() {
        let row = UKSettingsLinkRow(
            title: "Accessibility",
            subtitle: "Open display and motion options.",
            label: "Accessibility",
            identifier: "fst.settings.accessibility"
        ) {}

        row.isOpen = true

        #expect(row.accessibilityTraits.contains(.selected))
        #expect(row.subviews.count == 1, "Only the row's content stack should be present")
        #expect(row.backgroundColor == nil || row.backgroundColor == .clear)

        row.isOpen = false
        #expect(!row.accessibilityTraits.contains(.selected))
    }

    @Test("Shared split binding keeps state without adding a visual view")
    func sharedSelectionIsProgrammaticOnly() {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let shell = UKShellState()
        shell.selectedSection = .settings
        shell.splitSelection = .settingsTopic(.accessibility)
        var context = UKContext(session: session)
        context.section = .settings
        context.shell = shell
        let control = UIControl()
        let observation = UKSplitSelection.bind(control, to: .settingsTopic(.accessibility), in: context)

        withExtendedLifetime(observation) {
            #expect(control.isSelected)
            #expect(control.accessibilityTraits.contains(.selected))
            #expect(control.subviews.isEmpty)
            #expect(control.backgroundColor == nil || control.backgroundColor == .clear)
        }
    }
}
#endif
