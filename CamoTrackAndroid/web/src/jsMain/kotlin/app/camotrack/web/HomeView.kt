package app.camotrack.web

import app.camotrack.android.core.GameTracker
import app.camotrack.android.core.LiveObjective
import app.camotrack.android.core.MasteryKind
import app.camotrack.android.core.ObjectiveCategory
import app.camotrack.android.core.Suggestion
import app.camotrack.android.core.WeaponEntry
import app.camotrack.android.core.WeaponFilter
import org.w3c.dom.HTMLElement
import org.w3c.dom.HTMLInputElement

// Filter and sort, as the apps keep them (iOS raw values)

enum class ProgressSort(val raw: String, val key: String) {
    NATURAL("natural", "mw4.ui.sort.default"),
    ALPHABETICAL("alphabetical", "mw4.ui.sort.alphabetical"),
    PROGRESS_DESC("progressDesc", "mw4.ui.sort.progress_desc"),
    PROGRESS_ASC("progressAsc", "mw4.ui.sort.progress_asc"),
    LEVEL("level", "mw4.ui.sort.level"),
    CLOSEST("closest", "ct.sort.closest");

    companion object {
        fun from(raw: String?) = entries.firstOrNull { it.raw == raw } ?: NATURAL
    }
}

val WeaponFilter.raw: String
    get() = when (this) {
        WeaponFilter.ALL -> "all"
        WeaponFilter.INCOMPLETE -> "incomplete"
        WeaponFilter.COMPLETE -> "complete"
        WeaponFilter.NOT_STARTED -> "notStarted"
        WeaponFilter.READY -> "ready"
        WeaponFilter.ALMOST_THERE -> "almostThere"
        WeaponFilter.ON_MILITARY -> "onMilitary"
        WeaponFilter.ON_SPECIAL -> "onSpecial"
        WeaponFilter.IN_COMPLETIONIST -> "inCompletionist"
        WeaponFilter.ON_STEP_0 -> "onStep0"
        WeaponFilter.ON_STEP_1 -> "onStep1"
        WeaponFilter.ON_STEP_2 -> "onStep2"
        WeaponFilter.HAS_FINAL -> "hasFinal"
    }

fun weaponFilterFrom(raw: String?): WeaponFilter = WeaponFilter.entries.firstOrNull { it.raw == raw } ?: WeaponFilter.ALL

fun WeaponFilter.label(t: GameTracker, mode: String): String = when (this) {
    WeaponFilter.ALL -> L("mw4.ui.filter.all")
    WeaponFilter.INCOMPLETE -> L("ct.filter.camos_to_earn")
    WeaponFilter.COMPLETE -> L("ct.filter.all_camos")
    WeaponFilter.NOT_STARTED -> L("ct.filter.not_started")
    WeaponFilter.READY -> L("mw4.ui.filter.ready")
    WeaponFilter.ALMOST_THERE -> L("ct.filter.almost_there")
    WeaponFilter.ON_MILITARY -> L("mw4.ui.filter.on_military")
    WeaponFilter.ON_SPECIAL -> L("mw4.ui.filter.on_special")
    WeaponFilter.IN_COMPLETIONIST -> L("mw4.ui.filter.in_completionist")
    WeaponFilter.ON_STEP_0, WeaponFilter.ON_STEP_1, WeaponFilter.ON_STEP_2 ->
        L("mw4.ui.filter.on_step", t.completionistCamos(mode).getOrNull(step ?: 0)?.name ?: "")
    WeaponFilter.HAS_FINAL -> L("mw4.ui.filter.has_final", t.lastCompletionist(mode).name)
}

val WeaponFilter.section: String
    get() = when (this) {
        WeaponFilter.ALL, WeaponFilter.INCOMPLETE, WeaponFilter.COMPLETE, WeaponFilter.NOT_STARTED -> L("ct.filter.section.show")
        WeaponFilter.READY, WeaponFilter.ALMOST_THERE -> L("ct.filter.section.next")
        WeaponFilter.ON_MILITARY, WeaponFilter.ON_SPECIAL, WeaponFilter.IN_COMPLETIONIST -> L("ct.filter.section.stage")
        else -> L("ct.filter.section.completionist")
    }

fun WeaponFilter.hint(t: GameTracker, mode: String): String? = when (this) {
    WeaponFilter.ALL -> null
    WeaponFilter.INCOMPLETE -> L("ct.filter.hint.incomplete")
    WeaponFilter.COMPLETE -> L("ct.filter.hint.complete")
    WeaponFilter.NOT_STARTED -> L("ct.filter.hint.not_started")
    WeaponFilter.READY -> L("ct.filter.hint.ready")
    WeaponFilter.ALMOST_THERE -> L("ct.filter.hint.almost_there")
    WeaponFilter.ON_MILITARY -> L("ct.filter.hint.on_military")
    WeaponFilter.ON_SPECIAL -> L("ct.filter.hint.on_special")
    WeaponFilter.IN_COMPLETIONIST -> L("ct.filter.hint.in_completionist")
    WeaponFilter.ON_STEP_0, WeaponFilter.ON_STEP_1, WeaponFilter.ON_STEP_2 -> {
        val s = step ?: 0
        if (s == 0) L("ct.filter.hint.on_first_step")
        else t.completionistCamos(mode).getOrNull(s - 1)?.let { L("ct.filter.hint.on_step", it.name) }
    }
    WeaponFilter.HAS_FINAL -> L("ct.filter.hint.has_final")
}

fun sortedWeapons(t: GameTracker, weapons: List<WeaponEntry>, mode: String, filter: WeaponFilter, sort: ProgressSort): List<WeaponEntry> {
    val shown = weapons.filter { t.matches(filter, mode, it.weaponId) }
    fun progress(w: WeaponEntry) = t.camoProgressFraction(w.weaponId, mode)
    fun level(w: WeaponEntry) = t.prestige(w.weaponId) + t.level(w.weaponId).toDouble() / maxOf(t.maxLevel(w), 1)
    return when (sort) {
        ProgressSort.NATURAL -> shown
        ProgressSort.ALPHABETICAL -> shown.sortedBy { it.name.resolved().lowercase() }
        ProgressSort.PROGRESS_DESC -> shown.sortedByDescending(::progress)
        ProgressSort.PROGRESS_ASC -> shown.sortedBy(::progress)
        ProgressSort.LEVEL -> shown.sortedByDescending(::level)
        ProgressSort.CLOSEST -> t.closestFirst(shown, mode)
    }
}

const val WEAPON_SORT_KEY = "mw4_weapon_sort"
const val WEAPON_FILTER_KEY = "mw4_weapon_filter"
const val HOME_CLASS_KEY = "mw4_home_class"

/** What a mode-wide step still waits for ("Needs 33 Platinum"), null once open. */
class Locks(private val t: GameTracker, private val mode: String) {
    private val track = t.completionist(mode)

    val harmonic: String?
        get() {
            if (track.steps.size < 3) return null
            val gate = t.completionistModeGateProgress(mode, 2)
            if (gate.done >= gate.total) return null
            return needs(gate.total, track.steps[1].name)
        }

    val final: String?
        get() {
            val needed = t.harmonicBreaksNeeded(mode)
            val have = t.harmonicBreakCount(mode)
            if (needed <= 0 || have >= needed) return null
            return needs(needed, track.last.name)
        }

    fun mastery(tier: Int): String? {
        if (t.masteryKind(mode, tier) != MasteryKind.MODE || t.isModeMasteryAvailable(mode, tier)) return null
        if (tier == 1) return needs(t.weaponCount(mode), t.lastCompletionist(mode).name)
        return L("ct.lock.needs_camo", t.masteryCamos(mode)[tier - 2].name)
    }

    companion object {
        fun needs(count: Int, camo: String) = L("ct.lock.needs", count, camo)
    }
}

/** The home summary: Gold, Platinum, Harmonic Break, then the final camo or the Mastery tier, then 100%+. */
fun summaryStats(t: GameTracker, mode: String): List<Stat> {
    val total = t.launchRoster(mode)
    fun capped(n: Int) = t.launchProgress(n, mode).done
    fun fraction(done: Int, of: Int) = if (of > 0) done.toDouble() / of else 0.0
    val track = t.completionist(mode)
    val completeCount = capped(t.totalGoldWeaponCount(mode))
    val harmonicCount = capped(t.harmonicBreakCount(mode))
    val final = track.final
    val finalCount = capped(t.finalCamoCount(mode))
    val tier = (1..3).firstOrNull { !t.isMasteryAchieved(mode, it) } ?: 3
    val mastery = t.masteryCamos(mode)[tier - 1]
    val masteryProgress = t.masteryProgress(mode, tier)
    val masteryDone = t.isMasteryAchieved(mode, tier)
    val locks = Locks(t, mode)
    val gold = track.first
    val stats = mutableListOf(
        Stat("$completeCount/$total", gold.name, if (total > 0 && completeCount == total) gold.gradient else null,
            fraction(completeCount, total), Palette.gold),
    )
    for (step in 1 until track.steps.size) {
        val camo = track.steps[step]
        val count = capped(t.completionistCount(mode, step))
        stats += Stat("$count/$total", camo.name, if (total > 0 && count == total) camo.gradient else null,
            fraction(count, total), camo.color, camo.gradient, lockedHint = if (step == 2 && count == 0) locks.harmonic else null)
    }
    val hasFinal = t.finalEnabled(mode)
    val divergenceDone = !hasFinal || (total > 0 && finalCount >= total)
    val hasMastery = t.game.hasAccountMastery
    if (divergenceDone) {
        if (hasMastery) {
            stats += Stat("${masteryProgress.done}/${masteryProgress.total}", mastery.name, if (masteryDone) mastery.gradient else null,
                fraction(masteryProgress.done, masteryProgress.total), mastery.color, mastery.gradient,
                lockedHint = if (masteryProgress.done == 0) locks.mastery(tier) else null)
        }
    } else {
        stats += Stat("$finalCount/$total", final.name, null, fraction(finalCount, total), final.color, final.gradient,
            lockedHint = if (finalCount == 0) locks.final else null)
    }
    val showsHundred = if (hasMastery) t.isMasteryAchieved(mode, 3) else (if (hasFinal) finalCount else harmonicCount) >= total
    if (showsHundred) {
        val full = t.fullRosterFinalProgress(mode)
        stats += Stat("${full.done}/${full.total}", L("mw4.ui.stats.100_plus"), if (t.is100PlusAchieved(mode)) Palette.platinumColors else null,
            fraction(full.done, full.total), Palette.platinumColors[0], Palette.platinumColors)
    }
    return stats
}

/** The Weapons tab: search, summary, live events, pins, a suggestion, every weapon, objectives. */
class HomeView(private val t: GameTracker, private val mode: String) {
    private val accent = css(t.modeAccent(mode))
    private val textAccent = css(t.modeTextAccent(mode))
    private val store = App.store

    fun render(): HTMLElement = page(t, mode, Route.Page.WEAPONS, top = {
        add("span", "bar-spacer")
        gameModeTitle(t, mode, Route.Page.WEAPONS)
        add("div", "bar-actions") { settingsButton(t, mode) }
    }) {
        add("div", "home-layout") {
            add("div", "home-main") {
                search()
                add("div", "home-sections") {
                    statSummary(summaryStats(t, mode))
                    live()
                    pinned()
                    suggested()
                    weapons()
                    objectives()
                }
            }
            // Wide enough, Mastery sits beside the weapons (iPad) instead of in its own tab
            add("aside", "mastery-side") {
                setAttribute("aria-label", L("mw4.ui.section.mastery"))
                add("h2", "side-title", L("mw4.ui.section.mastery"))
                appOnly(L("mw4.ui.section.mastery"), compact = true) { with(MasteryView(t, mode)) { content() } }
            }
        }
    }

    /** Typing hides the sections and lists the matches, keeping its focus. */
    private fun HTMLElement.search() {
        val results = el("div", "grid search-results") { hidden = true }
        add("label", "search") {
            icon(Icon.search, "icon small")
            add("input") {
                this as HTMLInputElement
                type = "search"
                placeholder = L("mw4.ui.search_weapons")
                setAttribute("aria-label", L("mw4.ui.search_weapons"))
                addEventListener("input", {
                    val query = value.trim()
                    val sections = closest(".content")?.querySelector(".home-sections") as? HTMLElement
                    sections?.hidden = query.isNotEmpty()
                    results.hidden = query.isEmpty()
                    results.innerHTML = ""
                    if (query.isEmpty()) return@addEventListener
                    val hits = t.categories(mode).flatMap { it.weapons }.filter { it.name.resolved().contains(query, ignoreCase = true) }
                    if (hits.isEmpty()) results.add("p", "empty", L("ct.ui.search.none", query))
                    else hits.forEach { results.weaponCard(t, mode, it) }
                })
            }
        }
        appendChild(results)
    }

    private fun HTMLElement.live() {
        val live = t.liveObjectives(mode)
        if (live.isEmpty()) return
        listHeading(L("mw4.ui.section.live"))
        val objectives = t.modes[mode]?.objectives.orEmpty()
        appOnly(L("mw4.ui.section.objectives"), compact = true) {
            add("div", "grid") { live.forEach { liveRow(it, objectives.firstOrNull { c -> c.categoryId == it.categoryId }) } }
        }
    }

    private fun HTMLElement.liveRow(entry: LiveObjective, category: ObjectiveCategory?) {
        val fraction = t.objectiveProgressFraction(entry.item, mode, entry.categoryId)
        add("a", "card stack" + if (fraction >= 1) " accented" else "") {
            setAttribute("href", Route.objective(t.game.id, mode, entry.categoryId, entry.item.itemId))
            style("--card-accent", accent)
            add("div", "eyebrow-row") {
                eyebrow(category?.name?.resolved() ?: "")
                t.objectiveScope(entry.categoryId, entry.item.itemId)?.let { scopeTag(t, it, accent) }
                add("span", "spacer")
                entry.item.endDate?.let { end ->
                    add("span", "ends", L("mw4.ui.objective.ends", dayText(end.toEpochMilliseconds() / 1000.0, "EXACT")))
                }
            }
            add("span", "card-title", entry.item.name.resolved())
            progressBar(fraction, accent)
        }
    }

    private fun HTMLElement.pinned() {
        val pinned = t.visiblePinnedWeaponIds.mapNotNull(t::weapon)
        if (pinned.isEmpty()) return
        listHeading(L("mw4.ui.section.pinned"))
        add("div", "stack-list") { pinned.forEach { weaponCard(t, mode, it) } }
    }

    private fun HTMLElement.suggested() {
        val all = t.suggestions(mode)
        if (all.isEmpty()) return
        listHeading(L("mw4.ui.section.suggested"))
        add("div", "grid") { all.take(1).forEach { suggestionRow(it) } }
        if (all.size > 1) add("a", "more-link") {
            setAttribute("href", "/")
            icon(Icon.diamond, "icon small")
            add("span", null, Strings.plural("mw4.ui.premium.more_suggestions", all.size - 1))
        }
    }

    private fun HTMLElement.suggestionRow(suggestion: Suggestion) {
        val camo = suggestion.nextCamo
        val gradient = camo?.gradient?.takeIf { it.size > 1 }
        add("a", "card suggestion") {
            setAttribute("href", Route.weapon(t.game.id, mode, suggestion.weaponId))
            add("span", "badge") {
                style("background", when {
                    gradient != null -> "linear-gradient(135deg, " + gradient.joinToString(", ") { css(it) } + ")"
                    camo != null -> css(camo.color)
                    else -> accent
                })
                icon(if (camo != null) Icon.diamond else Icon.northEast, "icon tiny")
            }
            add("div", "suggestion-text") {
                add("span", "suggestion-name", suggestion.weaponName.resolved())
                val subtitle = camo?.let { L("mw4.ui.suggestion.next_camo", it.name) } ?: Strings.plural("ct.ui.suggestion.camos_left", suggestion.camosLeft)
                if (gradient != null) gradientText(subtitle, gradient, "suggestion-sub") else add("span", "suggestion-sub muted", subtitle)
                progressBar(suggestion.progress, accent)
            }
            add("span", "mono strong", percentText(suggestion.progress)) { style("color", textAccent) }
        }
    }

    private fun HTMLElement.weapons() {
        val categories = t.categories(mode)
        if (categories.isEmpty()) return
        val classId = store.getInt(HOME_CLASS_KEY) ?: -1
        val picked = categories.firstOrNull { it.categoryId == classId }
        val filter = weaponFilterFrom(store.getString(WEAPON_FILTER_KEY))
        val sortOptions = ProgressSort.entries.filter { !(t.quickTick && it == ProgressSort.LEVEL) }
        val sort = ProgressSort.from(store.getString(WEAPON_SORT_KEY)).takeIf { it in sortOptions } ?: ProgressSort.NATURAL
        listHeading(L("mw4.ui.section.weapons"))
        add("div", "chips") {
            fun chip(title: String, on: Boolean, id: Int) = button(cls = if (on) "chip on" else "chip", text = title, action = {
                store.putInt(HOME_CLASS_KEY, id)
                App.render()
            }) { if (on) style("--chip", accent) }
            chip(L("mw4.ui.filter.all"), picked == null, -1)
            for (category in categories) chip(category.name.resolved(), picked == category, category.categoryId)
        }
        if (picked != null) statSummary(categoryStats(t, picked, mode))
        add("div", "capsules") {
            val filters = WeaponFilter.options(t.stepCount(mode))
            capsuleMenu(L("mw4.ui.filter"), filter.label(t, mode), textAccent, filters.groupBy { it.section }.map { (title, items) ->
                MenuSection(title, items.map { f ->
                    MenuItem(f.label(t, mode), f == filter, { store.putString(WEAPON_FILTER_KEY, f.raw); App.render() }, hint = f.hint(t, mode))
                })
            })
            capsuleMenu(L("mw4.ui.sort"), L(sort.key), textAccent, listOf(MenuSection(null, sortOptions.map { s ->
                MenuItem(L(s.key), s == sort, { store.putString(WEAPON_SORT_KEY, s.raw); App.render() })
            })))
        }
        val shown = sortedWeapons(t, (picked?.let { listOf(it) } ?: categories).flatMap { it.weapons }, mode, filter, sort)
        if (shown.isEmpty()) add("p", "empty", L("mw4.ui.filter.empty"))
        else add("div", "grid") { shown.forEach { weaponCard(t, mode, it) } }
    }

    private fun HTMLElement.objectives() {
        val objectives = t.modes[mode]?.objectives.orEmpty()
        if (objectives.isEmpty()) return
        listHeading(L("mw4.ui.section.objectives"))
        appOnly(L("mw4.ui.section.objectives"), compact = true) { add("div", "grid") {
            for (category in objectives) {
                val fraction = t.objectiveProgressFraction(category, mode)
                val complete = fraction >= 1 && category.items.isNotEmpty()
                add("a", "card stack" + if (complete) " accented" else "") {
                    setAttribute("href", Route.objectives(t.game.id, mode, category.categoryId))
                    style("--card-accent", accent)
                    eyebrow(L("mw4.ui.objective.count", category.items.size))
                    add("span", "card-title", category.name.resolved())
                    progressBar(fraction, accent)
                }
            } }
        }
    }
}

/** A weapon class's Gold, Platinum, Harmonic Break and final-camo rings. */
fun categoryStats(t: GameTracker, category: app.camotrack.android.core.WeaponCategory, mode: String): List<Stat> {
    val count = category.weapons.size
    fun fraction(n: Int) = if (count > 0) n.toDouble() / count else 0.0
    val track = t.completionist(mode)
    val locks = Locks(t, mode)
    val gold = t.goldWeaponCount(category, mode)
    val final = track.final
    val finalCount = t.categoryFinalCount(category, mode)
    val stats = mutableListOf(
        Stat("$gold/$count", track.first.name, if (count > 0 && gold == count) track.first.gradient else null,
            t.weaponCategoryProgressFraction(category, mode), Palette.gold),
    )
    for (step in 1 until track.steps.size) {
        val camo = track.steps[step]
        val has = t.categoryCompletionistCount(category, mode, step)
        val hint = if (step == 1) (if (has == 0 && gold < count) Locks.needs(count, track.first.name) else null)
        else (if (has == 0) locks.harmonic else null)
        stats += Stat("$has/$count", camo.name, if (count > 0 && has == count) camo.gradient else null,
            fraction(has), camo.color, camo.gradient, lockedHint = hint)
    }
    if (t.finalEnabled(mode)) {
        stats += Stat("$finalCount/$count", final.name, if (count > 0 && finalCount == count) final.gradient else null,
            fraction(finalCount), final.color, final.gradient, lockedHint = if (finalCount == 0) locks.final else null)
    }
    return stats
}
