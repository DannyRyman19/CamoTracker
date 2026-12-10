package app.camotrack.web

import app.camotrack.android.core.ChallengeItem
import app.camotrack.android.core.CompletionistGate
import app.camotrack.android.core.GameTracker
import app.camotrack.android.core.LocalizedText
import app.camotrack.android.core.MasteryKind
import app.camotrack.android.core.WeaponEntry
import org.w3c.dom.HTMLElement

const val SPECIALS_FIRST_KEY = "mw4_specials_first"
const val PRESTIGE_CAMOS_OPEN_KEY = "mw4.prestigeCamosOpen"

/**
 * A weapon's page (WeaponDetail): its level and Prestige (the same in every
 * mode), then the picked mode's camos, Completionist camos and Mastery, one
 * part at a time.
 */
class WeaponView(private val t: GameTracker, private val mode: String, private val weapon: WeaponEntry) {
    private val wid = weapon.weaponId
    private val accent = css(t.modeAccent(mode))
    private val textAccent = css(t.modeTextAccent(mode))

    private enum class Part { CAMOS, COMPLETIONIST, MASTERY, BADGES }
    private data class Group(val title: String, val camos: List<ChallengeItem>)

    private fun groups(camos: List<ChallengeItem>): List<Group> {
        val out = mutableListOf<Group>()
        for (camo in camos) {
            val title = camo.section?.resolved() ?: when (camo.group) {
                "military" -> L("mw4.ui.section.military")
                "special" -> L("mw4.ui.section.special")
                else -> L("mw4.ui.section.camos")
            }
            if (out.lastOrNull()?.title == title) out[out.size - 1] = out.last().copy(camos = out.last().camos + camo)
            else out += Group(title, listOf(camo))
        }
        return out
    }

    fun render(): HTMLElement = el("div", "page") {
        pushedBar(Route.home(t.game.id, mode), weapon.name.resolved()) {
            val pinned = t.isPinned(wid)
            button(cls = "icon-button", label = L(if (pinned) "mw4.ui.unpin" else "mw4.ui.pin"), action = { if (pinned) t.unpin(wid) else t.pin(wid) }) {
                icon(if (pinned) Icon.pin else Icon.pinOutline)
            }
        }
        add("main", "content narrow") {
            header()
            val camos = t.allCamos(wid, mode)
            if (t.visibleModes.size > 1) modeSwitch()
            if (camos.isEmpty()) {
                add("div", "empty-camos") { add("p", "muted", L("mw4.ui.no_camo_data", modeName(t, mode))) }
                return@add
            }
            val badgeGroups = groups(camos.filter { it.extra == true })
            val noSteps = t.stepCount(mode) == 0
            val hasMastery = t.game.hasAccountMastery
            val parts = buildList {
                add((Part.CAMOS to 0) to L("mw4.ui.section.camos"))
                if (!noSteps) add((Part.COMPLETIONIST to 0) to L(if (hasMastery) "mw4.ui.section.completionist" else "mw4.ui.section.mastery"))
                if (!noSteps && hasMastery) add((Part.MASTERY to 0) to L("mw4.ui.section.mastery"))
                badgeGroups.forEachIndexed { index, group -> add((Part.BADGES to index) to group.title) }
            }
            val allDone = t.allCamosComplete(wid, mode)
            // Finishing the last camo moves on to what it opens, even after Camos was picked by hand
            if (pickedPart[wid]?.first == Part.CAMOS && allDone && lastAllDone[wid] == false) pickedPart.remove(wid)
            lastAllDone[wid] = allDone
            val shown = pickedPart[wid]?.takeIf { p -> parts.any { it.first == p } } ?: (when {
                noSteps || camos.any { it.extra != true && !t.isCamoComplete(mode, wid, it) } -> Part.CAMOS
                hasMastery && t.hasLastCompletionist(mode, wid) -> Part.MASTERY
                else -> Part.COMPLETIONIST
            } to 0)

            add("div", "segments") {
                setAttribute("role", "tablist")
                for ((part, title) in parts) {
                    val on = part == shown
                    button(cls = if (on) "segment on" else "segment", text = title, action = { pickedPart[wid] = part; App.render() }) {
                        setAttribute("role", "tab")
                        setAttribute("aria-selected", on.toString())
                        if (on) style("--seg", accent)
                    }
                }
            }
            when (shown.first) {
                Part.CAMOS -> camosPart(camos)
                Part.BADGES -> badgeGroups.getOrNull(shown.second)?.let { group ->
                    listHeading(group.title)
                    add("div", "list") { group.camos.forEach { camoRow(it) } }
                }
                Part.COMPLETIONIST -> add("div", "list spaced") {
                    for (step in 0 until t.stepCount(mode)) completionistRow(step)
                    if (t.finalEnabled(mode)) finalRow()
                }
                Part.MASTERY -> appOnly(L("mw4.ui.section.mastery"), compact = true) {
                    add("div", "list spaced") { for (tier in 1..3) masteryRow(t, mode, weapon, tier) }
                }
            }
        }
    }

    private fun HTMLElement.camosPart(camos: List<ChallengeItem>) {
        val military = camos.filter { it.extra != true && it.group == "military" }
        val levelMilitary = military.takeIf { m -> m.isNotEmpty() && m.all { t.militaryLevel(mode, wid, it) != null } }
        val camoGroups = groups(camos.filter { it.extra != true })
        val listed = if (levelMilitary == null) camoGroups else camoGroups.filter { g -> !g.camos.all { it.group == "military" } }
        val specialsFirst = App.store.getBoolean(SPECIALS_FIRST_KEY)
        fun militarySection() {
            val list = levelMilitary ?: return
            listHeading(L("mw4.ui.section.military"))
            add("div", "list") {
                militarySummary(list)
                if (showsMilitary) list.forEach { camoRow(it) }
            }
        }
        if (!specialsFirst) militarySection()
        for (group in listed) {
            listHeading(group.title)
            add("div", "list") { group.camos.forEach { camoRow(it) } }
        }
        if (specialsFirst) militarySection()
    }

    /** "Mode  Multiplayer ⌄": which mode's counts and Mastery the page shows. */
    private fun HTMLElement.modeSwitch() = add("div", "mode-switch") {
        add("span", "muted strong small", L("ct.ui.mode"))
        menu("mode-button", L("ct.ui.mode"), listOf(MenuSection(null, t.visibleModes.map { m ->
            MenuItem(modeName(t, m), m == mode, { App.replace(Route.weapon(t.game.id, m, wid)) }, glyph = modeGlyph(m), glyphColor = css(t.modeAccent(m)))
        }))) {
            add("span", "mode-name", modeName(t, mode))
            add("span", "title-chevron small") { innerHTML = Icon.expand; style("color", accent) }
        }
    }

    // MARK: Header: picture, class, level, Prestige

    private fun HTMLElement.header() = card("weapon-head") {
        add("div", "hero") {
            val url = weapon.imageURL
            if (url.isNullOrBlank()) glyph(classGlyph(t.category(wid)), "var(--muted)", "glyph hero-glyph") else img(url, "hero-img", weapon.name.resolved())
        }
        add("div", "head-text") {
            t.category(wid)?.let { add("span", "head-class", it.name.resolved()) }
            add("span", "muted small", acquiredBy(weapon))
        }
        if (!t.quickTick) {
            add("div", "card-rule")
            levelRow()
        }
        prestigeCamos()
    }

    private fun HTMLElement.levelRow() = add("div", "level") {
        val level = t.level(wid)
        val maxLevel = t.maxLevel(weapon)
        val prestige = t.prestige(wid)
        val stages = t.prestigeStages.size
        val countsUnlocks = t.countsUnlocks(wid)
        val shown = if (countsUnlocks) GameTracker.unlocks(level) else level
        val shownMax = if (countsUnlocks) GameTracker.unlocks(maxLevel) else maxLevel
        fun setShown(value: Int) = t.setLevel(if (countsUnlocks) GameTracker.levelForUnlocks(value) else value, weapon)
        val name = if (prestige > 0) t.prestigeName(wid)?.resolved() ?: L("mw4.ui.weapon_level")
        else L(if (countsUnlocks) "mw4.ui.weapon_unlocks" else "mw4.ui.weapon_level")
        add("div", "level-row") {
            add("span", "small strong muted", name) {
                if (countsUnlocks && prestige == 0) setAttribute("title", L("mw4.ui.unlocks_hint"))
            }
            add("span", "spacer")
            stepButton(Icon.minus, "−", shown > 0, accent) { setShown(shown - 1) }
            amountField(shown, shownMax, ::setShown, "level-value", "")
            (lastChild as? HTMLElement)?.let { field ->
                field.add("span", "level-now", "$shown")
                field.add("span", "level-max", "/$shownMax")
            }
            stepButton(Icon.plus, "+", shown < shownMax, accent) { setShown(shown + 1) }
            button(cls = "max", text = L("mw4.ui.max"), enabled = level != maxLevel, action = { t.setLevel(maxLevel, weapon) }) {
                if (level != maxLevel) style("--max", accent)
            }
        }
        progressBar(if (maxLevel > 0) level.toDouble() / maxLevel else 0.0, accent)
        if (stages == 0) return@add
        val hint = if (countsUnlocks) L("mw4.ui.prestige.hint_unlocks", shownMax) else L("mw4.ui.prestige.hint", maxLevel)
        if (stages == 1) {
            when {
                prestige > 0 -> button(cls = "text-button", action = { t.prestigeDown(weapon) }) {
                    icon(Icon.undo, "icon tiny")
                    add("span", null, L("mw4.ui.prestige.undo"))
                }
                t.canPrestige(weapon) -> button(cls = "prestige-button", action = { App.store.putBoolean(PRESTIGE_CAMOS_OPEN_KEY, true); t.prestigeUp(weapon) }) {
                    style("background", accent)
                    icon(Icon.up, "icon small")
                    add("span", null, L("mw4.ui.prestige"))
                }
                else -> add("span", "lock-line") {
                    icon(Icon.lock, "icon tiny")
                    add("span", null, hint)
                }
            }
        } else add("div", "prestige-line") {
            add("div", "prestige-info") {
                add("span", "small strong muted", L("mw4.ui.prestige"))
                add("div", "prestige-stage") {
                    if (stages <= 8) add("span", "stage-pips") {
                        repeat(stages) { index -> add("span", "stage-pip") { if (index < prestige) style("background", accent) } }
                    } else add("span", "mono tiny-text muted", "$prestige/$stages")
                    add("span", "strong small", t.prestigeName(wid)?.resolved() ?: L("mw4.ui.prestige.none")) {
                        style("color", if (prestige > 0) accent else "var(--muted)")
                    }
                }
            }
            if (prestige > 0) button(cls = "round-button", label = L("mw4.ui.prestige.undo"), action = { t.prestigeDown(weapon) }) { icon(Icon.undo, "icon tiny") }
            if (prestige < stages) {
                val ready = t.canPrestige(weapon)
                button(cls = if (ready) "stage-button ready" else "stage-button", enabled = ready,
                    action = { App.store.putBoolean(PRESTIGE_CAMOS_OPEN_KEY, true); t.prestigeUp(weapon) }) {
                    if (ready) style("background", accent)
                    icon(if (ready) Icon.up else Icon.lock, "icon tiny")
                    add("span", null, t.prestigeStages[prestige].name.resolved())
                }
            } else add("span", "verified") { innerHTML = Icon.verified; style("color", accent) }
        }
        if (stages > 1 && prestige < stages && level < maxLevel) add("span", "muted tiny-text", hint)
    }

    private fun HTMLElement.prestigeCamos() {
        val count = t.prestigeCamos.size
        if (count == 0) return
        val open = App.store.getBoolean(PRESTIGE_CAMOS_OPEN_KEY)
        val done = t.prestigeCamos.indices.count { t.isPrestigeCamoComplete(wid, it) }
        add("div", "card-rule")
        button(cls = "disclosure", action = { App.store.putBoolean(PRESTIGE_CAMOS_OPEN_KEY, !open); App.render() }) {
            setAttribute("aria-expanded", open.toString())
            add("span", "small strong muted", L("mw4.ui.prestige_camos"))
            add("span", "spacer")
            add("span", "strong", "$done/$count") { if (done == count) style("color", accent) }
            add("span", if (open) "chev open" else "chev") { innerHTML = Icon.chevron }
        }
        if (!open) return
        add("div", "inset-rows") {
            t.prestigeCamos.forEachIndexed { index, camo ->
                val stage = t.prestigeCamoStage(camo)
                val needed = camo.weaponsNeeded
                val detail = when {
                    stage == null -> null
                    needed != null -> L("ct.ui.prestige_camo.weapons", t.prestigeStages[stage - 1].name.resolved(), camo.level ?: 1,
                        needed, minOf(t.prestigeCamoWeaponCount(camo), needed))
                    else -> t.prestigeCamoLevel(camo, wid)?.let { L("mw4.ui.prestige_camo.level", t.prestigeStages[stage - 1].name.resolved(), it) }
                        ?: L("mw4.ui.prestige_camo.enter", weapon.name.resolved())
                }
                challengeRow(
                    t, ChallengeItem(itemId = -1 - index, name = t.prestigeCamoName(camo, wid), imageURL = t.prestigeCamoImageURL(camo, wid), children = emptyList(), group = "prestige"),
                    accent, amount = 0, isDone = t.isPrestigeCamoComplete(wid, index),
                    onToggle = { t.togglePrestigeCamo(wid, index) }, onSetAmount = {},
                    gradient = t.prestigeCamoColors(camo, index, wid), detail = detail,
                )
            }
        }
    }

    // MARK: Military summary

    /** The level-earned Military camos in one row: their swatches, how many are earned, what the next needs. */
    private fun HTMLElement.militarySummary(camos: List<ChallengeItem>) = button("div", "military", action = { showsMilitary = !showsMilitary; App.render() }) {
        setAttribute("role", "button")
        setAttribute("tabindex", "0")
        setAttribute("aria-expanded", showsMilitary.toString())
        fun done(camo: ChallengeItem) = t.isCamoComplete(mode, wid, camo)
        val next = camos.firstOrNull { !done(it) }
        add("div", "military-head") {
            add("span", "military-count", L("mw4.ui.military.count", camos.count(::done), camos.size))
            add("span", "small strong", L(if (showsMilitary) "mw4.ui.military.hide" else "mw4.ui.military.show")) { style("color", textAccent) }
            add("span", if (showsMilitary) "chev down open" else "chev down") { innerHTML = Icon.down; style("color", textAccent) }
        }
        add("div", "swatches") {
            for (camo in camos) add("span", if (done(camo)) "swatch on" else "swatch") {
                img(camo.imageURL, "swatch-img", camo.name.resolved())
                if (done(camo)) add("span", "swatch-check") { innerHTML = Icon.check; style("color", accent) }
            }
        }
        val nextText = next?.let { t.militaryLevel(mode, wid, it) }?.let { levelGateText(t, it, wid, if (t.quickTick) "reach" else "locked") }
            ?: L("mw4.ui.military.all_earned")
        add("span", "muted small", nextText)
    }

    // MARK: Rows

    private fun HTMLElement.camoRow(camo: ChallengeItem) {
        val lockedReason = if (camo.group == "special" && t.specialsWaitForMilitary(mode) && !t.allMilitaryComplete(mode, wid)) {
            L("mw4.ui.special_locked")
        } else camo.unlockLevel?.let { levelGateText(t, it, wid, "locked") }
        val detail = t.militaryLevel(mode, wid, camo)?.let { level ->
            when {
                t.quickTick -> levelGateText(t, level, wid, "reach")
                t.isCamoComplete(mode, wid, camo) -> levelGateText(t, level, wid, "earned")
                else -> levelGateText(t, level, wid, "locked")
            }
        }
        val done = t.isCamoComplete(mode, wid, camo)
        challengeRow(
            t, camo, accent, amount = t.camoAmount(mode, wid, camo), isDone = done,
            onToggle = { t.toggleCamo(mode, wid, camo) }, onSetAmount = { t.setCamoAmount(mode, wid, camo, it) },
            mode = mode, isAvailable = t.isCamoAvailable(mode, wid, camo), lockedReason = lockedReason, detail = detail,
            earned = earnedText(t, mode, wid, camo, done),
        )
    }

    private fun HTMLElement.completionistRow(step: Int) {
        val track = t.completionist(mode)
        val camo = track.steps[step]
        val item = ChallengeItem(itemId = -(step + 1), name = LocalizedText(camo.name), imageURL = camo.imageURL,
            requirement = t.completionistRequirement(mode, wid, step), children = emptyList())
        val before = if (step == 0) null else track.steps[step - 1].name
        val ownDone = if (step == 0) t.allCamosComplete(wid, mode) else t.isCompletionistComplete(mode, wid, step - 1)
        val lockedReason = if (!ownDone) {
            before?.let { L("mw4.ui.completionist.locked_previous", it) } ?: L("mw4.ui.completionist.locked_camos")
        } else when (t.completionistGate(mode, step)) {
            CompletionistGate.WEAPON -> L("mw4.ui.locked")
            CompletionistGate.CATEGORY -> t.category(wid)?.let { category ->
                val p = t.completionistCategoryGateProgress(category, mode, step)
                before?.let { L("mw4.ui.completionist.locked_class", it, p.total, category.name.resolved(), p.done) }
                    ?: L("mw4.ui.completionist.locked_class_camos", category.name.resolved())
            } ?: L("mw4.ui.locked")
            CompletionistGate.MODE -> {
                val p = t.completionistModeGateProgress(mode, step)
                L("mw4.ui.completionist.locked_mode", before ?: "", p.total, p.done)
            }
        }
        val rule = automaticStepRule(step, before)
        val date = t.completionistUnlockedDate(mode, wid, step)
        val done = t.isCompletionistComplete(mode, wid, step)
        challengeRow(
            t, item, css(camo.color), amount = t.completionistAmount(mode, wid, step), isDone = done,
            onToggle = { t.toggleCompletionist(mode, wid, step) }, onSetAmount = { t.setCompletionistAmount(mode, wid, step, it) },
            isAvailable = t.isCompletionistAvailable(mode, wid, step), lockedReason = rule ?: lockedReason, detail = rule,
            gradient = camo.gradient,
            earned = if (done && date != null) L("ct.ui.earned_on", dayText(date.epochSeconds, date.kind.name)) else null,
        )
    }

    private fun automaticStepRule(step: Int, before: String?): String? {
        if (!t.isAutomaticStep(mode, step)) return null
        if (step == 0 || before == null) {
            val camos = t.camos(wid, mode).flatMap(t::leafItems)
            return L("ct.auto.camos", camos.count { t.isCamoComplete(mode, wid, it) }, camos.size)
        }
        return when (t.completionistGate(mode, step)) {
            CompletionistGate.WEAPON -> L("ct.auto.previous", before)
            CompletionistGate.CATEGORY -> t.category(wid)?.let { category ->
                val p = t.completionistCategoryGateProgress(category, mode, step)
                L("ct.auto.class", p.total, category.name.resolved(), before, p.done)
            }
            CompletionistGate.MODE -> {
                val p = t.completionistModeGateProgress(mode, step)
                L("ct.auto.mode", p.total, before, p.done)
            }
        }
    }

    private fun HTMLElement.finalRow() {
        val track = t.completionist(mode)
        val camo = track.final
        val harmonic = track.last.name
        val needed = t.harmonicBreaksNeeded(mode)
        val done = t.harmonicBreakCount(mode)
        val detail = if (!t.isCompletionistComplete(mode, wid, t.lastStep(mode))) {
            if (needed > 1) L("mw4.ui.completionist.final_locked_count", harmonic, needed, minOf(done, needed))
            else L("mw4.ui.completionist.locked_previous", harmonic)
        } else L("mw4.ui.completionist.final_count", minOf(done, maxOf(needed, 1)), maxOf(needed, 1), harmonic)
        statusRow(camo.name, t.hasFinalCamo(mode, wid), camo.color, camo.gradient, detail, camo.imageURL)
    }

    companion object {
        /** Which part each weapon's page was left on, for this visit. */
        private val pickedPart = HashMap<Int, Pair<Part, Int>>()
        private val lastAllDone = HashMap<Int, Boolean>()
        private var showsMilitary = false
    }
}

/** A Mastery tier: this weapon's own challenge, a mode-wide challenge, or the mode-wide count. */
fun HTMLElement.masteryRow(t: GameTracker, mode: String, weapon: WeaponEntry, tier: Int) {
    val wid = weapon.weaponId
    val tiers = t.masteryCamos(mode)
    val camo = tiers[tier - 1]
    val last = t.lastCompletionist(mode)
    val before = if (tier == 1) last else tiers[tier - 2]
    val tint = css(camo.color)
    when (t.masteryKind(mode, tier)) {
        MasteryKind.COUNT -> {
            val p = t.masteryProgress(mode, tier)
            statusRow(camo.name, t.isMasteryAchieved(mode, tier), camo.color, camo.gradient, L("mw4.ui.mastery.weapons_needed", p.done, p.total, last.name), camo.imageURL)
        }
        MasteryKind.MODE -> {
            val lockedReason = when {
                tier > 1 && !t.isMasteryAchieved(mode, tier - 1) -> L("mw4.ui.mastery.mode_locked", before.name)
                t.modeMasteryWeaponsNeeded(mode, tier) <= 1 -> L("mw4.ui.mastery.mode_locked_first", last.name)
                else -> {
                    val needed = t.modeMasteryWeaponsNeeded(mode, tier)
                    L("mw4.ui.mastery.weapons_needed", minOf(t.lastCompletionistCount(mode), needed), needed, last.name)
                }
            }
            if (t.modeMasteryCountsItself(mode, tier)) {
                val p = t.masteryProgress(mode, tier)
                val counted = t.modeMasteryCountedCamo(mode, tier) ?: t.completionist(mode).last
                statusRow(camo.name, t.isMasteryAchieved(mode, tier), camo.color, camo.gradient,
                    if (t.isModeMasteryAvailable(mode, tier)) L("mw4.ui.mastery.self_count", p.done, p.total, counted.name) else lockedReason, camo.imageURL)
            } else {
                challengeRow(
                    t, ChallengeItem(itemId = -(20 + tier), name = LocalizedText(camo.name), imageURL = camo.imageURL,
                        requirement = t.modeMasteryRequirement(mode, tier), children = emptyList()),
                    tint, amount = t.modeMasteryAmount(mode, tier), isDone = t.isModeMasteryComplete(mode, tier),
                    onToggle = { t.toggleModeMastery(mode, tier, wid) }, onSetAmount = { t.setModeMasteryAmount(mode, tier, wid, it) },
                    isAvailable = t.isModeMasteryAvailable(mode, tier), lockedReason = lockedReason, gradient = camo.gradient,
                )
            }
        }
        MasteryKind.CHALLENGE -> {
            val ownDone = if (tier == 1) t.hasLastCompletionist(mode, wid) else t.hasTierBefore(mode, wid, tier)
            val lockedReason = if (!ownDone) {
                val forTheMode = tier > 1 && t.masteryKind(mode, tier - 1) != MasteryKind.CHALLENGE
                L(if (forTheMode) "mw4.ui.mastery.mode_locked" else "mw4.ui.completionist.locked_previous", before.name)
            } else when (t.masteryGate(mode, tier)) {
                CompletionistGate.WEAPON -> L("mw4.ui.locked")
                CompletionistGate.CATEGORY -> t.category(wid)?.let { category ->
                    val p = t.masteryGateProgress(mode, tier, category)
                    L("mw4.ui.completionist.locked_class", before.name, p.total, category.name.resolved(), p.done)
                } ?: L("mw4.ui.locked")
                CompletionistGate.MODE -> {
                    val p = t.masteryGateProgress(mode, tier)
                    L("mw4.ui.completionist.locked_mode", before.name, p.total, p.done)
                }
            }
            challengeRow(
                t, ChallengeItem(itemId = -(10 + tier), name = LocalizedText(camo.name), imageURL = camo.imageURL,
                    requirement = t.masteryRequirement(mode, wid, tier), children = emptyList()),
                tint, amount = t.weaponMasteryAmount(mode, wid, tier), isDone = t.isWeaponMasteryComplete(mode, wid, tier),
                onToggle = { t.toggleWeaponMastery(mode, wid, tier) }, onSetAmount = { t.setWeaponMasteryAmount(mode, wid, tier, it) },
                isAvailable = t.isWeaponMasteryAvailable(mode, wid, tier), lockedReason = lockedReason, gradient = camo.gradient,
            )
        }
    }
}

/** "12 Nov", or "12 Nov 2025" outside this year, in the page's language. */
fun dayText(epochSeconds: Double, kind: String): String {
    val date = js("new Date(epochSeconds * 1000)")
    val sameYear = js("date.getFullYear() === new Date().getFullYear()") as Boolean
    val options: dynamic = js("({})")
    options.day = "numeric"
    options.month = "short"
    if (!sameYear) options.year = "numeric"
    // The browser's own locale when it's the page's language ("en-GB": 10 Dec), else the language alone
    val browser = kotlinx.browser.window.navigator.language
    val locale = if (browser.substringBefore('-') == Strings.language) browser else Strings.language
    val day = date.toLocaleDateString(locale, options) as String
    return when (kind) {
        "ESTIMATE" -> "~$day"
        "ON_OR_BEFORE" -> L("ct.ui.by_date", day)
        else -> day
    }
}
