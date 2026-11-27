#if os(iOS) && DEBUG
import UIKit

// MARK: - Temporary card blur comparison

/// The previous blurred card container, restored only by `FST_DEBUG_CARD_BLUR=1`
/// for the device comparison. Remove after that comparison is complete.
final class UKCardBlurDebugSurface: UIView {
    /// The shipping tint, kept above the temporary effect to match the old card.
    let tint = UIView()
    private let blur = UIVisualEffectView(effect: nil)

    override init(frame: CGRect) {
        super.init(frame: frame)
        blur.translatesAutoresizingMaskIntoConstraints = false
        tint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blur)
        addSubview(tint)
        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),
            tint.leadingAnchor.constraint(equalTo: leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: trailingAnchor),
            tint.topAnchor.constraint(equalTo: topAnchor),
            tint.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Sets the old ultra-thin dark effect; opaque accessibility cards keep no effect.
    ///
    /// - Parameter enabled: Whether the translucent card should draw its blur.
    func setBlurEnabled(_ enabled: Bool) {
        blur.effect = enabled ? UIBlurEffect(style: .systemUltraThinMaterialDark) : nil
    }
}
#endif
