package app.camotrack.android.core

/**
 * The order and visibility of the Stats and Mastery tabs' sections
 * (Premium), one layout for every game (iOS TabLayout): a section a game
 * hasn't got (Global Mastery in Black Ops) just isn't listed or drawn.
 * Sections are named by id ("overall", "mastery.dmz"), the same ids and keys
 * as on iPhone; until the player moves one, the tab's own default order stands.
 */
class TabLayout(order: String, hidden: String) {
    enum class Tab(val raw: String) { STATS("stats"), MASTERY("mastery") }

    val order: List<String> = order.split(",").filter { it.isNotEmpty() }
    val hidden: Set<String> = hidden.split(",").filter { it.isNotEmpty() }.toSet()

    /**
     * [ids] (the tab's sections now, in its default order) in the saved
     * order: one not placed yet goes after the section it follows by default.
     */
    fun arranged(ids: List<String>): List<String> {
        val full = order.filter { it in ids }.distinct().toMutableList()
        ids.forEachIndexed { index, id ->
            if (id in full) return@forEachIndexed
            val before = ids.subList(0, index).lastOrNull { it in full }
            full.add(before?.let { full.indexOf(it) + 1 } ?: 0, id)
        }
        return full
    }

    /** What draws, in order. Premium only: without it, the defaults. */
    fun visible(ids: List<String>, premium: Boolean): List<String> =
        if (!premium) ids else arranged(ids).filter { it !in hidden }

    /**
     * The saved order after moving the section at [index] of [shown] (the
     * arranged sections) by [by]; sections this game hasn't got keep their place.
     */
    fun moved(shown: List<String>, index: Int, by: Int): String {
        val ids = shown.toMutableList()
        val to = (index + by).coerceIn(0, ids.size - 1)
        ids.add(to, ids.removeAt(index))
        order.forEachIndexed { at, id -> if (id !in ids) ids.add(minOf(at, ids.size), id) }
        return ids.joinToString(",")
    }

    /** The saved hidden set after switching [id]; null when that would leave the tab empty. */
    fun toggled(shown: List<String>, id: String, show: Boolean): String? {
        val set = hidden.toMutableSet()
        if (show) set.remove(id) else set.add(id)
        // Always something on the tab
        if (shown.all { it in set }) return null
        return set.sorted().joinToString(",")
    }

    companion object {
        fun orderKey(tab: Tab) = "ct_layout_${tab.raw}_order"
        fun hiddenKey(tab: Tab) = "ct_layout_${tab.raw}_hidden"
    }
}
