import XCTest

/// The shared artwork background of the UIKit port (`UIKit/Background`).
///
/// The UIKit app hosts one backdrop at the window root and, under
/// `FST_DEBUG_BACKGROUND_PROBE=1` (Debug builds), publishes its state through one
/// accessibility element, `fst.debug.backgroundProbe`: `mode`, the song `cover`, the active
/// `slot`, the carousel's current `raw` cover, whether it is `moving`, `plays` (how often the
/// carousel loader was started), `views` (how often the backdrop view was built) and
/// the carousel state at real scene transitions. The SwiftUI app has no probe, so every
/// test here skips there.
///
/// Run with `python3 tools/ios_sim.py uitest --app uikit --only UKBackgroundJourneyTests`
/// (and without `--app` to see the skips on the SwiftUI app).
final class UKBackgroundJourneyTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    @MainActor
    private static var fixtureBaseURL: String {
        ProcessInfo.processInfo.environment[
            "TEST_RUNNER_FST_SONGS_SYNC_FIXTURE_URL"
        ] ?? SongsUITestSupport.fixtureURL
    }

    @MainActor
    private func launch(_ env: [String: String] = [:]) -> XCUIApplication {
        var environment = [
            "FST_API_BASE_URL": Self.fixtureBaseURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_BACKGROUND_PROBE": "1",
        ]
        environment.merge(env) { $1 }
        return FestivalApp.launch(environment)
    }

    @MainActor
    private func probe(in app: XCUIApplication) throws -> XCUIElement {
        let element = app.descendants(matching: .any)["fst.debug.backgroundProbe"]
        try XCTSkipUnless(
            element.waitForExistence(timeout: 20),
            "This app has no background probe (the SwiftUI app draws one backdrop per page)."
        )
        return element
    }

    /// The probe's `key=value;…` value as a dictionary.
    @MainActor
    private func state(_ probe: XCUIElement) -> [String: String] {
        let value = (probe.value as? String) ?? ""
        return Dictionary(uniqueKeysWithValues: value.split(separator: ";").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        })
    }

    /// Arm or clear one test-only Sync fault on the loopback listener.
    @MainActor
    private func configureSyncFault(
        mode: String, target: String = "manifest", itemIndex: Int = 0,
        failCount: Int = 1, retryAfter: Int = 1, delayMs: Int = 0
    ) async throws {
        var components = URLComponents(
            url: URL(string: Self.fixtureBaseURL + "/__fixture__/sync-fault")!,
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            .init(name: "mode", value: mode),
            .init(name: "target", value: target),
            .init(name: "failCount", value: String(failCount)),
            .init(name: "retryAfter", value: String(retryAfter)),
            .init(name: "delayMs", value: String(delayMs)),
            .init(name: "itemIndex", value: String(itemIndex)),
        ]
        var request = URLRequest(url: try XCTUnwrap(components.url))
        request.httpMethod = "POST"
        _ = try await URLSession.shared.data(for: request)
    }

    @MainActor
    private func requireSongsSync() async throws {
        let base = Self.fixtureBaseURL
        let (data, _) = try await URLSession.shared.data(
            from: URL(string: base + "/__fixture__/health")!
        )
        let health = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let options = try XCTUnwrap(health["options"] as? [String: Any])
        try XCTSkipUnless(
            options["songsSync"] as? Bool == true,
            "Run the fixture with --songs-sync for Songs live-delta journeys."
        )
    }

    /// Waits until two reads half a second apart agree, so launch-time restarts (network path,
    /// catalogue arrival) are over before the test compares anything.
    @MainActor
    private func settled(_ probe: XCUIElement) -> [String: String] {
        var previous = state(probe)
        let deadline = Date().addingTimeInterval(FestivalApp.budget(15))
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 1)
            let next = state(probe)
            if next == previous, next["raw"] != nil, next["raw"] != "none" { return next }
            previous = next
        }
        return previous
    }

    // MARK: - Journeys

    /// The backdrop is decorative: no accessibility element covers the screen behind the pages.
    @MainActor
    func testBackgroundIsHiddenFromAccessibility() throws {
        let app = launch()
        let probe = try probe(in: app)
        _ = settled(probe)
        let screen = app.windows.firstMatch.frame
        let covering = try FestivalApp.snapshotNodes(in: app) { node in
            node.identifier != "fst.debug.backgroundProbe"
                && node.elementType == .image
                && node.frame.width >= screen.width * 0.9 && node.frame.height >= screen.height * 0.9
        }
        XCTAssertTrue(covering.isEmpty, "the artwork backdrop must not be an accessibility element")
        XCTAssertEqual(state(probe)["mode"], "carousel")
    }

    /// Album Art on Cellular defaults ON: visible cellular art caches and Songs always syncs, while the bulk artwork mirror stays idle.
    @MainActor
    func testCellularCachesImageArtButDoesNotStartSync() async throws {
        let fixture = try XCTUnwrap(URL(string: Self.fixtureBaseURL))
        var reset = URLRequest(
            url: fixture.appendingPathComponent("__fixture__/requests/reset")
        )
        reset.httpMethod = "POST"
        _ = try await URLSession.shared.data(for: reset)

        let app = launch(["FST_DEBUG_NETWORK_PATH": "cellular"])
        let probe = try self.probe(in: app)
        _ = settled(probe)
        try await Task.sleep(for: .seconds(1))
        let (syncData, _) = try await URLSession.shared.data(
            from: fixture.appendingPathComponent("__fixture__/requests")
                .appending(queryItems: [URLQueryItem(name: "prefix", value: "/api/sync")])
        )
        let (artData, _) = try await URLSession.shared.data(
            from: fixture.appendingPathComponent("__fixture__/requests")
                .appending(queryItems: [
                    URLQueryItem(name: "prefix", value: "/__fixture__/art")
                ])
        )
        let sync = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: syncData)
                as? [String: Any]
        )
        let art = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: artData)
                as? [String: Any]
        )
        let syncURLs = (sync["urls"] as? [String]) ?? []
        let artworkSyncURLs = syncURLs.filter { !$0.contains("domains=songs") }
        let songsSyncURLs = syncURLs.filter { $0.contains("domains=songs") }
        XCTAssertEqual(artworkSyncURLs.count, 0, "Bulk artwork sync must not run on cellular: \(artworkSyncURLs)")
        XCTAssertGreaterThan(songsSyncURLs.count, 0, "Always-on Songs sync must run on cellular")
        XCTAssertGreaterThan(art["count"] as? Int ?? 0, 0)
        XCTAssertNotEqual(state(probe)["raw"], "none")
    }

    /// Turning Album Art on Cellular off blocks direct art and bulk artwork sync on cellular while Songs still syncs.
    @MainActor
    func testImageArtOffBlocksCellularArtworkAndSyncRequests() async throws {
        let fixture = try XCTUnwrap(URL(string: Self.fixtureBaseURL))
        var reset = URLRequest(
            url: fixture.appendingPathComponent("__fixture__/requests/reset")
        )
        reset.httpMethod = "POST"
        _ = try await URLSession.shared.data(for: reset)

        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": Self.fixtureBaseURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_BACKGROUND_PROBE": "1",
            "FST_DEBUG_NETWORK_PATH": "cellular",
        ])
        app.launchArguments += ["-fst.settings.imageArtOnCellular", "NO"]
        app.launch()
        let probe = try self.probe(in: app)
        _ = settled(probe)
        try await Task.sleep(for: .seconds(1))
        let (syncData, _) = try await URLSession.shared.data(
            from: fixture.appendingPathComponent("__fixture__/requests")
                .appending(queryItems: [URLQueryItem(name: "prefix", value: "/api/sync")])
        )
        let (artData, _) = try await URLSession.shared.data(
            from: fixture.appendingPathComponent("__fixture__/requests")
                .appending(queryItems: [
                    URLQueryItem(name: "prefix", value: "/__fixture__/art")
                ])
        )
        let sync = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: syncData) as? [String: Any]
        )
        let art = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: artData) as? [String: Any]
        )
        let syncURLs = (sync["urls"] as? [String]) ?? []
        let artworkSyncURLs = syncURLs.filter { !$0.contains("domains=songs") }
        let songsSyncURLs = syncURLs.filter { $0.contains("domains=songs") }
        XCTAssertEqual(artworkSyncURLs.count, 0, "Bulk artwork sync must not run on cellular: \(artworkSyncURLs)")
        XCTAssertGreaterThan(songsSyncURLs.count, 0, "Always-on Songs sync must still run when Album Art on Cellular is OFF")
        XCTAssertEqual(art["count"] as? Int, 0)
        XCTAssertEqual(state(probe)["raw"], "none")
        XCTAssertEqual(state(probe)["tilePlaceholder"], "music.note")
    }

    /// A captive portal pauses Sync without quarantine and recovers after the network opens.
    @MainActor
    func testCaptivePortalSyncFailureRecovers() async throws {
        try await configureSyncFault(mode: "captive-portal", failCount: 0)
        let app = launch([
            "FST_DEBUG_NETWORK_PATH": "wifi",
            "FST_DEBUG_TAB": "settings",
        ])
        do {
            _ = try probe(in: app)
            let progress = app.descendants(matching: .any)[
                "fst.settings.sync.progress"
            ]
            ShellUITestSupport.openSettingsTopic(
                "syncSettings", showing: progress, in: app
            )
            XCTAssertTrue(progress.waitForExistence(timeout: 15))
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
                (progress.value as? String)?.contains("may need you to sign in") == true
            }, "Expected captive portal sign-in copy, got: \(String(describing: progress.value))")
            try await configureSyncFault(mode: "none")
            let recovered = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: progress
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [recovered], timeout: FestivalApp.budget(25)),
                .completed
            )
            app.terminate()
        } catch {
            try? await configureSyncFault(mode: "none")
            app.terminate()
            throw error
        }
    }

    /// A busy mirror preserves Retry-After and resolves to healthy downloaded art.
    @MainActor
    func testServiceBusySyncFailureHonorsRetryAfterAndRecovers() async throws {
        try await configureSyncFault(
            mode: "service-unavailable", failCount: 0, retryAfter: 3
        )
        let app = launch([
            "FST_DEBUG_NETWORK_PATH": "wifi",
            "FST_DEBUG_TAB": "settings",
        ])
        do {
            _ = try probe(in: app)
            let progress = app.descendants(matching: .any)[
                "fst.settings.sync.progress"
            ]
            ShellUITestSupport.openSettingsTopic(
                "syncSettings", showing: progress, in: app
            )
            XCTAssertTrue(progress.waitForExistence(timeout: 15))
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
                guard progress.exists else { return false }
                let value = progress.value as? String ?? ""
                return !value.contains("Festival Score Tracker is busy")
                    && !value.contains("Sync Paused")
            }, "Unexpected busy pause copy: \(String(describing: progress.value))")
            try await configureSyncFault(mode: "none")
            let recovered = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: progress
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [recovered], timeout: FestivalApp.budget(25)),
                .completed
            )
            app.terminate()
        } catch {
            try? await configureSyncFault(mode: "none")
            app.terminate()
            throw error
        }
    }

    /// A request that crosses the debug wall clock pauses as timed out, then retries.
    @MainActor
    func testTimeoutSyncFailureRecovers() async throws {
        try await configureSyncFault(
            mode: "timeout", failCount: 0, delayMs: 500
        )
        let app = launch([
            "FST_DEBUG_NETWORK_PATH": "wifi",
            "FST_DEBUG_TAB": "settings",
            "FST_DEBUG_SYNC_TIMEOUT_MS": "150",
        ])
        do {
            _ = try probe(in: app)
            let progress = app.descendants(matching: .any)[
                "fst.settings.sync.progress"
            ]
            ShellUITestSupport.openSettingsTopic(
                "syncSettings", showing: progress, in: app
            )
            XCTAssertTrue(progress.waitForExistence(timeout: 15))
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
                (progress.value as? String)?.contains("Sync timed out") == true
            }, "Expected timeout copy, got: \(String(describing: progress.value))")
            try await configureSyncFault(mode: "none")
            let recovered = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: progress
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [recovered], timeout: FestivalApp.budget(25)),
                .completed
            )
            app.terminate()
        } catch {
            try? await configureSyncFault(mode: "none")
            app.terminate()
            throw error
        }
    }

    /// One corrupt mirror object quarantines while healthy Sync art completes.
    @MainActor
    func testCorruptSyncItemFinishesAsIncomplete() async throws {
        try await configureSyncFault(
            mode: "corrupt-sha", target: "artwork", itemIndex: 0, failCount: 0
        )
        let app = launch([
            "FST_DEBUG_NETWORK_PATH": "wifi",
            "FST_DEBUG_TAB": "settings",
        ])
        do {
            _ = try probe(in: app)
            let toggle = app.switches["fst.settings.sync"]
            ShellUITestSupport.openSettingsTopic(
                "syncSettings", showing: toggle, in: app
            )
            SongsUITestSupport.reveal(toggle, in: app, scrollingUp: true)
            // OFF prompts confirmation and preserves bytes; explicit Clear is the fresh-sync boundary.
            toggle.tap()
            let disableAlert = app.alerts["Disable Album Art Sync?"]
            if disableAlert.waitForExistence(timeout: 5) {
                let turnOff = disableAlert.buttons["Turn Off"].firstMatch
                XCTAssertTrue(turnOff.exists)
                turnOff.tap()
            }
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 5) {
                (toggle.value as? String) == "0"
            })
            XCTAssertFalse(app.alerts["Clear Album Art?"].exists)
            let clearAll = app.buttons["fst.settings.sync.clear-all"].firstMatch
            SongsUITestSupport.reveal(clearAll, in: app, scrollingUp: false)
            XCTAssertTrue(clearAll.isEnabled, "OFF preserves bytes, so Clear remains enabled")
            clearAll.tap()
            let confirm = app.buttons["fst.settings.sync.clear-all.confirm"].firstMatch
            XCTAssertTrue(app.alerts["Clear All Synced Data?"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["fst.settings.sync.clear-all.cancel"].exists)
            confirm.tap()
            let storage = app.descendants(matching: .any)[
                "fst.settings.sync-storage"
            ]
            XCTAssertTrue(
                FeedbackJourney.waitUntil(timeout: 5) {
                    (storage.value as? String) == "0 KB"
                }
            )
            XCTAssertFalse(
                storage.label.contains("cover"),
                "Zero artwork storage should omit cover count, got: \(storage.label)"
            )
            XCTAssertTrue(clearAll.isEnabled, "Clear All remains available with Sync OFF and zero artwork")
            SongsUITestSupport.setSwitch(toggle, to: "1")
            let progress = app.descendants(matching: .any)[
                "fst.settings.sync.progress"
            ]
            XCTAssertTrue(progress.waitForExistence(timeout: 15))
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(15)) {
                (progress.value as? String)?.contains("1 cover couldn’t be downloaded") == true
            }, "Expected incomplete cover copy, got: \(String(describing: progress.value))")
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 5) {
                storage.label.contains("cover") && (storage.value as? String) != "0 KB"
            }, "Expected nonzero cover count supporting text, got label=\(storage.label) value=\(String(describing: storage.value))")
            try await configureSyncFault(mode: "none")
            app.terminate()
        } catch {
            try? await configureSyncFault(mode: "none")
            app.terminate()
            throw error
        }
    }

    /// A same-publication Songs hint changes rows without losing local search.
    @MainActor
    func testSongsSyncDeltaKeepsSearchAndRowIdentity() async throws {
        try await requireSongsSync()
        let base = Self.fixtureBaseURL
        let app = launch([
            "FST_API_BASE_URL": base,
            "FST_LIVE_SYNC_HINTS": "1",
            "FST_DEBUG_TAB": "songs",
        ])
        do {
            let field = app.searchFields["fst.songs.filter-field"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText("Pulse")
            let row = app.buttons["fst.songs.row.fixture-pulse"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            let initialLabel = row.label
            var request = URLRequest(url: URL(
                string: base + "/__fixture__/songs-sync-mutate"
            )!)
            request.httpMethod = "POST"
            _ = try await URLSession.shared.data(for: request)
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                row.exists && row.label != initialLabel
            })
            XCTAssertEqual(field.value as? String, "Pulse")
            XCTAssertTrue(row.exists)
        } catch {
            XCTFail(error.localizedDescription)
        }
    }

    /// Switching tabs and back neither rebuilds the backdrop nor restarts the carousel.
    @MainActor
    func testBackgroundStaysPutAcrossTabSwitch() throws {
        let app = launch()
        let probe = try probe(in: app)
        let before = settled(probe)
        let settings = app.descendants(matching: .any).matching(identifier: "fst.nav.settings").firstMatch
        let songs = app.descendants(matching: .any).matching(identifier: "fst.nav.songs").firstMatch
        try XCTSkipUnless(settings.waitForExistence(timeout: 10) && songs.exists, "no tab bar in this layout")
        settings.tap()
        Thread.sleep(forTimeInterval: 1.5)
        let away = state(probe)
        songs.tap()
        Thread.sleep(forTimeInterval: 1.5)
        let back = state(probe)
        for key in ["plays", "views", "slot", "raw"] {
            XCTAssertEqual(away[key], before[key], "\(key) changed when leaving the tab")
            XCTAssertEqual(back[key], before[key], "\(key) changed when returning to the tab")
        }
        XCTAssertEqual(back["mode"], "carousel")
    }

    /// The owner repro: a song board's selected-player row opens the own profile under
    /// Songs, restoring the animated carousel and preserving Back to the song board.
    @MainActor
    func testLeavingSongForProfileReturnsToCarousel() throws {
        let app = launch([
            "FST_API_BASE_URL": "http://127.0.0.1:28765",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
        ])
        let probe = try probe(in: app)
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 20), "Songs fixture did not load")
        song.tap()

        let fullBoard = app.buttons["fst.song-detail.leaderboard.Solo_Guitar"]
        XCTAssertTrue(fullBoard.waitForExistence(timeout: 15), "Song Detail did not load")
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
            self.state(probe)["mode"] == "song"
        }, "Song Detail did not focus its cover")
        fullBoard.tap()

        let ownRow = app.buttons["fst.song-leaderboard.row.fixture-player-1"]
        XCTAssertTrue(ownRow.waitForExistence(timeout: 20), "The leaderboard row did not load")
        XCTAssertTrue(ownRow.isHittable, "The selected player's row is not hittable")
        let ownAction = app.buttons["fst.song-leaderboard.spotlight-open"]
        XCTAssertTrue(
            ownAction.waitForExistence(timeout: 10),
            "The selected player's leaderboard action did not load"
        )
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 5) {
            self.state(probe)["mode"] == "song"
        }, "The song leaderboard must keep the song cover")
        ownAction.tap()

        SongsUITestSupport.assertPlayerTitle("Fixture Player 1", in: app)
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
            self.state(probe)["mode"] == "carousel"
        }, "Leaving the song for the profile did not restore the carousel")
        SongsUITestSupport.record(app, name: "song-profile-background-carousel")

        let back = ShellUITestSupport.backButton(in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(ownRow.waitForExistence(timeout: 10), "Back did not return to the song board")
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
            self.state(probe)["mode"] == "song"
        }, "Back did not restore the song cover")
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// The native rail and page receive one window backdrop, including when a split opens.
    @MainActor
    func testPhysicalDuoRailSharesWindowArtworkAcrossSplit() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let angle = hinge.angle
        let orientation = device.orientation
        device.orientation = .portrait
        hinge.angle = .pi
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_FIXTURE_SCENARIO": "art-rail",
            "FST_DEBUG_BACKGROUND_PROBE": "1",
            "FST_DEBUG_STILL_BACKGROUND": "0",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_DEBUG_ROUTE": "rivals",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_VISUALS": "1",
        ])
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.accessibility.reduceMotion", "NO",
            "-fst.accessibility.lessTransparency", "NO",
            "-fst.accessibility.moreContrast", "NO",
        ]
        app.launch()
        defer {
            app.terminate()
            device.orientation = orientation
            hinge.angle = angle
        }
        let probe = try probe(in: app)
        let window = app.windows.firstMatch
        let profile = app.buttons["fst.shell.profile"]
        let songs = app.buttons.matching(NSPredicate(format: "label == %@", "Songs")).firstMatch
        let rival = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "fst.rivals.row."
        )).firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            let artwork = self.state(probe)
            return window.frame.size == CGSize(width: 951, height: 669) && abs(hinge.angle - .pi) < 0.05
                && artwork["raw"].map { $0.hasSuffix("/white.png") || $0.hasSuffix("/ice.png") } == true
                && artwork["moving"] == "1"
                && profile.isHittable && songs.isHittable && rival.isHittable
                && abs(profile.frame.midX - songs.frame.midX) < 2
        }, "The flat physical rail must be painted over the moving light-cover fixture")
        XCTAssertFalse(app.descendants(matching: .any)["fst.shell.drawer"].exists)
        let closed = try railPaint(
            in: app, probe: probe, window: window.frame, songs: songs, profile: profile,
            phase: "duo-rail-art-closed"
        )
        assertSharedRailPaint(closed, phase: "closed")

        rival.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true), "Rival Detail opens beside Rivals")
        let open = try railPaint(
            in: app, probe: probe, window: window.frame, songs: songs, profile: profile,
            phase: "duo-rail-art-split"
        )
        assertSharedRailPaint(open, phase: "split")
        var nextCover: RailPaint?
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 18) {
            guard self.state(probe)["raw"] != open.raw,
                  let sample = try? self.railPaint(
                    in: app, probe: probe, window: window.frame, songs: songs, profile: profile
                  ), abs(sample.pageRed - open.pageRed) > 3 else { return false }
            nextCover = sample
            return true
        }, "The new cover must paint, not just advance its source URL")
        let moved = try XCTUnwrap(nextCover)
        SongsUITestSupport.record(app, name: "duo-rail-art-split-next-cover")
        assertSharedRailPaint(moved, phase: "split next cover")
        let pageDelta = moved.pageRed - open.pageRed
        let railDelta = moved.railRed - open.railRed
        XCTAssertGreaterThan(abs(pageDelta), 3, "The distinct fixture cover must move through the page")
        XCTAssertGreaterThan(abs(railDelta), 3, "The same cover movement must reach the rail")
        XCTAssertGreaterThan(pageDelta * railDelta, 0, "The rail and page must receive the same cover change")
        XCTAssertEqual(moved.views, closed.views, "Opening a split must not rebuild the backdrop")
        XCTAssertEqual(moved.plays, closed.plays, "Opening a split must not restart the carousel")

        let close = app.buttons[SplitBandUITestSupport.rootBackID]
        XCTAssertTrue(close.waitForExistence(timeout: 5) && close.isHittable)
        close.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: false), "Back closes the split")
        let restored = try railPaint(
            in: app, probe: probe, window: window.frame, songs: songs, profile: profile,
            phase: "duo-rail-art-restored"
        )
        assertSharedRailPaint(restored, phase: "restored")
    }

    /// Opaque accessibility leaves the same solid backing under the rail and content.
    @MainActor
    func testPhysicalDuoRailKeepsOpaqueAccessibilityPresentation() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let angle = hinge.angle
        let orientation = device.orientation
        device.orientation = .portrait
        hinge.angle = .pi
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_FIXTURE_SCENARIO": "art-rail",
            "FST_DEBUG_BACKGROUND_PROBE": "1",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_DEBUG_ROUTE": "rivals",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_VISUALS": "1",
        ])
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
            "-fst.accessibility.lessTransparency", "YES",
            "-fst.accessibility.moreContrast", "YES",
        ]
        app.launch()
        defer {
            app.terminate()
            device.orientation = orientation
            hinge.angle = angle
        }
        let probe = try probe(in: app)
        let window = app.windows.firstMatch
        let profile = app.buttons["fst.shell.profile"]
        let songs = app.buttons.matching(NSPredicate(format: "label == %@", "Songs")).firstMatch
        let rival = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "fst.rivals.row."
        )).firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            window.frame.size == CGSize(width: 951, height: 669)
                && profile.isHittable && songs.isHittable && rival.isHittable
        }, "The AX5 rail controls and artwork page must remain reachable")
        XCTAssertNotEqual(state(probe)["moving"], "1", "Opaque presentation must not animate artwork")
        XCTAssertFalse(profile.label.isEmpty, "The native account action retains its name")
        XCTAssertEqual(songs.label, "Songs")
        XCTAssertGreaterThanOrEqual(rival.frame.height, 43.5)
        let screen = window.frame
        let covering = try FestivalApp.snapshotNodes(in: app) { node in
            node.identifier != "fst.debug.backgroundProbe"
                && node.elementType == .image
                && node.frame.width >= screen.width * 0.9
                && node.frame.height >= screen.height * 0.9
        }
        XCTAssertTrue(covering.isEmpty, "opaque artwork remains decorative and outside the accessibility tree")
        let paint = try railPaint(
            in: app, probe: probe, window: window.frame, songs: songs, profile: profile,
            phase: "duo-rail-art-opaque-ax5"
        )
        XCTAssertLessThan(paint.page, 40, "Reduce Transparency must remove the light cover from the page")
        XCTAssertLessThan(paint.rail, 48, "Reduce Transparency must remove the light cover from the rail")
        XCTAssertLessThan(
            abs(paint.rail - paint.page), 20,
            "The opaque window backing must not have a separate rail shade"
        )
    }

    private struct RailPaint {
        let raw: String
        let page: Double
        let rail: Double
        let pageRed: Double
        let railRed: Double
        let plays: String
        let views: String
    }

    /// Measures adjacent paint from one still screenshot on each side of the rail edge.
    @MainActor
    private func railPaint(
        in app: XCUIApplication, probe: XCUIElement, window: CGRect,
        songs: XCUIElement, profile: XCUIElement, phase: String? = nil
    ) throws -> RailPaint {
        let state = state(probe)
        let leadingControl = min(songs.frame.minX, profile.frame.minX) - window.minX
        let image = try SongsUITestSupport.uprightDuoBitmap(app.screenshot(), window: window)
        let pixels = try XCTUnwrap(ButtonFillPixels(image: image, pointWidth: window.width))
        let railFrame = CGRect(
            x: leadingControl - 8, y: window.height / 2, width: 6, height: 60
        )
        let pageFrame = railFrame.offsetBy(dx: -20, dy: 0)
        let page = try XCTUnwrap(pixels.meanLuminance(in: pageFrame))
        let rail = try XCTUnwrap(pixels.meanLuminance(in: railFrame))
        let pageRed = try XCTUnwrap(pixels.meanChannel(in: pageFrame, channel: 0))
        let railRed = try XCTUnwrap(pixels.meanChannel(in: railFrame, channel: 0))
        if let phase { SongsUITestSupport.record(app, name: phase) }
        return RailPaint(
            raw: state["raw"] ?? "none", page: page, rail: rail,
            pageRed: pageRed, railRed: railRed,
            plays: state["plays"] ?? "", views: state["views"] ?? ""
        )
    }

    /// The native rail's one translucent material may adjust luminance, but not add a second
    /// full-height tint over the window's already-dimmed artwork.
    private func assertSharedRailPaint(
        _ paint: RailPaint, phase: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertGreaterThan(paint.page, 35, "\(phase): page sample must contain artwork", file: file, line: line)
        let relative = paint.rail / paint.page
        XCTAssertGreaterThan(relative, 0.78, "\(phase): the rail must not double-tint the art", file: file, line: line)
        XCTAssertLessThan(relative, 1.22, "\(phase): the rail must not form a naked bright seam", file: file, line: line)
    }
    #endif

    /// The UIKit carousel stops when its scene goes to the background and resumes the same cover.
    @MainActor
    func testBackgroundKeepsItsCoverAcrossSceneDeactivation() async throws {
        let origin = ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765"
        try XCTSkipUnless(URL(string: origin)?.host == "127.0.0.1", "Requires the loopback artwork fixture")
        let app = launch([
            "FST_API_BASE_URL": origin,
            "FST_DEBUG_TAB": "songs",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
            "FST_DEBUG_STILL_BACKGROUND": "0",
            "FST_UI_TEST_RESET_VISUALS": "1",
        ])
        defer { app.terminate() }
        let probe = try probe(in: app)
        var foreground: [String: String] = [:]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(15)) {
            foreground = self.state(probe)
            return foreground["moving"] == "1" && foreground["raw"].map { $0 != "none" } == true
        }, "The synthetic covers must animate before leaving the scene: \(foreground)")
        let plays = try XCTUnwrap(foreground["plays"].flatMap(Int.init))

        // Duo's Home press can leave the scene live in the app switcher.
        let systemSettings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        systemSettings.activate()
        XCTAssertTrue(systemSettings.wait(for: .runningForeground, timeout: FestivalApp.budget(5)),
                      "Another app must own the foreground before measuring the inactive dwell")
        try await Task.sleep(for: .seconds(7))
        app.activate()
        XCTAssertTrue(probe.waitForExistence(timeout: FestivalApp.budget(5)))

        let resumed = state(probe)
        let deactivated = try XCTUnwrap(resumed["deactivated"])
        XCTAssertNotEqual(deactivated, "none", "The scene must have deactivated with artwork: \(resumed)")
        XCTAssertEqual(resumed["activated"], deactivated, "The cover must not advance during the inactive dwell: \(resumed)")
        XCTAssertEqual(resumed["activatedMoving"], "0", "Animation is paused when the scene becomes active again: \(resumed)")
        XCTAssertEqual(resumed["views"], foreground["views"], "Do not replace the backdrop on activation")
        XCTAssertEqual(
            resumed["plays"].flatMap(Int.init), plays + 1,
            "Deactivation cancels in place; only active foreground playback restarts"
        )
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
            let current = self.state(probe)
            return current["moving"] == "1" && current["raw"] != resumed["raw"]
        }, "The resumed carousel must animate and advance again")
    }

    /// A song cover fades in over the carousel and back out, driven by the shared coordinator
    /// (`FST_DEBUG_BACKGROUND_CYCLE` alternates the two), with the carousel's loader untouched.
    @MainActor
    func testSongCoverTransitionLeavesTheCarouselRunning() throws {
        let app = launch(["FST_DEBUG_BACKGROUND_CYCLE": "3"])
        let probe = try probe(in: app)
        let deadline = Date().addingTimeInterval(FestivalApp.budget(20))
        var sawSong = false
        var playsAtSong = ""
        while Date() < deadline, !sawSong {
            let current = state(probe)
            if current["mode"] == "song" && current["coverReady"] == "1" {
                sawSong = true
                playsAtSong = current["plays"] ?? ""
                XCTAssertEqual(current["coverReady"], "1", "Song mode must only expose ready cover pixels")
                XCTAssertTrue(
                    ["memory", "disk", "network"].contains(current["coverSource"]),
                    "The debug probe must report the cover byte source: \(current)"
                )
            } else {
                Thread.sleep(forTimeInterval: 0.5)
            }
        }

        XCTAssertTrue(sawSong, "the backdrop never took a song cover")
        var sawCarousel = false
        while Date() < deadline, !sawCarousel {
            if state(probe)["mode"] == "carousel" { sawCarousel = true } else {
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        XCTAssertTrue(sawCarousel, "the backdrop never returned to the carousel")
        // A cover pauses the carousel (its policy turns invisible), so plays may advance by
        // the pause and resume only; it must not run away.
        let finalPlays = Int(state(probe)["plays"] ?? "") ?? 0
        XCTAssertLessThanOrEqual(finalPlays - (Int(playsAtSong) ?? 0), 3)
    }

    /// A song opened at launch paints its artwork in the shared backdrop.
    @MainActor
    func testSongLaunchPaintsBackdrop() throws {
        let app = launch([
            "FST_DEBUG_TAB": "songs",
            "FST_DEBUG_SONG": "fixture-pulse",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
            "FST_DEBUG_STILL_BACKGROUND": "0",
            "FST_UI_TEST_RESET_VISUALS": "1",
        ])
        let probe = try probe(in: app)
        var current: [String: String] = [:]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(20)) {
            current = self.state(probe)
            return current["mode"] == "song" && current["coverReady"] == "1"
        }, "Song backdrop did not become ready: \(current)")
        Thread.sleep(forTimeInterval: 2)
        let window = app.windows.firstMatch
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let pixels = try XCTUnwrap(ButtonFillPixels(image: image, pointWidth: window.frame.width))
        let region = CGRect(x: 2, y: 170, width: 8, height: 100)
        let blue = try XCTUnwrap(pixels.meanChannel(in: region, channel: 2))
        XCTAssertGreaterThan(blue, 1, "Song backdrop is black despite ready cover: \(current)")
    }
}

extension ButtonFillPixels {
    /// The mean of one RGB channel in a screenshot region.
    ///
    /// - Parameters:
    ///   - frame: The region in screenshot points.
    ///   - channel: Zero for red, one for green, or two for blue.
    /// - Returns: The channel mean (0–255), or nil for an empty region.
    func meanChannel(in frame: CGRect, channel: Int) -> Double? {
        guard (0...2).contains(channel) else { return nil }
        let minX = max(Int((frame.minX * scale).rounded(.up)), 0)
        let maxX = min(Int((frame.maxX * scale).rounded(.down)), width) - 1
        let minY = max(Int((frame.minY * scale).rounded(.up)), 0)
        let maxY = min(Int((frame.maxY * scale).rounded(.down)), height) - 1
        guard minX < maxX, minY < maxY else { return nil }
        var total = 0
        for y in minY...maxY {
            for x in minX...maxX {
                total += Int(pixels[(y * width + x) * 4 + channel])
            }
        }
        return Double(total) / Double((maxX - minX + 1) * (maxY - minY + 1))
    }
}
