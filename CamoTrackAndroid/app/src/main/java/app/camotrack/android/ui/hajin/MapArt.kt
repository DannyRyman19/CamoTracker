package app.camotrack.android.ui.hajin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import app.camotrack.android.core.hajin.HajinGuide
import java.io.File
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** The Tac Map picture (iOS HajinMapArt): the over-the-air one when the guide names one, else the one in the app. */
object MapArt {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lock = Mutex()

    /**
     * The picture, decoded off the main thread. The bundled one when none is
     * named, when it can't be had, when it isn't square like the map every
     * pin is placed on, or when it's slower than five seconds (it keeps
     * downloading for next time).
     */
    suspend fun load(context: Context, map: HajinGuide.MapInfo, options: () -> BitmapFactory.Options): ImageBitmap? = withContext(Dispatchers.IO) {
        val app = context.applicationContext
        val file = map.imageURL?.let { url -> val job = scope.async { download(app, url) }; withTimeoutOrNull(5_000) { job.await() } }
        fun decode(open: () -> InputStream): ImageBitmap? =
            runCatching { open().use { BitmapFactory.decodeStream(it, null, options()) }?.asImageBitmap() }.getOrNull()
        file?.let { decode { it.inputStream() } } ?: decode { app.assets.open("${map.image}.jpg") }
    }

    private suspend fun download(context: Context, url: String): File? = lock.withLock {
        val name = MessageDigest.getInstance("SHA-256").digest(url.toByteArray()).joinToString("") { "%02x".format(it) }
        val folder = File(context.filesDir, "map").apply { mkdirs() }
        val file = File(folder, name)
        if (file.isFile) return@withLock file
        val part = File(folder, "$name.part")
        runCatching {
            val connection = URL(url).openConnection() as HttpURLConnection
            connection.connectTimeout = 10_000
            connection.readTimeout = 20_000
            try {
                check(connection.responseCode == 200)
                connection.inputStream.use { input -> part.outputStream().use { input.copyTo(it) } }
            } finally { connection.disconnect() }
            val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(part.path, size)
            check(size.outWidth > 0 && size.outWidth == size.outHeight)
            check(part.renameTo(file))
            // One map at a time: the season before's isn't needed again
            folder.listFiles()?.filter { it != file }?.forEach { it.delete() }
            file
        }.getOrNull()
    }
}
