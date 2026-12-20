package com.ryanheise.just_audio;

import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/**
 * Folds little-endian s16 PCM into (rms, peak) byte pairs per 100 ms, over all channels: the Dart
 * PeakAccumulator / waveformByte formula (waveform_peaks.dart), so Android and desktop agree within rounding.
 */
final class PeakBucketer {
    private final int channels, framesPerBucket;
    private final ByteArrayOutputStream out = new ByteArrayOutputStream();
    private int bucketFrames, bucketPeak;
    private double sumSquares;

    PeakBucketer(int channels, int sampleRate) {
        this.channels = channels;
        this.framesPerBucket = Math.max(1, sampleRate / 10);
    }

    /** Consumes [pcm] (whole frames); a leftover partial frame is dropped. */
    void add(ByteBuffer pcm) {
        ByteBuffer b = pcm.duplicate().order(ByteOrder.LITTLE_ENDIAN);
        pcm.position(pcm.limit());
        while (b.remaining() >= 2 * channels) {
            for (int c = 0; c < channels; c++) {
                int s = b.getShort();
                sumSquares += (double) s * s;
                int m = Math.abs(s);
                if (m > bucketPeak) bucketPeak = m;
            }
            if (++bucketFrames == framesPerBucket) close();
        }
    }

    private void close() {
        double rms = Math.sqrt(sumSquares / ((double) bucketFrames * channels)) / 32768;
        out.write(toByte(rms));
        out.write(toByte(bucketPeak / 32768.0));
        bucketFrames = 0;
        sumSquares = 0;
        bucketPeak = 0;
    }

    /** Closes a partial last bucket. */
    byte[] finish() {
        if (bucketFrames > 0) close();
        return out.toByteArray();
    }

    static int toByte(double v) {
        v = Math.abs(v);
        if (v == 0) return 0;
        double scaled = (20 * Math.log10(v) + 60) / 60;
        return (int) Math.round(Math.min(1.0, Math.max(0.0, scaled)) * 255);
    }
}
