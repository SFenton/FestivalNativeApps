#if os(iOS)
import FestivalAppSupport
import FestivalCore
import Foundation
import UIKit

/// `FST_DEBUG_LAUNCH_SWITCH=<section>@<ms>`: selects another root section that long after the root is built, so
/// `tools/cold_launch.py` can time a page the reader opens while Songs is still loading. Marks the front page's first
/// content (``FirstContentProbe/hasContent()``) on the ``LaunchTimeline``.
@MainActor
enum LaunchSwitchProbe {
    private static let ticker = FrameTicker()

    /// Starts the probe when the launch environment asks for a timeline.
    ///
    /// - Parameter select: Selects a root section the way a tab tap does.
    static func startIfRequested(select: @escaping (FestivalSection) -> Void) {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        guard environment["FST_DEBUG_LAUNCH_TIMELINE"] != nil else { return }
        LaunchTimeline.mark("root.created")
        let parts = (environment["FST_DEBUG_LAUNCH_SWITCH"] ?? "").split(separator: "@")
        guard parts.count == 2, let section = FestivalSection(rawValue: String(parts[0])), let delay = Int(parts[1]) else {
            watchContent()
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delay))
            LaunchTimeline.mark("switch \(section.rawValue)")
            select(section)
            try? await Task.sleep(for: .milliseconds(50))
            watchContent()
        }
        #endif
    }

    private static func watchContent() {
        ticker.start { _ in
            guard FirstContentProbe.hasContent(), let scroll = ScrollCostDriver.frontScrollView() else { return }
            LaunchTimeline.mark("front.content \(owner(of: scroll))")
            ticker.stop()
        }
    }

    /// The type name of the view controller that owns a view, so a mark says which page it belongs to.
    static func owner(of view: UIView) -> String {
        var next: UIResponder? = view
        while let responder = next {
            if let controller = responder as? UIViewController { return String(describing: type(of: controller)) }
            next = responder.next
        }
        return "unowned"
    }
}
#endif
