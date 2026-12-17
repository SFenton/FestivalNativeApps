package com.festivalscoretracker.android.core.songs

// region Songs header subtitle transition

/** Pure state machine for the Songs header subtitle and status spinner. */
class SongsHeaderSubtitleTransition {
    enum class Phase { Hidden, Subtitle, SubtitleOut, Spinner, SpinnerOut }

    enum class Status(val text: String, val priority: Int) {
        Loading("Loading Songs…", 0),
        Filtering("Filtering Songs…", 1),
        Updating("Updating Songs…", 2),
        Refreshing("Refreshing Songs…", 3),
    }

    var phase: Phase = Phase.Hidden
        private set
    var displayedSubtitle: String? = null
        private set
    var pendingSubtitle: String? = null
        private set
    var status: Status? = null
        private set
    var isWorkPending: Boolean = false
        private set
    var revision: Long = 0
        private set
    var stateVersion: Long = 0
        private set
    var subtitleFadeMilliseconds: Int = 0
        private set
    var spinnerOutMilliseconds: Int = STANDALONE_SPINNER_OUT_MS
        private set

    private var phaseStartedAt = 0L
    private var spinnerStartedAt: Long? = null
    private var revealReady = false
    private var hidesAtEnd = false

    /** Reveals the first catalogue count directly, without a header spinner. */
    fun revealFirst(subtitle: String, now: Long = 0L, cold: Boolean = true) {
        if (phase != Phase.Hidden) return
        phase = Phase.Subtitle
        displayedSubtitle = subtitle
        pendingSubtitle = subtitle
        status = null
        isWorkPending = false
        revealReady = false
        hidesAtEnd = false
        subtitleFadeMilliseconds = if (cold) FIRST_REVEAL_MS else SUBTITLE_IN_MS
        phaseStartedAt = now
        revision++
        stateVersion++
    }

    /** Starts or updates work. The current count remains frozen during [Phase.SubtitleOut]. */
    fun begin(
        nextStatus: Status,
        pendingSubtitle: String?,
        isWorkPending: Boolean = true,
        now: Long = 0L,
        spinnerOutMilliseconds: Int = STANDALONE_SPINNER_OUT_MS,
    ): Long {
        revision++
        stateVersion++
        this.pendingSubtitle = pendingSubtitle
        this.isWorkPending = isWorkPending
        if (status == null || status!!.priority <= nextStatus.priority) status = nextStatus
        this.spinnerOutMilliseconds = spinnerOutMilliseconds.coerceAtLeast(0)
        hidesAtEnd = pendingSubtitle == null
        revealReady = false
        when (phase) {
            // Nothing is drawn yet: show the spinner immediately so work that starts while
            // hidden (initial load, retry, publication rollover) cannot lock the header out.
            Phase.Hidden -> {
                phase = Phase.Spinner
                displayedSubtitle = null
                phaseStartedAt = now
                spinnerStartedAt = now
            }
            Phase.Subtitle -> {
                phase = Phase.SubtitleOut
                phaseStartedAt = now
                subtitleFadeMilliseconds = SUBTITLE_OUT_MS
            }
            Phase.SubtitleOut, Phase.Spinner -> Unit
            Phase.SpinnerOut -> {
                phase = Phase.Spinner
                phaseStartedAt = now
                spinnerStartedAt = now
            }
        }
        return revision
    }

    /** Hides stale counts cleanly (e.g. on error or invalid saved filter) without showing a spinner. */
    fun hide(now: Long = 0L) {
        if (phase == Phase.Hidden) return
        revision++
        stateVersion++
        pendingSubtitle = null
        isWorkPending = false
        revealReady = true
        hidesAtEnd = true
        when (phase) {
            Phase.Hidden -> Unit
            Phase.Subtitle -> {
                status = null
                phase = Phase.SubtitleOut
                phaseStartedAt = now
                subtitleFadeMilliseconds = SUBTITLE_OUT_MS
            }
            Phase.SubtitleOut -> status = null
            Phase.Spinner -> {
                phase = Phase.SpinnerOut
                phaseStartedAt = now
            }
            Phase.SpinnerOut -> Unit
        }
    }

    /** Cancels before the spinner appears, returning smoothly to the settled count. */
    fun cancel(settledSubtitle: String?, now: Long = 0L) {
        if (phase == Phase.Spinner) {
            finishWork(settledSubtitle, revealReady = true, now = now)
            return
        }
        if (phase != Phase.SubtitleOut) return
        revision++
        stateVersion++
        isWorkPending = false
        revealReady = false
        hidesAtEnd = false
        status = null
        pendingSubtitle = settledSubtitle
        displayedSubtitle = settledSubtitle
        phase = if (settledSubtitle == null) Phase.Hidden else Phase.Subtitle
        subtitleFadeMilliseconds = if (settledSubtitle == null) 0 else SUBTITLE_IN_MS
        phaseStartedAt = now
    }

    /** Releases work, ignoring stale completion revisions. */
    fun finishWork(
        settledSubtitle: String?,
        expectedRevision: Long? = null,
        revealReady: Boolean = true,
        now: Long = 0L,
    ) {
        if (expectedRevision != null && expectedRevision != revision) return
        pendingSubtitle = settledSubtitle
        isWorkPending = false
        hidesAtEnd = settledSubtitle == null
        this.revealReady = revealReady
        stateVersion++
        advance(now)
    }

    /** Remaining milliseconds until the next scheduled transition, or null when idle/waiting on work. */
    fun nextDelayMilliseconds(now: Long, reduceMotion: Boolean = false): Long? = when (phase) {
        Phase.Hidden, Phase.Subtitle -> null
        Phase.SubtitleOut -> ((if (reduceMotion) 0L else SUBTITLE_OUT_MS.toLong()) - (now - phaseStartedAt)).coerceAtLeast(0L)
        Phase.Spinner -> {
            val started = spinnerStartedAt
            if (isWorkPending || !revealReady || started == null) null
            else (MIN_SPINNER_MS.toLong() - (now - started)).coerceAtLeast(0L)
        }
        Phase.SpinnerOut -> ((if (reduceMotion) 0L else spinnerOutMilliseconds.toLong()) - (now - phaseStartedAt)).coerceAtLeast(0L)
    }

    /** Advances completed fades and the minimum spinner hold. */
    fun advance(now: Long, reduceMotion: Boolean = false) {
        fun fade(milliseconds: Int): Long = (if (reduceMotion) 0 else milliseconds).toLong()
        when (phase) {
            Phase.Hidden -> return
            Phase.SubtitleOut -> if (now - phaseStartedAt >= fade(SUBTITLE_OUT_MS)) {
                if (hidesAtEnd && status == null) {
                    phase = Phase.Hidden
                    displayedSubtitle = null
                    pendingSubtitle = null
                    subtitleFadeMilliseconds = 0
                    hidesAtEnd = false
                } else {
                    phase = Phase.Spinner
                    spinnerStartedAt = now
                }
                phaseStartedAt = now
            } else return
            Phase.Spinner -> {
                val started = spinnerStartedAt ?: return
                if (isWorkPending || !revealReady || now - started < MIN_SPINNER_MS) return
                phase = Phase.SpinnerOut
                phaseStartedAt = now
            }
            Phase.SpinnerOut -> if (now - phaseStartedAt >= fade(spinnerOutMilliseconds)) {
                status = null
                displayedSubtitle = pendingSubtitle
                phase = if (pendingSubtitle == null) Phase.Hidden else Phase.Subtitle
                subtitleFadeMilliseconds = if (pendingSubtitle == null) 0 else SUBTITLE_IN_MS
                phaseStartedAt = now
                hidesAtEnd = false
            } else return
            Phase.Subtitle -> return
        }
        stateVersion++
    }

    companion object {
        const val SUBTITLE_OUT_MS = 150
        const val SPINNER_IN_MS = 150
        const val MIN_SPINNER_MS = 400
        const val SUBTITLE_IN_MS = 250
        const val FIRST_REVEAL_MS = 400
        const val STANDALONE_SPINNER_OUT_MS = 200
        const val PUBLICATION_SPINNER_OUT_MS = 500
    }
}

// endregion
