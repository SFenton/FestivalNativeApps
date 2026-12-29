import CryptoKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

enum WS8SuggestionsFixture {
    static let playerID = "00000000000000000000000000000001"
    static let team = "00000000000000000000000000000001:00000000000000000000000000000002"
    static let band = SelectedBandIdentity(bandType: .duets, teamKey: team, displayName: "Fixture Band")

    static let defaultBandEntriesJSON = #"""
    [
      {"songId":"s1","rank":1,"totalEntries":10,"percentile":1.2,"score":100,"accuracy":950000,"isFullCombo":false,"stars":5,"season":1},
      {"songId":"s2","rank":1,"totalEntries":10,"percentile":1.2,"score":100,"accuracy":940000,"isFullCombo":false,"stars":5,"season":1},
      {"songId":"s3","rank":1,"totalEntries":10,"percentile":1.2,"score":100,"accuracy":930000,"isFullCombo":false,"stars":5,"season":2},
      {"songId":"s4","rank":3,"totalEntries":10,"percentile":5.4,"score":100,"accuracy":880000,"isFullCombo":false,"stars":4,"season":2},
      {"songId":"s5","rank":4,"totalEntries":10,"percentile":5.4,"score":100,"accuracy":850000,"isFullCombo":false,"stars":3,"season":1},
      {"songId":"s6","rank":5,"totalEntries":10,"percentile":5.4,"score":100,"accuracy":820000,"isFullCombo":false,"stars":3,"season":1},
      {"songId":"s7","rank":25,"totalEntries":100,"percentile":25.0,"score":100,"accuracy":700000,"isFullCombo":false,"stars":3,"season":1},
      {"songId":"s8","rank":30,"totalEntries":100,"percentile":30.0,"score":100,"accuracy":700000,"isFullCombo":false,"stars":3,"season":1}
    ]
    """#

    final class Transport: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var online = false
        private var publication = 7
        private var failRivals = false
        private var paths: [String] = []
        private var blockedPath: String?
        private var blockOnce = false
        private var releaseContinuations: [CheckedContinuation<Void, Never>] = []
        private var didEnterBlockedPath = false
        private var releasedBlockedPath = false

        var requests: Int { lock.lock(); defer { lock.unlock() }; return count }
        var requestedPaths: [String] { lock.lock(); defer { lock.unlock() }; return paths }
        private func increment(_ path: String?) { lock.lock(); count += 1; paths.append(path ?? "nil"); lock.unlock() }
        private func snapshot() -> (online: Bool, pub: Int, failRivals: Bool) {
            lock.lock(); defer { lock.unlock() }; return (online, publication, failRivals)
        }
        private func claimBlockIfMatching(_ path: String?) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard let blockedPath, blockedPath == path else { return false }
            if blockOnce {
                self.blockedPath = nil
                self.blockOnce = false
            }
            return true
        }
        func goOnline(publication: Int = 7, failRivals: Bool = false) {
            lock.lock(); online = true; self.publication = publication; self.failRivals = failRivals; lock.unlock()
        }
        func goOffline() { lock.lock(); online = false; lock.unlock() }
        func blockPath(_ path: String, once: Bool = false) {
            lock.lock()
            blockedPath = path
            blockOnce = once
            didEnterBlockedPath = false
            releasedBlockedPath = false
            lock.unlock()
        }
        func waitForBlockedEntry() async throws {
            let deadline = ContinuousClock.now + .seconds(30)
            while ContinuousClock.now < deadline {
                let entered: Bool = { lock.lock(); defer { lock.unlock() }; return didEnterBlockedPath }()
                if entered { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            struct BlockedTimeout: Error {}
            throw BlockedTimeout()
        }
        func releaseBlockedPath() {
            lock.lock()
            releasedBlockedPath = true
            let waiters = releaseContinuations
            releaseContinuations.removeAll()
            lock.unlock()
            waiters.forEach { $0.resume() }
        }
        func send(_ request: URLRequest) async throws -> HTTPResult {
            let path = request.url?.path
            increment(path)
            if claimBlockIfMatching(path) {
                await withCheckedContinuation { continuation in
                    lock.lock()
                    didEnterBlockedPath = true
                    if releasedBlockedPath {
                        lock.unlock()
                        continuation.resume()
                    } else {
                        releaseContinuations.append(continuation)
                        lock.unlock()
                    }
                }
            }
            let current = snapshot()
            guard current.online else { throw URLError(.notConnectedToInternet) }
            let pub = current.pub
            let body: String
            switch path {
            case "/api/publication":
                body = #"{"contractVersion":1,"publicationId":\#(pub),"publishedScrapeId":\#(pub),"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#
            case "/api/songs":
                let songs = (1...100).map { #"{"songId":"s\#($0)","title":"Song \#($0)","artist":"Artist \#($0)","difficulty":{"guitar":4,"bass":4,"drums":4,"vocals":4}}"# }.joined(separator: ",")
                body = "{\"count\":100,\"currentSeason\":2,\"songs\":[\(songs)]}"
            case "/api/player/\(WS8SuggestionsFixture.playerID)":
                body = #"{"accountId":"\#(WS8SuggestionsFixture.playerID)","displayName":"Fixture Player","totalScores":2,"scores":[{"si":"s1","ins":"01","sc":100,"acc":95,"fc":false,"st":5,"sn":1,"rk":1,"te":10},{"si":"s2","ins":"01","sc":100,"acc":80,"fc":false,"st":3,"sn":1,"rk":3,"te":10}]}"#
            case "/api/player/\(WS8SuggestionsFixture.playerID)/rivals/all":
                if current.failRivals {
                    return HTTPResult(status: 503, data: Data(), headers: ["X-FST-Publication-Id": "\(pub)"])
                }
                body = #"{"accountId":"\#(WS8SuggestionsFixture.playerID)","songs":["s1","s2"],"combos":[{"combo":"01","above":[{"accountId":"r","displayName":"Rival","direction":"above","sharedSongCount":2,"aheadCount":2,"behindCount":0,"rivalScore":100,"samples":[{"s":0,"i":"Solo_Guitar","ur":3,"rr":2},{"s":1,"i":"Solo_Guitar","ur":4,"rr":2}]}],"below":[]}]}"#
            case "/api/rankings/bands/Band_Duets/\(WS8SuggestionsFixture.team)/song-rows":
                let count = (try? JSONSerialization.jsonObject(with: Data(WS8SuggestionsFixture.defaultBandEntriesJSON.utf8)) as? [Any])?.count ?? 8
                body = #"{"bandType":"Band_Duets","teamKey":"\#(WS8SuggestionsFixture.team)","comboId":null,"count":\#(count),"entries":\#(WS8SuggestionsFixture.defaultBandEntriesJSON)}"#
            default: throw URLError(.badURL)
            }
            return HTTPResult(status: 200, data: Data(body.utf8),
                              headers: ["X-FST-Publication-Id": "\(pub)", "Content-Type": "application/json"])
        }
    }

    static func player() throws -> SelectedPlayerIdentity {
        try JSONDecoder().decode(SelectedPlayerIdentity.self, from: Data(#"{"accountId":"00000000000000000000000000000001","displayName":"Fixture Player"}"#.utf8))
    }

    static let playerB_ID = "00000000000000000000000000000002"

    static func playerB() throws -> SelectedPlayerIdentity {
        try JSONDecoder().decode(SelectedPlayerIdentity.self, from: Data(#"{"accountId":"00000000000000000000000000000002","displayName":"Player B"}"#.utf8))
    }

    static func seedPlayer(_ store: OfflineSQLiteStore, accountId: String, publication: Int, keepPrimaryPlayer: Bool = true) async throws {
        let key = "p:\(accountId)"
        let scores = try shard("p.scores", publication: publication, rows: 3, contents: "\"cols\":{\"songId\":[\"s1\",\"s2\",\"s3\"],\"instrument\":[0,1,2],\"apiOrd\":[0,1,2],\"score\":[100,90,80],\"accuracy\":[950000,800000,940000],\"fl\":[35,19,35],\"season\":[1,1,1],\"rank\":[1,3,2],\"totalEntries\":[10,10,10],\"percentile\":[4.5,30.0,15.0],\"endTime\":[null,null,null],\"lastPlayedAt\":[null,null,null],\"minLeeway\":[null,null,null],\"validScores\":[null,null,null],\"isValid\":[null,null,null],\"validScore\":[null,null,null],\"validAccuracy\":[null,null,null],\"validIsFc\":[null,null,null],\"validStars\":[null,null,null],\"validRank\":[null,null,null],\"validTotalEntries\":[null,null,null],\"validLastPlayedAt\":[null,null,null]}")
        let selected: Set<String> = keepPrimaryPlayer ? ["p:\(playerID)", key] : [key]
        _ = try await store.applySubjects(.init(
            manifests: [key: .init(status: .ready, position: "s\(publication).1", publicationId: publication, shards: [scores.0], removed: [])],
            shards: [key: [scores.0.shardKey: scores.1]], wantedFamilies: [key: [.scores]], selected: selected
        ))
    }

    static func shard(_ key: String, publication: Int, rows: Int = 1, contents: String) throws -> (OfflineShardRef, OfflineShard) {
        let raw = Data("{\"fmt\":\"fstc/1\",\"domain\":\"offline-subjects\",\"shard\":\"\(key)\",\"pub\":\(publication),\"dirEpoch\":null,\(contents)}".utf8)
        let hash = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
        let ref = OfflineShardRef(shardKey: key, sha256: hash, wireBytes: raw.count, rawBytes: raw.count, rows: rows)
        return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-subjects", dirEpoch: nil))
    }

    static func deterministicBandEntriesJSON(count: Int = 90) -> String {
        let items = (1...count).map { i in
            "{\"songId\":\"s\(i)\",\"rank\":11,\"totalEntries\":100,\"percentile\":11.0,\"score\":100,\"accuracy\":950000,\"isFullCombo\":false,\"stars\":5,\"season\":1}"
        }
        return "[\(items.joined(separator: ","))]"
    }

    static func seedSongs(_ songsStore: SongsSyncStore, publication: Int, count: Int = 100, multiPage: Bool = false) async throws {
        let items = (1...count).map { number -> SyncSongsItem in
            let id = "s\(number)"
            let raw: Data
            if multiPage {
                raw = Data("{\"songId\":\"\(id)\",\"title\":\"Song \(number)\",\"artist\":\"Artist \(number % 8)\",\"year\":\(1980 + number % 40),\"difficulty\":{\"guitar\":4,\"bass\":4,\"drums\":4,\"vocals\":4,\"proGuitar\":4,\"proBass\":4}}".utf8)
            } else {
                raw = Data("{\"songId\":\"\(id)\",\"title\":\"Song \(number)\",\"artist\":\"Artist \(number)\",\"difficulty\":{\"guitar\":4,\"bass\":4,\"drums\":4,\"vocals\":4}}".utf8)
            }
            return .init(songId: id, sha256: SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined(), songJSON: raw)
        }
        _ = try await songsStore.apply(.init(status: .ready, position: "epoch.\(publication)", publicationId: publication,
            currentSeason: 2, totalCount: items.count,
            manifestDigest: SongsSyncStore.manifestDigest(items: Dictionary(uniqueKeysWithValues: items.map { ($0.songId, $0) })),
            reset: true, items: items, removed: []), cursor: "c\(publication)", etag: nil)
    }

    static func seed(
        _ store: OfflineSQLiteStore, publication: Int, band: Bool, rivals: Bool = false,
        removeRivals: Bool = false, bandEntriesJSON: String? = nil, includeBandSummary: Bool = false
    ) async throws {
        let key = band ? "b:\(OfflineBandIdentity.createBandId(bandType: "Band_Duets", teamKey: team))" : "p:\(playerID)"
        let entries = bandEntriesJSON ?? defaultBandEntriesJSON
        let bandCount = (try? JSONSerialization.jsonObject(with: Data(entries.utf8)) as? [Any])?.count ?? 5
        let scores = band
            ? try shard("b.song_rows", publication: publication, contents: "\"doc\":{\"scopes\":{\"\":{\"bandType\":\"Band_Duets\",\"teamKey\":\"\(team)\",\"comboId\":null,\"count\":\(bandCount),\"entries\":\(entries)}}}")
            : try shard("p.scores", publication: publication, rows: 3, contents: "\"cols\":{\"songId\":[\"s1\",\"s2\",\"s3\"],\"instrument\":[0,1,2],\"apiOrd\":[0,1,2],\"score\":[100,90,80],\"accuracy\":[950000,800000,940000],\"fl\":[35,19,35],\"season\":[1,1,1],\"rank\":[1,3,2],\"totalEntries\":[10,10,10],\"percentile\":[4.5,30.0,15.0],\"endTime\":[null,null,null],\"lastPlayedAt\":[null,null,null],\"minLeeway\":[null,null,null],\"validScores\":[null,null,null],\"isValid\":[null,null,null],\"validScore\":[null,null,null],\"validAccuracy\":[null,null,null],\"validIsFc\":[null,null,null],\"validStars\":[null,null,null],\"validRank\":[null,null,null],\"validTotalEntries\":[null,null,null],\"validLastPlayedAt\":[null,null,null]}")
        var refs = [scores.0], shards = [scores.0.shardKey: scores.1]
        var families: Set<SubjectFamily> = [.scores]
        if band && includeBandSummary {
            let profile = try shard("b.profile", publication: publication, contents: "\"doc\":{\"bandType\":\"Band_Duets\",\"teamKey\":\"\(team)\",\"displayName\":\"Fixture Band\",\"scopes\":{}}")
            let history = try shard("b.rank_history", publication: publication, contents: "\"doc\":{\"bandType\":\"Band_Duets\",\"teamKey\":\"\(team)\",\"points\":[]}")
            let extremes = try shard("b.extremes", publication: publication, contents: "\"doc\":{\"bandType\":\"Band_Duets\",\"teamKey\":\"\(team)\",\"limit\":5,\"best\":[],\"worst\":[]}")
            for item in [profile, history, extremes] { refs.append(item.0); shards[item.0.shardKey] = item.1 }
        }
        var removed: [String] = []
        if rivals {
            let rival = try shard("p.rivals_all", publication: publication, contents: "\"doc\":{\"accountId\":\"\(playerID)\",\"songs\":[\"s1\",\"s2\"],\"combos\":[{\"combo\":\"01\",\"above\":[{\"accountId\":\"r\",\"displayName\":\"Rival\",\"direction\":\"above\",\"sharedSongCount\":2,\"aheadCount\":2,\"behindCount\":0,\"rivalScore\":100,\"samples\":[{\"s\":0,\"i\":\"Solo_Guitar\",\"ur\":3,\"rr\":2},{\"s\":1,\"i\":\"Solo_Guitar\",\"ur\":4,\"rr\":2}]}],\"below\":[]}]}")
            refs.append(rival.0); shards[rival.0.shardKey] = rival.1
            families.insert(.rivals)
        } else if removeRivals {
            removed.append("p.rivals_all")
            families.insert(.rivals)
        }
        _ = try await store.applySubjects(.init(
            manifests: [key: .init(status: .ready, position: "s\(publication).1", publicationId: publication, shards: refs, removed: removed)],
            shards: [key: shards], wantedFamilies: [key: families], selected: [key]
        ))
    }

    @MainActor static func advanceOfflineSongs(_ session: FestivalSession, publication: Int, count: Int = 100) async throws {
        try await seedSongs(session.songsStore, publication: publication, count: count)
        if let fresh = try await session.songsStore.catalogPayload() {
            session.committedCatalog = CatalogPayload(
                catalog: fresh.catalog, publicationId: nil, observedPublicationId: publication, isStale: true
            )
            session.dispatchPublication(.setStaleDiskCatalog(true))
        }
    }

    static func seedBoth(
        _ store: OfflineSQLiteStore, publication: Int, rivals: Bool = true,
        bandEntriesJSON: String? = nil, includeBandSummary: Bool = false
    ) async throws {
        let bandKey = "b:\(OfflineBandIdentity.createBandId(bandType: "Band_Duets", teamKey: team))"
        let playerKey = "p:\(playerID)"
        let entries = bandEntriesJSON ?? defaultBandEntriesJSON
        let bandCount = (try? JSONSerialization.jsonObject(with: Data(entries.utf8)) as? [Any])?.count ?? 8
        let bandScores = try shard("b.song_rows", publication: publication, contents: "\"doc\":{\"scopes\":{\"\":{\"bandType\":\"Band_Duets\",\"teamKey\":\"\(team)\",\"comboId\":null,\"count\":\(bandCount),\"entries\":\(entries)}}}")
        var bandRefs = [bandScores.0], bandShards = [bandScores.0.shardKey: bandScores.1]
        if includeBandSummary {
            let profile = try shard("b.profile", publication: publication, contents: "\"doc\":{\"bandType\":\"Band_Duets\",\"teamKey\":\"\(team)\",\"displayName\":\"Fixture Band\",\"scopes\":{}}")
            let history = try shard("b.rank_history", publication: publication, contents: "\"doc\":{\"bandType\":\"Band_Duets\",\"teamKey\":\"\(team)\",\"points\":[]}")
            let extremes = try shard("b.extremes", publication: publication, contents: "\"doc\":{\"bandType\":\"Band_Duets\",\"teamKey\":\"\(team)\",\"limit\":5,\"best\":[],\"worst\":[]}")
            for item in [profile, history, extremes] { bandRefs.append(item.0); bandShards[item.0.shardKey] = item.1 }
        }
        let playerScores = try shard("p.scores", publication: publication, rows: 3, contents: "\"cols\":{\"songId\":[\"s1\",\"s2\",\"s3\"],\"instrument\":[0,1,2],\"apiOrd\":[0,1,2],\"score\":[100,90,80],\"accuracy\":[950000,800000,940000],\"fl\":[35,19,35],\"season\":[1,1,1],\"rank\":[1,3,2],\"totalEntries\":[10,10,10],\"percentile\":[4.5,30.0,15.0],\"endTime\":[null,null,null],\"lastPlayedAt\":[null,null,null],\"minLeeway\":[null,null,null],\"validScores\":[null,null,null],\"isValid\":[null,null,null],\"validScore\":[null,null,null],\"validAccuracy\":[null,null,null],\"validIsFc\":[null,null,null],\"validStars\":[null,null,null],\"validRank\":[null,null,null],\"validTotalEntries\":[null,null,null],\"validLastPlayedAt\":[null,null,null]}")
        var playerRefs = [playerScores.0], playerShards = [playerScores.0.shardKey: playerScores.1]
        var playerFamilies: Set<SubjectFamily> = [.scores]
        if rivals {
            let rival = try shard("p.rivals_all", publication: publication, contents: "\"doc\":{\"accountId\":\"\(playerID)\",\"songs\":[\"s1\",\"s2\"],\"combos\":[{\"combo\":\"01\",\"above\":[{\"accountId\":\"r\",\"displayName\":\"Rival\",\"direction\":\"above\",\"sharedSongCount\":2,\"aheadCount\":2,\"behindCount\":0,\"rivalScore\":100,\"samples\":[{\"s\":0,\"i\":\"Solo_Guitar\",\"ur\":3,\"rr\":2},{\"s\":1,\"i\":\"Solo_Guitar\",\"ur\":4,\"rr\":2}]}],\"below\":[]}]}")
            playerRefs.append(rival.0); playerShards[rival.0.shardKey] = rival.1
            playerFamilies.insert(.rivals)
        }
        _ = try await store.applySubjects(.init(
            manifests: [
                bandKey: .init(status: .ready, position: "s\(publication).1", publicationId: publication, shards: bandRefs),
                playerKey: .init(status: .ready, position: "s\(publication).1", publicationId: publication, shards: playerRefs),
            ],
            shards: [bandKey: bandShards, playerKey: playerShards],
            wantedFamilies: [bandKey: [.scores], playerKey: playerFamilies],
            selected: [bandKey, playerKey]
        ))
    }

    @MainActor static func session(
        publication: Int = 7, band: Bool = false, rivals: Bool = false, subjectPublication: Int? = nil,
        bandEntriesJSON: String? = nil, includeBandSummary: Bool = false, online: Bool = false,
        songCount: Int = 100, multiPage: Bool = false
    ) async throws -> (FestivalSession, Transport, URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ws8-\(UUID().uuidString)")
        let dir = base.appendingPathComponent("Sync/Songs/v1")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let seedStore = SongsSyncStore(rootDirectory: dir)
        try await seedSongs(seedStore, publication: publication, count: songCount, multiPage: multiPage)
        let songs = SongsSyncStore(rootDirectory: dir)
        let store = OfflineSQLiteStore()
        if let subjectPublication {
            try await seed(store, publication: subjectPublication, band: band, rivals: rivals,
                           bandEntriesJSON: bandEntriesJSON, includeBandSummary: includeBandSummary)
        }
        let transport = Transport()
        if online { transport.goOnline(publication: publication) }
        let api = try FestivalAPI(baseURL: URL(string: "https://ws8.invalid")!, transport: transport)
        let suiteName = "ws8-sync-\(UUID().uuidString)"
        let syncDefaults = UserDefaults(suiteName: suiteName)!
        syncDefaults.removePersistentDomain(forName: suiteName)
        let session = FestivalSession(factory: { api }, songsStore: songs, offlineStore: store,
            syncSettingsStorage: syncDefaults,
            debugSelectedPlayer: band ? nil : try player(), debugSelectedBand: band ? Self.band : nil)
        if !online { await session.loadSongsFromDisk() }
        session.dataRouter.updateConnectivity(online ? .online : .offline)
        return (session, transport, base)
    }
}

// MARK: - View model

/// Waits for a test gate without leaving the test runner spinning forever.
@MainActor
private func waitForSuggestionsGate(_ entered: @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !entered() {
        guard ContinuousClock.now < deadline else {
            throw NSError(domain: "OfflineSuggestionsTests.gate", code: 1)
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}

@Suite("Offline Suggestions", .serialized)
@MainActor
struct OfflineSuggestionsTests {
    @Test func publicationAnchorAcceptsOnlyCoherentColdOffline() {
        #expect(SuggestionsPublicationAnchor.resolve(liveObserved: nil, pending: nil, connectivity: .offline, committedCatalogue: 7, catalogueIsStale: true, subjectMatchesCatalogue: true) == 7)
        #expect(SuggestionsPublicationAnchor.resolve(liveObserved: nil, pending: nil, connectivity: .online, committedCatalogue: 7, catalogueIsStale: true, subjectMatchesCatalogue: true) == nil)
        #expect(SuggestionsPublicationAnchor.resolve(liveObserved: 7, pending: nil, connectivity: .offline, committedCatalogue: 7, catalogueIsStale: true, subjectMatchesCatalogue: true) == nil)
        #expect(SuggestionsPublicationAnchor.resolve(liveObserved: 7, pending: 8, connectivity: .online, committedCatalogue: 7, catalogueIsStale: false, subjectMatchesCatalogue: true) == nil)
        #expect(SuggestionsPublicationAnchor.resolve(liveObserved: 7, pending: nil, connectivity: .online, committedCatalogue: 7, catalogueIsStale: false, subjectMatchesCatalogue: false) == nil)
        #expect(SuggestionsPublicationAnchor.resolve(liveObserved: 7, pending: nil, connectivity: .online, committedCatalogue: 7, catalogueIsStale: false, subjectMatchesCatalogue: true) == 7)
    }

    @Test func coldOfflineSoloAndBandPaginateRemixAndUseZeroHTTP() async throws {
        for band in [false, true] {
            let (session, transport, root) = try await WS8SuggestionsFixture.session(
                band: band,
                rivals: !band,
                subjectPublication: 7,
                bandEntriesJSON: band ? WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90) : nil,
                songCount: band ? 180 : 100
            )
            defer { try? FileManager.default.removeItem(at: root) }
            #expect(session.publicationId == nil)
            #expect(session.committedCatalogPayload?.isStale == true)
            let model = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
            await model.ensureLoaded(session: session)
            #expect(model.loadState == .loaded)
            #expect(model.retainedPause == nil)
            #expect(!model.categories.isEmpty)
            #expect(session.playerLoadState != .failed(.offline))
            #expect(session.bandLoadState != .failed(.offline))
            let count = model.categories.count
            if band {
                #expect(count == SuggestionsViewModel.bandPageSize)
                #expect(model.hasMore)
                #expect(model.categories.allSatisfy { $0.key.hasPrefix("band_") })
                await model.loadMore()
                #expect(model.categories.count == 6)
                #expect(model.categories.count > count)
                #expect(Set(model.categories.map(\.key)) == ["band_unplayed", "band_near_fc", "band_star_progress", "band_pct_push", "band_rank_improve", "band_stale"])
                await model.loadMore()
                #expect(!model.hasMore)
            } else {
                #expect(model.categories.contains { $0.key.hasPrefix("song_rival_") })
                await model.loadMore()
                #expect(model.categories.count > count)
            }
            model.startNewMix()
            await model.ensureLoaded(session: session)
            #expect(model.loadState == .loaded)
            #expect(!model.categories.isEmpty)
            if band {
                #expect(model.categories.count == SuggestionsViewModel.bandPageSize)
                #expect(model.hasMore)
                await model.loadMore()
                #expect(model.categories.count == 6)
            }
            #expect(transport.requests == 0)
        }
    }

    @Test func directSQLiteRouterRoutesPlayerBandNilPublicationNonLeakAndEmptyBandIdFallback() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(band: true, subjectPublication: nil)
        defer { try? FileManager.default.removeItem(at: root) }
        try await WS8SuggestionsFixture.seedBoth(session.offlineStore, publication: 7, rivals: true, includeBandSummary: true)
        let hashedBandId = OfflineBandIdentity.createBandId(bandType: "Band_Duets", teamKey: WS8SuggestionsFixture.team)

        let playerDecision = await session.offlineRoute(.suggestions(.player(accountId: WS8SuggestionsFixture.playerID)), selected: true)
        #expect(playerDecision.publicationId == 7)
        if case .local = playerDecision.route {} else { Issue.record("Expected .local for synced player suggestions, got \(String(describing: playerDecision.route))") }

        let bandDecision = await session.offlineRoute(.suggestions(.band(bandId: hashedBandId)), selected: true)
        #expect(bandDecision.publicationId == 7)
        if case .local = bandDecision.route {} else { Issue.record("Expected .local for synced band suggestions, got \(String(describing: bandDecision.route))") }

        // Empty bandId in .bandProfile must resolve deterministically via OfflineBandIdentity.createBandId.
        let profileDecision = await session.offlineRoute(.bandProfile(bandId: "", bandType: .duets, teamKey: WS8SuggestionsFixture.team), selected: true)
        #expect(profileDecision.publicationId == 7)
        if case .local = profileDecision.route {} else { Issue.record("Expected .local for empty-bandId .bandProfile fallback, got \(String(describing: profileDecision.route))") }

        // Unsynced player and unsynced band must both return nil publication and never inherit another subject's publication.
        let unsyncedPlayer = await session.offlineRoute(.suggestions(.player(accountId: "00000000000000000000000000000009")), selected: true)
        #expect(unsyncedPlayer.publicationId == nil)
        #expect(unsyncedPlayer.route == .unavailable(.sync(.make(surface: .suggestions, reason: .notYetSynced(.selectedProfileScores)))))

        let unsyncedBand = await session.offlineRoute(.suggestions(.band(bandId: OfflineBandIdentity.createBandId(bandType: "Band_Trios", teamKey: "other"))), selected: true)
        #expect(unsyncedBand.publicationId == nil)
        #expect(unsyncedBand.route == .unavailable(.sync(.make(surface: .suggestions, reason: .notYetSynced(.selectedProfileScores)))))
        #expect(transport.requests == 0)
    }

    @Test func onlineLoadedToOfflineToggleClearsCardsAndShowsUnavailable() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(band: true, subjectPublication: nil, online: true)
        defer { try? FileManager.default.removeItem(at: root) }
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.setPublicationForTesting(publicationId: 7)
        let model = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
        await model.ensureLoaded(session: session)
        #expect(transport.requests > 0)
        #expect(model.loadState == .loaded)
        #expect(!model.categories.isEmpty)

        // Transition genuinely loaded online session to offline with offlineSuggestions disabled.
        let requestsBeforeOffline = transport.requests
        transport.goOffline()
        session.dataRouter.updateConnectivity(.offline)
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        await model.refreshInPlace(session: session)
        #expect(model.categories.isEmpty && model.renderedScores.isEmpty)
        #expect(model.loadState == .offlineUnavailable(.make(surface: .suggestions, reason: .syncDisabled(.offlineSuggestions))))
        #expect(transport.requests == requestsBeforeOffline)
    }

    @Test func loadedMixRetainsRowsAndDisclosesPauseAcrossMismatchAndRecovers() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(publication: 7, band: true, subjectPublication: 7)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
        await model.ensureLoaded(session: session)
        #expect(model.loadState == .loaded)
        #expect(model.retainedPause == nil)
        let initialCategories = model.categories
        #expect(!initialCategories.isEmpty)

        // Roll catalogue to publication 8 while subject scores remain at publication 7.
        try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8)
        session.bumpSyncRevisions([.songs, .publication])
        await model.refreshInPlace(session: session)
        #expect(model.categories == initialCategories)
        #expect(!model.renderedScores.isEmpty)
        #expect(model.loadState == .loaded)
        #expect(model.retainedPause == .publicationMismatchPaused(domain: .selectedProfileScores, catalogPub: 8, domainPub: 7))

        // Pagination must stay blocked while paused.
        let pausedCount = model.categories.count
        await model.loadMore()
        #expect(model.categories.count == pausedCount)

        // Recover once publication 8 band scores arrive.
        try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: true)
        await session.refreshSelectedBand()
        session.bumpSyncRevisions([.selectedBandScores, .offlineData])
        await model.refreshInPlace(session: session)
        #expect(model.retainedPause == nil)
        #expect(model.loadState == .loaded)
        #expect(!model.categories.isEmpty)
        #expect(transport.requests == 0)
    }

    @Test func mismatchedRivalPublicationAndRolloverNeverLeakStaleRivals() async throws {
        // Part A: Mounted solo mix with pub 7 rivals rolls over to pub 8 where rivals are disabled -> stale rivals purged & 0 HTTP.
        let (session, transport, root) = try await WS8SuggestionsFixture.session(publication: 7, band: false, rivals: true, subjectPublication: 7)
        defer { try? FileManager.default.removeItem(at: root) }
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.selectedProfileRivals.rawValue)
        let model = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
        await model.ensureLoaded(session: session)
        #expect(model.loadState == .loaded)
        #expect(model.categories.contains { $0.key.hasPrefix("song_rival_") })

        try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8)
        try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: false, rivals: false, removeRivals: true)
        await session.refreshSelectedPlayer()
        session.bumpSyncRevisions([.publication, .songs, .selectedPlayerScores, .offlineData])
        await model.refreshInPlace(session: session)
        #expect(model.loadState == .loaded)
        #expect(model.categories.allSatisfy { !$0.key.hasPrefix("song_rival_") })
        #expect(model.categories.flatMap(\.songs).allSatisfy { $0.rivalAccountId == nil && $0.rivalName == nil })
        await model.loadMore()
        #expect(model.categories.allSatisfy { !$0.key.hasPrefix("song_rival_") })
        #expect(transport.requestedPaths.isEmpty)

        // Part B: Online pub 8 catalog+scores with local pub 7 rivals and failing live /rivals/all -> pub 7 rivals are rejected by provenance guard.
        let (mismatched, mTransport, mRoot) = try await WS8SuggestionsFixture.session(publication: 7, band: false, rivals: true, subjectPublication: 7, online: true)
        defer { try? FileManager.default.removeItem(at: mRoot) }
        mTransport.goOnline(publication: 8, failRivals: true)
        mismatched.setPublicationForTesting(publicationId: 8)
        let mModel = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
        await mModel.ensureLoaded(session: mismatched)
        #expect(mModel.loadState == .loaded)
        #expect(!mModel.categories.isEmpty)
        #expect(mModel.categories.allSatisfy { !$0.key.hasPrefix("song_rival_") })
    }

    @Test func supersededInitialLoadAndOfflineGateNeverInvalidateNewerSubject() async throws {
        // Race A: Player A suspends inside /rivals/all while user switches to Band B and B builds its mix; releasing A must NOT invalidate B.
        let (session, transport, root) = try await WS8SuggestionsFixture.session(publication: 7, band: false, rivals: false, subjectPublication: nil, online: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await WS8SuggestionsFixture.seedBoth(session.offlineStore, publication: 7, rivals: false)
        transport.blockPath("/api/player/\(WS8SuggestionsFixture.playerID)/rivals/all")
        session.setPublicationForTesting(publicationId: 7)

        let model = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
        let stalePlayerLoad = Task { await model.ensureLoaded(session: session) }
        defer { transport.releaseBlockedPath() }
        try await transport.waitForBlockedEntry()

        // Switch to synced Band B offline while Player A is suspended inside rivalsAll.
        session.dataRouter.updateConnectivity(.offline)
        session.dispatchPublication(.deselectPlayer)
        session.dispatchPublication(.selectDebugBand(WS8SuggestionsFixture.band))
        await model.ensureLoaded(session: session)
        #expect(model.loadState == .loaded)
        #expect(!model.categories.isEmpty)
        #expect(model.categories.allSatisfy { $0.key.hasPrefix("band_") })
        let bandMixGeneration = model.mixGeneration
        let bandCategories = model.categories

        // Resume Player A's stale load: it must exit silently without invalidating Band B.
        transport.releaseBlockedPath()
        await stalePlayerLoad.value
        #expect(model.loadState == .loaded)
        #expect(model.mixGeneration == bandMixGeneration)
        #expect(model.categories == bandCategories)

        // Race B: Delayed offline gate for unsynced Player A must not overwrite synced Band B across actor suspension.
        for _ in 0..<5 {
            let (raceSession, _, raceRoot) = try await WS8SuggestionsFixture.session(publication: 7, band: false, rivals: false, subjectPublication: nil)
            defer { try? FileManager.default.removeItem(at: raceRoot) }
            try await WS8SuggestionsFixture.seed(raceSession.offlineStore, publication: 7, band: true)
            let raceModel = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
            let staleGate = Task { await raceModel.ensureLoaded(session: raceSession) }
            raceSession.dispatchPublication(.deselectPlayer)
            raceSession.dispatchPublication(.selectDebugBand(WS8SuggestionsFixture.band))
            await raceModel.ensureLoaded(session: raceSession)
            await staleGate.value
            #expect(raceModel.loadState == .loaded)
            #expect(raceModel.categories.allSatisfy { $0.key.hasPrefix("band_") })
        }

        // Race C: Same-subject concurrent ensureLoaded while first call is STILL suspended inside /rivals/all
        // must NOT leave Suggestions stuck in .loading when the superseded first call later finishes.
        let (sameSession, sameTransport, sameRoot) = try await WS8SuggestionsFixture.session(
            publication: 7, band: false, rivals: false, subjectPublication: 7, online: true
        )
        defer { try? FileManager.default.removeItem(at: sameRoot) }
        sameTransport.blockPath("/api/player/\(WS8SuggestionsFixture.playerID)/rivals/all", once: true)
        sameSession.setPublicationForTesting(publicationId: 7)
        let sameModel = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
        let firstLoad = Task { await sameModel.ensureLoaded(session: sameSession) }
        defer { sameTransport.releaseBlockedPath() }
        try await sameTransport.waitForBlockedEntry()
        // Second call runs and completes while firstLoad is STILL blocked inside /rivals/all.
        await sameModel.ensureLoaded(session: sameSession)
        #expect(sameModel.loadState == .loaded)
        #expect(!sameModel.categories.isEmpty)
        let loadedCategoriesBeforeRelease = sameModel.categories
        sameTransport.releaseBlockedPath()
        await firstLoad.value
        #expect(sameModel.loadState == .loaded)
        #expect(sameModel.categories == loadedCategoriesBeforeRelease)

        // Race D: Suspended loadMore from Player A (deterministic barrier) must NOT invalidate Band B after a subject switch.
        let (lmSession, _, lmRoot) = try await WS8SuggestionsFixture.session(
            publication: 7, band: false, rivals: false, subjectPublication: nil, songCount: 200, multiPage: true
        )
        defer { try? FileManager.default.removeItem(at: lmRoot) }
        try await WS8SuggestionsFixture.seedBoth(lmSession.offlineStore, publication: 7, rivals: false)
        let lmModel = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 10)
        await lmModel.ensureLoaded(session: lmSession)
        #expect(lmModel.loadState == .loaded)
        #expect(lmModel.hasMore)

        var dEntered = false
        var dRelease: CheckedContinuation<Void, Never>?
        lmModel.debugLoadMoreGate = {
            await withCheckedContinuation { continuation in
                dEntered = true
                dRelease = continuation
            }
        }
        defer {
            lmModel.debugLoadMoreGate = nil
            dRelease?.resume()
            dRelease = nil
        }
        let staleLoadMore = Task { await lmModel.loadMore() }
        try await waitForSuggestionsGate { dEntered }
        #expect(lmModel.isLoadingMore)
        lmModel.debugLoadMoreGate = nil
        lmSession.dispatchPublication(.deselectPlayer)
        lmSession.dispatchPublication(.selectDebugBand(WS8SuggestionsFixture.band))
        await lmModel.ensureLoaded(session: lmSession)
        #expect(!lmModel.isLoadingMore)
        let bandBeforeResume = lmModel.categories
        let bandMixBeforeResume = lmModel.mixGeneration
        dRelease?.resume()
        dRelease = nil
        await staleLoadMore.value
        #expect(lmModel.loadState == .loaded)
        #expect(!lmModel.isLoadingMore)
        #expect(lmModel.mixGeneration == bandMixBeforeResume)
        #expect(lmModel.categories == bandBeforeResume)
        #expect(lmModel.categories.allSatisfy { $0.key.hasPrefix("band_") })

        // Race E: Same-subject ensureLoaded while loadMore is suspended on page 2 must NOT strand
        // isLoadingMore == true or drop the in-flight page, and subsequent loadMore must still work.
        let (reSession, _, reRoot) = try await WS8SuggestionsFixture.session(
            publication: 7, band: false, rivals: false, subjectPublication: 7, songCount: 200, multiPage: true
        )
        defer { try? FileManager.default.removeItem(at: reRoot) }
        let reModel = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 10)
        await reModel.ensureLoaded(session: reSession)
        let page1Count = reModel.categories.count
        #expect(page1Count > 0 && reModel.hasMore)

        var eEntered = false
        var eRelease: CheckedContinuation<Void, Never>?
        reModel.debugLoadMoreGate = {
            await withCheckedContinuation { continuation in
                eEntered = true
                eRelease = continuation
            }
        }
        defer {
            reModel.debugLoadMoreGate = nil
            eRelease?.resume()
            eRelease = nil
        }
        let page2Task = Task { await reModel.loadMore() }
        try await waitForSuggestionsGate { eEntered }
        #expect(reModel.isLoadingMore)
        reModel.debugLoadMoreGate = nil
        await reModel.ensureLoaded(session: reSession)
        #expect(reModel.isLoadingMore)
        eRelease?.resume()
        eRelease = nil
        await page2Task.value
        #expect(!reModel.isLoadingMore)
        #expect(reModel.loadState == .loaded)
        let page2Count = reModel.categories.count
        #expect(page2Count > page1Count)
        await reModel.loadMore()
        #expect(!reModel.isLoadingMore)
        #expect(reModel.categories.count > page2Count || !reModel.hasMore)

        // Race F: Cancelled first-page loadMore while same-subject ensureLoaded waits must clear
        // isLoadingMore and allow ensureLoaded to populate page 1 cleanly without losing categories.
        let (rfSession, _, rfRoot) = try await WS8SuggestionsFixture.session(
            publication: 7, band: true, subjectPublication: 7,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90), songCount: 180
        )
        defer { try? FileManager.default.removeItem(at: rfRoot) }
        let rfModel = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
        await rfModel.ensureLoaded(session: rfSession)
        rfModel.startNewMix()
        #expect(rfModel.categories.isEmpty)

        var fEntered = false
        var fRelease: CheckedContinuation<Void, Never>?
        rfModel.debugLoadMoreGate = {
            await withCheckedContinuation { continuation in
                fEntered = true
                fRelease = continuation
            }
        }
        defer {
            rfModel.debugLoadMoreGate = nil
            fRelease?.resume()
            fRelease = nil
        }
        let cancelledFirstPage = Task { await rfModel.loadMore() }
        try await waitForSuggestionsGate { fEntered }
        #expect(rfModel.isLoadingMore)
        rfModel.debugLoadMoreGate = nil
        let recoveringEnsure = Task { await rfModel.ensureLoaded(session: rfSession) }
        await Task.yield()
        cancelledFirstPage.cancel()
        fRelease?.resume()
        fRelease = nil
        await cancelledFirstPage.value
        await recoveringEnsure.value
        #expect(!rfModel.isLoadingMore)
        #expect(rfModel.loadState == .loaded)
        #expect(rfModel.categories.count == SuggestionsViewModel.bandPageSize)
        await rfModel.loadMore()
        #expect(rfModel.categories.count == 6)

        // Race G: Sync (refreshInPlace + sync-token bump) during suspended first-page loadMore must NOT
        // flash empty .loaded state or strand categories empty; after resuming, page 1 populates cleanly
        // and page 2 still produces the full 6 band categories with zero lost items.
        let (rgSession, _, rgRoot) = try await WS8SuggestionsFixture.session(
            publication: 7, band: true, subjectPublication: 7,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90), songCount: 180
        )
        defer { try? FileManager.default.removeItem(at: rgRoot) }
        let rgModel = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)

        var gEntered = false
        var gRelease: CheckedContinuation<Void, Never>?
        var gWaitEntered = false
        var gWaitRelease: CheckedContinuation<Void, Never>?
        rgModel.debugLoadMoreGate = {
            await withCheckedContinuation { continuation in
                gEntered = true
                gRelease = continuation
            }
        }
        rgModel.debugRefreshWaitGate = {
            await withCheckedContinuation { continuation in
                gWaitEntered = true
                gWaitRelease = continuation
            }
        }
        defer {
            rgModel.debugLoadMoreGate = nil
            rgModel.debugRefreshWaitGate = nil
            gRelease?.resume()
            gRelease = nil
            gWaitRelease?.resume()
            gWaitRelease = nil
        }
        let initialLoad = Task { await rgModel.ensureLoaded(session: rgSession) }
        try await waitForSuggestionsGate { gEntered }
        #expect(rgModel.isLoadingMore)
        #expect(rgModel.categories.isEmpty)
        rgModel.debugLoadMoreGate = nil
        rgSession.bumpSyncRevisions([.offlineData])
        let concurrentRefresh = Task { await rgModel.refreshInPlace(session: rgSession) }
        // Deterministically wait until refreshInPlace reconciles the new token and reaches its active-loadMore wait point.
        try await waitForSuggestionsGate { gWaitEntered }
        rgModel.debugRefreshWaitGate = nil
        #expect(rgModel.loadState == .loading)
        #expect(rgModel.categories.isEmpty)
        gWaitRelease?.resume()
        gWaitRelease = nil
        gRelease?.resume()
        gRelease = nil
        await initialLoad.value
        await concurrentRefresh.value
        #expect(!rgModel.isLoadingMore)
        #expect(rgModel.loadState == .loaded)
        #expect(rgModel.categories.count == SuggestionsViewModel.bandPageSize)
        await rgModel.loadMore()
        #expect(rgModel.categories.count == 6)

        // Race H: refreshInPlace suspended inside generator.project while a same-token loadMore appends
        // page 2 must re-project and preserve ALL appended categories instead of discarding page 2.
        let (rhSession, _, rhRoot) = try await WS8SuggestionsFixture.session(
            publication: 7, band: true, subjectPublication: 7,
            bandEntriesJSON: WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90), songCount: 180
        )
        defer { try? FileManager.default.removeItem(at: rhRoot) }
        let rhModel = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
        await rhModel.ensureLoaded(session: rhSession)
        #expect(rhModel.categories.count == SuggestionsViewModel.bandPageSize)

        var hEntered = false
        var hRelease: CheckedContinuation<Void, Never>?
        rhModel.debugRefreshProjectGate = {
            await withCheckedContinuation { continuation in
                hEntered = true
                hRelease = continuation
            }
        }
        defer {
            rhModel.debugRefreshProjectGate = nil
            hRelease?.resume()
            hRelease = nil
        }
        let refreshTask = Task { await rhModel.refreshInPlace(session: rhSession) }
        try await waitForSuggestionsGate { hEntered }
        rhModel.debugRefreshProjectGate = nil
        // Same-token continuation completes and appends page 2 while refreshInPlace is paused pre-project.
        await rhModel.loadMore()
        #expect(rhModel.categories.count == 6)
        let expectedKeys = rhModel.categories.map(\.key)
        hRelease?.resume()
        hRelease = nil
        await refreshTask.value
        #expect(rhModel.loadState == .loaded)
        #expect(rhModel.categories.count == 6)
        #expect(rhModel.categories.map(\.key) == expectedKeys)
    }

    @Test func disabledAndMismatchedSubjectsPauseAndToggleOffClearsMountedCards() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(band: true, subjectPublication: 7)
        defer { try? FileManager.default.removeItem(at: root) }
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let model = SuggestionsViewModel(filter: .defaults())
        await model.ensureLoaded(session: session)
        #expect(model.loadState == .loaded)
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.bumpSyncRevisions([.offlineData])
        await model.refreshInPlace(session: session)
        #expect(model.categories.isEmpty && model.renderedScores.isEmpty)
        #expect(model.loadState == .offlineUnavailable(.make(surface: .suggestions, reason: .syncDisabled(.offlineSuggestions))))
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.offlineSuggestions.rawValue)
        session.syncSettingsStorage.set(false, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        await model.ensureLoaded(session: session)
        #expect(model.loadState == .offlineUnavailable(.make(surface: .suggestions, reason: .syncDisabled(.selectedProfileScores))))
        #expect(transport.requests == 0)
        session.syncSettingsStorage.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let (other, _, otherRoot) = try await WS8SuggestionsFixture.session(band: true, subjectPublication: 6)
        defer { try? FileManager.default.removeItem(at: otherRoot) }
        let mismatch = SuggestionsViewModel(filter: .defaults())
        await mismatch.ensureLoaded(session: other)
        #expect(mismatch.loadState == .paused(.publicationMismatchPaused(domain: .selectedProfileScores, catalogPub: 7, domainPub: 6)))
        #expect(mismatch.retainedPause == .publicationMismatchPaused(domain: .selectedProfileScores, catalogPub: 7, domainPub: 6))
    }

    @Test func switchingToMismatchedSubjectOfflineNeverRetainsPreviousSubjectsCards() async throws {
        let (session, transport, root) = try await WS8SuggestionsFixture.session(
            publication: 7, band: false, rivals: false, subjectPublication: 7
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await WS8SuggestionsFixture.seedPlayer(session.offlineStore, accountId: WS8SuggestionsFixture.playerB_ID, publication: 6)

        // Load Player A at matching publication 7.
        let model = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
        await model.ensureLoaded(session: session)
        #expect(model.loadState == .loaded)
        #expect(!model.categories.isEmpty)

        // Switch offline to Player B whose committed score publication (6) mismatches catalogue (7).
        // Calling ensureLoaded directly WITHOUT caller invalidate() must clear Player A's cards and pause.
        session.dispatchPublication(.restoreSelectedPlayer(try WS8SuggestionsFixture.playerB()))
        await model.ensureLoaded(session: session)
        let expectedPause = OfflineUnavailability.publicationMismatchPaused(domain: .selectedProfileScores, catalogPub: 7, domainPub: 6)
        #expect(model.categories.isEmpty)
        #expect(model.renderedScores.isEmpty)
        #expect(model.loadState == .paused(expectedPause))
        #expect(model.retainedPause == expectedPause)

        // Same invariant holds for refreshInPlace after switching subjects without prior invalidate().
        session.dispatchPublication(.restoreSelectedPlayer(try WS8SuggestionsFixture.player()))
        await model.ensureLoaded(session: session)
        #expect(model.loadState == .loaded && !model.categories.isEmpty)
        session.dispatchPublication(.restoreSelectedPlayer(try WS8SuggestionsFixture.playerB()))
        await model.refreshInPlace(session: session)
        #expect(model.categories.isEmpty)
        #expect(model.renderedScores.isEmpty)
        #expect(model.loadState == .paused(expectedPause))

        // Recovering Player B to matching publication 7 restores loaded suggestions with 0 HTTP.
        try await WS8SuggestionsFixture.seedPlayer(session.offlineStore, accountId: WS8SuggestionsFixture.playerB_ID, publication: 7)
        session.bumpSyncRevisions([.selectedPlayerScores, .offlineData])
        await model.ensureLoaded(session: session)
        #expect(model.loadState == .loaded)
        #expect(model.retainedPause == nil)
        #expect(!model.categories.isEmpty)
        #expect(transport.requests == 0)
    }

    @Test func unsyncedSubjectNeverInheritsAnotherSubjectsPublicationAndSoloRivalsAreOptional() async throws {
        for rivals in [false, true] {
            let (session, transport, root) = try await WS8SuggestionsFixture.session(rivals: rivals, subjectPublication: 7)
            defer { try? FileManager.default.removeItem(at: root) }
            session.syncSettingsStorage.set(rivals, forKey: SyncDomainSettings.selectedProfileRivals.rawValue)
            let decision = await session.offlineRoute(.suggestions(.player(accountId: "00000000000000000000000000000009")), selected: true)
            #expect(decision.publicationId == nil)
            #expect(decision.route == .unavailable(.sync(.make(surface: .suggestions, reason: .notYetSynced(.selectedProfileScores)))))
            let model = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
            await model.ensureLoaded(session: session)
            #expect(model.loadState == .loaded)
            #expect(!model.categories.isEmpty)
            if !rivals { #expect(model.categories.allSatisfy { !$0.key.hasPrefix("song_rival_") }) }
            #expect(transport.requests == 0)
        }
    }
}
