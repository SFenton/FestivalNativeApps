import Foundation

public enum OfflineSyncSurface: String, CaseIterable, Hashable, Sendable {
    case songs, selectedProfileScores, songLeaderboards, globalLeaderboards, rivals, suggestions

    public var domain: SyncDomainID {
        switch self {
        case .songs: .songs
        case .selectedProfileScores: .selectedProfileScores
        case .songLeaderboards: .topSongLeaderboards
        case .globalLeaderboards: .topGlobalLeaderboards
        case .rivals: .selectedProfileRivals
        case .suggestions: .offlineSuggestions
        }
    }
}

public enum OfflineSyncReason: Equatable, Hashable, Sendable {
    case syncDisabled(SyncDomainID)
    case instrumentExcluded(Instrument)
    case notYetSynced(SyncDomainID)
}

/// One actionable sentence for an offline surface; never a successful empty state.
public struct OfflineSyncAvailability: Equatable, Hashable, Sendable {
    public let surface: OfflineSyncSurface
    public let reason: OfflineSyncReason
    public var title: String
    public var summarySentence: String
    public var symbolName: String
    public var showsOpenSettings: Bool
    public var ctaTitle: String

    /// The Sync Settings control that resolves this offline unavailability state.
    public var settingsFocusRequest: SyncSettingsFocusRequest {
        switch reason {
        case .instrumentExcluded:
            return SyncSettingsFocusRequest(setting: .selectedInstrumentsOnly)
        case let .syncDisabled(domain), let .notYetSynced(domain):
            if SyncDomainSettings.setting(for: domain) != nil {
                return SyncSettingsFocusRequest(domain: domain)
            }
            return SyncSettingsFocusRequest(domain: surface.domain)
        }
    }

    public static func make(surface: OfflineSyncSurface, reason: OfflineSyncReason) -> Self {
        let title: String
        switch surface {
        case .songs: title = "Songs Unavailable Offline"
        case .selectedProfileScores: title = "Scores Unavailable Offline"
        case .songLeaderboards:
            if case let .instrumentExcluded(instrument) = reason { title = "\(instrument.label) Leaderboard Unavailable Offline" }
            else { title = "Song Leaderboards Unavailable Offline" }
        case .globalLeaderboards: title = "Leaderboards Unavailable Offline"
        case .rivals: title = "Rivals Unavailable Offline"
        case .suggestions: title = "Suggestions Unavailable Offline"
        }
        let noun: String
        switch surface {
        case .songs: noun = "the song list"
        case .selectedProfileScores: noun = "your scores"
        case .songLeaderboards: noun = "song leaderboards"
        case .globalLeaderboards: noun = "global leaderboards"
        case .rivals: noun = "your rivals"
        case .suggestions: noun = "song suggestions"
        }
        let sentence: String
        let shows: Bool
        switch reason {
        case let .syncDisabled(domain):
            sentence = "Turn on \(domain.areaName) in Sync Settings while online to view \(noun) offline."
            shows = true
        case let .instrumentExcluded(instrument):
            sentence = "Turn off Selected Instruments Only in Sync Settings while online to view \(instrument.label) leaderboards offline."
            shows = true
        case .notYetSynced:
            sentence = "Connect to the internet to sync \(noun) for offline viewing."
            shows = false
        }
        return .init(surface: surface, reason: reason, title: title, summarySentence: sentence,
                     symbolName: "wifi.slash", showsOpenSettings: shows, ctaTitle: "Open Sync Settings")
    }

    /// Publication pauses and committed snapshots take precedence over offline guidance.
    public static func resolve(surface: OfflineSyncSurface, connectivity: SyncConnectivityState,
                               isDomainEnabled: Bool, hasCommittedSnapshot: Bool,
                               excludedInstrument: Instrument?, hasPublicationProvenancePause: Bool) -> Self? {
        guard connectivity == .offline, !hasPublicationProvenancePause, !hasCommittedSnapshot else { return nil }
        if !isDomainEnabled { return make(surface: surface, reason: .syncDisabled(surface.domain)) }
        if surface == .songLeaderboards, let excludedInstrument {
            return make(surface: surface, reason: .instrumentExcluded(excludedInstrument))
        }
        return make(surface: surface, reason: .notYetSynced(surface.domain))
    }
}
