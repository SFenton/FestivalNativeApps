import Foundation
import Testing
@testable import FestivalCore

/// Four original song fields, including missing year and duration wire values.
private func sortingSongs() throws -> [Song] {
    let bytes = Data("""
    {"count":4,"songs":[
      {"songId":"alpha","title":"Alpha","artist":"Delta","year":2021,"durationSeconds":200},
      {"songId":"beta","title":"Beta","artist":"Charlie","year":2022,"durationSeconds":100},
      {"songId":"gamma","title":"Gamma","artist":"Bravo"},
      {"songId":"delta","title":"Delta","artist":"Alpha","year":2020,"durationSeconds":150}
    ]}
    """.utf8)
    let catalogue = try JSONDecoder().decode(SongsResponse.self, from: bytes)
    try catalogue.validate()
    return catalogue.songs
}

/// Sorting must affect live catalogue rows, not only the sheet's selected state.
@Test func anonymousSongsSortOrdersAllModesAndDirections() throws {
    let songs = try sortingSongs()
    let expectations: [(SongSortMode, [String])] = [
        (.title, ["alpha", "beta", "delta", "gamma"]),
        (.artist, ["delta", "gamma", "beta", "alpha"]),
        (.year, ["gamma", "delta", "alpha", "beta"]),
        (.duration, ["gamma", "beta", "delta", "alpha"]),
    ]
    for (mode, ascending) in expectations {
        let ordered = try SongCatalogSort.sorted(
            songs, mode: mode, ascending: true
        ).map(\.songId)
        let reverse = try SongCatalogSort.sorted(
            songs, mode: mode, ascending: false
        ).map(\.songId)
        #expect(ordered == ascending)
        #expect(reverse == Array(ascending.reversed()))
        #expect(!mode.label.isEmpty)
    }
    #expect(songs.map(\.songId) == ["alpha", "beta", "gamma", "delta"])
}

/// Equal visible fields use the title and then stable song ID, not random array order.
@Test func anonymousSongsSortKeepsDeterministicTies() throws {
    let bytes = Data("""
    {"count":3,"songs":[
      {"songId":"z","title":"Same","artist":"Fixture","year":2025,"durationSeconds":120},
      {"songId":"a","title":"Same","artist":"Fixture","year":2025,"durationSeconds":120},
      {"songId":"m","title":"Other","artist":"Fixture","year":2025,"durationSeconds":120}
    ]}
    """.utf8)
    let songs = try JSONDecoder().decode(SongsResponse.self, from: bytes).songs
    for mode in SongSortMode.catalogueModes where mode != .shop {
        #expect(try SongCatalogSort.sorted(songs, mode: mode, ascending: true).map(\.songId)
                == ["m", "a", "z"])
        #expect(try SongCatalogSort.sorted(songs, mode: mode, ascending: false).map(\.songId)
                == ["z", "a", "m"])
    }
    #expect(SongSortMode(rawValue: "percentage") == .percentage)
    #expect(SongSortMode(rawValue: "score") == .score)
    #expect(SongSortMode(rawValue: "shop") == .shop)
}

/// A known empty Shop is sortable; an absent or failed feed is not empty membership.
@Test func anonymousShopSortRequiresValidatedMembershipAndReversesAllTies() throws {
    let songs = try sortingSongs()
    #expect(throws: FestivalAPIError.invalidShop) {
        try SongCatalogSort.sorted(songs, mode: .shop, ascending: true)
    }
    let membership: Set<String> = ["beta", "delta"]
    let ordered = try SongCatalogSort.sorted(
        songs, mode: .shop, ascending: true, shopSongIds: membership
    ).map(\.songId)
    let reverse = try SongCatalogSort.sorted(
        songs, mode: .shop, ascending: false, shopSongIds: membership
    ).map(\.songId)
    #expect(ordered == ["beta", "delta", "alpha", "gamma"])
    #expect(reverse == Array(ordered.reversed()))
    #expect(try SongCatalogSort.sorted(
        songs, mode: .shop, ascending: true, shopSongIds: []
    ).map(\.songId) == ["alpha", "beta", "delta", "gamma"])

    let ties = try JSONDecoder().decode(SongsResponse.self, from: Data("""
    {"count":3,"songs":[
      {"songId":"x","title":"Same","artist":"Beta","year":2025},
      {"songId":"y","title":"Same","artist":"Alpha","year":2024},
      {"songId":"z","title":"Same","artist":"Alpha","year":2023}
    ]}
    """.utf8)).songs
    #expect(try SongCatalogSort.sorted(
        ties, mode: .shop, ascending: true, shopSongIds: []
    ).map(\.songId) == ["z", "y", "x"])
    #expect(try SongCatalogSort.sorted(
        ties, mode: .shop, ascending: false, shopSongIds: []
    ).map(\.songId) == ["x", "y", "z"])
}

/// Shop headings follow first-seen status buckets and vanish for one bucket.
@Test func anonymousShopSortGroupsLeavingAndMembershipLikeSourceQuickLinks() throws {
    let songs = try sortingSongs()
    let response = try JSONDecoder().decode(ShopResponse.self, from: Data("""
    {"count":3,"songs":[
      {"songId":"alpha","title":"Alpha","artist":"Fixture","shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/alpha","leavingTomorrow":false,"isNew":false},
      {"songId":"beta","title":"Beta","artist":"Fixture","shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/beta","leavingTomorrow":true,"isNew":false},
      {"songId":"delta","title":"Delta","artist":"Fixture","shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/delta","leavingTomorrow":false,"isNew":true}
    ]}
    """.utf8))
    try response.validate()
    let offers = Dictionary(uniqueKeysWithValues: response.songs.map { ($0.songId, $0) })
    let membership = Set(offers.keys)

    let ascending = try SongCatalogSort.sorted(
        songs, mode: .shop, ascending: true, shopSongIds: membership
    )
    let ascendingSections = SongCatalogSort.shopSections(ascending, offersById: offers)
    #expect(ascendingSections.map(\.kind) == [.inShop, .leavingTomorrow, .notInShop])
    #expect(ascendingSections.map { $0.songs.map(\.songId) }
            == [["alpha", "delta"], ["beta"], ["gamma"]])

    let descending = try SongCatalogSort.sorted(
        songs, mode: .shop, ascending: false, shopSongIds: membership
    )
    let descendingSections = SongCatalogSort.shopSections(descending, offersById: offers)
    #expect(descendingSections.map(\.kind) == [.notInShop, .inShop, .leavingTomorrow])
    #expect(descendingSections.map { $0.songs.map(\.songId) }
            == [["gamma"], ["delta", "alpha"], ["beta"]])

    let empty = SongCatalogSort.shopSections(ascending, offersById: [:])
    #expect(empty.map(\.kind) == [.notInShop])
    #expect(empty[0].songs.map(\.songId) == ascending.map(\.songId))
    #expect(SongCatalogSort.shopSections([], offersById: offers).isEmpty)
}

/// One-minute buckets (operator decision) and missing duration in "Unknown".
@Test func durationSectionsBucketBySourceThresholds() throws {
    let songs = try sortingSongs()
    let ascending = try SongCatalogSort.sorted(songs, mode: .duration, ascending: true)
    let sections = SongCatalogSort.durationSections(ascending)
    #expect(sections.map(\.bucket) == [.unknown, .oneToTwo, .twoToThree, .threeToFour])
    #expect(sections.map { $0.songs.map(\.songId) } == [["gamma"], ["beta"], ["delta"], ["alpha"]])
    #expect(SongCatalogSort.durationSections([]).isEmpty)
}

/// Every one-minute boundary, the edges and the labels.
@Test func durationBucketsAreOneMinuteWide() {
    #expect(SongDurationBucket(seconds: nil) == .unknown)
    #expect(SongDurationBucket(seconds: 0) == .unknown)
    #expect(SongDurationBucket(seconds: 59) == .under1)
    #expect(SongDurationBucket(seconds: 60) == .oneToTwo)
    #expect(SongDurationBucket(seconds: 179) == .twoToThree)
    #expect(SongDurationBucket(seconds: 599) == .nineToTen)
    #expect(SongDurationBucket(seconds: 600) == .over10)
    #expect(SongDurationBucket.under1.label == "Under 1 Minute")
    #expect(SongDurationBucket.oneToTwo.label == "1–2 Minutes")
    #expect(SongDurationBucket.nineToTen.label == "9–10 Minutes")
    #expect(SongDurationBucket.over10.label == "Over 10 Minutes")
    #expect(SongDurationBucket.unknown.label == "Unknown Duration")
}

private func paritySortSongs() throws -> [Song] {
    let response = try JSONDecoder().decode(SongsResponse.self, from: Data("""
    {"count":7,"songs":[
      {"songId":"high","title":"High","artist":"Fixture","difficulty":{"guitar":5},"maxScores":{"Solo_Guitar":1000}},
      {"songId":"low","title":"Low","artist":"Fixture","difficulty":{"guitar":2},"maxScores":{"Solo_Guitar":1000}},
      {"songId":"equal-a","title":"Alpha Equal","artist":"Fixture","difficulty":{"guitar":4},"maxScores":{"Solo_Guitar":1000}},
      {"songId":"equal-z","title":"Zulu Equal","artist":"Fixture","difficulty":{"guitar":4},"maxScores":{"Solo_Guitar":1000}},
      {"songId":"missing","title":"Missing","artist":"Fixture","difficulty":{"guitar":3},"maxScores":{"Solo_Guitar":1000}},
      {"songId":"no-max","title":"No Max","artist":"Fixture","difficulty":{"guitar":1}},
      {"songId":"uncharted","title":"Uncharted","artist":"Fixture","maxScores":{"Solo_Guitar":1000}}
    ]}
    """.utf8))
    try response.validate()
    return response.songs
}

private func paritySortScores() throws -> SongSortScores {
    let profile = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data("""
    {"accountId":"fixture-parity","displayName":"Fixture Parity","totalScores":7,
     "scores":[
       {"si":"high","ins":"01","sc":1100,"acc":99,"fc":true,"st":5,"sn":9,"dif":3,"lp":"2026-10-01T00:00:00Z","vlp":"2026-10-02T00:00:00Z"},
       {"si":"low","ins":"01","sc":100,"acc":90,"fc":false,"st":1,"sn":1,"dif":0,"lp":"2026-09-01T00:00:00Z"},
       {"si":"equal-a","ins":"01","sc":500,"acc":95,"fc":false,"st":3,"sn":5,"dif":2,"lp":"2026-08-01T00:00:00Z"},
       {"si":"equal-z","ins":"01","sc":500,"acc":95,"fc":false,"st":3,"sn":5,"dif":2,"lp":"2026-08-01T00:00:00Z"},
       {"si":"no-max","ins":"01","sc":800,"acc":98,"fc":false,"st":4,"sn":8,"dif":1,"lp":"2026-07-01T00:00:00Z"},
       {"si":"high","ins":"02","sc":1,"lp":"2027-01-01T00:00:00Z"},
       {"si":"low","ins":"02","sc":1,"lp":"2026-11-01T00:00:00Z"}
     ]}
    """.utf8))
    return SongSortScores(
        chart: .lead, visible: [.lead],
        index: try profile.scoreIndex(requestedAccountId: "fixture-parity")
    )
}

@Test func scoreAwareSortsFollowWebAvailabilityAndRawIdentifiers() {
    #expect(SongSortMode.catalogueModes == [.title, .artist, .year, .duration, .shop])
    #expect(SongSortMode.playerModes == [.hasFC, .lastPlayed])
    #expect(SongSortMode.singleChartModes == [
        .score, .percentage, .percentile, .stars, .season, .intensity,
        .difficulty, .maxDistance, .maxScoreDiff,
    ])
    #expect(SongSortMode.allCases.count
            == SongSortMode.catalogueModes.count
            + SongSortMode.playerModes.count
            + SongSortMode.singleChartModes.count)
    for mode in SongSortMode.allCases {
        #expect(SongSortMode(rawValue: mode.rawValue) == mode)
        #expect(!mode.label.isEmpty)
    }
    #expect(SongSortMode(rawValue: "hasfc") == .hasFC)
    #expect(SongSortMode(rawValue: "lastplayed") == .lastPlayed)
    #expect(SongSortMode(rawValue: "seasonachieved") == .season)
    #expect(SongSortMode(rawValue: "maxdistance") == .maxDistance)
    #expect(SongSortMode(rawValue: "maxscorediff") == .maxScoreDiff)
    #expect(SongSortMode.intensity.needsChart && !SongSortMode.intensity.needsScores)
    #expect(SongSortMode.maxDistance.isMaxScoreMode)
}

@Test func newScoreModesPutMissingLastAscendingAndFirstDescending() throws {
    let songs = try paritySortSongs()
    let scores = try paritySortScores()
    for mode: SongSortMode in [.percentage, .season, .difficulty, .hasFC] {
        let ascending = try SongCatalogSort.sorted(
            songs, mode: mode, ascending: true, scores: scores, chart: .lead
        )
        let descending = try SongCatalogSort.sorted(
            songs, mode: mode, ascending: false, scores: scores, chart: .lead
        )
        #expect(ascending.last?.songId == "uncharted"
                || ascending.suffix(2).map(\.songId).contains("missing"))
        #expect(descending.first?.songId == "missing"
                || descending.prefix(2).map(\.songId).contains("uncharted"))
    }
    let ascending = try SongCatalogSort.sorted(
        songs, mode: .percentage, ascending: true, scores: scores, chart: .lead
    ).map(\.songId)
    #expect(ascending.first == "low")
    let equalA = try #require(ascending.firstIndex(of: "equal-a"))
    let equalZ = try #require(ascending.firstIndex(of: "equal-z"))
    #expect(equalA < equalZ)
}

@Test func intensityAndMaxModesKeepMeasurableRowsFirstInBothDirections() throws {
    let songs = try paritySortSongs()
    let scores = try paritySortScores()
    let intensityAscending = try SongCatalogSort.sorted(
        songs, mode: .intensity, ascending: true, chart: .lead
    )
    let intensityDescending = try SongCatalogSort.sorted(
        songs, mode: .intensity, ascending: false, chart: .lead
    )
    #expect(intensityAscending.first?.songId != "uncharted")
    #expect(intensityDescending.first?.songId != "uncharted")
    for mode: SongSortMode in [.maxDistance, .maxScoreDiff] {
        let ascending = try SongCatalogSort.sorted(
            songs, mode: mode, ascending: true, scores: scores, chart: .lead
        )
        let descending = try SongCatalogSort.sorted(
            songs, mode: mode, ascending: false, scores: scores, chart: .lead
        )
        #expect(ascending.prefix(4).allSatisfy { $0.songId != "no-max" && $0.songId != "missing" })
        #expect(descending.prefix(4).allSatisfy { $0.songId != "no-max" && $0.songId != "missing" })
        #expect(ascending.first?.songId == "low")
        #expect(descending.first?.songId == "high")
    }
    let unmeasurable = songs.filter { ["no-max", "missing"].contains($0.songId) }
    let fallback = try SongCatalogSort.sorted(
        unmeasurable, mode: .maxDistance, ascending: true,
        scores: scores, chart: .lead
    )
    #expect(fallback.map(\.songId) == ["no-max", "missing"])
}

@Test func scoreSortsRequireScoresButIntensityDoesNot() throws {
    let songs = try paritySortSongs()
    #expect(throws: FestivalAPIError.invalidPlayerProfile) {
        try SongCatalogSort.sorted(songs, mode: .hasFC, ascending: true)
    }
    #expect(throws: FestivalAPIError.invalidPlayerProfile) {
        try SongCatalogSort.sorted(songs, mode: .maxDistance, ascending: true)
    }
    #expect(try SongCatalogSort.sorted(
        songs, mode: .intensity, ascending: true, chart: .lead
    ).count == songs.count)
}

@Test func shopUsesFilteredScoreThenCatalogueTies() throws {
    let songs = try paritySortSongs().filter { ["high", "low"].contains($0.songId) }
    let scores = try paritySortScores()
    let membership = Set(songs.map(\.songId))
    let ascending = try SongCatalogSort.sorted(
        songs, mode: .shop, ascending: true, shopSongIds: membership,
        scores: scores, chart: .lead
    )
    #expect(ascending.map(\.songId) == ["low", "high"])
    let noChart = try SongCatalogSort.sorted(
        songs, mode: .shop, ascending: true, shopSongIds: membership, scores: scores
    )
    #expect(noChart.map(\.songId) == ["high", "low"])
}

@Test func lastPlayedUsesFilteredDateOrLatestVisibleChartAndValidDate() throws {
    let songs = try paritySortSongs().filter { ["high", "low"].contains($0.songId) }
    let all = try paritySortScores()
    let filtered = try SongCatalogSort.sorted(
        songs, mode: .lastPlayed, ascending: false, scores: all, chart: .lead
    )
    #expect(filtered.map(\.songId) == ["high", "low"])
    let visible = SongSortScores(chart: nil, visible: [.lead], index: all.index)
    let unfiltered = try SongCatalogSort.sorted(
        songs, mode: .lastPlayed, ascending: true, scores: visible
    )
    #expect(unfiltered.map(\.songId) == ["low", "high"])
    #expect(visible.latestPlayed("high")?.0 == .lead)
    #expect(visible.latestPlayed("high")?.1 == "2026-10-02T00:00:00Z")
}
