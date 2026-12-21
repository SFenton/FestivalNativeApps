import CoreGraphics

// MARK: - Bottom chrome spacing

/// The shared occlusion boundary and breathing room for UIKit bottom chrome.
enum BottomChromeSpacing {
    /// Gap from the last scrolling content to the bottom row, tab bar, or safe area.
    nonisolated static let pageEndGap: CGFloat = 16
    /// Gap from a board's bottom-most chrome element to a shell bottom-row control.
    nonisolated static let pagerToBottomRowGap: CGFloat = 8
    /// Padding below a board's last chrome element when no shell bottom row sits below it.
    nonisolated static let pagerBottomPadding: CGFloat = 8
    /// Gap between a board pager and its optional offline-boundary footnote.
    nonisolated static let pagerToOfflineFootnoteGap: CGFloat = 4

    /// The window-coordinate top of controls centered on the vertical rail Search button.
    ///
    /// - Parameters:
    ///   - windowBottom: The window's bottom edge.
    ///   - controlHeight: The bottom-row controls' height.
    ///   - railSearchButtonBottomInset: Distance from the window bottom to Search's bottom.
    ///   - railSearchButtonSize: The vertical rail Search button's diameter.
    /// - Returns: The controls' visual top edge.
    nonisolated static func railRowControlTop(
        windowBottom: CGFloat, controlHeight: CGFloat,
        railSearchButtonBottomInset: CGFloat = BottomSearchFieldPlacement.railSearchButtonBottomInset,
        railSearchButtonSize: CGFloat = BottomSearchFieldPlacement.railSearchButtonSize
    ) -> CGFloat {
        windowBottom - verticalBarControlTopDistanceFromWindowBottom(
            controlHeight: controlHeight, railSearchButtonBottomInset: railSearchButtonBottomInset,
            railSearchButtonSize: railSearchButtonSize
        )
    }

    /// Distance from the window bottom to the visual top of vertically centered controls.
    ///
    /// - Parameters:
    ///   - controlHeight: The bottom-row controls' height.
    ///   - railSearchButtonBottomInset: Distance from the window bottom to Search's bottom.
    ///   - railSearchButtonSize: The vertical rail Search button's diameter.
    /// - Returns: The nonnegative distance to the controls' top.
    nonisolated static func verticalBarControlTopDistanceFromWindowBottom(
        controlHeight: CGFloat,
        railSearchButtonBottomInset: CGFloat = BottomSearchFieldPlacement.railSearchButtonBottomInset,
        railSearchButtonSize: CGFloat = BottomSearchFieldPlacement.railSearchButtonSize
    ) -> CGFloat {
        max(0, railSearchButtonBottomInset) + max(0, railSearchButtonSize) / 2 + max(0, controlHeight) / 2
    }

    /// The shell's additional safe-area inset, without baking breathing room into occlusion.
    ///
    /// - Parameters:
    ///   - hasBottomTools: Whether visible bottom-row tools are active.
    ///   - isVerticalBar: Whether the window has the Duo vertical rail.
    ///   - controlHeight: The bottom-row controls' height.
    ///   - baseSafeAreaBottom: The root view's own bottom safe-area inset.
    ///   - railSearchButtonBottomInset: Distance from the window bottom to Search's bottom.
    ///   - railSearchButtonSize: The vertical rail Search button's diameter.
    ///   - rowBottomOuterPadding: Padding under controls anchored above the safe area.
    /// - Returns: The nonnegative additional bottom inset in whole points.
    nonisolated static func shellBottomReserve(
        hasBottomTools: Bool, isVerticalBar: Bool, controlHeight: CGFloat, baseSafeAreaBottom: CGFloat,
        railSearchButtonBottomInset: CGFloat = BottomSearchFieldPlacement.railSearchButtonBottomInset,
        railSearchButtonSize: CGFloat = BottomSearchFieldPlacement.railSearchButtonSize,
        rowBottomOuterPadding: CGFloat = FloatingPageToolsFit.verticalPadding
    ) -> CGFloat {
        guard hasBottomTools, controlHeight > 0 else { return 0 }
        let safeBottom = max(0, baseSafeAreaBottom)
        if isVerticalBar {
            let controlTopFromBottom = verticalBarControlTopDistanceFromWindowBottom(
                controlHeight: controlHeight, railSearchButtonBottomInset: railSearchButtonBottomInset,
                railSearchButtonSize: railSearchButtonSize
            )
            return max(0, controlTopFromBottom - safeBottom).rounded(.up)
        }
        return (max(0, rowBottomOuterPadding) + controlHeight).rounded(.up)
    }

    /// Additional list inset after the section's own trailing space.
    ///
    /// - Parameter existingBottomInset: The list section's existing bottom padding.
    /// - Returns: Additional nonnegative inset to reach ``pageEndGap``.
    nonisolated static func trailingScrollInset(existingBottomInset: CGFloat) -> CGFloat {
        max(0, pageEndGap - max(0, existingBottomInset))
    }

    /// Bottom inset that preserves the page-end gap above a live bottom search field.
    ///
    /// - Parameters:
    ///   - containerMaxY: The host page's bottom edge.
    ///   - fieldMinY: The field's top in the host page's coordinates.
    ///   - fieldHeight: The field's laid-out height.
    ///   - safeAreaBottom: The host page's bottom safe-area inset.
    ///   - existingBottomInset: The list section's own bottom padding.
    /// - Returns: The additional inset, or zero before layout.
    nonisolated static func bottomFieldScrollInset(
        containerMaxY: CGFloat, fieldMinY: CGFloat, fieldHeight: CGFloat, safeAreaBottom: CGFloat,
        existingBottomInset: CGFloat = 0
    ) -> CGFloat {
        BottomSearchFieldPlacement.scrollBottomInset(
            containerMaxY: containerMaxY, fieldMinY: fieldMinY, fieldHeight: fieldHeight,
            safeAreaBottom: safeAreaBottom, clearance: trailingScrollInset(existingBottomInset: existingBottomInset)
        )
    }

    /// Padding below a board's bottom-most chrome slot.
    ///
    /// - Parameter hasShellBottomRow: Whether the shell's bottom row sits below the board.
    /// - Returns: The slot's bottom padding.
    nonisolated static func boardPagerBottomPadding(hasShellBottomRow: Bool) -> CGFloat {
        hasShellBottomRow ? pagerToBottomRowGap : pagerBottomPadding
    }
}
