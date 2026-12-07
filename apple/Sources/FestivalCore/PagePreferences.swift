import Foundation

// MARK: - Storage and reset policy

/// Every persisted key owned by one page-preference entry.
public struct PagePreferenceKeys: Equatable, Sendable {
    /// Current key, or the first key when the value is a composite.
    public let primary: String
    /// Other current-format keys used by a composite value.
    public let additional: [String]
    /// Older keys read for migration but no longer written.
    public let legacy: [String]

    /// Creates a key group.
    ///
    /// - Parameters:
    ///   - primary: Current key, or the first current key for a composite.
    ///   - additional: Other current-format keys for a composite.
    ///   - legacy: Older keys that remain readable for migration.
    public init(primary: String, additional: [String] = [], legacy: [String] = []) {
        self.primary = primary
        self.additional = additional
        self.legacy = legacy
    }

    /// Every current key in primary/additional order.
    public var storage: [String] { [primary] + additional }

    /// Current and legacy keys in removal order.
    public var all: [String] { storage + legacy }
}

/// The lifecycle events allowed to reset a page preference.
public struct PagePreferenceResetPolicy: OptionSet, Sendable {
    public let rawValue: Int

    /// Creates a reset policy from its bit mask.
    ///
    /// - Parameter rawValue: Stored reset bits.
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Reset on a player/band deselect or player-to-band kind switch.
    public static let profileChange = Self(rawValue: 1 << 0)
    /// Reset when the player requests Reset App Settings.
    public static let appSettingsReset = Self(rawValue: 1 << 1)
}

// MARK: - Codec

/// Read and write one typed page preference through `UserDefaults`.
///
/// The read operation is also the sanitizer: unknown enum values and malformed
/// nonblocking formats become the descriptor's default. Songs' encoded filters are
/// intentionally passed through as bytes so the page can keep presenting their existing
/// explicit-invalid state rather than treating corruption as anonymous/no-filter success.
public struct PagePreferenceCodec<Value: Equatable & Sendable>: @unchecked Sendable {
    /// Read and sanitize a stored value.
    public let read: (UserDefaults, PagePreferenceKeys, Value) -> Value
    /// Persist a typed value in the existing wire format.
    public let write: (Value, UserDefaults, PagePreferenceKeys) -> Void

    /// Creates a codec.
    ///
    /// - Parameters:
    ///   - read: Sanitizing reader.
    ///   - write: Stable-format writer.
    public init(
        read: @escaping (UserDefaults, PagePreferenceKeys, Value) -> Value,
        write: @escaping (Value, UserDefaults, PagePreferenceKeys) -> Void
    ) {
        self.read = read
        self.write = write
    }
}

// MARK: - Descriptor

/// One typed, named page preference and its stable storage/reset contract.
public struct PagePreference<Value: Equatable & Sendable>: Identifiable, @unchecked Sendable {
    public let id: String
    public let keys: PagePreferenceKeys
    public let defaultValue: Value
    public let resetPolicy: PagePreferenceResetPolicy
    private let codec: PagePreferenceCodec<Value>
    private let profileReset: (Value) -> Value

    /// Creates a registry entry.
    ///
    /// - Parameters:
    ///   - name: Stable catalog name, separate from the UI label.
    ///   - primaryKey: Current key, or first composite key.
    ///   - additionalKeys: Other current keys for a composite value.
    ///   - legacyKeys: Older migration-only keys.
    ///   - defaultValue: Sanitized first-launch value.
    ///   - resetPolicy: Lifecycle events that reset this entry.
    ///   - codec: Stable-format storage and sanitization.
    ///   - profileReset: Custom profile-change transform, defaulting to `defaultValue`.
    public init(
        name: String, primaryKey: String, additionalKeys: [String] = [], legacyKeys: [String] = [],
        defaultValue: Value, resetPolicy: PagePreferenceResetPolicy = [],
        codec: PagePreferenceCodec<Value>,
        profileReset: ((Value) -> Value)? = nil
    ) {
        id = name
        keys = PagePreferenceKeys(
            primary: primaryKey, additional: additionalKeys, legacy: legacyKeys
        )
        self.defaultValue = defaultValue
        self.resetPolicy = resetPolicy
        self.codec = codec
        self.profileReset = profileReset ?? { _ in defaultValue }
    }

    /// The primary/current key for `@AppStorage` readers.
    public var primaryKey: String { keys.primary }

    /// The stable catalog name.
    public var name: String { id }

    /// The other current keys of a composite value.
    public var additionalKeys: [String] { keys.additional }

    /// The older keys used only while migrating installed data.
    public var legacyKeys: [String] { keys.legacy }

    /// Reads and sanitizes this preference.
    ///
    /// - Parameter defaults: Defaults domain to read.
    /// - Returns: A trusted in-memory value.
    public func value(in defaults: UserDefaults) -> Value {
        codec.read(defaults, keys, defaultValue)
    }

    /// Persists this preference and retires migration-only keys.
    ///
    /// - Parameters:
    ///   - value: Value to persist.
    ///   - defaults: Defaults domain to write.
    public func set(_ value: Value, in defaults: UserDefaults) {
        codec.write(value, defaults, keys)
        for key in keys.legacy { defaults.removeObject(forKey: key) }
    }

    /// Removes every current and legacy key so subsequent reads use the default.
    ///
    /// - Parameter defaults: Defaults domain to reset.
    public func reset(in defaults: UserDefaults) {
        for key in keys.all { defaults.removeObject(forKey: key) }
    }

    /// Rewrites the entry after a profile-kind change when its policy opts in.
    ///
    /// - Parameter defaults: Defaults domain to update.
    public func resetForProfileChange(in defaults: UserDefaults) {
        guard resetPolicy.contains(.profileChange) else { return }
        set(profileReset(value(in: defaults)), in: defaults)
    }
}

// MARK: - Type erasure

/// One iterable registry entry, retaining the concrete descriptor's operations.
public struct AnyPagePreference: Identifiable, @unchecked Sendable {
    public let id: String
    public let keys: PagePreferenceKeys
    public let resetPolicy: PagePreferenceResetPolicy
    private let resetOperation: (UserDefaults) -> Void
    private let primeOperation: (UserDefaults) -> Void
    private let profileResetOperation: (UserDefaults) -> Void

    fileprivate init<Value: Equatable & Sendable>(_ preference: PagePreference<Value>) {
        id = preference.id
        keys = preference.keys
        resetPolicy = preference.resetPolicy
        resetOperation = preference.reset(in:)
        primeOperation = { defaults in
            preference.set(preference.value(in: defaults), in: defaults)
        }
        profileResetOperation = preference.resetForProfileChange(in:)
    }

    /// Removes every key in the entry.
    ///
    /// - Parameter defaults: Defaults domain to reset.
    public func reset(in defaults: UserDefaults) { resetOperation(defaults) }

    /// Sanitizes and writes the value's current stable representation.
    ///
    /// - Parameter defaults: Defaults domain to prime.
    public func prime(in defaults: UserDefaults) { primeOperation(defaults) }

    /// The stable catalog name.
    public var name: String { id }

    /// Applies the profile-change transform when this entry opts in.
    ///
    /// - Parameter defaults: Defaults domain to update.
    public func resetForProfileChange(in defaults: UserDefaults) {
        profileResetOperation(defaults)
    }
}

// MARK: - Composite values

/// Songs' mode and direction, stored together as one registry entry.
public struct SongsSortPreference: Equatable, Sendable {
    public var mode: SongSortMode
    public var ascending: Bool

    /// Creates a normalized Songs sort preference.
    ///
    /// - Parameters:
    ///   - mode: Requested sort mode.
    ///   - ascending: Requested direction.
    public init(mode: SongSortMode = .title, ascending: Bool = true) {
        self.mode = mode
        self.ascending = ascending
    }
}

/// Score History's mode and direction, stored together as one registry entry.
public struct PlayerHistorySortPreference: Equatable, Sendable {
    public var mode: PlayerScoreSortMode
    public var ascending: Bool

    /// Creates a Score History sort preference.
    ///
    /// - Parameters:
    ///   - mode: Requested sort mode.
    ///   - ascending: Requested direction.
    public init(
        mode: PlayerScoreSortMode = PlayerScoreHistorySort.defaultMode,
        ascending: Bool = PlayerScoreHistorySort.defaultAscending
    ) {
        self.mode = mode
        self.ascending = ascending
    }
}

// MARK: - Registry

/// The Apple page-preference registry. Every key, sanitizer and reset policy is declared here.
public enum PagePreferences {
    public static let songsSortModeKey = "fst.songs.sortMode"
    public static let songsSortAscendingKey = "fst.songs.sortAscending"
    public static let songsGeneralFilterKey = "fst.songs.generalFilters"
    public static let songsGeneralFilterLegacyInShopKey = "fst.songs.filterInShop"
    public static let songsGeneralFilterLegacyLeavingTomorrowKey = "fst.songs.filterLeavingTomorrow"
    public static let songsPlayerScoreFilterKey = "fst.songs.playerScoreFilters"
    public static let songsInstrumentKey = "fst.songs.instrument"
    public static let shopSortModeKey = "fst.shop.sortMode"
    public static let shopSortAscendingKey = "fst.shop.sortAscending"
    public static let shopOfferFilterKey = "fst.shop.offerFilter"
    public static let shopOfferFilterLegacyNewKey = "fst.shop.filterNew"
    public static let shopOfferFilterLegacyAvailableKey = "fst.shop.filterAvailable"
    public static let shopOfferFilterLegacyLeavingTomorrowKey = "fst.shop.filterLeavingTomorrow"
    public static let shopViewModeKey = "fst.shop.viewMode"
    public static let suggestionsFilterKey = "fst.suggestions.filter"
    public static let leaderboardsRankByKey = "fst.leaderboards.rankBy"
    public static let rivalsRankByKey = "fst.rivals.rankBy"
    public static let bandDetailRankByKey = "fst.bandDetail.rankBy"
    public static let historySortModeKey = "fst.history.sortMode"
    public static let historySortAscendingKey = "fst.history.sortAscending"

    /// Songs sort mode and direction.
    public static let songsSort = PagePreference(
        name: "Songs.sort", primaryKey: songsSortModeKey,
        additionalKeys: [songsSortAscendingKey],
        defaultValue: SongsSortPreference(), resetPolicy: .profileChange,
        codec: PagePreferenceCodec(
            read: { defaults, keys, fallback in
                SongsSortPreference(
                    mode: defaults.string(forKey: keys.primary)
                        .flatMap(SongSortMode.init(rawValue:)) ?? fallback.mode,
                    ascending: bool(in: defaults, forKey: keys.additional[0], fallback: fallback.ascending)
                )
            },
            write: { value, defaults, keys in
                defaults.set(value.mode.rawValue, forKey: keys.primary)
                defaults.set(value.ascending, forKey: keys.additional[0])
            }
        ),
        profileReset: {
            $0.mode.needsScores || $0.mode.needsChart ? SongsSortPreference() : $0
        }
    )

    /// Songs public catalogue/Shop filters, retained as bytes while invalid to preserve their blocking error.
    public static let songsGeneralFilter = PagePreference(
        name: "Songs.generalFilter", primaryKey: songsGeneralFilterKey,
        legacyKeys: [songsGeneralFilterLegacyInShopKey, songsGeneralFilterLegacyLeavingTomorrowKey],
        defaultValue: Data(), resetPolicy: .profileChange,
        codec: PagePreferenceCodec(
            read: { defaults, keys, fallback in
                let saved = defaults.data(forKey: keys.primary) ?? fallback
                guard saved.isEmpty else { return saved }
                let legacy = SongGeneralFilter(
                    shop: defaults.bool(forKey: keys.legacy[0])
                        || defaults.bool(forKey: keys.legacy[1]) ? .availableOnly : SongShopFilter()
                )
                return (try? legacy.encoded()) ?? fallback
            },
            write: { value, defaults, keys in
                defaults.set(value, forKey: keys.primary)
            }
        )
    )

    /// Songs selected-player score/FC filters, retained as bytes while invalid.
    public static let songsPlayerScoreFilter = PagePreference(
        name: "Songs.playerScoreFilter", primaryKey: songsPlayerScoreFilterKey,
        defaultValue: Data(), resetPolicy: .profileChange,
        codec: PagePreferenceCodec(
            read: { defaults, keys, fallback in defaults.data(forKey: keys.primary) ?? fallback },
            write: { value, defaults, keys in defaults.set(value, forKey: keys.primary) }
        )
    )

    /// Songs' explicit chart filter.
    public static let songsInstrument = PagePreference<Instrument?>(
        name: "Songs.instrument", primaryKey: songsInstrumentKey,
        defaultValue: nil, resetPolicy: .profileChange,
        codec: PagePreferenceCodec(
            read: { defaults, keys, fallback in
                guard let raw = defaults.string(forKey: keys.primary) else { return fallback }
                return Instrument(rawValue: raw) ?? fallback
            },
            write: { value, defaults, keys in
                if let value { defaults.set(value.rawValue, forKey: keys.primary) }
                else { defaults.removeObject(forKey: keys.primary) }
            }
        )
    )

    /// Item Shop sort mode and direction.
    public static let shopSort = PagePreference(
        name: "Shop.sort", primaryKey: shopSortModeKey,
        additionalKeys: [shopSortAscendingKey], defaultValue: ShopSortChoice(),
        codec: PagePreferenceCodec(
            read: { defaults, keys, fallback in
                ShopSortChoice(
                    mode: defaults.string(forKey: keys.primary)
                        .flatMap(SongSortMode.init(rawValue:)) ?? fallback.mode,
                    ascending: bool(in: defaults, forKey: keys.additional[0], fallback: fallback.ascending)
                )
            },
            write: { value, defaults, keys in
                defaults.set(value.mode.rawValue, forKey: keys.primary)
                defaults.set(value.ascending, forKey: keys.additional[0])
            }
        )
    )

    /// Item Shop availability filter.
    public static let shopOfferFilter = PagePreference(
        name: "Shop.offerFilter", primaryKey: shopOfferFilterKey,
        legacyKeys: [
            shopOfferFilterLegacyNewKey, shopOfferFilterLegacyAvailableKey,
            shopOfferFilterLegacyLeavingTomorrowKey,
        ],
        defaultValue: ShopOfferFilter(),
        codec: PagePreferenceCodec(
            read: { defaults, keys, fallback in
                let saved = defaults.string(forKey: keys.primary) ?? ""
                let legacy = keys.legacy
                return ShopOfferFilter.decodeSaved(
                    saved, legacyNew: defaults.bool(forKey: legacy[0]),
                    legacyAvailable: defaults.bool(forKey: legacy[1]),
                    legacyLeavingTomorrow: defaults.bool(forKey: legacy[2])
                )
            },
            write: { value, defaults, keys in
                defaults.set(value.encoded(), forKey: keys.primary)
            }
        )
    )

    /// Item Shop Grid/List request; compact layouts still force List for the visit.
    public static let shopViewMode = PagePreference(
        name: "Shop.viewMode", primaryKey: shopViewModeKey, defaultValue: "grid",
        codec: stringCodec()
    )

    /// Suggestions' bounded filter draft.
    public static let suggestionsFilter = PagePreference(
        name: "Suggestions.filter", primaryKey: suggestionsFilterKey,
        defaultValue: SuggestionFilterSettings.defaults(), resetPolicy: .appSettingsReset,
        codec: PagePreferenceCodec(
            read: { defaults, keys, fallback in
                guard let data = defaults.data(forKey: keys.primary) else { return fallback }
                return SuggestionFilterSettings.decodeSaved(data).sanitized()
            },
            write: { value, defaults, keys in
                defaults.set((try? value.encoded()) ?? Data(), forKey: keys.primary)
            }
        )
    )

    /// Shared Leaderboards, Full Rankings and Band Rankings Rank By request.
    public static let leaderboardsRankBy = PagePreference(
        name: "Leaderboards.rankBy", primaryKey: leaderboardsRankByKey,
        defaultValue: RankingMetric.totalscore,
        codec: rawValueCodec(RankingMetric.self)
    )

    /// Rivals' independent Rank By request.
    public static let rivalsRankBy = PagePreference(
        name: "Rivals.rankBy", primaryKey: rivalsRankByKey,
        defaultValue: RivalRankMetric.totalscore,
        codec: rawValueCodec(RivalRankMetric.self)
    )

    /// A band's own independent Rank By request.
    public static let bandDetailRankBy = PagePreference(
        name: "BandDetail.rankBy", primaryKey: bandDetailRankByKey,
        defaultValue: BandRankingMetric.adjusted,
        codec: rawValueCodec(BandRankingMetric.self)
    )

    /// Score History sort mode and direction.
    public static let scoreHistorySort = PagePreference(
        name: "ScoreHistory.sort", primaryKey: historySortModeKey,
        additionalKeys: [historySortAscendingKey], defaultValue: PlayerHistorySortPreference(),
        codec: PagePreferenceCodec(
            read: { defaults, keys, fallback in
                PlayerHistorySortPreference(
                    mode: defaults.string(forKey: keys.primary)
                        .flatMap(PlayerScoreSortMode.init(rawValue:)) ?? fallback.mode,
                    ascending: bool(in: defaults, forKey: keys.additional[0], fallback: fallback.ascending)
                )
            },
            write: { value, defaults, keys in
                defaults.set(value.mode.rawValue, forKey: keys.primary)
                defaults.set(value.ascending, forKey: keys.additional[0])
            }
        )
    )

    /// Shorthand matching the existing `fst.history.*` keys.
    public static var historySort: PagePreference<PlayerHistorySortPreference> {
        scoreHistorySort
    }

    /// Every entry, in reset/display order.
    public static let all: [AnyPagePreference] = [
        AnyPagePreference(songsSort),
        AnyPagePreference(songsGeneralFilter),
        AnyPagePreference(songsPlayerScoreFilter),
        AnyPagePreference(songsInstrument),
        AnyPagePreference(shopSort),
        AnyPagePreference(shopOfferFilter),
        AnyPagePreference(shopViewMode),
        AnyPagePreference(suggestionsFilter),
        AnyPagePreference(leaderboardsRankBy),
        AnyPagePreference(rivalsRankBy),
        AnyPagePreference(bandDetailRankBy),
        AnyPagePreference(scoreHistorySort),
    ]

    private static func bool(
        in defaults: UserDefaults, forKey key: String, fallback: Bool
    ) -> Bool {
        guard let stored = defaults.object(forKey: key) else { return fallback }
        if let flag = stored as? Bool { return flag }
        if let text = stored as? String {
            switch text.lowercased() {
            case "1", "true", "yes": return true
            case "0", "false", "no": return false
            default: return fallback
            }
        }
        if let number = stored as? NSNumber {
            switch number.intValue {
            case 0: return false
            case 1: return true
            default: return fallback
            }
        }
        return fallback
    }

    private static func stringCodec() -> PagePreferenceCodec<String> {
        PagePreferenceCodec(
            read: { defaults, keys, fallback in
                guard let value = defaults.string(forKey: keys.primary), !value.isEmpty else { return fallback }
                return value == "grid" || value == "list" ? value : fallback
            },
            write: { value, defaults, keys in defaults.set(value, forKey: keys.primary) }
        )
    }

    private static func rawValueCodec<Value>(
        _ type: Value.Type
    ) -> PagePreferenceCodec<Value> where Value: RawRepresentable, Value.RawValue == String,
                                          Value: Equatable & Sendable {
        PagePreferenceCodec(
            read: { defaults, keys, fallback in
                defaults.string(forKey: keys.primary).flatMap(type.init(rawValue:)) ?? fallback
            },
            write: { value, defaults, keys in
                defaults.set(value.rawValue, forKey: keys.primary)
            }
        )
    }
}

// MARK: - Store

/// Synchronously reads, writes and resets the registered page-preference catalog.
public final class PagePreferenceStore {
    /// Defaults domain used for this store.
    public let defaults: UserDefaults

    /// Creates a store.
    ///
    /// - Parameter defaults: Defaults domain; the app uses `.standard`.
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Reads a registered preference.
    ///
    /// - Parameter preference: Registry descriptor.
    /// - Returns: Its sanitized value.
    public func value<Value>(_ preference: PagePreference<Value>) -> Value {
        preference.value(in: defaults)
    }

    /// Writes a registered preference.
    ///
    /// - Parameters:
    ///   - preference: Registry descriptor.
    ///   - value: Typed value to persist.
    public func set<Value>(_ preference: PagePreference<Value>, _ value: Value) {
        preference.set(value, in: defaults)
    }

    /// Resets one registered preference.
    ///
    /// - Parameter preference: Registry descriptor.
    public func reset<Value>(_ preference: PagePreference<Value>) {
        preference.reset(in: defaults)
    }

    /// Resets every Songs preference whose profile-change policy applies.
    public func resetForProfileChange() {
        for preference in PagePreferences.all {
            preference.resetForProfileChange(in: defaults)
        }
    }

    /// Resets preferences owned by Reset App Settings (Suggestions on Apple).
    public func resetForAppSettings() {
        for preference in PagePreferences.all where preference.resetPolicy.contains(.appSettingsReset) {
            preference.reset(in: defaults)
        }
    }

    /// Removes the entire page-preference registry for UI-test isolation.
    public func resetAll() {
        for preference in PagePreferences.all { preference.reset(in: defaults) }
    }

    /// Sanitizes every preference before the first window. Hidden Songs instruments are
    /// dropped, and a chart sort is normalized only after that restored instrument is known.
    ///
    /// - Parameter visibleInstruments: Instruments currently enabled in Settings.
    public func primeAtLaunch(visibleInstruments: Set<Instrument>) {
        for preference in PagePreferences.all { preference.prime(in: defaults) }
        if let instrument = value(PagePreferences.songsInstrument),
           !visibleInstruments.contains(instrument) {
            set(PagePreferences.songsInstrument, nil)
        }
        let instrument = value(PagePreferences.songsInstrument)
        let sort = value(PagePreferences.songsSort)
        if instrument == nil, sort.mode.needsChart {
            set(PagePreferences.songsSort, SongsSortPreference())
        }
    }
}

// MARK: - Route metrics

extension BandRankingMetric {
    /// The Band Rankings metric a visit opens at: the route's value when it names one
    /// (used for this visit only, never saved), otherwise the shared saved Leaderboards
    /// Rank By (page-preferences R4, R7).
    ///
    /// - Parameters:
    ///   - route: The route's `rankBy` raw value, or nil when the route doesn't set one.
    ///   - store: Page-preference store to read the saved metric from.
    /// - Returns: The initial requested metric (experimental gating is applied by the page).
    public static func initial(
        route: String?, store: PagePreferenceStore = PagePreferenceStore()
    ) -> BandRankingMetric {
        if let route { return BandRankingMetric(rawValue: route) ?? .totalscore }
        return store.value(PagePreferences.leaderboardsRankBy).bandMetric
    }
}
