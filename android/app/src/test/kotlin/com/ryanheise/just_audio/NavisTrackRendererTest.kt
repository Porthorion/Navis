package com.ryanheise.just_audio

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.audio.ToInt16PcmAudioProcessor
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * BE-32 phase A: the offline render engine. The real engine, pipeline, equalizer, Sonic and trimmer
 * run; only the extractor, MediaCodec and the clock are fakes.
 */
class NavisTrackRendererTest {
    @get:Rule val tmp = TemporaryFolder()

    private val s16 = C.ENCODING_PCM_16BIT

    // ---- fixtures

    private fun sine16(frames: Int, ch: Int, rate: Int = 48000, amp: Double = 0.4, hz: Double = 440.0, from: Int = 0): ByteBuffer {
        val b = ByteBuffer.allocate(frames * ch * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (f in from until from + frames) for (c in 0 until ch) {
            b.putShort((Math.sin(2 * Math.PI * hz * (c + 1) * f / rate) * amp * 32767).toInt().toShort())
        }
        return b.flip() as ByteBuffer
    }

    private fun sine24(frames: Int, ch: Int): ByteBuffer {
        val b = ByteBuffer.allocate(frames * ch * 3).order(ByteOrder.LITTLE_ENDIAN)
        for (f in 0 until frames) for (c in 0 until ch) {
            val v = (Math.sin(2 * Math.PI * 440.0 * (c + 1) * f / 48000) * 0.4 * 8388607).toInt()
            b.put(v.toByte()).put((v shr 8).toByte()).put((v shr 16).toByte())
        }
        return b.flip() as ByteBuffer
    }

    private fun sineFloat(frames: Int, ch: Int): ByteBuffer {
        val b = ByteBuffer.allocate(frames * ch * 4).order(ByteOrder.LITTLE_ENDIAN)
        for (f in 0 until frames) for (c in 0 until ch) {
            b.putFloat((Math.sin(2 * Math.PI * 440.0 * (c + 1) * f / 48000) * 0.4).toFloat())
        }
        return b.flip() as ByteBuffer
    }

    private fun bytes(b: ByteBuffer): ByteArray = ByteArray(b.remaining()).also { b.duplicate().get(it) }
    private fun concat(parts: List<ByteBuffer>): ByteArray =
        parts.fold(ByteArray(0)) { acc, p -> acc + bytes(p) }

    private fun info(mime: String = "audio/flac", rate: Int = 48000, ch: Int = 2, enc: Int = s16) =
        PcmSource.Info().apply { this.mime = mime; sampleRate = rate; channels = ch; pcmEncoding = enc }

    /** PcmSource fake: a FORMAT event, the buffers, END. [onNext] runs before each call. */
    private inner class FakeSource(
        val info: PcmSource.Info,
        events: List<PcmSource.Event>,
        val onNext: (Int) -> Unit = {},
    ) : PcmSource {
        val queue = ArrayDeque(events)
        var nexts = 0
        var opens = 0
        var closed = 0
        override fun open(): PcmSource.Info { opens++; return info }
        override fun next(): PcmSource.Event {
            onNext(nexts++)
            return queue.removeFirstOrNull() ?: PcmSource.Event.end()
        }
        override fun close() { closed++ }
    }

    private fun pcmEvents(rate: Int, ch: Int, buffers: List<ByteBuffer>, enc: Int = s16) =
        listOf(PcmSource.Event.format(rate, ch, enc)) + buffers.map { PcmSource.Event.data(it.duplicate(), false) }

    private fun renderer(
        source: PcmSource,
        clock: () -> Long = { System.nanoTime() / 1_000_000 },
        thermal: () -> Int = { 0 },
    ) = NavisTrackRenderer(
        NavisTrackRenderer.SourceFactory { source },
        java.util.function.LongSupplier { clock() },
        java.util.function.IntSupplier { thermal() },
    )

    private fun request(out: File = File(tmp.root, "out.wav.part")) =
        NavisTrackRenderer.Request("file:///in", out.absolutePath)

    private fun run(source: PcmSource, req: NavisTrackRenderer.Request = request(), cancel: AtomicBoolean = AtomicBoolean()) =
        renderer(source).render(req, cancel)

    private fun wavPayload(f: File): ByteArray = f.readBytes().copyOfRange(44, f.length().toInt())

    /** What the pipeline's last stages do to the same buffers fed straight in: the reference. */
    private fun direct(
        rate: Int, ch: Int, enc: Int, buffers: List<ByteBuffer>, rgDb: Double? = null,
    ): ByteArray {
        val toInt16 = ToInt16PcmAudioProcessor()
        val inFmt = AudioProcessor.AudioFormat(rate, ch, enc)
        val mid = if (enc == s16) inFmt else toInt16.configure(inFmt) // ToInt16 is inactive for s16
        toInt16.flush()
        val eq = NavisEqualizerProcessor(NavisTrackRenderer.identityEq())
        if (rgDb != null) eq.replaceLevels(mapOf("t" to rgDb))
        eq.configure(mid)
        eq.flush()
        if (rgDb != null) { eq.noteStream(0, "t", C.TIME_UNSET); eq.streamOffsetChanged(0) }
        val out = ArrayList<ByteBuffer>()
        for (b in buffers) {
            val src = b.duplicate().order(ByteOrder.LITTLE_ENDIAN) // duplicate() resets the order
            val conv = if (enc == s16) src else { toInt16.queueInput(src); toInt16.output }
            eq.queueInput(conv)
            val o = eq.output
            out.add(ByteBuffer.allocate(o.remaining()).put(o).flip() as ByteBuffer)
        }
        return concat(out)
    }

    // ---- tests (plan 3 A list)

    @Test fun identityOutputEqualsInput() {
        val bufs = (0 until 5).map { sine16(1000, 2, from = it * 1000) }
        val out = File(tmp.root, "a.part")
        val r = run(FakeSource(info(), pcmEvents(48000, 2, bufs)), request(out))
        assertEquals(r.detail, "ok", r.code)
        assertArrayEquals(concat(bufs), wavPayload(out))
        assertEquals(5000L, r.frames)
    }

    @Test fun replayGainMinus6EqualsProcessorFedDirectly() {
        val bufs = (0 until 4).map { sine16(1500, 2, amp = 0.8, from = it * 1500) }
        val out = File(tmp.root, "rg.part")
        val req = request(out).apply { rgDb = -6.0 }
        val r = run(FakeSource(info(), pcmEvents(48000, 2, bufs)), req)
        assertEquals(r.detail, "ok", r.code)
        val expected = direct(48000, 2, s16, bufs, rgDb = -6.0)
        assertArrayEquals(expected, wavPayload(out))
        assertFalse("gain must actually change the signal", expected.contentEquals(concat(bufs)))
    }

    @Test fun bufferSizesReachQueueInputOneToOne() {
        val sizes = listOf(2048, 4096, 1000, 3000) // frames; not multiples of the 4096 limiter block
        val bufs = sizes.mapIndexed { i, n -> sine16(n, 2, from = i * 5000) }
        val seen = ArrayList<Int>()
        val tap = object : BaseAudioProcessor() {
            override fun onConfigure(f: AudioProcessor.AudioFormat) = f
            override fun queueInput(b: ByteBuffer) { if (b.hasRemaining()) seen.add(b.remaining()); replaceOutputBuffer(b.remaining()).put(b).flip() }
        }
        val rr = renderer(FakeSource(info(), pcmEvents(48000, 2, bufs)))
        rr.tap = tap
        val r = rr.render(request(), AtomicBoolean())
        assertEquals(r.detail, "ok", r.code)
        assertEquals(sizes.map { it * 4 }, seen)
    }

    @Test fun codecKeysHaveTheRendererSetAndNoEncoderDelayOrPadding() {
        val csd = listOf(byteArrayOf(1, 2, 3), byteArrayOf(4))
        val k = NavisRenderPlan.codecKeys("audio/mp4a-latm", 2, 44100, csd, 8192, 33)
        assertEquals("audio/mp4a-latm", k["mime"])
        assertEquals(2, k["channel-count"])
        assertEquals(44100, k["sample-rate"])
        assertEquals(8192, k["max-input-size"])
        assertEquals(2, k["max-output-channel-count"])
        assertEquals(csd, k["csd"])
        assertFalse(k.containsKey("encoder-delay"))
        assertFalse(k.containsKey("encoder-padding"))
        assertFalse(k.containsKey("pcm-encoding"))
        assertFalse(k.containsKey("operating-rate"))
        val old = NavisRenderPlan.codecKeys("audio/flac", 1, 8000, emptyList(), -1, 30)
        assertEquals(setOf("mime", "channel-count", "sample-rate"), old.keys)
    }

    @Test fun trimRemovesExactlyDelayPlusPaddingOnce() {
        assertArrayEquals(intArrayOf(1105, 700), NavisRenderPlan.trim("audio/mpeg", 1105, 700))
        assertArrayEquals(intArrayOf(0, 0), NavisRenderPlan.trim("audio/mpeg", -5, -1))
        val bufs = listOf(sine16(200, 2), sine16(200, 2, from = 200), sine16(200, 2, from = 400))
        val out = File(tmp.root, "trim.part")
        val inf = info("audio/mpeg").apply { encoderDelay = 100; encoderPadding = 50 }
        val r = run(FakeSource(inf, pcmEvents(48000, 2, bufs)), request(out))
        assertEquals(r.detail, "ok", r.code)
        assertEquals(450L, r.frames)
        assertArrayEquals(concat(bufs).copyOfRange(100 * 4, (600 - 50) * 4), wavPayload(out))
    }

    @Test fun trimSpansBuffersSmallerThanTheTrim() {
        val bufs = (0 until 10).map { sine16(30, 2, from = it * 30) }
        val out = File(tmp.root, "trim2.part")
        val inf = info("audio/mpeg").apply { encoderDelay = 100; encoderPadding = 70 }
        val r = run(FakeSource(inf, pcmEvents(48000, 2, bufs)), request(out))
        assertEquals(130L, r.frames)
        assertArrayEquals(concat(bufs).copyOfRange(100 * 4, 230 * 4), wavPayload(out))
    }

    @Test fun opusHasNoTrim() {
        assertArrayEquals(intArrayOf(0, 0), NavisRenderPlan.trim("audio/opus", 312, 100))
        val bufs = listOf(sine16(500, 2))
        val out = File(tmp.root, "opus.part")
        val inf = info("audio/opus").apply { encoderDelay = 312; encoderPadding = 100 }
        val r = run(FakeSource(inf, pcmEvents(48000, 2, bufs)), request(out))
        assertEquals(500L, r.frames)
        assertArrayEquals(concat(bufs), wavPayload(out))
    }

    @Test fun decoderPickIsTheFirstOfTheSortedList() {
        assertEquals("c2.android.flac.decoder", NavisRenderPlan.pickDecoder(listOf("c2.android.flac.decoder", "OMX.google.flac.decoder")))
        assertNull(NavisRenderPlan.pickDecoder(emptyList<String>()))
    }

    // ---- fakes for the extractor + codec layer

    /**
     * The extractor: [samples] with times 1000 * index (or [times]). repeatLast = Media3 1.4.1's FlacExtractor at EOF.
     * [read] leaves the buffer as MediaExtractorCompat.readSampleData does (checked against the real extractor in the
     * be32a-fix proof): position 0, limit = the sample size. A fake that left position = n hid the raw PCM bug.
     */
    private inner class FakeSamples(
        val info: PcmSource.Info,
        val samples: List<ByteBuffer>,
        val repeatLast: Boolean = false,
        val failReadAt: Int = -1,
        val times: List<Long>? = null,
        val swallowReadAt: Int = -1, // the extractor reports end of input here (an IOException it swallowed)
        val onSwallow: () -> Unit = {},
    ) : NavisCodecSource.Samples {
        var idx = 0
        var reads = 0
        var closed = 0
        override fun info() = info
        override fun read(b: ByteBuffer): Int {
            if (reads == failReadAt) throw IOException("revoked")
            if (reads++ == swallowReadAt) { onSwallow(); return -1 }
            if (idx >= samples.size) return -1
            val s = samples[idx].duplicate()
            val n = s.remaining()
            b.position(0); b.limit(b.capacity())
            b.put(s)
            b.flip(); b.position(0)
            return n
        }
        override fun timeUs(): Long = if (idx >= samples.size) -1 else times?.get(idx) ?: (idx * 1000L)
        override fun advance(): Boolean {
            if (repeatLast) { if (idx < samples.size - 1) idx++; return true }
            idx++
            return idx < samples.size
        }
        override fun close() { closed++ }
    }

    /** Identity decoder: output buffer == input buffer, FORMAT first. */
    private inner class FakeCodec(val rate: Int, val ch: Int, val enc: Int = s16, val failOutputAt: Int = -1) : NavisCodecSource.Codec {
        val out = ArrayDeque<PcmSource.Event>()
        val input = ByteBuffer.allocate(1 shl 20)
        var formatSent = false
        var outputs = 0
        var closed = 0
        override fun dequeueInput(): Int = 0
        override fun inputBuffer(i: Int): ByteBuffer = input
        override fun queueInput(i: Int, size: Int, timeUs: Long, eos: Boolean) {
            if (eos) { out.add(PcmSource.Event.end()); return }
            val copy = ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN)
            copy.put(input.array(), 0, size).flip()
            out.add(PcmSource.Event.data(copy, false))
        }
        override fun dequeueOutput(): PcmSource.Event {
            if (outputs++ == failOutputAt) throw IllegalStateException("codec reclaimed")
            if (!formatSent) { formatSent = true; return PcmSource.Event.format(rate, ch, enc) }
            return out.removeFirstOrNull() ?: PcmSource.Event.idle()
        }
        override fun close() { closed++ }
    }

    private fun codecSource(samples: FakeSamples, codec: FakeCodec?) = NavisCodecSource(samples) { _ ->
        codec ?: throw AssertionError("raw PCM must not open a decoder")
    }

    @Test fun rawPcm16_24_floatNeedNoDecoderAndMatchToInt16() {
        val cases = listOf(
            Triple(s16, 2, sine16(900, 2)),
            Triple(C.ENCODING_PCM_24BIT, 2, sine24(900, 2)),
            Triple(C.ENCODING_PCM_FLOAT, 1, sineFloat(900, 1)),
        )
        for ((enc, ch, data) in cases) {
            val chunks = listOf(bytes(data).let { ByteBuffer.wrap(it, 0, it.size / 2) }, bytes(data).let { ByteBuffer.wrap(it, it.size / 2, it.size - it.size / 2) })
            val out = File(tmp.root, "raw$enc.part")
            val samples = FakeSamples(info("audio/raw", 48000, ch, enc), chunks)
            val r = run(codecSource(samples, null), request(out))
            assertEquals("enc $enc: ${r.detail}", "ok", r.code)
            assertArrayEquals("enc $enc", direct(48000, ch, enc, chunks), wavPayload(out))
            assertEquals(1, samples.closed)
        }
    }

    @Test fun flac24BitDecoderOutputIsTruncatedToS16LikeLocal() {
        val data = sine24(1200, 2)
        val samples = FakeSamples(info("audio/flac", 48000, 2, C.ENCODING_PCM_24BIT), listOf(data))
        val out = File(tmp.root, "f24.part")
        val r = run(codecSource(samples, FakeCodec(48000, 2, C.ENCODING_PCM_24BIT)), request(out))
        assertEquals(r.detail, "ok", r.code)
        assertArrayEquals(direct(48000, 2, C.ENCODING_PCM_24BIT, listOf(data)), wavPayload(out))
        assertEquals(1200L, r.frames)
    }

    @Test fun repeatedLastSampleEndsTheJobWithNoDuplicate() { // runaway-cause.md: FlacExtractor re-emits its last frame
        val frames = (0 until 5).map { sine16(100, 2, from = it * 100) }
        val samples = FakeSamples(info(), frames, repeatLast = true)
        val codec = FakeCodec(48000, 2)
        val out = File(tmp.root, "dup.part")
        val r = run(codecSource(samples, codec), request(out))
        assertEquals(r.detail, "ok", r.code)
        assertEquals(500L, r.frames)
        assertArrayEquals(concat(frames), wavPayload(out))
        assertEquals("the source must not be read again after end of input", 5, samples.reads)
        assertEquals(1, codec.closed)
        assertEquals(1, samples.closed)
    }

    @Test fun advanceFalseEndsTheJobToo() {
        val frames = (0 until 3).map { sine16(100, 2, from = it * 100) }
        val r = run(codecSource(FakeSamples(info(), frames), FakeCodec(48000, 2)))
        assertEquals(300L, r.frames)
    }

    @Test fun equalSampleTimesRenderFullyForEveryFormatButFlac() { // Vorbis starts t=0,t=0; laced Matroska frames share times
        for (mime in listOf("audio/vorbis", "audio/opus", "audio/mp4a-latm")) {
            val frames = (0 until 4).map { sine16(100, 2, from = it * 100) }
            val samples = FakeSamples(info(mime), frames, times = listOf(0L, 0L, 13061L, 36281L))
            val out = File(tmp.root, "eq${mime.hashCode()}.part")
            val r = run(codecSource(samples, FakeCodec(48000, 2)), request(out))
            assertEquals("$mime: ${r.detail}", "ok", r.code)
            assertEquals(mime, 400L, r.frames)
            assertArrayEquals(mime, concat(frames), wavPayload(out))
        }
    }

    @Test fun flacStillEndsOnAnEqualTimeAfterTheRealFrames() {
        val frames = (0 until 3).map { sine16(100, 2, from = it * 100) }
        val samples = FakeSamples(info("audio/flac"), frames, repeatLast = true)
        assertEquals(300L, run(codecSource(samples, FakeCodec(48000, 2))).frames)
    }

    @Test fun anErrorLeavesNoFileAndIsAnswered() {
        val out = File(tmp.root, "err.part")
        val src = FakeSource(info(), pcmEvents(48000, 2, (0 until 6).map { sine16(100, 2) })) { if (it == 3) throw OutOfMemoryError("probe") }
        val r = run(src, request(out))
        assertEquals("codec", r.code)
        assertTrue(r.detail, r.detail!!.contains("OutOfMemoryError"))
        assertFalse(out.exists())
        assertEquals(1, src.closed)
    }

    @Test fun anErrorThroughStartStillAnswersAndLeavesNoFile() {
        val out = File(tmp.root, "err2.part")
        val src = FakeSource(info(), pcmEvents(48000, 2, (0 until 6).map { sine16(100, 2) })) { if (it == 3) throw AssertionError("probe") }
        val done = CountDownLatch(1)
        var result: NavisTrackRenderer.Result? = null
        val rr = renderer(src)
        rr.start("e", request(out)) { result = it; done.countDown() }
        assertTrue(done.await(5, TimeUnit.SECONDS))
        assertEquals("codec", result!!.code)
        assertFalse(out.exists())
        rr.dispose()
    }

    @Test fun codecCreationIoExceptionIsCodecNotIo() {
        val samples = FakeSamples(info(), listOf(sine16(100, 2)))
        val out = File(tmp.root, "cc.part")
        val r = run(NavisCodecSource(samples) { throw IOException("createByCodecName failed") }, request(out))
        assertEquals(r.detail, "codec", r.code)
        assertEquals(1, samples.closed)
        assertFalse(out.exists())
    }

    @Test fun identicalFormatReannounceAfterOutputIsIgnored() {
        val a = sine16(300, 2); val b = sine16(300, 2, from = 300)
        val src = FakeSource(info(), listOf(
            PcmSource.Event.format(48000, 2, s16), PcmSource.Event.data(a.duplicate(), false),
            PcmSource.Event.format(48000, 2, s16), PcmSource.Event.data(b.duplicate(), false)))
        val out = File(tmp.root, "same.part")
        val r = run(src, request(out))
        assertEquals(r.detail, "ok", r.code)
        assertEquals(600L, r.frames)
        assertArrayEquals(concat(listOf(a, b)), wavPayload(out))
        val enc = FakeSource(info(), listOf(
            PcmSource.Event.format(48000, 2, s16), PcmSource.Event.data(a.duplicate(), false),
            PcmSource.Event.format(48000, 2, C.ENCODING_PCM_24BIT), PcmSource.Event.data(sine24(10, 2), false)))
        assertEquals("a changed encoding is a real change", "format", run(enc).code)
    }

    // ---- the extractor swallows IOExceptions as end of input (Media3 1.4.1 MediaExtractorCompat:512); NavisIoGuard
    // records them at the DataSource and rethrows at the end. Real extractor: be32a-fix-proof/Semantics.java.

    /** A DataSpec without a Uri (android.net.Uri does not run on the JVM); the fakes ignore it. */
    private val spec: androidx.media3.datasource.DataSpec = Class.forName("sun.misc.Unsafe").let { u ->
        val f = u.getDeclaredField("theUnsafe").apply { isAccessible = true }
        u.getMethod("allocateInstance", Class::class.java).invoke(f.get(null), androidx.media3.datasource.DataSpec::class.java) as androidx.media3.datasource.DataSpec
    }

    private class FailingDataSource(val failAfterReads: Int) : androidx.media3.datasource.DataSource {
        var reads = 0
        var opens = 0
        override fun addTransferListener(l: androidx.media3.datasource.TransferListener) {}
        override fun open(spec: androidx.media3.datasource.DataSpec): Long { if (opens++ >= 1) throw IOException("reopen failed"); return -1 }
        override fun read(b: ByteArray, o: Int, n: Int): Int { if (reads++ >= failAfterReads) throw IOException("socket reset #$reads"); return n }
        override fun getUri(): android.net.Uri? = null
        override fun close() {}
    }

    @Test fun ioGuardRecordsTheFirstFailureOfOpenAndReadAndStillThrowsIt() {
        val g = NavisIoGuard()
        val ds = g.wrap { FailingDataSource(1) }.createDataSource()
        ds.open(spec)
        assertEquals(8, ds.read(ByteArray(8), 0, 8))
        val e1 = try { ds.read(ByteArray(8), 0, 8); null } catch (e: IOException) { e }
        assertEquals("socket reset #2", e1?.message)
        val e2 = try { ds.open(spec); null } catch (e: IOException) { e }
        assertEquals("reopen failed", e2?.message) // thrown through to the extractor, which swallows it
        val probe = g.guard(FakeSamples(info(), listOf(sine16(10, 2)), swallowReadAt = 0))
        val thrown = try { probe.read(ByteBuffer.allocate(64)); null } catch (e: IOException) { e }
        assertTrue("the first recorded failure, not the later one: ${thrown?.message}", thrown!!.message!!.contains("socket reset #2"))
    }

    @Test fun anIoFailureTheExtractorSwallowedAsEndOfInputIsIoNotAShortOk() {
        val g = NavisIoGuard()
        val ds = g.wrap { FailingDataSource(0) }.createDataSource()
        ds.open(spec)
        val frames = (0 until 5).map { sine16(100, 2, from = it * 100) }
        // read #2 hits the dead socket; the real extractor logs it and answers -1 (end of input)
        val samples = FakeSamples(info(), frames, swallowReadAt = 2, onSwallow = { try { ds.read(ByteArray(1), 0, 1) } catch (_: IOException) {} })
        val codec = FakeCodec(48000, 2)
        val out = File(tmp.root, "swallow.part")
        val r = run(NavisCodecSource(g.guard(samples)) { codec }, request(out))
        assertEquals(r.detail, "io", r.code)
        assertTrue(r.detail, r.detail!!.contains("socket reset"))
        assertEquals(1, samples.closed)
        assertEquals(1, codec.closed)
        assertFalse(out.exists())
    }

    @Test fun anIoFailureSwallowedAtAdvanceIsIoToo() { // advance() false after a recorded failure
        val g = NavisIoGuard()
        val ds = g.wrap { FailingDataSource(0) }.createDataSource()
        ds.open(spec)
        val frames = (0 until 3).map { sine16(100, 2, from = it * 100) }
        val samples = object : NavisCodecSource.Samples by FakeSamples(info("audio/vorbis"), frames) {
            var n = 0
            override fun advance(): Boolean { if (++n < 2) return true; try { ds.read(ByteArray(1), 0, 1) } catch (_: IOException) {}; return false }
        }
        val r = run(NavisCodecSource(g.guard(samples)) { FakeCodec(48000, 2) })
        assertEquals(r.detail, "io", r.code)
    }

    @Test fun aCleanEndWithNothingRecordedIsStillOk() {
        val g = NavisIoGuard()
        val frames = (0 until 3).map { sine16(100, 2, from = it * 100) }
        val r = run(NavisCodecSource(g.guard(FakeSamples(info(), frames))) { FakeCodec(48000, 2) })
        assertEquals(r.detail, "ok", r.code)
        assertEquals(300L, r.frames)
    }

    // ---- channel contract (plan 3 B names) and argument validation

    private fun call(vararg kv: Pair<String, Any?>) = io.flutter.plugin.common.MethodCall("render", mapOf(*kv))
    private fun parse(vararg kv: Pair<String, Any?>) = NavisRenderAndroid.parseRender(call(*kv))
    private val goodEq get() = NavisTrackRenderer.identityEq()

    @Test fun renderArgsAreJobPartInputUaAndTheDocumentedOptionals() {
        val req = parse("job" to "j1", "input" to "file:///a.flac", "part" to "/x/a.wav.part", "ua" to "Navis/1",
            "rgDb" to -6, "speed" to 1.25, "eq" to goodEq, "headers" to mapOf("Authorization" to "Bearer t"))
        assertEquals("file:///a.flac", req.input)
        assertEquals("/x/a.wav.part", req.out) // the engine writes exactly the given part path
        assertEquals("Navis/1", req.userAgent)
        assertEquals(-6.0, req.rgDb!!, 0.0)
        assertEquals(1.25f, req.speed, 0f)
        assertEquals(mapOf("Authorization" to "Bearer t"), req.headers)
        val min = parse("input" to "i", "part" to "p")
        assertEquals(1f, min.speed, 0f); assertNull(min.rgDb); assertNull(min.eq); assertNull(min.userAgent)
        assertThrows(IllegalArgumentException::class.java) { parse("input" to "i", "out" to "p") } // the old key
        assertThrows(IllegalArgumentException::class.java) { parse("part" to "p") }
    }

    @Test fun badSpeedIsRejectedBeforeAnythingOpens() {
        for (bad in listOf(0.0, -1.0, Double.NaN, Double.POSITIVE_INFINITY, 1e9, 0.01, 8.01)) {
            assertThrows("speed $bad", IllegalArgumentException::class.java) { parse("input" to "i", "part" to "p", "speed" to bad) }
        }
        assertThrows(IllegalArgumentException::class.java) { parse("input" to "i", "part" to "p", "speed" to "fast") }
        assertEquals(0.5f, parse("input" to "i", "part" to "p", "speed" to 0.5).speed, 0f)
        assertEquals(2f, parse("input" to "i", "part" to "p", "speed" to 2).speed, 0f)
        // The app range (PlaybackAdjustmentCapabilities.android): both ends render.
        assertEquals(8f, parse("input" to "i", "part" to "p", "speed" to 8).speed, 0f)
        assertEquals(0.1f, parse("input" to "i", "part" to "p", "speed" to 0.1).speed, 0f)
    }

    @Test fun badEqShapeAndBadRgAreRejected() {
        val base = arrayOf("input" to "i", "part" to "p")
        val bads = listOf<Any?>(
            "nope", mapOf("enabled" to true), emptyMap<String, Any>(),
            goodEq + ("filters" to "x"),
            goodEq + ("filters" to listOf(mapOf("type" to "peaking"))),
            goodEq + ("filters" to listOf("x")),
            goodEq + ("preampDb" to "loud"),
            goodEq + ("filters" to (0 until 33).map { mapOf("type" to "peaking", "frequencyHz" to 100.0, "gainDb" to 0.0, "q" to 1.0, "enabled" to true) }),
        )
        for (bad in bads) assertThrows("eq $bad", IllegalArgumentException::class.java) { parse(*base, "eq" to bad) }
        assertThrows(IllegalArgumentException::class.java) { parse(*base, "rgDb" to Double.NaN) }
        assertThrows(IllegalArgumentException::class.java) { parse(*base, "headers" to mapOf("a" to 1)) }
        val ok = goodEq + ("filters" to listOf(mapOf("type" to "peaking", "frequencyHz" to 1000.0, "gainDb" to 3.0, "q" to 1.0, "enabled" to true)))
        assertNotNull(parse(*base, "eq" to ok).eq)
    }

    @Test fun httpSourceMatchesLocalPlaybackRedirectsAndHeaders() { // AudioPlayer.java:974-979
        val req = NavisTrackRenderer.Request("https://h/s", "/p").apply { userAgent = "Navis/1"; headers = mapOf("X-A" to "b") }
        val ds = NavisRenderAndroid.httpFactory(req).createDataSource()
        val cross = ds.javaClass.getDeclaredField("allowCrossProtocolRedirects").apply { isAccessible = true }.getBoolean(ds)
        assertTrue("http<->https redirects", cross)
        val props = ds.javaClass.getDeclaredField("defaultRequestProperties").apply { isAccessible = true }.get(ds)
        val snap = props.javaClass.getMethod("getSnapshot").invoke(props) as Map<*, *>
        assertEquals(mapOf("X-A" to "b"), snap)
    }

    @Test fun formatChangeBeforeFirstOutputReconfigures() {
        val events = listOf(
            PcmSource.Event.format(22050, 2, s16),
            PcmSource.Event.format(44100, 2, s16),
            PcmSource.Event.data(sine16(1000, 2, 44100), false),
        )
        val out = File(tmp.root, "he.part")
        val r = run(FakeSource(info(rate = 22050), events), request(out))
        assertEquals(r.detail, "ok", r.code)
        assertEquals(44100, r.sampleRate)
        val h = ByteBuffer.wrap(out.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(44100, h.getInt(24))
        assertEquals(1000L, r.frames)
    }

    @Test fun formatChangeAfterOutputFailsFormat() {
        val rate = FakeSource(info(), listOf(
            PcmSource.Event.format(22050, 2, s16), PcmSource.Event.data(sine16(100, 2), false),
            PcmSource.Event.format(44100, 2, s16), PcmSource.Event.data(sine16(100, 2), false)))
        assertEquals("format", run(rate).code)
        val ch = FakeSource(info(ch = 1), listOf(
            PcmSource.Event.format(48000, 1, s16), PcmSource.Event.data(sine16(100, 1), false),
            PcmSource.Event.format(48000, 2, s16), PcmSource.Event.data(sine16(100, 2), false)))
        val out = File(tmp.root, "chg.part")
        assertEquals("format", run(ch, request(out)).code)
        assertFalse(out.exists())
        assertEquals(1, ch.closed)
    }

    @Test fun codecExceptionMidJobIsCodecAndReleases() {
        val samples = FakeSamples(info(), (0 until 5).map { sine16(100, 2, from = it * 100) })
        val codec = FakeCodec(48000, 2, failOutputAt = 3)
        val out = File(tmp.root, "cx.part")
        val r = run(codecSource(samples, codec), request(out))
        assertEquals("codec", r.code)
        assertEquals(1, codec.closed)
        assertEquals(1, samples.closed)
        assertFalse(out.exists())
    }

    @Test fun ioExceptionMidJobIsIoAndClosesTheSource() {
        val samples = FakeSamples(info(), (0 until 5).map { sine16(100, 2, from = it * 100) }, failReadAt = 2)
        val codec = FakeCodec(48000, 2)
        val out = File(tmp.root, "io.part")
        val r = run(codecSource(samples, codec), request(out))
        assertEquals("io", r.code)
        assertEquals(1, samples.closed)
        assertEquals(1, codec.closed)
        assertFalse(out.exists())
    }

    @Test fun cancelMidStreamIsCancelledAndTheFileIsGone() {
        val cancel = AtomicBoolean()
        val src = FakeSource(info(), pcmEvents(48000, 2, (0 until 50).map { sine16(500, 2) })) { if (it == 10) cancel.set(true) }
        val out = File(tmp.root, "cancel.part")
        val r = run(src, request(out), cancel)
        assertEquals("cancelled", r.code)
        assertFalse(out.exists())
        assertEquals(1, src.closed)
        assertTrue("stops promptly", src.nexts < 14)
    }

    private fun spinning(closedFlag: AtomicBoolean? = null) = object : PcmSource {
        override fun open() = info()
        override fun next(): PcmSource.Event { Thread.sleep(1); return PcmSource.Event.idle() }
        override fun close() { closedFlag?.set(true) }
    }

    @Test fun detachWithAJobInFlightCancelsItAndReleases() {
        val closed = AtomicBoolean()
        val rr = renderer(spinning(closed))
        val done = CountDownLatch(1)
        var result: NavisTrackRenderer.Result? = null
        rr.start("a", request()) { result = it; done.countDown() }
        Thread.sleep(50)
        rr.dispose()
        assertTrue(done.await(5, TimeUnit.SECONDS))
        assertEquals("cancelled", result!!.code)
        assertTrue(closed.get())
    }

    @Test fun noProgressForSixtySecondsIsStall() {
        val now = AtomicLong()
        val src = FakeSource(info(), emptyList()) { }
        val idle = object : PcmSource {
            override fun open() = info()
            override fun next(): PcmSource.Event { now.addAndGet(20_000); return PcmSource.Event.idle() }
            override fun close() { src.closed++ }
        }
        val out = File(tmp.root, "stall.part")
        val r = renderer(idle, clock = { now.get() }).render(request(out), AtomicBoolean())
        assertEquals("stall", r.code)
        assertFalse(out.exists())
        assertEquals(1, src.closed)
    }

    @Test fun slowButProgressingIsNotAStall() {
        val now = AtomicLong()
        val src = FakeSource(info(), pcmEvents(48000, 2, (0 until 10).map { sine16(100, 2) })) { now.addAndGet(50_000) }
        assertEquals("ok", renderer(src, clock = { now.get() }).render(request(), AtomicBoolean()).code)
    }

    @Test fun thermalSevereFailsBeforeAnyOpen() {
        var created = 0
        val rr = NavisTrackRenderer(
            NavisTrackRenderer.SourceFactory { created++; FakeSource(info(), emptyList()) },
            java.util.function.LongSupplier { 0 },
            java.util.function.IntSupplier { NavisRenderPlan.THERMAL_SEVERE },
        )
        assertEquals("thermal", rr.render(request(), AtomicBoolean()).code)
        assertEquals(0, created)
        assertEquals("empty", renderer(FakeSource(info(), emptyList()), thermal = { 2 }).render(request(), AtomicBoolean()).code) // SEVERE is the threshold
    }

    @Test fun sourcesAbove48kFailRateBeforeDecoding() {
        val src = FakeSource(info(rate = 96000), pcmEvents(96000, 2, listOf(sine16(100, 2))))
        val r = run(src)
        assertEquals("rate", r.code)
        assertEquals("no decode started", 0, src.nexts)
        assertEquals(1, src.closed)
        assertEquals("ok", run(FakeSource(info(rate = 48000), pcmEvents(48000, 2, listOf(sine16(100, 2))))).code)
    }

    @Test fun decoderOutputAbove48kAlsoFailsRate() {
        assertEquals("rate", run(FakeSource(info(), pcmEvents(88200, 2, listOf(sine16(100, 2))))).code)
    }

    @Test fun moreThanTwoChannelsFailChannels() {
        val src = FakeSource(info(ch = 6), pcmEvents(48000, 6, listOf(sine16(100, 6))))
        assertEquals("channels", run(src).code)
        assertEquals(0, src.nexts)
    }

    @Test fun halfASecondSourceKeepsEveryFrame() {
        val bufs = (0 until 6).map { sine16(4000, 2, from = it * 4000) }
        val r = run(FakeSource(info(), pcmEvents(48000, 2, bufs)))
        assertEquals(24000L, r.frames) // 0.5 s
    }

    @Test fun zeroLengthIsEmptyWhetherNoFramesOrAnEofBeforeTheFirstFrame() {
        val none = File(tmp.root, "none.part")
        assertEquals("empty", run(FakeSource(info(), emptyList()), request(none)).code)
        assertFalse(none.exists())
        assertEquals("empty", run(FakeSource(info(), listOf(PcmSource.Event.format(48000, 2, s16))), request(none)).code)
        val eof = object : PcmSource {
            override fun open(): PcmSource.Info = throw NavisTrackRenderer.RenderFailure("empty", "eof before first frame")
            override fun next() = PcmSource.Event.end()
            override fun close() {}
        }
        assertEquals("empty", run(eof, request(none)).code)
    }

    @Test fun wavHeaderIsCanonical44BytesForMonoAndStereo() {
        for (ch in 1..2) {
            val out = File(tmp.root, "h$ch.part")
            val r = run(FakeSource(info(ch = ch), pcmEvents(44100, ch, listOf(sine16(700, ch)))), request(out))
            assertEquals("ok", r.code)
            val b = out.readBytes()
            val h = ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN)
            val data = 700 * ch * 2
            assertEquals(44 + data, b.size)
            assertEquals("RIFF", String(b, 0, 4)); assertEquals("WAVE", String(b, 8, 4))
            assertEquals("fmt ", String(b, 12, 4)); assertEquals("data", String(b, 36, 4))
            assertEquals(b.size - 8, h.getInt(4))
            assertEquals(16, h.getInt(16)); assertEquals(1, h.getShort(20).toInt())
            assertEquals(ch, h.getShort(22).toInt()); assertEquals(44100, h.getInt(24))
            assertEquals(44100 * ch * 2, h.getInt(28)); assertEquals(ch * 2, h.getShort(32).toInt())
            assertEquals(16, h.getShort(34).toInt()); assertEquals(data, h.getInt(40))
        }
    }

    @Test fun speed125ShortensTheOutputByTheSpeed() {
        val bufs = (0 until 24).map { sine16(2000, 2, from = it * 2000) }
        val req = request().apply { speed = 1.25f }
        val r = run(FakeSource(info(), pcmEvents(48000, 2, bufs)), req)
        assertEquals(r.detail, "ok", r.code)
        val expected = 48000 / 1.25 // 38400 frames
        assertEquals(expected, r.frames.toDouble(), expected * 0.01)
    }

    @Test fun twoConcurrentJobsFinishAndCancellingOneLeavesTheOther() {
        val a = File(tmp.root, "a.part"); val b = File(tmp.root, "b.part")
        val slowClosed = AtomicBoolean()
        val rr = NavisTrackRenderer(
            NavisTrackRenderer.SourceFactory { req ->
                if (req.out == a.absolutePath) spinning(slowClosed) else FakeSource(info(), pcmEvents(48000, 2, listOf(sine16(1000, 2))))
            },
            java.util.function.LongSupplier { System.nanoTime() / 1_000_000 },
            java.util.function.IntSupplier { 0 },
        )
        val doneA = CountDownLatch(1); val doneB = CountDownLatch(1)
        var ra: NavisTrackRenderer.Result? = null; var rb: NavisTrackRenderer.Result? = null
        rr.start("a", request(a)) { ra = it; doneA.countDown() }
        Thread.sleep(50) // let a start spinning
        rr.start("b", request(b)) { rb = it; doneB.countDown() }
        assertTrue(doneB.await(5, TimeUnit.SECONDS))
        assertEquals("ok", rb!!.code)
        assertEquals(1, doneA.count)
        rr.cancel("a")
        assertTrue(doneA.await(5, TimeUnit.SECONDS))
        assertEquals("cancelled", ra!!.code)
        assertTrue(slowClosed.get())
        assertTrue(b.exists()); assertFalse(a.exists())
        rr.dispose()
    }

    // ---- #1359 waveform peaks

    private fun peaksRequest() = NavisTrackRenderer.Request("file:///in", null)

    @Test fun peaksOfASineAreThePhase1Bytes() {
        // 1 kHz mono at 48 kHz: 4800 frames per bucket hold whole cycles. 1.5 s = 15 buckets.
        val bufs = (0 until 15).map { sine16(4800, 1, hz = 1000.0, from = it * 4800) }
        val src = FakeSource(info(ch = 1), pcmEvents(48000, 1, bufs))
        val r = renderer(src).render(peaksRequest(), AtomicBoolean(), true)
        assertEquals(r.detail, "ok", r.code)
        val p = r.peaks!!
        assertEquals(30, p.size)
        for (i in 0 until 15) {
            // 0.4 * 32767 s16 sine: rms 0.2828 -> 208, peak 0.4 -> 221 (waveformByte)
            assertEquals("rms $i", 208.0, (p[2 * i].toInt() and 255).toDouble(), 2.0)
            assertEquals("peak $i", 221.0, (p[2 * i + 1].toInt() and 255).toDouble(), 2.0)
        }
        assertEquals(72000L, r.frames)
        assertEquals(48000, r.sampleRate)
        assertEquals(1, src.closed)
    }

    @Test fun peaksOfSilenceAreZeroAndAPartialLastBucketCounts() {
        val silence = ByteBuffer.allocate(4800 * 2 * 2).order(ByteOrder.LITTLE_ENDIAN)
        val r = renderer(FakeSource(info(), pcmEvents(48000, 2, listOf(silence, silence.duplicate())))).render(peaksRequest(), AtomicBoolean(), true)
        assertEquals(r.detail, "ok", r.code)
        assertArrayEquals(ByteArray(4), r.peaks) // two buckets, (0, 0) each
        val third = renderer(FakeSource(info(), pcmEvents(48000, 2, listOf(silence, silence, sine16(100, 2))))).render(peaksRequest(), AtomicBoolean(), true)
        assertEquals(6, third.peaks!!.size)
    }

    @Test fun peaksCancelMidStreamIsCancelledWithNoPeaks() {
        val cancel = AtomicBoolean()
        val src = FakeSource(info(), pcmEvents(48000, 2, (0 until 50).map { sine16(500, 2) })) { if (it == 10) cancel.set(true) }
        val r = renderer(src).render(peaksRequest(), cancel, true)
        assertEquals("cancelled", r.code)
        assertNull(r.peaks)
        assertEquals(1, src.closed)
    }

    @Test fun peaksUnderThermalSevereFailBeforeAnyOpen() {
        val src = FakeSource(info(), emptyList())
        val r = renderer(src, thermal = { 3 }).render(peaksRequest(), AtomicBoolean(), true)
        assertEquals("thermal", r.code)
        assertEquals(0, src.opens)
    }

    @Test fun aCastRenderIsNotQueuedBehindARunningPeaksJob() {
        val release = CountDownLatch(1)
        val peaksStarted = CountDownLatch(1)
        val blocked = FakeSource(info(), pcmEvents(48000, 2, (0 until 4).map { sine16(500, 2) })) {
            if (it == 1) { peaksStarted.countDown(); release.await(10, TimeUnit.SECONDS) }
        }
        val fast = FakeSource(info(), pcmEvents(48000, 2, listOf(sine16(500, 2))))
        val rr = NavisTrackRenderer(
            NavisTrackRenderer.SourceFactory { if (it.out == null) blocked else fast },
            java.util.function.LongSupplier { System.nanoTime() / 1_000_000 },
            java.util.function.IntSupplier { 0 },
        )
        val peaksDone = CountDownLatch(1)
        val renderDone = CountDownLatch(1)
        var rendered: NavisTrackRenderer.Result? = null
        rr.startPeaks("p", peaksRequest()) { peaksDone.countDown() }
        assertTrue(peaksStarted.await(5, TimeUnit.SECONDS))
        rr.start("r", request()) { rendered = it; renderDone.countDown() }
        assertTrue("the render waited for the peaks job", renderDone.await(5, TimeUnit.SECONDS))
        assertEquals("ok", rendered!!.code)
        assertEquals(1L, peaksDone.count)
        release.countDown()
        assertTrue(peaksDone.await(5, TimeUnit.SECONDS))
        rr.dispose()
    }

    @Test(timeout = 10_000) fun peaksOfAZeroChannelFormatFailAsFormat() {
        val r = renderer(FakeSource(info(ch = 0), pcmEvents(48000, 0, listOf(sine16(4800, 1))))).render(peaksRequest(), AtomicBoolean(), true)
        assertEquals("format", r.code)
        assertNull(r.peaks)
    }

    @Test fun peaksOf24BitInputGoThroughToInt16() {
        val enc = C.ENCODING_PCM_24BIT
        val r = renderer(FakeSource(info(ch = 1, enc = enc), pcmEvents(48000, 1, listOf(sine24(14400, 1)), enc))).render(peaksRequest(), AtomicBoolean(), true)
        assertEquals(r.detail, "ok", r.code)
        assertEquals(6, r.peaks!!.size)
        assertEquals(208.0, (r.peaks!![0].toInt() and 255).toDouble(), 2.0)
        assertEquals(221.0, (r.peaks!![1].toInt() and 255).toDouble(), 2.0)
    }
}
