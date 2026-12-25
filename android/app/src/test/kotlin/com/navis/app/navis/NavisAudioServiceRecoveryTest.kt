package com.navis.app.navis

import android.view.KeyEvent
import com.ryanheise.audioservice.AudioService
import com.ryanheise.audioservice.AudioServicePlugin
import com.ryanheise.audioservice.NavisAudioService
import java.lang.reflect.Modifier
import java.lang.reflect.Proxy
import org.junit.Assert.*
import org.junit.Test

class NavisAudioServiceRecoveryTest {
    @Test fun upstreamReflectionContract() {
        val listener = AudioService::class.java.getDeclaredField("listener")
        val handler = AudioServicePlugin::class.java.getDeclaredField("audioHandlerInterface")
        assertTrue(Modifier.isStatic(listener.modifiers))
        assertTrue(Modifier.isStatic(handler.modifiers))
        assertEquals(AudioService.ServiceListener::class.java, listener.type)
        assertTrue(AudioService.ServiceListener::class.java.isAssignableFrom(handler.type))
    }

    @Test fun appServiceOwnsListenerRecovery() {
        val service = Class.forName("com.ryanheise.audioservice.NavisAudioService", false, javaClass.classLoader)
        assertTrue(AudioService::class.java.isAssignableFrom(service))
        service.getDeclaredMethod("onCreate")
        service.getDeclaredMethod("restoreListener")
    }

    @Test fun wakeLockContractAndPauseDecision() {
        assertTrue(NavisAudioService::class.java.declaredMethods.any { it.name == "setState" })
        assertTrue(NavisAudioService.shouldReleaseWakeLock(false))
        assertFalse(NavisAudioService.shouldReleaseWakeLock(true))
    }

    @Test fun aRefusedForegroundStartIsRetriedWhilePlaying() {
        val decide = AudioService::class.java.getDeclaredMethod(
            "shouldEnterPlayingState", Boolean::class.javaPrimitiveType,
            Boolean::class.javaPrimitiveType, Boolean::class.javaPrimitiveType,
        ).apply { isAccessible = true }
        fun enters(wasPlaying: Boolean, playing: Boolean, foregroundStarted: Boolean) =
            decide.invoke(null, wasPlaying, playing, foregroundStarted) as Boolean
        assertTrue(enters(false, true, false))
        assertTrue(enters(false, true, true))
        assertTrue(enters(true, true, false))
        assertFalse(enters(true, true, true))
        assertFalse(enters(true, false, false))
        assertFalse(enters(false, false, false))
    }

    @Test fun explicitMediaKeysDoNotToggle() {
        val dispatch = AudioService::class.java.getDeclaredMethod(
            "dispatchMediaKey", Int::class.javaPrimitiveType, AudioService.ServiceListener::class.java,
        ).apply { isAccessible = true }
        fun callFor(keyCode: Int): String {
            val calls = mutableListOf<String>()
            val listener = Proxy.newProxyInstance(
                javaClass.classLoader, arrayOf(AudioService.ServiceListener::class.java),
            ) { _, method, _ -> calls.add(method.name); null }
            dispatch.invoke(null, keyCode, listener)
            return calls.single()
        }
        // A headset, car or sleep app asking for silence must not start music.
        assertEquals("onPause", callFor(KeyEvent.KEYCODE_MEDIA_PAUSE))
        assertEquals("onPlay", callFor(KeyEvent.KEYCODE_MEDIA_PLAY))
        assertEquals("onPause", callFor(AudioService.KEYCODE_BYPASS_PAUSE))
        assertEquals("onPlay", callFor(AudioService.KEYCODE_BYPASS_PLAY))
        for (toggle in listOf(KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_HEADSETHOOK,
            KeyEvent.KEYCODE_MEDIA_NEXT, KeyEvent.KEYCODE_MEDIA_PREVIOUS)) {
            assertEquals("onClick", callFor(toggle))
        }
    }
}
