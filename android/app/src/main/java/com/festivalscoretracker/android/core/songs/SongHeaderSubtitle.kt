package com.festivalscoretracker.android.core.songs

import java.text.NumberFormat
import java.util.Locale

// region Songs header subtitle

/**
 * Formats the Songs page header subtitle showing total and filtered song counts.
 */
object SongHeaderSubtitle {
    /**
     * Formats the header subtitle for the Songs catalogue.
     *
     * Shows `"{n} Songs"` when all available songs are shown, or
     * `"{m} Filtered Songs · {n} Total Songs"` when search or filters narrow the visible count
     * below the total catalogue size.
     *
     * @param filteredCount Visible songs after active search and filters (`m`).
     * @param totalCount Total songs available in Festival (`n`).
     * @param locale Locale used for integer grouping.
     * @return Formatted header subtitle.
     */
    fun format(filteredCount: Int, totalCount: Int, locale: Locale = Locale.getDefault()): String {
        val total = totalCount.coerceAtLeast(0)
        val filtered = filteredCount.coerceAtLeast(0)
        val formatter = NumberFormat.getIntegerInstance(locale)
        val totalText = formatter.format(total)
        if (filtered == total) {
            return "$totalText ${if (total == 1) "Song" else "Songs"}"
        }
        val filteredText = formatter.format(filtered)
        val filteredLabel = if (filtered == 1) "Filtered Song" else "Filtered Songs"
        val totalLabel = if (total == 1) "Total Song" else "Total Songs"
        return "$filteredText $filteredLabel · $totalText $totalLabel"
    }
}

// endregion
