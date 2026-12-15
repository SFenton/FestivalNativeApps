import Foundation

// MARK: - Layout parity snapshot

/// A compact, Codable description of one visible UIKit page's window and rendered columns.
struct UKLayoutParitySnapshot: Codable, Equatable {
    // MARK: Window

    /// Window-level geometry and classification for the measured page.
    struct Window: Codable, Equatable {
        /// Window width in points.
        var width: Double
        /// Window height in points.
        var height: Double
        /// `portrait` or `landscape`.
        var orientation: String
        /// Current page-relevant horizontal size class.
        var widthClass: String
        /// Current page-relevant vertical size class.
        var heightClass: String
        /// Standard, folded, unfolded or partially folded device pose.
        var pose: String
        /// Tab bar, vertical bar or sidebar shell.
        var sectionChrome: String

        /// Captures the values that select the shared layout policy.
        ///
        /// - Parameter layout: The window's current device layout.
        init(layout: DeviceLayout) {
            width = Double(layout.size.width)
            height = Double(layout.size.height)
            orientation = String(describing: layout.orientation)
            widthClass = String(describing: layout.widthClass)
            heightClass = String(describing: layout.heightClass)
            pose = String(describing: layout.pose)
            switch layout.sectionChrome {
            case .tabBar: sectionChrome = "tabBar"
            case let .verticalBar(edge): sectionChrome = "verticalBar(\(edge))"
            case .sidebar: sectionChrome = "sidebar"
            }
        }
    }

    // MARK: Split

    /// Current on-demand split geometry, with zero values when the page is full-width.
    struct Split: Codable, Equatable {
        /// Whether a real side-by-side split is visible.
        var isSplit: Bool
        /// Leading pane width in points.
        var leadingWidth: Double
        /// Trailing pane width in points.
        var trailingWidth: Double
        /// Divider centre in window coordinates.
        var dividerMidX: Double
        /// Whether the divider follows the active hinge.
        var isHinge: Bool
    }

    /// The visible page's safe-area frame in window coordinates.
    struct SafeArea: Codable, Equatable {
        var minX: Double
        var maxX: Double
    }

    // MARK: Grid

    /// Geometry of one rendered paired grid.
    struct PairedGridMetrics: Codable, Equatable {
        /// Actual rendered columns.
        var columnCount: Int
        /// Width of each column in order.
        var columnWidths: [Double]
        /// Gutter or fold clearance between columns.
        var gap: Double
        /// Grid container width in points.
        var containerWidth: Double
    }

    /// Window geometry and classification.
    var window: Window
    /// Selected root section.
    var section: String
    /// Front view-controller type or route name.
    var page: String
    /// Visible split geometry.
    var split: Split
    /// Horizontal safe-area bounds of the measured page.
    var safeArea: SafeArea
    /// Shared policy's window-wide column count.
    var wideColumnsCount: Int
    /// The page's actual rendered column count.
    var activeColumns: Int
    /// Identifiers of elements that span the page width.
    var fullWidthElementIDs: [String]
    /// Every mounted paired grid's measured geometry.
    var pairedGridMetrics: [PairedGridMetrics]
    /// Accessibility identifiers of the front page's tools.
    var pageToolIDs: [String]
}

/// One page's contribution to ``UKLayoutParitySnapshot``.
struct UKLayoutParityReport: Equatable {
    /// Actual rendered columns.
    var activeColumns: Int
    /// Full-width element identifiers.
    var fullWidthElementIDs: [String] = []
    /// Rendered paired-grid geometry.
    var pairedGridMetrics: [UKLayoutParitySnapshot.PairedGridMetrics] = []
}
