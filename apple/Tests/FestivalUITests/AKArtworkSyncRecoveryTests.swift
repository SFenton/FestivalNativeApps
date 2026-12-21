#if os(macOS)
import CryptoKit
import Foundation
import Testing
import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

private struct AKArtworkRecoveryManifest: Sendable {
    let cursor: String
    let etag: String?
    let status: SyncArtworkDomain.Status
    let items: [SyncArtworkItem]
    let removed: [String]
    let reset: Bool
    let total: Int
    let position: String?

    init(
        _ cursor: String, status: SyncArtworkDomain.Status = .ready,
        items: [SyncArtworkItem], removed: [String] = [], reset: Bool = false,
        total: Int? = nil, position: String? = nil
    ) {
        self.cursor = "s1.\(cursor)"
        self.etag = "\"\(cursor)\""
        self.status = status
        self.items = items
        self.removed = removed
        self.reset = reset
        self.total = total ?? items.count
        self.position = position
    }

    func response(version: String) throws -> HTTPResult {
        var domain: [String: Any] = [
            "schemaVersion": 1, "status": status.rawValue, "totalCount": total,
            "readyCount": items.count, "reset": reset, "removed": removed,
            "items": items.map { [
                "songId": $0.songId, "raw": $0.raw, "sha256": $0.sha256,
                "bytes": Int($0.bytes), "contentType": $0.contentType,
            ] },
        ]
        if let position { domain["position"] = position }
        let data = try JSONSerialization.data(withJSONObject: [
            "syncVersion": 1, "appVersion": version, "cursor": cursor,
            "domains": ["artwork": domain],
        ])
        return HTTPResult(status: 200, data: data, headers: [
            "Content-Type": "application/json", "ETag": etag ?? "",
        ])
    }

    var domain: SyncArtworkDomain {
        SyncArtworkDomain(
            status: status, totalCount: total, readyCount: items.count,
            reset: reset, items: items, removed: removed, position: position
        )
    }
}

private actor AKArtworkRecoveryTransport: HTTPTransport {
    struct Request: Sendable {
        let path: String
        let cursor: String?
        let etag: String?
        let domain: String?
    }

    private var manifest: AKArtworkRecoveryManifest?
    private var manifestStatus = 404
    private var unavailableManifest = false
    private var notModified = false
    private var objects: [String: Data] = [:]
    private var legacy: [String: Data] = [:]
    private var held: String?
    private var entered = Set<String>()
    private var cancelled = Set<String>()
    private(set) var requests: [Request] = []

    func setManifest(_ manifest: AKArtworkRecoveryManifest, status: Int = 200) {
        self.manifest = manifest
        manifestStatus = status
    }

    func setManifestUnavailable() { unavailableManifest = true }
    func setNotModified(_ value: Bool) { notModified = value }
    func setObject(_ item: SyncArtworkItem, data: Data) { objects[item.sha256] = data }
    func setLegacy(_ raw: String, data: Data) { legacy[raw] = data }
    func hold(_ sha: String?) { held = sha }
    func didEnter(_ sha: String) -> Bool { entered.contains(sha) }
    func didCancel(_ sha: String) -> Bool { cancelled.contains(sha) }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, url.host == "127.0.0.1" else {
            throw FestivalAPIError.invalidResource
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        requests.append(Request(
            path: url.path, cursor: query?.first { $0.name == "cursor" }?.value,
            etag: request.value(forHTTPHeaderField: "If-None-Match"),
            domain: query?.first { $0.name == "domains" }?.value
        ))
        if url.path == "/api/sync" {
            if manifestStatus == 503 {
                return HTTPResult(status: 503, data: Data(), headers: ["Retry-After": "1"])
            }
            if unavailableManifest {
                let version = query?.first { $0.name == "appVersion" }?.value ?? "0.1.0"
                let data = Data("""
                {"syncVersion":1,"appVersion":"\(version)","cursor":"s1.unavailable",
                 "domains":{"artwork":{"schemaVersion":1,"status":"unavailable",
                 "totalCount":0,"readyCount":0,"reset":false,"items":[],"removed":[]}}}
                """.utf8)
                return HTTPResult(status: 200, data: data, headers: [
                    "Content-Type": "application/json",
                ])
            }
            if notModified { return HTTPResult(status: 304, data: Data()) }
            guard let manifest, manifestStatus == 200 else {
                return HTTPResult(status: manifestStatus, data: Data())
            }
            let version = query?.first { $0.name == "appVersion" }?.value ?? "0.1.0"
            return try manifest.response(version: version)
        }
        if url.path.hasPrefix("/api/sync/artwork/") {
            let sha = url.lastPathComponent
            entered.insert(sha)
            if held == sha {
                do {
                    try await Task.sleep(for: .seconds(20))
                } catch is CancellationError {
                    cancelled.insert(sha)
                    throw CancellationError()
                }
            }
            guard let data = objects[sha] else {
                return HTTPResult(status: 404, data: Data())
            }
            return HTTPResult(status: 200, data: data, headers: [
                "Content-Type": "image/png", "Content-Length": "\(data.count)",
            ])
        }
        if let data = legacy[url.path] {
            return HTTPResult(status: 200, data: data, headers: [
                "Content-Type": "image/png", "Content-Length": "\(data.count)",
            ])
        }
        return HTTPResult(status: 404, data: Data())
    }
}

@MainActor
private final class AKArtworkRecoveryFixture {
    let root: URL
    let disk: ArtworkDiskStore
    let artwork: ArtworkCache
    let state: SyncStateStore
    let transport: AKArtworkRecoveryTransport
    let api: FestivalAPI
    let session: FestivalSession
    let suite: String
    lazy var engine = ArtworkSyncEngine(
        session: session,
        inputProvider: { [weak self] in
            self?.inputs ?? .init(
                sceneActive: true, pathKnown: true, pathSatisfied: true,
                constrained: false, expensive: false, lowPower: false
            )
        },
        preferenceProvider: { [weak self] in self?.preference ?? false }
    )
    private var preference = true
    private var inputs = ArtworkSyncEngine.Inputs(
        sceneActive: true, pathKnown: true, pathSatisfied: true,
        constrained: false, expensive: false, lowPower: false
    )

    init() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-ak-artwork-recovery-\(UUID().uuidString)")
            .appendingPathComponent("Sync/Artwork/v2")
        let disk = ArtworkDiskStore(rootDirectory: root)
        let transport = AKArtworkRecoveryTransport()
        let artwork = ArtworkCache(
            transport: transport, diskStore: disk, networkGate: .open()
        )
        let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
        let api = try FestivalAPI(
            baseURL: #require(URL(string: "http://127.0.0.1:8765")),
            transport: transport
        )
        let suite = "fst-ak-artwork-recovery-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        self.root = root
        self.disk = disk
        self.transport = transport
        self.artwork = artwork
        self.state = state
        self.api = api
        self.suite = suite
        session = FestivalSession(
            factory: { api }, artwork: artwork, syncStateStore: state,
            artworkSettingsStorage: defaults
        )
    }

    func clean() {
        engine.cancelForClear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(
            at: root.deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent()
        )
    }

    func setEnabled(_ value: Bool) {
        preference = value
        UserDefaults(suiteName: suite)?.set(value, forKey: "fst.settings.syncEnabled")
    }

    func setGate(
        active: Bool = true, satisfied: Bool = true, constrained: Bool = false,
        expensive: Bool = false, lowPower: Bool = false
    ) {
        inputs = .init(
            sceneActive: active, pathKnown: true, pathSatisfied: satisfied,
            constrained: constrained, expensive: expensive, lowPower: lowPower
        )
        artwork.networkGate.update(
            pathKnown: true, pathSatisfied: satisfied, constrained: constrained,
            expensive: expensive, lowPower: lowPower, sceneActive: active
        )
    }

    func seed(_ manifest: AKArtworkRecoveryManifest) async {
        _ = await state.prepare(origin: api.serviceOrigin, appVersion: ArtworkSyncEngine.currentAppVersion)
        _ = await state.apply(manifest.domain, cursor: manifest.cursor, etag: manifest.etag)
    }

    func store(_ item: SyncArtworkItem, data: Data) async throws {
        await session.setArtworkSyncWritesEnabled(true)
        try await artwork.storeSyncObject(data, item: item, contentType: "image/png")
    }

    func url(_ raw: String) throws -> URL { try #require(try api.artworkURL(raw)) }
}

private func akArtworkRecoveryRaw(_ name: String) -> String { "/__fixture__/art/\(name).png" }

private func akArtworkRecoveryItem(_ name: String, variant: UInt8 = 0) throws -> (SyncArtworkItem, Data) {
    var data = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    if variant > 0 { data.append(variant) }
    let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    return (SyncArtworkItem(
        songId: name, raw: akArtworkRecoveryRaw(name), sha256: sha,
        bytes: Int64(data.count), contentType: "image/png"
    ), data)
}

@MainActor
private func akArtworkRecoveryWait(_ predicate: @MainActor () async -> Bool) async {
    var elapsed: Duration = .zero
    var interval: Duration = .milliseconds(10)
    while !(await predicate()), elapsed < .seconds(10) {
        try? await Task.sleep(for: interval)
        elapsed += interval
        interval = min(interval * 3 / 2, .milliseconds(100))
    }
    #expect(await predicate())
}

// MARK: - Publication and cache

@MainActor
@Test func akArtworkSyncRolloverReusesCanonicalArtAndPrunesReplacedObjects() async throws {
    let fixture = try AKArtworkRecoveryFixture()
    defer { fixture.clean() }
    let (old, oldBytes) = try akArtworkRecoveryItem("old", variant: 1)
    let (same, sameBytes) = try akArtworkRecoveryItem("same", variant: 2)
    let (replacement, replacementBytes) = try akArtworkRecoveryItem("old", variant: 3)
    let (new, newBytes) = try akArtworkRecoveryItem("new", variant: 4)
    await fixture.transport.setObject(old, data: oldBytes)
    await fixture.transport.setObject(same, data: sameBytes)
    await fixture.transport.setObject(replacement, data: replacementBytes)
    await fixture.transport.setObject(new, data: newBytes)
    await fixture.transport.setManifest(.init(
        "first", items: [old, same], reset: true, position: "epoch.1"
    ))
    fixture.session.publicationId = 1
    fixture.session.reconcileArtworkPaths([old.raw, same.raw])
    fixture.engine.refresh()
    await akArtworkRecoveryWait { fixture.engine.progress.phase == .complete }
    #expect(fixture.engine.progress.cached == 2)
    #expect(await fixture.artwork.isCached(sha256: old.sha256))
    #expect(await fixture.artwork.isCached(sha256: same.sha256))

    await fixture.transport.setManifest(.init(
        "second", items: [replacement, new], position: "epoch.2"
    ))
    fixture.session.publicationId = 2
    fixture.session.reconcileArtworkPaths([same.raw, replacement.raw, new.raw])
    fixture.engine.requestRerun()
    await akArtworkRecoveryWait {
        fixture.engine.progress.phase == .complete && fixture.engine.progress.total == 3
    }

    let state = await fixture.session.syncSnapshot()
    #expect(state.itemsBySongId["same"] == same)
    #expect(state.itemsBySongId["old"] == replacement)
    #expect(state.itemsBySongId["new"] == new)
    #expect(state.position == "epoch.2")
    #expect(state.cursor == "s1.second")
    #expect(fixture.session.publicationId == 2)
    #expect(!(await fixture.artwork.isCached(sha256: old.sha256)))
    #expect(await fixture.artwork.isCached(sha256: same.sha256))
    #expect(await fixture.artwork.isCached(sha256: replacement.sha256))
    #expect(await fixture.artwork.isCached(sha256: new.sha256))
    #expect(fixture.session.artworkCatalogRevision == 2)
    let requests = await fixture.transport.requests
    #expect(requests.filter { $0.path == "/api/sync" }.map(\.cursor) == [nil, "s1.first"])
    #expect(requests.filter { $0.path == "/api/sync" }.map(\.etag) == [nil, "\"first\""])
    #expect(requests.filter { $0.path == "/api/sync" }.allSatisfy { $0.domain == "artwork" })
    #expect(requests.filter { $0.path.hasSuffix(same.sha256) }.count == 1)
    #expect(requests.filter { $0.path.hasSuffix(replacement.sha256) }.count == 1)
    #expect(requests.filter { $0.path.hasSuffix(new.sha256) }.count == 1)
}

@MainActor
@Test func akArtworkSyncHintsIgnoreDisabledGatedAndCurrentPositionsThenProbeBehindTarget() async throws {
    let fixture = try AKArtworkRecoveryFixture()
    defer { fixture.clean() }
    let (item, data) = try akArtworkRecoveryItem("hint", variant: 1)
    try await fixture.store(item, data: data)
    await fixture.seed(.init("hint", items: [item], reset: true, position: "epoch.1"))
    await fixture.transport.setNotModified(true)
    fixture.engine.refresh()
    await akArtworkRecoveryWait { fixture.engine.progress.phase == .complete }
    let current = try SyncPosition(rawValue: "epoch.1")
    let target = try SyncPosition(rawValue: "epoch.2")
    let hint = SyncHint(seq: 1, publicationId: 2, positions: ["artwork": target], spreadMs: 0, isHello: false)

    fixture.setEnabled(false)
    fixture.engine.hint(hint, spreadMs: 0)
    try await Task.sleep(for: .milliseconds(100))
    #expect(await fixture.transport.requests.filter { $0.path == "/api/sync" }.count == 1)

    fixture.setEnabled(true)
    fixture.setGate(satisfied: false)
    fixture.engine.hint(hint, spreadMs: 0)
    try await Task.sleep(for: .milliseconds(100))
    #expect(await fixture.transport.requests.filter { $0.path == "/api/sync" }.count == 1)

    fixture.setGate()
    fixture.engine.hint(
        SyncHint(seq: 2, publicationId: 2, positions: ["artwork": current], spreadMs: 0, isHello: false),
        spreadMs: 0
    )
    try await Task.sleep(for: .milliseconds(100))
    #expect(await fixture.transport.requests.filter { $0.path == "/api/sync" }.count == 1)

    await fixture.transport.setNotModified(false)
    await fixture.transport.setManifest(.init("hint-next", items: [item], position: "epoch.2"))
    fixture.engine.hint(hint, spreadMs: 0)
    await akArtworkRecoveryWait { await fixture.session.syncSnapshot().position == "epoch.2" }
    #expect(await fixture.transport.requests.filter { $0.path == "/api/sync" }.count == 2)
    #expect(await fixture.transport.requests.filter { $0.path.hasSuffix(item.sha256) }.isEmpty)
}

@MainActor
@Test func akArtworkSyncDisabledRetainsDiskAndReenablingDownloadsOnlyMissingArt() async throws {
    let fixture = try AKArtworkRecoveryFixture()
    defer { fixture.clean() }
    let (cached, cachedBytes) = try akArtworkRecoveryItem("cached", variant: 1)
    let (missing, missingBytes) = try akArtworkRecoveryItem("missing", variant: 2)
    try await fixture.store(cached, data: cachedBytes)
    await fixture.seed(.init("disabled", items: [cached, missing], reset: true))
    await fixture.transport.setManifest(.init("disabled", items: [cached, missing], reset: true))
    await fixture.transport.setObject(missing, data: missingBytes)
    fixture.session.reconcileArtworkPaths([cached.raw, missing.raw])
    fixture.setEnabled(false)
    fixture.engine.refresh()
    await akArtworkRecoveryWait {
        guard fixture.engine.progress.phase == .disabled, !fixture.session.artworkSyncWritesEnabled,
              !(await fixture.state.writesEnabled) else { return false }
        return !(await fixture.artwork.writesEnabled)
    }

    #expect(!fixture.session.artworkSyncWritesEnabled)
    #expect(!(await fixture.state.writesEnabled))
    #expect(!(await fixture.artwork.writesEnabled))
    #expect(await fixture.artwork.storageSnapshot().count == 1)
    let local = try await fixture.artwork.load(fixture.url(cached.raw), raw: cached.raw,
                                               allowNetwork: false, expectedSHA256: cached.sha256)
    #expect(local.data == cachedBytes)
    #expect(await fixture.transport.requests.isEmpty)

    fixture.setEnabled(true)
    fixture.engine.refresh()
    await akArtworkRecoveryWait { fixture.engine.progress.phase == .complete }
    #expect(fixture.session.artworkSyncWritesEnabled)
    #expect(await fixture.state.writesEnabled)
    #expect(await fixture.artwork.writesEnabled)
    #expect(await fixture.artwork.isCached(sha256: missing.sha256))
    let requests = await fixture.transport.requests
    #expect(requests.filter { $0.path.hasSuffix(cached.sha256) }.isEmpty)
    #expect(requests.filter { $0.path.hasSuffix(missing.sha256) }.count == 1)
}

// MARK: - Gates and recovery

@MainActor
@Test(arguments: ["background", "offline", "low-data", "low-power", "cellular"])
func akArtworkSyncGatedResumptionKeepsKnownProgressAndRequestsOnlyTheMissingSHA(
    gate: String
) async throws {
    let fixture = try AKArtworkRecoveryFixture()
    defer { fixture.clean() }
    let (cached, cachedBytes) = try akArtworkRecoveryItem("cached", variant: 1)
    let (missing, missingBytes) = try akArtworkRecoveryItem("missing", variant: 2)
    try await fixture.store(cached, data: cachedBytes)
    await fixture.seed(.init("gated", items: [cached, missing], reset: true))
    await fixture.transport.setManifest(.init("gated", items: [cached, missing], reset: true))
    await fixture.transport.setObject(missing, data: missingBytes)
    fixture.session.reconcileArtworkPaths([cached.raw, missing.raw])
    let reason: ArtworkSyncPauseReason
    switch gate {
    case "background":
        reason = .backgrounded
        fixture.setGate(active: false)
    case "offline":
        reason = .offline
        fixture.setGate(satisfied: false)
    case "low-data":
        reason = .lowDataMode
        fixture.setGate(constrained: true)
    case "low-power":
        reason = .lowPowerMode
        fixture.setGate(lowPower: true)
    default:
        reason = .waitingForWiFi
        fixture.setGate(expensive: true)
    }
    fixture.engine.refresh()
    await akArtworkRecoveryWait { fixture.engine.progress.phase == .paused(reason) }
    #expect(fixture.engine.progress.cached == 1 && fixture.engine.progress.total == 2)
    #expect(await fixture.transport.requests.isEmpty)
    #expect(await fixture.artwork.storageSnapshot().count == 1)

    fixture.setGate()
    fixture.engine.refresh()
    await akArtworkRecoveryWait { fixture.engine.progress.phase == .complete }
    #expect(fixture.engine.progress.cached == 2 && fixture.engine.progress.total == 2)
    #expect(await fixture.artwork.isCached(sha256: missing.sha256))
    let requests = await fixture.transport.requests
    #expect(requests.filter { $0.path == "/api/sync" }.count == 1)
    #expect(requests.filter { $0.path.hasSuffix(cached.sha256) }.isEmpty)
    #expect(requests.filter { $0.path.hasSuffix(missing.sha256) }.count == 1)
}

@MainActor
@Test func akArtworkSyncCancellationDoesNotPersistAndFreshPassRecovers() async throws {
    let fixture = try AKArtworkRecoveryFixture()
    defer { fixture.clean() }
    let (item, data) = try akArtworkRecoveryItem("cancel", variant: 1)
    await fixture.transport.setManifest(.init("cancel", items: [item], reset: true))
    await fixture.transport.setObject(item, data: data)
    await fixture.transport.hold(item.sha256)
    fixture.session.reconcileArtworkPaths([item.raw])
    fixture.engine.refresh()
    await akArtworkRecoveryWait {
        await fixture.transport.didEnter(item.sha256)
    }
    #expect(fixture.engine.progress.phase == .syncing)
    #expect(!(await fixture.artwork.isCached(sha256: item.sha256)))
    let generation = fixture.engine.passGeneration

    fixture.engine.cancelActivePassForPolicyChange()
    await akArtworkRecoveryWait { await fixture.transport.didCancel(item.sha256) }
    #expect(fixture.engine.passGeneration == generation + 1)
    #expect(!(await fixture.artwork.isCached(sha256: item.sha256)))
    #expect(await fixture.artwork.storageSnapshot().count == 0)
    await fixture.transport.hold(nil)
    fixture.engine.refresh()
    await akArtworkRecoveryWait { fixture.engine.progress.phase == .complete }
    #expect(await fixture.artwork.isCached(sha256: item.sha256))
    let requests = await fixture.transport.requests
    #expect(requests.filter { $0.path.hasSuffix(item.sha256) }.count == 2)
}

@MainActor
@Test func akArtworkSyncServiceBusyAutomaticallyRecoversWithoutDroppingKnownWork() async throws {
    let fixture = try AKArtworkRecoveryFixture()
    defer { fixture.clean() }
    let (item, data) = try akArtworkRecoveryItem("busy", variant: 1)
    fixture.session.reconcileArtworkPaths([item.raw])
    await fixture.transport.setObject(item, data: data)
    await fixture.transport.setManifest(.init("busy", items: [item]), status: 503)
    fixture.engine.refresh()
    await akArtworkRecoveryWait { fixture.engine.hasScheduledRetry }
    #expect(fixture.engine.progress.phase == .syncing)
    #expect(fixture.engine.progress.total == 1)
    #expect(await fixture.transport.requests.filter { $0.path == "/api/sync" }.count == 1)
    await fixture.transport.setManifest(.init("busy", items: [item]))

    await akArtworkRecoveryWait { fixture.engine.progress.phase == .complete }
    #expect(await fixture.artwork.isCached(sha256: item.sha256))
    #expect(await fixture.transport.requests.filter { $0.path == "/api/sync" }.count == 2)
    #expect(await fixture.transport.requests.filter { $0.path.hasSuffix(item.sha256) }.count == 1)
}

@MainActor
@Test(arguments: [true, false])
func akArtworkSyncLegacyFallbackUsesCanonicalURLsAndReusesDiskOnTheNextPass(
    unavailable: Bool
) async throws {
    let fixture = try AKArtworkRecoveryFixture()
    defer { fixture.clean() }
    let (item, data) = try akArtworkRecoveryItem("legacy", variant: 1)
    fixture.session.reconcileArtworkPaths([item.raw])
    await fixture.transport.setLegacy(item.raw, data: data)
    if unavailable { await fixture.transport.setManifestUnavailable() }
    fixture.engine.refresh()
    await akArtworkRecoveryWait { fixture.engine.progress.phase == .complete }
    #expect(await fixture.artwork.isCached(try fixture.url(item.raw)))
    #expect(await fixture.artwork.isCached(sha256: item.sha256))
    #expect(fixture.engine.progress.cached == 1 && fixture.engine.progress.total == 1)
    #expect(await fixture.session.syncSnapshot().mode == .legacyDirect)
    let first = await fixture.transport.requests
    #expect(first.filter { $0.path == "/api/sync" }.count == 1)
    #expect(first.filter { $0.path == item.raw }.count == 1)

    fixture.engine.refresh()
    await akArtworkRecoveryWait {
        fixture.engine.passGeneration >= 2 && !fixture.engine.passHasWork
    }
    try await Task.sleep(for: .milliseconds(100))
    #expect(fixture.engine.progress.phase == .complete)
    let second = await fixture.transport.requests
    #expect(second.filter { $0.path == "/api/sync" }.count == 1)
    #expect(second.filter { $0.path == item.raw }.count == 1)
}
#endif
