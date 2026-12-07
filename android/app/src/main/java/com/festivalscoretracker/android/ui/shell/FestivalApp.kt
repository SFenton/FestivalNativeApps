package com.festivalscoretracker.android.ui.shell

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.ShoppingBag
import androidx.compose.material.icons.filled.EmojiEvents
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.Menu
import androidx.compose.material.icons.filled.People
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.SportsEsports
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.ShoppingBag
import androidx.compose.material.icons.outlined.EmojiEvents
import androidx.compose.material.icons.outlined.LibraryMusic
import androidx.compose.material.icons.outlined.People
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.SportsEsports
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.PermanentDrawerSheet
import androidx.compose.material3.PermanentNavigationDrawer
import androidx.compose.material3.Text
import androidx.compose.material3.adaptive.HingeInfo
import androidx.compose.material3.adaptive.currentWindowSize
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuite
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteDefaults
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteItem
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteScaffoldLayout
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteType
import androidx.compose.material3.rememberDrawerState
import androidx.compose.material3.rememberSearchBarState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.createSavedStateHandle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavDestination.Companion.hasRoute
import androidx.navigation.NavGraph
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.NavGraphBuilder
import androidx.navigation.NavHostController
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import com.festivalscoretracker.android.AppContainer
import com.festivalscoretracker.android.core.nav.AdaptiveLayoutPolicy
import com.festivalscoretracker.android.core.nav.AppRoute
import com.festivalscoretracker.android.core.nav.DebugLaunch
import com.festivalscoretracker.android.core.nav.FestivalSection
import com.festivalscoretracker.android.core.nav.FestivalTabPolicy
import com.festivalscoretracker.android.core.nav.LeaderboardsTab
import com.festivalscoretracker.android.core.nav.LicensesRoute
import com.festivalscoretracker.android.core.nav.NavigationLayout
import com.festivalscoretracker.android.core.nav.PlayerHistoryRoute
import com.festivalscoretracker.android.core.nav.PlayerRoute
import com.festivalscoretracker.android.core.nav.SettingsTab
import com.festivalscoretracker.android.core.nav.ShopRoute
import com.festivalscoretracker.android.core.nav.ShopTab
import com.festivalscoretracker.android.core.nav.SongDetailRoute
import com.festivalscoretracker.android.core.nav.SongLeaderboardRoute
import com.festivalscoretracker.android.core.nav.SongsTab
import com.festivalscoretracker.android.core.nav.StatisticsRoute
import com.festivalscoretracker.android.core.nav.StatisticsTab
import com.festivalscoretracker.android.core.search.GlobalSearchLayout
import com.festivalscoretracker.android.core.search.PxRect
import com.festivalscoretracker.android.core.search.SearchDestination
import com.festivalscoretracker.android.core.search.SearchScope
import com.festivalscoretracker.android.core.search.ShellShortcut
import com.festivalscoretracker.android.core.settings.AppSettings
import com.festivalscoretracker.android.core.shell.DrawerEntry
import com.festivalscoretracker.android.core.shell.DrawerPolicy
import com.festivalscoretracker.android.core.shell.DrawerTarget
import com.festivalscoretracker.android.core.shell.FloatingToolbarPlacement
import com.festivalscoretracker.android.core.shell.ProfileChipAction
import com.festivalscoretracker.android.core.shell.ProfileChipPolicy
import com.festivalscoretracker.android.core.shell.ProfileRoutePolicy
import com.festivalscoretracker.android.core.shell.PxSpan
import com.festivalscoretracker.android.data.bands.searchBands
import com.festivalscoretracker.android.data.PagePreferencesLaunchSnapshot
import com.festivalscoretracker.android.data.notifications.playerNotifications
import com.festivalscoretracker.android.data.serviceinfo.serviceInfo
import com.festivalscoretracker.android.data.serviceinfo.serviceVersion
import com.festivalscoretracker.android.data.songs.watchDeselection
import com.festivalscoretracker.android.presentation.ShellViewModel
import com.festivalscoretracker.android.presentation.notifications.NotificationsViewModel
import com.festivalscoretracker.android.presentation.search.GlobalSearchViewModel
import com.festivalscoretracker.android.presentation.settings.SettingsViewModel
import com.festivalscoretracker.android.ui.background.ArtworkBackground
import com.festivalscoretracker.android.ui.bands.bandsDestinations
import com.festivalscoretracker.android.core.layout.OnDemandSplitPolicy
import com.festivalscoretracker.android.core.layout.SplitContext
import com.festivalscoretracker.android.core.layout.SplitListPage
import com.festivalscoretracker.android.core.layout.SplitStackItem
import com.festivalscoretracker.android.ui.common.ComingSoonScreen
import com.festivalscoretracker.android.ui.common.LocalOnDemandSplit
import com.festivalscoretracker.android.ui.common.OnDemandSplit
import com.festivalscoretracker.android.ui.common.OnDemandSplitEnvironment
import com.festivalscoretracker.android.ui.common.SplitBackRegistry
import com.festivalscoretracker.android.ui.common.SplitHandoffs
import com.festivalscoretracker.android.ui.common.paneRoute
import com.festivalscoretracker.android.ui.common.splitListPage
import com.festivalscoretracker.android.ui.common.FLOATING_TOOLBAR_MARGIN_DP
import com.festivalscoretracker.android.ui.common.FloatingToolbar
import com.festivalscoretracker.android.ui.common.FloatingToolbarHost
import com.festivalscoretracker.android.ui.common.LocalShellActions
import com.festivalscoretracker.android.ui.common.LocalShellPosture
import com.festivalscoretracker.android.ui.common.SearchChrome
import com.festivalscoretracker.android.ui.common.ShellActions
import com.festivalscoretracker.android.ui.common.shellPosture
import com.festivalscoretracker.android.ui.compete.competeDestinations
import com.festivalscoretracker.android.ui.firstrun.FirstRunDemoSongsSource
import com.festivalscoretracker.android.ui.firstrun.FirstRunHost
import com.festivalscoretracker.android.ui.firstrun.firstRunPage
import com.festivalscoretracker.android.ui.leaderboards.leaderboardsGraph
import com.festivalscoretracker.android.ui.notifications.NotificationsBell
import com.festivalscoretracker.android.ui.notifications.NotificationsSheet
import com.festivalscoretracker.android.ui.profile.PlayerHistoryScreen
import com.festivalscoretracker.android.ui.profile.PlayerProfileScreen
import com.festivalscoretracker.android.ui.profile.ProfileSheet
import com.festivalscoretracker.android.ui.profile.StatisticsScreen
import com.festivalscoretracker.android.ui.profile.playerHistoryViewModel
import com.festivalscoretracker.android.ui.profile.profileViewModel
import com.festivalscoretracker.android.ui.rivals.rivalsDestinations
import com.festivalscoretracker.android.ui.search.GlobalSearchHost
import com.festivalscoretracker.android.ui.settings.LicensesScreen
import com.festivalscoretracker.android.ui.settings.SettingsScreen
import com.festivalscoretracker.android.ui.settings.rememberFeedbackViewModel
import com.festivalscoretracker.android.ui.shop.ShopRouteScreen
import com.festivalscoretracker.android.ui.songdetail.SongDetailRouteScreen
import com.festivalscoretracker.android.ui.songdetail.SongLeaderboardRouteScreen
import com.festivalscoretracker.android.ui.songs.SongsRoute
import com.festivalscoretracker.android.ui.suggestions.suggestionsDestinations
import com.festivalscoretracker.android.ui.theme.BrandTokens
import com.festivalscoretracker.android.ui.theme.FestivalTheme
import com.festivalscoretracker.android.ui.whatsnew.WhatsNewHost
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.festivalscoretracker.android.ui.common.isLargeText

// region Root

/**
 * App root: theme, the single shared backdrop and the adaptive shell.
 *
 * @param container Process dependencies.
 * @param launch Debug launch extras for this activity creation.
 * @param shortcuts Activity key shortcuts (Ctrl+K, Search key, Ctrl+F) routed to the shell.
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun FestivalApp(
    container: AppContainer,
    launch: DebugLaunch,
    shortcuts: ShellShortcutBridge = remember { ShellShortcutBridge() },
    launchSnapshot: PagePreferencesLaunchSnapshot? = null,
) {
    val shellViewModel: ShellViewModel = viewModel { ShellViewModel(container.settings, launch, launchSnapshot?.settings) }
    val settings by shellViewModel.settings.collectAsStateWithLifecycle()
    FestivalTheme(
        appIncreaseContrast = settings?.increaseContrast == true,
        appReduceMotion = settings?.reduceMotion == true,
        appReduceTransparency = settings?.reduceTransparency == true,
    ) {
        LaunchedEffect(Unit) { container.selectedProfile.start(this, shellViewModel.settings.map { it?.selectedPlayer }) }
        LaunchedEffect(Unit) { container.songsPreferences.watchDeselection(this, shellViewModel.settings.map { it?.selectedPlayer }) }
        val lifecycle = LocalLifecycleOwner.current.lifecycle
        LaunchedEffect(container.liveUpdates, lifecycle) {
            val live = container.liveUpdates ?: return@LaunchedEffect
            lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { live.run() }
        }
        // Compose test tags double as UIAutomator resource ids for `device.py drive` journeys.
        Box(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }) {
            ArtworkBackground(container.background, forceStill = launch.stillBackground || settings?.disableAnimatedArtwork == true)
            settings?.let { FestivalShell(container, shellViewModel, it, launch, shortcuts) }
        }
    }
}

// endregion

// region Shell

/**
 * Material icon per section: filled while selected, outlined otherwise (M3 navigation bar,
 * rail and drawer: "Use filled icons for active state, outlined for inactive").
 *
 * @param selected Whether this section is the active destination.
 * @return Icon for the bar, rail or drawer item.
 */
internal fun FestivalSection.icon(selected: Boolean = false): ImageVector = if (selected) {
    when (this) {
        FestivalSection.Songs -> Icons.Filled.LibraryMusic
        FestivalSection.Suggestions -> Icons.Filled.AutoAwesome
        FestivalSection.Leaderboards -> Icons.Filled.EmojiEvents
        FestivalSection.Compete -> Icons.Filled.SportsEsports
        FestivalSection.Rivals -> Icons.Filled.People
        FestivalSection.Statistics -> Icons.Filled.BarChart
        FestivalSection.Shop -> Icons.Filled.ShoppingBag
        FestivalSection.Settings -> Icons.Filled.Settings
    }
} else {
    when (this) {
        FestivalSection.Songs -> Icons.Outlined.LibraryMusic
        FestivalSection.Suggestions -> Icons.Outlined.AutoAwesome
        FestivalSection.Leaderboards -> Icons.Outlined.EmojiEvents
        FestivalSection.Compete -> Icons.Outlined.SportsEsports
        FestivalSection.Rivals -> Icons.Outlined.People
        FestivalSection.Statistics -> Icons.Outlined.BarChart
        FestivalSection.Shop -> Icons.Outlined.ShoppingBag
        FestivalSection.Settings -> Icons.Outlined.Settings
    }
}

/**
 * Material 3 navigation suite type for the pure [NavigationLayout] policy.
 *
 * @param layout Policy result.
 * @param widthDp Window width (bars show inline labels from 600 dp).
 * @return Suite type.
 */
internal fun suiteType(layout: NavigationLayout, widthDp: Int): NavigationSuiteType = when (layout) {
    NavigationLayout.BottomBar ->
        if (AdaptiveLayoutPolicy.isRegularWidth(widthDp)) NavigationSuiteType.ShortNavigationBarMedium else NavigationSuiteType.ShortNavigationBarCompact
    NavigationLayout.Rail -> NavigationSuiteType.WideNavigationRailCollapsed
    NavigationLayout.PermanentDrawer -> NavigationSuiteType.NavigationDrawer
}

/**
 * The section whose root is nearest the top of the back stack.
 *
 * @param stack Current back stack.
 * @return Selected section, defaulting to Songs.
 */
private fun sectionFor(stack: List<NavBackStackEntry>): FestivalSection =
    stack.asReversed().firstNotNullOfOrNull { entry ->
        FestivalSection.entries.firstOrNull { entry.destination.hasRoute(it.root::class) }
    } ?: FestivalSection.Songs

/**
 * The drawer page shown above the selected tab's root (Rivals under Compete, Statistics on
 * Songs), so the modal drawer highlights the page rather than the tab under it (#610).
 *
 * @param stack Current back stack.
 * @return The drawer row, or null on a tab's own pages.
 */
private fun drawerPageFor(stack: List<NavBackStackEntry>): DrawerEntry? =
    DrawerPolicy.pageOf(
        stack.asReversed()
            .takeWhile { entry -> FestivalSection.entries.none { entry.destination.hasRoute(it.root::class) } }
            .asReversed()
            .map { entry -> { route: AppRoute -> entry.destination.hasRoute(route::class) } },
    )

/**
 * Switch tabs keeping per-tab history (except Statistics), or pop to the root on re-tap.
 *
 * @param target Section to show.
 * @param current Section shown now.
 */
private fun NavHostController.selectSection(target: FestivalSection, current: FestivalSection) {
    if (target == current) {
        popBackStack(target.root, inclusive = false)
        return
    }
    navigate(target.root) {
        popUpTo(graph.findStartDestination().id) { saveState = !FestivalTabPolicy.resetsPathOnLeave(current) }
        launchSingleTop = true
        restoreState = !FestivalTabPolicy.resetsPathOnLeave(target)
    }
}

/**
 * Open [route] as a child of [parent]'s tab (Rivals and Leaderboards under Compete on a phone,
 * #610): select the tab, keeping the tab being left in its saved state, return it to its root
 * and push [route], so the bar shows [parent] and Back returns to its root page. Choosing the
 * same row again resets the tab to root › [route], like re-tapping a tab.
 *
 * @param parent Tab the page belongs to.
 * @param route Page to push.
 * @param current Section shown now.
 */
private fun NavHostController.openChild(parent: FestivalSection, route: AppRoute, current: FestivalSection) {
    selectSection(parent, current)
    if (parent != current) popBackStack(parent.root, inclusive = false)
    navigate(route) { launchSingleTop = true }
}

/**
 * Open a drawer, Profile button, search or launch [target].
 *
 * @param target Where to go.
 * @param current Section shown now.
 */
private fun NavHostController.open(target: DrawerTarget, current: FestivalSection) {
    when (target) {
        is DrawerTarget.Section -> selectSection(target.section, current)
        is DrawerTarget.Child -> openChild(target.parent, target.route, current)
        is DrawerTarget.Push -> navigate(target.route) { launchSingleTop = true }
    }
}

/** Hinge bounds in window pixels. */
private fun HingeInfo.pxRect(): PxRect = PxRect(bounds.left.toInt(), bounds.top.toInt(), bounds.right.toInt(), bounds.bottom.toInt())

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FestivalShell(
    container: AppContainer,
    shellViewModel: ShellViewModel,
    settings: AppSettings,
    launch: DebugLaunch,
    shortcuts: ShellShortcutBridge,
) {
    val density = LocalDensity.current
    val windowSize = currentWindowSize()
    val widthDp = with(density) { windowSize.width.toDp().value.toInt() }
    val heightDp = with(density) { windowSize.height.toDp().value.toInt() }
    // The window's fold (Jetpack WindowManager), or a test's injected posture.
    val posture = shellPosture()
    val verticalHinge = posture.hingeList.firstOrNull { it.isSeparating && it.isVertical }
    val horizontalHinge = posture.hingeList.firstOrNull { it.isSeparating && !it.isVertical }
    val layout = AdaptiveLayoutPolicy.navigationLayout(widthDp, heightDp, posture.isTabletop)
    val navigationType = suiteType(layout, widthDp)
    val sections = FestivalTabPolicy.sections(shellViewModel.profileKind(settings), AdaptiveLayoutPolicy.isRegularWidth(widthDp), showShop = !settings.hideShop)
    val navController = rememberNavController()
    val stack by navController.currentBackStack.collectAsStateWithLifecycle()
    val selected = sectionFor(stack)
    val drawerPage = drawerPageFor(stack)
    val drawerState = rememberDrawerState(if (launch.opensDrawer) DrawerValue.Open else DrawerValue.Closed)
    val scope = rememberCoroutineScope()
    var showProfile by rememberSaveable { mutableStateOf(launch.opensProfileSheet) }
    var showNotifications by rememberSaveable { mutableStateOf(launch.opensNotifications) }
    val notificationsViewModel: NotificationsViewModel = viewModel {
        NotificationsViewModel(
            player = shellViewModel.settings.map { it?.selectedPlayer },
            load = { container.api.playerNotifications(it) },
            seenStore = container.notificationSeen,
            songTitle = { id -> runCatching { container.api.catalog().catalog.songs.firstOrNull { it.songId == id }?.title }.getOrNull() },
            artwork = { item ->
                val art = item.songId?.let { id -> runCatching { container.api.catalog().catalog.songs.firstOrNull { it.songId == id }?.albumArt }.getOrNull() }
                container.api.artworkUrl(art ?: item.payload?.albumArt)
            },
            experimentalRanks = shellViewModel.settings.map { it?.experimentalRanks == true },
        )
    }

    LaunchedEffect(sections) {
        val resolved = FestivalTabPolicy.resolve(selected, sections)
        if (resolved != selected) navController.selectSection(resolved, selected)
    }
    // Web parity: profile-only pages (Rivals, Statistics, Suggestions, Compete, Player History)
    // redirect to Songs while no profile is selected — deep links and a deselect included.
    val topDestination = stack.lastOrNull()?.destination
    val hasProfile = settings.selectedPlayer != null
    LaunchedEffect(topDestination, hasProfile) {
        val destination = topDestination ?: return@LaunchedEffect
        if (ProfileRoutePolicy.requiresProfile.any { destination.hasRoute(it) && ProfileRoutePolicy.redirectsToSongs(it, hasProfile) }) {
            navController.navigate(SongsTab) {
                popUpTo(navController.graph.findStartDestination().id) { inclusive = true }
                launchSingleTop = true
            }
        }
    }
    LaunchedEffect(Unit) {
        // A launch section that is not a tab at this width opens its pushed page (Statistics, #601).
        launch.section?.let { DrawerPolicy.sectionTarget(it, sections) }?.let { navController.open(it, FestivalSection.Songs) }
        launch.route?.let { navController.navigate(it) }
        launch.songQuery?.let { navController.navigate(SongDetailRoute(it, launch.songInstrument)) }
    }

    // region Global search

    val searchViewModel: GlobalSearchViewModel = viewModel {
        GlobalSearchViewModel(
            loadCatalog = { container.api.catalog().catalog.songs },
            searchPlayers = { query, limit -> container.api.searchPlayers(query, limit) },
            searchBands = { query, limit -> container.api.searchBands(query, limit) },
            selectedAccountId = { shellViewModel.settings.value?.selectedPlayer?.accountId },
            backoff = container.backoff,
            savedState = createSavedStateHandle(),
        )
    }
    val searchState = rememberSearchBarState()
    val presentation = GlobalSearchLayout.presentation(widthDp)
    val statusTop = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val fallbackRequester = with(density) {
        // Where the top bar's search action sits (before the avatar) when nothing reported yet.
        val top = (statusTop + 8.dp).roundToPx()
        PxRect(windowSize.width - 104.dp.roundToPx(), top, windowSize.width - 56.dp.roundToPx(), top + 48.dp.roundToPx())
    }
    // Live bounds of the one search entry in the window. Structural equality means an
    // unchanged layout report is a no-op; a fold, rotation or resize re-anchors an open surface.
    var requester by remember { mutableStateOf<PxRect?>(null) }
    // The field's bodyLarge line at the current font scale (Material's InputField text style).
    val fieldLineHeight = MaterialTheme.typography.bodyLarge.lineHeight
    val fullScreenFieldHeight = with(density) { GlobalSearchLayout.fieldHeight(fieldLineHeight.toPx(), this.density) }
    val anchor = remember(presentation, requester, windowSize, verticalHinge, horizontalHinge, fallbackRequester, fullScreenFieldHeight) {
        GlobalSearchLayout.anchor(
            presentation = presentation,
            requester = requester ?: fallbackRequester,
            windowWidth = windowSize.width,
            windowHeight = windowSize.height,
            density = density.density,
            verticalHinge = verticalHinge?.pxRect(),
            horizontalHinge = horizontalHinge?.pxRect(),
            fullScreenFieldHeight = fullScreenFieldHeight,
        )
    }
    val openSearch: (PxRect?) -> Unit = { rect ->
        if (rect != null) requester = rect
        searchViewModel.open()
    }
    val pageFind = remember { PageFindRegistry() }
    val latestOpen by rememberUpdatedState(openSearch)
    DisposableEffect(shortcuts, pageFind) {
        shortcuts.handler = { shortcut ->
            when (shortcut) {
                ShellShortcut.OpenSearch -> latestOpen(null)
                ShellShortcut.FindInPage -> if (!pageFind.find()) latestOpen(null)
            }
            true
        }
        onDispose { shortcuts.handler = null }
    }
    LaunchedEffect(Unit) {
        launch.searchQuery?.let { query ->
            withFrameNanos {}
            searchViewModel.open(query)
            launch.searchScope?.let(searchViewModel::toggleScope)
        }
    }

    // endregion

    val navBars = WindowInsets.navigationBars.asPaddingValues()
    val safeEnd = WindowInsets.safeDrawing.asPaddingValues().calculateEndPadding(LocalLayoutDirection.current)
    // Bars sit below the content (they pad the gesture area themselves); rails and the
    // drawer leave the content edge-to-edge, so it clears the system navigation itself.
    // Every window size floats screen actions in one M3 Expressive floating toolbar (web
    // bottom dock): over the bottom bar on compact windows, above the system navigation beside
    // a rail or drawer (owner, #576, replacing #309's top-app-bar tools on wider windows).
    // Global search stays in the top app bar and page filters inline above the content (#309).
    val floatingToolbar = remember { FloatingToolbarHost() }
    // On-demand split (#583): sub-pages moving into a pane, and Back for open panes.
    val splitHandoffs = remember { SplitHandoffs() }
    val splitBack = remember { SplitBackRegistry() }
    // Beside a rail or drawer the content reaches the window bottom: the toolbar rises above the
    // system navigation bar, and every page's content ends above it by the same amount.
    val toolbarLift = if (layout == NavigationLayout.BottomBar) 0.dp else navBars.calculateBottomPadding()
    // Only the chrome every page clears: FestivalScreen adds the toolbar band while the page's
    // toolbar shows tools, then one standard gap (BottomChromeSpacing, R7, #578), so a page
    // without tools ends one gap above the bottom bar instead of above an absent toolbar.
    val bottomPadding = PaddingValues(end = safeEnd, bottom = toolbarLift)
    // Only the phone top bar shows a hamburger; the rail header owns it on medium widths.
    val openDrawer: (() -> Unit)? = if (layout == NavigationLayout.BottomBar) ({ scope.launch { drawerState.open() } }) else null
    // Issue #290 (web getProfileClickDestination): with a profile selected the chip opens its
    // page, Statistics, like the drawer's profile row; only without one does it open the sheet.
    val profileChip: () -> Unit = {
        when (val action = ProfileChipPolicy.action(shellViewModel.profileKind(settings), sections)) {
            ProfileChipAction.ChooseProfile -> showProfile = true
            is ProfileChipAction.Open -> navController.open(action.target, selected)
        }
    }
    val actions = ShellActions(
        navigate = { route ->
            scope.launch { drawerState.close() }
            // A tab root (e.g. Songs after a profile tile saved its filter) switches tabs rather than pushing a copy.
            val section = FestivalSection.entries.firstOrNull { it.root == route }
            if (section != null && section in sections) navController.selectSection(section, selected) else navController.navigate(route)
        },
        back = { navController.popBackStack() },
        openDrawer = openDrawer,
        openProfile = { showProfile = true },
        profileChip = profileChip,
        selectedPlayer = settings.selectedPlayer,
        bottomPadding = bottomPadding,
        search = SearchChrome(presentation = presentation, open = openSearch, report = { requester = it }),
        // Web: the bell only exists while a profile is selected (operator 2026-09-28).
        notifications = if (settings.selectedPlayer != null) ({ NotificationsBell(notificationsViewModel) { showNotifications = true } }) else null,
        floatingToolbar = floatingToolbar,
    )
    val openDestination: (SearchDestination) -> Unit = { destination ->
        when (destination) {
            is SearchDestination.Push -> navController.navigate(destination.route)
            is SearchDestination.Section -> DrawerPolicy.sectionTarget(destination.section, sections)?.let { navController.open(it, selected) }
        }
    }

    // The content area's window bounds: the floating toolbar stays inside them (#576).
    var contentLeftPx by remember { mutableIntStateOf(0) }
    var contentWidthPx by remember { mutableIntStateOf(windowSize.width) }
    val direction = LocalLayoutDirection.current
    val profileKind = shellViewModel.profileKind(settings)
    val drawer = @Composable { tabTags: Boolean ->
        DrawerContent(
            visible = sections,
            selected = selected,
            profile = profileKind,
            player = settings.selectedPlayer,
            onSection = {
                scope.launch { drawerState.close() }
                navController.selectSection(it, selected)
            },
            onRoute = actions.navigate,
            onChild = { parent, route ->
                scope.launch { drawerState.close() }
                navController.openChild(parent, route, selected)
            },
            // The permanent drawer is the tab navigation, so it keeps showing the selected tab.
            page = if (tabTags) null else drawerPage,
            onOpenProfile = {
                scope.launch { drawerState.close() }
                showProfile = true
            },
            onDeselect = shellViewModel::deselectPlayer,
            showShop = !settings.hideShop,
            tabTags = tabTags,
            permanent = tabTags,
        )
    }
    val navigationSuite = @Composable {
        ChromeColors {
            if (layout == NavigationLayout.Rail) {
                FestivalRail(
                    sections = sections,
                    selected = selected,
                    player = settings.selectedPlayer,
                    onSection = { navController.selectSection(it, selected) },
                    onOpenDrawer = { scope.launch { drawerState.open() } },
                    onOpenProfile = profileChip,
                )
            } else {
                NavigationSuite(
                    navigationSuiteType = navigationType,
                    colors = NavigationSuiteDefaults.colors(
                        shortNavigationBarContainerColor = BrandTokens.cardBackground.copy(alpha = 0.96f),
                        shortNavigationBarContentColor = BrandTokens.textPrimary,
                        // Transparent so the animated/song backdrop shows through (operator 2026-09-28).
                        navigationDrawerContainerColor = Color.Transparent,
                    ),
                    modifier = when (layout) {
                        NavigationLayout.PermanentDrawer -> Modifier.width(AdaptiveLayoutPolicy.permanentDrawerWidth(density.fontScale).dp).testTag("fst.nav.permanent-drawer")
                        else -> Modifier.testTag("fst.nav.bar")
                    },
                ) {
                    if (layout == NavigationLayout.PermanentDrawer) {
                        drawer(true)
                    } else {
                        // Large text: five labels cannot fit a phone's bar (they cut to "Sugg",
                        // "Stati"), so the bar shows icons only and each icon carries its name.
                        val iconOnly = isLargeText()
                        sections.forEach { section ->
                            NavigationSuiteItem(
                                selected = section == selected,
                                onClick = { navController.selectSection(section, selected) },
                                icon = { Icon(section.icon(section == selected), contentDescription = if (iconOnly) section.title else null) },
                                label = if (iconOnly) null else ({ Text(section.title, maxLines = 1) }),
                                navigationSuiteType = navigationType,
                                modifier = Modifier.testTag("fst.nav.tab.${section.name.lowercase()}"),
                            )
                        }
                    }
                }
            }
        }
    }
    val content = @Composable {
        CompositionLocalProvider(LocalShellActions provides actions, LocalPageFind provides pageFind, LocalShellPosture provides posture) {
            NavigationSuiteScaffoldLayout(navigationSuite = navigationSuite, navigationSuiteType = navigationType) {
                Box(
                    Modifier
                        .fillMaxSize()
                        .onGloballyPositioned {
                            contentLeftPx = it.positionInWindow().x.toInt()
                            contentWidthPx = it.size.width
                        },
                ) {
                    // Rivals, Compete, Leaderboards and Song Detail open their sub-pages in a
                    // trailing pane where the window allows the iPhone Duo's split (#583).
                    val safeSpan = WindowInsets.safeDrawing.let { safe ->
                        PxSpan(safe.getLeft(density, LayoutDirection.Ltr), windowSize.width - safe.getRight(density, LayoutDirection.Ltr))
                    }
                    val splitGeometry = OnDemandSplitPolicy.geometry(
                        SplitContext(
                            windowWidthPx = windowSize.width,
                            windowHeightPx = windowSize.height,
                            density = density.density,
                            fontScale = density.fontScale,
                            container = PxSpan(contentLeftPx, contentLeftPx + contentWidthPx),
                            safe = safeSpan,
                            hinge = verticalHinge?.let { PxSpan(it.bounds.left.toInt(), it.bounds.right.toInt()) },
                            rtl = direction == LayoutDirection.Rtl,
                        ),
                    )
                    val split = remember(splitGeometry, toolbarLift, settings) {
                        OnDemandSplitEnvironment(
                            geometry = splitGeometry,
                            paneGraph = { festivalDestinations(navController, container, shellViewModel, settings) },
                            handoffs = splitHandoffs,
                            back = splitBack,
                            toolbarLift = toolbarLift,
                        )
                    }
                    // A full-width sub-page of a list page moves into its pane once the window splits.
                    LaunchedEffect(splitGeometry != null, stack) {
                        if (splitGeometry == null) return@LaunchedEffect
                        val entries = stack.filter { it.destination !is NavGraph }
                        val cut = OnDemandSplitPolicy.expandCut(entries.map { SplitStackItem(it.splitListPage(), it.paneRoute()) }) ?: return@LaunchedEffect
                        val list = entries[cut]
                        splitHandoffs.put(list.id, entries.drop(cut + 1).mapNotNull { it.paneRoute() })
                        navController.popBackStack(list.destination.id, inclusive = false)
                    }
                    CompositionLocalProvider(LocalOnDemandSplit provides split) {
                        FestivalNavHost(
                            navController = navController,
                            container = container,
                            shellViewModel = shellViewModel,
                            settings = settings,
                        )
                    }
                    // Composed after the NavHost, so an open trailing pane takes system Back before
                    // the page is popped, and before the drawer and global search, composed later.
                    BackHandler(enabled = splitBack.enabled) { splitBack.back() }
                    // Clipped to the content area, so the toolbar never draws over the bottom bar
                    // (issue #102). It never hides on scroll (R7, #577). The clip layer has no
                    // input or semantics, so touches and TalkBack pass through.
                    Box(Modifier.matchParentSize().clipToBounds()) {
                        // End-aligned (M3 Expressive floating toolbars may sit at the edge), where
                        // the web's mobile FAB dock sits; one shared toolbar per screen. It stays
                        // inside the owning page's pane, off the side system bars and cutout and on
                        // one side of a separating hinge; the start bound also limits a toolbar that
                        // fills the width. It holds page tools only: text fields stay inline above
                        // the content (issue #309).
                        val margin = with(density) { FLOATING_TOOLBAR_MARGIN_DP.dp.roundToPx() }
                        val safe = WindowInsets.safeDrawing
                        val insets = FloatingToolbarPlacement.insets(
                            content = PxSpan(contentLeftPx, contentLeftPx + contentWidthPx),
                            pane = floatingToolbar.pane,
                            safe = PxSpan(safe.getLeft(density, LayoutDirection.Ltr), windowSize.width - safe.getRight(density, LayoutDirection.Ltr)),
                            hinge = verticalHinge?.let { PxSpan(it.bounds.left.toInt(), it.bounds.right.toInt()) },
                            rtl = direction == LayoutDirection.Rtl,
                            marginPx = margin,
                        )
                        FloatingToolbar(
                            floatingToolbar,
                            Modifier
                                .align(Alignment.BottomEnd)
                                .absolutePadding(
                                    left = with(density) { insets.left.toDp() },
                                    right = with(density) { insets.right.toDp() },
                                    bottom = FLOATING_TOOLBAR_MARGIN_DP.dp + toolbarLift,
                                ),
                        )
                    }
                }
            }
        }
    }
    // One parent at every width: hosting the pages bare beside a permanent drawer but inside the
    // modal drawer otherwise rebuilt the NavHost whenever the window crossed the expanded width
    // (tablet rotation, unfolding, resizing) and reset page state: list scroll, an open license or
    // Filter sheet, picked filters (issues #106, #122, #126). The permanent layout keeps the modal
    // sheet closed and empty, so its anchors (sheet width) and system-back order stay those of the
    // modal layouts. Moving the pages with movableContentOf instead let the moved NavHost's back
    // callback outrank the drawer's (Back popped the page under an open drawer).
    val permanent = layout == NavigationLayout.PermanentDrawer
    // Material re-targets the drawer to the anchor nearest its old pixel offset when the sheet's
    // width changes, so a closed drawer reopened after a display-size (density) change such as
    // desktop → phone. Re-close it once the new anchors are laid out.
    val keepDrawerClosed = remember(permanent, density.density) { permanent || drawerState.isClosed }
    LaunchedEffect(permanent, density.density) {
        if (keepDrawerClosed) {
            withFrameNanos {}
            drawerState.snapTo(DrawerValue.Closed)
        }
    }
    ModalNavigationDrawer(
        drawerState = drawerState,
        // Edge swipes belong to system back; the drawer opens from the menu button only.
        gesturesEnabled = drawerState.isOpen && !permanent,
        // The drawerState overload adds M3's predictive back handling: system back closes
        // the open drawer instead of leaving the app. Its corners follow the display corners
        // (issue #55); without reported corners the shape is Material's default.
        drawerContent = {
            ChromeColors {
                ModalDrawerSheet(
                    drawerState = drawerState,
                    modifier = Modifier.testTag("fst.nav.modal-drawer"),
                    drawerShape = rememberConcentricDrawerShape(),
                    drawerContainerColor = BrandTokens.cardBackground,
                ) { if (!permanent) drawer(false) }
            }
        },
    ) { content() }
    GlobalSearchHost(
        viewModel = searchViewModel,
        searchState = searchState,
        presentation = presentation,
        anchor = anchor,
        artworkUrl = container.api::artworkUrl,
        onOpen = openDestination,
    )
    if (showProfile) {
        // Global search's engine narrowed to players and bands (issue #600, pattern search-scopes).
        val profileSearch: GlobalSearchViewModel = viewModel(key = "profile-search") {
            GlobalSearchViewModel(
                loadCatalog = { emptyList() },
                searchPlayers = { query, limit -> container.api.searchPlayers(query, limit) },
                searchBands = { query, limit -> container.api.searchBands(query, limit) },
                selectedAccountId = { shellViewModel.settings.value?.selectedPlayer?.accountId },
                backoff = container.backoff,
                savedState = createSavedStateHandle(),
                targets = SearchScope.profileTargets,
            )
        }
        LaunchedEffect(profileSearch) { profileSearch.open() }
        ProfileSheet(
            player = settings.selectedPlayer,
            searchViewModel = profileSearch,
            onOpen = openDestination,
            onViewPlayer = { accountId, name -> actions.navigate(PlayerRoute(accountId, name)) },
            onDeselect = shellViewModel::deselectPlayer,
            // Like the web SearchModal, closing forgets the query and scope.
            onDismiss = { showProfile = false; profileSearch.close() },
        )
    }
    if (showNotifications) {
        NotificationsSheet(
            viewModel = notificationsViewModel,
            onDismiss = { showNotifications = false },
            onNavigate = actions.navigate,
            onChooseProfile = { showProfile = true },
        )
    }
    val firstRunActive by container.firstRun.active.collectAsStateWithLifecycle()
    val firstRunSettled by container.firstRun.launchSettled.collectAsStateWithLifecycle()
    val whatsNewShown by container.whatsNew.shown.collectAsStateWithLifecycle()
    val firstRunDemoSongs = remember(container) {
        FirstRunDemoSongsSource({ container.api.catalog() }, container.shop.state, container.api.publicationChanges, container.api::artworkUrl)
    }
    FirstRunHost(
        center = container.firstRun,
        page = firstRunPage(stack.lastOrNull()),
        settings = settings,
        compact = !AdaptiveLayoutPolicy.isRegularWidth(widthDp),
        blocked = showProfile || showNotifications || whatsNewShown != null,
        destinationResolved = stack.lastOrNull() != null,
        demoSongs = firstRunDemoSongs,
    )
    // After the launch page's carousel (web order), never on a timer race with it; Settings replays it.
    // A separating hinge leaves compact panels: the sheet keeps to one side, a centred dialog would cross it.
    WhatsNewHost(
        controller = container.whatsNew,
        blocked = showProfile || showNotifications || firstRunActive != null || !firstRunSettled,
        compact = !AdaptiveLayoutPolicy.isRegularWidth(widthDp) || verticalHinge != null || horizontalHinge != null,
    )
}

/**
 * Navigation chrome (bar, rail, drawers) with white text and icons: Material's unselected
 * items use `onSurfaceVariant` and bar labels `secondary`, which read gray/purple against the
 * backdrop; the web and the operator want white chrome text (batch 6.6).
 *
 * @param content Chrome content.
 */
@Composable
internal fun ChromeColors(content: @Composable () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    MaterialTheme(
        colorScheme = scheme.copy(onSurfaceVariant = BrandTokens.textPrimary, secondary = BrandTokens.textPrimary, onSurface = BrandTokens.textPrimary),
        typography = MaterialTheme.typography,
        shapes = MaterialTheme.shapes,
        content = content,
    )
}

// endregion

// region Nav host

@Composable
private fun FestivalNavHost(
    navController: NavHostController,
    container: AppContainer,
    shellViewModel: ShellViewModel,
    settings: AppSettings,
) {
    NavHost(navController = navController, startDestination = SongsTab, modifier = Modifier.fillMaxSize()) {
        festivalDestinations(navController, container, shellViewModel, settings)
    }
}

/**
 * Register every app destination: the shell's `NavHost` and each list page's trailing pane
 * ([OnDemandSplit], issue #583) use the same graph.
 *
 * @param navController The shell's controller (Songs pushes Song Detail on it).
 * @param container App services.
 * @param shellViewModel Shell state.
 * @param settings Current settings.
 */
private fun NavGraphBuilder.festivalDestinations(
    navController: NavHostController,
    container: AppContainer,
    shellViewModel: ShellViewModel,
    settings: AppSettings,
) {
    val api = container.api
    composable<SongsTab> {
        // Songs never splits into list | detail (Apple OnDemandSplitPolicy): it fills the window
        // and lays its rows in two columns where `wide-columns` allows (#581); a tap always pushes
        // Song Detail full width.
        SongsRoute(container, shellViewModel, settings, onSongClick = { navController.navigate(SongDetailRoute(it.songId)) })
    }
    composable<SongDetailRoute> { entry ->
        val route = entry.toRoute<SongDetailRoute>()
        // The song's boards and Score History open beside it where the window splits (#583).
        OnDemandSplit(SplitListPage.SongDetail) {
            SongDetailRouteScreen(container, shellViewModel, settings, route.songId, embedded = false, instrument = route.instrument)
        }
    }
    composable<SongLeaderboardRoute> { entry ->
        SongLeaderboardRouteScreen(container, settings, entry.savedStateHandle.toRoute<SongLeaderboardRoute>(), entry.savedStateHandle)
    }
    leaderboardsGraph(container, shellViewModel, container.leaderboardPreferences)
    composable<SettingsTab> {
        val settingsViewModel: SettingsViewModel = viewModel {
            SettingsViewModel(container.settings, readServiceInfo = api::serviceInfo, readServiceVersion = api::serviceVersion)
        }
        val replayScope = rememberCoroutineScope()
        val compact = !AdaptiveLayoutPolicy.isRegularWidth(with(LocalDensity.current) { currentWindowSize().width.toDp().value.toInt() })
        SettingsScreen(settings, settingsViewModel, api.origin, onReplayFirstRun = { page ->
            replayScope.launch { container.firstRun.beginReplay(page, compact) }
        }, onShowWhatsNew = { replayScope.launch { container.whatsNew.replay() } }, feedback = rememberFeedbackViewModel(api))
    }
    suggestionsDestinations(container, shellViewModel.settings)
    composable<LicensesRoute> { LicensesScreen() }
    composable<StatisticsTab> {
        StatisticsScreen(profileViewModel(container, shellViewModel, accountId = null, name = null))
    }
    composable<StatisticsRoute> {
        StatisticsScreen(profileViewModel(container, shellViewModel, accountId = null, name = null), isRoot = false)
    }
    composable<PlayerRoute> { entry ->
        val route = entry.toRoute<PlayerRoute>()
        PlayerProfileScreen(profileViewModel(container, shellViewModel, route.accountId, route.displayName))
    }
    composable<PlayerHistoryRoute> { entry ->
        val route = entry.toRoute<PlayerHistoryRoute>()
        PlayerHistoryScreen(playerHistoryViewModel(container, shellViewModel, route))
    }
    bandsDestinations(container, shellViewModel.settings)
    rivalsDestinations(container, settings)
    competeDestinations(container, settings)
    composable<ShopTab> { ShopRouteScreen(container, shellViewModel, isRoot = true) }
    composable<ShopRoute> { ShopRouteScreen(container, shellViewModel) }
}

/**
 * Register an unported route with a placeholder screen.
 *
 * @param T Route type.
 * @param title Screen title.
 * @param isRoot Whether it is a tab root.
 */
private inline fun <reified T : AppRoute> NavGraphBuilder.placeholder(title: String, isRoot: Boolean = false) {
    composable<T> { entry -> ComingSoonScreen(title, isRoot, detail = entry.destination.route?.substringAfterLast('.')) }
}

// endregion
