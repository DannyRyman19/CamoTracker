package app.camotrack.web

import app.camotrack.android.core.GameTracker
import app.camotrack.android.core.WeaponEntry
import kotlinx.browser.window
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.khronos.webgl.Uint8Array
import org.khronos.webgl.get
import org.w3c.dom.HTMLElement
import org.w3c.dom.HTMLInputElement
import org.w3c.fetch.RequestInit
import kotlin.js.json

/** What the overlay page shows, as the camo-track-overlay Worker accepts it (the apps' OverlayPayload). */
@Serializable
data class OverlayPayload(
    val view: String,
    val game: String,
    val mode: String,
    val accent: String,
    val overview: Overview? = null,
    val weapon: Weapon? = null,
    val channel: String = "",
    val hide: List<String> = emptyList(),
) {
    @Serializable data class Step(val name: String, val done: Int, val total: Int, val color: String)
    @Serializable data class Overview(val fraction: Double, val weaponCount: Int, val steps: List<Step>, val mastery: List<Step>, val gameCamos: List<Step> = emptyList())
    @Serializable data class Camo(val name: String, val image: String, val done: Boolean)
    @Serializable data class Next(val name: String, val detail: String, val done: Int, val total: Int)
    @Serializable data class Weapon(
        val name: String, val category: String, val badge: String = "", val image: String,
        val camos: List<Camo>, val done: Int, val total: Int, val next: Next? = null,
    )
}

/**
 * The stream overlay, as in the apps (StreamOverlay.kt): off until switched
 * on; while on, the figures go to camo-track.app shortly after each change,
 * and the player adds the page link to OBS. The link is a random id; the key,
 * sent only as the bearer token, lets this browser change or remove it. Its
 * own link, separate from the phone's.
 */
object StreamOverlay {
    const val SERVER = "https://camo-track.app"

    enum class Content(val parts: List<Part>) {
        overview(listOf(Part.ring, Part.ladder, Part.mastery, Part.gameCamos)),
        weapon(listOf(Part.gun, Part.camos, Part.next)),
    }
    enum class Part { ring, ladder, mastery, gameCamos, gun, camos, next }
    enum class Layout(val width: Int, val height: Int) { card(760, 340), vertical(320, 700), minimal(560, 250) }
    enum class Style { camo, glass, clean }
    enum class Status { OFF, WAITING, LIVE, FAILED }

    private object Keys {
        const val on = "ct_overlay_on"; const val id = "ct_overlay_id"; const val key = "ct_overlay_key"
        const val content = "ct_overlay_content"; const val mode = "ct_overlay_mode"; const val layout = "ct_overlay_layout"
        const val style = "ct_overlay_style"; const val qr = "ct_overlay_qr"; const val right = "ct_overlay_right"
        const val celebrate = "ct_overlay_celebrate"; const val channel = "ct_overlay_channel"; const val hidden = "ct_overlay_hide"
        fun weapon(game: String) = "ct_overlay_weapon_$game"
    }

    private val store get() = App.store
    private val json = Json { encodeDefaults = true }
    private var pending: Int? = null
    private var lastSent: OverlayPayload? = null
    /** The game's tracker and the mode in view, set as pages draw. */
    var tracker: GameTracker? = null
    var currentMode: String = ""
    var status: Status = Status.OFF
        private set

    val id: String get() = store.getString(Keys.id) ?: ""
    private val key: String get() = store.getString(Keys.key) ?: ""
    val isOn: Boolean get() = store.getBoolean(Keys.on) && id.isNotEmpty() && key.isNotEmpty()
    val content: Content get() = store.getString(Keys.content)?.let { v -> Content.entries.firstOrNull { it.name == v } } ?: Content.overview
    val mode: String get() = store.getString(Keys.mode) ?: ""
    val layout: Layout get() = store.getString(Keys.layout)?.let { v -> Layout.entries.firstOrNull { it.name == v } } ?: Layout.card
    val style: Style get() = store.getString(Keys.style)?.let { v -> Style.entries.firstOrNull { it.name == v } } ?: Style.camo
    val showsQR: Boolean get() = if (store.contains(Keys.qr)) store.getBoolean(Keys.qr) else true
    val alignsRight: Boolean get() = store.getBoolean(Keys.right)
    val celebrates: Boolean get() = if (store.contains(Keys.celebrate)) store.getBoolean(Keys.celebrate) else true
    val channel: String get() = store.getString(Keys.channel) ?: ""
    private val hidden: Set<Part> get() = (store.getString(Keys.hidden) ?: "").split(",").mapNotNull { n -> Part.entries.firstOrNull { it.name == n } }.toSet()

    fun shows(part: Part) = part !in hidden

    fun setShows(part: Part, on: Boolean, among: List<Part>) {
        val next = if (on) hidden - part else if (among.any { it != part && shows(it) }) hidden + part else return
        store.putString(Keys.hidden, next.map { it.name }.sorted().joinToString(","))
        refresh()
    }

    private val hiddenParts: List<String> get() = content.parts.filter { it in hidden }.map { it.name }

    fun changeContent(v: Content) { store.putString(Keys.content, v.name); refresh() }
    fun changeMode(v: String) { store.putString(Keys.mode, v); refresh() }
    fun changeLayout(v: Layout) = store.putString(Keys.layout, v.name)
    fun changeStyle(v: Style) = store.putString(Keys.style, v.name)
    fun changeShowsQR(v: Boolean) = store.putBoolean(Keys.qr, v)
    fun changeAlignsRight(v: Boolean) = store.putBoolean(Keys.right, v)
    fun changeCelebrates(v: Boolean) = store.putBoolean(Keys.celebrate, v)
    fun changeChannel(v: String) { store.putString(Keys.channel, v); refresh() }

    fun weaponId(game: String): Int? = store.getInt(Keys.weapon(game))
    fun setWeapon(weaponId: Int?, game: String) { store.putInt(Keys.weapon(game), weaponId); refresh() }

    // Links

    private fun withOptions(page: String, extra: List<Pair<String, String>> = emptyList()): String {
        val query = buildList {
            if (layout != Layout.card) add("layout" to layout.name)
            if (style != Style.camo) add("style" to style.name)
            if (!showsQR) add("qr" to "0")
            if (alignsRight) add("align" to "right")
            if (!celebrates) add("celebrate" to "0")
            addAll(extra)
        }
        return if (query.isEmpty()) page else page + "?" + query.joinToString("&") { "${it.first}=${encode(it.second)}" }
    }

    private fun encode(s: String): String = js("encodeURIComponent")(s) as String

    val pageUrl: String get() = withOptions("$SERVER/overlay/$id")

    /** This overlay's page when on, else the demo in the same look. */
    val previewUrl: String
        get() = if (isOn) pageUrl else withOptions("$SERVER/overlay/demo", buildList {
            if (content == Content.weapon) add("view" to "weapon")
            if (hiddenParts.isNotEmpty()) add("hide" to hiddenParts.joinToString(","))
        })

    private val feedUrl get() = "$SERVER/api/overlay/$id"

    fun cleanChannel(typed: String): String {
        val name = typed.trim().trimStart('@')
        return if (name.isNotEmpty() && name.length <= 40 && name.all { (it.isLetterOrDigit() && it.code < 128) || it in "_.-" }) name else ""
    }

    // Switching

    fun turnOn() {
        if (isOn) return
        if (id.isEmpty() || key.isEmpty()) mintLink()
        store.putBoolean(Keys.on, true)
        status = Status.WAITING; lastSent = null
        refresh(immediately = true)
    }

    fun turnOff() {
        if (!isOn) return
        val url = feedUrl
        val bearer = key
        store.putBoolean(Keys.on, false)
        status = Status.OFF; cancelPending(); lastSent = null
        send("DELETE", url, bearer, null) {}
    }

    /** A fresh link, for when the old one got out; the old one stops working. */
    fun replaceLink() {
        send("DELETE", feedUrl, key, null) {}
        mintLink(); lastSent = null
        if (isOn) { status = Status.WAITING; refresh(immediately = true) }
    }

    private fun mintLink() {
        store.putString(Keys.id, token())
        store.putString(Keys.key, token())
    }

    /** 144 random bits as URL-safe text (24 characters), as in the apps. */
    private fun token(): String {
        val bytes = Uint8Array(18)
        window.asDynamic().crypto.getRandomValues(bytes)
        val binary = (0 until 18).joinToString("") { bytes[it].toInt().toChar().toString() }
        return (window.asDynamic().btoa(binary) as String).replace('+', '-').replace('/', '_')
    }

    // Sending

    private fun cancelPending() {
        pending?.let { window.clearTimeout(it) }
        pending = null
    }

    /** Sends the current figures if they differ from what the page has, after a short settle. */
    fun refresh(immediately: Boolean = false) {
        if (!isOn) return
        cancelPending()
        pending = window.setTimeout({ pending = null; sendNow() }, if (immediately) 0 else 1500)
    }

    private fun sendNow() {
        val t = tracker ?: return
        val payload = t.overlayPayload(content, mode, weaponId(t.game.id), currentMode.ifEmpty { t.visibleModes.first() })
            ?.copy(channel = cleanChannel(channel), hide = hiddenParts) ?: return
        if (!isOn || payload == lastSent) return
        val sentTo = id
        send("PUT", feedUrl, key, json.encodeToString(payload)) { ok ->
            if (!isOn || sentTo != id) return@send
            if (ok) { lastSent = payload; status = Status.LIVE } else status = Status.FAILED
            if (Route.current().page == Route.Page.OVERLAY) App.queueRender()
        }
    }

    private fun send(method: String, url: String, bearer: String, body: String?, done: (Boolean) -> Unit) {
        val headers = json("Authorization" to "Bearer $bearer")
        if (body != null) headers["Content-Type"] = "application/json"
        window.fetch(url, RequestInit(method = method, headers = headers, body = body))
            .then { done(it.ok) }
            .catch { done(false) }
    }
}

// The figures (the apps' overlayPayload)

private fun hex(argb: Int) = css(argb)

fun GameTracker.overlayPayload(content: StreamOverlay.Content, modeRaw: String, weaponId: Int?, fallbackMode: String): OverlayPayload? {
    if (catalog == null) return null
    val mode = modeRaw.takeIf { it in visibleModes } ?: fallbackMode
    val base = OverlayPayload(view = content.name, game = game.shortName, mode = modeName(this, mode), accent = hex(modeAccent(mode)))
    if (content == StreamOverlay.Content.weapon) {
        val id = weaponId ?: return null
        val weapon = weapon(id) ?: return null
        val row = camos(id, mode).flatMap(::leafItems).map {
            OverlayPayload.Camo(it.name.resolved(), it.imageURL ?: "", isCamoComplete(mode, id, it))
        } + completionistCamos(mode).mapIndexed { step, camo ->
            OverlayPayload.Camo(camo.name, camo.imageURL ?: "", overlayCompletionistDone(mode, id, step))
        } + prestigeCamos.mapIndexed { i, camo ->
            OverlayPayload.Camo(prestigeCamoName(camo, id).resolved(), prestigeCamoImageURL(camo, id) ?: "", isPrestigeCamoComplete(id, i))
        }
        val levelText = L("ct.overlay.level", level(id), maxLevel(weapon))
        val badge = prestigeName(id)?.let { "${it.resolved()} · $levelText" } ?: levelText
        return base.copy(weapon = OverlayPayload.Weapon(
            name = weapon.name.resolved(), category = category(id)?.name?.resolved() ?: "", badge = badge,
            image = weapon.imageURL ?: "", camos = row, done = row.count { it.done }, total = row.size,
            next = overlayNext(weapon, mode),
        ))
    }
    val roster = launchRoster
    val steps = completionistCamos(mode).mapIndexed { i, camo ->
        OverlayPayload.Step(camo.name, launchProgress(completionistCount(mode, i)).done, roster, hex(camo.color))
    }
    val mastery = if (!game.hasAccountMastery) emptyList() else masteryCamos(mode).take(3).mapIndexed { i, camo ->
        val tier = i + 1
        val p = masteryProgress(mode, tier)
        val total = maxOf(p.total, 1)
        OverlayPayload.Step(camo.name, if (isMasteryAchieved(mode, tier)) total else minOf(p.done, p.total), total, hex(camo.color))
    }
    val gameCamos = gameCamoProgress.map { OverlayPayload.Step(it.name.resolved(), it.done, it.total, hex(it.gradient.firstOrNull() ?: 0xFFFFC81E.toInt())) }
    return base.copy(overview = OverlayPayload.Overview(trueCompletionFraction(mode), weaponCount(mode), steps, mastery, gameCamos))
}

fun GameTracker.overlayCompletionistDone(mode: String, weaponId: Int, step: Int): Boolean =
    if (step >= 3) hasFinalCamo(mode, weaponId) else isCompletionistComplete(mode, weaponId, step)

fun GameTracker.overlayNext(weapon: WeaponEntry, mode: String): OverlayPayload.Next? {
    val id = weapon.weaponId
    val camo = camos(id, mode).flatMap(::leafItems).firstOrNull { !isCamoComplete(mode, id, it) }
    if (camo != null) {
        val req = camo.requirement
        if (req != null) {
            val detail = req.byMode?.firstOrNull { it.mode == mode }?.description?.resolved() ?: req.description.resolved()
            return OverlayPayload.Next(camo.name.resolved(), detail, camoAmount(mode, id, camo), maxOf(req.amount, 1))
        }
        militaryLevel(mode, id, camo)?.let { lvl ->
            val gate = levelGate(lvl, id)
            val detail = if (gate.countsUnlocks) L("mw4.ui.camo_unlocks_reach", gate.value) else L("mw4.ui.camo_level_reach", gate.value)
            return OverlayPayload.Next(camo.name.resolved(), detail, minOf(level(id), lvl), maxOf(lvl, 1))
        }
        return OverlayPayload.Next(camo.name.resolved(), "", 0, 1)
    }
    val camosC = completionistCamos(mode)
    val step = camosC.indices.firstOrNull { !overlayCompletionistDone(mode, id, it) } ?: return null
    val req = completionistRequirement(mode, id, step)
    if (req != null) {
        return OverlayPayload.Next(camosC[step].name, req.description.resolved(), minOf(completionistAmount(mode, id, step), req.amount), maxOf(req.amount, 1))
    }
    return OverlayPayload.Next(camosC[step].name, "", 0, 1)
}

// The page (StreamOverlayScreen)

class OverlayView(private val t: GameTracker, private val mode: String) {
    private val accent = css(t.modeAccent(mode))
    private val o = StreamOverlay

    fun render(): HTMLElement {
        // The weapon view starts on the pinned gun, if there is one
        if (o.weaponId(t.game.id) == null) t.pinnedWeaponId?.let { o.setWeapon(it, t.game.id) }
        return el("div", "page") {
            pushedBar(Route.tab(t.game.id, mode, Route.Page.SETTINGS), L("ct.overlay.title"))
            add("main", "content narrow") {
                group(null, L("ct.overlay.footer")) { preview() }
                appOnly(L("ct.overlay.title")) { settings() }
            }
        }
    }

    private fun HTMLElement.settings() {
                run {
                    toggle(L("ct.overlay.on"), o.isOn) { if (it) o.turnOn() else o.turnOff(); App.render() }
                }
                group(L("ct.overlay.shows"), null) {
                    segmented(listOf(L("ct.overlay.overview"), L("ct.overlay.weapon")), StreamOverlay.Content.entries.indexOf(o.content)) {
                        o.changeContent(StreamOverlay.Content.entries[it])
                    }
                    if (o.content == StreamOverlay.Content.weapon) weaponPicker()
                    if (t.visibleModes.size > 1) {
                        val options = listOf("") + t.visibleModes
                        add("span", "setting-label", L("ct.overlay.mode"))
                        segmented(listOf(L("ct.overlay.mode_start")) + t.visibleModes.map { modeName(t, it) }, options.indexOf(o.mode).coerceAtLeast(0)) {
                            o.changeMode(options[it])
                        }
                    }
                }
                group(L("ct.overlay.parts"), L("ct.overlay.parts_footer")) {
                    val parts = o.content.parts.filter { it != StreamOverlay.Part.gameCamos || t.gameCamoProgress.isNotEmpty() }
                    for (part in parts) toggle(L("ct.overlay.part.${part.name}"), o.shows(part)) { o.setShows(part, it, parts); App.render() }
                }
                group(L("ct.overlay.look"), null) {
                    segmented(listOf(L("ct.overlay.layout.card"), L("ct.overlay.layout.vertical"), L("ct.overlay.layout.minimal")),
                        StreamOverlay.Layout.entries.indexOf(o.layout)) { o.changeLayout(StreamOverlay.Layout.entries[it]) }
                    segmented(listOf("Camo Track", L("ct.overlay.style.glass"), L("ct.overlay.style.clean")),
                        StreamOverlay.Style.entries.indexOf(o.style)) { o.changeStyle(StreamOverlay.Style.entries[it]) }
                    toggle(L("ct.overlay.qr"), o.showsQR) { o.changeShowsQR(it); App.render() }
                    toggle(L("ct.overlay.celebrate"), o.celebrates) { o.changeCelebrates(it); App.render() }
                    toggle(L("ct.overlay.right"), o.alignsRight) { o.changeAlignsRight(it); App.render() }
                }
                if (o.isOn) {
                    val status = when (o.status) {
                        StreamOverlay.Status.WAITING -> L("ct.overlay.status.waiting")
                        StreamOverlay.Status.LIVE -> L("ct.overlay.status.live")
                        StreamOverlay.Status.FAILED -> L("ct.overlay.status.failed")
                        StreamOverlay.Status.OFF -> ""
                    }
                    group(L("ct.overlay.link"), L("ct.overlay.link_footer", o.layout.width, o.layout.height) + " " + status) {
                        add("div", "setting overlay-link") { add("code", "mono small", o.pageUrl) }
                        button(cls = "setting accent-action", action = {
                            window.navigator.asDynamic().clipboard?.writeText(o.pageUrl)
                            copied = true
                            App.render()
                        }) { add("span", null, L(if (copied) "ct.overlay.copied" else "ct.overlay.copy")) { style("color", accent) } }
                    }
                    group(null, L("ct.overlay.channel_footer")) {
                        add("label", "setting") {
                            add("input", "text-field") {
                                this as HTMLInputElement
                                type = "text"
                                value = o.channel
                                placeholder = L("ct.overlay.channel")
                                setAttribute("autocapitalize", "off")
                                setAttribute("autocomplete", "off")
                                setAttribute("spellcheck", "false")
                                addEventListener("input", { o.changeChannel(value) })
                            }
                        }
                        button(cls = "setting accent-action", action = { o.replaceLink(); copied = false; App.render() }) {
                            add("span", "danger", L("ct.overlay.new_link"))
                        }
                    }
                }
    }

    /** The overlay page at its Browser source size, scaled to fit, over a stand-in for gameplay. */
    private fun HTMLElement.preview() = add("div", "overlay-preview") {
        val layout = o.layout
        val maxH = if (layout.height > layout.width) 460.0 else 300.0
        val scale = minOf(640.0 / layout.width, maxH / layout.height, 1.0)
        style("width", "${layout.width * scale}px")
        style("height", "${layout.height * scale}px")
        add("iframe", "overlay-frame") {
            setAttribute("src", o.previewUrl)
            setAttribute("title", L("ct.overlay.title"))
            setAttribute("loading", "lazy")
            style("width", "${layout.width}px")
            style("height", "${layout.height}px")
            style("transform", "scale($scale)")
            // The page is see-through; a dark host would give the frame a white backdrop
            style("color-scheme", "light")
        }
    }

    private fun HTMLElement.weaponPicker() = add("label", "setting") {
        add("span", "setting-title", L("ct.overlay.which_weapon"))
        add("select", "setting-select") {
            val current = o.weaponId(t.game.id)
            if (current == null) add("option", null, L("ct.overlay.pick")) { setAttribute("value", "") }
            for (category in t.catalog?.categories.orEmpty()) add("optgroup") {
                setAttribute("label", category.name.resolved())
                for (weapon in category.weapons) add("option", null, weapon.name.resolved()) {
                    setAttribute("value", weapon.weaponId.toString())
                    if (weapon.weaponId == current) setAttribute("selected", "")
                }
            }
            addEventListener("change", {
                (asDynamic().value as String).toIntOrNull()?.let { o.setWeapon(it, t.game.id) }
                App.render()
            })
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

    private fun HTMLElement.segmented(labels: List<String>, selected: Int, pick: (Int) -> Unit) = add("div", "segments in-list") {
        labels.forEachIndexed { index, label ->
            val on = index == selected
            button(cls = if (on) "segment on" else "segment", text = label, action = { pick(index); App.render() }) {
                if (on) style("--seg", accent)
            }
        }
    }

    companion object {
        private var copied = false
    }
}
