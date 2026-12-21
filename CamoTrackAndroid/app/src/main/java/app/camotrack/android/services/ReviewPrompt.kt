package app.camotrack.android.services

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import app.camotrack.android.BuildConfig
import app.camotrack.android.core.KeyValueStore
import com.google.android.play.core.review.ReviewManagerFactory

/**
 * Asks for a Play rating at a genuine high point, as iOS's ReviewPrompt does:
 * once a real number of weapons have had their camo list finished (5, 20,
 * 50), read from the real count so an import, a correction or a reset all
 * behave. Play itself caps how often the sheet really shows.
 *
 * The milestone is only stamped once the sheet has been handed to Play, so
 * one held back (another screen in front) is retried on the next weapon.
 */
object ReviewPrompt {
    private const val KEY = "reviewMilestoneReached"
    private val milestones = listOf(5, 20, 50)

    private fun reached(weapons: Int): Int? = milestones.lastOrNull { it <= weapons }

    fun shouldAsk(weaponsComplete: Int, store: KeyValueStore): Boolean {
        val milestone = reached(weaponsComplete) ?: return false
        return milestone > (store.getInt(KEY) ?: 0)
    }

    /**
     * Hands Play the rating sheet and stamps the milestone. A debug build
     * stamps nothing (Play shows no sheet to a sideloaded build, the way
     * TestFlight shows none on iOS), so testing never spends a milestone.
     */
    fun ask(activity: Activity, weaponsComplete: Int, store: KeyValueStore) {
        val milestone = reached(weaponsComplete) ?: return
        val manager = ReviewManagerFactory.create(activity)
        manager.requestReviewFlow().addOnCompleteListener { request ->
            android.util.Log.d("CamoReview", "asked at $weaponsComplete guns (milestone $milestone): ${if (request.isSuccessful) "sheet handed to Play" else "Play unavailable"}")
            if (!request.isSuccessful || activity.isFinishing) return@addOnCompleteListener
            manager.launchReviewFlow(activity, request.result)
            if (!BuildConfig.DEBUG) store.putInt(KEY, milestone)
        }
    }

    /** Customise's Rate row: the Play listing, in the Play Store app if there is one. */
    fun openListing(context: Context) {
        val pkg = context.packageName
        try {
            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$pkg")).setPackage("com.android.vending"))
        } catch (_: ActivityNotFoundException) {
            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$pkg")))
        }
    }

    fun debugReset(store: KeyValueStore) = store.remove(KEY)
}
