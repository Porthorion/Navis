package com.ryanheise.just_audio;

import androidx.media3.common.C;
import java.io.Closeable;
import java.io.IOException;
import java.nio.ByteBuffer;

/**
 * BE-32: where {@link NavisTrackRenderer} gets decoded PCM. The real one is {@link NavisCodecSource}
 * (extractor + MediaCodec); tests use fakes. [next] must return within about 10 ms so the engine
 * can check cancel and stall; [close] releases everything and is safe to call twice.
 */
interface PcmSource extends Closeable {
    /** The source as the extractor declares it. Never carries a duration: Media3 1.4.1 has none. */
    final class Info {
        public String mime, decoder;
        public int sampleRate, channels, pcmEncoding = C.ENCODING_PCM_16BIT, encoderDelay, encoderPadding;
    }

    /** One step: no progress yet, the PCM format (again, if it changed), a buffer, or the end. */
    final class Event {
        static final int IDLE = 0, FORMAT = 1, DATA = 2, END = 3;
        private static final Event IDLE_EVENT = new Event(IDLE), END_EVENT = new Event(END);
        public final int kind;
        public int sampleRate, channels, encoding;
        public ByteBuffer data;
        public boolean last;

        private Event(int kind) { this.kind = kind; }

        public static Event idle() { return IDLE_EVENT; }
        public static Event end() { return END_EVENT; }

        public static Event format(int sampleRate, int channels, int encoding) {
            Event e = new Event(FORMAT);
            e.sampleRate = sampleRate;
            e.channels = channels;
            e.encoding = encoding;
            return e;
        }

        /** [data] is only valid until the next call; the engine copies what it keeps. [last]: nothing follows. */
        public static Event data(ByteBuffer data, boolean last) {
            Event e = new Event(DATA);
            e.data = data;
            e.last = last;
            return e;
        }
    }

    Info open() throws IOException;

    Event next() throws IOException;

    @Override
    void close();
}
