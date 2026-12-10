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
    @Test fun lateReleaseOnClearedStateIsNotForwarded() =
        assertEquals(NavisCastRoute.Op.None, NavisCastRoute.reduce(null, null))
    // NavisAudioService.remoteVolumeControlId() returns this constant (a Service cannot be built on the JVM).
    @Test fun sessionIdIsStable() = assertEquals("navis-cast", NavisCastRoute.SESSION_ID)
}
