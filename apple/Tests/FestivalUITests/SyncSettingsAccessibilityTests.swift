import Testing
import Observation
import FestivalCore
@testable import FestivalUI

@MainActor
@Test func syncHeaderUsesPersistentFootprintAndStatusActionIdentifiers() {
    #expect(FestivalArcMetrics.navHeader.diameter == 16)
    #expect(FestivalArcMetrics.navHeader.lineWidth == 2)
    let action = StatusAction.custom(title: "Open Sync Settings", identifier: OfflineSyncAccessibility.settings, handler: {})
    #expect(action.title == "Open Sync Settings")
    #expect(action.identifier == "fst.offline-unavailable.open-sync-settings")
    #expect(StatusAction.none.handler == nil)
}

@MainActor
@Test func syncSettingsStatusArcPredicateIsSyncingAndOnline() {
    // The shared rule behind both Settings-row implementations (owner decision
    // 2026-12-23, R46): the download arc shows only for an active run while online.
    let syncing = OverallSyncProgress(phase: .syncing)
    #expect(SyncSettingsProgress.showsSyncingArc(syncing, connectivity: .online))
    #expect(SyncSettingsProgress.showsSyncingArc(syncing, connectivity: .unknown))
    #expect(!SyncSettingsProgress.showsSyncingArc(syncing, connectivity: .offline))
    for phase in [OverallSyncProgress.Phase.idle, .paused(.itemsUnavailable), .failed, .complete] {
        #expect(!SyncSettingsProgress.showsSyncingArc(
            OverallSyncProgress(phase: phase), connectivity: .online
        ))
        #expect(!SyncSettingsProgress.showsSyncingArc(
            OverallSyncProgress(phase: phase), connectivity: .offline
        ))
    }
}

@MainActor
@Test func offlineStatusUsesCanonicalAccessibilityAndInlineCopy() {
    let availability = OfflineSyncAvailability.make(surface: .songs, reason: .notYetSynced(.songs))
    #expect(availability.symbolName == "wifi.slash")
    #expect(!availability.showsOpenSettings)
    #expect(OfflineSyncAccessibility.title == "fst.offline-unavailable.title")
    #expect(OfflineSyncAccessibility.message == "fst.offline-unavailable.message")
}

@MainActor
@Test func compactCountAndDomainUnitsFormatManageStorageRows() {
    #expect(SyncStorageModel.compactCount(0) == "0")
    #expect(SyncStorageModel.compactCount(463) == "463")
    #expect(SyncStorageModel.compactCount(999) == "999")
    #expect(SyncStorageModel.compactCount(1_000) == "1k")
    #expect(SyncStorageModel.compactCount(3_485) == "3.5k")
    #expect(SyncStorageModel.compactCount(100_400) == "100.4k")
    #expect(SyncStorageModel.compactCount(999_949) == "999.9k")
    #expect(SyncStorageModel.compactCount(999_950) == "1 million")
    #expect(SyncStorageModel.compactCount(1_100_000) == "1.1 million")
    #expect(SyncStorageModel.compactCount(2_639_800) == "2.6 million")
    #expect(SyncStorageModel.compactCount(1_000_000_000) == "1 billion")

    #expect(SyncStorageModel.itemCountText(.albumArt, 0) == nil)
    #expect(SyncStorageModel.itemCountText(.albumArt, 1) == "1 cover")
    #expect(SyncStorageModel.itemCountText(.albumArt, 793) == "793 covers")
    #expect(SyncStorageModel.itemCountText(.songs, 1) == "1 song")
    #expect(SyncStorageModel.itemCountText(.songs, 1_240) == "1.2k songs")
    #expect(SyncStorageModel.itemCountText(.selectedProfileScores, 3_485) == "3.5k selected profile scores")
    #expect(SyncStorageModel.itemCountText(.selectedProfileRivals, 463) == "463 rivals")
    #expect(SyncStorageModel.itemCountText(.topSongLeaderboards, 2_639_800) == "2.6 million top song leaderboard scores")
    #expect(SyncStorageModel.itemCountText(.topGlobalLeaderboards, 1_972_106) == "2 million top global leaderboard scores")
    #expect(SyncStorageModel.itemCountText(.offlineSuggestions, 5) == nil)
    #expect(!SyncDomainID.offlineSuggestions.ownsStorage)
}

#if os(macOS)
import AppKit
import Observation
import QuartzCore
import SwiftUI

@Observable
@MainActor
private final class MacSyncIndicatorModel {
    var mode: SyncHeaderIndicatorMode = .hidden
    var visible: Bool {
        get { mode == .syncing }
        set { mode = newValue ? .syncing : .hidden }
    }
    var hidesImmediately = false
}

private struct MacSyncIndicatorHarness: View {
    let model: MacSyncIndicatorModel

    var body: some View {
        FestivalNavSyncIndicator(mode: model.mode, hidesImmediately: model.hidesImmediately)
            .background(Color.black)
    }
}

private func maxLuminance(in image: CGImage) -> UInt8 {
    let width = image.width
    let height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    guard let context = CGContext(
        data: &bytes,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return 0 }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    var peak: UInt8 = 0
    for i in stride(from: 0, to: bytes.count, by: 4) {
        peak = max(peak, max(bytes[i], max(bytes[i + 1], bytes[i + 2])))
    }
    return peak
}

private func hasActiveAnimation(in layer: CALayer?) -> Bool {
    guard let layer else { return false }
    if let keys = layer.animationKeys(), !keys.isEmpty { return true }
    return layer.sublayers?.contains(where: { hasActiveAnimation(in: $0) }) ?? false
}

@Suite(.serialized)
@MainActor
struct MacSyncSettingsAccessibilityTests {
@Test func macSyncIndicatorForcedHideInterruptsRunningFadeAndPreservesSlot() async throws {
    let model = MacSyncIndicatorModel()
    let size = CGSize(width: 24, height: 24)
    let host = nativeHostedView(MacSyncIndicatorHarness(model: model), size: size)
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }

    model.visible = true
    // The arc fades in, so wait until it is lit, not only named.
    try await nativeHostedSettle(host) {
        nativeHostedAccessibilityElement("fst.shell.sync-activity", in: host) != nil
            && ((try? maxLuminance(in: nativeHostedImage(host))) ?? 0) > 80
    }

    // Begin the 300 ms animated fade-out, then interrupt it with a forced immediate hide.
    model.hidesImmediately = false
    model.visible = false
    try await Task.sleep(for: .milliseconds(30))
    host.layoutSubtreeIfNeeded()
    host.displayIfNeeded()
    let midFadePeak = maxLuminance(in: try nativeHostedImage(host))
    #expect(hasActiveAnimation(in: host.layer) || midFadePeak > 0)

    model.hidesImmediately = true
    // Counted in 10 ms turns, not wall-clock time: a fade left running needs about 27 of them,
    // and a busy machine only makes each turn longer.
    var turns = 0
    repeat {
        turns += 1
        try await Task.sleep(for: .milliseconds(10))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
    } while maxLuminance(in: try nativeHostedImage(host)) > 0 && turns < 100
    #expect(turns <= 8, "the forced hide waited for the fade")
    #expect(nativeHostedAccessibilityElement("fst.shell.sync-activity", in: host) == nil)
    #expect(host.fittingSize == size)
}

@MainActor
@Test func macSyncIndicatorShowsOfflineCloudWithOfflineAccessibilityLabel() async throws {
    let model = MacSyncIndicatorModel()
    model.mode = .offline
    let size = CGSize(width: 24, height: 24)
    let host = nativeHostedView(MacSyncIndicatorHarness(model: model), size: size)
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }

    try await nativeHostedSettle(host) {
        nativeHostedAccessibilityElement("fst.shell.sync-activity", in: host) != nil
    }
    let nodes = macAccessibilityTree(host)
    let indicator = try #require(nodes.first { $0.identifier == "fst.shell.sync-activity" })
    #expect(indicator.spokenName == "Offline")
    #expect(maxLuminance(in: try nativeHostedImage(host)) > 80)
    #expect(host.fittingSize == size)

    model.hidesImmediately = true
    model.mode = .hidden
    let hidden = try await nativeHostedSettle(
        host, timeout: .milliseconds(250), animationGrace: .milliseconds(25)
    ) {
        nativeHostedAccessibilityElement("fst.shell.sync-activity", in: host) == nil
    }
    #expect(maxLuminance(in: hidden) == 0)
    #expect(host.fittingSize == size)
}

@MainActor
@Test func macSyncClearErrorIsVisibleStaticTextUntilSubsequentSuccess() async throws {
    let message = "Couldn’t clear all synced data. Try again."
    let view = SyncSettingsClearError(message: message)
    let host = nativeHostedView(view, size: CGSize(width: 420, height: 70))
    let window = nativeHostedWindow(host, size: CGSize(width: 420, height: 70))
    defer { window.orderOut(nil) }
    try await nativeHostedSettle(host) {
        nativeHostedAccessibilityElement("fst.settings.sync.clear-error", in: host) != nil
    }
    let nodes = macAccessibilityTree(host)
    let error = try #require(nodes.first { $0.identifier == "fst.settings.sync.clear-error" })
    #expect(error.spokenName == message)
    #expect(error.role == "AXStaticText" || error.role == "AXUnknown")
    #expect(SyncSettingsClearError(message: nil).message == nil)
}

@MainActor
@Test func macSyncDownloadArcCompositeIsLitAndHiddenFromAccessibility() async throws {
    let size = CGSize(width: 24, height: 24)
    let host = nativeHostedView(FestivalSyncDownloadArc(), size: size)
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }
    // The standard small arc plus the decorative glyph draw white ink in the slot.
    let lit = try await nativeHostedSettle(host, animationGrace: .milliseconds(100)) {
        (try? maxLuminance(in: nativeHostedImage(host))) ?? 0 > 80
    }
    #expect(maxLuminance(in: lit) > 80)
    // Strictly decorative: no busy-indicator carrier and no glyph element of its own
    // (an unhidden SF Symbol image would surface one).
    let nodes = macAccessibilityTree(host)
    #expect(nodes.first { $0.identifier == "fst.shell.sync-activity" } == nil)
    #expect(nodes.allSatisfy { !$0.spokenName.lowercased().contains("arrow") })
}

@MainActor
@Test func macSyncSettingsStatusRowShowsDownloadArcOnlyWhileSyncing() async throws {
    let connectivity = SyncRowTestConnectivity(.online)
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource }, syncConnectivity: connectivity)
    let size = CGSize(width: 520, height: 760)
    let host = nativeHostedView(UnifiedSyncSettings(session: session), size: size)
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }

    func overviewNode() -> MacAXNode? {
        macAccessibilityTree(host).first { $0.identifier == "fst.settings.sync.overview" }
    }
    // Idle: one static-text row reading "Up to Date", exactly as before the arc.
    try await nativeHostedSettle(host) { overviewNode() != nil }
    let idle = try #require(overviewNode())
    #expect(idle.value == "Up to Date")
    #expect(idle.role == "AXStaticText" || idle.role == "AXUnknown")

    // Syncing while online: the shared predicate swaps the value to "Syncing…" with the
    // decorative arc; the row's identifier, static-text role and spoken-value contract hold.
    let engine = SyncRowTestEngine(.selectedProfileScores)
    session.syncActivity.register(engine)
    engine.activity = .syncing(nil)
    session.syncActivity.register(engine)
    try await nativeHostedSettle(host, animationGrace: .milliseconds(150)) {
        overviewNode()?.value.contains("Syncing") == true
    }
    let syncing = try #require(overviewNode())
    #expect(syncing.identifier == "fst.settings.sync.overview")
    #expect(syncing.role == "AXStaticText" || syncing.role == "AXUnknown")
    #expect(syncing.value == "Syncing…, Selected Player & Band Scores")
    // The arc adds no accessibility element of its own.
    #expect(!macAccessibilityTree(host).contains { $0.spokenName.lowercased().contains("arrow") })

    // Offline forces the text-only state even mid-sync.
    connectivity.state = .offline
    session.syncActivity.refreshConnectivity()
    try await nativeHostedSettle(host, animationGrace: .milliseconds(150)) {
        overviewNode()?.value.hasPrefix("Offline") == true
    }
    #expect(overviewNode()?.value == "Offline, Waiting for network connection.")
}
}
#endif

#if os(iOS)
import UIKit
import QuartzCore
@MainActor
@Test func ukSyncIndicatorReservesSlotAndOnlyExposesActiveArc() throws {
    let indicator = UKSyncActivityIndicator()
    #expect(indicator.alpha == 0)
    #expect(!indicator.isUserInteractionEnabled)
    let composite = try #require(indicator.subviews.compactMap { $0 as? UKSyncDownloadArcView }.first)
    indicator.setVisible(true, animated: false)
    #expect(indicator.alpha == 1)
    #expect(composite.activityIndicator?.isAccessibilityElement == true)
    #expect(composite.activityIndicator?.accessibilityLabel == "Syncing")
    // The download glyph is strictly decorative: never its own accessibility element.
    #expect(composite.subviews.compactMap { $0 as? UIImageView }.allSatisfy { !$0.isAccessibilityElement })
    indicator.setVisible(false, animated: false)
    #expect(indicator.alpha == 0)
    #expect(!indicator.isHidden)
    #expect(composite.activityIndicator?.isAccessibilityElement == false)

    indicator.setMode(.offline, animated: false)
    #expect(indicator.alpha == 1)
    #expect(!indicator.isHidden)
    let offlineView = indicator.subviews.first(where: { $0.accessibilityLabel == "Offline" })
    #expect(offlineView?.isAccessibilityElement == true)
    #expect(offlineView?.accessibilityIdentifier == "fst.shell.sync-activity")
    #expect(offlineView?.isHidden == false)
    indicator.setMode(.hidden, animated: false)
    #expect(indicator.alpha == 0)
    #expect(offlineView?.isAccessibilityElement == false)
}

@MainActor
@Test func ukInlineOfflineStatusSpeaksTitleAndActionableMessageWithoutCTA() {
    let availability = OfflineSyncAvailability.make(surface: .songs, reason: .notYetSynced(.songs))
    let status = UKServiceStatusInlineView(.offline, scope: "sync-settings-inline-a11y", showsRetryButton: false,
        fallbackTitle: availability.title, retry: {}, action: StatusAction.none, message: availability.summarySentence,
        systemImage: availability.symbolName, titleIdentifier: OfflineSyncAccessibility.title,
        messageIdentifier: OfflineSyncAccessibility.message)
    #expect(status.isAccessibilityElement)
    #expect(status.accessibilityTraits.contains(.staticText))
    #expect(status.accessibilityLabel == "\(availability.title). \(availability.summarySentence)")
}

@MainActor
@Test func ukSyncIndicatorForcedHidesCommitOpacityWithoutWaitingForFade() throws {
    let indicator = UKSyncActivityIndicator()
    let composite = try #require(indicator.subviews.compactMap { $0 as? UKSyncDownloadArcView }.first)
    indicator.setVisible(true, animated: false)
    #expect(indicator.alpha == 1)
    indicator.setVisible(false, animated: false)
    #expect(indicator.alpha == 0)
    #expect(!indicator.isHidden)
    #expect(composite.activityIndicator?.isAccessibilityElement == false)
}

@MainActor
@Test func ukSyncIndicatorForcedHideInterruptsRunningFadeAndInvalidatesCompletion() async throws {
    let indicator = UKSyncActivityIndicator()
    let composite = try #require(indicator.subviews.compactMap { $0 as? UKSyncDownloadArcView }.first)
    indicator.setVisible(true, animated: false)
    indicator.setVisible(false, animated: true)
    let animation = CABasicAnimation(keyPath: "opacity")
    animation.fromValue = 1
    animation.toValue = 0
    animation.duration = 10
    indicator.layer.add(animation, forKey: "test-running-fade")
    indicator.setVisible(false, animated: false)
    #expect(indicator.layer.animationKeys()?.isEmpty ?? true)
    #expect(indicator.alpha == 0)
    #expect(!indicator.isHidden)
    try await Task.sleep(for: .milliseconds(400))
    #expect(indicator.alpha == 0)
    #expect(!indicator.isHidden)
    #expect(composite.activityIndicator?.isAccessibilityElement == false)
    indicator.setVisible(true, animated: false)
    #expect(!indicator.isHidden)
    #expect(indicator.alpha == 1)
}

@MainActor
@Test func ukZeroByteStorageKeepsPerDomainAndClearAllActionsEnabled() {
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let artwork = UKSettingsToggleRow(title: "Album Art Sync", key: "fst.settings.syncEnabled",
        default: true, identifier: "fst.settings.sync")
    let unified = UKUnifiedSyncSettings(session: session, presenter: UIViewController(), artwork: artwork)
    let artworkRows = UKArtworkCacheSettingsRows(session: session)
    session.syncStorage.publishNow(.init(bytes: 0, count: 1, generation: 1))
    for domain in SyncDomainID.allCases where domain != .albumArt {
        session.syncStorage.publish(domain, bytes: 0, itemCount: 1, generation: session.syncStorage.nextGeneration())
    }
    unified.sync()
    artworkRows.sync()
    #expect(artworkRows.storageRow.clearButton.isEnabled)
    for row in unified.storage where row.domain != .songs && row.domain != .albumArt {
        #expect(row.clearButton.isEnabled)
        #expect(!row.clearButton.accessibilityTraits.contains(.notEnabled))
    }
    #expect(SyncStorageModel.canClearAll(isClearing: session.isClearingSyncedData))
}

@MainActor
@Test func ukUnifiedSettingsInitializesAndExposesIndeterminateProgress() {
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let artwork = UKSettingsToggleRow(title: "Album Art Sync", key: "fst.settings.syncEnabled",
        default: true, identifier: "fst.settings.sync")
    let settings = UKUnifiedSyncSettings(session: session, presenter: UIViewController(), artwork: artwork)
    #expect(settings.progress.accessibilityIdentifier == "fst.settings.sync.progress")
    #expect(settings.now.accessibilityIdentifier == "fst.settings.sync.now")
    #expect(settings.storage.count == SyncDomainID.allCases.filter(\.ownsStorage).count)
    #expect(!settings.storage.contains { $0.domain == .offlineSuggestions })
    func containsIdentifier(_ id: String, in view: UIView) -> Bool {
        if view.accessibilityIdentifier == id { return true }
        return view.subviews.contains { containsIdentifier(id, in: $0) }
    }
    #expect(containsIdentifier("fst.settings.sync.area.offlineSuggestions", in: settings.areas))
    if let rivalsRow = settings.storage.first(where: { $0.domain == .selectedProfileRivals }) {
        #expect(rivalsRow.clearButton.largeContentTitle == "Clear Selected Profile Rivals")
    }
    let indicator = UKSyncActivityIndicator()
    #expect(indicator.intrinsicContentSize == CGSize(width: 24, height: 24))
}

/// Waits for the status row's arc fade-out to finish and collapse its slot.
@MainActor
private func waitForOverviewArcCollapse(_ arc: UKSyncDownloadArcView) async throws {
    let deadline = Date().addingTimeInterval(1.5)
    while !arc.isHidden && Date() < deadline {
        try await Task.sleep(for: .milliseconds(25))
    }
    #expect(arc.isHidden)
}

@MainActor
@Test func ukSyncSettingsStatusRowShowsDownloadArcOnlyWhileSyncing() async throws {
    let connectivity = SyncRowTestConnectivity(.online)
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource }, syncConnectivity: connectivity)
    let artwork = UKSettingsToggleRow(title: "Album Art Sync", key: "fst.settings.syncEnabled",
        default: true, identifier: "fst.settings.sync")
    let settings = UKUnifiedSyncSettings(session: session, presenter: UIViewController(), artwork: artwork)
    let overview = settings.overview
    // The row stays one static-text element; its identifier and spoken value never change.
    #expect(overview.isAccessibilityElement)
    #expect(overview.accessibilityTraits.contains(.staticText))
    #expect(overview.accessibilityIdentifier == "fst.settings.sync.overview")
    #expect(overview.accessibilityValue == "Up to Date")
    let stack = try #require(overview.subviews.compactMap { $0 as? UIStackView }.first)
    let arc = try #require(stack.arrangedSubviews.compactMap { $0 as? UKSyncDownloadArcView }.first)
    let statusLabel = try #require(stack.arrangedSubviews.compactMap { $0 as? UILabel }.first)
    #expect(stack.spacing == 8)
    #expect(stack.alignment == .center)
    // The composite is decorative: hidden from accessibility, no element of its own.
    #expect(arc.accessibilityElementsHidden)
    #expect(!arc.isAccessibilityElement)
    // Idle: no arc, text-only value as before.
    #expect(arc.isHidden)
    #expect(statusLabel.text == "Up to Date")

    // Syncing while online: the download arc appears beside "Syncing…".
    let engine = SyncRowTestEngine(.selectedProfileScores)
    session.syncActivity.register(engine)
    engine.activity = .syncing(nil)
    session.syncActivity.register(engine)
    settings.sync()
    #expect(!arc.isHidden)
    #expect(statusLabel.text == "Syncing…")
    #expect(overview.accessibilityValue == "Syncing…")
    #expect(overview.accessibilityIdentifier == "fst.settings.sync.overview")

    // Offline forces the text-only "Offline" state even mid-sync. The fade-out runs
    // first and the row collapses the slot only once it finishes (owner regression
    // 2026-12-24: the arc used to vanish instantly).
    connectivity.state = .offline
    session.syncActivity.refreshConnectivity()
    settings.sync()
    #expect(!arc.isHidden)
    #expect(arc.alpha == 0)
    #expect(arc.layer.animationKeys()?.contains("opacity") == true)
    try await waitForOverviewArcCollapse(arc)
    #expect(statusLabel.text == "Offline")
    #expect(overview.accessibilityValue == "Offline")

    // Back online mid-sync: the arc returns.
    connectivity.state = .online
    session.syncActivity.refreshConnectivity()
    settings.sync()
    #expect(!arc.isHidden)
    #expect(statusLabel.text == "Syncing…")

    // Completion, paused and failed states never show the arc.
    engine.activity = .idle(lastCompleted: Date())
    session.syncActivity.register(engine)
    settings.sync()
    #expect(!arc.isHidden)
    try await waitForOverviewArcCollapse(arc)
    #expect(statusLabel.text == "Up to Date")

    engine.activity = .paused(.itemsUnavailable)
    session.syncActivity.register(engine)
    settings.sync()
    #expect(arc.isHidden)
    #expect(statusLabel.text == "Sync Incomplete")

    engine.activity = .failed
    session.syncActivity.register(engine)
    settings.sync()
    #expect(arc.isHidden)
    #expect(statusLabel.text == "Sync Failed")

    // Reduce Motion applies the show and hide states directly, without fades.
    UserDefaults.standard.set(true, forKey: "fst.accessibility.reduceMotion")
    engine.activity = .syncing(nil)
    session.syncActivity.register(engine)
    settings.sync()
    #expect(!arc.isHidden)
    #expect(arc.alpha == 1)
    engine.activity = .failed
    session.syncActivity.register(engine)
    settings.sync()
    #expect(arc.isHidden)
    #expect(arc.alpha == 0)
    UserDefaults.standard.removeObject(forKey: "fst.accessibility.reduceMotion")
}

@MainActor
@Test func ukSyncIndicatorFadesOutWithSharedFadeContract() async throws {
    let indicator = UKSyncActivityIndicator()
    indicator.setVisible(true, animated: false)
    #expect(indicator.alpha == 1)
    indicator.setMode(.hidden, animated: true)
    // Owner regression 2026-12-24: hiding fades the slot over the shared fade-out
    // duration instead of vanishing instantly.
    #expect(indicator.layer.animationKeys()?.contains("opacity") == true)
    // Reduce Motion keeps the established direct-apply contract.
    UserDefaults.standard.set(true, forKey: "fst.accessibility.reduceMotion")
    indicator.setMode(.syncing, animated: false)
    indicator.setMode(.hidden, animated: true)
    #expect(indicator.alpha == 0)
    #expect(indicator.layer.animationKeys()?.contains("opacity") != true)
    UserDefaults.standard.removeObject(forKey: "fst.accessibility.reduceMotion")
}

@MainActor
@Test func ukStructuredClearErrorIsVisibleAndClearsOnlyAfterSuccess() {
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let artwork = UKSettingsToggleRow(title: "Album Art Sync", key: "fst.settings.syncEnabled",
        default: true, identifier: "fst.settings.sync")
    let settings = UKUnifiedSyncSettings(session: session, presenter: UIViewController(), artwork: artwork)
    #expect(settings.clearError.isHidden)
    settings.recordClearResult(false, message: "Couldn’t clear selected scores. Try again.", announce: false)
    #expect(!settings.clearError.isHidden)
    #expect(settings.clearError.text == "Couldn’t clear selected scores. Try again.")
    #expect(settings.clearError.accessibilityIdentifier == "fst.settings.sync.clear-error")
    #expect(settings.clearError.accessibilityTraits.contains(.staticText))
    settings.recordClearResult(false, message: "Couldn’t clear all synced data. Try again.", announce: false)
    #expect(settings.clearError.text == "Couldn’t clear all synced data. Try again.")
    settings.recordClearResult(true, message: "", announce: false)
    #expect(settings.clearError.isHidden)
    #expect(settings.clearError.text == nil)
}
#endif

// MARK: - Status row arc fixtures

/// Minimal connectivity source for the Sync Status row arc tests. This file also compiles
/// into the iOS unit-test target, whose source list does not include `SyncSettingsTests.swift`
/// where the shared sync fixtures live (the per-file fixture pattern the other engine test
/// files follow).
@MainActor @Observable private final class SyncRowTestConnectivity: SyncConnectivitySource {
    var state: SyncConnectivityState
    init(_ state: SyncConnectivityState) { self.state = state }
}

/// Minimal domain engine driving `SyncActivityCenter` progress from a test.
@MainActor @Observable private final class SyncRowTestEngine: SyncDomainEngine {
    let domain: SyncDomainID
    var activity: SyncDomainActivity = .idle(lastCompleted: nil)
    var lastCompleted: Date?
    var isColdOrBulk = false
    init(_ domain: SyncDomainID) { self.domain = domain }
    func syncNow() { activity = .syncing(nil) }
    func cancelForClear() { activity = .idle(lastCompleted: nil) }
    func clear() async -> SyncClearResult { .cleared }
}
