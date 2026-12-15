import SwiftUI

// MARK: - Policy

/// Where the Songs "Filter Songs" field sits on each device (issue #333).
///
/// Slab iPhone, compact/regular iPad, Mac, and iPhone Duo unfolded portrait (horizontal
/// bottom tab bar) keep the top system field (`UKSongsTopFilterRow` on top-row windows,
/// inline `.searchable` elsewhere). iPhone Duo vertical-bar poses (folded, unfolded
/// landscape, book pose) use the page's bottom field within thumb reach
/// (`page-tools-and-nav-chrome` R2/R31/R42). Across a book-pose fold it lies on the
/// trailing page, clear of the fold; a flat display keeps the full width (issue #349):
/// the shared ``BottomSearchField`` and ``BottomSearchFieldPlacement``.
enum SongsFilterFieldPlacement: Equatable {
    /// The system `.searchable` field or top filter row (`UKSongsTopFilterRow`) under the
    /// navigation bar on iOS, or the toolbar on the Mac (``SongsScreen/filterFieldPlacement``).
    case system
    /// The page's own field in its bottom safe area (iPhone Duo vertical-bar poses).
    case bottom

    /// The placement for a device pose and section chrome.
    ///
    /// - Parameters:
    ///   - pose: The window's ``DeviceLayout/pose``; only iPhone Duo reports anything but
    ///     `.standard`.
    ///   - chrome: The window's ``DeviceLayout/sectionChrome``; only vertical-bar Duo poses
    ///     use the bottom field, while unfolded portrait's horizontal tab bar matches slab
    ///     iPhone's top row.
    /// - Returns: `.bottom` on iPhone Duo vertical-bar poses, else `.system`.
    nonisolated static func resolve(
        pose: DeviceLayout.Pose,
        chrome: DeviceLayout.SectionChrome
    ) -> SongsFilterFieldPlacement {
        guard pose != .standard else { return .system }
        return chrome.isVerticalBar ? .bottom : .system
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
