package app.camotrack.web

import kotlinx.browser.window
import kotlinx.coroutines.await
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/**
 * The apps' own text (strings/<lang>.json plus strings/android/<lang>.json,
 * the files the Android app bundles), keyed as on iPhone. A key missing in a
 * language falls back to English, then to the key.
 */
object Strings {
    val supported = listOf(
        "en" to "English", "de" to "Deutsch", "es" to "Español", "fr" to "Français",
        "it" to "Italiano", "nl" to "Nederlands", "pt" to "Português",
    )
    /** The same setting as the apps' Customise > Language. */
    const val KEY = "mw4_language"

    @Serializable
    private data class Table(val strings: Map<String, String> = emptyMap(), val plurals: Map<String, Plural> = emptyMap())

    @Serializable
    private data class Plural(val format: String, val forms: Map<String, String>)

    private val json = Json { ignoreUnknownKeys = true }
    private val tables = mutableMapOf<String, Table>()

    var language: String = "en"
        private set

    /** Picks the language (the saved choice, else the browser's) and loads it and English. */
    suspend fun load(picked: String?) {
        val browser = window.navigator.language.substringBefore('-')
        language = listOf(picked, browser).firstOrNull { code -> supported.any { it.first == code } } ?: "en"
        for (lang in setOf("en", language)) {
            val main = read("strings/$lang.json")
            val extra = read("strings/android/$lang.json")
            val web = read("strings/web/$lang.json")
            tables[lang] = Table(main.strings + extra.strings + web.strings, main.plurals + extra.plurals + web.plurals)
        }
    }

    private suspend fun read(path: String): Table = try {
        val response = window.fetch(path).await()
        if (response.ok) json.decodeFromString<Table>(response.text().await()) else Table()
    } catch (e: Throwable) {
        Table()
    }

    fun raw(key: String): String = tables[language]?.strings?.get(key) ?: tables["en"]?.strings?.get(key) ?: key

    fun get(key: String, vararg args: Any?): String {
        val text = raw(key)
        return if (args.isEmpty()) text else format(text, args)
    }

    fun plural(key: String, count: Int, vararg args: Any?): String {
        val p = tables[language]?.plurals?.get(key) ?: tables["en"]?.plurals?.get(key) ?: return get(key, count, *args)
        val form = p.forms[category(count)] ?: p.forms["other"] ?: return key
        return format(form, arrayOf(count, *args))
    }

    private fun category(count: Int): String = when {
        language == "fr" && (count == 0 || count == 1) -> "one"
        count == 1 -> "one"
        else -> "other"
    }

    private val SPEC = Regex("%(?:(\\d+)\\$)?([sd@%])")

    /** Java's format for the specifiers the strings use: %s, %d, %1$s, %%. */
    fun format(text: String, args: Array<out Any?>): String {
        var next = 0
        return SPEC.replace(text) { m ->
            if (m.groupValues[2] == "%") return@replace "%"
            val index = m.groupValues[1].toIntOrNull()?.minus(1) ?: next++
            args.getOrNull(index)?.toString() ?: ""
        }
    }
}

fun L(key: String, vararg args: Any?): String = Strings.get(key, *args)
