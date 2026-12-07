package com.festivalscoretracker.android.core.settings

import androidx.datastore.preferences.core.MutablePreferences
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import com.festivalscoretracker.android.core.bands.BandRankingMetric
import com.festivalscoretracker.android.core.model.Instrument
import com.festivalscoretracker.android.core.profile.PlayerScoreSortMode
import com.festivalscoretracker.android.core.rankings.RankingMetric
import com.festivalscoretracker.android.core.rivals.RivalRankMetric
import com.festivalscoretracker.android.core.rivals.RivalrySort
import com.festivalscoretracker.android.core.shop.ShopOfferFilter
import com.festivalscoretracker.android.core.shop.ShopSortChoice
import com.festivalscoretracker.android.core.shop.ShopViewMode
import com.festivalscoretracker.android.core.songs.SongCatalogBuckets
import com.festivalscoretracker.android.core.songs.SongFilter
import com.festivalscoretracker.android.core.songs.SongGeneralFilter
import com.festivalscoretracker.android.core.songs.SongPlayerScoreFilter
import com.festivalscoretracker.android.core.songs.SongSortMode
import com.festivalscoretracker.android.core.suggestions.SuggestionFilterSettings
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

// region Descriptor

/**
 * Stable DataStore codec for one page preference.
 *
 * @param decode Read and sanitize persisted values.
 * @param encode Write the value, removing the key when it is the default where practical.
 */
interface PagePreferenceCodec<T> {
    /** Decode from raw preferences, falling back to [defaultValue]. */
    fun decode(preferences: Preferences, defaultValue: T): T

    /** Encode [value] into mutable preferences. */
    fun encode(preferences: MutablePreferences, value: T)
}

/**
 * One typed page preference, including every DataStore key and its reset behaviour.
 *
 * @property name Stable catalog name.
 * @property keys Preferences keys owned by this entry (one entry may compose direction with sort).
 * @property defaultValue Default when absent or invalid.
 * @property codec Installed storage format.
 * @property profileReset Transformation applied on confirmed profile deselection, or null to keep it.
 * @property sanitizer Read-time sanitizer after the codec's format validation.
 */
data class PagePreference<T>(
    val name: String,
    val keys: List<Preferences.Key<*>>,
    val defaultValue: T,
    val codec: PagePreferenceCodec<T>,
    val profileReset: ((T) -> T)? = null,
    private val sanitizer: (T) -> T = { it },
) {
    init {
        require(name.isNotBlank()) { "Page preference name is required" }
        require(keys.isNotEmpty()) { "Page preference $name needs a DataStore key" }
        require(keys.map { SettingsRegistry.policy(it.name) }.distinct().size == 1) {
            "Page preference $name keys must have one reset policy"
        }
    }

    /** App Settings reset policy declared by [SettingsRegistry]. */
    val resetPolicy: ResetPolicy get() = SettingsRegistry.policy(keys.first().name)

    /**
     * Decode and sanitize the stored value.
     *
     * @param preferences Raw DataStore preferences.
     * @return Valid page choice.
     */
    fun decode(preferences: Preferences): T = sanitizer(codec.decode(preferences, defaultValue))

    /**
     * Encode a value into a DataStore edit.
     *
     * @param preferences Mutable preferences.
     * @param value New page choice.
     */
    fun encode(preferences: MutablePreferences, value: T) = codec.encode(preferences, value)
}

// endregion

// region Values

/**
 * Songs sort and direction stored as one preference.
 *
 * @property mode Sort field.
 * @property ascending Direction.
 */
data class SongSortPreference(val mode: SongSortMode = SongSortMode.Title, val ascending: Boolean = true) {
    /**
     * Apply the web's profile/input normalization.
     *
     * @param hasPlayer Whether a player is selected.
     * @param instrument Effective Songs instrument, or null.
     * @return A usable sort, otherwise Title ascending.
     */
    fun normalized(hasPlayer: Boolean, instrument: Instrument?): SongSortPreference =
        if ((mode.needsScores && !hasPlayer) || (mode.needsChart && instrument == null)) {
            SongSortPreference()
        } else {
            this
        }
}

/**
 * The General and instrument portions share one installed JSON blob.
 *
 * @property filter Instrument and intensity filter.
 * @property general Public catalogue filters.
 */
data class SongsFilterPreference(val filter: SongFilter = SongFilter(), val general: SongGeneralFilter = SongGeneralFilter())

/**
 * Score History sort and direction stored as one preference.
 *
 * @property mode Sort field.
 * @property ascending Direction.
 */
data class PlayerHistorySortPreference(
    val mode: PlayerScoreSortMode = PlayerScoreSortMode.Score,
    val ascending: Boolean = false,
)

// endregion

// region Catalog

/** The Android page-preference catalog. */
object PagePreferences : Iterable<PagePreference<*>> {
    private val JSON = Json { ignoreUnknownKeys = true }

    private val KEY_SONG_SORT = stringPreferencesKey(SettingsRegistry.SONG_SORT)
    private val KEY_SONG_SORT_ASCENDING = booleanPreferencesKey(SettingsRegistry.SONG_SORT_ASCENDING)
    private val KEY_SONG_FILTERS = stringPreferencesKey(SettingsRegistry.SONG_FILTERS)
    private val KEY_SONG_PLAYER_SCORE_FILTERS = stringPreferencesKey(SettingsRegistry.SONG_PLAYER_SCORE_FILTERS)
    private val KEY_SONG_METADATA_ORDER = stringPreferencesKey(SettingsRegistry.SONG_METADATA_ORDER)
    private val KEY_SHOP_VIEW_MODE = stringPreferencesKey(SettingsRegistry.SHOP_VIEW_MODE)
    private val KEY_SHOP_SORT = stringPreferencesKey(SettingsRegistry.SHOP_SORT)
    private val KEY_SHOP_SORT_ASCENDING = stringPreferencesKey(SettingsRegistry.SHOP_SORT_ASCENDING)
    private val KEY_SHOP_OFFER_FILTER = stringPreferencesKey(SettingsRegistry.SHOP_OFFER_FILTER)
    private val KEY_SUGGESTIONS_FILTER = stringPreferencesKey(SettingsRegistry.SUGGESTIONS_FILTER)
    private val KEY_LEADERBOARDS_RANK_BY = stringPreferencesKey(SettingsRegistry.LEADERBOARDS_RANK_BY)
    private val KEY_RIVALS_RANK_BY = stringPreferencesKey(SettingsRegistry.RIVALS_RANK_BY)
    private val KEY_HISTORY_SORT = stringPreferencesKey(SettingsRegistry.HISTORY_SORT)
    private val KEY_HISTORY_SORT_ASCENDING = booleanPreferencesKey(SettingsRegistry.HISTORY_SORT_ASCENDING)
    private val KEY_BAND_DETAIL_RANK_BY = stringPreferencesKey(SettingsRegistry.BAND_DETAIL_RANK_BY)
    private val KEY_RIVALRY_SORT = stringPreferencesKey(SettingsRegistry.RIVALRY_SORT)

    /** Songs sort + direction. */
    val songsSort = PagePreference(
        name = "songsSort",
        keys = listOf(KEY_SONG_SORT, KEY_SONG_SORT_ASCENDING),
        defaultValue = SongSortPreference(),
        codec = object : PagePreferenceCodec<SongSortPreference> {
            override fun decode(preferences: Preferences, defaultValue: SongSortPreference) =
                SongSortPreference(
                    SongSortMode.fromStored(preferences[KEY_SONG_SORT]),
                    preferences[KEY_SONG_SORT_ASCENDING] ?: true,
                )

            override fun encode(preferences: MutablePreferences, value: SongSortPreference) {
                preferences[KEY_SONG_SORT] = value.mode.name
                preferences[KEY_SONG_SORT_ASCENDING] = value.ascending
            }
        },
        profileReset = { if (it.mode.needsScores || it.mode.needsChart) SongSortPreference() else it },
    )

    /** Songs General + Selected Instrument filters (the same legacy JSON blob). */
    val songsFilters = PagePreference(
        name = "songsFilters",
        keys = listOf(KEY_SONG_FILTERS),
        defaultValue = SongsFilterPreference(),
        codec = object : PagePreferenceCodec<SongsFilterPreference> {
            override fun decode(preferences: Preferences, defaultValue: SongsFilterPreference) =
                decodePublic(preferences[KEY_SONG_FILTERS])

            override fun encode(preferences: MutablePreferences, value: SongsFilterPreference) {
                val encoded = encodePublic(value)
                if (encoded == null) preferences.remove(KEY_SONG_FILTERS) else preferences[KEY_SONG_FILTERS] = encoded
            }
        },
        profileReset = { SongsFilterPreference() },
    )

    /** Songs selected-player Score/FC and bucket predicates; corrupt data stays blocking. */
    val songsPlayerFilters = PagePreference<SongPlayerScoreFilter?>(
        name = "songsPlayerFilters",
        keys = listOf(KEY_SONG_PLAYER_SCORE_FILTERS),
        defaultValue = SongPlayerScoreFilter(),
        codec = object : PagePreferenceCodec<SongPlayerScoreFilter?> {
            override fun decode(preferences: Preferences, defaultValue: SongPlayerScoreFilter?) =
                SongPlayerScoreFilter.decodeSaved(preferences[KEY_SONG_PLAYER_SCORE_FILTERS])

            override fun encode(preferences: MutablePreferences, value: SongPlayerScoreFilter?) {
                val encoded = value?.encoded().orEmpty()
                if (encoded.isEmpty()) preferences.remove(KEY_SONG_PLAYER_SCORE_FILTERS) else preferences[KEY_SONG_PLAYER_SCORE_FILTERS] = encoded
            }
        },
        profileReset = { SongPlayerScoreFilter() },
    )

    /** Songs metadata display/sort priority. */
    val songsMetadataOrder = PagePreference(
        name = "songsMetadataOrder",
        keys = listOf(KEY_SONG_METADATA_ORDER),
        defaultValue = MetadataField.entries,
        codec = object : PagePreferenceCodec<List<MetadataField>> {
            override fun decode(preferences: Preferences, defaultValue: List<MetadataField>) =
                SettingsOrder.decode(preferences[KEY_SONG_METADATA_ORDER], MetadataField.entries, MetadataField::fromToken)

            override fun encode(preferences: MutablePreferences, value: List<MetadataField>) {
                val complete = SettingsOrder.normalize(value, MetadataField.entries)
                val encoded = if (complete == MetadataField.entries) null else SettingsOrder.encode(complete) { it.token }
                if (encoded == null) preferences.remove(KEY_SONG_METADATA_ORDER) else preferences[KEY_SONG_METADATA_ORDER] = encoded
            }
        },
    )

    /** Item Shop sort + direction. */
    val shopSort = PagePreference(
        name = "shopSort",
        keys = listOf(KEY_SHOP_SORT, KEY_SHOP_SORT_ASCENDING),
        defaultValue = ShopSortChoice(),
        codec = object : PagePreferenceCodec<ShopSortChoice> {
            override fun decode(preferences: Preferences, defaultValue: ShopSortChoice) =
                ShopSortChoice.decode(preferences[KEY_SHOP_SORT], preferences[KEY_SHOP_SORT_ASCENDING])

            override fun encode(preferences: MutablePreferences, value: ShopSortChoice) {
                if (value.mode == SongSortMode.Title) preferences.remove(KEY_SHOP_SORT) else preferences[KEY_SHOP_SORT] = value.mode.name
                if (value.ascending) preferences.remove(KEY_SHOP_SORT_ASCENDING) else preferences[KEY_SHOP_SORT_ASCENDING] = "false"
            }
        },
    )

    /** Item Shop New / Available / Leaving Tomorrow filter. */
    val shopOfferFilter = PagePreference(
        name = "shopOfferFilter",
        keys = listOf(KEY_SHOP_OFFER_FILTER),
        defaultValue = ShopOfferFilter(),
        codec = object : PagePreferenceCodec<ShopOfferFilter> {
            override fun decode(preferences: Preferences, defaultValue: ShopOfferFilter): ShopOfferFilter {
                val raw = preferences[KEY_SHOP_OFFER_FILTER] ?: return defaultValue
                return runCatching { JSON.decodeFromString(StoredShopOfferFilter.serializer(), raw) }
                    .map { ShopOfferFilter(it.new, it.available, it.leavingTomorrow) }
                    .getOrDefault(defaultValue)
            }

            override fun encode(preferences: MutablePreferences, value: ShopOfferFilter) {
                if (value == defaultValueForShopFilter) {
                    preferences.remove(KEY_SHOP_OFFER_FILTER)
                } else {
                    preferences[KEY_SHOP_OFFER_FILTER] = JSON.encodeToString(
                        StoredShopOfferFilter.serializer(),
                        StoredShopOfferFilter(value.new, value.available, value.leavingTomorrow),
                    )
                }
            }
        },
    )

    /** Item Shop Grid/List layout. */
    val shopViewMode = PagePreference(
        name = "shopViewMode",
        keys = listOf(KEY_SHOP_VIEW_MODE),
        defaultValue = ShopViewMode.Grid,
        codec = enumCodec(KEY_SHOP_VIEW_MODE, ShopViewMode.Grid) { raw -> ShopViewMode.entries.firstOrNull { it.name == raw } },
    )

    /** Suggestions filter. */
    val suggestionsFilter = PagePreference(
        name = "suggestionsFilter",
        keys = listOf(KEY_SUGGESTIONS_FILTER),
        defaultValue = SuggestionFilterSettings.DEFAULTS,
        codec = object : PagePreferenceCodec<SuggestionFilterSettings> {
            override fun decode(preferences: Preferences, defaultValue: SuggestionFilterSettings) =
                SuggestionFilterSettings.decodeSaved(preferences[KEY_SUGGESTIONS_FILTER])

            override fun encode(preferences: MutablePreferences, value: SuggestionFilterSettings) {
                val encoded = value.encoded()
                if (encoded.isEmpty()) preferences.remove(KEY_SUGGESTIONS_FILTER) else preferences[KEY_SUGGESTIONS_FILTER] = encoded
            }
        },
    )

    /** Shared Leaderboards / Full Rankings / Band Rankings Rank By request. */
    val leaderboardsRankBy = PagePreference(
        name = "leaderboardsRankBy",
        keys = listOf(KEY_LEADERBOARDS_RANK_BY),
        defaultValue = RankingMetric.DEFAULT,
        codec = enumCodec(KEY_LEADERBOARDS_RANK_BY, RankingMetric.DEFAULT, RankingMetric::fromWireId) { it.wireId },
    )

    /** Rivals hub Rank By request. */
    val rivalsRankBy = PagePreference(
        name = "rivalsRankBy",
        keys = listOf(KEY_RIVALS_RANK_BY),
        defaultValue = RivalRankMetric.TotalScore,
        codec = enumCodec(KEY_RIVALS_RANK_BY, RivalRankMetric.TotalScore, RivalRankMetric::fromWireId) { it.wireId },
    )

    /** Band detail Rank By request. */
    val bandDetailRankBy = PagePreference(
        name = "bandDetailRankBy",
        keys = listOf(KEY_BAND_DETAIL_RANK_BY),
        defaultValue = BandRankingMetric.DEFAULT,
        codec = enumCodec(KEY_BAND_DETAIL_RANK_BY, BandRankingMetric.DEFAULT, BandRankingMetric::fromWireId) { it.wireId },
    )

    /** Score History sort + direction. */
    val historySort = PagePreference(
        name = "historySort",
        keys = listOf(KEY_HISTORY_SORT, KEY_HISTORY_SORT_ASCENDING),
        defaultValue = PlayerHistorySortPreference(),
        codec = object : PagePreferenceCodec<PlayerHistorySortPreference> {
            override fun decode(preferences: Preferences, defaultValue: PlayerHistorySortPreference) =
                PlayerHistorySortPreference(
                    PlayerScoreSortMode.entries.firstOrNull { it.name == preferences[KEY_HISTORY_SORT] }
                        ?: PlayerScoreSortMode.Score,
                    preferences[KEY_HISTORY_SORT_ASCENDING] ?: false,
                )

            override fun encode(preferences: MutablePreferences, value: PlayerHistorySortPreference) {
                preferences[KEY_HISTORY_SORT] = value.mode.name
                preferences[KEY_HISTORY_SORT_ASCENDING] = value.ascending
            }
        },
    )

    /** Rivalry song ordering (an Android-native user choice, covered by R1). */
    val rivalrySort = PagePreference(
        name = "rivalrySort",
        keys = listOf(KEY_RIVALRY_SORT),
        defaultValue = RivalrySort.Category,
        codec = enumCodec(KEY_RIVALRY_SORT, RivalrySort.Category) { raw -> RivalrySort.entries.firstOrNull { it.name == raw } },
    )

    /** Every registered entry, once, in stable feature order. */
    val entries: List<PagePreference<*>> = listOf(
        songsSort,
        songsFilters,
        songsPlayerFilters,
        songsMetadataOrder,
        shopSort,
        shopOfferFilter,
        shopViewMode,
        suggestionsFilter,
        leaderboardsRankBy,
        rivalsRankBy,
        bandDetailRankBy,
        historySort,
        rivalrySort,
    )

    override fun iterator(): Iterator<PagePreference<*>> = entries.iterator()

    @Serializable
    private data class StoredPublic(
        val instrument: String? = null,
        val excludedIntensities: List<Int> = emptyList(),
        val inShop: Boolean = false,
        val leavingTomorrow: Boolean = false,
        val excludedDecades: List<Int> = emptyList(),
        val excludedDurations: List<Int> = emptyList(),
        val shopAvailable: Boolean? = null,
        val shopUnavailable: Boolean? = null,
        val doubleBassSupported: Boolean = true,
        val doubleBassUnsupported: Boolean = true,
    )

    @Serializable
    private data class StoredShopOfferFilter(val new: Boolean = true, val available: Boolean = true, val leavingTomorrow: Boolean = true)

    private val defaultValueForShopFilter = ShopOfferFilter()

    private fun encodePublic(value: SongsFilterPreference): String? {
        val filter = value.filter
        val general = value.general
        if (!filter.isActive && filter.excludedIntensities.isEmpty() && general == SongGeneralFilter()) return null
        return JSON.encodeToString(
            StoredPublic.serializer(),
            StoredPublic(
                instrument = filter.instrument?.wireId,
                excludedIntensities = filter.excludedIntensities.sorted(),
                excludedDecades = general.excludedDecades.sorted(),
                excludedDurations = general.excludedDurations.sorted(),
                shopAvailable = general.shopAvailable,
                shopUnavailable = general.shopUnavailable,
                doubleBassSupported = general.doubleBassSupported,
                doubleBassUnsupported = general.doubleBassUnsupported,
            ),
        )
    }

    private fun decodePublic(raw: String?): SongsFilterPreference {
        val stored = raw?.let { runCatching { JSON.decodeFromString(StoredPublic.serializer(), it) }.getOrNull() }
            ?: return SongsFilterPreference()
        val candidate = SongFilter(stored.instrument?.let(Instrument::fromWireId), stored.excludedIntensities.toSet())
        val valid = candidate.isValid && candidate.excludedIntensities.size == stored.excludedIntensities.size
        fun keys(values: List<Int>, check: (Int) -> Boolean): Set<Int> =
            values.toSet().takeIf { it.size == values.size && it.all(check) } ?: emptySet()
        val legacyAvailable = stored.inShop || stored.leavingTomorrow
        return SongsFilterPreference(
            filter = if (valid) candidate else SongFilter(candidate.instrument),
            general = SongGeneralFilter(
                excludedDecades = keys(stored.excludedDecades, SongCatalogBuckets::isDecade),
                excludedDurations = keys(stored.excludedDurations, SongCatalogBuckets::isDuration),
                shopAvailable = stored.shopAvailable ?: true,
                shopUnavailable = stored.shopUnavailable ?: !legacyAvailable,
                doubleBassSupported = stored.doubleBassSupported,
                doubleBassUnsupported = stored.doubleBassUnsupported,
            ),
        )
    }

    private fun <T : Enum<T>> enumCodec(
        key: Preferences.Key<String>,
        defaultValue: T,
        parse: (String?) -> T?,
    ): PagePreferenceCodec<T> = object : PagePreferenceCodec<T> {
        override fun decode(preferences: Preferences, defaultValue: T): T = parse(preferences[key]) ?: defaultValue

        override fun encode(preferences: MutablePreferences, value: T) {
            if (value == defaultValue) preferences.remove(key) else preferences[key] = value.name
        }
    }

    private fun <T> enumCodec(
        key: Preferences.Key<String>,
        defaultValue: T,
        parse: (String?) -> T?,
        encode: (T) -> String,
    ): PagePreferenceCodec<T> = object : PagePreferenceCodec<T> {
        override fun decode(preferences: Preferences, defaultValue: T): T = parse(preferences[key]) ?: defaultValue

        override fun encode(preferences: MutablePreferences, value: T) {
            if (value == defaultValue) preferences.remove(key) else preferences[key] = encode(value)
        }
    }
}

// endregion
