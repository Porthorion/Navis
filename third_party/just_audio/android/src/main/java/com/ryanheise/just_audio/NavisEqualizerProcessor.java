package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.audio.BaseAudioProcessor;
import java.nio.ByteBuffer;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Always present in the PCM chain so bypass/enabling never reloads media. It
 * also carries ReplayGain (#392), applied after the EQ bank (whose
 * auto-headroom would cancel a boost), then the peak limiter (#846, armed for a block with any frame
 * above unity gain, zero latency, only releasing otherwise) and the clamp. It takes PCM_16BIT or
 * PCM_FLOAT and outputs the encoding it receives (#1428): the DSP is double either way, only the
 * reads, the writes and the clamp differ. The 16-bit path counts a clip when {@code round(x * 32768)}
 * leaves [-32768, 32767]; the float path clamps at {@code |x| > 1} and counts the same way (boosted
 * blocks only). Float input is sanitized first (NaN to 0, an infinity to +-1). The format is latched
 * in {@link #onFlush}, because Media3 may configure the next format while the old stream is still
 * being queued.
 *
 * <p>The gain is one signed dB per queue entry, keyed by the just_audio source id
 * ({@code levels}). The renderer ({@link NavisAudioRenderer}) tells this stage which
 * entry the next samples belong to; the key becomes current at the A/B sample
 * boundary, which (drain-before-flush, unchanged on 1.11.2) is the first {@link #onFlush} after the new
 * stream's offset event, or after the renderer hands over the new stream's first output buffer when
 * Media3 reports the stream late ({@link #outputBuffer}; opus). A natural join drains A through every
 * processor, then flushes. Threads: the method-channel thread calls {@link #replaceLevels},
 * {@link #setLevels}, {@link #commitSources}, {@link #noteSource}, {@link #state};
 * the ExoPlayer playback thread calls
 * {@link #noteStream}, {@link #streamOffsetChanged}, {@link #outputBuffer},
 * {@link #dropPendingStreams} and the processor callbacks.
 */
final class NavisEqualizerProcessor extends BaseAudioProcessor {
    private final Object configurationLock = new Object();
    private EqualizerDsp.Configuration configuration;
    private volatile EqualizerDsp.Bank requested;
    private volatile EqualizerDsp.Bank applied;
    private EqualizerDsp.Bank outgoing;
    private int sampleRate, channels, fadeRemaining, fadeFrames;
    private volatile boolean floatEncoding;
    private volatile double appliedDb;
    private volatile long boostClipSamples, limitedFrames;
    // Sized in onConfigure so queueInput allocates nothing. Playback thread only.
    private static final int LIMITER_FRAMES = 4096;
    private EqualizerDsp.Limiter limiter;
    private float[] limiterBuffer = new float[0];
    private EqualizerDsp.GainRamp ramp = new EqualizerDsp.GainRamp(1);

    // Signed dB by source id. An immutable map swapped whole: the method-channel thread writes,
    // the playback thread reads. An id that is missing plays at 0 dB.
    private volatile Map<String, Double> levels = Collections.emptyMap();
    private final Map<String, Double> decodedSources = new HashMap<>(); // method-channel thread only
    private final AtomicBoolean liveRefresh = new AtomicBoolean();
    private volatile String currentKey;
    private Runnable positionReset = () -> { }; // set once at construction of the chain
    private volatile double currentDb;
    // Playback thread only. offsetUs -> key of the streams Media3 announced, and the key that
    // takes over at the next flush.
    private static final class Stream {
        final String key;
        final long thresholdUs; // the outgoing stream's last queued input, C.TIME_UNSET if none
        Stream(String key, long thresholdUs) { this.key = key; this.thresholdUs = thresholdUs; }
    }
    private final Map<Long, Stream> streamKeys = new LinkedHashMap<Long, Stream>() {
        @Override protected boolean removeEldestEntry(Map.Entry<Long, Stream> eldest) {
            return size() > 8;
        }
    };
    private boolean hasPending, inputSinceFlush;
    private String pendingKey;

    NavisEqualizerProcessor(Map<?, ?> initial) {
        configuration = decode(initial);
    }

    private static EqualizerDsp.Configuration decode(Map<?, ?> raw) {
        List<?> rawFilters = (List<?>) raw.get("filters");
        if (rawFilters == null || rawFilters.size() > 32) {
            throw new IllegalArgumentException("Invalid EQ filter list");
        }
        EqualizerDsp.Filter[] filters = new EqualizerDsp.Filter[rawFilters.size()];
        for (int i = 0; i < filters.length; i++) {
            Map<?, ?> f = (Map<?, ?>) rawFilters.get(i);
            filters[i] = new EqualizerDsp.Filter((String) f.get("type"),
                    ((Number) f.get("frequencyHz")).doubleValue(),
                    ((Number) f.get("gainDb")).doubleValue(),
                    ((Number) f.get("q")).doubleValue(), (Boolean) f.get("enabled"));
        }
        return new EqualizerDsp.Configuration((Boolean) raw.get("enabled"),
                (Boolean) raw.get("autoHeadroom"), ((Number) raw.get("preampDb")).doubleValue(), filters);
    }

    Map<String, Object> setConfiguration(Map<?, ?> raw) {
        EqualizerDsp.Configuration next = decode(raw);
        synchronized (configurationLock) {
            if (configuration.sameAs(next)) return state();
            configuration = next;
            // Coefficients and history buffers are prepared off the realtime
            // processing thread for live edits. The block boundary swaps them.
            if (sampleRate > 0) requested = new EqualizerDsp.Bank(next, sampleRate, channels);
        }
        return state();
    }

    /** A new queue: [levels] are the only entries that are known. */
    void replaceLevels(Map<String, Double> next) {
        levels = Collections.unmodifiableMap(new HashMap<>(next));
    }

    /**
     * Later values for queued entries (merged: an entry Dart does not mention keeps its value, so an
     * insert racing a push loses nothing). The playing entry is frozen unless [live], which ramps it.
     */
    void setLevels(Map<String, Double> next, boolean live) {
        Map<String, Double> merged = new HashMap<>(levels);
        merged.putAll(next);
        levels = Collections.unmodifiableMap(merged);
        if (live) liveRefresh.set(true);
    }

    /** Remembers the level a decoded source message carries (progressive/dash with a tag id). */
    void noteSource(Map<?, ?> message) {
        Object id = message.get("id"), db = message.get("replayGainDb");
        if (id instanceof String && db instanceof Number) {
            decodedSources.put((String) id, ((Number) db).doubleValue());
        }
    }

    /** Publishes the levels noted since the last commit: a load replaces, an insert merges. */
    void commitSources(boolean replace) {
        Map<String, Double> seeds = new HashMap<>(decodedSources);
        decodedSources.clear();
        if (replace) replaceLevels(seeds); else setLevels(seeds, false);
    }

    /**
     * Playback thread, before a stream's samples: [key] (null if untagged) plays from [offsetUs];
     * [thresholdUs] is Media3's last queued input of the stream before it (C.TIME_UNSET if none).
     */
    void noteStream(long offsetUs, String key, long thresholdUs) {
        streamKeys.put(offsetUs, new Stream(key, thresholdUs));
    }

    /**
     * Playback thread, just before the sink gets an output buffer. Media3 reports a stream's offset
     * only after the buffer that crosses the previous stream's last input; for opus that crossing
     * buffer is the new song's first, so the offset event would come after it. A buffer past the
     * threshold and at or after the offset is the new stream's: signal it now (the oldest pending
     * stream only, as Media3 applies them in order). Input already queued still defers to the flush.
     */
    void outputBuffer(long ptsUs) {
        if (streamKeys.isEmpty()) return;
        Map.Entry<Long, Stream> head = streamKeys.entrySet().iterator().next();
        long threshold = head.getValue().thresholdUs;
        if (threshold != C.TIME_UNSET && ptsUs > threshold && ptsUs >= head.getKey()) {
            streamOffsetChanged(head.getKey());
        }
    }

    /** Playback thread: Media3 dropped its pending stream changes (seek, disable); so do we. */
    void dropPendingStreams() {
        streamKeys.clear();
        positionReset.run();
    }

    /** Called by {@link #dropPendingStreams}: the pitch stage drops its gapless carry on a seek (BE-33). */
    void setPositionResetListener(Runnable listener) {
        positionReset = listener;
    }

    /**
     * Playback thread: the output stream with [offsetUs] starts. With input already queued the
     * samples before the next flush still belong to the outgoing entry (at speed 1.5 Sonic's tail
     * arrives after this call), so the key waits for that flush. With none queued since the last
     * flush (first song, explicit skip) nothing outgoing is left: switch now.
     *
     * <p>ponytail: relies on the Media3 drain-before-flush (1.4.1, unchanged in 1.11.2) at a join (D3), with these ceilings:
     * (1) a second offset event before the first flush replaces {@code pendingKey}, so an entry
     * shorter than the drain (about 60 ms same format, 480 ms on a format change) takes its
     * successor's gain; (2) at speed != 1 a seek within Sonic's latency (about 20 ms) of an entry's
     * end applies the next entry's gain to that tail, because this stage sits after Sonic and has
     * seen no input yet; (3) an H-crossing join with no flush before H's first buffer (a reused
     * opus codec) still leaks that one buffer under the old gain. Upgrade: Media3 1.11 {@code flush(StreamMetadata)} carries the period.
     */
    void streamOffsetChanged(long offsetUs) {
        if (!streamKeys.containsKey(offsetUs)) return;
        String key = streamKeys.remove(offsetUs).key;
        if (inputSinceFlush) {
            pendingKey = key;
            hasPending = true;
        } else {
            hasPending = false;
            adopt(key);
            ramp.snap(currentDb);
            appliedDb = ramp.db();
        }
    }

    private void adopt(String key) {
        currentKey = key;
        currentDb = levelOf(key);
    }

    private double levelOf(String key) {
        Double db = key == null ? null : levels.get(key);
        return db == null ? 0 : db;
    }

    Map<String, Object> state() {
        Map<String, Object> result = new HashMap<>();
        EqualizerDsp.Bank actual = applied;
        result.put("enabled", actual != null && actual.enabled);
        result.put("sampleRate", actual == null ? null : actual.sampleRate);
        result.put("headroomDb", actual == null ? 0.0 : actual.headroom);
        result.put("reason", actual == null ? null : actual.reason);
        result.put("pending", requested != actual);
        result.put("replayGainCurrentKey", currentKey);
        result.put("replayGainAppliedDb", appliedDb);
        result.put("boostClipSamples", boostClipSamples);
        result.put("limitedFrames", limitedFrames);
        result.put("encoding", floatEncoding ? "float" : "s16");
        return result;
    }

    @Override
    protected AudioFormat onConfigure(AudioFormat input) throws UnhandledAudioFormatException {
        if (input.encoding != C.ENCODING_PCM_16BIT && input.encoding != C.ENCODING_PCM_FLOAT) {
            throw new UnhandledAudioFormatException(input);
        }
        return input; // the format is latched in onFlush: Media3 configures before the old stream's bytes are queued
    }

    @Override
    protected void onFlush() {
        AudioFormat format = inputAudioFormat;
        synchronized (configurationLock) {
            if (format.sampleRate > 0) {
                boolean resized = format.sampleRate != sampleRate || format.channelCount != channels;
                floatEncoding = format.encoding == C.ENCODING_PCM_FLOAT;
                sampleRate = format.sampleRate;
                channels = format.channelCount;
                if (resized || limiter == null) {
                    limiter = new EqualizerDsp.Limiter(sampleRate, LIMITER_FRAMES);
                    limiterBuffer = new float[LIMITER_FRAMES * channels];
                }
                requested = new EqualizerDsp.Bank(configuration, sampleRate, channels);
            }
            applied = requested;
        }
        if (limiter != null) limiter.reset(); // a song start or a seek: no reduction carries over
        outgoing = null;
        fadeRemaining = 0;
        fadeFrames = Math.max(1, sampleRate / 50);
        // A flush starts a song or a seek. A new stream's key becomes current here; with none
        // (a seek in the song, a speed change) the frozen gain stays, even if the map changed.
        // ponytail: an HTTP progressive repeat-one is a seek (ProgressiveRepeat), so it keeps the
        // frozen gain and only a file repeat-one wrap (a new stream) picks up a tag correction;
        // both apply it from the next real start. Unify only if the owner asks (D7).
        if (hasPending) {
            hasPending = false;
            adopt(pendingKey);
        } else if (liveRefresh.getAndSet(false)) {
            currentDb = levelOf(currentKey);
        }
        inputSinceFlush = false;
        ramp = new EqualizerDsp.GainRamp(fadeFrames);
        ramp.snap(currentDb);
        appliedDb = ramp.db();
    }

    @Override
    public void queueInput(ByteBuffer input) {
        if (fadeRemaining == 0 && requested != applied) {
            outgoing = applied;
            applied = requested;
            fadeRemaining = outgoing == null ? 0 : fadeFrames;
        }
        EqualizerDsp.Bank current = applied;
        if (input.hasRemaining()) inputSinceFlush = true;
        // A settings change re-reads the playing entry's level here, on the playback thread, so it
        // cannot land on the wrong side of a boundary.
        if (liveRefresh.getAndSet(false)) currentDb = levelOf(currentKey);
        ramp.setTarget(currentDb);
        long clipped = 0, limited = 0;
        ByteBuffer output = replaceOutputBuffer(input.remaining());
        float[] buffer = limiterBuffer;
        boolean isFloat = floatEncoding;
        int frameBytes = channels * (isFloat ? 4 : 2);
        while (input.remaining() >= frameBytes) {
            int frames = Math.min(LIMITER_FRAMES, input.remaining() / frameBytes);
            boolean boosted = false;
            for (int f = 0; f < frames; f++) {
                double gain = ramp.next();
                boosted |= gain > 1;
                double mix = fadeRemaining == 0 ? 1 : 1 - (double) fadeRemaining / fadeFrames;
                for (int channel = 0; channel < channels; channel++) {
                    double value = isFloat ? finite(input.getFloat()) : input.getShort() / 32768.0;
                    double next = current == null ? value : current.process(value, channel);
                    if (fadeRemaining > 0) {
                        double old = outgoing.process(value, channel);
                        next = old + (next - old) * mix;
                    }
                    buffer[f * channels + channel] = (float) (next * gain);
                }
                if (fadeRemaining > 0 && --fadeRemaining == 0) outgoing = null;
            }
            limited += limiter.process(buffer, channels, frames, boosted);
            for (int i = 0; i < frames * channels; i++) {
                if (isFloat) {
                    float v = buffer[i];
                    if (v > 1f || v < -1f) {
                        if (boosted) clipped++;
                        v = v > 0 ? 1f : -1f;
                    }
                    output.putFloat(v);
                    continue;
                }
                long scaled = Math.round(buffer[i] * 32768.0);
                if (scaled > 32767 || scaled < -32768) {
                    if (boosted) clipped++;
                    scaled = Math.max(-32768, Math.min(32767, scaled));
                }
                output.putShort((short) scaled);
            }
        }
        output.flip();
        appliedDb = ramp.db();
        if (clipped > 0) boostClipSamples += clipped;
        if (limited > 0) limitedFrames += limited;
    }

    /** NaN plays as silence and an infinity as full scale, so one bad sample never poisons the filter state. */
    private static float finite(float v) {
        if (v != v) return 0f;
        return v > Float.MAX_VALUE ? 1f : v < -Float.MAX_VALUE ? -1f : v;
    }

    @Override
    protected void onReset() {
        synchronized (configurationLock) {
            sampleRate = channels = 0;
            requested = applied = null;
        }
        limiter = null;
        limiterBuffer = new float[0];
        floatEncoding = false;
        outgoing = null;
        fadeRemaining = 0;
        ramp = new EqualizerDsp.GainRamp(1);
        appliedDb = 0;
        hasPending = false;
        inputSinceFlush = false;
    }
}
