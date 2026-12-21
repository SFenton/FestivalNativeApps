import Foundation
#if os(macOS)
import AppKit
#endif
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - What's New gate

@Test func whatsNewDebugModeResolvesFromEnvironment() {
    #expect(WhatsNewDebugMode.resolve(environment: [:]) == .off)
    #expect(WhatsNewDebugMode.resolve(environment: ["FST_DEBUG_WHATS_NEW": "on"]) == .normal)
    #expect(WhatsNewDebugMode.resolve(environment: ["FST_DEBUG_WHATS_NEW": "fresh"]) == .fresh)
    #expect(WhatsNewDebugMode.resolve(environment: ["FST_DEBUG_WHATS_NEW": "force"]) == .force)
    #expect(WhatsNewDebugMode.resolve(environment: ["FST_DEBUG_WHATS_NEW": "bogus"]) == .off)
}

@Test func whatsNewPendingFollowsModeAndSeenState() {
    #expect(!WhatsNewGate.isPending(mode: .off, hasUnseenChangelog: true))
    #expect(WhatsNewGate.isPending(mode: .force, hasUnseenChangelog: false))
    #expect(WhatsNewGate.isPending(mode: .normal, hasUnseenChangelog: true))
    #expect(!WhatsNewGate.isPending(mode: .normal, hasUnseenChangelog: false))
    #expect(WhatsNewGate.isPending(mode: .fresh, hasUnseenChangelog: true))
}

@Test func whatsNewVersionAndTitle() {
    #expect(WhatsNewGate.appVersion(["CFBundleShortVersionString": "2.1"]) == "2.1")
    #expect(WhatsNewGate.appVersion(nil) == "")
    #expect(WhatsNewSheet.title(version: "2.1") == "What's New · 2.1")
    #expect(WhatsNewSheet.title(version: "") == "What's New")
}

/// The What's New sheet shares the first-run "one sheet at a time" slot.
@MainActor
@Test func whatsNewSlotExcludesFirstRunCarousels() {
    let center = FirstRunCenter(debugMode: .normal)
    #expect(center.claim("songs"))
    #expect(!center.claim(WhatsNewGate.slotKey))
    center.release("songs")
    #expect(center.claim(WhatsNewGate.slotKey))
    #expect(!center.claim("songs"))
    center.release(WhatsNewGate.slotKey)
    #expect(center.activeKey == nil)
}

private func launcherDefaults() -> UserDefaults {
    let name = "whats-new-launcher-\(UUID().uuidString)"
    return UserDefaults(suiteName: name)!
}

@MainActor
@Test func whatsNewLauncherPresentsOnceAndPersistsDismissal() {
    let store = ChangelogSeenStore(defaults: launcherDefaults())
    let center = FirstRunCenter(debugMode: .normal)
    let launcher = WhatsNewLauncher(store: store, environment: ["FST_DEBUG_WHATS_NEW": "on"], changelogHash: "abc")
    #expect(launcher.resolveIfNeeded())
    // A carousel holds the slot: wait.
    #expect(center.claim("songs"))
    #expect(!launcher.claim(in: center))
    #expect(launcher.pending)
    center.release("songs")
    #expect(launcher.claim(in: center))
    #expect(!launcher.pending)
    #expect(!launcher.claim(in: center))
    launcher.finish(in: center, version: "3.0")
    #expect(center.activeKey == nil)
    #expect(store.load()?.version == "3.0")
    // Next launch with the real gate: nothing owed.
    let next = WhatsNewLauncher(store: store, environment: ["FST_DEBUG_WHATS_NEW": "on"], changelogHash: "abc")
    #expect(!next.resolveIfNeeded())
    // A newly released version changes the hash: owed again. An empty changelog never is.
    #expect(WhatsNewLauncher(store: store, environment: ["FST_DEBUG_WHATS_NEW": "on"], changelogHash: "def")
        .resolveIfNeeded())
    #expect(!WhatsNewLauncher(
        store: ChangelogSeenStore(defaults: launcherDefaults()),
        environment: ["FST_DEBUG_WHATS_NEW": "on"],
        changelogHash: Changelog.emptyHash
    ).resolveIfNeeded())
}

@MainActor
@Test func whatsNewLauncherFreshResetsOnceAndOffNeverPresents() {
    let store = ChangelogSeenStore(defaults: launcherDefaults())
    store.markSeen(version: "1", hash: "abc")
    let fresh = WhatsNewLauncher(store: store, environment: ["FST_DEBUG_WHATS_NEW": "fresh"], changelogHash: "abc")
    #expect(fresh.resolveIfNeeded())
    #expect(fresh.resolved)
    store.markSeen(version: "1")
    #expect(fresh.resolveIfNeeded())  // resolved once; stays pending until claimed
    let off = WhatsNewLauncher(store: ChangelogSeenStore(defaults: launcherDefaults()), environment: [:])
    #expect(!off.resolveIfNeeded())
    #expect(!off.claim(in: FirstRunCenter(debugMode: .normal)))
}

// MARK: - First Run Guides order

@MainActor
@Test func firstRunGuidesFollowWebOrderAndLabels() {
    #expect(FirstRunSettingsSection.settingsOrder.map(FirstRunSettingsSection.rowLabel) == [
        "Songs", "Song Info", "Statistics", "Suggestions", "Score History",
        "Leaderboards", "Compete", "Rivals", "Item Shop",
    ])
    #expect(Set(FirstRunSettingsSection.settingsOrder) == Set(FirstRunPageKey.allCases))
}

// MARK: - Service Info rows

private func info(_ json: String) throws -> ServiceInfo {
    try JSONDecoder().decode(ServiceInfo.self, from: Data(json.utf8))
}

private let utc = TimeZone(identifier: "UTC")!
private let enUS = Locale(identifier: "en_US")

func serviceInfoUpdatingSnapshot() throws -> SettingsServiceInfoModel.Phase {
    let body = try info("""
    {"contractVersion":2,"lastCompletedUpdate":{"publishedAt":"2026-01-01T12:00:00Z"},
     "currentUpdate":{"status":"updating","scrapeId":3,"startedAt":"2026-01-01T13:00:00Z",
      "phase":"Scraping","subOperation":"fetching_leaderboards","operationId":"op",
      "phaseId":"scrape.leaderboards","subphaseId":"fetching_leaderboards",
      "subphaseProgress":{"schemaVersion":1,"id":"fetching_leaderboards","epoch":0,"sequence":4,
        "kind":"exact","unitsKind":"leaderboards","unitsCompleted":420,"unitsTotal":1000,
        "unitsTotalFinal":true,"percent":42}},
     "workerStatus":{"status":"online"},"nextScheduledUpdateAt":null}
    """)
    let display = ServiceProgressReducer.reduce(nil, body).display
    return .loaded(ServiceInfoSnapshot(info: body, freezeReasonHeader: "scrape"), display)
}

func serviceInfoIdleSnapshot() throws -> SettingsServiceInfoModel.Phase {
    let body = try info("""
    {"lastCompletedUpdate":{"publishedAt":"2026-01-01T12:00:00Z"},
     "currentUpdate":{"status":"idle","startedAt":null,"phase":null,"subOperation":null},
     "workerStatus":{"status":"online"},"nextScheduledUpdateAt":null}
    """)
    return .loaded(ServiceInfoSnapshot(info: body, freezeReasonHeader: nil), .empty)
}

@Test func serviceInfoRowsForLoadingAndFailure() {
    let loading = ServiceInfoRows.make(.loading)
    #expect(loading.processState == .loading)
    #expect(loading.phaseTitle == nil)
    #expect(loading.barPercent == nil)
    #expect(loading.lastPublished == nil)
    let failed = ServiceInfoRows.make(.failed)
    #expect(failed.processState == .stopped)
    #expect(failed.stateDescription == "Failed to load")
    #expect(failed.lastPublished == nil)
}

@Test func serviceInfoRowsForIdle() throws {
    let rows = ServiceInfoRows.make(try serviceInfoIdleSnapshot(), timeZone: utc, locale: enUS)
    #expect(rows.processState == .idle)
    #expect(rows.stateDescription == "Waiting for the Next Update")
    #expect(rows.phaseTitle == nil)
    #expect(rows.barPercent == nil)
    #expect(rows.progressText == nil)
    #expect(rows.freezeNotice == nil)
    #expect(rows.lastPublished?.contains("Jan 1, 2026") == true)
    #expect(rows.attemptText == nil)
}

@Test func serviceInfoRowsForUpdatingWithExactProgress() throws {
    let rows = ServiceInfoRows.make(try serviceInfoUpdatingSnapshot(), timeZone: utc, locale: enUS)
    #expect(rows.processState == .updating)
    #expect(rows.stateDescription == "Scraping Leaderboard Scores")
    #expect(rows.phaseTitle == "Scraping Leaderboard Scores · Fetching Leaderboards")
    #expect(rows.barPercent == .some(42))
    #expect(rows.progressText == "42.0%")
    #expect(rows.unitsText == "420 of 1,000 leaderboards completed")
    #expect(rows.freezeNotice?.contains("new scores") == true)
    #expect(rows.attemptText == nil)
}

func serviceInfoDiscoverySnapshot() throws -> SettingsServiceInfoModel.Phase {
    let body = try info("""
    {"contractVersion":2,"lastCompletedUpdate":{"publishedAt":"2026-01-01T12:00:00Z"},
     "currentUpdate":{"status":"updating","scrapeId":3,"startedAt":"2026-01-01T13:00:00Z",
      "phase":"Post","subOperation":null,"operationId":"op",
      "phaseId":"post.registered_player_band_discovery","subphaseId":null,"phaseOrdinal":5,
      "phaseAttempt":1,"unitsKind":"accounts","unitsCompleted":1240,"unitsTotal":5000,
      "unitsTotalFinal":true,"phasePercent":24.8,
      "attemptProgress":{"schemaVersion":1,"attemptedThisPass":1310,"retryableUnavailableThisPass":70}},
     "workerStatus":{"status":"online"},"nextScheduledUpdateAt":null}
    """)
    let display = ServiceProgressReducer.reduce(nil, body).display
    return .loaded(ServiceInfoSnapshot(info: body, freezeReasonHeader: nil), display)
}

@Test func serviceInfoRowsShowDiscoveryAttemptsUnderTheBar() throws {
    let rows = ServiceInfoRows.make(try serviceInfoDiscoverySnapshot(), timeZone: utc, locale: enUS)
    #expect(rows.phaseTitle == "Registered Player Band Discovery")
    #expect(rows.barPercent == .some(24.8))
    #expect(rows.attemptText
        == "1,310 attempted this pass · 70 temporarily unavailable · 1,240 of 5,000 completed")
}

@Test func serviceInfoRowsForIndeterminateAndNotApplicableBars() throws {
    let indeterminate = try info("""
    {"lastCompletedUpdate":null,"currentUpdate":{"status":"updating","startedAt":null,"phase":"Scraping",
     "subOperation":null,"phaseId":"scrape.leaderboards","subphaseId":"deep_scraping"},
     "workerStatus":{"status":"online"},"nextScheduledUpdateAt":null}
    """)
    let rows = ServiceInfoRows.make(.loaded(
        ServiceInfoSnapshot(info: indeterminate, freezeReasonHeader: nil),
        ServiceProgressReducer.reduce(nil, indeterminate).display
    ))
    #expect(rows.barPercent == .some(nil))
    #expect(rows.progressText == ServiceInfoText.progressIndeterminate)
    #expect(rows.lastPublished == ServiceInfoText.publicationUnavailable)

    let notApplicable = try info("""
    {"lastCompletedUpdate":null,"currentUpdate":{"status":"updating","startedAt":null,"phase":null,
     "subOperation":null,"phaseId":"publication.commit","subphaseId":"x",
     "subphaseProgress":{"schemaVersion":1,"id":"x","epoch":0,"sequence":1,"kind":"not_applicable",
       "unitsTotalFinal":false}},"workerStatus":{"status":"online"},"nextScheduledUpdateAt":null}
    """)
    let naRows = ServiceInfoRows.make(.loaded(
        ServiceInfoSnapshot(info: notApplicable, freezeReasonHeader: nil),
        ServiceProgressReducer.reduce(nil, notApplicable).display
    ))
    #expect(naRows.phaseTitle?.hasPrefix("Publishing Leaderboard Update") == true)
    #expect(naRows.barPercent == nil)
}

/// Only an unknown total sweeps, and system or in-app Reduce Motion (passed combined), an
/// inactive scene or hidden window, or the UI-test still override holds the track empty
/// (issue #399, load-transition R6, #556).
@Test func serviceProgressBarSweepsOnlyForUnknownTotalsWithMotion() {
    #expect(ServiceProgressBar.sweeps(percent: nil, reduceMotion: false, sceneActive: true, still: false))
    #expect(!ServiceProgressBar.sweeps(percent: nil, reduceMotion: true, sceneActive: true, still: false))
    #expect(!ServiceProgressBar.sweeps(percent: nil, reduceMotion: false, sceneActive: false, still: false))
    #expect(!ServiceProgressBar.sweeps(percent: nil, reduceMotion: false, sceneActive: true, still: true))
    #expect(!ServiceProgressBar.sweeps(percent: 42, reduceMotion: false, sceneActive: true, still: false))
}

/// The indeterminate segment plays the web keyframes (`translateX(-110%) → 165% → 300%` of
/// a 38 % segment, `ease-in-out` per half, 1.25 s, infinite) on the render server, phased on
/// the shared wall clock so re-adding it after a re-host resumes mid-sweep (issue #556).
@Test func serviceProgressSweepAnimationFollowsTheWebKeyframes() throws {
    let width: CGFloat = 300
    let segment = width * 0.38
    let date = Date(timeIntervalSinceReferenceDate: 1000.5)
    let animation = ServiceProgressSweep.animation(trackWidth: width, mediaTime: 50, date: date)
    #expect(animation.keyPath == "transform.translation.x")
    let values = try #require(animation.values as? [NSNumber]).map(\.doubleValue)
    #expect(values.count == 3)
    for (value, expected) in zip(values, [-1.1 * segment, 1.65 * segment, 3.0 * segment]) {
        #expect(abs(value - Double(expected)) < 1e-9)
    }
    #expect(values[0] + Double(segment) <= 0, "starts fully left of the track")
    #expect(values[2] >= Double(width), "ends fully right of the track")
    #expect(animation.keyTimes?.map(\.doubleValue) == [0, 0.5, 1])
    let timing = try #require(animation.timingFunctions)
    #expect(timing.count == 2)
    for function in timing {
        var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
        function.getControlPoint(at: 1, values: &c1)
        function.getControlPoint(at: 2, values: &c2)
        #expect(c1 == [0.42, 0] && c2 == [0.58, 1], "not CSS ease-in-out: \(c1) \(c2)")
    }
    #expect(animation.duration == 1.25)
    #expect(animation.repeatCount == .infinity)
    #expect(!animation.isRemovedOnCompletion)
    // 1000.5 s is 0.5 s into a 1.25 s cycle (800 whole cycles), so it began 0.5 s ago.
    #expect(abs(animation.beginTime - 49.5) < 1e-9)
    #expect(ServiceProgressSweep.restingOffset(trackWidth: width) == -1.1 * segment)
}

// MARK: - Service Info model

private struct Boom: Error {}

@MainActor
@Test func serviceInfoModelAppliesReadsAndFailures() throws {
    let model = SettingsServiceInfoModel()
    #expect(model.phase == .loading)
    guard case let .loaded(snapshot, _) = try serviceInfoUpdatingSnapshot() else {
        Issue.record("fixture")
        return
    }
    model.apply(.success(snapshot))
    guard case let .loaded(_, display) = model.phase else {
        Issue.record("expected loaded")
        return
    }
    #expect(display.barProgress?.percent == 42)
    model.apply(.failure(Boom()))
    #expect(model.phase == .failed)
}

@MainActor
@Test func serviceInfoModelPollStopsOnCancellation() async throws {
    let model = SettingsServiceInfoModel()
    guard case let .loaded(snapshot, _) = try serviceInfoIdleSnapshot() else { return }
    let task = Task { await model.poll { snapshot } }
    for _ in 0..<50 where model.phase == .loading {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(model.phase != .loading)
    task.cancel()
    await task.value

    let failing = SettingsServiceInfoModel()
    let failTask = Task { await failing.poll { throw Boom() } }
    for _ in 0..<50 where failing.phase == .loading {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(failing.phase == .failed)
    failTask.cancel()
    await failTask.value

    let cancelled = SettingsServiceInfoModel()
    await cancelled.poll { throw CancellationError() }
    #expect(cancelled.phase == .loading)
    await cancelled.poll { throw URLError(.cancelled) }
    #expect(cancelled.phase == .loading)
}

// MARK: - Hosted renders

#if os(macOS)
@Test func firstRunStarsUseWebArtwork() {
    #expect(StarRating.assetName(gold: true) == "star_gold")
    #expect(StarRating.assetName(gold: false) == "star_white")
}

/// Two headed entries, the most the sheet lays out (``ReleaseNotes`` itself has one, unheaded).
private let sampleWhatsNewEntries = [
    ChangelogEntry(heading: "Version 2610.01.02", sections: [
        ChangelogSection(title: "Songs", items: ["Rows load faster."]),
        ChangelogSection(title: "Rivals", items: ["Rivals refresh correctly."]),
        ChangelogSection(title: "Other", items: ["Fixed a crash."]),
    ]),
    ChangelogEntry(heading: "Version 2610.01.01", sections: [
        ChangelogSection(title: "", items: ["The first release of Festival Score Tracker for iPhone."]),
    ]),
]


/// `/duo` M1: on the iPhone Duo vertical bar the sheet keeps only its Close (in the
/// sheet's side bar); the custom Dismiss bar is dropped. Rendered at the folded size.

/// Without explicit entries the sheet lists the hardcoded ``ReleaseNotes`` (owner,
/// 2026-12-07) at once: no channel detection and no pending spinner.



@Test func settingsChoiceAccessibilityValueSpeaksSelectionAndState() {
    #expect(SettingsChoiceAccessibility.value(selected: "Image", isExpanded: false) == "Image, Collapsed")
    #expect(SettingsChoiceAccessibility.value(selected: "Text", isExpanded: true) == "Text, Expanded")
}

#endif
