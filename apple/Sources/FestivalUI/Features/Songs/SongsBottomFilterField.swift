import Foundation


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
