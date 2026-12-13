package com.ryanheise.just_audio;

import androidx.media3.common.MimeTypes;
import java.io.IOException;
import java.nio.ByteBuffer;

/**
 * BE-32: the extractor + decoder loop behind {@link PcmSource}, free of android.* so it runs on the
 * JVM with fakes. Raw PCM (WAV/AIFF as audio/raw) skips the decoder. {@link NavisRenderAndroid}
 * supplies the MediaExtractorCompat and MediaCodec adapters.
 */
final class NavisCodecSource implements PcmSource {
    /** The extractor, one audio track selected. */
    interface Samples {
        Info info();

        /** Copies the current sample into [dst] and returns its size, or -1 at the end. */
        int read(ByteBuffer dst) throws IOException;

        long timeUs();

        boolean advance();

        void close();
    }

    /** The decoder. [dequeueOutput] returns IDLE/FORMAT/DATA/END within about 10 ms. */
    interface Codec {
        int dequeueInput();

        ByteBuffer inputBuffer(int index);

        void queueInput(int index, int size, long timeUs, boolean endOfStream);

        Event dequeueOutput();

        void close();
    }

    interface CodecFactory {
        /** Picks, configures and starts the decoder for [info]; fills in info.decoder. */
        Codec create(Info info) throws IOException;
    }

    private final Samples samples;
    private final CodecFactory factory;
    private final ByteBuffer rawBuf = ByteBuffer.allocate(64 * 1024);
    private Codec codec;
    private Event pendingFormat;
    private boolean raw, inEos, ended, sourceEnded;
    private long sampleUs; // time of the sample readSample just returned

    NavisCodecSource(Samples samples, CodecFactory factory) {
        this.samples = samples;
        this.factory = factory;
    }

    @Override
    public Info open() throws IOException {
        Info info = samples.info();
        raw = MimeTypes.AUDIO_RAW.equals(info.mime);
        if (raw) pendingFormat = Event.format(info.sampleRate, info.channels, info.pcmEncoding);
        else codec = factory.create(info);
        return info;
    }

    @Override
    public Event next() throws IOException {
        if (pendingFormat != null) {
            Event e = pendingFormat;
            pendingFormat = null;
            return e;
        }
        if (ended) return Event.end();
        if (raw) {
            rawBuf.clear();
            int n = readSample(rawBuf);
            if (n < 0) return finish();
            rawBuf.flip();
            return Event.data(rawBuf, false);
        }
        if (!inEos) {
            int i = codec.dequeueInput();
            if (i >= 0) {
                ByteBuffer ib = codec.inputBuffer(i);
                ib.clear();
                int n = readSample(ib);
                if (n < 0) {
                    codec.queueInput(i, 0, 0, true);
                    inEos = true;
                } else {
                    codec.queueInput(i, n, sampleUs, false);
                }
            }
        }
        Event e = codec.dequeueOutput();
        if (e.kind == Event.END || (e.kind == Event.DATA && e.last)) ended = true; // a last buffer is delivered; END follows
        return e;
    }

    private Event finish() {
        ended = true;
        return Event.end();
    }

    /**
     * Media3 1.4.1's MediaExtractorCompat forgets END_OF_INPUT and FlacExtractor then re-emits its last frame
     * forever at the same timestamp, so advance() never returns false (runaway-cause.md). End of input is
     * advance() false OR a sample time that does not increase; the real last frame is already queued. No
     * duration or size guard: the extractor has no duration here.
     */
    private int readSample(ByteBuffer dst) throws IOException {
        if (sourceEnded) return -1;
        sampleUs = samples.timeUs();
        int n = samples.read(dst);
        if (n < 0) {
            sourceEnded = true;
            return -1;
        }
        sourceEnded = !samples.advance() || samples.timeUs() <= sampleUs;
        return n;
    }

    @Override
    public void close() {
        if (codec != null) {
            codec.close();
            codec = null;
        }
        samples.close();
    }
}
