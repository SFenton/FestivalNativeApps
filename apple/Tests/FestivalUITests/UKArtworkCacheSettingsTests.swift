#if os(iOS)
import Foundation
import XCTest
import UIKit
import FestivalCore
@testable import FestivalUI

private actor UKArtworkLifecycleTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        HTTPResult(status: 404, data: Data())
    }
}

@MainActor
private final class UKArtworkSettingsHarness {
    let session: FestivalSession
    let rows: UKArtworkCacheSettingsRows
    let window: UIWindow
    let presenter: UIViewController
    private(set) var announcements: [String] = []

    init(installPresenter: Bool = true) throws {
        session = FestivalSession(
            factory: { throw FestivalAPIError.invalidResource }
        )
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        presenter = UIViewController()
        window.rootViewController = presenter
        rows = UKArtworkCacheSettingsRows(
            session: session, presenter: installPresenter ? presenter : nil
        )
        let stack = UIStackView(arrangedSubviews: [rows.toggle, rows.accordion])
        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        if installPresenter {
            presenter.view.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: presenter.view.leadingAnchor, constant: 16),
                stack.trailingAnchor.constraint(equalTo: presenter.view.trailingAnchor, constant: -16),
                stack.topAnchor.constraint(equalTo: presenter.view.safeAreaLayoutGuide.topAnchor),
            ])
            window.makeKeyAndVisible()
        }
        window.layoutIfNeeded()
        rows.announce = { [weak self] in self?.announcements.append($0) }
    }

    var syncSwitch: UKRowSwitch {
        allViews(in: rows.toggle).compactMap { $0 as? UKRowSwitch }.first!
    }
}

@MainActor
private func allViews(in root: UIView) -> [UIView] {
    [root] + root.subviews.flatMap(allViews)
}

@MainActor
private func waitForUKArtwork(
    _ predicate: @MainActor () -> Bool,
    timeout: Duration = .milliseconds(500)
) async {
    let started = ContinuousClock.now
    while !predicate(), ContinuousClock.now - started < timeout {
        try? await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertTrue(predicate())
}

final class UKArtworkCacheSettingsTests: XCTestCase {
    private var originalSyncSetting: Any?

    override func setUp() {
        super.setUp()
        originalSyncSetting = UserDefaults.standard.object(
            forKey: ArtworkSettingsKey.syncEnabled.rawValue
        )
        UserDefaults.standard.set(
            true, forKey: ArtworkSettingsKey.syncEnabled.rawValue
        )
    }

    override func tearDown() {
        if let originalSyncSetting {
            UserDefaults.standard.set(
                originalSyncSetting,
                forKey: ArtworkSettingsKey.syncEnabled.rawValue
            )
        } else {
            UserDefaults.standard.removeObject(
                forKey: ArtworkSettingsKey.syncEnabled.rawValue
            )
        }
        super.tearDown()
    }

    @MainActor
    func testSilentRechecksNeverRevealOrAnnounce() throws {
        let harness = try UKArtworkSettingsHarness()
        harness.rows.refresh(progress: .init(phase: .complete, cached: 20, total: 20))
        harness.rows.refresh(progress: .init(phase: .complete, cached: 20, total: 20))
        harness.rows.refresh(progress: .init(phase: .disabled))
        harness.rows.refresh(progress: .init(phase: .complete, cached: 20, total: 20))
        XCTAssertFalse(harness.rows.showsProgress)
        XCTAssertTrue(harness.announcements.isEmpty)
    }

    @MainActor
    func testBulkProgressStaysRevealedThroughTailAndAnnouncesOnce() async throws {
        let harness = try UKArtworkSettingsHarness()
        harness.rows.refresh(progress: .init(phase: .syncing, cached: 0, total: 20))
        await waitForUKArtwork { harness.rows.showsProgress }
        harness.rows.refresh(progress: .init(phase: .syncing, cached: 20, total: 20))
        XCTAssertTrue(harness.rows.showsProgress)
        harness.rows.refresh(progress: .init(phase: .complete, cached: 20, total: 20))
        XCTAssertFalse(harness.rows.showsProgress)
        XCTAssertEqual(harness.announcements, ["Sync complete."])
    }

    @MainActor
    func testSubSecondMicroDeltaDoesNotRevealOrAnnounce() async throws {
        let harness = try UKArtworkSettingsHarness()
        harness.session.syncStorage.publishNow(
            .init(bytes: 20, count: 20, generation: 1)
        )
        harness.rows.refresh(progress: .init(phase: .syncing, cached: 19, total: 20))
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(harness.rows.showsProgress)
        harness.rows.refresh(progress: .init(phase: .complete, cached: 20, total: 20))
        try await Task.sleep(for: .milliseconds(25))
        XCTAssertFalse(harness.rows.showsProgress)
        XCTAssertTrue(harness.announcements.isEmpty)
    }

    @MainActor
    func testPausedProgressRemainsOpenAcrossRetryAndAnnouncesCompletion() throws {
        let harness = try UKArtworkSettingsHarness()
        harness.rows.refresh(
            progress: .init(phase: .paused(.offline), cached: 2, total: 10)
        )
        XCTAssertTrue(harness.rows.showsProgress)
        harness.rows.refresh(progress: .init(phase: .syncing, cached: 2, total: 10))
        XCTAssertTrue(harness.rows.showsProgress)
        harness.rows.refresh(progress: .init(phase: .complete, cached: 10, total: 10))
        XCTAssertEqual(harness.announcements, ["Sync complete."])
    }

    @MainActor
    func testRevealedProgressExposesOneAccessibleStaticTextRow() throws {
        let harness = try UKArtworkSettingsHarness()
        UIView.performWithoutAnimation {
            harness.rows.refresh(
                progress: .init(phase: .syncing, cached: 2, total: 10)
            )
            harness.window.layoutIfNeeded()
        }
        let progress = try XCTUnwrap(allViews(in: harness.rows.accordion).first {
            $0.accessibilityIdentifier == "fst.settings.sync.progress"
        })
        XCTAssertTrue(progress.isAccessibilityElement)
        XCTAssertEqual(progress.accessibilityLabel, "Syncing")
        XCTAssertEqual(progress.accessibilityValue, "20%, 2 of 10 covers")
        XCTAssertTrue(progress.accessibilityTraits.contains(.staticText))
        XCTAssertTrue(progress.accessibilityTraits.contains(.updatesFrequently))
    }

    @MainActor
    func testPausedProgressAfterPromotionSpeaksCountAndWifiFootnote() throws {
        let harness = try UKArtworkSettingsHarness()
        harness.session.syncStorage.publishNow(
            .init(bytes: 138, count: 2, generation: 1)
        )
        UIView.performWithoutAnimation {
            harness.rows.refresh(
                progress: .init(
                    phase: .paused(.waitingForWiFi),
                    cached: 2,
                    total: 3
                )
            )
            harness.window.layoutIfNeeded()
        }
        let progress = try XCTUnwrap(allViews(in: harness.rows.accordion).first {
            $0.accessibilityIdentifier == "fst.settings.sync.progress"
        })

        XCTAssertEqual(progress.accessibilityLabel, "Sync Paused")
        XCTAssertEqual(
            progress.accessibilityValue,
            "67%, 2 of 3 covers, Sync resumes on Wi-Fi. Art you view on cellular is still saved."
        )
    }

    @MainActor
    func testLifecycleOnlyDidActivateSchedulesForegroundPass() async throws {
        let api = try FestivalAPI(transport: UKArtworkLifecycleTransport())
        let session = FestivalSession(factory: { api })
        let coordinator = SyncCoordinator(
            session: session,
            inputProvider: {
                .init(
                    sceneActive: true, pathKnown: true, pathSatisfied: true,
                    constrained: false, expensive: false, lowPower: false
                )
            },
            preferenceProvider: { true }
        )
        coordinator.start()
        await waitForUKArtwork {
            coordinator.passGeneration == 1
        }
        try await Task.sleep(for: .milliseconds(50))
        let settled = coordinator.passGeneration

        NotificationCenter.default.post(
            name: UIScene.willDeactivateNotification, object: nil
        )
        NotificationCenter.default.post(
            name: UIScene.willEnterForegroundNotification, object: nil
        )
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(coordinator.passGeneration, settled)
        XCTAssertFalse(coordinator.rerunRequested)

        NotificationCenter.default.post(
            name: UIScene.didActivateNotification, object: nil
        )
        await waitForUKArtwork {
            coordinator.passGeneration == settled + 1
        }
    }

    @MainActor
    func testFlipWhileConfirmingDoesNotMoveSwitch() async throws {
        let harness = try UKArtworkSettingsHarness()
        harness.syncSwitch.flip()
        await waitForUKArtwork {
            harness.presenter.presentedViewController is UIAlertController
        }
        XCTAssertTrue(harness.syncSwitch.isOn)
        XCTAssertTrue(UKSettings.syncAlbumArt)
    }

    @MainActor
    func testAccessibilityActivateWhileConfirmingDoesNotMoveSwitch() async throws {
        let harness = try UKArtworkSettingsHarness()
        XCTAssertTrue(harness.syncSwitch.accessibilityActivate())
        await waitForUKArtwork {
            harness.presenter.presentedViewController is UIAlertController
        }
        XCTAssertTrue(harness.syncSwitch.isOn)
    }

    @MainActor
    func testHitTestReturnsNilWhileIntercepting() throws {
        let harness = try UKArtworkSettingsHarness()
        let point = CGPoint(
            x: harness.syncSwitch.bounds.midX,
            y: harness.syncSwitch.bounds.midY
        )
        XCTAssertNil(harness.syncSwitch.hitTest(point, with: nil))
    }

    @MainActor
    func testCancelKeepsSyncOn() async throws {
        let harness = try UKArtworkSettingsHarness()
        harness.syncSwitch.flip()
        await waitForUKArtwork {
            harness.presenter.presentedViewController is UIAlertController
        }
        harness.rows.finishDisableAlbumArtSyncConfirmation(confirmed: false)
        XCTAssertTrue(UKSettings.syncAlbumArt)
        XCTAssertTrue(harness.syncSwitch.isOn)
    }

    @MainActor
    func testConfirmTurnsSyncOff() async throws {
        let harness = try UKArtworkSettingsHarness()
        harness.syncSwitch.flip()
        await waitForUKArtwork {
            harness.presenter.presentedViewController is UIAlertController
        }
        harness.rows.finishDisableAlbumArtSyncConfirmation(confirmed: true)
        XCTAssertFalse(UKSettings.syncAlbumArt)
        XCTAssertFalse(harness.syncSwitch.isOn)
    }

    @MainActor
    func testNilOrBusyPresenterDoesNotTurnSyncOff() throws {
        let detached = try UKArtworkSettingsHarness(installPresenter: false)
        detached.syncSwitch.flip()
        XCTAssertTrue(UKSettings.syncAlbumArt)

        let busy = try UKArtworkSettingsHarness()
        busy.presenter.present(UIViewController(), animated: false)
        busy.syncSwitch.flip()
        XCTAssertTrue(UKSettings.syncAlbumArt)
        XCTAssertTrue(busy.syncSwitch.isOn)
        XCTAssertFalse(
            busy.presenter.presentedViewController is UIAlertController
        )
    }

    @MainActor
    func testTurningOnIsNative() throws {
        UserDefaults.standard.set(
            false, forKey: ArtworkSettingsKey.syncEnabled.rawValue
        )
        let harness = try UKArtworkSettingsHarness()
        XCTAssertFalse(harness.syncSwitch.isOn)
        harness.syncSwitch.flip()
        XCTAssertTrue(UKSettings.syncAlbumArt)
        XCTAssertTrue(harness.syncSwitch.isOn)
        XCTAssertNil(harness.presenter.presentedViewController)
    }

    @MainActor
    func testToggleAccessibilityNameTraitValueAndTargetSize() throws {
        let harness = try UKArtworkSettingsHarness()
        let toggle = harness.syncSwitch
        XCTAssertEqual(toggle.accessibilityLabel, "Album Art Sync, Keep album art on this device so any card or background that uses art loads faster.")
        XCTAssertEqual(toggle.accessibilityValue, "1")
        XCTAssertTrue(toggle.accessibilityTraits.contains(.button))
        XCTAssertGreaterThanOrEqual(toggle.accessibilityFrame.width, 44)
        XCTAssertGreaterThanOrEqual(toggle.accessibilityFrame.height, 44)
    }
}
#endif
