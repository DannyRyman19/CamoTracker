package app.camotrack.web

import app.camotrack.android.core.HexColor
import kotlinx.browser.document
import org.w3c.dom.HTMLElement
import org.w3c.dom.HTMLImageElement

/** A new element: `el("div", "row") { … }`. */
fun el(tag: String, cls: String? = null, text: String? = null, build: HTMLElement.() -> Unit = {}): HTMLElement {
    val e = document.createElement(tag) as HTMLElement
    if (cls != null) e.className = cls
    if (text != null) e.textContent = text
    e.build()
    return e
}

/** Appends a new child and returns it. */
fun HTMLElement.add(tag: String, cls: String? = null, text: String? = null, build: HTMLElement.() -> Unit = {}): HTMLElement =
    el(tag, cls, text, build).also { appendChild(it) }

fun HTMLElement.onClick(action: () -> Unit) {
    addEventListener("click", { event -> event.stopPropagation(); action() })
}

/** A clickable element that reads as a button to keyboards and screen readers. */
fun HTMLElement.button(tag: String = "button", cls: String? = null, text: String? = null, label: String? = null,
                       enabled: Boolean = true, action: () -> Unit, build: HTMLElement.() -> Unit = {}): HTMLElement =
    add(tag, cls, text) {
        if (tag == "button") setAttribute("type", "button")
        if (label != null) setAttribute("aria-label", label)
        if (!enabled) setAttribute("disabled", "") else onClick(action)
        build()
    }

fun HTMLElement.img(src: String?, cls: String, alt: String = ""): HTMLElement? {
    if (src.isNullOrBlank()) return null
    return add("img", cls) {
        this as HTMLImageElement
        this.src = src
        this.alt = alt
        setAttribute("loading", "lazy")
        setAttribute("decoding", "async")
    }
}

fun HTMLElement.style(name: String, value: String) = style.setProperty(name, value)

fun css(color: Int): String = HexColor.toHex(color)

/** A gradient from camo colours, for names and swatches. */
fun gradient(colors: List<Int>): String = when (colors.size) {
    0 -> "currentColor"
    1 -> css(colors[0])
    else -> "linear-gradient(90deg, " + colors.joinToString(", ") { css(it) } + ")"
}

/** A thin bar filled to [fraction] in [color]. */
fun HTMLElement.bar(fraction: Double, color: String, cls: String = "bar"): HTMLElement = add("div", cls) {
    add("div", "fill") {
        style("width", "${(fraction.coerceIn(0.0, 1.0) * 100)}%")
        style("background", color)
    }
}

fun percent(fraction: Double): String = "${kotlin.math.floor(fraction.coerceIn(0.0, 1.0) * 100).toInt()}%"

/** Inline SVG icons (Material shapes), sized by CSS. */
object Icon {
    private fun path(d: String) = """<svg viewBox="0 0 24 24" aria-hidden="true"><path d="$d"/></svg>"""
    val check = path("M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20zm-2 15-5-5 1.41-1.41L10 14.17l7.59-7.59L19 8l-9 9z")
    val circle = """<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9" fill="none" stroke="currentColor" stroke-width="2"/></svg>"""
    val lock = path("M18 8h-1V6A5 5 0 0 0 7 6v2H6a2 2 0 0 0-2 2v10a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V10a2 2 0 0 0-2-2zM9 6a3 3 0 0 1 6 0v2H9V6zm3 11a2 2 0 1 1 0-4 2 2 0 0 1 0 4z")
    val plus = path("M19 13h-6v6h-2v-6H5v-2h6V5h2v6h6v2z")
    val minus = path("M19 13H5v-2h14v2z")
    val back = path("M15.41 7.41 14 6l-6 6 6 6 1.41-1.41L10.83 12z")
    val chevron = path("M10 6 8.59 7.41 13.17 12l-4.58 4.59L10 18l6-6z")
    val down = path("M16.59 8.59 12 13.17 7.41 8.59 6 10l6 6 6-6z")
    val pin = path("M16 12V4h1V2H7v2h1v8l-2 2v2h5.2v6h1.6v-6H18v-2l-2-2z")
    val up = path("M6 17.59 7.41 19 12 14.42 16.59 19 18 17.59l-6-6zM6 11l1.41 1.41L12 7.83l4.59 4.58L18 11l-6-6z")
    val undo = path("M12.5 8c-2.65 0-5.05.99-6.9 2.6L2 7v9h9l-3.62-3.62A7.98 7.98 0 0 1 20.36 16l2.37-.78A10.5 10.5 0 0 0 12.5 8z")
}

fun HTMLElement.icon(svg: String, cls: String = "icon"): HTMLElement = add("span", cls) { innerHTML = svg }
