package com.festivalscoretracker.android.data.songs

import com.festivalscoretracker.android.core.model.Instrument
import com.festivalscoretracker.android.core.model.SelectedPlayer
import com.festivalscoretracker.android.core.settings.MetadataField
import com.festivalscoretracker.android.core.settings.PagePreferences
import com.festivalscoretracker.android.core.settings.SettingsOrder
import com.festivalscoretracker.android.core.settings.SettingsRegistry
import com.festivalscoretracker.android.core.shop.ShopSortChoice
import com.festivalscoretracker.android.core.songs.SongFilter
import com.festivalscoretracker.android.core.songs.SongPlayerScoreFilter
import com.festivalscoretracker.android.core.songs.SongCatalogBuckets
import com.festivalscoretracker.android.core.songs.SongGeneralFilter
import com.festivalscoretracker.android.core.songs.SongSortMode
import com.festivalscoretracker.android.data.SettingsRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import androidx.datastore.preferences.core.mutablePreferencesOf
import androidx.datastore.preferences.core.stringPreferencesKey

/** Backwards-compatible source name for the shared Shop view-mode model. */
typealias ShopViewMode = com.festivalscoretracker.android.core.shop.ShopViewMode

// region Model

/**
 * Saved Songs filter state.
 *
 * @property filter Public chart and Song Intensity filter (Selected Instrument Filters; player only).
 * @property general Public General filters (Year, Duration, Item Shop, Double Bass).
 * @property playerFilter Selected-player filter, or null when the saved value is corrupt
 *   (the list is blocked until an explicit Reset).
 * @property shopViewMode Item Shop layout.
 * @property shopSort Item Shop sort (issue #379).
 * @property metadataOrder Metadata sort priority (row order while independent visual order is off).
 */
data class SongsPreferencesState(
    val filter: SongFilter = SongFilter(),
    val general: SongGeneralFilter = SongGeneralFilter(),
    val playerFilter: SongPlayerScoreFilter? = SongPlayerScoreFilter(),
    val shopViewMode: ShopViewMode = ShopViewMode.Grid,
    val metadataOrder: List<MetadataField> = MetadataField.entries,
    val shopSort: ShopSortChoice = ShopSortChoice(),
) {
    /**
     * Whether any saved filter applies (gold filter icon, web `isFilterActive`): General
     * filters always (Item Shop only while shown); the instrument and player filters only
     * with a selected player.
     *
     * @param hasPlayer A player is selected.
     * @param hideShop Item Shop hidden in Settings.
     * @return True when the icon should show an active filter.
     */
    fun filterActive(hasPlayer: Boolean, hideShop: Boolean): Boolean =
        general.isActive(shopVisible = !hideShop) || (hasPlayer && (filter.isActive || playerFilter?.appliesTo(filter.instrument) == true))

    /**
     * Spoken state of the Filter button (issue #181), so TalkBack hears what the gold tint shows:
     * "No filters", or "Filters on: " and the applied groups in sheet order (Year, Duration,
     * Item Shop, Double Bass, then with a player Score & FC and Selected Instrument). Same
     * vocabulary as the Item Shop Filter (issue #145); "No filters" exactly when [filterActive] is false.
     *
     * @param hasPlayer A player is selected.
     * @param hideShop Item Shop hidden in Settings.
     * @return The button's state description.
     */
    fun filterStateDescription(hasPlayer: Boolean, hideShop: Boolean): String {
        val groups = listOfNotNull(
            "Year".takeIf { general.excludedDecades.isNotEmpty() },
            "Duration".takeIf { general.excludedDurations.isNotEmpty() },
            "Item Shop".takeIf { !hideShop && general.shopActive },
            "Double Bass".takeIf { !general.doubleBassSupported || !general.doubleBassUnsupported },
            "Score & FC".takeIf { hasPlayer && playerFilter?.hasChecks == true },
            "Selected Instrument".takeIf { hasPlayer && filter.isActive },
        )
        return if (groups.isEmpty()) "No filters" else "Filters on: " + groups.joinToString(", ")
    }
}

// endregion

// region Store

/**
 * Songs-owned persisted state on the shared settings DataStore (`fst.songs.*`,
 * `fst.shop.viewMode`, `fst.shop.sort`, `fst.shop.sortAscending`, all
 * [com.festivalscoretracker.android.core.settings.ResetPolicy.Kept]).
 *
 * @property settings Shared repository.
 */
class SongsPreferences(private val settings: SettingsRepository) {
    private val pages = settings.pagePreferences

    /** Current saved state. */
    private val storedState: Flow<SongsPreferencesState> = combine(
        pages.flow(PagePreferences.songsFilters),
        pages.flow(PagePreferences.songsPlayerFilters),
        pages.flow(PagePreferences.shopViewMode),
        pages.flow(PagePreferences.songsMetadataOrder),
        pages.flow(PagePreferences.shopSort),
    ) { filters, player, view, order, sort ->
        SongsPreferencesState(
            filter = filters.filter,
            general = filters.general,
            playerFilter = player,
            shopViewMode = view,
            metadataOrder = order,
            shopSort = sort,
        )
    }

    /** Current saved state; consumers scope hidden charts to the live Settings choice. */
    val state: Flow<SongsPreferencesState> = storedState

    /**
     * Read the seeded launch value for a first-frame consumer.
     *
     * @param visibleInstruments Current Settings-visible charts.
     * @return Launch/current Songs preference state.
     */
    fun current(visibleInstruments: Set<Instrument>): SongsPreferencesState {
        val filters = pages.current(PagePreferences.songsFilters)
        return SongsPreferencesState(
            filter = filters.filter.scopedTo(visibleInstruments),
            general = filters.general,
            playerFilter = pages.current(PagePreferences.songsPlayerFilters),
            shopViewMode = pages.current(PagePreferences.shopViewMode),
            metadataOrder = pages.current(PagePreferences.songsMetadataOrder),
            shopSort = pages.current(PagePreferences.shopSort),
        )
    }

    /**
     * Apply a filter draft.
     *
     * @param filter Public filter.
     * @param general General filters.
     * @param playerFilter Player filter (already scoped to visible charts).
     */
    suspend fun setFilters(filter: SongFilter, general: SongGeneralFilter, playerFilter: SongPlayerScoreFilter) {
        pages.set(
            PagePreferences.songsFilters,
            com.festivalscoretracker.android.core.settings.SongsFilterPreference(filter, general),
        )
        pages.set(PagePreferences.songsPlayerFilters, playerFilter)
    }

    /** Clear every filter (the explicit Reset that also repairs a corrupt saved filter). */
    suspend fun clearFilters() {
        pages.reset(PagePreferences.songsFilters)
        pages.reset(PagePreferences.songsPlayerFilters)
    }

    /**
     * Reset Songs for a deselected profile (web `resetSongSettingsForDeselect`, issue #359):
     * every filter (score predicates, Selected Instrument Filters and General) returns to its
     * default, and a sort that needs the selected player or a single instrument falls back to
     * Title ascending (web `normalizeSongSettings`), so no "paused" notice outlives the profile.
     * Metadata order and Item Shop layout stay.
     */
    suspend fun resetForDeselect() {
        pages.resetForProfileChange()
    }

    /**
     * Persist the metadata sort priority (the default order is stored as absent).
     *
     * @param order Every field once.
     */
    suspend fun setMetadataOrder(order: List<MetadataField>) {
        pages.set(PagePreferences.songsMetadataOrder, SettingsOrder.normalize(order, MetadataField.entries))
    }

    /**
     * Persist the Item Shop layout.
     *
     * @param mode Layout.
     */
    suspend fun setShopViewMode(mode: ShopViewMode) {
        pages.set(PagePreferences.shopViewMode, mode)
    }

    /**
     * Persist the Item Shop sort (the default Title ascending is stored as absent).
     *
     * @param sort Sort choice.
     */
    suspend fun setShopSort(sort: ShopSortChoice) {
        pages.set(PagePreferences.shopSort, sort)
    }

    companion object {
        /**
         * Encode the public filters, or null for defaults.
         *
         * @param filter Public filter.
         * @param general General filters.
         * @return JSON or null.
         */
        internal fun encodePublic(filter: SongFilter, general: SongGeneralFilter): String? {
            val preferences = mutablePreferencesOf()
            PagePreferences.songsFilters.encode(
                preferences,
                com.festivalscoretracker.android.core.settings.SongsFilterPreference(filter, general),
            )
            return preferences[stringPreferencesKey(SettingsRegistry.SONG_FILTERS)]
        }

        /**
         * Decode public filters; anything invalid falls back to defaults (they gate nothing
         * unsafe). A malformed Song Intensity, Year or Duration list drops only that section.
         *
         * @param raw Stored JSON.
         * @return Filter and General filters.
         */
        internal fun decodePublic(raw: String?): Pair<SongFilter, SongGeneralFilter> {
            val preferences = mutablePreferencesOf()
            if (raw != null) preferences[stringPreferencesKey(SettingsRegistry.SONG_FILTERS)] = raw
            return PagePreferences.songsFilters.decode(preferences).let { it.filter to it.general }
        }
    }
}

// endregion

// region Deselection

/**
 * Whether a profile change resets Songs (web `shouldResetSongSettingsForProfileChange`): only
 * when a selected profile goes away. A player-to-player switch keeps the settings; Android
 * selects players only, so the web's player↔band type change cannot occur.
 *
 * @param previous Profile before the change.
 * @param next Profile after the change.
 * @return True when [SongsPreferences.resetForDeselect] applies.
 */
internal fun shouldResetSongsForProfileChange(previous: SelectedPlayer?, next: SelectedPlayer?): Boolean =
    previous != null && next == null

/**
 * Reset Songs filters and player/instrument sorts when the selected player is deselected
 * ([shouldResetSongsForProfileChange], [SongsPreferences.resetForDeselect]).
 *
 * @receiver Songs preferences.
 * @param scope Process-lifetime scope.
 * @param players Effective selected-player stream.
 */
fun SongsPreferences.watchDeselection(scope: CoroutineScope, players: Flow<SelectedPlayer?>) {
    scope.launch {
        var previous: SelectedPlayer? = null
        players.collect { player ->
            if (shouldResetSongsForProfileChange(previous, player)) resetForDeselect()
            previous = player
        }
    }
}

// endregion
