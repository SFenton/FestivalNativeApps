import Foundation
import FestivalCore
import Observation
import CoreGraphics
import OSLog
import os

/// NSCache evicts decoded pixels automatically when the process is under pressure.
private final class DecodedArtwork: NSObject {
    let image: CGImage

    /// Hold one immutable ImageIO result within the UI actor.
    ///
    /// - Parameter image: Decoded image shared between tile and backdrop renderers.
    init(image: CGImage) {
        self.image = image
    }
}

/// One cancellable request in the session's bounded artwork-prefetch queue.
struct ArtworkPrefetchHandle: Hashable {
    fileprivate let id = UUID()
}

/// No selected result can silently fall back to an anonymous score card.
enum SelectedPlayerLoadState: Equatable {
    case none
    case loading
    case available
    case syncing
    case failed(ServiceIssue)
}

/// Whether the publication stage was supplied by Songs Sync or started by another read.
enum PublicationCommitSource: Equatable {
    case engine
    case direct
}

/// One native app session owns its publication and artwork caches across tabs.
@MainActor
@Observable
final class FestivalSession {
    @ObservationIgnored
    private static let log = Logger(
        subsystem: "com.sfenton.festivalscoretracker", category: "profile-selection"
    )
    @ObservationIgnored
    private let factory: @Sendable () throws -> FestivalAPI
    @ObservationIgnored
    private let selectionStorage: UserDefaults?
    @ObservationIgnored
    private var sharedClient: FestivalAPI?
    @ObservationIgnored
    private var catalogLoad: CatalogLoad?
    @ObservationIgnored
    let artwork: ArtworkCache
    @ObservationIgnored
    let syncStateStore: SyncStateStore
    let syncStorage = SyncStorageModel()
    let syncActivity: SyncActivityCenter
    @ObservationIgnored let offlineStore: OfflineSQLiteStore
    @ObservationIgnored let offlineReadStore: OfflineReadStore
    @ObservationIgnored
    let songsStore: SongsSyncStore
    @ObservationIgnored
    private let thumbnails = NSCache<NSString, DecodedArtwork>()
    @ObservationIgnored
    private let artworkPrefetchConcurrency: Int
    @ObservationIgnored
    private let artworkPrefetchQueueLimit: Int
    @ObservationIgnored
    private var thumbnailLoads: [ThumbnailKey: ThumbnailLoad] = [:]
    @ObservationIgnored
    private var artworkPrefetchRequests: [ArtworkPrefetchHandle: ArtworkPrefetchRequest] = [:]
    @ObservationIgnored
    private var artworkPrefetchQueue: [ArtworkPrefetchHandle] = []
    @ObservationIgnored
    private var artworkPrefetchTasks: [ArtworkPrefetchHandle: Task<Void, Never>] = [:]
    @MainActor
    private final class SyncObjectLoad {
        let token = UUID()
        let task: Task<Void, Error>
        var waiters: Set<UUID> = []

        init(task: Task<Void, Error>) {
            self.task = task
        }
    }

    @ObservationIgnored
    private var syncObjectLoads: [String: SyncObjectLoad] = [:]
    @ObservationIgnored
    var sourceArtworkPaths: [String] = []
    @ObservationIgnored
    private var previousSourceArtworkPaths: [String] = []
    @ObservationIgnored
    private var decodedThumbnailKeys: Set<ThumbnailKey> = []
    @ObservationIgnored
    private var decodedArtworkSources: [ThumbnailKey: ArtworkSource] = [:]
    @ObservationIgnored
    private var profileRequestRevision = 0
    /// The live `/api/ws` publication socket owner, or nil when this session never opens one.
    @ObservationIgnored
    let liveConnection: PublicationLiveConnection?
    var publicationId: Int?
    /// The newest generation seen by the client while the coherent current generation
    /// remains on screen and its replacement is staged.
    var pendingPublicationId: Int?
    var publicationRevision = 0
    /// Quiet same-publication catalogue updates that must preserve page UI state.
    var catalogRevision = 0
    private(set) var shopSyncRevision = 0
    private(set) var selectedPlayerScoresSyncRevision = 0
    private(set) var selectedBandScoresSyncRevision = 0
    private(set) var offlineDataSyncRevision = 0
    private(set) var artworkCatalogRevision = 0
    @ObservationIgnored
    private(set) var visibleArtworkSettled = false
    @ObservationIgnored
    private(set) var visibleArtworkDemanded = false
    private(set) var artworkSyncLaunchAdmitted = false
    @ObservationIgnored
    var publicationStageTask: Task<Void, Never>?
    @ObservationIgnored
    var committedCatalog: CatalogPayload?
    @ObservationIgnored
    private var atomicCatalogToConsume: CatalogPayload?
    @ObservationIgnored
    private var atomicShopToConsume: ShopPayload?
    var artworkPaths: [String] = []
    /// Bounded catalogue projection first-run demos may read without starting work.
    private(set) var firstRunSongPool: [Song] = []
    /// Publication observed with ``firstRunSongPool``.
    private(set) var firstRunSongPoolObservation: Int?
    /// Whether a catalogue read is currently in flight.
    private(set) var isCatalogLoading = false
    private(set) var artworkSyncWritesEnabled = true
    private(set) var isClearingSyncedArtwork = false
    private(set) var isClearingSongs = false
    private(set) var clearingOfflineDomains = Set<SyncDomainID>()
    @ObservationIgnored
    private var inFlightOfflineDomainClears: [SyncDomainID: Task<Bool, Never>] = [:]
    @ObservationIgnored
    private var pendingDisabledDomainClears = Set<SyncDomainID>()
    @ObservationIgnored
    private var recoveredFullOfflineStoreDomains = Set<SyncDomainID>()
    @ObservationIgnored
    private var needsOfflineTrashSweep = false
    @ObservationIgnored
    private var inFlightClearAllTask: Task<(overall: Bool, domains: [SyncDomainID: Bool]), Never>?
    private(set) var syncClearError: String?
    var isClearingSyncedData: Bool { isClearingSyncedArtwork || isClearingSongs || !clearingOfflineDomains.isEmpty }
    @ObservationIgnored
    private let artworkSettingsStorage: UserDefaults
    @ObservationIgnored
    lazy var artworkSyncEngine = ArtworkSyncEngine(
        session: self,
        preferenceProvider: { [artworkSettingsStorage] in
            ArtworkSettingsKey.bool(.syncEnabled, default: true, in: artworkSettingsStorage)
        }
    )
    @ObservationIgnored
    private var artworkSyncStartTask: Task<Void, Never>?
    @ObservationIgnored
    lazy var songsSyncEngine = SongsSyncEngine(session: self)
    @ObservationIgnored
    lazy var offlineGlobalSyncEngine = OfflineGlobalSyncEngine(session: self)
    @ObservationIgnored
    lazy var offlineSubjectSyncEngine = OfflineSubjectSyncEngine(session: self)
    @ObservationIgnored
    nonisolated(unsafe) private var artworkSettingsObserver: NSObjectProtocol?
    @ObservationIgnored
    private let artworkStartupTask = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)
    @ObservationIgnored
    private var artworkPreferenceTask: Task<Void, Never>?
    @ObservationIgnored
    private var observedArtworkPreference = true
    private(set) var currentShop: ShopPayload?
    private(set) var shopOffersById: [String: ShopSong] = [:]
    private(set) var shopError: String?
    private(set) var selectedPlayer: SelectedPlayerIdentity?
    private(set) var selectedPlayerScores: [String: [Instrument: PlayerScore]] = [:]
    private(set) var selectedPlayerScoreObservation: Int?
    private(set) var playerLoadState: SelectedPlayerLoadState = .none
    private(set) var playerError: String?
    private(set) var selectionRevision = 0
    /// The band selected as the Songs profile (issue #340); exclusive with
    /// ``selectedPlayer``. In memory only until band selection is ported.
    private(set) var selectedBand: SelectedBandIdentity?
    /// The selected band's published score per song (`/song-rows`).
    private(set) var selectedBandScores: [String: BandSongPerformanceEntry] = [:]
    private(set) var selectedBandScoreObservation: Int?
    private(set) var bandLoadState: SelectedPlayerLoadState = .none
    @ObservationIgnored private var bandRequestRevision = 0
    /// Bumped each time a profile change resets the saved Songs settings (web
    /// `resetSongSettingsForDeselect`, issue #359); roots clear the Songs instrument
    /// they own when it changes.
    private(set) var songSettingsResetRevision = 0
    /// The last catalogue's current season; only highlights song-page season pills.
    private(set) var catalogCurrentSeason: Int?

    /// Returns only the requested counters so Observation never invalidates unrelated screens.
    func syncToken(for domains: [SyncRefreshDomain]) -> SyncRefreshToken {
        SyncRefreshToken(values: domains.map { domain in
            switch domain {
            case .songs: catalogRevision
            case .shop: shopSyncRevision
            case .selectedPlayerScores: selectedPlayerScoresSyncRevision
            case .selectedBandScores: selectedBandScoresSyncRevision
            case .publication: publicationRevision
            case .offlineData: offlineDataSyncRevision
            }
        })
    }

    /// Publishes distinct domain changes from the main session or a feature extension.
    func bumpSyncRevisions(_ domains: Set<SyncRefreshDomain>) {
        if domains.contains(.songs) { catalogRevision += 1 }
        if domains.contains(.shop) { shopSyncRevision += 1 }
        if domains.contains(.selectedPlayerScores) { selectedPlayerScoresSyncRevision += 1 }
        if domains.contains(.selectedBandScores) { selectedBandScoresSyncRevision += 1 }
        if domains.contains(.publication) { publicationRevision += 1 }
        if domains.contains(.offlineData) { offlineDataSyncRevision += 1 }
    }

    /// Hashes stable logical score contents, independent of dictionary insertion order.
    private func scoreHash<Value>(_ scores: [String: Value]) -> Int {
        var hasher = Hasher()
        for key in scores.keys.sorted() {
            hasher.combine(key)
            if let values = scores[key] as? [Instrument: PlayerScore] {
                for instrument in values.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
                    hasher.combine(instrument.rawValue)
                    if let score = values[instrument] { hasher.combine(String(reflecting: score)) }
                }
            } else if let value = scores[key] {
                hasher.combine(String(reflecting: value))
            }
        }
        return hasher.finalize()
    }

    private var playerScoreSignature: (Int?, Int, Int) {
        (selectedPlayerScoreObservation, selectedPlayerScores.count, scoreHash(selectedPlayerScores))
    }

    private var bandScoreSignature: (Int?, Int, Int) {
        (selectedBandScoreObservation, selectedBandScores.count, scoreHash(selectedBandScores))
    }

    /// Create a session without starting network work during view construction.
    ///
    /// - Parameters:
    ///   - factory: Provider for a production or fixture-backed client.
    ///   - artwork: In-process artwork store, injectable for hosted tests.
    ///   - artworkPrefetchConcurrency: Maximum simultaneous decoded-thumbnail prefetches.
    ///   - artworkPrefetchQueueLimit: Oldest queued prefetches are dropped past this bound.
    ///   - selectionStorage: App-only identity store; nil in hosted tests.
    ///   - debugSelectedPlayer: An already-validated identity to select **in memory
    ///     only**, bypassing `selectionStorage` entirely. Used by
    ///     `FST_DEBUG_PROFILE` so parallel lanes sharing one simulator can
    ///     screenshot a selected state without overwriting each other's real
    ///     persisted `UserDefaults.standard` selection — see
    ///     `DebugLaunchRoute` in `FestivalRootView.swift`. Ignored when a real
    ///     stored identity also exists; debug launches always take the debug value.
    ///   - debugSelectedBand: A band to select **in memory only** (`FST_DEBUG_BAND`,
    ///     hosted tests). A valid band wins over every player selection, because one
    ///     profile is selected at a time (web `selectedProfile`); an invalid one is
    ///     ignored.
    ///   - liveConnection: Live publication socket owner (issue #304); nil (hosted
    ///     tests, fixture launches) never opens a socket.
    init(
        factory: @escaping @Sendable () throws -> FestivalAPI,
        artwork: ArtworkCache = ArtworkCache(),
        syncStateStore: SyncStateStore? = nil,
        songsStore: SongsSyncStore? = nil,
        offlineStore: OfflineSQLiteStore? = nil,
        artworkPrefetchConcurrency: Int = 6,
        artworkPrefetchQueueLimit: Int = 48,
        selectionStorage: UserDefaults? = nil,
        artworkSettingsStorage: UserDefaults = .standard,
        syncConnectivity: (any SyncConnectivitySource)? = nil,
        debugSelectedPlayer: SelectedPlayerIdentity? = nil,
        debugSelectedBand: SelectedBandIdentity? = nil,
        liveConnection: PublicationLiveConnection? = nil
    ) {
        self.factory = factory
        self.liveConnection = liveConnection
        self.artwork = artwork
        self.syncStateStore = syncStateStore ?? SyncStateStore()
        let songs = songsStore ?? SongsSyncStore()
        self.songsStore = songs
        let offlineRoot = songs.rootDirectory.flatMap { root in
            SongsSyncStore.hasCanonicalSongsLayout(root)
                ? root.deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("Offline", isDirectory: true)
                    .appendingPathComponent("v1", isDirectory: true)
                : nil
        }
        let offlineStore = offlineStore ?? OfflineSQLiteStore(rootDirectory: offlineRoot)
        self.offlineStore = offlineStore
        self.offlineReadStore = offlineStore.readStore
        self.syncActivity = SyncActivityCenter(connectivity: syncConnectivity,
            instrumentProbe: { await offlineStore.syncedSoloBoardInstruments() },
            instrumentClear: { excluded in try await offlineStore.shrinkSoloBoards(keeping: Set(Instrument.allCases).subtracting(excluded)) })
        self.artworkPrefetchConcurrency = max(1, artworkPrefetchConcurrency)
        self.artworkPrefetchQueueLimit = max(1, artworkPrefetchQueueLimit)
        self.selectionStorage = selectionStorage
        self.artworkSettingsStorage = artworkSettingsStorage
        syncActivity.register(artworkSyncEngine)
        syncActivity.register(songsSyncEngine)
        syncActivity.register(OfflineDomainEngineFacade(domain: .topSongLeaderboards, owner: offlineGlobalSyncEngine,
            state: { [weak self] in self?.offlineGlobalSyncEngine.activity(for: .topSongLeaderboards) ?? .idle(lastCompleted: nil) },
            completed: { [weak self] in self?.offlineGlobalSyncEngine.lastCompleted },
            cold: { [weak self] in self?.offlineGlobalSyncEngine.isColdOrBulk ?? false },
            running: { [weak self] in self?.offlineGlobalSyncEngine.isRunning(for: .topSongLeaderboards) ?? false }))
        syncActivity.register(OfflineDomainEngineFacade(domain: .topGlobalLeaderboards, owner: offlineGlobalSyncEngine,
            state: { [weak self] in self?.offlineGlobalSyncEngine.activity(for: .topGlobalLeaderboards) ?? .idle(lastCompleted: nil) },
            completed: { [weak self] in self?.offlineGlobalSyncEngine.lastCompleted },
            cold: { [weak self] in self?.offlineGlobalSyncEngine.isColdOrBulk ?? false },
            running: { [weak self] in self?.offlineGlobalSyncEngine.isRunning(for: .topGlobalLeaderboards) ?? false }))
        syncActivity.register(OfflineDomainEngineFacade(domain: .selectedProfileScores, owner: offlineSubjectSyncEngine,
            state: { [weak self] in self?.offlineSubjectSyncEngine.activity(for: .selectedProfileScores) ?? .idle(lastCompleted: nil) },
            completed: { [weak self] in self?.offlineSubjectSyncEngine.lastCompleted }, cold: { false },
            running: { [weak self] in self?.offlineSubjectSyncEngine.isRunning(for: .selectedProfileScores) ?? false }))
        syncActivity.register(OfflineDomainEngineFacade(domain: .selectedProfileRivals, owner: offlineSubjectSyncEngine,
            state: { [weak self] in self?.offlineSubjectSyncEngine.activity(for: .selectedProfileRivals) ?? .idle(lastCompleted: nil) },
            completed: { [weak self] in self?.offlineSubjectSyncEngine.lastCompleted }, cold: { false },
            running: { [weak self] in self?.offlineSubjectSyncEngine.isRunning(for: .selectedProfileRivals) ?? false }))
        syncActivity.register(OfflineSuggestionsDomainFacade())
        syncActivity.setInstrumentStorage { [weak self] in await self?.refreshOfflineInstrumentStorage() }
        syncActivity.setDisabledDomainReconciler { [weak self] in await self?.reconcileDisabledOfflineDomains() }
        offlineStore.setCorruptRecoveryHandler { [weak self] in
            await MainActor.run {
                self?.handleCorruptOfflineStoreRecovery()
            }
        }
        Task { @MainActor [weak self] in
            await self?.reconcileDisabledOfflineDomains()
            await self?.refreshOfflineStorage()
        }
        thumbnails.totalCostLimit = 24_000_000
        if let debugSelectedBand, (try? debugSelectedBand.validate()) != nil {
            selectedBand = debugSelectedBand
            bandLoadState = .loading
        } else if let debugSelectedPlayer {
            selectedPlayer = debugSelectedPlayer
            playerLoadState = .loading
        } else if let stored = selectionStorage?.data(forKey: SelectedPlayerIdentity.storageKey) {
            do {
                let identity = try JSONDecoder().decode(
                    SelectedPlayerIdentity.self, from: stored
                )
                try identity.validate()
                selectedPlayer = identity
                playerLoadState = .loading
            } catch {
                selectionStorage?.removeObject(forKey: SelectedPlayerIdentity.storageKey)
                playerError = FestivalAPIError.invalidSelectedProfile.localizedDescription
                Self.log.error("Invalid stored profile identity was discarded")
            }
        }
        observedArtworkPreference = ArtworkSettingsKey.bool(
            .syncEnabled, default: true, in: artworkSettingsStorage
        )
        artworkSettingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: artworkSettingsStorage, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.coalesceArtworkPreference() }
        }
        if artwork.hasDiskStore || !observedArtworkPreference {
            let startupTask = Task { [weak self, observedArtworkPreference] in
                guard let self else { return }
                await self.setArtworkSyncWritesEnabled(observedArtworkPreference)
                guard !Task.isCancelled, self.artwork.hasDiskStore else { return }
                await self.seedDiskArtworkPaths()
                guard !Task.isCancelled else { return }
                let stream = await self.artwork.storageSnapshotUpdates()
                guard !Task.isCancelled else { return }
                self.syncStorage.observe(stream, artwork: self.artwork)
            }
            artworkStartupTask.withLock { $0 = startupTask }
        }
    }

    deinit {
        if let artworkSettingsObserver {
            NotificationCenter.default.removeObserver(artworkSettingsObserver)
        }
        artworkStartupTask.withLock { task -> Task<Void, Never>? in
            let previous = task
            task = nil
            return previous
        }?.cancel()
    }

    /// Reuse the same client while the process remains alive.
    ///
    /// - Returns: One publication-aware API actor shared by all visited pages.
    /// - Throws: Configuration errors from the client factory.
    func client() throws -> FestivalAPI {
        if let sharedClient { return sharedClient }
        let created = try factory()
        sharedClient = created
        return created
    }

    /// One in-flight read for this session revision, never a cache of completed catalogues.
    @MainActor private final class CatalogLoad {
        let revision: Int
        let observedAtStart: Int?
        let task: Task<(payload: CatalogPayload, rawData: Data), Error>
        var waiters: Set<UUID> = []

        init(revision: Int, observedAtStart: Int?, client: FestivalAPI) {
            self.revision = revision
            self.observedAtStart = observedAtStart
            task = Task { try await client.catalogWithRawJSON() }
        }
    }

    /// Load songs and publish their verified generation to the navigation shell. Pages
    /// reacting to the same publication share the pending read, not a retained result.
    ///
    /// - Returns: Catalog data with explicit freshness and publication provenance.
    /// - Throws: Client configuration, transport, decoding or validation failures.
    func catalog() async throws -> CatalogPayload {
        try await catalog(preferCommitted: false)
    }

    /// Return a fresh committed catalogue when one already exists, otherwise join the
    /// active Songs launch read or the session's one in-flight public catalogue load.
    func currentCatalog() async throws -> CatalogPayload {
        try await catalog(preferCommitted: true)
    }

    /// Load with an explicit completed-read cache policy.
    ///
    /// The default preserves ``catalog()``'s "a completed read is not a cache"
    /// contract; `preferCommitted` is reserved for first-paint consumers, and
    /// `forceLive` bypasses a cold stale disk snapshot for explicit user refreshes.
    func catalog(
        preferCommitted: Bool, forceLive: Bool = false
    ) async throws -> CatalogPayload {
        if !forceLive, preferCommitted {
            if isFreshCommittedCatalog { return committedCatalog! }
            await songsSyncEngine.waitForInitialAttempt(timeout: .seconds(3))
            if isFreshCommittedCatalog { return committedCatalog! }
        }
        if !forceLive, let committedCatalog, committedCatalog.isStale {
            return committedCatalog
        }
        if !forceLive,
           let atomicCatalogToConsume,
           atomicCatalogToConsume.observedPublicationId == publicationId {
            self.atomicCatalogToConsume = nil
            return atomicCatalogToConsume
        }
        try Task.checkCancellation()
        let (payload, _) = try await sharedCatalogRead()
        try await observe(publicationId: payload.observedPublicationId, catalog: payload)
        if publicationId == payload.observedPublicationId,
           (forceLive || committedCatalog?.observedPublicationId != payload.observedPublicationId) {
            let previous = committedCatalog
            committedCatalog = payload
            applyCatalogPresentation(payload)
            if previous?.catalog != payload.catalog || previous?.isStale != payload.isStale {
                bumpSyncRevisions([.songs])
            }
            let candidates = payload.catalog.songs.compactMap(\.albumArt).filter { !$0.isEmpty }
            reconcileArtworkPaths(candidates)
        }
        if payload.observedPublicationId != publicationId || pendingPublicationId != nil {
            if let committedCatalog, !committedCatalog.isStale { return committedCatalog }
            if let publicationStageTask {
                await publicationStageTask.value
            }
            if let atomicCatalogToConsume,
               atomicCatalogToConsume.observedPublicationId == publicationId {
                self.atomicCatalogToConsume = nil
                return atomicCatalogToConsume
            }
            if let committedCatalog, !committedCatalog.isStale { return committedCatalog }
            if committedCatalog == nil, payload.observedPublicationId >= (publicationId ?? 0) {
                committedCatalog = payload
                applyCatalogPresentation(payload)
                let candidates = payload.catalog.songs.compactMap(\.albumArt).filter { !$0.isEmpty }
                reconcileArtworkPaths(candidates)
                return payload
            }
            if !forceLive, preferCommitted, let committedCatalog { return committedCatalog }
            throw FestivalAPIError.invalidPublication
        }
        firstRunSongPool = FirstRunDemoSongs.sessionPool(from: payload.catalog.songs)
        firstRunSongPoolObservation = payload.observedPublicationId
        return payload
    }

    /// Join the same public catalogue read used by Songs first paint and legacy sync.
    func legacyCatalogRead() async throws -> (
        payload: CatalogPayload, rawData: Data
    ) {
        try await sharedCatalogRead()
    }

    private var isFreshCommittedCatalog: Bool {
        guard let committedCatalog, !committedCatalog.isStale,
              pendingPublicationId == nil else { return false }
        return publicationId == nil
            || committedCatalog.observedPublicationId == publicationId
    }

    private func sharedCatalogRead(minimumPublication: Int? = nil) async throws -> (
        payload: CatalogPayload, rawData: Data
    ) {
        try Task.checkCancellation()
        let load: CatalogLoad
        let coversMinimum = minimumPublication.map {
            (catalogLoad?.observedAtStart ?? .min) >= $0
        } ?? true
        if let current = catalogLoad,
           current.revision == publicationRevision, coversMinimum {
            load = current
        } else {
            let client = try client()
            load = CatalogLoad(
                revision: publicationRevision,
                observedAtStart: await client.activePublicationId(),
                client: client
            )
            catalogLoad = load
            isCatalogLoading = true
        }
        let waiter = UUID()
        load.waiters.insert(waiter)
        return try await withTaskCancellationHandler {
            defer { releaseCatalogWaiter(waiter, from: load) }
            let value = try await load.task.value
            try Task.checkCancellation()
            return value
        } onCancel: {
            Task { @MainActor in self.releaseCatalogWaiter(waiter, from: load) }
        }
    }

    /// A departing page cannot cancel the transfer another page still needs.
    private func releaseCatalogWaiter(_ waiter: UUID, from load: CatalogLoad) {
        guard load.waiters.remove(waiter) != nil, load.waiters.isEmpty else { return }
        if catalogLoad === load {
            catalogLoad = nil
            isCatalogLoading = false
        }
        load.task.cancel()
    }

    /// Reconcile a validated catalogue without resetting artwork that kept the same URL.
    ///
    /// - Parameter candidates: Exact album-art strings from the latest songs response.
    func reconcileArtworkPaths(_ candidates: [String]) {
        if candidates == sourceArtworkPaths, !artworkPaths.isEmpty { return }
        let catalogueChanged = candidates != sourceArtworkPaths
        let client: FestivalAPI
        do {
            client = try self.client()
        } catch {
            return
        }
        let previousPaths = sourceArtworkPaths.isEmpty
            ? previousSourceArtworkPaths : sourceArtworkPaths
        var oldIdentities: [String: String] = [:]
        for raw in previousPaths {
            oldIdentities[raw] = artworkIdentity(raw: raw, client: client)
        }
        var newIdentities: [String: String] = [:]
        for raw in candidates {
            newIdentities[raw] = artworkIdentity(raw: raw, client: client)
        }
        let validIdentities = Set(newIdentities.values)
        var artworkIdentities = oldIdentities
        for raw in artworkPaths where artworkIdentities[raw] == nil {
            artworkIdentities[raw] = artworkIdentity(raw: raw, client: client)
        }
        let kept = artworkPaths.filter { raw in
            artworkIdentities[raw].map(validIdentities.contains) ?? false
        }
        var seen = Set(kept.compactMap { artworkIdentities[$0] })
        var additions = candidates.filter { raw in
            guard let identity = newIdentities[raw],
                  seen.insert(identity).inserted else { return false }
            return true
        }
        additions.shuffle()
        let nextPaths = Array((kept + additions).prefix(100))
        let removedIdentities = Set(oldIdentities.values).subtracting(validIdentities)
        var removedRaws = Set(oldIdentities.compactMap {
            removedIdentities.contains($0.value) ? $0.key : nil
        })
        let touchedRaws = Set(
            decodedThumbnailKeys.map(\.raw)
                + thumbnailLoads.keys.map(\.raw)
                + artworkPrefetchRequests.values.map(\.key.raw)
        )
        for raw in touchedRaws where !removedRaws.contains(raw) {
            if !validIdentities.contains(artworkIdentity(raw: raw, client: client)) {
                removedRaws.insert(raw)
            }
        }
        if sourceArtworkPaths != candidates {
            sourceArtworkPaths = candidates
        }
        if previousSourceArtworkPaths != candidates {
            previousSourceArtworkPaths = candidates
        }
        if artworkPaths != nextPaths {
            artworkPaths = nextPaths
        }
        if catalogueChanged {
            artworkCatalogRevision += 1
        }
        Task(priority: .utility) { @MainActor [weak self] in
            await self?.retainCachedArtworkReferences()
        }
        evictRemovedArtwork(raws: removedRaws)
    }

    /// Compare valid canonical URLs while retaining fixture compatibility for bare clients.
    private func artworkIdentity(raw: String, client: FestivalAPI) -> String {
        if let url = try? client.artworkURL(raw) {
            return url.absoluteString
        }
        return "raw:\(raw)"
    }

    /// Keep catalogue and currently valid Shop art referenced in the disk manifest.
    private func retainCachedArtworkReferences() async {
        guard !sourceArtworkPaths.isEmpty else { return }
        let client: FestivalAPI
        do {
            client = try self.client()
        } catch {
            return
        }
        let raws = sourceArtworkPaths
            + (currentShop?.shop.songs.compactMap(\.albumArt) ?? [])
        var urls: [URL] = []
        var rawByURL: [URL: String] = [:]
        for raw in raws {
            if let url = try? client.artworkURL(raw) {
                urls.append(url)
                rawByURL[url] = raw
            }
        }
        await artwork.retain(urls: urls, rawByURL: rawByURL)
    }

    /// Read the independent, publication-aware public Item Shop feed.
    ///
    /// - Returns: Validated current or explicitly stale Shop rows.
    /// - Throws: Configuration, network, publication or invalid-shop errors.
    func shop() async throws -> ShopPayload {
        if let atomicShopToConsume,
           atomicShopToConsume.observedPublicationId == publicationId {
            self.atomicShopToConsume = nil
            return atomicShopToConsume
        }
        do {
            let result = try await client().shop()
            try Task.checkCancellation()
            try await observe(publicationId: result.observedPublicationId)
            try Task.checkCancellation()
            if publicationId == result.observedPublicationId {
                if applyShop(result) { bumpSyncRevisions([.shop]) }
                await retainCachedArtworkReferences()
            }
            if result.observedPublicationId != publicationId || pendingPublicationId != nil {
                if let currentShop { return currentShop }
                if let publicationStageTask {
                    await publicationStageTask.value
                }
                if let atomicShopToConsume,
                   atomicShopToConsume.observedPublicationId == publicationId {
                    self.atomicShopToConsume = nil
                    return atomicShopToConsume
                }
                if let currentShop { return currentShop }
                if result.observedPublicationId >= (publicationId ?? 0) {
                    if applyShop(result) { bumpSyncRevisions([.shop]) }
                    await retainCachedArtworkReferences()
                    return result
                }
                throw FestivalAPIError.invalidPublication
            }
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw error
        } catch {
            guard !Task.isCancelled else { throw CancellationError() }
            shopError = error.localizedDescription
            throw error
        }
    }

    /// View a search result without selecting or persisting its identity.
    ///
    /// - Parameter result: Validated keyless player-search result.
    /// - Returns: Available or syncing scores with response provenance.
    /// - Throws: Service, publication, cancellation or invalid-search errors.
    func viewPlayer(_ result: PlayerSearchResult) async throws -> PlayerProfilePayload {
        try result.validate()
        return try await profile(accountId: result.accountId)
    }

    /// View any validated account ID without a search result, e.g. from a
    /// `/player/:accountId` route link (deep link, Leaderboards row, Bands member).
    ///
    /// - Parameter accountId: Public account key from the route.
    /// - Returns: Available or syncing scores with response provenance.
    /// - Throws: Invalid identity, service, publication or cancellation errors.
    func viewPlayer(accountId: String) async throws -> PlayerProfilePayload {
        guard ProfileSearchText.isValidAccountId(accountId) else {
            throw FestivalAPIError.invalidPlayerProfile
        }
        return try await profile(accountId: accountId)
    }

    /// Read one account's own row on the per-instrument rankings board.
    ///
    /// Pure keyless read, safe for any viewed account, not only the selected one
    /// (`FestivalAPI.playerInstrumentRanking(instrument:accountId:)`); never the
    /// forbidden player-stats GET.
    ///
    /// - Parameters:
    ///   - instrument: Solo chart to look up.
    ///   - accountId: Validated public account key from the profile being shown.
    /// - Returns: The account's global rank/rating, or an explicit unranked state.
    /// - Throws: Client configuration, transport, decoding or publication errors.
    func playerInstrumentRanking(
        instrument: Instrument, accountId: String
    ) async throws -> PlayerInstrumentRankingPayload {
        let payload = try await client().playerInstrumentRanking(
            instrument: instrument, accountId: accountId
        )
        try await observe(publicationId: payload.observedPublicationId)
        return payload
    }

    /// Read one account's daily global-rank history on one instrument.
    ///
    /// Pure keyless read (`FestivalAPI.playerRankHistory`), safe for any viewed
    /// account; the rank-history chart's only data source.
    ///
    /// - Parameters:
    ///   - instrument: Solo chart to read.
    ///   - accountId: Validated public account key from the profile being shown.
    /// - Returns: Validated snapshots for exactly this instrument and account.
    /// - Throws: Client configuration, transport, status or wire-shape errors.
    func playerRankHistory(
        instrument: Instrument, accountId: String
    ) async throws -> PlayerRankHistory {
        try await client().playerRankHistory(instrument: instrument, accountId: accountId)
    }

    /// Promote an explicitly viewed, response-proven player and its score index.
    ///
    /// - Parameters:
    ///   - result: Player selected by a separate user action.
    ///   - payload: Current matching, validated public profile read.
    /// - Throws: Invalid identity or a missing/changed response publication.
    func selectPlayer(
        _ result: PlayerSearchResult, from payload: PlayerProfilePayload
    ) throws {
        let identity = try SelectedPlayerIdentity(searchResult: result)
        guard payload.state == .available, let active = publicationId,
              (payload.publicationId == nil || payload.publicationId == active),
              payload.observedPublicationId == active else {
            throw FestivalAPIError.invalidPublication
        }
        let scores = try payload.profile.scoreIndex(requestedAccountId: identity.accountId)
        let stored = try JSONEncoder().encode(identity)
        selectionStorage?.set(stored, forKey: SelectedPlayerIdentity.storageKey)
        let previous = songsProfileScope
        let selectionChanged = selectedPlayer?.accountId != identity.accountId || selectedBand != nil
        profileRequestRevision += 1
        if selectionChanged { offlineSubjectSyncEngine.invalidateSelectionEpoch() }
        clearSelectedBand(notifySyncEngine: false)
        selectedPlayer = identity
        selectedPlayerScores = scores
        selectedPlayerScoreObservation = payload.observedPublicationId
        playerLoadState = .available
        playerError = nil
        resetSongSettingsIfNeeded(from: previous)
        selectionRevision += 1
        offlineSubjectSyncEngine.handleSelectionChange()
    }

    /// Remove identity and process-only scores while keeping app Settings intact, and
    /// return Songs to its default filters, instrument and sort like the web.
    func deselectPlayer() {
        let previous = songsProfileScope
        let identity = selectedPlayer
        selectionStorage?.removeObject(forKey: SelectedPlayerIdentity.storageKey)
        profileRequestRevision += 1
        if identity != nil { offlineSubjectSyncEngine.invalidateSelectionEpoch() }
        selectedPlayer = nil
        selectedPlayerScores.removeAll()
        selectedPlayerScoreObservation = nil
        playerLoadState = .none
        playerError = nil
        resetSongSettingsIfNeeded(from: previous)
        selectionRevision += 1
        offlineSubjectSyncEngine.handleSelectionChange()
        if let identity { purgeSnapshots(containing: identity.accountId) }
    }

    /// The selected profile's kind for the web's Songs reset rule, or nil without one.
    private var songsProfileScope: SongsProfileScope? {
        if selectedPlayer != nil { return .player }
        return selectedBand == nil ? nil : .band
    }

    /// Reset the saved Songs settings when a deselect or a player/band switch calls for
    /// it (web `shouldResetSongSettingsForProfileChange` then `resetSongSettingsForDeselect`,
    /// issue #359), so no saved player filter or sort is left paused without a player.
    ///
    /// - Parameter previous: The profile scope before this change.
    private func resetSongSettingsIfNeeded(from previous: SongsProfileScope?) {
        guard SongSettingsReset.shouldReset(from: previous, to: songsProfileScope) else { return }
        if let selectionStorage {
            SongsPresetStore.resetForProfileChange(in: selectionStorage)
        }
        songSettingsResetRevision += 1
    }

    /// Reload only the selected account, refusing stale completion after a switch.
    ///
    /// A relaunch trusts the identity already persisted at explicit selection time;
    /// it does not require this specific reload to itself carry a fresh
    /// `X-FST-Publication-Id` header. Bug fix: this previously compared
    /// `payload.publicationId` against `self.publicationId`, but `profile(accountId:)`
    /// had already advanced `self.publicationId` to `payload.observedPublicationId`
    /// moments earlier, so the guard really compared the response's two fields to each
    /// other. A keyless per-account read that came back without a trusted header
    /// (`publicationId == nil`, e.g. before the edge enables pinning) then always
    /// failed this tautology, permanently downgrading every restored selection to
    /// `.failed` on the very next launch even though nothing was actually stale.
    /// `observe(publicationId:)` (already called by `profile(accountId:)`) still
    /// rejects a regressed generation, and `hasCurrentPlayerScores(forCatalogue:)`
    /// independently gates whether these scores may be shown against a specific
    /// Songs generation, so dropping this redundant check does not weaken either
    /// safeguard.
    func refreshSelectedPlayer() async {
        guard let identity = selectedPlayer else { return }
        profileRequestRevision += 1
        let requestRevision = profileRequestRevision
        let retainedScores = selectedPlayerScores
        let retainedObservation = selectedPlayerScoreObservation
        let retainedLoadState = playerLoadState
        let retainedError = playerError
        let previousSignature = playerScoreSignature
        let hasCoherentRetained =
            retainedObservation != nil
            && retainedObservation == publicationId
            && retainedLoadState == .available
        if !hasCoherentRetained {
            playerLoadState = .loading
            selectedPlayerScores.removeAll()
            selectedPlayerScoreObservation = nil
            playerError = nil
        }
        do {
            let payload = try await profile(accountId: identity.accountId)
            try Task.checkCancellation()
            guard profileRequestRevision == requestRevision,
                  selectedPlayer == identity else {
                throw CancellationError()
            }
            guard pendingPublicationId == nil,
                  payload.observedPublicationId == publicationId else {
                if hasCoherentRetained {
                    selectedPlayerScores = retainedScores
                    selectedPlayerScoreObservation = retainedObservation
                    playerLoadState = retainedLoadState
                    playerError = retainedError
                }
                return
            }
            if payload.state == .syncing {
                selectedPlayerScores.removeAll()
                selectedPlayerScoreObservation = nil
                playerError = nil
                playerLoadState = .syncing
            } else {
                selectedPlayerScores = try payload.profile.scoreIndex(
                    requestedAccountId: identity.accountId
                )
                selectedPlayerScoreObservation = payload.observedPublicationId
                playerError = nil
                playerLoadState = .available
            }
            if previousSignature != playerScoreSignature { bumpSyncRevisions([.selectedPlayerScores]) }
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled, profileRequestRevision == requestRevision,
                  selectedPlayer == identity else { return }
            if hasCoherentRetained {
                selectedPlayerScores = retainedScores
                selectedPlayerScoreObservation = retainedObservation
                playerLoadState = retainedLoadState
                playerError = retainedError
            } else {
                selectedPlayerScores.removeAll()
                selectedPlayerScoreObservation = nil
                playerLoadState = .failed(ServiceIssue(error))
                playerError = error.localizedDescription
            }
            if previousSignature != playerScoreSignature { bumpSyncRevisions([.selectedPlayerScores]) }
        }
    }

    /// Reload the selected band's song-rows index, refusing a stale completion after a
    /// switch or a publication change (the same revision guard as
    /// ``refreshSelectedPlayer()``). A 503 while the band projection is unpublished
    /// becomes `.failed`, never an empty index.
    func refreshSelectedBand() async {
        guard let band = selectedBand else { return }
        bandRequestRevision += 1
        let requestRevision = bandRequestRevision
        let retainedScores = selectedBandScores
        let retainedObservation = selectedBandScoreObservation
        let retainedLoadState = bandLoadState
        let previousSignature = bandScoreSignature
        let hasCoherentRetained =
            retainedObservation != nil
            && retainedObservation == publicationId
            && retainedLoadState == .available
        if !hasCoherentRetained {
            bandLoadState = .loading
            selectedBandScores.removeAll()
            selectedBandScoreObservation = nil
        }
        do {
            let payload = try await client().bandSongRows(
                bandType: band.bandType, teamKey: band.teamKey
            )
            try await observe(publicationId: payload.observedPublicationId)
            try Task.checkCancellation()
            guard bandRequestRevision == requestRevision, selectedBand == band else {
                throw CancellationError()
            }
            guard pendingPublicationId == nil,
                  payload.observedPublicationId == publicationId else {
                if hasCoherentRetained {
                    selectedBandScores = retainedScores
                    selectedBandScoreObservation = retainedObservation
                    bandLoadState = retainedLoadState
                }
                return
            }
            selectedBandScores = try payload.response.scoreIndex(
                bandType: band.bandType, teamKey: band.teamKey
            )
            selectedBandScoreObservation = payload.observedPublicationId
            bandLoadState = .available
            if previousSignature != bandScoreSignature { bumpSyncRevisions([.selectedBandScores]) }
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled, bandRequestRevision == requestRevision,
                  selectedBand == band else { return }
            if hasCoherentRetained {
                selectedBandScores = retainedScores
                selectedBandScoreObservation = retainedObservation
                bandLoadState = retainedLoadState
            } else {
                selectedBandScores.removeAll()
                selectedBandScoreObservation = nil
                bandLoadState = .failed(ServiceIssue(error))
            }
            if previousSignature != bandScoreSignature { bumpSyncRevisions([.selectedBandScores]) }
        }
    }

    /// Apply the selected band's scores only to Songs from the same current observation
    /// (``hasCurrentPlayerScores(forCatalogue:)``'s rule for the band index).
    ///
    /// - Parameter catalogueObservation: Generation observed for the displayed Songs rows.
    /// - Returns: True only for a selected, available, generation-matched band index.
    func hasCurrentBandScores(forCatalogue catalogueObservation: Int?) -> Bool {
        guard selectedBand != nil, bandLoadState == .available,
              let catalogueObservation else { return false }
        return SongRelatedPublicationPolicy.matches(
            catalogue: catalogueObservation, related: selectedBandScoreObservation,
            current: publicationId
        )
    }

    /// Drop the in-memory band selection and its index.
    private func clearSelectedBand(notifySyncEngine: Bool = true) {
        let previousBand = selectedBand
        bandRequestRevision += 1
        if previousBand != nil { offlineSubjectSyncEngine.invalidateSelectionEpoch() }
        selectedBand = nil
        selectedBandScores.removeAll()
        selectedBandScoreObservation = nil
        bandLoadState = .none
        if let previousBand {
            purgeSnapshots(containing: previousBand.teamKey)
            if notifySyncEngine { offlineSubjectSyncEngine.handleSelectionChange() }
        }
    }

    /// Apply selected scores only to Songs from the same current observation.
    ///
    /// - Parameter catalogueObservation: Generation observed for the displayed Songs rows.
    /// - Returns: True only for selected, available, generation-matched score data.
    func hasCurrentPlayerScores(forCatalogue catalogueObservation: Int?) -> Bool {
        guard selectedPlayer != nil, playerLoadState == .available,
              let catalogueObservation else { return false }
        return SongRelatedPublicationPolicy.matches(
            catalogue: catalogueObservation, related: selectedPlayerScoreObservation,
            current: publicationId
        )
    }

    /// Read one profile under the same observed publication as other visible pages.
    ///
    /// - Parameter accountId: Validated public player key.
    /// - Returns: Typed score data with response provenance.
    /// - Throws: Network, status, cancellation or generation errors.
    private func profile(accountId: String) async throws -> PlayerProfilePayload {
        let result = try await client().playerProfile(accountId: accountId)
        try Task.checkCancellation()
        try await observe(publicationId: result.observedPublicationId)
        try Task.checkCancellation()
        return result
    }

    /// Already decoded art for a tile, without suspending or touching the network.
    ///
    /// Lazy lists rebuild rows as they scroll back into view; reading this in the
    /// row's initializer lets it draw its cover in the first frame instead of
    /// building a spinner and laying the row out a second time when the async
    /// lookup in ``preparedArtwork(raw:maxPixels:)`` returns.
    ///
    /// - Parameters:
    ///   - raw: Public artwork path from a validated song.
    ///   - maxPixels: The same bounded edge later passed to ``preparedArtwork(raw:maxPixels:)``.
    /// - Returns: The decoded image for the current publication, or nil when not yet decoded.
    func cachedArtwork(raw: String, maxPixels: Int) -> CGImage? {
        guard (1...2048).contains(maxPixels) else { return nil }
        return thumbnails.object(forKey: Self.thumbnailKey(raw: raw, maxPixels: maxPixels))?.image
    }

    /// Cache key shared by the synchronous and asynchronous decoded-art lookups.
    ///
    /// - Parameters:
    ///   - raw: Public artwork path.
    ///   - maxPixels: Bounded displayed edge.
    /// - Returns: One key per path and decoded size.
    private static func thumbnailKey(raw: String, maxPixels: Int) -> NSString {
        NSString(string: "\(raw)|\(maxPixels)")
    }

    /// Report the last resolved origin for a decoded raw artwork string.
    ///
    /// - Parameter raw: Service album-art string.
    /// - Returns: Memory, disk or network origin, if this session decoded it.
    func artworkSource(raw: String) -> ArtworkSource? {
        decodedArtworkSources
            .first(where: { $0.key.raw == raw })?
            .value
    }

    /// Remember the currently shown backdrop for next-launch seed ordering.
    ///
    /// - Parameter raw: Service album-art string painted by a backdrop.
    func markArtworkShown(raw: String) async {
        await artwork.markShown(raw: raw)
    }

    /// Flush manifest work before sync completion or scene backgrounding.
    func flushArtworkPersistence() async {
        await artwork.flushPersistence()
        await syncStateStore.sweepTemporaryFiles()
    }

    /// Promote viewed artwork once when the user enables durable synchronization.
    ///
    /// - Parameter references: Canonical catalogue and Shop artwork references.
    /// - Returns: One-shot memory-to-disk promotion outcome.
    func promoteMemoryArtwork(
        references: [ArtworkSyncReference]
    ) async -> ArtworkPromotionReport {
        guard artworkSyncWritesEnabled, !isClearingSyncedArtwork,
              !references.isEmpty else {
            return .none
        }
        let state = await syncStateStore.snapshot()
        let itemByRaw = Dictionary(
            state.itemsBySongId.values.map { ($0.raw, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let candidates = references.map { reference in
            let item = itemByRaw[reference.raw]
            return ArtworkPromotionCandidate(
                url: reference.url,
                raw: reference.raw,
                expectedSHA256: item?.sha256
                    ?? syncStateStore.cachedSHA256(raw: reference.raw),
                expectedBytes: item?.bytes,
                contentType: item?.contentType
            )
        }
        let report = await artwork.promoteMemoryToDisk(candidates)
        if report.promoted > 0 {
            await syncStorage.refresh(artwork: artwork)
        }
        return report
    }

    /// Apply the user preference without disturbing CALayers already painted.
    ///
    /// - Parameter enabled: Whether future bytes may be persisted.
    func setArtworkSyncWritesEnabled(_ enabled: Bool) async {
        artworkSyncWritesEnabled = enabled
        await syncStateStore.setWritesEnabled(enabled)
        _ = await artwork.setWritesEnabled(enabled)
    }

    /// Keep a failed clear visible across Settings views until a subsequent clear succeeds.
    func recordSyncClearResult(_ cleared: Bool, message: String) {
        syncClearError = cleared ? nil : message
    }

    /// Explicitly purge only synced artwork without disturbing mounted layers or Songs.
    ///
    /// - Returns: Whether persisted artwork bytes were cleanly cleared.
    @discardableResult
    func clearSyncedArtwork() async -> Bool {
        guard !isClearingSyncedArtwork else { return false }
        isClearingSyncedArtwork = true
        defer { isClearingSyncedArtwork = false }
        artworkSyncEngine.cancelForClear()
        cancelSyncObjectLoads()
        cancelAllArtworkPrefetches()
        cancelThumbnailLoads()
        thumbnails.removeAllObjects()
        decodedThumbnailKeys.removeAll()
        decodedArtworkSources.removeAll()
        await syncStateStore.clearAll()
        let artworkCleared = await artwork.clearSyncedArtwork()
        let snapshot = await artwork.storageSnapshot()
        if artworkCleared {
            syncStorage.reset(minimumGeneration: snapshot.generation)
            artworkSyncEngine.refresh()
        } else {
            syncStorage.retainArtworkStorage(after: snapshot)
        }
        return artworkCleared
    }

    /// Cancel both structured engines, clear cached ETags, reset metrics, and reschedule
    /// all enabled structured domains whenever corruption recovery replaces the entire SQLite database.
    private func handleCorruptOfflineStoreRecovery() {
        let sqliteDomains: [SyncDomainID] = [
            .topSongLeaderboards, .topGlobalLeaderboards, .selectedProfileScores, .selectedProfileRivals,
        ]
        offlineGlobalSyncEngine.cancelForClear()
        offlineSubjectSyncEngine.cancelForClear()
        for candidate in sqliteDomains {
            pendingDisabledDomainClears.remove(candidate)
            syncStorage.reset(domain: candidate, minimumGeneration: syncStorage.nextGeneration())
        }
        bumpSyncRevisions([.offlineData, .selectedPlayerScores, .selectedBandScores])
        guard inFlightClearAllTask == nil else { return }
        if !clearingOfflineDomains.isEmpty {
            recoveredFullOfflineStoreDomains.formUnion(clearingOfflineDomains)
            return
        }
        for candidate in sqliteDomains where SyncDomainSettings.setting(for: candidate)?.value() == true {
            syncActivity.scheduleResyncWhenOnline(candidate)
        }
    }

    /// Clear only one structured domain, joining any in-flight clear and re-syncing only when enabled and online.
    @discardableResult
    func clearOfflineDomain(_ domain: SyncDomainID) async -> Bool {
        guard domain != .songs, domain != .albumArt else { return false }
        if let existing = inFlightOfflineDomainClears[domain] {
            return await existing.value
        }
        if let clearAll = inFlightClearAllTask {
            return await clearAll.value.domains[domain] == true
        }
        clearingOfflineDomains.insert(domain)
        recoveredFullOfflineStoreDomains.remove(domain)
        syncActivity.beginClearing([domain])
        let sibling: SyncDomainID? = switch domain {
        case .topSongLeaderboards: .topGlobalLeaderboards
        case .topGlobalLeaderboards: .topSongLeaderboards
        case .selectedProfileScores: .selectedProfileRivals
        case .selectedProfileRivals: .selectedProfileScores
        default: nil
        }
        let sqliteDomains: [SyncDomainID] = [
            .topSongLeaderboards, .topGlobalLeaderboards, .selectedProfileScores, .selectedProfileRivals,
        ]
        let task = Task<Bool, Never> { @MainActor in
            var recoveredWholeStore = false
            defer {
                recoveredFullOfflineStoreDomains.remove(domain)
                inFlightOfflineDomainClears.removeValue(forKey: domain)
                clearingOfflineDomains.remove(domain)
                syncActivity.finishClearing([domain])
                if recoveredWholeStore {
                    for candidate in sqliteDomains where candidate != domain {
                        if SyncDomainSettings.setting(for: candidate)?.value() == true {
                            syncActivity.scheduleResyncWhenOnline(candidate)
                        }
                    }
                } else if let sibling, SyncDomainSettings.setting(for: sibling)?.value() == true {
                    syncActivity.scheduleResyncWhenOnline(sibling)
                }
            }
            let result = await syncActivity.clear(domain)
            recoveredWholeStore = recoveredFullOfflineStoreDomains.remove(domain) != nil
            if case let .failed(message) = result {
                Self.log.error("Couldn’t clear \(domain.rawValue): \(message)")
                if SyncDomainSettings.setting(for: domain)?.value() == false {
                    pendingDisabledDomainClears.insert(domain)
                }
                await refreshOfflineStorage([domain], retainKnownWhenEmpty: true)
                return false
            }
            if case .busy = result {
                if SyncDomainSettings.setting(for: domain)?.value() == false {
                    pendingDisabledDomainClears.insert(domain)
                }
                await refreshOfflineStorage([domain], retainKnownWhenEmpty: true)
                return false
            }
            if recoveredWholeStore {
                for candidate in sqliteDomains {
                    pendingDisabledDomainClears.remove(candidate)
                    syncStorage.reset(domain: candidate, minimumGeneration: syncStorage.nextGeneration())
                }
                bumpSyncRevisions([.offlineData, .selectedPlayerScores, .selectedBandScores])
            } else {
                pendingDisabledDomainClears.remove(domain)
                syncStorage.reset(domain: domain, minimumGeneration: syncStorage.nextGeneration())
                let otherStructured = SyncDomainID.allCases.filter {
                    $0 != .songs && $0 != .albumArt && $0 != domain
                }
                await refreshOfflineStorage(otherStructured)
                var revisions: Set<SyncRefreshDomain> = [.offlineData]
                if domain == .selectedProfileScores || domain == .selectedProfileRivals {
                    revisions.formUnion([.selectedPlayerScores, .selectedBandScores])
                }
                bumpSyncRevisions(revisions)
            }
            if SyncDomainSettings.setting(for: domain)?.value() == true {
                syncActivity.scheduleResyncWhenOnline(domain)
            }
            return true
        }
        inFlightOfflineDomainClears[domain] = task
        return await task.value
    }

    /// Retry failed disabled-domain clears and orphaned trash cleanup on foreground, registration, or reconnect.
    func reconcileDisabledOfflineDomains() async {
        let structuredDomains = SyncDomainID.allCases.filter { $0 != .songs && $0 != .albumArt }
        let metrics = await offlineStore.storageMetrics()
        let bothLeaderboardsDisabled =
            !SyncDomainSettings.topSongLeaderboards.value()
            && !SyncDomainSettings.topGlobalLeaderboards.value()
        for domain in structuredDomains {
            guard SyncDomainSettings.setting(for: domain)?.value() == false else {
                pendingDisabledDomainClears.remove(domain)
                continue
            }
            let engineRunning = syncActivity.engine(domain)?.isRunning == true
            let hasStored = await offlineStore.hasStoredState(for: domain)
            var hasOrphanedShared = false
            if bothLeaderboardsDisabled, domain == .topGlobalLeaderboards {
                hasOrphanedShared = await offlineStore.hasStoredSharedGlobalState()
            }
            guard pendingDisabledDomainClears.contains(domain)
                || engineRunning
                || hasStored
                || hasOrphanedShared
                || (metrics[domain]?.itemCount ?? 0) > 0
                || (metrics[domain]?.bytes ?? 0) > 0 else { continue }
            _ = await clearOfflineDomain(domain)
        }
    }

    /// Refresh the structured storage total after instrument pruning, independently of Songs.
    func refreshOfflineInstrumentStorage() async {
        await refreshOfflineStorage([.topSongLeaderboards])
    }

    /// Hydrate durable structured metrics before Settings can first render after launch.
    func refreshOfflineStorage(_ domains: [SyncDomainID] = SyncDomainID.allCases.filter {
        $0 != .songs && $0 != .albumArt
    }, retainKnownWhenEmpty: Bool = false) async {
        let metrics = await offlineStore.storageMetrics()
        for domain in domains {
            let snapshot = metrics[domain] ?? (bytes: 0, itemCount: 0)
            if retainKnownWhenEmpty, !SyncStorageModel.canClear(bytes: snapshot.bytes, itemCount: snapshot.itemCount),
               let previous = syncStorage.domains[domain],
               SyncStorageModel.canClear(bytes: previous.bytes, itemCount: previous.itemCount) {
                continue
            }
            syncStorage.publish(domain, bytes: snapshot.bytes, itemCount: snapshot.itemCount,
                generation: syncStorage.nextGeneration())
        }
    }

    /// Clear artwork and the always-on Songs snapshot while retaining visible rows.
    ///
    /// - Returns: Whether both persisted artwork and the durable Songs snapshot were cleared.
    @discardableResult
    func clearAllSyncedData() async -> Bool {
        guard !isClearingSyncedData else { return false }
        isClearingSyncedArtwork = true
        isClearingSongs = true
        let structuredDomains = Set(SyncDomainID.allCases.filter { $0 != .songs && $0 != .albumArt })
        clearingOfflineDomains = structuredDomains
        syncActivity.beginClearing(structuredDomains)
        let task = Task<(overall: Bool, domains: [SyncDomainID: Bool]), Never> { @MainActor in
            var songsCleared = false
            var artworkCleared = false
            defer {
                inFlightClearAllTask = nil
                clearingOfflineDomains.removeAll()
                isClearingSongs = false
                isClearingSyncedArtwork = false
                syncActivity.finishClearing(structuredDomains)
                if songsCleared, syncActivity.connectivity != .offline {
                    songsSyncEngine.sync(.clearAll)
                }
                if artworkCleared, syncActivity.connectivity != .offline, ArtworkSettingsKey.bool(.syncEnabled, default: true) {
                    artworkSyncEngine.refresh()
                }
            }
            artworkSyncEngine.cancelForClear()
            songsSyncEngine.cancelForClear()
            syncActivity.cancelOfflineForRootClear()
            cancelSyncObjectLoads()
            cancelAllArtworkPrefetches()
            cancelThumbnailLoads()
            thumbnails.removeAllObjects()
            decodedThumbnailKeys.removeAll()
            decodedArtworkSources.removeAll()
            await syncStateStore.clearAll()
            artworkCleared = await artwork.clearSyncedArtwork()
            let snapshot = await artwork.storageSnapshot()
            if artworkCleared { syncStorage.reset(minimumGeneration: snapshot.generation) }
            else { syncStorage.retainArtworkStorage(after: snapshot) }
            await songsStore.flushPersistence()
            songsCleared = await songsStore.clear()
            if songsCleared { syncStorage.reset(domain: .songs) }
            else { await refreshSongsStorage(retainKnownWhenEmpty: true) }
            let rootCleared = await offlineStore.clear()
            var domainDiskCleared: [SyncDomainID: Bool] = [:]
            for domain in structuredDomains { domainDiskCleared[domain] = rootCleared }
            var domainCleared: [SyncDomainID: Bool] = [:]
            for domain in structuredDomains {
                let cleared = domainDiskCleared[domain] == true
                domainCleared[domain] = cleared
                if cleared {
                    pendingDisabledDomainClears.remove(domain)
                    syncStorage.reset(domain: domain, minimumGeneration: syncStorage.nextGeneration())
                } else {
                    if SyncDomainSettings.setting(for: domain)?.value() == false {
                        pendingDisabledDomainClears.insert(domain)
                    }
                    await refreshOfflineStorage([domain], retainKnownWhenEmpty: true)
                }
            }
            let allOfflineCleared = structuredDomains.allSatisfy { domainCleared[$0] == true }
            bumpSyncRevisions([.offlineData, .selectedPlayerScores, .selectedBandScores])
            for domain in structuredDomains where SyncDomainSettings.setting(for: domain)?.value() == true
                && domainCleared[domain] == true {
                syncActivity.scheduleResyncWhenOnline(domain)
            }
            return (artworkCleared && songsCleared && allOfflineCleared, domainCleared)
        }
        inFlightClearAllTask = task
        return await task.value.overall
    }

    /// Apply a confirmed public sync delta and immediately invalidate replaced art.
    @discardableResult
    func applySyncDomain(
        _ domain: SyncArtworkDomain, cursor: String, etag: String?
    ) async -> Bool {
        let delta = await syncStateStore.apply(domain, cursor: cursor, etag: etag)
        let state = await syncStateStore.snapshot()
        let reconciledRaws = await artwork.reconcileWithSync(
            referencedShas: Set(state.itemsBySongId.values.map(\.sha256)),
            syncedRaws: Set(state.itemsBySongId.values.map(\.raw)),
            pruneUnreferenced: domain.status == .ready
        )
        let affectedRaws = delta.affectedRaws.union(reconciledRaws)
        evictRemovedArtwork(raws: affectedRaws)
        for sha in delta.unreferencedShas {
            await artwork.removeSyncObject(sha256: sha, raws: affectedRaws)
        }
        if affectedRaws.contains(where: {
            backgroundCoordinator.overlay?.raw == $0
                || backgroundCoordinator.carousel.state.currentRaw == $0
        }) {
            backgroundCoordinator.invalidateArtwork(raws: affectedRaws)
        }
        return !delta.unreferencedShas.isEmpty || !reconciledRaws.isEmpty
    }

    /// Cancel all active SHA-addressed bulk mirror downloads.
    func cancelSyncObjectLoads() {
        syncObjectLoads.values.forEach { $0.task.cancel() }
        syncObjectLoads.removeAll()
    }

    /// Download, verify and persist one ready mirror object.
    func ensureSyncObject(_ item: SyncArtworkItem, allowsCellular: Bool) async throws {
        let waiter = UUID()
        let sha = item.sha256
        let load: SyncObjectLoad
        if let existing = syncObjectLoads[sha] {
            load = existing
        } else {
            let task = Task { @MainActor [weak self] in
                guard let self else { throw CancellationError() }
                defer { self.finishSyncObjectLoad(sha256: sha) }
                try await self.ensureSyncObjectDownload(
                    item, allowsCellular: allowsCellular
                )
            }
            load = SyncObjectLoad(task: task)
            syncObjectLoads[sha] = load
        }
        let token = load.token
        load.waiters.insert(waiter)
        return try await withTaskCancellationHandler {
            defer { releaseSyncObjectWaiter(waiter, sha256: sha, token: token) }
            try await load.task.value
            try Task.checkCancellation()
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.releaseSyncObjectWaiter(waiter, sha256: sha, token: token)
            }
        }
    }

    private func releaseSyncObjectWaiter(
        _ waiter: UUID, sha256: String, token: UUID
    ) {
        guard let load = syncObjectLoads[sha256], load.token == token,
              load.waiters.remove(waiter) != nil,
              load.waiters.isEmpty else { return }
        load.task.cancel()
        syncObjectLoads[sha256] = nil
    }

    private func finishSyncObjectLoad(sha256: String) {
        if syncObjectLoads[sha256]?.waiters.isEmpty == true {
            syncObjectLoads[sha256] = nil
        }
    }

    private func ensureSyncObjectDownload(
        _ item: SyncArtworkItem, allowsCellular: Bool
    ) async throws {
        try Task.checkCancellation()
        guard !(await artwork.isCached(sha256: item.sha256)) else { return }
        let client = try client()
        do {
            let result = try await client.syncArtwork(
                sha256: item.sha256, raw: item.raw, allowsCellular: allowsCellular
            )
            try Task.checkCancellation()
            try await artwork.storeSyncObject(
                result.data, item: item, contentType: result.contentType
            )
            if let legacy = try? client.artworkURL(item.raw) {
                await artwork.removeLegacyURL(legacy)
            }
        } catch FestivalAPIError.httpStatus(404) {
            try Task.checkCancellation()
            await syncStateStore.removeMapping(raw: item.raw)
            artworkSyncEngine.requestRerun()
            guard let legacy = try client.artworkURL(item.raw) else {
                throw FestivalAPIError.invalidArtwork
            }
            try await artwork.ensureCached(legacy, raw: item.raw)
        }
    }

    func syncSnapshot() async -> SyncState {
        await syncStateStore.snapshot()
    }

    func prepareSyncState(origin: URL, appVersion: String) async {
        await syncStateStore.prepare(origin: origin, appVersion: appVersion)
    }

    func enterLegacySyncMode() async {
        await syncStateStore.enterLegacyDirect()
    }

    /// Start the app-owned bulk sync only from process composition roots.
    func startArtworkSync() {
        guard artworkSyncStartTask == nil else { return }
        artworkSyncStartTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.songsSyncEngine.waitForInitialAttempt(timeout: .seconds(3))
            await Task.yield()
            await self.waitForVisibleArtwork(timeout: .milliseconds(1_500))
            guard !Task.isCancelled else { return }
            self.artworkSyncLaunchAdmitted = true
            self.artworkSyncEngine.start()
        }
    }

    /// Signal that visible background art has either painted or been intentionally
    /// omitted, allowing launch to admit lower-priority bulk downloads.
    func markVisibleArtworkSettled() {
        visibleArtworkSettled = true
    }

    /// Register that the launch has a mounted backdrop consumer.
    func markVisibleArtworkDemanded() {
        visibleArtworkDemanded = true
    }

    private func waitForVisibleArtwork(timeout: Duration) async {
        guard visibleArtworkDemanded else { return }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !visibleArtworkSettled,
              !artworkPaths.isEmpty,
              ContinuousClock.now < deadline,
              !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    /// Coalesce UserDefaults notifications and ignore writes to unrelated dotted keys.
    private func coalesceArtworkPreference() {
        let latest = ArtworkSettingsKey.bool(
            .syncEnabled, default: true, in: artworkSettingsStorage
        )
        guard latest != observedArtworkPreference else { return }
        observedArtworkPreference = latest
        if !latest { stopArtworkSync() }
        artworkPreferenceTask?.cancel()
        artworkPreferenceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(25))
            guard !Task.isCancelled, let self else { return }
            await self.setArtworkSyncWritesEnabled(self.observedArtworkPreference)
        }
    }

    /// Stop active Album Art immediately when either Settings renderer disables it.
    func stopArtworkSync() {
        syncActivity.hideIndicatorImmediately()
        artworkSyncEngine.cancelForClear()
    }

    /// Resolve the full validated catalogue plus current Shop art for bulk sync.
    func artworkSyncReferences() async -> [ArtworkSyncReference] {
        guard !sourceArtworkPaths.isEmpty else { return [] }
        let client: FestivalAPI
        do {
            client = try self.client()
        } catch {
            return []
        }
        var unique: [URL: ArtworkSyncReference] = [:]
        let raws = sourceArtworkPaths
            + (currentShop?.shop.songs.compactMap(\.albumArt) ?? [])
        for raw in raws {
            guard let url = try? client.artworkURL(raw) else { continue }
            unique[url] = ArtworkSyncReference(url: url, raw: raw)
        }
        return Array(unique.values)
    }

    /// Reuse bounded, decoded art instead of decoding the same cover while scrolling.
    ///
    /// - Parameters:
    ///   - raw: Public artwork path from a validated song.
    ///   - maxPixels: Bounded displayed edge, at most 2,048 pixels.
    /// - Returns: ImageIO result and whether this process already held its image bytes.
    /// - Throws: Invalid artwork, configuration, transport or cancellation errors.
    func preparedArtwork(
        raw: String, maxPixels: Int, allowNetwork: Bool = true,
        scope: ArtworkRequestScope = .onDemand
    ) async throws -> (image: CGImage, fromMemory: Bool, source: ArtworkSource) {
        guard (1...2048).contains(maxPixels) else {
            throw FestivalAPIError.invalidArtwork
        }
        let key = Self.thumbnailKey(raw: raw, maxPixels: maxPixels)
        let thumbnailKey = ThumbnailKey(
            raw: raw, maxPixels: maxPixels, allowNetwork: allowNetwork, scope: scope
        )
        if let cached = thumbnails.object(forKey: key) {
            return (
                cached.image, true,
                decodedArtworkSources[thumbnailKey] ?? .memory
            )
        }
        let waiter = UUID()
        let load = acquireThumbnailLoad(thumbnailKey)
        load.waiters.insert(waiter)
        return try await withTaskCancellationHandler {
            defer { releaseThumbnailWaiter(waiter, key: thumbnailKey, load: load) }
            let result = try await load.task.value
            try Task.checkCancellation()
            return (result.image, result.fromMemory, result.source)
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.releaseThumbnailWaiter(waiter, key: thumbnailKey, load: load)
            }
        }
    }

    /// Load a chart under the same observable publication as the catalogue.
    ///
    /// - Parameters:
    ///   - songId: Catalog identifier for the requested song.
    ///   - instrument: Solo instrument chart.
    ///   - page: One-based page number.
    ///   - top: Ten preview rows or the full 25-row page.
    ///   - leeway: Present only when invalid-score filtering is enabled.
    /// - Returns: Validated score page and publication provenance.
    /// - Throws: Client configuration, transport, decoding or validation failures.
    func leaderboard(
        songId: String, instrument: Instrument, page: Int,
        top: Int = 25, leeway: Double?
    ) async throws -> LeaderboardPayload {
        let payload = try await client().leaderboard(
            songId: songId, instrument: instrument, page: page,
            top: top, leeway: leeway
        )
        try await observe(publicationId: payload.observedPublicationId)
        return payload
    }

    /// Load structured path text and propagate its observed publication to navigation.
    ///
    /// - Parameters:
    ///   - song: Catalog record containing the optional path generation.
    ///   - instrument: Path-capable solo chart.
    ///   - difficulty: Selected CHOpt path difficulty.
    /// - Returns: Validated text path and explicit freshness.
    /// - Throws: Service, decoding, publication or transport errors.
    func pathData(
        song: Song, instrument: Instrument, difficulty: PathDifficulty
    ) async throws -> SongPathDataPayload {
        let result = try await client().pathData(
            songId: song.songId, instrument: instrument, difficulty: difficulty,
            generationId: song.pathArtifactGenerationId
        )
        try await observe(publicationId: result.observedPublicationId)
        return result
    }

    /// Load a bounded, decoded path image under the same publication as Songs.
    ///
    /// - Parameters:
    ///   - song: Catalog record containing the optional path generation.
    ///   - instrument: Path-capable solo chart.
    ///   - difficulty: Selected CHOpt path difficulty.
    /// - Returns: Immutable image and explicit freshness.
    /// - Throws: Service, image, publication or transport errors.
    func pathImage(
        song: Song, instrument: Instrument, difficulty: PathDifficulty
    ) async throws -> SongPathImagePayload {
        let result = try await client().pathImage(
            songId: song.songId, instrument: instrument, difficulty: difficulty,
            generationId: song.pathArtifactGenerationId
        )
        try await observe(publicationId: result.observedPublicationId)
        return result
    }

    /// Force-check the live service generation and notify views when it changes.
    ///
    /// - Returns: The currently published, validated service generation.
    /// - Throws: Service, transport or publication-consistency failures.
    func refreshPublication() async throws -> Publication {
        let result = try await client().publication(force: true)
        try await observe(publicationId: result.publicationId)
        if let publicationStageTask {
            await publicationStageTask.value
        }
        return result
    }

    // MARK: - Live publication updates

    /// Hold one window's demand for the live publication socket (issue #304).
    ///
    /// - Parameter token: The window's stable token.
    func acquireLiveUpdates(_ token: UUID) {
        liveConnection?.acquire(token, session: self)
    }

    /// Give back one window's demand; the socket closes when no window holds any.
    ///
    /// - Parameter token: The window's token.
    func releaseLiveUpdates(_ token: UUID) {
        liveConnection?.release(token)
    }

    // MARK: - Publication observation

    /// A new generation is staged while the current coherent generation remains visible.
    /// Pages refresh only when the replacement feeds commit atomically.
    ///
    /// Internal rather than private so same-module `FestivalSession+<Feature>.swift`
    /// extensions (see PROGRESS.md's lane file ownership) can feed their own reads
    /// through the same publication-consistency tracking as the methods below.
    ///
    /// - Parameter publicationId: Validated service generation, even for unpinned bytes.
    /// - Throws: Cancellation while staging is scheduled.
    func observe(publicationId: Int, catalog: CatalogPayload? = nil) async throws {
        if let previous = self.publicationId {
            guard publicationId > previous else { return }
            pendingPublicationId = max(publicationId, pendingPublicationId ?? publicationId)
            guard publicationStageTask == nil else { return }
            guard let target = pendingPublicationId else { return }
            beginPublicationStaging(target: target, catalog: catalog)
            return
        }
        if committedCatalog?.isStale == true {
            if let pending = pendingPublicationId, publicationId <= pending { return }
            pendingPublicationId = max(publicationId, pendingPublicationId ?? publicationId)
            guard publicationStageTask == nil, let target = pendingPublicationId else { return }
            beginPublicationStaging(target: target, catalog: catalog)
            return
        }
        self.publicationId = publicationId
    }

    /// Wait for any in-flight publication staging attempt to finish (commit or fail).
    func awaitPublicationStaging() async {
        while let task = publicationStageTask {
            await task.value
        }
    }

    /// Begin one cancellable double-buffer pass for a newer publication.
    func beginPublicationStaging(
        target: Int, catalog: CatalogPayload? = nil,
        source: PublicationCommitSource = .direct
    ) {
        pendingPublicationId = max(target, pendingPublicationId ?? target)
        guard publicationStageTask == nil else { return }
        publicationStageTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.stagePublication(target, catalog: catalog, source: source)
            self.publicationStageTask = nil
            if let next = self.pendingPublicationId,
               next != self.publicationId {
                self.beginPublicationStaging(target: next)
            }
        }
    }

    /// Load every feed required by Songs before swapping any visible publication state.
    private func stagePublication(
        _ target: Int, catalog suppliedCatalog: CatalogPayload? = nil,
        source: PublicationCommitSource
    ) async {
        do {
            var catalog: CatalogPayload
            var rawData: Data?
            var commitSource = source
            if let suppliedCatalog {
                catalog = suppliedCatalog
            } else {
                switch songsSyncEngine.catalogMode {
                case .live:
                    if let staged = await songsSyncEngine.catalogForStaging(target) {
                        catalog = staged
                        commitSource = .engine
                    } else {
                        let read = try await sharedCatalogRead(
                            minimumPublication: target
                        )
                        catalog = read.payload
                        rawData = read.rawData
                    }
                case .unknown, .legacySongs:
                    let read = try await sharedCatalogRead(
                        minimumPublication: target
                    )
                    catalog = read.payload
                    rawData = read.rawData
                }
            }
            try Task.checkCancellation()
            if catalog.observedPublicationId < target {
                if rawData != nil {
                    let read = try await sharedCatalogRead(
                        minimumPublication: target
                    )
                    catalog = read.payload
                    rawData = read.rawData
                    commitSource = source
                }
                if catalog.observedPublicationId < target {
                    if pendingPublicationId == target { pendingPublicationId = nil }
                    return
                }
            }
            if catalog.observedPublicationId > target {
                try await observe(publicationId: catalog.observedPublicationId)
                return
            }
            let shop = try await client().shop()
            try Task.checkCancellation()
            guard shop.observedPublicationId >= target else {
                if pendingPublicationId == target { pendingPublicationId = nil }
                return
            }
            guard shop.observedPublicationId == target else {
                try await observe(publicationId: shop.observedPublicationId)
                return
            }
            let player: PlayerProfilePayload?
            let band: BandSongRowsPayload?
            if let selectedPlayer {
                player = try await client().playerProfile(accountId: selectedPlayer.accountId)
                band = nil
            } else if let selectedBand {
                player = nil
                band = try await client().bandSongRows(
                    bandType: selectedBand.bandType, teamKey: selectedBand.teamKey
                )
            } else {
                player = nil
                band = nil
            }
            try Task.checkCancellation()
            if player.map({ $0.observedPublicationId != target }) == true
                || band.map({ $0.observedPublicationId != target }) == true {
                let newer = max(
                    player?.observedPublicationId ?? target,
                    band?.observedPublicationId ?? target
                )
                if newer > target {
                    try await observe(publicationId: newer)
                } else if pendingPublicationId == target {
                    pendingPublicationId = nil
                }
                return
            }
            guard pendingPublicationId == target, !Task.isCancelled else { return }
            commitPublication(
                target, catalog: catalog, shop: shop, player: player, band: band,
                source: commitSource
            )
            let candidates = catalog.catalog.songs.compactMap(\.albumArt).filter { !$0.isEmpty }
            reconcileArtworkPaths(candidates)
            if songsSyncEngine.catalogMode == .legacySongs, let rawData {
                do {
                    try await songsStore.persistLegacy(
                        rawData: rawData, payload: catalog
                    )
                } catch {
                    Self.log.error(
                        "Legacy songs snapshot persistence failed during publication staging: \(error.localizedDescription)"
                    )
                }
            }
        } catch {
            if pendingPublicationId == target { pendingPublicationId = nil }
            // Keep the coherent current generation visible. A later read retries staging.
        }
    }

    /// Atomically publish all coherent N+1 values on the Main Actor.
    private func commitPublication(
        _ target: Int, catalog: CatalogPayload, shop: ShopPayload,
        player: PlayerProfilePayload?, band: BandSongRowsPayload?,
        source: PublicationCommitSource
    ) {
        let promotedStaleCatalogue = committedCatalog?.isStale == true
            && !catalog.isStale
        let previousCatalogue = committedCatalog
        let previousShop = currentShop
        let previousPlayer = playerScoreSignature
        let previousBand = bandScoreSignature
        publicationId = target
        pendingPublicationId = nil
        committedCatalog = catalog
        atomicCatalogToConsume = catalog
        atomicShopToConsume = shop
        applyCatalogPresentation(catalog)
        let shopChanged = applyShop(shop)
        if let selectedPlayer, let player {
            profileRequestRevision += 1
            if player.state == .syncing {
                selectedPlayerScores.removeAll()
                selectedPlayerScoreObservation = nil
                playerLoadState = .syncing
            } else if let scores = try? player.profile.scoreIndex(
                requestedAccountId: selectedPlayer.accountId
            ) {
                selectedPlayerScores = scores
                selectedPlayerScoreObservation = target
                playerLoadState = .available
            }
            playerError = nil
        }
        if let selectedBand, let band {
            bandRequestRevision += 1
            if let scores = try? band.response.scoreIndex(
                bandType: selectedBand.bandType, teamKey: selectedBand.teamKey
            ) {
                selectedBandScores = scores
                selectedBandScoreObservation = target
                bandLoadState = .available
            }
        }
        var changed: Set<SyncRefreshDomain> = [.publication]
        if promotedStaleCatalogue || previousCatalogue?.catalog != catalog.catalog {
            changed.insert(.songs)
        }
        if shopChanged || previousShop != currentShop { changed.insert(.shop) }
        if previousPlayer != playerScoreSignature { changed.insert(.selectedPlayerScores) }
        if previousBand != bandScoreSignature { changed.insert(.selectedBandScores) }
        bumpSyncRevisions(changed)
        if source == .direct, songsSyncEngine.catalogMode != .legacySongs {
            songsSyncEngine.sync(.publication)
        }
    }

    /// Consume the rollover slots a Songs renderer adopted without rebuilding.
    func consumeAtomicSongsRolloverIfMatching(publicationId: Int) {
        if atomicCatalogToConsume?.observedPublicationId == publicationId {
            atomicCatalogToConsume = nil
        }
        if atomicShopToConsume?.observedPublicationId == publicationId {
            atomicShopToConsume = nil
        }
    }

    /// Apply one catalogue's current-season and bounded artwork choices.
    func applyCatalogPresentation(_ payload: CatalogPayload) {
        catalogCurrentSeason = payload.catalog.currentSeason
        firstRunSongPool = FirstRunDemoSongs.sessionPool(from: payload.catalog.songs)
        firstRunSongPoolObservation = payload.observedPublicationId
    }

    /// Apply one coherent Shop payload and its ID lookup atomically.
    @discardableResult
    private func applyShop(_ result: ShopPayload) -> Bool {
        let previous = currentShop
        currentShop = result
        shopOffersById = Dictionary(
            result.shop.songs.map { ($0.songId, $0) },
            uniquingKeysWith: { original, _ in original }
        )
        shopError = nil
        return previous != currentShop
    }

    /// Queue cache eviction for a player or band identity removed from selection.
    private func purgeSnapshots(containing fragment: String) {
        guard let client = try? client() else { return }
        Task { await client.purgeSnapshots(containing: fragment) }
    }
}

// MARK: - Thumbnail loading and prefetch

extension FestivalSession {
    private struct ThumbnailResult: @unchecked Sendable {
        let image: CGImage
        let fromMemory: Bool
        let source: ArtworkSource
    }

    private final class ThumbnailLoad: @unchecked Sendable {
        let token: UUID
        let task: Task<ThumbnailResult, Error>
        var waiters: Set<UUID> = []

        init(token: UUID, task: Task<ThumbnailResult, Error>) {
            self.token = token
            self.task = task
        }
    }

    private struct ThumbnailKey: Hashable {
        let raw: String
        let maxPixels: Int
        let allowNetwork: Bool
        let scope: ArtworkRequestScope

        init(
            raw: String, maxPixels: Int, allowNetwork: Bool = true,
            scope: ArtworkRequestScope = .onDemand
        ) {
            self.raw = raw
            self.maxPixels = maxPixels
            self.allowNetwork = allowNetwork
            self.scope = scope
        }
    }

    private struct ArtworkPrefetchRequest {
        let owner: UUID
        let key: ThumbnailKey
    }

    /// Start one bounded thumbnail prefetch without drawing or persisting artwork.
    ///
    /// Cached covers do not create a request. A full queue refuses the new request and
    /// keeps what it holds: a look-ahead asks nearest row first, so the queued covers
    /// are the ones about to appear, and the caller asks again for the refused one on
    /// its next pass. Covers that fall behind the window leave through cancellation.
    ///
    /// - Parameters:
    ///   - raw: Public artwork path from a validated song.
    ///   - maxPixels: Exact decoded edge used by the eventual tile.
    ///   - policy: The same ``ArtworkPlaybackPolicy`` resolved for visible thumbnails.
    ///   - owner: Stable identity for the list that owns this request.
    /// - Returns: A handle for item-level cancellation, or nil for cached, blocked or
    ///   refused (queue full) work.
    @discardableResult
    func prefetchArtwork(
        raw: String, maxPixels: Int, policy: ArtworkPlaybackPolicy, owner: UUID
    ) -> ArtworkPrefetchHandle? {
        guard policy.mayLoad, (1...2048).contains(maxPixels),
              cachedArtwork(raw: raw, maxPixels: maxPixels) == nil else { return nil }
        let starts = artworkPrefetchTasks.count < artworkPrefetchConcurrency
        guard starts || artworkPrefetchQueue.count < artworkPrefetchQueueLimit else { return nil }
        let handle = ArtworkPrefetchHandle()
        let request = ArtworkPrefetchRequest(
            owner: owner, key: ThumbnailKey(raw: raw, maxPixels: maxPixels)
        )
        artworkPrefetchRequests[handle] = request
        if starts {
            startArtworkPrefetch(handle, request: request)
        } else {
            artworkPrefetchQueue.append(handle)
        }
        return handle
    }

    /// Cancel one prefetched item that left the collection view's prefetch window.
    ///
    /// - Parameter handle: Request returned by ``prefetchArtwork(raw:maxPixels:policy:owner:)``.
    func cancelArtworkPrefetch(_ handle: ArtworkPrefetchHandle) {
        artworkPrefetchQueue.removeAll { $0 == handle }
        if let task = artworkPrefetchTasks[handle] {
            task.cancel()
        } else {
            artworkPrefetchRequests[handle] = nil
        }
    }

    /// Cancel every queued or active prefetch owned by one list.
    ///
    /// - Parameter owner: The list identity supplied when requests were started.
    func cancelArtworkPrefetches(owner: UUID) {
        let handles = artworkPrefetchRequests.compactMap { handle, request in
            request.owner == owner ? handle : nil
        }
        for handle in handles {
            cancelArtworkPrefetch(handle)
        }
    }

    private func acquireThumbnailLoad(
        _ key: ThumbnailKey
    ) -> ThumbnailLoad {
        if let existing = thumbnailLoads[key] { return existing }
        let token = UUID()
        if let joined = joinedThumbnailLoad(for: key) {
            let joinedWaiter = UUID()
            joined.load.waiters.insert(joinedWaiter)
            let task = Task { @MainActor [weak self] in
                guard let self else { throw CancellationError() }
                defer {
                    self.releaseThumbnailWaiter(joinedWaiter, key: joined.key, load: joined.load)
                    self.finishThumbnailLoad(key, token: token)
                }
                do {
                    return try await joined.load.task.value
                } catch FestivalAPIError.artworkNetworkBlocked
                    where key.scope == .onDemand && key.allowNetwork {
                    return try await self.performThumbnailLoad(key)
                }
            }
            let load = ThumbnailLoad(token: token, task: task)
            thumbnailLoads[key] = load
            return load
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { throw CancellationError() }
            defer { self.finishThumbnailLoad(key, token: token) }
            return try await self.performThumbnailLoad(key)
        }
        let load = ThumbnailLoad(token: token, task: task)
        thumbnailLoads[key] = load
        return load
    }

    private func joinedThumbnailLoad(
        for key: ThumbnailKey
    ) -> (key: ThumbnailKey, load: ThumbnailLoad)? {
        guard key.allowNetwork else { return nil }
        let alternateScope: ArtworkRequestScope = switch key.scope {
        case .onDemand: .backdrop
        case .backdrop: .onDemand
        case .bulk: .bulk
        }
        guard alternateScope != key.scope else { return nil }
        let alternate = ThumbnailKey(
            raw: key.raw, maxPixels: key.maxPixels,
            allowNetwork: true, scope: alternateScope
        )
        return thumbnailLoads[alternate].map { (alternate, $0) }
    }

    private func performThumbnailLoad(
        _ key: ThumbnailKey
    ) async throws -> ThumbnailResult {
        let client = try self.client()
        let mappedSHA = syncStateStore.cachedSHA256(raw: key.raw)
        let useSyncSHA: Bool
        if let mappedSHA {
            if artworkSyncWritesEnabled {
                useSyncSHA = true
            } else if artwork.mayContainCached(sha256: mappedSHA) {
                useSyncSHA = await artwork.isCached(sha256: mappedSHA)
            } else {
                useSyncSHA = false
            }
        } else {
            useSyncSHA = false
        }
        let resolvedURL: URL
        if useSyncSHA, let mappedSHA,
           let mirrorURL = try? client.syncArtworkURL(sha256: mappedSHA) {
            resolvedURL = mirrorURL
        } else if let directURL = try? client.artworkURL(key.raw) {
            resolvedURL = directURL
        } else {
            throw FestivalAPIError.invalidArtwork
        }
        let expectedSHA = useSyncSHA ? mappedSHA : nil
        let payload: ArtworkPayload
        do {
            payload = try await artwork.load(
                resolvedURL, raw: key.raw, allowNetwork: key.allowNetwork,
                expectedSHA256: expectedSHA, scope: key.scope
            )
        } catch let error as ArtworkHTTPError
            where error.status == 404 && useSyncSHA {
            await syncStateStore.removeMapping(raw: key.raw)
            artworkSyncEngine.requestRerun()
            guard let direct = try client.artworkURL(key.raw) else {
                throw FestivalAPIError.invalidArtwork
            }
            payload = try await artwork.load(
                direct, raw: key.raw, allowNetwork: key.allowNetwork,
                scope: key.scope
            )
        }
        let cacheKey = Self.thumbnailKey(raw: key.raw, maxPixels: key.maxPixels)
        if let cached = thumbnails.object(forKey: cacheKey) {
            return ThumbnailResult(
                image: cached.image, fromMemory: true,
                source: decodedArtworkSources[key] ?? .memory
            )
        }
        let prepared = try await ArtworkDecoding.prepare(
            payload.data, maxPixels: key.maxPixels,
            priority: key.scope == .onDemand ? .userInitiated : .utility
        )
        try Task.checkCancellation()
        thumbnails.setObject(
            DecodedArtwork(image: prepared.image),
            forKey: cacheKey,
            cost: prepared.image.width * prepared.image.height * 4
        )
        decodedThumbnailKeys.insert(key)
        decodedArtworkSources[key] = payload.source
        return ThumbnailResult(
            image: prepared.image, fromMemory: payload.fromMemory,
            source: payload.source
        )
    }

    /// Starts visible tile loads synchronously, leaving their completion non-blocking.
    func warmVisibleArtwork(raws: [String], maxPixels: Int) {
        guard (1...2048).contains(maxPixels) else { return }
        var seen: Set<String> = []
        for raw in raws where !raw.isEmpty && seen.insert(raw).inserted {
            let key = ThumbnailKey(
                raw: raw, maxPixels: maxPixels,
                allowNetwork: true, scope: .onDemand
            )
            guard thumbnails.object(
                forKey: Self.thumbnailKey(raw: raw, maxPixels: maxPixels)
            ) == nil else { continue }
            _ = acquireThumbnailLoad(key)
        }
    }

    private func releaseThumbnailWaiter(
        _ waiter: UUID, key: ThumbnailKey, load: ThumbnailLoad
    ) {
        guard load.waiters.remove(waiter) != nil else { return }
        if !key.allowNetwork, load.waiters.isEmpty {
            load.task.cancel()
            if thumbnailLoads[key] === load {
                thumbnailLoads[key] = nil
            }
        }
    }

    private func finishThumbnailLoad(_ key: ThumbnailKey, token: UUID) {
        if thumbnailLoads[key]?.token == token {
            thumbnailLoads[key] = nil
        }
    }

    private func startArtworkPrefetch(
        _ handle: ArtworkPrefetchHandle, request: ArtworkPrefetchRequest
    ) {
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.preparedArtwork(
                    raw: request.key.raw, maxPixels: request.key.maxPixels,
                    scope: .backdrop
                )
            } catch {
                guard !Task.isCancelled else {
                    self.finishArtworkPrefetch(handle)
                    return
                }
                Self.log.error("Artwork thumbnail prefetch failed: \(error.localizedDescription)")
            }
            self.finishArtworkPrefetch(handle)
        }
        artworkPrefetchTasks[handle] = task
    }

    private func finishArtworkPrefetch(_ handle: ArtworkPrefetchHandle) {
        guard artworkPrefetchTasks.removeValue(forKey: handle) != nil else { return }
        artworkPrefetchRequests[handle] = nil
        fillArtworkPrefetchWorkers()
    }

    private func fillArtworkPrefetchWorkers() {
        while artworkPrefetchTasks.count < artworkPrefetchConcurrency,
              let next = artworkPrefetchQueue.first {
            artworkPrefetchQueue.removeFirst()
            guard let request = artworkPrefetchRequests[next] else { continue }
            startArtworkPrefetch(next, request: request)
        }
    }

    private func cancelAllArtworkPrefetches() {
        artworkPrefetchTasks.values.forEach { $0.cancel() }
        artworkPrefetchTasks.removeAll()
        artworkPrefetchQueue.removeAll()
        artworkPrefetchRequests.removeAll()
    }

    /// Evict decoded and queued work only for artwork no longer referenced by a
    /// validated catalogue. Unchanged URLs survive publication changes.
    ///
    /// - Parameter raws: Removed exact artwork strings.
    private func evictRemovedArtwork(raws: Set<String>) {
        guard !raws.isEmpty else { return }
        for key in decodedThumbnailKeys.filter({ raws.contains($0.raw) }) {
            thumbnails.removeObject(forKey: Self.thumbnailKey(
                raw: key.raw, maxPixels: key.maxPixels
            ))
            decodedThumbnailKeys.remove(key)
            decodedArtworkSources[key] = nil
        }
        for (key, load) in thumbnailLoads where raws.contains(key.raw) {
            load.task.cancel()
            thumbnailLoads[key] = nil
        }
        let handles = artworkPrefetchRequests.compactMap { handle, request in
            raws.contains(request.key.raw) ? handle : nil
        }
        for handle in handles {
            cancelArtworkPrefetch(handle)
        }
    }

    private func cancelThumbnailLoads() {
        thumbnailLoads.values.forEach { $0.task.cancel() }
        thumbnailLoads.removeAll()
        decodedThumbnailKeys.removeAll()
        decodedArtworkSources.removeAll()
    }
}
