package com.ryanheise.just_audio;

import android.content.Context;
import android.media.MediaCodec;
import android.media.MediaFormat;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.Process;
import android.os.SystemClock;
import androidx.annotation.NonNull;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.ParserException;
import androidx.media3.common.util.MediaFormatUtil;
import androidx.media3.datasource.DefaultDataSource;
import androidx.media3.datasource.DefaultHttpDataSource;
import androidx.media3.inspector.MediaExtractorCompat;
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo;
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector;
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil;
import androidx.media3.extractor.DefaultExtractorsFactory;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.io.EOFException;
import java.io.File;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * BE-32: the real extractor and MediaCodec behind {@link NavisCodecSource}, and the method channel
 * `com.navis.just_audio/render` ({@code render}, {@code peaks}, {@code cancel}) that {@link JustAudioPlugin} registers.
 * Everything with logic is in {@link NavisTrackRenderer}, {@link NavisCodecSource} and
 * {@link NavisRenderPlan}, which the JVM tests cover; this file only maps Media3 and MediaCodec onto them.
 */
final class NavisRenderAndroid implements MethodChannel.MethodCallHandler {
    private final NavisTrackRenderer renderer;
    private final Handler main = new Handler(Looper.getMainLooper());

    NavisRenderAndroid(Context ctx) {
        PowerManager pm = (PowerManager) ctx.getSystemService(Context.POWER_SERVICE);
        renderer = new NavisTrackRenderer(
                req -> open(ctx, req),
                SystemClock::elapsedRealtime,
                () -> Build.VERSION.SDK_INT >= 29 && pm != null ? pm.getCurrentThermalStatus() : 0,
                r -> new Thread(() -> {
                    Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND);
                    r.run();
                }, "navis-peaks"));
    }

    void dispose() {
        renderer.dispose();
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        String job;
        try {
            job = call.argument("job");
        } catch (RuntimeException e) {
            job = null;
        }
        if (job == null) {
            result.error("bad_args", "job is required", null);
            return;
        }
        if ("cancel".equals(call.method)) {
            renderer.cancel(job);
            result.success(null);
        } else if ("peaks".equals(call.method)) {
            String input = call.argument("input");
            if (input == null) {
                result.error("bad_args", "input is required", null);
                return;
            }
            renderer.startPeaks(job, new NavisTrackRenderer.Request(input, null), r -> main.post(() -> {
                try {
                    result.success(r.toMap());
                } catch (RuntimeException ignored) {
                    // the engine is gone; nobody is waiting
                }
            }));
        } else if ("render".equals(call.method)) {
            NavisTrackRenderer.Request req;
            try {
                req = parseRender(call);
            } catch (IllegalArgumentException e) {
                result.error("bad_args", e.getMessage(), null);
                return;
            }
            renderer.start(job, req, r -> main.post(() -> {
                try {
                    result.success(r.toMap());
                } catch (RuntimeException ignored) {
                    // the engine is gone; nobody is waiting
                }
            }));
        } else {
            result.notImplemented();
        }
    }

    // Same as the app (PlaybackAdjustmentCapabilities.android) and Media3 DefaultAudioSink: 0.1..8.
    private static final float MIN_SPEED = 0.1f, MAX_SPEED = 8f;

    /** The `render` arguments (NAVIS_CHANGES.md), validated before anything opens; throws IllegalArgumentException. */
    static NavisTrackRenderer.Request parseRender(MethodCall call) {
        try {
            String input = call.argument("input"), part = call.argument("part");
            if (input == null || part == null) throw new IllegalArgumentException("input and part are required");
            NavisTrackRenderer.Request req = new NavisTrackRenderer.Request(input, part);
            Number speed = call.argument("speed"), rg = call.argument("rgDb");
            if (speed != null) {
                float s = speed.floatValue();
                if (!(s >= MIN_SPEED && s <= MAX_SPEED)) throw new IllegalArgumentException("speed must be within " + MIN_SPEED + ".." + MAX_SPEED);
                req.speed = s;
            }
            if (rg != null) {
                double d = rg.doubleValue();
                if (Double.isNaN(d) || Double.isInfinite(d)) throw new IllegalArgumentException("rgDb must be finite");
                req.rgDb = d;
            }
            req.eq = call.argument("eq");
            if (req.eq != null) new NavisEqualizerProcessor(req.eq); // the decoder the render will use; throws on a bad shape
            req.userAgent = call.argument("ua");
            Map<?, ?> headers = call.argument("headers");
            if (headers != null) {
                Map<String, String> h = new HashMap<>();
                for (Map.Entry<?, ?> e : headers.entrySet()) h.put((String) e.getKey(), (String) e.getValue());
                req.headers = h;
            }
            return req;
        } catch (IllegalArgumentException e) {
            throw e;
        } catch (RuntimeException e) { // ClassCastException, NullPointerException from a wrong shape
            throw new IllegalArgumentException("malformed arguments: " + e, e);
        }
    }

    /** What local playback uses for http (AudioPlayer.java:974-979): cross-protocol redirects and the source's headers. */
    static DefaultHttpDataSource.Factory httpFactory(NavisTrackRenderer.Request req) {
        DefaultHttpDataSource.Factory http = new DefaultHttpDataSource.Factory().setAllowCrossProtocolRedirects(true);
        if (req.userAgent != null) http.setUserAgent(req.userAgent);
        if (req.headers != null && !req.headers.isEmpty()) http.setDefaultRequestProperties(req.headers);
        return http;
    }

    // ---- extractor + codec adapters

    private static PcmSource open(Context ctx, NavisTrackRenderer.Request req) throws IOException {
        NavisIoGuard guard = new NavisIoGuard();
        AndroidSamples s = new AndroidSamples(ctx, req, guard);
        return new NavisCodecSource(guard.guard(s), s::createCodec);
    }

    private static final class AndroidSamples implements NavisCodecSource.Samples {
        private final Context ctx;
        private final MediaExtractorCompat ex;
        private final PcmSource.Info info = new PcmSource.Info();
        private Format format;

        AndroidSamples(Context ctx, NavisTrackRenderer.Request req, NavisIoGuard guard) throws IOException {
            this.ctx = ctx;
            DefaultExtractorsFactory factory = new DefaultExtractorsFactory();
            factory.setConstantBitrateSeekingEnabled(true); // what local passes with no options
            ex = new MediaExtractorCompat(factory, guard.wrap(new DefaultDataSource.Factory(ctx, httpFactory(req))));
            try {
                ex.setDataSource(req.input.contains("://") ? Uri.parse(req.input) : Uri.fromFile(new File(req.input)), 0);
                select();
            } catch (IOException | RuntimeException e) {
                ex.release();
                if (e instanceof ParserException && e.getCause() instanceof EOFException) {
                    // EOF before the first frame: no audio. (A file truncated inside its metadata reads the same.)
                    throw new NavisTrackRenderer.RenderFailure("empty", e.toString());
                }
                throw e;
            }
        }

        private void select() throws IOException {
            for (int i = 0; i < ex.getTrackCount(); i++) {
                MediaFormat tf = ex.getTrackFormat(i);
                String m = tf.getString(MediaFormat.KEY_MIME);
                if (m == null || !m.startsWith("audio/")) continue;
                ex.selectTrack(i);
                format = MediaFormatUtil.createFormatFromMediaFormat(tf);
                info.mime = format.sampleMimeType;
                info.sampleRate = format.sampleRate;
                info.channels = format.channelCount;
                if (format.pcmEncoding != Format.NO_VALUE) info.pcmEncoding = format.pcmEncoding;
                // Read the keys off the extractor's MediaFormat: Media3's sink trims them once, and the
                // codec format below never carries them.
                info.encoderDelay = MediaFormatUtil.getInteger(tf, "encoder-delay", 0);
                info.encoderPadding = MediaFormatUtil.getInteger(tf, "encoder-padding", 0);
                return;
            }
            throw new NavisTrackRenderer.RenderFailure("format", "no audio track");
        }

        @Override public PcmSource.Info info() { return info; }
        @Override public int read(ByteBuffer dst) { return ex.readSampleData(dst, 0); }
        @Override public long timeUs() { return ex.getSampleTime(); }
        @Override public boolean advance() { return ex.advance(); } // swallows IOExceptions as end of input; NavisIoGuard rethrows
        @Override public void close() { ex.release(); }

        /** The decoder MediaCodecAudioRenderer would pick, configured the way it configures it. */
        NavisCodecSource.Codec createCodec(PcmSource.Info i) throws IOException {
            List<MediaCodecInfo> infos;
            try {
                infos = MediaCodecUtil.getDecoderInfosSortedByFormatSupport(ctx,
                        MediaCodecUtil.getDecoderInfosSoftMatch(MediaCodecSelector.DEFAULT, format, false, false), format);
            } catch (MediaCodecUtil.DecoderQueryException e) {
                throw new NavisTrackRenderer.RenderFailure("codec", e.toString());
            }
            MediaCodecInfo pick = NavisRenderPlan.pickDecoder(infos);
            if (pick == null) throw new NavisTrackRenderer.RenderFailure("codec", "no decoder for " + i.mime);
            i.decoder = pick.name;
            MediaFormat cf = new MediaFormat();
            for (Map.Entry<String, Object> e : NavisRenderPlan.codecKeys(pick.codecMimeType, format.channelCount,
                    format.sampleRate, format.initializationData, format.maxInputSize, Build.VERSION.SDK_INT).entrySet()) {
                Object v = e.getValue();
                switch (e.getKey()) {
                    case "mime": cf.setString(MediaFormat.KEY_MIME, (String) v); break;
                    case "csd":
                        @SuppressWarnings("unchecked") List<byte[]> csd = (List<byte[]>) v;
                        MediaFormatUtil.setCsdBuffers(cf, csd);
                        break;
                    default: cf.setInteger(e.getKey(), (Integer) v);
                }
            }
            MediaCodec codec = MediaCodec.createByCodecName(pick.name);
            try {
                codec.configure(cf, null, null, 0);
                codec.start();
            } catch (RuntimeException e) {
                codec.release();
                throw e;
            }
            return new AndroidCodec(codec);
        }
    }

    private static final class AndroidCodec implements NavisCodecSource.Codec {
        private final MediaCodec codec;
        private final MediaCodec.BufferInfo bi = new MediaCodec.BufferInfo();
        private int pending = -1; // the output buffer the engine is still reading

        AndroidCodec(MediaCodec codec) { this.codec = codec; }

        @Override public int dequeueInput() { return codec.dequeueInputBuffer(0); }
        @Override public ByteBuffer inputBuffer(int index) { return codec.getInputBuffer(index); }

        @Override
        public void queueInput(int index, int size, long timeUs, boolean eos) {
            codec.queueInputBuffer(index, 0, size, timeUs, eos ? MediaCodec.BUFFER_FLAG_END_OF_STREAM : 0);
        }

        @Override
        public PcmSource.Event dequeueOutput() {
            if (pending >= 0) {
                codec.releaseOutputBuffer(pending, false);
                pending = -1;
            }
            int oi = codec.dequeueOutputBuffer(bi, 10_000);
            if (oi == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                MediaFormat of = codec.getOutputFormat();
                return PcmSource.Event.format(of.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                        of.getInteger(MediaFormat.KEY_CHANNEL_COUNT),
                        MediaFormatUtil.getInteger(of, MediaFormat.KEY_PCM_ENCODING, C.ENCODING_PCM_16BIT));
            }
            if (oi < 0) return PcmSource.Event.idle();
            boolean eos = (bi.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0;
            if (bi.size == 0) {
                codec.releaseOutputBuffer(oi, false);
                return eos ? PcmSource.Event.end() : PcmSource.Event.idle();
            }
            ByteBuffer ob = codec.getOutputBuffer(oi);
            ob.position(bi.offset).limit(bi.offset + bi.size);
            pending = oi;
            return PcmSource.Event.data(ob, eos);
        }

        @Override
        public void close() {
            try {
                codec.stop();
            } catch (RuntimeException ignored) {
                // already stopped or in an error state; release still frees it
            }
            codec.release();
        }
    }
}
