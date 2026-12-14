package app.camotrack.android.services

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.core.graphics.drawable.toBitmap
import app.camotrack.android.AppState
import app.camotrack.android.MainActivity
import app.camotrack.android.R
import app.camotrack.android.core.GameTracker
import app.camotrack.android.core.KeyValueStore
import app.camotrack.android.core.MasteryKind
import app.camotrack.android.i18n.L
import app.camotrack.android.ui.camoLockedReason
import app.camotrack.android.ui.completionistLockedReason
import app.camotrack.android.ui.levelGateText
import app.camotrack.android.widgets.WidgetSnapshot
import coil.imageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Challenges on the lock screen (iOS LockScreenChallenges, the Live
 * Activity): an ongoing notification for the weapon being ground, with the
 * challenge it's on, its count as a progress bar, the next ones, and a Done
 * button that ticks it off. Android 16 promotes it to a Live Update (a chip
 * in the status bar, top of the lock screen); before that it's a plain
 * ongoing notification. Premium, off until switched on in Customise, and
 * taken down if Premium lapses. The same settings and the same choice of
 * weapon as the iPhone's.
 */
object LockScreen {
    /** What it follows. */
    enum class Source(val id: String) {
        /** The pins in turn, then on through that class. */
        PINNED("pinned"),
        /** The last weapon opened, then on through its class. */
        LAST_VIEWED("lastViewed"),
        /** Whichever weapon is nearest its next camo. */
        CLOSEST("closest"),
        /** Through a class in the app's order, from the pin (or the last opened). */
        BY_CLASS("byClass"),
        /** No weapon: the mode's Mastery camos. */
        MASTERY("mastery");
        val title: String get() = L("ct.live.source.$id")
    }

    /** When a weapon reaches the goal: a "done" card first, or straight on. */
    enum class Switching(val id: String) {
        CARD("card"), IMMEDIATELY("immediately");
        val title: String get() = L("ct.live.switch.$id")
    }

    /** Where the mode's Mastery camo shows beside a weapon. */
    enum class MasteryPlace(val id: String) {
        HEADER("header"), ROWS("rows"), OFF("off");
        val title: String get() = L("ct.live.mastery.$id")
    }

    /** The goal: [CAMOS_GOAL] for a weapon's own camos, else a Completionist step (0 Gold...); past the last is everything. */
    const val CAMOS_GOAL = -1
    const val EVERYTHING_GOAL = 99

    data class Challenge(
        /** The camo it earns ("Military 3", "Gold"). */
        val name: String,
        /** What to do, or "" for a tick. */
        val detail: String,
        val done: Int,
        val total: Int,
        val image: String? = null,
        /** What Done marks: "camo:<itemId>", "comp:<step>" or "mastery:<tier>"; "" for none. */
        val key: String = "",
        /** Not open yet: [detail] says why, and no Done. */
        val locked: Boolean = false,
    )

    data class State(
        val weaponId: Int,
        val weaponName: String,
        val category: String,
        val modeName: String,
        val mode: String,
        val accent: Int,
        val camosDone: Int,
        val camosTotal: Int,
        val weaponImage: String?,
        /** The one it's on first, then up to two after it. Empty once the weapon has everything. */
        val challenges: List<Challenge>,
        val link: String,
        /** The weapon reached the goal: a card held until Next or the app opens. */
        val finished: Boolean = false,
        val finishedLabel: String = "",
        val nextName: String = "",
        /** The mode's Mastery camo it's on, beside the weapon's name. */
        val mastery: Challenge? = null,
    ) {
        val isMastery: Boolean get() = weaponId < 0
        companion object { const val MASTERY_WEAPON_ID = -1 }
    }

    private const val CHANNEL = "challenges"
    private const val NOTIFICATION_ID = 7301
    private const val ACTION_DONE = "app.camotrack.android.LOCKSCREEN_DONE"
    private const val ACTION_NEXT = "app.camotrack.android.LOCKSCREEN_NEXT"

    // The iPhone app's keys
    private const val ON = "ct_live_on"
    private const val SOURCE = "ct_live_source"
    private const val SWITCHING = "ct_live_switch"
    private const val GOAL = "ct_live_goal"
    private const val MASTERY = "ct_live_mastery"
    private const val SEEN = "ct_live_finished_seen"
    private fun lastWeaponKey(game: String) = "ct_last_weapon_$game"
    private fun lastModeKey(game: String) = "ct_last_weapon_mode_$game"
    private fun shownKey(game: String) = "ct_live_shown_$game"

    private lateinit var app: Context
    private lateinit var store: KeyValueStore
    private var pending: Job? = null
    private val pictures = HashMap<String, Bitmap>()

    var isOn by mutableStateOf(false); private set
    var source by mutableStateOf(Source.PINNED); private set
    var switching by mutableStateOf(Switching.CARD); private set
    var goal by mutableIntStateOf(EVERYTHING_GOAL); private set
    var masteryPlace by mutableStateOf(MasteryPlace.HEADER); private set

    fun start(context: Context, store: KeyValueStore) {
        app = context.applicationContext
        this.store = store
        isOn = store.getBoolean(ON, false)
        source = Source.entries.firstOrNull { it.id == store.getString(SOURCE) } ?: Source.PINNED
        switching = Switching.entries.firstOrNull { it.id == store.getString(SWITCHING) } ?: Switching.CARD
        goal = store.getInt(GOAL) ?: EVERYTHING_GOAL
        masteryPlace = MasteryPlace.entries.firstOrNull { it.id == store.getString(MASTERY) } ?: MasteryPlace.HEADER
        // Default importance, not low: Android files low ones under "Silent",
        // which the lock screen hides unless the player says otherwise. No
        // sound or buzz, so it never makes a noise.
        val channel = NotificationChannel(CHANNEL, L("ct.live.title"), NotificationManager.IMPORTANCE_DEFAULT).apply {
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
        }
        app.getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }

    fun switchOn(on: Boolean) {
        isOn = on
        store.putBoolean(ON, on)
        if (on) refresh(immediately = true) else end()
    }

    fun pickSource(value: Source) { source = value; store.putString(SOURCE, value.id); settingsChanged() }
    fun pickSwitching(value: Switching) { switching = value; store.putString(SWITCHING, value.id); settingsChanged() }
    fun pickGoal(value: Int) { goal = value; store.putInt(GOAL, value); settingsChanged() }
    fun pickMastery(value: MasteryPlace) { masteryPlace = value; store.putString(MASTERY, value.id); settingsChanged() }

    /** A different setting: no card held over from the old one. */
    private fun settingsChanged() {
        finishedSeen = true
        refresh(immediately = true)
    }

    /** The app is open again: a finished card has been seen, so move on. */
    fun appOpened() {
        if (!::store.isInitialized) return
        finishedSeen = true
        refresh()
    }

    internal var finishedSeen: Boolean
        get() = store.getBoolean(SEEN, false)
        set(value) = store.putBoolean(SEEN, value)

    /** Whether Android will show it: notifications allowed, and this channel not switched off. */
    val allowed: Boolean
        get() {
            if (!::app.isInitialized) return false
            if (Build.VERSION.SDK_INT >= 33 &&
                ContextCompat.checkSelfPermission(app, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return false
            val manager = app.getSystemService(NotificationManager::class.java)
            return manager.areNotificationsEnabled() &&
                manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
        }

    // MARK: The weapon on show

    fun viewed(weaponId: Int, mode: String, game: String) {
        store.putInt(lastWeaponKey(game), weaponId)
        store.putString(lastModeKey(game), mode)
        // Opening another weapon is a clear pick: no card holds it back
        if (isOn && source == Source.LAST_VIEWED) {
            finishedSeen = true
            refresh()
        }
    }

    /** The app switched modes: the last weapon opened is followed in the new one. */
    fun modeSwitched(mode: String, game: String) {
        if (!::store.isInitialized || store.getInt(lastWeaponKey(game)) == null || store.getString(lastModeKey(game)) == mode) return
        store.putString(lastModeKey(game), mode)
        refresh(immediately = true)
    }

    fun lastViewed(game: String): Pair<Int, String>? =
        store.getInt(lastWeaponKey(game))?.let { it to (store.getString(lastModeKey(game)) ?: "") }

    /** The last weapon shown with something left to do, for the finished card. */
    fun shown(game: String): Pair<Int, String>? {
        val parts = store.getString(shownKey(game))?.split("|", limit = 2) ?: return null
        val id = parts.getOrNull(1)?.toIntOrNull() ?: return null
        return id to parts[0]
    }

    // MARK: Showing it

    /** Brings the notification in line with the app, after a short settle so several taps are one update. */
    fun refresh(immediately: Boolean = false) {
        if (!::app.isInitialized) return
        pending?.cancel()
        if (!isOn) return
        pending = AppState.scope.launch {
            if (!immediately) delay(800)
            sync()
        }
    }

    private suspend fun sync() {
        if (!isOn || !Premium.isPremium || !allowed) { cancel(); return }
        val t = AppState.tracker
        // Nothing to follow (no pin, nothing opened yet): nothing shown
        val state = runCatching { t.lockScreenState(this) }.getOrNull() ?: run { cancel(); return }
        if (!state.finished && !state.isMastery) {
            store.putString(shownKey(t.game.id), "${state.mode}|${state.weaponId}")
            finishedSeen = false
        }
        // The gun whole on a square (the system crops the large icon square),
        // the camo it's on riding the bar, the next one at the bar's end
        val picture = state.weaponImage?.let { picture(it, if (state.isMastery) Shape.SWATCH else Shape.WEAPON) }
        val swatches = state.challenges.take(2).map { c -> c.image?.let { picture(it, Shape.SWATCH) } }
        post(state, t.game.id, picture, swatches.getOrNull(0), swatches.getOrNull(1))
    }

    fun end() {
        pending?.cancel()
        cancel()
    }

    private fun cancel() {
        if (::app.isInitialized) app.getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID)
    }

    private enum class Shape { WEAPON, SWATCH }

    /**
     * A picture made for its place: a gun centred whole on a clear square
     * (sharp, and nothing cut off when the system crops it square), or a
     * camo swatch cut to a circle for the bar.
     */
    private suspend fun picture(url: String, shape: Shape): Bitmap? {
        val key = "$shape|$url"
        pictures[key]?.let { return it }
        val side = if (shape == Shape.WEAPON) 512 else 128
        val request = ImageRequest.Builder(app).data(url).allowHardware(false).size(side).build()
        val source = withContext(Dispatchers.IO) {
            (app.imageLoader.execute(request) as? SuccessResult)?.drawable?.toBitmap()
        } ?: return null
        val out = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(out)
        val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG or android.graphics.Paint.FILTER_BITMAP_FLAG)
        when (shape) {
            Shape.WEAPON -> {
                // A little margin all round, the gun scaled to fit
                val room = side * 0.92f
                val scale = minOf(room / source.width, room / source.height)
                val w = source.width * scale
                val h = source.height * scale
                canvas.drawBitmap(source, null, android.graphics.RectF((side - w) / 2, (side - h) / 2, (side + w) / 2, (side + h) / 2), paint)
            }
            Shape.SWATCH -> {
                // Fill the circle, cropping the swatch's middle
                canvas.drawCircle(side / 2f, side / 2f, side / 2f, paint)
                paint.xfermode = android.graphics.PorterDuffXfermode(android.graphics.PorterDuff.Mode.SRC_IN)
                val scale = maxOf(side.toFloat() / source.width, side.toFloat() / source.height)
                val w = source.width * scale
                val h = source.height * scale
                canvas.drawBitmap(source, null, android.graphics.RectF((side - w) / 2, (side - h) / 2, (side + w) / 2, (side + h) / 2), paint)
            }
        }
        if (pictures.size > 40) pictures.clear()
        pictures[key] = out
        return out
    }

    private fun post(state: State, game: String, picture: Bitmap?, swatch: Bitmap?, nextSwatch: Bitmap?) {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(app, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val open = Intent(app, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            data = Uri.parse(state.link)
        }
        val tap = PendingIntent.getActivity(app, NOTIFICATION_ID, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val first = state.challenges.firstOrNull()

        // Collapsed, Android shows only the title (and the bar): so the title
        // is the challenge with its count, the weapon goes in the header
        val title = when {
            state.finished -> state.finishedLabel
            first == null -> L("widget.live.done")
            else -> (if (first.locked) "🔒 " else "") + first.name + if (first.total > 1) " ${first.done}/${first.total}" else ""
        }
        val line = when {
            state.finished -> if (state.nextName.isNotEmpty()) L("ct.lock.next_is", state.nextName) else ""
            else -> first?.detail ?: ""
        }
        // The next ones, then the mode's Mastery when it goes beside the weapon
        val rest = state.challenges.drop(1).map { it.line() } + listOfNotNull(state.mastery?.line())
        // The header: short enough not to be cut off
        val sub = if (state.isMastery) "${state.camosDone}/${state.camosTotal}"
            else "${state.weaponName} · ${state.camosDone}/${state.camosTotal} ${L("mw4.ui.section.camos")}"

        val builder = Notification.Builder(app, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(state.accent)
            .setContentTitle(title)
            .setContentText(line)
            .setSubText(sub)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setContentIntent(tap)
            // Android 16: a Live Update, at the top of the lock screen with a chip in the status bar
            .addExtras(android.os.Bundle().apply { putBoolean("android.requestPromotedOngoing", true) })
        picture?.let { builder.setLargeIcon(it) }

        val counting = first != null && !state.finished && first.total > 1
        if (Build.VERSION.SDK_INT >= 36) {
            if (counting) builder.setShortCriticalText("${first!!.done}/${first.total}")
            if (counting) {
                val style = Notification.ProgressStyle()
                    .setProgressSegments(listOf(Notification.ProgressStyle.Segment(first!!.total).setColor(state.accent)))
                    .setProgress(first.done)
                swatch?.let { style.setProgressTrackerIcon(android.graphics.drawable.Icon.createWithBitmap(it)) }
                nextSwatch?.let { style.setProgressEndIcon(android.graphics.drawable.Icon.createWithBitmap(it)) }
                builder.setStyle(style)
            } else {
                builder.setStyle(Notification.BigTextStyle().bigText((listOf(line) + rest).filter { it.isNotEmpty() }.joinToString("\n")))
            }
        } else {
            builder.setStyle(Notification.BigTextStyle().bigText((listOf(line) + rest).filter { it.isNotEmpty() }.joinToString("\n")))
            if (counting) builder.setProgress(first!!.total, first.done, false)
        }

        if (state.finished) {
            builder.addAction(Notification.Action.Builder(null, L("widget.live.next_button"),
                broadcast(Intent(ACTION_NEXT).putExtra("game", game), 1)).build())
        } else if (first != null && first.key.isNotEmpty() && !first.locked) {
            val done = Intent(ACTION_DONE).putExtra("game", game).putExtra("weaponId", state.weaponId)
                .putExtra("mode", state.mode).putExtra("key", first.key)
            builder.addAction(Notification.Action.Builder(null, L("widget.live.done_button"), broadcast(done, 2)).build())
        }
        app.getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, builder.build())
    }

    /** "LowTac: Get 40 Player Kills while Sliding (26/40)", "Gold". */
    private fun Challenge.line(): String = buildString {
        if (locked) append("🔒 ")
        append(name)
        if (detail.isNotEmpty()) append(": ").append(detail)
        if (total > 1) append(" (").append(done).append('/').append(total).append(')')
    }

    private fun broadcast(intent: Intent, code: Int): PendingIntent =
        PendingIntent.getBroadcast(app, code, intent.setClass(app, LockScreenReceiver::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    /** The Done and Next buttons, run in the app (the tracker is up whenever the app's process is). */
    internal fun handle(intent: Intent) {
        val t = AppState.tracker
        when (intent.action) {
            ACTION_NEXT -> {
                finishedSeen = true
                refresh(immediately = true)
            }
            ACTION_DONE -> {
                // Another game's: it moves on with that game
                if (intent.getStringExtra("game") != t.game.id) { refresh(immediately = true); return }
                t.completeFromLockScreen(intent.getIntExtra("weaponId", 0), intent.getStringExtra("mode") ?: return,
                    intent.getStringExtra("key") ?: return)
                refresh(immediately = true)
            }
        }
    }
}

class LockScreenReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val result = goAsync()
        AppState.scope.launch {
            try {
                // A cold start: the catalog loads first
                repeat(50) { if (AppState.tracker.catalog == null) delay(100) }
                if (AppState.tracker.catalog != null) LockScreen.handle(intent)
            } finally { result.finish() }
        }
    }
}

// MARK: - What it shows (iOS TrackerViewModel.lockScreenChallenges)

/** The Done button: marks that challenge done, as a tap in the app would (milestones and all). */
fun GameTracker.completeFromLockScreen(weaponId: Int, mode: String, key: String) {
    when {
        key.startsWith("camo:") -> {
            val itemId = key.removePrefix("camo:").toIntOrNull() ?: return
            val camo = camos(weaponId, mode).flatMap(::leafItems).firstOrNull { it.itemId == itemId } ?: return
            if (isCamoComplete(mode, weaponId, camo)) return
            val requirement = camo.requirement
            if (requirement != null) setCamoAmount(mode, weaponId, camo, requirement.amount) else toggleCamo(mode, weaponId, camo)
        }
        key.startsWith("mastery:") -> {
            val tier = key.removePrefix("mastery:").toIntOrNull() ?: return
            if (isModeMasteryComplete(mode, tier)) return
            val requirement = modeMasteryRequirement(mode, tier)
            if (requirement != null) setModeMasteryAmount(mode, tier, maxOf(weaponId, 0), requirement.amount)
            else toggleModeMastery(mode, tier, maxOf(weaponId, 0))
        }
        key.startsWith("comp:") -> {
            val step = key.removePrefix("comp:").toIntOrNull() ?: return
            if (isCompletionistComplete(mode, weaponId, step)) return
            val requirement = completionistRequirement(mode, weaponId, step)
            if (requirement != null) setCompletionistAmount(mode, weaponId, step, requirement.amount)
            else toggleCompletionist(mode, weaponId, step)
        }
    }
}

/**
 * What the lock screen shows for the player's settings: the weapon the
 * source picks (skipping ones at the goal), a finished card holding the last
 * one shown until it's seen, or the mode's Mastery camos. Null when there's
 * nothing to follow, or before the catalog has loaded.
 */
fun GameTracker.lockScreenState(live: LockScreen, startMode: String = AppState.mode): LockScreen.State? {
    if (catalog == null) return null
    val start = startMode.takeIf { it in visibleModes } ?: visibleModes.firstOrNull() ?: return null
    val last = live.lastViewed(game.id)?.let { (id, mode) -> if (mode in visibleModes) id to mode else null }

    if (live.source == LockScreen.Source.MASTERY) {
        if (game.hasMastery == false) return null
        return lockScreenMasteryState(start)
    }
    val goal = live.goal
    val pins = visiblePinnedWeaponIds.filter { weapon(it) != null }.map { it to start }
    val anchor = pins.firstOrNull() ?: last
    val pick: Pair<Int, String>? = when (live.source) {
        LockScreen.Source.PINNED -> pins.firstOrNull { !lockGoalReached(it.first, it.second, goal) }
            ?: pins.lastOrNull()?.let { nextInClass(it.first, it.second, goal) }
            ?: if (pins.isEmpty()) last?.let { reachedOr(it, goal) } else null
        LockScreen.Source.LAST_VIEWED -> (last ?: pins.firstOrNull())?.let { reachedOr(it, goal) }
        LockScreen.Source.CLOSEST -> {
            val mode = anchor?.second ?: start
            closestFirst(weapons(mode), mode).firstOrNull { !lockGoalReached(it.weaponId, mode, goal) }?.let { it.weaponId to mode }
        }
        LockScreen.Source.BY_CLASS -> {
            val from = anchor ?: weapons(start).firstOrNull()?.let { it.weaponId to start }
            from?.let { nextInClass(it.first, it.second, goal, includingSelf = true) }
        }
        LockScreen.Source.MASTERY -> null
    }
    // Everything at the goal: the weapon it was on, with nothing left
    val showing = pick ?: anchor
    val mastery = live.masteryPlace

    // The last one shown reached the goal: its card first, Next moves on
    val held = live.shown(game.id)
    if (live.switching == LockScreen.Switching.CARD && !live.finishedSeen && held != null &&
        held.second in visibleModes && weapon(held.first) != null && held != showing &&
        lockGoalReached(held.first, held.second, goal)) {
        val next = showing?.let { lockScreenWeaponState(it.first, it.second, goal, mastery) }
        return lockScreenWeaponState(held.first, held.second, goal, mastery).copy(
            finished = true, finishedLabel = lockGoalLabel(held.second, goal), nextName = next?.weaponName ?: "")
    }
    showing ?: return null
    return lockScreenWeaponState(showing.first, showing.second, goal, mastery)
}

/** The goal's Completionist step in `mode`, or null for the weapon's own camos. */
fun GameTracker.lockGoalStep(mode: String, goal: Int): Int? {
    val steps = completionistCamos(mode).size
    if (goal < 0 || steps == 0) return null
    return minOf(goal, steps - 1)
}

fun GameTracker.lockGoalReached(weaponId: Int, mode: String, goal: Int): Boolean {
    val step = lockGoalStep(mode, goal) ?: return allCamosComplete(weaponId, mode)
    return overlayCompletionistDone(mode, weaponId, step)
}

/** "Gold earned", "Every camo earned". */
private fun GameTracker.lockGoalLabel(mode: String, goal: Int): String {
    val step = lockGoalStep(mode, goal) ?: return L("ct.live.finished.camos")
    return L("ct.live.finished.camo", completionistCamos(mode)[step].displayName())
}

private fun GameTracker.reachedOr(pick: Pair<Int, String>, goal: Int): Pair<Int, String>? =
    if (lockGoalReached(pick.first, pick.second, goal)) nextInClass(pick.first, pick.second, goal) else pick

/** The next weapon short of the goal: on through its class in the app's order, then the classes after, coming round. */
fun GameTracker.nextInClass(from: Int, mode: String, goal: Int, includingSelf: Boolean = false): Pair<Int, String>? {
    val all = categories(mode).flatMap { it.weapons }.map { it.weaponId }
    val index = all.indexOf(from)
    if (index < 0) return all.firstOrNull { !lockGoalReached(it, mode, goal) }?.let { it to mode }
    val order = all.subList(index, all.size) + all.subList(0, index)
    return order.drop(if (includingSelf) 0 else 1).firstOrNull { !lockGoalReached(it, mode, goal) }?.let { it to mode }
}

/** One weapon: the camos and Completionist camos it has left, up to the goal (three rows), with Mastery where wanted. */
fun GameTracker.lockScreenWeaponState(weaponId: Int, mode: String, goal: Int, mastery: LockScreen.MasteryPlace): LockScreen.State {
    val counts = camoCounts(weaponId, mode)
    val goalStep = lockGoalStep(mode, goal)
    val challenges = mutableListOf<LockScreen.Challenge>()
    for (camo in camos(weaponId, mode).flatMap(::leafItems)) {
        if (isCamoComplete(mode, weaponId, camo)) continue
        val requirement = camo.requirement
        val level = militaryLevel(mode, weaponId, camo)
        challenges += when {
            // Locked: shown with why, and no Done
            !isCamoAvailable(mode, weaponId, camo) -> LockScreen.Challenge(camo.name.resolved(),
                camoLockedReason(mode, weaponId, camo) ?: L("mw4.ui.locked"), 0, 1, camo.imageURL, locked = true)
            requirement != null -> LockScreen.Challenge(camo.name.resolved(),
                (requirement.byMode?.firstOrNull { it.mode == mode }?.description ?: requirement.description).resolved(),
                minOf(camoAmount(mode, weaponId, camo), requirement.amount), maxOf(requirement.amount, 1), camo.imageURL,
                "camo:${camo.itemId}")
            level != null -> {
                // Counted the way its wording reads: weapon unlocks, or the level
                val unlocks = countsUnlocks(weaponId)
                val total = if (unlocks) GameTracker.unlocks(level) else level
                val now = if (unlocks) GameTracker.unlocks(level(weaponId)) else level(weaponId)
                LockScreen.Challenge(camo.name.resolved(), levelGateText(this, level, weaponId, "reach"),
                    minOf(now, total), maxOf(total, 1), camo.imageURL, "camo:${camo.itemId}")
            }
            else -> LockScreen.Challenge(camo.name.resolved(), "", 0, 1, camo.imageURL, "camo:${camo.itemId}")
        }
        if (challenges.size == 3) break
    }
    // Past its camos: the Completionist camos still to earn on it, up to the goal
    val track = completionistCamos(mode)
    if (challenges.size < 3 && goalStep != null) {
        for (step in 0..goalStep) {
            if (overlayCompletionistDone(mode, weaponId, step)) continue
            val camo = track[step]
            val name = camo.displayName()
            challenges += when {
                // The final camo comes by itself once the mode has enough Harmonic Breaks: that count, no Done
                step >= GameTracker.COMPLETIONIST_STEP_COUNT -> {
                    val needed = harmonicBreaksNeeded(mode)
                    LockScreen.Challenge(name, L("ct.lock.needs", needed, track[GameTracker.COMPLETIONIST_STEP_COUNT - 1].displayName()),
                        minOf(harmonicBreakCount(mode), needed), maxOf(needed, 1), camo.imageURL, locked = true)
                }
                !isCompletionistAvailable(mode, weaponId, step) -> LockScreen.Challenge(name,
                    completionistLockedReason(mode, weaponId, step), 0, 1, camo.imageURL, locked = true)
                else -> completionistRequirement(mode, weaponId, step)?.let { requirement ->
                    LockScreen.Challenge(name, requirement.description.resolved(),
                        minOf(completionistAmount(mode, weaponId, step), requirement.amount), maxOf(requirement.amount, 1),
                        camo.imageURL, "comp:$step")
                } ?: LockScreen.Challenge(name, "", 0, 1, camo.imageURL, "comp:$step")
            }
            if (challenges.size == 3) break
        }
    }
    val masteryRows = if (mastery == LockScreen.MasteryPlace.OFF || game.hasMastery == false) emptyList() else lockScreenMasteryRows(mode)
    if (mastery == LockScreen.MasteryPlace.ROWS && challenges.size < 3) challenges += masteryRows.take(3 - challenges.size)
    val weapon = weapon(weaponId)
    return LockScreen.State(
        weaponId = weaponId, weaponName = weapon?.name?.resolved() ?: "",
        category = category(weaponId)?.name?.resolved() ?: "",
        modeName = L(modeNameKey(mode)), mode = mode, accent = modeAccent(mode),
        camosDone = counts.done, camosTotal = counts.total, weaponImage = weapon?.imageURL, challenges = challenges,
        link = WidgetSnapshot.link(mode, weaponId, game.id),
        mastery = if (mastery == LockScreen.MasteryPlace.HEADER) masteryRows.firstOrNull() else null,
    )
}

/** The mode's Mastery camos still to earn, in order (then the game's capstone once all three are in). */
fun GameTracker.lockScreenMasteryRows(mode: String): List<LockScreen.Challenge> {
    if (!game.hasAccountMastery) return emptyList()
    val tiers = masteryCamos(mode)
    val rows = mutableListOf<LockScreen.Challenge>()
    for ((index, camo) in tiers.take(3).withIndex()) {
        val tier = index + 1
        if (isMasteryAchieved(mode, tier)) continue
        val progress = masteryProgress(mode, tier)
        rows += when (masteryKind(mode, tier)) {
            MasteryKind.MODE -> {
                val open = isModeMasteryAvailable(mode, tier)
                val counted = !modeMasteryCountsItself(mode, tier)
                // Locked: what it waits for (the final camo, or the tier before)
                val waitsFor = if (tier == 1) lastCompletionist(mode).displayName() else tiers[tier - 2].displayName()
                val detail = if (open) modeMasteryRequirement(mode, tier)?.description?.resolved() ?: ""
                    else L("ct.lock.needs_camo", waitsFor)
                LockScreen.Challenge(camo.displayName(), detail, minOf(progress.done, progress.total), maxOf(progress.total, 1),
                    camo.imageURL, if (open && counted) "mastery:$tier" else "", locked = !open)
            }
            MasteryKind.COUNT -> LockScreen.Challenge(camo.displayName(),
                L("ct.lock.needs", progress.total, lastCompletionist(mode).displayName()),
                minOf(progress.done, progress.total), maxOf(progress.total, 1), camo.imageURL)
            MasteryKind.CHALLENGE -> LockScreen.Challenge(camo.displayName(), "",
                minOf(progress.done, progress.total), maxOf(progress.total, 1), camo.imageURL)
        }
    }
    val capstone = game.capstone
    if (rows.isEmpty() && capstone != null && !isGlobalMasteryAchieved) {
        val progress = globalMasteryProgress
        rows += LockScreen.Challenge(capstone.name.resolved(), "", progress.done, maxOf(progress.total, 1), capstone.imageURL)
    }
    return rows
}

/** The Mastery view: the mode's Mastery camos, the one it's on first. */
fun GameTracker.lockScreenMasteryState(mode: String): LockScreen.State {
    val rows = lockScreenMasteryRows(mode)
    val earned = (1..3).count { isMasteryAchieved(mode, it) }
    return LockScreen.State(
        weaponId = LockScreen.State.MASTERY_WEAPON_ID, weaponName = L("mw4.ui.section.mastery"), category = "",
        modeName = L(modeNameKey(mode)), mode = mode, accent = modeAccent(mode),
        camosDone = earned, camosTotal = 3, weaponImage = rows.firstOrNull()?.image ?: masteryCamos(mode).getOrNull(2)?.imageURL,
        challenges = rows.take(3), link = WidgetSnapshot.link(mode, null, game.id),
    )
}
