import Foundation

// MARK: - First-run demo songs

/// Chooses the real catalogue songs that first-run demos display, ported from the web's
/// `useDemoSongs` (Epic Games songs with artwork) and `useItemShopDemoSongs` (current Shop
/// songs first, then catalogue songs with artwork).
///
/// Demos never invent song titles: until the catalogue answers (or when it can't), they show
/// ``placeholders(count:)``, which views render redacted.
public enum FirstRunDemoSongs {
    /// Artist marker the web uses to pick neutral, first-party demo songs.
    public static let preferredArtistMarker = "Epic Games"

    /// Maximum catalogue projection retained by a session for first-run demos.
    public static let sessionPoolSize = 512

    /// Bounds the song pool for rotating previews and their artwork.
    public static let rotationPoolSize = 24

    /// Prefix of every placeholder `songId`; never a real catalogue identifier.
    static let placeholderPrefix = "fre-placeholder-"

    /// The three Songs Shop lessons, used to route a guide to its shared row family.
    public enum ShopPreview {
        case highlights, new, leaving

        /// Web-cycle phase for decorative renderer compatibility; UIKit uses live samples.
        public func highlight(at index: Int) -> ShopHighlight? {
            switch self {
            case .highlights:
                switch index {
                case 0: .new
                case 1: .leavingTomorrow
                default: nil
                }
            case .new: index == 0 ? .new : nil
            case .leaving: index == 0 ? .leavingTomorrow : nil
            }
        }
    }

    /// One bounded row example paired with the truthful Shop tone its guide may draw.
    public struct ShopSample: Equatable, Sendable {
        /// Catalogue song named by the row.
        public let song: Song
        /// Highlight supported by the matching loaded Shop snapshot.
        public let phase: FirstRunShopRowPhase

        /// Creates one guide sample.
        public init(song: Song, phase: FirstRunShopRowPhase) {
            self.song = song
            self.phase = phase
        }
    }

    /// A bounded Shop lesson projection and whether any highlighted slot is illustrative.
    public struct ShopSampleSet: Equatable, Sendable {
        /// Rows in display order.
        public let samples: [ShopSample]
        /// Whether at least one highlighted row uses the loaded Shop only as a simulation gate.
        public let isSimulated: Bool

        /// Creates one truthful Shop lesson result.
        public init(samples: [ShopSample], isSimulated: Bool) {
            self.samples = samples
            self.isSimulated = isSimulated
        }
    }

    /// Pick up to `count` distinct catalogue songs with artwork for a demo.
    ///
    /// Order: songs whose IDs appear in `preferredIds` (in that order), then songs whose
    /// artist contains ``preferredArtistMarker``, then any other song with artwork. Within
    /// each group the catalogue order is kept, so the result is deterministic.
    ///
    /// - Parameters:
    ///   - catalog: Songs from the observed `/api/songs` response.
    ///   - count: Maximum number of songs to return; non-positive returns none.
    ///   - preferredIds: Song IDs to show first, e.g. current Item Shop songs.
    /// - Returns: At most `count` songs, each with a non-empty `albumArt`.
    public static func pick(from catalog: [Song], count: Int, preferring preferredIds: [String] = []) -> [Song] {
        guard count > 0 else { return [] }
        let withArt = catalog.filter { !($0.albumArt ?? "").isEmpty && !$0.isFirstRunPlaceholder }
        let byId = Dictionary(withArt.map { ($0.songId, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var result: [Song] = []
        func append(_ song: Song) {
            guard result.count < count, seen.insert(song.songId).inserted else { return }
            result.append(song)
        }
        for id in preferredIds {
            if let song = byId[id] { append(song) }
        }
        for song in withArt where song.artist.contains(preferredArtistMarker) { append(song) }
        for song in withArt { append(song) }
        return result
    }

    /// Publishes a bounded, art-bearing catalogue projection for guide consumers.
    ///
    /// The projection keeps catalogue order and distinct song IDs. It starts only after a
    /// real catalogue owner has succeeded; mounting a guide never initiates that read.
    ///
    /// - Parameter catalog: A successfully observed catalogue snapshot.
    /// - Returns: At most ``sessionPoolSize`` eligible songs in catalogue order.
    public static func sessionPool(from catalog: [Song]) -> [Song] {
        var seen = Set<String>()
        var pool: [Song] = []
        for song in catalog {
            guard pool.count < sessionPoolSize else { break }
            guard !song.isFirstRunPlaceholder,
                  !(song.albumArt ?? "").isEmpty else { continue }
            if seen.insert(song.songId).inserted { pool.append(song) }
        }
        return pool
    }

    /// Picks only Epic Games songs with artwork, without the general picker's fallback.
    ///
    /// - Parameters:
    ///   - catalog: Session-published song projection.
    ///   - count: Maximum result count.
    /// - Returns: Bounded Epic-only songs in their original order.
    public static func pickEpicOnly(from catalog: [Song], count: Int) -> [Song] {
        pick(
            from: catalog.filter { $0.artist.contains(preferredArtistMarker) },
            count: count
        )
    }

    /// Returns a repeatable shuffle for one demo activation.
    ///
    /// - Parameters:
    ///   - songs: Eligible songs to shuffle without replacement.
    ///   - seed: Stable activation seed, injectable by tests.
    /// - Returns: The shuffled songs.
    public static func shuffled(_ songs: [Song], seed: UInt64) -> [Song] {
        var generator = SplitMix64(seed: seed)
        return songs.shuffled(using: &generator)
    }

    /// Picks an Item Shop overview pool without padding or initiating a read.
    ///
    /// A matching Shop intersection is shown by itself; otherwise the method shuffles
    /// every distinct art-bearing catalogue song. Both branches are stable for a seed.
    ///
    /// - Parameters:
    ///   - catalog: Session-published, art-bearing catalogue projection.
    ///   - shopIDs: IDs from an already-loaded, publication-matched Shop snapshot.
    ///   - count: Maximum result count.
    ///   - seed: Stable activation seed.
    /// - Returns: A shuffled, bounded catalogue subset.
    public static func pickItemShop(
        from catalog: [Song], shopIDs: [String], count: Int, seed: UInt64
    ) -> [Song] {
        guard count > 0 else { return [] }
        let eligible = eligibleSongs(from: catalog)
        let memberIDs = Set(shopIDs)
        let members = eligible.filter { memberIDs.contains($0.songId) }
        let pool = members.isEmpty ? eligible : members
        return Array(shuffled(pool, seed: seed).prefix(count))
    }

    /// Alternates matching Shop members and non-members for the Highlights lesson.
    ///
    /// - Parameters:
    ///   - catalog: Session-published, art-bearing catalogue projection.
    ///   - offers: The matching loaded Shop rows keyed by song ID.
    ///   - capacity: Maximum samples to produce.
    /// - Returns: Nil when the matching snapshot has no eligible Shop member;
    ///   otherwise truthful green/plain examples in catalogue order.
    public static func shopHighlightSamples(
        from catalog: [Song], offers: [String: ShopSong], capacity: Int = rotationPoolSize
    ) -> [ShopSample]? {
        let eligible = eligibleSongs(from: catalog)
        let members = eligible.filter { offers[$0.songId] != nil }
        let others = eligible.filter { offers[$0.songId] == nil }
        guard !members.isEmpty else { return nil }
        var used = Set<String>()
        var samples: [ShopSample] = []
        var memberIndex = 0
        var otherIndex = 0
        for index in 0..<max(0, capacity) {
            let wantsMember = index.isMultiple(of: 2)
            let song: Song?
            if wantsMember, memberIndex < members.count {
                song = members[memberIndex]; memberIndex += 1
            } else if !wantsMember, otherIndex < others.count {
                song = others[otherIndex]; otherIndex += 1
            } else if memberIndex < members.count {
                song = members[memberIndex]; memberIndex += 1
            } else if otherIndex < others.count {
                song = others[otherIndex]; otherIndex += 1
            } else {
                song = nil
            }
            guard let song, used.insert(song.songId).inserted else { break }
            samples.append(
                ShopSample(song: song, phase: offers[song.songId] == nil ? .plain : .inShop)
            )
        }
        return samples.isEmpty ? nil : samples
    }

    /// Builds gold/green/plain rows for the New in Item Shop lesson.
    ///
    /// A gold slot may use a regular Shop member as an explicitly simulated example; only
    /// a non-Shop fallback becomes a plain named row.
    ///
    /// - Parameters:
    ///   - catalog: Session-published, art-bearing catalogue projection.
    ///   - offers: The matching loaded Shop rows keyed by song ID.
    ///   - capacity: Maximum samples to produce.
    /// - Returns: Nil until a matching, non-empty Shop has an eligible catalogue
    ///   intersection; otherwise samples that identify any illustrative highlighted slots.
    public static func newInShopSamples(
        from catalog: [Song], offers: [String: ShopSong], capacity: Int = rotationPoolSize
    ) -> ShopSampleSet? {
        guard !offers.isEmpty else { return nil }
        let eligible = eligibleSongs(from: catalog)
        var newSongs = eligible.filter {
            guard let offer = offers[$0.songId] else { return false }
            return offer.isNew && !offer.leavingTomorrow
        }
        var regular = eligible.filter {
            guard let offer = offers[$0.songId] else { return false }
            return !offer.isNew || offer.leavingTomorrow
        }
        var others = eligible.filter { offers[$0.songId] == nil }
        var used = Set<String>()
        var simulated = false
        var samples: [ShopSample] = []
        for index in 0..<max(0, capacity) {
            let sample: ShopSample?
            switch index % 3 {
            case 0:
                if let song = takeUnused(from: &newSongs, used: &used) {
                    sample = ShopSample(song: song, phase: .highlighted(.new))
                } else if let song = takeUnused(from: &regular, used: &used) {
                    simulated = true
                    sample = ShopSample(song: song, phase: .highlighted(.new))
                } else if let song = takeUnused(from: &others, used: &used) {
                    sample = ShopSample(song: song, phase: .plain)
                } else {
                    sample = nil
                }
            case 1:
                if let song = takeUnused(from: &regular, used: &used) {
                    sample = ShopSample(song: song, phase: .inShop)
                } else if let song = takeUnused(from: &others, used: &used) {
                    sample = ShopSample(song: song, phase: .plain)
                } else {
                    sample = nil
                }
            default:
                if let song = takeUnused(from: &others, used: &used)
                    ?? takeUnused(from: &regular, used: &used) {
                    sample = ShopSample(song: song, phase: .plain)
                } else {
                    sample = nil
                }
            }
            guard let sample else { continue }
            samples.append(sample)
            if samples.count == capacity { break }
        }
        return samples.isEmpty ? nil : ShopSampleSet(samples: samples, isSimulated: simulated)
    }

    /// Builds red/plain or red/green/plain rows for the Leaving Tomorrow lessons.
    ///
    /// The Songs guide uses a leading `ceil(capacity / 2)` red group. The Shop guide can
    /// opt into the web's repeating red/green/plain positions. An exhausted tone becomes
    /// a plain named row rather than borrowing the lesson tone.
    ///
    /// - Parameters:
    ///   - catalog: Session-published, art-bearing catalogue projection.
    ///   - offers: The matching loaded Shop rows keyed by song ID.
    ///   - capacity: Maximum samples to produce.
    ///   - usesWebCycle: Whether slots use the Item Shop guide's red/green/plain cycle.
    /// - Returns: Nil until a matching, non-empty Shop has an eligible catalogue
    ///   intersection; otherwise samples that identify any simulated red slots.
    public static func leavingTomorrowSamples(
        from catalog: [Song], offers: [String: ShopSong], capacity: Int = rotationPoolSize,
        usesWebCycle: Bool = false
    ) -> ShopSampleSet? {
        guard !offers.isEmpty else { return nil }
        let eligible = eligibleSongs(from: catalog)
        var leaving = eligible.filter { offers[$0.songId]?.leavingTomorrow == true }
        var regular = eligible.filter {
            guard let offer = offers[$0.songId] else { return false }
            return !offer.leavingTomorrow
        }
        var others = eligible.filter { offers[$0.songId] == nil }
        let redCount = (max(0, capacity) + 1) / 2
        var used = Set<String>()
        var simulated = false
        var samples: [ShopSample] = []
        for index in 0..<max(0, capacity) {
            let wantsRed = usesWebCycle ? index.isMultiple(of: 3) : index < redCount
            let wantsGreen = usesWebCycle && index % 3 == 1
            let sample: ShopSample?
            if wantsRed {
                if let song = takeUnused(from: &leaving, used: &used) {
                    sample = ShopSample(song: song, phase: .highlighted(.leavingTomorrow))
                } else if let song = takeUnused(from: &regular, used: &used) {
                    simulated = true
                    sample = ShopSample(song: song, phase: .highlighted(.leavingTomorrow))
                } else if let song = takeUnused(from: &others, used: &used) {
                    sample = ShopSample(song: song, phase: .plain)
                } else {
                    sample = nil
                }
            } else if wantsGreen {
                if let song = takeUnused(from: &regular, used: &used) {
                    sample = ShopSample(song: song, phase: .inShop)
                } else if let song = takeUnused(from: &others, used: &used) {
                    sample = ShopSample(song: song, phase: .plain)
                } else if let song = takeUnused(from: &leaving, used: &used) {
                    sample = ShopSample(song: song, phase: .plain)
                } else {
                    sample = nil
                }
            } else if let song = (
                takeUnused(from: &regular, used: &used)
                    ?? takeUnused(from: &others, used: &used)
                    ?? takeUnused(from: &leaving, used: &used)
            ) {
                sample = ShopSample(song: song, phase: .plain)
            } else {
                sample = nil
            }
            guard let sample else { continue }
            samples.append(sample)
            if samples.count == capacity { break }
        }
        return samples.isEmpty ? nil : ShopSampleSet(samples: samples, isSimulated: simulated)
    }

    /// Publishes the Songs guide's fixed Leaving Tomorrow row order.
    ///
    /// One genuine leaving song starts the pool, regular Shop members fill the following
    /// contrast slots, and surplus leaving songs follow them. The result is independent of
    /// the fitted row count, so row identities cannot oscillate as the guide measures.
    ///
    /// - Parameters:
    ///   - catalog: Session-published, art-bearing catalogue projection.
    ///   - offers: The matching loaded Shop rows keyed by song ID.
    ///   - capacity: Maximum number of songs to retain.
    /// - Returns: Distinct eligible songs in the guide's stable order.
    public static func songsLeavingPool(
        from catalog: [Song], offers: [String: ShopSong], capacity: Int = rotationPoolSize
    ) -> [Song] {
        guard capacity > 0, !offers.isEmpty else { return [] }
        let eligible = eligibleSongs(from: catalog)
        var leaving = eligible.filter { offers[$0.songId]?.leavingTomorrow == true }
        let regular = eligible.filter {
            guard let offer = offers[$0.songId] else { return false }
            return !offer.leavingTomorrow
        }
        let others = eligible.filter { offers[$0.songId] == nil }
        var ordered: [Song] = []
        if !leaving.isEmpty { ordered.append(leaving.removeFirst()) }
        ordered.append(contentsOf: regular)
        ordered.append(contentsOf: others)
        ordered.append(contentsOf: leaving)
        return Array(ordered.prefix(capacity))
    }

    /// Resolves truthful Songs guide phases after the fixed pool's row fit is measured.
    ///
    /// Real Shop members occupy every highlighted slot. A regular member may illustrate
    /// Leaving Tomorrow, while an exhausted Shop pool remains plain. Contrast rows never
    /// acquire a pulse or synthetic Shop membership.
    ///
    /// - Parameters:
    ///   - songs: Stable songs from ``songsLeavingPool(from:offers:capacity:)``.
    ///   - offers: The matching loaded Shop rows keyed by song ID.
    ///   - fittedCount: Number of rows that fit in the measured stage.
    /// - Returns: One phase per fitted row and whether a Shop member illustrates the tone.
    public static func songsLeavingPhases(
        for songs: [Song], offers: [String: ShopSong], fittedCount: Int
    ) -> (phases: [FirstRunShopRowPhase], isSimulated: Bool) {
        let count = min(max(0, fittedCount), songs.count)
        let redCount = count == 0 ? 0 : max(1, (count + 1) / 2)
        var isSimulated = false
        let phases = (0..<count).map { index -> FirstRunShopRowPhase in
            guard index < redCount, let offer = offers[songs[index].songId] else {
                return .plain
            }
            if !offer.leavingTomorrow { isSimulated = true }
            return .highlighted(.leavingTomorrow)
        }
        return (phases, isSimulated)
    }

    /// Neutral stand-ins shown while the catalogue loads or is unavailable.
    ///
    /// They carry no artist, year, duration or artwork, and their text exists only to size a
    /// redacted placeholder bar; views must render them redacted.
    ///
    /// - Parameter count: Number of placeholders; non-positive returns none.
    /// - Returns: `count` placeholder songs whose ``Song/isFirstRunPlaceholder`` is `true`.
    public static func placeholders(count: Int) -> [Song] {
        guard count > 0 else { return [] }
        let titles = ["Placeholder song title", "Placeholder title", "Placeholder song name"]
        let objects: [[String: Any]] = (0..<count).map { index in
            [
                "songId": "\(placeholderPrefix)\(index)",
                "title": titles[index % titles.count],
                "artist": "Placeholder artist",
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: objects),
              let songs = try? JSONDecoder().decode([Song].self, from: data) else { return [] }
        return songs
    }

    private static func eligibleSongs(from catalog: [Song]) -> [Song] {
        var seen = Set<String>()
        return catalog.filter {
            guard !$0.isFirstRunPlaceholder, !($0.albumArt ?? "").isEmpty else { return false }
            return seen.insert($0.songId).inserted
        }
    }

    private static func takeUnused(from songs: inout [Song], used: inout Set<String>) -> Song? {
        while let first = songs.first {
            songs.removeFirst()
            if used.insert(first.songId).inserted { return first }
        }
        return nil
    }
}

// MARK: - Shop guide tone

/// The guide's truthful row-level Shop state.
///
/// The case does not imply a row belongs to the Shop unless ``highlight`` is present or
/// the phase is ``inShop``. This type is shared by every Item Shop first-run row family.
public enum FirstRunShopRowPhase: Equatable, Sendable {
    /// No ring.
    case plain
    /// A regular, matching Shop member.
    case inShop
    /// A matching New or Leaving member.
    case highlighted(ShopHighlight)

    /// The lesson's New/Leaving status, if it is not a regular membership row.
    public var highlight: ShopHighlight? {
        if case let .highlighted(highlight) = self { return highlight }
        return nil
    }

    /// The web's repeated illustrative phase by slot; used only when data is not live.
    ///
    /// - Parameters:
    ///   - index: Zero-based row position.
    ///   - highlight: The slide's gold/red lesson, or nil for green/plain.
    /// - Returns: The guide's skeleton-outline phase.
    public static func phase(at index: Int, highlight: ShopHighlight?) -> Self {
        guard let highlight else { return index.isMultiple(of: 2) ? .inShop : .plain }
        switch index % 3 {
        case 0: return .highlighted(highlight)
        case 1: return .inShop
        default: return .plain
        }
    }
}

extension Song {
    /// Whether this is a ``FirstRunDemoSongs/placeholders(count:)`` stand-in rather than a
    /// catalogue song.
    public var isFirstRunPlaceholder: Bool {
        songId.hasPrefix(FirstRunDemoSongs.placeholderPrefix)
    }
}
