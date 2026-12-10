package app.camotrack.web

import app.camotrack.android.core.ChallengeItem
import app.camotrack.android.core.CompletionistGate
import app.camotrack.android.core.GameTracker
import app.camotrack.android.core.LocalizedText
import app.camotrack.android.core.MasteryKind
import app.camotrack.android.core.WeaponEntry
import org.w3c.dom.HTMLElement
import org.w3c.dom.HTMLInputElement
import org.w3c.dom.events.KeyboardEvent

/**
 * A weapon's page, as in the apps: level and Prestige, then the mode's camos,
 * Completionist camos and Mastery, one part at a time.
 */
class WeaponView(private val t: GameTracker, private val mode: String, private val weapon: WeaponEntry) {
    private val wid = weapon.weaponId
    private val accent = css(t.modeAccent(mode))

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
        topBar(t, mode, back = Route.home(t.game.id, mode), title = weapon.name.resolved())
        add("main", "content narrow") {
            header()
            val camos = t.allCamos(wid, mode)
            if (camos.isEmpty()) {
                add("p", "card muted", L("mw4.ui.no_camo_data", modeName(t, mode)))
                return@add
            }
            val badgeGroups = groups(camos.filter { it.extra == true })
            val noSteps = t.stepCount(mode) == 0
            val hasMastery = t.game.hasAccountMastery
            val parts = buildList {
                add(Part.CAMOS to L("mw4.ui.section.camos"))
                if (!noSteps) add(Part.COMPLETIONIST to L(if (hasMastery) "mw4.ui.section.completionist" else "mw4.ui.section.mastery"))
                if (!noSteps && hasMastery) add(Part.MASTERY to L("mw4.ui.section.mastery"))
            }
            val picked = pickedPart[wid]?.takeIf { p -> p.first == Part.BADGES || parts.any { it.first == p.first } }
            val shown = picked ?: (when {
                noSteps || camos.any { it.extra != true && !t.isCamoComplete(mode, wid, it) } -> Part.CAMOS
                hasMastery && t.hasLastCompletionist(mode, wid) -> Part.MASTERY
                else -> Part.COMPLETIONIST
            } to 0)

            add("div", "segments") {
                setAttribute("role", "tablist")
                for ((part, title) in parts) segment(title, shown.first == part) { pickedPart[wid] = part to 0 }
                badgeGroups.forEachIndexed { index, group ->
                    segment(group.title, shown.first == Part.BADGES && shown.second == index) { pickedPart[wid] = Part.BADGES to index }
                }
            }
            when (shown.first) {
                Part.CAMOS -> groups(camos.filter { it.extra != true }).forEach { group ->
                    add("h2", "section-title", group.title)
                    add("div", "list") { group.camos.forEach { camoRow(it) } }
                }
                Part.BADGES -> badgeGroups.getOrNull(shown.second)?.let { group ->
                    add("div", "list") { group.camos.forEach { camoRow(it) } }
                }
                Part.COMPLETIONIST -> add("div", "list") {
                    for (step in 0 until t.stepCount(mode)) completionistRow(step)
                    if (t.finalEnabled(mode)) finalRow()
                }
                Part.MASTERY -> add("div", "list") { for (tier in 1..3) masteryRow(tier) }
            }
        }
    }

    private fun HTMLElement.segment(title: String, on: Boolean, pick: () -> Unit) =
        button(cls = if (on) "segment on" else "segment", text = title, action = { pick(); App.render() }) {
            setAttribute("role", "tab")
            setAttribute("aria-selected", on.toString())
        }

    // MARK: Header: picture, class, level, Prestige

    private fun HTMLElement.header() = add("section", "card weapon-head") {
        add("div", "hero") {
            img(weapon.imageURL, "hero-img", weapon.name.resolved())
            add("div", "hero-text") {
                t.category(wid)?.let { add("span", "eyebrow", it.name.resolved()) }
                weapon.unlockRequirement?.resolved()?.takeIf { it.isNotBlank() }?.let { add("span", "muted small", it) }
                val pinned = t.isPinned(wid)
                button(cls = if (pinned) "pill on" else "pill", label = L(if (pinned) "mw4.ui.unpin" else "mw4.ui.pin"),
                    action = { if (pinned) t.unpin(wid) else t.pin(wid) }) {
                    icon(Icon.pin, "icon small")
                    add("span", null, L(if (pinned) "mw4.ui.unpin" else "mw4.ui.pin"))
                }
            }
        }
        if (!t.quickTick) levelRow()
        prestigeCamos()
    }

    private fun HTMLElement.levelRow() = add("div", "level") {
        val level = t.level(wid)
        val maxLevel = t.maxLevel(weapon)
        val prestige = t.prestige(wid)
        val countsUnlocks = t.countsUnlocks(wid)
        val shown = if (countsUnlocks) GameTracker.unlocks(level) else level
        val shownMax = if (countsUnlocks) GameTracker.unlocks(maxLevel) else maxLevel
        fun setShown(value: Int) = t.setLevel(if (countsUnlocks) GameTracker.levelForUnlocks(value) else value, weapon)
        val name = if (prestige > 0) t.prestigeName(wid)?.resolved() ?: L("mw4.ui.weapon_level")
        else L(if (countsUnlocks) "mw4.ui.weapon_unlocks" else "mw4.ui.weapon_level")
        add("div", "level-row") {
            add("span", "eyebrow", name)
            add("span", "spacer")
            stepper(shown, shownMax, ::setShown)
            button(cls = "max", text = L("mw4.ui.max"), enabled = level != maxLevel, action = { t.setLevel(maxLevel, weapon) })
        }
        bar(if (maxLevel > 0) level.toDouble() / maxLevel else 0.0, accent)
        val stages = t.prestigeStages.size
        if (stages > 0) add("div", "prestige-row") {
            add("span", "muted small", t.prestigeName(wid)?.resolved() ?: L("mw4.ui.prestige.none"))
            add("span", "spacer")
            if (prestige > 0) button(cls = "pill", label = L("mw4.ui.prestige.undo"), action = { t.prestigeDown(weapon) }) {
                icon(Icon.undo, "icon small")
            }
            if (prestige < stages) {
                val ready = t.canPrestige(weapon)
                button(cls = if (ready) "pill solid" else "pill", enabled = ready, action = { t.prestigeUp(weapon); prestigeOpen = true }) {
                    icon(if (ready) Icon.up else Icon.lock, "icon small")
                    add("span", null, if (stages == 1) L("mw4.ui.prestige") else t.prestigeStages[prestige].name.resolved())
                }
            }
        }
        if (stages > 0 && prestige < stages && level < maxLevel) {
            add("p", "muted small", if (countsUnlocks) L("mw4.ui.prestige.hint_unlocks", shownMax) else L("mw4.ui.prestige.hint", maxLevel))
        }
    }

    private fun HTMLElement.prestigeCamos() {
        val count = t.prestigeCamos.size
        if (count == 0) return
        val done = t.prestigeCamos.indices.count { t.isPrestigeCamoComplete(wid, it) }
        button(cls = "disclosure", action = { prestigeOpen = !prestigeOpen; App.render() }) {
            setAttribute("aria-expanded", prestigeOpen.toString())
            add("span", "eyebrow", L("mw4.ui.prestige_camos"))
            add("span", "spacer")
            add("span", "strong", "$done/$count")
            icon(if (prestigeOpen) Icon.down else Icon.chevron, "icon small")
        }
        if (!prestigeOpen) return
        add("div", "list inset") {
            t.prestigeCamos.forEachIndexed { index, camo ->
                val stage = t.prestigeCamoStage(camo)
                val detail = when {
                    stage == null -> null
                    camo.weaponsNeeded != null -> L("ct.ui.prestige_camo.weapons", t.prestigeStages[stage - 1].name.resolved(), camo.level ?: 1,
                        camo.weaponsNeeded, minOf(t.prestigeCamoWeaponCount(camo), camo.weaponsNeeded!!))
                    else -> t.prestigeCamoLevel(camo, wid)?.let { L("mw4.ui.prestige_camo.level", t.prestigeStages[stage - 1].name.resolved(), it) }
                        ?: L("mw4.ui.prestige_camo.enter", weapon.name.resolved())
                }
                challengeRow(
                    ChallengeItem(itemId = -1 - index, name = t.prestigeCamoName(camo, wid), imageURL = t.prestigeCamoImageURL(camo, wid), children = emptyList()),
                    amount = 0, isDone = t.isPrestigeCamoComplete(wid, index), detail = detail,
                    gradient = t.prestigeCamoColors(camo, index, wid),
                    onToggle = { t.togglePrestigeCamo(wid, index) }, onSetAmount = {},
                )
            }
        }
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
        challengeRow(
            camo, amount = t.camoAmount(mode, wid, camo), isDone = t.isCamoComplete(mode, wid, camo),
            isAvailable = t.isCamoAvailable(mode, wid, camo), lockedReason = lockedReason, detail = detail,
            onToggle = { t.toggleCamo(mode, wid, camo) }, onSetAmount = { t.setCamoAmount(mode, wid, camo, it) },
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
        challengeRow(
            item, amount = t.completionistAmount(mode, wid, step), isDone = t.isCompletionistComplete(mode, wid, step),
            isAvailable = t.isCompletionistAvailable(mode, wid, step), lockedReason = rule ?: lockedReason, detail = rule,
            gradient = camo.gradient, onToggle = { t.toggleCompletionist(mode, wid, step) },
            onSetAmount = { t.setCompletionistAmount(mode, wid, step, it) },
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
        statusRow(camo.name, t.hasFinalCamo(mode, wid), camo.gradient, detail, camo.imageURL)
    }

    private fun HTMLElement.masteryRow(tier: Int) {
        val tiers = t.masteryCamos(mode)
        val camo = tiers[tier - 1]
        val last = t.lastCompletionist(mode)
        val before = if (tier == 1) last else tiers[tier - 2]
        when (t.masteryKind(mode, tier)) {
            MasteryKind.COUNT -> {
                val p = t.masteryProgress(mode, tier)
                statusRow(camo.name, t.isMasteryAchieved(mode, tier), camo.gradient, L("mw4.ui.mastery.weapons_needed", p.done, p.total, last.name), camo.imageURL)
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
                    statusRow(camo.name, t.isMasteryAchieved(mode, tier), camo.gradient,
                        if (t.isModeMasteryAvailable(mode, tier)) L("mw4.ui.mastery.self_count", p.done, p.total, counted.name) else lockedReason, camo.imageURL)
                } else {
                    challengeRow(
                        ChallengeItem(itemId = -(20 + tier), name = LocalizedText(camo.name), imageURL = camo.imageURL,
                            requirement = t.modeMasteryRequirement(mode, tier), children = emptyList()),
                        amount = t.modeMasteryAmount(mode, tier), isDone = t.isModeMasteryComplete(mode, tier),
                        isAvailable = t.isModeMasteryAvailable(mode, tier), lockedReason = lockedReason, gradient = camo.gradient,
                        onToggle = { t.toggleModeMastery(mode, tier, wid) }, onSetAmount = { t.setModeMasteryAmount(mode, tier, wid, it) },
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
                    ChallengeItem(itemId = -(10 + tier), name = LocalizedText(camo.name), imageURL = camo.imageURL,
                        requirement = t.masteryRequirement(mode, wid, tier), children = emptyList()),
                    amount = t.weaponMasteryAmount(mode, wid, tier), isDone = t.isWeaponMasteryComplete(mode, wid, tier),
                    isAvailable = t.isWeaponMasteryAvailable(mode, wid, tier), lockedReason = lockedReason, gradient = camo.gradient,
                    onToggle = { t.toggleWeaponMastery(mode, wid, tier) }, onSetAmount = { t.setWeaponMasteryAmount(mode, wid, tier, it) },
                )
            }
        }
    }

    /** A row you can't tick: the game's count decides it. */
    private fun HTMLElement.statusRow(name: String, done: Boolean, gradient: List<Int>, detail: String, image: String?) =
        add("div", if (done) "row done" else "row") {
            add("span", if (done) "tick on" else "tick locked") {
                innerHTML = if (done) Icon.check else Icon.lock
                if (done) style("color", accent)
            }
            img(image, "camo-img", name)
            add("div", "row-text") {
                camoName(name, done, gradient)
                add("span", "row-detail", detail)
            }
        }

    private fun HTMLElement.camoName(name: String, done: Boolean, gradient: List<Int>?) = add("span", "row-name", name) {
        if (done && !gradient.isNullOrEmpty()) {
            classList.add("gradient")
            style("background-image", gradient(gradient + gradient.first()))
        }
    }

    /** A camo or challenge: tick it, or count it up with −/+ (the number can be typed). */
    private fun HTMLElement.challengeRow(
        item: ChallengeItem, amount: Int, isDone: Boolean, onToggle: () -> Unit, onSetAmount: (Int) -> Unit,
        isAvailable: Boolean = true, lockedReason: String? = null, detail: String? = null, gradient: List<Int>? = null,
    ) {
        val requirement = item.requirement
        val hasCounter = !t.quickTick && (requirement?.amount ?: 0) > 1
        val showsCounter = requirement != null && hasCounter && isAvailable && !isDone
        val name = item.name.resolved()
        add("div", buildString {
            append("row")
            if (isDone) append(" done")
            if (!isAvailable) append(" locked")
        }) {
            button(cls = "tick", label = name, enabled = isAvailable, action = onToggle) {
                setAttribute("aria-pressed", isDone.toString())
                innerHTML = when {
                    isDone -> Icon.check
                    isAvailable -> Icon.circle
                    else -> Icon.lock
                }
                if (isDone) style("color", accent)
            }
            img(item.imageURL, "camo-img", name)
            add("div", "row-text") {
                camoName(name, isDone, gradient)
                val byMode = requirement?.byMode
                if (requirement != null && isAvailable) {
                    if (!byMode.isNullOrEmpty()) {
                        requirement.lead?.resolved()?.let { add("span", "row-detail", it) }
                        for (entry in byMode) add("span", "row-detail") {
                            add("b", null, modeName(t, entry.mode) + ": ")
                            appendChild(el("span", null, entry.description.resolved()))
                        }
                    } else {
                        add("span", "row-detail", requirement.description.resolved())
                    }
                }
                if (!isAvailable) add("span", "row-detail", lockedReason ?: L("mw4.ui.locked"))
                if (detail != null && detail != lockedReason) add("span", "row-detail", detail)
                earnedText(item, isDone)?.let { add("span", "row-detail faint", it) }
            }
            if (showsCounter && requirement != null) counter(amount, requirement.amount, onSetAmount)
            else if (requirement != null && hasCounter && isDone) add("span", "amount done-amount", "${requirement.amount}/${requirement.amount}")
        }
    }

    private fun earnedText(item: ChallengeItem, isDone: Boolean): String? {
        if (!isDone || item.itemId < 0) return null
        val date = t.camoUnlockedDate(mode, wid, item) ?: return null
        return L("ct.ui.earned_on", dayText(date.epochSeconds, date.kind.name))
    }

    private fun HTMLElement.counter(amount: Int, total: Int, set: (Int) -> Unit) = add("div", "counter") {
        button(cls = "step", label = "−", enabled = amount > 0, action = { set(maxOf(0, amount - 1)) }) { icon(Icon.minus, "icon small") }
        amountField(amount, total, set)
        button(cls = "step", label = "+", enabled = amount < total, action = { set(minOf(total, amount + 1)) }) { icon(Icon.plus, "icon small") }
    }

    private fun HTMLElement.stepper(value: Int, max: Int, set: (Int) -> Unit) = add("div", "counter") {
        button(cls = "step", label = "−", enabled = value > 0, action = { set(value - 1) }) { icon(Icon.minus, "icon small") }
        amountField(value, max, set)
        button(cls = "step", label = "+", enabled = value < max, action = { set(value + 1) }) { icon(Icon.plus, "icon small") }
    }

    /** "12/40": click to type a number, saved on Enter or leaving the field. */
    private fun HTMLElement.amountField(value: Int, max: Int, set: (Int) -> Unit) {
        val label = add("button", "amount", "$value/$max") { setAttribute("type", "button") }
        label.onClick {
            val input = el("input", "amount-input") {
                this as HTMLInputElement
                type = "number"
                min = "0"
                this.max = max.toString()
                this.value = value.toString()
                setAttribute("inputmode", "numeric")
            } as HTMLInputElement
            var saved = false
            fun save() {
                if (saved) return
                saved = true
                val typed = input.value.toIntOrNull()?.coerceIn(0, max)
                if (typed != null && typed != value) set(typed) else App.render()
            }
            input.addEventListener("keydown", { e ->
                when ((e as KeyboardEvent).key) {
                    "Enter" -> save()
                    "Escape" -> { saved = true; App.render() }
                }
            })
            input.addEventListener("blur", { save() })
            label.replaceWith(input)
            input.focus()
            input.select()
        }
    }

    companion object {
        /** Which part each weapon's page was left on, for this visit. */
        private val pickedPart = HashMap<Int, Pair<Part, Int>>()
        private var prestigeOpen = false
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
