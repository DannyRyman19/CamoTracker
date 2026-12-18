package app.camotrack.android.ui.screens

import app.camotrack.android.core.GameTracker
import app.camotrack.android.core.MasteryKind
import app.camotrack.android.core.WeaponCategory
import app.camotrack.android.i18n.L
import app.camotrack.android.ui.CamoGold
import app.camotrack.android.ui.PlatinumColors
import app.camotrack.android.ui.Stat
import app.camotrack.android.ui.colors
import app.camotrack.android.ui.name
import app.camotrack.android.ui.tint

/**
 * What a mode-wide step still waits for ("Needs 33 Platinum"), null once
 * it's open (iOS's CategoryStats.Locks).
 */
class Locks(private val t: GameTracker, private val mode: String) {
    private val track = t.completionist(mode)

    val harmonic: String?
        get() {
            if (track.steps.size < 3) return null
            val gate = t.completionistModeGateProgress(mode, 2)
            if (gate.done >= gate.total) return null
            return needs(gate.total, track.steps[1].name)
        }

    val final: String?
        get() {
            val needed = t.harmonicBreaksNeeded(mode)
            val have = t.harmonicBreakCount(mode)
            if (needed <= 0 || have >= needed) return null
            return needs(needed, track.last.name)
        }

    fun mastery(tier: Int): String? {
        if (t.masteryKind(mode, tier) != MasteryKind.MODE || t.isModeMasteryAvailable(mode, tier)) return null
        if (tier == 1) return needs(t.weaponCount(mode), t.lastCompletionist(mode).name)
        return L("ct.lock.needs_camo", t.masteryCamos(mode)[tier - 2].name)
    }

    companion object {
        fun needs(count: Int, camo: String) = L("ct.lock.needs", count, camo)
    }
}

/** A weapon class's Gold, Platinum, Harmonic Break and final-camo rings. */
fun categoryStats(t: GameTracker, category: WeaponCategory, mode: String): List<Stat> {
    val count = category.weapons.size
    fun fraction(n: Int) = if (count > 0) n.toDouble() / count else 0.0
    val track = t.completionist(mode)
    val locks = Locks(t, mode)
    val gold = t.goldWeaponCount(category, mode)
    val final = track.final
    val finalCount = t.categoryFinalCount(category, mode)
    val stats = mutableListOf(
        Stat("$gold/$count", track.first.name, if (count > 0 && gold == count) track.first.colors else null,
            t.weaponCategoryProgressFraction(category, mode), CamoGold),
    )
    // Platinum, then Harmonic Break (a two-step game has just the one)
    for (step in 1 until track.steps.size) {
        val camo = track.steps[step]
        val has = t.categoryCompletionistCount(category, mode, step)
        val hint = if (step == 1) (if (has == 0 && gold < count) Locks.needs(count, track.first.name) else null)
        else (if (has == 0) locks.harmonic else null)
        stats += Stat("$has/$count", camo.name, if (count > 0 && has == count) camo.colors else null,
            fraction(has), camo.tint, camo.colors, lockedHint = hint)
    }
    if (t.finalEnabled(mode)) {
        stats += Stat("$finalCount/$count", final.name, if (count > 0 && finalCount == count) final.colors else null,
            fraction(finalCount), final.tint, final.colors, lockedHint = if (finalCount == 0) locks.final else null)
    }
    return stats
}

/**
 * The summary's column to open on once it scrolls (past the final camo, with
 * Mastery): the Mastery camo being worked on, or 100%+ once all three are in.
 * Null while the row still fits as it is (iOS summaryFocus).
 */
fun summaryFocus(t: GameTracker, mode: String): Int? {
    if (!t.game.hasAccountMastery) return null
    val total = t.launchRoster(mode)
    val hasFinal = t.finalEnabled(mode)
    if (hasFinal && !(total > 0 && t.launchProgress(t.finalCamoCount(mode), mode).done >= total)) return null
    val tier = (1..3).firstOrNull { !t.isMasteryAchieved(mode, it) } ?: 4
    // Gold and the steps after it, the final camo, then the tiers
    return t.completionist(mode).steps.size + (if (hasFinal) 1 else 0) + tier - 1
}

/** The home tab's summary: Gold, Platinum, Harmonic Break, then the final camo or the Mastery tier, then 100%+. */
fun summaryStats(t: GameTracker, mode: String): List<Stat> {
    val total = t.launchRoster(mode)
    fun capped(n: Int) = t.launchProgress(n, mode).done
    fun fraction(done: Int, of: Int) = if (of > 0) done.toDouble() / of else 0.0
    val track = t.completionist(mode)
    val completeCount = capped(t.totalGoldWeaponCount(mode))
    val harmonicCount = capped(t.harmonicBreakCount(mode))
    val final = track.final
    val finalCount = capped(t.finalCamoCount(mode))
    val locks = Locks(t, mode)
    val gold = track.first
    val stats = mutableListOf(
        Stat("$completeCount/$total", gold.name, if (total > 0 && completeCount == total) gold.colors else null,
            fraction(completeCount, total), CamoGold),
    )
    for (step in 1 until track.steps.size) {
        val camo = track.steps[step]
        val count = capped(t.completionistCount(mode, step))
        stats += Stat("$count/$total", camo.name, if (total > 0 && count == total) camo.colors else null,
            fraction(count, total), camo.tint, camo.colors, lockedHint = if (step == 2 && count == 0) locks.harmonic else null)
    }
    val hasFinal = t.finalEnabled(mode)
    val divergenceDone = !hasFinal || (total > 0 && finalCount >= total)
    val hasMastery = t.game.hasAccountMastery
    if (divergenceDone) {
        if (hasMastery) {
            // The whole ladder, scrolled to the Mastery camo being worked on
            // (see [summaryFocus]): Divergence stays, then each Mastery camo (iOS)
            if (hasFinal) {
                stats += Stat("$finalCount/$total", final.name, final.colors, fraction(finalCount, total), final.tint, final.colors)
            }
            t.masteryCamos(mode).take(3).forEachIndexed { index, camo ->
                val each = index + 1
                val progress = t.masteryProgress(mode, each)
                val done = t.isMasteryAchieved(mode, each)
                stats += Stat("${if (done) maxOf(progress.total, progress.done) else progress.done}/${progress.total}", camo.name,
                    if (done) camo.colors else null,
                    if (done) 1.0 else fraction(progress.done, progress.total), camo.tint, camo.colors,
                    lockedHint = if (!done && progress.done == 0) locks.mastery(each) else null)
            }
        }
    } else {
        stats += Stat("$finalCount/$total", final.name, null, fraction(finalCount, total), final.tint, final.colors,
            lockedHint = if (finalCount == 0) locks.final else null)
    }
    val showsHundred = if (hasMastery) t.isMasteryAchieved(mode, 3) else (if (hasFinal) finalCount else harmonicCount) >= total
    if (showsHundred) {
        val full = t.fullRosterFinalProgress(mode)
        stats += Stat("${full.done}/${full.total}", L("mw4.ui.stats.100_plus"), if (t.is100PlusAchieved(mode)) PlatinumColors else null,
            fraction(full.done, full.total), PlatinumColors[0], PlatinumColors)
    }
    return stats
}
