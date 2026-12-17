import Foundation
import Testing
@testable import FestivalCore

@Test func syncRootLeaseDoesNotCreateMissingDirectory() {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-lease-missing-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }

    #expect(SyncRootLease.open(directory: directory) == nil)
    #expect(!FileManager.default.fileExists(atPath: directory.path))
}

@Test func syncRootLeaseExcludesWritersAndDowngradesToShared() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-lease-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: true
    )
    let writer = try #require(SyncRootLease.open(directory: directory))
    let contender = try #require(SyncRootLease.open(directory: directory))

    #expect(writer.tryExclusive())
    #expect(!contender.tryExclusive())
    #expect(!contender.tryShared())
    #expect(writer.tryShared())
    #expect(contender.tryShared())
}

@Test func syncRootLeaseIsReleasedOnDeinit() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-lease-release-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: true
    )
    var writer: SyncRootLease? = SyncRootLease.open(directory: directory)
    let reader = try #require(SyncRootLease.open(directory: directory))
    #expect(writer?.tryExclusive() == true)
    #expect(!reader.tryExclusive())

    writer = nil

    #expect(reader.tryExclusive())
}
