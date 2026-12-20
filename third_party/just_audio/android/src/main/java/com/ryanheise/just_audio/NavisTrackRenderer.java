package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.audio.AudioProcessingPipeline;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.audio.SonicAudioProcessor;
import androidx.media3.common.audio.ToInt16PcmAudioProcessor;
import androidx.media3.common.util.Util;
import com.google.common.collect.ImmutableList;
import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.Consumer;
import java.util.function.IntSupplier;
import java.util.function.LongSupplier;

/**
 * BE-32 (casting R3): renders one track to a canonical 16-bit WAV, untimed and at the source rate, so a
 * cast receiver plays what the phone would (ReplayGain, EQ, speed). A {@link PcmSource} (extractor + the
 * decoder MediaCodecAudioRenderer would pick) feeds one trim, then
 * [ToInt16, Sonic(speed only), NavisEqualizerProcessor] with every decoder buffer reaching queueInput
 * whole (limiter-block parity), then the WAV. Sources above 48 kHz or with more than 2 channels fail
 * fast and the caller plays them as they are; Sonic never resamples.
 */
public final class NavisTrackRenderer {
    private static final int STALL_MS = 60_000;

    /** A failure with its error code (Dart turns it into RenderFailed(code)). */
    public static final class RenderFailure extends IOException {
        public final String code;

        public RenderFailure(String code, String detail) {
            super(detail);
            this.code = code;
        }
    }

    public static final class Request {
        public final String input, out;
        public float speed = 1f;
        public Double rgDb;
        public Map<?, ?> eq;
        public String userAgent;
        public Map<String, String> headers;

        public Request(String input, String out) {
            this.input = input;
            this.out = out;
        }
    }

    public static final class Result {
        public String code = "ok", detail, decoder, mime;
        public int sampleRate, channels, encoderDelay, encoderPadding;
        public long frames, limitedFrames, wallMs;
        /** peaks jobs only: (rms, peak) byte pairs, one per 100 ms bucket. */
        public byte[] peaks;

        public Map<String, Object> toMap() {
            Map<String, Object> m = new LinkedHashMap<>();
            m.put("code", code);
            m.put("detail", detail);
            m.put("decoder", decoder);
            m.put("mime", mime);
            m.put("sampleRate", sampleRate);
            m.put("channels", channels);
            m.put("frames", frames);
            m.put("encoderDelay", encoderDelay);
            m.put("encoderPadding", encoderPadding);
            m.put("limitedFrames", limitedFrames);
            m.put("wallMs", wallMs);
            if (peaks != null) m.put("peaks", peaks);
            return m;
        }
    }

    interface SourceFactory {
        PcmSource open(Request request) throws IOException;
    }

    /** One pipeline for one PCM format; processors are fresh so a pre-output reconfigure is clean. */
    private static final class Chain {
        final AudioProcessingPipeline pipeline;
        final NavisEqualizerProcessor eq;
        final AudioProcessor.AudioFormat out;
        /** peaks of s16 input: nothing to convert, and an all-inactive pipeline consumes no input. */
        final boolean passthrough;

        Chain(AudioProcessor.AudioFormat in, Request req, AudioProcessor tap, boolean peaksOnly)
                throws AudioProcessor.UnhandledAudioFormatException {
            if (peaksOnly) { // identity: only the s16 conversion, no speed, ReplayGain or EQ
                eq = null;
                passthrough = in.encoding == C.ENCODING_PCM_16BIT;
                pipeline = new AudioProcessingPipeline(ImmutableList.of(new ToInt16PcmAudioProcessor()));
                out = pipeline.configure(in);
                pipeline.flush();
                return;
            }
            passthrough = false;
            SonicAudioProcessor sonic = new SonicAudioProcessor();
            sonic.setSpeed(req.speed);
            sonic.setPitch(1f);
            eq = new NavisEqualizerProcessor(req.eq != null ? req.eq : identityEq());
            if (req.rgDb != null) eq.replaceLevels(Collections.singletonMap("t", req.rgDb));
            ImmutableList.Builder<AudioProcessor> list = ImmutableList.builder();
            if (tap != null) list.add(tap);
            pipeline = new AudioProcessingPipeline(list.add(new ToInt16PcmAudioProcessor(), sonic, eq).build());
            out = pipeline.configure(in);
            pipeline.flush();
            // replaceLevels + noteStream/streamOffsetChanged before any input adopts and snaps the level.
            if (req.rgDb != null) {
                eq.noteStream(0, "t", C.TIME_UNSET);
                eq.streamOffsetChanged(0);
            }
        }
    }

    static Map<String, Object> identityEq() {
        Map<String, Object> m = new HashMap<>();
        m.put("enabled", false);
        m.put("autoHeadroom", true);
        m.put("preampDb", 0.0);
        m.put("filters", Collections.emptyList());
        return m;
    }

    private final SourceFactory factory;
    private final LongSupplier clockMs;
    private final IntSupplier thermalStatus;
    private final Map<String, AtomicBoolean> jobs = new ConcurrentHashMap<>();
    // Two threads at default priority: background priority would pin work to little cores, and a second
    // thread keeps Apply now from queueing behind a long next-track render.
    private final ExecutorService pool = Executors.newFixedThreadPool(2, r -> {
        Thread t = new Thread(r, "navis-render");
        t.setDaemon(true);
        return t;
    });
    // Waveform peaks (#1359): one slow background thread of their own, so a cast render never queues behind one.
    private final ExecutorService peaksPool;
    /** Tests only: a processor placed first in the pipeline, to see what reaches queueInput. */
    AudioProcessor tap;

    NavisTrackRenderer(SourceFactory factory, LongSupplier clockMs, IntSupplier thermalStatus) {
        this(factory, clockMs, thermalStatus, r -> {
            Thread t = new Thread(r, "navis-peaks");
            t.setDaemon(true);
            return t;
        });
    }

    /** [peaksThreads] makes the one peaks thread (the app lowers its priority). */
    NavisTrackRenderer(SourceFactory factory, LongSupplier clockMs, IntSupplier thermalStatus,
            java.util.concurrent.ThreadFactory peaksThreads) {
        this.factory = factory;
        this.clockMs = clockMs;
        this.thermalStatus = thermalStatus;
        this.peaksPool = Executors.newSingleThreadExecutor(peaksThreads);
    }

    /** Runs [request] on the pool; [done] gets the result on a pool thread, after the source is released. */
    void start(String id, Request request, Consumer<Result> done) {
        run(pool, id, request, false, done);
    }

    /** Waveform peaks of [request].input (out unused) on the peaks thread; same contract as [start]. */
    void startPeaks(String id, Request request, Consumer<Result> done) {
        run(peaksPool, id, request, true, done);
    }

    private void run(ExecutorService pool, String id, Request request, boolean peaks, Consumer<Result> done) {
        AtomicBoolean cancel = new AtomicBoolean();
        jobs.put(id, cancel);
        Runnable job = () -> {
            Result r;
            try {
                r = render(request, cancel, peaks);
            } catch (Throwable e) { // render maps every Exception; this is an Error, still answer Dart
                r = new Result();
                r.code = "codec";
                r.detail = e.toString();
            } finally {
                jobs.remove(id, cancel);
            }
            done.accept(r);
        };
        try {
            pool.execute(job);
        } catch (RejectedExecutionException e) { // disposed
            jobs.remove(id, cancel);
            Result r = new Result();
            r.code = "cancelled";
            done.accept(r);
        }
    }

    void cancel(String id) {
        AtomicBoolean c = jobs.get(id);
        if (c != null) c.set(true);
    }

    /** Engine detach: cancels every job (each releases its codec and deletes its file) and stops the pool. */
    void dispose() {
        for (AtomicBoolean c : jobs.values()) c.set(true);
        pool.shutdown();
        peaksPool.shutdown();
    }

    /** Renders on the calling thread. Never throws; unless it returns ok, no file is left at req.out. */
    Result render(Request req, AtomicBoolean cancel) {
        return render(req, cancel, false);
    }

    /**
     * [peaks]: no WAV, no speed/RG/EQ and no rate or channel limit; the s16 output is bucketed per 100 ms
     * into [Result.peaks] (the Dart WaveformPeaks byte formula) instead of written.
     */
    Result render(Request req, AtomicBoolean cancel, boolean peaks) {
        long t0 = clockMs.getAsLong();
        Result r = new Result();
        PcmSource src = null;
        RandomAccessFile raf = null;
        boolean created = false, ok = false;
        try {
            if (thermalStatus.getAsInt() >= NavisRenderPlan.THERMAL_SEVERE) return fail(r, "thermal", null, t0);
            if (cancel.get()) return fail(r, "cancelled", null, t0);
            src = factory.open(req);
            PcmSource.Info in = src.open();
            r.mime = in.mime;
            r.sampleRate = in.sampleRate;
            r.channels = in.channels;
            r.decoder = in.decoder;
            r.encoderDelay = in.encoderDelay;
            r.encoderPadding = in.encoderPadding;
            String ff = peaks ? null : NavisRenderPlan.failFast(in.sampleRate, in.channels);
            if (ff != null) return fail(r, ff, null, t0);
            int[] trim = NavisRenderPlan.trim(in.mime, in.encoderDelay, in.encoderPadding);

            FileChannel ch = null;
            if (!peaks) {
                raf = new RandomAccessFile(req.out, "rw");
                created = true;
                raf.setLength(0);
                ch = raf.getChannel();
                ch.position(44); // the header is written last
            }
            PeakBucketer pk = null;

            Chain chain = null;
            AudioProcessor.AudioFormat cur = null;
            NavisRenderPlan.Trimmer trimmer = null;
            boolean started = false; // a buffer with bytes has been seen
            long dataBytes = 0, lastProgress = clockMs.getAsLong();
            loop:
            while (true) {
                if (cancel.get()) return fail(r, "cancelled", null, t0);
                if (clockMs.getAsLong() - lastProgress > STALL_MS) return fail(r, "stall", null, t0);
                PcmSource.Event e = src.next();
                switch (e.kind) {
                    case PcmSource.Event.IDLE:
                        break;
                    case PcmSource.Event.END:
                        break loop;
                    case PcmSource.Event.FORMAT: {
                        if (started) {
                            if (e.sampleRate == cur.sampleRate && e.channels == cur.channelCount && e.encoding == cur.encoding) break; // same format again: nothing changed
                            return fail(r, "format", "PCM format changed after output", t0);
                        }
                        String ff2 = peaks ? null : NavisRenderPlan.failFast(e.sampleRate, e.channels);
                        if (ff2 != null) return fail(r, ff2, "decoder output " + e.sampleRate + " Hz " + e.channels + " ch", t0);
                        // PeakBucketer.add never advances over zero channels.
                        if (peaks && e.channels <= 0) return fail(r, "format", "no channels", t0);
                        cur = new AudioProcessor.AudioFormat(e.sampleRate, e.channels, e.encoding);
                        chain = new Chain(cur, req, tap, peaks);
                        if (peaks) pk = new PeakBucketer(chain.out.channelCount, chain.out.sampleRate);
                        int frame = Util.getPcmFrameSize(e.encoding, e.channels);
                        trimmer = new NavisRenderPlan.Trimmer((long) trim[0] * frame, (long) trim[1] * frame);
                        r.sampleRate = e.sampleRate;
                        r.channels = e.channels;
                        lastProgress = clockMs.getAsLong();
                        break;
                    }
                    default: { // DATA
                        if (chain == null) return fail(r, "format", "output before a PCM format", t0);
                        started |= e.data.hasRemaining();
                        dataBytes += push(chain, trimmer.feed(e.data), ch, pk);
                        lastProgress = clockMs.getAsLong();
                        if (e.last) break loop;
                    }
                }
            }
            if (chain == null) return fail(r, "empty", "no output", t0);
            dataBytes += push(chain, trimmer.finish(), ch, pk);
            chain.pipeline.queueEndOfStream();
            dataBytes += drain(chain, ch, pk);
            if (chain.out.encoding != C.ENCODING_PCM_16BIT) {
                return fail(r, "format", "pipeline output encoding " + chain.out.encoding, t0);
            }
            r.channels = chain.out.channelCount;
            r.sampleRate = chain.out.sampleRate;
            r.frames = dataBytes / (2L * r.channels);
            if (chain.eq != null) r.limitedFrames = ((Number) chain.eq.state().get("limitedFrames")).longValue();
            if (r.frames == 0) return fail(r, "empty", "zero frames", t0);
            if (pk != null) {
                r.peaks = pk.finish();
                r.wallMs = clockMs.getAsLong() - t0;
                ok = true;
                return r;
            }
            ch.position(0);
            ch.write(NavisRenderPlan.wavHeader(r.sampleRate, r.channels, dataBytes));
            r.wallMs = clockMs.getAsLong() - t0;
            ok = true;
            return r;
        } catch (RenderFailure e) {
            return fail(r, e.code, e.getMessage(), t0);
        } catch (IOException e) { // includes a revoked content: grant mid-render
            return fail(r, "io", e.toString(), t0);
        } catch (AudioProcessor.UnhandledAudioFormatException e) {
            return fail(r, "format", e.toString(), t0);
        } catch (Throwable e) { // MediaCodec.CodecException, a reclaimed codec, or an Error such as OutOfMemoryError
            return fail(r, "codec", e.toString(), t0);
        } finally {
            if (src != null) {
                try {
                    src.close();
                } catch (RuntimeException ignored) {
                    // release must never mask the result
                }
            }
            if (raf != null) {
                try {
                    raf.close();
                } catch (IOException ignored) {
                    // same
                }
            }
            if (created && !ok) new File(req.out).delete();
        }
    }

    private Result fail(Result r, String code, String detail, long t0) {
        r.code = code;
        r.detail = detail;
        r.wallMs = clockMs.getAsLong() - t0;
        return r;
    }

    /** Each decoder buffer reaches queueInput whole; the output is drained after every one. */
    private static long push(Chain chain, List<ByteBuffer> buffers, FileChannel ch, PeakBucketer pk) throws IOException {
        long written = 0;
        for (ByteBuffer b : buffers) {
            if (chain.passthrough) {
                written += b.remaining();
                pk.add(b);
                continue;
            }
            while (b.hasRemaining()) {
                int before = b.remaining();
                chain.pipeline.queueInput(b);
                long w = drain(chain, ch, pk);
                written += w;
                if (b.remaining() == before && w == 0) throw new IOException("pipeline made no progress");
            }
        }
        return written;
    }

    private static long drain(Chain chain, FileChannel ch, PeakBucketer pk) throws IOException {
        long n = 0;
        while (true) {
            ByteBuffer o = chain.pipeline.getOutput();
            if (!o.hasRemaining()) return n;
            n += o.remaining();
            if (pk != null) pk.add(o);
            else while (o.hasRemaining()) ch.write(o);
        }
    }
}
