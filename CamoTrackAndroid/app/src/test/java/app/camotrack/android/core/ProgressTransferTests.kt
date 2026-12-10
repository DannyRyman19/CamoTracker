package app.camotrack.android.core

import app.camotrack.android.DeepLink
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ProgressTransferTests {
    @Test fun packsAndUnpacks() {
        val values = (1..500).associate { "a|camo_$it" to it } + ("d|done_1" to 1) + ("l|12" to 40)
        val json = ProgressTransfer.encode("bo7", values)
        val packed = ProgressTransfer.pack(json)
        assertTrue(packed.all { it.isLetterOrDigit() || it == '-' || it == '_' })
        assertEquals(json, ProgressTransfer.unpack(packed))
        assertEquals(values, ProgressTransfer.decode(ProgressTransfer.unpack(packed)!!)!!.values)
    }

    @Test fun readsTheLink() {
        val payload = DeepLink.importPayload("mw4camo://import?d=" + ProgressTransfer.pack(ProgressTransfer.encode("mw4", mapOf("d|x" to 1))))
        assertEquals("mw4", payload?.game)
        assertEquals(mapOf("d|x" to 1), payload?.values)
        assertNull(DeepLink.importPayload("mw4camo://import?d=not-a-payload"))
        assertNull(DeepLink.importPayload("mw4camo://import"))
    }

    @Test fun ignoresNewerFormats() {
        assertNull(ProgressTransfer.decode("""{"v":2,"game":"mw4","values":{}}"""))
        assertNull(ProgressTransfer.decode("nonsense"))
    }

    @Test fun mergeKeepsTheHigherOfEverything() {
        val local = mapOf("a|k1" to 5, "d|t1" to 1, "a|k3" to 9)
        val incoming = mapOf("a|k1" to 3, "a|k2" to 7, "d|t2" to 1, "a|k3" to 12)
        assertEquals(mapOf("a|k1" to 5, "a|k2" to 7, "a|k3" to 12, "d|t1" to 1, "d|t2" to 1), ProgressTransfer.merged(local, incoming))
    }

    @Test fun mergeTakesLevelAndPrestigeTogether() {
        // P1 level 5 is further on than P0 level 40: the pair isn't mixed into P1 level 40
        val local = mapOf("p|7" to 1, "l|7" to 5, "l|8" to 10)
        val incoming = mapOf("l|7" to 40, "l|8" to 30, "p|9" to 2, "l|9" to 1)
        assertEquals(mapOf("p|7" to 1, "l|7" to 5, "l|8" to 30, "p|9" to 2, "l|9" to 1), ProgressTransfer.merged(local, incoming))
    }

    @Test fun knowsWhenThereIsNothingNew() {
        val local = mapOf("a|k" to 5, "l|1" to 10)
        assertFalse(ProgressTransfer.addsAnything(local, mapOf("a|k" to 2, "l|1" to 3)))
        assertTrue(ProgressTransfer.addsAnything(local, mapOf("a|k" to 6)))
    }

    @Test fun readsTheQrLink() {
        assertEquals("MWG9EBKN", DeepLink.moveCode("https://camo-track.app/move/MWG9EBKN"))
        assertEquals("MWG9EBKN", DeepLink.moveCode("https://camo-track.app/move/mwg9ebkn?x=1"))
        assertNull(DeepLink.moveCode("https://camo-track.app/move/SHORT"))
        assertNull(DeepLink.moveCode("https://evil.example/move/MWG9EBKN"))
        assertNull(DeepLink.moveCode("https://camo-track.app/track/"))
    }
}
