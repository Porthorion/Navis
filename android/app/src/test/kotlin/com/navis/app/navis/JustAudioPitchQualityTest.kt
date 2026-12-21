// The vendored classes are package-private, so this suite lives in their package.
package com.ryanheise.just_audio

import androidx.media3.common.C
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.audio.AudioProcessingPipeline
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.exoplayer.audio.DefaultAudioSink
import com.google.common.collect.ImmutableList
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import org.junit.Assert.*
import org.junit.Test

/**
 * BE-33 (#1235): the pitch stage after Media3's Sonic. The real vendored chain runs inside a real
 * Media3 [AudioProcessingPipeline] on the host JVM. Lock-pitch (speed == pitch) leaves Sonic inactive,
 * so those tests are pure, deterministic resampling.
 */
class JustAudioPitchQualityTest {
    private val fullScale = 32768.0

    // ---- rig

    private fun format(rate: Int, channels: Int = 1, encoding: Int = C.ENCODING_PCM_16BIT) =
        AudioProcessor.AudioFormat(rate, channels, encoding)

    private fun equalizer(preampDb: Double = 0.0, enabled: Boolean = false) = NavisEqualizerProcessor(
        mapOf("enabled" to enabled, "autoHeadroom" to false, "preampDb" to preampDb, "filters" to emptyList<Any>()),
    )

    private fun chain(speed: Float = 1f, pitch: Float = 1f): NavisAudioProcessorChain =
        NavisAudioProcessorChain(equalizer()).also { it.applyPlaybackParameters(PlaybackParameters(speed, pitch)) }

    private fun direct(samples: ShortArray): ByteBuffer =
        ByteBuffer.allocateDirect(samples.size * 2).order(ByteOrder.nativeOrder()).also {
            it.asShortBuffer().put(samples)
        }

    private fun directFloat(samples: FloatArray): ByteBuffer =
        ByteBuffer.allocateDirect(samples.size * 4).order(ByteOrder.nativeOrder()).also {
            it.asFloatBuffer().put(samples)
        }

    private fun floatsOf(bytes: ByteArray): FloatArray {
        val f = FloatArray(bytes.size / 4)
        ByteBuffer.wrap(bytes).order(ByteOrder.nativeOrder()).asFloatBuffer().get(f)
        return f
    }

    private fun shortsOf(bytes: ByteArray): ShortArray {
        val s = ShortArray(bytes.size / 2)
        ByteBuffer.wrap(bytes).order(ByteOrder.nativeOrder()).asShortBuffer().get(s)
        return s
    }

    /** A pipeline as the sink drives it: configure, flush, then input and drains. */
    private inner class Rig(processors: Array<AudioProcessor>, val format: AudioProcessor.AudioFormat) {
        val pipeline = AudioProcessingPipeline(ImmutableList.copyOf(processors))
        private val out = ByteArrayOutputStream()

        init {
            pipeline.configure(format)
            pipeline.flush()
        }

        val shorts: ShortArray get() = shortsOf(out.toByteArray())
        val floats: FloatArray get() = floatsOf(out.toByteArray())
        val frames: Int get() = out.size() / (2 * format.channelCount)

        private fun drain() {
            while (true) {
                val b = pipeline.output
                if (!b.hasRemaining()) return
                val bytes = ByteArray(b.remaining())
                b.get(bytes)
                out.write(bytes)
            }
        }

        fun feed(samples: ShortArray, chunkFrames: Int = 4096) {
            val stride = format.channelCount
            var offset = 0
            while (offset < samples.size) {
                val n = min(chunkFrames * stride, samples.size - offset)
                push(direct(samples.copyOfRange(offset, offset + n)))
                offset += n
            }
        }

        fun feedFloat(samples: FloatArray, chunkFrames: Int = 4096) {
            val stride = format.channelCount
            var offset = 0
            while (offset < samples.size) {
                val n = min(chunkFrames * stride, samples.size - offset)
                push(directFloat(samples.copyOfRange(offset, offset + n)))
                offset += n
            }
        }

        private fun push(buffer: ByteBuffer) {
            while (buffer.hasRemaining()) {
                val before = buffer.remaining()
                pipeline.queueInput(buffer)
                drain()
                check(buffer.remaining() < before) { "pipeline made no progress" }
            }
        }

        fun end() {
            pipeline.queueEndOfStream()
            var guard = 0
            while (!pipeline.isEnded) {
                drain()
                check(++guard < 100_000) { "pipeline never ended" }
            }
            drain()
        }

        fun flush() = pipeline.flush()
        fun mark() = out.size() / 2
    }

    private fun lockRig(ratio: Float, rate: Int, channels: Int = 1) =
        NavisAudioProcessorChain(equalizer()).let {
            it.applyPlaybackParameters(PlaybackParameters(ratio, ratio))
            Rig(it.audioProcessors, format(rate, channels))
        }

    private fun render(rig: Rig, input: ShortArray, chunk: Int = 4096): ShortArray {
        rig.feed(input, chunk)
        rig.end()
        return rig.shorts
    }

    private fun lock(ratio: Float, rate: Int, input: ShortArray, chunk: Int = 4096, channels: Int = 1) =
        render(lockRig(ratio, rate, channels), input, chunk)

    // ---- signals and analysis

    private fun tone(f: Double, rate: Int, frames: Int, amp: Double = 0.5, phase: Double = 0.0, from: Long = 0) =
        ShortArray(frames) { (amp * 32767 * sin(2 * PI * f * (from + it) / rate + phase)).roundToInt().toShort() }

    private fun doubles(s: ShortArray, from: Int, n: Int) = DoubleArray(n) { s[from + it].toDouble() }

    private fun fft(re: DoubleArray, im: DoubleArray) {
        val n = re.size
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while (j and bit != 0) { j = j xor bit; bit = bit shr 1 }
            j = j xor bit
            if (i < j) { re[i] = re[j].also { re[j] = re[i] }; im[i] = im[j].also { im[j] = im[i] } }
        }
        var len = 2
        while (len <= n) {
            val ang = -2 * PI / len
            for (i in 0 until n step len) {
                for (k in 0 until len / 2) {
                    val wr = cos(ang * k); val wi = sin(ang * k)
                    val a = i + k; val b = i + k + len / 2
                    val tr = re[b] * wr - im[b] * wi; val ti = re[b] * wi + im[b] * wr
                    re[b] = re[a] - tr; im[b] = im[a] - ti; re[a] += tr; im[a] += ti
                }
            }
            len = len shl 1
        }
    }

    /** Sine-equivalent amplitude per bin in dBFS. Rectangular is exact for a bin-centred tone. */
    private fun spectrumDb(segment: DoubleArray, hann: Boolean): DoubleArray {
        val n = segment.size
        val w = DoubleArray(n) { if (hann) 0.5 - 0.5 * cos(2 * PI * it / n) else 1.0 }
        val re = DoubleArray(n) { segment[it] * w[it] }
        val im = DoubleArray(n)
        fft(re, im)
        val scale = 2 / w.sum()
        return DoubleArray(n / 2 + 1) { 20 * log10(sqrt(re[it] * re[it] + im[it] * im[it]) * scale / fullScale + 1e-12) }
    }

    /** Amplitude at an exact frequency (Hann window), so there is no scalloping loss. */
    private fun amplitudeAt(y: ShortArray, from: Int, n: Int, cyclesPerSample: Double): Double =
        amplitudeAt(doubles(y, 0, y.size), from, n, cyclesPerSample)

    private fun amplitudeAt(y: DoubleArray, from: Int, n: Int, cyclesPerSample: Double): Double {
        var re = 0.0; var im = 0.0; var wsum = 0.0
        for (i in 0 until n) {
            val w = 0.5 - 0.5 * cos(2 * PI * i / n)
            val a = -2 * PI * cyclesPerSample * i
            re += w * y[from + i] * cos(a); im += w * y[from + i] * sin(a); wsum += w
        }
        return 2 * sqrt(re * re + im * im) / wsum
    }

    private fun gainDb(amplitude: Double, reference: Double = 0.5 * 32767) = 20 * log10(amplitude / reference)

    private fun hw(ratio: Double) = min(64, ceil(32 * max(1.0, ratio) - 1e-9).toInt())

    // ---- 1 and 2: null and speed-only stay byte-identical

    @Test fun nullPlaybackSkipsTheStageAndPassesBytesThrough() {
        val resampler = NavisPitchResampler().also { it.configure(format(44100)); it.flush() }
        assertFalse(resampler.isActive)
        val input = tone(1000.0, 44100, 20000)
        val chain = chain(1f, 1f)
        assertEquals(input.toList(), render(Rig(chain.audioProcessors, format(44100)), input).toList())
        assertEquals(1_000_000L, chain.getMediaDuration(1_000_000L))
    }

    @Test fun speedOnlyIsByteIdenticalToStockMedia3() {
        for (speed in floatArrayOf(1.25f, 1.5f, 0.8f)) {
            val input = tone(1000.0, 44100, 30000) + tone(3300.0, 44100, 30000, 0.3)
            val stock = DefaultAudioSink.DefaultAudioProcessorChain()
            stock.applyPlaybackParameters(PlaybackParameters(speed, 1f))
            val expected = render(Rig(stock.audioProcessors + equalizer(), format(44100)), input)
            val ours = chain(speed, 1f)
            assertEquals("speed $speed", expected.toList(), render(Rig(ours.audioProcessors, format(44100)), input).toList())
        }
    }

    // ---- 3: the chain is Sonic at (speed / pitch, 1) then the resampler

    @Test fun pitchOnlyIsSonicTimeStretchThenTheResampler() {
        val input = tone(1000.0, 44100, 30000) + tone(7000.0, 44100, 30000, 0.2)
        val pitch = 0.8f
        val sonic = androidx.media3.common.audio.SonicAudioProcessor().also {
            it.setSpeed(1f / pitch); it.setPitch(1f)
        }
        val resampler = NavisPitchResampler().also { it.setRatio(pitch) }
        val expected = render(Rig(arrayOf(sonic, resampler, equalizer()), format(44100)), input)
        val actual = render(Rig(chain(1f, pitch).audioProcessors, format(44100)), input)
        assertTrue(expected.isNotEmpty())
        assertEquals(expected.toList(), actual.toList())
    }

    // ---- 4: passband. Today's Sonic: -3.2 dB at 15 kHz, lock 1.25.

    @Test fun passbandIsFlatAtEveryRateAndRatio() {
        var worst = 0.0
        for (rate in intArrayOf(44100, 48000, 96000)) for (r in floatArrayOf(0.8f, 0.9f, 1.1f, 1.25f, 1.5f, 2f)) {
            val ratio = r.toDouble()
            val limit = 0.85 * min(rate / 2.0, rate / (2 * ratio))
            for (fraction in doubleArrayOf(0.1, 0.5, 1.0)) {
                val f = fraction * limit
                val frames = ceil((4096 + 16384 + 512) * ratio).toInt() + 1024
                val y = lock(r, rate, tone(f, rate, frames))
                val gain = gainDb(amplitudeAt(y, 4096, 16384, f * ratio / rate))
                worst = max(worst, abs(gain))
                assertEquals("rate $rate ratio $r tone $f Hz", 0.0, gain, 0.2)
            }
        }
        println("BE33 passband worst |gain| = %.3f dB".format(worst))
    }

    // ---- 5: aliasing and images

    @Test fun aboveNyquistTargetsAreRemovedNotAliased() {
        var worst = -300.0
        for (rate in intArrayOf(44100, 48000, 96000)) for (r in floatArrayOf(1.1f, 1.25f, 1.5f, 2f)) {
            val f = 0.98 * rate / 2
            val y = lock(r, rate, tone(f, rate, ceil((4096 + 16384 + 512) * r.toDouble()).toInt() + 1024))
            val spectrum = spectrumDb(doubles(y, 4096, 16384), hann = true)
            val peak = spectrum.drop(2).max()
            worst = max(worst, peak)
            assertTrue("rate $rate ratio $r leaves ${"%.1f".format(peak)} dBFS", peak < -90)
        }
        println("BE33 alias worst spur = %.1f dBFS".format(worst))
    }

    @Test fun imagesStayBelowMinus90WhenPitchingDown() {
        var worst = -300.0
        val n = 16384
        for (rate in intArrayOf(44100, 48000, 96000)) for (r in floatArrayOf(0.8f, 0.9f)) {
            val ratio = r.toDouble()
            val k = (0.4 * ratio * n).roundToInt() // output bin; the input tone sits near 0.8 x Nyquist
            val f = k.toDouble() * rate / n / ratio
            val y = lock(r, rate, tone(f, rate, ceil((4096 + n + 512) / 1.0 * ratio).toInt() + 1024))
            val spectrum = spectrumDb(doubles(y, 4096, n), hann = false)
            val spur = spectrum.indices.filter { it != k && it > 2 }.maxOf { spectrum[it] }
            worst = max(worst, spur)
            assertEquals("tone level", -6.02, spectrum[k], 0.25)
            assertTrue("rate $rate ratio $r leaves ${"%.1f".format(spur)} dBFS", spur < -90)
        }
        println("BE33 image worst spur = %.1f dBFS".format(worst))
    }

    // ---- float (#1428 P2): the same stage on PCM_FLOAT, same thresholds

    private fun lockFloat(ratio: Float, rate: Int, input: FloatArray): FloatArray {
        val c = chain(ratio, ratio)
        val rig = Rig(c.audioProcessors, format(rate, 1, C.ENCODING_PCM_FLOAT))
        assertEquals(C.ENCODING_PCM_FLOAT, rig.pipeline.outputAudioFormat.encoding)
        rig.feedFloat(input)
        rig.end()
        return rig.floats
    }

    @Test fun floatPitchMatchesTheS16StageWithinOneLsb() {
        for (rate in intArrayOf(44100, 96000)) for (r in floatArrayOf(0.8f, 1.25f, 2f)) {
            val s16 = tone(3000.0, rate, 30000)
            val expected = lock(r, rate, s16)
            val actual = lockFloat(r, rate, FloatArray(s16.size) { s16[it] / 32768f })
            assertEquals("rate $rate ratio $r", expected.size, actual.size)
            var worst = 0.0
            for (i in expected.indices) worst = max(worst, abs(expected[i] - actual[i] * fullScale))
            assertTrue("rate $rate ratio $r worst ${"%.3f".format(worst)} LSB", worst <= 1.0)
        }
    }

    @Test fun floatPassbandAndAliasingMeetTheS16Thresholds() {
        var worstGain = 0.0
        var worstSpur = -300.0
        for (rate in intArrayOf(44100, 48000, 96000)) for (r in floatArrayOf(0.8f, 1.25f, 1.5f, 2f)) {
            val ratio = r.toDouble()
            val f = 0.85 * min(rate / 2.0, rate / (2 * ratio)) * 0.5
            val frames = ceil((4096 + 16384 + 512) * ratio).toInt() + 1024
            val y = lockFloat(r, rate, FloatArray(frames) { (0.5 * sin(2 * PI * f * it / rate)).toFloat() })
            val yd = DoubleArray(y.size) { y[it] * fullScale }
            val gain = gainDb(amplitudeAt(yd, 4096, 16384, f * ratio / rate))
            worstGain = max(worstGain, abs(gain))
            assertEquals("passband rate $rate ratio $r", 0.0, gain, 0.2)
            if (r >= 1.1f) { // above Nyquist once resampled: must vanish, not alias
                val high = 0.98 * rate / 2
                val ya = lockFloat(r, rate, FloatArray(frames) { (0.5 * sin(2 * PI * high * it / rate)).toFloat() })
                val peak = spectrumDb(DoubleArray(16384) { ya[4096 + it] * fullScale }, hann = true).drop(2).max()
                worstSpur = max(worstSpur, peak)
                assertTrue("rate $rate ratio $r leaves ${"%.1f".format(peak)} dBFS", peak < -90)
            }
        }
        println("BE33 float passband worst |gain| = %.3f dB, alias worst spur = %.1f dBFS".format(worstGain, worstSpur))
    }

    @Test fun floatKeepsTonesBelowTheS16Floor() {
        val amp = 0.2 / 32768 // a fifth of an LSB: the s16 stage rounds it away
        val y = lockFloat(1.25f, 48000, FloatArray(30000) { (amp * sin(2 * PI * 1000.0 * it / 48000)).toFloat() })
        val gain = gainDb(amplitudeAt(DoubleArray(y.size) { y[it] * fullScale }, 4096, 16384, 1000.0 * 1.25 / 48000), 0.2)
        assertEquals(0.0, gain, 0.2)
    }

    // ---- 6: multitone noise plus distortion. Today's Sonic: -23.6 dB at lock 1.25.

    @Test fun multitoneNoiseAndDistortionStaysAtTheS16Floor() {
        val rate = 44100
        val n = 32768
        for (r in floatArrayOf(1.25f, 1.5f)) {
            val ratio = r.toDouble()
            val random = java.util.Random(1)
            val toneBins = HashSet<Int>()
            val inputs = ArrayList<Pair<Double, Double>>()
            for (i in 0 until 24) {
                val target = 100 * (160.0).pow(i / 23.0)
                val out = target * ratio
                if (out < 0.98 * rate / 2) {
                    val k = (out / rate * n).roundToInt()
                    toneBins += k
                    inputs += k.toDouble() * rate / (n * ratio) to random.nextDouble() * 6.3
                } else {
                    inputs += target to random.nextDouble() * 6.3 // above Nyquist once resampled: must vanish
                }
            }
            val frames = ceil((4096 + n + 512) * ratio).toInt() + 1024
            val amp = 10.0.pow(-36 / 20.0) * 32767
            val x = ShortArray(frames) { i ->
                inputs.sumOf { (f, p) -> amp * sin(2 * PI * f * i / rate + p) }.roundToInt().toShort()
            }
            val y = lock(r, rate, x)
            val spectrum = spectrumDb(doubles(y, 4096, n), hann = false)
            val lo = (20.0 / rate * n).toInt(); val hi = (min(20000.0, 0.98 * rate / 2) / rate * n).toInt()
            var tonePower = 0.0; var noisePower = 0.0
            for (b in lo..hi) {
                val p = 10.0.pow(spectrum[b] / 10)
                if (b in toneBins) tonePower += p else noisePower += p
            }
            val ndr = 10 * log10(noisePower / tonePower)
            println("BE33 multitone lock %.2f N+D = %.1f dB".format(ratio, ndr))
            assertTrue("lock $r N+D ${"%.1f".format(ndr)} dB", ndr <= -70)
        }
    }

    // ---- 7: length, chunking

    @Test fun lengthFollowsTheRatioWithASmallHeldBackTail() {
        for (r in floatArrayOf(0.8f, 1.25f, 2f)) {
            val ratio = r.toDouble(); val h = hw(ratio)
            val n = 100_000
            val single = lock(r, 44100, tone(1000.0, 44100, n))
            val low = floor(n / ratio).toInt() - ceil((h + 1) / ratio).toInt() - 1
            assertTrue("ratio $r: ${single.size} not in [$low, ${floor(n / ratio) + 1}]",
                single.size in low..(floor(n / ratio).toInt() + 1))
            assertEquals(floor((n - 1 - h) / ratio) + 1, single.size.toDouble(), 1.0)
            // A|B drained and carried is the same length as one stream.
            val a = 60_001
            val rig = lockRig(r, 44100)
            rig.feed(tone(1000.0, 44100, a)); rig.end(); rig.flush()
            rig.feed(tone(1000.0, 44100, n - a, from = a.toLong())); rig.end()
            assertEquals("ratio $r", single.size, rig.shorts.size)
        }
    }

    @Test fun outputIsIndependentOfInputChunking() {
        for (r in floatArrayOf(0.8f, 1.25f, 2f)) {
            val x = tone(1000.0, 44100, 40_000) + tone(9000.0, 44100, 40_000, 0.2)
            val reference = lock(r, 44100, x, 4096)
            for (chunk in intArrayOf(1000, 777, 13, 8191)) {
                assertEquals("ratio $r chunk $chunk", reference.toList(), lock(r, 44100, x, chunk).toList())
            }
        }
    }

    // ---- 8, 9 and the three sink flush sequences

    private fun split(ratio: Float, drain: Boolean) = run {
        val x = tone(1000.0, 44100, 30_000, 0.5, 0.3)
        val a = 10_037
        val whole = lock(ratio, 44100, x)
        val rig = lockRig(ratio, 44100)
        rig.feed(x.copyOfRange(0, a))
        if (drain) rig.end()
        rig.flush()
        rig.feed(x.copyOfRange(a, x.size)); rig.end()
        whole to rig.shorts
    }

    @Test fun gaplessJoinIsSampleContinuous() { // drain, flush: the sink's gapless join
        for (r in floatArrayOf(1.25f, 0.8f, 1.5f)) {
            val (whole, joined) = split(r, drain = true)
            assertEquals(whole.size, joined.size)
            val worst = whole.indices.maxOf { abs(whole[it] - joined[it]) }
            assertTrue("ratio $r differs by $worst LSB", worst <= 1)
        }
    }

    @Test fun seekClearsHistoryAndPhase() { // flush with no drain, then a second flush at the next buffer
        for (r in floatArrayOf(1.25f, 0.8f)) {
            val b = tone(440.0, 44100, 12_000, 0.4, 1.0)
            val fresh = lock(r, 44100, b)
            for (flushes in 1..2) {
                val rig = lockRig(r, 44100)
                rig.feed(tone(1000.0, 44100, 9_000))
                repeat(flushes) { rig.flush() }
                val seekMark = rig.mark()
                rig.feed(b); rig.end()
                assertEquals("ratio $r flushes $flushes", fresh.toList(), rig.shorts.drop(seekMark).toList())
            }
        }
    }

    @Test fun queueEndThenNewItemDoesNotLeakTheOldTail() { // drain, flush, flush: B equals a fresh render
        for (r in floatArrayOf(1.25f, 0.8f)) {
            val b = tone(440.0, 44100, 12_000, 0.4, 1.0)
            val fresh = lock(r, 44100, b)
            val rig = lockRig(r, 44100)
            rig.feed(tone(1000.0, 44100, 9_000)); rig.end()
            rig.flush(); rig.flush()
            val mark = rig.mark()
            rig.feed(b); rig.end()
            assertEquals("ratio $r", fresh.toList(), rig.shorts.drop(mark).toList())
        }
    }

    @Test fun seekAfterQueueEndDropsTheTailThroughTheRendererReset() {
        // Queue end drains once; the seek's single flush is then identical to a gapless join, except that
        // NavisAudioRenderer.onPositionReset calls dropPendingStreams() first (Media3 1.4.1 javap, same in 1.11.2:
        // MediaCodecAudioRenderer.onPositionReset -> super, then AudioSink.flush()).
        for (r in floatArrayOf(1.25f, 0.8f)) {
            val b = tone(440.0, 44100, 12_000, 0.4, 1.0)
            val fresh = lock(r, 44100, b)
            val eq = equalizer()
            val chain = NavisAudioProcessorChain(eq).also { it.applyPlaybackParameters(PlaybackParameters(r, r)) }
            val rig = Rig(chain.audioProcessors, format(44100))
            rig.feed(tone(1000.0, 44100, 9_000)); rig.end()
            eq.dropPendingStreams(); rig.flush()
            val mark = rig.mark()
            rig.feed(b); rig.end()
            assertEquals("ratio $r", fresh.toList(), rig.shorts.drop(mark).toList())
            // Without the renderer's reset the same sequence is a gapless join: the tail carries (pinned).
            val joined = NavisAudioProcessorChain(equalizer()).also { it.applyPlaybackParameters(PlaybackParameters(r, r)) }
            val rig2 = Rig(joined.audioProcessors, format(44100))
            rig2.feed(tone(1000.0, 44100, 9_000)); rig2.end(); rig2.flush()
            val mark2 = rig2.mark()
            rig2.feed(b); rig2.end()
            assertTrue("ratio $r", rig2.shorts.size - mark2 > fresh.size)
        }
    }

    @Test fun configureWithDataInFlightLeavesTheOldStreamUntouched() {
        val a = tone(1000.0, 44100, 20_000)
        val stereo = ShortArray(24_000) { tone(2000.0, 48000, 12_000)[it / 2] }
        fun pushed(p: NavisPitchResampler, parts: List<ShortArray>): ShortArray {
            val out = ByteArrayOutputStream()
            for (part in parts) {
                p.queueInput(direct(part))
                p.output.let { b -> ByteArray(b.remaining()).also { b.get(it); out.write(it) } }
            }
            p.queueEndOfStream()
            p.output.let { b -> ByteArray(b.remaining()).also { b.get(it); out.write(it) } }
            return shortsOf(out.toByteArray())
        }
        val expectedOld = NavisPitchResampler().also { it.setRatio(1.25f); it.configure(format(44100)); it.flush() }
            .let { pushed(it, listOf(a.copyOfRange(0, 9000), a.copyOfRange(9000, a.size))) }
        val expectedNew = NavisPitchResampler().also { it.setRatio(1.25f); it.configure(format(48000, 2)); it.flush() }
            .let { pushed(it, listOf(stereo)) }

        val p = NavisPitchResampler().also { it.setRatio(1.25f); it.configure(format(44100)); it.flush() }
        val got = ByteArrayOutputStream()
        fun take() = p.output.let { b -> ByteArray(b.remaining()).also { b.get(it); got.write(it) } }
        p.queueInput(direct(a.copyOfRange(0, 9000))); take()
        p.configure(format(48000, 2)) // the sink configures the next track before the drain
        p.queueInput(direct(a.copyOfRange(9000, a.size))); take()
        p.queueEndOfStream(); take()
        assertEquals(expectedOld.toList(), shortsOf(got.toByteArray()).toList())
        p.flush() // new format: clear and reallocate here
        got.reset()
        p.queueInput(direct(stereo)); take(); p.queueEndOfStream(); take()
        assertEquals(expectedNew.toList(), shortsOf(got.toByteArray()).toList())
    }

    // ---- 10: ratio changes without configure(), through a real pipeline

    private fun runChain(rig: Rig, chain: NavisAudioProcessorChain, speed: Float, pitch: Float) {
        rig.end()
        chain.applyPlaybackParameters(PlaybackParameters(speed, pitch))
        rig.flush() // drain, applyPlaybackParameters, flush: no configure
    }

    @Test fun lockTurnedOnMidTrackBringsTheStageIn() {
        val chain = chain(1f, 1f)
        val rig = Rig(chain.audioProcessors, format(44100))
        val a = tone(1000.0, 44100, 8000)
        rig.feed(a)
        runChain(rig, chain, 1.25f, 1.25f)
        assertEquals(a.toList(), rig.shorts.toList()) // null so far: byte-identical
        val b = tone(1000.0, 44100, 30_000)
        val mark = rig.mark()
        rig.feed(b); rig.end()
        val out = rig.shorts.drop(mark).toShortArray()
        assertEquals(lock(1.25f, 44100, b).toList(), out.toList())
        assertEquals(0.0, gainDb(amplitudeAt(out, 4096, 16384, 1250.0 / 44100)), 0.2)
    }

    @Test fun lockTurnedOffRestoresTheByteIdenticalNull() {
        val chain = chain(1.25f, 1.25f)
        val rig = Rig(chain.audioProcessors, format(44100))
        rig.feed(tone(1000.0, 44100, 8000))
        runChain(rig, chain, 1f, 1f)
        val mark = rig.mark()
        val b = tone(1000.0, 44100, 9000, 0.3)
        rig.feed(b); rig.end()
        assertEquals(b.toList(), rig.shorts.drop(mark).toList())
    }

    @Test fun ratioChangeAcrossADrainHasNoClick() {
        val chain = chain(1.25f, 1.25f)
        val rig = Rig(chain.audioProcessors, format(44100))
        val x = tone(1000.0, 44100, 70_000)
        rig.feed(x.copyOfRange(0, 30_000))
        runChain(rig, chain, 0.8f, 0.8f)
        val cut = rig.mark()
        rig.feed(x.copyOfRange(30_000, x.size)); rig.end()
        val y = rig.shorts
        val inputStep = (1 until x.size).maxOf { abs(x[it] - x[it - 1]) }
        val outputStep = (1 until y.size).maxOf { abs(y[it] - y[it - 1]) }
        // The passband ripple allows about 0.13 dB, so the bound is the input slope x ratio x 1.03.
        assertTrue("step $outputStep > ${inputStep * 1.25 * 1.03 + 2}", outputStep <= inputStep * 1.25 * 1.03 + 2)
        val atCut = (cut - 60 until cut + 60).maxOf { abs(y[it] - y[it - 1]) }
        assertTrue("step $atCut at the change", atCut <= inputStep * 1.25 * 1.03 + 2)
        // The tail runs at the new ratio, with the new (wider-cutoff) table.
        assertEquals(0.0, gainDb(amplitudeAt(y, y.size - 16384 - 64, 16384, 800.0 / 44100)), 0.2)
    }

    // ---- review fixes: chain contract, kernel cap, DC

    private fun resamplerOf(chain: NavisAudioProcessorChain) =
        chain.audioProcessors.filterIsInstance<NavisPitchResampler>().single()

    @Test fun applyPlaybackParametersReturnsTheRequestedParameters() {
        // The sink's position fallback uses the returned speed, so Sonic's (s / p, 1) must not leak out.
        for ((s, p) in listOf(1.25f to 1.25f, 1f to 0.8f, 1.5f to 1f, 1.5f to 0.8f, 1f to 1f)) {
            val chain = NavisAudioProcessorChain(equalizer())
            assertEquals(PlaybackParameters(s, p), chain.applyPlaybackParameters(PlaybackParameters(s, p)))
        }
    }

    @Test fun resamplerRunsAfterSonicAndBeforeTheEqualizer() {
        val eq = equalizer()
        val processors = NavisAudioProcessorChain(eq).audioProcessors.toList()
        assertSame(eq, processors.last())
        val resampler = processors.indexOfFirst { it is NavisPitchResampler }
        assertEquals(processors.size - 2, resampler)
        assertTrue(processors.indexOfFirst { it is androidx.media3.common.audio.SonicAudioProcessor } in 0 until resampler)
    }

    @Test fun kernelIsCappedAt128TapsAndStaysSaneAboveTwoOctaves() {
        val rate = 44100
        for (r in floatArrayOf(0.5f, 0.8f, 1.25f, 2f, 4f, 8f)) {
            val chain = chain(r, r)
            val rig = Rig(chain.audioProcessors, format(rate))
            val taps = resamplerOf(chain).tapCount()
            assertTrue("ratio $r: $taps taps", taps in 64..128)
            assertEquals("ratio $r", min(128, 2 * ceil(32 * max(1.0, r.toDouble()) - 1e-9).toInt()), taps)
            if (r < 4f) continue
            val ratio = r.toDouble()
            val frames = ceil((4096 + 16384 + 512) * ratio).toInt() + 1024
            val pass = 0.5 * 0.91 * rate / ratio * 0.6 // inside the cutoff
            val y = render(rig, tone(pass, rate, frames))
            val gain = gainDb(amplitudeAt(y, 4096, 16384, pass * ratio / rate))
            assertEquals("ratio $r passband", 0.0, gain, 0.5)
            // Above the cutoff the 128 taps still remove the tone (the stopband is weaker than at ratio 2).
            val stop = 2 * 0.5 * 0.91 * rate / ratio // twice the cutoff
            val z = lock(r, rate, tone(stop, rate, frames))
            val worst = spectrumDb(doubles(z, 4096, 16384), hann = true).drop(2).max()
            println("BE33 ratio $r pass %.2f dB, stop at 2x cutoff leaves %.1f dBFS".format(gain, worst))
            assertTrue("ratio $r leaves $worst dBFS", worst < -80)
        }
    }

    @Test fun constantInputKeepsUnityDcAndRounds() { // pins the unity-DC normalisation and Math.round
        for (level in shortArrayOf(10000, -7777, 3, 32767, -32768)) for (r in floatArrayOf(0.8f, 1.25f, 2f, 4f)) {
            val y = lock(r, 44100, ShortArray(20_000) { level })
            assertTrue("ratio $r: ${y.size} frames", y.size > 10_000 / r)
            // Every output frame, the first ones included: the history starts from the first frame, not zeros.
            assertTrue("level $level ratio $r: ${y.toSet()}", y.all { it == level })
        }
    }

    // ---- 11: position

    @Test fun mediaDurationComposesBothStages() {
        fun media(speed: Float, pitch: Float, playoutUs: Long) =
            chain(speed, pitch).also { Rig(it.audioProcessors, format(44100)) }.getMediaDuration(playoutUs).toDouble()
        assertEquals(2_500_000.0, media(1.25f, 1.25f, 2_000_000), 1000.0) // lock: resampler only
        assertEquals(2_000_000.0, media(1f, 0.8f, 2_000_000), 1000.0) // pitch only: x0.8 then Sonic x1.25
        assertEquals(3_000_000.0, media(1.5f, 1f, 2_000_000), 1000.0) // speed only: Sonic
        assertEquals(3_000_000.0, media(1.5f, 0.8f, 2_000_000), 1000.0) // both
        assertEquals(1_000_000.0, media(1f, 1f, 1_000_000), 0.0)
        val semitones = 2.0.pow(3 / 12.0).toFloat()
        assertEquals((1_000_000 * semitones.toDouble()).toLong(),
            NavisPitchResampler().also { it.setRatio(semitones) }.getMediaDuration(1_000_000))
    }

    @Test fun tenMinutesAtThreeSemitonesStaysOnTheRatio() {
        val rate = 48000
        val r = 2.0.pow(3 / 12.0).toFloat()
        val ratio = r.toDouble()
        val n = 10 * 60 * rate.toLong()
        val resampler = NavisPitchResampler().also { it.setRatio(r); it.configure(format(rate)); it.flush() }
        val chunk = tone(1000.0, rate, 4800)
        var produced = 0L
        var fed = 0L
        while (fed < n) {
            resampler.queueInput(direct(chunk))
            produced += resampler.output.remaining() / 2
            fed += chunk.size
        }
        resampler.queueEndOfStream()
        produced += resampler.output.remaining() / 2
        assertEquals(n, fed)
        val h = hw(ratio)
        assertEquals(floor((n - 1 - h) / ratio) + 1, produced.toDouble(), 1.0)
        assertTrue(produced in (floor(n / ratio).toLong() - ceil((h + 1) / ratio).toLong() - 1)..(floor(n / ratio).toLong() + 1))
        // Media time of the output, within 1 ms of the input time consumed.
        val playoutUs = produced * 1_000_000L / rate
        val mediaUs = resampler.getMediaDuration(playoutUs)
        val inputUs = n * 1_000_000L / rate
        assertTrue("media $mediaUs vs input $inputUs", abs(mediaUs - inputUs) <= 1000)
    }

    @Test fun impulseComesOutAtTheMappedPositionWithASymmetricResponse() {
        for (r in floatArrayOf(1.25f, 0.75f, 2f)) { // exact in float, so k / r is an integer
            val ratio = r.toDouble()
            val k = 6000
            val x = ShortArray(14_000).also { it[k] = 20_000 }
            val y = lock(r, 44100, x)
            val peak = y.indices.maxByOrNull { y[it].toInt() }!!
            assertEquals("ratio $r", k / ratio, peak.toDouble(), 1.0)
            val centre = (k / ratio).roundToInt()
            for (m in 1..40) assertEquals("ratio $r +-$m", y[centre - m].toDouble(), y[centre + m].toDouble(), 2.0)
        }
        // A fractional target: the peak is still at k / r.
        val r = 2.0.pow(3 / 12.0).toFloat()
        val y = lock(r, 44100, ShortArray(12_000).also { it[5001] = 20_000 })
        assertEquals(5001 / r.toDouble(), y.indices.maxByOrNull { y[it].toInt() }!!.toDouble(), 1.0)
    }

    // ---- 12: channels

    @Test fun channelsStayIndependent() {
        for (channels in intArrayOf(2, 6)) {
            val rate = 48000
            val frames = 20_000
            val perChannel = List(channels) { tone(500.0 * (it + 1), rate, frames, 0.4) }
            val interleaved = ShortArray(frames * channels) { perChannel[it % channels][it / channels] }
            val out = lock(1.25f, rate, interleaved, channels = channels)
            for (c in 0 until channels) {
                val mono = lock(1.25f, rate, perChannel[c])
                assertEquals(mono.size, out.size / channels)
                assertEquals("channel $c of $channels", mono.toList(), List(mono.size) { out[it * channels + c] })
            }
        }
    }

    // ---- 13: the limiter downstream

    @Test fun limiterAtPitch125DoesNotClipOrThrow() {
        val eq = equalizer(preampDb = 12.0, enabled = true)
        val chain = NavisAudioProcessorChain(eq)
        chain.applyPlaybackParameters(PlaybackParameters(1f, 1.25f))
        val rig = Rig(chain.audioProcessors, format(44100))
        rig.feed(tone(1000.0, 44100, 40_000, 0.9)); rig.end()
        assertTrue(rig.frames > 30_000)
        assertEquals(0L, eq.state()["boostClipSamples"])
    }
}
