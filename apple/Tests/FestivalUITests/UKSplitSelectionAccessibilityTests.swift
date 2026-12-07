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

    @Test("Settings link rows grow instead of clipping their wrapped description")
    func settingsLinkRowHugsWrappedDescription() {
        let row = UKSettingsLinkRow(
            title: "Song Row Visual Order",
            subtitle: "When filtering to a single instrument in the song list, extra metadata is displayed. "
                + "Choose the order it appears in on the bottom row.",
            label: "Song Row Visual Order",
            identifier: "fst.settings.topic.song-row-order"
        ) {}
        let fitting = row.systemLayoutSizeFitting(
            CGSize(width: 260, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )

        row.frame.size = fitting
        row.layoutIfNeeded()
        let labels = descendants(of: UILabel.self, in: row)

        #expect(fitting.height > 44)
        #expect(labels.allSatisfy {
            $0.bounds.height >= $0.intrinsicContentSize.height - 0.5
        })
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

    private func descendants<T: UIView>(of type: T.Type, in root: UIView) -> [T] {
        [root as? T].compactMap { $0 } + root.subviews.flatMap { descendants(of: type, in: $0) }
    }
}
#endif
