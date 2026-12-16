package com.festivalscoretracker.android.ui.rivals

import com.festivalscoretracker.android.ui.common.rememberPageFadeInWindow
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Sort
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.festivalscoretracker.android.ui.design.readingGroup
import com.festivalscoretracker.android.core.model.Song
import com.festivalscoretracker.android.core.nav.PlayerRoute
import com.festivalscoretracker.android.core.nav.RivalDetailRoute
import com.festivalscoretracker.android.core.nav.SongDetailRoute
import com.festivalscoretracker.android.core.rivals.RivalCategorization
import com.festivalscoretracker.android.core.rivals.RivalQuickLinks
import com.festivalscoretracker.android.core.rivals.RivalRoutes
import com.festivalscoretracker.android.core.rivals.RivalScope
import com.festivalscoretracker.android.core.rivals.RivalScopes
import com.festivalscoretracker.android.core.rivals.RivalText
import com.festivalscoretracker.android.core.rivals.RivalrySort
import com.festivalscoretracker.android.presentation.LoadState
import com.festivalscoretracker.android.presentation.rivals.AllRivalsViewModel
import com.festivalscoretracker.android.presentation.rivals.RivalDetailViewModel
import com.festivalscoretracker.android.ui.bands.windowWidthDp
import com.festivalscoretracker.android.ui.common.FestivalScreen
import com.festivalscoretracker.android.ui.common.FoldLane
import com.festivalscoretracker.android.ui.common.LoadingView
import com.festivalscoretracker.android.ui.common.LocalShellActions
import com.festivalscoretracker.android.ui.common.ProvideFoldLane
import com.festivalscoretracker.android.ui.common.ServiceStatusView
import com.festivalscoretracker.android.ui.common.fadeInStagger
import com.festivalscoretracker.android.ui.common.festivalFadeIn
import com.festivalscoretracker.android.ui.common.foldLaneItem
import com.festivalscoretracker.android.ui.common.rememberMeasuredPx
import com.festivalscoretracker.android.ui.common.rememberWideColumns
import com.festivalscoretracker.android.ui.common.rememberRevealed
import com.festivalscoretracker.android.ui.design.GlassCard
import com.festivalscoretracker.android.ui.design.InstrumentIcon
import com.festivalscoretracker.android.ui.design.SectionHeader
import com.festivalscoretracker.android.ui.songs.PinnedHeaderEdgeState
import com.festivalscoretracker.android.ui.songs.pinnedHeaderEdgeFade
import com.festivalscoretracker.android.ui.songs.rememberHiddenUnderPinnedHeader
import com.festivalscoretracker.android.ui.songs.rememberPinnedHeaderEdge
import com.festivalscoretracker.android.ui.songs.rememberPinnedHeaderEndSpace
import com.festivalscoretracker.android.ui.songs.rememberPinnedHeaderReadOrder
import com.festivalscoretracker.android.ui.songs.rememberPinnedHeaderRecorder
import com.festivalscoretracker.android.ui.songdetail.RowSeparator
import com.festivalscoretracker.android.ui.design.popupTestTags
import com.festivalscoretracker.android.ui.quicklinks.QuickLinksAction
import com.festivalscoretracker.android.ui.quicklinks.rememberQuickLinks
import com.festivalscoretracker.android.ui.theme.BrandTokens

// region No player

/**
 * Rival pages without a selected player (web guard: "Track a player to see their rivals.").
 *
 * @param title Screen title.
 * @param subtitle The page's bar subtitle (#604), kept so the placeholder names the same page.
 * @param subtitleIcon Decorative icon leading [subtitle] ([rivalScopeSubtitleIcon]).
 */
@Composable
fun RivalsNoPlayerScreen(title: String, subtitle: String? = null, subtitleIcon: (@Composable (size: Dp) -> Unit)? = null) {
    val shell = LocalShellActions.current
    FestivalScreen(title = title, isRoot = false, subtitle = subtitle, subtitleIcon = subtitleIcon) { padding ->
        Box(Modifier.padding(padding)) {
            RivalsMessage(RivalText.NO_PLAYER, null, "fst.rivals.chooseProfile", shell.openProfile, "Select Player")
        }
    }
}

/**
 * The single chart's decorative icon leading Rival Detail's "{Instrument} Rivals" bar subtitle
 * (owner, #604; the song board's "{icon} Lead" line, `song-leaderboard-header`, #580). The
 * subtitle names the chart, so the icon has no label of its own.
 *
 * @param scope Route scope.
 * @return Icon slot, or null for a scope spanning several charts.
 */
fun rivalScopeSubtitleIcon(scope: RivalScope?): (@Composable (size: Dp) -> Unit)? =
    RivalScopes.singleInstrument(scope)?.let { instrument ->
        { size -> InstrumentIcon(instrument, size = size, decorative = true, modifier = Modifier.testTag("fst.rival-detail.subtitle-icon.${instrument.wireId}")) }
    }

// endregion

// region All rivals

/**
 * All Rivals (`/rivals/all`, web `AllRivalsPage`): one scope's full list; rows open
 * Rival Detail with the same scope.
 *
 * @param viewModel List logic.
 */
@Composable
fun AllRivalsScreen(viewModel: AllRivalsViewModel) {
    val shell = LocalShellActions.current
    val state by viewModel.state.collectAsStateWithLifecycle()
    val content = (state as? LoadState.Loaded)?.value
    val sections = content?.sections.orEmpty()
    val listState = rememberLazyListState()
    val fadeIn = rememberPageFadeInWindow()
    val quickLinks = rememberQuickLinks(
        listState,
        "Quick Links",
        RivalQuickLinks.allRivals(sections),
        pinnedHeaders = true,
        fadeInWindow = fadeIn,
    ) { id ->
        val leading = if (content?.subtitle != null) 1 else 0
        val section = sections.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return@rememberQuickLinks null
        leading + sections.take(section).sumOf { 1 + it.entries.size }
    }
    // A single chart's icon leads the bar title, like Instrument Leaderboards (issue #557,
    // web `AllRivalsPage` InstrumentHeader iconOnly); Common and combo lists have none.
    val titleInstrument = RivalScopes.singleInstrument(viewModel.scope)
    FestivalScreen(
        title = viewModel.title,
        isRoot = false,
        titleIcon = titleInstrument?.let { instrument ->
            { size -> InstrumentIcon(instrument, size = size, decorative = true, modifier = Modifier.testTag("fst.all-rivals.title-icon.${instrument.wireId}")) }
        },
        actions = { QuickLinksAction(quickLinks, windowWidthDp().toInt()) },
        fadeInWindow = fadeIn,
    ) { padding ->
        val scope = viewModel.scope
        if (scope == null) {
            Box(Modifier.padding(padding)) { RivalsMessage("This rivals list could not be identified.", null, "fst.all-rivals.unresolved") }
            return@FestivalScreen
        }
        val revealed = rememberRevealed(state is LoadState.Loaded)
        when (val current = state) {
            LoadState.Loading -> LoadingView("Loading rivals", Modifier.padding(padding))
            is LoadState.Failed -> ServiceStatusView(current.issue, "Rivals unavailable", current.countdown, viewModel::retry, contentPadding = padding)
            is LoadState.Loaded -> {
                val loaded = current.value
                if (loaded.sections.isEmpty()) {
                    Box(Modifier.padding(padding)) { RivalsMessage(RivalText.NO_RIVALS, null, "fst.all-rivals.empty") }
                    return@FestivalScreen
                }
                val firstHeader = loaded.sections.firstOrNull()?.let { allRivalsHeaderKey(it.id) }
                val headerEdge = rememberPinnedHeaderEdge(
                    listState, firstHeader, ALL_RIVALS_LIST_SPACING, ALL_RIVALS_IS_HEADER
                )
                val endSpace = rememberPinnedHeaderEndSpace(
                    listState, firstHeader, ALL_RIVALS_LIST_SPACING,
                    padding.calculateBottomPadding(), ALL_RIVALS_IS_HEADER
                )
                val headerStart = with(LocalDensity.current) { 16.dp.toPx() }
                var listLeft by rememberMeasuredPx(0f)
                BoxWithConstraints(
                    Modifier.fillMaxSize()
                        .onGloballyPositioned { listLeft = it.positionInWindow().x }
                ) {
                    val wide = rememberWideColumns(maxWidth, listLeft.roundToInt(), 16.dp, 16.dp)
                    ProvideFoldLane(wide.leadingPane) {
                        LazyColumn(
                            state = listState,
                            contentPadding = PaddingValues(
                                start = 16.dp,
                                end = 16.dp,
                                top = padding.calculateTopPadding() + 8.dp,
                                bottom = padding.calculateBottomPadding() + endSpace,
                            ),
                            verticalArrangement = Arrangement.spacedBy(ALL_RIVALS_LIST_SPACING),
                            modifier = Modifier.fillMaxSize()
                                .pinnedHeaderEdgeFade(headerEdge, headerStart)
                                .testTag("fst.all-rivals.list"),
                        ) {
                            loaded.subtitle?.let { subtitle ->
                                item(key = "subtitle", contentType = "subtitle") {
                                    FoldLane {
                                        Text(
                                            subtitle,
                                            color = BrandTokens.textSecondary,
                                            style = MaterialTheme.typography.bodyLarge,
                                            modifier = Modifier.padding(bottom = 4.dp)
                                                .testTag("fst.all-rivals.subtitle"),
                                        )
                                    }
                                }
                            }
                            loaded.sections.forEachIndexed { sectionIndex, section ->
                                stickyHeader(
                                    key = allRivalsHeaderKey(section.id),
                                    contentType = "rival-header",
                                ) {
                                    FoldLane {
                                        AllRivalsBucketHeader(section.id, section.title, headerEdge)
                                    }
                                }
                                section.entries.forEachIndexed { rowIndex, entry ->
                                    val key = entry.key(rowIndex)
                                    item(key = key, contentType = "rival") {
                                        FoldLane {
                                            RivalCardSegment(
                                                rowIndex,
                                                section.entries.size,
                                                Modifier
                                                    .festivalFadeIn(revealed, fadeInStagger(sectionIndex))
                                                    .then(rememberHiddenUnderPinnedHeader(headerEdge, key)),
                                            ) {
                                                RivalRow(
                                                    entry,
                                                    onClick = {
                                                        shell.navigate(
                                                            RivalRoutes.detail(
                                                                entry.rival.accountId,
                                                                entry.rival.displayName,
                                                                scope,
                                                            )
                                                        )
                                                    },
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private const val ALL_RIVALS_HEADER_PREFIX = "all-rivals-header:"

private val ALL_RIVALS_LIST_SPACING = 0.dp

private val ALL_RIVALS_IS_HEADER: (Any) -> Boolean = {
    it is String && it.startsWith(ALL_RIVALS_HEADER_PREFIX)
}

private fun allRivalsHeaderKey(id: String): String = ALL_RIVALS_HEADER_PREFIX + id

/**
 * One sticky semantic bucket heading, recorded over the canonical pinned-header fade.
 */
@Composable
private fun AllRivalsBucketHeader(id: String, title: String, edge: PinnedHeaderEdgeState) {
    val key = allRivalsHeaderKey(id)
    SectionHeader(
        title,
        rememberPinnedHeaderRecorder(key, edge.layers)
            .then(rememberPinnedHeaderReadOrder(key, edge))
            .padding(horizontal = 4.dp)
            .testTag("fst.all-rivals.section.$id"),
    )
}

// endregion

// region Rival detail

/**
 * Rival Detail (`/rivals/:rivalId`, web `RivalDetailPage`): head-to-head summary and
 * the web's six categories as cards of five songs with "View All" into Rivalry.
 *
 * @param viewModel Comparison logic.
 * @param route Originating route (forwarded to Rivalry).
 * @param artworkUrl Artwork resolver.
 */
@Composable
fun RivalDetailScreen(viewModel: RivalDetailViewModel, route: RivalDetailRoute, artworkUrl: (String?) -> String?) {
    val shell = LocalShellActions.current
    val state by viewModel.state.collectAsStateWithLifecycle()
    val name by viewModel.displayName.collectAsStateWithLifecycle()
    val catalog by viewModel.catalog.collectAsStateWithLifecycle()
    val gridState = rememberLazyGridState()
    val categories = (state as? LoadState.Loaded)?.value?.categories.orEmpty()
    // Web: one per category once loaded; the grid's first item is the "You vs. Rival" header.
    // The page's fade window, here so Quick Links jumps rush it (load-transition R5).
    val fadeIn = rememberPageFadeInWindow()
    val quickLinks = rememberQuickLinks(gridState, "Quick Links", RivalQuickLinks.rivalDetail(categories), fadeInWindow = fadeIn) { id ->
        categories.indexOfFirst { RivalQuickLinks.categoryId(it.key) == id }.takeIf { it >= 0 }?.plus(1)
    }
    // Owner (#604): the rival's name over "Rivals", or over "{icon} {Instrument} Rivals" for a
    // single chart (the `FestivalScreen` bar subtitle, as on the instrument song board, #580).
    FestivalScreen(
        title = name ?: RivalText.RIVAL,
        isRoot = false,
        subtitle = RivalScopes.detailSubtitle(viewModel.scope),
        subtitleIcon = rivalScopeSubtitleIcon(viewModel.scope),
        fadeInWindow = fadeIn,
        actions = {
            QuickLinksAction(quickLinks, windowWidthDp().toInt())
            ViewProfileButton(route.rivalId, name)
        },
    ) { padding ->
        val revealed = rememberRevealed(state is LoadState.Loaded)
        when (val current = state) {
            LoadState.Loading -> LoadingView("Loading rival", Modifier.padding(padding))
            is LoadState.Failed -> ServiceStatusView(current.issue, "Rival unavailable", current.countdown, viewModel::retry, contentPadding = padding)
            is LoadState.Loaded -> {
                val content = current.value
                val player = shell.selectedPlayer?.displayName
                AdaptiveCardGrid(
                    contentPadding = PaddingValues(top = padding.calculateTopPadding() + 8.dp, bottom = padding.calculateBottomPadding()),
                    state = gridState,
                    testTag = "fst.rival-detail.grid",
                ) {
                    foldLaneItem(key = "header") {
                        Column(Modifier.padding(bottom = 4.dp)) {
                            Text(
                                "${player ?: "You"} vs. ${content.rivalName ?: name ?: "…"}",
                                style = MaterialTheme.typography.headlineSmall,
                                fontWeight = FontWeight.Bold,
                                color = BrandTokens.textPrimary,
                                modifier = Modifier.testTag("fst.rival-detail.title").semantics { heading() },
                            )
                            Text(content.summary, color = BrandTokens.textSecondary, modifier = Modifier.testTag("fst.rival-detail.summary"))
                        }
                    }
                    if (content.categories.isEmpty()) {
                        foldLaneItem(key = "empty") {
                            RivalsMessage(RivalText.NO_SONGS, null, "fst.rival-detail.empty")
                        }
                    }
                    content.categories.forEachIndexed { categoryIndex, category ->
                        item(key = category.key) {
                            Column(
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                                modifier = Modifier.testTag("fst.rival-detail.category.${category.key}").festivalFadeIn(revealed, fadeInStagger(categoryIndex + 1)).readingGroup(),
                            ) {
                                val openRivalry = { shell.navigate(RivalRoutes.rivalry(route, category.key, content.rivalName)) }
                                RivalSectionHeader(
                                    title = category.title,
                                    description = category.description,
                                    titleColor = categoryColor(category.sentiment),
                                    onSeeAll = openRivalry,
                                    seeAllTag = "fst.rival-detail.see-all.${category.key}",
                                )
                                // The category's rows share one card under its header (#603, iOS `FestivalGlassSection`).
                                GlassCard(Modifier.fillMaxWidth().testTag(RIVALS_CARD_TAG)) {
                                    Column(Modifier.padding(vertical = 4.dp)) {
                                        category.songs.take(RivalCategorization.PREVIEW_COUNT).forEachIndexed { index, song ->
                                            val catalogSong: Song? = catalog[song.songId]
                                            androidx.compose.runtime.key(song.key) {
                                                if (index > 0) RowSeparator()
                                                RivalSongRow(
                                                    song = song,
                                                    catalogSong = catalogSong,
                                                    artUrl = artworkUrl(catalogSong?.albumArt),
                                                    playerName = player,
                                                    rivalName = content.rivalName ?: name,
                                                    onClick = { shell.navigate(SongDetailRoute(song.songId)) },
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ViewProfileButton(rivalId: String, name: String?) {
    val shell = LocalShellActions.current
    IconButton(onClick = { shell.navigate(PlayerRoute(rivalId, name)) }, modifier = Modifier.testTag("fst.rival-detail.view-profile")) {
        Icon(Icons.Outlined.Person, contentDescription = name?.let { "View $it's Profile" } ?: "View Profile")
    }
}

// endregion

// region Rivalry

/**
 * Rivalry (`/rivals/:rivalId/rivalry?mode=`, web `RivalryPage`): every song in one
 * category with a native sort menu (the web keeps category order).
 *
 * @param viewModel Comparison logic (shares Rival Detail's cached read).
 * @param rivalId Rival.
 * @param mode Category key.
 * @param artworkUrl Artwork resolver.
 */
@Composable
fun RivalryScreen(viewModel: RivalDetailViewModel, rivalId: String, mode: String, artworkUrl: (String?) -> String?) {
    val shell = LocalShellActions.current
    val state by viewModel.state.collectAsStateWithLifecycle()
    val name by viewModel.displayName.collectAsStateWithLifecycle()
    val catalog by viewModel.catalog.collectAsStateWithLifecycle()
    val sort by viewModel.sort.collectAsStateWithLifecycle()
    var sortOpen by rememberSaveable { mutableStateOf(false) }
    val gridState = rememberLazyGridState()
    // No Quick Links: one link per song only repeated the list (owner, #545; quick-links variant).
    val fadeIn = rememberPageFadeInWindow()
    // Owner (#604): the section over the rival's name.
    FestivalScreen(
        title = RivalCategorization.title(mode),
        isRoot = false,
        subtitle = name ?: RivalText.RIVAL,
        fadeInWindow = fadeIn,
        actions = {
            Box {
                IconButton(onClick = { sortOpen = true }, modifier = Modifier.testTag("fst.rivalry.sort")) {
                    Icon(Icons.AutoMirrored.Filled.Sort, contentDescription = "Sort: ${sort.label}")
                }
                DropdownMenu(
                    expanded = sortOpen,
                    onDismissRequest = { sortOpen = false },
                    modifier = Modifier.popupTestTags().selectableGroup().testTag("fst.rivalry.sort.menu"),
                ) {
                    RivalrySort.entries.forEach { option ->
                        val isSelected = option == sort
                        DropdownMenuItem(
                            text = { Text(option.label) },
                            leadingIcon = { RadioButton(selected = isSelected, onClick = null) },
                            onClick = {
                                sortOpen = false
                                viewModel.setSort(option)
                            },
                            // A RadioButton without onClick adds no semantics; expose the
                            // choice on the item so TalkBack announces checked/not checked.
                            modifier = Modifier
                                .testTag("fst.rivalry.sort.${option.name.lowercase()}")
                                .semantics {
                                    role = Role.RadioButton
                                    selected = isSelected
                                },
                        )
                    }
                }
            }
            ViewProfileButton(rivalId, name)
        },
    ) { padding ->
        val revealed = rememberRevealed(state is LoadState.Loaded)
        when (val current = state) {
            LoadState.Loading -> LoadingView("Loading rivalry", Modifier.padding(padding))
            is LoadState.Failed -> ServiceStatusView(current.issue, "Rivalry unavailable", current.countdown, viewModel::retry, contentPadding = padding)
            is LoadState.Loaded -> {
                val content = current.value
                val category = viewModel.category(content, mode, sort)
                if (category == null || category.songs.isEmpty()) {
                    Box(Modifier.padding(padding)) { RivalsMessage(RivalText.NO_SONGS, null, "fst.rivalry.empty") }
                    return@FestivalScreen
                }
                val player = shell.selectedPlayer?.displayName
                // One card of rows (#603, iOS `RivalryScreen`): full-line lazy segments with no gap.
                AdaptiveCardGrid(
                    contentPadding = PaddingValues(top = padding.calculateTopPadding() + 8.dp, bottom = padding.calculateBottomPadding()),
                    maxColumns = 1,
                    state = gridState,
                    testTag = "fst.rivalry.list",
                    verticalItemSpacing = 0.dp,
                ) {
                    foldLaneItem(key = "header") {
                        Column(Modifier.fillMaxWidth().padding(bottom = 16.dp)) {
                            Text(
                                "vs. ${content.rivalName ?: name ?: "…"}",
                                style = MaterialTheme.typography.titleLarge,
                                fontWeight = FontWeight.Bold,
                                color = categoryColor(category.sentiment),
                                modifier = Modifier.testTag("fst.rivalry.title").semantics { heading() },
                            )
                            Text(category.description, color = BrandTokens.textSecondary)
                        }
                    }
                    val count = category.songs.size
                    category.songs.forEachIndexed { index, song ->
                        foldLaneItem(key = song.key, contentType = "song") {
                            val catalogSong = catalog[song.songId]
                            // Every segment takes the card's one fade (`load-transition` R11).
                            RivalCardSegment(index, count, Modifier.festivalFadeIn(revealed, fadeInStagger(1))) {
                                RivalSongRow(
                                    song = song,
                                    catalogSong = catalogSong,
                                    artUrl = artworkUrl(catalogSong?.albumArt),
                                    playerName = player,
                                    rivalName = content.rivalName ?: name,
                                    onClick = { shell.navigate(SongDetailRoute(song.songId)) },
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

// endregion
