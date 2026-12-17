import Foundation
import Testing
@testable import FestivalCore

@Test func syncSongsDomainRetainsCanonicalLosslessSongJSON() throws {
    let wire = Data("""
    {
      "schemaVersion": 1,
      "status": "ready",
      "position": "epoch-1.7",
      "publicationId": 42,
      "currentSeason": 15,
      "totalCount": 1,
      "manifestDigest": "\(String(repeating: "a", count: 64))",
      "reset": true,
      "items": [{
        "songId": "song-1",
        "sha256": "\(String(repeating: "b", count: 64))",
        "song": {
          "title": "A/B",
          "songId": "song-1",
          "artist": "Fixture Artist",
          "albumArt": "https://example.invalid/art/one.png",
          "maxScores": { "Solo_Guitar": 123456 }
        }
      }],
      "removed": []
    }
    """.utf8)

    let domain = try JSONDecoder().decode(SyncSongsDomain.self, from: wire)
    try domain.validate()
    let item = try #require(domain.items.first)
    #expect(String(data: item.songJSON, encoding: .utf8)?.contains("\\/") == false)
    #expect(String(data: item.songJSON, encoding: .utf8)?.contains(
        "\"songId\":\"song-1\""
    ) == true)
    let song = try JSONDecoder().decode(Song.self, from: item.songJSON)
    #expect(song.title == "A/B")
    #expect(song.maxScores?["Solo_Guitar"] == 123456)
}

@Test func syncSongsDomainRejectsMismatchedSongIdentity() throws {
    let item = SyncSongsItem(
        songId: "expected",
        sha256: String(repeating: "a", count: 64),
        songJSON: Data(#"{"songId":"other","title":"Title","artist":"Artist"}"#.utf8)
    )
    let domain = SyncSongsDomain(
        status: .ready, position: "epoch.1", publicationId: 1,
        currentSeason: nil, totalCount: 1,
        manifestDigest: String(repeating: "b", count: 64),
        reset: true, items: [item], removed: []
    )

    #expect(throws: FestivalAPIError.invalidResponse) {
        try domain.validate()
    }
}

@Test func syncSongsDomainPreserves64BitIntegersLosslessly() throws {
    let wire = Data("""
    {
      "schemaVersion": 1,
      "status": "ready",
      "position": "epoch-1.8",
      "publicationId": 42,
      "currentSeason": 15,
      "totalCount": 1,
      "manifestDigest": "\(String(repeating: "a", count: 64))",
      "reset": true,
      "items": [{
        "songId": "song-int64",
        "sha256": "\(String(repeating: "c", count: 64))",
        "song": {
          "songId": "song-int64",
          "title": "Big Int",
          "artist": "Fixture",
          "opaqueId": 9007199254740993
        }
      }],
      "removed": []
    }
    """.utf8)

    let domain = try JSONDecoder().decode(SyncSongsDomain.self, from: wire)
    try domain.validate()
    let item = try #require(domain.items.first)
    let json = try #require(String(data: item.songJSON, encoding: .utf8))
    #expect(json.contains("\"opaqueId\":9007199254740993"))
}

