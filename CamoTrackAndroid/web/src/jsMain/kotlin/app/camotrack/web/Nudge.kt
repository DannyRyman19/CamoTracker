package app.camotrack.web

import app.camotrack.android.core.GameTracker
import app.camotrack.android.core.HexColor
import app.camotrack.android.core.Milestone
import kotlinx.browser.document
import org.w3c.dom.HTMLElement
import kotlin.js.Date

/**
 * The web tracker is the way in, the apps are where progress should live:
 * a bar at the top on phones, and a sheet on big unlocks and every so many
 * ticks, each pointing to the App Store and the /android page.
 */
object Nudge {
    private const val TICKS_KEY = "ct_web_ticks"
    private const val BAR_HIDDEN_UNTIL = "ct_web_bar_hidden_until"
    private const val LAST_SHEET = "ct_web_last_sheet"
    /** A sheet every this many changes. */
    private const val EVERY = 20
    /** No two sheets closer than this (ms), so a run of unlocks shows one. */
    private const val GAP = 3 * 60 * 1000.0
    private const val BAR_SNOOZE = 3 * 24 * 60 * 60 * 1000.0

    private val store get() = App.store

    /** Each logged change; every [EVERY]th asks again. */
    fun changed() {
        val count = (store.getInt(TICKS_KEY) ?: 0) + 1
        store.putInt(TICKS_KEY, count)
        if (count % EVERY == 0) sheet(null)
    }

    /** A big unlock: the sheet, with the unlock as its headline. */
    fun milestone(t: GameTracker, milestone: Milestone) {
        val (title, colors) = headline(t, milestone) ?: return
        sheet(title to colors)
    }

    private fun headline(t: GameTracker, m: Milestone): Pair<String, List<Int>>? {
        fun unlocked(name: String) = L("mw4.ui.milestone.unlocked_title", name)
        return when (m) {
            is Milestone.CamosComplete -> null
            is Milestone.CompletionistUnlocked -> unlocked(m.camo.name) to m.camo.gradient
            is Milestone.FinalUnlocked -> unlocked(m.camo.name) to m.camo.gradient
            is Milestone.WeaponMasteryUnlocked -> unlocked(m.camo.name) to m.camo.gradient
            is Milestone.MasteryUnlocked -> unlocked(m.camo.name) to m.camo.gradient
            is Milestone.HundredPlus -> L("mw4.ui.milestone.100_plus_title") to Palette.platinumColors
            is Milestone.GlobalMastery -> unlocked(m.capstone.name.resolved()) to HexColor.parseAll(m.capstone.colors).ifEmpty { Palette.goldColors }
        }
    }

    private fun sheet(headline: Pair<String, List<Int>>?) {
        val now = Date.now()
        val last = store.getString(LAST_SHEET)?.toDoubleOrNull() ?: 0.0
        if (now - last < GAP || document.querySelector(".nudge-scrim") != null) return
        store.putString(LAST_SHEET, now.toString())
        val scrim = el("div", "nudge-scrim") {
            setAttribute("role", "dialog")
            setAttribute("aria-modal", "true")
            setAttribute("aria-labelledby", "nudge-title")
            add("div", "nudge") {
                addEventListener("click", { it.stopPropagation() })
                img("/img/icon-96.png", "nudge-icon", "Camo Track")
                if (headline != null) {
                    gradientText(headline.first, headline.second, "nudge-unlock")
                }
                add("h2", "nudge-title", L("ct.web.nudge.title")) { id = "nudge-title" }
                add("p", "nudge-body", L("ct.web.nudge.body"))
                add("ul", "nudge-points") {
                    for (key in listOf("ct.web.nudge.point.phone", "ct.web.nudge.point.widgets", "ct.web.nudge.point.alerts")) add("li", null, L(key))
                }
                add("div", "nudge-actions") {
                    add("a", "app-badge") {
                        setAttribute("href", "https://apps.apple.com/app/id6775247927")
                        img("/img/app-store-badge.svg", "badge-img", "Download on the App Store")
                    }
                    add("a", "pill", L("ct.web.app.android")) { setAttribute("href", "/android") }
                }
                StreamOverlay.tracker?.let { t -> with(MoveToApp) { moveButton(t, "nudge-move") } }
                button(cls = "nudge-later", text = L("ct.web.nudge.later"), action = { close() })
            }
        }
        scrim.addEventListener("click", { close() })
        document.body?.appendChild(scrim)
        (scrim.querySelector(".nudge-later") as? HTMLElement)?.focus()
    }

    fun close() {
        document.querySelector(".nudge-scrim")?.remove()
    }

    /** The bar at the top on a phone, back three days after it's closed. */
    fun HTMLElement.appBar() {
        val hiddenUntil = store.getString(BAR_HIDDEN_UNTIL)?.toDoubleOrNull() ?: 0.0
        if (Date.now() < hiddenUntil) return
        // iPadOS Safari calls itself a Mac; a touch screen gives it away
        val ios = js("/iPhone|iPad|iPod/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1)") as Boolean
        // Safari itself shows Apple's App Store banner (index.html's apple-itunes-app); other iOS browsers and in-app views don't
        val safari = ios && js("/Safari/.test(navigator.userAgent) && !/CriOS|FxiOS|EdgiOS|OPiOS|GSA|DuckDuckGo|Instagram|FBAN|FBAV|Twitter|Snapchat|TikTok|musical_ly|Line\\//.test(navigator.userAgent)") as Boolean
        if (safari) return
        add("div", "app-bar") {
            img("/apple-touch-icon.png", "app-bar-icon", "")
            add("div", "app-bar-text") {
                add("strong", null, "Camo Track")
                add("span", null, L("ct.web.bar.body"))
            }
            add("a", "app-bar-get", L("ct.web.bar.get")) {
                setAttribute("href", if (ios) "https://apps.apple.com/app/id6775247927" else "/android")
            }
            button(cls = "app-bar-close", label = L("ct.web.nudge.later"), action = {
                store.putString(BAR_HIDDEN_UNTIL, (Date.now() + BAR_SNOOZE).toString())
                (document.querySelector(".app-bar") as? HTMLElement)?.remove()
            }) { innerHTML = "&times;" }
        }
    }
}
