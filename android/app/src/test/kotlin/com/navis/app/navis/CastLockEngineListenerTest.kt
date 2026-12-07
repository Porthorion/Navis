package com.navis.app.navis

import org.junit.Assert.assertEquals
import org.junit.Test

class CastLockEngineListenerTest {
    @Test fun engineDestroyReleasesLocks() {
        var released = 0
        CastLockEngineListener { released++ }.onEngineWillDestroy()
        assertEquals(1, released)
    }

    @Test fun enginePreRestartReleasesLocks() {
        var released = 0
        CastLockEngineListener { released++ }.onPreEngineRestart()
        assertEquals(1, released)
    }

    @Test fun attachesOncePerEngine() {
        var added = 0
        val guard = CastLockEngineGuard()
        val a = Any()
        val b = Any()
        guard.attachOnce(a) { added++ }
        guard.attachOnce(a) { added++ }
        assertEquals(1, added)
        guard.attachOnce(b) { added++ }
        assertEquals(2, added)
    }
}
