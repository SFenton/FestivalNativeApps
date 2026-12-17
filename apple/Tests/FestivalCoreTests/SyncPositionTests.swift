import Testing
@testable import FestivalCore

@Test func syncPositionUsesEpochAndRevisionOrdering() throws {
    let first = try SyncPosition(rawValue: "epoch-a.12")
    let same = try SyncPosition(rawValue: "epoch-a.12")
    let newer = try SyncPosition(rawValue: "epoch-a.13")
    let replaced = try SyncPosition(rawValue: "epoch-b.1")

    #expect(first.rawValue == "epoch-a.12")
    #expect(first == same)
    #expect(first.isBehind(newer))
    #expect(first.isBehind(replaced))
    #expect(!newer.isBehind(first))
    #expect(throws: FestivalAPIError.invalidResponse) {
        _ = try SyncPosition(rawValue: "epoch-a.invalid")
    }
}

