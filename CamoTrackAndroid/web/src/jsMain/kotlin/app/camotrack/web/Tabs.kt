package app.camotrack.web

import app.camotrack.android.core.BuiltInColors
import app.camotrack.android.core.ChallengeItem
import app.camotrack.android.core.CompletionistGate
import app.camotrack.android.core.GameTracker
import app.camotrack.android.core.HexColor
import app.camotrack.android.core.MasteryKind
import app.camotrack.android.core.ModeSelection
import kotlinx.browser.window
import org.w3c.dom.HTMLElement
import org.w3c.dom.HTMLInputElement

// MARK: - Mastery

/**
 * Mastery, mode by mode: each mode played with its three Mastery camos, the
 * game's capstone under them (MasteryScreen). A Black Ops game shows its
 * camos earned across the game, then each mode's Mastery camos.
 */
class MasteryView(private val t: GameTracker, private val mode: String) {
    fun render(): HTMLElement = page(t, mode, Route.Page.MASTERY, top = {
        tabTitle(L("mw4.ui.section.mastery"))
        add("div", "bar-actions") { settingsButton(t, mode) }
    }) {
        add("div", "narrow-column") { appOnly(L("mw4.ui.section.mastery")) { content() } }
    }

    /** The tab's sections: in its own tab, or beside the weapons on a wide screen (as on iPad). */
    fun HTMLElement.content() {
        val modes = t.visibleModes.filter { t.stepCount(it) > 0 }.let { all ->
            if (mode in all) listOf(mode) + all.filter { it != mode } else all
        }.ifEmpty { listOf(mode) }
        val hasMastery = t.game.hasAccountMastery
        val capstone = t.game.capstone
        val gameAccent = t.game.theme?.accent ?: css(Palette.gold)
        val hasGameCamos = !hasMastery && (capstone != null || t.prestigeCamos.any { it.weaponsNeeded != null })
        run {
            if (hasGameCamos) {
                section(L("ct.ui.stats.game_camos"), null, gameAccent)
                add("div", "list") { gameCamoRows() }
            }
            for (m in modes) {
                section(modeName(t, m), modeGlyph(m), css(t.modeTextAccent(m)))
                add("div", "list") {
                    if (hasMastery) for (tier in 1..3) tierRow(m, tier) else trackCamoRows(m)
                }
            }
            if (hasMastery && capstone != null) {
                section(L("ct.mastery.global"), null, gameAccent)
                add("div", "list") {
                    val progress = t.globalMasteryProgress
                    val colors = HexColor.parseAll(capstone.colors)
                    val names = listText(t.modeIds.filter { t.modes[it] != null }.map { modeName(t, it) })
                    statusRow(capstone.name.resolved(), progress.total > 0 && progress.done >= progress.total, colors.firstOrNull() ?: Palette.gold,
                        colors, L("ct.mastery.global.detail", names, progress.done, progress.total), capstone.imageURL)
                    prestigeGameCamoRows()
                }
            }
        }
    }

    private fun HTMLElement.section(title: String, glyphName: String?, color: String) = add("div", "section-heading") {
        if (glyphName != null) glyph(glyphName, color) else add("span", "icon small") { innerHTML = Icon.crown; style("color", color) }
        add("span", null, title.uppercase()) { style("color", color) }
    }

    /** A mode-wide challenge to tick and count, else the read-only status. */
    private fun HTMLElement.tierRow(m: String, tier: Int) {
        val weapon = t.weapons(m).firstOrNull()
        if (t.masteryKind(m, tier) == MasteryKind.MODE && weapon != null) {
            masteryRow(t, m, weapon, tier)
            return
        }
        val camo = t.masteryCamos(m)[tier - 1]
        val progress = t.masteryProgress(m, tier)
        val requirement = t.modeMasteryRequirement(m, tier)
        val detail = if (t.masteryKind(m, tier) == MasteryKind.MODE && requirement != null) {
            "${requirement.description.resolved()} ${progress.done}/${progress.total}".trim()
        } else L("mw4.ui.mastery.weapons_needed", progress.done, progress.total, t.lastCompletionist(m).name)
        statusRow(camo.name, t.isMasteryAchieved(m, tier), camo.color, camo.gradient, detail, camo.imageURL)
    }

    private fun HTMLElement.gameCamoRows() {
        prestigeGameCamoRows()
        t.game.capstone?.let { capstone ->
            val parts = t.capstoneModes
            val colors = HexColor.parseAll(capstone.colors)
            val names = listText(parts.map { t.completionist(it.first).final.name })
            statusRow(capstone.name.resolved(), parts.isNotEmpty() && parts.all { it.second }, colors.firstOrNull() ?: Palette.gold, colors,
                L("ct.mastery.capstone", names, parts.count { it.second }, parts.size), capstone.imageURL)
        }
    }

    private fun HTMLElement.prestigeGameCamoRows() {
        t.prestigeCamos.forEachIndexed { index, camo ->
            val needed = camo.weaponsNeeded ?: return@forEachIndexed
            val done = minOf(t.prestigeCamoWeaponCount(camo), needed)
            val stage = t.prestigeCamoStage(camo)?.let { t.prestigeStages[it - 1].name.resolved() } ?: ""
            val colors = BuiltInColors.prestige(camo, index)
            statusRow(camo.name.resolved(), done >= needed, colors.firstOrNull() ?: Palette.gold, colors,
                L("ct.ui.prestige_camo.weapons", stage, camo.level ?: 1, needed, done), camo.imageURL)
        }
    }

    /** A Black Ops mode's Mastery camos (Gold to Dark Matter): weapons with each, and what still holds it shut. */
    private fun HTMLElement.trackCamoRows(m: String) {
        val camos = t.completionistCamos(m)
        camos.forEachIndexed { index, camo ->
            val count = if (index < GameTracker.COMPLETIONIST_STEP_COUNT) t.completionistCount(m, index) else t.finalCamoCount(m)
            val progress = t.launchProgress(count, m)
            val (gate, classes) = gate(m, index, if (index > 0) camos[index - 1].name else null)
            statusRow(camo.name, progress.done >= progress.total, camo.color, camo.gradient,
                listOfNotNull(L("ct.mastery.weapons", progress.done, progress.total), gate).joinToString(" "), camo.imageURL)
            if (classes) add("div", "class-counts") {
                val accent = css(t.modeAccent(m))
                for (category in t.categories(m)) {
                    val p = t.completionistCategoryGateProgress(category, m, index)
                    if (p.done >= p.total) continue
                    add("div", "class-count") {
                        add("span", null, category.name.resolved())
                        add("span", "mono", "${minOf(p.done, p.total)}/${p.total}")
                        if (p.done >= p.total) style("color", accent)
                    }
                }
            }
        }
        val full = t.fullRosterFinalProgress(m)
        val roster = t.launchRoster(m)
        val last = camos.lastOrNull()
        if (last != null && t.launchProgress(t.finalCamoCount(m), m).done >= roster && full.total > roster) {
            statusRow(L("mw4.ui.stats.100_plus"), full.done >= full.total, Palette.platinumColors[0], Palette.platinumColors,
                L("mw4.ui.milestone.100_plus_subtitle", last.name))
        }
    }

    private fun gate(m: String, index: Int, before: String?): Pair<String?, Boolean> {
        if (index >= GameTracker.COMPLETIONIST_STEP_COUNT) {
            val needed = t.harmonicBreaksNeeded(m)
            val have = minOf(t.harmonicBreakCount(m), needed)
            return (if (have >= needed) null else L("ct.mastery.gate_weapons", before ?: "", needed, have)) to false
        }
        return when (t.completionistGate(m, index)) {
            CompletionistGate.WEAPON -> L("ct.mastery.gate_camos", t.launchProgress(t.totalGoldWeaponCount(m), m).done) to false
            CompletionistGate.MODE -> {
                val gate = t.completionistModeGateProgress(m, index)
                (if (gate.done >= gate.total) null else L("ct.mastery.gate_weapons", before ?: "", gate.total, minOf(gate.done, gate.total))) to false
            }
            CompletionistGate.CATEGORY -> {
                val classes = t.categories(m)
                val open = classes.count { val p = t.completionistCategoryGateProgress(it, m, index); p.done >= p.total }
                (if (open >= classes.size) null else L("ct.mastery.gate_class", before ?: "", open, classes.size)) to (open < classes.size)
            }
        }
    }
}

// MARK: - Stats

/** A stop on a track: a camo, whether it's earned, and its count. */
data class TrackNode(val name: String, val color: Int, val gradient: List<Int>, val achieved: Boolean, val detail: String)

/** The Stats tab: an overall ring, the weapons card(s), each mode's Mastery, the game's own camos (StatsScreen). */
class StatsView(private val t: GameTracker, private val mode: String) {
    private val expanded get() = breakdownOpen

    fun render(): HTMLElement = page(t, mode, Route.Page.STATS, top = {
        tabTitle(L("mw4.ui.tab.stats"))
        add("div", "bar-actions") { settingsButton(t, mode) }
    }) {
        val modes = t.visibleModes
        val hasMastery = t.game.hasAccountMastery
        val hasGlobal = hasMastery && t.game.capstone != null
        val weaponModes = if (t.game.sharedCamos == true) modes.take(1) else modes
        appOnly(L("mw4.ui.tab.stats"), title = L("ct.web.only.stats")) { add("div", "stats") {
            overall()
            for (m in weaponModes) modeCard(m, weapons = true)
            if (hasMastery) add("div", "stats-row") { for (m in modes) modeCard(m, weapons = false) }
            if (t.gameCamoProgress.isNotEmpty()) gameCamosCard()
            if (hasGlobal) globalCard()
        } }
    }

    private fun HTMLElement.overall() = card("overall") {
        val perMode = t.visibleModes.map { it to t.trueCompletionFraction(it) }
        val overall = if (perMode.isEmpty()) 0.0 else perMode.sumOf { it.second } / perMode.size
        ring(overall, css(Palette.gold), size = 110, line = 10)
        add("span", "eyebrow", L("mw4.ui.stats.overall").uppercase())
        add("div", "overall-modes") {
            for ((m, fraction) in perMode) add("div", "overall-mode") {
                glyph(modeGlyph(m), css(t.modeAccent(m)))
                add("span", "mono strong", percentText(fraction))
                add("span", "tiny-text muted", modeName(t, m))
            }
        }
    }

    private fun HTMLElement.modeCard(m: String, weapons: Boolean) {
        val accent = t.modeAccent(m)
        val completion = t.trueCompletionFraction(m)
        val categories = t.categories(m)
        val objectives = t.modes[m]?.objectives.orEmpty()
        val twoColumns = !t.game.hasAccountMastery
        val ownGrind = weapons && t.game.sharedCamos != true
        card("mode-card", accent = accent) {
            add("div", "card-head") {
                if (weapons && !ownGrind) glyph("tab_weapons", css(accent)) else glyph(modeGlyph(m), css(accent))
                add("span", "card-title", when {
                    ownGrind -> modeName(t, m)
                    weapons -> L("mw4.ui.section.weapons")
                    else -> "${modeName(t, m)} ${L("mw4.ui.section.mastery")}"
                })
                ring(completion, css(accent), size = 42, line = 5, showsPercent = false, shimmer = t.masteryCamos(m)[2].gradient,
                    label = percentText(completion), labelColor = css(t.modeTextAccent(m)))
            }
            if (weapons) {
                add("span", "track-title", L(if (t.game.hasAccountMastery) "mw4.ui.section.completionist" else "mw4.ui.section.mastery"))
                masteryTrack(completionistNodes(m))
                for (section in t.extraStats(m)) {
                    add("span", "track-title", section.title?.resolved() ?: L("mw4.ui.section.camos"))
                    statRows(twoColumns, section.rows.map { Triple(it.name.resolved(), if (it.total > 0) it.done.toDouble() / it.total else 0.0, "${it.done}/${it.total}") }, css(accent))
                }
            } else {
                add("span", "track-title", L("mw4.ui.section.mastery"))
                masteryTrack(t.masteryCamos(m).mapIndexed { index, camo ->
                    val p = t.masteryProgress(m, index + 1)
                    TrackNode(camo.name, camo.color, camo.gradient, t.isMasteryAchieved(m, index + 1), "${p.done}/${p.total}")
                })
            }
            if ((weapons && categories.isNotEmpty()) || (!weapons && objectives.isNotEmpty())) {
                button(cls = "disclosure plain", action = { breakdownOpen = !breakdownOpen; App.render() }) {
                    setAttribute("aria-expanded", expanded.toString())
                    add("span", "small strong muted", L("mw4.ui.stats.breakdown"))
                    add("span", "spacer")
                    add("span", if (expanded) "chev down open" else "chev down") { innerHTML = Icon.down }
                }
                if (expanded) {
                    val last = t.lastCompletionist(m).name
                    val lines = if (weapons) categories.map { category ->
                        Triple(category.name.resolved(), t.categoryTrueCompletionFraction(category, m),
                            "${t.categoryLastCompletionistCount(category, m)}/${category.weapons.size} $last")
                    } else objectives.map { Triple(it.name.resolved(), t.objectiveProgressFraction(it, m), null) }
                    statRows(twoColumns, lines, css(accent))
                }
            }
        }
    }

    private fun HTMLElement.statRows(twoColumns: Boolean, lines: List<Triple<String, Double, String?>>, accent: String) =
        add("div", if (twoColumns) "stat-rows two" else "stat-rows") {
            for ((name, fraction, count) in lines) add("div", "stat-line") {
                add("div", "stat-line-head") {
                    add("span", "stat-line-name", name)
                    if (!twoColumns) count?.let { add("span", "mono tiny-text muted", it) }
                    add("span", "spacer")
                    add("span", "mono small muted", percentText(fraction))
                }
                progressBar(fraction, accent)
                if (twoColumns) count?.let { add("span", "mono tiny-text muted", it) }
            }
        }

    private fun completionistNodes(m: String): List<TrackNode> {
        val total = t.launchRoster(m)
        val nodes = t.completionistCamos(m).mapIndexed { index, camo ->
            val done = t.launchProgress(t.completionistCount(m, index), m).done
            TrackNode(camo.name, camo.color, camo.gradient, total > 0 && done >= total, "$done/$total")
        }.toMutableList()
        if (nodes.lastOrNull()?.achieved == true) {
            val full = t.fullRosterFinalProgress(m)
            nodes += TrackNode(L("mw4.ui.stats.100_plus"), Palette.platinumColors[0], Palette.platinumColors, full.total > 0 && full.done >= full.total, "${full.done}/${full.total}")
        }
        return nodes
    }

    private fun HTMLElement.gameCamosCard() {
        val accent = t.game.theme?.accent?.let(HexColor::parse) ?: Palette.gold
        card("mode-card", accent = accent) {
            add("div", "card-head") {
                add("span", "icon small") { innerHTML = Icon.crown; style("color", css(accent)) }
                add("span", "card-title", L("ct.ui.stats.game_camos"))
            }
            for (camo in t.gameCamoProgress) {
                val fraction = if (camo.total > 0) camo.done.toDouble() / camo.total else 0.0
                add("div", "stat-line") {
                    add("div", "stat-line-head") {
                        gradientText(camo.name.resolved(), camo.gradient.ifEmpty { Palette.goldColors }, "game-camo-name")
                        add("span", "spacer")
                        add("span", "mono small muted", "${camo.done}/${camo.total}")
                    }
                    progressBar(fraction, css(camo.gradient.firstOrNull() ?: accent))
                }
            }
        }
    }

    private fun HTMLElement.globalCard() {
        val capstone = t.game.capstone ?: return
        val progress = t.globalMasteryProgress
        val fraction = if (progress.total > 0) progress.done.toDouble() / progress.total else 0.0
        val colors = HexColor.parseAll(capstone.colors)
        val accent = colors.firstOrNull() ?: Palette.gold
        val modes = t.modeIds.filter { t.modes[it] != null }
        val nodes = modes.map { m ->
            val done = (1..3).count { t.isMasteryAchieved(m, it) }
            TrackNode(modeName(t, m), t.modeAccent(m), t.masteryCamos(m)[2].gradient, done == 3, "$done/3")
        } + TrackNode(capstone.name.resolved(), accent, colors.ifEmpty { Palette.goldColors }, t.isGlobalMasteryAchieved, "${progress.done}/${progress.total}")
        card("mode-card", accent = accent) {
            add("div", "card-head") {
                add("span", "icon small") { innerHTML = Icon.crown; style("color", css(accent)) }
                add("span", "card-title", L("ct.mastery.global"))
                ring(fraction, css(accent), size = 42, line = 5, showsPercent = false, shimmer = colors.ifEmpty { Palette.goldColors }, label = percentText(fraction))
            }
            masteryTrack(nodes)
        }
    }

    companion object {
        private var breakdownOpen = true
    }
}

/** Circles joined by a line, each lit once earned, with the name and count under it (MasteryTrack). */
fun HTMLElement.masteryTrack(nodes: List<TrackNode>) = add("div", "track") {
    style("--nodes", nodes.size.toString())
    nodes.forEachIndexed { index, node ->
        add("div", "track-node") {
            add("div", "track-line") {
                add("span", "track-half left") {
                    if (index == 0) style("visibility", "hidden")
                    else style("background", if (nodes[index - 1].achieved) css(nodes[index - 1].color) + "99" else "rgba(139,149,141,.25)")
                }
                add("span", if (node.achieved) "track-dot on" else "track-dot") {
                    style("--dot", css(node.color))
                    if (node.achieved) innerHTML = Icon.tick
                }
                add("span", "track-half right") {
                    if (index == nodes.size - 1) style("visibility", "hidden")
                    else style("background", if (node.achieved) css(node.color) + "99" else "rgba(139,149,141,.25)")
                }
            }
            if (node.achieved) gradientText(node.name, node.gradient, "track-name") else add("span", "track-name", node.name)
            add("span", "track-detail", node.detail)
        }
    }
}

// MARK: - Objectives

/** A mode's objective category (events, seasons) and one objective's challenges (ObjectiveListScreen, ObjectiveItemScreen). */
class ObjectivesView(private val t: GameTracker, private val mode: String) {
    private val accent = css(t.modeAccent(mode))
    private val textAccent = css(t.modeTextAccent(mode))

    fun list(categoryId: Int): HTMLElement = el("div", "page") {
        val category = t.modes[mode]?.objectives?.firstOrNull { it.categoryId == categoryId }
        pushedBar(Route.home(t.game.id, mode), category?.name?.resolved() ?: L("mw4.ui.section.objectives"))
        add("main", "content narrow") {
            appOnly(L("mw4.ui.section.objectives")) { if (category != null) appendChild(fullList(categoryId)) }
        }
    }

    private fun fullList(categoryId: Int): HTMLElement {
        val category = t.modes[mode]?.objectives?.firstOrNull { it.categoryId == categoryId }
            ?: return el("div")
        val store = App.store
        val sortOptions = listOf(ProgressSort.NATURAL, ProgressSort.ALPHABETICAL, ProgressSort.PROGRESS_DESC, ProgressSort.PROGRESS_ASC)
        val sort = ProgressSort.from(store.getString("mw4_item_sort")).takeIf { it in sortOptions } ?: ProgressSort.NATURAL
        val filters = listOf("all" to "mw4.ui.filter.all", "incomplete" to "mw4.ui.filter.incomplete", "complete" to "mw4.ui.filter.complete")
        val filter = store.getString("mw4_item_filter")?.takeIf { f -> filters.any { it.first == f } } ?: "all"
        fun fraction(item: ChallengeItem) = t.objectiveProgressFraction(item, mode, categoryId)
        fun complete(item: ChallengeItem) = if (item.isLeaf) t.isObjectiveComplete(mode, categoryId, item) else fraction(item) >= 1
        val filtered = when (filter) {
            "incomplete" -> category.items.filter { !complete(it) }
            "complete" -> category.items.filter(::complete)
            else -> category.items
        }
        val items = when (sort) {
            ProgressSort.ALPHABETICAL -> filtered.sortedBy { it.name.resolved().lowercase() }
            ProgressSort.PROGRESS_DESC -> filtered.sortedByDescending(::fraction)
            ProgressSort.PROGRESS_ASC -> filtered.sortedBy(::fraction)
            else -> filtered
        }
        val current = items.filter { it.window() != ChallengeItem.Window.ENDED }
        val archive = items.filter { it.window() == ChallengeItem.Window.ENDED }
        return el("div", "page") {
            pushedBar(Route.home(t.game.id, mode), category.name.resolved())
            add("main", "content narrow") {
                add("div", "capsules") {
                    capsuleMenu(L("mw4.ui.filter"), L(filters.first { it.first == filter }.second), textAccent, listOf(MenuSection(null, filters.map { (raw, key) ->
                        MenuItem(L(key), raw == filter, { store.putString("mw4_item_filter", raw); App.render() })
                    })))
                    capsuleMenu(L("mw4.ui.sort"), L(sort.key), textAccent, listOf(MenuSection(null, sortOptions.map { s ->
                        MenuItem(L(s.key), s == sort, { store.putString("mw4_item_sort", s.raw); App.render() })
                    })))
                }
                if (items.isEmpty()) add("p", "empty", L("mw4.ui.filter.empty"))
                add("div", "stack-list") { current.forEach { itemCard(category.name.resolved(), categoryId, it) } }
                if (archive.isNotEmpty()) {
                    listHeading(L("mw4.ui.section.archive"))
                    add("div", "stack-list") { archive.forEach { itemCard(category.name.resolved(), categoryId, it) } }
                }
            }
        }
    }

    private fun HTMLElement.itemCard(categoryName: String, categoryId: Int, item: ChallengeItem) {
        val done = t.isObjectiveComplete(mode, categoryId, item)
        val fraction = t.objectiveProgressFraction(item, mode, categoryId)
        val complete = if (item.isLeaf) done else fraction >= 1
        add("a", "card stack" + if (complete) " accented" else "") {
            setAttribute("href", Route.objective(t.game.id, mode, categoryId, item.itemId))
            style("--card-accent", accent)
            add("div", "eyebrow-row") {
                eyebrow(categoryName)
                t.objectiveScope(categoryId, item.itemId)?.let { scopeTag(t, it, accent) }
            }
            add("div", "item-row") {
                add("div", "item-text") {
                    add("span", "card-title", item.name.resolved())
                    if (!item.isLeaf) progressBar(fraction, accent)
                }
                if (item.isLeaf) add("span", "tick") {
                    innerHTML = if (done) Icon.check else Icon.circle
                    style("color", if (done) accent else "var(--muted)")
                }
            }
        }
    }

    fun item(categoryId: Int, itemId: Int): HTMLElement = list(categoryId)

    @Suppress("unused")
    private fun fullItem(categoryId: Int, itemId: Int): HTMLElement {
        val category = t.modes[mode]?.objectives?.firstOrNull { it.categoryId == categoryId }
        val item = category?.items?.firstOrNull { it.itemId == itemId } ?: return HomeView(t, mode).render()
        val rows = item.children.ifEmpty { listOf(item) }
        val ordered = item.children.isEmpty() || item.ordered != false
        return el("div", "page") {
            pushedBar(Route.objectives(t.game.id, mode, categoryId), item.name.resolved())
            add("main", "content narrow") {
                add("div", "list spaced") {
                    for (row in rows) challengeRow(
                        t, row, accent, amount = t.objectiveAmount(mode, categoryId, row), isDone = t.isObjectiveComplete(mode, categoryId, row),
                        onToggle = { t.toggleObjective(mode, categoryId, row) }, onSetAmount = { t.setObjectiveAmount(mode, categoryId, row, it) },
                        mode = mode, isAvailable = t.isObjectiveAvailable(mode, categoryId, rows, row, ordered),
                    )
                }
            }
        }
    }
}

// MARK: - Settings

/** The web's Customise: modes played, language, tracking options, links. */
class SettingsView(private val t: GameTracker, private val mode: String) {
    private val accent = css(t.modeAccent(mode))
    private val store = App.store

    fun render(): HTMLElement = el("div", "page") {
        pushedBar(Route.home(t.game.id, mode), L("mw4.ui.customise"))
        add("main", "content narrow") {
            group(L("mw4.ui.modes"), L("mw4.ui.modes.footer")) { modesPicker() }
            group(null, null) {
                add("label", "setting") {
                    add("span", "setting-title", L("mw4.ui.language"))
                    add("select", "setting-select") {
                        val saved = store.getString(Strings.KEY) ?: ""
                        for ((code, name) in listOf("" to L("ct.web.language.browser")) + Strings.supported) {
                            add("option", null, name) {
                                setAttribute("value", code)
                                if (code == saved) setAttribute("selected", "")
                            }
                        }
                        addEventListener("change", {
                            val value = asDynamic().value as String
                            store.putString(Strings.KEY, value.ifEmpty { null })
                            window.location.reload()
                        })
                    }
                }
            }
            group(L("mw4.ui.tracking"), L("mw4.ui.quick_tick.footer") + " " + L("mw4.ui.specials_first.footer")) {
                toggle(L("mw4.ui.quick_tick.title"), t.quickTick) { t.quickTick = it }
                toggle(L("mw4.ui.specials_first.title"), store.getBoolean(SPECIALS_FIRST_KEY)) { store.putBoolean(SPECIALS_FIRST_KEY, it); App.render() }
            }
            group(null, null) {
                link(L("ct.overlay.title"), Route.tab(t.game.id, mode, Route.Page.OVERLAY))
                if (MoveToApp.ENABLED) button(cls = "setting accent-action", action = { MoveToApp.start(t) }) {
                    add("span", null, L("ct.web.move.button")) { style("color", accent) }
                }
            }
            group(null, L("ct.web.saved_here")) {
                link(L("mw4.ui.premium.privacy"), "/privacy-policy")
                link(L("mw4.ui.support"), "/support")
            }
        }
    }

    private fun HTMLElement.group(title: String?, footer: String?, build: HTMLElement.() -> Unit) = add("section", "settings-group") {
        title?.let { add("h2", "group-title", it.uppercase()) }
        add("div", "list") { build() }
        footer?.let { add("p", "group-footer", it) }
    }

    private fun HTMLElement.toggle(title: String, on: Boolean, change: (Boolean) -> Unit) = add("label", "setting") {
        add("span", "setting-title", title)
        add("input", "switch") {
            this as HTMLInputElement
            type = "checkbox"
            checked = on
            setAttribute("role", "switch")
            style("--switch", accent)
            addEventListener("change", { change(checked) })
        }
    }

    private fun HTMLElement.link(title: String, href: String) = add("a", "setting") {
        setAttribute("href", href)
        add("span", "setting-title", title)
        add("span", "chev muted") { innerHTML = Icon.chevron }
    }

    /** A chip per mode: tap to show or hide it (at least one stays). */
    private fun HTMLElement.modesPicker() = add("div", "mode-chips") {
        val key = ModeSelection.playedKey(t.game)
        val raw = store.getString(key) ?: ""
        val all = t.modeIds
        val played = ModeSelection.played(raw, all)
        for (m in all.filter { t.modes[it]?.hidden != true }) {
            val on = m in played
            button(cls = if (on) "mode-chip on" else "mode-chip", action = {
                store.putString(key, ModeSelection.toggling(m, raw, all))
                App.render()
            }) {
                setAttribute("aria-pressed", on.toString())
                style("--mode", css(t.modeAccent(m)))
                glyph(modeGlyph(m), if (on) css(t.modeAccent(m)) else "var(--muted)")
                add("span", null, modeName(t, m))
            }
        }
    }
}
