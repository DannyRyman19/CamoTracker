package app.camotrack.web

import app.camotrack.android.core.BrowserFetcher
import app.camotrack.android.core.DataCache
import app.camotrack.android.core.DataService
import app.camotrack.android.core.Game
import app.camotrack.android.core.GameRegistry
import app.camotrack.android.core.GameTracker
import app.camotrack.android.core.LocalStorageKeyValueStore
import app.camotrack.android.core.LocalizedText
import app.camotrack.android.core.MasteryCamo
import app.camotrack.android.core.ModeSelection
import app.camotrack.android.core.SeedSource
import kotlinx.browser.document
import kotlinx.browser.window
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.await
import kotlinx.coroutines.launch
import org.w3c.dom.HTMLElement
import org.w3c.dom.events.KeyboardEvent

fun main() {
    App.start()
}

/**
 * Where the page is: `#/bo7/multiplayer` (Weapons), `…/mastery`, `…/stats`,
 * `…/settings`, `…/w/<weaponId>`, `…/o/<categoryId>[/<itemId>]`.
 */
data class Route(val gameId: String?, val mode: String?, val page: Page, val id: Int? = null, val itemId: Int? = null) {
    enum class Page { WEAPONS, MASTERY, STATS, SETTINGS, OVERLAY, WEAPON, OBJECTIVES, OBJECTIVE }

    val tab: Page get() = when (page) {
        Page.MASTERY, Page.STATS, Page.SETTINGS -> page
        else -> Page.WEAPONS
    }

    companion object {
        fun current(): Route {
            val parts = window.location.hash.removePrefix("#").trim('/').split('/').filter { it.isNotEmpty() }
            val game = parts.getOrNull(0)
            val mode = parts.getOrNull(1)
            val number = parts.getOrNull(3)?.toIntOrNull()
            val page = when (parts.getOrNull(2)) {
                "mastery" -> Page.MASTERY
                "stats" -> Page.STATS
                "settings" -> Page.SETTINGS
                "overlay" -> Page.OVERLAY
                "w" -> if (number != null) Page.WEAPON else Page.WEAPONS
                "o" -> when {
                    number == null -> Page.WEAPONS
                    parts.getOrNull(4)?.toIntOrNull() != null -> Page.OBJECTIVE
                    else -> Page.OBJECTIVES
                }
                else -> Page.WEAPONS
            }
            return Route(game, mode, page, number, parts.getOrNull(4)?.toIntOrNull())
        }

        fun home(game: String, mode: String) = "#/$game/$mode"
        fun tab(game: String, mode: String, page: Page) = when (page) {
            Page.MASTERY -> "#/$game/$mode/mastery"
            Page.STATS -> "#/$game/$mode/stats"
            Page.SETTINGS -> "#/$game/$mode/settings"
            Page.OVERLAY -> "#/$game/$mode/overlay"
            else -> home(game, mode)
        }
        fun weapon(game: String, mode: String, id: Int) = "#/$game/$mode/w/$id"
        fun objectives(game: String, mode: String, category: Int) = "#/$game/$mode/o/$category"
        fun objective(game: String, mode: String, category: Int, item: Int) = "#/$game/$mode/o/$category/$item"
    }
}

/** A game's downloads, kept for the visit only (the browser's cache keeps the files; an ETag makes the next visit a 304). */
private class MemoryDataCache : DataCache {
    private val files = HashMap<String, String>()
    override fun read(name: String): String? = files[name]
    override fun write(name: String, data: ByteArray, replaces: (String?) -> Boolean): Boolean {
        if (!replaces(files[name])) return false
        files[name] = data.decodeToString()
        return true
    }
}

/** Where Mastery moves beside the weapons (track.css's .mastery-side). */
const val WIDE = "(min-width: 1100px)"

object App {
    val store = LocalStorageKeyValueStore()
    private val scope = MainScope()
    private val root get() = document.getElementById("app") as HTMLElement
    var games: List<Game> = emptyList()
        private set
    private val trackers = HashMap<String, GameTracker>()
    private val loading = HashMap<String, String?>()
    private var renderQueued = false
    /** Hash changes this visit: back can return through them instead of jumping to a fixed page. */
    var navigations = 0
        private set

    fun start() {
        scope.launch {
            MoveToApp.readTestSwitch()
            Strings.load(store.getString(Strings.KEY))
            LocalizedText.preferredLanguages = { listOf(Strings.language) }
            document.documentElement?.setAttribute("lang", Strings.language)
            games = GameRegistry.parse(fetchText("data/games.json"))
            window.addEventListener("hashchange", { navigations++; closeMenus(); render(scrollTop = true) })
            document.addEventListener("click", { closeMenus() })
            document.addEventListener("keydown", { e -> if ((e as KeyboardEvent).key == "Escape") closeMenus() })
            render()
        }
    }

    private suspend fun fetchText(path: String): String? = try {
        val response = window.fetch(path).await()
        if (response.ok) response.text().await() else null
    } catch (e: Throwable) {
        null
    }

    /** Downloads the game's data (all of it, before the first draw); its tracker then reads progress from local storage. */
    private fun load(game: Game) {
        if (game.id in loading && loading[game.id] == null) return
        loading[game.id] = null
        scope.launch {
            try {
                val service = DataService(game, MemoryDataCache(), SeedSource { null }, BrowserFetcher)
                service.refreshIfNeeded(null, emptyMap())
                val tracker = GameTracker(game, service, store)
                tracker.changeListener = { queueRender(); StreamOverlay.refresh(); Nudge.changed() }
                tracker.milestoneListener = { Nudge.milestone(tracker, it) }
                trackers[game.id] = tracker
                loading.remove(game.id)
            } catch (e: Throwable) {
                loading[game.id] = e.message ?: e.toString()
            }
            render()
        }
    }

    fun go(hash: String) {
        window.location.hash = hash
    }

    /** Swaps the page without a history entry (a weapon's mode switch). */
    fun replace(hash: String) {
        window.location.replace(hash)
    }

    /** Redraws once on the next frame, however many changes came in. */
    fun queueRender() {
        if (renderQueued) return
        renderQueued = true
        window.requestAnimationFrame { renderQueued = false; render() }
    }

    fun render(scrollTop: Boolean = false) {
        if (games.isEmpty()) return
        val route = Route.current()
        val game = games.firstOrNull { it.id == route.gameId }
        if (game == null) {
            val saved = GameRegistry.saved(games, store)
            window.location.replace(Route.home(saved.id, startMode(saved)))
            return
        }
        store.putString(GameRegistry.KEY, game.id)
        applyTheme(game, null)
        val tracker = trackers[game.id]
        if (tracker == null) {
            val failure = loading[game.id]
            if (game.id !in loading) load(game)
            draw(loadingView(game, failure), scrollTop)
            return
        }
        val modes = tracker.visibleModes
        val mode = route.mode?.takeIf { it in modes }
        if (mode == null) {
            window.location.replace(Route.tab(game.id, startMode(game, tracker), route.tab))
            return
        }
        // Mastery is beside the weapons on a wide screen: its own tab only on a narrower one
        if (route.page == Route.Page.MASTERY && window.matchMedia(WIDE).matches) {
            window.location.replace(Route.home(game.id, mode))
            return
        }
        store.putString(ModeSelection.startKey(game), mode)
        // The overlay follows the game and mode in view, as the app's does
        if (StreamOverlay.tracker !== tracker || StreamOverlay.currentMode != mode) {
            StreamOverlay.tracker = tracker
            StreamOverlay.currentMode = mode
            StreamOverlay.refresh()
        }
        applyTheme(game, tracker.modeAccent(mode))
        val view = when (route.page) {
            Route.Page.WEAPON -> route.id?.let(tracker::weapon)?.let { WeaponView(tracker, mode, it).render() }
            Route.Page.OBJECTIVES -> ObjectivesView(tracker, mode).list(route.id!!)
            Route.Page.OBJECTIVE -> ObjectivesView(tracker, mode).item(route.id!!, route.itemId!!)
            Route.Page.MASTERY -> MasteryView(tracker, mode).render()
            Route.Page.STATS -> StatsView(tracker, mode).render()
            Route.Page.SETTINGS -> SettingsView(tracker, mode).render()
            Route.Page.OVERLAY -> OverlayView(tracker, mode).render()
            Route.Page.WEAPONS -> HomeView(tracker, mode).render()
        } ?: HomeView(tracker, mode).render()
        draw(view, scrollTop)
    }

    private fun draw(view: HTMLElement, scrollTop: Boolean) {
        val y = window.scrollY
        root.innerHTML = ""
        root.appendChild(el("div", "app-bar-slot") { with(Nudge) { appBar() } })
        root.appendChild(view)
        window.scrollTo(0.0, if (scrollTop) 0.0 else y)
    }

    private fun startMode(game: Game, tracker: GameTracker? = null): String {
        val all = game.modeIds
        val picked = ModeSelection.start(store.getString(ModeSelection.startKey(game)) ?: "", store.getString(ModeSelection.playedKey(game)) ?: "", all)
        val visible = tracker?.visibleModes ?: return picked
        return picked.takeIf { it in visible } ?: visible.first()
    }

    private fun applyTheme(game: Game, accent: Int?) {
        val s = document.documentElement as HTMLElement
        val theme = game.theme
        s.style("--bg", theme?.background ?: "#0B0F0D")
        s.style("--surface", theme?.surface ?: "#151A17")
        s.style("--surface2", theme?.surface2 ?: "#1D2420")
        s.style("--accent", accent?.let(::css) ?: theme?.tint ?: "#C9457E")
        val teko = theme?.font?.startsWith("Teko") == true
        s.style("--display", if (teko) "'Teko', var(--sans)" else "'Hitmarker', var(--sans)")
        s.style("--display-scale", if (teko) (theme?.fontScale ?: 1.3).toString() else "1")
        document.title = "${game.shortName} Camo Tracker · Camo Track"
    }

    private fun loadingView(game: Game, failure: String?) = el("div", "page") {
        add("header", "topbar") {
            add("div", "bar-row center") { add("span", "title", game.name.resolved()) }
        }
        add("div", "loading") {
            if (failure == null) {
                add("div", "spinner")
                add("p", "muted", L("ct.web.loading", game.shortName))
            } else {
                add("p", null, L("ct.web.load_failed"))
                add("p", "muted small", failure)
                button(cls = "pill", text = L("ct.web.retry"), action = { loading.remove(game.id); load(game); render() })
            }
        }
    }
}

// MARK: The shell: title bar and tab bar

/** A tab's page: its bar, its content, the app strip, and the tab bar (Weapons, Mastery, Stats). */
fun page(t: GameTracker, mode: String, tab: Route.Page, top: HTMLElement.() -> Unit, content: HTMLElement.() -> Unit) = el("div", "page has-tabs") {
    add("header", "topbar") {
        add("div", "bar-row") {
            top()
            tabBar(t, mode, tab, "tabs-top")
        }
    }
    add("main", "content") {
        content()
        appStrip()
    }
    tabBar(t, mode, tab, "tabs-bottom")
}

private fun HTMLElement.tabBar(t: GameTracker, mode: String, current: Route.Page, cls: String) = add("nav", "tabs $cls") {
    setAttribute("aria-label", "Camo Track")
    for ((page, glyph, key) in listOf(
        Triple(Route.Page.WEAPONS, "tab_weapons", "mw4.ui.section.weapons"),
        Triple(Route.Page.MASTERY, "tab_mastery", "mw4.ui.section.mastery"),
        Triple(Route.Page.STATS, "tab_stats", "mw4.ui.tab.stats"),
    )) {
        val on = page == current
        add("a", (if (on) "tab on" else "tab") + if (page == Route.Page.MASTERY) " tab-mastery" else "") {
            setAttribute("href", Route.tab(t.game.id, mode, page))
            if (on) setAttribute("aria-current", "page")
            add("span", "tab-icon") { glyph(glyph, if (on) "var(--accent)" else "var(--muted)") }
            add("span", "tab-label", L(key))
        }
    }
}

/** The Weapons title: "MW4 Multiplayer ⌄", a menu of the modes played and the games. */
fun HTMLElement.gameModeTitle(t: GameTracker, mode: String, page: Route.Page) {
    val accent = css(t.modeAccent(mode))
    val modes = MenuSection(L("mw4.ui.mostly_play"), t.visibleModes.map { m ->
        MenuItem(modeName(t, m), m == mode, { App.go(Route.tab(t.game.id, m, page)) }, glyph = modeGlyph(m), glyphColor = css(t.modeAccent(m)))
    })
    val games = MenuSection(L("ct.ui.game"), App.games.map { g ->
        MenuItem(g.name.resolved(), g.id == t.game.id, { if (g.id != t.game.id) App.go("#/${g.id}") })
    })
    menu("title-button", L("mw4.ui.mostly_play"), listOf(modes, games)) {
        add("span", "title-game", t.game.shortName) { style("color", accent) }
        add("span", "title-mode", modeName(t, mode))
        add("span", "title-chevron") { innerHTML = Icon.expand; style("color", accent) }
    }
}

/** A plain tab title with Customise beside it. */
fun HTMLElement.tabTitle(text: String) = add("h1", "tab-title", text)

fun HTMLElement.settingsButton(t: GameTracker, mode: String) = add("a", "icon-button") {
    setAttribute("href", Route.tab(t.game.id, mode, Route.Page.SETTINGS))
    setAttribute("aria-label", L("mw4.ui.customise"))
    icon(Icon.tune)
}

/** A pushed page's bar: back, the title, and actions. */
fun HTMLElement.pushedBar(back: String, title: String, actions: HTMLElement.() -> Unit = {}) = add("header", "topbar") {
    add("div", "bar-row") {
        add("a", "back") {
            setAttribute("href", back)
            setAttribute("aria-label", L("mw4.ui.back"))
            setAttribute("data-back", "true")
            addEventListener("click", { e ->
                // Back to where the page was opened from when that was in this tracker
                if (App.navigations > 0) {
                    e.preventDefault()
                    window.history.back()
                }
            })
            icon(Icon.back)
        }
        add("h1", "pushed-title", title)
        add("div", "bar-actions") { actions() }
    }
}

val MasteryCamo.name: String get() = dataName() ?: L(nameKey)

fun modeName(t: GameTracker, mode: String): String = t.modeDefinition(mode)?.name?.resolved() ?: L(t.modeNameKey(mode))

fun levelGateText(t: GameTracker, level: Int, weaponId: Int, kind: String): String {
    val gate = t.levelGate(level, weaponId)
    return if (gate.countsUnlocks) L("mw4.ui.camo_unlocks_$kind", gate.value) else L("mw4.ui.camo_level_$kind", gate.value)
}

/** "P1 · LVL 12/71" or "17/40 UNLOCKS". */
fun levelText(t: GameTracker, id: Int): String {
    val weapon = t.weapon(id) ?: return ""
    val max = t.maxLevel(weapon)
    return if (!t.countsUnlocks(id)) {
        val prestige = t.prestige(id)
        (if (prestige > 0) "P$prestige · " else "") + L("ct.ui.level_short", t.level(id), max)
    } else {
        L("mw4.ui.unlocks_short", GameTracker.unlocks(t.level(id)), GameTracker.unlocks(max))
    }
}
