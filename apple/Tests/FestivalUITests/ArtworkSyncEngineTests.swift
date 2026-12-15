import CryptoKit
import Foundation
import Testing
import FestivalCore
@testable import FestivalUI

@MainActor
@Test func artworkSyncPolicyPausesForEveryResourceBoundary() {
    func inputs(
        active: Bool = true, known: Bool = true, satisfied: Bool = true,
        constrained: Bool = false, expensive: Bool = false, lowPower: Bool = false,
        cellular: Bool = false
    ) -> ArtworkSyncEngine.Inputs {
        ArtworkSyncEngine.Inputs(
            sceneActive: active, pathKnown: known, pathSatisfied: satisfied,
            constrained: constrained, expensive: expensive, lowPower: lowPower,
            syncOnCellular: cellular
        )
    }

    #expect(ArtworkSyncEngine.pauseReason(enabled: false, inputs: inputs(), backoffActive: false) == nil)
    #expect(ArtworkSyncEngine.pauseReason(
        enabled: true, inputs: inputs(active: false), backoffActive: false
    ) == .backgrounded)
    #expect(ArtworkSyncEngine.pauseReason(
        enabled: true, inputs: inputs(satisfied: false), backoffActive: false
    ) == .offline)
    #expect(ArtworkSyncEngine.pauseReason(
        enabled: true, inputs: inputs(constrained: true), backoffActive: false
    ) == .lowDataMode)
    #expect(ArtworkSyncEngine.pauseReason(
        enabled: true, inputs: inputs(expensive: true), backoffActive: false
    ) == .waitingForWiFi)
    #expect(ArtworkSyncEngine.pauseReason(
        enabled: true, inputs: inputs(constrained: true, expensive: true, cellular: true),
        backoffActive: false
    ) == .lowDataMode)
    #expect(ArtworkSyncEngine.pauseReason(
        enabled: true, inputs: inputs(lowPower: true), backoffActive: false
    ) == .lowPowerMode)
    #expect(ArtworkSyncEngine.pauseReason(
        enabled: true, inputs: inputs(), backoffActive: true
    ) == .backoff)
}

@MainActor
@Test func artworkSyncWorkerAndRetryBoundsStayDeterministic() {
    #expect(ArtworkSyncEngine.maxConcurrentWorkers == 4)
    #expect(ArtworkSyncEngine.retryDelay(retryAfter: "9999", failureCount: 0) == 300)
    #expect(ArtworkSyncEngine.retryDelay(retryAfter: nil, failureCount: 1) == 2)
    #expect(ArtworkSyncEngine.retryDelay(retryAfter: nil, failureCount: 2) == 4)
    #expect(ArtworkSyncEngine.retryDelay(retryAfter: nil, failureCount: 100) == 128)
    #expect(!ArtworkSyncEngine.shouldSkip(urlFailureCount: 2))
    #expect(ArtworkSyncEngine.shouldSkip(urlFailureCount: 3))
    #expect(!ArtworkSyncEngine.shouldPauseAfter(consecutiveFailures: 4))
    #expect(ArtworkSyncEngine.shouldPauseAfter(consecutiveFailures: 5))
}

@MainActor
@Test func artworkSyncClassifiesEveryResilienceFailure() {
    #expect(ArtworkSyncEngine.failureClassification(
        ArtworkHTTPError(status: 503, retryAfter: "12")
    ) == .serviceBusy("12"))
    #expect(ArtworkSyncEngine.failureClassification(
        FestivalAPIError.captivePortalOrUnreachable
    ) == .signInRequired)
    #expect(ArtworkSyncEngine.failureClassification(
        URLError(.timedOut)
    ) == .timedOut)
    #expect(ArtworkSyncEngine.failureClassification(
        URLError(.cannotFindHost)
    ) == .unreachable)
    #expect(ArtworkSyncEngine.failureClassification(
        URLError(.networkConnectionLost)
    ) == .server)
    #expect(ArtworkSyncEngine.failureClassification(
        FestivalAPIError.invalidArtwork
    ) == .corrupt)
}

@MainActor
@Test func artworkSyncPresentationUsesCombinedAccessibleProgressCopy() throws {
    let syncing = ArtworkSyncProgress(phase: .syncing, cached: 25, total: 100)
    let presentation = try #require(ArtworkSyncPresentation.content(
        for: syncing, imageArtOnCellular: true
    ))
    #expect(presentation.title == "Syncing")
    #expect(presentation.count == "25 of 100")
    #expect(presentation.percent == 25)
    #expect(presentation.spokenValue == "25%, 25 of 100 covers")

    let paused = try #require(ArtworkSyncPresentation.content(
        for: .init(phase: .paused(.lowDataMode), cached: 3, total: 9),
        imageArtOnCellular: true
    ))
    #expect(paused.title == "Sync Paused")
    #expect(paused.footnote == "Paused — Low Data Mode is on.")
    #expect(ArtworkSyncPresentation.content(
        for: .init(phase: .complete, cached: 9, total: 9),
        imageArtOnCellular: true
    ) == nil)
}

@MainActor
@Test func artworkSyncPresentationCoversNewFailureCopyAndClampedPercent() throws {
    let clamped = try #require(ArtworkSyncPresentation.content(
        for: .init(phase: .syncing, cached: 790, total: 791),
        imageArtOnCellular: true
    ))
    #expect(clamped.percent == 99)
    #expect(clamped.spokenValue.hasPrefix("99%, 790 of 791 covers"))

    let on = try #require(ArtworkSyncPresentation.content(
        for: .init(phase: .paused(.waitingForWiFi), cached: 2, total: 10),
        imageArtOnCellular: true
    ))
    #expect(on.footnote == "Sync resumes on Wi-Fi. Art you view on cellular is still saved.")
    let off = try #require(ArtworkSyncPresentation.content(
        for: .init(phase: .paused(.waitingForWiFi), cached: 2, total: 10),
        imageArtOnCellular: false
    ))
    #expect(off.footnote == "Sync resumes on Wi-Fi, or turn on Sync on Cellular.")

    let cold = try #require(ArtworkSyncPresentation.content(
        for: .init(phase: .paused(.unreachable), cached: 0, total: 0),
        imageArtOnCellular: true
    ))
    #expect(cold.count == "")
    #expect(cold.percent == 0)
    #expect(cold.spokenValue == "Can’t reach Festival Score Tracker right now. Sync retries automatically.")
    #expect(ArtworkSyncPresentation.content(
        for: .init(phase: .paused(.backgrounded), cached: 0, total: 0),
        imageArtOnCellular: true
    ) == nil)

    let unavailable = try #require(ArtworkSyncPresentation.content(
        for: .init(phase: .paused(.itemsUnavailable), cached: 8, total: 9),
        imageArtOnCellular: true
    ))
    #expect(unavailable.title == "Sync Incomplete")
    #expect(unavailable.footnote ==
        "1 cover couldn’t be downloaded. Sync will try again later.")
}

@Test func syncSettingsDefaultsAndResetRestoreOnlyTheirDefaults() throws {
    let defaults = try #require(
        UserDefaults(suiteName: "fst.cache-setting.\(UUID().uuidString)")
    )
    defaults.set(false, forKey: "fst.settings.syncEnabled")
    defaults.set(true, forKey: "fst.settings.syncOnCellular")
    defaults.set(false, forKey: "fst.settings.imageArtOnCellular")
    defaults.set("keep", forKey: "fst.unrelated")
    SettingsRegistry.resetAll(in: defaults)
    #expect(defaults.bool(forKey: "fst.settings.syncEnabled"))
    #expect(!defaults.bool(forKey: "fst.settings.syncOnCellular"))
    #expect(defaults.bool(forKey: "fst.settings.imageArtOnCellular"))
    #expect(defaults.string(forKey: "fst.unrelated") == "keep")
}

@MainActor
@Test func syncStorageModelFormatsEmptyAndPurgeAsZeroKB() {
    let model = SyncStorageModel()
    #expect(model.formatted == "0 KB")
    model.reset()
    #expect(model.bytes == 0)
    #expect(model.formatted == "0 KB")
}

@MainActor
@Test func syncStorageModelSeedsUsageAndRejectsPreResetDelayedUpdates() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-storage-observer-\(UUID().uuidString)")
    let deferCleanup = {
        try? FileManager.default.removeItem(at: root)
    }
    defer { deferCleanup() }
    let disk = ArtworkDiskStore(rootDirectory: root)
    let artwork = ArtworkCache(diskStore: disk)
    let data = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    )!
    let item = SyncArtworkItem(
        songId: "seed", raw: "seed.png",
        sha256: SHA256.hash(data: data).map {
            String(format: "%02x", $0)
        }.joined(),
        bytes: Int64(data.count),
        contentType: "image/png"
    )
    try await artwork.storeSyncObject(data, item: item, contentType: "image/png")
    let model = SyncStorageModel()
    model.observe(nil, artwork: artwork)
    try await Task.sleep(for: .milliseconds(20))
    #expect(model.bytes == Int64(data.count))

    let stream = AsyncStream<Int64>.makeStream()
    model.observe(stream.stream, artwork: artwork)
    try await Task.sleep(for: .milliseconds(20))
    stream.continuation.yield(999_999)
    try await Task.sleep(for: .milliseconds(10))
    model.reset()
    try await Task.sleep(for: .milliseconds(300))
    #expect(model.bytes == 0)
    stream.continuation.finish()
}

@Test func clearConfirmationCopyIsExplicitAndConditional() {
    #expect(ClearSyncedDataConfirmation.title == "Clear Album Art?")
    #expect(ClearSyncedDataConfirmation.confirmLabel == "Clear")
    #expect(ClearSyncedDataConfirmation.cancelLabel == "Cancel")
    #expect(ClearSyncedDataConfirmation.message(syncEnabled: true) ==
        "This will clear your album art from your local device and trigger a re-sync. "
            + "Are you sure you want to continue?")
    #expect(ClearSyncedDataConfirmation.message(syncEnabled: false) ==
        "This will clear your album art from your local device. "
            + "Are you sure you want to continue?")
}

@Test func disableAlbumArtSyncConfirmationExplainsLocalArtRemains() {
    #expect(DisableAlbumArtSyncConfirmation.title == "Disable Album Art Sync?")
    #expect(DisableAlbumArtSyncConfirmation.confirmLabel == "Turn Off")
    #expect(DisableAlbumArtSyncConfirmation.cancelLabel == "Cancel")
    #expect(DisableAlbumArtSyncConfirmation.message.contains("stay here until you clear it manually"))
}

@MainActor
@Test(.serialized, arguments: [true, false])
func explicitClearRefreshesSyncOnlyWhenEnabled(syncEnabled: Bool) async throws {
    let defaults = UserDefaults.standard
    let key = ArtworkSettingsKey.syncEnabled.rawValue
    let original = defaults.object(forKey: key)
    defaults.set(syncEnabled, forKey: key)
    defer {
        if let original {
            defaults.set(original, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-clear-refresh-\(UUID().uuidString)")
        .appendingPathComponent("Artwork/v2")
    defer {
        try? FileManager.default.removeItem(
            at: root.deletingLastPathComponent().deletingLastPathComponent()
        )
    }
    let data = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let disk = ArtworkDiskStore(rootDirectory: root)
    let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
    let artwork = ArtworkCache(diskStore: disk)
    try await artwork.storeSyncObject(
        data,
        item: .init(
            songId: "clear",
            raw: "clear.png",
            sha256: sha,
            bytes: Int64(data.count),
            contentType: "image/png"
        ),
        contentType: "image/png"
    )
    let session = FestivalSession(
        factory: { throw FestivalAPIError.invalidResource },
        artwork: artwork,
        syncStateStore: state
    )
    await session.setArtworkSyncWritesEnabled(syncEnabled)
    await session.clearAllSyncedArtwork()
    #expect(await artwork.storageUsage().bytes == 0)
    #expect(session.syncStorage.bytes == 0)
    #expect(session.artworkSyncWritesEnabled == syncEnabled)
    try await Task.sleep(for: .milliseconds(100))
    if syncEnabled {
        #expect(session.artworkSyncEngine.progress.phase != .disabled)
    } else {
        #expect(session.artworkSyncEngine.progress.phase == .disabled)
    }
}

@Test func settingsResetPreservesStoredArtworkBytes() async throws {
    let defaults = try #require(
        UserDefaults(suiteName: "fst.cache-reset-bytes.\(UUID().uuidString)")
    )
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-reset-bytes-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let disk = ArtworkDiskStore(rootDirectory: root)
    let artwork = ArtworkCache(diskStore: disk)
    let data = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    try await artwork.storeSyncObject(
        data,
        item: .init(
            songId: "reset",
            raw: "reset.png",
            sha256: sha,
            bytes: Int64(data.count),
            contentType: "image/png"
        ),
        contentType: "image/png"
    )
    SettingsRegistry.resetAll(in: defaults)
    #expect(await artwork.storageUsage().bytes == Int64(data.count))
}

@MainActor
@Test func partialPollDelayBacksOffFrom30sTo5mWithoutStopping() {
    #expect(SyncCoordinator.partialPollDelay(attempt: 1) == 30)
    #expect(SyncCoordinator.partialPollDelay(attempt: 2) == 60)
    #expect(SyncCoordinator.partialPollDelay(attempt: 3) == 120)
    #expect(SyncCoordinator.partialPollDelay(attempt: 4) == 240)
    #expect(SyncCoordinator.partialPollDelay(attempt: 5) == 300)
    #expect(SyncCoordinator.partialPollDelay(attempt: 20) == 300)
}

private actor SyncCoordinatorTransport: HTTPTransport {
    private let handler: @Sendable (URLRequest) async throws -> HTTPResult
    private(set) var paths: [String] = []

    init(handler: @escaping @Sendable (URLRequest) async throws -> HTTPResult) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        if let path = request.url?.path { paths.append(path) }
        return try await handler(request)
    }

    func requestedPaths() -> [String] { paths }
}

@MainActor
@Test func downloadSyncItemsFailureSchedulesAnotherPassInsteadOfSticking() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-sync-coord-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let sha = String(repeating: "a", count: 64)
    let transport = SyncCoordinatorTransport { request in
        if request.url?.path == "/api/sync" {
            let version = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "appVersion" })?.value ?? "0.1.0"
            let manifestJSON = """
            {
              "syncVersion": 1,
              "appVersion": "\(version)",
              "cursor": "s1.eyJ2IjoxfQ",
              "domains": {
                "artwork": {
                  "schemaVersion": 1,
                  "status": "ready",
                  "totalCount": 1,
                  "readyCount": 1,
                  "reset": true,
                  "items": [
                    {
                      "songId": "song_a",
                      "raw": "https://cdn.example/a.jpg",
                      "sha256": "\(sha)",
                      "bytes": 128,
                      "contentType": "image/jpeg"
                    }
                  ],
                  "removed": []
                }
              }
            }
            """
            return HTTPResult(
                status: 200,
                data: Data(manifestJSON.utf8),
                headers: ["Content-Type": "application/json", "ETag": "\"sync-v1\""]
            )
        }
        return HTTPResult(status: 500, data: Data(), headers: [:])
    }
    let api = try FestivalAPI(transport: transport)
    let diskStore = ArtworkDiskStore(rootDirectory: root)
    let stateStore = SyncStateStore(rootDirectory: diskStore.syncRootDirectory)
    let session = FestivalSession(
        factory: { api },
        artwork: ArtworkCache(diskStore: diskStore, networkGate: .open()),
        syncStateStore: stateStore
    )
    let coordinator = SyncCoordinator(
        session: session,
        inputProvider: {
            SyncCoordinator.Inputs(
                sceneActive: true, pathKnown: true, pathSatisfied: true,
                constrained: false, expensive: false, lowPower: false,
                syncOnCellular: false
            )
        },
        preferenceProvider: { true }
    )
    coordinator.refresh()
    try await Task.sleep(for: .seconds(4))
    let requested = await transport.requestedPaths()
    #expect(requested.contains("/api/sync"))
    #expect(requested.contains("/api/sync/artwork/\(sha)"))
    #expect(coordinator.progress.phase == ArtworkSyncPhase.paused(.backoff))
    #expect(coordinator.progress.cached == 0)
    #expect(coordinator.progress.total == 1)
    #expect(requested.filter { $0 == "/api/sync/artwork/\(sha)" }.count >= 8)
}

@MainActor
@Test func corruptSyncItemQuarantinesAndCompletesPassAsUnavailable() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-sync-quarantine-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let sha = String(repeating: "c", count: 64)
    let transport = SyncCoordinatorTransport { request in
        if request.url?.path == "/api/sync" {
            let manifest = """
            {"syncVersion":1,"appVersion":"0.1.0","cursor":"s1.ZGVtby",
             "domains":{"artwork":{"schemaVersion":1,"status":"ready",
             "totalCount":1,"readyCount":1,"reset":true,
             "items":[{"songId":"bad","raw":"bad.png","sha256":"\(sha)",
             "bytes":6,"contentType":"image/png"}],"removed":[]}}}
            """
            return HTTPResult(
                status: 200, data: Data(manifest.utf8),
                headers: ["Content-Type": "application/json"]
            )
        }
        return HTTPResult(
            status: 200, data: Data("broken".utf8),
            headers: ["Content-Type": "image/png"]
        )
    }
    let disk = ArtworkDiskStore(rootDirectory: root)
    let session = FestivalSession(
        factory: { try FestivalAPI(transport: transport) },
        artwork: ArtworkCache(diskStore: disk, networkGate: .open()),
        syncStateStore: SyncStateStore(rootDirectory: disk.syncRootDirectory)
    )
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
    coordinator.refresh()
    try await Task.sleep(for: .milliseconds(1_000))
    #expect(coordinator.progress.phase == .paused(.itemsUnavailable))
    #expect(coordinator.progress.cached == 0)
    #expect(coordinator.progress.total == 1)
    #expect(await transport.requestedPaths().filter {
        $0 == "/api/sync/artwork/\(sha)"
    }.count == 3)
}
