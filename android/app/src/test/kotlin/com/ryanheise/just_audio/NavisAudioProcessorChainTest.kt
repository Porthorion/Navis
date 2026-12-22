// The vendored classes are package-private, so this suite lives in their package.
package com.ryanheise.just_audio

import androidx.media3.common.C
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.audio.AudioProcessingPipeline
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.SonicAudioProcessor
import com.google.common.collect.ImmutableList
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import org.junit.Assert.*
import org.junit.Test

/**
 * #1428 P2: the chain is a bare Sonic, the pitch stage and the EQ. Silence skipping (16-bit only,
 * and never applied by Navis) left it, so a float format configures end to end.
 */
class NavisAudioProcessorChainTest {
    private val rate = 48000

    private fun chain(speed: Float, pitch: Float) = NavisAudioProcessorChain(
        NavisEqualizerProcessor(mapOf("enabled" to false, "autoHeadroom" to false, "preampDb" to 0.0, "filters" to emptyList<Any>())),
    ).also { it.applyPlaybackParameters(PlaybackParameters(speed, pitch)) }

    private fun input(encoding: Int, frames: Int): ByteBuffer {
        val bytes = if (encoding == C.ENCODING_PCM_FLOAT) 4 else 2
        val b = ByteBuffer.allocateDirect(frames * 2 * bytes).order(ByteOrder.nativeOrder())
        for (f in 0 until frames) for (c in 0 until 2) {
            val v = 0.4 * sin(2 * PI * 440.0 * (c + 1) * f / rate)
            if (bytes == 4) b.putFloat(v.toFloat()) else b.putShort((v * 32767).toInt().toShort())
        }
        return b.flip() as ByteBuffer
    }

    /** The sink's sequence: configure, flush, queue everything, end of stream, drain. Returns the playout in frames. */
    private fun play(chain: NavisAudioProcessorChain, encoding: Int, frames: Int): Pair<AudioProcessingPipeline, Long> {
        val pipeline = AudioProcessingPipeline(ImmutableList.copyOf(chain.audioProcessors))
        val out = pipeline.configure(AudioProcessor.AudioFormat(rate, 2, encoding))
        assertEquals("a processor outputs the encoding it receives", encoding, out.encoding)
        pipeline.flush()
        val buffer = input(encoding, frames)
        var bytes = 0L
        fun drain() {
            while (true) {
                val b = pipeline.output
                if (!b.hasRemaining()) return
                bytes += b.remaining()
                b.position(b.limit())
            }
        }
        while (buffer.hasRemaining()) { pipeline.queueInput(buffer); drain() }
        pipeline.queueEndOfStream()
        var guard = 0
        while (!pipeline.isEnded) { drain(); check(++guard < 100_000) }
        drain()
        return pipeline to bytes / (2L * if (encoding == C.ENCODING_PCM_FLOAT) 4 else 2)
    }

    private fun playoutUs(frames: Long) = frames * 1_000_000L / rate

    @Test fun floatConfiguresAtSpeedAndPitchWithoutAnUnhandledFormat() {
        val c = chain(1.25f, 0.9f)
        val (pipeline, frames) = play(c, C.ENCODING_PCM_FLOAT, rate * 2)
        assertEquals(C.ENCODING_PCM_FLOAT, pipeline.outputAudioFormat.encoding)
        assertTrue(frames > 0)
    }

    @Test fun mediaDurationIsTheSameForFloatAndSixteenBit() {
        for ((speed, pitch) in listOf(1.25f to 0.9f, 1.5f to 1.2f, 1f to 1f, 0.8f to 1f)) {
            val c16 = chain(speed, pitch)
            val f16 = play(c16, C.ENCODING_PCM_16BIT, rate * 2).second
            val cf = chain(speed, pitch).also { play(it, C.ENCODING_PCM_FLOAT, rate * 2) }
            val playout = playoutUs(f16)
            assertEquals("speed $speed pitch $pitch", c16.getMediaDuration(playout), cf.getMediaDuration(playout))
        }
    }

    /** 1.5x speed and pitch 1.2 keep position tracking: the playout maps back to the 2 s of input. */
    @Test fun floatKeepsPositionTrackingAtOnePointFiveXAndPitchOnePointTwo() {
        val c = chain(1.5f, 1.2f)
        val (_, frames) = play(c, C.ENCODING_PCM_FLOAT, rate * 2)
        val media = c.getMediaDuration(playoutUs(frames))
        assertEquals("media position of the whole playout", 2_000_000.0, media.toDouble(), 40_000.0)
        val half = c.getMediaDuration(playoutUs(frames) / 2)
        assertEquals("half the playout is half the media", 1_000_000.0, half.toDouble(), 40_000.0)
    }

    @Test fun silenceSkippingIsGone() {
        val c = chain(1f, 1f)
        assertFalse(c.audioProcessors.any { it.javaClass.simpleName.contains("Silence") })
        assertTrue(c.audioProcessors.first() is SonicAudioProcessor)
        assertFalse(c.applySkipSilenceEnabled(true))
        assertEquals(0L, c.skippedOutputFrameCount)
        assertEquals(1_000_000L, c.getMediaDuration(1_000_000L)) // null playback: Sonic inactive
        val applied = c.applyPlaybackParameters(PlaybackParameters(1.5f, 1.2f))
        assertEquals(1.5f, applied.speed, 0f)
        assertEquals(1.2f, applied.pitch, 0f)
    }
}
