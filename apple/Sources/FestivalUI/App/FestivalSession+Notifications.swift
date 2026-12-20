import Foundation
import FestivalCore
import Observation

// MARK: - Notifications center

/// Load state for the notifications sheet, mirroring the web's `NotificationFeedStatus`.
enum NotificationsLoadState: Equatable {
    case idle
    case loading
    case loaded
    case failed(ServiceIssue)
}

/// Per-session notification feed: fetch, seen-state and unread count.
///
/// Stored outside `FestivalSession` (see `backgroundCoordinator` in
/// `FestivalSession+Artwork.swift` for the same pattern) so this lane owns it
/// without editing the session's main file.
@MainActor
@Observable
final class NotificationsCenter {
    private let seenDefaults: UserDefaults
    private(set) var notifications: [AppNotification] = []
    private(set) var isGenerated = true
    private(set) var state: NotificationsLoadState = .idle
    private(set) var unreadIds: Set<String> = []
    private(set) var accountId: String?
    @ObservationIgnored private var requestRevision = 0
    /// The last loaded feed, kept so a Settings › Experimental Ranks change re-projects
    /// it without another read.
    private var loadedItems: [ImprovementNotificationDto] = []
    private var loadedSongs: [String: NotificationSongInfo] = [:]
    private var loadedPlayerName: String?
    /// Settings › Experimental Ranks; while off, experimental rank events are not
    /// surfaced (``NotificationExperimentalRanks``, pattern `experimental-ranks`).
    private(set) var experimentalRanks = UserDefaults.standard.bool(forKey: ExperimentalRanks.storageKey)

    /// Unread rows, newest first, for the badge count and "New" section.
    var unreadCount: Int { unreadIds.count }

    /// Unread count safe to project onto chrome for the currently selected account.
    ///
    /// - Parameter accountId: The selected player's account ID, or `nil`.
    /// - Returns: The account's unread count, or `0` until its feed belongs to it.
    func unreadBadgeCount(forAccount accountId: String?) -> Int {
        guard let accountId, self.accountId == accountId else { return 0 }
        return unreadCount
    }

    /// Synchronously aligns the center with a changed profile before asynchronous refresh.
    /// Same-account calls retain loaded rows and badges for revalidation.
    ///
    /// - Parameter player: The selected player, or `nil` when deselected or band-selected.
    func prepareForSelection(_ player: SelectedPlayerIdentity?) {
        guard let player else {
            guard accountId != nil || !unreadIds.isEmpty || !notifications.isEmpty || state != .idle else {
                return
            }
            requestRevision += 1
            accountId = nil
            loadedItems = []
            loadedSongs = [:]
            loadedPlayerName = nil
            notifications = []
            unreadIds = []
            isGenerated = true
            state = .idle
            return
        }
        guard accountId != player.accountId else { return }
        requestRevision += 1
        accountId = player.accountId
        loadedItems = []
        loadedSongs = [:]
        loadedPlayerName = nil
        notifications = []
        unreadIds = []
        isGenerated = true
        state = .loading
    }

    /// Creates a feed center backed by the supplied seen-state store.
    ///
    /// - Parameter seenDefaults: Per-account notification persistence.
    init(seenDefaults: UserDefaults = .standard) {
        self.seenDefaults = seenDefaults
    }

    /// Reload the feed for the given account, replacing any previous account's rows.
    ///
    /// Keep loaded rows during same-account revalidation, and clear them before
    /// loading a different account. Only the latest request for the current
    /// selection may update the feed.
    ///
    /// - Parameter session: Shared app session (provides the client and player).
    func refresh(session: FestivalSession) async {
        guard !Task.isCancelled else { return }
        requestRevision += 1
        guard let identity = session.selectedPlayer else {
            accountId = nil
            loadedItems = []
            loadedSongs = [:]
            loadedPlayerName = nil
            notifications = []
            unreadIds = []
            isGenerated = true
            state = .idle
            return
        }
        let request = requestRevision
        let selection = session.selectionRevision
        func isCurrentRequest() -> Bool {
            !Task.isCancelled && request == requestRevision && selection == session.selectionRevision
        }
        let revalidating = accountId == identity.accountId && state == .loaded
        accountId = identity.accountId
        if !revalidating {
            loadedItems = []
            notifications = []
            unreadIds = []
            state = .loading
        }
        do {
            let request = OfflineReadRequest.notifications(accountId: identity.accountId)
            let decision = await session.offlineRoute(request, selected: true)
            guard isCurrentRequest() else { return }
            let envelope: ImprovementNotificationsEnvelope
            if case .local = decision.route,
               let local = try await session.dataRouter.selectedPlayerNotifications(identity.accountId),
               session.dataRouter.connectivity == .offline || local.isSyncedArtifact {
                envelope = local.envelope
            } else if case let .unavailable(issue) = decision.route {
                throw OfflineRoutingError.unavailable(issue)
            } else {
                var usedLocal = false
                let fetched = try await session.routedLive(
                    fallback: session.offlineFallback(decision),
                    local: {
                        guard SyncDomainSettings.selectedProfileScores.value(in: session.syncSettingsStorage),
                              let local = try await session.dataRouter.selectedPlayerNotifications(identity.accountId) else { return nil }
                        usedLocal = true
                        return PlayerNotificationsPayload(
                            envelope: local.envelope,
                            publicationId: local.publicationId,
                            observedPublicationId: local.publicationId ?? 0,
                            isStale: true
                        )
                    }
                ) {
                    try await session.client().playerNotifications(accountId: identity.accountId)
                }
                guard isCurrentRequest() else { return }
                if !usedLocal {
                    try await session.observe(publicationId: fetched.observedPublicationId)
                    guard isCurrentRequest() else { return }
                    if SyncDomainSettings.selectedProfileScores.value(in: session.syncSettingsStorage),
                       let raw = fetched.rawData {
                        await session.offlineStore.saveCachedPlayerNotifications(
                            accountId: identity.accountId,
                            data: raw,
                            publicationId: fetched.publicationId ?? fetched.observedPublicationId
                        )
                    }
                }
                envelope = fetched.envelope
            }
            guard isCurrentRequest() else { return }
            let catalogSongs = (try? await session.catalog())?.catalog.songs ?? session.committedCatalog?.catalog.songs ?? []
            guard isCurrentRequest() else { return }
            let songs = Dictionary(
                catalogSongs.map {
                    ($0.songId, NotificationSongInfo(title: $0.title, artist: $0.artist, albumArt: $0.albumArt))
                },
                uniquingKeysWith: { a, _ in a }
            )
            loadedItems = envelope.items
            loadedSongs = songs
            loadedPlayerName = identity.displayName
            if let accountId {
                NotificationSeenStore.prune(
                    current: loadedItems.map(\.notificationGuid),
                    accountId: accountId,
                    defaults: seenDefaults
                )
            }
            rebuild()
            isGenerated = envelope.isGenerated
            state = .loaded
        } catch is CancellationError {
        } catch {
            guard isCurrentRequest() else { return }
            state = .failed(ServiceIssue(error))
        }
    }

    /// Apply Settings › Experimental Ranks to the loaded feed (rows and unread badge),
    /// as the web's `filterSurfaceNotifications` does on every settings change.
    ///
    /// - Parameter enabled: The Settings switch.
    func setExperimentalRanks(_ enabled: Bool) {
        guard enabled != experimentalRanks else { return }
        experimentalRanks = enabled
        rebuild()
    }

    /// Format the loaded feed under the current switch; unread counts only surfaced rows
    /// (web `MobileNotificationsModal` / `App` unread count over the surfaced list).
    private func rebuild() {
        if state == .loaded, let accountId {
            NotificationSeenStore.prune(
                current: loadedItems.map(\.notificationGuid),
                accountId: accountId,
                defaults: seenDefaults
            )
        }
        notifications = loadedItems
            .compactMap { NotificationExperimentalRanks.project($0, experimentalRanks: experimentalRanks) }
            .map {
                NotificationText.format(
                    $0, song: $0.songId.flatMap { loadedSongs[$0] }, playerName: loadedPlayerName
                )
            }
        unreadIds = accountId.map {
            NotificationSeenStore.unreadIds(
                current: notifications.map(\.id), accountId: $0, defaults: seenDefaults
            )
        } ?? []
    }

    /// Persist rows as seen and drop them from the unread badge.
    ///
    /// - Parameter ids: Notification GUIDs the sheet reported as visible/read.
    func markSeen(_ ids: some Sequence<String>) {
        guard let accountId else { return }
        let fresh = unreadIds.intersection(Set(ids))
        guard !fresh.isEmpty else { return }
        NotificationSeenStore.markSeen(
            fresh, current: loadedItems.map(\.notificationGuid),
            accountId: accountId, defaults: seenDefaults
        )
        unreadIds.subtract(fresh)
    }
}

extension FestivalSession {
    /// Weakly keyed store so each session owns exactly one notifications center.
    @MainActor
    private enum NotificationsRegistry {
        struct Entry {
            weak var session: FestivalSession?
            let center: NotificationsCenter
        }

        static var entries: [ObjectIdentifier: Entry] = [:]
    }

    /// The single notifications center shared by every page of this session.
    var notificationsCenter: NotificationsCenter {
        let key = ObjectIdentifier(self)
        if let entry = NotificationsRegistry.entries[key], entry.session === self {
            return entry.center
        }
        NotificationsRegistry.entries = NotificationsRegistry.entries.filter {
            $0.value.session != nil
        }
        let created = NotificationsCenter()
        NotificationsRegistry.entries[key] = .init(session: self, center: created)
        return created
    }

    /// Resolve a catalog `Song` for a notification's `songId`, for navigation.
    ///
    /// - Parameter songId: Identifier from a tapped notification.
    /// - Returns: The matching song, or nil if it is no longer in the catalogue.
    /// - Throws: Client configuration, transport, decoding or publication failures.
    func song(songId: String) async throws -> Song? {
        let payload = try await catalog()
        return payload.catalog.songs.first { $0.songId == songId }
    }
}

// MARK: - Seen-state persistence

/// Per-account "seen" notification GUIDs, ported from `notificationSeenState.ts`
/// and bounded to the currently loaded feed.
enum NotificationSeenStore {
    private static let storageKey = "fst.notifications.seen"

    /// Read seen GUIDs for one account.
    ///
    /// - Parameters:
    ///   - accountId: Selected player.
    ///   - defaults: Backing store; a test-isolated suite in unit tests.
    /// - Returns: Persisted seen GUIDs, or empty when never recorded.
    static func seenIds(accountId: String, defaults: UserDefaults = .standard) -> Set<String> {
        guard let store = defaults.dictionary(forKey: storageKey) as? [String: [String]],
              let ids = store[accountId] else {
            return []
        }
        return Set(ids)
    }

    /// Notification GUIDs not yet marked seen for this account.
    ///
    /// - Parameters:
    ///   - current: GUIDs currently in the loaded feed.
    ///   - accountId: Selected player.
    ///   - defaults: Backing store; a test-isolated suite in unit tests.
    /// - Returns: The subset of `current` absent from the seen store.
    static func unreadIds(
        current: [String], accountId: String, defaults: UserDefaults = .standard
    ) -> Set<String> {
        let seen = seenIds(accountId: accountId, defaults: defaults)
        return Set(current.filter { !seen.contains($0) })
    }

    /// Merge newly seen GUIDs, retaining only rows in the loaded feed.
    ///
    /// - Parameters:
    ///   - ids: GUIDs to mark seen.
    ///   - current: GUIDs currently in the loaded feed.
    ///   - accountId: Selected player.
    ///   - defaults: Backing store; a test-isolated suite in unit tests.
    static func markSeen(
        _ ids: some Sequence<String>, current: [String], accountId: String,
        defaults: UserDefaults = .standard
    ) {
        let retained = Set(current)
        var store = (defaults.dictionary(forKey: storageKey) as? [String: [String]]) ?? [:]
        var seen = Set(store[accountId] ?? []).intersection(retained)
        seen.formUnion(ids.filter { retained.contains($0) })
        store[accountId] = seen.sorted()
        defaults.set(store, forKey: storageKey)
    }

    /// Drop seen GUIDs that are no longer present in the loaded feed.
    ///
    /// - Parameters:
    ///   - current: GUIDs currently in the loaded feed.
    ///   - accountId: Selected player.
    ///   - defaults: Backing store; a test-isolated suite in unit tests.
    static func prune(
        current: [String], accountId: String, defaults: UserDefaults = .standard
    ) {
        var store = (defaults.dictionary(forKey: storageKey) as? [String: [String]]) ?? [:]
        let retained = Set(store[accountId] ?? []).intersection(current).sorted()
        guard store[accountId] != retained else { return }
        store[accountId] = retained
        defaults.set(store, forKey: storageKey)
    }

    /// Forget every account's seen GUIDs, so each feed row counts as unread again.
    ///
    /// Debug UI-test launches with `FST_UI_TEST_CLEAR_PROFILE=1` call this so a journey that
    /// dismissed the sheet in an earlier run cannot hide the unread badge from the next one.
    ///
    /// - Parameter defaults: Backing store; a test-isolated suite in unit tests.
    static func reset(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey)
    }
}
