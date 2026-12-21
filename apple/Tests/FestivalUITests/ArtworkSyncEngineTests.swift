import CryptoKit
import Foundation
import os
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
@Test func confirmableSettingsToggleGuardsOffAndAllowsOn() {
    var requests = 0
    var isOn = true
    isOn = ConfirmableSettingsToggle.guardedBinding(isOn: isOn, next: false, confirmOff: true) { requests += 1 }
    #expect(isOn && requests == 1)
    isOn = ConfirmableSettingsToggle.guardedBinding(isOn: isOn, next: true, confirmOff: true) { requests += 1 }
    #expect(isOn && requests == 1)
    isOn = false
    isOn = ConfirmableSettingsToggle.guardedBinding(isOn: isOn, next: true, confirmOff: true) { requests += 1 }
    #expect(isOn && requests == 1)
    isOn = ConfirmableSettingsToggle.guardedBinding(isOn: isOn, next: false, confirmOff: false) { requests += 1 }
    #expect(!isOn && requests == 1)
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
    #expect(!ArtworkSyncEngine.shouldCancelForBackground(sceneActive: true))
    #expect(ArtworkSyncEngine.shouldCancelForBackground(sceneActive: false))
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

@MainActor
@Test func artworkSyncPresentationRevealDelayCoversColdBulkAndMicroDelta() {
    let now = ContinuousClock.now
    #expect(ArtworkSyncPresentation.revealDelay(
        for: .init(phase: .syncing, cached: 0, total: 0),
        syncStartedAt: now, now: now, cachedStorageCount: 0
    ) == .zero)
    #expect(ArtworkSyncPresentation.revealDelay(
        for: .init(phase: .syncing, cached: 0, total: 10),
        syncStartedAt: now, now: now, cachedStorageCount: 0
    ) == .zero)
    #expect(ArtworkSyncPresentation.revealDelay(
        for: .init(phase: .syncing, cached: 1, total: 3),
        syncStartedAt: now, now: now, cachedStorageCount: 1
    ) == .seconds(1))
    #expect(ArtworkSyncPresentation.revealDelay(
        for: .init(phase: .syncing, cached: 1, total: 3),
        syncStartedAt: now.advanced(by: .seconds(-2)), now: now,
        cachedStorageCount: 1
    ) == .zero)
    #expect(ArtworkSyncPresentation.revealDelay(
        for: .init(phase: .paused(.offline), cached: 0, total: 0),
        syncStartedAt: nil, now: now, cachedStorageCount: 0
    ) == .zero)
    #expect(ArtworkSyncPresentation.revealDelay(
        for: .init(phase: .complete, cached: 3, total: 3),
        syncStartedAt: nil, now: now, cachedStorageCount: 3
    ) == nil)
}

@MainActor
@Test func artworkSyncPresentationGatesCompletionAndHidesNilContent() {
    let phases: [(ArtworkSyncPhase, ArtworkSyncPhase, Bool)] = [
        (.syncing, .complete, true),
        (.paused(.offline), .complete, true),
        (.syncing, .complete, false),
        (.idle, .complete, true),
        (.complete, .complete, true),
        (.syncing, .idle, true),
    ]
    #expect(phases.map {
        ArtworkSyncPresentation.shouldAnnounceCompletion(
            old: $0.0, new: $0.1, revealed: $0.2
        )
    } == [true, true, false, false, false, false])
    #expect(ArtworkSyncPresentation.appearanceKey(
        for: .init(phase: .syncing, cached: 20, total: 20),
        syncEnabled: true, imageArtOnCellular: true, immediate: false
    ) == "hidden")
    #expect(ArtworkSyncPresentation.revealDelay(
        for: .init(phase: .syncing, cached: 0, total: 3),
        syncStartedAt: ContinuousClock.now,
        cachedStorageCount: 0
    ) == .zero)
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
    for _ in 0..<200 {
        if model.bytes == Int64(data.count) { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(model.bytes == Int64(data.count))

    let stream = AsyncStream<ArtworkStorageSnapshot>.makeStream(
        bufferingPolicy: .bufferingNewest(1)
    )
    model.observe(stream.stream, artwork: artwork)
    try await Task.sleep(for: .milliseconds(20))
    stream.continuation.yield(.init(
        bytes: 999_999, count: 1, generation: 0
    ))
    try await Task.sleep(for: .milliseconds(10))
    model.reset(minimumGeneration: 1)
    try await Task.sleep(for: .milliseconds(300))
    #expect(model.bytes == 0)
    stream.continuation.yield(.init(
        bytes: 123, count: 2, generation: 1
    ))
    for _ in 0..<200 {
        if model.bytes == 123 && model.count == 2 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(model.bytes == 123)
    #expect(model.count == 2)
    stream.continuation.finish()
}

@MainActor
@Test func syncStorageModelDrainsBurstWithinOneThrottleWindow() async throws {
    let artwork = ArtworkCache()
    let stream = AsyncStream<ArtworkStorageSnapshot>.makeStream(
        bufferingPolicy: .bufferingNewest(1)
    )
    let model = SyncStorageModel()
    model.observe(stream.stream, artwork: artwork)
    try await Task.sleep(for: .milliseconds(20))
    for index in 0..<1_000 {
        stream.continuation.yield(.init(
            bytes: Int64(index + 1), count: index + 1, generation: 7
        ))
    }
    for _ in 0..<500 {
        if model.bytes == 1_000 && model.count == 1_000 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(model.bytes == 1_000)
    #expect(model.count == 1_000)
}

@MainActor
@Test func syncStorageModelPublishNowBypassesThrottle() {
    let model = SyncStorageModel()
    model.publishNow(.init(bytes: 11, count: 1, generation: 2))
    model.publishNow(.init(bytes: 22, count: 2, generation: 2))
    #expect(model.bytes == 22)
    #expect(model.count == 2)
    #expect(model.coverCountText == "2 covers")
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
    let suiteName = "fst-clear-refresh-defaults-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    let key = ArtworkSettingsKey.syncEnabled.rawValue
    defaults.set(syncEnabled, forKey: key)
    defer { defaults.removePersistentDomain(forName: suiteName) }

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
        syncStateStore: state,
        artworkSettingsStorage: defaults
    )
    await session.setArtworkSyncWritesEnabled(syncEnabled)
    await session.clearSyncedArtwork()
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

private actor SyncPassProbe {
    private(set) var active = 0
    private(set) var maximumActive = 0
    private(set) var count = 0

    func begin(until released: AsyncStream<Void>) async {
        count += 1
        active += 1
        maximumActive = max(maximumActive, active)
        for await _ in released { break }
        active -= 1
    }

    @MainActor
    private final class SyncProgressRecorder {
        private(set) var phases: [ArtworkSyncPhase] = []
        private(set) var snapshots: [ArtworkSyncProgress] = []

        func observe(_ coordinator: SyncCoordinator) {
            phases.append(coordinator.progress.phase)
            snapshots.append(coordinator.progress)
            withObservationTracking {
                _ = coordinator.progress
            } onChange: { [weak self, weak coordinator] in
                Task { @MainActor [weak self, weak coordinator] in
                    guard let self, let coordinator else { return }
                    self.phases.append(coordinator.progress.phase)
                    self.snapshots.append(coordinator.progress)
                    self.observe(coordinator)
                }
            }
        }
    }

    @MainActor
    fileprivate func waitForArtworkSync(
        timeout: Duration = .seconds(10),
        _ predicate: @escaping @MainActor () -> Bool
    ) async {
        // Count the wait's own requested sleeps rather than wall-clock time so
        // main-actor starvation under `swift test --parallel` cannot exhaust it.
        var spent: Duration = .zero
        var interval: Duration = .milliseconds(10)
        while !predicate(), spent < timeout {
            try? await Task.sleep(for: interval)
            spent += interval
            interval = min(interval * 3 / 2, .milliseconds(100))
        }
        #expect(predicate())
    }

    nonisolated private func fixtureArtworkPNG(index: Int = 0) -> Data {
        if index == 0 {
            return Data(base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
            )!
        }
        return Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="
        )!
    }

    nonisolated private func fixtureSyncItem(
        songId: String, data: Data, raw: String? = nil
    ) -> SyncArtworkItem {
        SyncArtworkItem(
            songId: songId,
            raw: raw ?? "\(songId).png",
            sha256: SHA256.hash(data: data).map {
                String(format: "%02x", $0)
            }.joined(),
            bytes: Int64(data.count),
            contentType: "image/png"
        )
    }

    @MainActor
    @Test func artworkSyncEstimateWorkUsesAuthoritativeManifestAndRawFallback() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-estimate-work-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = ArtworkDiskStore(rootDirectory: root)
        let artwork = ArtworkCache(diskStore: disk, networkGate: .open())
        let state = SyncStateStore()
        let cachedData = fixtureArtworkPNG()
        let cached = fixtureSyncItem(songId: "cached", data: cachedData)
        let missing = SyncArtworkItem(
            songId: "missing", raw: "missing.png",
            sha256: String(repeating: "b", count: 64),
            bytes: 1, contentType: "image/png"
        )
        try await artwork.storeSyncObject(
            cachedData, item: cached, contentType: "image/png"
        )
        _ = await state.apply(
            .init(
                status: .ready, totalCount: 1, readyCount: 1, reset: true,
                items: [cached], removed: []
            ),
            cursor: "s1.ZXN0aW1hdGU", etag: nil
        )
        let session = FestivalSession(
            factory: { throw FestivalAPIError.invalidResource },
            artwork: artwork, syncStateStore: state
        )
        let coordinator = SyncCoordinator(
            session: session,
            preferenceProvider: { true }
        )
        #expect(await coordinator.estimateWork() == nil)

        _ = await state.apply(
            .init(
                status: .ready, totalCount: 2, readyCount: 2, reset: true,
                items: [cached, missing], removed: []
            ),
            cursor: "s1.cmVwYWly", etag: nil
        )
        let repaired = try #require(await coordinator.estimateWork())
        #expect(repaired.cached == 1)
        #expect(repaired.total == 2)
        coordinator.partialPollAttempts = 1
        coordinator.syncTotalCount = 8
        let partial = try #require(await coordinator.estimateWork())
        #expect(partial.cached == 1)
        #expect(partial.total == 8)

        await state.enterLegacyDirect()
        coordinator.updatePoolWithoutEvaluation([
            ArtworkSyncReference(
                url: URL(string: "https://example.com/cached.png")!,
                raw: cached.raw
            )
        ])
        coordinator.partialPollAttempts = 0
        #expect(await coordinator.estimateWork() == nil)

        let directURL = URL(string: "https://example.com/direct.png")!
        try await disk.store(
            cachedData, for: directURL, raw: "direct.png",
            etag: nil, lastModified: nil, contentType: "image/png"
        )
        coordinator.updatePoolWithoutEvaluation([
            ArtworkSyncReference(url: directURL, raw: "direct.png")
        ])
        #expect(await coordinator.estimateWork() == nil)
        coordinator.updatePoolWithoutEvaluation([])
        #expect(await coordinator.estimateWork() == nil)

        let coldSession = FestivalSession(
            factory: { throw FestivalAPIError.invalidResource },
            artwork: ArtworkCache()
        )
        let coldCoordinator = SyncCoordinator(
            session: coldSession,
            preferenceProvider: { true }
        )
        coldCoordinator.updatePoolWithoutEvaluation([
            ArtworkSyncReference(
                url: URL(string: "https://example.com/one.png")!, raw: "one.png"
            ),
            ArtworkSyncReference(
                url: URL(string: "https://example.com/two.png")!, raw: "two.png"
            ),
        ])
        let cold = try #require(
            await coldCoordinator.estimateWork(storageCount: 0)
        )
        #expect(cold.cached == 0 && cold.total == 2)
        coldCoordinator.updatePoolWithoutEvaluation([])
        let emptyCold = try #require(
            await coldCoordinator.estimateWork(storageCount: 0)
        )
        #expect(emptyCold.cached == 0 && emptyCold.total == 0)
    }

    @MainActor
    @Test(arguments: [304, 200])
    func fullySyncedV6NoOpProbeStaysSilent(status: Int) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-silent-probe-\(UUID().uuidString)")
            .appendingPathComponent("Sync/Artwork/v2")
        defer { try? FileManager.default.removeItem(
            at: root.deletingLastPathComponent().deletingLastPathComponent()
        ) }
        let data = fixtureArtworkPNG()
        let item = fixtureSyncItem(songId: "ready", data: data)
        let transport = SyncCoordinatorTransport { request in
            try await Task.sleep(for: .milliseconds(75))
            if status == 304 {
                return HTTPResult(status: 304, data: Data())
            }
            let json = """
            {"syncVersion":1,"appVersion":"0.1.0","cursor":"s1.bm9vcA",
             "domains":{"artwork":{"schemaVersion":1,"status":"ready",
             "totalCount":1,"readyCount":1,"reset":false,"items":[],"removed":[]}}}
            """
            return HTTPResult(
                status: 200, data: Data(json.utf8),
                headers: ["Content-Type": "application/json"]
            )
        }
        let api = try FestivalAPI(transport: transport)
        let disk = ArtworkDiskStore(rootDirectory: root)
        let artwork = ArtworkCache(diskStore: disk, networkGate: .open())
        try await artwork.storeSyncObject(data, item: item, contentType: "image/png")
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        _ = await state.prepare(
            origin: api.serviceOrigin, appVersion: SyncCoordinator.currentAppVersion
        )
        _ = await state.apply(
            .init(
                status: .ready, totalCount: 1, readyCount: 1, reset: true,
                items: [item], removed: []
            ),
            cursor: "s1.cmVhZHk", etag: "\"ready\""
        )
        let session = FestivalSession(
            factory: { api }, artwork: artwork, syncStateStore: state
        )
        session.sourceArtworkPaths = [item.raw]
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
        let recorder = SyncProgressRecorder()
        recorder.observe(coordinator)
        coordinator.refresh()
        await waitForArtworkSync {
            coordinator.progress.phase == .complete
        }
        #expect(recorder.phases.first {
            if case .syncing = $0 { return true }
            if case .paused = $0 { return true }
            return false
        } == nil)
        #expect(coordinator.syncStartedAt == nil)
        let syncRequestCount = await transport.requestedPaths().filter {
            $0 == "/api/sync"
        }.count
        #expect(syncRequestCount == 1)
    }

    @MainActor
    @Test(arguments: [true, false])
    func offlineOrLowPowerOnlyPausesKnownArtworkWork(lowPower: Bool) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-policy-no-work-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let data = fixtureArtworkPNG()
        let cached = fixtureSyncItem(songId: "cached", data: data)
        let missing = SyncArtworkItem(
            songId: "missing", raw: "missing.png",
            sha256: String(repeating: "c", count: 64),
            bytes: Int64(data.count), contentType: "image/png"
        )
        let disk = ArtworkDiskStore(rootDirectory: root)
        let artwork = ArtworkCache(diskStore: disk, networkGate: .open())
        try await artwork.storeSyncObject(data, item: cached, contentType: "image/png")
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        _ = await state.apply(
            .init(
                status: .ready, totalCount: 2, readyCount: 2, reset: true,
                items: [cached, missing], removed: []
            ),
            cursor: "s1.cG9saWN5", etag: nil
        )
        let session = FestivalSession(
            factory: { throw FestivalAPIError.invalidResource },
            artwork: artwork, syncStateStore: state
        )
        session.sourceArtworkPaths = [cached.raw, missing.raw]
        let coordinator = SyncCoordinator(
            session: session,
            inputProvider: {
                .init(
                    sceneActive: true, pathKnown: true,
                    pathSatisfied: lowPower, constrained: false,
                    expensive: false, lowPower: lowPower
                )
            },
            preferenceProvider: { true }
        )
        coordinator.refresh()
        await waitForArtworkSync {
            if case .paused = coordinator.progress.phase { return true }
            return false
        }
        let expected: ArtworkSyncPauseReason = lowPower ? .lowPowerMode : .offline
        #expect(coordinator.progress.phase == ArtworkSyncPhase.paused(expected))
        #expect(coordinator.progress.cached == 1)
        #expect(coordinator.progress.total == 2)

        _ = await state.apply(
            .init(
                status: .ready, totalCount: 1, readyCount: 1, reset: true,
                items: [cached], removed: []
            ),
            cursor: "s1.bm9taXNzaW5n", etag: nil
        )
        session.sourceArtworkPaths = [cached.raw]
        coordinator.refresh()
        await waitForArtworkSync {
            coordinator.progress.phase == .complete
        }
        #expect(coordinator.progress.total == 1)
        #expect(coordinator.hasScheduledRetry)
    }

    @MainActor
    @Test func coldOfflineProgressPausesDirectlyWithoutOpeningSyncing() async throws {
        let session = FestivalSession(
            factory: { try FestivalAPI() }
        )
        session.sourceArtworkPaths = ["cold.png"]
        let coordinator = SyncCoordinator(
            session: session,
            inputProvider: {
                .init(
                    sceneActive: true, pathKnown: true, pathSatisfied: false,
                    constrained: false, expensive: false, lowPower: false
                )
            },
            preferenceProvider: { true }
        )
        let recorder = SyncProgressRecorder()
        recorder.observe(coordinator)
        coordinator.refresh()
        await waitForArtworkSync {
            coordinator.progress.phase == .paused(.offline)
        }
        #expect(!recorder.phases.contains(.syncing))
        #expect(coordinator.progress.cached == 0)
        #expect(coordinator.progress.total == 1)
    }

    @MainActor
    @Test func blockedSyncFailureUsesSceneAndPowerPolicyBeforeOffline() async {
        for (sceneActive, lowPower, expected) in [
            (false, false, ArtworkSyncPauseReason.backgrounded),
            (true, true, ArtworkSyncPauseReason.lowPowerMode),
        ] {
            let gate = ArtworkNetworkGate(open: true)
            gate.update(
                pathKnown: true, pathSatisfied: false, constrained: false,
                expensive: false, lowPower: lowPower, sceneActive: sceneActive
            )
            let session = FestivalSession(
                factory: { throw FestivalAPIError.invalidResource },
                artwork: ArtworkCache(networkGate: gate)
            )
            let coordinator = SyncCoordinator(
                session: session, preferenceProvider: { true }
            )
            coordinator.updatePoolWithoutEvaluation([
                ArtworkSyncReference(
                    url: URL(string: "https://example.com/blocked.png")!,
                    raw: "blocked.png"
                )
            ])
            await coordinator.pauseForSyncFailure(
                FestivalAPIError.artworkNetworkBlocked,
                session: session,
                generation: coordinator.passGeneration
            )
            #expect(coordinator.progress.phase == ArtworkSyncPhase.paused(expected))
            #expect(coordinator.progress.total == 1)
        }
    }

    @MainActor
    @Test(arguments: [
        (knownWork: false, timedOut: false),
        (knownWork: true, timedOut: false),
        (knownWork: false, timedOut: true),
        (knownWork: true, timedOut: true),
    ])
    func manifestFailureIsSilentWithoutWorkAndPausedWithWork(
        knownWork: Bool, timedOut: Bool
    ) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-manifest-failure-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let data = fixtureArtworkPNG()
        let item = fixtureSyncItem(songId: "manifest", data: data)
        let disk = ArtworkDiskStore(rootDirectory: root)
        let artwork = ArtworkCache(diskStore: disk, networkGate: .open())
        if !knownWork {
            try await artwork.storeSyncObject(data, item: item, contentType: "image/png")
        }
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        _ = await state.apply(
            .init(
                status: .ready, totalCount: 1, readyCount: 1, reset: true,
                items: [item], removed: []
            ),
            cursor: "s1.ZmFpbHVyZQ", etag: nil
        )
        let transport = SyncCoordinatorTransport { _ in
            if timedOut {
                throw URLError(.timedOut)
            }
            return HTTPResult(status: 500, data: Data())
        }
        let session = FestivalSession(
            factory: { try FestivalAPI(transport: transport) },
            artwork: artwork, syncStateStore: state
        )
        session.sourceArtworkPaths = [item.raw]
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
        let recorder = SyncProgressRecorder()
        recorder.observe(coordinator)
        coordinator.refresh()
        let expectedReason: ArtworkSyncPauseReason = timedOut ? .timedOut : .backoff
        if knownWork {
            await waitForArtworkSync {
                coordinator.progress.phase == .paused(expectedReason)
            }
            #expect(recorder.phases.contains(.syncing))
            #expect(coordinator.progress.total == 1)
        } else {
            await waitForArtworkSync {
                coordinator.progress.phase == .complete
            }
            #expect(!recorder.phases.contains(.syncing))
            #expect(!recorder.phases.contains {
                if case .paused = $0 { return true }
                return false
            })
        }
        #expect(coordinator.hasScheduledRetry)
    }

    @MainActor
    @Test(arguments: [429, 503])
    func serviceBusyKeepsSyncingAndRetriesWithoutPausedSignal(status: Int) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-service-busy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let data = fixtureArtworkPNG()
        let item = fixtureSyncItem(songId: "busy", data: data)
        let disk = ArtworkDiskStore(rootDirectory: root)
        let artwork = ArtworkCache(diskStore: disk, networkGate: .open())
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        _ = await state.apply(
            .init(
                status: .ready, totalCount: 1, readyCount: 1, reset: true,
                items: [item], removed: []
            ),
            cursor: "s1.YnVzeQ", etag: nil
        )
        let transport = SyncCoordinatorTransport { _ in
            HTTPResult(status: status, data: Data(), headers: ["Retry-After": "1"])
        }
        let session = FestivalSession(
            factory: { try FestivalAPI(transport: transport) },
            artwork: artwork, syncStateStore: state
        )
        session.sourceArtworkPaths = [item.raw]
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
        let recorder = SyncProgressRecorder()
        recorder.observe(coordinator)
        coordinator.refresh()
        await waitForArtworkSync {
            coordinator.hasScheduledRetry
        }
        #expect(coordinator.progress.phase == .syncing)
        #expect(coordinator.progress.total == 1)
        #expect(!recorder.phases.contains {
            if case .paused = $0 { return true }
            return false
        })
    }

    @MainActor
    @Test func partialCacheRepairPublishesAuthoritativeProgressAndOnlyMissingSHA() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-repair-\(UUID().uuidString)")
            .appendingPathComponent("Sync/Artwork/v2")
        defer { try? FileManager.default.removeItem(
            at: root.deletingLastPathComponent().deletingLastPathComponent()
        ) }
        let firstData = fixtureArtworkPNG()
        let secondData = fixtureArtworkPNG(index: 1)
        let first = fixtureSyncItem(songId: "first", data: firstData)
        let second = fixtureSyncItem(songId: "second", data: secondData)
        actor RepairManifestGate {
            private var waiter: CheckedContinuation<Void, Never>?
            private var released = false

            func wait() async {
                if released { return }
                await withCheckedContinuation { waiter = $0 }
            }

            func release() {
                released = true
                waiter?.resume()
                waiter = nil
            }
        }
        let manifestGate = RepairManifestGate()
        let transport = SyncCoordinatorTransport { request in
            if request.url?.path == "/api/sync" {
                await manifestGate.wait()
                return HTTPResult(status: 304, data: Data())
            }
            #expect(request.url?.path == "/api/sync/artwork/\(second.sha256)")
            return HTTPResult(
                status: 200, data: secondData,
                headers: [
                    "Content-Type": "image/png",
                    "Content-Length": "\(secondData.count)",
                ]
            )
        }
        let api = try FestivalAPI(transport: transport)
        let disk = ArtworkDiskStore(rootDirectory: root)
        let artwork = ArtworkCache(diskStore: disk, networkGate: .open())
        try await artwork.storeSyncObject(
            firstData, item: first, contentType: "image/png"
        )
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        _ = await state.prepare(
            origin: api.serviceOrigin, appVersion: SyncCoordinator.currentAppVersion
        )
        _ = await state.apply(
            .init(
                status: .ready, totalCount: 2, readyCount: 2, reset: true,
                items: [first, second], removed: []
            ),
            cursor: "s1.cmVwYWly", etag: "\"repair\""
        )
        let session = FestivalSession(
            factory: { api }, artwork: artwork, syncStateStore: state
        )
        session.sourceArtworkPaths = [first.raw, second.raw]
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
        let recorder = SyncProgressRecorder()
        recorder.observe(coordinator)
        coordinator.refresh()
        await waitForArtworkSync {
            coordinator.progress.phase == .syncing
                && coordinator.progress.cached == 1
                && coordinator.progress.total == 2
                && recorder.phases.contains(.syncing)
        }
        #expect(recorder.phases.contains(.syncing))
        await manifestGate.release()
        await waitForArtworkSync {
            coordinator.progress.phase == .complete
        }
        let paths = await transport.requestedPaths()
        #expect(paths.filter {
            $0 == "/api/sync/artwork/\(first.sha256)"
        }.isEmpty)
        #expect(paths.filter {
            $0 == "/api/sync/artwork/\(second.sha256)"
        }.count == 1)
    }

    @MainActor
    @Test func coldAndPostClearSyncRevealFromZeroAndComplete() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-cold-resync-\(UUID().uuidString)")
            .appendingPathComponent("Sync/Artwork/v2")
        defer { try? FileManager.default.removeItem(
            at: root.deletingLastPathComponent().deletingLastPathComponent()
        ) }
        let data = fixtureArtworkPNG()
        let item = fixtureSyncItem(songId: "cold", data: data)
        let transport = SyncCoordinatorTransport { request in
            if request.url?.path == "/api/sync" {
                let json = """
                {"syncVersion":1,"appVersion":"0.1.0","cursor":"s1.Y29sZA",
                 "domains":{"artwork":{"schemaVersion":1,"status":"ready",
                 "totalCount":1,"readyCount":1,"reset":true,
                 "items":[{"songId":"cold","raw":"\(item.raw)",
                 "sha256":"\(item.sha256)","bytes":\(data.count),
                 "contentType":"image/png"}],"removed":[]}}}
                """
                return HTTPResult(
                    status: 200, data: Data(json.utf8),
                    headers: ["Content-Type": "application/json"]
                )
            }
            try await Task.sleep(for: .milliseconds(30))
            return HTTPResult(
                status: 200, data: data,
                headers: [
                    "Content-Type": "image/png",
                    "Content-Length": "\(data.count)",
                ]
            )
        }
        let disk = ArtworkDiskStore(rootDirectory: root)
        let artwork = ArtworkCache(diskStore: disk, networkGate: .open())
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        let session = FestivalSession(
            factory: { try FestivalAPI(transport: transport) },
            artwork: artwork, syncStateStore: state
        )
        session.sourceArtworkPaths = [item.raw]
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
        await waitForArtworkSync {
            coordinator.progress.phase == .syncing
                && coordinator.progress.cached == 0
                && coordinator.progress.total == 1
        }
        await waitForArtworkSync {
            coordinator.progress.phase == .complete
        }

        await state.clearAll()
        _ = await artwork.clearSyncedArtwork()
        coordinator.refresh()
        await waitForArtworkSync {
            coordinator.progress.phase == .syncing
                && coordinator.progress.cached == 0
                && coordinator.progress.total == 1
        }
        await waitForArtworkSync {
            coordinator.progress.phase == .complete
        }
        let paths = await transport.requestedPaths()
        #expect(paths.filter { $0 == "/api/sync" }.count == 2)
        #expect(paths.filter {
            $0 == "/api/sync/artwork/\(item.sha256)"
        }.count == 2)
    }

    @MainActor
    @Test func microDeltaTimestampsWorkAtK3DiscoveryRatherThanPassStart() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-micro-delta-\(UUID().uuidString)")
            .appendingPathComponent("Sync/Artwork/v2")
        defer { try? FileManager.default.removeItem(
            at: root.deletingLastPathComponent().deletingLastPathComponent()
        ) }
        let firstData = fixtureArtworkPNG()
        let secondData = fixtureArtworkPNG(index: 1)
        let first = fixtureSyncItem(songId: "first", data: firstData)
        let second = fixtureSyncItem(songId: "second", data: secondData)
        let transport = SyncCoordinatorTransport { request in
            if request.url?.path == "/api/sync" {
                try await Task.sleep(for: .milliseconds(120))
                let json = """
                {"syncVersion":1,"appVersion":"0.1.0","cursor":"s1.bWljcm8",
                 "domains":{"artwork":{"schemaVersion":1,"status":"ready",
                 "totalCount":2,"readyCount":2,"reset":false,
                 "items":[{"songId":"second","raw":"\(second.raw)",
                 "sha256":"\(second.sha256)","bytes":\(secondData.count),
                 "contentType":"image/png"}],"removed":[]}}}
                """
                return HTTPResult(
                    status: 200, data: Data(json.utf8),
                    headers: ["Content-Type": "application/json"]
                )
            }
            try await Task.sleep(for: .milliseconds(150))
            return HTTPResult(
                status: 200, data: secondData,
                headers: [
                    "Content-Type": "image/png",
                    "Content-Length": "\(secondData.count)",
                ]
            )
        }
        let api = try FestivalAPI(transport: transport)
        let disk = ArtworkDiskStore(rootDirectory: root)
        let artwork = ArtworkCache(diskStore: disk, networkGate: .open())
        try await artwork.storeSyncObject(
            firstData, item: first, contentType: "image/png"
        )
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        _ = await state.prepare(
            origin: api.serviceOrigin, appVersion: SyncCoordinator.currentAppVersion
        )
        _ = await state.apply(
            .init(
                status: .ready, totalCount: 1, readyCount: 1, reset: true,
                items: [first], removed: []
            ),
            cursor: "s1.Zmlyc3Q", etag: "\"first\""
        )
        let session = FestivalSession(
            factory: { api }, artwork: artwork, syncStateStore: state
        )
        session.sourceArtworkPaths = [first.raw, second.raw]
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
        let passStarted = ContinuousClock.now
        coordinator.refresh()
        try await Task.sleep(for: .milliseconds(40))
        #expect(coordinator.syncStartedAt == nil)
        await waitForArtworkSync {
            coordinator.syncStartedAt != nil
        }
        let stamp = try #require(coordinator.syncStartedAt)
        #expect(stamp - passStarted >= .milliseconds(100))
        await waitForArtworkSync {
            coordinator.progress.phase == .complete
        }
    }

    @MainActor
    @Test func syncOnPromotesViewedCoversBeforeWaitingForWiFi() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-promote-paused-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var firstData = fixtureArtworkPNG()
        firstData.append(contentsOf: [0x10])
        var secondData = fixtureArtworkPNG(index: 1)
        secondData.append(contentsOf: [0x20])
        let thirdData = fixtureArtworkPNG()
        let firstPayload = firstData
        let secondPayload = secondData
        let first = fixtureSyncItem(songId: "first", data: firstData)
        let second = fixtureSyncItem(songId: "second", data: secondData)
        let third = fixtureSyncItem(songId: "third", data: thirdData)
        let artworkTransport = SyncCoordinatorTransport { request in
            switch request.url?.lastPathComponent {
            case first.raw: return HTTPResult(
                status: 200, data: firstPayload,
                headers: ["Content-Type": "image/png"]
            )
            case second.raw: return HTTPResult(
                status: 200, data: secondPayload,
                headers: ["Content-Type": "image/png"]
            )
            default: return HTTPResult(status: 404, data: Data())
            }
        }
        let syncTransport = SyncCoordinatorTransport { request in
            if request.url?.path == "/api/sync" {
                return HTTPResult(status: 304, data: Data())
            }
            return HTTPResult(status: 500, data: Data())
        }
        let api = try FestivalAPI(transport: syncTransport)
        let disk = ArtworkDiskStore(
            rootDirectory: root, writesEnabled: false
        )
        let artwork = ArtworkCache(
            transport: artworkTransport, diskStore: disk,
            networkGate: .open(), writesEnabled: false
        )
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        _ = await state.prepare(
            origin: api.serviceOrigin, appVersion: SyncCoordinator.currentAppVersion
        )
        _ = await state.apply(
            .init(
                status: .ready, totalCount: 3, readyCount: 3, reset: true,
                items: [first, second, third], removed: []
            ),
            cursor: "s1.cGF1c2Vk", etag: "\"paused\""
        )
        let session = FestivalSession(
            factory: { api }, artwork: artwork, syncStateStore: state
        )
        try await Task.sleep(for: .milliseconds(10))
        await session.setArtworkSyncWritesEnabled(false)
        session.sourceArtworkPaths = [first.raw, second.raw, third.raw]
        for (item, data) in [(first, firstData), (second, secondData)] {
            let url = try #require(try api.artworkURL(item.raw))
            _ = try await artwork.load(url, raw: item.raw)
            #expect((try await artwork.load(url, allowNetwork: false)).data == data)
        }
        let coordinator = SyncCoordinator(
            session: session,
            inputProvider: {
                .init(
                    sceneActive: true, pathKnown: true, pathSatisfied: true,
                    constrained: false, expensive: true, lowPower: false
                )
            },
            preferenceProvider: { true }
        )

        coordinator.refresh()
        await waitForArtworkSync {
            coordinator.progress.phase == .paused(.waitingForWiFi)
        }

        #expect(coordinator.progress.cached == 2)
        #expect(coordinator.progress.total == 3)
        #expect(session.syncStorage.count == 2)
        #expect(session.syncStorage.bytes == Int64(
            firstData.count + secondData.count
        ))
        #expect(await artwork.isCached(sha256: first.sha256))
        #expect(await artwork.isCached(sha256: second.sha256))
        #expect(!(await artwork.isCached(sha256: third.sha256)))
        #expect(await syncTransport.requestedPaths().isEmpty)
    }

    @MainActor
    @Test func syncOnDownloadsOnlyUnpromotedSHAsWithoutZeroProgressFlash() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-promote-partial-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var firstData = fixtureArtworkPNG()
        firstData.append(contentsOf: [0x31])
        var secondData = fixtureArtworkPNG(index: 1)
        secondData.append(contentsOf: [0x32])
        var thirdData = fixtureArtworkPNG()
        thirdData.append(contentsOf: [0x33])
        let thirdPayload = thirdData
        let first = fixtureSyncItem(songId: "first", data: firstData)
        let second = fixtureSyncItem(songId: "second", data: secondData)
        let third = fixtureSyncItem(songId: "third", data: thirdData)
        let memory: [String: Data] = [
            first.raw: firstData,
            second.raw: secondData,
        ]
        let artworkTransport = SyncCoordinatorTransport { request in
            guard let path = request.url?.lastPathComponent,
                  let data = memory[path] else {
                return HTTPResult(status: 404, data: Data())
            }
            return HTTPResult(
                status: 200, data: data,
                headers: ["Content-Type": "image/png"]
            )
        }
        let syncTransport = SyncCoordinatorTransport { request in
            if request.url?.path == "/api/sync" {
                return HTTPResult(status: 304, data: Data())
            }
            #expect(request.url?.path == "/api/sync/artwork/\(third.sha256)")
            try await Task.sleep(for: .milliseconds(100))
            return HTTPResult(
                status: 200, data: thirdPayload,
                headers: [
                    "Content-Type": "image/png",
                    "Content-Length": "\(thirdPayload.count)",
                ]
            )
        }
        let api = try FestivalAPI(transport: syncTransport)
        let disk = ArtworkDiskStore(
            rootDirectory: root, writesEnabled: false
        )
        let artwork = ArtworkCache(
            transport: artworkTransport, diskStore: disk,
            networkGate: .open(), writesEnabled: false
        )
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        _ = await state.prepare(
            origin: api.serviceOrigin, appVersion: SyncCoordinator.currentAppVersion
        )
        _ = await state.apply(
            .init(
                status: .ready, totalCount: 3, readyCount: 3, reset: true,
                items: [first, second, third], removed: []
            ),
            cursor: "s1.cGFydGlhbA", etag: "\"partial\""
        )
        let session = FestivalSession(
            factory: { api }, artwork: artwork, syncStateStore: state
        )
        try await Task.sleep(for: .milliseconds(10))
        await session.setArtworkSyncWritesEnabled(false)
        session.sourceArtworkPaths = [first.raw, second.raw, third.raw]
        for (item, data) in memory {
            let url = try #require(try api.artworkURL(item))
            #expect((try await artwork.load(url, raw: item)).data == data)
        }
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
        let recorder = SyncProgressRecorder()
        recorder.observe(coordinator)

        coordinator.refresh()
        await waitForArtworkSync {
            coordinator.progress.phase == .syncing
                && coordinator.progress.cached == 2
                && coordinator.progress.total == 3
        }
        #expect(!recorder.snapshots.contains {
            $0.phase == .syncing && $0.cached == 0
        })
        await waitForArtworkSync {
            coordinator.progress.phase == .complete
        }

        #expect(recorder.phases.contains(.syncing))
        #expect(await syncTransport.requestedPaths().filter {
            $0 == "/api/sync/artwork/\(first.sha256)"
                || $0 == "/api/sync/artwork/\(second.sha256)"
        }.isEmpty)
        #expect(await syncTransport.requestedPaths().filter {
            $0 == "/api/sync/artwork/\(third.sha256)"
        }.count == 1)
    }

    @MainActor
    @Test func fullyPromotedCatalogueCompletesWithoutProgressReveal() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-promote-complete-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let data = (0..<3).map { index -> Data in
            var value = fixtureArtworkPNG()
            value.append(contentsOf: [0x40 + UInt8(index)])
            return value
        }
        let items = data.enumerated().map {
            fixtureSyncItem(songId: "song-\($0.offset)", data: $0.element)
        }
        let memory = Dictionary(
            uniqueKeysWithValues: zip(items.map(\.raw), data)
        )
        let artworkTransport = SyncCoordinatorTransport { request in
            guard let path = request.url?.lastPathComponent,
                  let data = memory[path] else {
                return HTTPResult(status: 404, data: Data())
            }
            return HTTPResult(
                status: 200, data: data,
                headers: ["Content-Type": "image/png"]
            )
        }
        let syncTransport = SyncCoordinatorTransport { request in
            #expect(request.url?.path == "/api/sync")
            return HTTPResult(status: 304, data: Data())
        }
        let api = try FestivalAPI(transport: syncTransport)
        let disk = ArtworkDiskStore(
            rootDirectory: root, writesEnabled: false
        )
        let artwork = ArtworkCache(
            transport: artworkTransport, diskStore: disk,
            networkGate: .open(), writesEnabled: false
        )
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        _ = await state.prepare(
            origin: api.serviceOrigin, appVersion: SyncCoordinator.currentAppVersion
        )
        _ = await state.apply(
            .init(
                status: .ready, totalCount: items.count, readyCount: items.count,
                reset: true, items: items, removed: []
            ),
            cursor: "s1.Y29tcGxldGU", etag: "\"complete\""
        )
        let session = FestivalSession(
            factory: { api }, artwork: artwork, syncStateStore: state
        )
        try await Task.sleep(for: .milliseconds(10))
        await session.setArtworkSyncWritesEnabled(false)
        session.sourceArtworkPaths = items.map(\.raw)
        for (raw, bytes) in memory {
            let url = try #require(try api.artworkURL(raw))
            #expect((try await artwork.load(url, raw: raw)).data == bytes)
        }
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
        let recorder = SyncProgressRecorder()
        recorder.observe(coordinator)

        coordinator.refresh()
        await waitForArtworkSync {
            coordinator.progress.phase == .complete
        }

        #expect(!recorder.phases.contains(.syncing))
        #expect(!recorder.phases.contains {
            if case .paused = $0 { return true }
            return false
        })
        #expect(coordinator.syncStartedAt == nil)
        #expect(session.syncStorage.count == 3)
        #expect(await syncTransport.requestedPaths() == ["/api/sync"])
    }

    @MainActor
    @Test func promotedMismatchFallsBackToMirrorDownload() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-promote-mismatch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var residentData = fixtureArtworkPNG()
        residentData.append(contentsOf: [0x51])
        var mirroredData = fixtureArtworkPNG(index: 1)
        mirroredData.append(contentsOf: [0x52, 0x53])
        let residentPayload = residentData
        let mirroredPayload = mirroredData
        let item = fixtureSyncItem(songId: "mismatch", data: mirroredData)
        let artworkTransport = SyncCoordinatorTransport { _ in
            HTTPResult(
                status: 200, data: residentPayload,
                headers: ["Content-Type": "image/png"]
            )
        }
        let syncTransport = SyncCoordinatorTransport { request in
            if request.url?.path == "/api/sync" {
                return HTTPResult(status: 304, data: Data())
            }
            #expect(request.url?.path == "/api/sync/artwork/\(item.sha256)")
            return HTTPResult(
                status: 200, data: mirroredPayload,
                headers: [
                    "Content-Type": "image/png",
                    "Content-Length": "\(mirroredPayload.count)",
                ]
            )
        }
        let api = try FestivalAPI(transport: syncTransport)
        let disk = ArtworkDiskStore(
            rootDirectory: root, writesEnabled: false
        )
        let artwork = ArtworkCache(
            transport: artworkTransport, diskStore: disk,
            networkGate: .open(), writesEnabled: false
        )
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        _ = await state.prepare(
            origin: api.serviceOrigin, appVersion: SyncCoordinator.currentAppVersion
        )
        _ = await state.apply(
            .init(
                status: .ready, totalCount: 1, readyCount: 1, reset: true,
                items: [item], removed: []
            ),
            cursor: "s1.bWlzbWF0Y2g", etag: "\"mismatch\""
        )
        let session = FestivalSession(
            factory: { api }, artwork: artwork, syncStateStore: state
        )
        try await Task.sleep(for: .milliseconds(10))
        await session.setArtworkSyncWritesEnabled(false)
        session.sourceArtworkPaths = [item.raw]
        let url = try #require(try api.artworkURL(item.raw))
        #expect((try await artwork.load(url, raw: item.raw)).data == residentData)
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
        await waitForArtworkSync {
            coordinator.progress.phase == .complete
        }

        #expect(await artwork.isCached(sha256: item.sha256))
        #expect(await syncTransport.requestedPaths().filter {
            $0 == "/api/sync/artwork/\(item.sha256)"
        }.count == 1)
        #expect(session.syncStorage.count == 1)
    }

    @MainActor
    @Test func clearDuringMemoryPromotionLeavesNoArtworkBytes() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-promote-clear-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let references = (0..<256).map {
            ArtworkSyncReference(
                url: URL(string: "https://example.com/art-\($0).png")!,
                raw: "art-\($0).png"
            )
        }
        let payloads = Dictionary(uniqueKeysWithValues: references.map {
            reference -> (URL, Data) in
            var bytes = fixtureArtworkPNG()
            let index = Int(reference.url.deletingPathExtension()
                .lastPathComponent.split(separator: "-").last!)!
            bytes.append(contentsOf: [
                UInt8(index & 0xFF), UInt8((index >> 8) & 0xFF),
            ])
            return (reference.url, bytes)
        })
        let artworkTransport = SyncCoordinatorTransport { request in
            guard let url = request.url, let data = payloads[url] else {
                return HTTPResult(status: 404, data: Data())
            }
            return HTTPResult(
                status: 200, data: data,
                headers: ["Content-Type": "image/png"]
            )
        }
        let disk = ArtworkDiskStore(
            rootDirectory: root, writesEnabled: false
        )
        let artwork = ArtworkCache(
            transport: artworkTransport, diskStore: disk,
            networkGate: .open(), writesEnabled: false
        )
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        let session = FestivalSession(
            factory: { try FestivalAPI() },
            artwork: artwork, syncStateStore: state
        )
        try await Task.sleep(for: .milliseconds(10))
        await session.setArtworkSyncWritesEnabled(false)
        for reference in references {
            _ = try await artwork.load(reference.url, raw: reference.raw)
        }
        await session.setArtworkSyncWritesEnabled(true)
        actor ClearPromotionGate {
            private var entered = false
            private var enteredWaiter: CheckedContinuation<Void, Never>?
            private var released = false
            private var releaseWaiter: CheckedContinuation<Void, Never>?

            func pause() async {
                entered = true
                enteredWaiter?.resume()
                enteredWaiter = nil
                if !released {
                    await withCheckedContinuation { releaseWaiter = $0 }
                }
            }

            func waitUntilEntered() async {
                if entered { return }
                await withCheckedContinuation { enteredWaiter = $0 }
            }

            func release() {
                released = true
                releaseWaiter?.resume()
                releaseWaiter = nil
            }
        }
        let gate = ClearPromotionGate()
        await artwork.setDebugPromotionPauseHook { await gate.pause() }
        let promotion = Task { @MainActor in
            await session.promoteMemoryArtwork(references: references)
        }
        await gate.waitUntilEntered()
        await artwork.setDebugPromotionPauseHook(nil)
        #expect(await session.clearSyncedArtwork())
        await gate.release()
        let report = await promotion.value

        #expect(report.interrupted == 1)
        #expect(await artwork.storageSnapshot().count == 0)
        #expect(await artwork.storageUsage().bytes == 0)
    }

    @MainActor
    @Test func syncStorageRefreshKeepsObservingSubsequentStreamUpdates() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-storage-stream-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let data1 = fixtureArtworkPNG()
        var data2 = fixtureArtworkPNG()
        data2.append(contentsOf: [0x99])
        let disk = ArtworkDiskStore(rootDirectory: root, writesEnabled: true)
        let artwork = ArtworkCache(
            diskStore: disk, networkGate: .open(), writesEnabled: true
        )
        let model = SyncStorageModel()
        model.observe(await artwork.storageSnapshotUpdates(), artwork: artwork)

        let item1 = fixtureSyncItem(songId: "stream-1", data: data1)
        try await artwork.storeSyncObject(data1, item: item1, contentType: "image/png")
        await model.refresh(artwork: artwork)
        #expect(model.count == 1)

        // After refresh(), the single AsyncStream consumer must still receive later writes.
        let item2 = fixtureSyncItem(songId: "stream-2", data: data2)
        try await artwork.storeSyncObject(data2, item: item2, contentType: "image/png")
        await waitForArtworkSync {
            model.count == 2
        }
        #expect(model.count == 2)
        #expect(model.bytes >= Int64(data1.count + data2.count))
    }

    func values() -> (count: Int, maximumActive: Int) {
        (count, maximumActive)
    }
}

@MainActor
@Test func artworkSyncCoalescesOverlappingEvaluationsIntoSerialPasses() async throws {
    let probe = SyncPassProbe()
    let (release, gate) = AsyncStream<Void>.makeStream()
    defer { gate.finish() }
    let transport = SyncCoordinatorTransport { request in
        if request.url?.path == "/api/sync" {
            await probe.begin(until: release)
            return HTTPResult(status: 404, data: Data())
        }
        return HTTPResult(status: 404, data: Data())
    }
    let api = try FestivalAPI(transport: transport)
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
    coordinator.refresh()
    for _ in 0..<100 {
        if await probe.values().count == 1 { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(await probe.values().count == 1)
    coordinator.refresh()
    #expect(coordinator.rerunRequested && coordinator.passGeneration == 1)
    gate.finish()
    await probe.waitForArtworkSync { coordinator.passGeneration >= 2 }

    let values = await probe.values()
    #expect(values.count == 1)
    #expect(values.maximumActive == 1)
    #expect(coordinator.passGeneration == 2)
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
    var backoffSpent: Duration = .zero
    while backoffSpent < .seconds(15) {
        let paths = await transport.requestedPaths()
        if paths.filter({ $0 == "/api/sync/artwork/\(sha)" }).count >= 8,
           coordinator.progress.phase == ArtworkSyncPhase.paused(.backoff) {
            break
        }
        try await Task.sleep(for: .milliseconds(50))
        backoffSpent += .milliseconds(50)
    }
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
    var quarantineSpent: Duration = .zero
    while coordinator.progress.phase != .paused(.itemsUnavailable),
          quarantineSpent < .seconds(15) {
        try await Task.sleep(for: .milliseconds(25))
        quarantineSpent += .milliseconds(25)
    }
    #expect(coordinator.progress.phase == .paused(.itemsUnavailable))
    #expect(coordinator.progress.cached == 0)
    #expect(coordinator.progress.total == 1)
    #expect(await transport.requestedPaths().filter {
        $0 == "/api/sync/artwork/\(sha)"
    }.count == 3)
}

@MainActor
@Test func readyV6ItemsDefineAuthoritativeCompletionAndSettleStorage() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-sync-ready-\(UUID().uuidString)")
        .appendingPathComponent("Sync/Artwork/v2", isDirectory: true)
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    ) }
    let data = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let sha = SHA256.hash(data: data).map {
        String(format: "%02x", $0)
    }.joined()
    let transport = SyncCoordinatorTransport { request in
        if request.url?.path == "/api/sync" {
            let manifest = """
            {"syncVersion":1,"appVersion":"0.1.0","cursor":"s1.cmVhZHk",
             "domains":{"artwork":{"schemaVersion":1,"status":"ready",
             "totalCount":5,"readyCount":1,"reset":true,
             "items":[{"songId":"ready","raw":"ready.png","sha256":"\(sha)",
             "bytes":\(data.count),"contentType":"image/png"}],"removed":[]}}}
            """
            return HTTPResult(
                status: 200, data: Data(manifest.utf8),
                headers: ["Content-Type": "application/json"]
            )
        }
        return HTTPResult(
            status: 200, data: data, headers: [
                "Content-Type": "image/png",
                "Content-Length": "\(data.count)",
            ]
        )
    }
    let disk = ArtworkDiskStore(rootDirectory: root)
    let artwork = ArtworkCache(diskStore: disk, networkGate: .open())
    let session = FestivalSession(
        factory: { try FestivalAPI(transport: transport) },
        artwork: artwork,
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
    for _ in 0..<200 {
        if coordinator.progress.phase == .complete { break }
        try? await Task.sleep(for: .milliseconds(10))
    }

    #expect(coordinator.progress.phase == .complete)
    #expect(coordinator.progress.cached == 1)
    #expect(coordinator.progress.total == 1)
    #expect(session.syncStorage.bytes == Int64(data.count))
    #expect(session.syncStorage.count == 1)
}

@Test @MainActor func policyCancellationCancelsInFlightSHADownloadBeforePersistence() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-sha-cancel-\(UUID().uuidString)")
        .appendingPathComponent("Sync/Artwork/v2", isDirectory: true)
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    ) }
    let data = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let sha = SHA256.hash(data: data).map {
        String(format: "%02x", $0)
    }.joined()
    let started = OSAllocatedUnfairLock(initialState: false)
    let transport = SyncCoordinatorTransport { request in
        if request.url?.path == "/api/sync" {
            let manifest = """
            {"syncVersion":1,"appVersion":"0.1.0","cursor":"s1.c2hh",
             "domains":{"artwork":{"schemaVersion":1,"status":"ready",
             "totalCount":1,"readyCount":1,"reset":true,
             "items":[{"songId":"slow","raw":"slow.png","sha256":"\(sha)",
             "bytes":\(data.count),"contentType":"image/png"}],"removed":[]}}}
            """
            return HTTPResult(
                status: 200, data: Data(manifest.utf8),
                headers: ["Content-Type": "application/json"]
            )
        }
        started.withLock { $0 = true }
        try await Task.sleep(for: .seconds(5))
        return HTTPResult(
            status: 200, data: data, headers: [
                "Content-Type": "image/png",
                "Content-Length": "\(data.count)",
            ]
        )
    }
    let disk = ArtworkDiskStore(rootDirectory: root)
    let artwork = ArtworkCache(diskStore: disk, networkGate: .open())
    let session = FestivalSession(
        factory: { try FestivalAPI(transport: transport) },
        artwork: artwork,
        syncStateStore: SyncStateStore(rootDirectory: disk.syncRootDirectory)
    )
    let item = SyncArtworkItem(
        songId: "slow", raw: "slow.png", sha256: sha,
        bytes: Int64(data.count), contentType: "image/png"
    )
    let worker = Task { @MainActor in
        try await session.ensureSyncObject(item, allowsCellular: true)
    }
    for _ in 0..<100 where !started.withLock({ $0 }) {
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(started.withLock { $0 })
    session.cancelSyncObjectLoads()
    worker.cancel()
    _ = try? await worker.value
    try? await Task.sleep(for: .milliseconds(50))

    #expect(!(await artwork.isCached(sha256: sha)))
    #expect(await artwork.storageSnapshot().count == 0)
}
