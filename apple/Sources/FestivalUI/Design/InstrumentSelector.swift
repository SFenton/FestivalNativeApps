import CoreGraphics
import FestivalCore
import FestivalDesign

// MARK: - InstrumentSelector

/// The web's reusable `InstrumentSelector` (`components/common/InstrumentSelector.tsx`): a
/// centred row of instrument circles with an optional panel that expands below it while
/// something is selected.
///
/// Every web mode is supported; the rules live in ``InstrumentSelection`` (FestivalCore):
///
/// - **Optional or required:** tapping the selected circle clears it unless `required`.
/// - **Hidden / disabled / muted** instruments: left out; drawn faint and inert; drawn
///   greyed as a conflict but still selectable.
/// - **Compact mode:** when the row cannot fit every 64 pt circle (web
///   `Layout.demoInstrumentBtn` + `Gap.md`), previous/next arrows flank one centre circle.
///   `compact` forces it on or off; nil measures the row like the web's `ResizeObserver`.
/// - **Deferred selection:** in compact mode with nothing selected, the arrows move a
///   local preview and tapping the centre commits it.
/// - **Two looks:** `.filter` (web `filterStyles`: a green disc scales in behind the
///   selected icon) and `.graph` (web `GraphCard` `selectorStyles`: unselected icons dim,
///   the selected one sits on a solid green disc).
///
/// Accessibility: each circle is a button labelled with the instrument, with the
/// Selected trait when chosen; disabled circles are not actionable; the compact arrows are
/// labelled "Previous Instrument" / "Next Instrument" (or the caller's labels).
/// The selector's metrics, non-generic so the UIKit port's `UKInstrumentSelectorView`
/// reads the same numbers.
enum InstrumentSelectorMetrics {
    /// Touch size of one instrument button.
    static let buttonSize: CGFloat = 64
    /// Edge of the instrument icon in a button.
    static let iconSize: CGFloat = 48
    /// Gap between buttons.
    static let gap: CGFloat = 12
    /// Dim level of a button for each state (`graph` look: `normal` is half).
    static func opacity(for state: InstrumentSelection.ButtonState, graphLook: Bool) -> Double {
        switch state {
        case .selected: 1
        case .disabled: 0.28
        case .muted: 0.42
        case .normal: graphLook ? 0.5 : 1
        }
    }
}
