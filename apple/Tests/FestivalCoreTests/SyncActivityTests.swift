import Foundation
import Testing
@testable import FestivalCore

@Test func suggestionsCrossDomainFocusNeverTargetsUntoggleableSongs() {
    #expect(OfflineSyncAvailability.make(surface: .suggestions, reason: .syncDisabled(.offlineSuggestions)).settingsFocusRequest == .init(domain: .offlineSuggestions))
    #expect(OfflineSyncAvailability.make(surface: .suggestions, reason: .syncDisabled(.selectedProfileScores)).settingsFocusRequest == .init(domain: .selectedProfileScores))
    let songs = OfflineSyncAvailability.make(surface: .suggestions, reason: .notYetSynced(.songs))
    #expect(!songs.showsOpenSettings)
    #expect(songs.settingsFocusRequest == .init(domain: .offlineSuggestions))
    #expect(SyncDomainSettings.setting(for: .songs) == nil)
}

@Test func syncActivityDebouncesAndKeepsMinimumDwell() {
    let start = Date(timeIntervalSinceReferenceDate: 0)
    let pending = SyncActivityState.hidden.advance(isBusy: true, manual: false, forceHideImmediately: false, reduceMotion: false, now: start)
    #expect(pending.state == .pendingReveal(since: start))
    #expect(pending.nextDeadline == start.addingTimeInterval(0.15))
    let visible = pending.state.advance(isBusy: true, manual: false, forceHideImmediately: false, reduceMotion: false, now: start.addingTimeInterval(0.15))
    #expect(visible.state.isVisible)
    let end = visible.state.advance(isBusy: false, manual: false, forceHideImmediately: false, reduceMotion: false, now: start.addingTimeInterval(0.2))
    #expect(end.state.isVisible)
    #expect(end.nextDeadline == start.addingTimeInterval(0.7))
    #expect(visible.state.advance(isBusy: false, manual: false, forceHideImmediately: true, reduceMotion: false, now: start).state == .hidden)
}

@Test func syncIndicatorShortRunOverlapsDwellAndCompletionGrace() {
    let start = Date(timeIntervalSince1970: 10)
    let visible = SyncActivityState.hidden.advance(isBusy: true, manual: true, forceHideImmediately: false, reduceMotion: false, now: start).state
    let end = start.addingTimeInterval(0.05)
    let linger = visible.advance(isBusy: false, manual: false, forceHideImmediately: false, reduceMotion: false, now: end)
    #expect(linger.nextDeadline == end.addingTimeInterval(0.5))
    #expect(linger.state.advance(isBusy: false, manual: false, forceHideImmediately: false, reduceMotion: false,
        now: start.addingTimeInterval(0.4)).state.isVisible)
    let fade = linger.state.advance(isBusy: false, manual: false, forceHideImmediately: false, reduceMotion: false,
        now: end.addingTimeInterval(0.5))
    #expect(fade.state == .fadingOut(since: end.addingTimeInterval(0.5)))
    #expect(fade.nextDeadline == end.addingTimeInterval(0.8))
    #expect(SyncActivityState.fadeOutDuration == 0.3)
    #expect(SyncActivityState.fadeInDuration == 0.15)
    let immediate = visible.advance(isBusy: false, manual: false, forceHideImmediately: false, reduceMotion: false, now: start)
    #expect(immediate.nextDeadline == start.addingTimeInterval(0.5))
    #expect(immediate.state.advance(isBusy: false, manual: false, forceHideImmediately: false, reduceMotion: true,
        now: start.addingTimeInterval(0.5)).state == .hidden)
}

@Test func syncIndicatorLongRunUsesOnlyCompletionGrace() {
    let start = Date(timeIntervalSince1970: 10)
    let visible = SyncActivityState.hidden.advance(isBusy: true, manual: true, forceHideImmediately: false, reduceMotion: false, now: start).state
    let end = start.addingTimeInterval(2)
    let linger = visible.advance(isBusy: false, manual: false, forceHideImmediately: false, reduceMotion: false, now: end)
    #expect(linger.nextDeadline == end.addingTimeInterval(0.5))
    #expect(linger.state.advance(isBusy: false, manual: false, forceHideImmediately: false, reduceMotion: false,
        now: end.addingTimeInterval(0.49)).state.isVisible)
    #expect(linger.state.advance(isBusy: false, manual: false, forceHideImmediately: false, reduceMotion: false,
        now: end.addingTimeInterval(0.5)).state == .fadingOut(since: end.addingTimeInterval(0.5)))
}

@Test func overallSyncProgressIsMonotonicAndPausesByPrecedence() {
    let first = OverallSyncProgress.aggregate([.songs: .syncing(.init(completed: 8, total: 10))],
        runDomains: [.songs], previous: nil, isManualRun: false, isColdOrBulk: false)
    #expect(first.fraction == 0.8)
    let second = OverallSyncProgress.aggregate([.songs: .syncing(.init(completed: 8, total: 10)), .albumArt: .syncing(nil)],
        runDomains: [.songs, .albumArt], previous: first, isManualRun: false, isColdOrBulk: false)
    #expect(second.fraction == 0.8)
    let paused = OverallSyncProgress.aggregate([.songs: .paused(.backoff), .albumArt: .paused(.offline)],
        runDomains: [], previous: second, isManualRun: false, isColdOrBulk: false)
    #expect(paused.phase == .paused(.offline))
}

@Test func syncEnableGuardBlocksOnlyBroadeningStructuredDomains() {
    #expect(SyncEnableGuard.decision(action: .init(domain: .albumArt, enabled: true), connectivity: .offline) == .allow)
    #expect(SyncEnableGuard.decision(action: .init(domain: .selectedProfileScores, enabled: true), connectivity: .offline) == .blockOffline)
    #expect(SyncEnableGuard.decision(action: .init(domain: .selectedProfileScores, enabled: false), connectivity: .offline) == .allow)
    #expect(SyncEnableGuard.decision(action: .init(domain: .topSongLeaderboards, enabled: true, selectedInstrumentsOnly: false), connectivity: .offline) == .blockOffline)
    #expect(SyncEnableGuard.decision(action: .init(domain: .selectedProfileScores, enabled: true), connectivity: .unknown) == .allow)
}

@Test func offlineAvailabilityUsesExactCopyAndPrecedence() {
    let disabled = OfflineSyncAvailability.make(surface: .songLeaderboards, reason: .syncDisabled(.topSongLeaderboards))
    #expect(disabled.title == "Song Leaderboards Unavailable Offline")
    #expect(disabled.summarySentence == "Turn on Top Song Leaderboard Scores in Sync Settings while online to view song leaderboards offline.")
    #expect(disabled.symbolName == "wifi.slash")
    #expect(disabled.showsOpenSettings)
    #expect(disabled.settingsFocusRequest == SyncSettingsFocusRequest(setting: .topSongLeaderboards))
    let excluded = OfflineSyncAvailability.make(surface: .songLeaderboards, reason: .instrumentExcluded(.lead))
    #expect(excluded.showsOpenSettings)
    #expect(excluded.settingsFocusRequest == SyncSettingsFocusRequest(setting: .selectedInstrumentsOnly))
    #expect(SyncSettingsFocusRequest(storedValue: excluded.settingsFocusRequest.storedValue)?.identifier
        == SyncDomainSettings.selectedInstrumentsOnly.identifier)
    #expect(OfflineSyncAvailability.resolve(surface: .songs, connectivity: .online, isDomainEnabled: false, hasCommittedSnapshot: false, excludedInstrument: nil, hasPublicationProvenancePause: false) == nil)
    #expect(OfflineSyncAvailability.resolve(surface: .songs, connectivity: .unknown, isDomainEnabled: true, hasCommittedSnapshot: false, excludedInstrument: nil, hasPublicationProvenancePause: false) == nil)
    #expect(OfflineSyncAvailability.resolve(surface: .songs, connectivity: .offline, isDomainEnabled: true, hasCommittedSnapshot: false, excludedInstrument: nil, hasPublicationProvenancePause: false)?.reason == .notYetSynced(.songs))
    #expect(OfflineSyncAvailability.resolve(surface: .songs, connectivity: .offline, isDomainEnabled: false, hasCommittedSnapshot: true, excludedInstrument: nil, hasPublicationProvenancePause: false) == nil)
    #expect(OfflineSyncAvailability.resolve(surface: .songs, connectivity: .offline, isDomainEnabled: false, hasCommittedSnapshot: false, excludedInstrument: nil, hasPublicationProvenancePause: true) == nil)
}

@Test func structuredDeltasIgnoreBulkCapsButSnapshotsRespectThem() {
    #expect(SyncNetworkPolicy.allows(bytes: 8_000_000, satisfied: true, cellular: true, syncOnCellular: false, lowData: true, lowPower: true))
    #expect(!SyncNetworkPolicy.allows(bytes: 16_000_001, satisfied: true, cellular: true, syncOnCellular: false, lowData: false, lowPower: false))
    #expect(!SyncNetworkPolicy.allows(bytes: 16_000_001, satisfied: true, cellular: false, syncOnCellular: true, lowData: true, lowPower: false))
}

@Test func freshSyncRunDoesNotInheritCompletedFraction() {
    let completed = OverallSyncProgress.aggregate([.songs: .idle(lastCompleted: .now)],
        runDomains: [.songs], previous: .init(phase: .syncing, fraction: 1, activeDomains: [.songs]),
        isManualRun: false, isColdOrBulk: false)
    #expect(completed.phase == .complete)
    let next = OverallSyncProgress.aggregate([.songs: .syncing(nil)],
        runDomains: [.songs], previous: completed, isManualRun: false, isColdOrBulk: false)
    #expect(next.fraction == nil)
    let determinate = OverallSyncProgress.aggregate([.songs: .syncing(.init(completed: 2, total: 10))],
        runDomains: [.songs], previous: completed, isManualRun: false, isColdOrBulk: false)
    #expect(determinate.fraction == 0.2)
}

@Test func syncProgressNeverReturnsToIndeterminateWithinARun() {
    let domains: Set<SyncDomainID> = [.songs, .albumArt]
    let first = OverallSyncProgress.aggregate([.songs: .syncing(.init(completed: 8, total: 10))],
        runDomains: [.songs], previous: nil, isManualRun: false, isColdOrBulk: false)
    let joined = OverallSyncProgress.aggregate([.songs: .syncing(nil), .albumArt: .syncing(nil)],
        runDomains: domains, previous: first, isManualRun: false, isColdOrBulk: false)
    #expect(joined.fraction == 0.8)
    let stillIndeterminate = OverallSyncProgress.aggregate([.songs: .syncing(nil), .albumArt: .syncing(nil)],
        runDomains: domains, previous: joined, isManualRun: false, isColdOrBulk: false)
    #expect(stillIndeterminate.fraction == 0.8)
    let advanced = OverallSyncProgress.aggregate([.songs: .syncing(.init(completed: 10, total: 10)), .albumArt: .syncing(nil)],
        runDomains: domains, previous: stillIndeterminate, isManualRun: false, isColdOrBulk: false)
    #expect(advanced.fraction == 0.8)
    let finished = OverallSyncProgress.aggregate([.songs: .idle(lastCompleted: nil), .albumArt: .syncing(nil)],
        runDomains: domains, previous: advanced, isManualRun: false, isColdOrBulk: false)
    #expect(finished.fraction == 0.8)
    let more = OverallSyncProgress.aggregate([.songs: .idle(lastCompleted: nil), .albumArt: .syncing(.init(completed: 8, total: 10))],
        runDomains: domains, previous: finished, isManualRun: false, isColdOrBulk: false)
    #expect(more.fraction == 0.9)
    let unknownAgain = OverallSyncProgress.aggregate([.songs: .idle(lastCompleted: nil), .albumArt: .syncing(nil)],
        runDomains: domains, previous: more, isManualRun: false, isColdOrBulk: false)
    #expect(unknownAgain.fraction == 0.9)
    let allIndeterminate = OverallSyncProgress.aggregate([.songs: .syncing(nil), .albumArt: .syncing(nil)],
        runDomains: domains, previous: nil, isManualRun: false, isColdOrBulk: false)
    #expect(allIndeterminate.fraction == nil)
}
