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

fun main() {
    App.start()
}

/** Where the page is: `#/bo7/multiplayer`, `#/bo7/multiplayer/w/123`, `#/games`. */
data class Route(val gameId: String?, val mode: String?, val weaponId: Int?, val page: Page) {
    enum class Page { HOME, WEAPON, GAMES }

    companion object {
        fun current(): Route {
            val parts = window.location.hash.removePrefix("#").trim('/').split('/').filter { it.isNotEmpty() }
            if (parts.firstOrNull() == "games") return Route(null, null, null, Page.GAMES)
            val weapon = if (parts.getOrNull(2) == "w") parts.getOrNull(3)?.toIntOrNull() else null
            return Route(parts.getOrNull(0), parts.getOrNull(1), weapon, if (weapon != null) Page.WEAPON else Page.HOME)
        }

        fun home(game: String, mode: String) = "#/$game/$mode"
        fun weapon(game: String, mode: String, id: Int) = "#/$game/$mode/w/$id"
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

object App {
    val store = LocalStorageKeyValueStore()
    private val scope = MainScope()
    private val root get() = document.getElementById("app") as HTMLElement
    var games: List<Game> = emptyList()
        private set
    private val trackers = HashMap<String, GameTracker>()
    private val loading = HashMap<String, String?>()
    private var renderQueued = false

    fun start() {
        scope.launch {
            Strings.load(store.getString(Strings.KEY))
            LocalizedText.preferredLanguages = { listOf(Strings.language) }
            document.documentElement?.setAttribute("lang", Strings.language)
            games = GameRegistry.parse(fetchText("data/games.json"))
            window.addEventListener("hashchange", { render(scrollTop = true) })
            render()
        }
    }

    private suspend fun fetchText(path: String): String? = try {
        val response = window.fetch(path).await()
        if (response.ok) response.text().await() else null
    } catch (e: Throwable) {
        null
    }

    /** Downloads the game's data (all of it, before the first draw), then its tracker reads progress from local storage. */
    private fun load(game: Game) {
        if (game.id in loading && loading[game.id] == null) return
        loading[game.id] = null
        scope.launch {
            try {
                val service = DataService(game, MemoryDataCache(), SeedSource { null }, BrowserFetcher)
                service.refreshIfNeeded(null, emptyMap())
                val tracker = GameTracker(game, service, store)
                tracker.changeListener = { queueRender() }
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

    /** Redraws once on the next frame, however many changes came in. */
    fun queueRender() {
        if (renderQueued) return
        renderQueued = true
        window.requestAnimationFrame { renderQueued = false; render() }
    }

    fun render(scrollTop: Boolean = false) {
        if (games.isEmpty()) return
        val route = Route.current()
        if (route.page == Route.Page.GAMES) {
            draw(GamesView.render(games, trackers.keys), scrollTop)
            return
        }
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
            draw(LoadingView.render(game, failure) { loading.remove(game.id); load(game); render() }, scrollTop)
            return
        }
        val modes = tracker.visibleModes
        val mode = route.mode?.takeIf { it in modes }
        if (mode == null) {
            window.location.replace(Route.home(game.id, startMode(game, tracker)))
            return
        }
        store.putString(ModeSelection.startKey(game), mode)
        applyTheme(game, tracker.modeAccent(mode))
        val weapon = route.weaponId?.let(tracker::weapon)
        val view = if (weapon != null) WeaponView(tracker, mode, weapon).render() else HomeView(tracker, mode).render()
        draw(view, scrollTop)
    }

    private fun draw(view: HTMLElement, scrollTop: Boolean) {
        val y = window.scrollY
        root.innerHTML = ""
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
        s.style("--tint", theme?.tint ?: "#52D68A")
        s.style("--accent", accent?.let(::css) ?: theme?.tint ?: "#52D68A")
        s.style("--display", if (theme?.font == "Teko") "'Teko', var(--sans)" else "var(--sans)")
        s.style("--display-scale", if (theme?.font == "Teko") "1.3" else "1")
        document.title = "${game.shortName} Camo Tracker · Camo Track"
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
