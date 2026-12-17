package com.festivalscoretracker.android.core.songs

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SongsHeaderSubtitleTransitionTest {
    @Test fun firstLoadRevealsDirectly() {
        val transition = SongsHeaderSubtitleTransition()
        transition.revealFirst("728 Songs", now = 20)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Subtitle, transition.phase)
        assertEquals(400, transition.subtitleFadeMilliseconds)
    }

    @Test fun loadingIsLowestPriorityWithItsOwnCopy() {
        assertEquals(0, SongsHeaderSubtitleTransition.Status.Loading.priority)
        assertEquals("Loading Songs\u2026", SongsHeaderSubtitleTransition.Status.Loading.text)
        assertTrue(
            SongsHeaderSubtitleTransition.Status.Loading.priority <
                SongsHeaderSubtitleTransition.Status.Filtering.priority,
        )
    }

    @Test fun workFromHiddenEntersSpinnerAndFinishesToSubtitle() {
        val transition = SongsHeaderSubtitleTransition()
        val rev = transition.begin(SongsHeaderSubtitleTransition.Status.Loading, null, now = 10)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Spinner, transition.phase)
        assertEquals("Loading Songs…", transition.status?.text)
        assertNull(transition.displayedSubtitle)
        assertNull(transition.nextDelayMilliseconds(10))
        transition.finishWork("728 Songs", expectedRevision = rev, now = 100)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Spinner, transition.phase)
        transition.advance(410)
        assertEquals(SongsHeaderSubtitleTransition.Phase.SpinnerOut, transition.phase)
        transition.advance(610)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Subtitle, transition.phase)
        assertEquals("728 Songs", transition.displayedSubtitle)
    }

    @Test fun loadingUpgradesToUpdatingAndFailureSettlesHidden() {
        val transition = SongsHeaderSubtitleTransition()
        transition.begin(SongsHeaderSubtitleTransition.Status.Loading, null, now = 0)
        transition.begin(
            SongsHeaderSubtitleTransition.Status.Updating, null, now = 50,
            spinnerOutMilliseconds = SongsHeaderSubtitleTransition.PUBLICATION_SPINNER_OUT_MS,
        )
        assertEquals(SongsHeaderSubtitleTransition.Status.Updating, transition.status)
        transition.begin(SongsHeaderSubtitleTransition.Status.Loading, null, now = 60)
        assertEquals(SongsHeaderSubtitleTransition.Status.Updating, transition.status)
        transition.finishWork(null, now = 400)
        assertEquals(SongsHeaderSubtitleTransition.Phase.SpinnerOut, transition.phase)
        transition.advance(900)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Hidden, transition.phase)

        // Retry after the failure re-enters the spinner.
        transition.begin(SongsHeaderSubtitleTransition.Status.Loading, null, now = 1000)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Spinner, transition.phase)
        transition.hide(now = 1010)
        transition.advance(1210)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Hidden, transition.phase)
    }

    @Test fun subtitleIsFrozenDuringOutFade() {
        val transition = settled()
        transition.begin(
            SongsHeaderSubtitleTransition.Status.Filtering,
            "42 Filtered Songs · 728 Total Songs",
            now = 10,
        )
        assertEquals("728 Songs", transition.displayedSubtitle)
        transition.advance(159)
        assertEquals(SongsHeaderSubtitleTransition.Phase.SubtitleOut, transition.phase)
        transition.advance(160)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Spinner, transition.phase)
        assertEquals("728 Songs", transition.displayedSubtitle)
    }

    @Test fun spinnerHonorsMinimumAndSlowWork() {
        val transition = spinning()
        transition.finishWork("new", now = 300)
        transition.advance(549)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Spinner, transition.phase)
        transition.advance(550)
        assertEquals(SongsHeaderSubtitleTransition.Phase.SpinnerOut, transition.phase)

        val slow = spinning()
        slow.advance(700)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Spinner, slow.phase)
        slow.finishWork("new", now = 800)
        assertEquals(SongsHeaderSubtitleTransition.Phase.SpinnerOut, slow.phase)
    }

    @Test fun reduceMotionRemovesFadesButKeepsSpinnerHold() {
        val transition = settled()
        transition.begin(SongsHeaderSubtitleTransition.Status.Filtering, "new", now = 0)
        transition.advance(0, reduceMotion = true)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Spinner, transition.phase)
        transition.finishWork("new", now = 0)
        transition.advance(399, reduceMotion = true)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Spinner, transition.phase)
        transition.advance(400, reduceMotion = true)
        assertEquals(SongsHeaderSubtitleTransition.Phase.SpinnerOut, transition.phase)
        transition.advance(400, reduceMotion = true)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Subtitle, transition.phase)
    }

    @Test fun revealGateAndLatestWinsRevisionAreRetained() {
        val transition = settled()
        transition.begin(
            SongsHeaderSubtitleTransition.Status.Updating,
            null,
            now = 1,
            spinnerOutMilliseconds = SongsHeaderSubtitleTransition.PUBLICATION_SPINNER_OUT_MS,
        )
        transition.advance(151)
        val old = transition.revision
        transition.finishWork("729 Songs", expectedRevision = old, revealReady = false, now = 600)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Spinner, transition.phase)
        transition.begin(SongsHeaderSubtitleTransition.Status.Filtering, "new", now = 650)
        assertEquals(SongsHeaderSubtitleTransition.Status.Updating, transition.status)
        transition.finishWork("stale", expectedRevision = old, revealReady = true, now = 700)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Spinner, transition.phase)
    }

    @Test fun cancellationBeforeSpinnerReturnsWithoutBlink() {
        val transition = settled()
        transition.begin(SongsHeaderSubtitleTransition.Status.Filtering, "42", now = 1)
        transition.cancel("728 Songs", 100)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Subtitle, transition.phase)
        assertEquals("728 Songs", transition.displayedSubtitle)
        assertNull(transition.status)
    }

    @Test fun spinnerOutCanReturnToSpinnerAndNilFadesHidden() {
        val transition = spinning()
        transition.finishWork(null, now = 600)
        assertEquals(SongsHeaderSubtitleTransition.Phase.SpinnerOut, transition.phase)
        transition.begin(SongsHeaderSubtitleTransition.Status.Refreshing, null, now = 610)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Spinner, transition.phase)
        transition.finishWork(null, now = 1010)
        transition.advance(1210)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Hidden, transition.phase)
    }

    @Test fun workRevisionSurvivesTimedAdvanceAndHideSkipsSpinner() {
        val transition = settled()
        val rev = transition.begin(SongsHeaderSubtitleTransition.Status.Filtering, null, now = 0)
        transition.advance(150)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Spinner, transition.phase)
        transition.finishWork("1 Filtered Song · 728 Total Songs", expectedRevision = rev, revealReady = true, now = 250)
        assertEquals(300L, transition.nextDelayMilliseconds(250))
        transition.advance(550)
        assertEquals(SongsHeaderSubtitleTransition.Phase.SpinnerOut, transition.phase)
        transition.advance(750)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Subtitle, transition.phase)
        assertEquals("1 Filtered Song · 728 Total Songs", transition.displayedSubtitle)

        transition.hide(now = 800)
        assertEquals(SongsHeaderSubtitleTransition.Phase.SubtitleOut, transition.phase)
        assertNull(transition.status)
        transition.advance(950)
        assertEquals(SongsHeaderSubtitleTransition.Phase.Hidden, transition.phase)
    }

    private fun settled(): SongsHeaderSubtitleTransition = SongsHeaderSubtitleTransition().also {
        it.revealFirst("728 Songs")
    }

    private fun spinning(): SongsHeaderSubtitleTransition = settled().also {
        it.begin(SongsHeaderSubtitleTransition.Status.Filtering, "42", now = 0)
        it.advance(150)
    }
}
