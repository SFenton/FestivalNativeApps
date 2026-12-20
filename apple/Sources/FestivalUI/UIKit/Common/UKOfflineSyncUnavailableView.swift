#if os(iOS)
import FestivalCore
import UIKit

/// The shared offline outcome configured directly from the canonical UIKit status.
@MainActor
final class UKOfflineSyncUnavailableView: UIView {
    enum Placement { case page, inline }
    private var status: UKServiceStatusView?
    var hingeProvider: (() -> CGRect?)? {
        get { status?.hingeProvider }
        set { status?.hingeProvider = newValue }
    }
    init(_ availability: OfflineSyncAvailability, placement: Placement = .page, navigator: (any UKNavigating)? = nil) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let issue = ServiceIssue.offlineUnavailable(.sync(availability))
        let view: UIView
        switch placement {
        case .page:
            let page = UKServiceStatusView(issue, title: availability.title, retry: {}, navigator: navigator)
            let host = UKPageStateHost()
            host.setState(page)
            status = page
            view = host
        case .inline:
            view = UKServiceStatusInlineView(issue, scope: availability.surface.rawValue, retry: {}, navigator: navigator)
        }
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor), view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
#endif
