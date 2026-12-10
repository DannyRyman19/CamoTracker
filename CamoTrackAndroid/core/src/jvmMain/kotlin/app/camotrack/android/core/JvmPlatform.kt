package app.camotrack.android.core

import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.Locale

actual typealias Locked = kotlin.jvm.Synchronized

actual val ioDispatcher: CoroutineDispatcher get() = Dispatchers.IO

actual fun systemLanguage(): String = Locale.getDefault().language

/** Fetches one URL, blocking, throwing on a failed request or a non-2xx status. Must never answer from a local HTTP cache. */
fun interface Fetcher {
    @Throws(IOException::class)
    fun get(url: String): ByteArray
}

class HttpStatusException(val url: String, val status: Int) : IOException("HTTP $status for $url")

/** The default [Fetcher]: always asks the server (jsDelivr sends max-age=604800). */
object HttpFetcher : Fetcher {
    override fun get(url: String): ByteArray {
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.useCaches = false
            connection.setRequestProperty("Cache-Control", "no-cache")
            connection.connectTimeout = 15_000
            connection.readTimeout = 30_000
            val status = connection.responseCode
            if (status !in 200..299) throw HttpStatusException(url, status)
            return connection.inputStream.use { it.readBytes() }
        } finally {
            connection.disconnect()
        }
    }
}

/** A game's downloads as `<name>.json` files in [dir], each written whole (temp file, then rename). */
class FileDataCache(private val dir: File) : DataCache {
    init {
        dir.mkdirs()
    }

    private fun file(name: String) = File(dir, "$name.json")

    override fun read(name: String): String? = file(name).takeIf { it.isFile }?.let { runCatching { it.readText() }.getOrNull() }

    override fun write(name: String, data: ByteArray, replaces: (String?) -> Boolean): Boolean = synchronized(LOCK) {
        if (!replaces(read(name))) return false
        val target = file(name)
        val temp = File(dir, "$name.json.tmp")
        temp.writeBytes(data)
        if (!temp.renameTo(target)) {
            target.delete()
            if (!temp.renameTo(target)) throw IOException("Couldn't write $target")
        }
        true
    }

    private companion object {
        val LOCK = Any()
    }
}

/** The data service on a folder, fetching with a blocking [Fetcher] (the app's and the tests' way in). */
fun DataService(game: Game, cacheDir: File, seeds: SeedSource, fetcher: Fetcher = HttpFetcher): DataService =
    DataService(game, FileDataCache(cacheDir), seeds, object : AsyncFetcher {
        override suspend fun get(url: String): ByteArray = fetcher.get(url)
    })

/** Where a game's downloads are kept under the app's files dir (MW4's keeps its own folder name). */
fun DataService.Companion.defaultCacheDir(filesDir: File, game: Game): File =
    if (game.isMW4) File(filesDir, "MW4CamoTracker") else File(File(filesDir, "CamoTracker"), game.id)
