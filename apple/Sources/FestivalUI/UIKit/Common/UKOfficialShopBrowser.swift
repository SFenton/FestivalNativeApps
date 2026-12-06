#if os(iOS)
import OSLog
import SafariServices
import UIKit

nonisolated(unsafe) private var shopBrowserCoverageKey: UInt8 = 0

/// Presents a validated Item Shop link over its originating page without changing its route.
@MainActor
enum UKOfficialShopBrowser {
    /// Presents the system browser with its native dismissal control.
    ///
    /// - Parameters:
    ///   - url: The official URL validated by the Shop catalogue.
    ///   - presenter: The page whose Shop action was activated.
    static func present(_ url: URL, from presenter: UIViewController) {
        let destination: URL
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["FST_UI_TEST_SHOP_BROWSER"] == "1" {
            guard let address = environment["FST_API_BASE_URL"],
                  let fixture = URL(string: address), fixture.scheme == "http",
                  fixture.host == "127.0.0.1", fixture.port != nil else {
                Logger(subsystem: "com.sfenton.festivalscoretracker", category: "Shop")
                    .error("The Shop browser journey requires an explicit loopback fixture.")
                return
            }
            destination = fixture.appendingPathComponent("__fixture__/shop-browser")
        } else {
            destination = url
        }
        #else
        destination = url
        #endif
        guard presenter.presentedViewController == nil, presenter.viewIfLoaded?.window != nil else { return }
        let browser = SFSafariViewController(url: destination)
        let coverage = UKSheetCoverageToken()
        coverage.begin()
        objc_setAssociatedObject(browser, &shopBrowserCoverageKey, coverage, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        presenter.present(browser, animated: !UKAccessibility.reduceMotion)
    }
}
#endif
