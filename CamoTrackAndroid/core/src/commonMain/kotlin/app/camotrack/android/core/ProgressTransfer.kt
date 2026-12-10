package app.camotrack.android.core

import kotlinx.serialization.Serializable

/**
 * Moving one game's progress from the web tracker into an app: the web packs
 * [GameTracker.syncValues] into a link (`mw4camo://import?d=…`), and the app
 * merges it into its own so nothing on either side is lost.
 *
 * The link's `d` is this JSON, deflated (raw, no zlib header) and written as
 * URL-safe Base64 without padding. Must match iOS's ProgressTransfer.swift.
 */
object ProgressTransfer {
    /** Raise when the layout changes in a way an older app would misread. */
    const val VERSION = 1

    @Serializable
    data class Payload(val v: Int = VERSION, val game: String, val values: Map<String, Int>)

    fun encode(game: String, values: Map<String, Int>): String =
        CamoJson.encodeToString(Payload.serializer(), Payload(VERSION, game, values))

    /** The payload, or null for anything unreadable or from a newer format. */
    fun decode(json: String): Payload? =
        runCatching { CamoJson.decodeFromString(Payload.serializer(), json) }.getOrNull()?.takeIf { it.v in 1..VERSION }

    /**
     * Both sides kept: each count and tick at its higher value, and each
     * weapon's level and Prestige taken together from whichever is further
     * on (Prestige first), so a P1 level 5 isn't mixed with a P0 level 40.
     */
    fun merged(local: Map<String, Int>, incoming: Map<String, Int>): Map<String, Int> {
        val out = HashMap(local)
        for ((key, value) in incoming) {
            if (key.startsWith("l|") || key.startsWith("p|")) continue
            out[key] = maxOf(out[key] ?: 0, value)
        }
        val weapons = (local.keys + incoming.keys).filter { it.startsWith("l|") || it.startsWith("p|") }.map { it.substring(2) }.toSet()
        for (id in weapons) {
            val mine = (local["p|$id"] ?: 0) to (local["l|$id"] ?: 0)
            val theirs = (incoming["p|$id"] ?: 0) to (incoming["l|$id"] ?: 0)
            val (prestige, level) = if (theirs.first > mine.first || (theirs.first == mine.first && theirs.second > mine.second)) theirs else mine
            if (prestige > 0) out["p|$id"] = prestige else out.remove("p|$id")
            if (level > 0) out["l|$id"] = level else out.remove("l|$id")
        }
        return out
    }

    /** Whether [incoming] would change anything in [local]. */
    fun addsAnything(local: Map<String, Int>, incoming: Map<String, Int>): Boolean = merged(local, incoming) != local
}
