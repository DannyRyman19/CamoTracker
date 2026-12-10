package app.camotrack.android.core

import kotlinx.coroutines.await
import kotlinx.coroutines.test.runTest
import kotlin.js.Promise
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class PackTests {
    /** Inflates what pack wrote, the way an app would. */
    private suspend fun unpack(packed: String): String {
        val b64 = packed.replace('-', '+').replace('_', '/')
        return (js("""new Response(new Blob([Uint8Array.from(atob(b64 + '==='.slice((b64.length + 3) % 4)), function (c) { return c.charCodeAt(0) })]).stream().pipeThrough(new DecompressionStream('deflate-raw'))).text()""") as Promise<String>).await()
    }

    @Test fun packsSoItUnpacks() = runTest {
        val values = (1..2000).associate { "a|w${it % 90}|multiplayer|$it" to it * 7 } + ("d|w1|zombies|3" to 1) + ("l|12" to 40)
        val json = ProgressTransfer.encode("bo7", values)
        val packed = ProgressTransfer.pack(json)
        assertTrue(packed.all { it.isLetterOrDigit() || it == '-' || it == '_' }, "URL-safe")
        assertTrue(packed.length < json.length / 3, "compressed: ${packed.length} of ${json.length}")
        assertEquals(json, unpack(packed))
    }
}
