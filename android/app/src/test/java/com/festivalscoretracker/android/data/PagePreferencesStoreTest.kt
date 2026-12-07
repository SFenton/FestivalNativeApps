package com.festivalscoretracker.android.data

import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.mutablePreferencesOf
import androidx.datastore.preferences.core.stringPreferencesKey
import com.festivalscoretracker.android.core.bands.BandRankingMetric
import com.festivalscoretracker.android.core.model.Instrument
import com.festivalscoretracker.android.core.model.SelectedPlayer
import com.festivalscoretracker.android.core.bands.BandType
import com.festivalscoretracker.android.core.nav.DebugLaunch
import com.festivalscoretracker.android.core.profile.PlayerScoreSortMode
import com.festivalscoretracker.android.core.rankings.RankingMetric
import com.festivalscoretracker.android.core.rivals.RivalRankMetric
import com.festivalscoretracker.android.core.rivals.RivalrySort
import com.festivalscoretracker.android.core.settings.MetadataField
import com.festivalscoretracker.android.core.settings.PagePreference
import com.festivalscoretracker.android.core.settings.PagePreferences
import com.festivalscoretracker.android.core.settings.PlayerHistorySortPreference
import com.festivalscoretracker.android.core.settings.SettingsRegistry
import com.festivalscoretracker.android.core.settings.SongSortPreference
import com.festivalscoretracker.android.core.settings.SongsFilterPreference
import com.festivalscoretracker.android.core.shop.ShopOfferFilter
import com.festivalscoretracker.android.core.shop.ShopSortChoice
import com.festivalscoretracker.android.core.shop.ShopViewMode
import com.festivalscoretracker.android.core.songs.SongFilter
import com.festivalscoretracker.android.core.songs.SongGeneralFilter
import com.festivalscoretracker.android.core.songs.SongPlayerScoreFilter
import com.festivalscoretracker.android.core.songs.SongSortMode
import com.festivalscoretracker.android.core.suggestions.SuggestionFilterSettings
import com.festivalscoretracker.android.core.suggestions.SuggestionCategoryType
import com.festivalscoretracker.android.presentation.InMemoryPreferences
import com.festivalscoretracker.android.presentation.LoadState
import com.festivalscoretracker.android.presentation.ShellViewModel
import com.festivalscoretracker.android.presentation.SongsViewModel
import com.festivalscoretracker.android.presentation.bands.BandDetailViewModel
import com.festivalscoretracker.android.presentation.leaderboards.BandRankingsViewModel
import com.festivalscoretracker.android.presentation.leaderboards.FullRankingsViewModel
import com.festivalscoretracker.android.presentation.leaderboards.LeaderboardsViewModel
import com.festivalscoretracker.android.presentation.profile.PlayerHistoryViewModel
import com.festivalscoretracker.android.presentation.rivals.RivalDetailViewModel
import com.festivalscoretracker.android.presentation.rivals.RivalsHubViewModel
import com.festivalscoretracker.android.presentation.shop.ShopViewModel
import com.festivalscoretracker.android.presentation.suggestions.SuggestionsViewModel
import com.festivalscoretracker.android.core.service.ServiceRetryBackoff
import com.festivalscoretracker.android.data.rivals.RivalsRepository
import com.festivalscoretracker.android.data.songs.SongsPreferences
import com.festivalscoretracker.android.data.songs.watchDeselection
import com.festivalscoretracker.android.rankings.FakeReads
import com.festivalscoretracker.android.testing.Fixtures
import com.festivalscoretracker.android.testing.MainDispatcherRule
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PagePreferencesStoreTest {
    @get:Rule val temporary = TemporaryFolder()
    @get:Rule val main = MainDispatcherRule()

    private val songsFilter = SongsFilterPreference(
        SongFilter(Instrument.Lead, setOf(1, 3)),
        SongGeneralFilter(excludedDecades = setOf(1990), excludedDurations = setOf(2), shopUnavailable = false),
    )
    private val playerFilter = SongPlayerScoreFilter(hasFCs = setOf(Instrument.Lead), excludedStars = setOf(1))
    private val suggestion = SuggestionFilterSettings.DEFAULTS.withInstrument(Instrument.Bass, false)

    /** Exercise each entry using the same real persisted launch snapshot. */
    private suspend fun writeChoices(store: PagePreferencesStore) {
        store.set(PagePreferences.songsSort, SongSortPreference(SongSortMode.Score, false))
        store.set(PagePreferences.songsFilters, songsFilter)
        store.set(PagePreferences.songsPlayerFilters, playerFilter)
        store.set(PagePreferences.songsMetadataOrder, MetadataField.entries.reversed())
        store.set(PagePreferences.shopSort, ShopSortChoice(SongSortMode.Artist, false))
        store.set(PagePreferences.shopOfferFilter, ShopOfferFilter(new = false))
        store.set(PagePreferences.shopViewMode, ShopViewMode.List)
        store.set(PagePreferences.suggestionsFilter, suggestion)
        store.set(PagePreferences.leaderboardsRankBy, RankingMetric.Weighted)
        store.set(PagePreferences.rivalsRankBy, RivalRankMetric.FcRate)
        store.set(PagePreferences.bandDetailRankBy, BandRankingMetric.Adjusted)
        store.set(PagePreferences.historySort, PlayerHistorySortPreference(PlayerScoreSortMode.Date, true))
        store.set(PagePreferences.rivalrySort, RivalrySort.Closest)
    }

    private fun assertChoices(store: PagePreferencesStore) {
        assertEquals(SongSortPreference(SongSortMode.Score, false), store.current(PagePreferences.songsSort))
        assertEquals(songsFilter, store.current(PagePreferences.songsFilters))
        assertEquals(playerFilter, store.current(PagePreferences.songsPlayerFilters))
        assertEquals(MetadataField.entries.reversed(), store.current(PagePreferences.songsMetadataOrder))
        assertEquals(ShopSortChoice(SongSortMode.Artist, false), store.current(PagePreferences.shopSort))
        assertEquals(ShopOfferFilter(new = false), store.current(PagePreferences.shopOfferFilter))
        assertEquals(ShopViewMode.List, store.current(PagePreferences.shopViewMode))
        assertEquals(suggestion, store.current(PagePreferences.suggestionsFilter))
        assertEquals(RankingMetric.Weighted, store.current(PagePreferences.leaderboardsRankBy))
        assertEquals(RivalRankMetric.FcRate, store.current(PagePreferences.rivalsRankBy))
        assertEquals(BandRankingMetric.Adjusted, store.current(PagePreferences.bandDetailRankBy))
        assertEquals(PlayerHistorySortPreference(PlayerScoreSortMode.Date, true), store.current(PagePreferences.historySort))
        assertEquals(RivalrySort.Closest, store.current(PagePreferences.rivalrySort))
    }

    @Test
    fun allChoicesSurviveARealColdRelaunchAndSeedTheFirstRead() = runBlocking {
        val file = File(temporary.root, "settings.preferences_pb")
        val firstScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        try {
            val first = PagePreferencesStore(PreferenceDataStoreFactory.create(scope = firstScope, produceFile = { file }))
            writeChoices(first)
        } finally {
            firstScope.coroutineContext[Job]!!.cancelAndJoin()
        }
        val secondScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        try {
            val second = PagePreferencesStore(PreferenceDataStoreFactory.create(scope = secondScope, produceFile = { file }))
            second.loadLaunchSnapshot(5_000)
            assertChoices(second)
            assertEquals(songsFilter, second.flow(PagePreferences.songsFilters).first())
            assertEquals(ShopOfferFilter(new = false), second.flow(PagePreferences.shopOfferFilter).first())
        } finally {
            secondScope.coroutineContext[Job]!!.cancelAndJoin()
        }
    }

    @Test
    fun coldRelaunchSeedsEverySurfaceBeforeCollectorsRun() = runBlocking {
        val file = File(temporary.root, "surface.preferences_pb")
        val firstScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        try {
            val raw = PreferenceDataStoreFactory.create(scope = firstScope, produceFile = { file })
            writeChoices(PagePreferencesStore(raw))
            val settings = SettingsRepository(raw)
            settings.setSelectedPlayer(SelectedPlayer(Fixtures.ACCOUNT_A, "Synthetic Player"))
            settings.update { it.copy(experimentalRanks = true) }
        } finally {
            firstScope.coroutineContext[Job]!!.cancelAndJoin()
        }
        val secondScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        try {
            val raw = PreferenceDataStoreFactory.create(scope = secondScope, produceFile = { file })
            val settings = SettingsRepository(raw)
            val pages = settings.pagePreferences
            val launch = pages.loadLaunchSnapshot(5_000)
            val shell = ShellViewModel(settings, DebugLaunch.NONE, launch.settings)
            val savedSongs = SongsPreferences(settings)
            val backoff = ServiceRetryBackoff()
            val songs = SongsViewModel(
                { error("unexpected catalogue read") }, shell.settings, savedSongs.state, backoff = backoff,
                initialSettings = shell.settings.value, initialPreferences = savedSongs.current(launch.settings.visibleInstruments),
            )
            assertEquals(SongSortMode.Score, songs.uiState.value.sort)
            assertEquals(songsFilter, SongsFilterPreference(songs.uiState.value.prefs.filter, songs.uiState.value.prefs.general))
            assertEquals(playerFilter, songs.uiState.value.prefs.playerFilter)
            assertEquals(MetadataField.entries.reversed(), songs.uiState.value.prefs.metadataOrder)
            assertEquals(ShopViewMode.List, savedSongs.current(launch.settings.visibleInstruments).shopViewMode)
            val shop = ShopViewModel(
                flowOf(LoadState.Loading), { error("unexpected catalogue read") }, shell.settings, backoff,
                savedSort = pages.flow(PagePreferences.shopSort), savedFilter = pages.flow(PagePreferences.shopOfferFilter),
                initialSort = pages.current(PagePreferences.shopSort), initialFilter = pages.current(PagePreferences.shopOfferFilter),
            )
            assertEquals(ShopOfferFilter(new = false), shop.uiState.value.filter)
            assertEquals(ShopSortChoice(SongSortMode.Artist, false), shop.uiState.value.sort)
            val suggestions = SuggestionsViewModel(
                { error("unexpected catalogue read") }, { error("unexpected score read") }, { error("unexpected rivals read") },
                shell.settings, pages.flow(PagePreferences.suggestionsFilter), {}, backoff,
                initialFilter = pages.current(PagePreferences.suggestionsFilter),
            )
            assertEquals(suggestion, suggestions.uiState.value.filter)
            val reads = FakeReads().reads
            val overview = LeaderboardsViewModel(reads, shell.settings, pages.flow(PagePreferences.leaderboardsRankBy), {}, backoff,
                initialRankBy = pages.current(PagePreferences.leaderboardsRankBy), initialExperimentalRanks = true)
            val full = FullRankingsViewModel(Instrument.Lead, pages.current(PagePreferences.leaderboardsRankBy), reads,
                shell.settings, backoff, initialExperimentalRanks = true)
            val band = BandRankingsViewModel(BandType.Duets, pages.flow(PagePreferences.leaderboardsRankBy), flowOf(true), reads,
                backoff, initialRankBy = pages.current(PagePreferences.leaderboardsRankBy), initialExperimentalRanks = true)
            assertEquals(RankingMetric.Weighted, overview.metric.value)
            assertEquals(RankingMetric.Weighted, full.metric.value)
            assertEquals(BandRankingMetric.Weighted, band.metric.value)
            val repository = RivalsRepository(
                lists = { _, _ -> error("unexpected rivals read") },
                leaderboardLists = { _, _, _ -> error("unexpected rivals read") },
                details = { _, _, _, _ -> error("unexpected rivals read") },
                leaderboardDetails = { _, _, _, _ -> error("unexpected rivals read") },
            )
            val rivals = RivalsHubViewModel(Fixtures.ACCOUNT_A, emptySet(), repository, backoff, experimentalRanks = true,
                savedRankBy = pages.flow(PagePreferences.rivalsRankBy), initialRankBy = pages.current(PagePreferences.rivalsRankBy))
            assertEquals(RivalRankMetric.FcRate, rivals.rankBy.value)
            val rivalry = RivalDetailViewModel(Fixtures.ACCOUNT_A, "rival", null, null, false, emptySet(), repository,
                { error("unexpected catalogue read") }, backoff, savedSort = pages.flow(PagePreferences.rivalrySort),
                initialSort = pages.current(PagePreferences.rivalrySort))
            assertEquals(RivalrySort.Closest, rivalry.sort.value)
            val detail = BandDetailViewModel(null, null, { _, _ -> error("unexpected band read") },
                { _, _, _ -> error("unexpected history read") }, { _, _, _ -> error("unexpected songs read") },
                { error("unexpected catalogue read") }, backoff, flowOf(true),
                savedRankBy = pages.flow(PagePreferences.bandDetailRankBy),
                initialRankBy = pages.current(PagePreferences.bandDetailRankBy), initialExperimentalRanks = true)
            assertEquals(BandRankingMetric.Adjusted, detail.metric.value)
            val history = PlayerHistoryViewModel("song", Instrument.Lead, { _, _, _ -> error("unexpected history read") },
                { null }, shell.settings, backoff, savedSort = pages.flow(PagePreferences.historySort),
                initialSort = pages.current(PagePreferences.historySort))
            assertEquals(PlayerScoreSortMode.Date, history.state.value.sortMode)
            assertTrue(history.state.value.ascending)
        } finally {
            secondScope.coroutineContext[Job]!!.cancelAndJoin()
        }
    }

    @Test
    fun profileResetClearsOnlyDependentChoicesAndPreservesCatalogSorts() = runBlocking {
        val store = PagePreferencesStore(InMemoryPreferences())
        writeChoices(store)
        store.resetForProfileChange()
        assertEquals(SongSortPreference(), store.current(PagePreferences.songsSort))
        assertEquals(SongsFilterPreference(), store.current(PagePreferences.songsFilters))
        assertEquals(SongPlayerScoreFilter(), store.current(PagePreferences.songsPlayerFilters))
        assertEquals(ShopOfferFilter(new = false), store.current(PagePreferences.shopOfferFilter))
        assertEquals(RankingMetric.Weighted, store.current(PagePreferences.leaderboardsRankBy))
        assertEquals(suggestion, store.current(PagePreferences.suggestionsFilter))
        assertEquals(PlayerHistorySortPreference(PlayerScoreSortMode.Date, true), store.current(PagePreferences.historySort))
        assertEquals(RivalrySort.Closest, store.current(PagePreferences.rivalrySort))
        assertEquals(MetadataField.entries.reversed(), store.current(PagePreferences.songsMetadataOrder))
        assertEquals(ShopSortChoice(SongSortMode.Artist, false), store.current(PagePreferences.shopSort))
        assertEquals(ShopViewMode.List, store.current(PagePreferences.shopViewMode))
        assertEquals(RivalRankMetric.FcRate, store.current(PagePreferences.rivalsRankBy))
        assertEquals(BandRankingMetric.Adjusted, store.current(PagePreferences.bandDetailRankBy))
        store.set(PagePreferences.songsSort, SongSortPreference(SongSortMode.Year, false))
        store.resetForProfileChange()
        assertEquals(SongSortPreference(SongSortMode.Year, false), store.current(PagePreferences.songsSort))
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun playerDeselectionTriggersProfileResetButInitialAnonymousStateDoesNot() = runTest(main.dispatcher) {
        val settings = SettingsRepository(InMemoryPreferences())
        val pages = settings.pagePreferences
        writeChoices(pages)
        val player = MutableStateFlow<SelectedPlayer?>(null)
        SongsPreferences(settings).watchDeselection(backgroundScope, player)
        runCurrent()
        assertEquals(songsFilter, pages.current(PagePreferences.songsFilters))
        player.value = SelectedPlayer(Fixtures.ACCOUNT_A, "Synthetic Player")
        runCurrent()
        assertEquals(songsFilter, pages.current(PagePreferences.songsFilters))
        player.value = null
        runCurrent()
        assertEquals(SongsFilterPreference(), pages.current(PagePreferences.songsFilters))
        assertEquals(SongPlayerScoreFilter(), pages.current(PagePreferences.songsPlayerFilters))
        assertEquals(SongSortPreference(), pages.current(PagePreferences.songsSort))
        assertEquals(ShopOfferFilter(new = false), pages.current(PagePreferences.shopOfferFilter))
    }

    @Test
    fun registryResetClearsEveryPageEntryButNotOtherSettings() = runBlocking {
        val otherKey = booleanPreferencesKey(SettingsRegistry.REDUCE_MOTION)
        val raw = InMemoryPreferences(mutablePreferencesOf(otherKey to true))
        val store = PagePreferencesStore(raw)
        writeChoices(store)
        store.resetAppSettings()
        assertChoices(store)
        store.resetAll()
        PagePreferences.entries.forEach { entry ->
            assertEquals(entry.name, entry.defaultValue, store.current(entry))
            assertTrue(entry.keys.none { it in raw.current.asMap() })
        }
        assertEquals(true, raw.current[otherKey])
    }

    @Test
    fun compositeWritesReplaceBothSortAndDirection() = runBlocking {
        val raw = InMemoryPreferences()
        val store = PagePreferencesStore(raw)
        store.set(PagePreferences.shopSort, ShopSortChoice(SongSortMode.Artist, false))
        store.set(PagePreferences.shopSort, ShopSortChoice())
        assertEquals(ShopSortChoice(), store.current(PagePreferences.shopSort))
        assertNull(raw.current[stringPreferencesKey(SettingsRegistry.SHOP_SORT)])
        assertNull(raw.current[stringPreferencesKey(SettingsRegistry.SHOP_SORT_ASCENDING)])
        store.set(PagePreferences.historySort, PlayerHistorySortPreference(PlayerScoreSortMode.Date, true))
        store.set(PagePreferences.historySort, PlayerHistorySortPreference(PlayerScoreSortMode.Accuracy, false))
        assertEquals(PlayerHistorySortPreference(PlayerScoreSortMode.Accuracy, false), store.current(PagePreferences.historySort))
        assertFalse(raw.current[booleanPreferencesKey(SettingsRegistry.HISTORY_SORT_ASCENDING)]!!)
    }

    @Test
    fun corruptPlayerFilterStaysBlockedUntilExplicitReset() = runBlocking {
        val raw = InMemoryPreferences(mutablePreferencesOf(stringPreferencesKey(SettingsRegistry.SONG_PLAYER_SCORE_FILTERS) to "{"))
        val settings = SettingsRepository(raw)
        settings.pagePreferences.loadLaunchSnapshot(1_000)
        val songs = SongsPreferences(settings)
        assertNull(songs.current(Instrument.entries.toSet()).playerFilter)
        songs.clearFilters()
        assertEquals(SongPlayerScoreFilter(), songs.current(Instrument.entries.toSet()).playerFilter)
    }

    @Test
    fun malformedAndUnknownValuesAreSanitizedIncludingBlockingPlayerFilters() {
        fun <T> invalid(entry: PagePreference<T>, raw: String, expected: T = entry.defaultValue) {
            val key = stringPreferencesKey(entry.keys.first().name)
            assertEquals(entry.name, expected, entry.decode(mutablePreferencesOf(key to raw)))
        }
        invalid(PagePreferences.songsSort, "unknown")
        invalid(PagePreferences.songsFilters, "{")
        invalid(PagePreferences.songsPlayerFilters, "{", null)
        invalid(PagePreferences.songsMetadataOrder, "unknown")
        invalid(PagePreferences.shopSort, "unknown")
        invalid(PagePreferences.shopOfferFilter, "{")
        invalid(PagePreferences.shopViewMode, "unknown")
        invalid(PagePreferences.suggestionsFilter, "{")
        invalid(PagePreferences.leaderboardsRankBy, "unknown")
        invalid(PagePreferences.rivalsRankBy, "unknown")
        invalid(PagePreferences.bandDetailRankBy, "unknown")
        invalid(PagePreferences.historySort, "unknown")
        invalid(PagePreferences.rivalrySort, "unknown")
        val raw = """{"instrument":"unknown","excludedIntensities":[99],"excludedDecades":[1991],"excludedDurations":[99]}"""
        invalid(PagePreferences.songsFilters, raw)
        val type = SuggestionCategoryType.entries.first().key
        val suggestions = """{"instrumentOff":["Solo_Bass","unknown"],"globalTypeOff":["$type","unknown"],"perInstrumentTypeOff":["Solo_Bass|$type","unknown|$type","Solo_Bass|unknown"]}"""
        invalid(
            PagePreferences.suggestionsFilter, suggestions,
            SuggestionFilterSettings(setOf("Solo_Bass"), setOf(type), setOf("Solo_Bass|$type")),
        )
        assertEquals(SongSortPreference(), SongSortPreference(SongSortMode.Score, false).normalized(false, Instrument.Lead))
        assertEquals(SongSortPreference(), SongSortPreference(SongSortMode.Intensity, false).normalized(true, null))
        assertNull(songsFilter.filter.scopedTo(setOf(Instrument.Bass)).instrument)
    }
}
