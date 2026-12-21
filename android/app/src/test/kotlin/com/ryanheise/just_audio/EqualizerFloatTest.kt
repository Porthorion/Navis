// The vendored classes are package-private, so this suite lives in their package.
package com.ryanheise.just_audio

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlin.math.sqrt
import org.junit.Assert.*
import org.junit.Test

/**
 * #1428 P2: the EQ stage takes PCM_FLOAT as well as PCM_16BIT (a processor outputs the encoding it
 * receives). The real processor runs on the host JVM; no sink, no device.
 */
class EqualizerFloatTest {
    private val rate = 48000
    private val lsb = 1.0 / 32768

    private fun eq(enabled: Boolean, filters: List<Map<String, Any>> = emptyList()) = NavisEqualizerProcessor(
        mapOf("enabled" to enabled, "autoHeadroom" to false, "preampDb" to 0.0, "filters" to filters),
    )

    private fun peaking(hz: Double, gainDb: Double) =
        mapOf("type" to "peaking", "frequencyHz" to hz, "gainDb" to gainDb, "q" to 1.0, "enabled" to true)

    private fun started(p: NavisEqualizerProcessor, encoding: Int): NavisEqualizerProcessor {
        val out = p.configure(AudioProcessor.AudioFormat(rate, 2, encoding))
        assertEquals("a processor outputs the encoding it receives", encoding, out.encoding)
        p.flush()
        return p
    }

    private fun runFloat(p: NavisEqualizerProcessor, x: FloatArray): FloatArray {
        val b = ByteBuffer.allocateDirect(x.size * 4).order(ByteOrder.nativeOrder())
        b.asFloatBuffer().put(x)
        p.queueInput(b)
        val o = p.output
        val out = FloatArray(o.remaining() / 4)
        o.order(ByteOrder.nativeOrder()).asFloatBuffer().get(out)
        return out
    }

    private fun runShort(p: NavisEqualizerProcessor, x: ShortArray): ShortArray {
        val b = ByteBuffer.allocateDirect(x.size * 2).order(ByteOrder.nativeOrder())
        b.asShortBuffer().put(x)
        p.queueInput(b)
        val o = p.output
        val out = ShortArray(o.remaining() / 2)
        o.order(ByteOrder.nativeOrder()).asShortBuffer().get(out)
        return out
    }

    /** Interleaved stereo; the right channel is a third of the left. */
    private fun sine(frames: Int, amp: Double, hz: Double = 1000.0) = FloatArray(frames * 2) {
        (amp * sin(2 * PI * hz * (it / 2) / rate) * (if (it % 2 == 0) 1.0 else 0.33)).toFloat()
    }

    @Test fun floatBypassIsBitExact() {
        val p = started(eq(enabled = false), C.ENCODING_PCM_FLOAT)
        val x = sine(4800, 0.7)
        assertArrayEquals(x, runFloat(p, x), 0f)
        val enabledEmpty = started(eq(enabled = true), C.ENCODING_PCM_FLOAT) // identity bank: still exact
        assertArrayEquals(x, runFloat(enabledEmpty, x), 0f)
    }

    @Test fun floatMatches16BitWithinOneLsb() {
        val bank = listOf(peaking(1000.0, 6.0), peaking(200.0, -4.0))
        val s16 = ShortArray(9600) { (sine(4800, 0.5)[it] * 32768).toInt().toShort() }
        val asFloat = FloatArray(s16.size) { s16[it] / 32768f } // the same signal, exactly
        val a = runShort(started(eq(true, bank), C.ENCODING_PCM_16BIT), s16)
        val b = runFloat(started(eq(true, bank), C.ENCODING_PCM_FLOAT), asFloat)
        assertEquals(a.size, b.size)
        var worst = 0.0
        for (i in a.indices) worst = maxOf(worst, abs(a[i] / 32768.0 - b[i]))
        assertTrue("worst difference ${worst / lsb} LSB", worst <= lsb)
    }

    @Test fun floatClampsAtUnityAndCountsClips() {
        // +6 dB ReplayGain on a 0 dBFS sine: the limiter's lookahead holds it under the ceiling, so |x| <= 1.
        val p = started(eq(false), C.ENCODING_PCM_FLOAT)
        p.replaceLevels(mapOf("t" to 6.0))
        p.noteStream(0, "t", C.TIME_UNSET)
        p.streamOffsetChanged(0)
        val out = runFloat(p, sine(4800, 1.0))
        assertTrue(out.all { abs(it) <= 1f })
        assertTrue("limited", (p.state()["limitedFrames"] as Number).toLong() > 0)
        // What the limiter cannot see is clamped and counted: an infinite sample, like the 16-bit rule.
        val q = started(eq(false), C.ENCODING_PCM_FLOAT)
        q.replaceLevels(mapOf("t" to 6.0))
        q.noteStream(0, "t", C.TIME_UNSET)
        q.streamOffsetChanged(0)
        val x = FloatArray(40) { 0.1f }
        x[10] = Float.POSITIVE_INFINITY
        x[11] = Float.NaN
        val y = runFloat(q, x)
        assertEquals(1f, y[10], 0f)
        assertEquals("NaN plays as silence", 0f, y[11], 0f)
        assertTrue("clips counted", (q.state()["boostClipSamples"] as Number).toLong() > 0)
    }

    @Test fun floatKeeps24BitDetail() {
        val amp = 1e-6 // -120 dBFS: under half a 16-bit LSB (3e-5), so the 16-bit path zeroes it
        val x = sine(4800, amp)
        val y = runFloat(started(eq(true), C.ENCODING_PCM_FLOAT), x)
        fun rms(a: FloatArray) = sqrt(a.fold(0.0) { s, v -> s + v.toDouble() * v } / a.size)
        assertEquals(1.0, rms(y) / rms(x), 0.001)
        val s16 = runShort(started(eq(true), C.ENCODING_PCM_16BIT), ShortArray(x.size) { Math.round(x[it] * 32768f).toShort() })
        assertTrue("the 16-bit path has nothing left", s16.all { it.toInt() == 0 })
        assertEquals("float", started(eq(true), C.ENCODING_PCM_FLOAT).state()["encoding"])
        assertEquals("s16", started(eq(true), C.ENCODING_PCM_16BIT).state()["encoding"])
    }
}
