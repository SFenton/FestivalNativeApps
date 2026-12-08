import SwiftUI

// MARK: - Policy

/// Where the Songs "Filter Songs" field sits on each device (issue #333).
///
/// Slab iPhone and iPhone Duo use the bottom field within thumb reach. iPad and Mac keep
/// the inline `.searchable` field pinned under the title
/// (`page-tools-and-nav-chrome` R2/R31/R42). Across a
/// book-pose fold it lies on the trailing page, clear of the fold; a flat display keeps
/// the full width (issue #349): the shared ``BottomSearchField`` and
/// ``BottomSearchFieldPlacement``.
enum SongsFilterFieldPlacement: Equatable {
    /// The system `.searchable` field: the navigation-bar drawer under the title on
    /// iOS, the toolbar on the Mac (``SongsScreen/filterFieldPlacement``).
    case system
    /// The page's own field in its bottom safe area (iPhone Duo).
    case bottom

    /// The placement for a device pose.
    ///
    /// - Parameter pose: The window's ``DeviceLayout/pose``; only iPhone Duo reports
    ///   anything but `.standard`.
    /// - Returns: `.bottom` on iPhone Duo, else `.system`.
    nonisolated static func resolve(pose: DeviceLayout.Pose) -> SongsFilterFieldPlacement {
        pose == .standard ? .system : .bottom
    }

    /// The placement for a UIKit window.
    ///
    /// - Parameters:
    ///   - pose: The window's ``DeviceLayout/pose``.
    ///   - slabPhone: The window is a slab iPhone (``SlabPhoneChrome``).
    /// - Returns: `.bottom` on slab iPhone and iPhone Duo, otherwise `.system`.
    nonisolated static func resolve(
        pose: DeviceLayout.Pose, slabPhone: Bool
    ) -> SongsFilterFieldPlacement {
        slabPhone ? .bottom : resolve(pose: pose)
    }
}

// MARK: - Modifiers

/// The system `.searchable` Filter Songs field, left off where the page shows its own
/// bottom field (iPhone Duo, issue #333).
///
/// On iOS the drawer field is Liquid Glass at every scroll position, with the opaque
/// fallback under Reduce Transparency or Increase Contrast (issue #559), and keeps its
/// capsule while Song Detail is pushed or popped (``SearchDrawerTransitionFill``, issue
/// #544).
struct SongsSystemFilterField: ViewModifier {
    @Binding var text: String
    /// Whether this window uses the system field (``SongsFilterFieldPlacement/system``).
    let enabled: Bool
    /// The Songs List's scroll view, used to tell whether rows are under the bar.
    let listNudger: ListScrollNudger
    private var glassSettings = FestivalGlassSettings()

    init(text: Binding<String>, enabled: Bool, listNudger: ListScrollNudger) {
        _text = text
        self.enabled = enabled
        self.listNudger = listNudger
    }

    func body(content: Content) -> some View {
        if enabled {
            content.searchable(
                text: $text, placement: SongsScreen.filterFieldPlacement,
                prompt: Text("Filter Songs")
            )
            #if os(iOS)
            .modifier(SearchDrawerTransitionFill(backing: glassSettings.searchFieldBacking) { [listNudger] in
                SearchDrawerTransitionFill.isContentUnderBar(listNudger.scrollView)
            })
            #endif
        } else {
            content
        }
    }
}
