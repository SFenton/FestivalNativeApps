#if os(iOS)
import UIKit

/// A page that positions cards on a column narrower than the standard page gutters.
@MainActor
protocol UKContentColumnProviding: AnyObject {
    /// The page's card insets from its safe-area layout frame.
    var ukContentColumn: ContentColumnInsets { get }
}

extension UIViewController {
    /// The front page's content column, defaulting to the standard 16-point gutters.
    var ukResolvedContentColumn: ContentColumnInsets {
        (self as? UKContentColumnProviding)?.ukContentColumn ?? .standard
    }
}
#endif
