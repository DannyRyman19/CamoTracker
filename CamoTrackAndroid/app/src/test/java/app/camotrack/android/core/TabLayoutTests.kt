package app.camotrack.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The Stats and Mastery layouts (Premium), as on iPhone. */
class TabLayoutTests {
    private val mw4 = listOf("overall", "weapons", "mastery.multiplayer", "mastery.zombies", "global")
    private val bo7 = listOf("overall", "weapons", "global")

    @Test fun defaultOrderUntilMoved() {
        assertEquals(mw4, TabLayout("", "").arranged(mw4))
        assertEquals(mw4, TabLayout("", "").visible(mw4, premium = true))
    }

    @Test fun freePlayersSeeTheDefaults() {
        val layout = TabLayout("global,overall", "weapons")
        assertEquals(mw4, layout.visible(mw4, premium = false))
        assertEquals(listOf("global", "overall", "mastery.multiplayer", "mastery.zombies"), layout.visible(mw4, premium = true))
    }

    @Test fun aSectionNotPlacedYetFollowsItsDefaultNeighbour() {
        // Saved in Black Ops (no Mastery cards), then opened in MW4
        val layout = TabLayout("global,weapons,overall", "")
        assertEquals(listOf("global", "weapons", "mastery.multiplayer", "mastery.zombies", "overall"), layout.arranged(mw4))
    }

    @Test fun movingKeepsSectionsThisGameHasntGot() {
        val layout = TabLayout("overall,weapons,mastery.multiplayer,global", "")
        val shown = layout.arranged(bo7)
        assertEquals(listOf("overall", "weapons", "global"), shown)
        val order = layout.moved(shown, 2, -1)
        assertEquals(listOf("overall", "global", "weapons"), TabLayout(order, "").arranged(bo7))
        // MW4's Mastery card is still saved, after the one it followed
        assertEquals(listOf("overall", "global", "mastery.multiplayer", "weapons"), order.split(","))
    }

    @Test fun movingPastTheEndsStaysPut() {
        assertEquals("overall,weapons,global", TabLayout("", "").moved(bo7, 0, -1))
        assertEquals("overall,weapons,global", TabLayout("", "").moved(bo7, 2, 1))
    }

    @Test fun theLastSectionCantBeHidden() {
        val layout = TabLayout("", "overall,weapons")
        assertNull(layout.toggled(bo7, "global", show = false))
        assertEquals("overall", layout.toggled(bo7, "weapons", show = true))
    }
}
