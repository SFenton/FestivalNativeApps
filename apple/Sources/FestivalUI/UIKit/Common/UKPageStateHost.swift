#if os(iOS)
import UIKit

// MARK: - Page state host

/// Canonical slot host for UIKit pages and sheet panes with native navigation chrome.
///
/// `content` is allowed to fill the edge-to-edge frame because a scroll view may extend
/// beneath transparent navigation chrome. Non-scrolling `banner` and `state` views are
/// always constrained to ``safeAreaLayoutGuide`` so service text can never render behind
/// a sheet or page navigation bar.
@MainActor
final class UKPageStateHost: UIView {
    /// Full-bleed scroll/content slot, or `nil` when no content is installed.
    private(set) var contentView: UIView?
    /// Optional non-scrolling notice pinned inside the page safe area.
    private(set) var bannerView: UIView?
    /// Loading, empty or failure state pinned inside the page safe area.
    private(set) var stateView: UIView?
    private var stateTop: NSLayoutConstraint?

    /// Create an empty three-slot host.
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Replace the full-bleed content slot.
    ///
    /// - Parameter view: Content to install, usually a native scroll view; `nil` removes it.
    func setContent(_ view: UIView?) {
        contentView?.removeFromSuperview()
        contentView = view
        guard let view else { return }
        view.translatesAutoresizingMaskIntoConstraints = false
        insertSubview(view, at: 0)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// Replace the safe-area-pinned non-scrolling banner slot.
    ///
    /// - Parameter view: Banner to install; `nil` removes it.
    func setBanner(_ view: UIView?) {
        bannerView?.removeFromSuperview()
        bannerView = view
        guard let view else {
            refreshStateTop()
            return
        }
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        let safe = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            view.topAnchor.constraint(equalTo: safe.topAnchor),
        ])
        refreshStateTop()
    }

    /// Replace the safe-area-pinned outcome state.
    ///
    /// - Parameter view: Loading, empty or service-status view; `nil` removes it.
    func setState(_ view: UIView?) {
        stateView?.removeFromSuperview()
        stateView = view
        guard let view else {
            stateTop = nil
            return
        }
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        let safe = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
        refreshStateTop()
    }

    /// Re-anchor a state below the banner, or directly below the safe-area top.
    private func refreshStateTop() {
        stateTop?.isActive = false
        guard let stateView else {
            stateTop = nil
            return
        }
        stateTop = bannerView == nil
            ? stateView.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor)
            : stateView.topAnchor.constraint(equalTo: bannerView!.bottomAnchor)
        stateTop?.isActive = true
    }
}
#endif
