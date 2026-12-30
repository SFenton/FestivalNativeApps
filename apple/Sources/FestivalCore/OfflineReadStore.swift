import Foundation
import SQLite3

// MARK: - Offline reader

/// Consistent, off-main-actor SQLite snapshots with a drain gate.
public final class OfflineReadStore: OfflineReadSource, Sendable {
    private let gate: OfflineSQLiteGate
    init(gate: OfflineSQLiteGate) { self.gate = gate }
    public func drain() async { await gate.drain() }
    public func domainCoverage() throws -> OfflineCoverageSnapshot {
        try gate.withReader { db in
            guard try db.scalar("PRAGMA user_version") == 1 else { throw OfflineReadError.unavailable }
            let rows = try db.query("SELECT domain,publication_id,dir_epoch,position FROM domain_state")
            var values: [String: OfflineDomainCoverage] = [:]
            for row in rows {
                if let key = row[0] as? String, let pub = row[1] as? Int64, let pos = row[3] as? String {
                    values[key] = .init(publicationId: Int(pub), dirEpoch: (row[2] as? Int64).map(Int.init), position: pos)
                }
            }
            var charts: Set<Instrument> = []
            for row in try db.query("SELECT DISTINCT chart FROM board WHERE kind=0") {
                if let chart = row.first as? Int64, (0..<Instrument.allCases.count).contains(Int(chart)) {
                    charts.insert(Instrument.allCases[Int(chart)])
                }
            }
            for row in try db.query("SELECT shard_key FROM shard WHERE domain='offline-boards' AND shard_key LIKE 'inst:%'") {
                if let key = row.first as? String {
                    let parts = key.split(separator: ":")
                    if parts.count >= 2, let chart = Int(parts[1]), (0..<Instrument.allCases.count).contains(chart) {
                        charts.insert(Instrument.allCases[chart])
                    }
                }
            }
            return .init(domains: values, syncedSoloInstruments: charts)
        }
    }
    public func soloBoard(songId: String, instrument: Instrument, leeway: Double?, page: Int, pageSize: Int) throws -> OfflineSoloBoardPage? {
        try gate.withReader { db in
            guard let publication = try db.optionalInt("SELECT publication_id FROM domain_state WHERE domain='offline-boards'") else { return nil }
            guard let row = try db.query("SELECT id,reported_total_entries,local_entries,show_totals,raw_max_score,leeway_offsets,leeway_exact FROM board WHERE kind=0 AND song_id=? AND chart=?", [songId, instrument.offlineCode]).first,
                  let id = row[0] as? Int64, let reported = row[1] as? Int64, let local = row[2] as? Int64, let show = row[3] as? Int64 else { return nil }
            let raw = (row[4] as? Int64).map(Int.init)
            let filtered = leeway != nil && raw != nil
            let tenths = OfflineLeewayCodec.leewayTenths(leeway ?? 0)
            let bucket = tenths + 50
            var removed = 0
            if filtered, let blob = row[5] as? Data, blob.count == 101 * 8 {
                removed = max(0, blob.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: bucket * 8, as: Int64.self).littleEndian) })
            }
            let exact = filtered && (row[6] as? Data).map { OfflineLeewayCodec.bit($0, bucket) } == true
            let effective = filtered ? max(0, Int(local) - removed) : Int(local)
            let threshold = filtered ? OfflineLeewayCodec.threshold(rawMaxScore: raw!, leeway: leeway!) : Int.max
            let stored = try db.query("SELECT account.account_id,account.display_name,solo_row.rank,solo_row.api_rank,solo_row.score,solo_row.accuracy,solo_row.fl,solo_row.season FROM solo_row JOIN account ON account.ord=solo_row.account WHERE board=? AND score<=? ORDER BY pos", [id, threshold])
            var entries: [LeaderboardEntry] = [], ranks: [OfflineRankSource] = []
            for (index, item) in stored.enumerated() {
                guard let account = item[0] as? String, let rank = item[2] as? Int64, let score = item[4] as? Int64, let accuracy = item[5] as? Int64, let fl = item[6] as? Int64 else { continue }
                let flags = OfflineScoreFlags(fl: UInt8(fl))
                let api = (item[3] as? Int64).map(Int.init)
                let ordinal = index + 1
                let resolved: Int, source: OfflineRankSource, localRank: Int?
                if !filtered { resolved = Int(rank); source = .computed; localRank = nil }
                else if exact { resolved = (api ?? 0) > 0 ? max(1, api! - removed) : ordinal; source = .choptExact; localRank = ordinal }
                else if (api ?? 0) > 0 { resolved = api!; source = .epic; localRank = ordinal }
                else { resolved = ordinal; source = .localFiltered; localRank = ordinal }
                let offset = max(0, page - 1) * max(1, pageSize)
                if index >= offset, index < offset + max(1, pageSize) {
                    entries.append(.init(accountId: account, displayName: item[1] as? String, score: Int(score), rank: resolved, localRank: localRank, accuracy: accuracy == -1 ? nil : Double(accuracy), isFullCombo: flags.isFullCombo, stars: flags.stars, season: (item[7] as? Int64).map(Int.init), difficulty: flags.difficulty < 0 ? nil : Double(flags.difficulty)))
                    ranks.append(source)
                }
            }
            let all = try db.scalar("SELECT COUNT(*) FROM solo_row WHERE board=?", [id])
            let coverage = OfflineBoardCoverage(hasCommittedRow: true, validRowCount: stored.count, isExhausted: stored.count >= effective || (all >= local && (!filtered || all < OfflineSyncLimits.songOverflowCap)))
            return .init(response: .init(songId: songId, instrument: instrument.rawValue, showLeaderboardEntryTotals: show != 0, count: entries.count, totalEntries: max(Int(reported), effective), localEntries: effective, entries: entries), rankSources: ranks, coverage: coverage, publicationId: publication)
        }
    }
    public func bandBoard(songId: String, bandType: BandType, comboId: String?, page: Int, pageSize: Int) throws -> OfflineBandBoardPage? {
        try bandBoard(songId: songId, bandType: bandType, comboId: comboId, page: page, pageSize: pageSize, accountId: nil)
    }
    public func bandBoard(songId: String, bandType: BandType, comboId: String?, page: Int, pageSize: Int, accountId: String?) throws -> OfflineBandBoardPage? {
        if let comboId, !comboId.isEmpty { return nil }
        return try gate.withReader { db -> OfflineBandBoardPage? in
            guard let publication = try db.optionalInt("SELECT publication_id FROM domain_state WHERE domain='offline-bandboards'") else { return nil }
            guard let row = try db.query("SELECT id,reported_total_entries,local_entries,show_totals FROM board WHERE kind=1 AND song_id=? AND chart=?", [songId, bandType.offlineCode]).first,
                  let id = row[0] as? Int64, let reported = row[1] as? Int64, let local = row[2] as? Int64, let show = row[3] as? Int64 else { return nil }
            let count = try db.scalar("SELECT COUNT(*) FROM band_row WHERE board=?", [id])
            func decodeBandRow(_ item: [Any?]) throws -> SongBandLeaderboardEntry? {
                guard let pos = item[0] as? Int64, let uuid = (item[1] as? Data).flatMap(OfflineUUIDCodec.uuid),
                      let team = item[2] as? String, let rank = item[3] as? Int64, let score = item[4] as? Int64,
                      let accuracy = item[5] as? Int64, let fl = item[6] as? Int64 else { return nil }
                let members = try db.query("SELECT account.account_id,account.display_name,m.instrument,m.score,m.accuracy,m.fl,m.season FROM band_row_member m JOIN account ON account.ord=m.account WHERE m.board=? AND m.pos=? ORDER BY m.slot", [id, pos]).compactMap { member -> BandMember? in
                    guard let account = member[0] as? String, let instrument = member[2] as? Int64,
                          let score = member[3] as? Int64, let accuracy = member[4] as? Int64, let fl = member[5] as? Int64 else { return nil }
                    let flags = OfflineScoreFlags(fl: UInt8(fl))
                    return .init(accountId: account, displayName: member[1] as? String,
                        instruments: (0..<Instrument.allCases.count).contains(Int(instrument)) ? [Instrument.allCases[Int(instrument)].rawValue] : [],
                        score: score == -1 ? nil : Int(score), accuracy: accuracy == -1 ? nil : Int(accuracy),
                        isFullCombo: flags.isFullCombo, stars: flags.stars, difficulty: flags.difficulty < 0 ? nil : flags.difficulty,
                        season: (member[6] as? Int64).map(Int.init))
                }
                let flags = OfflineScoreFlags(fl: UInt8(fl))
                return .init(bandId: uuid.uuidString.lowercased(), bandType: bandType.rawValue, teamKey: team, comboId: nil,
                    members: members, score: Int(score), rank: Int(rank), accuracy: Int(accuracy), isFullCombo: flags.isFullCombo ?? false,
                    stars: flags.stars ?? 0, season: (item[7] as? Int64).map(Int.init) ?? 0, difficulty: flags.difficulty,
                    percentile: (item[8] as? Int64).map { Double($0) / 1_000_000.0 } ?? 0, endTime: nil)
            }
            let rows = try db.query("SELECT band_row.pos,band.band_id,band.team_key,band_row.rank,band_row.score,band_row.accuracy,band_row.fl,band_row.season,band_row.percentile_e6 FROM band_row JOIN band ON band.ord=band_row.band WHERE board=? ORDER BY pos LIMIT ? OFFSET ?", [id, max(1, pageSize), max(0, page - 1) * max(1, pageSize)])
            var entries: [SongBandLeaderboardEntry] = []
            for item in rows {
                if let entry = try decodeBandRow(item) { entries.append(entry) }
            }
            var selectedPlayerEntry: SongBandLeaderboardEntry?
            var hasSelectedPlayerBandScores = false
            if let accountId, !accountId.isEmpty {
                let normalizedAccountId = accountId.lowercased()
                let selectedRows = try db.query(
                    "SELECT band_row.pos,band.band_id,band.team_key,band_row.rank,band_row.score,band_row.accuracy,band_row.fl,band_row.season,band_row.percentile_e6 FROM band_row JOIN band ON band.ord=band_row.band WHERE band_row.board=? AND (EXISTS (SELECT 1 FROM band_row_member m JOIN account a ON a.ord=m.account WHERE m.board=band_row.board AND m.pos=band_row.pos AND a.account_id=? COLLATE NOCASE) OR EXISTS (SELECT 1 FROM band_member bm JOIN account a ON a.ord=bm.account WHERE bm.band=band_row.band AND a.account_id=? COLLATE NOCASE)) ORDER BY band_row.pos LIMIT 1",
                    [id, normalizedAccountId, normalizedAccountId]
                )
                if let match = selectedRows.first {
                    selectedPlayerEntry = try decodeBandRow(match)
                }
                let subjectKey = "p:\(accountId)"
                if let subjectPub = try db.optionalInt("SELECT publication_id FROM subject WHERE key=?", [subjectKey]),
                   subjectPub == publication,
                   let body = try db.query("SELECT body FROM subject_doc WHERE subject_key=? AND artifact_key='p.band_song_scores'", [subjectKey]).first?.first as? Data,
                   let doc = try? JSONDecoder().decode(OfflineBandSongScoresDoc.self, from: body) {
                    hasSelectedPlayerBandScores = true
                    if selectedPlayerEntry == nil, let synced = doc.songs[songId]?[bandType.rawValue] {
                        selectedPlayerEntry = synced
                    }
                }
            }
            let response = SongBandLeaderboardResponse(songId: songId, bandType: bandType.rawValue, count: entries.count, totalEntries: max(Int(reported), Int(local)), localEntries: Int(local), entries: entries, selectedPlayerEntry: selectedPlayerEntry, showLeaderboardEntryTotals: show != 0)
            return .init(
                response: response,
                coverage: .init(hasCommittedRow: true, validRowCount: Int(count), isExhausted: count >= local),
                publicationId: publication,
                hasSelectedPlayerBandScores: hasSelectedPlayerBandScores
            )
        }
    }
    public func rankings(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineRankingPage? {
        try gate.withReader { db in
            let rows = try Self.stats(db, scope: scope, metric: metric, domain: 0, kind: 0, account: nil)
            let reported = try db.text("SELECT value FROM meta WHERE key=?", ["local:scope_total:0:\(scope):\(metric)"]).flatMap(Int.init)
            guard !rows.isEmpty || reported != nil else { return nil }
            return .init(rows: Array(rows.dropFirst(max(0, page - 1) * max(1, pageSize)).prefix(max(1, pageSize))), totalRanked: max(reported ?? 0, rows.count))
        }
    }
    public func rankingsWithPublication(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineRankingPageSnapshot? {
        try gate.withReader { db in
            guard let publication = try db.optionalInt("SELECT publication_id FROM domain_state WHERE domain='offline-rankings'") else {
                return nil
            }
            let rows = try Self.stats(db, scope: scope, metric: metric, domain: 0, kind: 0, account: nil)
            let reported = try db.text("SELECT value FROM meta WHERE key=?", ["local:scope_total:0:\(scope):\(metric)"]).flatMap(Int.init)
            guard !rows.isEmpty || reported != nil else { return nil }
            let pageRows = Array(rows.dropFirst(max(0, page - 1) * max(1, pageSize)).prefix(max(1, pageSize)))
            return .init(
                publicationId: publication,
                rows: pageRows,
                totalRanked: max(reported ?? 0, rows.count),
                localRowCount: rows.count
            )
        }
    }
    public func playerRankRow(scope: String, metric: Int, accountId: String) throws -> OfflineRankingRow? {
        try gate.withReader { try Self.stats($0, scope: scope, metric: metric, domain: 0, kind: 0, account: accountId).first }
    }

    /// Sums `totalChartedSongs` across a combo's constituent instruments from committed instrument
    /// ranking payloads so older shards that omitted `tcs` on combo rows still show the denominator.
    public func comboTotalChartedSongs(instruments: [Instrument]) throws -> Int {
        guard !instruments.isEmpty else { return 0 }
        return try gate.withReader { db in
            var total = 0
            for instrument in instruments {
                let row = try db.query(
                    "SELECT payload FROM player_stat JOIN scope ON scope.id=player_stat.scope WHERE scope.kind=0 AND scope.code=? AND domain=0 AND payload IS NOT NULL LIMIT 1",
                    [instrument.rawValue]
                ).first
                let payload = (row?[0] as? Data).map { String(decoding: $0, as: UTF8.self) } ?? (row?[0] as? String)
                if let data = payload?.data(using: .utf8),
                   let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let count = (object["tcs"] as? Int) ?? (object["totalChartedSongs"] as? Int),
                   count > 0 {
                    total += count
                }
            }
            return total
        }
    }
    public func playerRankRowWithPublication(scope: String, metric: Int, accountId: String) throws -> OfflinePlayerRankRowSnapshot? {
        try gate.withReader { db in
            guard let publication = try db.optionalInt("SELECT publication_id FROM domain_state WHERE domain='offline-rankings'"),
                  let row = try Self.stats(db, scope: scope, metric: metric, domain: 0, kind: 0, account: accountId).first else {
                return nil
            }
            let reported = try db.text("SELECT value FROM meta WHERE key=?", ["local:scope_total:0:\(scope):\(metric)"]).flatMap(Int.init)
            let count = try db.scalar(
                "SELECT COUNT(*) FROM player_stat JOIN scope ON scope.id=player_stat.scope WHERE scope.kind=0 AND scope.code=? AND scope.metric=? AND domain=0",
                [scope, metric]
            )
            return .init(publicationId: publication, row: row, totalRanked: max(reported ?? 0, Int(count)))
        }
    }
    public func bandRankings(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineBandRankingPage? {
        try gate.withReader { db in
            let rows = try Self.stats(db, scope: scope, metric: metric, domain: 0, kind: 1, account: nil)
            let reported = try db.text("SELECT value FROM meta WHERE key=?", ["local:scope_total:1:\(scope):\(metric)"]).flatMap(Int.init)
            guard !rows.isEmpty || reported != nil else { return nil }
            return .init(rows: Array(rows.dropFirst(max(0, page - 1) * max(1, pageSize)).prefix(max(1, pageSize))), totalRanked: max(reported ?? 0, rows.count))
        }
    }
    public func bandRankingsWithPublication(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineBandRankingPageSnapshot? {
        try gate.withReader { db in
            guard let publication = try db.optionalInt("SELECT publication_id FROM domain_state WHERE domain='offline-rankings'") else {
                return nil
            }
            let rows = try Self.stats(db, scope: scope, metric: metric, domain: 0, kind: 1, account: nil)
            let reported = try db.text("SELECT value FROM meta WHERE key=?", ["local:scope_total:1:\(scope):\(metric)"]).flatMap(Int.init)
            guard !rows.isEmpty || reported != nil else { return nil }
            let pageRows = Array(rows.dropFirst(max(0, page - 1) * max(1, pageSize)).prefix(max(1, pageSize)))
            return .init(
                publicationId: publication,
                rows: pageRows,
                totalRanked: max(reported ?? 0, rows.count),
                localRowCount: rows.count
            )
        }
    }
    public func playerPresence(accountId: String, requiredArtifacts: Set<String>) throws -> OfflineEntityPresence {
        guard !accountId.isEmpty else { return .absent }
        return try gate.withReader { db in
            let exists = try db.scalar("SELECT COUNT(*) FROM account WHERE account_id=?", [accountId]) > 0
            var available = Set(try db.query("SELECT shard_key FROM shard WHERE domain=?", ["p:\(accountId)"]).compactMap { $0.first as? String })
            let hasCachedNotifications = try db.text("SELECT value FROM meta WHERE key=?", ["local:notifications_body:\(accountId)"]) != nil
            if hasCachedNotifications { available.insert("p.notifications") }
            if (try db.scalar("SELECT COUNT(*) FROM subject WHERE key=?", ["p:\(accountId)"]) > 0 || (requiredArtifacts == ["p.notifications"] && hasCachedNotifications)),
               requiredArtifacts.isSubset(of: available) { return .selectedPack(artifacts: available) }
            if exists, try db.scalar("SELECT COUNT(*) FROM player_stat JOIN account ON account.ord=player_stat.account WHERE account.account_id=? AND domain=1", [accountId]) > 0 { return .summary }
            return .absent
        }
    }

    /// The selected player's last live scores (``OfflineSQLiteStore/saveCachedPlayerScores(accountId:data:publicationId:)``).
    public func cachedPlayerScores(accountId: String) throws -> OfflineSubjectScoresSnapshot? {
        guard !accountId.isEmpty else { return nil }
        let saved = try gate.withReader { db -> (String, Int)? in
            guard let publication = try db.text("SELECT value FROM meta WHERE key=?", ["local:scores_pub:\(accountId)"]).flatMap(Int.init),
                  let text = try db.text("SELECT value FROM meta WHERE key=?", ["local:scores_body:\(accountId)"]) else { return nil }
            return (text, publication)
        }
        guard let (text, publication) = saved,
              let profile = try? JSONDecoder().decode(PlayerProfileResponse.self, from: Data(text.utf8)),
              (try? profile.validate(requestedAccountId: accountId)) == .available else { return nil }
        return .init(publicationId: publication, scores: profile.scores)
    }

    /// Read synced (`p.notifications`) or locally cached player notifications for offline use.
    public func playerNotifications(accountId: String) throws -> (envelope: ImprovementNotificationsEnvelope, publicationId: Int?, isSyncedArtifact: Bool)? {
        guard !accountId.isEmpty else { return nil }
        return try gate.withReader { db in
            let subjectKey = "p:\(accountId)"
            if let body = try db.query("SELECT body FROM subject_doc WHERE subject_key=? AND artifact_key='p.notifications'", [subjectKey]).first?.first as? Data,
               let envelope = try? JSONDecoder().decode(ImprovementNotificationsEnvelope.self, from: body) {
                let pub = try db.optionalInt("SELECT publication_id FROM subject WHERE key=?", [subjectKey])
                return (envelope, pub, true)
            }
            if let text = try db.text("SELECT value FROM meta WHERE key=?", ["local:notifications_body:\(accountId)"]),
               let data = text.data(using: .utf8),
               let envelope = try? JSONDecoder().decode(ImprovementNotificationsEnvelope.self, from: data) {
                let pub = try db.text("SELECT value FROM meta WHERE key=?", ["local:notifications_pub:\(accountId)"]).flatMap(Int.init)
                return (envelope, pub, false)
            }
            return nil
        }
    }
    public func bandPresence(bandId: String, requiredArtifacts: Set<String>) throws -> OfflineEntityPresence {
        try gate.withReader { db in
            guard let uuid = UUID(uuidString: bandId) else { return .absent }
            let exists = try db.scalar("SELECT COUNT(*) FROM band WHERE band_id=?", [OfflineUUIDCodec.data(uuid)]) > 0
            let available = Set(try db.query("SELECT shard_key FROM shard WHERE domain=?", ["b:\(uuid.uuidString.lowercased())"]).compactMap { $0.first as? String })
            if try db.scalar("SELECT COUNT(*) FROM subject WHERE key=?", ["b:\(uuid.uuidString.lowercased())"]) > 0,
               requiredArtifacts.isSubset(of: available) { return .selectedPack(artifacts: available) }
            if exists, try db.scalar("SELECT COUNT(*) FROM band_stat JOIN band ON band.ord=band_stat.band WHERE band.band_id=? AND domain=1", [OfflineUUIDCodec.data(uuid)]) > 0 { return .summary }
            return .absent
        }
    }
    public func bandId(bandType: String, teamKey: String) throws -> UUID? {
        try gate.withReader { db in
            guard let type = BandType(rawValue: bandType),
                  let blob = try db.query("SELECT band_id FROM band WHERE band_type=? AND team_key=?", [type.offlineCode, teamKey]).first?.first as? Data else { return nil }
            return OfflineUUIDCodec.uuid(blob)
        }
    }
    /// Resolve the committed directory roster in slot order, including unnamed accounts.
    public func bandMembers(bandType: BandType, teamKey: String) throws -> [BandMember]? {
        try gate.withReader { db in
            guard let row = try db.query("SELECT ord FROM band WHERE band_type=? AND team_key=?", [bandType.offlineCode, teamKey]).first,
                  let ord = row[0] as? Int64 else { return nil }
            return try db.query("SELECT a.account_id,a.display_name FROM band_member bm JOIN account a ON a.ord=bm.account WHERE bm.band=? ORDER BY bm.slot", [ord]).compactMap { row in
                guard let id = row[0] as? String else { return nil }
                return BandMember(accountId: id, displayName: row[1] as? String, instruments: [], score: nil, accuracy: nil, isFullCombo: nil, stars: nil, difficulty: nil, season: nil)
            }
        }
    }
    public func playerSummary(accountId: String) throws -> OfflinePlayerSummary? {
        guard !accountId.isEmpty else { return nil }
        return try gate.withReader { db in
            let rows = try db.query("SELECT rank,score,pct_e6,fc_count,songs_played,payload,scope.code,account.display_name FROM player_stat JOIN account ON account.ord=player_stat.account JOIN scope ON scope.id=player_stat.scope WHERE account.account_id=? AND domain=1", [accountId])
            guard !rows.isEmpty else { return nil }
            return .init(rows: rows.compactMap { row in
                let name = (row[7] as? String).flatMap { $0.isEmpty ? nil : $0 }
                return Self.stat(Array(row.prefix(7)), subject: accountId, displayName: name)
            })
        }
    }
    public func bandSummary(bandId: String) throws -> OfflineBandSummary? {
        try gate.withReader { db in
            guard let uuid = UUID(uuidString: bandId) else { return nil }
            let rows = try db.query("SELECT rank,score,pct_e6,fc_count,songs_played,payload,scope.code FROM band_stat JOIN band ON band.ord=band_stat.band JOIN scope ON scope.id=band_stat.scope WHERE band.band_id=? AND domain=1", [OfflineUUIDCodec.data(uuid)])
            guard !rows.isEmpty else { return nil }
            return .init(rows: rows.compactMap { Self.stat($0, subject: bandId) })
        }
    }
    public func bandSummaryIdentity(bandId: String) throws -> (bandType: BandType, teamKey: String, members: [BandMember])? {
        try gate.withReader { db -> (bandType: BandType, teamKey: String, members: [BandMember])? in
            guard let uuid = UUID(uuidString: bandId),
                  let row = try db.query("SELECT ord,band_type,team_key FROM band WHERE band_id=?", [OfflineUUIDCodec.data(uuid)]).first,
                  let ord = row[0] as? Int64, let type = row[1] as? Int64, let team = row[2] as? String,
                  BandType.allCases.indices.contains(Int(type)) else { return nil }
            let members = try db.query("SELECT account.account_id,account.display_name FROM band_member JOIN account ON account.ord=band_member.account WHERE band_member.band=? ORDER BY slot", [ord]).compactMap { row -> BandMember? in
                guard let account = row[0] as? String else { return nil }
                return .init(accountId: account, displayName: row[1] as? String, instruments: [], score: nil, accuracy: nil, isFullCombo: nil, stars: nil, difficulty: nil, season: nil)
            }
            return (BandType.allCases[Int(type)], team, members)
        }
    }
    private static func escapedLikePrefix(_ query: String) -> String {
        let escaped = OfflineNameFold.fold(query)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return "\(escaped)%"
    }
    public func searchAccounts(query: String, limit: Int) throws -> [String] {
        try gate.withReader { try $0.query("SELECT account_id FROM account WHERE account_id != '' AND name_fold LIKE ? ESCAPE '\\' ORDER BY name_fold LIMIT ?", [Self.escapedLikePrefix(query), max(0, limit)]).compactMap { $0.first as? String } }
    }
    public func searchBands(query: String, limit: Int) throws -> [String] {
        try gate.withReader { try $0.query("SELECT band_id FROM band WHERE name_fold LIKE ? ESCAPE '\\' ORDER BY name_fold LIMIT ?", [Self.escapedLikePrefix(query), max(0, limit)]).compactMap { ($0.first as? Data).flatMap(OfflineUUIDCodec.uuid)?.uuidString.lowercased() } }
    }
    public func subject(_ key: String) throws -> OfflineSubjectInfo? {
        try gate.withReader { db in
            guard let row = try db.query("SELECT kind,position,publication_id FROM subject WHERE key=?", [key]).first,
                  let kind = row[0] as? Int64, let position = row[1] as? String, let pub = row[2] as? Int64 else { return nil }
            return .init(key: key, kind: Int(kind), position: position, publicationId: Int(pub))
        }
    }
    public func subjectScores(accountId: String) throws -> [PlayerScore] {
        try gate.withReader { try Self.scores($0, account: accountId) }
    }
    public func subjectScoresWithPublication(accountId: String) throws -> OfflineSubjectScoresSnapshot? {
        try gate.withReader { db in
            guard let publication = try db.optionalInt("SELECT publication_id FROM subject WHERE key=?", ["p:\(accountId)"]) else {
                return nil
            }
            return .init(publicationId: publication, scores: try Self.scores(db, account: accountId))
        }
    }
    public func subjectDocument(_ key: String, artifact: String) throws -> Data? {
        try gate.withReader { try $0.query("SELECT body FROM subject_doc WHERE subject_key=? AND artifact_key=?", [key, artifact]).first?.first as? Data }
    }
    public func subjectDocumentWithPublication(_ key: String, artifact: String) throws -> OfflineSubjectDocumentSnapshot? {
        try gate.withReader { db in
            guard let publication = try db.optionalInt("SELECT publication_id FROM subject WHERE key=?", [key]),
                  let body = try db.query("SELECT body FROM subject_doc WHERE subject_key=? AND artifact_key=?", [key, artifact]).first?.first as? Data else {
                return nil
            }
            return .init(publicationId: publication, body: body)
        }
    }
    public func subjectStatus(_ key: String) throws -> OfflineSubjectStatus? {
        try gate.withReader { try $0.text("SELECT value FROM meta WHERE key=?", ["subject_status:\(key)"]).flatMap(OfflineSubjectStatus.init(rawValue:)) }
    }
    public func suggestionsSnapshot(mode: String, includeRivals: Bool) throws -> OfflineSuggestionsRawSnapshot {
        try gate.withReader { db in
            let key: String?
            if mode.hasPrefix("p:") || mode.hasPrefix("b:") {
                key = mode
            } else if mode == "band" {
                key = try db.text("SELECT key FROM subject WHERE kind=1 ORDER BY updated_at DESC LIMIT 1")
                    ?? db.text("SELECT substr(key, 16) FROM meta WHERE key LIKE 'subject_status:b:%' LIMIT 1")
            } else if mode == "player" || mode == "solo" {
                key = try db.text("SELECT key FROM subject WHERE kind=0 ORDER BY updated_at DESC LIMIT 1")
                    ?? db.text("SELECT substr(key, 16) FROM meta WHERE key LIKE 'subject_status:p:%' LIMIT 1")
            } else {
                key = try db.text("SELECT key FROM subject ORDER BY updated_at DESC LIMIT 1")
            }
            let status = key.flatMap { try? db.text("SELECT value FROM meta WHERE key=?", ["subject_status:\($0)"]) }.flatMap { $0 }.flatMap(OfflineSubjectStatus.init(rawValue:))
            let pub = key.flatMap { try? db.optionalInt("SELECT publication_id FROM subject WHERE key=?", [$0]) }.flatMap { $0 }
            let scores = key?.hasPrefix("p:") == true ? try Self.scores(db, account: String(key!.dropFirst(2))) : []
            let committed = key.map { (try? db.scalar("SELECT COUNT(*) FROM shard WHERE domain=? AND shard_key='p.scores'", [$0])) ?? 0 } ?? 0
            func doc(_ artifact: String) throws -> Data? {
                guard let key else { return nil }
                return try db.query("SELECT body FROM subject_doc WHERE subject_key=? AND artifact_key=?", [key, artifact]).first?.first as? Data
            }
            return .init(subjectKey: key, subjectStatus: status, publicationId: pub, hasCommittedScoresShard: committed > 0,
                playerScores: scores, playerRankingsDoc: try doc("p.rankings"), scoreHistoryDoc: try doc("p.score_history"),
                rivalsAllDoc: includeRivals ? try doc("p.rivals_all") : nil, rivalsLeaderboardDoc: includeRivals ? try doc("p.rivals_lb") : nil,
                bandProfileDoc: try doc("b.profile"), bandSongRowsDoc: try doc("b.song_rows"), bandExtremesDoc: try doc("b.extremes"),
                songMaxScoresMetaJSON: try db.text("SELECT value FROM meta WHERE key='maxScores'"),
                seasonsMetaJSON: try db.text("SELECT value FROM meta WHERE key='seasons'"),
                bandCombosMetaJSON: try db.text("SELECT value FROM meta WHERE key='bandCombos'"))
        }
    }
    public func meta(_ key: String) throws -> String? { try gate.withReader { try $0.text("SELECT value FROM meta WHERE key=?", [key]) } }

    private struct OfflineBandSongScoresDoc: Decodable {
        let songs: [String: [String: SongBandLeaderboardEntry]]
    }

    private static func scores(_ db: OfflineSQLiteConnection, account: String) throws -> [PlayerScore] {
        try db.query("SELECT song_id,instrument,score,accuracy,fl,season,rank,total_entries,percentile,end_time,last_played_at,min_leeway,valid_scores,is_valid,valid_score,valid_accuracy,valid_is_fc,valid_stars,valid_rank,valid_total_entries,valid_last_played_at FROM subject_score WHERE owner_account_id=? ORDER BY api_ord", [account]).compactMap { row in
            guard let fl = row[4] as? Int64 else { return nil }
            let flags = OfflineScoreFlags(fl: UInt8(fl))
            return PlayerScore(stored: row, flags: flags)
        }
    }
    private static func stat(
        _ row: [Any?],
        subject: String,
        displayName: String? = nil,
        memberDisplayNames: [String: String] = [:],
        teamKey: String? = nil,
        memberAccountIds: [String] = []
    ) -> OfflineRankingRow? {
        guard let rank = row[0] as? Int64 else { return nil }
        let payload = (row[5] as? Data).map { String(decoding: $0, as: UTF8.self) } ?? (row[5] as? String)
        return .init(
            subject: subject,
            rank: Int(rank),
            score: row[1] as? Int64,
            pct: (row[2] as? Int64).map(Int.init),
            fc: (row[3] as? Int64).map(Int.init),
            played: (row[4] as? Int64).map(Int.init),
            payload: payload,
            scope: row.count > 6 ? row[6] as? String : nil,
            displayName: displayName,
            memberDisplayNames: memberDisplayNames, teamKey: teamKey, memberAccountIds: memberAccountIds
        )
    }
    private static func stats(_ db: OfflineSQLiteConnection, scope: String, metric: Int, domain: Int, kind: Int, account: String?) throws -> [OfflineRankingRow] {
        let table = kind == 0 ? "player_stat" : "band_stat", subject = kind == 0 ? "account" : "band"
        let key = kind == 0 ? "account_id" : "band_id"
        var sql = "SELECT \(subject).\(key),\(subject).display_name,\(subject).ord,rank,score,pct_e6,fc_count,songs_played,payload\(kind == 1 ? ",band.team_key" : "") FROM \(table) JOIN \(subject) ON \(subject).ord=\(table).\(subject) JOIN scope ON scope.id=\(table).scope WHERE scope.kind=? AND scope.code=? AND scope.metric=? AND domain=?"
        var args: [Any?] = [kind, scope, metric, domain]
        if let account { sql += " AND \(subject).\(key)=?"; args.append(kind == 0 ? account : (UUID(uuidString: account).map(OfflineUUIDCodec.data))) }
        sql += " ORDER BY rank"
        let rows = try db.query(sql, args)
        var membersByBandOrd: [Int64: [String: String]] = [:]
        var memberIdsByBandOrd: [Int64: [String]] = [:]
        if kind == 1, !rows.isEmpty {
            let ords = rows.compactMap { $0[2] as? Int64 }
            if !ords.isEmpty {
                let placeholders = Array(repeating: "?", count: ords.count).joined(separator: ",")
                let memberRows = try db.query(
                    "SELECT bm.band, a.account_id, a.display_name FROM band_member bm JOIN account a ON a.ord = bm.account WHERE bm.band IN (\(placeholders)) ORDER BY bm.band, bm.slot",
                    ords
                )
                for member in memberRows {
                    guard let bandOrd = member[0] as? Int64,
                          let acctId = member[1] as? String else { continue }
                    memberIdsByBandOrd[bandOrd, default: []].append(acctId)
                    if let name = member[2] as? String, !name.isEmpty, !acctId.isEmpty {
                        membersByBandOrd[bandOrd, default: [:]][acctId.lowercased()] = name
                    }
                }
            }
        }
        return rows.compactMap { row in
            let id = (row[0] as? String) ?? (row[0] as? Data).flatMap(OfflineUUIDCodec.uuid)?.uuidString.lowercased() ?? ""
            let name = (row[1] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let memberNames = (row[2] as? Int64).flatMap { membersByBandOrd[$0] } ?? [:]
            let ids = (row[2] as? Int64).flatMap { memberIdsByBandOrd[$0] } ?? []
            return stat(Array(row.dropFirst(3).prefix(6)), subject: id, displayName: name, memberDisplayNames: memberNames,
                        teamKey: kind == 1 ? row[9] as? String : nil, memberAccountIds: ids)
        }
    }
}
