package app.camotrack.web

import app.camotrack.android.core.Game
import app.camotrack.android.core.GameTracker
import app.camotrack.android.core.WeaponCategory
import app.camotrack.android.core.WeaponEntry
import org.w3c.dom.HTMLElement
import org.w3c.dom.HTMLInputElement
import org.w3c.dom.asList

/** The top bar: the game (tap to switch) and, under it, the modes. */
fun HTMLElement.topBar(t: GameTracker, mode: String, back: String? = null, title: String? = null) {
    add("header", "topbar") {
        add("div", "bar-row") {
            if (back != null) {
                button("a", "back", label = L("mw4.ui.back"), action = { App.go(back) }) {
                    setAttribute("href", back)
                    icon(Icon.back)
                }
            } else {
                add("a", "brand") {
                    setAttribute("href", "/")
                    img("/img/icon-96.png", "brand-icon", "Camo Track")
                }
            }
            if (title != null) {
                add("h1", "title", title)
            } else {
                button(cls = "game-switch", label = L("ct.ui.switch_game"), action = { App.go("#/games") }) {
                    add("span", "game-name", t.game.name.resolved())
                    icon(Icon.down, "icon small")
                }
            }
        }
        val modes = t.visibleModes
        if (modes.size > 1) {
            add("nav", "modes") {
                setAttribute("aria-label", L("ct.ui.mode"))
                for (m in modes) {
                    val target = if (back == null) Route.home(t.game.id, m) else null
                    button("button", if (m == mode) "mode on" else "mode", modeName(t, m), action = {
                        val route = Route.current()
                        App.go(target ?: Route.weapon(t.game.id, m, route.weaponId ?: 0))
                    }) {
                        style("--mode", css(t.modeAccent(m)))
                        if (m == mode) setAttribute("aria-current", "page")
                    }
                }
            }
        }
    }
}

object LoadingView {
    fun render(game: Game, failure: String?, retry: () -> Unit) = el("div", "page") {
        add("header", "topbar") {
            add("div", "bar-row") {
                add("a", "brand") { setAttribute("href", "/"); img("/img/icon-96.png", "brand-icon", "Camo Track") }
                button(cls = "game-switch", action = { App.go("#/games") }) {
                    add("span", "game-name", game.name.resolved())
                    icon(Icon.down, "icon small")
                }
            }
        }
        add("div", "loading") {
            if (failure == null) {
                add("div", "spinner")
                add("p", "muted", L("ct.web.loading", game.shortName))
            } else {
                add("p", null, L("ct.web.load_failed"))
                add("p", "muted small", failure)
                button(cls = "pill", text = L("ct.web.retry"), action = retry)
            }
        }
    }
}

object GamesView {
    fun render(games: List<Game>, loaded: Set<String>) = el("div", "page") {
        add("header", "topbar") {
            add("div", "bar-row") {
                add("a", "brand") { setAttribute("href", "/"); img("/img/icon-96.png", "brand-icon", "Camo Track") }
                add("h1", "title", L("ct.ui.games"))
            }
        }
        add("div", "games") {
            for (game in games) {
                button("a", "game-card", action = { App.go("#/${game.id}") }) {
                    setAttribute("href", "#/${game.id}")
                    style("--game-accent", game.theme?.tint ?: "#52D68A")
                    style("--game-bg", game.theme?.surface ?: "#151A17")
                    add("span", "game-short", game.shortName)
                    add("span", "game-long", game.name.resolved())
                }
            }
        }
        add("p", "footnote", L("ct.web.saved_here"))
    }
}

/** The Weapons tab: the mode's summary, pinned weapons and every class. */
class HomeView(private val t: GameTracker, private val mode: String) {
    private val accent = css(t.modeAccent(mode))

    fun render(): HTMLElement = el("div", "page") {
        topBar(t, mode)
        add("main", "content") {
            summary()
            val pinned = t.visiblePinnedWeaponIds.mapNotNull(t::weapon).filter { w -> t.weapons(mode).any { it.weaponId == w.weaponId } }
            if (pinned.isNotEmpty()) {
                add("h2", "section-title", L("mw4.ui.section.pinned"))
                add("div", "grid") { pinned.forEach { weaponCard(it) } }
            }
            search()
            for (category in t.categories(mode)) categorySection(category)
            add("p", "footnote", L("ct.web.saved_here"))
        }
    }

    private fun HTMLElement.summary() = add("section", "card summary") {
        val fraction = t.overallProgressFraction(mode)
        add("div", "summary-head") {
            add("span", "eyebrow", modeName(t, mode))
            add("span", "big", percent(fraction))
        }
        bar(fraction, accent, "bar thick")
        add("div", "counts") {
            val total = t.weaponCount(mode)
            fun count(name: String, done: Int, outOf: Int, color: String) = add("div", "count") {
                add("span", "count-value", "$done/$outOf")
                add("span", "count-name", name) { style("color", color) }
            }
            if (t.stepCount(mode) == 0) {
                count(L("ct.filter.all_camos"), t.totalGoldWeaponCount(mode), total, accent)
            }
            val track = t.completionist(mode)
            track.steps.forEachIndexed { step, camo ->
                count(camo.name, t.completionistCount(mode, step), total, css(camo.color))
            }
            if (t.finalEnabled(mode)) count(track.final.name, t.finalCamoCount(mode), 1, css(track.final.color))
            if (t.game.hasAccountMastery && t.stepCount(mode) > 0) {
                t.masteryCamos(mode).forEachIndexed { index, camo ->
                    val p = t.masteryProgress(mode, index + 1)
                    count(camo.name, p.done, p.total, css(camo.color))
                }
            }
        }
    }

    /** Filters the cards in place, so typing keeps its focus. */
    private fun HTMLElement.search() = add("div", "search") {
        add("input") {
            this as HTMLInputElement
            type = "search"
            placeholder = L("ct.web.search")
            setAttribute("aria-label", L("ct.web.search"))
            addEventListener("input", {
                val query = value.trim().lowercase()
                val page = closest(".content") ?: return@addEventListener
                for (section in page.querySelectorAll(".category").asList()) {
                    section as HTMLElement
                    var any = false
                    for (card in section.querySelectorAll(".weapon-card").asList()) {
                        card as HTMLElement
                        val hit = query.isEmpty() || (card.getAttribute("data-name") ?: "").contains(query)
                        card.hidden = !hit
                        any = any || hit
                    }
                    section.hidden = !any
                }
            })
        }
    }

    private fun HTMLElement.categorySection(category: WeaponCategory) = add("section", "category") {
        add("div", "category-head") {
            add("h2", "section-title", category.name.resolved())
            val done = t.goldWeaponCount(category, mode)
            add("span", "muted small", "$done/${category.weapons.size}")
        }
        add("div", "grid") { category.weapons.forEach { weaponCard(it) } }
    }

    private fun HTMLElement.weaponCard(weapon: WeaponEntry) {
        val id = weapon.weaponId
        val highest = t.highestCompletionist(mode, id)
        val track = t.completionist(mode)
        fun colorOf(index: Int) = if (index < track.steps.size) track.steps[index].color else track.final.color
        val href = Route.weapon(t.game.id, mode, id)
        button("a", "weapon-card", action = { App.go(href) }) {
            setAttribute("href", href)
            setAttribute("data-name", weapon.name.resolved().lowercase())
            val outline = highest?.let(::colorOf) ?: if (t.allCamosComplete(id, mode)) t.modeAccent(mode) else null
            if (outline != null) style("--outline", css(outline))
            img(weapon.imageURL, "weapon-img", weapon.name.resolved())
            add("div", "weapon-text") {
                add("span", "weapon-name", weapon.name.resolved())
                val counts = t.camoCounts(id, mode)
                add("span", "weapon-sub", "${counts.done}/${counts.total} ${L("mw4.ui.section.camos")} · ${levelText(t, id)}")
                bar(t.camoProgressFraction(id, mode), accent)
                if (t.stepCount(mode) > 0) add("div", "tiers") {
                    t.completionistCamos(mode).indices.forEach { index ->
                        add("span", if ((highest ?: -1) >= index) "tier on" else "tier") { style("--tier", css(colorOf(index))) }
                    }
                }
            }
        }
    }
}
