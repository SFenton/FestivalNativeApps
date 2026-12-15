import Foundation
import Testing
@testable import FestivalCore

private func hygieneUUID() -> String {
    UUID().uuidString.lowercased()
}

@Test func appStorageHygieneOnlyRemovesExactOwnedNames() throws {
    let temporary = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-app-hygiene-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temporary) }
    try FileManager.default.createDirectory(
        at: temporary, withIntermediateDirectories: true
    )
    let multipart = temporary.appendingPathComponent(
        "fst-feedback-\(hygieneUUID()).multipart"
    )
    let testMultipart = temporary.appendingPathComponent(
        "fst-feedback-test-\(hygieneUUID()).multipart"
    )
    let bare = temporary.appendingPathComponent(
        "fst-bare-sync-\(hygieneUUID())", isDirectory: true
    )
    let lookalike = temporary.appendingPathComponent(
        "fst-bare-sync-test-\(hygieneUUID())", isDirectory: true
    )
    let mediaRoot = temporary.appendingPathComponent(
        "fst-feedback-media", isDirectory: true
    )
    let media = mediaRoot.appendingPathComponent(hygieneUUID(), isDirectory: true)
    let mediaLookalike = mediaRoot.appendingPathComponent(
        "not-\(hygieneUUID())", isDirectory: true
    )
    try Data().write(to: multipart)
    try Data().write(to: testMultipart)
    try FileManager.default.createDirectory(
        at: bare, withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
        at: lookalike, withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
        at: media, withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
        at: mediaLookalike, withIntermediateDirectories: true
    )
    let stale = Date.now.addingTimeInterval(-100_000)
    for item in [multipart, bare, media] {
        try FileManager.default.setAttributes(
            [.modificationDate: stale], ofItemAtPath: item.path
        )
    }

    let report = AppStorageHygiene.sweepAtLaunch(
        temporaryDirectory: temporary, now: .now
    )

    #if os(iOS)
    #expect(report.removedFeedbackMultiparts == 1)
    #expect(report.removedLegacyBareSyncDirectories == 1)
    #expect(report.removedFeedbackMediaDirectories == 1)
    #else
    #expect(report.removedFeedbackMultiparts == 1)
    #expect(report.removedLegacyBareSyncDirectories == 1)
    #expect(report.removedFeedbackMediaDirectories == 1)
    #endif
    #expect(FileManager.default.fileExists(atPath: testMultipart.path))
    #expect(FileManager.default.fileExists(atPath: lookalike.path))
    #expect(FileManager.default.fileExists(atPath: mediaLookalike.path))
}

#if os(macOS)
@Test func appStorageHygieneHonorsMacAgeCutoffs() throws {
    let temporary = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-app-hygiene-age-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temporary) }
    try FileManager.default.createDirectory(
        at: temporary, withIntermediateDirectories: true
    )
    let freshMultipart = temporary.appendingPathComponent(
        "fst-feedback-\(hygieneUUID()).multipart"
    )
    let staleBare = temporary.appendingPathComponent(
        "fst-bare-sync-\(hygieneUUID())", isDirectory: true
    )
    let mediaRoot = temporary.appendingPathComponent(
        "fst-feedback-media", isDirectory: true
    )
    let freshMedia = mediaRoot.appendingPathComponent(hygieneUUID())
    try Data().write(to: freshMultipart)
    try FileManager.default.createDirectory(
        at: staleBare, withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
        at: freshMedia, withIntermediateDirectories: true
    )
    try FileManager.default.setAttributes(
        [.modificationDate: Date.now.addingTimeInterval(-3_601)],
        ofItemAtPath: staleBare.path
    )
    try FileManager.default.setAttributes(
        [.modificationDate: Date.now.addingTimeInterval(-3_599)],
        ofItemAtPath: freshMultipart.path
    )

    let report = AppStorageHygiene.sweepAtLaunch(
        temporaryDirectory: temporary, now: .now
    )

    #expect(report.removedFeedbackMultiparts == 0)
    #expect(report.removedLegacyBareSyncDirectories == 1)
    #expect(report.removedFeedbackMediaDirectories == 0)
    #expect(FileManager.default.fileExists(atPath: freshMultipart.path))
    #expect(FileManager.default.fileExists(atPath: freshMedia.path))
}
#endif

#if DEBUG
@Test func appStorageHygieneReapsOnlyUnlockedDebugFixtures() throws {
    let temporary = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-app-hygiene-fixtures-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temporary) }
    try FileManager.default.createDirectory(
        at: temporary, withIntermediateDirectories: true
    )
    let unlocked = temporary.appendingPathComponent("fst-artwork-fixture-123456")
    let locked = temporary.appendingPathComponent("fst-artwork-fixture-234567")
    try FileManager.default.createDirectory(
        at: unlocked, withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
        at: locked, withIntermediateDirectories: true
    )
    let lease = try #require(SyncRootLease.open(directory: locked))
    #expect(lease.tryShared())

    let report = AppStorageHygiene.sweepAtLaunch(
        temporaryDirectory: temporary, now: .now
    )

    #expect(report.removedDebugFixtureRoots == 1)
    #expect(!FileManager.default.fileExists(atPath: unlocked.path))
    #expect(FileManager.default.fileExists(atPath: locked.path))
}
#endif
