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
    val tick = path("M9 16.17 4.83 12l-1.42 1.41L9 19 21 7l-1.41-1.41z")
    val updown = path("M12 5.83 15.17 9l1.41-1.41L12 3 7.41 7.59 8.83 9 12 5.83zm0 12.34L8.83 15l-1.41 1.41L12 21l4.59-4.59L15.17 15 12 18.17z")
    val tune = path("M3 17v2h6v-2H3zM3 5v2h10V5H3zm10 16v-2h8v-2h-8v-2h-2v6h2zM7 9v2H3v2h4v2h2V9H7zm14 4v-2H11v2h10zm-6-4h2V7h4V5h-4V3h-2v6z")
    val search = path("M15.5 14h-.79l-.28-.27A6.47 6.47 0 0 0 16 9.5 6.5 6.5 0 1 0 9.5 16c1.61 0 3.09-.59 4.23-1.57l.27.28v.79l5 4.99L20.49 19l-4.99-5zm-6 0C7.01 14 5 11.99 5 9.5S7.01 5 9.5 5 14 7.01 14 9.5 11.99 14 9.5 14z")
    val expand = path("M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm0 13.5L7.5 11l1.42-1.41L12 12.67l3.08-3.08L16.5 11 12 15.5z")
    val pinOutline = path("M14 4v5c0 1.12.37 2.16 1 3H9c.65-.86 1-1.9 1-3V4h4m3-2H7c-.55 0-1 .45-1 1s.45 1 1 1h1v5c0 1.66-1.34 3-3 3v2h5.97v7l1 1 1-1v-7H19v-2c-1.66 0-3-1.34-3-3V4h1c.55 0 1-.45 1-1s-.45-1-1-1z")
    val diamond = path("M12 2 3 9l9 13 9-13-9-7z")
    val northEast = path("M9 5v2h6.59L4 18.59 5.41 20 17 8.41V15h2V5z")
    val crown = path("M9.68 13.69 12 11.93l2.31 1.76-.88-2.85L15.75 9h-2.84L12 6.19 11.09 9H8.25l2.31 1.84-.88 2.85zM20 10c0-4.42-3.58-8-8-8s-8 3.58-8 8c0 2.03.76 3.87 2 5.28V23l6-2 6 2v-7.72A7.96 7.96 0 0 0 20 10zm-8-6c3.31 0 6 2.69 6 6s-2.69 6-6 6-6-2.69-6-6 2.69-6 6-6z")
    val mail = path("M22 6c0-1.1-.9-2-2-2H4c-1.1 0-2 .9-2 2v12c0 1.1.9 2 2 2h16c1.1 0 2-.9 2-2V6zm-2 0-8 5-8-5h16zm0 12H4V8l8 5 8-5v10z")
    val verified = path("M23 12l-2.44-2.79.34-3.69-3.61-.82-1.89-3.2L12 2.96 8.6 1.5 6.71 4.69 3.1 5.5l.34 3.7L1 12l2.44 2.79-.34 3.7 3.61.82L8.6 22.5l3.4-1.47 3.4 1.46 1.89-3.19 3.61-.82-.34-3.69L23 12zm-12.91 4.72-3.8-3.81 1.48-1.48 2.32 2.33 5.85-5.87 1.48 1.48-7.33 7.35z")
    val undo = path("M12.5 8c-2.65 0-5.05.99-6.9 2.6L2 7v9h9l-3.62-3.62A7.98 7.98 0 0 1 20.36 16l2.37-.78A10.5 10.5 0 0 0 12.5 8z")
}

fun HTMLElement.icon(svg: String, cls: String = "icon"): HTMLElement = add("span", cls) { innerHTML = svg }
