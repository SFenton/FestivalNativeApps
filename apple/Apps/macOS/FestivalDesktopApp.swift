import AppKit
import FestivalUI

/// The native AppKit process entry point. The delegate is retained for the process lifetime.
@main
@MainActor
struct FestivalDesktopApp {
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        let delegate = AKApplicationDelegate()
        application.delegate = delegate
        MacDebugHooks.install()
        MainThreadStallMonitor.startIfRequested()
        withExtendedLifetime(delegate) {
            application.run()
        }
    }
}
