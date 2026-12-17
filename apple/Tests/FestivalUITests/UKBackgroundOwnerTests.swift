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

    @Test("Unchanged artwork does not replay the carousel on a publication bump")
    func publicationDoesNotReplayCarousel() async {
        let session = FestivalSession(factory: {
            throw FestivalAPIError.invalidResource
        })
        session.artworkPaths = ["/__fixture__/art/pulse.png"]
        session.backgroundCoordinator.appear(
            UUID(), mode: .carousel, visible: true
        )
        let host = UKBackgroundHost(session: session)
        host.resize(CGSize(width: 390, height: 844), scale: 2)
        host.evaluate()
        let plays = host.carouselPlays
        #expect(plays == 1)

        session.publicationRevision += 1
        host.evaluate()
        #expect(host.carouselPlays == plays)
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
