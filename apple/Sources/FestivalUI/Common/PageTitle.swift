import Foundation

// MARK: - Title placement

/// Where a page's navigation title sits (pure, unit-tested; issue #632).
///
/// Owner-approved iPhone variant (#632, `page-tools-and-nav-chrome`): header titles on
/// tab roots and pushed pages, pinned song titles included, are leading-aligned beside
/// the drawer button or Back chevron, like the web's `MobileHeader`. The public API is
/// the editor toolbar role (`toolbarRole(.editor)`, UIKit's `UINavigationItem.style =
/// .editor`) with an inline title, which lays the title out right after the leading
/// items (HIG Toolbars, leading zone: "Back/Forward, Show/Hide Sidebar, view title").
/// `inlineLarge` is not used: with a leading item it pushes the drawer into the `…`
/// overflow or draws a large title below the bar on pushed pages. Every window that
/// floats page tools takes this header (the iPhone Duo inner display in portrait and
/// compact iPad windows too; agent decision, issue #633); the Duo vertical bar, the
/// regular-width iPad sidebar shell and the Mac keep each page's own mode.
enum FestivalTitlePlacement: Equatable {
    /// The title sits leading in the bar's row (windows that float page tools).
    case leading
    /// The page's own mode (the system default, centred inline or large).
    case standard

    /// A page's title display mode where page tools do not float.
    enum PageMode: Equatable {
        /// The system default (a large title on a tab root).
        case automatic
        /// A centred inline title.
        case inline
        /// A large title that collapses on scroll.
        case large
    }

    /// Resolve the placement for a window.
    ///
    /// - Parameter floatsPageTools: The window floats page tools above a horizontal tab
    ///   bar (``FloatingPageToolsHost/floatsPageTools(in:)``).
    /// - Returns: ``leading`` where page tools float, else ``standard``.
    nonisolated static func resolve(floatsPageTools: Bool) -> Self {
        floatsPageTools ? .leading : .standard
    }
}

extension FestivalTitlePlacement {
    /// The display mode a page shows under this placement.
    ///
    /// - Parameter mode: The page's own mode.
    /// - Returns: ``PageMode/inline`` where titles are leading, else `mode`.
    nonisolated func displayMode(for mode: PageMode) -> PageMode {
        switch self {
        case .leading: .inline
        case .standard: mode
        }
    }

    /// Whether the page takes the editor toolbar role (the leading title row).
    nonisolated var usesEditorRole: Bool { self == .leading }

    /// The mode a ``SwiftUICore/View/festivalTitleDisplayMode(_:)`` call stands for.
    ///
    /// `festivalNavigationTitle(_:)` applies ``PageMode/automatic`` inside pages that
    /// also set an explicit mode outside it; the inner call adopts the outer explicit
    /// mode so both modifiers agree whichever one SwiftUI honours.
    ///
    /// - Parameters:
    ///   - mode: This call's mode.
    ///   - outer: The explicit mode an enclosing call set, if any.
    /// - Returns: `mode`, or `outer` when `mode` is ``PageMode/automatic``.
    nonisolated static func effectiveMode(_ mode: PageMode, outer: PageMode?) -> PageMode {
        mode == .automatic ? (outer ?? .automatic) : mode
    }
}
