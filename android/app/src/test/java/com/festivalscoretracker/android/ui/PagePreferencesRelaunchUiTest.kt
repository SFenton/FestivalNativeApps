package com.festivalscoretracker.android.ui

import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertContentDescriptionEquals
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.festivalscoretracker.android.AppContainer
import com.festivalscoretracker.android.core.model.SelectedPlayer
import com.festivalscoretracker.android.core.nav.AppRoute
import com.festivalscoretracker.android.core.nav.BandRankingsRoute
import com.festivalscoretracker.android.core.nav.DebugLaunch
import com.festivalscoretracker.android.core.nav.FullRankingsRoute
import com.festivalscoretracker.android.core.nav.PlayerHistoryRoute
import com.festivalscoretracker.android.core.nav.ShopRoute
import com.festivalscoretracker.android.core.profile.PlayerScoreSortMode
import com.festivalscoretracker.android.core.rankings.RankingMetric
import com.festivalscoretracker.android.core.settings.PagePreferences
import com.festivalscoretracker.android.core.settings.PlayerHistorySortPreference
import com.festivalscoretracker.android.core.shop.ShopOfferFilter
import com.festivalscoretracker.android.data.PagePreferencesStore
import com.festivalscoretracker.android.data.SettingsRepository
import com.festivalscoretracker.android.testing.FakeTransport
import com.festivalscoretracker.android.testing.Fixtures
import com.festivalscoretracker.android.testing.ProfileFixtures
import com.festivalscoretracker.android.testing.RankingsFixtures
import com.festivalscoretracker.android.testing.SongsFixtures
import com.festivalscoretracker.android.ui.shell.FestivalApp
import java.io.File
import java.time.Duration
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(AndroidJUnit4::class)
@Config(qualifiers = "w411dp-h891dp-xxhdpi")
class PagePreferencesRelaunchUiTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    @get:Rule val temporary = TemporaryFolder()
    private var scope: CoroutineScope? = null
    private val file by lazy { File(temporary.root, "settings.preferences_pb") }
    private val transport = RankingsFixtures.install(FakeTransport.standard().apply {
        on("/api/songs", headers = mapOf("X-FST-Publication-Id" to "7")) { Fixtures.songsJson.replace("\"alpha-512.jpg\"", "null") }
        on("/api/shop", headers = mapOf("X-FST-Publication-Id" to "7")) { SongsFixtures.shopJson.replace("\"b.jpg\"", "null") }
        ProfileFixtures.register(this)
    })

    @After
    fun closeStore() {
        runBlocking { scope?.coroutineContext?.get(Job)?.cancelAndJoin() }
    }

    /** Persist choices, close the first DataStore, and seed a fresh app from the same file. */
    private fun launch(route: AppRoute, reset: Boolean = false, profile: SelectedPlayer? = null): AppContainer {
        val firstScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        runBlocking {
            try {
                val raw = PreferenceDataStoreFactory.create(scope = firstScope, produceFile = { file })
                val store = PagePreferencesStore(raw)
                store.set(PagePreferences.shopOfferFilter, ShopOfferFilter(new = false))
                store.set(PagePreferences.historySort, PlayerHistorySortPreference(PlayerScoreSortMode.Date, true))
                store.set(PagePreferences.leaderboardsRankBy, RankingMetric.Weighted)
                SettingsRepository(raw).update { it.copy(experimentalRanks = true) }
            } finally {
                firstScope.coroutineContext[Job]!!.cancelAndJoin()
            }
        }
        val secondScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        scope = secondScope
        val raw = PreferenceDataStoreFactory.create(scope = secondScope, produceFile = { file })
        val parsed = DebugLaunch.parse(if (reset) mapOf("FST_DEBUG_RESET_PAGE_PREFERENCES" to "1") else emptyMap())
        val debug = parsed.copy(route = route, profile = profile, stillBackground = true)
        val container = AppContainer(rule.activity, OkHttpClient(), debug, transport = transport, settingsStore = raw)
        val snapshot = runBlocking { container.loadLaunchSnapshot(5_000) }
        rule.setContent { FestivalApp(container, debug, launchSnapshot = snapshot) }
        return container
    }

    private fun waitForTag(tag: String) {
        rule.waitUntil(10_000) {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(100))
            rule.waitForIdle()
            rule.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty()
        }
    }

    @Test
    fun shopRestoresFilterWithAccessibleStateOnFirstShownFrame() {
        val container = launch(ShopRoute)
        assertEquals(ShopOfferFilter(new = false), container.pagePreferences.current(PagePreferences.shopOfferFilter))
        waitForTag("fst.shop.filter.open")
        val button = rule.onNodeWithTag("fst.shop.filter.open")
        button.assertContentDescriptionEquals("Filter Item Shop")
        assertEquals("Filters on: hiding New", button.fetchSemanticsNode().config.getOrNull(SemanticsProperties.StateDescription))
    }

    @Test
    fun historyRestoresSortWithAccessibleDescription() {
        val player = SelectedPlayer(Fixtures.ACCOUNT_A, "Synthetic Player")
        val container = launch(PlayerHistoryRoute("s-alpha", "Solo_Guitar"), profile = player)
        assertEquals(PlayerHistorySortPreference(PlayerScoreSortMode.Date, true), container.pagePreferences.current(PagePreferences.historySort))
        waitForTag("fst.history.sort.open")
        rule.onNodeWithTag("fst.history.sort.open").assertContentDescriptionEquals("Sort by Date, ascending")
    }

    @Test
    fun debugResetClearsRegistryBeforeLaunchSnapshot() {
        val container = launch(ShopRoute, reset = true)
        PagePreferences.entries.forEach { assertEquals(it.name, it.defaultValue, container.pagePreferences.current(it)) }
        waitForTag("fst.shop.filter.open")
        assertEquals("No filters", rule.onNodeWithTag("fst.shop.filter.open").fetchSemanticsNode().config.getOrNull(SemanticsProperties.StateDescription))
    }

    @Test
    fun fullRankingsRouteWinsWithoutWritingTheSavedMetric() {
        val container = launch(FullRankingsRoute("Solo_Guitar", rankBy = "fcrate"))
        waitForTag("fst.rankings.row.${RankingsFixtures.accountId(1)}")
        val calls = transport.requests.filter { it.url.contains("/api/rankings/Solo_Guitar?") }
        assertTrue(calls.isNotEmpty())
        assertTrue(calls.all { it.url.contains("rankBy=fcrate") })
        assertEquals(RankingMetric.Weighted, container.pagePreferences.current(PagePreferences.leaderboardsRankBy))
    }

    @Test
    fun fullRankingsWithoutRouteUsesSavedMetricFromFirstRequest() {
        val container = launch(FullRankingsRoute("Solo_Guitar"))
        waitForTag("fst.rankings.row.${RankingsFixtures.accountId(1)}")
        val calls = transport.requests.filter { it.url.contains("/api/rankings/Solo_Guitar?") }
        assertTrue(calls.isNotEmpty())
        assertTrue(calls.all { it.url.contains("rankBy=weighted") })
        assertEquals(RankingMetric.Weighted, container.pagePreferences.current(PagePreferences.leaderboardsRankBy))
    }

    @Test
    fun bandRankingsRouteWinsWithoutWritingTheSavedMetric() {
        val container = launch(BandRankingsRoute("Band_Duets", rankBy = "fcrate"))
        waitForTag("fst.band-rankings.row.${RankingsFixtures.accountId(1001)}:${RankingsFixtures.accountId(2001)}")
        val calls = transport.requests.filter { it.url.contains("/api/rankings/bands/Band_Duets?") }
        assertTrue(calls.isNotEmpty())
        assertTrue(calls.all { it.url.contains("rankBy=fcrate") })
        assertEquals(RankingMetric.Weighted, container.pagePreferences.current(PagePreferences.leaderboardsRankBy))
    }

    @Test
    fun bandRankingsWithoutRouteUsesSavedMetricFromFirstRequest() {
        val container = launch(BandRankingsRoute("Band_Duets"))
        waitForTag("fst.band-rankings.row.${RankingsFixtures.accountId(1001)}:${RankingsFixtures.accountId(2001)}")
        val calls = transport.requests.filter { it.url.contains("/api/rankings/bands/Band_Duets?") }
        assertTrue(calls.isNotEmpty())
        assertTrue(calls.all { it.url.contains("rankBy=weighted") })
        assertEquals(RankingMetric.Weighted, container.pagePreferences.current(PagePreferences.leaderboardsRankBy))
    }
}
