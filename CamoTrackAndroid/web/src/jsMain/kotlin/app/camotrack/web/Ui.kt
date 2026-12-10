package app.camotrack.web

import app.camotrack.android.core.ChallengeItem
import app.camotrack.android.core.GameTracker
import app.camotrack.android.core.HexColor
import app.camotrack.android.core.ModeChallenge
import app.camotrack.android.core.ObjectiveScope
import app.camotrack.android.core.WeaponCategory
import app.camotrack.android.core.WeaponEntry
import kotlinx.browser.document
import org.w3c.dom.HTMLElement
import org.w3c.dom.HTMLInputElement
import org.w3c.dom.asList
import org.w3c.dom.events.KeyboardEvent

// The app's shared pieces (Components.kt on Android), drawn with the page's CSS.

object Palette {
    val gold = HexColor.parse("#D4AF37")!!
    val goldColors = listOf(gold, HexColor.parse("#FFEDA8")!!, HexColor.parse("#997517")!!)
    val platinumColors = listOf(HexColor.parse("#C7D1DB")!!, HexColor.parse("#F5FAFF")!!, HexColor.parse("#9EADBD")!!)
}

/** "66%", rounded down as in the apps. */
fun percentText(fraction: Double): String = percent(fraction)

// MARK: Glyphs (the apps' own drawings, tinted through a CSS mask)

fun modeGlyph(mode: String): String? = when (mode) {
    "multiplayer" -> "mode_multiplayer"
    "warzone" -> "mode_warzone"
    "dmz" -> "mode_dmz"
    "zombies" -> "mode_zombies"
    "campaign", "endgame" -> "mode_endgame"
    else -> null
}

fun classGlyph(category: WeaponCategory?): String? {
    val en = (category?.name?.values?.get("en") ?: return null).lowercase()
    return listOf(
        "assault" to "class_assault", "battle" to "class_battle", "smg" to "class_smg", "submachine" to "class_smg",
        "shotgun" to "class_shotgun", "lmg" to "class_lmg", "light machine" to "class_lmg", "marksman" to "class_marksman",
        "sniper" to "class_sniper", "pistol" to "class_pistol", "handgun" to "class_pistol", "launcher" to "class_launcher",
        "melee" to "class_melee", "special" to "class_special",
    ).firstOrNull { en.contains(it.first) }?.second
}

fun HTMLElement.glyph(name: String?, color: String, cls: String = "glyph"): HTMLElement? {
    if (name == null) return null
    return add("span", cls) {
        setAttribute("aria-hidden", "true")
        style("-webkit-mask-image", "url(glyphs/glyph_$name.png)")
        style("mask-image", "url(glyphs/glyph_$name.png)")
        style("background-color", color)
    }
}

// MARK: Text

fun HTMLElement.eyebrow(text: String, color: String? = null) = add("span", "eyebrow", text) { if (color != null) style("color", color) }

fun HTMLElement.listHeading(text: String) = add("h2", "list-heading", text)

/** A camo name in its own slowly moving gradient: the apps' "earned" look. */
fun HTMLElement.gradientText(text: String, colors: List<Int>, cls: String): HTMLElement = add("span", "$cls gradient", text) {
    val list = if (colors.size > 1) colors else listOf(colors.firstOrNull() ?: Palette.gold, colors.firstOrNull() ?: Palette.gold)
    style("background-image", gradient(list + list.first()))
    style("--glow", css(list.first()) + "aa")
}

fun HTMLElement.card(cls: String = "", accent: Int? = null, border: List<Int>? = null, build: HTMLElement.() -> Unit) =
    add("div", "card $cls".trim()) {
        if (accent != null) {
            style("--card-accent", css(accent))
            classList.add("accented")
        }
        if (border != null && border.size > 1) {
            style("--card-border", "linear-gradient(135deg, " + border.joinToString(", ") { css(it) + "b3" } + ")")
            classList.add("gradient-border")
        }
        build()
    }

fun HTMLElement.progressBar(fraction: Double, color: String) = bar(fraction, color, "bar")

// MARK: Rings

/** A circular meter; complete, a slow sweep in [shimmer]. */
fun HTMLElement.ring(
    fraction: Double, color: String, size: Int = 64, line: Int = 8, showsPercent: Boolean = true,
    shimmer: List<Int> = Palette.goldColors, label: String? = null, labelColor: String? = null,
): HTMLElement = add("div", "ring") {
    style("--size", "${size}px")
    style("--line", "${line}px")
    val complete = fraction >= 1
    add("div", if (complete) "ring-track complete" else "ring-track") {
        if (complete) {
            style("background", "conic-gradient(" + (shimmer + shimmer.first()).joinToString(", ") { css(it) } + ")")
        } else {
            val deg = (fraction.coerceIn(0.0, 1.0) * 360)
            style("background", if (fraction < 0.0015) "var(--surface2)" else "conic-gradient($color ${deg}deg, var(--surface2) ${deg}deg)")
        }
    }
    if (showsPercent || label != null) add("span", "ring-label", label ?: percentText(fraction)) {
        style("font-size", "${(size * 0.22).toInt().coerceAtLeast(10)}px")
        if (labelColor != null) style("color", labelColor)
    }
}

data class Stat(
    val value: String,
    val label: String,
    val labelGradient: List<Int>? = null,
    val ringFraction: Double? = null,
    val ringColor: Int? = null,
    val ringGradient: List<Int>? = null,
    val lockedHint: String? = null,
)

/** A row of rings with counts under them, split by thin rules (StatSummaryCard). */
fun HTMLElement.statSummary(stats: List<Stat>) = card("stat-summary") {
    stats.forEachIndexed { index, stat ->
        if (index > 0) add("span", "stat-rule")
        add("div", "stat") {
            if (stat.lockedHint != null) {
                add("div", "ring-lock") { icon(Icon.lock, "icon small") }
                add("span", "stat-hint", stat.lockedHint)
            } else if (stat.ringFraction != null) {
                ring(stat.ringFraction, css(stat.ringColor ?: 0xFFEDEFEA.toInt()), size = 40, line = 4, shimmer = stat.ringGradient ?: Palette.goldColors)
                add("span", "stat-value", stat.value)
            } else {
                add("span", "stat-value big", stat.value)
            }
            if (stat.labelGradient != null) gradientText(stat.label.uppercase(), stat.labelGradient, "stat-label")
            else add("span", "stat-label", stat.label.uppercase())
        }
    }
}

// MARK: Pips

/** A dot per camo (filled once earned), then a diamond per Completionist camo in its colour. */
fun HTMLElement.pipRow(done: List<Boolean>, filled: String, tiers: List<Pair<Boolean, Int>>) = add("div", if (done.size > 8) "pips dense" else "pips") {
    for (on in done) add("span", if (on) "pip on" else "pip") { if (on) style("background", filled) }
    for ((achieved, color) in tiers) add("span", if (achieved) "diamond on" else "diamond") { if (achieved) style("--tier", css(color)) }
}

// MARK: Menus (the apps' drop-down menus)

data class MenuItem(val label: String, val checked: Boolean, val action: () -> Unit, val hint: String? = null, val glyph: String? = null, val glyphColor: String? = null)
data class MenuSection(val title: String?, val items: List<MenuItem>)

/** A button that opens a menu under it; the menu closes on a pick, outside click or Escape. */
fun HTMLElement.menu(cls: String, label: String?, sections: List<MenuSection>, align: String = "start", content: HTMLElement.() -> Unit): HTMLElement =
    add("div", "menu-anchor") {
        val panel = el("div", "menu menu-$align") {
            hidden = true
            setAttribute("role", "menu")
            sections.forEachIndexed { index, section ->
                if (index > 0) add("div", "menu-rule")
                section.title?.let { add("div", "menu-title", it) }
                for (item in section.items) {
                    button(cls = "menu-item", action = { closeMenus(); item.action() }) {
                        setAttribute("role", "menuitemradio")
                        setAttribute("aria-checked", item.checked.toString())
                        add("span", "menu-check") { if (item.checked) innerHTML = Icon.tick }
                        add("span", "menu-text") {
                            add("span", "menu-label", item.label)
                            item.hint?.let { add("span", "menu-hint", it) }
                        }
                        glyph(item.glyph, item.glyphColor ?: "var(--muted)", "glyph menu-glyph")
                    }
                }
            }
        }
        button(cls = cls, label = label, action = {
            val open = panel.hidden
            closeMenus()
            panel.hidden = !open
            setAttribute("data-open", open.toString())
        }) {
            setAttribute("aria-haspopup", "menu")
            content()
        }
        appendChild(panel)
    }

fun closeMenus() {
    for (m in document.querySelectorAll(".menu").asList()) (m as HTMLElement).hidden = true
}

/** "Filter  All ⇕" in a capsule (FilterSortMenu). */
fun HTMLElement.capsuleMenu(title: String, current: String, accent: String, sections: List<MenuSection>) =
    menu("capsule", title, sections) {
        add("span", "capsule-title", title)
        add("span", "capsule-value", current) { style("color", accent) }
        icon(Icon.updown, "icon tiny")
    }

// MARK: Objectives

fun scopeLabel(t: GameTracker, scope: ObjectiveScope): String = when (scope) {
    ObjectiveScope.AllModes -> L("ct.objective.all_modes")
    is ObjectiveScope.Only -> L("ct.objective.only_in", listText(scope.modes.map { modeName(t, it) }))
}

fun HTMLElement.scopeTag(t: GameTracker, scope: ObjectiveScope, accent: String) =
    add("span", "scope-tag", scopeLabel(t, scope).uppercase()) {
        if (scope != ObjectiveScope.AllModes) style("color", accent)
    }

/** "Multiplayer and Warzone", in the page's language. */
fun listText(items: List<String>): String {
    val lang = Strings.language
    val array = items.toTypedArray()
    return try {
        js("new Intl.ListFormat(lang, { style: 'long', type: 'conjunction' }).format(array)") as String
    } catch (e: Throwable) {
        items.joinToString(", ")
    }
}

// MARK: Weapons

/** "Acquired by: Level 44", or how else it's earned. */
fun acquiredBy(weapon: WeaponEntry): String {
    val level = weapon.unlockLevel()
    val how = weapon.unlockRequirement?.resolved()
    return when {
        level != null -> L("mw4.ui.acquired_by_level", level)
        weapon.acquiredBy == "battlePass" -> L("mw4.ui.acquired_by_battle_pass")
        weapon.acquiredBy == "event" -> L("mw4.ui.acquired_by_event")
        weapon.acquiredBy == "armory" -> L("mw4.ui.acquired_by_armory")
        weapon.acquiredBy == "challenge" && !how.isNullOrEmpty() -> how
        else -> L("mw4.ui.acquired_by_default")
    }
}

/** A weapon's picture in a rounded tile, or its class's drawing when it has none. */
fun HTMLElement.weaponThumb(t: GameTracker, weapon: WeaponEntry, cls: String = "thumb") = add("div", cls) {
    val url = weapon.imageURL
    if (url.isNullOrBlank()) glyph(classGlyph(t.category(weapon.weaponId)), "var(--muted)", "glyph thumb-glyph")
    else img(url, "thumb-img", "")
}

/** The weapon card (WeaponRow): camo count, picture, name, how it's acquired, pips and level. */
fun HTMLElement.weaponCard(t: GameTracker, mode: String, weapon: WeaponEntry, showsCamoCount: Boolean = true) {
    val id = weapon.weaponId
    val camos = t.camos(id, mode)
    val isGold = t.allCamosComplete(id, mode)
    val highest = t.highestCompletionist(mode, id)
    val track = t.completionist(mode)
    fun colorOf(index: Int) = if (index < track.steps.size) track.steps[index].color else track.final.color
    fun colorsOf(index: Int) = if (index < track.steps.size) track.steps[index].gradient else track.final.gradient
    val prestigeBorder = t.prestigeCamos.indices.lastOrNull { t.isPrestigeCamoComplete(id, it) }
        ?.let { t.prestigeCamoColors(t.prestigeCamos[it], it, id) }
    val border = prestigeBorder ?: highest?.let(::colorsOf)
    val accent = highest?.let(::colorOf) ?: if (isGold) t.modeAccent(mode) else null
    val href = Route.weapon(t.game.id, mode, id)
    add("a", "card weapon-card") {
        setAttribute("href", href)
        setAttribute("data-name", weapon.name.resolved().lowercase())
        if (accent != null) { style("--card-accent", css(accent)); classList.add("accented") }
        if (border != null && border.size > 1) {
            style("--card-border", "linear-gradient(135deg, " + border.joinToString(", ") { css(it) + "b3" } + ")")
            classList.add("gradient-border")
        }
        if (showsCamoCount) {
            val counts = t.camoCounts(id, mode)
            eyebrow("${counts.done}/${counts.total} ${L("mw4.ui.section.camos")}")
        }
        add("div", "weapon-row") {
            weaponThumb(t, weapon)
            add("div", "weapon-text") {
                add("span", "weapon-name", weapon.name.resolved())
                add("span", "weapon-sub", acquiredBy(weapon))
            }
            add("div", "weapon-progress") {
                if (camos.isNotEmpty()) {
                    val done = if (camos.size > 20) {
                        val groups = mutableListOf<MutableList<ChallengeItem>>()
                        for (camo in camos) {
                            val last = groups.lastOrNull()
                            val section = camo.section
                            if (last != null && section != null && last[0].section?.values == section.values) last += camo
                            else groups += mutableListOf(camo)
                        }
                        val pips = if (groups.size > 20) camos.chunked((camos.size + 11) / 12) else groups
                        pips.map { group -> group.all { t.isCamoComplete(mode, id, it) } }
                    } else camos.map { t.isCamoComplete(mode, id, it) }
                    pipRow(done, css(t.modeAccent(mode)), t.completionistCamos(mode).indices.map { ((highest ?: -1) >= it) to colorOf(it) })
                }
                if (!t.quickTick) add("span", "mono small muted", levelText(t, id))
            }
        }
    }
}

// MARK: Challenge rows

/** One challenge, three ways to log it: tick the circle, −/+ a count, or type the count (ChallengeRow). */
fun HTMLElement.challengeRow(
    t: GameTracker, item: ChallengeItem, accent: String, amount: Int, isDone: Boolean,
    onToggle: () -> Unit, onSetAmount: (Int) -> Unit,
    mode: String? = null, isAvailable: Boolean = true, lockedReason: String? = null, gradient: List<Int>? = null,
    detail: String? = null, earned: String? = null,
) {
    val requirement = item.requirement
    val hasCounter = !t.quickTick && (requirement?.amount ?: 0) > 1
    val showsCounter = requirement != null && hasCounter && isAvailable && !isDone
    val name = item.name.resolved()
    add("div", buildString {
        append("row")
        if (isDone) append(" done")
        if (!isAvailable) append(" locked")
        if (!hasCounter && isAvailable) append(" tappable")
    }) {
        if (!hasCounter && isAvailable) onClick(onToggle)
        button(cls = "tick", label = name, enabled = isAvailable, action = onToggle) {
            setAttribute("aria-pressed", isDone.toString())
            innerHTML = when {
                isDone -> Icon.check
                isAvailable -> Icon.circle
                else -> Icon.lock
            }
            if (isDone) style("color", accent)
        }
        img(item.imageURL, "camo-img", "")
        add("div", "row-text") {
            if (isDone && gradient != null) gradientText(name, gradient, "row-name") else add("span", "row-name", name)
            if (requirement != null && isAvailable) {
                val byMode = requirement.byMode
                if (!byMode.isNullOrEmpty()) modeChallenges(t, requirement.lead?.resolved(), byMode, mode)
                else add("span", "row-detail", requirement.description.resolved())
            }
            if (!isAvailable) add("span", "row-detail", lockedReason ?: L("mw4.ui.locked"))
            if (detail != null && detail != lockedReason) add("span", "row-detail", detail)
            if (earned != null) add("span", "row-earned", earned) { style("color", accent) }
        }
        if (showsCounter && requirement != null) counter(amount, requirement.amount, accent, onSetAmount)
    }
}

private fun HTMLElement.modeChallenges(t: GameTracker, lead: String?, challenges: List<ModeChallenge>, current: String?) {
    lead?.let { add("span", "row-detail", it) }
    for (c in challenges) add("span", if (c.mode == current) "row-detail strong-detail" else "row-detail") {
        add("b", null, modeName(t, c.mode) + ": ")
        appendChild(el("span", null, c.description.resolved()))
    }
}

/** A row that can't be ticked: the count decides it (StatusRow). */
fun HTMLElement.statusRow(name: String, achieved: Boolean, color: Int, gradient: List<Int>, detail: String, image: String? = null) =
    add("div", if (achieved) "row done" else "row") {
        add("span", if (achieved) "tick" else "tick locked") {
            innerHTML = if (achieved) Icon.check else Icon.lock
            if (achieved) style("color", css(color))
        }
        img(image, "camo-img", "")
        add("div", "row-text") {
            if (achieved) gradientText(name, gradient, "row-name") else add("span", "row-name", name)
            add("span", "row-detail", detail)
        }
    }

fun HTMLElement.counter(amount: Int, total: Int, accent: String, set: (Int) -> Unit) = add("div", "counter") {
    stepButton(Icon.minus, "−", amount > 0, accent) { set(maxOf(0, amount - 1)) }
    amountField(amount, total, set)
    stepButton(Icon.plus, "+", amount < total, accent) { set(minOf(total, amount + 1)) }
}

/** The small round −/+ (StepButton): filled in the accent, grey when it can't go further. */
fun HTMLElement.stepButton(svg: String, label: String, enabled: Boolean, accent: String, action: () -> Unit) =
    button(cls = "step", label = label, enabled = enabled, action = action) {
        if (enabled) style("background", accent)
        icon(svg, "icon tiny")
    }

/** "12/40": click to type a number, saved on Enter or on leaving the field. */
fun HTMLElement.amountField(value: Int, max: Int, set: (Int) -> Unit, cls: String = "amount", text: String = "$value/$max") {
    val label = add("button", cls, text) { setAttribute("type", "button") }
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
        input.addEventListener("click", { it.stopPropagation() })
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

/** "Earned 10 Dec" under a camo ticked here. */
fun earnedText(t: GameTracker, mode: String, weaponId: Int, item: ChallengeItem, isDone: Boolean): String? {
    if (!isDone || item.itemId < 0) return null
    val date = t.camoUnlockedDate(mode, weaponId, item) ?: return null
    return L("ct.ui.earned_on", dayText(date.epochSeconds, date.kind.name))
}

/** The strip at the foot of each tab: the apps, for what the web can't do. */
fun HTMLElement.appStrip() = add("aside", "app-strip") {
    add("div", "app-strip-text") {
        add("strong", null, L("ct.web.app.title"))
        add("span", "muted", L("ct.web.app.body"))
    }
    add("div", "app-strip-links") {
        add("a", "app-badge") {
            setAttribute("href", "https://apps.apple.com/app/id6775247927")
            img("/img/app-store-badge.svg", "badge-img", "Download on the App Store")
        }
        add("a", "pill", L("ct.web.app.android")) { setAttribute("href", "/android") }
    }
    StreamOverlay.tracker?.let { t -> with(MoveToApp) { moveButton(t) } }
}

// MARK: App-only parts

/**
 * A part the web only previews: the real figures, blurred and out of reach,
 * under a card that sends to the apps. The web is the way in; Stats,
 * Mastery, events and the overlay live in the apps.
 */
fun HTMLElement.appOnly(what: String, compact: Boolean = false, title: String = L("ct.web.only.title", what), content: HTMLElement.() -> Unit) = add("div", if (compact) "app-only compact" else "app-only") {
    add("div", "app-only-content") {
        setAttribute("aria-hidden", "true")
        setAttribute("inert", "")
        content()
    }
    add("div", "app-only-card") {
        add("span", "app-only-lock") { innerHTML = Icon.lock }
        add("strong", "app-only-title", title)
        if (!compact) add("span", "app-only-body", L("ct.web.only.body"))
        add("div", "app-only-links") {
            add("a", "app-badge") {
                setAttribute("href", "https://apps.apple.com/app/id6775247927")
                img("/img/app-store-badge.svg", "badge-img", "Download on the App Store")
            }
            add("a", "pill", L("ct.web.app.android")) { setAttribute("href", "/android") }
        }
    }
}
