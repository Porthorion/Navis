package com.navis.app.navis

import org.junit.Assert.assertEquals
import org.junit.Test

class NavisCastRouteReducerTest {
    private val a = NavisCastRoute.State("Kitchen", 40)

    @Test fun firstStateCreates() = assertEquals(NavisCastRoute.Op.Create, NavisCastRoute.reduce(null, a))
    @Test fun sameStateDoesNothing() = assertEquals(NavisCastRoute.Op.None, NavisCastRoute.reduce(a, a.copy()))
    @Test fun volumeChangeUpdates() = assertEquals(NavisCastRoute.Op.Update, NavisCastRoute.reduce(a, a.copy(volume = 41)))
    @Test fun renameUpdates() = assertEquals(NavisCastRoute.Op.Update, NavisCastRoute.reduce(a, a.copy(name = "Den")))
    @Test fun clearReleases() = assertEquals(NavisCastRoute.Op.Release, NavisCastRoute.reduce(a, null))
    @Test fun clearingNothingDoesNothing() = assertEquals(NavisCastRoute.Op.None, NavisCastRoute.reduce(null, null))
    @Test fun createsAgainAfterRelease() {
        val prev = NavisCastRoute.reduce(a, null).let { null as NavisCastRoute.State? }
        assertEquals(NavisCastRoute.Op.Create, NavisCastRoute.reduce(prev, a))
    }
    @Test fun controlIdMatchesSessionId() = assertEquals("navis-cast", NavisCastRoute.SESSION_ID)
}
