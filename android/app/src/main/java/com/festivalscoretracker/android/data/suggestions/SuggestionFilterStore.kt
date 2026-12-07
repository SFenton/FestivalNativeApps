package com.festivalscoretracker.android.data.suggestions

import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import com.festivalscoretracker.android.core.settings.PagePreferences
import com.festivalscoretracker.android.core.suggestions.SuggestionFilterSettings
import com.festivalscoretracker.android.data.PagePreferencesStore
import kotlinx.coroutines.flow.Flow

// region Filter store

/**
 * Persists the Suggestions filter under its own key in the shared settings
 * DataStore (Apple `@AppStorage("fst.suggestions.filter")`). An untouched filter
 * removes the key; corrupt or oversized values read as defaults.
 *
 * @param store Shared preferences store.
 */
class SuggestionFilterStore(private val pages: PagePreferencesStore) {
    /** Compatibility constructor for direct tests and existing callers. */
    constructor(store: DataStore<Preferences>) : this(PagePreferencesStore(store))

    /** Saved filter; defaults when absent, unreadable or corrupt. */
    val filter: Flow<SuggestionFilterSettings> = pages.flow(PagePreferences.suggestionsFilter)

    /** Launch/current filter for first-frame ViewModel state. */
    val current: SuggestionFilterSettings get() = pages.current(PagePreferences.suggestionsFilter)

    /**
     * Save a filter (removing the key when it is the default).
     *
     * @param filter New filter.
     */
    suspend fun save(filter: SuggestionFilterSettings) {
        pages.set(PagePreferences.suggestionsFilter, filter)
    }
}

// endregion
