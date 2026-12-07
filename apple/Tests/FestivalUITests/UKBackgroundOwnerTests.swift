#if DEBUG && os(iOS)
import FestivalCore
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit background ownership")
struct UKBackgroundOwnerTests {
    @Test("Only visible song providers focus the window backdrop")
    func resolvesVisiblePages() {
        let profile = UIViewController()
        let settings = UIViewController()
        let song = UKBackgroundModePage(mode: .song("fixture/cover.png"))

        #expect(UKBackgroundPolicy.mode(for: []) == .carousel)
        #expect(UKBackgroundPolicy.mode(for: [profile]) == .carousel)
        #expect(UKBackgroundPolicy.mode(for: [song]) == .song("fixture/cover.png"))
        #expect(UKBackgroundPolicy.mode(
            for: [profile, song]
        ) == .song("fixture/cover.png"))
        #expect(UKBackgroundPolicy.mode(for: [settings, profile]) == .carousel)
    }

    @Test("The window registration can reclaim the active scene")
    func registrationReclaimsResolvedMode() {
        let session = FestivalSession(factory: {
            throw FestivalAPIError.invalidResource
        })
        let registration = UKBackgroundRegistration(session: session, mode: .carousel)
        registration.viewWillAppear()
        registration.update(mode: .song("fixture/cover.png"))
        #expect(session.backgroundCoordinator.resolvedMode == .song("fixture/cover.png"))

        registration.reclaim()
        #expect(session.backgroundCoordinator.resolvedMode == .song("fixture/cover.png"))
        registration.viewDidDisappear()
    }
}

@MainActor
private final class UKBackgroundModePage: UIViewController, UKBackgroundProviding {
    let ukBackgroundMode: ArtworkBackgroundMode

    init(mode: ArtworkBackgroundMode) {
        ukBackgroundMode = mode
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
#endif
