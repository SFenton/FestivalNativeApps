package com.festivalscoretracker.android.rankings

import com.festivalscoretracker.android.core.bands.BandRankingMetric
import com.festivalscoretracker.android.core.bands.BandType
import com.festivalscoretracker.android.core.model.Instrument
import com.festivalscoretracker.android.core.rankings.RankingMetric
import com.festivalscoretracker.android.core.service.ServiceRetryBackoff
import com.festivalscoretracker.android.core.settings.AppSettings
import com.festivalscoretracker.android.core.settings.PagePreferences
import com.festivalscoretracker.android.data.PagePreferencesStore
import com.festivalscoretracker.android.presentation.InMemoryPreferences
import com.festivalscoretracker.android.presentation.leaderboards.BandRankingsViewModel
import com.festivalscoretracker.android.presentation.leaderboards.FullRankingsViewModel
import com.festivalscoretracker.android.testing.MainDispatcherRule
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PagePreferenceRankingTest {
    @get:Rule val main = MainDispatcherRule()

    @Test
    fun fullRankingGatingKeepsSavedRequestAndPickerPersists() = runTest(main.dispatcher) {
        val store = PagePreferencesStore(InMemoryPreferences())
        store.set(PagePreferences.leaderboardsRankBy, RankingMetric.Weighted)
        val settings = MutableStateFlow<AppSettings?>(AppSettings(experimentalRanks = false))
        val model = FullRankingsViewModel(
            Instrument.Lead, store.current(PagePreferences.leaderboardsRankBy),
            FakeReads().reads, settings, ServiceRetryBackoff(),
            persistMetric = { store.set(PagePreferences.leaderboardsRankBy, it) },
        )
        assertEquals(RankingMetric.TotalScore, model.metric.value)
        assertEquals(RankingMetric.Weighted, model.requestedMetric.value)
        advanceUntilIdle()
        assertEquals(RankingMetric.TotalScore, model.metric.value)
        assertEquals(RankingMetric.Weighted, model.requestedMetric.value)
        assertEquals(RankingMetric.Weighted, store.current(PagePreferences.leaderboardsRankBy))
        settings.value = AppSettings(experimentalRanks = true)
        advanceUntilIdle()
        assertEquals(RankingMetric.Weighted, model.metric.value)
        model.selectMetric(RankingMetric.FcRate)
        advanceUntilIdle()
        assertEquals(RankingMetric.FcRate, store.current(PagePreferences.leaderboardsRankBy))
        settings.value = AppSettings(experimentalRanks = false)
        advanceUntilIdle()
        assertEquals(RankingMetric.TotalScore, model.metric.value)
        assertEquals(RankingMetric.FcRate, model.requestedMetric.value)
        assertEquals(RankingMetric.FcRate, store.current(PagePreferences.leaderboardsRankBy))
        settings.value = AppSettings(experimentalRanks = true)
        advanceUntilIdle()
        assertEquals(RankingMetric.FcRate, model.metric.value)
    }

    @Test
    fun bandRankingRouteAndGatingDoNotOverwriteSavedMetric() = runTest(main.dispatcher) {
        val store = PagePreferencesStore(InMemoryPreferences())
        store.set(PagePreferences.leaderboardsRankBy, RankingMetric.Weighted)
        val experimental = MutableStateFlow(false)
        val model = BandRankingsViewModel(
            BandType.Duets, flowOf(RankingMetric.FcRate), experimental, FakeReads().reads, ServiceRetryBackoff(),
            initialRankBy = RankingMetric.FcRate,
            persistMetric = { store.set(PagePreferences.leaderboardsRankBy, it) },
        )
        assertEquals(BandRankingMetric.TotalScore, model.metric.value)
        advanceUntilIdle()
        assertEquals(RankingMetric.Weighted, store.current(PagePreferences.leaderboardsRankBy))
        experimental.value = true
        advanceUntilIdle()
        assertEquals(BandRankingMetric.FcRate, model.metric.value)
        assertEquals(RankingMetric.Weighted, store.current(PagePreferences.leaderboardsRankBy))
        model.selectMetric(BandRankingMetric.Adjusted)
        advanceUntilIdle()
        assertEquals(RankingMetric.Adjusted, store.current(PagePreferences.leaderboardsRankBy))
        experimental.value = false
        advanceUntilIdle()
        assertEquals(BandRankingMetric.TotalScore, model.metric.value)
        assertEquals(RankingMetric.Adjusted, store.current(PagePreferences.leaderboardsRankBy))
    }
}
