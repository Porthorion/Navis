package com.ryanheise.just_audio;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * BE-32: the pure parts of {@link NavisTrackRenderer} (no android.* types, JVM testable): trim math,
 * fail-fast decisions, the decoder pick, the codec format keys, the 1:1 trimmer and the WAV header.
 */
public final class NavisRenderPlan {
    private NavisRenderPlan() {}

    public static final int MAX_RATE = 48000;
    public static final int MAX_CHANNELS = 2;
    /** android.os.PowerManager.THERMAL_STATUS_SEVERE (API 29). */
    public static final int THERMAL_SEVERE = 3;

    /**
     * {head, tail} frames to drop. Media3's sink trims encoderDelay/encoderPadding once, so the
     * engine does too (the codec format never carries them). Opus: the platform decoder already
     * drops pre-skip from the csd, so nothing is trimmed here.
     */
    public static int[] trim(String mime, int encoderDelay, int encoderPadding) {
        if ("audio/opus".equals(mime)) return new int[] {0, 0};
        return new int[] {Math.max(0, encoderDelay), Math.max(0, encoderPadding)};
    }

    /**
     * The fail-fast code for a source, or null. Never from a duration: Media3 1.4.1's extractor
     * format has none, so "empty" is decided by the frames that arrive, not by a length.
     */
    public static String failFast(int sampleRate, int channels) {
        if (sampleRate > MAX_RATE) return "rate";
        if (channels > MAX_CHANNELS) return "channels";
        return null;
    }

    /** The decoder MediaCodecAudioRenderer would use: the first of the sorted list. */
    public static <T> T pickDecoder(List<T> sorted) {
        return sorted.isEmpty() ? null : sorted.get(0);
    }

    /** Canonical 44-byte PCM WAV header for 16-bit samples. */
    public static ByteBuffer wavHeader(int rate, int channels, long dataBytes) {
        ByteBuffer h = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN);
        h.put(new byte[] {'R', 'I', 'F', 'F'}).putInt((int) (36 + dataBytes)).put(new byte[] {'W', 'A', 'V', 'E'});
        h.put(new byte[] {'f', 'm', 't', ' '}).putInt(16).putShort((short) 1).putShort((short) channels).putInt(rate);
        h.putInt(rate * channels * 2).putShort((short) (channels * 2)).putShort((short) 16);
        h.put(new byte[] {'d', 'a', 't', 'a'}).putInt((int) dataBytes);
        h.flip();
        return h;
    }

    /**
     * What MediaCodecAudioRenderer.getMediaFormat writes (mime, channel-count, sample-rate, csd,
     * max-input-size, max-output-channel-count on API 32+), and nothing else: never encoder-delay or
     * encoder-padding, never pcm-encoding (float output is off locally), no operating-rate.
     * Values: String, Integer, or "csd" -> List of byte[].
     */
    public static Map<String, Object> codecKeys(String codecMime, int channels, int rate, List<byte[]> csd,
            int maxInputSize, int sdk) {
        Map<String, Object> keys = new LinkedHashMap<>();
        keys.put("mime", codecMime);
        keys.put("channel-count", channels);
        keys.put("sample-rate", rate);
        if (!csd.isEmpty()) keys.put("csd", new ArrayList<>(csd));
        if (maxInputSize > 0) keys.put("max-input-size", maxInputSize);
        if (sdk >= 32) keys.put("max-output-channel-count", 2);
        return keys;
    }

    /**
     * Drops [headBytes] from the start and [tailBytes] from the end of a stream of buffers.
     * Every other buffer passes through whole and in order (1:1 for limiter block parity); only the
     * last tailBytes are held back until the next buffer or {@link #finish}.
     */
    public static final class Trimmer {
        private long head;
        private final long tail;
        private final ArrayDeque<ByteBuffer> held = new ArrayDeque<>();
        private long heldBytes;

        public Trimmer(long headBytes, long tailBytes) {
            head = headBytes;
            tail = tailBytes;
        }

        public List<ByteBuffer> feed(ByteBuffer in) {
            ByteBuffer copy = ByteBuffer.allocate(in.remaining()).order(ByteOrder.nativeOrder());
            copy.put(in).flip();
            long skip = Math.min(head, copy.remaining());
            head -= skip;
            copy.position(copy.position() + (int) skip);
            List<ByteBuffer> out = new ArrayList<>();
            if (copy.hasRemaining()) {
                held.add(copy);
                heldBytes += copy.remaining();
            }
            while (!held.isEmpty() && heldBytes - held.peekFirst().remaining() >= tail) {
                ByteBuffer b = held.removeFirst();
                heldBytes -= b.remaining();
                out.add(b);
            }
            return out;
        }

        public List<ByteBuffer> finish() {
            List<ByteBuffer> out = new ArrayList<>();
            long releasable = heldBytes - tail;
            while (releasable > 0 && !held.isEmpty()) {
                ByteBuffer b = held.removeFirst();
                if (b.remaining() > releasable) b.limit(b.position() + (int) releasable);
                releasable -= b.remaining();
                out.add(b);
            }
            held.clear();
            heldBytes = 0;
            return out;
        }
    }
}
