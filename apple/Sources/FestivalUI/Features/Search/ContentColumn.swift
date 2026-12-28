import SwiftUI

/// A page's content column, expressed as leading and trailing distances from its
/// safe-area frame.
struct ContentColumnInsets: Equatable, Sendable {
    var leading: CGFloat
    var trailing: CGFloat

    /// The standard 16-point page gutter.
    static let standard = ContentColumnInsets(
        leading: BottomSearchFieldPlacement.margin,
        trailing: BottomSearchFieldPlacement.margin
    )

    /// Trims a safe frame so margin-based placement lands on this column's edges.
    ///
    /// - Parameters:
    ///   - safeFrame: The page's safe-area frame in window points.
    ///   - layoutDirection: The page's reading direction.
    /// - Returns: A frame whose standard margins resolve to this column.
    func container(_ safeFrame: CGRect, layoutDirection: LayoutDirection) -> CGRect {
        let leadingExcess = max(0, leading - BottomSearchFieldPlacement.margin)
        let trailingExcess = max(0, trailing - BottomSearchFieldPlacement.margin)
        let left = layoutDirection == .leftToRight ? leadingExcess : trailingExcess
        let right = layoutDirection == .leftToRight ? trailingExcess : leadingExcess
        return CGRect(
            x: safeFrame.minX + left,
            y: safeFrame.minY,
            width: max(0, safeFrame.width - left - right),
            height: safeFrame.height
        )
    }

    /// Expands placement padding measured in the trimmed container back to safe-area
    /// coordinates. An inset under the standard margin (a sheet beside the folded Duo rail,
    /// whose safe area already supplies the gutter) moves that edge out to the column.
    ///
    /// - Parameter padding: Padding calculated from ``container(_:layoutDirection:)``.
    /// - Returns: Leading and trailing insets measured from the page's safe area.
    func safeAreaPadding(
        from padding: (leading: CGFloat, trailing: CGFloat)
    ) -> (leading: CGFloat, trailing: CGFloat) {
        (
            leading: max(0, padding.leading + leading - BottomSearchFieldPlacement.margin),
            trailing: max(0, padding.trailing + trailing - BottomSearchFieldPlacement.margin)
        )
    }
}
