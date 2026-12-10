package app.camotrack.android.core

import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.datetime.Clock

/** JVM-synchronized on the JVM (the app has threads); nothing on the web. */
@OptIn(ExperimentalMultiplatform::class)
@OptionalExpectation
@Target(AnnotationTarget.FUNCTION)
expect annotation class Locked()

/** Where blocking work runs: Dispatchers.IO on Android, the one thread a browser has on the web. */
expect val ioDispatcher: CoroutineDispatcher

/** The device's language ("en"), before any in-app override. */
expect fun systemLanguage(): String

/** Seconds since 1970, for first-earned dates and sync stamps. */
fun nowSeconds(): Double = Clock.System.now().toEpochMilliseconds() / 1000.0

/** Fetches one URL, throwing on a failed request or a non-2xx status. Must never answer from a local HTTP cache. */
interface AsyncFetcher {
    suspend fun get(url: String): ByteArray
}

/** Where a game's downloaded data files are kept, by name ("weapons", "multiplayer"). */
interface DataCache {
    fun read(name: String): String?
    /**
     * Keeps [data] as [name] if [replaces] agrees with what is kept now
     * (atomically, where the platform has threads); whether it was kept.
     */
    fun write(name: String, data: ByteArray, replaces: (current: String?) -> Boolean): Boolean
}
