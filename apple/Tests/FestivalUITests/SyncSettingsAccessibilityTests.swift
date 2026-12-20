import Testing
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
    try await nativeHostedSettle(host) {
        nativeHostedAccessibilityElement("fst.shell.sync-activity", in: host) != nil
    }
    let litPeak = maxLuminance(in: try nativeHostedImage(host))
    #expect(litPeak > 80)

    // Begin 300 ms animated fade-out and confirm the fade is actively in flight before
    // interrupting it with a forced immediate hide well under the 300 ms wall-clock threshold.
    let clock = ContinuousClock()
    let fadeStart = clock.now
    model.hidesImmediately = false
    model.visible = false
    try await Task.sleep(for: .milliseconds(30))
    host.layoutSubtreeIfNeeded()
    host.displayIfNeeded()
    let midFadePeak = maxLuminance(in: try nativeHostedImage(host))
    #expect(hasActiveAnimation(in: host.layer) || midFadePeak > 0)

    model.hidesImmediately = true
    let settled = try await nativeHostedSettle(
        host, timeout: .milliseconds(180), animationGrace: .milliseconds(25)
    ) {
        nativeHostedAccessibilityElement("fst.shell.sync-activity", in: host) == nil
            && ((try? maxLuminance(in: nativeHostedImage(host))) == 0)
    }
    let elapsed = clock.now - fadeStart
    #expect(elapsed < .milliseconds(250))
    #expect(maxLuminance(in: settled) == 0)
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
}
#endif

#if os(iOS)
import UIKit
import QuartzCore
@MainActor
@Test func ukSyncIndicatorReservesSlotAndOnlyExposesActiveArc() {
    let indicator = UKSyncActivityIndicator()
    #expect(indicator.alpha == 0)
    #expect(!indicator.isUserInteractionEnabled)
    indicator.setVisible(true, animated: false)
    #expect(indicator.alpha == 1)
    #expect(indicator.subviews.first?.subviews.first?.isAccessibilityElement == true)
    #expect(indicator.subviews.first?.subviews.first?.accessibilityLabel == "Syncing")
    indicator.setVisible(false, animated: false)
    #expect(indicator.alpha == 0)
    #expect(!indicator.isHidden)
    #expect(indicator.subviews.first?.subviews.first?.isAccessibilityElement == false)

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
@Test func ukSyncIndicatorForcedHidesCommitOpacityWithoutWaitingForFade() {
    let indicator = UKSyncActivityIndicator()
    indicator.setVisible(true, animated: false)
    #expect(indicator.alpha == 1)
    indicator.setVisible(false, animated: false)
    #expect(indicator.alpha == 0)
    #expect(!indicator.isHidden)
    #expect(indicator.subviews.first?.subviews.first?.isAccessibilityElement == false)
}

@MainActor
@Test func ukSyncIndicatorForcedHideInterruptsRunningFadeAndInvalidatesCompletion() async throws {
    let indicator = UKSyncActivityIndicator()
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
    #expect(indicator.subviews.first?.subviews.first?.isAccessibilityElement == false)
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
