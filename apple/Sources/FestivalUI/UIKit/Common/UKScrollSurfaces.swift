#if os(iOS)
import UIKit

// MARK: - Scroll indicator policy

/// The app's one scroll-indicator rule: no app-owned UIKit scroll surface shows
/// a scroll indicator on either axis.
@MainActor
enum UKScrollIndicators {
    /// Whether app scroll surfaces show indicators. Change only here.
    static let shown = false
}

extension UIScrollView {
    /// Applies ``UKScrollIndicators`` to both axes. The app scroll bases call this
    /// during initialization; package-owned surfaces call it at adoption.
    func ukApplyScrollIndicatorPolicy() {
        showsVerticalScrollIndicator = UKScrollIndicators.shown
        showsHorizontalScrollIndicator = UKScrollIndicators.shown
    }
}

// MARK: - App scroll bases

/// The base for every app-owned `UIScrollView`.
@MainActor
class UKScrollView: UIScrollView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        ukApplyScrollIndicatorPolicy()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        ukApplyScrollIndicatorPolicy()
    }
}

/// The base for every app-owned `UICollectionView`.
@MainActor
class UKCollectionView: UICollectionView {
    override init(frame: CGRect, collectionViewLayout layout: UICollectionViewLayout) {
        super.init(frame: frame, collectionViewLayout: layout)
        ukApplyScrollIndicatorPolicy()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        ukApplyScrollIndicatorPolicy()
    }
}

/// The base for every app-owned `UITextView`, scrolling or not.
@MainActor
class UKTextView: UITextView {
    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        ukApplyScrollIndicatorPolicy()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        ukApplyScrollIndicatorPolicy()
    }
}
#endif
