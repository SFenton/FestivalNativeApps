import Foundation

/// Decodes compact global ranking payloads while retaining legacy cached-shard compatibility.
public enum OfflineRankingPayload {
    private static let account = ["tcs":"totalChartedSongs","cov":"coverage","rsr":"rawSkillRating","asr":"adjustedSkillRating","ask":"adjustedSkillRank","wr":"weightedRating","wrk":"weightedRank","fcr":"fcRate","fck":"fcRateRank","tsk":"totalScoreRank","msp":"maxScorePercent","msk":"maxScorePercentRank","aa":"avgAccuracy","as":"avgStars","br":"bestRank","ar":"avgRank","rmp":"rawMaxScorePercent","rwr":"rawWeightedRating"]
    private static let family = account.filter { !["aa","as","br","ar"].contains($0.key) }
    private static let composite = ["ip":"instrumentsPlayed","cr":"compositeRating","crk":"compositeRank","g_s":"guitarAdjustedSkill","g_r":"guitarSkillRank","b_s":"bassAdjustedSkill","b_r":"bassSkillRank","d_s":"drumsAdjustedSkill","d_r":"drumsSkillRank","v_s":"vocalsAdjustedSkill","v_r":"vocalsSkillRank","pg_s":"proGuitarAdjustedSkill","pg_r":"proGuitarSkillRank","pb_s":"proBassAdjustedSkill","pb_r":"proBassSkillRank","pv_s":"proVocalsAdjustedSkill","pv_r":"proVocalsSkillRank","pc_s":"proCymbalsAdjustedSkill","pc_r":"proCymbalsSkillRank","pd_s":"proDrumsAdjustedSkill","pd_r":"proDrumsSkillRank","cw_s":"compositeRatingWeighted","cw_r":"compositeRankWeighted","cf_s":"compositeRatingFcRate","cf_r":"compositeRankFcRate","ct_s":"compositeRatingTotalScore","ct_r":"compositeRankTotalScore","cm_s":"compositeRatingMaxScore","cm_r":"compositeRankMaxScore"]
    private static let combo = ["tcs":"totalChartedSongs","ar":"adjustedRating","wr":"weightedRating","fcr":"fcRate","msp":"maxScorePercent"]
    private static let band = account.filter { !["msp","msk","rmp"].contains($0.key) }

    /// Decode an instrument ranking, hydrating its directory display name.
    public static func decodeAccountRanking(_ row: OfflineRankingRow, scope: String) throws -> AccountRankingEntry {
        let value: AccountRankingEntry = try decode(row, scope: scope, fields: account, kind: .account)
        return value.hydratingDisplayName(row.displayName)
    }
    /// Decode a composite ranking, retaining its independent composite rank.
    public static func decodeCompositeRanking(_ row: OfflineRankingRow, scope: String) throws -> CompositeRankingEntry {
        let value: CompositeRankingEntry = try decode(row, scope: scope, fields: composite, kind: .composite)
        return value.hydratingDisplayName(row.displayName)
    }
    /// Decode a fixed solo-family ranking.
    public static func decodeSoloFamilyRanking(_ row: OfflineRankingRow, scope: String) throws -> SoloFamilyRankingEntry {
        let value: SoloFamilyRankingEntry = try decode(row, scope: scope, fields: family, kind: .family)
        return value.hydratingDisplayName(row.displayName)
    }
    /// Decode a combo ranking, preserving the row's rank and score columns.
    public static func decodeComboRanking(
        _ row: OfflineRankingRow,
        scope: String,
        fallbackTotalChartedSongs: Int = 0
    ) throws -> ComboRankingEntry {
        let value: ComboRankingEntry = try decode(row, scope: scope, fields: combo, kind: .combo)
        return value
            .hydratingDisplayName(row.displayName)
            .hydratingTotalChartedSongs(fallbackTotalChartedSongs)
    }
    /// Decode a band ranking and reconstruct its ordered directory roster.
    public static func decodeBandRanking(_ row: OfflineRankingRow, scope: String) throws -> BandRankingEntry {
        let value: BandRankingEntry = try decode(row, scope: scope, fields: band, kind: .band)
        return value.hydratingMemberDisplayNames(row.memberDisplayNames)
    }

    private enum Kind { case account, composite, family, combo, band }
    private static func decode<Value: Decodable>(_ row: OfflineRankingRow, scope: String, fields: [String: String], kind: Kind) throws -> Value {
        guard let payload = row.payload, let data = payload.data(using: .utf8) else { throw OfflineReadError.corrupt }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw OfflineReadError.corrupt }
        guard let version = object["v"] else { return try JSONDecoder().decode(Value.self, from: data) }
        guard let integer = version as? Int, integer == 2 else { throw OfflineReadError.corrupt }
        var canonical: [String: Any] = [:]
        for (key, value) in object where fields[key] != nil { canonical[fields[key]!] = value }
        if kind == .band {
            canonical["bandId"] = row.subject
            canonical["teamKey"] = row.teamKey ?? ""
            canonical["teamMembers"] = row.memberAccountIds.map { id in
                var member: [String: Any] = ["accountId": id]
                if let name = row.memberDisplayNames[id.lowercased()], !name.isEmpty { member["displayName"] = name }
                return member
            }
        } else {
            canonical["accountId"] = row.subject
            if let name = row.displayName { canonical["displayName"] = name }
        }
        switch kind {
        case .account, .family, .band:
            canonical["songsPlayed"] = row.played ?? 0
            canonical["totalScore"] = row.score ?? 0
            canonical["fullComboCount"] = row.fc ?? 0
            if kind == .family { canonical["scopeId"] = scope }
        case .composite:
            canonical["totalSongsPlayed"] = row.played ?? 0
        case .combo:
            canonical["rank"] = row.rank
            canonical["songsPlayed"] = row.played ?? 0
            canonical["totalScore"] = row.score ?? 0
            canonical["fullComboCount"] = row.fc ?? 0
        }
        let expanded = try JSONSerialization.data(withJSONObject: canonical)
        return try JSONDecoder().decode(Value.self, from: expanded)
    }
}
