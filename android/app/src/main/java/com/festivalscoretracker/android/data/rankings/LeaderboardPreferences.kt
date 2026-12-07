package com.festivalscoretracker.android.data.rankings

import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.stringPreferencesKey
import com.festivalscoretracker.android.core.rankings.RankingMetric
import com.festivalscoretracker.android.core.settings.PagePreferences
import com.festivalscoretracker.android.core.settings.SettingsRegistry
import com.festivalscoretracker.android.data.PagePreferencesStore
import kotlinx.coroutines.flow.Flow

// region Leaderboard preferences

/**
 * The persisted Leaderboards Rank By choice (web `fst:leaderboardSettings`,
 * Apple `fst.leaderboards.rankBy`), stored in the shared settings DataStore under
 * its own key so it survives cold starts without touching `AppSettings`.
 *
 * @param store Shared preferences store.
 */
class LeaderboardPreferences(private val pages: PagePreferencesStore) {
    /** Compatibility constructor for direct data-layer tests and existing callers. */
    constructor(store: DataStore<Preferences>) : this(PagePreferencesStore(store))

    /** Current metric; unknown or missing values fall back to Total Score. */
    val rankBy: Flow<RankingMetric> = pages.flow(PagePreferences.leaderboardsRankBy)

    /** Rank By from the seeded launch/current snapshot. */
    val currentRankBy: RankingMetric get() = pages.current(PagePreferences.leaderboardsRankBy)

    /**
     * Persist the Rank By choice.
     *
     * @param metric Selected metric.
     */
    suspend fun setRankBy(metric: RankingMetric) {
        pages.set(PagePreferences.leaderboardsRankBy, metric)
    }

    companion object {
        internal val KEY_RANK_BY = stringPreferencesKey(SettingsRegistry.LEADERBOARDS_RANK_BY)
    }
}

// endregion
