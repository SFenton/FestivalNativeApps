import FestivalDesign

// MARK: - Sheet style

/// Detent presets shared by every Festival modal.
public enum FestivalSheetSize: Sendable {
    /// Short pickers and confirmations: opens at large (operator, 2026-09-28: sheets
    /// opened only halfway), and can still be dragged down to medium.
    case compact
    /// Search, filters and forms that need the full height.
    case large
}

/// Width sizing for a sheet across size classes (see `.agents/design/apple/duo.md`).
///
/// This is independent of ``FestivalSheetSize``'s *height* detents: sizing picks a system
/// `presentationSizing` (iOS/macOS 18+) so Duo unfolded and iPad don't stretch a short,
/// standalone task edge-to-edge like Mail's compose sheet does on iPad.
public enum FestivalSheetSizing: Sendable {
    /// A fixed, centered "form" card at regular width (Duo unfolded, iPad) — the system's
    /// own compact-width sheet elsewhere. The default for short tasks: pickers, filters,
    /// sort, notifications, search.
    case automatic
    /// Full-bleed "page" sizing at every width, for content that benefits from using all
    /// of it regardless of size class (e.g. the zoomable Paths image/text viewer).
    case page
    /// Page sizing at regular width on iPad and the iPhone Duo inner display, ``automatic``
    /// on the Mac and at compact width: for a compose-style form that opens a pane beside
    /// itself (the feedback form's photo library, #373). A presented sheet keeps the size it
    /// opened with, so the room for the pane has to be there from the start.
    case regularPage
}

/// System glass on 26+, frosted navy before it, opaque navy for accessibility overrides.
/// Constants of the sheet background, shared with the UIKit port's `UKSheet`.
enum FestivalSheetBackground {
    /// Opacity of the `cardBackground` tint over the ultra-thin material before iOS 26.
    static let frostedTintOpacity = 0.62
}

// MARK: - Sheet actions

/// Colours for text actions inside Festival sheets.
public enum FestivalSheetActionColor {
    /// Reset / Clear actions: red, as the operator asked for every filter and sort sheet,
    /// but light enough (#FF8C88) to keep 4.5:1 contrast on the sheet surface in every
    /// mode (`BrandTokens.statusRed` is a fill colour and fails as text). #FF6B66 rendered
    /// 4.33:1 under Increase Contrast, where the button platter is lighter (iPad audit,
    /// Lane A11Y3); #FF8C88 gives about 5.4:1 there.
    public static let destructive = BrandColor(red: 1.0, green: 140.0 / 255, blue: 136.0 / 255)
}
