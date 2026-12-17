package com.festivalscoretracker.android.ui.songs

import com.festivalscoretracker.android.core.service.ServiceIssue
import com.festivalscoretracker.android.core.songs.SongsHeaderSubtitleTransition.Phase
import com.festivalscoretracker.android.core.songs.SongsHeaderSubtitleTransition.Status
import com.festivalscoretracker.android.presentation.LoadState
import com.festivalscoretracker.android.presentation.SongsUiState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Header status, pending-work and slot decisions for the Songs top bar subtitle. */
class SongsHeaderSubtitleSlotTest {
    @Test fun catalogueLoadShowsLoadingAsTheLowestPriorityStatus() {
        val loading = SongsUiState(catalog = LoadState.Loading)
        assertEquals(Status.Loading, songsHeaderStatus(loading, ""))
        assertTrue(songsHeaderWorkPending(loading, ""))
        assertEquals(Status.Filtering, songsHeaderStatus(loading, "a"))
        assertEquals(Status.Updating, songsHeaderStatus(loading.copy(publicationRefreshing = true), "a"))
    }

    @Test fun terminalFailureHasNoStatusOrPendingWork() {
        val failed = SongsUiState(catalog = LoadState.Failed(ServiceIssue.Offline))
        assertNull(songsHeaderStatus(failed, ""))
        assertFalse(songsHeaderWorkPending(failed, ""))
    }

    @Test fun slotCollapsesOnlyOnceSettledHiddenWithNothingToShow() {
        assertFalse(songsHeaderSubtitleSlotVisible(Phase.Hidden, null, null))
        assertTrue(songsHeaderSubtitleSlotVisible(Phase.SpinnerOut, null, null))
        assertTrue(songsHeaderSubtitleSlotVisible(Phase.SubtitleOut, null, null))
        assertTrue(songsHeaderSubtitleSlotVisible(Phase.Hidden, null, Status.Loading))
        assertTrue(songsHeaderSubtitleSlotVisible(Phase.Hidden, "3 Songs", null))
    }
}
