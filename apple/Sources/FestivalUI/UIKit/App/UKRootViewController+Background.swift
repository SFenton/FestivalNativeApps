#if os(iOS)
import UIKit

extension UKRootViewController {
    /// Derives the window backdrop from the pages actually visible now.
    ///
    /// - Parameters:
    ///   - incoming: A controller about to become visible during navigation.
    ///   - stack: The stack showing the incoming controller.
    ///   - navigation: The navigation controller performing the transition.
    func refreshBackground(
        incoming: UIViewController? = nil,
        in stack: UKSectionStack? = nil,
        navigation: UINavigationController? = nil
    ) {
        let pages: [UIViewController]
        if searchActive {
            pages = []
        } else if let current = stacks[selected] {
            var visible = Array(current.chromePages.reversed())
            if let incoming, stack == nil || stack === current {
                let incomingNavigation = navigation ?? incoming.navigationController
                if let incomingNavigation {
                    visible.removeAll {
                        $0.navigationController === incomingNavigation && $0 !== incoming
                    }
                }
                visible.removeAll { $0 === incoming }
                visible.insert(incoming, at: 0)
            }
            pages = visible
        } else {
            pages = []
        }
        backgroundRegistration.update(mode: UKBackgroundPolicy.mode(for: pages))
    }
}
#endif
