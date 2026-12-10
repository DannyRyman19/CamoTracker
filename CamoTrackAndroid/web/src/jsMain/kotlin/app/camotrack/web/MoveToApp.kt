package app.camotrack.web

import app.camotrack.android.core.GameTracker
import app.camotrack.android.core.ProgressTransfer
import app.camotrack.android.core.pack
import kotlinx.browser.document
import kotlinx.browser.window
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.await
import kotlinx.coroutines.launch
import org.w3c.dom.HTMLElement
import org.w3c.fetch.RequestInit

/**
 * "Move to the app": this game's progress handed to Camo Track. On a phone
 * the link opens the app directly (`mw4camo://import?d=…`, see
 * ProgressTransfer); on a computer it goes to camo-track.app for a day
 * behind a QR the phone scans (/move/<code>, the overlay Worker).
 */
object MoveToApp {
    /**
     * Off until the apps that read the link are out (Android 1.0.4 and the
     * next iOS release): before then the link would open an app that ignores it.
     */
    const val ENABLED = false

    private val scope = MainScope()

    private val isPhone: Boolean
        get() = js("/iPhone|iPad|iPod|Android/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1)") as Boolean

    /** The button, where the app is offered. */
    fun HTMLElement.moveButton(t: GameTracker, cls: String = "pill move-button") {
        if (!ENABLED) return
        button(cls = cls, action = { start(t) }) {
            icon(Icon.northEast, "icon tiny")
            add("span", null, L("ct.web.move.button"))
        }
    }

    fun start(t: GameTracker) {
        Nudge.close()
        scope.launch {
            val packed = ProgressTransfer.pack(ProgressTransfer.encode(t.game.id, t.syncValues()))
            if (isPhone) openHere(packed) else showQR(packed)
        }
    }

    /** Straight into the app; if nothing took the link, the stores. */
    private fun openHere(packed: String) {
        window.location.href = "mw4camo://import?d=$packed"
        window.setTimeout({
            if (!document.asDynamic().hidden as Boolean) sheet {
                add("h2", "nudge-title", L("ct.web.move.no_app.title"))
                add("p", "nudge-body", L("ct.web.move.no_app.body"))
                storeLinks()
            }
        }, 1800)
    }

    private suspend fun showQR(packed: String) {
        val response = try {
            window.fetch("/api/transfer", RequestInit(method = "POST", body = packed)).await()
        } catch (e: Throwable) { null }
        val body: dynamic = if (response?.ok == true) response.json().await() else null
        sheet {
            if (body == null) {
                add("h2", "nudge-title", L("ct.web.move.failed"))
                return@sheet
            }
            add("h2", "nudge-title", L("ct.web.move.qr.title"))
            add("div", "move-qr") { innerHTML = body.qr as String }
            add("p", "nudge-body", L("ct.web.move.qr.body"))
            add("code", "move-code", body.code as String)
            storeLinks()
        }
    }

    private fun HTMLElement.storeLinks() = add("div", "nudge-actions") {
        add("a", "app-badge") {
            setAttribute("href", "https://apps.apple.com/app/id6775247927")
            img("/img/app-store-badge.svg", "badge-img", "Download on the App Store")
        }
        add("a", "pill", L("ct.web.app.android")) { setAttribute("href", "/android") }
    }

    private fun sheet(build: HTMLElement.() -> Unit) {
        Nudge.close()
        val scrim = el("div", "nudge-scrim") {
            setAttribute("role", "dialog")
            setAttribute("aria-modal", "true")
            add("div", "nudge") {
                addEventListener("click", { it.stopPropagation() })
                build()
                button(cls = "nudge-later", text = L("mw4.ui.done"), action = { Nudge.close() })
            }
        }
        scrim.addEventListener("click", { Nudge.close() })
        document.body?.appendChild(scrim)
    }
}
