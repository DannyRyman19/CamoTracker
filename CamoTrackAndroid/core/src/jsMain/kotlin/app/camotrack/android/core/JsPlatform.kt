package app.camotrack.android.core

import kotlinx.browser.localStorage
import kotlinx.browser.window
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.await
import org.khronos.webgl.Int8Array
import org.w3c.fetch.NO_CACHE
import org.w3c.fetch.RequestCache
import org.w3c.fetch.RequestInit

actual val ioDispatcher: CoroutineDispatcher get() = Dispatchers.Default

actual fun systemLanguage(): String = window.navigator.language.substringBefore('-')

/** The browser's fetch, skipping its HTTP cache as the app does. */
object BrowserFetcher : AsyncFetcher {
    override suspend fun get(url: String): ByteArray {
        val response = window.fetch(url, RequestInit(cache = RequestCache.NO_CACHE)).await()
        if (!response.ok) throw IllegalStateException("HTTP ${response.status} for $url")
        val buffer = response.arrayBuffer().await()
        return Int8Array(buffer).unsafeCast<ByteArray>()
    }
}

/** A game's downloads in the browser's local storage, under `<prefix><name>`. */
class LocalStorageDataCache(private val prefix: String) : DataCache {
    override fun read(name: String): String? = localStorage.getItem(prefix + name)

    override fun write(name: String, data: ByteArray, replaces: (String?) -> Boolean): Boolean {
        if (!replaces(read(name))) return false
        localStorage.setItem(prefix + name, data.decodeToString())
        return true
    }
}

/** Progress and settings in the browser's local storage, the same keys and JSON as the apps. */
class LocalStorageKeyValueStore(private val prefix: String = "") : KeyValueStore {
    override fun getString(key: String): String? = localStorage.getItem(prefix + key)
    override fun putString(key: String, value: String?) {
        if (value == null) localStorage.removeItem(prefix + key) else localStorage.setItem(prefix + key, value)
    }
    override fun getBoolean(key: String, default: Boolean): Boolean = getString(key)?.toBooleanStrictOrNull() ?: default
    override fun putBoolean(key: String, value: Boolean) = putString(key, value.toString())
    override fun getInt(key: String): Int? = getString(key)?.toIntOrNull()
    override fun putInt(key: String, value: Int?) = putString(key, value?.toString())
    override fun contains(key: String): Boolean = getString(key) != null
    override fun remove(key: String) = putString(key, null)
    override fun keys(): Set<String> =
        (0 until localStorage.length).mapNotNull { localStorage.key(it) }.filter { it.startsWith(prefix) }.map { it.removePrefix(prefix) }.toSet()
}

/** A transfer link's `d`: the JSON deflated (raw) as URL-safe Base64, no padding (the browser's CompressionStream). */
suspend fun ProgressTransfer.pack(json: String): String {
    val stream = js("new Blob([json]).stream().pipeThrough(new CompressionStream('deflate-raw'))")
    val buffer = (js("new Response(stream)").arrayBuffer() as kotlin.js.Promise<org.khronos.webgl.ArrayBuffer>).await()
    val bytes = org.khronos.webgl.Uint8Array(buffer)
    val binary = StringBuilder()
    for (i in 0 until bytes.length) binary.append(bytes.asDynamic()[i].unsafeCast<Int>().toChar())
    val text = binary.toString()
    val base64 = js("btoa(text)") as String
    return base64.replace('+', '-').replace('/', '_').trimEnd('=')
}
