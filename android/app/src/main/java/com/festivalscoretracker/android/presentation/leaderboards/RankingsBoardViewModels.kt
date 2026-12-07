package com.festivalscoretracker.android.presentation.leaderboards

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.festivalscoretracker.android.core.compete.CompeteScope
import com.festivalscoretracker.android.core.model.Instrument
import com.festivalscoretracker.android.core.model.LeaderboardPaging
import com.festivalscoretracker.android.core.rivals.RivalCombo
import com.festivalscoretracker.android.core.bands.BandRankingMetric
import com.festivalscoretracker.android.core.bands.BandType
import com.festivalscoretracker.android.core.rankings.PlayerRankingResult
import com.festivalscoretracker.android.core.rankings.RankingMetric
import com.festivalscoretracker.android.core.rankings.RankingPaging
import com.festivalscoretracker.android.core.service.ServiceRetryBackoff
import com.festivalscoretracker.android.core.settings.AppSettings
import com.festivalscoretracker.android.data.rankings.BandRankingsPayload
import com.festivalscoretracker.android.data.rankings.RankingsPayload
import com.festivalscoretracker.android.presentation.LoadState
import com.festivalscoretracker.android.presentation.RetryingLoader
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

// region Full rankings

/**
 * `/leaderboards/all` logic: 25-row pages of one instrument's (or one combo's) rankings with
 * instrument and metric switchers (both return to page 1), out-of-range page
 * correction, and the selected player's pinned own row with a jump to their page.
 * A newer request cancels an older one, so a superseded page never lands. The board
 * waits for settings so a routed experimental metric is gated before the first read,
 * and turning Experimental Ranks off returns an experimental board to Total Score
 * (experimental-ranks R2, R3).
 *
 * @param initialInstrument Routed chart.
 * @param initialMetric Routed metric (gated on Settings → Experimental Ranks).
 * @param reads Rankings reads.
 * @param settings App settings (visible instruments, selected player, Experimental Ranks).
 * @param backoff Shared retry backoff.
 * @param initialPage One-based starting page.
 * @param initialCombo Routed combo ID (web `?combo=`, #602): a within-group combo shows that
 *   combo's board with no chart switcher, and its own row is re-read per metric (a combo row
 *   carries one rank). Anything else falls back to [initialInstrument]'s board.
 * @param persistMetric Persist a user-picked Rank By to the shared Leaderboards preference.
 * @param initialExperimentalRanks Launch gating state.
 */
class FullRankingsViewModel(
    initialInstrument: Instrument,
    initialMetric: RankingMetric,
    private val reads: RankingsReads,
    settings: Flow<AppSettings?>,
    backoff: ServiceRetryBackoff,
    initialPage: Int = 1,
    initialCombo: String? = null,
    private val persistMetric: suspend (RankingMetric) -> Unit = {},
    initialExperimentalRanks: Boolean = false,
) : ViewModel() {
    /** The combo board shown instead of one chart's, or null for an instrument board. */
    val combo: CompeteScope.Combo? = RivalCombo.rankingComboInstruments(initialCombo)?.let { CompeteScope.Combo(RivalCombo.comboId(it), it) }

    private val instrumentFlow = MutableStateFlow(combo?.instruments?.first() ?: initialInstrument)
    private val metricFlow = MutableStateFlow(RankingMetric.coerce(initialMetric, initialExperimentalRanks))
    private val requestedMetricFlow = MutableStateFlow(initialMetric)
    private val pageFlow = MutableStateFlow(initialPage.coerceAtLeast(1))
    private val selectedFlow = MutableStateFlow<String?>(null)
    private val visibleFlow = MutableStateFlow(Instrument.entries.toList())
    private val experimentalFlow = MutableStateFlow(false)
    private var settingsRead = false
    private val boardLoader = RetryingLoader(viewModelScope, "full-rankings", backoff) {
        val instrument = instrumentFlow.value
        val metric = metricFlow.value
        val requested = pageFlow.value
        val read: suspend (Int) -> RankingsPayload = { page ->
            combo?.let { reads.comboRankings(it.comboId, metric, page, RankingPaging.PAGE_SIZE) }
                ?: reads.rankings(instrument, metric, page, RankingPaging.PAGE_SIZE)
        }
        val payload = read(requested)
        val corrected = LeaderboardPaging.corrected(requested, payload.rankings.pageCount)
        if (corrected != requested) {
            pageFlow.value = corrected
            read(corrected)
        } else {
            payload
        }
    }
    private val spotlightLoader = RetryingLoader(viewModelScope, "full-rankings:spotlight", backoff) {
        val accountId = selectedFlow.value ?: return@RetryingLoader PlayerRankingResult.Unranked
        combo?.let { reads.playerComboRanking(it.comboId, accountId, metricFlow.value) }
            ?: reads.playerRanking(instrumentFlow.value, accountId)
    }

    /** Current chart. */
    val instrument: StateFlow<Instrument> = instrumentFlow.asStateFlow()

    /** Current metric. */
    val metric: StateFlow<RankingMetric> = metricFlow.asStateFlow()

    /** Requested metric, retained when experimental ranks are temporarily disabled. */
    val requestedMetric: StateFlow<RankingMetric> = requestedMetricFlow.asStateFlow()

    /** Current one-based page. */
    val page: StateFlow<Int> = pageFlow.asStateFlow()

    /** Current page rows. */
    val board: StateFlow<LoadState<RankingsPayload>> = boardLoader.state

    private val displayedFlow = MutableStateFlow<RankingsPayload?>(null)

    /**
     * The last loaded page for the current chart and metric: kept visible (under a
     * progress bar) while the next page loads, cleared when the chart or metric changes.
     */
    val displayed: StateFlow<RankingsPayload?> = displayedFlow.asStateFlow()

    private val pageCountFlow = MutableStateFlow<Int?>(null)

    /**
     * The pager's page count: null until the first board loads (no pager yet, #575), then the
     * last loaded board's, kept through a chart or metric switch until the new board answers
     * (load-transition R4, web `placeholderData`), so TalkBack's "Page X of Y" never announces
     * a placeholder "of 1" mid-reload (#431).
     */
    val pageCount: StateFlow<Int?> = pageCountFlow.asStateFlow()

    /** Selected player's own row (meaningful only while a player is selected). */
    val spotlight: StateFlow<LoadState<PlayerRankingResult>> = spotlightLoader.state

    /** Selected player, or null. */
    val selectedAccountId: StateFlow<String?> = selectedFlow.asStateFlow()

    /** Settings-visible charts; the switcher adds the current chart if hidden. */
    val visibleInstruments: StateFlow<List<Instrument>> = visibleFlow.asStateFlow()

    /** Settings → Experimental Ranks: Rank By is shown only when on (experimental-ranks R1). */
    val experimentalRanks: StateFlow<Boolean> = experimentalFlow.asStateFlow()

    init {
        viewModelScope.launch {
            boardLoader.state.collect {
                (it as? LoadState.Loaded)?.let { loaded ->
                    displayedFlow.value = loaded.value
                    pageCountFlow.value = loaded.value.rankings.pageCount
                }
            }
        }
        viewModelScope.launch {
            settings.filterNotNull().collect { current ->
                visibleFlow.value = Instrument.entries.filter { it in current.visibleInstruments }
                experimentalFlow.value = current.experimentalRanks
                val gated = RankingMetric.coerce(requestedMetricFlow.value, current.experimentalRanks)
                if (!settingsRead) {
                    settingsRead = true
                    metricFlow.value = gated
                    boardLoader.ensureStarted()
                } else if (gated != metricFlow.value) {
                    switchMetric(gated)
                }
                val selected = current.selectedPlayer?.accountId
                if (selected != selectedFlow.value) {
                    selectedFlow.value = selected
                    if (selected != null) spotlightLoader.retry()
                }
            }
        }
    }

    /**
     * Switch chart and return to page 1.
     *
     * @param instrument New chart.
     */
    fun selectInstrument(instrument: Instrument) {
        if (combo != null || instrument == instrumentFlow.value) return
        instrumentFlow.value = instrument
        pageFlow.value = 1
        displayedFlow.value = null
        boardLoader.retry()
        if (selectedFlow.value != null) spotlightLoader.retry()
    }

    /**
     * Switch metric and return to page 1 (an instrument own row carries every metric's rank;
     * a combo own row is re-read for the new metric).
     * Metrics Experimental Ranks doesn't offer are ignored.
     *
     * @param metric New metric.
     */
    fun selectMetric(metric: RankingMetric) {
        if (metric == metricFlow.value || metric !in RankingMetric.enabled(experimentalFlow.value)) return
        requestedMetricFlow.value = metric
        switchMetric(metric)
        viewModelScope.launch { persistMetric(metric) }
    }

    private fun switchMetric(metric: RankingMetric) {
        metricFlow.value = metric
        pageFlow.value = 1
        displayedFlow.value = null
        boardLoader.retry()
        if (combo != null && selectedFlow.value != null) spotlightLoader.retry()
    }

    /**
     * Go to a page (the loader corrects past-the-end pages).
     *
     * @param page One-based page.
     */
    fun goTo(page: Int) {
        pageFlow.value = page.coerceAtLeast(1)
        boardLoader.retry()
    }

    /**
     * The page holding the selected player's row for the current metric.
     *
     * @return Page, or null when their row is unknown or unranked.
     */
    fun selectedPage(): Int? {
        val ranked = (spotlight.value as? LoadState.Loaded)?.value as? PlayerRankingResult.Ranked ?: return null
        val rank = ranked.ranking.entry.rank(metricFlow.value)
        return if (rank > 0) LeaderboardPaging.pageForRank(rank, RankingPaging.PAGE_SIZE) else null
    }

    /** Jump to the selected player's page (native addition; the web footer only links). */
    fun jumpToSelected() {
        selectedPage()?.let(::goTo)
    }

    /** Retry the current page. */
    fun retry() = boardLoader.retry()

    /** Retry the own-row read. */
    fun retrySpotlight() = spotlightLoader.retry()
}

// endregion

// region Band rankings

/**
 * `/leaderboards/bands/:bandType` logic: 25-row pages with band-size and band metric
 * switchers (both return to page 1). No selected-band spotlight: Android has no
 * selected-band identity (same gap as iPhone/Windows). Turning Experimental Ranks off
 * returns an experimental board to Total Score (experimental-ranks R3).
 *
 * @param initialBandType Routed band size.
 * @param rankBy Persisted Leaderboards metric, narrowed and gated once for the starting value.
 * @param experimentalRanksSetting Settings → Experimental Ranks.
 * @param reads Rankings reads.
 * @param backoff Shared retry backoff.
 * @param initialPage One-based starting page (restored from the route).
 * @param initialRankBy Seeded shared Leaderboards request.
 * @param initialExperimentalRanks Launch gating state.
 * @param persistMetric Persist a user-picked metric to the shared preference.
 */
class BandRankingsViewModel(
    initialBandType: BandType,
    rankBy: Flow<RankingMetric>,
    experimentalRanksSetting: Flow<Boolean>,
    private val reads: RankingsReads,
    backoff: ServiceRetryBackoff,
    initialPage: Int = 1,
    initialRankBy: RankingMetric = RankingMetric.DEFAULT,
    initialExperimentalRanks: Boolean = false,
    private val persistMetric: suspend (RankingMetric) -> Unit = {},
) : ViewModel() {
    private val bandTypeFlow = MutableStateFlow(initialBandType)
    private val metricFlow = MutableStateFlow<BandRankingMetric?>(
        BandRankingMetric.coerce(initialRankBy.bandMetric, initialExperimentalRanks),
    )
    private val pageFlow = MutableStateFlow(initialPage.coerceAtLeast(1))
    private val experimentalFlow = MutableStateFlow(initialExperimentalRanks)
    private var rankByRead = false
    private var requestedMetric = initialRankBy.bandMetric
    private var lastExperimentalRanks = initialExperimentalRanks
    private val boardLoader = RetryingLoader(viewModelScope, "band-rankings", backoff) {
        val bandType = bandTypeFlow.value
        val metric = metricFlow.value ?: BandRankingMetric.TotalScore
        val requested = pageFlow.value
        val payload = reads.bandRankings(bandType, metric, requested, RankingPaging.PAGE_SIZE)
        val corrected = LeaderboardPaging.corrected(requested, payload.rankings.pageCount)
        if (corrected != requested) {
            pageFlow.value = corrected
            reads.bandRankings(bandType, metric, corrected, RankingPaging.PAGE_SIZE)
        } else {
            payload
        }
    }

    /** Current band size. */
    val bandType: StateFlow<BandType> = bandTypeFlow.asStateFlow()

    /** Current metric (Total Score until the stored preference is read). */
    val metric: StateFlow<BandRankingMetric?> = metricFlow.asStateFlow()

    /** Current one-based page. */
    val page: StateFlow<Int> = pageFlow.asStateFlow()

    /** Current page rows. */
    val board: StateFlow<LoadState<BandRankingsPayload>> = boardLoader.state

    private val displayedFlow = MutableStateFlow<BandRankingsPayload?>(null)

    /** The last loaded page for the current size and metric (see [FullRankingsViewModel.displayed]). */
    val displayed: StateFlow<BandRankingsPayload?> = displayedFlow.asStateFlow()

    private val pageCountFlow = MutableStateFlow<Int?>(null)

    /** The pager's page count, null until the first board loads, kept through a size or metric switch (see [FullRankingsViewModel.pageCount]). */
    val pageCount: StateFlow<Int?> = pageCountFlow.asStateFlow()

    /** Settings → Experimental Ranks: Rank By is shown only when on (experimental-ranks R1). */
    val experimentalRanks: StateFlow<Boolean> = experimentalFlow.asStateFlow()

    init {
        viewModelScope.launch {
            boardLoader.state.collect {
                (it as? LoadState.Loaded)?.let { loaded ->
                    displayedFlow.value = loaded.value
                    pageCountFlow.value = loaded.value.rankings.pageCount
                }
            }
        }
        viewModelScope.launch {
            combine(rankBy.map { it.bandMetric }, experimentalRanksSetting) { stored, experimental -> stored to experimental }
                .distinctUntilChanged()
                .collect { (stored, experimental) ->
                    experimentalFlow.value = experimental
                    if (!rankByRead) {
                        rankByRead = true
                        requestedMetric = stored
                        lastExperimentalRanks = experimental
                        metricFlow.value = BandRankingMetric.coerce(requestedMetric, experimental)
                        boardLoader.retry()
                    } else if (experimental != lastExperimentalRanks) {
                        lastExperimentalRanks = experimental
                        val desired = BandRankingMetric.coerce(requestedMetric, experimental)
                        if (desired != metricFlow.value) switchMetric(desired)
                    }
                }
        }
    }

    /**
     * Switch band size and return to page 1.
     *
     * @param bandType New size.
     */
    fun selectBandType(bandType: BandType) {
        if (bandType == bandTypeFlow.value) return
        bandTypeFlow.value = bandType
        pageFlow.value = 1
        displayedFlow.value = null
        boardLoader.retry()
    }

    /**
     * Switch metric and return to page 1. Metrics Experimental Ranks doesn't offer are ignored.
     *
     * @param metric New band metric.
     */
    fun selectMetric(metric: BandRankingMetric) {
        if (metric == metricFlow.value || metric !in BandRankingMetric.enabled(experimentalFlow.value)) return
        requestedMetric = metric
        switchMetric(metric)
        RankingMetric.fromWireId(metric.wireId)?.let { requested ->
            viewModelScope.launch { persistMetric(requested) }
        }
    }

    private fun switchMetric(metric: BandRankingMetric) {
        metricFlow.value = metric
        pageFlow.value = 1
        displayedFlow.value = null
        boardLoader.retry()
    }

    /**
     * Go to a page.
     *
     * @param page One-based page.
     */
    fun goTo(page: Int) {
        pageFlow.value = page.coerceAtLeast(1)
        boardLoader.retry()
    }

    /** Retry the current page. */
    fun retry() = boardLoader.retry()
}

// endregion
