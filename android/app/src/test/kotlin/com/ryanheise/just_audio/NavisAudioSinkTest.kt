// The vendored classes are package-private, so this suite lives in their package.
package com.ryanheise.just_audio

import android.media.AudioFormat as PlatformAudioFormat
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackParameters
import androidx.media3.exoplayer.audio.AudioOutput
import androidx.media3.exoplayer.audio.AudioOutputProvider
import androidx.media3.exoplayer.audio.AudioSink
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

/**
 * #1428 P3: the vendored sink runs the Navis chain on float output, keeps Media3's position bookkeeping at speed and
 * pitch, and rejects float once, process-wide, when the output refuses it. The real sink and chain run on the host
 * JVM against a fake output; no AudioTrack, no device.
 */
class NavisAudioSinkTest {
    private val rate = 48000

    @Before @After fun resetTheProcessWideFlag() { NavisAudioSink.floatRejected = false }

    /** A fake audio output: float and 16-bit accepted unless [rejectFloat]; records every byte written. */
    private inner class FakeProvider(var failuresLeft: Int = 0, var rejectFloat: Boolean = false) : AudioOutputProvider {
        val configs = mutableListOf<AudioOutputProvider.OutputConfig>()
        val written = java.io.ByteArrayOutputStream()
        var writtenFrames = 0L
        var frameSize = 0
        var backpressure = 0 // writes refused before the output accepts again
        override fun getFormatSupport(c: AudioOutputProvider.FormatConfig): AudioOutputProvider.FormatSupport {
            val e = c.format.pcmEncoding
            val level = when {
                e == C.ENCODING_PCM_16BIT -> AudioOutputProvider.FORMAT_SUPPORTED_DIRECTLY
                e == C.ENCODING_PCM_FLOAT && c.enableHighResolutionPcmOutput -> AudioOutputProvider.FORMAT_SUPPORTED_DIRECTLY
                else -> AudioOutputProvider.FORMAT_SUPPORTED_WITH_TRANSCODING
            }
            return AudioOutputProvider.FormatSupport.Builder().setFormatSupportLevel(level).build()
        }
        override fun getOutputConfig(c: AudioOutputProvider.FormatConfig): AudioOutputProvider.OutputConfig =
            AudioOutputProvider.OutputConfig.Builder()
                .setEncoding(c.format.pcmEncoding).setSampleRate(c.format.sampleRate)
                .setChannelMask(PlatformAudioFormat.CHANNEL_OUT_STEREO).setBufferSize(rate * 8 * 4).build()
        override fun getAudioOutput(config: AudioOutputProvider.OutputConfig): AudioOutput {
            if ((rejectFloat && config.encoding == C.ENCODING_PCM_FLOAT) || failuresLeft > 0) {
                if (failuresLeft > 0) failuresLeft--
                throw AudioOutputProvider.InitializationException()
            }
            configs += config
            frameSize = if (config.encoding == C.ENCODING_PCM_FLOAT) 8 else 4
            return object : AudioOutput {
                override fun play() {}
                override fun pause() {}
                override fun write(buffer: ByteBuffer, encodedAccessUnitCount: Int, presentationTimeUs: Long): Boolean {
                    if (backpressure > 0) { backpressure--; return false }
                    val bytes = ByteArray(buffer.remaining()); buffer.get(bytes); written.write(bytes)
                    writtenFrames += bytes.size / frameSize
                    return true
                }
                override fun flush() {}
                override fun stop() {}
                override fun release() {}
                override fun setVolume(volume: Float) {}
                override fun isOffloadedPlayback() = false
                override fun getAudioSessionId() = 1
                override fun getSampleRate() = rate
                override fun getBufferSizeInFrames() = rate.toLong()
                override fun getPositionUs() = writtenFrames * 1_000_000L / rate
                override fun getPlaybackParameters() = PlaybackParameters.DEFAULT
                override fun isStalled() = false
                override fun addListener(listener: AudioOutput.Listener) {}
                override fun removeListener(listener: AudioOutput.Listener) {}
                override fun setPlaybackParameters(playbackParams: PlaybackParameters) {}
                override fun setOffloadDelayPadding(delayInFrames: Int, paddingInFrames: Int) {}
                override fun setOffloadEndOfStream() {}
                override fun attachAuxEffect(effectId: Int) {}
                override fun setAuxEffectSendLevel(level: Float) {}
                override fun setPreferredDevice(preferredDevice: android.media.AudioDeviceInfo?) {}
            }
        }
        override fun addListener(listener: AudioOutputProvider.Listener) {}
        override fun removeListener(listener: AudioOutputProvider.Listener) {}
        override fun release() {}
        fun floats(): FloatArray {
            val b = ByteBuffer.wrap(written.toByteArray()).order(ByteOrder.nativeOrder())
            return FloatArray(b.remaining() / 4) { b.getFloat() }
        }
    }

    private fun eq(filters: List<Map<String, Any>> = emptyList()) = NavisEqualizerProcessor(
        mapOf("enabled" to filters.isNotEmpty(), "autoHeadroom" to false, "preampDb" to 0.0, "filters" to filters),
    )

    private fun sink(provider: FakeProvider, float: Boolean = true, eq: NavisEqualizerProcessor = eq()) =
        NavisAudioSink.Builder(android.content.ContextWrapper(null))
            .setAudioOutputProvider(provider)
            .setEnableFloatOutput(float)
            .setAudioProcessorChain(NavisAudioProcessorChain(eq))
            .build()

    private fun format(encoding: Int) = Format.Builder().setSampleMimeType(MimeTypes.AUDIO_RAW).setPcmEncoding(encoding)
        .setChannelCount(2).setSampleRate(rate).build()

    private fun configure(sink: NavisAudioSink, encoding: Int) =
        sink.configure(AudioSink.AudioSinkConfig.Builder(format(encoding)).build())

    /** [seconds] of a stereo sine at [amp] (fraction of full scale), as 24-bit or 16-bit little-endian PCM. */
    private fun sine(encoding: Int, seconds: Int, amp: Double = 0.4, hz: Double = 1000.0): ByteBuffer {
        val bytes = if (encoding == C.ENCODING_PCM_24BIT) 3 else 2
        val b = ByteBuffer.allocateDirect(rate * seconds * 2 * bytes).order(ByteOrder.LITTLE_ENDIAN)
        for (f in 0 until rate * seconds) for (c in 0 until 2) {
            val v = amp * sin(2 * PI * hz * f / rate)
            if (bytes == 3) {
                val s = (v * 8388607).toInt()
                b.put(s.toByte()).put((s shr 8).toByte()).put((s shr 16).toByte())
            } else b.putShort((v * 32767).toInt().toShort())
        }
        return b.flip() as ByteBuffer
    }

    private fun play(sink: NavisAudioSink, buffer: ByteBuffer) {
        var guard = 0
        while (!sink.handleBuffer(buffer, 0, 1)) check(++guard < 10_000)
        sink.playToEndOfStream()
        guard = 0
        while (!sink.isEnded) { sink.playToEndOfStream(); check(++guard < 10_000) }
    }

    @Test fun a24BitInputWithFloatOnGivesAFloatOutput() {
        val p = FakeProvider()
        val s = sink(p)
        configure(s, C.ENCODING_PCM_24BIT)
        play(s, sine(C.ENCODING_PCM_24BIT, 1))
        assertEquals(C.ENCODING_PCM_FLOAT, p.configs.single().encoding)
        assertEquals("one second of float frames, none dropped", rate.toLong(), p.writtenFrames)
        val peak = p.floats().maxOf { abs(it) }
        assertEquals("the 24-bit sine arrives at 0.4 full scale", 0.4, peak.toDouble(), 0.01)
    }

    @Test fun aSixteenBitInputGoesFloatToo() {
        // Amendment A: one output format for every linear PCM, so a lossy-to-lossless boundary never recreates the track.
        val p = FakeProvider()
        val s = sink(p)
        configure(s, C.ENCODING_PCM_16BIT)
        play(s, sine(C.ENCODING_PCM_16BIT, 1))
        assertEquals(C.ENCODING_PCM_FLOAT, p.configs.single().encoding)
        assertEquals(rate.toLong(), p.writtenFrames)
    }

    @Test fun speedIsAppliedBySonicInFloatMode() {
        val p = FakeProvider()
        val s = sink(p)
        configure(s, C.ENCODING_PCM_24BIT)
        s.setPlaybackParameters(PlaybackParameters(1.5f, 1f))
        play(s, sine(C.ENCODING_PCM_24BIT, 2))
        assertEquals("2 s at 1.5x plays out in 2/1.5 s", rate * 2 / 1.5, p.writtenFrames.toDouble(), rate * 0.03)
        assertEquals("the sink keeps the requested speed", 1.5f, s.playbackParameters.speed, 0f)
    }

    @Test fun floatKeepsPositionTrackingAtOnePointFiveXAndPitchOnePointTwo() {
        val p = FakeProvider()
        val s = sink(p)
        configure(s, C.ENCODING_PCM_24BIT)
        s.setPlaybackParameters(PlaybackParameters(1.5f, 1.2f))
        play(s, sine(C.ENCODING_PCM_24BIT, 2))
        assertEquals(rate * 2 / 1.5, p.writtenFrames.toDouble(), rate * 0.03)
        val position = s.getCurrentPositionUs(true)
        assertEquals("the playout maps back to the 2 s of media", 2_000_000.0, position.toDouble(), 80_000.0)
    }

    private val boost12 = listOf(mapOf("type" to "peaking", "frequencyHz" to 1000.0, "gainDb" to 12.0, "q" to 1.0, "enabled" to true))

    @Test fun aPlusTwelveDbBoostRaisesAMidLevelSineAboutFourfoldAndStaysBelowUnity() {
        val p = FakeProvider()
        val s = sink(p, eq = eq(boost12))
        configure(s, C.ENCODING_PCM_16BIT)
        play(s, sine(C.ENCODING_PCM_16BIT, 1, amp = 0.1))
        val out = p.floats()
        val peak = out.maxOf { abs(it) }
        // +12 dB is x3.98: 0.1 -> ~0.4. An EQ that did nothing leaves the peak at 0.1.
        assertTrue("peak $peak", peak in 0.3f..1.0f)
    }

    @Test fun aPlusTwelveDbBoostOnAFullScaleFloatSineClipsAtUnityNotAbove() {
        val p = FakeProvider()
        val s = sink(p, eq = eq(boost12))
        configure(s, C.ENCODING_PCM_16BIT)
        play(s, sine(C.ENCODING_PCM_16BIT, 1, amp = 1.0))
        val out = p.floats()
        val peak = out.maxOf { abs(it) }
        assertTrue("peak $peak", peak <= 1.0f)
        assertTrue("the boosted sine reaches full scale, peak $peak", peak >= 0.999f)
    }

    @Test fun floatRejectedSwitchesTheOutputAndTheFormatSupportToSixteenBit() {
        val float = format(C.ENCODING_PCM_FLOAT)
        val s16 = format(C.ENCODING_PCM_16BIT)
        val s = sink(FakeProvider())
        assertEquals(AudioSink.SINK_FORMAT_SUPPORTED_DIRECTLY, s.getFormatSupport(float))
        assertEquals("a 16-bit input is transcoded to float", AudioSink.SINK_FORMAT_SUPPORTED_WITH_TRANSCODING, s.getFormatSupport(s16))
        NavisAudioSink.floatRejected = true
        assertEquals("the codec is asked for 16-bit from now on", AudioSink.SINK_FORMAT_SUPPORTED_WITH_TRANSCODING, s.getFormatSupport(float))
        assertEquals(AudioSink.SINK_FORMAT_SUPPORTED_DIRECTLY, s.getFormatSupport(s16))
        val p = FakeProvider()
        val s2 = sink(p)
        configure(s2, C.ENCODING_PCM_24BIT)
        play(s2, sine(C.ENCODING_PCM_24BIT, 1))
        assertEquals("a sink built after the rejection runs 16-bit", C.ENCODING_PCM_16BIT, p.configs.single().encoding)
    }

    @Test fun anOutputThatRefusesFloatSetsTheFlagAndALaterSinkRunsSixteenBit() {
        val p = FakeProvider(rejectFloat = true)
        val s = sink(p)
        configure(s, C.ENCODING_PCM_24BIT)
        // Media3 holds a non-recoverable initialization failure for 200 ms before it surfaces to the player (the Dart
        // backstop then rebuilds it); the flag is set on the first refusal.
        assertFalse(s.handleBuffer(sine(C.ENCODING_PCM_24BIT, 1), 0, 1))
        assertTrue(NavisAudioSink.floatRejected)
        // The rebuilt sink reads the flag and plays 16-bit through the same fake.
        val s2 = sink(p)
        configure(s2, C.ENCODING_PCM_24BIT)
        play(s2, sine(C.ENCODING_PCM_24BIT, 1))
        assertEquals(C.ENCODING_PCM_16BIT, p.configs.single().encoding)
    }

    @Test fun aSixteenBitFailureAndARecoveredBufferRetryDoNotRejectFloat() {
        val p = FakeProvider(rejectFloat = false)
        val s16 = sink(p, float = false)
        p.failuresLeft = 1_000
        configure(s16, C.ENCODING_PCM_16BIT)
        assertFalse(s16.handleBuffer(sine(C.ENCODING_PCM_16BIT, 1), 0, 1))
        assertFalse("a 16-bit failure says nothing about float", NavisAudioSink.floatRejected)
        val retry = FakeProvider(failuresLeft = 1)
        val s = sink(retry)
        configure(s, C.ENCODING_PCM_16BIT)
        play(s, sine(C.ENCODING_PCM_16BIT, 1))
        assertFalse("a smaller buffer worked: float is fine", NavisAudioSink.floatRejected)
        assertEquals(C.ENCODING_PCM_FLOAT, retry.configs.single().encoding)
    }

    /** The debug hook (`debug.navis.force_float_fail`) fails the float init like a HAL rejection; never a 16-bit init. */
    private fun forcedSink(p: FakeProvider, float: Boolean = true, force: () -> Boolean = { true }, errors: MutableList<Exception>? = null) =
        NavisAudioSink.Builder(android.content.ContextWrapper(null))
            .setAudioOutputProvider(p)
            .setEnableFloatOutput(float)
            .setAudioProcessorChain(NavisAudioProcessorChain(eq()))
            .setForceFloatInitFailure(force)
            .build().also { s ->
                if (errors != null) s.setListener(object : AudioSink.Listener {
                    override fun onAudioSinkError(audioSinkError: Exception) { errors += audioSinkError }
                    override fun onPositionDiscontinuity() {}
                    override fun onUnderrun(bufferSize: Int, bufferSizeMs: Long, elapsedSinceLastFeedMs: Long) {}
                    override fun onSkipSilenceEnabledChanged(skipSilenceEnabled: Boolean) {}
                })
            }

    @Test fun theForceHookFailsTheFloatInitExactlyLikeARefusalAndNeverReachesTheOutput() {
        val p = FakeProvider()
        val errors = mutableListOf<Exception>()
        val s = forcedSink(p, errors = errors)
        configure(s, C.ENCODING_PCM_24BIT)
        assertFalse(s.handleBuffer(sine(C.ENCODING_PCM_24BIT, 1), 0, 1))
        assertTrue("same rejection bookkeeping as a real refusal", NavisAudioSink.floatRejected)
        assertTrue("the provider was never asked", p.configs.isEmpty())
        assertTrue("the listener got AudioSink.InitializationException: $errors", errors.isNotEmpty() && errors.all { it is AudioSink.InitializationException })
        val s2 = forcedSink(p)
        configure(s2, C.ENCODING_PCM_24BIT)
        play(s2, sine(C.ENCODING_PCM_24BIT, 1))
        assertEquals("the rebuilt sink plays 16-bit; the hook does not touch 16-bit", C.ENCODING_PCM_16BIT, p.configs.single().encoding)
    }

    @Test fun theForceHookFiresForBothCrossfadeDecksAndIsInertWhenOffOrWhenFloatIsOff() {
        val p = FakeProvider()
        val deckA = forcedSink(p); val deckB = forcedSink(p)
        configure(deckA, C.ENCODING_PCM_24BIT); configure(deckB, C.ENCODING_PCM_24BIT)
        assertFalse(deckA.handleBuffer(sine(C.ENCODING_PCM_24BIT, 1), 0, 1))
        assertFalse("the second deck fails too, before any rebuild", deckB.handleBuffer(sine(C.ENCODING_PCM_24BIT, 1), 0, 1))
        assertTrue(p.configs.isEmpty())
        NavisAudioSink.floatRejected = false
        val off = forcedSink(p, force = { false })
        configure(off, C.ENCODING_PCM_24BIT)
        play(off, sine(C.ENCODING_PCM_24BIT, 1))
        assertEquals(C.ENCODING_PCM_FLOAT, p.configs.single().encoding)
        assertFalse(NavisAudioSink.floatRejected)
    }

    // ----- the mislabelled-float guard (Samsung c2.sec.flac.decoder: s16 samples in a float-labelled buffer) -----

    /** [frames] stereo frames of 16-bit 440 Hz at -6 dBFS: the bytes a mislabelling decoder hands over. */
    private fun s16Bytes(frames: Int, amp: Double = 0.5): ByteBuffer {
        val b = ByteBuffer.allocateDirect(frames * 4).order(ByteOrder.LITTLE_ENDIAN)
        for (f in 0 until frames) {
            val v = (amp * sin(2 * PI * 440 * f / rate) * 32767).toInt().toShort()
            b.putShort(v).putShort(v)
        }
        return b.flip() as ByteBuffer
    }

    private fun floatsOf(vararg values: Float): ByteBuffer {
        val b = ByteBuffer.allocateDirect(values.size * 4).order(ByteOrder.LITTLE_ENDIAN)
        values.forEach { b.putFloat(it) }
        return b.flip() as ByteBuffer
    }

    private fun feed(sink: NavisAudioSink, buffer: ByteBuffer, timeUs: Long = 0) {
        var guard = 0
        while (!sink.handleBuffer(buffer, timeUs, 1)) check(++guard < 10_000)
    }

    private fun rejection(sink: NavisAudioSink, buffer: ByteBuffer, timeUs: Long = 0): AudioSink.InitializationException {
        try {
            feed(sink, buffer, timeUs)
        } catch (e: AudioSink.InitializationException) {
            return e
        }
        throw AssertionError("the mislabelled buffer was accepted")
    }

    @Test fun sixteenBitBytesLabelledFloatAreRejectedAfterASilentLeadInAndNeverReachTheOutput() {
        val p = FakeProvider()
        val s = sink(p)
        configure(s, C.ENCODING_PCM_FLOAT)
        // s16 silence reads as 0.0f: the stream starts clean and turns bad later, so every buffer is scanned.
        feed(s, s16Bytes(4800, amp = 0.0))
        val leadIn = p.written.toByteArray()
        assertTrue("the lead-in played", leadIn.isNotEmpty())
        val bad = s16Bytes(4800)
        val error = rejection(s, bad, 4800 / 2 * 1_000_000L / rate)
        assertArrayEquals("nothing of the bad buffer reaches the output", leadIn, p.written.toByteArray())
        assertEquals("the scan does not move the position", 0, bad.position())
        assertTrue(NavisAudioSink.floatRejected)
        assertFalse("not retried in place: the player must be rebuilt", error.isRecoverable)
        assertTrue(describe(error), describe(error).contains(NavisAudioSink.FLOAT_INIT_FAILED_MARKER))
    }

    @Test fun aDeckWhoseCodecStillSaysFloatAfterTheRejectionIsGuardedToo() {
        NavisAudioSink.floatRejected = true // the other deck refused float; this codec was already set up
        val p = FakeProvider()
        val s = sink(p)
        configure(s, C.ENCODING_PCM_FLOAT)
        rejection(s, s16Bytes(4800))
        assertEquals("ToInt16 would turn these into full-scale noise", 0, p.written.size())
    }

    @Test fun genuineFloatAboveFullScaleAndSilencePass() {
        val p = FakeProvider()
        val s = sink(p)
        configure(s, C.ENCODING_PCM_FLOAT)
        val loud = ByteBuffer.allocateDirect(rate * 8).order(ByteOrder.LITTLE_ENDIAN)
        for (f in 0 until rate) (3.98 * sin(2 * PI * 440 * f / rate)).toFloat().let { loud.putFloat(it).putFloat(it) }
        feed(s, loud.flip() as ByteBuffer)
        feed(s, ByteBuffer.allocateDirect(4096).order(ByteOrder.LITTLE_ENDIAN), 1_000_000)
        assertFalse(NavisAudioSink.floatRejected)
        assertEquals(rate + 512L, p.writtenFrames)
    }

    @Test fun nonFiniteOrAbsurdFloatsAreRejectedAndTheLimitItselfPasses() {
        for (bad in floatArrayOf(Float.NaN, Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY, 16.5f, -16.5f)) {
            NavisAudioSink.floatRejected = false
            val s = sink(FakeProvider())
            configure(s, C.ENCODING_PCM_FLOAT)
            rejection(s, floatsOf(0f, 0f, bad, 0f))
        }
        NavisAudioSink.floatRejected = false
        val s = sink(FakeProvider())
        configure(s, C.ENCODING_PCM_FLOAT)
        feed(s, floatsOf(16f, -16f))
        assertFalse(NavisAudioSink.floatRejected)
    }

    @Test fun onlyTheRemainingBytesAreScanned() {
        val s = sink(FakeProvider())
        configure(s, C.ENCODING_PCM_FLOAT)
        val b = floatsOf(Float.NaN, Float.NaN, 0.1f, 0.1f, Float.NaN, Float.NaN)
        b.position(8).limit(16)
        feed(s, b)
        assertFalse(NavisAudioSink.floatRejected)
        assertEquals(16, b.position())
    }

    @Test fun aBufferOfferedAgainUnderBackpressureIsWrittenOnceAndWhole() {
        val p = FakeProvider()
        val s = sink(p)
        configure(s, C.ENCODING_PCM_FLOAT)
        p.backpressure = 1_000_000
        feed(s, floatsOf(*FloatArray(9600) { 0.25f }))
        val second = floatsOf(*FloatArray(9600) { 0.5f })
        assertFalse("the output is full", s.handleBuffer(second, 100_000, 1))
        assertFalse("still full: the same buffer again", s.handleBuffer(second, 100_000, 1))
        p.backpressure = 0
        feed(s, second, 100_000)
        assertEquals("both buffers, each once", 9600L, p.writtenFrames)
        assertEquals(4800 * 2, p.floats().count { it == 0.5f })
        assertFalse(NavisAudioSink.floatRejected)
    }

    @Test fun sixteenBitInputIsNeverScanned() {
        val s = sink(FakeProvider())
        configure(s, C.ENCODING_PCM_16BIT)
        play(s, s16Bytes(4800))
        assertFalse(NavisAudioSink.floatRejected)
    }

    // ----- the renderer's codec request (the primary protection) -----

    private fun flac(encoding: Int) = Format.Builder().setSampleMimeType(MimeTypes.AUDIO_FLAC)
        .setPcmEncoding(encoding).setChannelCount(2).setSampleRate(44100)
        .setInitializationData(listOf(byteArrayOf(1, 2, 3))).build()

    @Test fun onlyAHighResolutionSourceAsksTheCodecForFloat() {
        val float = PlatformAudioFormat.ENCODING_PCM_FLOAT
        val s16 = PlatformAudioFormat.ENCODING_PCM_16BIT
        assertEquals("FLAC16", s16, NavisAudioRenderer.pcmRequest(float, flac(C.ENCODING_PCM_16BIT)))
        assertEquals("FLAC24", float, NavisAudioRenderer.pcmRequest(float, flac(C.ENCODING_PCM_24BIT)))
        val mp3 = Format.Builder().setSampleMimeType(MimeTypes.AUDIO_MPEG).build()
        assertEquals("MP3 carries no pcmEncoding", s16, NavisAudioRenderer.pcmRequest(float, mp3))
        assertEquals("a 16-bit request is left alone", s16, NavisAudioRenderer.pcmRequest(s16, flac(C.ENCODING_PCM_24BIT)))
    }

    @Test fun aBitDepthChangeNeverKeepsTheCodecOfTheOtherRequest() {
        val info = androidx.media3.exoplayer.mediacodec.MediaCodecInfo.newInstance(
            "c2.sec.flac.decoder", MimeTypes.AUDIO_FLAC, MimeTypes.AUDIO_FLAC, null, false, false, true, false, false)
        val same = info.canReuseCodec(flac(C.ENCODING_PCM_16BIT), flac(C.ENCODING_PCM_16BIT))
        assertNotEquals("control: the same depth reuses the codec",
            androidx.media3.exoplayer.DecoderReuseEvaluation.REUSE_RESULT_NO, same.result)
        for ((from, to) in listOf(C.ENCODING_PCM_16BIT to C.ENCODING_PCM_24BIT, C.ENCODING_PCM_24BIT to C.ENCODING_PCM_16BIT)) {
            val changed = info.canReuseCodec(flac(from), flac(to))
            assertEquals(androidx.media3.exoplayer.DecoderReuseEvaluation.REUSE_RESULT_NO, changed.result)
            assertEquals(androidx.media3.exoplayer.DecoderReuseEvaluation.DISCARD_REASON_AUDIO_ENCODING_CHANGED,
                changed.discardReasons)
        }
    }

    // ----- the switch: off unless the map says on -----

    @Test fun floatOutputIsOffUnlessTheEqualizerMapTurnsItOn() {
        assertFalse(AudioPlayer.floatOutputOf(null))
        assertFalse(AudioPlayer.floatOutputOf(emptyMap<String, Any>()))
        assertFalse(AudioPlayer.floatOutputOf(mapOf("floatOutput" to false)))
        assertTrue(AudioPlayer.floatOutputOf(mapOf("floatOutput" to true)))
    }

    @Test fun floatOffBuildsMedia3sOwnSink() {
        val context = android.content.ContextWrapper(null)
        assertEquals(androidx.media3.exoplayer.audio.DefaultAudioSink::class.java,
            AudioPlayer.buildEqualizerSink(context, false, false, eq()).javaClass)
        assertEquals(NavisAudioSink::class.java, AudioPlayer.buildEqualizerSink(context, true, false, eq()).javaClass)
    }

    /** The error text Dart sees for a renderer error caused by [e] (Media3's 5001). */
    private fun describe(e: Exception): String = AudioPlayer.describeError(
        androidx.media3.exoplayer.ExoPlaybackException.createForRenderer(
            e, "MediaCodecAudioRenderer", 0, null, C.FORMAT_HANDLED, false,
            androidx.media3.common.PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED,
        ),
    )

    @Test fun aFloatInitFailureCarriesTheMarkerAndASixteenBitOneDoesNot() {
        val floatErrors = mutableListOf<Exception>()
        val s = forcedSink(FakeProvider(), errors = floatErrors)
        configure(s, C.ENCODING_PCM_24BIT)
        assertFalse(s.handleBuffer(sine(C.ENCODING_PCM_24BIT, 1), 0, 1))
        assertTrue(describe(floatErrors.first()), describe(floatErrors.first()).contains(NavisAudioSink.FLOAT_INIT_FAILED_MARKER))
        val p16 = FakeProvider(failuresLeft = 1_000)
        val errors16 = mutableListOf<Exception>()
        val s16 = forcedSink(p16, float = false, force = { false }, errors = errors16)
        configure(s16, C.ENCODING_PCM_16BIT)
        assertFalse(s16.handleBuffer(sine(C.ENCODING_PCM_16BIT, 1), 0, 1))
        assertTrue(errors16.isNotEmpty())
        assertFalse(describe(errors16.first()), describe(errors16.first()).contains(NavisAudioSink.FLOAT_INIT_FAILED_MARKER))
    }

    /** Drift guard (D): the Media3 literal, the vendored sink's header tag and the app test pin must agree. */
    @Test fun theVendoredSinkTagMatchesTheMedia3Version() {
        var dir: File? = File(System.getProperty("user.dir")).absoluteFile
        while (dir != null && !File(dir, "third_party/just_audio/android/build.gradle.kts").exists()) dir = dir.parentFile
        val root = checkNotNull(dir) { "repo root not found from ${System.getProperty("user.dir")}" }
        val plugin = File(root, "third_party/just_audio/android/build.gradle.kts").readText()
        val app = File(root, "android/app/build.gradle.kts").readText()
        val header = File(root, "third_party/just_audio/android/src/main/java/com/ryanheise/just_audio/NavisAudioSink.java").readText()
        val pluginVersion = Regex("""exoplayerVersion = "([\d.]+)"""").find(plugin)!!.groupValues[1]
        val appPins = Regex("""media3-[a-z]+:([\d.]+)"""").findAll(app).map { it.groupValues[1] }.toSet()
        val tag = Regex("""Vendored from Media3 tag ([\d.]+)""").find(header)!!.groupValues[1]
        assertEquals("NavisAudioSink header tag vs the plugin's Media3 version: re-sync the sink", pluginVersion, tag)
        assertEquals("the app test pin must follow the plugin's Media3 version", setOf(pluginVersion), appPins)
    }
}
