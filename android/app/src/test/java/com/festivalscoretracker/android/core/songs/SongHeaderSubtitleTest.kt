package com.festivalscoretracker.android.core.songs

import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test

class SongHeaderSubtitleTest {
    @Test
    fun unfilteredTotalsShowSongCount() {
        assertEquals("0 Songs", SongHeaderSubtitle.format(0, 0, Locale.US))
        assertEquals("1 Song", SongHeaderSubtitle.format(1, 1, Locale.US))
        assertEquals("728 Songs", SongHeaderSubtitle.format(728, 728, Locale.US))
        assertEquals("1,234 Songs", SongHeaderSubtitle.format(1234, 1234, Locale.US))
    }

    @Test
    fun filteredTotalsShowFilteredAndTotalWithMiddleDot() {
        assertEquals(
            "42 Filtered Songs · 728 Total Songs",
            SongHeaderSubtitle.format(42, 728, Locale.US),
        )
        assertEquals(
            "1 Filtered Song · 728 Total Songs",
            SongHeaderSubtitle.format(1, 728, Locale.US),
        )
        assertEquals(
            "0 Filtered Songs · 728 Total Songs",
            SongHeaderSubtitle.format(0, 728, Locale.US),
        )
        assertEquals(
            "0 Filtered Songs · 1 Total Song",
            SongHeaderSubtitle.format(0, 1, Locale.US),
        )
        assertEquals(
            "1,005 Filtered Songs · 1,234 Total Songs",
            SongHeaderSubtitle.format(1005, 1234, Locale.US),
        )
    }

    @Test
    fun negativeCountsClampToZero() {
        assertEquals("0 Filtered Songs · 10 Total Songs", SongHeaderSubtitle.format(-3, 10, Locale.US))
        assertEquals("0 Songs", SongHeaderSubtitle.format(-1, -5, Locale.US))
    }
}
