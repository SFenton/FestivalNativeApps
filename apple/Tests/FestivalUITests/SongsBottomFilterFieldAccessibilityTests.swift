#if os(macOS)
import AppKit
import Testing
@testable import FestivalUI

// MARK: - iPhone Duo bottom Filter Songs field (issue #333, backfilled by #474)

/// Accessibility of the Songs Filter field #333 moved to the bottom of the page on iPhone
/// Duo (`BottomSearchField`, the shared ``GlobalSearchField`` on its floating surface),
/// rendered as `SongsScreen` places it: a bottom safe-area inset under the list, in the
/// Duo layout, on the right page across a book-pose fold.
///
/// - Name, role, state: one text field named "Filter Songs" with the field's identifier;
///   with text, one "Clear Search" button that empties it when pressed (AXPress, the
///   keyboard and switch path), and none while empty.
/// - Reading order: the field reads after the rows drawn above it (visual order, top to
///   bottom), then its Clear button; the decorative magnifying glass is not an element.
/// - Target size: the Clear button is at least 44 × 44 pt (HIG Accessibility: iOS/iPadOS
///   default control size 44×44 pt), on the field's line, inside the page.
///
/// In macOS hosting the field's accessibility frame is its text line, not the capsule;
/// the capsule's tap-to-focus target and text scaling (macOS hosting has no Dynamic
/// Type) are checked on the simulator by the journey.
///
/// Reduce Transparency and Increase Contrast are `BottomSearchFieldSurfaceRenderTests`;
/// the production chrome (folded Duo window, default and AX5, system audit) is the
/// `SongsBottomFilterFieldJourneyTests` simulator journey.
@MainActor
@Suite(.serialized)
struct SongsBottomFilterFieldAccessibilityTests {
    static let fieldID = "fst.songs.filter-field"
    static let clearID = "fst.songs.filter-clear"
    /// iPhone Duo inner display, landscape, beside the vertical bar.
    static let size = CGSize(width: 867, height: 669)
    /// A 24 pt book-pose fold through the middle of the 951 pt window.
    static let fold = CGRect(x: 463.5, y: 0, width: 24, height: 669)

    /// The page: rows above the field, the field in the bottom safe-area inset.

    /// A hosted page and its window.

    /// Host the page in the Duo inner landscape layout and wait for the field.
    ///
    /// - Parameters:
    ///   - text: The field's starting text.
    ///   - bookPose: Whether a book-pose fold divides the page.
    ///   - typeSize: The Dynamic Type size.
    /// - Returns: The hosted page, field laid out.

    /// The elements VoiceOver reaches, in order, with a printable form for failures.

    // MARK: Name, role, order, size

    /// Empty: one named text field after the rows, below them, with no Clear button and
    /// no element for the decorative glass.

    /// With text: Clear Search follows the field, is a 44 pt button and empties it.
}
#endif

#if os(iOS)
import FestivalCore
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit Songs bottom filter column", .serialized)
struct SongsBottomFilterFieldUIKitAccessibilityTests {
    @Test("Quick Links joins the ordered bottom actions only while available")
    func quickLinksActions() throws {
        let actions = UKSongsFilterActions()
        actions.setControlHeight(48)
        let two = UKSongsFilterActions.minimumBookWidth(controlHeight: 48, buttonCount: 2)
        let three = UKSongsFilterActions.minimumBookWidth(controlHeight: 48, buttonCount: 3)
        #expect(three > two)
        #expect(three == PageToolMetrics.iconRowWidth(count: 3, height: 48))
        let labelledTwo = actions.labelledWidth(canFilter: true)
        let labelledThree = actions.labelledWidth(canFilter: true, hasQuickLinks: true)
        #expect(labelledThree > labelledTwo)
        #expect(actions.labelledWidth(canFilter: false, hasQuickLinks: true) < labelledThree)

        actions.update(
            showLabels: true, canFilter: true, sortValue: "Title, ascending",
            filterValue: "No filters", sortActive: false, filterActive: false,
            hasQuickLinks: true, quickLinksValue: "Lead"
        )
        let elements = actions.orderedAccessibilityElements
        #expect(elements.map(\.accessibilityIdentifier) == [
            "fst.songs.sort", "fst.songs.filter", "fst.quick-links.open",
        ])
        let quick = try #require(elements.last as? UIButton)
        #expect(quick.accessibilityLabel == "Quick Links")
        #expect(quick.accessibilityValue == "Lead")
        #expect(quick.accessibilityHint == "Jumps to a section of this page")
        #expect(quick.accessibilityTraits.contains(.button))
        #expect(quick.configuration?.title == "Quick Links")

        actions.update(
            showLabels: false, canFilter: true, sortValue: "Title, ascending",
            filterValue: "No filters", sortActive: false, filterActive: false,
            hasQuickLinks: true, quickLinksValue: "Lead"
        )
        #expect(quick.configuration?.title == nil)
        #expect(quick.accessibilityLabel == "Quick Links")
        actions.update(
            showLabels: false, canFilter: false, sortValue: "Title, ascending",
            filterValue: "No filters", sortActive: false, filterActive: false
        )
        #expect(actions.orderedAccessibilityElements.map(\.accessibilityIdentifier) == ["fst.songs.sort"])
    }

    @Test("The field actions end where a scrubber-reserved song card ends")
    func actionsFollowTheContentColumn() {
        let layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678),
            widthClass: .compact,
            verticalBarEdge: .trailing,
            hinge: .closed
        ))
        let owner = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        window.rootViewController = owner
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let field = UKBottomSearchField(
            prompt: "Filter Songs",
            label: "Filter Songs",
            identifier: "fst.test.songs.filter-field",
            clearIdentifier: "fst.test.songs.filter-clear"
        )
        field.contentColumn = ContentColumnInsets(leading: 16, trailing: 30.7)
        field.install(in: owner, layout: { layout })
        let actions = UKSongsFilterActions()
        actions.setControlHeight(48)
        actions.update(
            showLabels: false,
            canFilter: true,
            sortValue: "Title, ascending",
            filterValue: "No filters",
            sortActive: false,
            filterActive: false
        )
        field.trailingActionWidth = actions.intrinsicContentSize.width
        actions.install(
            beside: field,
            in: owner.view,
            split: false,
            column: field.contentColumn
        )
        owner.view.layoutIfNeeded()

        let safe = owner.view.convert(
            owner.view.safeAreaLayoutGuide.layoutFrame,
            to: window
        )
        let rowEnd = actions.convert(actions.bounds, to: window).maxX
        #expect(abs(rowEnd - (safe.maxX - field.contentColumn.trailing)) <= 0.5)
        #expect(actions.bounds.height >= 44)
        #expect(actions.orderedAccessibilityElements.map(\.accessibilityIdentifier) == [
            "fst.songs.sort",
            "fst.songs.filter",
        ])

        field.contentColumn = .standard
        actions.install(
            beside: field,
            in: owner.view,
            split: false,
            column: .standard
        )
        owner.view.layoutIfNeeded()
        let compactEnd = actions.convert(actions.bounds, to: window).maxX
        #expect(abs(compactEnd - (safe.maxX - 16)) <= 0.5)
        #expect(compactEnd > rowEnd)
    }
}
#endif
