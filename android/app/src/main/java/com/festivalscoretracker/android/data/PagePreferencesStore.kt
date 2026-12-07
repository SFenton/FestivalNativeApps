package com.festivalscoretracker.android.data

import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.MutablePreferences
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import com.festivalscoretracker.android.core.settings.AppSettings
import com.festivalscoretracker.android.core.settings.PagePreference
import com.festivalscoretracker.android.core.settings.PagePreferences
import com.festivalscoretracker.android.core.settings.ResetPolicy
import java.io.IOException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.withTimeoutOrNull

// region Launch snapshot

/**
 * First-launch settings decoded from the same DataStore read as every page preference.
 *
 * @property settings Application settings shown on the first shell composition.
 */
data class PagePreferencesLaunchSnapshot(val settings: AppSettings)

// endregion

// region Store

/**
 * Typed registry-backed page preferences on the shared `fst_settings` DataStore.
 *
 * @param store Shared preferences store.
 */
class PagePreferencesStore(private val store: DataStore<Preferences>) {
    @Volatile
    private var snapshot: Preferences? = null

    private val safeData: Flow<Preferences> = store.data
        .catch { error -> if (error is IOException) emit(emptyPreferences()) else throw error }

    /**
     * Read Settings and page preferences in one launch step, seeding [current] for
     * first-frame consumers. A timeout uses defaults rather than holding the splash forever.
     *
     * @param timeoutMillis Maximum launch read duration.
     * @return Seeded application settings.
     */
    suspend fun loadLaunchSnapshot(timeoutMillis: Long): PagePreferencesLaunchSnapshot {
        val preferences = withTimeoutOrNull(timeoutMillis) { safeData.first() } ?: emptyPreferences()
        snapshot = preferences
        return PagePreferencesLaunchSnapshot(SettingsRepository.decode(preferences))
    }

    /**
     * Observe a registered preference. A seeded launch value emits before the live store,
     * so route ViewModels never need to invent a separate loading state.
     *
     * @param preference Catalog descriptor.
     * @return Sanitized preference stream.
     */
    fun <T> flow(preference: PagePreference<T>): Flow<T> {
        requireRegistered(preference)
        val live = safeData.map { preferences ->
            snapshot = preferences
            preference.decode(preferences)
        }
        val seeded = snapshot
        return if (seeded == null) live.distinctUntilChanged() else live.onStart { emit(preference.decode(seeded)) }.distinctUntilChanged()
    }

    /**
     * Read a preference from the seeded launch/current snapshot.
     *
     * @param preference Catalog descriptor.
     * @return Snapshot value, or the descriptor default before the launch read.
     */
    fun <T> current(preference: PagePreference<T>): T {
        requireRegistered(preference)
        val seeded = snapshot ?: return preference.defaultValue
        return preference.decode(seeded)
    }

    /**
     * Save one preference using its installed legacy/new format.
     *
     * @param preference Catalog descriptor.
     * @param value New valid value.
     */
    suspend fun <T> set(preference: PagePreference<T>, value: T) {
        requireRegistered(preference)
        store.edit { preferences ->
            preference.encode(preferences, value)
            snapshot = preferences.toPreferences()
        }
    }

    /**
     * Restore one preference to its declared default.
     *
     * @param preference Catalog descriptor.
     */
    suspend fun reset(preference: PagePreference<*>) {
        resetValues(listOf(preference))
    }

    /** Reset every Android page preference (one UI-test launch switch). */
    suspend fun resetAll() {
        resetValues(PagePreferences.entries)
    }

    /** Reset preferences declared as Settings → Reset entries. */
    suspend fun resetAppSettings() {
        resetValues(PagePreferences.entries.filter { it.resetPolicy == ResetPolicy.AppSetting })
    }

    /**
     * Apply every declared profile-change transform atomically.
     */
    suspend fun resetForProfileChange() {
        store.edit { preferences ->
            PagePreferences.entries.forEach { preference ->
                resetProfilePreference(preferences, preference)
            }
            snapshot = preferences.toPreferences()
        }
    }

    private suspend fun resetValues(preferencesToReset: List<PagePreference<*>>) {
        if (preferencesToReset.isEmpty()) return
        store.edit { preferences ->
            preferencesToReset.forEach { resetPreference(preferences, it) }
            snapshot = preferences.toPreferences()
        }
    }

    private fun <T> resetPreference(preferences: MutablePreferences, preference: PagePreference<T>) =
        preference.keys.forEach { removeKey(preferences, it) }

    private fun <T> resetProfilePreference(preferences: MutablePreferences, preference: PagePreference<T>) {
        val reset = preference.profileReset ?: return
        val value = reset(preference.decode(preferences))
        if (value == preference.defaultValue) {
            resetPreference(preferences, preference)
        } else {
            preference.encode(preferences, value)
        }
    }

    private fun requireRegistered(preference: PagePreference<*>) {
        require(PagePreferences.entries.any { it.name == preference.name }) { "Unregistered page preference ${preference.name}" }
    }

    @Suppress("UNCHECKED_CAST")
    private fun removeKey(preferences: MutablePreferences, key: Preferences.Key<*>) {
        preferences.remove(key as Preferences.Key<Any>)
    }
}

// endregion
