#if os(iOS)
import UIKit

/// A page that focuses the window's decorative backdrop on one song.
@MainActor
protocol UKBackgroundProviding: UIViewController {
    /// The song art to show while this page is visible.
    var ukBackgroundMode: ArtworkBackgroundMode { get }
}

extension UIViewController {
    /// Re-resolves the window backdrop after a providing page's art changes.
    func ukBackgroundModeDidChange() {
        ukShell?.refreshBackground()
    }
}

/// Pure policy for choosing the backdrop from visible pages, front first.
@MainActor
enum UKBackgroundPolicy {
    /// Resolves the first focused song cover, or the carousel when no song page is visible.
    ///
    /// - Parameter pages: Visible controllers in visual priority order.
    /// - Returns: The artwork mode the window should show.
    static func mode(for pages: [UIViewController]) -> ArtworkBackgroundMode {
        pages.lazy
            .compactMap { ($0 as? UKBackgroundProviding)?.ukBackgroundMode }
            .first ?? .carousel
    }
}
#endif
