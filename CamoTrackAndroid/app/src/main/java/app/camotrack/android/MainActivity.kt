package app.camotrack.android

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.MilitaryTech
import androidx.compose.material.icons.filled.GpsFixed
import androidx.compose.material.icons.filled.Map
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import app.camotrack.android.ui.MilestoneBannerView
import app.camotrack.android.ui.hajin.HajinUndoOverlay
import app.camotrack.android.ui.bannerText
import androidx.compose.ui.graphics.vector.ImageVector
import app.camotrack.android.i18n.L
import app.camotrack.android.ui.AppPalette
import app.camotrack.android.ui.CamoTheme
import app.camotrack.android.ui.Fonts
import app.camotrack.android.ui.Ink
import app.camotrack.android.ui.hexColor
import app.camotrack.android.ui.screens.MasteryScreen
import app.camotrack.android.ui.screens.RouteScreen
import app.camotrack.android.ui.screens.StatsScreen
import app.camotrack.android.ui.screens.WeaponsHome
import app.camotrack.android.ui.screens.OnboardingScreen
import app.camotrack.android.ui.screens.WhatsNewScreen
import app.camotrack.android.ui.screens.findActivity
import app.camotrack.android.ui.share.ShareRequest
import app.camotrack.android.ui.share.ShareSheetHost
import app.camotrack.android.ui.share.Sharing
import app.camotrack.android.services.AdConsent
import app.camotrack.android.services.Ads
import app.camotrack.android.services.Interstitials
import app.camotrack.android.ui.LocalPalette
import app.camotrack.android.ui.sys
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    override fun onStop() {
        AppState.flushFirstEarned()
        super.onStop()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Light status and navigation bar icons: the app is always on a dark ground
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
        )
        if (savedInstanceState == null) openLink(intent)
        if (BuildConfig.DEBUG && intent?.getBooleanExtra("debug_seed", false) == true) DebugSeed.run(ladder = intent?.getBooleanExtra("debug_ladder", false) == true)
        // Raises a camo-list banner, so the rating ask that follows it can be
        // checked (`--ez debug_review true`, after debug_seed has finished guns)
        if (BuildConfig.DEBUG && intent?.getBooleanExtra("debug_review", false) == true) {
            app.camotrack.android.services.ReviewPrompt.debugReset(AppState.store)
            AppState.tracker.weapons(AppState.primaryMode).firstOrNull()?.let {
                AppState.milestone = app.camotrack.android.core.Milestone.CamosComplete(AppState.primaryMode, null, it.weaponId)
            }
        }
        // `--ez debug_premium true`: Premium without a purchase, for trying what it unlocks
        if (BuildConfig.DEBUG && intent?.getBooleanExtra("debug_premium", false) == true) app.camotrack.android.services.Premium.fakeBuy()
        if (BuildConfig.DEBUG && intent?.getBooleanExtra("debug_sync_wipe", false) == true) app.camotrack.android.services.GoogleSync.debugWipeDrive()
        setContent { Root() }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        openLink(intent)
    }

    override fun onResume() {
        super.onResume()
        // Free players: the ad SDK, once onboarding and the consent question are behind them
        Ads.start(this)
        // Announcements as pushes, once notifications are allowed
        app.camotrack.android.services.Push.sync(this, AppState.store)
        // Another device's progress may have landed while the app was away
        app.camotrack.android.services.GoogleSync.syncAll()
        // A finished weapon's card on the lock screen has been seen: move on
        app.camotrack.android.services.LockScreen.appOpened()
    }

    /** A notification's (or any) mw4camo:// link. */
    private fun openLink(intent: Intent?) {
        val link = intent?.data?.toString() ?: return
        if (link.startsWith("mw4camo://") || DeepLink.moveCode(link) != null) AppState.openLink(link)
    }
}

/** The game's look (games.json theme) over the defaults, accented by the Weapons tab's mode. */
@Composable
fun currentPalette(): AppPalette {
    val t = AppState.tracker
    AppState.revision
    val theme = t.game.theme
    val base = AppPalette()
    return base.copy(
        background = hexColor(theme?.background) ?: base.background,
        surface = hexColor(theme?.surface) ?: base.surface,
        surface2 = hexColor(theme?.surface2) ?: base.surface2,
        accent = androidx.compose.ui.graphics.Color(t.modeAccent(AppState.mode)),
        display = Fonts.named(theme?.font),
        displayScale = (theme?.fontScale ?: 1.0).toFloat(),
    )
}

@Composable
private fun Root() {
    // A language change redraws every screen in it
    key(AppState.languageTick) { Screens() }
}

@Composable
private fun Screens() {
    val palette = currentPalette()
    val context = LocalContext.current
    CamoTheme(palette) {
        val stack = AppState.stacks.getValue(AppState.tab)
        BackHandler(stack.isNotEmpty()) { AppState.pop() }
        // A tablet has Mastery beside the weapons instead of its tab, so a
        // start on Mastery (or a fold opened on it) lands on Weapons (iOS)
        val masteryColumn = app.camotrack.android.ui.hasMasteryColumn()
        LaunchedEffect(masteryColumn) { if (masteryColumn && AppState.tab == Tab.MASTERY) AppState.tab = Tab.WEAPONS }
        Scaffold(
            containerColor = palette.background,
            bottomBar = {
                Column {
                // Free players: the banner above the tabs on each tab's main screen (as on iPhone)
                if (stack.isEmpty()) app.camotrack.android.ui.AdBanner()
                // The labels stop growing at iOS's tab bar size: past it "Weapons" broke mid-word
                app.camotrack.android.ui.CapFontScale {
                NavigationBar(containerColor = palette.surface) {
                    TabItem(Tab.WEAPONS, app.camotrack.android.ui.Glyphs.tabWeapons, L("mw4.ui.section.weapons"))
                    if (!masteryColumn) TabItem(Tab.MASTERY, app.camotrack.android.ui.Glyphs.tabMastery, L("mw4.ui.section.mastery"))
                    // MW4's DMZ map and guide
                    if (AppState.tracker.game.hasHajin) TabItem(Tab.HAJIN, app.camotrack.android.ui.Glyphs.tabMap, L("mw4.ui.hajin.title"))
                    TabItem(Tab.STATS, app.camotrack.android.ui.Glyphs.tabStats, L("mw4.ui.tab.stats"))
                }
                }
                }
            },
        ) { padding ->
            Box(Modifier.padding(bottom = padding.calculateBottomPadding()).fillMaxSize()) {
                val route = stack.lastOrNull()
                when {
                    route != null -> RouteScreen(route, AppState.mode)
                    AppState.tab == Tab.WEAPONS -> WeaponsRoot(AppState.mode, masteryColumn)
                    AppState.tab == Tab.MASTERY -> MasteryScreen()
                    AppState.tab == Tab.HAJIN -> app.camotrack.android.ui.hajin.HajinHome()
                    else -> StatsScreen()
                }
                // A stash spend (an upgrade ticked as printed) offered for undo
                if (AppState.tab == Tab.HAJIN) HajinUndoOverlay()
                MilestoneOverlay()
            }
        }
        WeaponInterstitials()
        // After an update, once, never over onboarding (iOS shows it after the splash)
        LaunchedEffect(Unit) {
            if (!AppState.showsOnboarding && WhatsNew.shouldShow(AppState.store, AppState.store.getBoolean(AppState.HAS_ONBOARDED))) {
                AppState.showsWhatsNew = true
            }
        }
        if (AppState.showsWhatsNew && !AppState.showsOnboarding) {
            BackHandler { AppState.showsWhatsNew = false }
            WhatsNewScreen(onClose = { AppState.showsWhatsNew = false })
        }
        if (AppState.showsOnboarding) OnboardingScreen()
        // The DMZ stash photo reader, over the tabs once started
        app.camotrack.android.ui.hajin.scan.HajinScanHost()
        AdConsentQuestion()
        IconUnlocksBaseline()
        ShareSheetHost()
        ImportHost()
    }
}

/**
 * The Weapons tab's home: on a tablet, Mastery in a 300dp column beside the
 * weapons, shown or hidden from the title bar (iOS's iPad home).
 */
@Composable
private fun WeaponsRoot(mode: String, masteryColumn: Boolean) {
    val shows by app.camotrack.android.ui.Prefs.bool(app.camotrack.android.ui.MASTERY_COLUMN_KEY, true)
    if (!masteryColumn) {
        WeaponsHome(mode)
        return
    }
    val column = app.camotrack.android.ui.MasteryColumnWidth
    val windowWidth = androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp.dp
    Row(Modifier.fillMaxSize()) {
        val weaponsWidth = if (shows) windowWidth - column - 1.dp else windowWidth
        CompositionLocalProvider(app.camotrack.android.ui.LocalPaneWidth provides weaponsWidth) {
            Box(Modifier.weight(1f).fillMaxHeight()) { WeaponsHome(mode) }
        }
        AnimatedVisibility(
            shows,
            enter = androidx.compose.animation.expandHorizontally(expandFrom = Alignment.Start) + fadeIn(),
            exit = androidx.compose.animation.shrinkHorizontally(shrinkTowards = Alignment.Start) + fadeOut(),
        ) {
            Row(Modifier.fillMaxHeight()) {
                Box(Modifier.width(1.dp).fillMaxHeight().background(Ink.muted.copy(alpha = 0.12f)))
                CompositionLocalProvider(app.camotrack.android.ui.LocalPaneWidth provides column) {
                    Box(Modifier.width(column).fillMaxHeight()) { MasteryScreen(embedded = true) }
                }
            }
        }
    }
}

/** "Import your BO7 progress from the web?" and, after, how it went. */
@Composable
private fun ImportHost() {
    val payload = AppState.pendingImport
    if (payload != null) {
        val game = AppState.games.firstOrNull { it.id == payload.game }?.name?.resolved() ?: payload.game
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { AppState.pendingImport = null },
            containerColor = app.camotrack.android.ui.LocalPalette.current.surface2,
            title = { androidx.compose.material3.Text(app.camotrack.android.i18n.L("ct.transfer.title", game), color = app.camotrack.android.ui.Ink.text) },
            text = { androidx.compose.material3.Text(app.camotrack.android.i18n.L("ct.transfer.body"), color = app.camotrack.android.ui.Ink.muted) },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = { AppState.acceptImport() }) {
                    androidx.compose.material3.Text(app.camotrack.android.i18n.L("ct.transfer.import"))
                }
            },
            dismissButton = {
                androidx.compose.material3.TextButton(onClick = { AppState.pendingImport = null }) {
                    androidx.compose.material3.Text(app.camotrack.android.i18n.L("ct.transfer.cancel"))
                }
            },
        )
    }
    if (AppState.importExpired) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { AppState.importExpired = false },
            containerColor = app.camotrack.android.ui.LocalPalette.current.surface2,
            title = { androidx.compose.material3.Text(app.camotrack.android.i18n.L("ct.transfer.expired"), color = app.camotrack.android.ui.Ink.text) },
            text = { androidx.compose.material3.Text(app.camotrack.android.i18n.L("ct.transfer.expired_body"), color = app.camotrack.android.ui.Ink.muted) },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = { AppState.importExpired = false }) {
                    androidx.compose.material3.Text(app.camotrack.android.i18n.L("mw4.ui.done"))
                }
            },
        )
    }
    val result = AppState.importResult
    if (result != null) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { AppState.importResult = null },
            containerColor = app.camotrack.android.ui.LocalPalette.current.surface2,
            title = { androidx.compose.material3.Text(app.camotrack.android.i18n.L(if (result) "ct.transfer.done" else "ct.transfer.nothing"), color = app.camotrack.android.ui.Ink.text) },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = { AppState.importResult = null }) {
                    androidx.compose.material3.Text(app.camotrack.android.i18n.L("mw4.ui.done"))
                }
            },
        )
    }
}

/**
 * The "About ads" question where the law asks it (EU, EEA, UK, Switzerland),
 * for free players from their second session, once nothing else is up
 * (onboarding, What's New); then the ad SDK starts.
 */
@Composable
private fun AdConsentQuestion() {
    val context = LocalContext.current
    var asking by remember { mutableStateOf(false) }
    val busy = AppState.showsOnboarding || AppState.showsWhatsNew || Sharing.request != null
    LaunchedEffect(busy) {
        if (busy) return@LaunchedEffect
        kotlinx.coroutines.delay(1_000)
        asking = Ads.showsAds && AppState.store.getBoolean(Ads.PAST_FIRST_SESSION) && AdConsent.needsAsking(context, AppState.store)
    }
    if (!asking) return
    fun answer(yes: Boolean) {
        asking = false
        AdConsent.set(AppState.store, yes)
        Ads.start(context)
    }
    AlertDialog(
        onDismissRequest = {},
        containerColor = LocalPalette.current.surface2,
        title = { Text(L("ct.ads.consent.title"), color = Ink.text) },
        text = { Text(L("ct.ads.consent.message"), color = Ink.muted) },
        confirmButton = { TextButton(onClick = { answer(true) }) { Text(L("ct.ads.consent.yes")) } },
        dismissButton = { TextButton(onClick = { answer(false) }) { Text(L("ct.ads.consent.no")) } },
    )
}

/**
 * Opening a weapon notes it; coming back from one to a list (the Weapons
 * tab or a class) may show a full-screen ad (iOS Interstitials).
 */
@Composable
private fun WeaponInterstitials() {
    val context = LocalContext.current
    val top = AppState.stacks.getValue(AppState.tab).lastOrNull()
    LaunchedEffect(top, AppState.tab) {
        when (top) {
            is Route.Weapon -> Interstitials.leftWeapon = true
            null, is Route.WeaponCategory, Route.AllWeapons -> if (AppState.tab == Tab.WEAPONS || top != null) {
                context.findActivity()?.let { Interstitials.weaponClosed(it, AppState.store, AppState.tracker.game.id) }
            }
            else -> {}
        }
    }
}

/** The latest milestone's banner, at the top for six seconds (iOS's MilestoneBannerView in ContentView). */
@Composable
private fun BoxScope.MilestoneOverlay() {
    val milestone = AppState.milestone
    val context = LocalContext.current
    // A camo icon earned goes on the celebration banner that earned it, beside
    // Share (iOS). Several banners in one tap keep the icon on the last.
    var bannerIcon by remember { mutableStateOf<app.camotrack.android.services.AppIconChoice?>(null) }
    var bannerIconUsed by remember { mutableStateOf(false) }
    LaunchedEffect(milestone) {
        if (milestone == null) {
            bannerIcon = null; bannerIconUsed = false
        } else {
            app.camotrack.android.services.AppIcons.newlyEarned(AppState.tracker, AppState.store)?.let { bannerIcon = it; bannerIconUsed = false }
        }
    }
    // Outlives the banner's own effect, which clearing the banner cancels
    val reviewScope = rememberCoroutineScope()
    LaunchedEffect(milestone) {
        if (milestone != null) {
            kotlinx.coroutines.delay(6_000)
            if (AppState.milestone == milestone) AppState.milestone = null
            else return@LaunchedEffect
            // Finishing guns is the high point worth asking on (iOS): once the
            // celebration has gone, and never over another screen
            reviewScope.launch {
                kotlinx.coroutines.delay(500)
                val done = AppState.tracker.weaponsWithBaseCamosComplete
                if (AppState.milestone == null && !AppState.showsOnboarding && !AppState.showsWhatsNew && Sharing.request == null &&
                    app.camotrack.android.services.ReviewPrompt.shouldAsk(done, AppState.store)
                ) {
                    context.findActivity()?.let { app.camotrack.android.services.ReviewPrompt.ask(it, done, AppState.store) }
                }
            }
        }
    }
    AnimatedVisibility(
        visible = milestone != null,
        enter = slideInVertically { -it } + fadeIn(),
        exit = slideOutVertically { -it } + fadeOut(),
        modifier = Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 8.dp),
    ) {
        // Kept through the exit animation
        val shown = remember { mutableStateOf(milestone) }
        if (milestone != null) shown.value = milestone
        shown.value?.let { m ->
            // Its Share button (or a tap anywhere on it) opens the milestone's card
            val share = { Sharing.open(ShareRequest.Milestone(m)); AppState.milestone = null }
            MilestoneBannerView(
                bannerText(m), onShare = share, modifier = Modifier.clickable(onClick = share),
                icon = bannerIcon, iconInUse = bannerIconUsed,
                onIcon = {
                    val icon = bannerIcon
                    if (icon != null) {
                        if (icon.needsPremium && !app.camotrack.android.services.Premium.isPremium) {
                            // Locked: the picker says how to get it
                            AppState.milestone = null
                            AppState.push(Route.AppIcons)
                        } else {
                            app.camotrack.android.services.AppIcons.pick(context, AppState.store, icon)
                            bannerIconUsed = true
                        }
                    }
                },
            )
        }
    }
}

@Composable
private fun RowScope.TabItem(tab: Tab, icon: Int, label: String) {
    val selected = AppState.tab == tab
    NavigationBarItem(
        selected = selected,
        onClick = { if (selected) AppState.stacks.getValue(tab).clear() else AppState.tab = tab },
        icon = { Icon(androidx.compose.ui.res.painterResource(icon), contentDescription = null, modifier = androidx.compose.ui.Modifier.size(26.dp)) },
        label = { Text(label, maxLines = 1, softWrap = false) },
        colors = NavigationBarItemDefaults.colors(
            selectedIconColor = MaterialTheme.colorScheme.primary, selectedTextColor = MaterialTheme.colorScheme.primary,
            unselectedIconColor = Ink.muted, unselectedTextColor = Ink.muted,
            indicatorColor = MaterialTheme.colorScheme.surfaceVariant,
        ),
    )
}

/**
 * The first look at launch only notes the camo icons already earned, so an
 * existing player isn't told about every one; each icon earned after that is
 * offered on the celebration banner that earned it (iOS IconUnlocks).
 */
@Composable
private fun IconUnlocksBaseline() {
    LaunchedEffect(Unit) {
        if (!AppState.store.contains(app.camotrack.android.services.AppIcons.KNOWN_KEY)) {
            app.camotrack.android.services.AppIcons.newlyEarned(AppState.tracker, AppState.store)
        }
    }
}
